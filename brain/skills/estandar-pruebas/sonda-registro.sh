#!/usr/bin/env bash
# sonda-registro.sh — cruza las pruebas VIVAS de un repo contra su registro de auditoría.
#
# Un renglón por prueba en docs/registro-pruebas.tsv (estándar: skill estandar-pruebas §5 y §7), con siete columnas:
#   la máquina (--llenar)   huella · prueba · modo (corrido | leido) · unidad (la sección o clase en la que corre)
#   quien audita            ids que pasó · veredicto (CONSERVAR | ARREGLADA | RETIRADA) · caso de uso en una línea
#   en este orden:          huella <TAB> prueba <TAB> ids <TAB> veredicto <TAB> modo <TAB> caso <TAB> unidad
# Y un renglón por unidad, con los archivos que usan sus pruebas; también lo llena la máquina:
#   UNIDAD <TAB> unidad <TAB> archivos
#     como los da usa.py: "ruta" la defiende, "~ruta" solo la lee, "~carpeta/" también todo lo de adentro, "@carpeta" le importa qué archivos hay
#     ahí; "?" no se pudo ver. Un archivo nuevo no cuenta como defendido hasta que se vea ejecutar
# Sin ids ni veredicto, el renglón solo trae la parte de la máquina y la prueba cuenta como sin auditar. En una RETIRADA, el caso dice qué la cubre.
# La sonda enumera las pruebas vivas (adaptador del repo) y las cruza con el registro:
#   · huella viva SIN fila válida     → «sin auditar»
#   · nombre con fila válida, huella ≠ → «cambió, reauditar»
#   · fila válida cuya huella no vive  → «fila huérfana»: su prueba se borró o cambió; se borra la fila, o queda RETIRADA con lo que deja de cubrirse
#   · fila con ids/veredicto/modo mal  → INVÁLIDA: no cuenta como auditada (se lista)
# --frenar sale ≠0 mientras haya CUALQUIER prueba
# sin auditar, cambiada o con fila inválida, o una fila huérfana, y dice CUÁNTAS y CUÁLES. --informar solo cuenta (sale 0).
#
# --cierre <archivo>: lo que corre cerrar-slice.sh. Igual que --frenar, pero las pruebas de <archivo> ("<huella><TAB><nombre>": las que ya
# estaban antes del PR) no necesitan fila: se cuenta cuántas siguen sin auditar. Las otras llevan también su caso de uso.
#   --tocados <archivo>   además, las rutas que el PR agrega o cambia: se detiene si alguna tiene código que ninguna prueba defiende
#                         (qué detiene y qué solo se informa lo decide que-detiene.sh; lo que solo se informa se dice aparte).
#
# --llenar [--desde <ref>] [--todo]: llena la parte de la máquina y pasa al formato de siete columnas los renglones anteriores. Corre bajo
# rastreo (adaptador_rastrear) las unidades sin archivos y las que tienen una prueba nueva o cambiada; con --desde, también las que usan algo que
# cambió desde <ref>; con --todo, todas. A la prueba que cambió le renueva la huella y le borra lo auditado: hay que auditarla otra vez.
# --sin-prueba: lista el código versionado que ninguna prueba defiende y, por la salida de error, lo que no tiene nada que ejecutar. No frena.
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
# Uso: sonda-registro.sh [--informar | --frenar | --cierre <archivo> [--tocados <archivo>] | --cerrar-lote <n> --huecos <k> |
#                         --llenar [--desde <ref>] [--todo] | --sin-prueba] [--adaptador <ruta>] [--registro <ruta>]
#   El adaptador define `adaptador_listar_pruebas` → una línea `<huella>\t<nombre>` por prueba viva.
#   Para --llenar, además: `adaptador_unidades` → `<huella>\t<proyecto>\t<unidad>` y `adaptador_rastrear <unidad>…` → `<unidad>\t<archivos>`
#   (sale 1 si de alguna no pudo decir qué usa, y más si no pudo correr).
#   Para saber qué código no tiene prueba: `adaptador_codigo`, que de las rutas que lee devuelve las que no son de pruebas.
#   Default adaptador: ./.claude/estandar-pruebas-adaptador.sh ; default registro: ./docs/registro-pruebas.tsv
set -uo pipefail

