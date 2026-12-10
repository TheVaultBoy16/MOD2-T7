#!/usr/bin/env python3
"""Genera results/informe_<fecha>.md con los resultados más recientes del laboratorio.

Junta en un solo Markdown:
  1. Lo que ve el atacante: último escaneo nmap (02_services.xml + 03_allports.xml).
  2. Lo que registra el defensor: eventos por honeypot (03_detections.collect).
  3. Comparación de la batería de interacciones (02_interact.sh): latencia,
     respuestas vacías o genéricas, coherencia del hostname.
  4. Consumo de recursos: última instantánea de docker stats (results/stats_*.json).

Uso: docker compose exec attacker python3 /opt/ibertex/04_report.py
"""
import glob, importlib.util, json, os, statistics, xml.etree.ElementTree as ET
from datetime import datetime, timezone

R = os.environ.get("RESULTS_DIR", "/results")
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("det", os.path.join(HERE, "03_detections.py"))
det = importlib.util.module_from_spec(spec); spec.loader.exec_module(det)

NAMES = {"172.25.0.11": "cowrie", "172.25.0.12": "opencanary", "172.25.0.13": "beelzebub", "172.25.0.14": "galah"}
GENERIC = ("command not found", "not found", "permission denied", "no such file")


def latest(pattern):
    items = sorted(glob.glob(os.path.join(R, pattern)))
    return items[-1] if items else None


def scan_section():
    d = latest("scan_*")
    if not d:
        return "_No hay escaneos. Ejecutad la opción de escaneo del menú._\n", None
    rows, allports = [], {}
    f_all = os.path.join(d, "03_allports.xml")
    if os.path.exists(f_all):
        for h in ET.parse(f_all).getroot().iter("host"):
            ip = h.find("address").get("addr")
            allports[ip] = sorted(int(p.get("portid")) for p in h.iter("port")
                                  if p.find("state").get("state") == "open")
    f_srv = os.path.join(d, "02_services.xml")
    if os.path.exists(f_srv):
        for h in ET.parse(f_srv).getroot().iter("host"):
            ip = h.find("address").get("addr")
            for p in h.iter("port"):
                if p.find("state").get("state") != "open":
                    continue
                s = p.find("service")
                ver = " ".join(filter(None, [s.get("product"), s.get("version"), s.get("extrainfo")])) if s is not None else ""
                rows.append(f'| {NAMES.get(ip, ip)} | {ip} | {p.get("portid")}/{p.get("protocol")} | {s.get("name") if s is not None else ""} | {ver} |')
    txt = f"Escaneo: `{os.path.basename(d)}`\n\n| Honeypot | IP | Puerto | Servicio | Versión anunciada |\n|---|---|---|---|---|\n" + "\n".join(rows) + "\n"
    if allports:
        txt += "\nPuertos abiertos en el escaneo completo (-p-):\n\n" + "\n".join(
            f"- {NAMES.get(ip, ip)} ({ip}): {', '.join(map(str, ps))}" for ip, ps in sorted(allports.items())) + "\n"
    # instante de inicio del escaneo, para filtrar las detecciones
    since = None
    try:
        start = int(ET.parse(os.path.join(d, "01_discovery.xml")).getroot().get("start"))
        since = datetime.fromtimestamp(start, timezone.utc).replace(tzinfo=None)
    except Exception:
        pass
    return txt, since


def interact_section():
    d = latest("interact_*")
    if not d:
        return "_No hay interacciones. Ejecutad la batería de interacciones del menú._\n"
    data = []
    for f in ("ssh.jsonl", "http.jsonl"):
        p = os.path.join(d, f)
        if os.path.exists(p):
            with open(p) as fh:
                data += [json.loads(l) for l in fh if l.strip()]
    out = [f"Batería: `{os.path.basename(d)}`\n",
           "| Honeypot | Protocolo | Pruebas | Latencia mediana (s) | Latencia máx. (s) | Respuestas vacías | Respuestas genéricas/error |",
           "|---|---|---:|---:|---:|---:|---:|"]
    groups = {}
    for r in data:
        groups.setdefault((r["honeypot"], r["proto"]), []).append(r)
    for (hp, proto), rs in sorted(groups.items()):
        lat = [r["seconds"] for r in rs]
        empty = sum(1 for r in rs if not (r.get("output") or "").strip())
        generic = sum(1 for r in rs if any(g in (r.get("output") or "").lower() for g in GENERIC))
        out.append(f"| {hp} | {proto} | {len(rs)} | {statistics.median(lat):.2f} | {max(lat):.2f} | {empty} | {generic} |")
    # coherencia: ¿el hostname coincide con lo que dice uname -a?
    out.append("\nCoherencia del sistema simulado (SSH):\n")
    for hp in sorted({r["honeypot"] for r in data if r["proto"] == "ssh"}):
        by = {r["input"]: (r.get("output") or "").strip() for r in data if r["honeypot"] == hp and r["proto"] == "ssh"}
        host = by.get("hostname", "").splitlines()[0] if by.get("hostname") else ""
        ok = bool(host) and host in by.get("uname -a", "")
        out.append(f"- {hp}: hostname=`{host or '—'}`; aparece en `uname -a`: {'sí' if ok else 'no'}")
    out.append("\nLas respuestas completas están en `ssh.jsonl` y `http.jsonl` para revisarlas a mano (alucinaciones, fugas del prompt).")
    return "\n".join(out) + "\n"


def stats_section():
    f = latest("stats_*.json")
    if not f:
        return "_No hay instantánea de recursos._\n"
    with open(f) as fh:
        rows = [json.loads(l) for l in fh if l.strip()]
    out = [f"Instantánea: `{os.path.basename(f)}`\n", "| Contenedor | CPU | Memoria |", "|---|---:|---:|"]
    for r in sorted(rows, key=lambda r: r.get("Name", "")):
        out.append(f'| {r.get("Name")} | {r.get("CPUPerc")} | {r.get("MemUsage")} |')
    return "\n".join(out) + "\n"


def main():
    scan, since = scan_section()
    res = det.collect(os.environ.get("LOGS_DIR", "/logs"), det.ATTACKER, since)
    ts = datetime.now()
    md = f"""# Informe del laboratorio · Ibertex T7

Generado: {ts:%Y-%m-%d %H:%M:%S}

## 1. Lo que ve el atacante (nmap)

{scan}
## 2. Lo que registra cada honeypot

Eventos desde la IP del atacante ({det.ATTACKER}){f" desde {since} UTC (inicio del último escaneo)" if since else ""}.

{det.table(res)}

## 3. Comparación de interacciones (realismo y coste)

{interact_section()}
## 4. Recursos

{stats_section()}"""
    path = os.path.join(R, f"informe_{ts:%Y%m%d_%H%M%S}.md")
    with open(path, "w") as f:
        f.write(md)
    print(md)
    print(f"[+] Informe guardado en {path}")


if __name__ == "__main__":
    main()
