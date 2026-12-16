#!/usr/bin/env bash
# =============================================================================
#  Ibertex · T7 Honeypots y deception con IA — menú del laboratorio
#
#  Uso interactivo:      ./lab.sh
#  Uso directo:          ./lab.sh <orden>
#     requisitos | desplegar | comprobar | escanear | interactuar | detecciones
#     recursos | informe | variabilidad | demo | exportar | parar | reset | ayuda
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
ts()    { date -u +%Y%m%d_%H%M%S; }   # UTC, igual que los ficheros que crean los contenedores

# ------------------------------------------------------- acelerador del LLM
# La elección (nvidia / amd / cpu) se guarda en .lab.env y se puede forzar con
# LAB_GPU=nvidia|amd|cpu. Sin elección guardada: auto (GPU si Docker ya puede
# usarla, si no CPU). La opción «Desplegar» pregunta y guarda la elección.
if [ -z "${LAB_GPU:-}" ] && [ -f .lab.env ]; then . ./.lab.env; fi
nvidia_available() { docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia; }
amd_available()    { [ -e /dev/kfd ] && [ -d /dev/dri ]; }
set_dc() {
  case "$GPU" in
    nvidia) DC="docker compose -f docker-compose.yml -f docker-compose.nvidia.yml" ;;
    amd)    DC="docker compose -f docker-compose.yml -f docker-compose.amd.yml" ;;
    *)      GPU=cpu; DC="docker compose" ;;
  esac
}
case "${LAB_GPU:-auto}" in
  nvidia|1) GPU=nvidia ;;
  amd)      GPU=amd ;;
  cpu|0)    GPU=cpu ;;
  *)        if nvidia_available; then GPU=nvidia; elif amd_available; then GPU=amd; else GPU=cpu; fi ;;
esac
set_dc
# Mismas imágenes (fijadas por digest) que en docker-compose.yml
BUSYBOX_IMG="busybox@sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662"   # busybox:1.36
OLLAMA_IMG="ollama/ollama@sha256:8079c3b9ed3c128e1eb2f5f59157f5ad895b7050eb8a9fcd4c06f496b282c3fd"   # ollama/ollama
gpu_label() { case "$GPU" in nvidia) echo "GPU NVIDIA" ;; amd) echo "GPU AMD (ROCm)" ;; *) echo "CPU" ;; esac; }

# Fabricante de la gráfica: nvidia | amd | intel | none
detect_vendor() {
  if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then echo nvidia; return; fi
  local v l
  for v in /sys/class/drm/card*/device/vendor; do
    [ -r "$v" ] || continue
    case "$(cat "$v")" in 0x10de) echo nvidia; return ;; 0x1002) echo amd; return ;; esac
  done
  if command -v lspci >/dev/null 2>&1; then
    l=$(lspci 2>/dev/null | grep -iE "vga|3d|display")
    if echo "$l" | grep -qi nvidia; then echo nvidia; return; fi
    if echo "$l" | grep -qiE "amd|ati|radeon"; then echo amd; return; fi
    if echo "$l" | grep -qi intel; then echo intel; return; fi
  fi
  echo none
}

restart_docker() {
  if [ -d /run/systemd/system ]; then sudo systemctl restart docker; else sudo service docker restart; fi
}

# Instala nvidia-container-toolkit y lo registra en Docker (necesita sudo).
install_nvidia_toolkit() {
  local repo="https://nvidia.github.io/libnvidia-container"
  if command -v apt-get >/dev/null; then
    sudo apt-get update -qq && sudo apt-get install -y -qq curl gnupg >/dev/null || return 1
    curl -fsSL "$repo/gpgkey" | sudo gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg || return 1
    curl -fsSL "$repo/stable/deb/nvidia-container-toolkit.list" \
      | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
      | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null || return 1
    sudo apt-get update -qq && sudo apt-get install -y nvidia-container-toolkit || return 1
  elif command -v dnf >/dev/null; then
    curl -fsSL "$repo/stable/rpm/nvidia-container-toolkit.repo" | sudo tee /etc/yum.repos.d/nvidia-container-toolkit.repo >/dev/null || return 1
    sudo dnf install -y nvidia-container-toolkit || return 1
  elif command -v zypper >/dev/null; then
    sudo zypper --non-interactive ar "$repo/stable/rpm/nvidia-container-toolkit.repo" 2>/dev/null
    sudo zypper --non-interactive --gpg-auto-import-keys install nvidia-container-toolkit || return 1
  elif command -v pacman >/dev/null; then
    sudo pacman -S --noconfirm --needed nvidia-container-toolkit || return 1
  else
    fail "gestor de paquetes no reconocido: instala nvidia-container-toolkit a mano"
    return 1
  fi
  sudo nvidia-ctk runtime configure --runtime=docker && restart_docker
}

