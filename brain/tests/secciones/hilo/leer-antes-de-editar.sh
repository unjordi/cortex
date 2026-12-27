echo ""
echo "== (lae) leer antes de editar: el archivo de trato no se edita a ciegas =="
LAE="$(mktemp -d "${TMPDIR:-/tmp}/brain-lae.XXXXXX")"; LAF="$LAE/como-trabajar-con-ana.md"; seq 50 > "$LAF"; echo x > "$LAE/otro.md"
# El registro de la sesión y el evento son los que escribió Claude Code (fixtures/registro-claude y eventos-claude); aquí solo se ponen la ruta,
# el texto leído y los números que le tocan. Read cuenta un renglón más que los que hay cuando el archivo acaba en salto de línea.
LAR="$SCRIPT_DIR/tests/fixtures/registro-claude"; LAV="$SCRIPT_DIR/tests/fixtures/eventos-claude"
la_read() {   # <desde> <cuántos>: lo que deja leer esos renglones de como está ahora el archivo
  local t fin=0; t="$(wc -l < "$LAF" | tr -d ' ')"; [ $(($1 + $2 - 1)) -lt "$t" ] || fin=1
  jq -c --arg f "$LAF" --argjson d "$1" --argjson n "$2" --argjson fin $fin --argjson t "$t" --rawfile x <(tail -n +"$1" "$LAF" | head -n "$2") \
    '.toolUseResult.file |= (.filePath=$f | .startLine=$d | .numLines=$n+$fin | .totalLines=$t+1 | .content=(if $fin==1 then $x else ($x|rtrimstr("\n")) end))' "$LAR/$([ "$1$fin" = 11 ] && echo leido-completo || echo leido-tramo).json"; }
la_edita() { local x; x="$(awk '{print} NR==10{print "nueva a\nnueva b\nnueva c"}' "$LAF")"; printf '%s\n' "$x" > "$LAF"; jq -c --arg f "$LAF" '.toolUseResult.filePath=$f' "$LAR/edicion-propia.json"; }     # agrega tres renglones tras el 10, como la edición capturada
la_crea() { jq -c --arg f "$LAF" --rawfile x "$LAF" '.toolUseResult |= (.filePath=$f | .content=$x)' "$LAR/archivo-creado.json"; }
la_falla() { cat "$LAR/lectura-que-no-cupo.json"; }
la_compact() { cat "$LAR/compactacion.json"; }
la_ruido() { for i in $(seq 900); do echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"…"}]}}'; done; }
la() {   # <archivo a editar> [evento]: "frena" o "pasa"
  local s; s="$(jq -c --arg t "$LAE/t.jsonl" --arg f "$1" '.transcript_path=$t | .tool_input.file_path=$f' "$LAV/${2:-pre-tool-use-edicion}.json" | bash "$HOOKS/leer-antes-de-editar.sh")"
  if [ -z "$s" ]; then echo pasa; elif printf '%s' "$s" | jq -e --arg f "$1" '.hookSpecificOutput | .permissionDecision == "deny" and (.permissionDecisionReason | contains($f))' >/dev/null; then echo frena; else echo "raro: $s"; fi
}

la_ruido > "$LAE/t.jsonl"; r="$(la "$LAF")"; { la_read 1 50; la_ruido; } > "$LAE/t.jsonl"; r="$r $(la "$LAF")"
[ "$r" = "frena pasa" ] && ok "lae: sin haber leído el archivo de trato no se puede editar; leído completo, sí, aunque haya pasado mucho desde entonces" || bad "lae: dejó editar el archivo de trato a ciegas, o frenó a quien ya lo leyó; sin leer y leído: $r"

{ la_read 1 50; la_compact; la_ruido; } > "$LAE/t.jsonl"; r="$(la "$LAF")"; { la_read 1 50; } >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"
[ "$r" = "frena pasa" ] && ok "lae: lo leído antes del compact ya no cuenta; al volverlo a leer, sí" || bad "lae: tomó por vigente una lectura de antes del compact, o no vio la de después: $r"

