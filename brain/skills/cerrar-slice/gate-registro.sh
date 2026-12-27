# shellcheck shell=bash
# gate-registro.sh — el gate del registro de auditoría de pruebas (estandar-pruebas §7), extraído de
# cerrar-slice.sh para poder probarlo en AISLAMIENTO (una historia real, no un grep del fuente).
# cerrar-slice.sh lo SOURCEA y lo invoca antes del merge. Requiere que el llamador defina `_err` (aborta).
#
# Una sola regla en todos los repos: toda prueba que el PR agrega o cambia lleva su fila. Las que ya estaban (pruebas_viejas, en
# pruebas-del-pr.sh) y siguen sin fila se cuentan y no frenan; las filas huérfanas o mal formadas y las fallas abiertas, sí.
# Juzga el contenido de la RAMA que se integra (la que resuelve _rango_slice del llamador), no el de la carpeta donde se corre: desde un clon
# parado en develop, el árbol de develop siempre está auditado. Sin rama que resolver, ya frenó el gate de gitleaks.
# También se detiene si el PR toca código que ninguna prueba defiende (sin_prueba, en sonda-registro.sh; qué detiene lo decide que-detiene.sh).
# Sin adaptador no se sabe qué pruebas hay ni qué defienden: con registro, o si el PR trae código o archivos que parecen prueba, se detiene y dice
# cómo ponerlo. Con corte, solo cuenta lo que se tocó después.
# Resuelve la sonda por BASH_SOURCE (no por $0) y la corre con `bash`: inmune a que install-brain no conserve el bit de ejecución.
_sonda_registro_gate() {
  local reg="docs/registro-pruebas.tsv" adap=".claude/estandar-pruebas-adaptador.sh" dir sonda rng ref arbol rc=0 otros tocados
  dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../estandar-pruebas" 2>/dev/null && pwd)"
  sonda="$dir/sonda-registro.sh"
  rng="$(_rango_slice)"; ref="${rng##*..}"; [ -n "$ref" ] || return 0
  if ! git cat-file -e "$ref:$adap" 2>/dev/null; then
    ! git cat-file -e "$ref:$reg" 2>/dev/null || _err "hay registro de pruebas ($reg) pero falta su adaptador ($adap): la sonda no puede enumerar las pruebas."
    [ -f "$dir/que-detiene.sh" ] || _err "no encuentro $dir/que-detiene.sh, que dice qué código necesita prueba. Reinstala el cerebro (install-brain) — NO integro a ciegas."
    # shellcheck source=/dev/null
    . "$dir/que-detiene.sh"; tocados="$(codigo_tocado "${rng%%..*}" "$ref")" || exit 1
    arbol="$(mktemp -d)"; git archive "$ref" | tar -xf - -C "$arbol" || _err "no pude leer el contenido de $ref para ver qué código toca — NO integro a ciegas."
    { printf '%s\n' "$tocados" | grep -vE "$CS_PATRON_PRUEBA" | ( cd "$arbol" && que_detiene ) | sed "s/^/C$(printf '\t')/"
      printf '%s\n' "${TOCA:-}" | while IFS="$(printf '\t')" read -r l r; do [ "$l" = D ] || printf '%s\n' "$tocados" | grep -qxF -e "$r" && printf '%s\t%s\n' "$l" "$r"; done; } > "$arbol.toca"
    rm -rf "$arbol"; tocados="$(cat "$arbol.toca")"; rm -f "$arbol.toca"
    printf '%s\n' "$tocados" | grep "^[ACM]$(printf '\t')" >/dev/null || return 0
    printf '%s\n' "$tocados" | sed "s/^C$(printf '\t')/  · código: /; s/^A$(printf '\t')/  · agrega: /; s/^M$(printf '\t')/  · cambia: /; s/^D$(printf '\t')/  · borra: /" | awk 'NR <= 20 { print } END { if (NR > 20) print "  … y " NR - 20 " más" }' >&2
    _err "el PR trae código o pruebas (arriba) y el repo no tiene adaptador ($adap), que es lo que dice qué pruebas hay y qué código defienden. En un repo de .NET: cp $dir/adaptador-dotnet.sh $adap. En otro lenguaje, escribe uno que defina lo que pide la cabecera de $sonda. Luego corre $sonda --llenar y audita las pruebas de este PR (estandar-pruebas §5)."
  fi
  [ -n "$dir" ] && [ -f "$sonda" ] || _err "no encuentro la sonda del registro de pruebas ($sonda): el candado no puede correr. Reinstala el cerebro (install-brain) o revisa la ruta — NO integro a ciegas."
  arbol="$(mktemp -d)"; mkdir "$arbol/r"; git archive "$ref" | tar -xf - -C "$arbol/r" || _err "no pude leer el contenido de $ref para revisar su registro de pruebas — NO integro a ciegas."
  pruebas_viejas "${rng%%..*}" "$ref" > "$arbol/viejas" || exit 1
  codigo_tocado "${rng%%..*}" "$ref" > "$arbol/toca" || exit 1
  [ -n "$CORTE_AUDITORIA" ] || echo "cerrar-slice: el corte de auditoría no tiene fecha: solo cuenta como anterior lo que ya está en develop." >&2
  ( cd "$arbol/r" && bash "$sonda" --cierre "$arbol/viejas" --tocados "$arbol/toca" --adaptador "./$adap" --registro "$reg" ) >&2 || rc=$?
  rm -rf "$arbol"
  [ "$rc" = 0 ] || _err "el registro de auditoría FRENA el cierre (lista arriba). Escribe la prueba que falta, audita cada una (estandar-pruebas §5) o arregla la falla, y deja su renglón en $reg antes de integrar."
  otros="$(no_vistas "${rng%%..*}" "$ref")"
  [ -z "$otros" ] || { _warn "estos archivos parecen prueba y el adaptador no los lista: nadie pidió su fila (si son datos o utilerías, está bien)."; printf '%s\n' "$otros" | awk 'NR <= 20 { print } END { if (NR > 20) print "  … y " NR - 20 " más" }' >&2; }
}
