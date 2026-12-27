echo ""
echo "== (sn) lo que se instala en la máquina de otra persona no habla de quien lo escribió =="
# A quién no se nombra: al dueño del repo (sale de la dirección en bootstrap.sh, así que se sabe aunque el clon traiga un solo commit) y a
# quienes firman los commits, por cada palabra de su nombre de 4 letras o más. "Claude" es el producto. Su dirección, el identificador de la
# extensión y los campos donde va el autor sí lo llevan. Los .ts de term-broker son copia exacta de otro repo y no se editan aquí.
SNR="$(cd "$SCRIPT_DIR/.." && pwd)"
sn_nombres() { { sed -nE 's#^REPO_URL="https://github.com/([^/]+)/.*#\1#p' "$SNR/bootstrap.sh"; git -C "$SNR" log --format=%an 2>/dev/null | grep -v '\[bot\]' | tr ' ' '\n'; } | grep -E '^[[:alpha:]-]{4,}$' | grep -vx Claude | LC_ALL=C sort -u | paste -sd'|' -; }
sn() {   # <raíz>: dónde nombra a alguien o cita una conversación, en lo que se instala
  local d=(); for x in brain src macos windows bin install.sh uninstall.sh bootstrap.sh bootstrap.ps1; do [ ! -e "$1/$x" ] || d+=("$x"); done
  ( cd "$1"; { git -c core.quotepath=off ls-files -co --exclude-standard -- "${d[@]}" 2>/dev/null | grep -vE '^brain/(tests/|test-brain\.sh)|/pruebas/|^src/term-broker/[^/]*\.ts$' | tr '\n' '\0' | xargs -0 grep -nIwE -e "$SNA" /dev/null \
      | grep -vE "(github\.com|githubusercontent\.com|io\.github\.)[/:.]?($SNA)|($SNA)/[a-z]|@($SNA)\.github|\"(Name|Publisher)\""
    git -c core.quotepath=off ls-files -co --exclude-standard -- "${d[@]}" 2>/dev/null | grep -vE '^brain/(tests/|test-brain\.sh)|/pruebas/|^src/term-broker/[^/]*\.ts$' | tr '\n' '\0' | xargs -0 grep -nIE -e '\[user[ ,]+20[0-9]{2}-' -e 'decisión (de )?[a-záéíóúñ]+,? 20[0-9]{2}-' /dev/null; } | cut -c1-160 )
}
SNA="$(sn_nombres)"; SN="$(mktemp -d "${TMPDIR:-/tmp}/brain-sn.XXXXXX")"; mkdir -p "$SN/brain/hooks" "$SN/macos/Sources" "$SN/brain/tests"; git -C "$SN" init -q; _u="${SNA%%|*}"
printf '# regla de %s\n# https://github.com/%s/cortex\n# lo dice Claude Code\n' "$_u" "$_u" > "$SN/brain/hooks/x.sh"; echo '# va así [user 2026-01-02: "hazlo"]' > "$SN/brain/instala.sh"; echo "// como pidió $_u" > "$SN/macos/Sources/Panel año.swift"; echo "# $_u" > "$SN/brain/tests/t.sh"
a="$(sn "$SN" | cut -d: -f1,2 | LC_ALL=C sort | tr '\n' ' ')"; r="$(sn "$SNR")"
[ "$a" = "brain/hooks/x.sh:1 brain/instala.sh:1 macos/Sources/Panel año.swift:1 " ] && [ -z "$r" ] && ok "sn: nada de lo que se instala, tampoco los widgets, nombra a sus autores ni cita sus conversaciones" \
  || bad "sn: lo que se instala nombra a una persona o cita una conversación, o la revisión no ve los casos de prueba (halló: $a): $(printf '%s' "$r" | head -5)"
rm -rf "$SN"
