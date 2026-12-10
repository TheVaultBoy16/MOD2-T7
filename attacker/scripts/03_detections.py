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

ATTACKER = "172.25.0.100"
OPENCANARY_TYPES = {  # logtypes de OpenCanary (opencanary/logger.py)
    2000: "ftp_login", 3000: "http_get", 3001: "http_post_login", 4000: "ssh_connect",
    4001: "ssh_version", 4002: "ssh_login", 6001: "telnet_login", 8001: "mysql_login",
    9418: "git", 17001: "redis_cmd", 27017: "mongodb",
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
            cred = f'{ev.get("User")}:{ev.get("Password")}' if ev.get("User") else None
            inp = ev.get("Command") or (f'{ev.get("HTTPMethod")} {ev.get("RequestURI")}' if proto == "HTTP" else None)
            host = ev.get("HostHTTPRequest", "")
            port = (host.rsplit(":", 1)[-1] if ":" in host else "80") if proto == "HTTP" else "22"
            add(res["beelzebub"], w, port, f'{proto}:{ev.get("Msg")}', cred, inp)

    for e in lines(f"{a.logs}/galah/*.json"):
        w = ts(e.get("eventTime"))
        if keep(e.get("srcIP"), w):
            req = e.get("httpRequest") or {}
            add(res["galah"], w, e.get("port"), e.get("msg"), None,
                f'{req.get("method")} {req.get("request")}')
    return res


def table(res):
    out = ["| Honeypot | Eventos | Puertos tocados | Credenciales distintas | Órdenes/peticiones distintas | Primer evento (UTC) | Último evento (UTC) |",
           "|---|---:|---|---:|---:|---|---|"]
    for hp in ("cowrie", "opencanary", "beelzebub", "galah"):
        r = res.get(hp, new())
        ports = ", ".join(sorted(r["ports"], key=lambda p: int(p) if p.isdigit() else 0)) or "—"
        out.append(f'| {hp} | {r["events"]} | {ports} | {len(r["creds"])} | {len(r["inputs"])} | {r["first"] or "—"} | {r["last"] or "—"} |')
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--logs", default="/logs")
    ap.add_argument("--since", help='solo eventos desde esta fecha UTC, "AAAA-MM-DD HH:MM"')
    ap.add_argument("--src", default=ATTACKER)
    a = ap.parse_args()
    since = datetime.fromisoformat(a.since) if a.since else None
    res = collect(a.logs, a.src, since)

    print(f"Eventos registrados desde {a.src}" + (f" desde {since}" if since else "") + "\n")
    print(table(res))

    for hp, r in res.items():
        print(f"\n## {hp}\n- Tipos de evento: " + ", ".join(f"{k} ({v})" for k, v in r["types"].most_common()))
        if r["creds"]:
            print("- Credenciales: " + ", ".join(f"{k} ({v})" for k, v in r["creds"].most_common(10)))
        if r["inputs"]:
            print("- Órdenes/peticiones: " + ", ".join(f"{k!r} ({v})" for k, v in r["inputs"].most_common(10)))

    os.makedirs("/results", exist_ok=True)
    out = {hp: {**{k: v for k, v in r.items() if k in ("events",)},
                "ports": dict(r["ports"]), "types": dict(r["types"]), "creds": dict(r["creds"]),
                "inputs": dict(r["inputs"]), "first": str(r["first"]), "last": str(r["last"])}
           for hp, r in res.items()}
    path = f'/results/detections_{datetime.now():%Y%m%d_%H%M%S}.json'
    with open(path, "w") as f:
        json.dump(out, f, indent=2, ensure_ascii=False)
    print(f"\n[+] Detalle en {path}")


if __name__ == "__main__":
    main()
