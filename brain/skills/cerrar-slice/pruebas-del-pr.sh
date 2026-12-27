# shellcheck shell=bash
# pruebas-del-pr.sh — qué pruebas agrega, cambia o borra un PR, y qué código toca. Lo usa cerrar-slice.sh.
# Si el repo tiene adaptador (skill estandar-pruebas §7), las pruebas son las que lista; si no, los archivos que casan con CS_PATRON_PRUEBA.
# Con registro y sin adaptador no hay forma de saberlas: se detiene, igual que gate-registro.sh. El llamador define `_err`.
CS_PATRON_PRUEBA='(^|/)(tests?|__tests__|spec)/|(^|/)test-[^/]*\.(sh|ps1)$|Tests?\.cs$|[._-](test|spec)\.[A-Za-z0-9]+$|_test\.(go|py)$|(^|/)test_[^/]*\.py$'

# pruebas_del_pr <base> <rama>: una línea "<A|M|D><TAB><prueba>" por cada una. La base es el ancestro común, para no contar lo que otros
# integraron mientras tanto.
pruebas_del_pr() {
  local adap=".claude/estandar-pruebas-adaptador.sh" base rama="$2" t l r
  base="$(git merge-base "$1" "$rama" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $rama para saber qué pruebas toca."
  if ! git cat-file -e "$rama:$adap" 2>/dev/null; then
    ! git cat-file -e "$rama:docs/registro-pruebas.tsv" 2>/dev/null || _err "el repo lleva registro de pruebas (docs/registro-pruebas.tsv) pero falta su adaptador ($adap): no puedo saber qué pruebas toca el PR."
    git -c core.quotePath=false diff --no-renames --name-status "$base" "$rama" | awk -F'\t' '{ l = substr($1, 1, 1); print (l == "T" ? "M" : l) "\t" $2 }' | while IFS="$(printf '\t')" read -r l r; do
      case "$r" in *.md) continue ;; esac
      ! printf '%s\n' "$r" | grep -qE "$CS_PATRON_PRUEBA" || printf '%s\t%s\n' "$l" "$r"
    done
    return 0
  fi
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

# Desde cuándo lo que se programa lleva su auditoría y su prueba en CUALQUIER repo, aunque no haya auditado lo anterior: el momento del
# release que lo estrena, en segundos desde 1970 (date +%s). ESTE es su único lugar, y se pone al hacer el release. Vacía no hay corte: solo
# cuenta como anterior lo que ya está en develop.
CORTE_AUDITORIA='1798339373'

# _antes_del_corte <commit> <rama>: con corte, el último commit de la rama escrito antes. Vacío si no hay.
_antes_del_corte() { [ -z "$CORTE_AUDITORIA" ] || git log --topo-order --format='%H %at' "$1..$2" | awk -v c="$CORTE_AUDITORIA" '$2 < c { print $1; exit }'; }

# codigo_tocado <base> <rama>: las rutas que el PR agrega o cambia, para pedirles su prueba. Con corte, solo las que se tocaron después.
codigo_tocado() {
  local base c; base="$(git merge-base "$1" "$2" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $2 para saber qué código toca."
  c="$(_antes_del_corte "$base" "$2")"; [ -n "$c" ] || c="$base"
  { git -c core.quotePath=false diff --no-renames --diff-filter=AMT --name-only "$base" "$2"; echo; git -c core.quotePath=false diff --no-renames --diff-filter=AMT --name-only "$c" "$2"; } \
    | awk '$0 == "" { dos = 1; next } !dos { uno[$0] = 1; next } $0 in uno'
}

# pruebas_viejas <base> <rama>: "<huella><TAB><prueba>" de lo que no pide fila: lo que ya vivía en el ancestro común y, con corte, en el último
# commit de la rama escrito antes. Se compara la fecha de AUTOR, que sobrevive a un rebase o un amend. Límites, los tres de los días del corte:
#   · una ramita que entró a la mini aplastada después del corte trae commit de hoy: sus pruebas de antes salen nuevas
#   · el árbol de ese commit puede traer debajo uno posterior, intercalado por un rebase o un merge: sus pruebas salen viejas
#   · lo que se escribió antes y se commiteó después cuenta como nuevo
pruebas_viejas() {
  local adap=".claude/estandar-pruebas-adaptador.sh" base t c arboles
  base="$(git merge-base "$1" "$2" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $2 para saber qué pruebas son nuevas."
  arboles="$base $(_antes_del_corte "$base" "$2")"
  t="$(mktemp -d)"; git show "$2:$adap" > "$t/adap.sh"
  for c in $arboles; do
    mkdir "$t/a"; git archive "$c" | tar -xf - -C "$t/a" || { rm -rf "$t"; _err "no pude leer el contenido de $c para saber qué pruebas son nuevas."; }
    # shellcheck source=/dev/null
    ( cd "$t/a" && . "$t/adap.sh" && adaptador_listar_pruebas ) 2>/dev/null; rm -rf "$t/a"
  done
  rm -rf "$t"
}

# no_vistas <base> <rama>: archivos del PR que por su nombre parecen prueba y que el adaptador no ve (quitarlos no cambia lo que lista). Pueden
# ser pruebas de otro lenguaje, o datos y utilerías; se dicen, no frenan.
no_vistas() {
  local adap=".claude/estandar-pruebas-adaptador.sh" t f antes
  t="$(mktemp -d)"; git show "$2:$adap" > "$t/adap.sh"; mkdir "$t/a"; git archive "$2" | tar -xf - -C "$t/a"
  # shellcheck source=/dev/null
  lista() { ( cd "$t/a" && . "$t/adap.sh" && adaptador_listar_pruebas ) 2>/dev/null | cksum; }
  antes="$(lista)"
  git -c core.quotePath=false diff --no-renames --name-only --diff-filter=AMT "$(git merge-base "$1" "$2")" "$2" | grep -E "$CS_PATRON_PRUEBA" | grep -v '\.md$' | while IFS= read -r f; do
    [ -f "$t/a/$f" ] || continue
    mv "$t/a/$f" "$t/f"; [ "$(lista)" != "$antes" ] || printf '  · %s\n' "$f"; mv "$t/f" "$t/a/$f"
  done
  rm -rf "$t"
}
