#!/usr/bin/env bash
# Alguien trabaja horas con Claude y se le llena el contexto: el aviso, el freno hasta hacer el checkpoint, el
# /compact, la sesión que despierta sola y sigue donde iba, y lo mismo la segunda vez que se llena.
# Los hooks corren como los corre Claude Code: por evento y matcher, con el comando que install-brain dejó escrito
# en settings.json y con su `env`. Claude es el único sustituto: aquí solo escribe su transcript.
set -uo pipefail
BRAIN="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
if [ -n "${STAT_GNU:-}" ]; then   # el stat de Linux en una Mac: -c da el dato; -f imprime basura y sale 1
  mkdir -p "$T/gnu"; printf '%s\n' '#!/bin/bash' '[ "$1" = -c ] || { echo "  File: x"; exit 1; }' 'f="${2//%Y/%m}"; f="${f//%s/%z}"; shift 2; exec /usr/bin/stat -f "$f" "$@"' > "$T/gnu/stat"
  chmod +x "$T/gnu/stat"; export PATH="$T/gnu:$PATH"
fi
H="$T/casa"; R="$T/repo"; S="ses-$$"; TX="$T/tx.jsonl"; HILO="$R/.claude/memory/hilo-mental-actual.md"
mkdir -p "$H/.claude" "$R/.claude/memory"; git -c init.defaultBranch=main init -q "$R"; git -C "$R" checkout -q -b feat/recorrido
echo '{"model":"claude-opus-4-8"}' > "$H/.claude/settings.json"
printf '# Estado\n\n## BACKLOG\n- algo\n' > "$R/.claude/memory/estado-proyecto.md"
HOME="$H" bash "$BRAIN/install-brain.sh" > "$T/inst" 2>&1; CFG="$H/.claude/settings.json"
[ "$(jq '.hooks.Stop | length > 0' "$CFG")" = true ] || { echo "no se instaló el cerebro"; tail -5 "$T/inst"; exit 2; }
ENTORNO=(); while IFS= read -r l; do ENTORNO+=("$l"); done < <(jq -r '.env // {} | to_entries[] | "\(.key)=\(.value)"' "$CFG")

evento() {  # evento <Evento> <matcher o ""> <campos JSON extra> → lo que contestan sus hooks, uno por renglón
  jq -r --arg e "$1" --arg m "$2" '.hooks[$e][]? | select((.matcher // "") as $x | $x=="" or $x=="*" or ($m|test("^(" + $x + ")$"))) | .hooks[].command' "$CFG" | while IFS= read -r c; do
    jq -nc --arg e "$1" --arg s "$S" --arg t "$TX" --arg d "$R" --argjson x "$3" '{hook_event_name:$e,session_id:$s,transcript_path:$t,cwd:$d}+$x' \
      | (cd "$R" && env ${ENTORNO[@]+"${ENTORNO[@]}"} HOME="$H" CLAUDE_PROJECT_DIR="$R" CLAUDE_SKIP_BARRER_RAMAS=1 bash -c "$c") 2>/dev/null
  done
}
claude_dice() { jq -nc --arg ts "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" --argjson u "$1" --argjson c "$2" '{type:"assistant",timestamp:$ts,message:{model:"claude-opus-4-8",usage:{input_tokens:$u,cache_creation_input_tokens:0,cache_read_input_tokens:0},content:$c}}' >> "$TX"; }
persona() { jq -nc --arg ts "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" --arg c "$1" '{type:"user",timestamp:$ts,message:{role:"user",content:$c}}' >> "$TX"; }
texto() { jq -nc --arg t "$1" '[{type:"text",text:$t}]'; }
USA='[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]'
herramienta() { evento PostToolUse Bash '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | jq -rs '[.[].hookSpecificOutput.additionalContext // empty] | join(" ")'; }
fin_de_turno() { evento Stop "" '{"stop_hook_active":false}' | jq -rs 'if any(.[]; .decision=="block") then "frena" else "deja" end'; }

vuelta() {  # vuelta <etiqueta> <qué sigue>: del contexto cómodo al lleno y de regreso
  claude_dice 300000 "$USA"
  es "$1: con contexto de sobra no interrumpe" "$(herramienta | grep -c '/checkpoint') $(fin_de_turno)" "0 deja"
  claude_dice 640000 "$USA"
  es "$1: al llenarse, avisa mientras trabaja" "$(herramienta | grep -c '/checkpoint')" 1
  claude_dice 641000 "$(texto 'Listo, seguimos.')"
  es "$1: y no deja cerrar el turno sin checkpoint" "$(fin_de_turno)" frena
  claude_dice 642000 "$(texto '/compact Lee el hilo.')"
  es "$1: entregar el /compact sin checkpoint tampoco pasa" "$(fin_de_turno)" frena
  claude_dice 643000 '[{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}]'
  sleep 1; printf '# Hilo mental actual\n> Última actualización: %s · rama feat/recorrido · nivel COMPLETO.\n\n## ⏱️ SIGUIENTE / ESTADO\n%s\n' "$(date +%Y-%m-%d)" "$2" > "$HILO"
  es "$1: el hilo escrito cumple su contrato" "$(. "$H/.claude/hooks/contrato-hilo.sh"; cd "$R" && verificar_hilo "$HILO" fresco >/dev/null 2>&1; echo $?)" 0
  env HOME="$H" CLAUDE_CODE_SESSION_ID="$S" ESPERAR_RECOMPACT_TOPE_S=25 ESPERAR_RECOMPACT_POST_S=0 ESPERAR_RECOMPACT_PASO_S=1 \
    bash "$H/.claude/skills/checkpoint/esperar-recompactacion.sh" > "$T/despierta" 2>&1 & local pid=$!
  sleep 1; claude_dice 644000 "$(texto '/compact Lee el hilo.')"
  es "$1: con el checkpoint hecho, el /compact sale" "$(fin_de_turno)" deja
  # la persona pega el /compact
  evento PreCompact manual '{"trigger":"manual"}' >/dev/null
  printf '{"type":"system","subtype":"compact_boundary","timestamp":"%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" >> "$TX"
  jq -nc '{type:"user",isCompactSummary:true,message:{role:"user",content:"resumen"}}' >> "$TX"
  local ctx; ctx="$(evento SessionStart compact '{"source":"compact"}' | jq -rs '[.[].hookSpecificOutput.additionalContext // empty] | join("\n")')"
  es "$1: la sesión compactada recibe lo que seguía" "$(printf '%s' "$ctx" | grep -cF "$2" | sed 's/^[1-9][0-9]*$/si/')" si
  wait $pid; es "$1: y despierta sola" "$(grep -c 'COMPACTACIÓN TERMINADA' "$T/despierta")" 1
  claude_dice 40000 "$(texto 'Retomo.')"
  es "$1: ya compactada trabaja sin avisos ni frenos" "$(herramienta | grep -c '/checkpoint') $(fin_de_turno)" "0 deja"
}
persona "arregla el reporte"
vuelta "primera vez" "Sigue: conectar el filtro de fechas del reporte"
persona "ahora los totales"
vuelta "segunda vez" "Sigue: sumar los totales por sucursal"
if [ "$(uname)" = Darwin ] && [ -z "${STAT_GNU:-}" ]; then STAT_GNU=1 bash "$0" > "$T/gnu.out" 2>&1; es "con el stat de Linux, lo mismo" "$(cat "$T/gnu.out")" "PASS=$PASS FAIL=0"; fi
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
