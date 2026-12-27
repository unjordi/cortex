echo ""
echo "== (b3n2) limpiar-worktrees: A-4 — sin poder consultar el foro (INDETERMINADO) se conserva y no escribe pendiente en la bitácora (no es una afirmación real) =="
A4BROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a4b.XXXXXX")"; A4BREPO="$A4BROOT/repo"; mkdir -p "$A4BREPO/.claude/memory"
git -C "$A4BREPO" init -q >/dev/null 2>&1
git -C "$A4BREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A4BREPO" config user.email t@t >/dev/null 2>&1; git -C "$A4BREPO" config user.name tester >/dev/null 2>&1
git -C "$A4BREPO" remote add origin https://gitlab.com/fake/otra.git >/dev/null 2>&1
printf 'base\n' > "$A4BREPO/a.txt"; git -C "$A4BREPO" add a.txt >/dev/null 2>&1; git -C "$A4BREPO" commit -qm base >/dev/null 2>&1
git -C "$A4BREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$A4BREPO/f$n.txt"; git -C "$A4BREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$A4BREPO" commit -qm "c$n" >/dev/null 2>&1; done
git -C "$A4BREPO" checkout -q develop >/dev/null 2>&1
git -C "$A4BREPO" worktree add -q "$A4BROOT/wt-multi" feat/multi >/dev/null 2>&1
: > "$A4BREPO/.claude/memory/bitacora.md"
a4bout="$(cd "$A4BREPO" && PATH="$SBIN" bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
{ printf '%s' "$a4bout" | grep -q 'INDETERMINADO.*wt-multi' && [ -d "$A4BROOT/wt-multi" ]; } \
  && ok "b3n2: sin gh/glab, el worktree sale INDETERMINADO y se conserva" || bad "b3n2: sin gh/glab, no salió INDETERMINADO o se borró; got: $a4bout"
grep -q 'worktrees pendientes' "$A4BREPO/.claude/memory/bitacora.md" 2>/dev/null && bad "b3n2: A-4 — escribió un pendiente FALSO para un veredicto INDETERMINADO" || ok "b3n2: A-4 — NO escribió pendiente para un veredicto indeterminado (no miente en la bitácora)"
rm -rf "$A4BROOT"
