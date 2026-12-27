#!/usr/bin/env bash
# medir-contexto.sh — MEDICIÓN ÚNICA del llenado de contexto, compartida por aviso-contexto (PostToolUse) y
# forzar-checkpoint (Stop). Una sola fuente → los dos hooks miden IDÉNTICO (no pueden divergir).
#
# mc_medir <transcript> <root> → setea las globales y devuelve:
#   0 = MEDIBLE: mc_ctx (tokens de contexto del último usage, anclado al último /compact), mc_window (ventana
#       del modelo por EVIDENCIA), mc_acw (autoCompactWindow o "no seteado"), mc_ac_enabled (true/false),
#       mc_gov (GOBERNANTE = punto donde el CLI compacta de verdad), mc_govsrc (corte|acw|model),
#       mc_pct (CLAUDE_AUTOCOMPACT_PCT_OVERRIDE vigente, o vacío).
#   1 = FAIL-OPEN: sin jq, sin transcript, sin usage fresco (post-compact), o sin ventana por evidencia
#       (modelo desconocido/<synthetic>) → el llamador NO actúa (silencio), NUNCA inventa una ventana.
# No lee stdin ni escribe sellos: es cálculo puro. El throttle/estado por banda lo lleva cada hook.
#
# PUNTO DE COMPACT. El CLI no espera a llenar autoCompactWindow. Con E = ventana − MC_RESERVA_SALIDA corta en
#   min( override% × E , E − MC_COLCHON )
# es decir, CLAUDE_AUTOCOMPACT_PCT_OVERRIDE solo ADELANTA el corte. No está en la documentación oficial: los dos
# descuentos salen de cortes automáticos reales (compactMetadata del transcript, CLI 2.1.352) con ventana 950K:
# ~917K con override 100 y ~883K con 95. Si una versión nueva los cambia, mc_corte_medido lo delata.
MC_RESERVA_SALIDA="${MC_RESERVA_SALIDA:-20000}"
MC_COLCHON="${MC_COLCHON:-13000}"

# mc_punto_compact <ventana> <pct|vacío> → tokens donde corta el CLI; con una ventana que no da para los descuentos,
# la ventana misma.
mc_punto_compact() {
  local e=$(( $1 - MC_RESERVA_SALIDA )) tope c
  tope=$(( e - MC_COLCHON ))
  [ "$tope" -gt 0 ] || { printf '%s' "$1"; return; }
  c="$tope"
  [ -n "${2:-}" ] && [ $(( e * $2 / 100 )) -lt "$tope" ] && c=$(( e * $2 / 100 ))
  printf '%s' "$c"
}

# mc_corte_medido <transcript> → tokens donde cortó la ÚLTIMA compactación de esta sesión, si fue automática; vacío si fue
# manual o no hay (un corte automático anterior a ella habla de otra configuración).
# Busca desde el final (1 MB, ×5) y se para en la primera que encuentra. Llamarla al emitir un aviso, no en cada medición.
mc_corte_medido() {
  local b=1000000 tam r
  tam=$(stat -c %s "$1" 2>/dev/null || stat -f %z "$1" 2>/dev/null); case "$tam" in ''|*[!0-9]*) return ;; esac
  while :; do
    r=$(tail -c "$b" "$1" 2>/dev/null | grep -F '"compactMetadata"' \
      | jq -rR 'fromjson? | .compactMetadata // empty | "\(.trigger) \(.preTokens // "")"' 2>/dev/null | tail -n 1)
    { [ -n "$r" ] || [ "$b" -ge "$tam" ]; } && break
    b=$((b * 5))
  done
  case "$r" in 'auto '*) printf '%s' "${r#auto }" | tr -cd '0-9' ;; esac
}

