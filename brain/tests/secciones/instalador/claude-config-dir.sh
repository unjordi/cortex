# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (ccd) install-brain honra CLAUDE_CONFIG_DIR (el override de Claude Code para ~/.claude) =="
# Antes install-brain hardcodeaba ~/.claude e IGNORABA CLAUDE_CONFIG_DIR → con el override puesto, el cerebro
# se instalaba en el lugar EQUIVOCADO (~/.claude) y Claude Code, que lee de CLAUDE_CONFIG_DIR, no lo veía.
CCDHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-ccd.XXXXXX")"; CCDCFG="$CCDHOME/cfg-alt"
HOME="$CCDHOME" CLAUDE_CONFIG_DIR="$CCDCFG" bash "$INSTALLER" >/dev/null 2>&1
# los hooks/skills/settings van al CLAUDE_CONFIG_DIR, NO a ~/.claude
[ -f "$CCDCFG/hooks/proteger-arbol.sh" ] \
  && ok "ccd: los hooks se instalan en \$CLAUDE_CONFIG_DIR/hooks (no en ~/.claude)" \
  || bad "ccd: los hooks NO llegaron a \$CLAUDE_CONFIG_DIR/hooks (install-brain ignoró el override)"
[ -f "$CCDCFG/settings.json" ] \
  && ok "ccd: settings.json se escribe en \$CLAUDE_CONFIG_DIR" \
  || bad "ccd: no hay settings.json en \$CLAUDE_CONFIG_DIR"
[ -f "$CCDCFG/skills/cerrar-slice/SKILL.md" ] \
  && ok "ccd: las skills se instalan en \$CLAUDE_CONFIG_DIR/skills" \
  || bad "ccd: las skills NO llegaron a \$CLAUDE_CONFIG_DIR/skills"
# NADA se filtró a ~/.claude (la ruta vieja hardcodeada)
[ ! -d "$CCDHOME/.claude" ] \
  && ok "ccd: con CLAUDE_CONFIG_DIR puesto, NADA se escribe en ~/.claude (no se filtra a la ruta vieja)" \
  || bad "ccd: install-brain TODAVÍA tocó ~/.claude pese al override"
# el comando del hook en settings.json apunta a \$CLAUDE_CONFIG_DIR/hooks (no al ~/.claude literal)
if command -v jq >/dev/null 2>&1; then
  cmd="$(jq -r '[.hooks[]?[]?.hooks[]?.command] | map(select(test("proteger-arbol"))) | first // ""' "$CCDCFG/settings.json" 2>/dev/null)"
  { [ -n "$cmd" ] && echo '{}' | HOME="$CCDHOME" CLAUDE_CONFIG_DIR="$CCDCFG" bash -c "$cmd" >/dev/null 2>&1; } \
    && ok "ccd: el comando cableado CORRE el hook instalado en \$CLAUDE_CONFIG_DIR" \
    || bad "ccd: el comando cableado no encuentra el hook (cmd='$cmd')"
else
  echo "  SKIP ccd: sin jq para inspeccionar el comando del hook"
fi
# (La sub-prueba de dedupe POR-REPO se retiró con el cerebro por-repo: ya no hay copias del
#  cerebro por-repo ni cláusula de dedupe; el cerebro vive solo en global.)
# agentes-costo.json: install lo escribe en $CLAUDE_CONFIG_DIR; delegacion-comun debe LEERLO del mismo dir.
[ -f "$CCDCFG/agentes-costo.json" ] \
  && ok "ccd: install escribe agentes-costo.json en \$CLAUDE_CONFIG_DIR" \
  || bad "ccd: agentes-costo.json NO quedó en \$CLAUDE_CONFIG_DIR"
ccd_regf="$(CLAUDE_CONFIG_DIR="$CCDCFG" bash -c '. "'"$HOOKS"'/delegacion-comun.sh" 2>/dev/null; printf "%s" "${REG_FILE:-}"')"
[ "$ccd_regf" = "$CCDCFG/agentes-costo.json" ] \
  && ok "ccd: delegacion-comun LEE agentes-costo.json del mismo \$CLAUDE_CONFIG_DIR donde install lo escribió" \
  || bad "ccd: delegacion-comun resuelve REG_FILE a la ruta vieja (got '$ccd_regf', esperado '\$CCDCFG/agentes-costo.json')"
rm -rf "$CCDHOME"
