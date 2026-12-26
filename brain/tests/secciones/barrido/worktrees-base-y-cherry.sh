# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3b) limpiar-worktrees: base de integración configurable + detección por cherry (G7) =="
# Flujo mini-develop: la base es una rama PERSONAL (no develop) y las ramitas se integran por merge
# LOCAL (a veces squash) → antes quedaban zombies eternos (base fija a develop + sin detección por
# equivalencia de parche). Ahora: CLAUDE_INTEGRACION_BASE fija la base; git cherry caza el squash local.
G7ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-g7.XXXXXX")"; G7REPO="$G7ROOT/repo"; mkdir -p "$G7REPO"
git -C "$G7REPO" init -q >/dev/null 2>&1
git -C "$G7REPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$G7REPO" config user.email t@t >/dev/null 2>&1
git -C "$G7REPO" config user.name  tester >/dev/null 2>&1
printf 'base\n' > "$G7REPO/base.txt"; git -C "$G7REPO" add base.txt >/dev/null 2>&1; git -C "$G7REPO" commit -qm base >/dev/null 2>&1
# ramita MERGEADA por squash LOCAL a la rama personal (no queda de ancestro, pero su parche sí está)
git -C "$G7REPO" checkout -q -b feat/hecha >/dev/null 2>&1
printf 'x\n' > "$G7REPO/f.txt"; git -C "$G7REPO" add f.txt >/dev/null 2>&1; git -C "$G7REPO" commit -qm hecha >/dev/null 2>&1
git -C "$G7REPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$G7REPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$G7REPO" commit -qm "squash feat/hecha" >/dev/null 2>&1
git -C "$G7REPO" worktree add -q "$G7ROOT/wt-hecha" feat/hecha >/dev/null 2>&1
# ramita VIVA (commits nuevos aún no integrados)
git -C "$G7REPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
printf 'y\n' > "$G7REPO/g.txt"; git -C "$G7REPO" add g.txt >/dev/null 2>&1; git -C "$G7REPO" commit -qm viva >/dev/null 2>&1
git -C "$G7REPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$G7REPO" worktree add -q "$G7ROOT/wt-viva" feat/viva >/dev/null 2>&1
out="$(cd "$G7REPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$out" | grep -q 'zombie.*feat/hecha' && ok "G7: ramita squash-mergeada a rama personal (base configurable) → zombie" || bad "G7: no detectó como zombie la ramita squash-mergeada a la rama personal; got: $out"
printf '%s' "$out" | grep -q 'DEJADO.*feat/viva'  && ok "G7: ramita viva no integrada → conservada"                                     || bad "G7: no conservó la ramita viva; got: $out"
rm -rf "$G7ROOT"

