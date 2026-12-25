# delegacion-comun.sh — librería compartida por delegacion-gate.sh (Pre) y delegacion-registrar.sh (Post).
# NO es un hook por sí sola; se hace `source`. Expone clasificar_delegacion(): a partir del JSON del
# payload del hook (en $1), deja en variables globales el NIVEL DE COSTO y los datos para el
# consentimiento. Fuente única de clasificación → gate y registrador NUNCA divergen.
#
# NIVELES:  gratis (local) · incluido (Claude dentro de la ventana 5h) · metered (Claude en overage,
#           API externa de pago, o desconocido). Ver agentes-costo.json.
# Requiere jq (el que la use debe verificarlo antes).
# shellcheck shell=bash

REG_FILE="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/agentes-costo.json"

# clasificar_delegacion "<payload-json>" → setea: DG_ES_TASK DG_SID DG_TARGET DG_CLASE DG_FIRMA
#                                                  DG_UMBRAL DG_PCT DG_NIVEL DG_KEY
clasificar_delegacion() {
  local input="$1"
  DG_ES_TASK=0; DG_SID="sin-sesion"; DG_TARGET=""; DG_CLASE="token"; DG_FIRMA="desconocido"
  DG_UMBRAL=90; DG_PCT="?"; DG_NIVEL="metered"; DG_KEY=""

  # Agent = nombre nuevo del tool de subagentes (antes Task); aceptar AMBOS o el gate nunca dispara.
  case "$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)" in Task|Agent) ;; *) return 0 ;; esac
  DG_ES_TASK=1
  DG_SID=$(printf '%s' "$input" | jq -r '.session_id // "sin-sesion"' 2>/dev/null)
  DG_TARGET=$(printf '%s' "$input" | jq -r '[.tool_input.subagent_type // "", .tool_input.model // ""] | join(" ") | ascii_downcase' 2>/dev/null)

  # clase + firma desde el registro (1ª regla que casa; si no, default). umbral configurable (def 90):
  # al llegar a ese % de la ventana de 5h, el gate PREGUNTA (seguir ya sería overage).
  if [ -f "$REG_FILE" ]; then
    DG_UMBRAL=$(jq -r '.umbral_ventana_pct // 90' "$REG_FILE" 2>/dev/null)
    local cf heredado
    # Sin modelo en la llamada, el agente hereda el de la sesión (`model` del evento). Cuenta solo si el nombre del agente no
    # casa con ninguna regla: uno local sigue siendo local.
    heredado=$(printf '%s' "$input" | jq -r 'if (.tool_input.model // "") == "" then .model // "" else "" end | ascii_downcase' 2>/dev/null)
    cf=$(jq -r --arg t "$DG_TARGET" --arg h "$heredado" '
      def regla($x): [ (.reglas // [])[] | select(.match as $m | ($x | test($m; "i"))) ][0];
      (regla($t) // (if $h == "" then null else regla($h) end)) as $r
      | if $r then "\($r.clase) \($r.firma)" else "\(.default // "token") desconocido" end
    ' "$REG_FILE" 2>/dev/null)
    case "$cf" in local\ *) ;; *) [ -n "$heredado" ] && DG_TARGET="${DG_TARGET% } $heredado" ;; esac   # la pregunta nombra el modelo que va a correr
    [ -n "$cf" ] && { DG_CLASE="${cf%% *}"; DG_FIRMA="${cf#* }"; }
  fi

  # resuelve NIVEL
  case "$DG_CLASE" in
    local) DG_NIVEL="gratis" ;;
    claude)
      # snapshot de cuota FRESCO (< 30 min); dentro de ventana (pct < umbral) → incluido; si no → metered.
      # Frescura por updated_at / stale, NO por mtime (MEDIO auditoría 2026-10-22): el daemon REESCRIBE
      # state.json cada run aunque PRESERVE una lectura vieja marcada stale (oauth caído), así que el mtime
      # quedaría SIEMPRE fresco → el gate usaría un pct rancio. Mismo criterio que linea_cuota (updated_at+stale).
      local snap="" c _upd _us _fresco=0
      for c in "${XDG_CACHE_HOME:-$HOME/.cache}/cortex/state.json" "$HOME/Library/Caches/cortex/state.json"; do
        [ -f "$c" ] && { snap="$c"; break; }
      done
      if [ -n "$snap" ] && [ "$(jq -r '.stale // false' "$snap" 2>/dev/null)" != "true" ]; then
        _upd=$(jq -r '.updated_at // empty' "$snap" 2>/dev/null)
        if [ -n "$_upd" ]; then
          _us=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$_upd" +%s 2>/dev/null || date -u -d "$_upd" +%s 2>/dev/null || echo 0)
          { [ "$_us" -gt 0 ] 2>/dev/null && [ $(( $(date +%s) - _us )) -le 1800 ]; } && _fresco=1
        else
          [ -z "$(find "$snap" -mmin +30 2>/dev/null)" ] && _fresco=1   # schema viejo sin updated_at → cae al mtime
        fi
      fi
      if [ "$_fresco" = 1 ]; then
        DG_PCT=$(jq -r '.five_hour.percent // 100' "$snap" 2>/dev/null)
        if [ "${DG_PCT%.*}" -lt "${DG_UMBRAL%.*}" ] 2>/dev/null; then DG_NIVEL="incluido"; else DG_NIVEL="metered"; fi
      else
        DG_NIVEL="metered"   # sin snapshot / rancio / stale → conservador
      fi
      ;;
    externo) DG_NIVEL="metered" ;;
    *)       DG_NIVEL="metered" ;;   # desconocido / default
  esac
  DG_KEY="$DG_NIVEL:$DG_FIRMA"
}

