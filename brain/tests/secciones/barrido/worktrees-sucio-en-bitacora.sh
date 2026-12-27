# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3l2) FIX-6 / A-1: un worktree ZOMBIE SUCIO deja PENDIENTE en la bitácora (antes: congelaba la rama en silencio) =="
# A-1: conservar el árbol sucio es CORRECTO (C-3), pero si solo la rama `DEJADO (vivo)` alimentara $pend, el
# sucio no anotaría nada. Cadena: worktree retenido → la rama sale como "retenida por worktree" en
# limpiar-ramas → nunca se barre, y SIN registro en ningún lado; sin envejecimiento ni escalación, un solo
# archivo untracked la congelaría indefinidamente aunque la causa raíz del barrido se arreglara.
A1ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a1s.XXXXXX")"; A1REPO="$A1ROOT/repo"; mkdir -p "$A1REPO/.claude/memory"
git -C "$A1REPO" init -q >/dev/null 2>&1
git -C "$A1REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A1REPO" config user.email t@t >/dev/null 2>&1; git -C "$A1REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A1REPO/a.txt"; git -C "$A1REPO" add a.txt >/dev/null 2>&1; git -C "$A1REPO" commit -qm base >/dev/null 2>&1
git -C "$A1REPO" branch feat/integrada develop >/dev/null 2>&1      # ancestro de develop → zombie por (a)
git -C "$A1REPO" worktree add -q "$A1ROOT/wt-sucio" feat/integrada >/dev/null 2>&1
printf 'analisis a medias\n' > "$A1ROOT/wt-sucio/borrador.md"        # UN archivo untracked: eso basta
: > "$A1REPO/.claude/memory/bitacora.md"
# teeth: la rama ES zombie y el árbol SÍ está sucio (si no, el caso de A-1 no se ejercita)
git -C "$A1REPO" merge-base --is-ancestor feat/integrada develop 2>/dev/null \
  && ok "b3l2(teeth): feat/integrada ES zombie (ancestro de develop)" || bad "b3l2(teeth): test mal armado"
[ -n "$(git -C "$A1ROOT/wt-sucio" status --porcelain 2>/dev/null)" ] \
  && ok "b3l2(teeth): el worktree zombie está SUCIO (1 untracked)" || bad "b3l2(teeth): test mal armado, árbol limpio"
a1out="$(cd "$A1REPO" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
printf '%s' "$a1out" | grep -q 'SUCIO' && ok "b3l2: sigue reportando SUCIO y conservando el árbol (C-3 intacto)" || bad "b3l2: regresión de C-3; got: $a1out"
[ -f "$A1ROOT/wt-sucio/borrador.md" ] && ok "b3l2: el untracked SOBREVIVE (nunca se fuerza)" || bad "b3l2: se destruyó trabajo sin commitear"
grep -q 'wt-sucio' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null \
  && ok "FIX-6: el worktree zombie SUCIO deja PENDIENTE en la bitácora (deja de congelar la rama en silencio)" \
  || bad "FIX-6: no quedó rastro del worktree sucio en la bitácora — la rama se congela sin que nadie se entere"
grep -q 'CONGELA esa rama' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null \
  && ok "FIX-6: el pendiente DICE la consecuencia (mientras siga sucio, la rama no se barre)" \
  || bad "FIX-6: el pendiente no explica por qué importa; got: $(cat "$A1REPO/.claude/memory/bitacora.md")"
# idempotencia: 3 corridas más NO duplican el pendiente (mismo dedupe que A-4 para los vivos)
for i in 1 2 3; do ( cd "$A1REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 ); done
a1n=$(grep -c 'wt-sucio' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null || echo 0)
[ "$a1n" = 1 ] && ok "FIX-6: 4 corridas → EXACTAMENTE 1 pendiente (idempotente, como el de los vivos)" \
  || bad "FIX-6: el pendiente del sucio se re-appendeó ($a1n veces)"
# CONTROL de la otra dirección: un worktree zombie REAL (rama CON commits, squash-mergeada) y LIMPIO se
# borra y NO deja pendiente (si el fix anotara siempre, este aserto lo delataría). OJO: la rama lleva un
# commit a propósito — una rama de 0 commits + limpia es el caso del GRAVE (agente recién arrancado) y la
# protege `_worktree_recien_nacido`, NO se barre; aquí probamos el zombie DE VERDAD.
git -C "$A1REPO" checkout -q -b feat/limpia develop >/dev/null 2>&1
printf 'L\n' > "$A1REPO/l.txt"; git -C "$A1REPO" add l.txt >/dev/null 2>&1; git -C "$A1REPO" commit -qm limpia >/dev/null 2>&1
git -C "$A1REPO" checkout -q develop >/dev/null 2>&1
git -C "$A1REPO" merge --squash feat/limpia >/dev/null 2>&1; git -C "$A1REPO" commit -qm "squash feat/limpia" >/dev/null 2>&1
git -C "$A1REPO" worktree add -q "$A1ROOT/wt-limpio" feat/limpia >/dev/null 2>&1
( cd "$A1REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 )
[ ! -d "$A1ROOT/wt-limpio" ] && ok "FIX-6 control: el worktree zombie REAL (con commits) LIMPIO se sigue borrando" || bad "FIX-6 control: dejó de borrar worktrees zombie limpios"
grep -q 'wt-limpio' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null \
  && bad "FIX-6 control: anotó pendiente de un worktree que SÍ se borró (ruido)" \
  || ok "FIX-6 control: el worktree borrado NO deja pendiente (solo el que de verdad quedó retenido)"
rm -rf "$A1ROOT"