# ── (b3-grave) PROTECCIÓN ANTI-AGENTE-VIVO + anti-regresión (reflog) ────────────────────────────────
# GRAVE 2026-10-20 (axon-master): una rama RECIÉN creada de la base (0 commits) es indistinguible de "ya
# integrada" por equivalencia de parche → el barrido la declaraba zombie y, con el árbol LIMPIO (agente entre
# ediciones), git BORRABA su worktree con el agente dentro (25 turnos perdidos). Fix: una rama recién nacida
# DE VERDAD (0 commits propios + árbol limpio + reflog SOLO «Created from», sin trabajo) se RETIENE antes del
# veredicto de zombie. REGRESIÓN que atrapó claudio: ff/merge-commit dejan 0-ahead+limpio = misma huella que
# un recién nacido → el reflog (con «commit:»/«merge:») las distingue. Las 6 filas de la tabla de claudio:
GVROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-gv.XXXXXX")"; GVREPO="$GVROOT/repo"; mkdir -p "$GVREPO"
git -C "$GVREPO" init -q >/dev/null 2>&1
git -C "$GVREPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$GVREPO" config user.email t@t >/dev/null 2>&1; git -C "$GVREPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$GVREPO/base.txt"; git -C "$GVREPO" add base.txt >/dev/null 2>&1; git -C "$GVREPO" commit -qm base >/dev/null 2>&1
gv_commit() { git -C "$GVREPO" checkout -q -b "$1" miDevelop >/dev/null 2>&1; printf '%s\n' "$1" > "$GVREPO/${2}.txt"; git -C "$GVREPO" add "${2}.txt" >/dev/null 2>&1; git -C "$GVREPO" commit -qm "$2" >/dev/null 2>&1; git -C "$GVREPO" checkout -q miDevelop >/dev/null 2>&1; }
# fila 1 — agente recién arrancado: 0 commits, LIMPIO → conservar (ACTIVO) [el GRAVE]
git -C "$GVREPO" branch feat/recien miDevelop >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-recien" feat/recien >/dev/null 2>&1
# fila 2 — agente trabajando sin commit: 0 commits, SUCIO → conservar por el camino SUCIO (NO ACTIVO)
git -C "$GVREPO" branch feat/sucia miDevelop >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-sucia" feat/sucia >/dev/null 2>&1
printf 'editado sin commitear\n' >> "$GVROOT/wt-sucia/base.txt"
# fila 3 — integrado por FAST-FORWARD (reflog con commit) → barrer (zombie)
gv_commit feat/ff ff; git -C "$GVREPO" merge --ff-only feat/ff >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-ff" feat/ff >/dev/null 2>&1
# fila 4 — integrado por MERGE COMMIT (--no-ff) → barrer (zombie)
gv_commit feat/mc mc; git -C "$GVREPO" merge --no-ff -m "merge mc" feat/mc >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-mc" feat/mc >/dev/null 2>&1
# fila 5 — integrado por SQUASH → barrer (zombie)
gv_commit feat/sq sq; git -C "$GVREPO" merge --squash feat/sq >/dev/null 2>&1; git -C "$GVREPO" commit -qm "squash feat/sq" >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-sq" feat/sq >/dev/null 2>&1
# fila 6 — commits SIN integrar → conservar (DEJADO vivo)
gv_commit feat/viva viva
git -C "$GVREPO" worktree add -q "$GVROOT/wt-viva" feat/viva >/dev/null 2>&1
# HORAS=0: aquí protege no tener commits propios, no la edad
gvout="$(cd "$GVREPO" && CLAUDE_WT_RECIEN_HORAS=0 CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
# fila 1
if printf '%s' "$gvout" | grep -qE 'ACTIVO.*feat/recien' && ! printf '%s' "$gvout" | grep -qE 'zombie.*feat/recien'; then
  ok "b3-grave 1: recién arrancado (0 commits, limpio) → ACTIVO, NO zombie (el GRAVE; el viejo lo borraba)"
else bad "b3-grave 1: no protegió al recién arrancado (o salió como zombie); got: $gvout"; fi
# fila 2
printf '%s' "$gvout" | grep -qE 'SUCIO \(no se tocaría\).*feat/sucia' \
  && ok "b3-grave 2: trabajando sin commit (sucio) → se conserva y se reporta SUCIO" \
  || bad "b3-grave 2: una rama sin commits con el árbol sucio no se reportó SUCIO; got: $gvout"
# filas 3,4,5 — integrados por ff / merge-commit / squash → DEBEN barrerse (anti-regresión de claudio)
for b in ff mc sq; do
  if printf '%s' "$gvout" | grep -qE "zombie.*feat/$b"; then ok "b3-grave 3-5: integrado por $b → zombie (se barre; reflog lo distingue del recién nacido)"
  else bad "b3-grave 3-5: integrado por $b NO se barrió (REGRESIÓN: 0-ahead+limpio tratado como recién nacido); got: $gvout"; fi
done
# fila 6
printf '%s' "$gvout" | grep -qE 'DEJADO.*feat/viva' \
  && ok "b3-grave 6: commits sin integrar → DEJADO vivo (conservado)" \
  || bad "b3-grave 6: no conservó la rama con commits sin integrar; got: $gvout"
rm -rf "$GVROOT"
