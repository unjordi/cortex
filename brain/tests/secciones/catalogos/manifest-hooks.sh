# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e2) drift-check: el MANIFEST es la FUENTE ÚNICA — install/uninstall coinciden (A4) =="
MF="$HOOKS/MANIFEST"
if [ ! -f "$MF" ]; then
  bad "drift: falta el MANIFEST ($MF)"
else
  # (1) todo *.sh de brain/hooks está declarado en el manifiesto (ningún hook queda fuera de la fuente única)
  miss_mf=0
  for f in "$HOOKS"/*.sh; do
    b="$(basename "$f" .sh)"
    awk '$1!~/^#/ && NF>=3{print $1}' "$MF" | grep -qxF "$b" || { bad "drift: $b.sh NO está en el MANIFEST (hook sin tier declarado)"; miss_mf=1; }
  done
  [ "$miss_mf" = 0 ] && ok "drift: todo *.sh de brain/hooks está declarado en el MANIFEST"
  # (2) toda entrada del manifiesto tiene su archivo — EXCEPTO tier `retirado` (la LÁPIDA): su .sh se
  #     borró de brain/hooks/ a propósito; exigirlo aquí rompería la lápida misma (un consumidor que no
  #     filtre por tier explícito se traga un `retirado` como si fuera un hook vivo).
  miss_file=0
  for b in $(awk '$1!~/^#/ && NF>=3 && $2!="retirado"{print $1}' "$MF"); do
    [ -f "$HOOKS/$b.sh" ] || { bad "drift: el MANIFEST lista '$b' pero falta $HOOKS/$b.sh"; miss_file=1; }
  done
  [ "$miss_file" = 0 ] && ok "drift: toda entrada del MANIFEST (no-retirada) tiene su .sh"
  # Que lo instalado y lo cableado salgan del MANIFEST lo miden, corriendo el instalador, "set exacto" y e7.
fi
