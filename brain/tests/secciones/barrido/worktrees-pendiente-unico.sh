# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3n) limpiar-worktrees: A-4 — el pendiente de un worktree VIVO no se re-appendea en cada corrida =="
A4ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a4.XXXXXX")"; A4REPO="$A4ROOT/repo"; mkdir -p "$A4REPO/.claude/memory"
git -C "$A4REPO" init -q >/dev/null 2>&1
git -C "$A4REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A4REPO" config user.email t@t >/dev/null 2>&1; git -C "$A4REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A4REPO/a.txt"; git -C "$A4REPO" add a.txt >/dev/null 2>&1; git -C "$A4REPO" commit -qm base >/dev/null 2>&1
git -C "$A4REPO" checkout -q -b feat/viva develop >/dev/null 2>&1
printf 'y\n' > "$A4REPO/g.txt"; git -C "$A4REPO" add g.txt >/dev/null 2>&1; git -C "$A4REPO" commit -qm viva >/dev/null 2>&1
git -C "$A4REPO" checkout -q develop >/dev/null 2>&1
git -C "$A4REPO" worktree add -q "$A4ROOT/wt-viva" feat/viva >/dev/null 2>&1
: > "$A4REPO/.claude/memory/bitacora.md"
( cd "$A4REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run >/dev/null 2>&1 )
[ ! -s "$A4REPO/.claude/memory/bitacora.md" ] && ok "b3n: el --dry-run no anota el pendiente en la bitácora" || bad "b3n: el --dry-run escribió en la bitácora: $(cat "$A4REPO/.claude/memory/bitacora.md")"
for i in 1 2 3; do ( cd "$A4REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 ); done
n_bloques=$(grep -c 'worktrees pendientes tras barrido' "$A4REPO/.claude/memory/bitacora.md" 2>/dev/null || echo 0)
[ "$n_bloques" = 1 ] && ok "b3n: A-4 — 3 corridas → EXACTAMENTE 1 bloque en la bitácora (antes: N idénticos)" || bad "b3n: A-4 — se re-appendeó el pendiente ($n_bloques bloques)"
rm -rf "$A4ROOT"
