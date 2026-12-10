#!/usr/bin/env bash
# Nivel mínimo: reconocimiento de la DMZ desde el equipo del atacante.
# Ejecutar: docker compose exec attacker /opt/ibertex/01_scan.sh
set -euo pipefail

DMZ="172.25.0.0/24"
EXCLUDE="172.25.0.1,172.25.0.100"   # anfitrión y el propio atacante
TS=$(date +%Y%m%d_%H%M%S)
OUT="/results/scan_${TS}"
mkdir -p "$OUT"

echo "[*] Descubrimiento de equipos"
nmap -sn "$DMZ" --exclude "$EXCLUDE" -oA "$OUT/01_discovery"

echo "[*] Escaneo de puertos TCP (top 1000) con versiones y scripts por defecto"
nmap -sS -sV -sC -T4 "$DMZ" --exclude "$EXCLUDE" -oA "$OUT/02_services"

echo "[*] Escaneo completo de puertos"
nmap -sS -p- -T4 "$DMZ" --exclude "$EXCLUDE" -oA "$OUT/03_allports"

echo "[+] Resultados en $OUT"
