echo ""
echo "== (sn) lo que se instala en la máquina de otra persona no habla de quien lo escribió =="
# Los nombres salen de quien ha hecho commits aquí, no de una lista. Las direcciones del repo sí los llevan.
sn() {   # <carpeta con lo que se instala>: dónde nombra a un autor o cita una conversación
  grep -rnIiwE -e "$SNA" "$1"/hooks "$1"/lib "$1"/norms "$1"/scripts "$1"/sesiones-master "$1"/skills "$1"/*.sh "$1"/catalogo.json 2>/dev/null | grep -viE "(github\.com|githubusercontent\.com|io\.github\.)[/:.]?($SNA)|($SNA)/[a-z]" | cut -c1-160
  grep -rnIE -e '\[user[ ,]+20[0-9]{2}-|decisión (de )?[a-záéíóúñ]+,? 20[0-9]{2}-' "$1"/hooks "$1"/lib "$1"/norms "$1"/skills 2>/dev/null | cut -c1-160
}
SNA="$(git -C "$SCRIPT_DIR" log --format=%an 2>/dev/null | grep -v '\[bot\]' | LC_ALL=C sort -u | sed 's/[][().*+?^$|\\]/\\&/g' | paste -sd'|' -)"
if [ -z "$SNA" ]; then echo "  SKIP: sn: sin historia de git no se sabe quién lo escribió"; else
  SN="$(mktemp -d "${TMPDIR:-/tmp}/brain-sn.XXXXXX")"; mkdir -p "$SN/hooks"; printf '# regla de %s\n# va así [user 2026-01-02: "hazlo"]\n# https://github.com/%s/cortex\n' "$(git -C "$SCRIPT_DIR" log -1 --format=%an)" "$(git -C "$SCRIPT_DIR" log -1 --format=%an)" > "$SN/hooks/x.sh"
  a="$(sn "$SN" | grep -c .)"; r="$(sn "$SCRIPT_DIR")"
  [ "$a" = 2 ] && [ -z "$r" ] && ok "sn: nada de lo que se instala nombra a sus autores ni cita sus conversaciones" || bad "sn: lo que se instala nombra a una persona o cita una conversación (de prueba halló $a de 2): $(printf '%s' "$r" | head -5)"
  rm -rf "$SN"
fi
