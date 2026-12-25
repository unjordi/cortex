# gate-registro.sh — el gate del registro de auditoría de pruebas (estandar-pruebas §7), extraído de
# cerrar-slice.sh para poder probarlo en AISLAMIENTO (una historia real, no un grep del fuente).
# cerrar-slice.sh lo SOURCEA y lo invoca antes del merge. Requiere que el llamador defina `_err` (aborta).
#
# Si el repo ADOPTÓ el registro (existe docs/registro-pruebas.tsv), corre la sonda --frenar y _err si frena.
# Con el registro PRESENTE el candado NO se apaga solo: sonda o adaptador ausentes = _err (no return 0).
# Resuelve la sonda por BASH_SOURCE (no por $0) → funciona igual sourceado por cerrar-slice.sh o por el test.
# Chequea -f (no -x) y corre con `bash`: inmune a que install-brain no conserve el bit de ejecución.
_sonda_registro_gate() {
  local reg="docs/registro-pruebas.tsv" adap=".claude/estandar-pruebas-adaptador.sh" dir sonda
  dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../estandar-pruebas" 2>/dev/null && pwd)"
  sonda="$dir/sonda-registro.sh"
  [ -f "$reg" ] || return 0            # no adoptado → sin gate (la adopción es su propio paso)
  [ -n "$dir" ] && [ -f "$sonda" ] || _err "hay registro de pruebas ($reg) pero no encuentro la sonda ($sonda): el candado del registro no puede correr. Reinstala el cerebro (install-brain) o revisa la ruta — NO integro a ciegas."
  [ -f "$adap" ] || _err "hay registro de pruebas ($reg) pero falta su adaptador ($adap): la sonda no puede enumerar las pruebas."
  bash "$sonda" --frenar --adaptador "$adap" --registro "$reg" \
    || _err "el registro de auditoría FRENA el cierre: hay pruebas sin auditar o cambiadas, o fallas del código sin resolver (lista arriba). Audita o arregla (estandar-pruebas §5) y registra su fila antes de integrar."
}
