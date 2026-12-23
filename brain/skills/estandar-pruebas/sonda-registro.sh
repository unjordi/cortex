#!/usr/bin/env bash
# sonda-registro.sh — cruza las pruebas VIVAS de un repo contra su registro de auditoría.
#
# El estándar (skill estandar-pruebas §5/§7): cada prueba se audita una por una y deja una FILA en el
# registro del repo (docs/registro-pruebas.tsv) con su HUELLA. Esta sonda enumera las pruebas vivas (vía el
# adaptador del repo) y las cruza con el registro:
#   · huella viva SIN fila            → «sin auditar»
#   · nombre con fila pero huella ≠   → «cambió, reauditar»
#   · fila cuya huella no está viva   → «fila huérfana» (candidata a borrar)
# Rollout «todo desde el primer día» (decisión de unjordi): --frenar sale ≠0 mientras haya CUALQUIER prueba
# sin auditar o cambiada (no solo las nuevas), y dice CUÁNTAS y CUÁLES. --informar solo cuenta (sale 0).
#
# Uso: sonda-registro.sh [--informar|--frenar] [--adaptador <ruta>] [--registro <ruta>]
#   El adaptador define `adaptador_listar_pruebas` → una línea `<huella>\t<nombre>` por prueba viva.
#   Default adaptador: ./.claude/estandar-pruebas-adaptador.sh ; default registro: ./docs/registro-pruebas.tsv
set -uo pipefail

MODO="--informar" ADAPTADOR="" REGISTRO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --informar|--frenar) MODO="$1"; shift ;;
    --adaptador) ADAPTADOR="${2:-}"; shift 2 ;;
    --registro)  REGISTRO="${2:-}";  shift 2 ;;
    *) echo "[sonda-registro] arg desconocido: $1" >&2; exit 2 ;;
  esac
done
ADAPTADOR="${ADAPTADOR:-./.claude/estandar-pruebas-adaptador.sh}"
REGISTRO="${REGISTRO:-./docs/registro-pruebas.tsv}"

[ -f "$ADAPTADOR" ] || { echo "[sonda-registro] no hay adaptador en $ADAPTADOR (el repo aún no adoptó el registro)" >&2; exit 2; }
# shellcheck source=/dev/null
. "$ADAPTADOR"
command -v adaptador_listar_pruebas >/dev/null 2>&1 || { echo "[sonda-registro] el adaptador no define adaptador_listar_pruebas" >&2; exit 2; }

# Pruebas vivas: huella<TAB>nombre. Se ordenan para comparar determinista.
VIVAS="$(adaptador_listar_pruebas)" || { echo "[sonda-registro] el adaptador falló al listar pruebas" >&2; exit 2; }

# Registro: líneas huella<TAB>prueba<TAB>ids<TAB>veredicto<TAB>modo<TAB>fecha. Se ignora encabezado (#) y RETIRADA.
reg_huellas() { [ -f "$REGISTRO" ] && awk -F'\t' 'NF>=4 && $1!~/^#/ && $4!="RETIRADA"{print $1}' "$REGISTRO"; }
reg_nombre_de_huella() { [ -f "$REGISTRO" ] && awk -F'\t' -v h="$1" '$1==h{print $2; exit}' "$REGISTRO"; }
reg_huella_de_nombre() { [ -f "$REGISTRO" ] && awk -F'\t' -v n="$1" 'NF>=4 && $4!="RETIRADA" && $2==n{print $1; exit}' "$REGISTRO"; }

sin_auditar=0 cambiadas=0 auditadas=0
lista_sin=""; lista_cambio=""
while IFS=$'\t' read -r huella nombre; do
  [ -n "${huella:-}" ] || continue
  if reg_huellas | grep -qxF "$huella"; then
    auditadas=$((auditadas+1))
  else
    # ¿existe una fila con ese NOMBRE pero otra huella? → cambió. Si no hay fila con el nombre → sin auditar.
    if [ -n "$(reg_huella_de_nombre "$nombre")" ]; then
      cambiadas=$((cambiadas+1)); lista_cambio="${lista_cambio}  · $nombre (cambió desde la última auditoría)"$'\n'
    else
      sin_auditar=$((sin_auditar+1)); lista_sin="${lista_sin}  · $nombre"$'\n'
    fi
  fi
done <<EOF
$VIVAS
EOF

# Filas huérfanas: huella en el registro que ninguna prueba viva tiene.
huerfanas=0; lista_huerfana=""
vivas_huellas="$(printf '%s\n' "$VIVAS" | awk -F'\t' '{print $1}')"
while IFS= read -r h; do
  [ -n "${h:-}" ] || continue
  printf '%s\n' "$vivas_huellas" | grep -qxF "$h" || { huerfanas=$((huerfanas+1)); lista_huerfana="${lista_huerfana}  · $(reg_nombre_de_huella "$h") [borrar su fila]"$'\n'; }
done <<EOF
$(reg_huellas)
EOF

total_vivas=$((auditadas+sin_auditar+cambiadas))
resumen="[registro] $total_vivas pruebas vivas · $auditadas auditadas · $sin_auditar sin auditar · $cambiadas cambiadas · $huerfanas filas huérfanas"

if [ "$MODO" = "--frenar" ]; then
  if [ "$sin_auditar" -gt 0 ] || [ "$cambiadas" -gt 0 ]; then
    {
      echo "$resumen"
      echo "FRENO (todo desde el primer día): no se cierra hasta auditar y registrar TODAS las pruebas."
      [ "$sin_auditar" -gt 0 ] && { echo "Sin auditar ($sin_auditar):"; printf '%s' "$lista_sin"; }
      [ "$cambiadas" -gt 0 ]   && { echo "Cambiadas, reauditar ($cambiadas):"; printf '%s' "$lista_cambio"; }
      [ "$huerfanas" -gt 0 ]   && { echo "Filas huérfanas a borrar ($huerfanas):"; printf '%s' "$lista_huerfana"; }
      echo "Audita cada una (estandar-pruebas §5) y registra su fila en $REGISTRO."
    } >&2
    exit 1
  fi
  echo "$resumen · todo auditado ✓"
  exit 0
fi

# --informar: solo cuenta, nunca frena.
echo "$resumen"
[ "$sin_auditar" -gt 0 ] || [ "$cambiadas" -gt 0 ] && echo "  (pendiente de auditar; corre con --frenar en cerrar-slice para el detalle)"
exit 0
