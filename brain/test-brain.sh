#!/usr/bin/env bash
# test-brain.sh — la suite del cerebro. Cada sección (brain/tests/secciones/<proyecto>/<sección>.sh) corre sola, en su propio proceso,
# con el arranque común (brain/tests/arranque.sh): ninguna depende de lo que dejó otra, y se puede correr nada más una.
#
#   bash brain/test-brain.sh                    todas
#   bash brain/test-brain.sh <proyecto> …       las de esos proyectos (los nombres de las carpetas)
#   bash brain/test-brain.sh <ruta.sh> …        esas secciones
#
# Imprime la salida de cada sección y, al final, "==> resultado: N PASS · M FAIL". Cuenta como falla una sección que muere sin dar su
# resultado, la que pasa del tope que le pongas y la que no probó nada ni dijo SKIP. Sale 0 solo con 0 FAIL.
#   TEST_BRAIN_A_LA_VEZ   cuántas secciones a la vez (los núcleos de la máquina)
#   FALLARON              archivo donde dejar las que fallaron, "<proyecto>/<sección>" por renglón (lo pide correr-pruebas.sh)
#   SALTARON              lo mismo, con las que dijeron SKIP: omitieron algo en esta máquina
#   TEST_BRAIN_TOPE_S     segundos que puede tardar una (sin tope)
set -u
FALLARON="${FALLARON:-/dev/null}"; ANOTA="$FALLARON"; SALTARON="${SALTARON:-/dev/null}"; ANOTA_SKIP="$SALTARON"; unset FALLARON SALTARON   # que no la hereden las suites de juguete de alguna sección
AQUI="$(cd "$(dirname "$0")" && pwd)"; SECCIONES="$AQUI/tests/secciones"
A_LA_VEZ="${TEST_BRAIN_A_LA_VEZ:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)}"; export TOPE="${TEST_BRAIN_TOPE_S:-0}"
export ARRANQUE="$AQUI/tests/arranque.sh"

LISTA="$(if [ $# -eq 0 ]; then find "$SECCIONES" -name '*.sh' -type f; else for a in "$@"; do
  if [ -d "$SECCIONES/$a" ]; then find "$SECCIONES/$a" -name '*.sh' -type f
  elif [ -f "$a" ]; then printf '%s\n' "$(cd "$(dirname "$a")" && pwd)/$(basename "$a")"
  else echo "[test-brain] no hay proyecto ni sección: $a" >&2; exit 2; fi; done; fi)" || exit 2
LISTA="$(printf '%s\n' "$LISTA" | grep . | LC_ALL=C sort -u)"
[ -n "$LISTA" ] || { echo "[test-brain] no encontré ninguna sección en $SECCIONES" >&2; exit 2; }

SAL="$(mktemp -d "${TMPDIR:-/tmp}/brain-suite.XXXXXX")"; export SAL
trap 'rm -rf "$SAL"' EXIT; trap 'exit 130' INT TERM

# Corre una sección con tope. Al vencer, o si se corta la suite, cierra también lo que la sección haya dejado corriendo.
_una() {
  local o="$SAL/$(printf '%s' "$1" | tr '/' '_')"
  perl -e 'my $t=shift; my $p=fork; if(!$p){ setpgrp; exec @ARGV; exit 127 } my $fin=sub { kill 9, -$p; print "  ** ",shift,"\n"; exit 1 };
    $SIG{ALRM}=sub { $fin->("pasó de $t s y se cortó") }; $SIG{INT}=$SIG{TERM}=sub { $fin->("se cortó la suite") }; $|=1; alarm $t; waitpid $p,0; exit($?>>8 || $?)' \
    "$TOPE" bash "$ARRANQUE" "$1" >"$o" 2>&1 </dev/null
  echo "[test-brain] $(basename "$1" .sh): $(grep '^==> sección: ' "$o" | tail -n 1 | sed 's/^==> sección: //' | grep . || echo 'sin resultado')" >&2
}
export -f _una
printf '%s\n' "$LISTA" | tr '\n' '\0' | xargs -0 -n 1 -P "$A_LA_VEZ" bash -c '_una "$1"' _

PASS=0 FAIL=0
while IFS= read -r f; do
  o="$SAL/$(printf '%s' "$f" | tr '/' '_')"; n="${f#"$SECCIONES"/}"; n="${n%.sh}"; r="$(grep '^==> sección: ' "$o" 2>/dev/null | tail -n 1)"
  grep -v '^==> sección: ' "$o" 2>/dev/null; ! grep -q '^  SKIP' "$o" 2>/dev/null || echo "$n" >> "$ANOTA_SKIP"
  if [ -z "$r" ]; then echo "$n" >> "$ANOTA"; echo "  FAIL: la sección $n no terminó"; FAIL=$((FAIL+1 + $(grep -c '^  FAIL: ' "$o"))); PASS=$((PASS + $(grep -c '^  PASS: ' "$o"))); continue; fi
  r="${r#==> sección: }"; p="${r%% *}"; r="${r#*· }"; x="${r%% *}"; PASS=$((PASS+p)); FAIL=$((FAIL+x)); [ "$x" = 0 ] || echo "$n" >> "$ANOTA"
  [ $((p+x)) -gt 0 ] || grep -q SKIP "$o" || { echo "  FAIL: la sección $n no probó nada"; FAIL=$((FAIL+1)); echo "$n" >> "$ANOTA"; }
done <<EOF
$LISTA
EOF
echo ""
echo "==> resultado: $PASS PASS · $FAIL FAIL"
[ "$FAIL" -eq 0 ]
