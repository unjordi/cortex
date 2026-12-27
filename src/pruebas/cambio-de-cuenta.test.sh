#!/usr/bin/env bash
# Una persona cierra sesión en Claude y entra con otra cuenta. Une el cortex-fetch REAL (sin red: sus interruptores
# de prueba simulan la respuesta) con la decisión REAL de cada widget sobre volver a consultar.
set -uo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"; RAIZ="$(cd "$AQUI/../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
if [ "$(uname)" = Darwin ]; then FETCH="$RAIZ/macos/bin/cortex-fetch"; ST="$T/Library/Caches/cortex/state.json"
else FETCH="$RAIZ/src/bin/cortex-fetch"; ST="$T/.cache/cortex/state.json"; fi

WIDGETS="kde gnome"
if [ "$(uname)" = Darwin ] && command -v swiftc >/dev/null 2>&1; then
  cat > "$T/main.swift" <<'SW'
import Foundation
let a = CommandLine.arguments, m = QuotaModel()
m.snapshot = try! JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: URL(fileURLWithPath: a[1])))
if a.count > 3, let hace = Double(a[3]) { QuotaModel.reloginPedido = Date(timeIntervalSinceNow: -hace) }
print("cuenta=\(m.cambioDeCuenta(activa: a[2].isEmpty ? nil : a[2])) toca=\(m.tocaConsultar())")
SW
  swiftc -o "$T/mac" "$RAIZ/macos/Sources/Cortex/QuotaModel.swift" "$T/main.swift" 2> "$T/err" || { echo "no compiló:"; head -5 "$T/err"; exit 2; }
  WIDGETS="mac kde gnome"
fi
decide() { if [ "$1" = mac ]; then "$T/mac" "$2" "$3" ${4:-}; else node "$AQUI/widget-linux.mjs" "$1" decide "$2" "$3"; fi; }

entrar() { printf '{"oauthAccount":{"accountUuid":"%s","emailAddress":"%s@x.mx"}}' "$1" "$1" > "$T/.claude.json"; }
hace() { python3 -c 'import datetime,sys; print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(seconds=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
leer() {  # leer <http> <% de 5 h>
  env -u CLAUDE_CODE_OAUTH_TOKEN -u CLAUDE_CONFIG_DIR -u XDG_CACHE_HOME HOME="$T" CORTEX_FETCH_NO_CCUSAGE=1 CORTEX_FETCH_HTTP="$1" \
    CORTEX_FETCH_CREDS_JSON='{"claudeAiOauth":{"accessToken":"t"}}' \
    CORTEX_FETCH_USAGE_FIXTURE="{\"five_hour\":{\"utilization\":$2,\"resets_at\":\"$(hace -7200)\"},\"seven_day\":{\"utilization\":10,\"resets_at\":\"$(hace -90000)\"},\"limits\":[]}" \
    bash "$FETCH" >/dev/null 2>&1
}
visto() { jq -r '"\(.account_email) \(.five_hour.percent)% viejo=\(.stale)"' "$ST"; }

entrar ana; leer 200 42
es "Ana ve lo suyo" "$(visto)" "ana@x.mx 42% viejo=false"
for w in $WIDGETS; do es "$w: con la misma cuenta no hay nada que adelantar" "$(decide $w "$ST" ana)" "cuenta=false toca=false"; done
entrar beto
for w in $WIDGETS; do
  es "$w: al entrar Beto vuelve a consultar sin esperar" "$(decide $w "$ST" beto)" "cuenta=true toca=false"
  es "$w: sin poder leer la cuenta activa no adelanta nada" "$(decide $w "$ST" "")" "cuenta=false toca=false"
done
leer "" 0   # la primera consulta de Beto se queda sin red
es "sin red, los números siguen a nombre de Ana y marcados como viejos" "$(visto)" "ana@x.mx 42% viejo=true"
for w in $WIDGETS; do es "$w: y no insiste en cada vuelta" "$(decide $w "$ST" beto)" "cuenta=false toca=false"; done
leer 200 7
es "de vuelta la red, Beto ve lo suyo" "$(visto)" "beto@x.mx 7% viejo=false"

# El ritmo cuando nada cambia: la edad corre desde el último intento, no desde la última lectura buena.
ritmo() { printf '{"updated_at":"%s","fetched_at":"%s","stale":%s,"account_uuid":"ana","five_hour":{"percent":90,"resets_at":"%s"}}' "$(hace "$1")" "$(hace "$2")" "$3" "$(hace "$4")" > "$T/s.json"; }
toca() { decide "$1" "$T/s.json" ana ${2:-} | sed 's/.*toca=//'; }
for w in $WIDGETS; do
  ritmo 120 120 false 30;    es "$w: una ventana que ya se reinició se vuelve a leer" "$(toca $w)" true
  ritmo 20 20 false 10;      es "$w: recién leída, espera" "$(toca $w)" false
  ritmo 9000 120 true 3000;  es "$w: con la lectura fallando no insiste aunque la ventana ya se reinició" "$(toca $w)" false
done
if [ -x "$T/mac" ]; then   # en Linux el piso de 5 min lo lleva el timer de systemd
  ritmo 9000 340 true -60;  es "mac: con la lectura fallando reintenta a los 5.5 min" "$(toca mac)" true
  ritmo 9000 40 true -60;   es "mac: recién pedido el re-login reintenta a los 30 s" "$(toca mac 60)" true
  ritmo 9000 40 true -60;   es "mac: un re-login pedido hace rato ya no acelera" "$(toca mac 700)" false
  ritmo 340 340 false -60;  es "mac: una lectura buena se refresca a los 5.5 min" "$(toca mac)" true
fi
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
