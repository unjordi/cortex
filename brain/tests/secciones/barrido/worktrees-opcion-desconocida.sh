# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3m) limpiar-worktrees: A-2 — una opción DESCONOCIDA (typo) aborta con rc=2, nunca corre en modo destructivo =="
A2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a2.XXXXXX")"; A2REPO="$A2ROOT/repo"; mkdir -p "$A2REPO"
git -C "$A2REPO" init -q >/dev/null 2>&1
git -C "$A2REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A2REPO" config user.email t@t >/dev/null 2>&1; git -C "$A2REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A2REPO/a.txt"; git -C "$A2REPO" add a.txt >/dev/null 2>&1; git -C "$A2REPO" commit -qm base >/dev/null 2>&1
git -C "$A2REPO" checkout -q -b feat/x develop >/dev/null 2>&1
printf 'x\n' > "$A2REPO/x.txt"; git -C "$A2REPO" add x.txt >/dev/null 2>&1; git -C "$A2REPO" commit -qm x >/dev/null 2>&1
git -C "$A2REPO" checkout -q develop >/dev/null 2>&1; git -C "$A2REPO" merge -q --ff-only feat/x >/dev/null 2>&1
git -C "$A2REPO" worktree add -q "$A2ROOT/wt-x" feat/x >/dev/null 2>&1
( cd "$A2REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1 ) | grep -q 'zombie:.*wt-x' \
  && ok "b3m(teeth): sin el typo, wt-x es un worktree que el barrido borraría" || bad "b3m(teeth): test mal armado, wt-x no es barrible"
( cd "$A2REPO" && bash "$HOOKS/limpiar.sh" worktrees --dryrun >/dev/null 2>&1 )
a2rc=$?
[ "$a2rc" = 2 ] && ok "b3m: A-2 — '--dryrun' (typo) aborta con rc=2" || bad "b3m: A-2 — rc inesperado ($a2rc), no abortó"
[ -d "$A2ROOT/wt-x" ] && ok "b3m: A-2 — el worktree SIGUE existiendo (el typo NO ejecutó en modo destructivo)" || bad "b3m: A-2 REGRESIÓN — el typo borró el worktree (PÉRDIDA DE DATOS)"
rm -rf "$A2ROOT"
