# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e7b) install-brain: PODA DE RETIRADOS (lápidas del MANIFEST) — borra .sh + de-cablea SOLO esa"
echo "        entrada, lo dice por nombre, es idempotente y NUNCA toca un hook ajeno del usuario =="
# Simula una máquina VIEJA que instaló rama-vieja ANTES de que se retirara (tier `retirado` en el
# MANIFEST): el .sh sigue copiado y cableado — el HUECO real que motivó este mecanismo.
E8H="$(mktemp -d "${TMPDIR:-/tmp}/brain-e8.XXXXXX")"; mkdir -p "$E8H/.claude/hooks"
printf 'exit 0\n' > "$E8H/.claude/hooks/rama-vieja.sh"
printf ':\n' > "$E8H/.claude/hooks/juez-comun.sh"                 # una LIB retirada (sin cableado)
printf 'exit 0\n' > "$E8H/.claude/hooks/mi-hook-usuario-e8.sh"      # hook PROPIO del usuario, ajeno al brain
printf '%s' '{"hooks":{"PreToolUse":[
  {"hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/rama-vieja.sh\"","shell":"bash"}]},
  {"hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/mi-hook-usuario-e8.sh\"","shell":"bash"}]}
]}}' > "$E8H/.claude/settings.json"
e8out1="$(HOME="$E8H" bash "$INSTALLER" 2>&1)"
{ [ ! -f "$E8H/.claude/hooks/rama-vieja.sh" ] && [ ! -f "$E8H/.claude/hooks/juez-comun.sh" ]; } \
  && ok "e7b: 1ª corrida — borró el hook y la lib retirados de ~/.claude/hooks" \
  || bad "e7b: un hook o una lib retirados sobrevivieron a install-brain"
grep -q 'rama-vieja' "$E8H/.claude/settings.json" 2>/dev/null \
  && bad "e7b: rama-vieja sigue cableado en settings.json tras install-brain" \
  || ok "e7b: rama-vieja quedó de-cableado de settings.json"
printf '%s' "$e8out1" | grep -qE "poda:.*'rama-vieja'.*retirado.*avisar del síntoma" \
  && ok "e7b: install-brain LO DICE — reporta el nombre + el motivo del MANIFEST (poda no silenciosa)" \
  || bad "e7b: install-brain no reportó la poda de rama-vieja con nombre+motivo; got: $(printf '%s' "$e8out1" | grep -i 'rama-vieja')"
[ -f "$E8H/.claude/hooks/mi-hook-usuario-e8.sh" ] \
  && ok "e7b: el hook PROPIO del usuario (ajeno al brain) NO se tocó" \
  || bad "e7b: ¡install-brain borró un hook ajeno del usuario!"
grep -q 'mi-hook-usuario-e8' "$E8H/.claude/settings.json" 2>/dev/null \
  && ok "e7b: el cableado del hook propio del usuario SIGUE intacto en settings.json" \
  || bad "e7b: ¡install-brain de-cableó un hook ajeno del usuario!"
# Idempotencia: 2ª corrida sin nada que podar → sin el mensaje de poda, sin error, hook propio intacto.
e8out2="$(HOME="$E8H" bash "$INSTALLER" 2>&1)"; e8rc2=$?
[ "$e8rc2" = 0 ] && ok "e7b: 2ª corrida (idempotente) sale con éxito (exit 0)" || bad "e7b: 2ª corrida falló (exit $e8rc2)"
printf '%s' "$e8out2" | grep -q "poda:.*rama-vieja" \
  && bad "e7b: la 2ª corrida REPORTÓ podar rama-vieja de nuevo (no era idempotente — ya no había nada que hacer)" \
  || ok "e7b: 2ª corrida NO reporta re-podar rama-vieja (ya no hay nada que hacer; idempotente y silenciosa)"
rm -rf "$E8H"
