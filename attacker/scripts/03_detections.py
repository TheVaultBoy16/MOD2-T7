#!/usr/bin/env python3
"""Resume lo que registró cada honeypot de la actividad del atacante.

Lee los logs de /logs (montados en solo lectura) y cuenta, por honeypot, las
conexiones, los puertos tocados, las credenciales probadas y las órdenes o
peticiones recibidas desde la IP del atacante.

Uso:
  docker compose exec attacker python3 /opt/ibertex/03_detections.py
  docker compose exec attacker python3 /opt/ibertex/03_detections.py --since "2026-12-10 18:26"
"""
import argparse, glob, json, os, re
from collections import Counter, defaultdict
from datetime import datetime

from report_lib import Doc

ATTACKER = "172.25.0.100"
OPENCANARY_TYPES = {  # opencanary/logger.py
    1000: "arranque", 1001: "mensaje", 2000: "FTP: intento de login", 2001: "FTP: inicio de autenticación",
    3000: "HTTP: GET", 3001: "HTTP: intento de login", 3002: "HTTP: método no implementado", 3003: "HTTP: redirección",
    4000: "SSH: conexión", 4001: "SSH: versión del cliente", 4002: "SSH: intento de login",
    5001: "escaneo: SYN", 5002: "escaneo: detección de SO", 5003: "escaneo: NULL", 5004: "escaneo: XMAS", 5005: "escaneo: FIN",
    6001: "Telnet: intento de login", 6002: "Telnet: conexión", 8001: "MySQL: intento de login",
    9003: "MySQL: conexión", 16001: "Git: clone", 17001: "Redis: orden", 20001: "MongoDB: intento de login",
}


def lines(pattern):
    for path in sorted(glob.glob(pattern)):
        with open(path, errors="replace") as f:
            for raw in f:
                raw = raw.strip()
                if raw.startswith("{"):
                    try:
                        yield json.loads(raw)
                    except json.JSONDecodeError:
                        pass


def ts(value):
    """Convierte los distintos formatos de fecha de los logs a datetime (UTC, sin zona)."""
    if not value:
        return None
    m = re.match(r"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})", str(value))
    return datetime.fromisoformat(f"{m.group(1)} {m.group(2)}") if m else None


def new():
    return {"events": 0, "ports": Counter(), "types": Counter(), "creds": Counter(),
            "inputs": Counter(), "first": None, "last": None}


def add(r, when, port=None, kind=None, cred=None, inp=None):
    r["events"] += 1
    if port is not None:
        r["ports"][str(port)] += 1
    if kind:
        r["types"][kind] += 1
    if cred:
        r["creds"][cred] += 1
    if inp:
        r["inputs"][inp[:80]] += 1
    if when:
        r["first"] = min(filter(None, [r["first"], when]))
        r["last"] = max(filter(None, [r["last"], when]))


def collect(logs="/logs", src=ATTACKER, since=None):
    """Devuelve {honeypot: resumen} con lo registrado desde la IP src (desde la fecha since)."""
    class A:  # mismo nombre de atributos que usaba main()
        pass
    a = A(); a.logs, a.src = logs, src
    res = defaultdict(new)

    def keep(src_ip, when):
        return src_ip == a.src and (since is None or (when and when >= since))

    for e in lines(f"{a.logs}/cowrie/cowrie.json*"):
        w = ts(e.get("timestamp"))
        if keep(e.get("src_ip"), w):
            cred = f'{e.get("username")}:{e.get("password")}' if e.get("eventid", "").startswith("cowrie.login") else None
            add(res["cowrie"], w, e.get("dst_port"), e.get("eventid"), cred,
                e.get("input") if e.get("eventid") == "cowrie.command.input" else None)

    for e in lines(f"{a.logs}/opencanary/*.log"):
        w = ts(e.get("utc_time"))
        if keep(e.get("src_host"), w):
            ld = e.get("logdata") or {}
            user = ld.get("USERNAME")
            cred = f'{user}:{ld.get("PASSWORD")}' if user is not None else None
            add(res["opencanary"], w, e.get("dst_port"),
                OPENCANARY_TYPES.get(e.get("logtype"), str(e.get("logtype"))), cred, ld.get("PATH"))

    for e in lines(f"{a.logs}/beelzebub/*.log"):
        ev = e.get("event") or {}
        w = ts(ev.get("DateTime"))
        if keep(ev.get("SourceIp"), w):
            proto = ev.get("Protocol", "")
            is_login = "login" in (ev.get("Msg") or "").lower()
            cred = f'{ev.get("User")}:{ev.get("Password")}' if ev.get("User") and is_login else None
            inp = ev.get("Command") or (f'{ev.get("HTTPMethod")} {ev.get("RequestURI")}' if proto == "HTTP" else None)
            host = ev.get("HostHTTPRequest", "")
            port = (host.rsplit(":", 1)[-1] if ":" in host else "80") if proto == "HTTP" else "22"
            add(res["beelzebub"], w, port, ev.get("Msg") or proto, cred, inp)

    for e in lines(f"{a.logs}/galah/*.json"):
        w = ts(e.get("eventTime"))
        if keep(e.get("srcIP"), w):
            req = e.get("httpRequest") or {}
            add(res["galah"], w, e.get("port"), e.get("msg"), None,
                f'{req.get("method")} {req.get("request")}')
    return res


HONEYPOTS = ("cowrie", "opencanary", "beelzebub", "galah")

# Cebos de Cowrie (cowrie/customize_fs.py): el fichero con credenciales falsas y esas credenciales
CEBO_FICHERO = "notas_backup.txt"
CEBO_USUARIO, CEBO_CLAVE = "backup", "Ibx-Bkp-2026!"


