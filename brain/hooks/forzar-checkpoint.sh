#!/usr/bin/env bash
# forzar-checkpoint.sh — Stop hook. Al CRUZAR el 80%, el 90% y el 97% de GOV (el punto REAL de compact) frena el
# cierre del turno (decision:block) con la orden de invocar la skill checkpoint + systemMessage VISIBLE para el
# usuario + sonido en la Mac. Convierte el aviso PASIVO de aviso-contexto (additionalContext, que un master metido en su tarea
# ignora) en un FRENO del cierre del turno que el usuario SÍ ve.
#
# DOS disparadores del MISMO freno, independientes:
#  (1) CONTEXTO: al cruzar el 80% (AVISO_CONTEXTO_HIGH_PCT) y el 90% (AVISO_CONTEXTO_CRIT_PCT) frena, y sigue frenando en cada
#      Stop hasta que el transcript, DESPUÉS del primer freno, muestre la skill checkpoint invocada (tool_use Skill con
#      skill=checkpoint, o el /checkpoint tecleado) o un /compact. Si al cruzar ya hay uno que escribió el hilo, hecho ya
#      pasado ese umbral o en los últimos FORZAR_CHECKPOINT_RECIENTE_MINUTOS (5), no frena; en el 97% frena solo por la pregunta.
#      Tampoco frena si el mensaje entrega un /compact que pasa el disparador (2). Tope: FORZAR_CHECKPOINT_MAX_FRENOS (3) → avisa y suelta el
#      turno. Desde el 92% (FORZAR_CHECKPOINT_INSISTE_PCT) el turno siguiente vuelve a frenar. Debajo del 80% → re-arma.
#      Tercer escalón al 97% (FORZAR_CHECKPOINT_TOPE_PCT): si el checkpoint se hizo pero nadie compactó y el
#      contexto siguió creciendo, vuelve a frenar y pide DOS cosas: la skill checkpoint Y un AskUserQuestion que le
#      proponga compactar al usuario (o que ya haya un /compact).
#      CON UN LOOP ACTIVO (cortex_loop_activo) pide el checkpoint y SEGUIR: compactar es del auto-compact y del loop. Sin el
#      escalón del 97%, sin pregunta y sin sonido.
#  (2) /COMPACT SIN CHECKPOINT: si el ÚLTIMO mensaje del asistente trae una LÍNEA que empieza con "/compact" y no
#      hubo checkpoint reciente (Skill checkpoint / tecleado en los últimos FORZAR_CHECKPOINT_RECIENTE_TURNOS (5)
#      turnos o esos mismos minutos + hilo fresco), frena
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
# /checkpoint ANTES de que el usuario pegue el /compact (si se compacta sin volcar el hilo, se pierde). Un /compact se entrega
# a CUALQUIER nivel de contexto, por eso va ANTES de la medición. Stamp propio con tope (no encerrar la sesión).
# Sesgo a NO frenar ante la duda.
FCKC_F="$STATE/.forzar-checkpoint-compact"
FCKC_D="$STATE/.forzar-checkpoint-compact.d"
if [ -n "$sid" ] && mkdir -p "$FCKC_D" 2>/dev/null; then
  find "$FCKC_D" -type f -mtime +14 -delete 2>/dev/null || true
  FCKC_F="$FCKC_D/$sid"
fi

