#!/usr/bin/env bash
# correr-pruebas.sh — corre las pruebas del repo sin repetir las que ya pasaron y no cambiaron. UN solo script, igual en local y en CI.
#
#   correr-pruebas.sh              al trabajar: solo las unidades (sección, clase) que cambiaron, o que usan algo que cambió
#   correr-pruebas.sh --integrar   al integrar: completos los proyectos de pruebas donde haya alguna de esas; donde nada cambió, solo las que se
#                                  corren siempre
#   correr-pruebas.sh --completa   todo. Antes de un release y al cerrar una épica
#   además: --adaptador <ruta> · --registro <ruta> · --cache-dir <ruta>
#
# Una unidad se omite si ya pasó aquí con la misma versión de todo: sus pruebas, los archivos que usa (los dice su renglón UNIDAD del registro, que
# llena sonda-registro.sh --llenar), lo que su proyecto declara como entradas, el adaptador, las herramientas y el sistema. Se compara lo que está en
# disco, con lo que falte de commitear. Los verdes viven fuera de git: una carpeta por máquina, y la del CI.
# Ante la duda, corre. Se corren siempre:
#   · la que no tiene renglón, o dice "?", o tiene una prueba que no estaba al llenarlo: no se sabe todo lo que usa
#   · las de un proyecto que el adaptador marca como que toca el entorno (contenedores, base de datos, red)
#   · la que omitió algún caso la última vez (SKIP): cuando esta máquina tenga lo que le faltaba, tiene que correr
#   · todas, si no se conoce la versión de las herramientas
# Dice cuántas corrió, cuántas omitió y por qué. Sale 0 solo si nada falló.
# Si el repo tiene registro, al final corre la sonda (sonda-registro.sh --informar) y dice qué falta por auditar; eso no cambia con qué sale.
#
# El adaptador define:
#   adaptador_listar_proyectos   "<nombre>\t<comando>\t<entradas>\t<toca el entorno 0|1>". Entradas: lo que cambia el resultado y no se ve al
#                                correr (lo que se compila, proyectos). Lo que ya está en algún renglón se le quita: ahí se sabe quién lo usa.
#                                Un espacio en una ruta va como %20.
#   adaptador_sdk                la versión de las herramientas; vacío si no se conoce
#   adaptador_listar_pruebas, adaptador_unidades   como los describe sonda-registro.sh. Sin ellas, se decide por proyecto con sus entradas.
#   adaptador_correr <unidad>…   las corre y sale distinto de 0 si algo falla; las que fallaron las deja en $FALLARON (una por renglón). Si no
#                                deja ninguna, o deja un nombre que no es de las que corrió, se toman todas por falladas.
#                                En $SALTARON, igual, las que omitieron algún caso o no llegaron a correr; las dos cosas valen también para el comando del proyecto.
set -uo pipefail

MODO=trabajar ADAPTADOR="" CACHE_DIR="" REGISTRO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --integrar) MODO=integrar; shift ;;
    --completa) MODO=completa; shift ;;
    --adaptador) ADAPTADOR="${2:-}"; shift 2 ;;
    --registro) REGISTRO="${2:-}"; shift 2 ;;
    --cache-dir) CACHE_DIR="${2:-}"; shift 2 ;;
    *) echo "[correr-pruebas] arg desconocido: $1" >&2; exit 2 ;;
  esac
done
ADAPTADOR="${ADAPTADOR:-./.claude/estandar-pruebas-adaptador.sh}"; REGISTRO="${REGISTRO:-./docs/registro-pruebas.tsv}"; SONDEA="$REGISTRO"
CACHE_DIR="${CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/cortex/verde}"

