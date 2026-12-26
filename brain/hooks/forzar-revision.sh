#!/usr/bin/env bash
# forzar-revision.sh — si a esta sesión le llega una ENTREGA hay que invocar la skill estandar-pruebas para revisarla:
#   UserPromptSubmit  la entrega llega como turno: se lo dice a Claude en ese momento. A medio turno este evento no corre.
#   Stop              si después de la llegada no se invocó la skill, frena el cierre del turno hasta que se invoque.
# Obliga el MOMENTO; no comprueba que la revisión se haya hecho bien.
#
# Qué es una entrega (filas con origin.kind "peer", como turno o, a medio turno, como attachment queued_command):
#  (A) el reporte de un agente: origin.handback = true. Su tipo sale de la ficha que escribe Claude Code junto al registro,
#      <registro sin .jsonl>/subagents/agent-<origin.senderTaskId>.meta.json → agentType. Los de solo consulta
#      (FORZAR_REVISION_CONSULTA) no cuentan. El aviso task-notification no se usa: el intermedio y el final son iguales.
#  (B) un mensaje de otra sesión cuyo PRIMER RENGLÓN (de origin.body) trae "PR #n", "MR !n" o un commit, y el primero que cita no
#      lo nombró antes esta sesión en algo que mandó: si lo nombró, es la respuesta a una entrega suya. No se le agregan palabras
#      ni patrones: los falsos positivos salen de ahí.
# Una llegada queda pendiente hasta que se invoque la skill, también si la sesión se compacta; una nueva sustituye a la anterior, porque
# revisar cubre lo que llegó antes. Tope: FORZAR_REVISION_MAX_FRENOS (3) por turno; al tope avisa y suelta ese turno, y el siguiente
# vuelve a frenar. Lo que no se puede leer no frena, y se dice en una línea.
# APAGARLO (lo decide la persona): touch ~/.claude/state/forzar-revision/apagado (toda la máquina) o apagado.<session_id> (una sesión, aunque
# ya esté abierta). Ni avisa ni frena, y lo dice una vez por sesión. Se enciende borrando el archivo.
#
# El registro llega a cientos de MB: el estado de la sesión guarda hasta qué byte se leyó y quién nombró primero cada PR y commit, y en
# cada evento se lee solo lo nuevo. La primera vez en una sesión ya empezada, o si el registro ya no es el que se venía leyendo, se parte
# de la última compactación, y se dice. Cada PR o commit se olvida a los FORZAR_REVISION_OLVIDA_DIAS (14) de su
# última mención, porque una sesión puede durar meses y los números de PR se repiten entre repos; el estado entero, a los 14 días sin uso.
set -u
dice() { printf '{"systemMessage":"⚠️ forzar-revision: %s."}\n' "$1"; exit 0; }
command -v jq >/dev/null 2>&1 || dice "falta jq y no puedo saber si llegó una entrega; no freno"

TEXTO='ALTO. Lo que te acaban de entregar NO está revisado, por más que traiga pruebas en verde, un comando para reproducirlo o la palabra "verificado". Invoca AHORA el skill estandar-pruebas (herramienta Skill, no de memoria) y sigue, paso por paso y en su orden: §6 "Cómo se revisa una entrega", completa; §5 "Auditar las pruebas, una por una", cada prueba de la entrega, aserto por aserto. La revisión existe cuando queda ESCRITA junto al ítem que cierra, como pide §6. Sin ese texto no hay revisión, y no se integra ni se le cuenta nada al usuario. Ver caer sus pruebas contra el código anterior es un paso de §5, no la revisión.'
CONSULTA=" $(printf '%s' "${FORZAR_REVISION_CONSULTA-web-fetch Explore claude-code-guide statusline-setup}" | tr ',' ' ') "
MAX="${FORZAR_REVISION_MAX_FRENOS:-3}"; case "$MAX" in ''|*[!0-9]*|0) MAX=3 ;; esac
OLVIDA="${FORZAR_REVISION_OLVIDA_DIAS:-14}"; case "$OLVIDA" in ''|*[!0-9]*|0) OLVIDA=14 ;; esac; OLVIDA=$((OLVIDA * 86400))

