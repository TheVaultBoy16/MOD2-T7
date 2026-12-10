#!/usr/bin/env bash
# =============================================================================
#  Ibertex · T7 Honeypots y deception con IA — menú del laboratorio
#
#  Uso interactivo:      ./lab.sh
#  Uso directo:          ./lab.sh <orden>
#     requisitos | desplegar | comprobar | escanear | interactuar | detecciones
#     recursos | informe | demo | exportar | parar | reset | ayuda
#
#  Solo necesita Docker y Docker Compose v2 (todo lo demás corre en contenedores).
# =============================================================================
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")" || exit 1

# ------------------------------------------------------------------ utilidades
if [ -t 1 ]; then
  B=$'\e[1m'; G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; C=$'\e[36m'; N=$'\e[0m'
else
  B=""; G=""; R=""; Y=""; C=""; N=""
fi
ok()    { printf "  ${G}[OK]${N}   %s\n" "$1"; }
warn()  { printf "  ${Y}[AVISO]${N} %s\n" "$1"; }
fail()  { printf "  ${R}[FALLO]${N} %s\n" "$1"; }
title() { printf "\n${B}${C}== %s ==${N}\n" "$1"; }
pause() { [ -t 0 ] && [ "${NONINTERACTIVE:-0}" = 0 ] && read -rp $'\nPulsa Enter para volver al menú...' _; }
ts()    { date +%Y%m%d_%H%M%S; }

# GPU para el LLM: LAB_GPU=auto (por defecto) | nvidia | amd | cpu
#   nvidia: Docker con el runtime de NVIDIA (nvidia-container-toolkit)
#   amd:    /dev/kfd y /dev/dri presentes (driver amdgpu + ROCm)
#   cpu:    cualquier otro caso (Intel, Apple, AMD sin ROCm, sin GPU)
nvidia_available() { docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia; }
amd_available()    { [ -e /dev/kfd ] && [ -d /dev/dri ]; }
case "${LAB_GPU:-auto}" in
  nvidia|1) GPU=nvidia ;;
  amd)      GPU=amd ;;
  cpu|0)    GPU=cpu ;;
  *)        if nvidia_available; then GPU=nvidia; elif amd_available; then GPU=amd; else GPU=cpu; fi ;;
esac
DC="docker compose"
case "$GPU" in
  nvidia) DC="docker compose -f docker-compose.yml -f docker-compose.nvidia.yml" ;;
  amd)    DC="docker compose -f docker-compose.yml -f docker-compose.amd.yml" ;;
esac
HONEYPOTS=(cowrie opencanary beelzebub galah)
SSH_PASS="Ibertex2026"   # la aceptan Cowrie y Beelzebub (Cowrie rechaza root/root)

running() { [ "$($DC ps --format '{{.State}}' "$1" 2>/dev/null)" = "running" ]; }
need_lab() {
  local s down=""
  for s in attacker ollama "${HONEYPOTS[@]}"; do running "$s" || down="$down $s"; done
  if [ -n "$down" ]; then
    fail "No están en marcha:$down. Usa primero la opción «Desplegar»."
    return 1
  fi
}
# COLOR y COLUMNS: los scripts del atacante ajustan colores y ancho de tablas a esta terminal
in_attacker() {
  local color=0 cols=110
  [ -t 1 ] && { color=1; cols=$(tput cols 2>/dev/null || echo 110); }
  $DC exec -T -e COLOR="$color" -e COLUMNS="$cols" attacker "$@"
}

