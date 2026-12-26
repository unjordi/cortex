echo ""
echo "== (lae) leer antes de editar: el archivo de trato no se edita a ciegas =="
LAE="$(mktemp -d "${TMPDIR:-/tmp}/brain-lae.XXXXXX")"; LAF="$LAE/como-trabajar-con-ana.md"; seq 50 > "$LAF"; echo x > "$LAE/otro.md"
# El registro de la sesión, con la forma que escribe Claude Code: la lectura queda con los renglones que de verdad entregó.
la_read() { jq -nc --arg f "$LAF" --argjson d "$1" --argjson n "$2" '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"t",content:"…"}]},toolUseResult:{type:"text",file:{filePath:$f,numLines:$n,startLine:$d,totalLines:50}}}'; }
la_pide() { jq -nc --arg f "$LAF" '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"t",name:"Read",input:{file_path:$f}}]}}'; }
la_falla() { echo '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","is_error":true,"content":"no cabe"}]},"toolUseResult":"Error: no cabe"}'; }
la_compact() { echo '{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"resumen"}}'; }
la_ruido() { for i in $(seq 900); do echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"…"}]}}'; done; }
la() {   # <archivo a editar> [campos del evento]: "frena" o "pasa"
  local s; s="$(jq -nc --arg t "$LAE/t.jsonl" --arg f "$1" "{hook_event_name:\"PreToolUse\",tool_name:\"Edit\",transcript_path:\$t,tool_input:{file_path:\$f}} + ${2:-{\}}" | bash "$HOOKS/leer-antes-de-editar.sh")"
  if [ -z "$s" ]; then echo pasa; elif printf '%s' "$s" | jq -e --arg f "$1" '.hookSpecificOutput | .permissionDecision == "deny" and (.permissionDecisionReason | contains($f))' >/dev/null; then echo frena; else echo "raro: $s"; fi
}

la_ruido > "$LAE/t.jsonl"; r="$(la "$LAF")"; { la_pide; la_read 1 50; la_ruido; } > "$LAE/t.jsonl"; r="$r $(la "$LAF")"
[ "$r" = "frena pasa" ] && ok "lae: sin haber leído el archivo de trato no se puede editar; leído completo, sí, aunque haya pasado mucho desde entonces" || bad "lae: dejó editar el archivo de trato a ciegas, o frenó a quien ya lo leyó; sin leer y leído: $r"

{ la_pide; la_read 1 50; la_compact; la_ruido; } > "$LAE/t.jsonl"; r="$(la "$LAF")"; { la_pide; la_read 1 50; } >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"
[ "$r" = "frena pasa" ] && ok "lae: lo leído antes del compact ya no cuenta; al volverlo a leer, sí" || bad "lae: tomó por vigente una lectura de antes del compact, o no vio la de después: $r"

{ la_pide; la_read 1 20; } > "$LAE/t.jsonl"; r="$(la "$LAF")"; { la_pide; la_read 31 20; } >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"; { la_pide; la_read 21 10; } >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"
{ la_pide; la_falla; } > "$LAE/t.jsonl"; r="$r $(la "$LAF")"
[ "$r" = "frena frena pasa frena" ] && ok "lae: una página, o tramos con un hueco, no son el archivo; los tramos que lo cubren, sí; una lectura que falló, no" || bad "lae: contó como leído lo que no llegó, o no sumó los tramos (página, hueco, completo, fallida): $r"

la_ruido > "$LAE/t.jsonl"; r="$(la "$LAE/otro.md") $(la "$LAE/como-trabajar-con-nuevo.md") $(LEER_ANTES_DE_EDITAR='otro.md' la "$LAE/otro.md")"
[ "$r" = "pasa pasa frena" ] && ok "lae: los demás archivos se editan sin más y uno nuevo se crea; con LEER_ANTES_DE_EDITAR se cuidan otros" || bad "lae: frenó un archivo que no cuida, o la perilla no surte efecto (otro, nuevo, con perilla): $r"

{ la_pide; la_read 1 50; } > "$LAE/t.jsonl"; la_ruido > "$LAE/a.jsonl"; r="$(la "$LAF" '{agent_id:"a1",agent_transcript_path:"'"$LAE"'/a.jsonl"}') $(la "$LAF" '{agent_id:"a1"}')"
[ "$r" = "frena pasa" ] && ok "lae: a un agente no le vale lo que leyó la sesión que lo lanzó; si no se sabe qué leyó, no se le frena" || bad "lae: un agente editó el trato con la lectura de otro, o quedó frenado sin poder saberse: $r"

LAI="$LAE/casa"; mkdir -p "$LAI"; env -u CLAUDE_CONFIG_DIR HOME="$LAI" bash "$INSTALLER" >/dev/null 2>&1
r="$(jq -r '[.hooks.PreToolUse[] | select(any(.hooks[]; .command | contains("leer-antes-de-editar"))) | .matcher] | join(",")' "$LAI/.claude/settings.json" 2>/dev/null)"
[ "$r" = "Edit|Write|MultiEdit" ] && ok "lae: quien instala el cerebro lo recibe conectado a las ediciones" || bad "lae: se instaló sin conectarse a las ediciones; quedó en: $r"
rm -rf "$LAE"
