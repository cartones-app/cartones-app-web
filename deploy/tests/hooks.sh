#!/usr/bin/env bash
# Pruebas de probar.sh con curl y esperar-http.sh de utilería.
set -uo pipefail

hook="$(cd "$(dirname "$0")/../hooks" && pwd)/probar.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/secretos"
cat > "$tmp/bin/esperar-http.sh" <<'FAKE'
#!/usr/bin/env bash
echo "esperar-http $*" >> "$LLAMADAS"
[ "${HUMO_FALLA:-}" != 1 ]
FAKE
cat > "$tmp/bin/curl" <<'FAKE'
#!/usr/bin/env bash
echo "curl $*" >> "$LLAMADAS"
cat >> "$STDIN" 2> /dev/null
printf '{"success":true}\n%s' "${CODIGO_PURGA:-200}"
FAKE
chmod +x "$tmp/bin/esperar-http.sh" "$tmp/bin/curl"
export LLAMADAS="$tmp/llamadas" STDIN="$tmp/stdin" SECRETS_DIR="$tmp/secretos" BIN_DIR="$tmp/bin" HUMO_INTENTOS=2 HUMO_PAUSA=0
fallos=0
codigo=0

fallo() { echo "FALLA: $1"; fallos=$((fallos + 1)); }
correr() { : > "$LLAMADAS"; : > "$STDIN"; PATH="$tmp/bin:$PATH" "$hook" > "$tmp/salida" 2>&1; codigo=$?; }

printf 'NEXTAUTH_URL=https://web.ejemplo.org\nAUTH_SECRET=nada\n' > "$SECRETS_DIR/app.env"
correr
[ "$codigo" -eq 0 ] || fallo "sin claves de Cloudflare sale bien (salió con $codigo)"
grep -q 'esperar-http https://web.ejemplo.org 2 0' "$LLAMADAS" || fallo "el humo no usó NEXTAUTH_URL ni los intentos: $(cat "$LLAMADAS")"
grep -q 'purge_cache' "$LLAMADAS" && fallo "sin claves no debe purgar"
grep -q 'no se purga' "$tmp/salida" || fallo "no avisó que no purgó"

printf 'NEXTAUTH_URL=https://web.ejemplo.org\nHEALTH_URL=https://salud.ejemplo.org/estado\nCF_ZONE_ID=zona123\nCF_CACHE_TOKEN=token-secreto-xyz\n' > "$SECRETS_DIR/app.env"
correr
[ "$codigo" -eq 0 ] || fallo "con claves sale bien (salió con $codigo)"
grep -q 'esperar-http https://salud.ejemplo.org/estado' "$LLAMADAS" || fallo "HEALTH_URL debe tener prioridad"
grep -q 'zones/zona123/purge_cache' "$LLAMADAS" || fallo "no purgó la zona indicada"
grep -q -- '--max-time 15' <<< "$(grep purge_cache "$LLAMADAS")" || fallo "la purga necesita --max-time"
grep -q 'token-secreto-xyz' "$LLAMADAS" && fallo "el token aparece en los argumentos de curl"
grep -q 'Bearer token-secreto-xyz' "$STDIN" || fallo "el token no llegó por stdin"
grep -q '"hosts":\["salud.ejemplo.org"\]' "$LLAMADAS" || fallo "no purgó el host de la URL: $(grep purge "$LLAMADAS")"
grep -q 'token-secreto-xyz' "$tmp/salida" && fallo "la salida muestra el token"

printf 'NEXTAUTH_URL="https://web.ejemplo.org"\r\nHEALTH_URL='"'"'https://comillas.ejemplo.org/ok'"'"'\nCF_ZONE_ID="zona9"\nCF_CACHE_TOKEN="tok9"\n' > "$SECRETS_DIR/app.env"
correr
[ "$codigo" -eq 0 ] || fallo "valores entre comillas (salió con $codigo)"
grep -q 'esperar-http https://comillas.ejemplo.org/ok' "$LLAMADAS" || fallo "no pelaron las comillas simples de HEALTH_URL"
grep -q 'zones/zona9/purge_cache' "$LLAMADAS" || fallo "no pelaron las comillas dobles de CF_ZONE_ID"
grep -q 'Bearer tok9' "$STDIN" || fallo "no pelaron las comillas del token"

printf 'NEXTAUTH_URL=https://web.ejemplo.org\nCF_ZONE_ID=zona123\nCF_CACHE_TOKEN=tok\n' > "$SECRETS_DIR/app.env"
CODIGO_PURGA=403 correr
[ "$codigo" -eq 0 ] || fallo "una purga fallida no debe revertir el despliegue (salió con $codigo)"
grep -q 'purga de Cloudflare falló (HTTP 403)' "$tmp/salida" || fallo "no avisó que la purga falló"

HUMO_FALLA=1 correr
[ "$codigo" -ne 0 ] || fallo "si el sitio no responde debe fallar"
grep -q purge_cache "$LLAMADAS" && fallo "no debe purgar si el sitio no responde"

: > "$SECRETS_DIR/app.env"
correr
[ "$codigo" -ne 0 ] || fallo "sin ninguna URL debe fallar"
grep -q 'falta HEALTH_URL o NEXTAUTH_URL' "$tmp/salida" || fallo "no dijo qué falta"
[ ! -s "$LLAMADAS" ] || fallo "sin URL no debe llamar a nada"

[ "$fallos" -eq 0 ] && echo "hooks: todos los casos pasan"
exit "$fallos"