# shellcheck source=medir-contexto.sh
. "$(dirname "$0")/medir-contexto.sh" 2>/dev/null
command -v mc_ckpt >/dev/null 2>&1 || exit 0
HILO="$MEM/hilo-mental-actual.md"
mc_ckpt "$tp" "$HILO" 0
entregado=0; [ "$mc_ck_compact" = 1 ] && entregado="$mc_ck_ok"   # el mensaje entrega un /compact y su checkpoint vale
if [ "$mc_ck_compact" = 1 ]; then
  if [ "$mc_ck_ok" = 1 ]; then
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
# Con el /compact ya entregado no queda nada que proteger: el cruce queda atendido, también el del 97%
if [ "$entregado" = 1 ]; then printf '%s 0 0\n' "$band" > "$FCK_F" 2>/dev/null; exit 0; fi
# hecho_desde <byte> → "todo" si desde ahí hubo un /compact, o la skill checkpoint (y, en el 97%, también una pregunta al usuario);
# "checkpoint" si en el 97% solo falta la pregunta; si no, "nada".
hecho_desde() {
  tail -c +"$(($1 + 1))" "$tp" 2>/dev/null | jq -rRn --argjson band "$band" '
    def usa(n): .type == "assistant" and any(.message.content[]?; .type == "tool_use" and .name == n);
    def ckpt: (usa("Skill") and any(.message.content[]?; .name == "Skill"
                 and ((.input.skill // "") | . == "checkpoint" or endswith(":checkpoint"))))
      or (.type == "user" and ((.message.content | if type == "string" then . else ([.[]? | .text? // empty] | join(" ")) end)
            | test("<command-name>/checkpoint</command-name>")));
    [inputs | fromjson?]   # un renglón a medio escribir no tira la lectura
    | if any(.[]; .isCompactSummary == true) then "todo"
      elif any(.[]; ckpt) | not then "nada"
      elif $band < 3 or any(.[]; usa("AskUserQuestion")) then "todo"
      else "checkpoint" end' 2>/dev/null
}
hecho=nada
if [ "$last_band" = "$band" ]; then
  [ "$frenos" -gt 0 ] || exit 0                    # este cruce ya quedó atendido
  hecho=$(hecho_desde "$desde")
  if [ "$hecho" = todo ]; then printf '%s 0 0\n' "$band" > "$FCK_F" 2>/dev/null; exit 0; fi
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
    [ "$hecho" = checkpoint ] && _falta="la pregunta de compactar"
    msg="⚠️ forzar-checkpoint: ${frenos} frenos sin ${_falta}; ${_sigue}. Contexto al ${pctw}%."
    jq -n --arg m "$msg" '{systemMessage:$m}'
    exit 0
  fi
  frenos=$((frenos + 1))
else
  frenos=1
  desde=$(stat -c %s "$tp" 2>/dev/null || stat -f %z "$tp" 2>/dev/null); case "$desde" in ''|*[!0-9]*) desde=0 ;; esac
  # Cruce nuevo: un checkpoint que escribió el hilo, hecho ya pasado este umbral o en los últimos minutos, lo atiende
  mc_ckpt "$tp" "$HILO" $((umbral * mc_gov))
  if [ "$mc_ck_ok" = 1 ]; then
    if [ "$band" -lt 3 ] || [ "$mc_ck_preg" = 1 ]; then printf '%s 0 0\n' "$band" > "$FCK_F" 2>/dev/null; exit 0; fi
    hecho=checkpoint; desde=$((desde - $(tail -n "$mc_ck_ren" "$tp" 2>/dev/null | wc -c)))   # el freno cuenta desde ese checkpoint
    [ "$desde" -ge 0 ] || desde=0
  fi
fi
printf '%s %s %s\n' "$band" "$frenos" "$desde" > "$FCK_F" 2>/dev/null || true

govk=$(( mc_gov / 1000 ))
_de="${govk}K"; [ "$mc_govsrc" = corte ] && _de="tu punto de compact, ${govk}K"
reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${umbral}%), freno ${frenos} de ${MAX_FRENOS}. ANTES DE CUALQUIER OTRA COSA invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO). Editar el hilo o la bitácora a mano no cuenta: este freno se repite hasta que la skill aparezca en el transcript."
_lbl="$(basename "$ROOT" 2>/dev/null) · contexto ${umbral}% — haz /checkpoint"
if [ "$band" = 3 ]; then
  reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${TOPE_PCT}%), freno ${frenos} de ${MAX_FRENOS}: el auto-compact está por entrar y nadie ha compactado. ANTES DE CUALQUIER OTRA COSA, las dos: (1) invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO); (2) pregúntale al usuario con AskUserQuestion si compacta ya. Después deja el \`/compact <instrucciones>\` en tu mensaje final, en un bloque de código. Este freno se repite hasta ver las dos en el transcript."
  [ "$hecho" = checkpoint ] && reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${TOPE_PCT}%), freno ${frenos} de ${MAX_FRENOS}: el auto-compact está por entrar y nadie ha compactado. El checkpoint ya está; falta preguntarle al usuario con AskUserQuestion si compacta ya. Después deja el \`/compact <instrucciones>\` en tu mensaje final, en un bloque de código. Este freno se repite hasta ver la pregunta en el transcript."
  _lbl="$(basename "$ROOT" 2>/dev/null) · contexto ${TOPE_PCT}% — hay que compactar"
fi

if [ "$en_loop" = 1 ]; then
  reason="🚨 CONTEXTO al ${pctw}% de ${_de} (umbral ${umbral}%), freno ${frenos} de ${MAX_FRENOS}, con un loop activo. Invoca la skill checkpoint (Skill tool, skill=checkpoint, COMPLETO) y SIGUE con el loop: el auto-compact entra solo y el loop retoma. No entregues /compact, no le preguntes al usuario si compacta y no te detengas por esto. Editar el hilo o la bitácora a mano no cuenta."
fi

# Sonido en la Mac (fuera de 22:00-08:00), best-effort y DESPRENDIDO (no cuelga el Stop). En la Mac
# aviso-claude.sh; desde otra máquina, el chime. Sin esos scripts → no-op silencioso.
_hora=$(date +%H 2>/dev/null); case "$_hora" in ''|*[!0-9]*) _hora=12 ;; esac
if [ "$frenos" = 1 ] && [ "$en_loop" = 0 ] && [ "$_hora" -ge 8 ] && [ "$_hora" -lt 22 ]; then
  ( "$HOME/code/PowerScripts/macos/aviso-claude.sh" "$_lbl" >/dev/null 2>&1 \
    || CHIME_TEXTO="$_lbl" "$HOME/.claude/bin/chime" >/dev/null 2>&1 ) </dev/null >/dev/null 2>&1 &
fi

jq -n --arg r "$reason" '{decision:"block", reason:$r, systemMessage:$r}'
exit 0
