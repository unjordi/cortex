#!/usr/bin/env bash
# forzar-checkpoint.sh — Stop hook. Al CRUZAR el 80%, el 90% y el 97% de GOV (el punto REAL de compact) frena el
# cierre del turno (decision:block) con la orden de invocar la skill checkpoint + systemMessage VISIBLE para el
# usuario + sonido en la Mac. Convierte el aviso PASIVO de aviso-contexto (additionalContext, que un master metido en su tarea
# ignora) en un FRENO del cierre del turno que el usuario SÍ ve.
#
# DOS disparadores del MISMO freno, independientes:
#  (1) CONTEXTO: al cruzar el 80% (AVISO_CONTEXTO_HIGH_PCT) y el 90% (AVISO_CONTEXTO_CRIT_PCT) frena, y sigue frenando en cada
#      Stop hasta que el transcript, DESPUÉS del primer freno, muestre la skill checkpoint invocada (tool_use Skill con
#      skill=checkpoint, o el /checkpoint tecleado) o un /compact. Tope: FORZAR_CHECKPOINT_MAX_FRENOS (3) → avisa y suelta el
#      turno. Desde el 92% (FORZAR_CHECKPOINT_INSISTE_PCT) el turno siguiente vuelve a frenar. Debajo del 80% → re-arma.
#      Tercer escalón al 97% (FORZAR_CHECKPOINT_TOPE_PCT): si el checkpoint se hizo pero nadie compactó y el
#      contexto siguió creciendo, vuelve a frenar y pide DOS cosas: la skill checkpoint Y un AskUserQuestion que le
#      proponga compactar al usuario (o que ya haya un /compact).
#      CON UN LOOP ACTIVO (cortex_loop_activo) pide el checkpoint y SEGUIR: compactar es del auto-compact y del loop. Sin el
#      escalón del 97%, sin pregunta y sin sonido.
#  (2) /COMPACT SIN CHECKPOINT: si el ÚLTIMO mensaje del asistente trae una LÍNEA que empieza con "/compact" y no
#      hubo checkpoint reciente (Skill checkpoint / tecleado en los últimos 5 turnos o 5 min + hilo fresco), frena
#      para que se haga /checkpoint ANTES de que el usuario pegue el /compact. Independiente del contexto (va
#      antes de la medición); stamp propio con el mismo tope. Editar el hilo o la bitácora a mano no cuenta.
#
# Mide con la MISMA lib que aviso-contexto (medir-contexto.sh) → las dos mediciones no pueden divergir. STAMP
# PROPIO (si compartiera el de aviso-contexto, el PostToolUse cruzaría primero y el Stop creería «ya detonado»
# → nunca bloquearía). Solo el hilo PRINCIPAL. Fail-open silencioso sin jq/transcript/usage/ventana (igual que
# aviso-contexto: sin medición no se puede saber cuánto llevas → bloquear a ciegas sería peor).
set -u
command -v jq >/dev/null 2>&1 || exit 0

input=$(cat 2>/dev/null || true)
tp=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
{ [ -n "${tp:-}" ] && [ -f "$tp" ]; } || exit 0

# shellcheck source=estado-cerebro-comun.sh
. "$(dirname "$0")/estado-cerebro-comun.sh" 2>/dev/null
ROOT="$(cortex_raiz 2>/dev/null)"   # sube al toplevel si la sesión arrancó en una subcarpeta
[ -n "$ROOT" ] || ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
MEM="$ROOT/.claude/memory"
[ -d "$MEM" ] || exit 0                           # repo sin el sistema de memoria → no incumbe

STATE="$(cortex_state_dir "$ROOT" 2>/dev/null)"
[ -n "$STATE" ] || STATE="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/state/$(printf '%s' "$ROOT" | cksum 2>/dev/null | awk '{print $1}')"
mkdir -p "$STATE" 2>/dev/null || true

# Stamp de debounce POR SESIÓN (poda >14d). Fallback retro-compat sin session_id.
sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null | tr -c 'A-Za-z0-9_-' '_')
# El nombre cambia cuando cambia lo que guarda: un estado de otra versión se ignora, no se lee mal.
FCK_F="$STATE/.forzar-checkpoint-bytes"
FCK_D="$STATE/.forzar-checkpoint-bytes.d"
rm -rf "$STATE/.forzar-checkpoint" "$STATE/.forzar-checkpoint.d" 2>/dev/null || true   # el de la versión que contaba renglones
if [ -n "$sid" ] && mkdir -p "$FCK_D" 2>/dev/null; then
  find "$FCK_D" -type f -mtime +14 -delete 2>/dev/null || true
  FCK_F="$FCK_D/$sid"
