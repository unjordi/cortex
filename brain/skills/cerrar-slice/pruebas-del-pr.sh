# shellcheck shell=bash
# pruebas-del-pr.sh — qué pruebas agrega, cambia o borra un PR. Una sola definición para cerrar-slice.sh y para el pipeline (revision-ci.sh).
# Si el repo adoptó el registro de auditoría, las pruebas son las que lista su adaptador; si no, los archivos que casan con
# CS_PATRON_PRUEBA. Con registro y sin adaptador no hay forma de saberlas: se detiene, igual que gate-registro.sh. El llamador define `_err`.
CS_PATRON_PRUEBA='(^|/)(tests?|__tests__|spec)/|(^|/)test-[^/]*\.(sh|ps1)$|Tests?\.cs$|[._-](test|spec)\.[A-Za-z0-9]+$|_test\.(go|py)$|(^|/)test_[^/]*\.py$'

# pruebas_del_pr <base> <rama>: una línea "<A|M|D><TAB><prueba>" por cada una. La base es el ancestro común, para no contar lo que otros
# integraron mientras tanto.
pruebas_del_pr() {
  local adap=".claude/estandar-pruebas-adaptador.sh" base rama="$2" t l r
  base="$(git merge-base "$1" "$rama" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $rama para saber qué pruebas toca."
  if ! git cat-file -e "$rama:docs/registro-pruebas.tsv" 2>/dev/null; then
    git diff --no-renames --name-status "$base" "$rama" | awk -F'\t' '{ l = substr($1, 1, 1); print (l == "T" ? "M" : l) "\t" $2 }' | while IFS="$(printf '\t')" read -r l r; do
      ! printf '%s\n' "$r" | grep -qE "$CS_PATRON_PRUEBA" || printf '%s\t%s\n' "$l" "$r"
    done
    return 0
  fi
  git cat-file -e "$rama:$adap" 2>/dev/null || _err "el repo lleva registro de pruebas (docs/registro-pruebas.tsv) pero falta su adaptador ($adap): no puedo saber qué pruebas toca el PR."
  t="$(mktemp -d)"; mkdir "$t/antes" "$t/ahora"
  git archive "$base" | tar -xf - -C "$t/antes" && git archive "$rama" | tar -xf - -C "$t/ahora" || { rm -rf "$t"; _err "no pude leer el contenido de $base y $rama para comparar sus pruebas."; }
  # el adaptador de la rama lee los dos lados: si cambió la forma de calcular la huella, no salen todas como cambiadas
  # shellcheck source=/dev/null
  for l in antes ahora; do ( cd "$t/$l" && . "$t/ahora/$adap" && adaptador_listar_pruebas ) > "$t/$l.tsv" 2>/dev/null; done
  [ -s "$t/ahora.tsv" ] || { rm -rf "$t"; _err "el adaptador no listó ninguna prueba en $rama: no puedo saber cuáles toca el PR."; }
  awk -F'\t' -v antes="$t/antes.tsv" '
    BEGIN { while ((getline l < antes) > 0) { split(l, f, "\t"); fila[l] = 1; nombre[f[2]] = 1 } }
    { vive[$2] = 1; if (!($0 in fila) && !($2 in ya)) { ya[$2] = 1; print ($2 in nombre ? "M" : "A") "\t" $2 } }
    END { for (n in nombre) if (!(n in vive)) print "D\t" n }' "$t/ahora.tsv"
  rm -rf "$t"
}
