echo ""
echo "== (av) avisos a tiempo: la cuota sin repetirse, el hilo atrasado, la lectura del trato y el /compact al final =="
AVH="$(mktemp -d "${TMPDIR:-/tmp}/brain-av.XXXXXX")"; mkdir -p "$AVH/.claude" "$AVH/.cache/cortex" "$AVH/r/.claude/memory"; AVM="$AVH/r/.claude/memory"
av_hook() { env -u CLAUDE_CONFIG_DIR HOME="$AVH" XDG_CACHE_HOME="$AVH/.cache" AVISO_CUOTA_FETCH_CMD= CLAUDE_PROJECT_DIR="$AVH/r" "$@"; }
av_rh() { printf '{"hook_event_name":"SessionStart","source":"%s","session_id":"av"}' "$1" | av_hook bash "$HOOKS/rehidratar-hilo.sh" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null; }

# Semanal al 99% y la ventana de 5h sin uso: el widget escribe resets_at null. Tres herramientas seguidas de la misma sesión.
printf '{"updated_at":"%s","stale":false,"five_hour":{"percent":0,"resets_at":null},"weekly":{"percent":99,"resets_at":"2099-12-16T14:00:00Z"}}' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$AVH/.cache/cortex/state.json"
printf '%s\n' '{"message":{"usage":{"cache_read_input_tokens":100000}}}' > "$AVH/t.jsonl"
av_cuota() { jq -c --arg t "$AVH/t.jsonl" '.session_id="av" | .transcript_path=$t' "$EVENTOS/post-tool-use.json" | av_hook env AVISO_CONTEXTO_WINDOW_TOKENS=1000000 bash "$HOOKS/aviso-contexto.sh" | grep -c 'Semanal: 99%'; }
AV="$(av_cuota) $(av_cuota) $(av_cuota)"
[ "$AV" = "1 0 0" ] && ok "av: con la semana al 99% y sin uso en la ventana de 5h, avisa una vez" || bad "av: el aviso de cuota se repite en cada herramienta, o no sale; veces por llamada: $AV"

# Hilo del 6 de agosto, de una épica que empezó en julio. Con trabajo de octubre en la bitácora se avisa; con una fecha futura dentro de un renglón, no.
printf '# Hilo — épica del 2026-07-01\n> Última actualización: 2026-08-06 · rama x\n\n## SIGUIENTE\nseguir\n' > "$AVM/hilo-mental-actual.md"
printf -- '- 2026-08-01 · algo\n- **2026-10-17** · se concilió\n' > "$AVM/bitacora.md"; AV1="$(av_rh compact)"
printf -- '- 2026-08-06 · permiso, vence 2036-09-18\n' > "$AVM/bitacora.md"; AV2="$(av_rh compact)"
printf '%s' "$AV1" | grep -q 'HILO ATRASADO: es del 2026-08-06 .* hasta el 2026-10-17' && printf '%s' "$AV2" | grep -q 'HILO MENTAL\|HILO POSIBLEMENTE' && ! printf '%s' "$AV2" | grep -q ATRASADO \
  && ok "av: si la bitácora siguió después del hilo, el arranque dice que mandan la bitácora y el backlog" \
  || bad "av: hilo atrasado mal señalado; con trabajo posterior: $(printf '%s' "$AV1" | grep -c ATRASADO), al día: $(printf '%s' "$AV2" | grep -c ATRASADO)"

# El archivo de trato, con un hilo grande: el harness solo muestra los primeros 2 KB de lo que inyecta el hook.
AV3="$(av_rh startup)"; AVT="$AVH/.claude/projects/$(printf '%s' "$AVH" | sed 's/[^a-zA-Z0-9]/-/g')/memory"; mkdir -p "$AVT"; echo x > "$AVT/como-trabajar-con-ana.md"
{ printf '# Hilo\n> Última actualización: 2026-08-06 · rama x\n\n## SIGUIENTE\n'; for i in $(seq 8); do printf 'S%s %s\n' "$i" "$(printf 'a%.0s' $(seq 100))"; done; printf 'FINSIG\n\n## Detalle\n'; for i in $(seq 200); do printf 'relleno %s %s\n' "$i" "$(printf 'b%.0s' $(seq 60))"; done; } > "$AVM/hilo-mental-actual.md"
AV4="$(av_rh startup | head -1)"; AV5="$(av_rh compact | head -c 2048)"
[ -n "$AV3" ] && ! printf '%s' "$AV3" | grep -q OBLIGATORIO && printf '%s' "$AV4" | grep -q "OBLIGATORIO.*Read.*$AVT/como-trabajar-con-ana.md" && printf '%s' "$AV5" | grep -q "$AVT/como-trabajar-con-ana.md" \
  && ok "av: al arrancar y tras un compact llega la orden de leer completo el archivo de trato; sin ese archivo, no" \
  || bad "av: falta la orden de leer el trato, o sale sin que exista; arranque: $AV4; compact: $(printf '%s' "$AV5" | grep -c OBLIGATORIO)"
[ "$(printf '%s' "$AV5" | grep -c FINSIG)" = 1 ] && ok "av: con un hilo grande, el siguiente paso completo cabe en lo que el arranque alcanza a mostrar" || bad "av: el siguiente paso queda cortado en los primeros 2 KB del arranque"

# Al 85% y al 95% del punto de compact: la persona solo ve completo el último mensaje, así que el comando va después de la pregunta.
rm "$AVH/.cache/cortex/state.json"; av_orden() { printf '{"message":{"usage":{"cache_read_input_tokens":%s}}}\n' "$1" > "$AVH/t.jsonl"
  jq -c --arg t "$AVH/t.jsonl" --arg s "o$1" '.session_id=$s | .transcript_path=$t' "$EVENTOS/post-tool-use.json" | av_hook env AVISO_CONTEXTO_WINDOW_TOKENS=1000000 bash "$HOOKS/aviso-contexto.sh" | jq -r '.hookSpecificOutput.additionalContext' | grep -oE 'AskUserQuestion|/compact <instrucciones>|mensaje final' | tr '\n' '|'; }
AV6="$(av_orden 850000)$(av_orden 950000)"; AV7="AskUserQuestion|/compact <instrucciones>|mensaje final|"
[ "$AV6" = "$AV7$AV7" ] && ok "av: el aviso pide primero la pregunta y después el /compact, en el mensaje final" || bad "av: pide el /compact donde la persona no lo ve; orden: $AV6"
rm -rf "$AVH"
