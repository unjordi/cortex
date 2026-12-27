# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3r) limpiar-worktrees: M-3 — un worktree en HEAD DETACHED se NOMBRA (antes: invisible, ni zombie ni vivo, se acumulaba para siempre) =="
M3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m3.XXXXXX")"; M3REPO="$M3ROOT/repo"; mkdir -p "$M3REPO"
git -C "$M3REPO" init -q >/dev/null 2>&1
git -C "$M3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$M3REPO" config user.email t@t >/dev/null 2>&1; git -C "$M3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M3REPO/a.txt"; git -C "$M3REPO" add a.txt >/dev/null 2>&1; git -C "$M3REPO" commit -qm base >/dev/null 2>&1
M3SHA="$(git -C "$M3REPO" rev-parse develop)"
git -C "$M3REPO" worktree add -q --detach "$M3ROOT/wt-det" "$M3SHA" >/dev/null 2>&1
git -C "$M3REPO" worktree list --porcelain 2>/dev/null | grep -q '^detached$' && ok "b3r(teeth): el worktree quedó en HEAD detached (sin línea 'branch')" || bad "b3r(teeth): test mal armado"
m3out="$(cd "$M3REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$m3out" | grep -q 'DETACHED.*wt-det' && ok "b3r: M-3 — el worktree detached se NOMBRA explícitamente en el reporte" || bad "b3r: M-3 — el worktree detached sigue invisible; got: $m3out"
rm -rf "$M3ROOT"