# ── Lock de coalescencia de asks (G3/H6) — COMPARTIDO por gate (lo crea) y registrar (lo libera) para
# que el hash (sesión|key)→ruta NUNCA diverja entre los dos hooks. La ventana solo debe cubrir a los
# HERMANOS SIMULTÁNEOS de un fan-out (los N Task de un mismo mensaje llegan en <1-2s); un lock más viejo
# ya no es un lote vivo. Así un ask NEGADO deja de colar un reintento en silencio (cierra H6). ──
deleg_lock_path() {  # $1=sid $2=key → ruta del lock
  local h; h=$(printf '%s|%s' "$1" "$2" | tr -cs 'A-Za-z0-9' '_')
  printf '%s' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.delegacion-ask.$h.lock"
}
deleg_lock_age_s() {  # $1=lockpath → edad en segundos (vacío/return 1 si no existe o sin stat/date)
  local m now
  m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1   # GNU (Linux/GitBash) primero; BSD (macOS) de respaldo — en Linux 'stat -f' es *filesystem* y da edad basura
  now=$(date +%s 2>/dev/null) || return 1
  printf '%s' "$((now - m))"
}

# ── Qué se preguntó — lo escribe el gate al preguntar y lo lee el registrar cuando el agente ya corrió. El nivel de costo
# se mueve con la ventana de 5 h: si el registrar volviera a clasificar, guardaría un permiso distinto del que se dio.
# Un "no" deja su archivo (el registrar no corre); el gate barre los de más de un día. Sin tool_use_id no hay cómo saber de qué
# agente es la respuesta: no hay ruta, no se guarda permiso y se pregunta cada vez. ──
deleg_pregunta_path() {  # $1=payload → ruta para ESTE agente; vacío si el evento no trae tool_use_id
  local h; h=$(printf '%s' "$1" | jq -r 'select(.tool_use_id // "" != "") | [.session_id // "sin-sesion", .tool_use_id] | join("|")' 2>/dev/null | tr -cs 'A-Za-z0-9' '_')
  [ -n "$h" ] || return 0
  printf '%s' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.delegacion-pregunta/$h"
}

# fmt_tokens <entero> → "3.7M" / "864.8M" / "12.3K" (humaniza el conteo de tokens)
fmt_tokens() {
  awk -v t="$1" 'BEGIN{
    if (t=="" || t+0!=t) { exit }
    if (t>=1e9) printf "%.1fB", t/1e9;
    else if (t>=1e6) printf "%.1fM", t/1e6;
    else if (t>=1e3) printf "%.1fK", t/1e3;
    else printf "%d", t
  }'
}