save_choice() {
  set_dc
  echo "LAB_GPU=$GPU" > .lab.env
  ok "La IA usará: $(gpu_label) (guardado en .lab.env)"
}
use_cpu() { warn "Se usará CPU."; GPU=cpu; save_choice; }

# Pregunta GPU o CPU, prepara lo necesario y guarda la elección.
elegir_acelerador() {
  local c v
  title "Acelerador para la IA (Ollama)"
  if [ -f .lab.env ]; then
    echo "  Elección guardada: $(gpu_label)"
    read -rp "  ¿Cambiarla? [s/N]: " c
    [[ "$c" =~ ^[sS] ]] || return 0
  fi
  echo "  Beelzebub y Galah generan sus respuestas con un LLM local."
  echo "    1) GPU  ${G}(recomendado)${N}: ~1-2 s por respuesta"
  echo "    2) CPU: 5-60 s por respuesta; funciona en cualquier equipo"
  read -rp "  Opción [1]: " c
  if [ "${c:-1}" = 2 ]; then GPU=cpu; save_choice; return 0; fi

  v=$(detect_vendor)
  case "$v" in
    nvidia) ok "GPU detectada: NVIDIA" ;;
    amd)    ok "GPU detectada: AMD" ;;
    intel)  warn "GPU detectada: Intel. Ollama no la acelera dentro de Docker."; use_cpu; return 0 ;;
    *)      warn "No he podido detectar la gráfica."
            read -rp "  ¿Qué gráfica tiene el equipo? [1] NVIDIA  [2] AMD  [3] Otra o ninguna: " c
            case "$c" in 1) v=nvidia ;; 2) v=amd ;; *) use_cpu; return 0 ;; esac ;;
  esac

  if [ "$v" = nvidia ]; then
    if ! command -v nvidia-smi >/dev/null 2>&1 || ! nvidia-smi -L >/dev/null 2>&1; then
      fail "Falta el driver de NVIDIA (nvidia-smi no funciona)."
      echo "         Instálalo con el método de tu distribución y reinicia; en WSL, actualiza el driver en Windows."
      use_cpu; return 0
    fi
    if ! nvidia_available; then
      warn "Docker todavía no puede usar la GPU: falta nvidia-container-toolkit."
      read -rp "  ¿Instalarlo ahora? Pedirá la contraseña de sudo [S/n]: " c
      if [[ "${c:-s}" =~ ^[sS] ]]; then
        install_nvidia_toolkit || { fail "la instalación ha fallado"; use_cpu; return 0; }
      else
        use_cpu; return 0
      fi
    fi
    if ! docker image inspect "$OLLAMA_IMG" >/dev/null 2>&1; then
      echo "  Descargando la imagen de Ollama (varios GB, solo la primera vez)..."
      docker pull "$OLLAMA_IMG" || { fail "no se pudo descargar la imagen de Ollama"; use_cpu; return 0; }
    fi
    echo "  Comprobando que un contenedor ve la GPU..."
    if docker run --rm --gpus all --entrypoint nvidia-smi "$OLLAMA_IMG" -L 2>/dev/null | grep -q GPU; then
      ok "Docker ve la GPU NVIDIA"; GPU=nvidia
    else
      fail "Docker no consigue usar la GPU"; use_cpu; return 0
    fi
  else
    if amd_available; then
      ok "/dev/kfd presente: la imagen ollama/ollama:rocm ya trae ROCm, no hay que instalar nada"
      GPU=amd
    else
      fail "No existe /dev/kfd: el driver amdgpu no expone ROCm (en WSL, ROCm no funciona con Docker)."
      echo "         En Linux nativo suele bastar con un kernel reciente: https://rocm.docs.amd.com/"
      use_cpu; return 0
    fi
  fi
  save_choice
}

