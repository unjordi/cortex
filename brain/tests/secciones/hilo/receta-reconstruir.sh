# ═════════════════════════════════════════════════════════════════════════════════════════════════════
echo ""
echo "== (b-rc) reconstruir-contexto: red de emergencia cableada y ALCANZABLE =="
# Una red de emergencia con un [[link]] colgado se rompe en silencio: nadie la encuentra cuando hace falta.
RC_SK="$SCRIPT_DIR/skills/reconstruir-contexto/SKILL.md"
# El skill TRAE wikilinks y ninguno queda COLGADO: cada uno resuelve a un brain/skills/<name> real.
#     Exigir ≥1 link evita el falso PASS en vacío si el skill está ausente (fallaría el setup en silencio).
rc_links="$(grep -oE '\[\[[a-z0-9-]+\]\]' "$RC_SK" 2>/dev/null | tr -d '[]' | sort -u)"
rc_colgados=""
for _l in $rc_links; do
  [ -d "$SCRIPT_DIR/skills/$_l" ] || rc_colgados="$rc_colgados $_l"
done
{ [ -n "$rc_links" ] && [ -z "$rc_colgados" ]; } \
  && ok "reconstruir-contexto: todos sus [[links]] resuelven a skills reales (red sin cabos colgados)" \
  || bad "reconstruir-contexto: [[links]] ausentes o COLGADOS →${rc_colgados:- (ninguno)}"
