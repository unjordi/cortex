#!/usr/bin/env bash
# sonda-registro.sh — cruza las pruebas VIVAS de un repo contra su registro de auditoría.
#
# El estándar (skill estandar-pruebas §5/§7): cada prueba se audita una por una y deja una FILA en el
# registro del repo (docs/registro-pruebas.tsv) con su HUELLA. Esta sonda enumera las pruebas vivas (vía el
# adaptador del repo) y las cruza con el registro:
#   · huella viva SIN fila válida     → «sin auditar»
#   · nombre con fila válida, huella ≠ → «cambió, reauditar»
#   · fila válida cuya huella no vive  → «fila huérfana»: su prueba se borró o cambió; se borra la fila, o queda RETIRADA con lo que deja de cubrirse
#   · fila con ids/veredicto/modo mal  → INVÁLIDA: no cuenta como auditada (se lista)
# Rollout «todo desde el primer día» (decisión de unjordi): --frenar sale ≠0 mientras haya CUALQUIER prueba
# sin auditar, cambiada o con fila inválida, o una fila huérfana, y dice CUÁNTAS y CUÁLES. --informar solo cuenta (sale 0).
#
# --cierre <archivo>: lo que corre cerrar-slice.sh. Igual que --frenar, pero las pruebas de <archivo> ("<huella><TAB><nombre>": las que ya
# estaban antes del PR) no necesitan fila: se cuenta cuántas siguen sin auditar.
#
# FALLAS DEL CÓDIGO que destapó la auditoría: se arreglan en la misma tanda y dejan su fila en el registro:
#   HUECO<TAB>lote<TAB>falla<TAB>estado<TAB>referencia<TAB>fecha
#     abierto                → frena (--frenar y --cerrar-lote)
#     arreglado · referencia = la prueba VIVA que la defiende (parte de su nombre); si no existe, frena
#     decision  · referencia = las opciones y lo que recomiendas ("… Recomiendo …"); sin recomendación, frena
# --cerrar-lote <n> --huecos <k>: cierra una tanda de la auditoría. Exige decir cuántas fallas destapó (0 también
# se declara), que casen con las filas HUECO de ese lote y que no quede NINGUNA sin resolver, de ese lote ni de otro.
# CERO pruebas vivas (regex roto, archivo movido) es un ERROR, no «todo auditado».
#
# Uso: sonda-registro.sh [--informar|--frenar|--cierre <archivo>|--cerrar-lote <n> --huecos <k>] [--adaptador <ruta>] [--registro <ruta>]
#   El adaptador define `adaptador_listar_pruebas` → una línea `<huella>\t<nombre>` por prueba viva.
#   Default adaptador: ./.claude/estandar-pruebas-adaptador.sh ; default registro: ./docs/registro-pruebas.tsv
set -uo pipefail

MODO="--informar" ADAPTADOR="" REGISTRO="" LOTE="" HUECOS="" VIEJAS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --informar|--frenar) MODO="$1"; shift ;;
    --cierre) MODO="$1"; VIEJAS="${2:-}"; [ -f "$VIEJAS" ] || { echo "[sonda-registro] falta la lista de pruebas anteriores: --cierre <archivo>" >&2; exit 2; }; shift 2 ;;
    --cerrar-lote) MODO="$1"; LOTE="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --huecos)    HUECOS="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --adaptador) ADAPTADOR="${2:-}"; shift 2 ;;
    --registro)  REGISTRO="${2:-}";  shift 2 ;;
    *) echo "[sonda-registro] arg desconocido: $1" >&2; exit 2 ;;
  esac
done
if [ "$MODO" = "--cerrar-lote" ]; then
  [ -n "$LOTE" ] || { echo "[sonda-registro] falta el lote: --cerrar-lote <n> --huecos <k>" >&2; exit 2; }
  case "$HUECOS" in ''|*[!0-9]*)
    echo "[sonda-registro] ¿Cuántas fallas del código destapó el lote $LOTE? Dilo con --huecos <k> (0 si ninguna)." >&2
    echo "  Cada una se arregla en esta tanda, con su prueba, y lleva su fila HUECO en el registro (estandar-pruebas §5)." >&2
    exit 2 ;;
  esac