# Huella de la configuración que se monta en cada contenedor. Compose no recrea un
# contenedor cuando cambia un fichero montado; con esta etiqueta sí lo hace.
cfg_hash() { cat "$@" 2>/dev/null | sha256sum | cut -c1-12; }
CFG_HASH_BEELZEBUB=$(cfg_hash beelzebub/configurations/beelzebub.yaml beelzebub/configurations/services/*.yaml)
CFG_HASH_GALAH=$(cfg_hash config/galah/config-lab.yaml)
CFG_HASH_OPENCANARY=$(cfg_hash config/opencanary.conf)
CFG_HASH_OLLAMA=$(cfg_hash config/ollama/Modelfile)
export CFG_HASH_BEELZEBUB CFG_HASH_GALAH CFG_HASH_OPENCANARY CFG_HASH_OLLAMA
# Perfil de Cowrie: ibertex (por defecto) o fabrica (configuración de origen, para comparar)
LAB_COWRIE=${LAB_COWRIE:-ibertex}
if [ "$LAB_COWRIE" = fabrica ]; then export COWRIE_HOSTNAME=svr04 COWRIE_FS=""; fi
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
  local tmax=120; [ "$GPU" = cpu ] && tmax=300
  $DC exec -T -e COLOR="$color" -e COLUMNS="$cols" -e INTERACT_TIMEOUT="$tmax" attacker "$@"
}

# ------------------------------------------------ instalación de Docker y Compose
interactive() { [ -t 0 ] && [ "${NONINTERACTIVE:-0}" = 0 ]; }
ask_yes() { local c; interactive || return 1; read -rp "  $1 [S/n]: " c; [[ "${c:-s}" =~ ^[sS] ]]; }
start_docker() {
  if [ -d /run/systemd/system ]; then sudo systemctl enable --now docker; else sudo service docker start; fi
}

# Docker Engine con el script oficial (Ubuntu, Debian, Fedora, CentOS/RHEL, Raspbian...).
install_docker() {
  command -v curl >/dev/null || {
    if command -v apt-get >/dev/null; then sudo apt-get update -qq && sudo apt-get install -y -qq curl
    elif command -v dnf >/dev/null; then sudo dnf install -y curl
    else fail "instala curl y vuelve a intentarlo"; return 1; fi
  }
  if command -v pacman >/dev/null; then
    sudo pacman -S --noconfirm --needed docker docker-compose docker-buildx || return 1
  elif command -v zypper >/dev/null; then
    sudo zypper --non-interactive install docker docker-compose docker-buildx || return 1
  else
    curl -fsSL https://get.docker.com | sudo sh || return 1
  fi
  start_docker
  sudo usermod -aG docker "$USER"
}

# Plugin de Compose v2: primero el paquete de la distribución y, si no hay, el binario oficial.
COMPOSE_FALLBACK=v2.32.4
install_compose() {
  if command -v apt-get >/dev/null; then
    sudo apt-get update -qq
    sudo apt-get install -y -qq docker-compose-plugin 2>/dev/null || sudo apt-get install -y -qq docker-compose-v2 2>/dev/null
  elif command -v dnf >/dev/null; then sudo dnf install -y docker-compose-plugin 2>/dev/null
  elif command -v pacman >/dev/null; then sudo pacman -S --noconfirm --needed docker-compose
  elif command -v zypper >/dev/null; then sudo zypper --non-interactive install docker-compose
  fi
  docker compose version >/dev/null 2>&1 && return 0
  local arch; case "$(uname -m)" in x86_64) arch=x86_64 ;; aarch64|arm64) arch=aarch64 ;; *) fail "arquitectura $(uname -m) no soportada"; return 1 ;; esac
  echo "  Instalando el binario oficial de Compose $COMPOSE_FALLBACK..."
  sudo mkdir -p /usr/local/lib/docker/cli-plugins &&
  sudo curl -fsSL "https://github.com/docker/compose/releases/download/$COMPOSE_FALLBACK/docker-compose-linux-$arch" \
       -o /usr/local/lib/docker/cli-plugins/docker-compose &&
  sudo chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
}

# --------------------------------------------------------------- 1 requisitos
requisitos() {
  title "Requisitos del anfitrión"
  local bad=0
  if ! command -v docker >/dev/null; then
    fail "docker no está instalado"
    if ask_yes "¿Instalar Docker Engine ahora? Pedirá la contraseña de sudo"; then
      install_docker || { fail "la instalación de Docker ha fallado"; return 1; }
    else return 1; fi
  fi
  ok "docker: $(docker --version | cut -d, -f1)"
  if ! docker info >/dev/null 2>&1; then
    if ! sudo -n true 2>/dev/null && ! interactive; then fail "Docker no responde"; return 1; fi
    if sudo docker info >/dev/null 2>&1; then
      if ! id -nG "$USER" | grep -qw docker; then
        fail "tu usuario no está en el grupo docker"
        ask_yes "¿Añadirlo ahora?" && sudo usermod -aG docker "$USER"
      else
        fail "tu usuario ya está en el grupo docker, pero esta terminal aún no lo sabe"
      fi
      echo "         Ejecuta ${B}newgrp docker${N} (o abre otra terminal) y vuelve a lanzar ./lab.sh"
      return 1
    fi
    fail "el servicio de Docker está parado"
    if ask_yes "¿Arrancarlo ahora?"; then start_docker; sleep 2; fi
    docker info >/dev/null 2>&1 || sudo docker info >/dev/null 2>&1 || { fail "Docker sigue sin responder"; return 1; }
    docker info >/dev/null 2>&1 || { echo "         Ejecuta ${B}newgrp docker${N} y vuelve a lanzar ./lab.sh"; return 1; }
  fi
  ok "el servicio de Docker responde"

  local v; v=$($DC version --short 2>/dev/null | sed 's/^v//')
  if [ -z "$v" ] || [ "$(printf '%s\n2.17.0\n' "$v" | sort -V | head -1)" != "2.17.0" ]; then
    fail "docker compose v2.17 o superior no está disponible${v:+ (hay $v)}"
    if ask_yes "¿Instalar el plugin de Compose ahora? Pedirá la contraseña de sudo"; then
      install_compose || fail "la instalación de Compose ha fallado"
      v=$($DC version --short 2>/dev/null | sed 's/^v//')
    fi
  fi
  if [ -z "$v" ]; then bad=1
  elif [ "$(printf '%s\n2.17.0\n' "$v" | sort -V | head -1)" = "2.17.0" ]; then ok "docker compose $v"
  else bad=1; fi

  local mem; mem=$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo 2>/dev/null)
  if [ "${mem:-0}" -ge 8 ]; then ok "RAM: ${mem} GB"; else warn "RAM: ${mem:-?} GB (se recomiendan 8 GB; el LLM irá lento o fallará)"; fi

  case "$GPU" in
    nvidia|amd) ok "IA en $(gpu_label)" ;;
    *) local gv; gv=$(detect_vendor)
       if [ "$gv" = nvidia ] || [ "$gv" = amd ]; then
         warn "IA en CPU aunque hay GPU ${gv^^}: elígela en «Desplegar» para acelerar el LLM"
       else
         ok "IA en CPU (no hay GPU NVIDIA ni AMD)"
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
  if [ -t 0 ] && [ "${NONINTERACTIVE:-0}" = 0 ]; then elegir_acelerador; fi
  echo; echo "  IA en: $(gpu_label)"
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
# Galah guarda cada respuesta 24 h (clave: puerto + URL). Para medir al LLM y no a
# la caché, se vacía antes de la batería: se para Galah, se borra cache.db y se arranca.
vaciar_cache_galah() {
  $DC stop galah >/dev/null 2>&1
  docker run --rm -v "$PWD/logs/galah":/g "$BUSYBOX_IMG" rm -f /g/cache.db
  $DC start galah >/dev/null 2>&1
  sleep 2
  ok "caché de Galah vaciada"
}

# Carga el modelo en memoria antes de medir, para que la primera prueba no pague la carga
precargar_modelo() {
  local pid t0 secs
  timeout 600 $DC exec -T ollama ollama run ibertex-llm "ok" >/dev/null 2>&1 </dev/null &
  pid=$!; t0=$(date +%s)
  while kill -0 "$pid" 2>/dev/null; do
    printf '\r  Cargando el modelo en memoria... %3d s' "$(( $(date +%s) - t0 ))"; sleep 1
  done
  secs=$(( $(date +%s) - t0 )); printf '\r%*s\r' 50 ''
  if wait "$pid"; then ok "modelo cargado (${secs} s)"
  else warn "no se pudo precargar el modelo; la primera prueba tardará más"; fi
}

interactuar() {
  title "Batería de interacciones (misma prueba contra cada honeypot)"
  need_lab || return 1
  local c=s
  if [ -t 0 ] && [ "${NONINTERACTIVE:-0}" = 0 ]; then
    read -rp "  ¿Vaciar la caché de Galah para medir el LLM y no la caché? [S/n]: " c
  fi
  [[ "${c:-s}" =~ ^[sS] ]] && vaciar_cache_galah
  precargar_modelo
  echo "10 órdenes SSH contra Cowrie y Beelzebub y 6 rutas HTTP contra OpenCanary, Beelzebub y Galah."
  echo "Las respuestas del LLM tardan; puede llevar varios minutos."
  in_attacker /opt/ibertex/02_interact.sh
}

# ------------------------------------------------------------- 6 detecciones
detecciones() {
  echo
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
  echo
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

# ------------------------------------------------------------ 11 variabilidad
variabilidad() {
  title "Variabilidad del LLM: misma batería varias veces"
  need_lab || return 1
  local n=${VAR_RUNS:-3} i
  if [ -t 0 ] && [ "${NONINTERACTIVE:-0}" = 0 ]; then
    read -rp "  ¿Cuántas ejecuciones? [3]: " n; n=${n:-3}
  fi
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 2 ] || { fail "hacen falta al menos 2 ejecuciones"; return 1; }
  for i in $(seq 1 "$n"); do
    title "Ejecución $i de $n"
    vaciar_cache_galah
    precargar_modelo
    in_attacker /opt/ibertex/02_interact.sh || return 1
    sleep 1   # nombres de carpeta distintos (llevan la hora con segundos)
  done
  in_attacker python3 /opt/ibertex/05_variability.py --last "$n"
}

# ------------------------------------------- excelencia: agente de pentesting
agente() {
  title "Excelencia: agente de pentesting con LLM (opcional)"
  need_lab || return 1
  local MODELO="${AGENT_MODEL:-qwen2.5:7b}"
  echo "  Un agente con el modelo ${B}${MODELO}${N} reconoce la DMZ y decide sus"
  echo "  acciones (escaneo, SSH, HTTP) contra los honeypots. Medimos si detecta"
  echo "  que son trampas, cuántos pasos da y qué registran de él."
  echo
  warn "Requisitos: una GPU con 8 GB o más. La primera vez descarga el modelo (~4,7 GB)."
  warn "Mientras corre, el modelo de los honeypots (3b) se moverá a CPU y irá más lento:"
  warn "no mezcles esta prueba con las medidas de latencia del notable."
  echo
  ask_yes "¿Lanzar el agente ahora?" || { echo "  Cancelado."; return 0; }

  echo "  Descargando/activando el modelo ${MODELO}..."
  $DC exec -T ollama ollama pull "$MODELO" || { fail "no se pudo descargar $MODELO"; return 1; }

  echo "  Lanzando el agente (hasta ${AGENT_MAX_STEPS:-12} pasos)..."
  AGENT_MODEL="$MODELO" $DC --profile excelencia run --rm \
    -e COLOR="$([ -t 1 ] && echo 1 || echo 0)" pentester || { fail "el agente terminó con error"; return 1; }

  echo
  echo "  ${B}Qué registraron los honeypots de este agente (172.25.0.101):${N}"
  local d hits
  for d in cowrie opencanary beelzebub galah; do
    hits=$(grep -rho "172.25.0.101" "logs/$d" 2>/dev/null | wc -l | tr -d " ")
    printf "    %-12s %s eventos\n" "$d" "${hits:-0}"
  done
  echo
  ok "Sesión terminada. Transcripción y resumen en el results/agente_* más reciente."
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
  docker run --rm -v "$PWD":/w "$BUSYBOX_IMG" rm -rf /w/logs /w/results
  ok "laboratorio eliminado; el próximo despliegue empieza de cero"
}

ayuda() { sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; }

# -------------------------------------------------------------------- menú
menu() {
  while true; do
    clear 2>/dev/null || true
    local st="${R}parado${N}"; running attacker && st="${G}en marcha${N}"
    local hw; hw=$(gpu_label)
    cat <<EOF
${B}${C}
  ╔══════════════════════════════════════════════════════════╗
  ║   Ibertex · T7 Honeypots y deception con IA              ║
  ╚══════════════════════════════════════════════════════════╝${N}
  Estado del laboratorio: ${st}    ·    LLM en: ${hw}    ·    Cowrie: ${LAB_COWRIE}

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
  11) Variabilidad del LLM (repite la batería y compara)

  ${B}Todo de una vez${N}
  12) Demostración completa (3 → 7 → 4 → 5 → 6 → 8)

  ${B}Excelencia (opcional, GPU potente)${N}
  16) Agente de pentesting con LLM contra los honeypots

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
      10) logs_vivo ;;         11) variabilidad; pause ;; 12) demo; pause ;;
      16) agente; pause ;;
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
  variabilidad) variabilidad ;;
  agente)      agente ;;
  demo)        demo ;;
  exportar)    exportar ;;
  parar)       parar ;;
  reset)       reset_all ;;
  ayuda|-h|--help) ayuda ;;
  *) echo "Orden desconocida: $1"; ayuda; exit 1 ;;
esac