MODO="--informar" ADAPTADOR="" REGISTRO="" LOTE="" HUECOS="" VIEJAS="" TOCADOS="" DESDE="" TODO=0
while [ $# -gt 0 ]; do
  case "$1" in
    --informar|--frenar|--llenar|--sin-prueba) MODO="$1"; shift ;;
    --cierre) MODO="$1"; VIEJAS="${2:-}"; [ -f "$VIEJAS" ] || { echo "[sonda-registro] falta la lista de pruebas anteriores: --cierre <archivo>" >&2; exit 2; }; shift 2 ;;
    --tocados)   TOCADOS="${2:-}"; [ -f "$TOCADOS" ] || { echo "[sonda-registro] falta la lista de archivos: --tocados <archivo>" >&2; exit 2; }; shift 2 ;;
    --desde)     DESDE="${2:-}"; git rev-parse -q --verify "$DESDE^{commit}" >/dev/null || { echo "[sonda-registro] no conozco $DESDE" >&2; exit 2; }; shift 2 ;;
    --todo)      TODO=1; shift ;;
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

# sin_prueba: de las rutas que lee, las que no son de pruebas ni documentación y ningún renglón vigente defiende. Las que detienen salen por la
# salida normal; las que solo se informan (que-detiene.sh) quedan en el archivo $1.
sin_prueba() {
  local aqui libres detiene; aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=/dev/null
  . "$aqui/que-detiene.sh"
  command -v adaptador_codigo >/dev/null 2>&1 || { echo "[sonda-registro] el adaptador no define adaptador_codigo: no sé qué archivos son producto y cuáles pruebas. Actualízalo (en .NET, vuelve a copiar adaptador-dotnet.sh)." >&2; return 2; }
  libres="$(awk -v reg="${REGISTRO#./}" '$0 != reg && $0 != ".claude/estandar-pruebas-adaptador.sh" && !/\.md$/' | adaptador_codigo | perl -e '
    my ($vivas, $reg) = @ARGV; my (%viva, %si, %con, %usa); open my $h, "<", $vivas or die "no pude leer las pruebas\n"; /^([^\t]+)/ and $viva{$1} = 1 while <$h>;
    open $h, "<", $reg or die "no pude leer $reg\n";
    while (<$h>) { chomp; my @f = split /\t/, $_, -1; if ($f[0] eq "UNIDAD") { $usa{$f[1]} = $f[2] } elsif (@f == 7 && $viva{$f[0]}) { $con{$f[6]} = 1 } }
    for my $u (keys %con) { for (split / /, $usa{$u} // "") { next if /^[~?@]/; s/%20/ /g; $si{$_} = 1 } }
    while (my $r = <STDIN>) { chomp $r; print "$r\n" unless $si{$r} }
  ' <(printf '%s\n' "$VIVAS") "$REG")" || return 2
  detiene="$(printf '%s\n' "$libres" | que_detiene)"; [ -z "$detiene" ] || printf '%s\n' "$detiene"
  printf '%s\n' "$libres" | LISTA="$detiene" perl -ne 'BEGIN { %d = map { $_ => 1 } split /\n/, $ENV{LISTA} } chomp; print "$_\n" if length && !$d{$_}' > "$1"
}
INFORMA="$(mktemp)"; T=""; trap 'rm -rf "$INFORMA" ${T:+"$T"}' EXIT
if [ "$MODO" = "--sin-prueba" ]; then
  git -c core.quotepath=off ls-files | sin_prueba "$INFORMA"; rc=$?
  [ ! -s "$INFORMA" ] || { echo "[registro] sin prueba, y no tienen nada que ejecutar ($(grep -c . "$INFORMA")):"; sed 's/^/  · /' "$INFORMA"; } >&2
  exit $rc
fi

if [ "$MODO" = "--llenar" ]; then
  for f in adaptador_unidades adaptador_rastrear; do command -v $f >/dev/null 2>&1 || { echo "[sonda-registro] el adaptador no define $f: sin eso no se sabe qué usa cada prueba" >&2; exit 2; }; done
  T="$(mktemp -d)"
  printf '%s\n' "$VIVAS" > "$T/vivas"; adaptador_unidades > "$T/unidades" || exit 2; : > "$T/cambio"; : > "$T/usa"
  if [ -n "$DESDE" ]; then { git -c core.quotepath=off diff --no-renames --name-status "$DESDE"; git -c core.quotepath=off ls-files -o --exclude-standard | sed "s/^/A$(printf '\t')/"; } > "$T/cambio"; fi
  cruza() { perl - "$1" "$T" "$REG" "$TODO" <<'PERL'
use strict; use warnings; my ($que, $T, $reg, $todo) = @ARGV; my (@fila, %viva, %unidad, %pruebas, %usa, %vio, %falta);
sub lee { open my $h, '<', $_[0] or die "no pude leer $_[0]\n"; my @l = <$h>; chomp @l; @l }
for (lee("$T/vivas")) { my ($h, $n) = split /\t/; push @{$viva{$n}}, $h if length $h } my %vive = map { $_ => 1 } map { @$_ } values %viva;
for (lee("$T/unidades")) { my ($h, undef, $u) = split /\t/; $unidad{$h} = $u }
for (lee("$T/usa")) { my ($u, $a) = split /\t/, $_, 2; $vio{$u} = $a }
my %vista = map { $_ => 1 } lee("$T/vistas") if -f "$T/vistas";
my @cambio = lee("$T/cambio");
for (lee($reg)) {
  my @f = split /\t/, $_, -1; if ($f[0] eq 'UNIDAD') { $usa{$f[1]} = $f[2]; next }
  if (/^#/ || $f[0] eq 'HUECO' || @f < 5) { push @fila, [0, @f]; next }
  if (defined $f[5] && $f[5] =~ /^\d{4}-\d\d-\d\d$/) { splice @f, 5, 1; $#f = 5 }   # formato anterior: traía la fecha, y tras el caso la evidencia
  $#f = 6; $_ //= '' for @f; push @fila, [1, @f];
}
# una prueba que cambió: su renglón es el único con ese nombre y su huella ya no vive
my %con; $con{$_->[2]}++ for grep { $_->[0] && $_->[4] ne 'RETIRADA' } @fila; my %tiene = map { $_->[1] => 1 } grep { $_->[0] } @fila;
for my $f (grep { $_->[0] && $_->[4] ne 'RETIRADA' && !$vive{$_->[1]} } @fila) {
  my @n = grep { !$tiene{$_} } @{$viva{$f->[2]} || []}; next unless @n == 1 && $con{$f->[2]} == 1;
  @$f[1, 3, 4, 5, 7] = ($n[0], '', '', 'leido', ''); $tiene{$n[0]} = 1;
}
for (lee("$T/vivas")) { my ($h, $n) = split /\t/; next if !length $h || $tiene{$h}++; push @fila, [1, $h, $n, '', '', 'leido', '', ''] }
sub toca {   # ¿alguno de los archivos que cambiaron es de los que usa esta unidad?
  my $a = shift;
  for (@cambio) {
    my ($q, $x) = split /\t/, $_, 2; $x =~ s/ /%20/g; my ($d) = $x =~ m{^(.*)/[^/]*$}; $d //= '.';
    for (split / /, $a) {
      if (my ($c, $todo) = /^\@(.*?)(\/?)$/) { return 1 if $q =~ /^[AD]/ && ($c eq $d || $todo && ($c eq '.' || index("$d/", "$c/") == 0)); next }   # una lista solo cambia si entra o sale un archivo
      (my $p = $_) =~ s/^~//; return 1 if $a eq '?' || $p eq './' || $p eq $x || $p =~ m{/$} && index($x, $p) == 0;
    }
  }
  0;
}
for my $f (grep { $_->[0] && $_->[4] ne 'RETIRADA' && $unidad{$_->[1]} } @fila) {
  my $u = $unidad{$f->[1]}; $pruebas{$u}++; $falta{$u} = 1 if $f->[7] ne $u;     # nueva, cambiada, o mudada de unidad
  if ($vista{$u}) { $f->[7] = $u; $f->[5] = exists $vio{$u} ? 'corrido' : 'leido' }
}
for my $u (keys %pruebas) { $falta{$u} = 1 if $todo || ($usa{$u} // '') eq '' || @cambio && toca($usa{$u}); $usa{$u} = $vio{$u} // '?' if $vista{$u} }
if ($que eq 'unidades') { print "$_\n" for sort keys %falta; exit }
print join("\t", $_->[0] ? @$_[1 .. 7] : @$_[1 .. $#$_]), "\n" for @fila;
print "UNIDAD\t$_\t$usa{$_}\n" for sort keys %pruebas;
PERL
  }
  cruza unidades > "$T/vistas" || exit 2; n="$(grep -c . "$T/vistas")"; rc=0
  if [ "$n" -gt 0 ]; then
    echo "[registro] miro qué usan $n unidades de pruebas" >&2
    u=(); while IFS= read -r l; do u+=("$l"); done < "$T/vistas"; adaptador_rastrear "${u[@]}" > "$T/usa" || rc=$?
    [ "$rc" -le 1 ] || { echo "[sonda-registro] el rastreo no pudo correr (salió $rc); el registro queda como estaba" >&2; exit 2; }
  fi
  mkdir -p "$(dirname "$REGISTRO")"; cruza registro > "$T/registro" && [ -s "$T/registro" ] && cat "$T/registro" > "$REGISTRO" || exit 2
  echo "[registro] $REGISTRO: parte mecánica al día · $(git -c core.quotepath=off ls-files | REG="$REGISTRO" sin_prueba "$INFORMA" | grep -c .) archivos de código sin prueba (--sin-prueba los lista)"
  [ "$rc" = 0 ] || echo "[registro] de $(awk -F'\t' '$1=="UNIDAD" && $3=="?"' "$REGISTRO" | grep -c .) unidades no se pudo ver qué usan (arriba dice por qué): van con \"?\" y se corren siempre" >&2
  exit $rc
fi

# Todo el cruce en UN solo awk: carga el registro una vez (valida cada fila) y clasifica las vivas.
out="$(printf '%s\n' "$VIVAS" | awk -F'\t' -v regfile="$REG" -v modo="$MODO" -v reg="$REGISTRO" -v lote="$LOTE" -v declarados="$HUECOS" -v viejas="$VIEJAS" '
  BEGIN {
    if (viejas != "") while ((getline line < viejas) > 0) { split(line, f, "\t"); if (f[1] != "") vieja[f[1]]=1 }
    while ((getline line < regfile) > 0) {
      n=split(line, f, "\t")
      if (n==0 || f[1]=="" || f[1] ~ /^#/ || f[1]=="UNIDAD") continue
      if (f[1]=="HUECO") { nhu++; hlote[nhu]=f[2]; hfalla[nhu]=f[3]; hest[nhu]=f[4]; href[nhu]=f[5]; if (f[2]==lote) nlote++; continue }
      if (n < 5) { invalida[++ni]=(f[2]!="" ? f[2] : f[1]); continue }
      huella=f[1]; nombre=f[2]; ids=f[3]; ver=f[4]; modof=f[5]
      if (ids=="" && ver=="") continue                  # solo la parte de la máquina: nadie la ha auditado
      if (ver=="RETIRADA") { continue }               # lápida: no cubre ni es huérfana
      okfila=1
      if (ids=="" || ids ~ /[^QRE0-9, -]/ || ids !~ /[QRE][0-9]/) okfila=0
      if (ver!="CONSERVAR" && ver!="ARREGLADA") okfila=0
      if (modof!="leido" && modof!="corrido" && modof !~ /^copia:/) okfila=0
      if (!okfila) { invalida[++ni]=nombre; continue }
      if (modo=="--cierre" && f[6]=="" && !(huella in vieja)) sincaso[huella]=1
      auditada[huella]=1; nombre_valido[nombre]=1; regnom[huella]=nombre
    }
    close(regfile)
  }
  NF>=2 && $1!="" {
    vive[$1]=1; nomviva[$2]=1
    if ($1 in sincaso) { nsincaso++; lsincaso = lsincaso "  · " $2 "\n" }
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
    bloquea = (nsincaso>0 || nsin>0 || ncambio>0 || ni>0 || nmal>0 || nhuerf>0)
    if (modo=="--frenar" || modo=="--cierre") {
      if (bloquea) {
        if (nsin>0 || ncambio>0 || ni>0) print (modo=="--cierre" ? "FRENO: no se cierra hasta auditar y registrar las pruebas que este PR agrega o cambia." : "FRENO (todo desde el primer día): no se cierra hasta auditar y registrar TODAS las pruebas.")
        if (nmal>0)    { printf "FRENO: fallas del código que destapó la auditoría, sin resolver (%d) — arréglalas con su prueba:\n%s", nmal, lmal }
        if (nsincaso>0) { printf "FRENO: a estas les falta su caso de uso, en una línea (%d):\n%s", nsincaso, lsincaso }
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
if [ -n "$TOCADOS" ]; then
  libre="$(sin_prueba "$INFORMA" < "$TOCADOS")" || { echo "[sonda-registro] no pude revisar qué código toca el PR" >&2; exit 2; }
  [ ! -s "$INFORMA" ] || out="[registro] este PR toca archivos sin prueba que no tienen nada que ejecutar; no detienen ($(grep -c . "$INFORMA")):
$(sed 's/^/  · /' "$INFORMA")
$out"      # antes de los FRENO: lo que va después de uno es lo que detiene
  if [ -n "$libre" ]; then
    out="$out
FRENO: este PR toca código que ninguna prueba defiende ($(printf '%s\n' "$libre" | grep -c .)):
$(printf '%s\n' "$libre" | sed 's/^/  · /')
Escribe su prueba, corre sonda-registro.sh --llenar --desde origin/develop y audítala."; rc=1
  fi
fi
if [ "$MODO" != "--informar" ] && [ "$rc" = 1 ]; then printf '%s\n' "$out" >&2; exit 1; fi
printf '%s\n' "$out"
exit 0
