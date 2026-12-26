ROOT="$SCRIPT_DIR/.."

# ─────────────────────────────────────────────────────────────────────────────
echo "== (a6-fetch) A6: PARIDAD de esquema state.json Linux↔macOS — los campos que QuotaModel.swift+delegacion-comun LEEN =="
# Los dos fetches escriben el MISMO esquema: lo leen QuotaModel.swift y delegacion-comun.sh. Se corre el jq real de
# cada uno con una respuesta simulada; el fetch de ESTA plataforma además se corre completo (a6-real).
A6LF="$ROOT/src/bin/cortex-fetch"; A6MF="$ROOT/macos/bin/cortex-fetch"; A6SW="$ROOT/macos/Sources/Cortex/QuotaModel.swift"
if [ -f "$A6LF" ] && [ -f "$A6MF" ]; then
  _a6prog() { awk '/--argjson crit / { grab=1; next } grab && /> "\$TMP_FILE"/ { exit } grab { print }' "$1"; }
  _A6_BLK='{"blocks":[{"costUSD":5,"totalTokens":1000,"isActive":true,"models":["opus"],"endTime":"2026-10-23T00:00:00Z"}]}'
  _A6_WD='{"daily":[{"totalCost":10,"totalTokens":2000}]}'
  # $1=fetch · $2=respuesta del endpoint · $3=filtro sobre el snapshot. Vacío si el jq abortó.
  _a6run() { local p; p="$(_a6prog "$1")"; [ -z "$p" ] && { echo SIN; return; }
    jq -n --argjson usage "$2" --argjson blocks "$_A6_BLK" --argjson weekly null --argjson weekly_daily "$_A6_WD" \
      --arg ts "2026-10-23T12:00:00Z" --arg next_monday "2026-10-26T00:00:00Z" --arg cur_week "2026-10-19" --arg real_week_start "2026-10-19" \
      --arg prev_week_reset "" --arg prev_five_reset "" --arg email "" --arg account_uuid "" --arg auth_state ok --arg auth_expires "" \
      --argjson account_mismatch false --argjson five_cap 50 --argjson week_cap 200 --argjson warn 80 --argjson crit 95 "$p" 2>/dev/null \
      | jq -r "$3" 2>/dev/null; }
  _A6_USAGE='{"five_hour":{"utilization":100,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"limits":[{"kind":"weekly_scoped","percent":12,"scope":{"model":{"display_name":"Opus"}}}],"extra_usage":{"utilization":30,"is_enabled":true,"used_credits":5,"monthly_limit":100,"currency":"USD"}}'
  for _f6 in "$A6LF" "$A6MF"; do
    _l6="$(printf '%s' "$_f6" | sed 's|.*/\([^/]*/bin/[^/]*\)$|\1|')"
    _g6="$(_a6run "$_f6" "$_A6_USAGE" '[.five_hour.equiv_session_cost_usd,.five_hour.session_tokens_used,.weekly.equiv_weekly_cost_usd,.weekly.weekly_tokens_used]|map(tostring)|join(",")')"
    [ "$_g6" = "5,1000,10,2000" ] && ok "a6-fetch $_l6: el snapshot trae costo y tokens de la sesión y de la semana" \
      || bad "a6-fetch $_l6: costo/tokens de sesión y semana = '$_g6' (esperaba 5,1000,10,2000)"
    # la semana es la ventana móvil real (resets_at − 7 días), no la del lunes
    _g6="$(_a6run "$_f6" "$_A6_USAGE" '.weekly.week_start')"
    [ "$_g6" = "2026-10-21T14:00:00Z" ] && ok "a6-regla $_l6: la semana empieza 7 días antes de su reset real" \
      || bad "a6-regla $_l6: week_start='$_g6' (esperaba 2026-10-21T14:00:00Z)"
    # sin extra_usage, limite-gasto creería que no hay overage y negaría con la ventana de 5 h agotada
    _g6="$(_a6run "$_f6" "$_A6_USAGE" '[.extra_usage.enabled,.extra_usage.utilization,.limits[0].kind,.limits[0].model]|map(tostring)|join(",")')"
    [ "$_g6" = "true,30,weekly_scoped,Opus" ] && ok "a6-overage $_l6: el snapshot trae el overage (lo lee limite-gasto) y limits (lo lee el widget de GNOME)" \
      || bad "a6-overage $_l6: overage y limits = '$_g6' (esperaba true,30,weekly_scoped,Opus)"
  done
  if [ -f "$A6SW" ]; then
    _a6sw=""; for _k in equiv_session_cost_usd session_tokens_used equiv_weekly_cost_usd weekly_tokens_used week_start extra_usage; do grep -q "$_k" "$A6SW" || _a6sw="$_a6sw $_k"; done
    [ -z "$_a6sw" ] && ok "a6-fetch: QuotaModel.swift lee los mismos campos que escriben los fetches" || bad "a6-fetch: QuotaModel.swift no lee:$_a6sw"
  fi
  # (#4-robustez R4 2026-10-23): un resets_at con offset ≠ +00:00 (p.ej. -05:00) NO pasa por isoz→Z, y
  # `fromdateiso8601` (que exige Z) ABORTABA TODO el jq → el snapshot entero se perdía. Fix: `try … catch null`
  # en week_start → degrada ESE campo a null y emite el resto. FALLA contra el código viejo (abortaba → vacío).
  _A6_USAGE_OFF='{"five_hour":{"utilization":10,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00-05:00"},"limits":[]}'
  for _fo in "$A6LF" "$A6MF"; do
    _a6o="$(_a6run "$_fo" "$_A6_USAGE_OFF" '(.updated_at // "ABORT") + "|" + (.weekly.week_start|tostring)')"
    { [ -n "$_a6o" ] && printf '%s' "$_a6o" | grep -qvi 'ABORT' && printf '%s' "$_a6o" | grep -q '|null$'; } \
      && ok "#4-robustez $(printf '%s' "$_fo" | sed 's|.*/\([^/]*/[^/]*\)$|\1|'): resets_at con offset ≠ Z NO aborta el snapshot (week_start→null, el resto se emite)" \
      || bad "#4-robustez $_fo: un resets_at con offset ≠ Z abortó el jq (snapshot vacío) o no degradó week_start a null (got '$_a6o')"
  done
  # (#4-robustez-2 R4 2026-10-23): más campos del endpoint que ABORTABAN todo el jq → snapshot perdido.
  # (a) spend con exponent NULL: `pow(10; null)` ABORTA el jq entero. Fix: try…catch null → spend.used=null,
  #     el resto se emite. FALLA vs el viejo (abortaba → vacío → ABORT).
  _USP='{"five_hour":{"utilization":10,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"spend":{"used":{"amount_minor":1234,"exponent":null,"currency":"USD"},"enabled":true},"limits":[]}'
  # (b) utilization como STRING "50": `"50"*10` (en round1) ABORTA. Fix: numor → 50 numérico.
  _UUT='{"five_hour":{"utilization":"50","resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"limits":[]}'
  for _fr in "$A6LF" "$A6MF"; do
    _frl="$(printf '%s' "$_fr" | sed 's|.*/\([^/]*/[^/]*\)$|\1|')"
    _rsp="$(_a6run "$_fr" "$_USP" '(.updated_at // "ABORT") + "|" + (.spend.used|tostring)')"
    { printf '%s' "$_rsp" | grep -qvi 'ABORT' && printf '%s' "$_rsp" | grep -q '|null$'; } \
      && ok "#4-robustez-2 $_frl (spend): exponent=null NO aborta el snapshot (spend.used→null, el resto se emite)" \
      || bad "#4-robustez-2 $_frl (spend): pow(10;null) abortó el jq o no degradó spend.used a null (got '$_rsp')"
    _rut="$(_a6run "$_fr" "$_UUT" '(.updated_at // "ABORT") + "|" + (.five_hour.percent|tostring)')"
    { printf '%s' "$_rut" | grep -qvi 'ABORT' && printf '%s' "$_rut" | grep -q '|50$'; } \
      && ok "#4-robustez-2 $_frl (utilization string): \"50\" NO aborta (numor→50 → five_hour.percent=50)" \
      || bad "#4-robustez-2 $_frl (utilization string): un utilization string abortó el jq o no se coaccionó (got '$_rut')"
  done

  # Los límites por modelo que pintan los widgets de Mac y KDE salen de weekly.by_model: los DOS fetches lo escriben.
  _A6_USAGE_MOD='{"five_hour":{"utilization":10,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"limits":[{"kind":"weekly_all","percent":40,"severity":"normal"},{"kind":"weekly_scoped","percent":49,"severity":"warning","resets_at":"2026-10-28T14:00:00.123+00:00","scope":{"model":{"display_name":"Fable"}}}]}'
  for _fm in "$A6LF" "$A6MF"; do
    _g6="$(_a6run "$_fm" "$_A6_USAGE_MOD" '[.weekly.severity]+(.weekly.by_model|map(.model,.percent,.resets_at,.severity))|map(tostring)|join(",")')"
    [ "$_g6" = "normal,Fable,49,2026-10-28T14:00:00Z,warning" ] \
      && ok "a6-modelo $(printf '%s' "$_fm" | sed 's|.*/\([^/]*/bin/[^/]*\)$|\1|'): el snapshot trae el límite de cada modelo para el widget" \
      || bad "a6-modelo $_fm: weekly.by_model = '$_g6' (esperaba normal,Fable,49,2026-10-28T14:00:00Z,warning)"
  done
  # (a6-real) el fetch de ESTA plataforma, COMPLETO: sin red (respuesta simulada), con ccusage y el llavero falsos.
  # ccusage reporta un día anterior a la ventana semanal ($100) y uno dentro ($10): la semana suma solo el de dentro.
  case "$(uname -s)" in Darwin) _a6ff="$A6MF" ;; *) _a6ff="$A6LF" ;; esac
  A6T="$(mktemp -d "${TMPDIR:-/tmp}/a6real.XXXXXX")"; mkdir -p "$A6T/bin" "$A6T/cache"
  cat > "$A6T/bin/ccusage" <<'CCU'
