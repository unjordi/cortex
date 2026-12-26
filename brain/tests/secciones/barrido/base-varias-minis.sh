# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3o) bz_resolver_base: M-2 — con VARIAS Develop* locales y HEAD en ninguna, NO se adivina (cae a develop + avisa) =="
M2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2.XXXXXX")"; M2REPO="$M2ROOT/repo"; mkdir -p "$M2REPO"
git -C "$M2REPO" init -q >/dev/null 2>&1
git -C "$M2REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$M2REPO" config user.email t@t >/dev/null 2>&1; git -C "$M2REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M2REPO/a.txt"; git -C "$M2REPO" add a.txt >/dev/null 2>&1; git -C "$M2REPO" commit -qm base >/dev/null 2>&1
git -C "$M2REPO" branch DevelopAna >/dev/null 2>&1
git -C "$M2REPO" branch DevelopUnjordi >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
m2base="$(bz_resolver_base "$M2REPO")"; m2aviso="$(bz_aviso_base "$M2REPO")"
[ "$m2base" = "develop" ] && ok "b3o: M-2 — con 2 mini-develop y HEAD en ninguna → cae a develop (no adivina)" || bad "b3o: M-2 — no cayó a develop; got: $m2base"
printf '%s' "$m2aviso" | grep -q 'no se adivina' && ok "b3o: M-2 — deja el aviso de ambigüedad (bz_aviso_base)" || bad "b3o: M-2 — no avisó la ambigüedad; got: $m2aviso"
m2out="$(cd "$M2REPO" && bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$m2out" | grep -q 'aviso:.*no se adivina' && ok "b3o: M-2 — limpiar.sh ramas también imprime el aviso" || bad "b3o: M-2 — limpiar.sh ramas no propagó el aviso; got: $m2out"
rm -rf "$M2ROOT"