fi

en_loop=0
if command -v cortex_loop_anota >/dev/null 2>&1; then
  cortex_loop_anota "$input" "$STATE" "$sid"; cortex_loop_activo "$STATE" "$sid" && en_loop=1
fi

MAX_FRENOS="${FORZAR_CHECKPOINT_MAX_FRENOS:-3}"
case "$MAX_FRENOS" in ''|*[!0-9]*|0) MAX_FRENOS=3 ;; esac

# ── Trigger 2 — se ENTREGA un /compact sin checkpoint reciente (INDEPENDIENTE del contexto) ──
# Si el ÚLTIMO mensaje del asistente trae una LÍNEA que empieza con "/compact" (dentro o fuera de un fence; una
# mención en medio de una frase NO cuenta) y NO hubo checkpoint reciente, frena el Stop para que el modelo haga
# /checkpoint ANTES de que el usuario pegue el /compact (si se compacta sin volcar el hilo, se pierde). "Reciente"
# = un tool_use de Skill checkpoint (o un /checkpoint tecleado) en los últimos 5 TURNOS REALES de usuario O 5 min
# (lo que cubra más) Y que el hilo se haya ESCRITO en/después de esa invocación (mtime(hilo) >= epoch del
# checkpoint; NO un wall-clock que frene a un usuario que tarda en contestar una pregunta). Un /compact se entrega
# a CUALQUIER nivel de contexto, por eso va ANTES de la medición. Stamp propio con tope (no encerrar la sesión).
# Sesgo a NO frenar ante la duda.
FCKC_F="$STATE/.forzar-checkpoint-compact"
FCKC_D="$STATE/.forzar-checkpoint-compact.d"
if [ -n "$sid" ] && mkdir -p "$FCKC_D" 2>/dev/null; then
  find "$FCKC_D" -type f -mtime +14 -delete 2>/dev/null || true
  FCKC_F="$FCKC_D/$sid"
fi
now_epoch=$(date +%s 2>/dev/null); case "$now_epoch" in ''|*[!0-9]*) now_epoch=0 ;; esac

