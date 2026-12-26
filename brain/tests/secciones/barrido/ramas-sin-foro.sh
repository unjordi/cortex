# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3i) limpiar-ramas: sin gh/glab y sin 'Rama:', el squash multi-commit se resuelve por la señal (p) CONTENIDO (modo=barrido) → INTEGRADA offline; nunca 'trabajo sin integrar' a secas =="
DIROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-di.XXXXXX")"; DIREPO="$DIROOT/repo"; mkdir -p "$DIREPO"
git -C "$DIREPO" init -q >/dev/null 2>&1
git -C "$DIREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$DIREPO" config user.email t@t >/dev/null 2>&1; git -C "$DIREPO" config user.name tester >/dev/null 2>&1
git -C "$DIREPO" remote add origin https://gitlab.com/fake/repo.git >/dev/null 2>&1
printf 'base\n' > "$DIREPO/base.txt"; git -C "$DIREPO" add base.txt >/dev/null 2>&1; git -C "$DIREPO" commit -qm base >/dev/null 2>&1
git -C "$DIREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$DIREPO/f$n.txt"; git -C "$DIREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$DIREPO" commit -qm "c$n" >/dev/null 2>&1; done
DI_OID="$(git -C "$DIREPO" rev-parse feat/multi)"
git -C "$DIREPO" checkout -q develop >/dev/null 2>&1
git -C "$DIREPO" merge --squash feat/multi >/dev/null 2>&1; git -C "$DIREPO" commit -qm "squash sin convencion" >/dev/null 2>&1
DICACHE="$DIROOT/prcache"; printf 'feat/multi\t%s\n' "$DI_OID" > "$DICACHE"
diout="$(cd "$DIREPO" && PATH="$SBIN" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$diout" | grep -q 'borraría: feat/multi' && ok "b3i (2026-10-22): sin gh/glab pero con la señal (p) por CONTENIDO (modo=barrido) → feat/multi INTEGRADA y se poda (el contenido lo prueba offline; ya no queda INDETERMINADA)" || bad "b3i: (p) no reportó integrada sin gh/glab; got: $diout"
diout2="$(cd "$DIREPO" && PATH="$SBIN" CLAUDE_BZ_PRCACHE="$DICACHE" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$diout2" | grep -q 'borraría: feat/multi' && ok "b3i: con el PR-cache inyectado (equivalente a tener gh/glab) → integrada, se poda" || bad "b3i: con PR-cache inyectado no podó feat/multi; got: $diout2"
rm -rf "$DIROOT"
