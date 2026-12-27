# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c4) FIX-2 / C-2: limpiar-ramas EXAMINA las ramas REMOTAS sin contraparte local (antes: invisibles) =="
# C-2: si el bucle recorriera SOLO `refs/heads`, una rama viva en `origin` sin rama local no se examinaría,
# no se barrería y ni saldría en el resumen como omitida (`barrer_remota()` solo alcanza una remota si su
# LOCAL fue declarada zombie primero — sin local, no hay entrada al código). Por eso limpiar-ramas EXAMINA
# también las remotas sin contraparte local.
C2RAMA_BASE=develop
C2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2r.XXXXXX")"; C2BARE="$C2ROOT/remote.git"; C2REPO="$C2ROOT/repo"
git init -q --bare "$C2BARE" >/dev/null 2>&1
git init -q "$C2REPO" >/dev/null 2>&1
git -C "$C2REPO" symbolic-ref HEAD "refs/heads/$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" config user.email t@t >/dev/null 2>&1; git -C "$C2REPO" config user.name tester >/dev/null 2>&1
git -C "$C2REPO" remote add origin "$C2BARE" >/dev/null 2>&1
printf 'base\n' > "$C2REPO/base.txt"; git -C "$C2REPO" add base.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm base >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin "$C2RAMA_BASE" >/dev/null 2>&1
# feat/D — RESIDUO: squash-integrada a la base, su LOCAL ya se borró, su REMOTA sigue viva. Es el caso
# exacto de las 8 remotas de población A: el trabajo está integrado, solo sobra el puntero.
git -C "$C2REPO" checkout -q -b feat/D "$C2RAMA_BASE" >/dev/null 2>&1
printf 'd\n' > "$C2REPO/d.txt"; git -C "$C2REPO" add d.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm "trabajo D" >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin feat/D >/dev/null 2>&1
git -C "$C2REPO" checkout -q "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" merge --squash feat/D >/dev/null 2>&1; git -C "$C2REPO" commit -qm "squash de feat/D" >/dev/null 2>&1
git -C "$C2REPO" push -q origin "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" branch -D feat/D >/dev/null 2>&1                      # la local se va, la remota queda
# feat/C — POBLACIÓN B: trabajo jamás integrado, sin local, remota viva. NO se toca: es trabajo represado,
# no residuo. Que el mecanismo no lo confunda con basura es la mitad del trabajo de este fix.
git -C "$C2REPO" checkout -q -b feat/C "$C2RAMA_BASE" >/dev/null 2>&1
printf 'TRABAJO REPRESADO\n' > "$C2REPO/c.txt"; git -C "$C2REPO" add c.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm "trabajo C sin integrar" >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin feat/C >/dev/null 2>&1
git -C "$C2REPO" checkout -q "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" branch -D feat/C >/dev/null 2>&1
git -C "$C2REPO" fetch -q --prune origin >/dev/null 2>&1
# teeth: las dos remotas existen y NINGUNA tiene contraparte local (si no, el test no prueba nada)
{ git -C "$C2REPO" ls-remote --exit-code --heads origin feat/D >/dev/null 2>&1 \
  && git -C "$C2REPO" ls-remote --exit-code --heads origin feat/C >/dev/null 2>&1; } \
  && ok "b3c4(teeth): feat/D y feat/C existen en origin antes del barrido" || bad "b3c4(teeth): faltaba alguna remota (test mal armado)"
{ ! git -C "$C2REPO" rev-parse --verify -q refs/heads/feat/D >/dev/null 2>&1 \
  && ! git -C "$C2REPO" rev-parse --verify -q refs/heads/feat/C >/dev/null 2>&1; } \
  && ok "b3c4(teeth): ninguna de las dos tiene contraparte LOCAL (son las invisibles de C-2)" || bad "b3c4(teeth): había local, el caso de C-2 no se ejercita"
# ── dry-run: las remota-only aparecen NOMBRADAS, cada una con su veredicto
c2dry="$(cd "$C2REPO" && CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$c2dry" | grep -q 'borraría: origin/feat/D' \
  && ok "FIX-2: feat/D se clasifica como INTEGRADA (residuo) por señal squash-safe" \
  || bad "FIX-2: no clasificó feat/D como integrada; got: $c2dry"
printf '%s' "$c2dry" | grep -q 'borraría: origin/feat/C' \
  && bad "FIX-2: propone borrar feat/C, que tiene trabajo jamás integrado (población B)" \
  || ok "FIX-2: NO propone borrar feat/C (trabajo represado, no residuo)"
printf '%s' "$c2dry" | grep -q 'CONSERVADA (remota sin local, trabajo sin integrar): origin/feat/C' \
  && ok "FIX-2: feat/C se CONSERVA y se NOMBRA (deja de ser un silent cap)" \
  || bad "FIX-2: feat/C no se reportó; got: $c2dry"
printf '%s' "$c2dry" | grep -q 'Remotas sin local: 2 examinada(s)' \
  && ok "FIX-2: el resumen deja de mentir — cuenta las 2 remotas sin local como universo aparte" \
  || bad "FIX-2: el resumen no cuenta las remotas sin local; got: $c2dry"
# el dry-run no toca nada
git -C "$C2REPO" ls-remote --exit-code --heads origin feat/D >/dev/null 2>&1 \
  && ok "FIX-2: --dry-run NO borró la remota (solo reportó)" || bad "FIX-2: ¡el dry-run borró origin/feat/D!"
# ── corrida REAL: se borra el residuo, sobrevive el trabajo represado
c2real="$(cd "$C2REPO" && CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
! git -C "$C2REPO" ls-remote --exit-code --heads origin feat/D >/dev/null 2>&1 \
  && ok "FIX-2: tras el barrido REAL, origin/feat/D ya no existe (residuo barrido)" \
  || bad "FIX-2: origin/feat/D sobrevivió al barrido real; got: $c2real"
