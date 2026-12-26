# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (h) limpiar-residuo: barre por EDAD (nunca por cantidad) solo patrones RECONOCIDOS, fail-open =="
# Un respaldo existe para recuperar un desastre: se poda por EDAD, nunca "los primeros N", y solo lo que casa con un patrón conocido.
HRESIDUO="$HOOKS/limpiar.sh"
HHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-hresiduo.XXXXXX")"; HTMP="$(mktemp -d "${TMPDIR:-/tmp}/brain-hresiduo-tmp.XXXXXX")"
HRB="$HHOME/.claude/reubicar-backups"; HBR="$HHOME/.claude/memory/.barrer-ramas"; mkdir -p "$HRB" "$HBR"
_old() { touch -t "$(date -v-"${1}"d +%Y%m%d%H%M 2>/dev/null || date -d "-${1} days" +%Y%m%d%H%M)" "$2"; }
h_corre() { CLAUDE_CONFIG_DIR="$HHOME/.claude" TMPDIR="$HTMP" bash "$HRESIDUO" residuo "$@" 2>&1; }
# viejos de cada clase (pasados de SU umbral: 90, 60 y 7 días) …
HVIEJOS="$HRB/a.1.pre-reubicar.jsonl $HRB/a.2.t2 $HBR/11.log $HBR/11.worktrees.log $HBR/11.merge $HBR/11 $HTMP/acg-mrdest-vieja"
# … lo que se queda: los mismos patrones dentro del umbral, y lo ajeno aunque sea viejísimo
HQUEDAN="$HRB/b.1.pre-reubicar.jsonl $HRB/b.2.t2 $HBR/22.log $HBR/22 $HTMP/acg-mrdest-nueva $HRB/README.md $HBR/notas.md $HTMP/otro-archivo"
h_monta() { local f; for f in $HVIEJOS $HQUEDAN; do case "$f" in *.t2) mkdir -p "$f"; : > "$f/x" ;; *) : > "$f" ;; esac; done
  _old 100 "$HRB/a.1.pre-reubicar.jsonl"; _old 100 "$HRB/a.2.t2"; for f in "$HBR"/11*; do _old 70 "$f"; done; _old 10 "$HTMP/acg-mrdest-vieja"
  _old 80 "$HRB/b.1.pre-reubicar.jsonl"; _old 80 "$HRB/b.2.t2"; _old 50 "$HBR/22.log"; _old 50 "$HBR/22"; _old 5 "$HTMP/acg-mrdest-nueva"
  for f in "$HRB/README.md" "$HBR/notas.md" "$HTMP/otro-archivo"; do _old 400 "$f"; done; }
h_faltan() { local f; for f in "$@"; do [ -e "$f" ] || printf ' %s' "${f##*/}"; done; }
h_monta; o="$(h_corre --dry-run)"; r=""; for f in $HVIEJOS; do printf '%s' "$o" | grep -qF "borraría $f " || r="$r ${f##*/}"; done
{ [ -z "$r" ] && [ -z "$(h_faltan $HVIEJOS $HQUEDAN)" ] && printf '%s' "$o" | grep -q ': 7 elemento(s)'; } \
  && ok "h: --dry-run lista los 7 viejos y no borra nada" || bad "h: --dry-run borró algo o no listó lo viejo: sin listar[$r] borrado[$(h_faltan $HVIEJOS $HQUEDAN)]"
o="$(h_corre)"; r=""; for f in $HVIEJOS; do [ -e "$f" ] && r="$r ${f##*/}"; done
{ [ -z "$r" ] && printf '%s' "$o" | grep -q ': 7 elemento(s)'; } \
  && ok "h: barre lo que pasó su umbral en cada clase y dice cuánto" || bad "h: dejó residuo viejo[$r] o contó mal: $(printf '%s' "$o" | tail -1)"
[ -z "$(h_faltan $HQUEDAN)" ] && ok "h: lo que no llega a su umbral y lo ajeno, por viejo que sea, se queda" || bad "h: borró lo que debía quedarse:$(h_faltan $HQUEDAN)"
h_monta; h_corre --dias-backups=200 --dias-logs=75 --dias-tmp=20 >/dev/null; r="$(h_faltan $HVIEJOS)"; h_corre --dias-backups=70 >/dev/null
{ [ -z "$r" ] && [ ! -e "$HRB/b.1.pre-reubicar.jsonl" ] && [ -e "$HBR/22.log" ]; } && ok "h: cada umbral se sube y se baja con su bandera" || bad "h: las banderas de umbral no gobiernan el barrido (borrados de más:[$r])"
h_monta; h_corre --flag-inventado >/dev/null; rc=$?
{ [ "$rc" -ne 0 ] && [ -z "$(h_faltan $HVIEJOS)" ]; } && ok "h: con una opción desconocida sale con error y no borra" || bad "h: una opción desconocida no lo detuvo (rc=$rc)"
rm -rf "$HHOME" "$HTMP"