#!/usr/bin/env bash
case "$1" in
  blocks) echo '{"blocks":[{"costUSD":5,"totalTokens":1000,"isActive":true,"models":["opus"],"endTime":"2026-10-23T00:00:00Z"}]}';;
  daily)  echo '{"daily":[{"period":"2026-10-20","totalCost":100,"totalTokens":9},{"period":"2026-10-21","totalCost":10,"totalTokens":2000}]}';;
esac
CCU
  printf '#!/usr/bin/env bash\necho tocado >> "$A6SEC"\n' > "$A6T/bin/security"; chmod +x "$A6T/bin/"*
  A6SEC="$A6T/llavero" HOME="$A6T" PATH="$A6T/bin:$PATH" CORTEX_FETCH_CACHE_DIR="$A6T/cache" CORTEX_FETCH_NO_LOCK=1 \
    CORTEX_FETCH_CREDS_JSON='{"claudeAiOauth":{"accessToken":"x"}}' CORTEX_FETCH_HTTP=200 CORTEX_FETCH_USAGE_FIXTURE="$_A6_USAGE" \
    bash "$_a6ff" >/dev/null 2>&1
  _a6real="$(jq -r '[.basis,.five_hour.percent,.weekly.equiv_weekly_cost_usd,.weekly.weekly_tokens_used]|map(tostring)|join(",")' "$A6T/cache/state.json" 2>/dev/null)"
  [ "$_a6real" = "oauth,100,10,2000" ] \
    && ok "a6-real: el fetch completo suma en la semana solo los días dentro de la ventana ($(uname -s))" \
    || bad "a6-real: el snapshot del fetch completo dio '$_a6real' (esperaba oauth,100,10,2000)"
  { [ -n "$_a6real" ] && [ ! -e "$A6T/llavero" ]; } \
    && ok "a6-real: con credenciales de prueba el fetch no toca el llavero" || bad "a6-real: el fetch consultó el llavero real aun con credenciales de prueba"
  rm -rf "$A6T"
else bad "a6-fetch: falta src/bin/cortex-fetch o macos/bin/cortex-fetch"; fi
