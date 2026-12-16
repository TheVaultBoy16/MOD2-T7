#!/usr/bin/env bash
# Comprueba que el laboratorio está levantado y que cada honeypot responde.
# Solo necesita Docker: todas las pruebas se hacen desde el contenedor atacante.
# Uso: ./check.sh
set -uo pipefail

fail=0
ok()   { printf '  [OK]   %s\n' "$1"; }
ko()   { printf '  [FAIL] %s\n' "$1"; fail=1; }

echo "== Contenedores"
for s in ollama cowrie opencanary beelzebub galah attacker; do
  state=$(docker compose ps --format '{{.State}}' "$s" 2>/dev/null)
  [ "$state" = "running" ] && ok "$s" || ko "$s (estado: ${state:-no existe})"
done
for s in init-perms ollama-init; do
  code=$(docker compose ps -a --format '{{.ExitCode}}' "$s" 2>/dev/null)
  [ "$code" = "0" ] && ok "$s terminó bien" || ko "$s (exit: ${code:-?})"
done

echo "== Puertos en la DMZ (desde el atacante)"
while read -r name ip port; do
  # </dev/null: sin esto, "docker compose exec" se come la lista del bucle
  docker compose exec -T attacker nc -z -w 3 "$ip" "$port" </dev/null >/dev/null 2>&1 \
    && ok "$name $ip:$port" || ko "$name $ip:$port"
done <<'LIST'
cowrie-ssh      172.25.0.11 2222
cowrie-telnet   172.25.0.11 2223
opencanary-ftp  172.25.0.12 21
opencanary-http 172.25.0.12 80
beelzebub-ssh   172.25.0.13 22
beelzebub-http  172.25.0.13 80
galah-http      172.25.0.14 8080
LIST

echo "== Modelo LLM"
models=$(docker compose exec -T ollama ollama list 2>/dev/null </dev/null)
echo "$models" | grep -q "ibertex-llm" \
  && ok "modelo ibertex-llm (qwen2.5:3b con límites) creado" || ko "modelo ibertex-llm no encontrado"
echo "$models" | grep -q "^qwen2.5:3b" \
  && ko "sigue disponible qwen2.5:3b sin límites (redesplegad con ./lab.sh desplegar)" || ok "solo está disponible el modelo con límites"

echo "== Configuración aplicada"
# Cada contenedor lleva la huella de su configuración (etiqueta ibertex.config-hash);
# si no coincide con la del repo, el contenedor arrancó con una configuración vieja.
cfg_hash() { cat "$@" 2>/dev/null | sha256sum | cut -c1-12; }
check_cfg() {
  local name=$1 want=$2 got
  got=$(docker inspect "$name" --format '{{index .Config.Labels "ibertex.config-hash"}}' 2>/dev/null)
  if [ -z "$got" ]; then ok "$name (desplegado sin lab.sh: no se puede comprobar)"
  elif [ "$got" = "$want" ]; then ok "$name usa la configuración actual"
  else ko "$name arrancó con una configuración antigua: ./lab.sh desplegar"; fi
}
check_cfg ibertex-beelzebub "$(cfg_hash beelzebub/configurations/beelzebub.yaml beelzebub/configurations/services/*.yaml)"
check_cfg ibertex-galah "$(cfg_hash config/galah/config-lab.yaml)"
check_cfg ibertex-opencanary "$(cfg_hash config/opencanary.conf)"

# Primero se carga el modelo, sin límite corto: la primera vez puede tardar varios
# minutos (en GPU recientes el driver compila el código de la gráfica). Así los 120 s
# de la prueba de Galah miden solo la respuesta.
echo "== Carga del modelo en memoria"
tmp=$(mktemp)
timeout 600 docker compose exec -T ollama ollama run ibertex-llm "ok" </dev/null >/dev/null 2>"$tmp" &
pid=$!
t0=$(date +%s)
while kill -0 "$pid" 2>/dev/null; do
  printf '\r  cargando el modelo... %3d s (la primera vez puede tardar varios minutos)' "$(( $(date +%s) - t0 ))"
  sleep 1
done
if wait "$pid"; then rc=0; else rc=1; fi
secs=$(( $(date +%s) - t0 ))
printf '\r%*s\r' 80 ''
if [ $rc -eq 0 ]; then ok "modelo cargado (${secs} s)"; else ko "no se pudo cargar el modelo tras ${secs} s: $(tail -1 "$tmp")"; fi
rm -f "$tmp"
proc=$(docker compose exec -T ollama ollama ps 2>/dev/null </dev/null | grep -oE '[0-9]+%(/[0-9]+%)? (GPU|CPU|CPU/GPU)' | head -1)
[ -n "$proc" ] && printf '  [INFO] el modelo se ejecuta en: %s\n' "$proc"

echo "== Respuesta de Galah generada por el LLM"
tmp=$(mktemp)
docker compose exec -T attacker curl -s -m 120 -o /dev/null -w '%{http_code}' http://172.25.0.14:8080/ \
  </dev/null >"$tmp" 2>/dev/null &
pid=$!
t0=$(date +%s)
while kill -0 "$pid" 2>/dev/null; do
  printf '\r  esperando a Galah... %3d s' "$(( $(date +%s) - t0 ))"
  sleep 1
done
wait "$pid"
secs=$(( $(date +%s) - t0 ))
printf '\r%*s\r' 40 ''
if grep -q '^[2-5]' "$tmp"; then ok "Galah responde (${secs} s)"; else ko "Galah no responde tras ${secs} s"; fi
rm -f "$tmp"

echo "== Logs escritos en el anfitrión"
for d in cowrie opencanary beelzebub galah; do
  [ -n "$(ls -A "logs/$d" 2>/dev/null)" ] && ok "logs/$d" || ko "logs/$d vacío"
done

echo
[ $fail -eq 0 ] && echo "Laboratorio OK" || { echo "Hay fallos: revisad 'docker compose logs <servicio>'"; exit 1; }
