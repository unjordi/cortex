# ─────────────────────────────────────────────────────────────────────────────
echo "== (b3c) limpiar-ramas: barre ramas LOCALES integradas (squash) y CONSERVA trabajo vivo + protegidas =="
# El squash rompe `git branch -d` (la rama no queda de ancestro) y `fetch --prune` no toca ramas locales
# → se acumulan. limpiar-ramas usa la MISMA lib zombie (ramas-zombie.sh) que limpiar-worktrees.
LRROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr.XXXXXX")"; LRREPO="$LRROOT/repo"; mkdir -p "$LRREPO"
git -C "$LRREPO" init -q >/dev/null 2>&1
git -C "$LRREPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$LRREPO" config user.email t@t >/dev/null 2>&1; git -C "$LRREPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$LRREPO/base.txt"; git -C "$LRREPO" add base.txt >/dev/null 2>&1; git -C "$LRREPO" commit -qm base >/dev/null 2>&1
# (1) rama integrada por squash local → zombie por cherry → debe borrarse
git -C "$LRREPO" checkout -q -b feat/hecha >/dev/null 2>&1
printf 'x\n' > "$LRREPO/f.txt"; git -C "$LRREPO" add f.txt >/dev/null 2>&1; git -C "$LRREPO" commit -qm hecha >/dev/null 2>&1
git -C "$LRREPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$LRREPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$LRREPO" commit -qm "squash feat/hecha" >/dev/null 2>&1
# (2) rama viva con commits únicos → conservar
git -C "$LRREPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
printf 'y\n' > "$LRREPO/g.txt"; git -C "$LRREPO" add g.txt >/dev/null 2>&1; git -C "$LRREPO" commit -qm viva >/dev/null 2>&1
# (3) rama keep/ integrada (contenido en base) PERO protegida → conservar pese a ser zombie
git -C "$LRREPO" checkout -q -b keep/respaldo miDevelop >/dev/null 2>&1
git -C "$LRREPO" checkout -q miDevelop >/dev/null 2>&1
# (4) rama integrada (ancestro de base) PERO checked-out en un worktree → protegida (git rehúsa branch -D)
git -C "$LRREPO" branch feat/en-wt miDevelop >/dev/null 2>&1
git -C "$LRREPO" worktree add -q "$LRROOT/wt-en" feat/en-wt >/dev/null 2>&1
lrout="$(cd "$LRREPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lrout" | grep -q 'borraría: feat/hecha'      && ok "b3c: rama squash-integrada → se barrería"                  || bad "b3c: no marcó feat/hecha para borrar; got: $lrout"
printf '%s' "$lrout" | grep -q 'CONSERVADA.*feat/viva'     && ok "b3c: rama con trabajo sin integrar → conservada"            || bad "b3c: no conservó feat/viva; got: $lrout"
# A-1: keep/respaldo y feat/en-wt NUNCA deben tratarse como candidatas a borrar/conservar — pero SÍ deben
# nombrarse en el resumen de omitidas (transparencia, "no silent caps").
printf '%s' "$lrout" | grep -qE '(borrar[ií]a|borrada|CONSERVADA[^$]*):? keep/respaldo' && bad "b3c: keep/respaldo tratada como candidata a borrar/conservar (protegida)" || ok "b3c: keep/* protegida (no se trata como candidata)"
printf '%s' "$lrout" | grep -q 'protegida(s) por convención:.*keep/respaldo' && ok "b3c: keep/* aparece NOMBRADA en el resumen de omitidas (A-1, no silent caps)" || bad "b3c: keep/respaldo no aparece en el resumen de omitidas; got: $lrout"
printf '%s' "$lrout" | grep -qE '(borrar[ií]a|borrada|CONSERVADA[^$]*):? feat/en-wt' && bad "b3c: feat/en-wt está checked-out en un worktree → NO debe tratarse como candidata (branch -D la rehúsa); got: $lrout" || ok "b3c: rama checked-out en un worktree → protegida (no se trata como candidata)"
printf '%s' "$lrout" | grep -q 'retenida(s) por worktree:.*feat/en-wt' && ok "b3c: feat/en-wt aparece NOMBRADA en el resumen de omitidas (A-1)" || bad "b3c: feat/en-wt no aparece en el resumen de omitidas; got: $lrout"
git -C "$LRREPO" merge-base --is-ancestor feat/en-wt miDevelop 2>/dev/null && ok "b3c(teeth): feat/en-wt ES ancestro de base (zombie real) → solo la protección de worktree la salva" || bad "b3c(teeth): feat/en-wt no era ancestro (test mal armado)"
# teeth: sin la protección, keep/respaldo sería zombie (ancestro de base) — confirma que la protección es la que lo salva
git -C "$LRREPO" merge-base --is-ancestor keep/respaldo miDevelop 2>/dev/null && ok "b3c(teeth): keep/respaldo ES ancestro de base (zombie real) → solo la protección lo conserva" || bad "b3c(teeth): keep/respaldo no era ancestro (test mal armado)"
# parado en otra rama, a la base solo la protege ser la base (no está abierta en ningún worktree)
git -C "$LRREPO" checkout -q feat/viva >/dev/null 2>&1
( cd "$LRREPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
git -C "$LRREPO" rev-parse -q --verify refs/heads/miDevelop >/dev/null && ! git -C "$LRREPO" rev-parse -q --verify refs/heads/feat/hecha >/dev/null \
  && ok "b3c: parado en otra rama, el barrido borra la integrada y nunca la base" || bad "b3c: parado en otra rama, el barrido borró la base o dejó la integrada"
rm -rf "$LRROOT"
