# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3p) limpiar-worktrees: M-4 — un worktree PRUNABLE (directorio ya borrado) no se reporta 'vivo' ni retiene su rama =="
M4ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m4.XXXXXX")"; M4REPO="$M4ROOT/repo"; mkdir -p "$M4REPO"
git -C "$M4REPO" init -q >/dev/null 2>&1
git -C "$M4REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$M4REPO" config user.email t@t >/dev/null 2>&1; git -C "$M4REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M4REPO/a.txt"; git -C "$M4REPO" add a.txt >/dev/null 2>&1; git -C "$M4REPO" commit -qm base >/dev/null 2>&1
git -C "$M4REPO" checkout -q -b feat/p develop >/dev/null 2>&1
printf 'p\n' > "$M4REPO/p.txt"; git -C "$M4REPO" add p.txt >/dev/null 2>&1; git -C "$M4REPO" commit -qm p >/dev/null 2>&1
git -C "$M4REPO" checkout -q develop >/dev/null 2>&1
git -C "$M4REPO" worktree add -q "$M4ROOT/wt-p" feat/p >/dev/null 2>&1
git -C "$M4REPO" worktree list --porcelain 2>/dev/null | grep -q 'wt-p' && ok "b3p(teeth): el worktree wt-p quedó registrado" || bad "b3p(teeth): test mal armado, no hay worktree"
rm -rf "$M4ROOT/wt-p"
m4out="$(cd "$M4REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$m4out" | grep -q 'wt-p' && bad "b3p: M-4 REGRESIÓN — el worktree prunable sigue apareciendo en el reporte (no se podó antes de listar); got: $m4out" || ok "b3p: M-4 — el worktree prunable ya NO aparece (se podó antes de listar)"
git -C "$M4REPO" worktree list --porcelain 2>/dev/null | grep -q 'wt-p' && bad "b3p: M-4 — el registro del worktree prunable NO se limpió" || ok "b3p: M-4 — el registro del worktree prunable se limpió (git worktree prune)"
rm -rf "$M4ROOT"
