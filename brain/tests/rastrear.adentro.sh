#!/usr/bin/env bash
# La mitad de rastrear.sh que corre dentro del contenedor, parada en /w (una copia del repo).
set -u
S=brain/tests/secciones; [ $# -gt 0 ] || set -- $(ls "$S")
for a in "$@"; do a="${a#"$S"/}"; if [ -d "$S/$a" ]; then find "$S/$a" -name '*.sh'; else a="$S/${a%.sh}.sh"; if [ -f "$a" ]; then echo "$a"; else echo "[rastrear] no existe $a" >&2; touch /t/falta; fi; fi; done | sort -u > /t/lista
_una() { local n; n="$(printf '%s' "${1#brain/tests/secciones/}" | tr / _)"
  strace -f -y -s 300 --seccomp-bpf -e trace=execve,connect,open,openat,clone,clone3,fork,vfork -o "/t/$n.log" bash brain/tests/arranque.sh "$1" > "/t/$n.sal" 2>/dev/null </dev/null
  echo "$?" > "/t/$n.rc"; gzip -f "/t/$n.log"; }
export -f _una; tr '\n' '\0' < /t/lista | xargs -r -0 -n 1 -P "$V" bash -c '_una "$1"' _
mal=0; [ ! -e /t/falta ] || mal=1
while IFS= read -r f; do
  u="${f#"$S"/}"; u="${u%.sh}"; n="/t/$(printf '%s' "$u" | tr / _).sh"
  if [ "$(cat "$n.rc")" != 0 ] || ! grep -q '^==> sección: ' "$n.sal"; then
    mal=1; echo "[rastrear] $u falló bajo el rastreo; no digo qué usa: $(grep -m 2 '^  FAIL' "$n.sal" | cut -c1-300)" >&2; continue; fi
  o=-; ! grep -q '  SKIP' "$n.sal" || o="$f"
  printf '%s\t%s\t-\t%s\n' "$u" "$n.log.gz" "$o"
done < /t/lista > /t/entrada
git -c core.quotepath=off ls-files | sort > /t/todos; . .claude/estandar-pruebas-adaptador.sh; adaptador_codigo < /t/todos | comm -23 /t/todos - | grep -v '^brain/tests/secciones/' > /t/pruebas   # a las secciones no hay que seguirlas: cada una se mira sola
python3 brain/skills/estandar-pruebas/usa.py /t/pruebas < /t/entrada || mal=1
exit $mal