# --------------------------------------------------------------- 1 requisitos
requisitos() {
  title "Requisitos del anfitrión"
  local bad=0
  if command -v docker >/dev/null; then ok "docker: $(docker --version | cut -d, -f1)"; else fail "docker no está instalado"; return 1; fi
  if docker info >/dev/null 2>&1; then ok "el servicio de Docker responde"
  else fail "Docker no responde (¿servicio parado o el usuario no está en el grupo docker?)"; return 1; fi

  local v; v=$($DC version --short 2>/dev/null | sed 's/^v//')
  if [ -z "$v" ]; then fail "docker compose v2 no está disponible"; bad=1
  elif [ "$(printf '%s\n2.17.0\n' "$v" | sort -V | head -1)" = "2.17.0" ]; then ok "docker compose $v"
  else fail "docker compose $v (se necesita 2.17 o superior)"; bad=1; fi

  local mem; mem=$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo 2>/dev/null)
  if [ "${mem:-0}" -ge 8 ]; then ok "RAM: ${mem} GB"; else warn "RAM: ${mem:-?} GB (se recomiendan 8 GB; el LLM irá lento o fallará)"; fi

  case "$GPU" in
    nvidia) ok "GPU NVIDIA: Ollama usará la GPU" ;;
    amd)    ok "GPU AMD (ROCm): Ollama usará la GPU con la imagen ollama/ollama:rocm" ;;
    cpu)    if command -v nvidia-smi >/dev/null 2>&1; then
              warn "hay GPU NVIDIA pero Docker no puede usarla (falta nvidia-container-toolkit): el LLM irá por CPU"
            elif lspci 2>/dev/null | grep -qiE "vga.*(amd|radeon)"; then
              warn "hay GPU AMD pero sin ROCm (/dev/kfd no existe): el LLM irá por CPU"
            else
              ok "sin GPU compatible: el LLM irá por CPU (más lento, pero funciona)"
            fi ;;
  esac

  local disk; disk=$(df -Pk . | awk 'NR==2 {printf "%d", $4/1024/1024}')
  if [ "${disk:-0}" -ge 10 ]; then ok "disco libre: ${disk} GB"; else warn "disco libre: ${disk:-?} GB (se recomiendan 10 GB)"; fi

  local port busy=""
  for port in 2222 2223 2121 8081 2224 8082 8083; do
    if command -v ss >/dev/null && ss -ltnH "sport = :$port" 2>/dev/null | grep -q .; then
      $DC ps -q 2>/dev/null | grep -q . || busy="$busy $port"
    fi
  done
  [ -z "$busy" ] && ok "puertos 2222 2223 2121 8081 2224 8082 8083 libres" || { fail "puertos ocupados:$busy"; bad=1; }

  local net
  for net in 172.25.0. 172.26.0.; do
    if ip route 2>/dev/null | grep -v "br-" | grep -q "^${net}"; then fail "la subred ${net}0/24 ya se usa en este equipo"; bad=1; fi
  done
  [ $bad -eq 0 ] && ok "subredes 172.25.0.0/24 y 172.26.0.0/24 sin conflictos"
  return $bad
}

# ---------------------------------------------------------------- 2 desplegar
desplegar() {
  title "Despliegue del laboratorio"
  requisitos || { fail "Corrige los requisitos antes de desplegar."; return 1; }
  mkdir -p logs results
  echo
  echo "La primera vez descarga imágenes, compila 4 imágenes y baja el modelo (~2 GB)."
  echo "Puede tardar entre 5 y 20 minutos según la conexión y el equipo."
  echo
  $DC up -d --build || { fail "docker compose up ha fallado"; return 1; }
  echo
  comprobar
}

# --------------------------------------------------------------- 3 comprobar
comprobar() {
  title "Comprobación del laboratorio"
  ./check.sh
}

# ---------------------------------------------------------------- 4 escanear
escanear() {
  title "Escaneo de la DMZ desde el atacante (nmap)"
  need_lab || return 1
  in_attacker /opt/ibertex/01_scan.sh
}

# ------------------------------------------------------------- 5 interactuar
interactuar() {
  title "Batería de interacciones (misma prueba contra cada honeypot)"
  need_lab || return 1
  echo "10 órdenes SSH contra Cowrie y Beelzebub y 6 rutas HTTP contra OpenCanary, Beelzebub y Galah."
  echo "Las respuestas del LLM tardan; puede llevar varios minutos."
  in_attacker /opt/ibertex/02_interact.sh
}

