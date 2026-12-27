# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (jq-roto) un jq que está en el PATH pero no se puede ejecutar (el enlace de winget en Git Bash) =="
JRH="$(mktemp -d "${TMPDIR:-/tmp}/brain-jr.XXXXXX")"; mkdir -p "$JRH/bin" "$JRH/.claude"; echo '{"model":"mio"}' > "$JRH/.claude/settings.json"
printf '#!/bin/sh\necho "jq: Permission denied" >&2; exit 126\n' > "$JRH/bin/jq"; chmod +x "$JRH/bin/jq"
jrout="$(HOME="$JRH" PATH="$JRH/bin:$PATH" bash "$INSTALLER" 2>&1)"; jrrc=$?
{ printf '%s' "$jrout" | grep -q 'NO se puede ejecutar.*Permission denied' && ! printf '%s' "$jrout" | grep -q 'JSON INVÁLIDO'; } \
  && ok "jq-roto: el instalador dice que jq no corre y por qué, sin culpar al settings.json" || bad "jq-roto: el instalador no nombró la causa: $(printf '%s' "$jrout" | grep -iE 'error|inv' | head -2)"
{ [ "$jrrc" -ne 0 ] && ! printf '%s' "$jrout" | grep -qE '^(listo:|ok: hooks cableados)'; } \
  && ok "jq-roto: sale con error y no dice que quedó instalado" || bad "jq-roto: salió rc=$jrrc o afirmó haber terminado"
{ [ "$(cat "$JRH/.claude/settings.json")" = '{"model":"mio"}' ] && [ -f "$JRH/.claude/hooks/proteger-arbol.sh" ] && [ -f "$JRH/.claude/skills/checkpoint/SKILL.md" ] && grep -q 'BEGIN cortex' "$JRH/.claude/CLAUDE.md"; } \
  && ok "jq-roto: instala lo demás (hooks, skills y normas) y no toca el settings.json" || bad "jq-roto: dejó a medias hooks, skills o normas, o tocó el settings.json"
HOME="$JRH" CLAUDE_BRAIN_DIR="$SCRIPT_DIR/.." PATH="$JRH/bin:$PATH" bash "$JRH/.claude/hooks/verificar-cerebro.sh" 2>&1 | grep -q 'jq está en .* NO se puede ejecutar' \
  && ok "jq-roto: verificar-cerebro lo señala en vez de dar jq por bueno" || bad "jq-roto: verificar-cerebro da por bueno un jq que no corre"
HOME="$JRH" bash "$INSTALLER" >/dev/null 2>&1
{ [ $? = 0 ] && [ "$(jq -r .model "$JRH/.claude/settings.json")" = mio ] && jq -e '[.hooks[][].hooks[].command]|any(test("proteger-arbol"))' "$JRH/.claude/settings.json" >/dev/null; } \
  && ok "jq-roto: con un jq que sí corre, volver a instalar cablea todo" || bad "jq-roto: tras arreglar jq, reinstalar no cableó"
rm -rf "$JRH"