# Lo que cita un texto, en orden: "#12" (PR #12, MR !12 o #12 a secas) y los 7 primeros de cada commit (7 a 40 hexadecimales con al
# menos una letra y un dígito). de_quien: quién lo nombró primero, si no se ha olvidado en el momento $t. es_entrega: el renglón trae un PR,
# MR o commit y el primero que cita no es de esta sesión.
CITAS='def citas: [match("(?<![A-Za-z0-9])[#!][0-9]+|(?<![A-Za-z0-9])[0-9a-f]{7,40}(?![A-Za-z0-9])"; "g").string
    | if test("^[#!]") then "#" + .[1:] elif test("[a-f]") and test("[0-9]") then .[0:7] else empty end];
  def de_quien($de; $t): . as $c | $de[$c] | select(. != null and $t - .t <= $olvida) | .q;
  def es_entrega($de; $t): (split("\n")[0] // "") as $r | ($r | citas) as $c
    | (($r | test("(?<![A-Za-z0-9])(PR #|MR !)[0-9]")) or any($c[]; startswith("#") | not)) and ([$c[0] | de_quien($de; $t)] != ["yo"]);'

input=$(cat 2>/dev/null || true)
campo() { printf '%s' "$input" | jq -r ".$1 // empty" 2>/dev/null; }
tp=$(campo transcript_path); evento=$(campo hook_event_name); sid=$(campo session_id | tr -d '\n' | tr -c 'A-Za-z0-9_-' '_')
DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/state/forzar-revision"
for f in "$DIR/apagado" "$DIR/apagado.$sid"; do
  [ -e "$f" ] || continue
  [ ! -e "$DIR/$sid.dicho" ] && : 2>/dev/null > "$DIR/$sid.dicho" && dice "apagado por $f: no aviso ni freno cuando llega una entrega. Para encenderlo, borra ese archivo"
  exit 0
done
if ! { [ -n "$tp" ] && [ -r "$tp" ]; }; then
  [ "$evento" != UserPromptSubmit ] || exit 0              # el primer mensaje de una sesión llega antes que su registro
  dice "no pude leer el registro de la sesión; no freno"
fi
tam=$(stat -c %s "$tp" 2>/dev/null || stat -f %z "$tp" 2>/dev/null)
case "$tam" in ''|*[!0-9]*) dice "no pude medir el registro de la sesión; no freno" ;; esac

# Estado por sesión y no por carpeta, porque una sesión cambia de worktree:
#   {hasta, cola (huella de los últimos bytes leídos), de: {"#12": {q: "yo"|"otro", t: última mención}}, pend: {id, via, van}}
EST="$DIR/${sid:-$(basename "$tp" .jsonl)}.json"
mkdir -p "$DIR" 2>/dev/null; find "$DIR" -mindepth 1 -mtime +14 ! -name 'apagado*' ! -name "${EST##*/}.candado" -delete 2>/dev/null
[ -w "$DIR" ] || dice "no puedo guardar cuántas veces he frenado; no freno"        # sin cuenta no habría tope
# Dos eventos de la misma sesión pueden correr casi juntos: el segundo espera a que el primero termine. El candado es del sistema, sobre el
# descriptor 9 de este proceso: se suelta solo al terminar, también si lo matan, así que nunca queda uno abandonado.
command -v perl >/dev/null 2>&1 || dice "falta perl y no puedo cuidar que dos eventos no se pisen la cuenta; no freno"
{ exec 9>"$EST.candado"; } 2>/dev/null
perl -MFcntl=:flock -e 'open(my $f, ">&=", 9) or exit 2; $SIG{ALRM} = sub { exit 1 }; alarm $ARGV[0]; flock($f, LOCK_EX) or exit 2' 10 2>/dev/null
case $? in 0) ;; 1) dice "otro evento de esta sesión sigue leyendo el registro; no freno" ;; *) dice "no pude tomar el candado de la sesión; no freno" ;; esac
jq -e 'type == "object" and (.hasta | type == "number")' "$EST" >/dev/null 2>&1 || rm -f "$EST" 2>/dev/null
guarda() { printf '%s\n' "$1" > "$EST.tmp" 2>/dev/null && mv "$EST.tmp" "$EST" 2>/dev/null; } 2>/dev/null
tipo_de() { case "$1" in ''|*[!A-Za-z0-9_-]*) return ;; esac; jq -r '.agentType // empty' "${tp%.jsonl}/subagents/agent-$1.meta.json" 2>/dev/null; }
es_consulta() { case "$CONSULTA" in *" $1 "*) return 0 ;; esac; return 1; }

