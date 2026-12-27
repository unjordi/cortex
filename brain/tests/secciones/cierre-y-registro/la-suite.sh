echo ""
echo "== (suite) test-brain.sh: una sección que no probó lo que dice cuenta como falla =="
# Quien corre la suite lee su última línea y su código de salida. Cada caso es una sección de juguete corrida como la corre él.
SU="$FAKEHOME/suite"; mkdir -p "$SU"
su_corre() { TEST_BRAIN_TOPE_S="${SU_TOPE:-}" bash "$SCRIPT_DIR/test-brain.sh" "$@" 2>"$SU/err"; echo "salió $?"; }
su_dice()  { [ "$(printf '%s\n' "$1" | tail -n 2 | tr '\n' ' ')" = "==> resultado: $2 PASS · $3 FAIL salió $4 " ]; }

echo 'ok "uno"; ok "dos"' > "$SU/buena.sh"; echo "ok 'tres'; bad 'cuatro'" > "$SU/mala.sh"
o="$(su_corre "$SU/buena.sh")"; o2="$(su_corre "$SU/buena.sh" "$SU/mala.sh")"
su_dice "$o" 2 0 0 && su_dice "$o2" 3 1 1 && printf '%s' "$o2" | grep -q '  FAIL: cuatro' \
  && ok "suite: suma lo de cada sección y sale 0 solo si ninguna falló" || bad "suite: sumó mal o escondió la falla; got: $o / $o2"

echo 'x="$(una_ayuda_que_no_existe)"; [ -z "$x" ] && ok "calla"' > "$SU/sin-ayuda.sh"; echo 'x="$(echo "$SIN_DEFINIR")"; [ -z "$x" ] && ok "calla"' > "$SU/sin-variable.sh"
o="$(su_corre "$SU/sin-ayuda.sh")"; o2="$(su_corre "$SU/sin-variable.sh")"
su_dice "$o" 1 1 1 && su_dice "$o2" 1 1 1 && printf '%s' "$o" | grep -q una_ayuda_que_no_existe && printf '%s' "$o2" | grep -q SIN_DEFINIR \
  && ok "suite: un aserto de silencio no pasa si la sección llamó algo que no existe o usó una variable sin definir" || bad "suite: dio por buena una sección que probó el vacío; got: $o / $o2"

for x in 'muda ' 'contesta {"d":"deny"}' 'otra {"d":"allow"}'; do printf 'printf %%s %s | jq -e %s >/dev/null && ok frena || bad no-frena\n' "'${x#* }'" "'.d == \"deny\"'" > "$SU/${x%% *}.sh"; done
o="$(su_corre "$SU/muda.sh")"; o2="$(su_corre "$SU/contesta.sh")"; o3="$(su_corre "$SU/otra.sh")"
su_dice "$o" 0 1 1 && su_dice "$o2" 1 0 0 && su_dice "$o3" 0 1 1 \
  && ok "suite: un hook que no contesta nada no pasa por uno que contestó lo que debía" || bad "suite: tomó el silencio de un hook por su respuesta; got: $o / $o2 / $o3"

# el hook contesta lo debido en los tres; lo que cambia es con qué código termina, sin y con su propia limpieza al salir
for x in 'bien exit 0' 'truena exit 3' 'limpia trap : EXIT; exit 3'; do mkdir -p "$SU/${x%% *}"; printf 'echo deny; %s\n' "${x#* }" > "$SU/${x%% *}/limite-gasto.sh"
  printf '[ "$(bash "%s")" = deny ] && ok frena\n' "$SU/${x%% *}/limite-gasto.sh" > "$SU/hook-${x%% *}.sh"; done
o="$(su_corre "$SU/hook-bien.sh")"; o2="$(su_corre "$SU/hook-truena.sh")"; o3="$(su_corre "$SU/hook-limpia.sh")"
su_dice "$o" 1 0 0 && su_dice "$o2" 1 1 1 && su_dice "$o3" 1 1 1 && printf '%s' "$o2" | grep -q 'limite-gasto.sh salió con 3' \
  && ok "suite: un hook que contesta lo debido pero termina con error cuenta como falla, porque Claude Code tira su respuesta" || bad "suite: dio por buena la respuesta de un hook que terminó con error; got: $o / $o2 / $o3"

echo "ok 'antes'; exit 0; bad 'después'" > "$SU/muere.sh"; echo ': ' > "$SU/callada.sh"; echo 'echo "  SKIP: aquí no hay con qué"' > "$SU/omitida.sh"
o="$(su_corre "$SU/muere.sh")"; o2="$(su_corre "$SU/callada.sh")"; o3="$(su_corre "$SU/omitida.sh")"
su_dice "$o" 1 1 1 && su_dice "$o2" 0 1 1 && su_dice "$o3" 0 0 0 \
  && ok "suite: cuenta como falla la sección que muere a medias y la que no probó nada; la que dice SKIP, no" || bad "suite: una sección a medias o vacía pasó por buena; got: $o / $o2 / $o3"

echo 'ok "antes"; sleep 300 & echo $! > "'"$SU"'/hijo"; wait' > "$SU/colgada.sh"
# el tope sale de lo que tarda aquí una sección que no hace nada: con uno fijo, en una máquina cargada se cortaría antes de llegar al cuelgue
i=$(date +%s); su_corre "$SU/buena.sh" >/dev/null; t=$(( ($(date +%s) - i) * 5 + 5 ))
o="$(SU_TOPE=$t su_corre "$SU/colgada.sh")"; h="$(cat "$SU/hijo" 2>/dev/null)"; sleep 1
su_dice "$o" 1 1 1 && [ -n "$h" ] && ! ps -o stat= -p "$h" 2>/dev/null | grep -q '^[^Z]' \
  && ok "suite: una sección que se cuelga se corta al vencer su tope, con lo que dejó corriendo" || bad "suite: la colgada no se cortó o dejó un proceso vivo ($h) con tope de $t s; got: $o"