# Se lee DESDE EL FINAL y se para en cuanto hay respuesta: el registro de una sesión larga pesa cientos de MB y este hook corre
# en cada fin de turno. Empieza con 400 renglones; si el último mensaje no trae /compact, ahí acaba. Si lo trae, retrocede
# (×5) hasta dar con lo primero de: un checkpoint, la última compactación (lo de antes no cubre lo hecho después), 5 turnos
# y 5 min sin ninguno, o el principio del archivo.
# Devuelve 3 campos, <hay_/compact> <hubo_checkpoint_reciente> <epoch_del_checkpoint>, o "mas" si hay que retroceder.
# is_real_user cuenta solo los TURNOS REALES de usuario, para que la ventana de "5 turnos" NO se gaste en el
# tráfico de máquina: un tool_result, una <task-notification>, un <command-name>/<local-command-*> o un
# <system-reminder> también llegan como líneas type:"user" y NO son turnos (excluye isMeta, el content que es
# solo tool_result, y el texto que es un envoltorio del harness). El epoch del checkpoint lo usa el gate del hilo.
_n=400
while :; do
  _r=$(tail -n "$_n" "$tp" 2>/dev/null | jq -rRn --argjson now "$now_epoch" --argjson maxturns 5 --argjson winsec 300 --argjson n "$_n" '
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
  [inputs] as $l | (($l | length) < $n) as $entero | [$l[] | fromjson?]
  | (map(select(.type == "assistant")) | last) as $la
  | (if $la == null then false
     else ([$la.message.content[]? | select(.type == "text") | .text] | join("\n")
            | split("\n") | any(test("^[[:space:]]*/compact"))) end) as $hc
  | if ($hc | not) then "0 0 0"
    else
      ([range(0; length) as $i | select(.[$i].isCompactSummary == true) | $i] | last) as $corte
      | .[(($corte // -1) + 1):]
      | ([range(0; length) as $i | select(.[$i] | is_ckpt) | $i] | last) as $k
      | [range(0; length) as $i | select(.[$i] | is_real_user) | $i] as $u
      | if $k != null then (.[$k] | ts) as $t
          | "1 \(if ([$u[] | select(. > $k)] | length) < $maxturns or ($t != null and $now - $t <= $winsec) then 1 else 0 end) \($t // 0)"
        elif $corte != null or $entero then "1 0 0"
        elif ($u | length) >= $maxturns and ([.[] | ts | values] | first // $now) < $now - $winsec then "1 0 0"
        else "mas" end
    end' 2>/dev/null)
  [ "$_r" = mas ] || break
  _n=$((_n * 5))
done
read -r _hc _hasc _ckts <<EOF
$_r
EOF
case "${_hc:-0}"   in ''|*[!0-9]*) _hc=0 ;;   esac
case "${_hasc:-0}" in ''|*[!0-9]*) _hasc=0 ;; esac
case "${_ckts:-0}" in ''|*[!0-9]*) _ckts=0 ;; esac

if [ "$_hc" = 1 ]; then
  # PASA solo si hubo checkpoint reciente Y el hilo se ESCRIBIÓ en/después de esa invocación
  # (mtime(hilo) >= epoch del checkpoint): prueba que el checkpoint volcó el hilo, SIN wall-clock que frene a
  # un usuario lento (si tarda 20 min en contestar una pregunta, el checkpoint bien hecho NO se vuelve stale).
  # checkpoint reciente SIN timestamp parseable → lenient pasa (sesgo a NO frenar ante la duda).
  _ok=0
  if [ "$_hasc" = 1 ]; then
    if [ "$_ckts" -gt 0 ] 2>/dev/null; then
      _hilo="$MEM/hilo-mental-actual.md"
      if [ -f "$_hilo" ]; then
        hmt=$(stat -c %Y "$_hilo" 2>/dev/null || stat -f %m "$_hilo" 2>/dev/null); case "${hmt:-}" in ''|*[!0-9]*) hmt=0 ;; esac
        [ "$hmt" -ge "$_ckts" ] && _ok=1
      fi
    else
      _ok=1
    fi
  fi
  if [ "$_ok" = 1 ]; then
    printf '0\n' > "$FCKC_F" 2>/dev/null || true        # checkpoint reciente que escribió el hilo → pasa
  else
    c2=0; [ -f "$FCKC_F" ] && read -r c2 < "$FCKC_F" 2>/dev/null; case "${c2:-}" in ''|*[!0-9]*) c2=0 ;; esac
    if [ "$c2" -ge "$MAX_FRENOS" ]; then
      printf '0\n' > "$FCKC_F" 2>/dev/null || true
      jq -n --arg m "⚠️ forzar-checkpoint: entregaste /compact sin checkpoint ${c2} veces; dejo de frenar. Haz /checkpoint antes de que se compacte o se pierde el hilo." '{systemMessage:$m}'
      exit 0
    fi
    printf '%s\n' "$((c2 + 1))" > "$FCKC_F" 2>/dev/null || true
    r2="🚨 Entregaste el comando /compact pero no veo un /checkpoint reciente que haya escrito el hilo. ANTES de entregar el /compact, invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO) para volcar el hilo — si se compacta sin eso se pierde el contexto. Luego vuelve a entregar el /compact."
    sm2="⏸️ No pegues ese /compact todavía: falta el checkpoint para no perder el hilo. Lo hago yo y te vuelvo a entregar el /compact al terminar."
    if [ "$en_loop" = 1 ]; then
      r2="🚨 Entregaste /compact con un loop activo y sin checkpoint reciente. Invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO) y SIGUE con el loop, sin volver a entregar el /compact: el auto-compact entra solo y el loop retoma."
      sm2="⏸️ No pegues ese /compact: hay un loop activo. Hago el checkpoint y el loop sigue; se compacta solo."
    fi
    jq -n --arg r "$r2" --arg s "$sm2" '{decision:"block", reason:$r, systemMessage:$s}'
    exit 0
  fi
else
  printf '0\n' > "$FCKC_F" 2>/dev/null || true           # sin /compact en el último mensaje → resetea el contador
fi

