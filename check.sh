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
docker compose exec -T ollama ollama list 2>/dev/null | grep -q "${LLM_MODEL:-qwen2.5:3b}" \
  && ok "modelo ${LLM_MODEL:-qwen2.5:3b} descargado" || ko "modelo ${LLM_MODEL:-qwen2.5:3b} no encontrado"

echo "== Respuesta de Galah generada por el LLM (puede tardar)"
docker compose exec -T attacker curl -s -m 120 -o /dev/null -w '%{http_code}' http://172.25.0.14:8080/ 2>/dev/null | grep -q '^[2-5]' \
  && ok "Galah responde" || ko "Galah no responde"

echo "== Logs escritos en el anfitrión"
for d in cowrie opencanary beelzebub galah; do
  [ -n "$(ls -A "logs/$d" 2>/dev/null)" ] && ok "logs/$d" || ko "logs/$d vacío"
done

echo
[ $fail -eq 0 ] && echo "Laboratorio OK" || { echo "Hay fallos: revisad 'docker compose logs <servicio>'"; exit 1; }