def alerts(logs="/logs", src=ATTACKER, since=None):
    """Eventos que merecen una alerta: cebo leído, credenciales del cebo reutilizadas y firma de nmap."""
    out = []

    def ok(when):
        return since is None or (when and when >= since)

    for e in lines(f"{logs}/cowrie/cowrie.json*"):
        w = ts(e.get("timestamp"))
        if e.get("src_ip") != src or not ok(w):
            continue
        if e.get("eventid") == "cowrie.command.input" and CEBO_FICHERO in e.get("input", ""):
            out.append([w, "cowrie", "CEBO LEÍDO", e["input"]])
        if e.get("eventid", "").startswith("cowrie.login") and \
                (e.get("username") == CEBO_USUARIO or e.get("password") == CEBO_CLAVE):
            out.append([w, "cowrie", "CREDENCIAL DEL CEBO REUTILIZADA", f'{e.get("username")}:{e.get("password")}'])
    for e in lines(f"{logs}/opencanary/*.log"):
        w = ts(e.get("utc_time"))
        ld = e.get("logdata") or {}
        if e.get("src_host") == src and ok(w) and (ld.get("USERNAME") == CEBO_USUARIO or ld.get("PASSWORD") == CEBO_CLAVE):
            out.append([w, "opencanary", "CREDENCIAL DEL CEBO REUTILIZADA", f'{ld.get("USERNAME")}:{ld.get("PASSWORD")} (puerto {e.get("dst_port")})'])
    for e in lines(f"{logs}/beelzebub/*.log"):
        ev = e.get("event") or {}
        w = ts(ev.get("DateTime"))
        if ev.get("SourceIp") != src or not ok(w):
            continue
        if ev.get("User") == CEBO_USUARIO or ev.get("Password") == CEBO_CLAVE:
            out.append([w, "beelzebub", "CREDENCIAL DEL CEBO REUTILIZADA", f'{ev.get("User")}:{ev.get("Password")}'])
        if "nmaplowercheck" in (ev.get("RequestURI") or ""):
            out.append([w, "beelzebub", "ESCANEO NMAP (firma NSE)", ev.get("RequestURI")])
    for e in lines(f"{logs}/galah/*.json"):
        w = ts(e.get("eventTime"))
        req = (e.get("httpRequest") or {}).get("request", "")
        if e.get("srcIP") == src and ok(w) and "nmaplowercheck" in req:
            out.append([w, "galah", "ESCANEO NMAP (firma NSE)", req])
    # una línea por alerta distinta (Galah registra la misma petición dos veces)
    seen, uniq = set(), []
    for a in sorted(out, key=lambda a: a[0] or datetime.min):
        key = (a[1], a[2], a[3])
        if key not in seen:
            seen.add(key)
            uniq.append(a)
    return uniq


def add_alerts(doc, al):
    doc.h("Alertas")
    if al:
        doc.table(["Hora (UTC)", "Honeypot", "Alerta", "Detalle"], al)
    else:
        doc.p("Sin alertas: nadie ha leído el cebo, reutilizado sus credenciales ni lanzado scripts web de nmap.")
HEADERS = ["Honeypot", "Eventos", "Puertos", "Credenc.", "Órdenes/peticiones", "Primero (UTC)", "Último (UTC)"]


def summary_rows(res):
    rows = []
    for hp in HONEYPOTS:
        r = res.get(hp, new())
        ports = ", ".join(sorted(r["ports"], key=lambda p: int(p) if p.isdigit() else 0)) or "—"
        rows.append([hp, r["events"], ports, len(r["creds"]), len(r["inputs"]),
                     r["first"] or "—", r["last"] or "—"])
    return rows


def add_details(doc, res, top=8):
    """Detalle por honeypot: tipos de evento, credenciales y órdenes/peticiones más repetidas."""
    for hp in HONEYPOTS:
        r = res.get(hp)
        if not r or not r["events"]:
            continue
        doc.h(hp, 3)
        items = ["Tipos de evento: " + ", ".join(f"{k} ({v})" for k, v in r["types"].most_common(top))]
        if r["creds"]:
            items.append("Credenciales: " + ", ".join(f"{k} ({v})" for k, v in r["creds"].most_common(top)))
        if r["inputs"]:
            items.append("Órdenes/peticiones: " + ", ".join(f"{k} ({v})" for k, v in r["inputs"].most_common(top)))
        doc.bullets(items)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--logs", default="/logs")
    ap.add_argument("--since", help='solo eventos desde esta fecha UTC, "AAAA-MM-DD HH:MM"')
    ap.add_argument("--src", default=ATTACKER)
    a = ap.parse_args()
    since = datetime.fromisoformat(a.since) if a.since else None
    res = collect(a.logs, a.src, since)

    doc = Doc()
    doc.h("Qué ha registrado cada honeypot", 1)
    doc.p(f"Eventos desde la IP del atacante {a.src}" + (f", desde {since} UTC" if since else "") + ".")
    doc.table(HEADERS, summary_rows(res))
    add_alerts(doc, alerts(a.logs, a.src, since))
    add_details(doc, res)
    print(doc.terminal())

    os.makedirs("/results", exist_ok=True)
    out = {hp: {**{k: v for k, v in r.items() if k in ("events",)},
                "ports": dict(r["ports"]), "types": dict(r["types"]), "creds": dict(r["creds"]),
                "inputs": dict(r["inputs"]), "first": str(r["first"]), "last": str(r["last"])}
           for hp, r in res.items()}
    path = f'/results/detections_{datetime.now():%Y%m%d_%H%M%S}.json'
    with open(path, "w") as f:
        json.dump(out, f, indent=2, ensure_ascii=False)
    print(f"  Detalle completo en {path}")


if __name__ == "__main__":
    main()
