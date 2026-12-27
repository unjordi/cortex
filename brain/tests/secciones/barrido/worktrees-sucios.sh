# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3l) limpiar-worktrees: C-3 — un worktree ZOMBIE (rama integrada) con cambios SIN COMMITEAR/untracked NO se destruye =="
C3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c3.XXXXXX")"; C3REPO="$C3ROOT/repo"; mkdir -p "$C3REPO"
git -C "$C3REPO" init -q >/dev/null 2>&1
git -C "$C3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$C3REPO" config user.email t@t >/dev/null 2>&1; git -C "$C3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$C3REPO/a.txt"; git -C "$C3REPO" add a.txt >/dev/null 2>&1; git -C "$C3REPO" commit -qm base >/dev/null 2>&1
git -C "$C3REPO" branch feat/uno develop >/dev/null 2>&1
git -C "$C3REPO" worktree add -q "$C3ROOT/wt-uno" feat/uno >/dev/null 2>&1
printf 'M\n' >> "$C3ROOT/wt-uno/a.txt"
printf 'secreto\n' > "$C3ROOT/wt-uno/.env"
printf 'analisis a medias\n' > "$C3ROOT/wt-uno/borrador.md"
git -C "$C3REPO" merge-base --is-ancestor feat/uno develop 2>/dev/null && ok "b3l(teeth): feat/uno ES zombie por contenido (ancestro de develop)" || bad "b3l(teeth): test mal armado"
[ -n "$(git -C "$C3ROOT/wt-uno" status --porcelain 2>/dev/null)" ] && ok "b3l(teeth): el worktree tiene cambios sin commitear/untracked" || bad "b3l(teeth): test mal armado, árbol limpio"
c3out="$(cd "$C3REPO" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
printf '%s' "$c3out" | grep -q 'SUCIO' && ok "b3l: C-3 — reportó SUCIO en vez de forzar el borrado" || bad "b3l: no reportó SUCIO; got: $c3out"
[ -d "$C3ROOT/wt-uno" ] && ok "b3l: C-3 — el directorio del worktree SOBREVIVE (no se forzó --force)" || bad "b3l: C-3 REGRESIÓN — el worktree fue destruido pese a estar sucio (PÉRDIDA DE DATOS)"
[ -f "$C3ROOT/wt-uno/.env" ] && ok "b3l: C-3 — el .env untracked SOBREVIVE" || bad "b3l: C-3 REGRESIÓN — se perdió el .env untracked"
[ -f "$C3ROOT/wt-uno/borrador.md" ] && ok "b3l: C-3 — el borrador untracked SOBREVIVE" || bad "b3l: C-3 REGRESIÓN — se perdió el borrador"
c3out="$(cd "$C3REPO" && bash "$HOOKS/limpiar.sh" worktrees --purgar-sucios 2>&1)"
{ [ ! -d "$C3ROOT/wt-uno" ] && printf '%s' "$c3out" | grep -q 'pese a 3 archivo'; } \
  && ok "b3l: con --purgar-sucios sí se borra, y dice cuántos archivos se llevó" || bad "b3l: --purgar-sucios no borró el worktree sucio o no lo dijo; got: $c3out"
rm -rf "$C3ROOT"
