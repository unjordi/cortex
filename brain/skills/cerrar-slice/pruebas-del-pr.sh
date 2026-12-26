# shellcheck shell=bash
# pruebas-del-pr.sh — si un PR pide revisión, y qué pruebas agrega, cambia o borra. Una sola definición para cerrar-slice.sh y para el pipeline (revision-ci.sh).
# Si el repo tiene adaptador (skill estandar-pruebas §7), las pruebas son las que lista; si no, los archivos que casan con CS_PATRON_PRUEBA.
# Con registro y sin adaptador no hay forma de saberlas: se detiene, igual que gate-registro.sh. El llamador define `_err`.
CS_PATRON_PRUEBA='(^|/)(tests?|__tests__|spec)/|(^|/)test-[^/]*\.(sh|ps1)$|Tests?\.cs$|[._-](test|spec)\.[A-Za-z0-9]+$|_test\.(go|py)$|(^|/)test_[^/]*\.py$'

# pide_revision <base> <rama>: sale 0 si el PR toca algún archivo que no sea .md.
pide_revision() {
  local base; base="$(git merge-base "$1" "$2" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $2 para saber qué toca el PR."
  [ -n "$(git -c core.quotePath=false diff --no-renames --name-only "$base" "$2" | grep -v '\.md$')" ]
}
# nombra_commit <texto> <sha>: sale 0 si el texto trae ese commit, con 7 o más de sus caracteres.
nombra_commit() { local h; for h in $(printf '%s' "$1" | grep -oE '[0-9a-f]{7,40}'); do case "$2" in "$h"*) return 0 ;; esac; done; return 1; }

# sin_defensa <base> <rama> <texto de la revisión>: para un PR de código que no agrega ni cambia pruebas. Una línea por cada archivo que no es
# .md ni de prueba y que la revisión no explica con "Defiende <archivo>: <nombre exacto de la prueba>" o "Sin prueba <archivo>: <por qué>".
# La prueba citada tiene que ser una de las que lista el adaptador; en un repo sin adaptador basta con que la línea esté.
sin_defensa() {
  local base f d t vivas="" adap=".claude/estandar-pruebas-adaptador.sh"
  base="$(git merge-base "$1" "$2" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $2 para saber qué toca el PR."
  if git cat-file -e "$2:$adap" 2>/dev/null; then
    t="$(mktemp -d)"; git archive "$2" | tar -xf - -C "$t"; vivas="$( cd "$t" && . "./$adap" && adaptador_listar_pruebas 2>/dev/null | cut -f2- )"; rm -rf "$t"
    [ -n "$vivas" ] || _err "el adaptador no listó ninguna prueba en $2: no puedo comprobar las que cita la revisión."
  fi
  git -c core.quotePath=false diff --no-renames --name-only "$base" "$2" | while IFS= read -r f; do
    case "$f" in *.md) continue ;; esac
    ! printf '%s\n' "$f" | grep -qE "$CS_PATRON_PRUEBA" || continue
    d="$(printf '%s\n' "$3" | F="$f" awk '{ sub(/\r$/, ""); sub(/^[ \t]+/, ""); s = "Sin prueba " ENVIRON["F"] ": "; d = "Defiende " ENVIRON["F"] ": " }
      index($0, s) == 1 && length($0) > length(s) { print "sin"; exit } index($0, d) == 1 && length($0) > length(d) { print substr($0, length(d) + 1); exit }')"
    if [ -z "$d" ]; then printf '  · %s: sin explicar\n' "$f"
    elif [ "$d" != sin ] && [ -n "$vivas" ] && [ -z "$(printf '%s\n' "$vivas" | grep -xF -e "$d")" ]; then printf '  · %s: cita una prueba que no existe: %s\n' "$f" "$d"; fi
  done
}
PIDE_DEFENSA='el PR cambia código y no trae pruebas: la revisión explica cada archivo con una línea "Defiende <archivo>: <nombre exacto de la prueba>" o "Sin prueba <archivo>: <por qué>". Falta (arriba).'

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

# Desde cuándo lo que se programa lleva su fila de auditoría en CUALQUIER repo, aunque no haya auditado sus pruebas anteriores: el momento del
# release que lo estrena, en segundos desde 1970 (date +%s). ESTE es su único lugar, y se pone al hacer el release. Vacía no hay corte: solo
# cuenta como anterior lo que ya está en develop.
CORTE_AUDITORIA=''

# pruebas_viejas <base> <rama>: "<huella><TAB><prueba>" de lo que no pide fila: lo que ya vivía en el ancestro común y, con corte, en el último
# commit de la rama escrito antes. Se compara la fecha de AUTOR, que sobrevive a un rebase o un amend. Límites, los tres de los días del corte:
#   · una ramita que entró a la mini aplastada después del corte trae commit de hoy: sus pruebas de antes salen nuevas
#   · el árbol de ese commit puede traer debajo uno posterior, intercalado por un rebase o un merge: sus pruebas salen viejas
#   · lo que se escribió antes y se commiteó después cuenta como nuevo
pruebas_viejas() {
  local adap=".claude/estandar-pruebas-adaptador.sh" base t c arboles
  base="$(git merge-base "$1" "$2" 2>/dev/null)" || _err "no encuentro el ancestro común de $1 y $2 para saber qué pruebas son nuevas."
  arboles="$base"
  if [ -n "$CORTE_AUDITORIA" ]; then arboles="$arboles $(git log --topo-order --format='%H %at' "$base..$2" | awk -v c="$CORTE_AUDITORIA" '$2 < c { print $1; exit }')"; fi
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