git -C "$C2REPO" ls-remote --exit-code --heads origin feat/C >/dev/null 2>&1 \
  && ok "FIX-2: origin/feat/C (trabajo represado) sigue INTACTA — la población B no se toca" \
  || bad "FIX-2: BORRÓ trabajo jamás integrado (PÉRDIDA DE DATOS)"
# ── la señal (b) NO debe aplicarse a una remota: su premisa es "la remota ya no existe"
( . "$HOOKS/ramas-zombie.sh"
  bz_remota_integrada "$C2REPO" feat/C "origin/feat/C" "origin/$C2RAMA_BASE" \
    && bad "FIX-2: bz_remota_integrada declaró integrada una rama con trabajo propio (¿coló la señal (b)?)" \
    || ok "FIX-2: bz_remota_integrada solo admite señales POSITIVAS squash-safe (razón=$BZ_RRAZON)"
)
# ── las otras formas de haberse integrado, y lo que nunca se borra. Todas sin local; el barrido corre sin fetch.
c2g() { git -C "$C2REPO" "$@" >/dev/null 2>&1; }
c2rama() { local b="$1" f; shift; c2g checkout -q -b "$b" "$C2RAMA_BASE"; for f in "$@"; do printf '%s\n' "$f" > "$C2REPO/$f.txt"; c2g add "$f.txt"; c2g commit -qm "$f"; done; c2g push -q -u origin "$b"; c2g checkout -q "$C2RAMA_BASE"; }
c2rama feat/ancestro anc; c2g merge --no-ff -m "merge" feat/ancestro
c2rama feat/conpie p1 p2; c2g merge --squash feat/conpie; c2g commit -qm "squash

Rama: feat/conpie"
c2rama feat/conpr q1 q2; c2g merge --squash feat/conpr; c2g commit -qm "squash sin pie"
printf 'feat/conpr\t%s\n' "$(git -C "$C2REPO" rev-parse feat/conpr)" > "$C2ROOT/prs"
c2rama feat/movida mov; c2g merge --squash feat/movida; c2g commit -qm "squash movida"
c2rama DevelopBeto; c2rama keep/respaldo
c2g push -q origin "$C2RAMA_BASE"; c2g branch -D feat/ancestro feat/conpie feat/conpr feat/movida DevelopBeto keep/respaldo
C2NUEVO="$(git -C "$C2BARE" -c user.name=colega -c user.email=c@t commit-tree -p feat/movida -m "trabajo nuevo del colega" 'feat/movida^{tree}')"
git -C "$C2BARE" update-ref refs/heads/feat/movida "$C2NUEVO"   # un colega siguió la rama; este clon no lo sabe
[ "$(git -C "$C2BARE" for-each-ref --format=x refs/heads/feat/ancestro refs/heads/feat/conpie refs/heads/feat/conpr refs/heads/feat/movida refs/heads/DevelopBeto refs/heads/keep/respaldo | wc -l | tr -d ' ')" = 6 ] \
  && ok "FIX-2(teeth): las seis remotas existen antes del barrido" || bad "FIX-2(teeth): escenario mal armado"
c2mas="$(cd "$C2REPO" && CLAUDE_BZ_PRCACHE="$C2ROOT/prs" CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
for _b in "feat/ancestro:por merge" "feat/conpie:por squash con su pie Rama:" "feat/conpr:por su PR mergeado"; do
  git -C "$C2BARE" rev-parse -q --verify "refs/heads/${_b%%:*}" >/dev/null && bad "FIX-2: no barrió ${_b%%:*}, integrada ${_b#*:}; got: $c2mas" || ok "FIX-2: remota sin local integrada ${_b#*:} → se barre"
done
[ "$(git -C "$C2BARE" rev-parse -q --verify refs/heads/feat/movida)" = "$C2NUEVO" ] && ok "FIX-2: la remota que avanzó desde el último fetch se conserva con el trabajo nuevo" || bad "FIX-2: BORRÓ una remota con trabajo que este clon no había visto; got: $c2mas"
for _b in DevelopBeto keep/respaldo; do
  git -C "$C2BARE" rev-parse -q --verify "refs/heads/$_b" >/dev/null && ok "FIX-2: $_b remota, sin local y sin commits propios → nunca se borra" || bad "FIX-2: BORRÓ $_b del servidor; got: $c2mas"
done
# ── ESCAPE: LIMPIAR_RAMAS_SIN_REMOTAS=1 salta la pasada entera (control de que la pasada es opcional)
git -C "$C2REPO" checkout -q -b feat/E "$C2RAMA_BASE" >/dev/null 2>&1
printf 'e\n' > "$C2REPO/e.txt"; git -C "$C2REPO" add e.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm "trabajo E" >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin feat/E >/dev/null 2>&1
git -C "$C2REPO" checkout -q "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" merge --squash feat/E >/dev/null 2>&1; git -C "$C2REPO" commit -qm "squash de feat/E" >/dev/null 2>&1
git -C "$C2REPO" branch -D feat/E >/dev/null 2>&1
c2skip="$(cd "$C2REPO" && CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" LIMPIAR_RAMAS_SIN_REMOTAS=1 bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$c2skip" | grep -q 'Remotas sin local: 0 examinada(s)' \
  && ok "FIX-2: LIMPIAR_RAMAS_SIN_REMOTAS=1 salta la pasada de remotas (escape disponible)" \
  || bad "FIX-2: el escape no funcionó; got: $c2skip"
rm -rf "$C2ROOT"
