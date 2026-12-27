# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3q) limpiar-worktrees: M-6 — el worktree PRINCIPAL se detecta por la lista de git (no por el cwd de quien corre el script) =="
M6ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m6.XXXXXX")"; M6REPO="$M6ROOT/repo"; mkdir -p "$M6REPO"
git -C "$M6REPO" init -q >/dev/null 2>&1
git -C "$M6REPO" symbolic-ref HEAD refs/heads/feat/main-work >/dev/null 2>&1
git -C "$M6REPO" config user.email t@t >/dev/null 2>&1; git -C "$M6REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M6REPO/a.txt"; git -C "$M6REPO" add a.txt >/dev/null 2>&1; git -C "$M6REPO" commit -qm base >/dev/null 2>&1
git -C "$M6REPO" branch develop >/dev/null 2>&1
git -C "$M6REPO" branch feat/q develop >/dev/null 2>&1
git -C "$M6REPO" worktree add -q "$M6ROOT/wt-q" feat/q >/dev/null 2>&1
git -C "$M6REPO" merge-base --is-ancestor feat/main-work develop 2>/dev/null && ok "b3q(teeth): feat/main-work (rama del worktree PRINCIPAL) ES ancestro de develop (zombie real por contenido)" || bad "b3q(teeth): test mal armado"
# el path REAL (resuelto por git, p. ej. con /private en macOS) puede diferir del literal de $M6REPO
# (mktemp bajo $TMPDIR sin resolver symlinks) — comparar contra el que GIT reporta, no el crudo.
M6REPO_REAL="$(git -C "$M6REPO" rev-parse --show-toplevel)"
m6out="$(cd "$M6ROOT/wt-q" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$m6out" | grep -qF "zombie: $M6REPO_REAL (" && bad "b3q: M-6 REGRESIÓN — el worktree PRINCIPAL se propuso como zombie corriendo desde uno enlazado; got: $m6out" || ok "b3q: M-6 — el worktree principal NO se propone como zombie (protegido pese a correr desde otro worktree)"
rm -rf "$M6ROOT"
