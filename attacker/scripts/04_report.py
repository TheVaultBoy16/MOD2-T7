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

from report_lib import Doc

R = os.environ.get("RESULTS_DIR", "/results")
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("det", os.path.join(HERE, "03_detections.py"))
det = importlib.util.module_from_spec(spec); spec.loader.exec_module(det)

NAMES = {"172.25.0.11": "cowrie", "172.25.0.12": "opencanary", "172.25.0.13": "beelzebub", "172.25.0.14": "galah"}
GENERIC = ("command not found", "not found", "permission denied", "no such file")


def latest(pattern):
    # Por fecha de modificación, no por nombre: los nombres antiguos con hora local
    # pueden ordenarse después de los nuevos con hora UTC.
    items = sorted(glob.glob(os.path.join(R, pattern)), key=os.path.getmtime)
    return items[-1] if items else None


def scan_section(doc):
    doc.h("1. Lo que ve el atacante (nmap)")
    d = latest("scan_*")
    if not d:
        doc.p("No hay escaneos. Ejecutad la opción de escaneo del menú.")
        return None
    doc.p(f"Escaneo: `{os.path.basename(d)}`")
    rows, allports = [], {}
    f_srv = os.path.join(d, "02_services.xml")
    if os.path.exists(f_srv):
        for h in ET.parse(f_srv).getroot().iter("host"):
            ip = h.find("address").get("addr")
            for p in h.iter("port"):
                if p.find("state").get("state") != "open":
                    continue
                s = p.find("service")
                ver = " ".join(filter(None, [s.get("product"), s.get("version")])) if s is not None else ""
                name = s.get("name") if s is not None else ""
                if s is not None and s.get("tunnel"):
                    name = f'{s.get("tunnel")}/{name}'
                rows.append([NAMES.get(ip, ip), ip, f'{p.get("portid")}/{p.get("protocol")}', name, ver])
    doc.table(["Honeypot", "IP", "Puerto", "Servicio", "Versión anunciada"], rows)
    f_all = os.path.join(d, "03_allports.xml")
    if os.path.exists(f_all):
        for h in ET.parse(f_all).getroot().iter("host"):
            ip = h.find("address").get("addr")
            allports[ip] = sorted(int(p.get("portid")) for p in h.iter("port")
                                  if p.find("state").get("state") == "open")
        doc.p("Puertos abiertos en el escaneo completo (1-65535):")
        doc.bullets(f"{NAMES.get(ip, ip)} ({ip}): {', '.join(map(str, ps))}" for ip, ps in sorted(allports.items()))
    try:
        start = int(ET.parse(os.path.join(d, "01_discovery.xml")).getroot().get("start"))
        return datetime.fromtimestamp(start, timezone.utc).replace(tzinfo=None)
    except Exception:
        return None


def detections_section(doc, since):
    doc.h("2. Lo que registra cada honeypot")
    res = det.collect(os.environ.get("LOGS_DIR", "/logs"), det.ATTACKER, since)
    doc.p(f"Eventos desde la IP del atacante ({det.ATTACKER})"
          + (f" desde {since} UTC, inicio del último escaneo." if since else "."))
    doc.table(det.HEADERS, det.summary_rows(res))
    det.add_alerts(doc, det.alerts(os.environ.get("LOGS_DIR", "/logs"), det.ATTACKER, since))
    det.add_details(doc, res, top=6)
    g = res.get("galah")
    if g and g["events"]:
        failed = sum(v for k, v in g["types"].items() if k and "failed" in k)
        total = sum(v for k, v in g["types"].items() if k and "Response" in k)
        if total:
            doc.p(f"Galah: {failed} de {total} respuestas fallidas ({100 * failed / total:.0f} %): "
                  "el LLM devolvió algo que Galah no pudo interpretar y respondió con un error 500.")


def interact_section(doc):
    doc.h("3. Comparación de interacciones (realismo y coste)")
    d = latest("interact_*")
    if not d:
        doc.p("No hay interacciones. Ejecutad la batería de interacciones del menú.")
        return
    data = []
    for f in ("ssh.jsonl", "http.jsonl"):
        p = os.path.join(d, f)
        if os.path.exists(p):
            with open(p) as fh:
                data += [json.loads(l) for l in fh if l.strip()]
    doc.p(f"Batería: `{os.path.basename(d)}`. Misma prueba contra cada honeypot. "
          "Si la caché de Galah no se vació antes, sus tiempos de 0,0 s son respuestas cacheadas, no del LLM.")
    groups = {}
    for r in data:
        groups.setdefault((r["honeypot"], r["proto"]), []).append(r)
    rows = []
    for (hp, proto), rs in sorted(groups.items()):
        lat = [r["seconds"] for r in rs]
        empty = sum(1 for r in rs if not (r.get("output") or "").strip())
        generic = sum(1 for r in rs if any(g in (r.get("output") or "").lower() for g in GENERIC))
        timeouts = sum(1 for r in rs if r.get("exit_code") == 124 or r.get("status") == "000")
        rows.append([hp, proto.upper(), len(rs), f"{statistics.median(lat):.1f}", f"{max(lat):.1f}",
                     empty, generic, timeouts])
    doc.table(["Honeypot", "Proto", "Pruebas", "Mediana (s)", "Máx. (s)", "Vacías", "Genéricas", "Sin respuesta"], rows)
    items = []
    for hp in sorted({r["honeypot"] for r in data if r["proto"] == "ssh"}):
        by = {r["input"]: (r.get("output") or "").strip() for r in data if r["honeypot"] == hp and r["proto"] == "ssh"}
        host = by.get("hostname", "").splitlines()[0] if by.get("hostname") else ""
        ok = bool(host) and host in by.get("uname -a", "")
        who = by.get("whoami", "").splitlines()[0] if by.get("whoami") else ""
        items.append(f"{hp}: hostname `{host or '—'}` {'coincide' if ok else 'NO coincide'} con `uname -a`; "
                     f"login como `root`, `whoami` responde `{who or '—'}`"
                     + (" (incoherente)" if who and who != "root" else ""))
    if items:
        doc.p("Coherencia del sistema simulado por SSH:")
        doc.bullets(items)
    doc.p("Las respuestas completas están en ssh.jsonl y http.jsonl: revisadlas a mano para anotar alucinaciones y fugas del prompt.")


def stats_section(doc):
    doc.h("4. Recursos")
    f = latest("stats_*.json")
    if not f:
        doc.p("No hay instantánea de recursos. Ejecutad la opción de recursos del menú.")
        return
    with open(f) as fh:
        rows = [json.loads(l) for l in fh if l.strip()]
    doc.p(f"Instantánea: `{os.path.basename(f)}`")
    doc.table(["Contenedor", "CPU", "Memoria"],
              [[r.get("Name"), r.get("CPUPerc"), r.get("MemUsage")] for r in sorted(rows, key=lambda r: r.get("Name", ""))])


def main():
    ts = datetime.now()
    doc = Doc()
    doc.h("Informe del laboratorio · Ibertex T7", 1)
    doc.p(f"Generado: {ts:%Y-%m-%d %H:%M:%S}")
    since = scan_section(doc)
    detections_section(doc, since)
    interact_section(doc)
    stats_section(doc)
    path = os.path.join(R, f"informe_{ts:%Y%m%d_%H%M%S}.md")
    with open(path, "w") as f:
        f.write(doc.markdown())
    print(doc.terminal())
    print(f"  Informe en Markdown (para la memoria): {path.replace('/results', 'results')}")


if __name__ == "__main__":
    main()
