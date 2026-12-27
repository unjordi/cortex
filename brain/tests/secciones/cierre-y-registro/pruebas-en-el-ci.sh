echo ""
echo "== (ci) el CI no repite lo que ya pasó ahí, y en main corre todo =="
# Corre los pasos de .github/workflows/ci.yml como los corre GitHub: cada vez en una máquina nueva (HOME vacío), con lo que el paso de guardar dejó
# en la carpeta que él mismo dice. El repo es de juguete, con dos secciones y el adaptador de este.
CIY="$SCRIPT_DIR/../.github/workflows/ci.yml"; CI="$(mktemp -d "$FAKEHOME/ci.XXXXXX")"; export CI_CORRIO="$CI/corrio"; CIR="$CI/cortex"
mkdir -p "$CIR/.claude" "$CIR/docs" "$CIR/brain/hooks" "$CIR/brain/tests/secciones/p" "$CIR/brain/tests/secciones/q"; ln -s "$SCRIPT_DIR/skills" "$CIR/brain/skills"; cp "$SCRIPT_DIR/../.claude/estandar-pruebas-adaptador.sh" "$CIR/.claude/"
echo 'echo "$1" >> "$CI_CORRIO"; [ ! -e "$CI_CORRIO.falla-$1" ] || { echo "$1/s" >> "$FALLARON"; exit 1; }' > "$CIR/brain/test-brain.sh"; : > "$CIR/brain/tests/arranque.sh"; echo 1 > "$CIR/brain/hooks/h.sh"; echo 1 > "$CIR/brain/hooks/i.sh"
for s in p q; do printf 'bad \042%s\042\n' "$s" > "$CIR/brain/tests/secciones/$s/s.sh"; done; git -C "$CIR" init -q
( cd "$CIR"; . .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas | awk -F'\t' '{ print $0 "\tQ1\tCONSERVAR\tcorrido\tx\t" $2 "/s" } END { print "UNIDAD\tp/s\tbrain/hooks/h.sh\nUNIDAD\tq/s\tbrain/hooks/i.sh" }' > docs/registro-pruebas.tsv )
ci_paso() { awk -v p="$1" -v k="$2" '/^      - name: /{ n = index($0, p) } n && $1 == k ":" { sub(/^[^:]*: */, ""); print; exit }' "$CIY"; }     # ci_paso <parte del nombre> <campo>
ci_lista() { ci_paso "$1" path | sed "s#^~#$CI/$2#"; }
ci() {   # ci <rama> <sin, si no llega la lista de lo que ya pasó>: una corrida; dice qué secciones corrió y con qué salió
  local m="maquina-$RANDOM$RANDOM" d rc; mkdir -p "$CI/$m"; : > "$CI_CORRIO"; d="$(ci_lista 'Traer la lista' "$m")"
  [ "$2" = sin ] || [ ! -d "$CI/guardada" ] || { mkdir -p "${d%/*}"; cp -R "$CI/guardada" "$d"; }
  ( cd "$CIR"; unset XDG_CACHE_HOME; HOME="$CI/$m" GITHUB_REF="refs/heads/$1" bash -e -c "$(ci_paso 'Pruebas del cerebro' run)" ) > "$CI/dijo" 2>&1; rc=$?; echo "$(tr '\n' ' ' < "$CI_CORRIO")$rc"
  d="$(ci_lista 'Guardar la lista' "$m")"; rm -rf "$CI/guardada"; [ ! -d "$d" ] || cp -R "$d" "$CI/guardada"; }

r="$(ci develop con)|$(ci develop con)"; o="$(cat "$CI/dijo")"; echo 2 > "$CIR/brain/hooks/h.sh"; r="$r|$(ci feat/x con)|$(ci main con)|$(ci develop sin)"
[ "$r" = "p q 0|0|p 0|p q 0|p q 0" ] && printf '%s' "$o" | grep -q '0 corridos · 2 omitidos' \
  && ok "ci: en una rama corre solo los proyectos donde algo cambió y dice cuántas omitió; en main, o si no llega la lista de lo que ya pasó, todo" || bad "ci: repitió lo que ya había pasado, omitió algo en main o sin la lista, o calló lo que omitió; got: $r / $o"

echo 3 > "$CIR/brain/hooks/h.sh"; echo 3 > "$CIR/brain/hooks/i.sh"; : > "$CI_CORRIO.falla-p"; r="$(ci develop con)"; rm "$CI_CORRIO.falla-p"; r="$r|$(ci develop con)"
[ "$r" = "p q 1|p 0" ] && ci_paso 'Guardar la lista' if | grep -q '!cancelled()' \
  && ok "ci: si algo falla el CI sale en rojo, y la siguiente corrida repite solo eso" || bad "ci: dejó pasar una falla, o repitió lo que sí había pasado; got: $r"
rm -rf "$CI"
