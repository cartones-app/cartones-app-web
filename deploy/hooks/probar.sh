#!/usr/bin/env bash
# Humo público de punta a punta (Cloudflare, túnel, nginx, frontend) y purga de la caché de Cloudflare.
# Lee del entorno de la app: HEALTH_URL (si no, NEXTAUTH_URL) y, para purgar, CF_ZONE_ID y CF_CACHE_TOKEN.
set -euo pipefail

# Como Compose: sin las comillas que rodean el valor.
valor() {
  local v
  v="$(sed -n "s/^$1=//p" "$SECRETS_DIR/app.env" | tail -n 1)"
  v="${v%$'\r'}"
  if [[ "$v" =~ ^\"(.*)\"$ || "$v" =~ ^\'(.*)\'$ ]]; then v="${BASH_REMATCH[1]}"; fi
  printf '%s' "$v"
}

url="$(valor HEALTH_URL)"
[ -n "$url" ] || url="$(valor NEXTAUTH_URL)"
[ -n "$url" ] || { echo "falta HEALTH_URL o NEXTAUTH_URL en el entorno de la app" >&2; exit 1; }
"$BIN_DIR/esperar-http.sh" "$url" "${HUMO_INTENTOS:-12}" "${HUMO_PAUSA:-10}"

zona="$(valor CF_ZONE_ID)"
token="$(valor CF_CACHE_TOKEN)"
if [ -z "$zona" ] || [ -z "$token" ]; then
  echo "aviso: sin CF_ZONE_ID y CF_CACHE_TOKEN en el entorno: no se purga la caché de Cloudflare"
  exit 0
fi

host="${url#*://}"
host="${host%%[/:]*}"
# el token entra por stdin para que no quede en la lista de procesos
respuesta="$(curl -s --max-time 15 -w '\n%{http_code}' -X POST --config - "https://api.cloudflare.com/client/v4/zones/$zona/purge_cache" \
  -H 'Content-Type: application/json' --data "{\"hosts\":[\"$host\"]}" <<< "header = \"Authorization: Bearer $token\"" || true)"
codigo="$(tail -n 1 <<< "$respuesta")"
# con el despliegue ya sano, una purga fallida avisa pero no lo revierte
if [ "$codigo" != 200 ]; then
  echo "aviso: la purga de Cloudflare falló (HTTP $codigo): la caché puede quedar vieja" >&2
  exit 0
fi
echo "caché de Cloudflare purgada para $host"
