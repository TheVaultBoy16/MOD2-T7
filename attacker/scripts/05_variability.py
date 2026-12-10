#!/usr/bin/env python3
"""Mide cuánto cambian las respuestas de cada honeypot entre ejecuciones.

Compara las últimas N baterías de 02_interact.sh (results/interact_*): para cada
honeypot y cada prueba cuenta cuántas respuestas distintas ha dado. Un honeypot
clásico responde siempre lo mismo; uno con LLM inventa algo distinto cada vez,
y un atacante que se reconecta puede notarlo.

Uso: docker compose exec attacker python3 /opt/ibertex/05_variability.py --last 3
"""
import argparse
import glob
import json
import os
import re
from collections import defaultdict
from datetime import datetime, timezone

from report_lib import Doc

R = os.environ.get("RESULTS_DIR", "/results")

# Datos concretos que deberían ser estables en un sistema real
FIELDS = {
    "id": ("uid", r"uid=(\d+)"),
    "uname -a": ("kernel", r"Linux \S+ (\S+)"),
    "hostname": ("hostname", r"^(\S+)"),
    "whoami": ("usuario", r"^(\S+)"),
    "cat /etc/os-release": ("versión", r'PRETTY_NAME="([^"]+)"'),
}


def norm(text):
    return " ".join((text or "").split())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--last", type=int, default=3)
    a = ap.parse_args()
    runs = sorted(glob.glob(os.path.join(R, "interact_*")), key=os.path.getmtime)[-a.last:]
    if len(runs) < 2:
        print("  Hacen falta al menos 2 baterías (results/interact_*). Ejecutad la batería varias veces.")
        return

    answers = defaultdict(list)          # (honeypot, proto, prueba) -> [respuesta por ejecución]
    for run in runs:
        for f in ("ssh.jsonl", "http.jsonl"):
            p = os.path.join(run, f)
            if not os.path.exists(p):
                continue
            with open(p) as fh:
                for line in fh:
                    if line.strip():
                        r = json.loads(line)
                        answers[(r["honeypot"], r["proto"], r["input"])].append(norm(r.get("output")))

    doc = Doc()
    doc.h("Variabilidad de las respuestas entre ejecuciones", 1)
    doc.p(f"Baterías comparadas ({len(runs)}): " + ", ".join(f"`{os.path.basename(r)}`" for r in runs) + ".")

    per_hp = defaultdict(lambda: [0, 0])  # honeypot -> [pruebas, pruebas con respuesta idéntica siempre]
    rows = []
    for (hp, proto, inp), outs in sorted(answers.items()):
        distinct = len(set(outs))
        per_hp[f"{hp} ({proto.upper()})"][0] += 1
        per_hp[f"{hp} ({proto.upper()})"][1] += distinct == 1
        if proto == "ssh" and inp in FIELDS:
            name, rx = FIELDS[inp]
            vals = []
            for o in outs:
                m = re.search(rx, o)
                vals.append(m.group(1) if m else "—")
            rows.append([hp, inp, name, len(set(vals)), " / ".join(vals)])

    doc.h("Resumen por honeypot")
    doc.p("Cuenta cualquier diferencia, también las normales: un servidor real también cambia la fecha de "
          "wget o los PID de ps aux. Lo que delata al honeypot es la tabla siguiente.")
    doc.table(["Honeypot", "Pruebas", "Siempre idénticas", "Cambian entre ejecuciones"],
              [[hp, n, same, f"{n - same} ({100 * (n - same) / n:.0f} %)"] for hp, (n, same) in sorted(per_hp.items())])

    doc.h("Datos que un sistema real nunca cambiaría")
    doc.table(["Honeypot", "Orden", "Dato", "Valores distintos", "Valor en cada ejecución"], rows)

    doc.p("Un servidor real da siempre el mismo uid, kernel, hostname y versión. "
          "Si cambian entre conexiones, el atacante sabe que habla con algo que se lo está inventando.")

    ts = datetime.now(timezone.utc)
    path = os.path.join(R, f"variabilidad_{ts:%Y%m%d_%H%M%S}.md")
    with open(path, "w") as f:
        f.write(doc.markdown())
    print(doc.terminal())
    print(f"  Informe en Markdown: {path.replace('/results', 'results')}")


if __name__ == "__main__":
    main()
