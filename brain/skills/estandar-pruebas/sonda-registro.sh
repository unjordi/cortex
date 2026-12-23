#!/usr/bin/env bash
# sonda-registro.sh — cruza las pruebas VIVAS de un repo contra su registro de auditoría.
#
# El estándar (skill estandar-pruebas §5/§7): cada prueba se audita una por una y deja una FILA en el
# registro del repo (docs/registro-pruebas.tsv) con su HUELLA. Esta sonda enumera las pruebas vivas (vía el
# adaptador del repo) y las cruza con el registro:
#   · huella viva SIN fila válida     → «sin auditar»
#   · nombre con fila válida, huella ≠ → «cambió, reauditar»
#   · fila válida cuya huella no vive  → «fila huérfana» (candidata a borrar)
#   · fila con ids/veredicto/modo mal  → INVÁLIDA: no cuenta como auditada (se lista)
# Rollout «todo desde el primer día» (decisión de unjordi): --frenar sale ≠0 mientras haya CUALQUIER prueba
# sin auditar, cambiada o con fila inválida, y dice CUÁNTAS y CUÁLES. --informar solo cuenta (sale 0).
# CERO pruebas vivas (regex roto, archivo movido) es un ERROR, no «todo auditado».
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

VIVAS="$(adaptador_listar_pruebas)" || { echo "[sonda-registro] el adaptador falló al listar pruebas" >&2; exit 2; }
# #5: CERO pruebas vivas = ERROR, no verde.
nviv="$(printf '%s\n' "$VIVAS" | awk -F'\t' 'NF>=2 && $1!=""{n++} END{print n+0}')"
[ "$nviv" -gt 0 ] || { echo "[sonda-registro] el adaptador listó CERO pruebas (regex roto, archivo movido, suite vacía). Es un ERROR, no «todo auditado». Revisa $ADAPTADOR." >&2; exit 2; }

REG="$REGISTRO"; [ -f "$REG" ] || REG=/dev/null

# Todo el cruce en UN solo awk: carga el registro una vez (valida cada fila) y clasifica las vivas.
out="$(printf '%s\n' "$VIVAS" | awk -F'\t' -v regfile="$REG" -v modo="$MODO" -v reg="$REGISTRO" '
  BEGIN {
    while ((getline line < regfile) > 0) {
      n=split(line, f, "\t")
      if (n==0 || f[1]=="" || f[1] ~ /^#/) continue
      if (n < 5) { invalida[++ni]=(f[2]!="" ? f[2] : f[1]); continue }
      huella=f[1]; nombre=f[2]; ids=f[3]; ver=f[4]; modof=f[5]
      if (ver=="RETIRADA") { continue }               # lápida: no cubre ni es huérfana
      okfila=1
      if (ids=="" || ids ~ /[^QRE0-9, -]/ || ids !~ /[QRE][0-9]/) okfila=0
      if (ver!="CONSERVAR" && ver!="ARREGLADA") okfila=0
      if (modof!="leido" && modof!="corrido" && modof !~ /^copia:/) okfila=0
      if (!okfila) { invalida[++ni]=nombre; continue }
      auditada[huella]=1; nombre_valido[nombre]=1; regnom[huella]=nombre
    }
    close(regfile)
  }
  NF>=2 && $1!="" {
    vive[$1]=1
    if ($1 in auditada) naud++
    else if ($2 in nombre_valido) { ncambio++; lcambio = lcambio "  · " $2 " (cambió desde la última auditoría)\n" }
    else { nsin++; lsin = lsin "  · " $2 "\n" }
  }
  END {
    for (h in auditada) if (!(h in vive)) { nhuerf++; lhuerf = lhuerf "  · " regnom[h] " [borrar su fila]\n" }
    for (i=1;i<=ni;i++) linv = linv "  · " invalida[i] " (fila inválida: ids/veredicto/modo mal formados)\n"
    tot = naud+nsin+ncambio
    printf "[registro] %d pruebas vivas · %d auditadas · %d sin auditar · %d cambiadas · %d huérfanas · %d filas inválidas\n", tot, naud+0, nsin+0, ncambio+0, nhuerf+0, ni+0
    bloquea = (nsin>0 || ncambio>0 || ni>0)
    if (modo=="--frenar") {
      if (bloquea) {
        print "FRENO (todo desde el primer día): no se cierra hasta auditar y registrar TODAS las pruebas."
        if (nsin>0)    { printf "Sin auditar (%d):\n%s", nsin, lsin }
        if (ncambio>0) { printf "Cambiadas, reauditar (%d):\n%s", ncambio, lcambio }
        if (ni>0)      { printf "Filas inválidas en el registro (%d) — cuentan como sin auditar:\n%s", ni, linv }
        if (nhuerf>0)  { printf "Filas huérfanas a borrar (%d):\n%s", nhuerf, lhuerf }
        print "Audita cada una (estandar-pruebas §5) y registra su fila en " reg "."
        exit 1
      }
      print "todo auditado ✓"
    } else if (bloquea) print "  (pendiente de auditar; corre con --frenar en cerrar-slice para el detalle)"
    exit 0
  }
')"
rc=$?
# El veredicto es el CÓDIGO DE SALIDA del awk: 0 = ok/informar · 1 = frena · cualquier otro = el awk FALLÓ
# (crash, salida a medias) → no produjo veredicto limpio → ERROR, no verde. Salida vacía = también error.
if { [ "$rc" != 0 ] && [ "$rc" != 1 ]; } || [ -z "$out" ]; then
  echo "[sonda-registro] el cruce del registro no produjo un veredicto limpio (awk rc=$rc). Es un ERROR, no verde." >&2
  [ -n "$out" ] && printf '%s\n' "$out" >&2
  exit 2
fi
if [ "$MODO" = "--frenar" ] && [ "$rc" = 1 ]; then printf '%s\n' "$out" >&2; exit 1; fi
printf '%s\n' "$out"
exit 0