# Los renglones que importan entre dos bytes del registro.
tramo() { tail -c +"$(($1 + 1))" "$tp" 2>/dev/null | head -c "$(($2 - $1))" 2>/dev/null | LC_ALL=C grep -aF -e '"origin"' -e isCompactSummary -e estandar-pruebas -e '"SendMessage"'; }
cola() { local i=$(($1 - 200)); [ "$i" -gt 0 ] || i=0; tail -c +"$((i + 1))" "$tp" 2>/dev/null | head -c "$(($1 - i))" 2>/dev/null | cksum; }
desde=$(jq -r .hasta "$EST" 2>/dev/null); nota=""; empieza=false
if [ -z "$desde" ] || [ "$desde" -gt "$tam" ] || [ "$(cola "$desde")" != "$(jq -r .cola "$EST")" ]; then
  [ -z "$desde" ] || nota="el registro de la sesión ya no es el que venía leyendo; volví a empezar desde su última compactación"
  n=1048576; empieza=true
  while [ "$n" -lt "$tam" ] && ! tramo $((tam - n)) "$tam" | jq -e -Rn 'any(inputs | fromjson?; .isCompactSummary? == true)' >/dev/null 2>&1; do n=$((n * 4)); done
  desde=0; [ "$n" -ge "$tam" ] || { desde=$((tam - n)); nota="${nota:-sesión ya empezada: no sé qué PR y commits nombró antes de su última compactación, y puedo frenar por una respuesta}"; }
