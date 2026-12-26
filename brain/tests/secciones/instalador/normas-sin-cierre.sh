# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (c3) anti-pérdida: BEGIN cortex SIN su END → NO tocar (no comerse la sección personal) =="
# Caso peligroso: un CLAUDE.md con BEGIN pero sin END (truncado / corrida previa a medias). El awk pondría
# skip=1 para siempre y borraría TODO lo posterior al BEGIN. La guarda debe DETECTARLO y no tocar el archivo.
FAKEHOME4="$(mktemp -d "${TMPDIR:-/tmp}/brain-noend.XXXXXX")"
mkdir -p "$FAKEHOME4/.claude"
G4="$FAKEHOME4/.claude/CLAUDE.md"
printf 'seccion PERSONAL imprescindible\n\n<!-- BEGIN cortex -->\nbloque a medias sin cierre\nMAS config personal DESPUES del begin\n<!-- brain:import-aliases -->\n@aliases-activos.md\n' > "$G4"
G4_before="$(cat "$G4")"
HOME="$FAKEHOME4" bash "$INSTALLER" >/dev/null 2>&1
# fail-safe: no debió reescribir el archivo en ese caso (queda idéntico)
[ "$(cat "$G4")" = "$G4_before" ] && ok "c3: archivo intacto (no tocado ante BEGIN sin END)" || bad "c3: modificó un archivo con BEGIN sin END"
rm -rf "$FAKEHOME4"