# ------------------------------------------------------------- 6 detecciones
detecciones() {
  title "Qué ha registrado cada honeypot"
  need_lab || return 1
  in_attacker python3 /opt/ibertex/03_detections.py
}

# ---------------------------------------------------------------- 7 recursos
recursos() {
  title "Consumo de recursos (docker stats)"
  need_lab || return 1
  local f ids
  f="stats_$(ts).json"
  mapfile -t ids < <($DC ps -q)
  # se escribe desde el contenedor atacante para no depender de los permisos de results/
  docker stats --no-stream --format '{{json .}}' "${ids[@]}" | in_attacker sh -c "cat > /results/$f"
  docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' "${ids[@]}"
  ok "guardado en results/$f"
}

# ----------------------------------------------------------------- 8 informe
informe() {
  title "Informe de resultados"
  need_lab || return 1
  in_attacker python3 /opt/ibertex/04_report.py
}

# ------------------------------------------------------------ 9 sesión manual
sesion() {
  need_lab || return 1
  while true; do
    title "Sesión manual desde el atacante"
    cat <<EOF
  1) Shell del atacante (Kali)
  2) SSH a Cowrie        (172.25.0.11:2222)
  3) SSH a Beelzebub     (172.25.0.13:22, responde el LLM)
  4) Telnet a Cowrie     (172.25.0.11:2223)
  5) Petición HTTP a Galah (ruta a elegir, responde el LLM)
  6) Petición HTTP a OpenCanary / Beelzebub
  0) Volver
EOF
    echo "  Contraseña SSH/Telnet para las pruebas: ${B}${SSH_PASS}${N}  (salir: exit, o Enter ~ .)"
    read -rp $'\nOpción: ' o
    case "$o" in
      1) $DC exec attacker bash ;;
      2) $DC exec attacker ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p 2222 root@172.25.0.11 ;;
      3) $DC exec attacker ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p 22 root@172.25.0.13 ;;
      4) $DC exec attacker telnet 172.25.0.11 2223 ;;
      5) read -rp "Ruta (por ejemplo /wp-admin/ o /api/v1/shipments?id=1): " p
         $DC exec attacker curl -s -i -m 120 "http://172.25.0.14:8080${p:-/}"; echo ;;
      6) read -rp "Destino [1] OpenCanary  [2] Beelzebub: " d
         read -rp "Ruta: " p
         [ "$d" = 2 ] && h=172.25.0.13 || h=172.25.0.12
         $DC exec attacker curl -s -i -m 30 "http://${h}${p:-/}"; echo ;;
      0) return ;;
    esac
  done
}

# ---------------------------------------------------------- 10 logs en vivo
logs_vivo() {
  need_lab || return 1
  title "Logs en vivo"
  echo "  1) Cowrie   2) OpenCanary   3) Beelzebub   4) Galah   5) Todos"
  read -rp $'\nOpción: ' o
  local s=""
  case "$o" in 1) s=cowrie ;; 2) s=opencanary ;; 3) s=beelzebub ;; 4) s=galah ;; 5) s="cowrie opencanary beelzebub galah" ;; *) return ;; esac
  echo "Ctrl+C para volver al menú."
  trap 'true' INT
  $DC logs -f --tail 20 $s
  trap - INT
}

# --------------------------------------------------------------- 11 agente IA
agente() {
  title "Agente de IA de pentesting (nivel de excelencia)"
  warn "En desarrollo: todavía no está integrado en el laboratorio."
}

# ------------------------------------------------------------------ 12 demo
demo() {
  title "Demostración completa"
  echo "Ejecuta en orden: comprobación, recursos, escaneo, interacciones, detecciones e informe."
  NONINTERACTIVE=1
  if ! running attacker; then desplegar || return 1; else comprobar; fi
  recursos && escanear && interactuar && detecciones && informe
  NONINTERACTIVE=0
  ok "Demostración terminada. Resultados en results/ (el informe es el informe_*.md más reciente)."
}