# MEDICIÓN compartida (fuente ÚNICA con aviso-contexto). return 1 = fail-open (sin usage/ventana) → silencio.
# shellcheck source=medir-contexto.sh
. "$(dirname "$0")/medir-contexto.sh" 2>/dev/null
command -v mc_medir >/dev/null 2>&1 || exit 0
mc_medir "$tp" "$ROOT" || exit 0
[ "$mc_gov" -gt 0 ] 2>/dev/null || exit 0

CRIT_PCT="${AVISO_CONTEXTO_CRIT_PCT:-90}"
case "$CRIT_PCT" in ''|*[!0-9]*) CRIT_PCT=90 ;; esac
INSISTE_PCT="${FORZAR_CHECKPOINT_INSISTE_PCT:-92}"   # de aquí en adelante, sin checkpoint, vuelve a frenar en CADA turno
case "$INSISTE_PCT" in ''|*[!0-9]*) INSISTE_PCT=92 ;; esac
[ "$mc_ac_enabled" = true ] || en_loop=0             # sin auto-compact nadie compactaría por el loop: comportamiento normal
pctw=$(( mc_ctx * 100 / mc_gov ))
TOPE_PCT="${FORZAR_CHECKPOINT_TOPE_PCT:-97}"
case "$TOPE_PCT" in ''|*[!0-9]*) TOPE_PCT=97 ;; esac
HIGH_PCT="${AVISO_CONTEXTO_HIGH_PCT:-80}"
case "$HIGH_PCT" in ''|*[!0-9]*) HIGH_PCT=80 ;; esac
band=0
[ "$pctw" -ge "$HIGH_PCT" ] && band=1
[ "$pctw" -ge "$CRIT_PCT" ] && band=2
[ "$band" = 2 ] && [ "$en_loop" = 0 ] && [ "$pctw" -ge "$TOPE_PCT" ] && band=3

# Estado por sesión: "banda frenos desde" (desde = tamaño en bytes del transcript en el primer freno de este cruce;
# frenos = cuántos van; frenos=0 con banda > 0 = ya se hizo el checkpoint; más de MAX_FRENOS = ya se avisó que se deja de frenar). Con bytes, tail salta directo a esa posición; con renglones lo recorrería entero.
last_band=0; frenos=0; desde=0
[ -f "$FCK_F" ] && read -r last_band frenos desde < "$FCK_F" 2>/dev/null
case "${last_band:-}" in ''|*[!0-9]*) last_band=0 ;; esac
case "${frenos:-}" in ''|*[!0-9]*) frenos=0 ;; esac
case "${desde:-}" in ''|*[!0-9]*) desde=0 ;; esac

if [ "$band" = 0 ]; then printf '0 0 0\n' > "$FCK_F" 2>/dev/null; exit 0; fi