mc_medir() {
  local tp="$1" root="$2" s m e acw acw_num forced model tpm base
  mc_ctx=""; mc_window=""; mc_acw="no seteado"; mc_ac_enabled=true; mc_gov=""; mc_govsrc="model"; mc_acw_num=""; mc_pct=""
  command -v jq >/dev/null 2>&1 || return 1
  { [ -n "$tp" ] && [ -f "$tp" ]; } || return 1

  # Tokens de contexto ACTUALES = último `usage`, ANCLADO al último /compact. Un isCompactSummary:true RESETEA
  # el acumulado (el usage grande PRE-compact no se cuela). Sidechain (subagente) NO cuenta al hilo principal.
  mc_ctx=$(tail -n 400 "$tp" 2>/dev/null | jq -rRn '
      reduce (inputs | fromjson?) as $o (null;
          if   ($o.isCompactSummary == true) then null
          elif ($o.isSidechain == true)      then .
          elif ($o.message.usage)            then ($o.message.usage
                | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))
          else . end)
      // empty
    ' 2>/dev/null | tr -cd '0-9')
  [ -n "$mc_ctx" ] || return 1

  # Ventana del MODELO: SOLO por EVIDENCIA — override AVISO_CONTEXTO_WINDOW_TOKENS, marcador "[1m]", o un modelo
  # con ventana real LISTADA. Precedencia settings: user < proyecto < local; el modelo de RUNTIME del transcript
  # (.message.model, saltando "<…>") GANA sobre settings. Desconocido/<synthetic> → sin ventana (fail-open).
  mc_window="${AVISO_CONTEXTO_WINDOW_TOKENS:-}"
  case "$mc_window" in
    ''|*[!0-9]*)
      model=""
      for s in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" "$root/.claude/settings.json" "$root/.claude/settings.local.json"; do
        [ -f "$s" ] || continue
        m=$(jq -r '.model // empty' "$s" 2>/dev/null)
        [ -n "$m" ] && model="$m"
      done
      tpm=$(tail -n 400 "$tp" 2>/dev/null | jq -rRn '
          reduce (inputs | fromjson?) as $o (null;
              if ($o.isSidechain == true) then .
              else (($o.message.model // $o.model) as $m
                    | if ($m != null and ($m | startswith("<") | not)) then $m else . end)
              end)
          // empty' 2>/dev/null)
      [ -n "$tpm" ] && model="$tpm"
      case "$model" in
        *'[1m]'*)                                                       mc_window=1000000 ;;
        *opus-4-7*|*opus-4-8*|*opus-5*|*sonnet-5*|*fable-5*|*mythos-5*) mc_window=1000000 ;;
        *)                                                              mc_window="" ;;
      esac
      ;;
  esac
  case "$mc_window" in ''|*[!0-9]*) return 1 ;; esac
  # AUTO-CORRECCIÓN por invariante FÍSICO: si ctx > ventana detectada, promueve a 1M.
  [ "$mc_ctx" -gt "$mc_window" ] 2>/dev/null && mc_window=1000000

  # autoCompactWindow (user < proyecto < local).
  for s in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" "$root/.claude/settings.json" "$root/.claude/settings.local.json"; do
    [ -f "$s" ] || continue
    acw=$(jq -r '.autoCompactWindow // empty' "$s" 2>/dev/null)
    [ -n "$acw" ] && mc_acw="$acw"
  done

  # autoCompactEnabled: default true; solo `false` explícito (o DISABLE_AUTO_COMPACT) desactiva. user<proyecto<local.
  for s in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" "$root/.claude/settings.json" "$root/.claude/settings.local.json"; do
    [ -f "$s" ] || continue
    e=$(jq -r 'if .autoCompactEnabled == null then empty else (.autoCompactEnabled|tostring) end' "$s" 2>/dev/null)
    [ -n "$e" ] && mc_ac_enabled="$e"
  done
  case "${DISABLE_AUTO_COMPACT:-}" in ''|0|false|FALSE|no|NO) : ;; *) mc_ac_enabled=false ;; esac

  # Override del porcentaje: el entorno del proceso (el CLI le pasa ahí el `env` de settings) y, si no viene, settings.
  mc_pct="${CLAUDE_AUTOCOMPACT_PCT_OVERRIDE:-}"
  if [ -z "$mc_pct" ]; then
    for s in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" "$root/.claude/settings.json" "$root/.claude/settings.local.json"; do
      [ -f "$s" ] || continue
      e=$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE // empty' "$s" 2>/dev/null)
      [ -n "$e" ] && mc_pct="$e"
    done
  fi
  mc_pct="${mc_pct%%.*}"
  case "$mc_pct" in ''|*[!0-9]*) mc_pct="" ;; *) { [ "$mc_pct" -ge 1 ] && [ "$mc_pct" -le 100 ]; } 2>/dev/null || mc_pct="" ;; esac

  # GOBERNANTE (GOV): con el auto-compact ACTIVO, el punto de compact calculado sobre autoCompactWindow (o sobre la
  # ventana del modelo si es menor, o si no hay ACW pero sí override). Apagado, sin ninguno de los dos, o con la
  # ventana forzada a mano: la ventana del modelo.
  acw_num=""
  case "$mc_acw" in ''|*[!0-9]*) : ;; *) [ "$mc_acw" -gt 0 ] 2>/dev/null && acw_num="$mc_acw" ;; esac
  mc_acw_num="$acw_num"
  forced=""
  case "${AVISO_CONTEXTO_WINDOW_TOKENS:-}" in ''|*[!0-9]*) : ;; *) forced=1 ;; esac
  mc_gov="$mc_window"; mc_govsrc="model"
  if [ -z "$forced" ] && [ "$mc_ac_enabled" = "true" ] && [ -n "$acw_num$mc_pct" ]; then
    base="$mc_window"
    [ -n "$acw_num" ] && { mc_govsrc="acw"; [ "$acw_num" -lt "$mc_window" ] && base="$acw_num"; }
    mc_gov="$(mc_punto_compact "$base" "$mc_pct")"
    [ "$mc_gov" -lt "$base" ] && mc_govsrc="corte"
  fi
  return 0
}