# linea_cuota → imprime el ESTADO REAL de las ventanas desde el snapshot del daemon de cuota
# (state.json): la ventana de 5h y —si el snapshot la trae— la SEMANAL, p. ej.:
#   " Ventana 5h: 19% ($2.48 de $45; 3.7M tokens) · Semanal: 57% ($401/$4800)." — contexto honesto
# para decidir si autorizar una delegación. NO inventa un costo por-agente (no se puede saber
# pre-ejecución): muestra el ritmo/uso ACTUAL de las ventanas. Si no hay snapshot o falta jq →
# imprime nada (no truena); si el snapshot no trae la semanal, se omite ese tramo (no truena).
linea_cuota() {
  command -v jq >/dev/null 2>&1 || return 0
  local snap="" c
  for c in "${XDG_CACHE_HOME:-$HOME/.cache}/cortex/state.json" "$HOME/Library/Caches/cortex/state.json"; do
    [ -f "$c" ] && { snap="$c"; break; }
  done
  [ -n "$snap" ] || return 0
  # Frescura por updated_at (NO mtime: el daemon reescribe cada run aunque PRESERVE una lectura vieja,
  # así que el mtime quedaría siempre fresco). Marca rancio si stale:true (con el motivo de auth si lo
  # hay), si updated_at tiene >5 min, o —schema viejo sin updated_at— si el mtime tiene >5 min.
  local stale="" _is_stale _upd _us _auth
  _is_stale=$(jq -r '.stale // false' "$snap" 2>/dev/null)
  _upd=$(jq -r '.updated_at // empty' "$snap" 2>/dev/null)
  if [ "$_is_stale" = "true" ]; then
    _auth=$(jq -r '.auth.state // empty' "$snap" 2>/dev/null)
    case "$_auth" in
      expired)        stale=" ⚠️login expirado (dato previo)" ;;
      no_credentials) stale=" ⚠️sin cuenta en el CLI (dato previo)" ;;
      *)              stale=" ⚠️dato previo (sin refrescar)" ;;
    esac
  elif [ -n "$_upd" ]; then
    _us=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$_upd" +%s 2>/dev/null || date -u -d "$_upd" +%s 2>/dev/null || echo 0)
    { [ "$_us" -gt 0 ] 2>/dev/null && [ $(( $(date +%s) - _us )) -le 300 ]; } || stale=" ⚠️posible dato rancio"
  else
    [ -n "$(find "$snap" -mmin +5 2>/dev/null)" ] && stale=" ⚠️posible dato rancio"
  fi
  local pct cost tok
  pct=$(jq -r '.five_hour.percent // empty'      "$snap" 2>/dev/null)
  cost=$(jq -r '.five_hour.equiv_session_cost_usd // empty'    "$snap" 2>/dev/null)
  tok=$(jq -r '.five_hour.session_tokens_used // empty'  "$snap" 2>/dev/null)
  [ -n "$pct" ] || return 0
  local msg=" Ventana 5h: ${pct}%${stale}"
  if [ -n "$cost" ]; then
    msg="$msg (\$${cost}"
    [ -n "$tok" ] && msg="$msg; $(fmt_tokens "$tok") tokens"
    msg="$msg)"
  elif [ -n "$tok" ]; then
    msg="$msg ($(fmt_tokens "$tok") tokens)"
  fi
  # Ventana SEMANAL (opcional): solo si el snapshot la trae. Formato compacto "($cost)".
  local wpct wcost
  wpct=$(jq -r '.weekly.percent // empty'   "$snap" 2>/dev/null)
  wcost=$(jq -r '.weekly.equiv_weekly_cost_usd // empty' "$snap" 2>/dev/null)
  if [ -n "$wpct" ]; then
    msg="$msg · Semanal: ${wpct}%"
    [ -n "$wcost" ] && msg="$msg (\$${wcost})"
  fi
  printf '%s.' "$msg"
}