fi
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
out="$(printf '%s\n' "$VIVAS" | awk -F'\t' -v regfile="$REG" -v modo="$MODO" -v reg="$REGISTRO" -v lote="$LOTE" -v declarados="$HUECOS" -v viejas="$VIEJAS" '
  BEGIN {
    if (viejas != "") while ((getline line < viejas) > 0) { split(line, f, "\t"); if (f[1] != "") vieja[f[1]]=1 }
    while ((getline line < regfile) > 0) {
      n=split(line, f, "\t")
      if (n==0 || f[1]=="" || f[1] ~ /^#/) continue
      if (f[1]=="HUECO") { nhu++; hlote[nhu]=f[2]; hfalla[nhu]=f[3]; hest[nhu]=f[4]; href[nhu]=f[5]; if (f[2]==lote) nlote++; continue }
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
    vive[$1]=1; nomviva[$2]=1
    if ($1 in auditada) naud++
    else if ($1 in vieja) nvieja++
    else if ($2 in nombre_valido) { ncambio++; lcambio = lcambio "  · " $2 " (cambió desde la última auditoría)\n" }
    else { nsin++; lsin = lsin "  · " $2 "\n" }
  }
  END {
    for (h in auditada) if (!(h in vive)) { nhuerf++; lhuerf = lhuerf "  · " regnom[h] " [borrar su fila]\n" }
    for (i=1;i<=ni;i++) linv = linv "  · " invalida[i] " (fila inválida: ids/veredicto/modo mal formados)\n"
    for (i=1;i<=nhu;i++) {
      mal=""
      if (hest[i]=="arreglado") {
        mal="arreglado, pero ninguna prueba viva se llama así: " (href[i]=="" ? "(sin referencia)" : href[i])
        if (href[i]!="") for (nv in nomviva) if (index(nv, href[i])) { mal=""; break }
      } else if (hest[i]=="decision") { if (tolower(href[i]) !~ /recomiendo/) mal="decisión sin opciones ni recomendación" }
      else mal="sin arreglar"
      if (mal!="") { nmal++; lmal = lmal "  · lote " hlote[i] ": " hfalla[i] " [" mal "]\n" }
    }
    tot = naud+nsin+ncambio+nvieja
    printf "[registro] %d pruebas vivas · %d auditadas · %d sin auditar · %d cambiadas · %d huérfanas · %d filas inválidas\n", tot, naud+0, nsin+0, ncambio+0, nhuerf+0, ni+0
    if (nvieja>0) printf "[registro] %d pruebas de antes de este PR siguen sin auditar (no frenan)\n", nvieja
    if (nhu>0) printf "[registro] %d fallas del código destapadas · %d sin resolver\n", nhu, nmal+0
    if (modo=="--cerrar-lote") {
      if (nlote+0 != declarados+0) { printf "FRENO: declaraste %d fallas en el lote %s y el registro tiene %d filas HUECO de ese lote.\n", declarados, lote, nlote+0; mallote=1 }
      if (nmal>0) { printf "FRENO: una falla que destapa la auditoría se arregla en la misma tanda, con su prueba. Sin resolver (%d):\n%s", nmal, lmal; mallote=1 }
      if (mallote) exit 1
      printf "lote %s: sin fallas pendientes ✓\n", lote; exit 0
    }
    bloquea = (nsin>0 || ncambio>0 || ni>0 || nmal>0 || nhuerf>0)
    if (modo=="--frenar" || modo=="--cierre") {
      if (bloquea) {
        if (nsin>0 || ncambio>0 || ni>0) print (modo=="--cierre" ? "FRENO: no se cierra hasta auditar y registrar las pruebas que este PR agrega o cambia." : "FRENO (todo desde el primer día): no se cierra hasta auditar y registrar TODAS las pruebas.")
        if (nmal>0)    { printf "FRENO: fallas del código que destapó la auditoría, sin resolver (%d) — arréglalas con su prueba:\n%s", nmal, lmal }
        if (nsin>0)    { printf "Sin auditar (%d):\n%s", nsin, lsin }
        if (ncambio>0) { printf "Cambiadas, reauditar (%d):\n%s", ncambio, lcambio }
        if (ni>0)      { printf "Filas inválidas en el registro (%d) — cuentan como sin auditar:\n%s", ni, linv }
        if (nhuerf>0)  { printf "Filas huérfanas a borrar (%d):\n%s", nhuerf, lhuerf }
        if (nsin>0 || ncambio>0 || ni>0) print "Audita cada una (estandar-pruebas §5) y registra su fila en " reg "."
        exit 1
      }
      print (modo=="--cierre" ? "lo que agrega o cambia este PR, auditado ✓" : "todo auditado ✓")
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
if [ "$MODO" != "--informar" ] && [ "$rc" = 1 ]; then printf '%s\n' "$out" >&2; exit 1; fi
printf '%s\n' "$out"
exit 0
