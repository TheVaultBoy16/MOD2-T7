#!/usr/bin/env bash
# Nivel mínimo: reconocimiento de la DMZ desde el equipo del atacante.
# Ejecutar: docker compose exec attacker /opt/ibertex/01_scan.sh
set -euo pipefail

DMZ="172.25.0.0/24"
EXCLUDE="172.25.0.1,172.25.0.100"   # anfitrión y el propio atacante
TS=$(date +%Y%m%d_%H%M%S)
OUT="/results/scan_${TS}"
mkdir -p "$OUT"

echo "[1/3] Descubrimiento de equipos (unos segundos)"
nmap -sn "$DMZ" --exclude "$EXCLUDE" -oA "$OUT/01_discovery"

echo "[2/3] Servicios y versiones en los 1000 puertos más comunes (~1 min)"
nmap -sS -sV -sC -T4 --stats-every 15s "$DMZ" --exclude "$EXCLUDE" -oA "$OUT/02_services"

echo "[3/3] Todos los puertos TCP, 1-65535 (1-3 min)"
nmap -sS -p- -T4 --stats-every 15s "$DMZ" --exclude "$EXCLUDE" -oA "$OUT/03_allports"

echo "[+] Resultados en $OUT"