# --------------------------------------------------------------- 13 exportar
exportar() {
  title "Exportar evidencias"
  local f
  f="evidencias_$(ts).tar.gz"
  tar czf "$f" logs results 2>/dev/null && ok "creado $f (logs/ y results/)" || fail "no se pudo crear $f"
}

# ------------------------------------------------------------------ 14 parar
parar() {
  title "Parar el laboratorio"
  $DC down && ok "contenedores parados; logs/ y results/ se conservan"
}

# ------------------------------------------------------------------ 15 reset
reset_all() {
  title "Borrar todo"
  echo "Se eliminarán contenedores, redes, el modelo descargado, logs/ y results/."
  read -rp "Escribe BORRAR para confirmar: " c
  [ "$c" = "BORRAR" ] || { warn "cancelado"; return; }
  $DC down -v --remove-orphans
  # los ficheros los crean los contenedores (root): se borran desde un contenedor
  docker run --rm -v "$PWD":/w busybox:1.36 rm -rf /w/logs /w/results
  ok "laboratorio eliminado; el próximo despliegue empieza de cero"
}

ayuda() { sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; }

# -------------------------------------------------------------------- menú
menu() {
  while true; do
    clear 2>/dev/null || true
    local st="${R}parado${N}"; running attacker && st="${G}en marcha${N}"
    local hw="CPU"; [ "$GPU" = nvidia ] && hw="GPU NVIDIA"; [ "$GPU" = amd ] && hw="GPU AMD (ROCm)"
    cat <<EOF
${B}${C}
  ╔══════════════════════════════════════════════════════════╗
  ║   Ibertex · T7 Honeypots y deception con IA              ║
  ╚══════════════════════════════════════════════════════════╝${N}
  Estado del laboratorio: ${st}    ·    LLM en: ${hw}

  ${B}Laboratorio${N}
   1) Comprobar requisitos del equipo
   2) Desplegar laboratorio
   3) Comprobar que todo funciona

  ${B}Pruebas${N}
   4) Escaneo de la DMZ con nmap
   5) Batería de interacciones (comparativa de honeypots)
   6) Qué ha registrado cada honeypot
   7) Consumo de recursos
   8) Generar informe de resultados
   9) Sesión manual (SSH, Telnet, HTTP)
  10) Ver logs en vivo
  11) Agente de IA de pentesting  ${Y}(en desarrollo)${N}

  ${B}Todo de una vez${N}
  12) Demostración completa (3 → 7 → 4 → 5 → 6 → 8)

  ${B}Gestión${N}
  13) Exportar evidencias (.tar.gz)
  14) Parar laboratorio
  15) Borrar todo
   0) Salir
EOF
    read -rp $'\n  Opción: ' o
    case "$o" in
      1) requisitos; pause ;;  2) desplegar; pause ;;   3) comprobar; pause ;;
      4) escanear; pause ;;    5) interactuar; pause ;; 6) detecciones; pause ;;
      7) recursos; pause ;;    8) informe; pause ;;     9) sesion ;;
      10) logs_vivo ;;         11) agente; pause ;;     12) demo; pause ;;
      13) exportar; pause ;;   14) parar; pause ;;      15) reset_all; pause ;;
      0|q|Q) exit 0 ;;
    esac
  done
}

case "${1:-}" in
  "")          menu ;;
  requisitos)  requisitos ;;
  desplegar)   desplegar ;;
  comprobar)   comprobar ;;
  escanear)    escanear ;;
  interactuar) interactuar ;;
  detecciones) detecciones ;;
  recursos)    recursos ;;
  informe)     informe ;;
  demo)        demo ;;
  exportar)    exportar ;;
  parar)       parar ;;
  reset)       reset_all ;;
  ayuda|-h|--help) ayuda ;;
  *) echo "Orden desconocida: $1"; ayuda; exit 1 ;;
esac
