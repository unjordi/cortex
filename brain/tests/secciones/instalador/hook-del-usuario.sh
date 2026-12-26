# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (hook-propio) un hook del usuario con nombre parecido, o en la misma entrada, no se confunde con uno del cerebro =="
HPH="$(mktemp -d "${TMPDIR:-/tmp}/brain-hp.XXXXXX")"; mkdir -p "$HPH/.claude/hooks"; HPS="$HPH/.claude/settings.json"
HPMIO='bash "$HOME/.claude/hooks/mi-proteger-arbol.sh"'; HPHER='bash /x/hermano-propio.sh'
jq -n --arg c "$HPMIO" '{hooks:{PreToolUse:[{matcher:"Write",hooks:[{type:"command",command:$c}]}]}}' > "$HPS"
hp_n() { jq -r --arg c "$1" '[.hooks[]?[]?.hooks[]?|select(.command==$c)]|length' "$HPS" 2>/dev/null; }
HOME="$HPH" bash "$INSTALLER" >/dev/null 2>&1
[ "$(hp_n 'bash "$HOME/.claude/hooks/proteger-arbol.sh"')" = 1 ] \
  && ok "hook-propio: con un mi-proteger-arbol.sh del usuario, el proteger-arbol del cerebro SÍ se cablea" \
  || bad "hook-propio: el proteger-arbol del cerebro quedó sin cablear por un hook ajeno de nombre parecido"
[ "$(jq -r --arg c "$HPMIO" '.hooks.PreToolUse[]|select(any(.hooks[];.command==$c))|.matcher' "$HPS")" = Write ] \
  && ok "hook-propio: instalar no le cambia el matcher al hook del usuario" || bad "hook-propio: instalar alteró el matcher del hook del usuario"
# verificar-cerebro: quitar el cableado del cerebro deja solo el parecido → debe reportar que falta
jq --arg c 'bash "$HOME/.claude/hooks/proteger-arbol.sh"' '.hooks.PreToolUse |= map(select(all(.hooks[];.command!=$c)))' "$HPS" > "$HPS.t" && mv "$HPS.t" "$HPS"
HOME="$HPH" CLAUDE_BRAIN_DIR="$SCRIPT_DIR/.." bash "$HPH/.claude/hooks/verificar-cerebro.sh" 2>&1 | grep -q 'NO cableado.*proteger-arbol' \
  && ok "hook-propio: verificar-cerebro reporta que falta proteger-arbol aunque haya uno parecido" || bad "hook-propio: verificar-cerebro da por cableado a proteger-arbol por uno parecido"
HOME="$HPH" bash "$INSTALLER" >/dev/null 2>&1
jq --arg c "$HPHER" '(.hooks.PreToolUse[]|select(any(.hooks[];.command|test("fondo-por-tiempo")))|.hooks) += [{type:"command",command:$c}]' "$HPS" > "$HPS.t" && mv "$HPS.t" "$HPS"
HOME="$HPH" bash "$SCRIPT_DIR/uninstall-brain.sh" >/dev/null 2>&1
[ "$(jq -c '[.hooks[]?[]?.hooks[]?.command]|sort' "$HPS")" = "$(jq -nc --arg a "$HPMIO" --arg b "$HPHER" '[$a,$b]|sort')" ] \
  && ok "hook-propio: desinstalar quita los del cerebro y deja los dos del usuario" \
  || bad "hook-propio: desinstalar no dejó exactamente los hooks del usuario: $(jq -c '[.hooks[]?[]?.hooks[]?.command]' "$HPS")"
rm -rf "$HPH"
