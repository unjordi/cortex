echo ""
echo "== (mt) md-a-tex-pdf: un .md con acentos y un recuadro sale como PDF legible y deja su .tex =="
MT="$(mktemp -d "${TMPDIR:-/tmp}/brain-mt.XXXXXX")"; MTS="$SCRIPT_DIR/skills/md-a-tex-pdf/scripts/md2texpdf.sh"
printf -- '---\ntitle: "Informe"\n---\n\nLa cotización ya salió.\n\n::: aviso\nRevisar el año\n:::\n' > "$MT/informe.md"; printf 'x\n\n```{=latex}\n\\input{no-esta.tex}\n```\n' > "$MT/roto.md"
if ! command -v pandoc >/dev/null || ! command -v tectonic >/dev/null || ! command -v pdftotext >/dev/null; then echo "  SKIP: mt: faltan pandoc, tectonic o pdftotext"
else
  bash "$MTS" "$MT/informe.md" --out "$MT/sale" > "$MT/log" 2>&1; rc=$?; t="$(pdftotext "$MT/sale/informe.pdf" - 2>/dev/null)"
  case "$rc $t" in "0 "*"cotización ya salió"*Aviso*"Revisar el año"*) [ -s "$MT/sale/informe.tex" ];; *) false;; esac \
    && ok "mt: el PDF trae el texto con sus acentos y el recuadro con su título, y el .tex se queda para retocarlo" || bad "mt: el PDF no trae lo escrito o no quedó el .tex (salió $rc): $(tail -3 "$MT/log")"
  bash "$MTS" "$MT/roto.md" --out "$MT/sale" > "$MT/log" 2>&1; rc=$?
  [ "$rc" = 1 ] && grep -q 'no-esta.tex' "$MT/log" && ok "mt: si falta un archivo incluido, falla y dice cuál" || bad "mt: dio por bueno un documento al que le falta un archivo, o no dijo cuál (salió $rc): $(tail -3 "$MT/log")"
fi
rm -rf "$MT"
