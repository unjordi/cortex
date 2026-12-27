# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3k) limpiar-worktrees: C-2 — protege el worktree de una mini-develop (Develop*) y de keep/* (antes: SIN protección alguna) =="
C2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2.XXXXXX")"; C2REPO="$C2ROOT/repo"; mkdir -p "$C2REPO"
git -C "$C2REPO" init -q >/dev/null 2>&1
git -C "$C2REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$C2REPO" config user.email t@t >/dev/null 2>&1; git -C "$C2REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$C2REPO/a.txt"; git -C "$C2REPO" add a.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm base >/dev/null 2>&1
# Las tres ramas traen un commit ya integrado y su árbol está limpio: sin la protección por nombre se borrarían. Son dos
# minis para que la base sea develop (con una sola, la mini sería la base y la protegería otra regla).
for _b in DevelopUnjordi DevelopAna keep/no-tocar; do
  git -C "$C2REPO" checkout -q -b "$_b" develop >/dev/null 2>&1
  printf 'x\n' > "$C2REPO/${_b##*/}.txt"; git -C "$C2REPO" add . >/dev/null 2>&1; git -C "$C2REPO" commit -qm "$_b" >/dev/null 2>&1
  git -C "$C2REPO" checkout -q develop >/dev/null 2>&1; git -C "$C2REPO" merge -q --ff-only "$_b" >/dev/null 2>&1
done
git -C "$C2REPO" worktree add -q "$C2ROOT/wt-mini" DevelopUnjordi >/dev/null 2>&1
git -C "$C2REPO" worktree add -q "$C2ROOT/wt-keep" keep/no-tocar >/dev/null 2>&1
c2out="$(cd "$C2REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$c2out" | grep -q 'PROTEGIDA.*wt-mini' && ok "b3k: C-2 — el worktree de la mini-develop (DevelopUnjordi) queda PROTEGIDO" || bad "b3k: NO protegió el worktree de la mini; got: $c2out"
printf '%s' "$c2out" | grep -q 'PROTEGIDA.*wt-keep' && ok "b3k: C-2 — el worktree de keep/no-tocar queda PROTEGIDO" || bad "b3k: NO protegió keep/*; got: $c2out"
( cd "$C2REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 )
[ -d "$C2ROOT/wt-mini" ] && ok "b3k: C-2 — el DIRECTORIO del worktree de la mini SOBREVIVE al barrido real" || bad "b3k: C-2 REGRESIÓN — el worktree de la mini fue BORRADO (PÉRDIDA DE DATOS)"
[ -d "$C2ROOT/wt-keep" ] && ok "b3k: C-2 — el worktree de keep/* SOBREVIVE" || bad "b3k: C-2 REGRESIÓN — se borró el worktree de keep/*"
rm -rf "$C2ROOT"
