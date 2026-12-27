#!/usr/bin/env bash
# leer-antes-de-editar.sh — PreToolUse/{Edit,Write,MultiEdit}: no deja editar como-trabajar-con-<usuario>.md si no se leyó
# COMPLETO en esta sesión, después del último compact. Lo editan varias sesiones, y una edición a ciegas borra lo de otra.
#
# Vale un Read del archivo entero, o varios por tramos que juntos lo cubran; cuenta lo que Read entregó, no lo que se le pidió. Lo que esta
# misma sesión agregó o escribió también lo conoce; lo que agregó otra, no. Lo de antes del compact ya no está en el contexto, así que no
# cuenta. Un archivo que todavía no existe se crea sin más.
#   LEER_ANTES_DE_EDITAR   nombres que cuida, globs separados por espacio (como-trabajar-con-*.md)
#   CLAUDE_SKIP_LEER_ANTES_DE_EDITAR=1   lo apaga
# Fail-open: sin jq o sin el registro de quien edita, no frena. Una edición por Bash no pasa por aquí.
set -u
[ "${CLAUDE_SKIP_LEER_ANTES_DE_EDITAR:-}" = 1 ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0
input=$(cat 2>/dev/null || true)
# Corre en cada edición: lo que no nombra un archivo cuidado sale aquí.
fp=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty' 2>/dev/null); [ -n "$fp" ] && [ -f "$fp" ] || exit 0
read -r -a cuida <<< "${LEER_ANTES_DE_EDITAR:-como-trabajar-con-*.md}"; hay=
# shellcheck disable=SC2254
for g in "${cuida[@]}"; do case "${fp##*/}" in $g) hay=1 ;; esac; done
[ -n "$hay" ] || exit 0

# En un agente, transcript_path es el de la sesión que lo lanzó, y lo que esa leyó no lo leyó él. El suyo está junto:
# <sesión sin .jsonl>/subagents/agent-<agent_id>.jsonl
tp=$(printf '%s' "$input" | jq -r '(.transcript_path // empty) as $t | if (.agent_id // "") != "" then ($t | rtrimstr(".jsonl")) + "/subagents/agent-" + .agent_id + ".jsonl" else $t end' 2>/dev/null)
[ -n "$tp" ] && [ -f "$tp" ] || exit 0
lineas=$(awk 'END{print NR}' "$fp" 2>/dev/null)

# Se lee desde el final y se para al encontrar la lectura o el compact: el registro de una sesión larga pesa cientos de MB.
n=400
while :; do
  r=$(tail -n "$n" "$tp" 2>/dev/null | jq -rRn --arg f "$fp" --argjson total "${lineas:-0}" --argjson n "$n" '
    [inputs] as $l | (($l | length) < $n) as $entero | [$l[] | fromjson?]
    | ([range(0; length) as $i | select(.[$i].isCompactSummary == true) | $i] | last) as $corte
    | .[(($corte // -1) + 1):]
    | def renglones: if type == "string" then rtrimstr("\n") | split("\n") | length else null end;
    # Tramos conocidos {d, h}, en orden: una lectura agrega el suyo, un Write lo deja completo y una edición propia los recorre o los alarga.
    reduce (.[] | select(.type == "user") | .toolUseResult? | objects | select((.filePath? // .file?.filePath?) == $f)) as $x ([];
        if $x.file?.numLines? != null then . + [$x.file | {d: .startLine, h: (.startLine + ((.content | renglones) // .numLines) - 1)}]
        elif ($x.content? | type) == "string" then [{d: 1, h: ($x.content | renglones)}]
        else reduce ($x.structuredPatch? // [])[] as $p (.; ($p.newLines - $p.oldLines) as $n
          | map(if .d > $p.newStart then .d += $n | .h += $n elif .h >= $p.newStart then .h += $n else . end)) end)
    | (sort_by(.d) | reduce .[] as $t (0; if $t.d <= . + 1 and $t.h > . then $t.h else . end)) as $cubre
    | if length > 0 and $cubre >= $total then "leido" elif $corte != null or $entero then "falta" else "mas" end' 2>/dev/null)
  [ "$r" = mas ] || break
  n=$((n * 5))
done
[ "$r" = falta ] || exit 0

jq -n --arg r "Antes de editar $fp léelo COMPLETO con Read, todos sus renglones: no lo has leído entero desde el último compact, y otras sesiones también lo editan. Después repite tu edición tal cual, si sigue haciendo falta." \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
exit 0