{ la_read 1 20; } > "$LAE/t.jsonl"; r="$(la "$LAF")"; { la_read 31 20; } >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"; { la_read 21 10; } >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"
{ la_falla; } > "$LAE/t.jsonl"; r="$r $(la "$LAF")"
[ "$r" = "frena frena pasa frena" ] && ok "lae: una página, o tramos con un hueco, no son el archivo; los tramos que lo cubren, sí; una lectura que falló, no" || bad "lae: contó como leído lo que no llegó, o no sumó los tramos (página, hueco, completo, fallida): $r"

la_read 1 50 > "$LAE/t.jsonl"; la_edita >> "$LAE/t.jsonl"; r="$(wc -l < "$LAF" | tr -d ' ') $(la "$LAF")"; echo "de otra sesión" >> "$LAF"; r="$r $(la "$LAF")"
la_crea > "$LAE/t.jsonl"; r="$r $(la "$LAF")"; echo "de otra sesión" >> "$LAF"; r="$r $(la "$LAF")"
[ "$r" = "53 pasa frena pasa frena" ] && ok "lae: quien lo leyó o lo creó sigue editando después de agregarle renglones; si otra sesión le agrega uno, tiene que leerlo otra vez" || bad "lae: frenó a quien solo agregó lo suyo, o no notó lo que agregó otra sesión (renglones, propia, ajena, creado, ajena): $r"

seq 50 > "$LAF"; la_read 1 20 > "$LAE/t.jsonl"; la_edita >> "$LAE/t.jsonl"; r="$(la "$LAF")"; la_read 25 29 >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"; la_read 24 1 >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"
seq 50 > "$LAF"; la_read 31 20 > "$LAE/t.jsonl"; la_edita >> "$LAE/t.jsonl"; la_read 1 32 >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"; la_read 33 1 >> "$LAE/t.jsonl"; r="$r $(la "$LAF")"; seq 50 > "$LAF"   # lo de abajo, ya leído, bajó tres renglones
[ "$r" = "frena frena pasa frena pasa" ] && ok "lae: con el archivo leído por tramos, una edición propia no da por leído lo que falta ni obliga a releer lo que se movió" || bad "lae: tras una edición propia perdió la cuenta de los tramos leídos (faltan 30, falta 1, completo; lo de abajo primero: falta 1, completo): $r"

la_ruido > "$LAE/t.jsonl"; r="$(la "$LAE/otro.md") $(la "$LAE/como-trabajar-con-nuevo.md") $(LEER_ANTES_DE_EDITAR='otro.md' la "$LAE/otro.md")"
[ "$r" = "pasa pasa frena" ] && ok "lae: los demás archivos se editan sin más y uno nuevo se crea; con LEER_ANTES_DE_EDITAR se cuidan otros" || bad "lae: frenó un archivo que no cuida, o la perilla no surte efecto (otro, nuevo, con perilla): $r"

# El registro de un agente está junto al de la sesión que lo lanzó, en subagents/.
la_read 1 50 > "$LAE/t.jsonl"; LAA="$LAE/t/subagents/agent-$(jq -r .agent_id "$LAV/pre-tool-use-edicion-agente.json").jsonl"; mkdir -p "${LAA%/*}"; r="$(la "$LAF" pre-tool-use-edicion-agente)"
la_ruido > "$LAA"; r="$r $(la "$LAF" pre-tool-use-edicion-agente)"; la_read 1 50 >> "$LAA"; r="$r $(la "$LAF" pre-tool-use-edicion-agente)"
[ "$r" = "pasa frena pasa" ] && ok "lae: a un agente no le vale lo que leyó la sesión que lo lanzó, sino lo que leyó él; si no se encuentra su registro, no se le frena" || bad "lae: un agente editó el trato con la lectura de otro, o no le valió la suya (sin registro, sin leer, leído): $r"

LAI="$LAE/casa"; mkdir -p "$LAI"; env -u CLAUDE_CONFIG_DIR HOME="$LAI" bash "$INSTALLER" >/dev/null 2>&1
r="$(jq -r '[.hooks.PreToolUse[] | select(any(.hooks[]; .command | contains("leer-antes-de-editar"))) | .matcher] | join(",")' "$LAI/.claude/settings.json" 2>/dev/null)"
[ "$r" = "Edit|Write|MultiEdit" ] && ok "lae: quien instala el cerebro lo recibe conectado a las ediciones" || bad "lae: se instaló sin conectarse a las ediciones; quedó en: $r"
rm -rf "$LAE"
