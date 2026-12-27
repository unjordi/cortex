MF="$HOOKS/MANIFEST"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e6c) doc=realidad: cada kind=hook del MANIFEST aparece en el árbol del README (sA2/B1) =="
# El árbol del README omitía recordar-cosechar/recordar-unificar-cerebro/barrer-ramas → doc que miente.
# Tier `retirado` (lápidas) se EXCLUYE a propósito: un hook muerto NO debe seguir en el árbol de hooks
# VIVOS — lo contrario sería la MISMA doc que miente que este chequeo existe para cazar.
RM="$SCRIPT_DIR/README.md"
if [ ! -f "$RM" ] || [ ! -f "$MF" ]; then
  bad "e6c: falta README.md o MANIFEST"
else
  miss_rm=0
  for b in $(awk '$1!~/^#/ && NF>=3 && $2!="retirado" && $3=="hook"{print $1}' "$MF"); do
    grep -qF "\`$b.sh\`" "$RM" || { bad "e6c: el hook '$b' del MANIFEST NO aparece en el árbol del README"; miss_rm=1; }
  done
  [ "$miss_rm" = 0 ] && ok "e6c: todo kind=hook del MANIFEST está documentado en el README"
fi
GEN="$SCRIPT_DIR/../docs/flowcharts/gen-leyenda-arbol.sh"
# e6c4: la leyenda que produce el generador es la que los charts traen incrustada (byte a byte).
if [ -f "$GEN" ]; then
  if bash "$GEN" --check >/dev/null 2>&1; then
    ok "e6c4: la leyenda incrustada en cada .dot es byte-igual a la que genera el árbol del README"
  else
    bad "e6c4: DRIFT de leyenda — algún .dot quedó con una leyenda vieja (corre: bash docs/flowcharts/gen-leyenda-arbol.sh --check para ver cuál, y --inject <f> para regenerarlo)"
  fi
fi

# e6c5: el .svg es una copia DERIVADA del .dot — si alguien edita el .dot y olvida regenerar, el .svg queda
# RANCIO (el dibujo dice algo distinto a su fuente). Se comprueba que el .svg sea el RENDER del .dot VIGENTE
# comparando el TEXTO VISIBLE de los nodos: inmune a la versión de graphviz (cambia coordenadas/ids, NO el
# texto de las etiquetas) porque se comparan los TOKENS de palabra ordenados, no los bytes. «retirado-como-
# vivo» NO se decide aquí — es de f3 sobre el .dot (parser con marca de retiro por línea); un .svg rancio que
# muestre un retirado vivo se caza porque su texto DIFIERE del render del .dot limpio.
FCDIR="$SCRIPT_DIR/../docs/flowcharts"
if command -v dot >/dev/null 2>&1 && [ -d "$FCDIR" ]; then
  # texto visible del SVG → un token de palabra por línea, ordenado (robusto a coordenadas/orden/agrupación)
  _svgtok() { sed 's/&#45;/-/g' | grep -oE '<text[^>]*>[^<]*</text>' | sed -E 's/<[^>]+>//g' | tr -s ' \t' '\n' | grep -v '^$' | LC_ALL=C sort; }
  svg_mal=""; svg_n=0
  for f in "$FCDIR"/[0-9]*.dot; do
    [ -e "$f" ] || continue
    sv="${f%.dot}.svg"
    [ -e "$sv" ] || { svg_mal="$svg_mal $(basename "$f"):sin-svg"; continue; }
    svg_n=$((svg_n+1))
    comp=$(_svgtok < "$sv")
    fresh=$(dot -Tsvg "$f" 2>/dev/null | _svgtok)
    [ "$comp" = "$fresh" ] || svg_mal="$svg_mal $(basename "$sv"):rancio"
  done
  if [ "$svg_n" -gt 0 ] && [ -z "$svg_mal" ]; then
    ok "e6c5: los $svg_n .svg son el render VIGENTE de su .dot (texto idéntico; retirado-como-vivo lo cubre f3)"
  elif [ "$svg_n" = 0 ]; then
    bad "e6c5: no encontré .dot/.svg en $FCDIR (¿se dejaron de commitear?)"
  else
    bad "e6c5: .svg RANCIO (su texto ≠ el render del .dot) —$svg_mal — regenéralos con: bash docs/flowcharts/gen-charts.sh --force"
  fi
else
  echo "  SKIP e6c5: sin graphviz (dot) — el render-compare del .svg se prueba donde dot exista"
fi
