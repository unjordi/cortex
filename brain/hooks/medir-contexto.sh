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
# mc_ckpt (al final): si ya hay un checkpoint que valga al cruzar un umbral o al entregar un /compact.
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

# ── mc_ckpt — ¿hay un checkpoint que valga? La usan forzar-checkpoint (al entregar un /compact y al cruzar un umbral) y aviso-contexto
# (al cruzar un umbral) ──
# Checkpoint = un tool_use de Skill checkpoint, o un /checkpoint tecleado, después de la última compactación y que haya ESCRITO el hilo:
# mtime(hilo) >= epoch del checkpoint. Vale si es de los últimos FORZAR_CHECKPOINT_RECIENTE_MINUTOS (5) o:
#   · al entregar un /compact, si hubo menos de FORZAR_CHECKPOINT_RECIENTE_TURNOS (5) TURNOS REALES de usuario desde entonces (así no se
#     frena a quien tarda en contestar una pregunta)
#   · al cruzar un umbral, si al hacerlo el contexto ya había pasado ese umbral. Los turnos no cuentan: un Claude que trabaja solo casi no
#     tiene, y uno hecho al 60% seguiría valiendo horas después
# mc_ckpt <transcript> <hilo> <umbral>: el umbral en % por mc_gov, para comparar sin decimales; 0 para la regla del /compact, que se para en
# cuanto ve que el último mensaje no trae ninguno. Deja:
#   mc_ck_compact 1 si el último mensaje del asistente trae una línea que empieza con "/compact"
#   mc_ck_ok      1 si hay un checkpoint que vale
#   mc_ck_ren     cuántos renglones hay desde ese checkpoint hasta el final
#   mc_ck_preg    1 si después de él hubo un AskUserQuestion
#
# Se lee DESDE EL FINAL y se para en cuanto hay respuesta: el registro de una sesión larga pesa cientos de MB y este hook corre
# en cada fin de turno. Empieza con 400 renglones y retrocede (×5) hasta dar con lo primero de: un checkpoint, la última
# compactación (lo de antes no cubre lo hecho después), un punto desde el que ninguno valdría, o el principio del archivo.
# is_real_user cuenta solo los TURNOS REALES de usuario, para que esos turnos NO se gasten en el
# tráfico de máquina: un tool_result, una <task-notification>, un <command-name>/<local-command-*> o un
# <system-reminder> también llegan como líneas type:"user" y NO son turnos (excluye isMeta, el content que es
# solo tool_result, y el texto que es un envoltorio del harness).
mc_ckpt() {
  local tp="$1" _n _r hmt _hasc _ckts now_epoch _turnos="${FORZAR_CHECKPOINT_RECIENTE_TURNOS:-5}" _minutos="${FORZAR_CHECKPOINT_RECIENTE_MINUTOS:-5}"
  case "$_turnos" in ''|*[!0-9]*) _turnos=5 ;; esac
  case "$_minutos" in ''|*[!0-9]*) _minutos=5 ;; esac
  now_epoch=$(date +%s 2>/dev/null); case "$now_epoch" in ''|*[!0-9]*) now_epoch=0 ;; esac
  _n=400
  while :; do
    _r=$(tail -n "$_n" "$tp" 2>/dev/null | jq -rRn --argjson now "$now_epoch" --argjson maxturns "$((10#$_turnos))" --argjson winsec "$((10#$_minutos * 60))" --argjson n "$_n" --argjson umbral "$3" '
    def ts: (.timestamp // "") as $t
      | if $t == "" then null else ($t | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null) end;
    def is_real_user: .type == "user" and (.isMeta != true)
      and ((.message.content
            | if type == "string" then . else ([.[]? | select(.type == "text") | .text // ""] | join("\n")) end) as $txt
           | ($txt | gsub("\\s"; "") != "")                                                           # hay texto real (tool_result → vacío)
             and ($txt | test("<local-command-|<task-notification|<command-name>|<system-reminder|<command-message") | not));  # no un envoltorio del harness
    def is_ckpt: (.type == "assistant"
         and ([.message.content[]? | select(.type == "tool_use" and .name == "Skill")
                | .input.skill // "" | select(. == "checkpoint" or endswith(":checkpoint"))] | length > 0))
      or (.type == "user"
          and ((.message.content | if type == "string" then . else ([.[]? | .text? // empty] | join(" ")) end)
                | test("<command-name>/checkpoint</command-name>")));
    def ctx: select(.isSidechain != true) | .message.usage? // empty
      | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0) | select(. > 0);
    [inputs] as $l | ($l | length) as $len | ($len < $n) as $entero
    | [range(0; $len) as $i | ($l[$i] | fromjson?) | select(type == "object") | . + {_ren: ($len - $i)}]
    | (map(select(.type == "assistant")) | last) as $la
    | (if $la == null then false
       else ([$la.message.content[]? | select(.type == "text") | .text] | join("\n")
              | split("\n") | any(test("^[[:space:]]*/compact"))) end) as $hc
    | if $umbral == 0 and ($hc | not) then "0 0 0 0 0"
      else (if $hc then 1 else 0 end) as $h
        | ([range(0; length) as $i | select(.[$i].isCompactSummary == true) | $i] | last) as $corte
        | .[(($corte // -1) + 1):]
        | ([range(0; length) as $i | select(.[$i] | is_ckpt) | $i] | last) as $k
        | [range(0; length) as $i | select(.[$i] | is_real_user) | $i] as $u
        | if $k != null then (.[$k] | ts) as $t
            | ($t != null and $now - $t <= $winsec) as $min
            | (.[:$k + 1] | map(ctx) | last // 0) as $cx      # sin respuestas antes, la sesión apenas empezaba: contexto bajo
            | (if $min then true
               elif $umbral == 0 then ([$u[] | select(. > $k)] | length) < $maxturns
               else $cx * 100 >= $umbral end) as $vale
            | "\($h) \(if $vale then 1 else 0 end) \($t // 0) \(.[$k]._ren) \(
                  if any(.[$k:][] | .message.content[]?; .type == "tool_use" and .name == "AskUserQuestion") then 1 else 0 end)"
          elif $corte != null or $entero then "\($h) 0 0 0 0"
          elif ([.[] | ts | values] | first // $now) < $now - $winsec
               and (if $umbral == 0 then ($u | length) >= $maxturns else (map(ctx) | first // $umbral) * 100 < $umbral end) then "\($h) 0 0 0 0"
          else "mas" end
      end' 2>/dev/null)
    [ "$_r" = mas ] || break
    _n=$((_n * 5))
  done
  read -r mc_ck_compact _hasc _ckts mc_ck_ren mc_ck_preg <<EOF
$_r
EOF
  case "${mc_ck_compact:-0}"   in ''|*[!0-9]*) mc_ck_compact=0 ;;   esac
  case "${_hasc:-0}" in ''|*[!0-9]*) _hasc=0 ;; esac
  case "${_ckts:-0}" in ''|*[!0-9]*) _ckts=0 ;; esac
  case "${mc_ck_ren:-0}" in ''|*[!0-9]*) mc_ck_ren=0 ;; esac
  # Checkpoint reciente SIN timestamp parseable → lenient pasa (sesgo a NO frenar ante la duda).
  mc_ck_ok=0
  if [ "$_hasc" = 1 ]; then
    if [ "$_ckts" -gt 0 ] 2>/dev/null; then
      if [ -f "$2" ]; then
        hmt=$(stat -c %Y "$2" 2>/dev/null || stat -f %m "$2" 2>/dev/null); case "${hmt:-}" in ''|*[!0-9]*) hmt=0 ;; esac
        [ "$hmt" -ge "$_ckts" ] && mc_ck_ok=1
      fi
    else
      mc_ck_ok=1
    fi
  fi
}
