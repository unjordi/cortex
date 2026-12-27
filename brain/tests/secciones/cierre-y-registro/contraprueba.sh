# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (contraprueba) una prueba nueva tiene que fallar contra la base =="
# Repo de prueba: la base tiene suma() con el bug (resta) y HEAD lo arregla. test-suma.sh mide el efecto
# (suma 2 3 = 5); test-taut.sh no puede fallar. contraprueba.sh corre cada una contra la base.
CPB_SH="$SCRIPT_DIR/skills/cerrar-slice/contraprueba.sh"
CPB="$(mktemp -d "${TMPDIR:-/tmp}/tb-contraprueba.XXXXXX")"
(
  cd "$CPB" && git init -q && git config user.email t@t && git config user.name t \
  && printf 'suma() { echo $(( $1 - $2 )); }\n' > lib.sh && git add lib.sh && git commit -qm base \
  && git tag base \
  && printf 'suma() { echo $(( $1 + $2 )); }\n' > lib.sh && git commit -qam arreglo \
  && printf '. ./lib.sh\n[ "$(suma 2 3)" = 5 ]\n' > test-suma.sh \
  && printf '. ./lib.sh\n[ 1 = 1 ]\n' > test-taut.sh
) >/dev/null 2>&1
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'bash test-suma.sh' -- test-suma.sh 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$o" | grep -q "FALLA contra base" && ( cd "$CPB" && bash test-suma.sh ) \
  && ok "contraprueba: la prueba que mide el efecto falla contra la base (sale 0 y lo dice)" \
  || bad "contraprueba: la prueba buena no se vio fallar contra la base (rc=$rc): $o"
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'bash test-taut.sh' -- test-taut.sh 2>&1)"; rc=$?
[ "$rc" = 1 ] && printf '%s' "$o" | grep -q "PASA contra base" \
  && ok "contraprueba: la prueba que no puede fallar se rechaza (sale 1)" \
  || bad "contraprueba: la tautología no se rechazó (rc=$rc): $o"
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'bash test-suma.sh | tail -n 5' -- test-suma.sh 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$o" | grep -q "FALLA contra base" \
  && ok "contraprueba: un comando con tubería no esconde el rojo de la prueba" \
  || bad "contraprueba: la tubería del comando escondió el rojo (rc=$rc): $o"
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'true' -- no-existe.sh 2>&1)"; rc=$?
[ "$rc" = 2 ] && ok "contraprueba: un archivo de prueba inexistente es error de uso (sale 2)" \
  || bad "contraprueba: archivo inexistente rc=$rc (esperaba 2): $o"
r=""; for c in 'no-existe-este-comando' 'bash no-existe.sh | tail -n 5'; do bash "$CPB_SH" --repo "$CPB" --base base --cmd "$c" -- test-suma.sh >/dev/null 2>&1; rc=$?; [ "$rc" = 2 ] || r="$r [$c: rc=$rc]"; done
[ -z "$r" ] && ok "contraprueba: un comando que no se pudo ejecutar no cuenta como rojo (sale 2)" \
  || bad "contraprueba: dio por contraprueba un comando que nunca corrió:$r"
[ "$(git -C "$CPB" worktree list | wc -l | tr -d ' ')" = 1 ] \
  && ok "contraprueba: no deja worktrees montados" \
  || bad "contraprueba: dejó worktrees: $(git -C "$CPB" worktree list)"
rm -rf "$CPB"
