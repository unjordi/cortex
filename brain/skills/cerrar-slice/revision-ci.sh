#!/usr/bin/env bash
# revision-ci.sh — paso del pipeline: un PR que toca algo más que .md lleva su revisión escrita sobre su último commit, y sus pruebas nuevas o cambiadas caen contra el
# código anterior. No juzga si la revisión está bien hecha.
#
#   revision-ci.sh [--develop <ref>] [--rama <ref>] [--repo <slug>] [--revision <archivo>]
#     --develop   contra qué se compara (origin/develop); la base es el ancestro común con la rama
#     --rama      la que se integra (HEAD). Su PR abierto se busca en GitHub por GITHUB_REF_NAME o por el nombre de la rama
#     --revision  lee la revisión de un archivo en vez del PR, para correr este paso en local antes de publicarla
#
# La revisión es el comentario del PR con la marca <!-- revision-estandar-pruebas --> que nombra la cabeza del PR (7 o más caracteres); lo
# publica cerrar-slice.sh.
# El adaptador del repo define `adaptador_correr_bateria`: corre las pruebas parado en la raíz e imprime una línea con FAIL y el nombre de cada
# una que falla. Se corre UNA vez, con los archivos de prueba del PR sobre la base. Una prueba que no aparece en FAIL no cayó, también si la
# batería murió antes de llegar a ella. Las que no tienen por qué caer (la dirección contraria) se declaran en la revisión, una por línea:
#   No cae contra la base: <nombre exacto, como lo imprime este paso> — <por qué>
set -uo pipefail
_err() { printf '[revision-ci] %s\n' "$1" >&2; exit 1; }
AQUI="$(cd "$(dirname "$0")" && pwd)"; . "$AQUI/pruebas-del-pr.sh"
MARCA='<!-- revision-estandar-pruebas -->'; ADAP=".claude/estandar-pruebas-adaptador.sh"
DEV=origin/develop RAMA=HEAD REPO="" ARCHIVO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --develop) DEV="${2:-}" ;; --rama) RAMA="${2:-}" ;; --repo) REPO="${2:-}" ;; --revision) ARCHIVO="${2:-}" ;;
    *) _err "opción desconocida: $1" ;;
  esac
  [ $# -ge 2 ] || _err "$1 necesita un valor"; shift 2
done
cd "$(git rev-parse --show-toplevel)" || _err "esto se corre dentro de un repo de git"

pide_revision "$DEV" "$RAMA" || { echo "[revision-ci] el PR solo toca .md: no hay revisión que pedir."; exit 0; }
TOCA="$(pruebas_del_pr "$DEV" "$RAMA")" || exit 1; CABEZA="$(git rev-parse "$RAMA")"
[ -z "$TOCA" ] || printf '[revision-ci] el PR toca %s pruebas (A agregada, M cambiada, D borrada):\n' "$(printf '%s\n' "$TOCA" | grep -c .)"
[ -z "$TOCA" ] || printf '%s\n' "$TOCA" | sed 's/^/  /'

if [ -n "$ARCHIVO" ]; then
  [ -s "$ARCHIVO" ] || _err "el archivo de la revisión no existe o está vacío: $ARCHIVO"
  REV="$(cat "$ARCHIVO")"
else
  nombre="${GITHUB_REF_NAME:-$(git rev-parse --abbrev-ref "$RAMA")}"
  pr="$(gh pr list --head "$nombre" --base develop --state open --json number,comments ${REPO:+-R "$REPO"})" || _err "no pude leer de GitHub el PR de $nombre."
  [ "$(printf '%s' "$pr" | jq length)" -gt 0 ] || _err "la rama $nombre no tiene un PR abierto hacia develop donde esté su revisión."
  # la más reciente que nombra la cabeza; si ninguna la nombra, la última, para decir qué le falta
  REV="$(printf '%s' "$pr" | jq -r --arg m "$MARCA" --arg s "$CABEZA" '[.[0].comments[].body | select(contains($m))]
    | ([.[] | select(any(scan("[0-9a-f]{7,40}"); . as $h | $s | startswith($h)))] | last) // last // empty')"
  [ -n "$REV" ] || _err "el PR #$(printf '%s' "$pr" | jq -r '.[0].number') no trae su revisión escrita. Intégralo con cerrar-slice.sh --revision <archivo>, que la publica (skill estandar-pruebas §6)."
fi
nombra_commit "$REV" "$CABEZA" || _err "la revisión no nombra la cabeza del PR: espera ${CABEZA:0:12}. Si le entraron commits después de revisarlo, revísalos y publícala otra vez."
echo "[revision-ci] la revisión está escrita, sobre ${CABEZA:0:12}."

if ! printf '%s\n' "$TOCA" | grep "^[AM]$(printf '\t')" >/dev/null; then
  falta="$(sin_defensa "$DEV" "$RAMA" "$REV")" || exit 1
  [ -z "$falta" ] || { printf '%s\n' "$falta"; _err "$PIDE_DEFENSA"; }
fi
CAEN="$(printf '%s\n' "$TOCA" | sed -n "s/^[AM]$(printf '\t')//p")"
[ -n "$CAEN" ] || { echo "[revision-ci] no agrega ni cambia pruebas: no hay nada que correr contra la base."; exit 0; }
[ -f "$ADAP" ] || { echo "[revision-ci] el repo no tiene adaptador de pruebas: no sé correr su batería, así que no comprobé que caigan contra la base."; exit 0; }

BASE="$(git merge-base "$DEV" "$RAMA")"; T="$(mktemp -d)"; trap 'git worktree remove --force "$T/base" >/dev/null 2>&1; rm -rf "$T"' EXIT
git worktree add -q --detach "$T/base" "$BASE" || _err "no pude sacar la base $BASE."
git -c core.quotePath=false diff --no-renames --name-only --diff-filter=AMT "$BASE" "$RAMA" | grep -E "$CS_PATRON_PRUEBA" > "$T/archivos"
while IFS= read -r f; do mkdir -p "$T/base/$(dirname "$f")"; git show "$RAMA:$f" > "$T/base/$f"; done < "$T/archivos"
git show "$RAMA:$ADAP" > "$T/adaptador.sh"
( cd "$T/base" && . "$T/adaptador.sh" && { command -v adaptador_correr_bateria >/dev/null || { echo "sin adaptador_correr_bateria" >&2; exit 97; }; } && adaptador_correr_bateria ) > "$T/salida" 2>&1 < /dev/null
[ $? -ne 97 ] || _err "el adaptador ($ADAP) no define adaptador_correr_bateria: no puedo comprobar que las pruebas caigan contra la base."
printf '[revision-ci] batería corrida sobre %s con %s archivos de prueba del PR. Última línea: %s\n' "$(git rev-parse --short "$BASE")" "$(grep -c . "$T/archivos")" "$(tail -n 1 "$T/salida" | cut -c1-200)"

# El nombre que lista el adaptador puede traer variables del shell: en la salida van con su valor, así que valen cualquier texto, también de
# varios renglones: una falla llega hasta el siguiente PASS, FAIL o SKIP. Desde un comando incrustado ya no se compara.
printf '%s\n' "$CAEN" | T="$T" REV="$REV" perl -CSDA -Mutf8 -e '
  open my $s, "<:utf8", "$ENV{T}/salida";
  my @fail = grep { /\A.*\bFAIL\b/ } split /^(?=.*\b(?:PASS|FAIL|SKIP)\b)/m, do { local $/; <$s> // "" };
  my $rev = $ENV{REV}; utf8::decode($rev); # el nombre puede traer " — ": se busca completo
  my $dice = sub { $rev =~ /^[ \t]*No cae contra la base: \Q$_[0]\E — (\S[^\r\n]*)/m ? $1 : "" };
  my $mal = 0;
  while (my $n = <STDIN>) {
    chomp $n; my $lit = $n; $lit =~ s/(?<!\\)(?:\$\(|`).*//s;
    my $re = join ".*?", map { my $x = $_; $x =~ s/\\(.)/$1/g; quotemeta $x } split /(?<!\\)\$(?:\{[^}]*\}|\w+|[?#@*!])/, $lit, -1;
    my ($l) = grep { /$re/s } @fail;
    if (defined $l) { $l =~ s/^\s+|\s+$//g; $l =~ s/\s*\n\s*/ /g; print "  cayó: $n\n      ", substr($l, 0, 300), "\n"; }
    elsif (my $q = $dice->($n)) { print "  no cae, declarada: $n\n      $q\n"; }
    else { print "  NO CAYÓ: $n\n"; $mal++; push @f, $n; }
  }
  if ($mal) { print "[revision-ci] $mal pruebas no caen contra la base y la revisión no lo explica. Si es la dirección contraria, agrega a la revisión:\n", map { "No cae contra la base: $_ — <por qué>\n" } @f; exit 1; }
  print "[revision-ci] todas las pruebas agregadas o cambiadas caen contra la base, o la revisión explica por qué no.\n";'