[ -f "$ADAPTADOR" ] || { echo "[correr-pruebas] no hay adaptador en $ADAPTADOR" >&2; exit 2; }
ESTANDAR_PRUEBAS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; export ESTANDAR_PRUEBAS_DIR
# shellcheck source=/dev/null
. "$ADAPTADOR"
command -v adaptador_listar_proyectos >/dev/null 2>&1 || { echo "[correr-pruebas] el adaptador no define adaptador_listar_proyectos" >&2; exit 2; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
adaptador_listar_proyectos > "$T/proyectos" || { echo "[correr-pruebas] el adaptador falló al listar proyectos" >&2; exit 2; }
# CERO proyectos (adaptador roto, lista vacía) es un ERROR, no una batería en verde.
grep -q '[^[:space:]]' "$T/proyectos" || { echo "[correr-pruebas] el adaptador listó CERO proyectos: no se corrió nada. Revisa $ADAPTADOR." >&2; exit 2; }
: > "$T/pruebas"; : > "$T/unidades"; [ -f "$REGISTRO" ] || REGISTRO=/dev/null
if command -v adaptador_unidades >/dev/null 2>&1; then
  adaptador_unidades > "$T/unidades" || { echo "[correr-pruebas] el adaptador falló al listar sus unidades" >&2; exit 2; }
fi
SDK=""; command -v adaptador_sdk >/dev/null 2>&1 && SDK="$(adaptador_sdk 2>/dev/null)"
OS="$(uname -sm)"; REPO_ID="$(basename "$(cd "$(git rev-parse --git-common-dir 2>/dev/null || echo ./x)/.." 2>/dev/null && pwd || pwd)")"
VERDES="$CACHE_DIR/$REPO_ID"

# plan: un renglón por unidad, "<proyecto>\t<unidad>\t<llave>\t<por qué corre>". Sin por qué, se omite. Sin llave, su verde no se guarda. Un verde
# "siempre-<llave>" es el de una que no se vio completa: corre otra vez, pero se sabe que no ha cambiado.
# Un proyecto sin unidades va como una sola, con unidad vacía.
{ git -c core.quotepath=off ls-files -co --exclude-standard 2>/dev/null || true; } > "$T/versionados"
SDK="$SDK" OS="$OS" MODO="$MODO" perl - "$T" "$REGISTRO" "$ADAPTADOR" "$VERDES" > "$T/plan" <<'PERL' || { echo "[correr-pruebas] no pude decidir qué correr" >&2; exit 2; }
use strict; use warnings; use Digest::SHA; use File::Glob 'bsd_glob'; my ($T, $reg, $adap, $verdes) = @ARGV;
sub lee { open my $h, '<', $_[0] or die "no pude leer $_[0]\n"; my @l = <$h>; chomp @l; @l }
my %sha; sub sha { my $f = shift; $sha{$f} //= -f $f ? eval { Digest::SHA->new(256)->addfile($f, 'b')->hexdigest } // 'ilegible' : 'no está' }
my @git = grep { -f $_ } lee("$T/versionados"); my %en; for (@git) { my $d = $_; while ($d =~ s{/?[^/]*$}{}) { push @{$en{$d}}, $_; last if $d eq '' } }
my (%usa, %de, %conocido);
for (lee($reg)) { my @f = split /\t/, $_, -1; if ($f[0] eq 'UNIDAD') { $usa{$f[1]} = $f[2] } elsif (!/^#/ && @f == 7 && $f[3] ne 'RETIRADA') { $de{$f[0]} = $f[6] } }
my (@orden, %hue, %proy, %u); for (lee("$T/unidades")) { my ($h, $p, $n) = split /\t/; push @{$u{$p}}, $n unless $hue{$n}; push @{$hue{$n}}, $h }
# los archivos de una unidad: rutas, y las listas de nombres de las carpetas que revisa
my %exp; sub expande { my $t = shift; $exp{$t} //= do { (my $r = $t) =~ s/%20/ /g; $r =~ s/^~//;
  if ($r =~ /^\@(.*?)(\/?)$/) { my ($c, $todo) = ($1 eq '.' ? '' : $1, $2); [map { "lista:$_" } grep { $todo || !m{/} || $_ !~ m{^\Q$c\E/.*/} && $c ne '' } @{$en{$c} || []}] }
  elsif ($r eq './') { [@git] } elsif ($r =~ s{/$}{}) { [@{$en{$r} || []}] } else { [$r] } } }
for my $a (values %usa) { $conocido{$_} = 1 for map { @{expande($_)} } grep { !/^[@?]/ } split / /, $a }
for (lee("$T/proyectos")) {
  next unless /\S/; my ($p, $cmd, $ent, $toca) = split /\t/; my (@ent, $muerta);
  for my $e (split ' ', $ent // '') { (my $r = $e) =~ s/%20/ /g; my @f = -f $r ? ($r) : grep { -f $_ } bsd_glob $r; $muerta = 1 unless @f; push @ent, @f }
  my @n = @{$u{$p} || []}; my $con = @n; push @n, '' unless @n;
  @ent = grep { !$conocido{$_} } @ent if $con; my %ya; @ent = grep { !$ya{$_}++ } sort @ent;
  for my $n (@n) {
    my ($porque, $medias, %f) = ('', ''); $f{$_} = 1 for @ent;
    if ($con) {
      my $a = $usa{$n} // ''; $f{$_} = 1 for map { @{expande($_)} } grep { $_ ne '?' } split / /, $a;
      $porque = 'no se sabe todo lo que usa' if $a eq '' || grep { ($de{$_} // '') ne $n } @{$hue{$n}}; $medias = 'siempre-' if $a =~ /(?:^| )\?/;
    }
    elsif (!@ent) { $porque = 'no se sabe todo lo que usa' }
    $porque = 'MUERTA' if $muerta; $porque ||= 'toca el entorno' if $toca; $porque ||= 'no se conoce la versión de las herramientas' if $ENV{SDK} eq '';
    my $d = Digest::SHA->new(256); $d->add("$_\0", (/^lista:/ ? '' : sha($_)), "\n") for sort keys %f;
    $d->add(join "\0", $p, $n, $cmd, sort(@{$hue{$n} || []}), sha($adap), $ENV{SDK}, $ENV{OS}); my $h = $d->hexdigest; my $k = $porque ? '' : $medias . $h;
    $porque ||= 'se pidió completa' if $ENV{MODO} eq 'completa'; $porque ||= -f "$verdes/siempre-$h" ? 'SIEMPRE' : 'cambió, o aquí no ha pasado' if $medias || !-f "$verdes/$h";
    print join("\t", $p, $n, $k, $porque), "\n";
  }
}
PERL

corridas=0 omitidas=0 fallidas=0 a_medias=0 det_fail=""; SIEMPRE="no ha cambiado, pero aquí no se ve completa: omitió algo o usa la red"
verde() { [ -z "$1" ] || { mkdir -p "$VERDES" && : > "$VERDES/$1"; }; }
while IFS=$'\t' read -r nombre cmd _ _ <&4; do
  [ -n "${nombre:-}" ] || continue
  awk -F'\t' -v p="$nombre" '$1 == p' "$T/plan" > "$T/suyas"; n="$(grep -c . "$T/suyas")"; awk -F'\t' '$4 != ""' "$T/suyas" > "$T/corre"; m="$(grep -c . "$T/corre")"
  if grep -q "$(printf '\t')MUERTA\$" "$T/suyas"; then
    fallidas=$((fallidas+n)); det_fail="$det_fail  · $nombre (entrada de huella sin archivos en disco: no se puede fingerprint ni cachear)"$'\n'; continue; fi
  if [ "$m" = 0 ]; then omitidas=$((omitidas+n)); continue; fi
  export FALLARON="$T/fallaron" SALTARON="$T/saltaron"; : > "$FALLARON"; : > "$SALTARON"
  igual=""; [ "$MODO" != integrar ] || [ -n "$(cut -f4 "$T/corre" | grep -vx SIEMPRE)" ] || igual=1
  awk -F'\t' -v OFS='\t' -v s="$SIEMPRE" '$4 == "SIEMPRE" { $4 = s } 1' "$T/corre" > "$T/x"; mv "$T/x" "$T/corre"
  if { [ "$MODO" != trabajar ] && [ -z "$igual" ]; } || [ "$m" = "$n" ]; then
    echo "[correr-pruebas] corriendo: $nombre completo ($(cut -f4 "$T/corre" | sort | uniq -c | sort -rn | awk '{ c = $1; $1 = ""; printf "%s%s:%s", (NR > 1 ? "; " : ""), c, $0 }'))" >&2
    cp "$T/suyas" "$T/corre"; m=$n; ( eval "$cmd" ) </dev/null; rc=$?
  else
    echo "[correr-pruebas] corriendo: $m de $n de $nombre" >&2; awk -F'\t' '{ print "  · " $2 " (" $4 ")" }' "$T/corre" >&2
    us=(); while IFS= read -r l; do us+=("$l"); done < <(cut -f2 "$T/corre"); ( adaptador_correr "${us[@]}" ) </dev/null; rc=$?
    omitidas=$((omitidas+n-m))
  fi
  corridas=$((corridas+m)); [ -z "$(cut -f2 "$T/corre" | grep -vxF -f - "$FALLARON")" ] || : > "$FALLARON"
  ninguna=""; [ -z "$(cut -f2 "$T/corre" | grep -vxF -f - "$SALTARON")" ] || ninguna=1     # omitió algo una que no se conoce: puede ser cualquiera
  while IFS=$'\037' read -r unidad llave; do      # no tabulador: read junta los vacíos
    if [ -n "$ninguna" ] || grep -qxF -e "$unidad" "$SALTARON"; then llave="${llave:+siempre-${llave#siempre-}}"; a_medias=$((a_medias+1)); fi
    if [ "$rc" = 0 ]; then verde "$llave"
    elif [ -s "$FALLARON" ] && ! grep -qxF -e "$unidad" "$FALLARON"; then verde "$llave"
    else fallidas=$((fallidas+1)); det_fail="$det_fail  · $nombre${unidad:+: $unidad}"$'\n'; fi
  done < <(awk -F'\t' '{ printf "%s\037%s\n", $2, $3 }' "$T/corre")
done 4< "$T/proyectos"

{
  echo "[correr-pruebas] $corridas corridos · $omitidas omitidos · $fallidas fallidos  [$REPO_ID · $OS · ${SDK:-herramientas sin versión conocida}]"
  [ "$omitidas" = 0 ] || echo "Omitidos: ya pasaron aquí con esta misma versión de la prueba y de todo lo que usa. --completa los corre."
  [ "$a_medias" = 0 ] || echo "$a_medias dijeron SKIP o no llegaron a correr: no cuentan como ya pasadas."
  [ "$fallidas" = 0 ] || { echo "FALLIDOS:"; printf '%s' "$det_fail"; }
  [ -n "$SDK" ] || echo "(sin la versión de las herramientas no se guarda ningún verde: la próxima vez corre todo)"
  if [ -f "$SONDEA" ]; then
    bash "$ESTANDAR_PRUEBAS_DIR/sonda-registro.sh" --informar --adaptador "$ADAPTADOR" --registro "$SONDEA" </dev/null 2>&1 \
      || echo "[correr-pruebas] la sonda del registro falló (arriba): no se sabe qué falta por auditar. El resultado de las pruebas es el de antes."
  fi
} >&2
[ "$fallidas" -eq 0 ]