# Bajar un escalón sin compact no abre otro cruce: solo bajar del primero (arriba) re-arma.
[ "$last_band" -gt "$band" ] && band="$last_band"
case "$band" in 3) umbral="$TOPE_PCT" ;; 2) umbral="$CRIT_PCT" ;; *) umbral="$HIGH_PCT" ;; esac   # el del escalón que frena
if [ "$last_band" = "$band" ]; then
  [ "$frenos" -gt 0 ] || exit 0                    # este cruce ya quedó atendido
  # Desde el primer freno: ¿hubo un /compact, o la skill checkpoint (y, en el 97%, también una pregunta al usuario)?
  if tail -c +"$((desde + 1))" "$tp" 2>/dev/null | jq -e -Rn --argjson band "$band" '
       def usa(n): .type == "assistant" and any(.message.content[]?; .type == "tool_use" and .name == n);
       def ckpt: (usa("Skill") and any(.message.content[]?; .name == "Skill"
                    and ((.input.skill // "") | . == "checkpoint" or endswith(":checkpoint"))))
         or (.type == "user" and ((.message.content | if type == "string" then . else ([.[]? | .text? // empty] | join(" ")) end)
               | test("<command-name>/checkpoint</command-name>")));
       [inputs | fromjson?]   # un renglón a medio escribir no tira la lectura
       | any(.[]; .isCompactSummary == true)
       or (any(.[]; ckpt) and ($band < 3 or any(.[]; usa("AskUserQuestion"))))' >/dev/null 2>&1; then
    printf '%s 0 0\n' "$band" > "$FCK_F" 2>/dev/null; exit 0
  fi
  # Al tope se suelta ESTE turno, para no encerrar la sesión. Del 92% en adelante el turno siguiente vuelve a frenar
  # (stop_hook_active distingue el turno nuevo del que ya viene frenado); por debajo, este cruce ya no insiste.
  if [ "$frenos" -ge "$MAX_FRENOS" ] && [ "$pctw" -ge "$INSISTE_PCT" ] \
     && [ "$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)" != true ]; then
    frenos=0
  fi
  [ "$frenos" -le "$MAX_FRENOS" ] || exit 0
  if [ "$frenos" = "$MAX_FRENOS" ]; then
    printf '%s %s %s\n' "$band" "$((frenos + 1))" "$desde" > "$FCK_F" 2>/dev/null
    _sigue="dejo de frenar este cruce"; [ "$pctw" -ge "$INSISTE_PCT" ] && _sigue="dejo de frenar este turno; en el siguiente vuelvo a frenar"
    _falta="que se invocara la skill checkpoint"; [ "$band" = 3 ] && _falta="el checkpoint y la pregunta de compactar"
    msg="⚠️ forzar-checkpoint: ${frenos} frenos sin ${_falta}; ${_sigue}. Contexto al ${pctw}%."
    jq -n --arg m "$msg" '{systemMessage:$m}'
    exit 0
  fi
  frenos=$((frenos + 1))
else
  frenos=1
  desde=$(stat -c %s "$tp" 2>/dev/null || stat -f %z "$tp" 2>/dev/null); case "$desde" in ''|*[!0-9]*) desde=0 ;; esac
fi
printf '%s %s %s\n' "$band" "$frenos" "$desde" > "$FCK_F" 2>/dev/null || true

govk=$(( mc_gov / 1000 ))
_de="${govk}K"; [ "$mc_govsrc" = corte ] && _de="tu punto de compact, ${govk}K"
reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${umbral}%), freno ${frenos} de ${MAX_FRENOS}. ANTES DE CUALQUIER OTRA COSA invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO). Editar el hilo o la bitácora a mano no cuenta: este freno se repite hasta que la skill aparezca en el transcript."
_lbl="$(basename "$ROOT" 2>/dev/null) · contexto ${umbral}% — haz /checkpoint"
if [ "$band" = 3 ]; then
  reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${TOPE_PCT}%), freno ${frenos} de ${MAX_FRENOS}: el auto-compact está por entrar y nadie ha compactado. ANTES DE CUALQUIER OTRA COSA, las dos: (1) invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO); (2) pregúntale al usuario con AskUserQuestion si compacta ya. Después deja el \`/compact <instrucciones>\` en tu mensaje final, en un bloque de código. Este freno se repite hasta ver las dos en el transcript."
  _lbl="$(basename "$ROOT" 2>/dev/null) · contexto ${TOPE_PCT}% — hay que compactar"
fi

if [ "$en_loop" = 1 ]; then
  reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${umbral}%), freno ${frenos} de ${MAX_FRENOS}, con un loop activo. Invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO) y SIGUE con el loop: el auto-compact entra solo y el loop retoma. No entregues /compact, no le preguntes al usuario si compacta y no te detengas por esto. Editar el hilo o la bitácora a mano no cuenta."
fi

# Sonido en la Mac (fuera de 22:00-08:00), best-effort y DESPRENDIDO (no cuelga el Stop). En la Mac
# aviso-claude.sh; desde otra máquina (cachy) el chime enruta a la Mac. Sin esos scripts → no-op silencioso.
_hora=$(date +%H 2>/dev/null); case "$_hora" in ''|*[!0-9]*) _hora=12 ;; esac
if [ "$frenos" = 1 ] && [ "$en_loop" = 0 ] && [ "$_hora" -ge 8 ] && [ "$_hora" -lt 22 ]; then
  ( "$HOME/code/PowerScripts/macos/aviso-claude.sh" "$_lbl" >/dev/null 2>&1 \
    || CHIME_TEXTO="$_lbl" "$HOME/.claude/bin/chime" >/dev/null 2>&1 ) </dev/null >/dev/null 2>&1 &
fi

jq -n --arg r "$reason" '{decision:"block", reason:$r, systemMessage:$r}'
exit 0