fi
ant=/dev/null; [ ! -f "$EST" ] || ant="$EST"
# Queda {de, corte, llegadas}: corte = después de lo pendiente se invocó la skill; llegadas, de la más reciente a la más vieja. Al empezar a
# leer un registro no cuenta lo que llegó antes de su última compactación; lo que ya se había visto sigue pendiente aunque se compacte.
leido=$(tramo "$desde" "$tam" | jq -cRn --slurpfile e "$ant" --argjson olvida "$OLVIDA" --argjson empieza "$empieza" "$CITAS"'
  def skill: .type == "assistant" and any(.message.content[]?; .type? == "tool_use" and .name == "Skill"
    and ((.input.skill // "") | . == "estandar-pruebas" or endswith(":estandar-pruebas")));
  def nombra($quien; $t; $texto): reduce ($texto | citas)[] as $c (.; .de as $de | .de[$c] = {q: ([$c | de_quien($de; $t)][0] // $quien), t: $t});
  reduce (inputs | fromjson? | select(type == "object" and .isSidechain != true)) as $f
    ({de: ($e[0].de // {}), corte: false, llegadas: []};
     (if $f.type == "attachment" then $f.attachment.origin? else $f.origin end) as $o
     | (try ($f.timestamp | sub("\\.[0-9]+"; "") | fromdateiso8601) catch now) as $t
     | if ($f | skill) then .corte = true | .llegadas = []
       elif $f.isCompactSummary == true then (if $empieza then .llegadas = [] else . end)
       elif $f.type == "assistant" then
         reduce ($f.message.content[]? | select(.type? == "tool_use" and .name == "SendMessage") | .input.message? | strings) as $m (.; nombra("yo"; $t; $m))
       elif $o.kind? != "peer" then .
       elif $o.handback == true then .llegadas = [{id: $f.uuid, via: "A", ag: ($o.senderTaskId // "")}] + .llegadas
       elif $o.senderTaskId then .                         # nota de un agente que sigue trabajando: no entrega
       elif ($o.body | type) != "string" then .llegadas = [{id: $f.uuid, via: "?"}] + .llegadas
       else .de as $de | (if ($o.body | es_entrega($de; $t)) then .llegadas = [{id: $f.uuid, via: "B"}] + .llegadas else . end) | nombra("otro"; $t; $o.body) end)' 2>/dev/null)
[ -n "$leido" ] || dice "no pude leer lo nuevo del registro de la sesión; no freno"

via="" id="" raro=""
while read -r v i ag; do
  case "$v" in
    B) via=B; id=$i ;;
    A) tipo=$(tipo_de "$ag")
       if [ -z "$tipo" ]; then raro="${raro:-no pude leer de qué tipo es el agente que entregó; no freno por él}"
       elif ! es_consulta "$tipo"; then via=A; id=$i; fi ;;
    "?") raro="${raro:-llegó un mensaje de otra sesión sin su texto; no freno por él}" ;;
  esac
  [ -z "$id" ] || break
done <<EOF
$(printf '%s' "$leido" | jq -r '.llegadas[] | "\(.via) \(.id) \(.ag // "")"')
EOF
# Un renglón a medio escribir no se da por leído: se vuelve a leer completo la próxima vez.
hasta=$tam; [ -z "$(tail -c +"$tam" "$tp" 2>/dev/null | head -c 1)" ] || hasta=$desde
estado=$(printf '%s' "$leido" | jq -c --slurpfile e "$ant" --argjson olvida "$OLVIDA" --argjson hasta "$hasta" --arg cola "$(cola "$hasta")" --arg id "$id" --arg via "$via" '
  {hasta: $hasta, cola: $cola, de: (.de | with_entries(select(now - .value.t <= $olvida))), pend: (if $id != "" then (if $e[0].pend.id? == $id then $e[0].pend else {id: $id, via: $via, van: ($e[0].pend.van? // 0)} end)
                             elif .corte then null else $e[0].pend end)}')
[ -z "$nota" ] || raro="${raro:+$raro. }$nota"

if [ "$evento" = UserPromptSubmit ]; then
  guarda "$estado"
  # La fila de lo que llega todavía no está en el registro; el evento trae el marco que pone Claude Code al principio del texto.
  read -r via ag <<EOF
$(printf '%s' "$input" | jq -r --argjson s "$estado" --argjson olvida "$OLVIDA" "$CITAS"'(.prompt // "") as $p
    | ($p | capture("^<agent-message from=\"(?<de>[^\"]+)\">\n\\[Subagent hand-back\\]") | "A \(.de)")
      // ($p | capture("^<cross-session-message [^\n]*>\n(?<r>[^\n]*)") | select(.r | es_entrega($s.de; now)) | "B -") // empty' 2>/dev/null)
EOF
  [ -n "${via:-}" ] || exit 0
  if [ "$via" = A ]; then tipo=$(tipo_de "$ag"); { [ -n "$tipo" ] && ! es_consulta "$tipo"; } || exit 0; fi
  jq -n --arg t "$TEXTO" '{hookSpecificOutput:{hookEventName:"UserPromptSubmit",additionalContext:$t}}'
  exit 0
fi

van=$(printf '%s' "$estado" | jq -r '.pend.van // empty'); quien="un agente"; [ "$(printf '%s' "$estado" | jq -r '.pend.via // ""')" != B ] || quien="otra sesión"
[ -z "$van" ] || [ "$(campo stop_hook_active)" = true ] || van=0      # turno nuevo: la cuenta empieza otra vez
if [ -z "$van" ] || [ "$van" -gt "$MAX" ]; then guarda "$estado"; [ -z "$raro" ] || dice "$raro"; exit 0; fi
guarda "$(printf '%s' "$estado" | jq -c --argjson v "$((van + 1))" '.pend.van = $v')" || dice "no pude guardar cuántas veces he frenado; no freno"
if [ "$van" = "$MAX" ]; then
  dice "$van frenos en este turno y nadie invocó la skill estandar-pruebas para la entrega de $quien. Suelto este turno; en el siguiente vuelvo a frenar. Sigue SIN revisar"
fi
jq -n --arg r "$TEXTO" --arg s "⏸️ Llegó una entrega de $quien y falta revisarla con estandar-pruebas (freno $((van + 1)) de $MAX).${raro:+ ⚠️ $raro.}" '{decision:"block", reason:$r, systemMessage:$s}'
