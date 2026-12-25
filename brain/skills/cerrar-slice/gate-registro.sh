# shellcheck shell=bash
# gate-registro.sh — el gate del registro de auditoría de pruebas (estandar-pruebas §7), extraído de
# cerrar-slice.sh para poder probarlo en AISLAMIENTO (una historia real, no un grep del fuente).
# cerrar-slice.sh lo SOURCEA y lo invoca antes del merge. Requiere que el llamador defina `_err` (aborta).
#
# Juzga el contenido de la RAMA que se integra (la que resuelve _rango_slice del llamador), no el de la carpeta
# donde se corre: desde un clon parado en develop, el árbol de develop siempre está auditado. Sin rama que resolver,
# juzga la carpeta actual.
# Si el repo ADOPTÓ el registro (existe docs/registro-pruebas.tsv), corre la sonda --frenar y _err si frena.
# Con el registro PRESENTE el candado NO se apaga solo: sonda o adaptador ausentes = _err (no return 0).
# Resuelve la sonda por BASH_SOURCE (no por $0) → funciona igual sourceado por cerrar-slice.sh o por el test.
# Chequea -f (no -x) y corre con `bash`: inmune a que install-brain no conserve el bit de ejecución.
_sonda_registro_gate() {
  local reg="docs/registro-pruebas.tsv" adap=".claude/estandar-pruebas-adaptador.sh" dir sonda ref="" arbol="." rc=0
  dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../estandar-pruebas" 2>/dev/null && pwd)"
  sonda="$dir/sonda-registro.sh"
  if command -v _rango_slice >/dev/null 2>&1; then ref="$(_rango_slice)"; ref="${ref##*..}"; fi
  if [ -n "$ref" ]; then
    git cat-file -e "$ref:$reg" 2>/dev/null || return 0      # no adoptado → sin gate (la adopción es su propio paso)
    arbol="$(mktemp -d)" && git archive "$ref" | tar -xf - -C "$arbol" || _err "no pude leer el contenido de $ref para revisar su registro de pruebas — NO integro a ciegas."
  fi
  [ -f "$arbol/$reg" ] || return 0
  [ -n "$dir" ] && [ -f "$sonda" ] || _err "hay registro de pruebas ($reg) pero no encuentro la sonda ($sonda): el candado del registro no puede correr. Reinstala el cerebro (install-brain) o revisa la ruta — NO integro a ciegas."
  [ -f "$arbol/$adap" ] || _err "hay registro de pruebas ($reg) pero falta su adaptador ($adap): la sonda no puede enumerar las pruebas."
  ( cd "$arbol" && bash "$sonda" --frenar --adaptador "$adap" --registro "$reg" ) || rc=$?
  [ "$arbol" = . ] || rm -rf "$arbol"
  [ "$rc" = 0 ] || _err "el registro de auditoría FRENA el cierre: hay pruebas sin auditar o cambiadas, o fallas del código sin resolver (lista arriba). Audita o arregla (estandar-pruebas §5) y registra su fila antes de integrar."
}
