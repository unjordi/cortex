# ─────────────────────────────────────────────────────────────────────────────
echo "== (e6b) install-brain: qué corre antes de CADA comando de Bash =="
# Cada hook de aquí se paga en todos los comandos de todas las sesiones: agregar o quitar uno es una decisión.
E6BH="$(mktemp -d "${TMPDIR:-/tmp}/brain-e6b.XXXXXX")"; HOME="$E6BH" bash "$INSTALLER" >/dev/null 2>&1
got_bash="$(jq -r '.hooks.PreToolUse[]|select((.matcher//"")|split("|")|index("Bash"))|.hooks[].command' "$E6BH/.claude/settings.json" 2>/dev/null | sed 's|.*/||; s|\.sh.*||' | sort | tr '\n' ' ')"
[ "$got_bash" = "entorno-maquina-guard fondo-por-tiempo no-bypass-deploy proteger-arbol " ] \
  && ok "e6b: antes de cada Bash corren exactamente los 4 hooks acordados" \
  || bad "e6b: cambió lo que corre antes de cada Bash: [$got_bash]"
rm -rf "$E6BH"
