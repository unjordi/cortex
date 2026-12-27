# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c2) limpiar-ramas: 1a — al barrer un zombie LOCAL, borra su rama REMOTA huérfana (y NUNCA la de trabajo vivo) =="
# GAP 1a: un MR squash-mergeado SIN --delete-branch deja la remota colgando; las señales (a)/(c)/(d) de
# bz_es_zombie declaran zombie CON la remota aún presente → limpiar-ramas ahora la borra también. FAIL-OPEN.
LR2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr2.XXXXXX")"; LR2BARE="$LR2ROOT/remote.git"; LR2REPO="$LR2ROOT/repo"
git init -q --bare "$LR2BARE" >/dev/null 2>&1
git init -q "$LR2REPO" >/dev/null 2>&1
git -C "$LR2REPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$LR2REPO" config user.email t@t >/dev/null 2>&1; git -C "$LR2REPO" config user.name tester >/dev/null 2>&1
git -C "$LR2REPO" remote add origin "$LR2BARE" >/dev/null 2>&1
printf 'base\n' > "$LR2REPO/base.txt"; git -C "$LR2REPO" add base.txt >/dev/null 2>&1; git -C "$LR2REPO" commit -qm base >/dev/null 2>&1
git -C "$LR2REPO" push -q -u origin miDevelop >/dev/null 2>&1
# feat/hecha: pusheada (remota EXISTE, upstream set) + squash-integrada a miDevelop → zombie por (c), remota SIGUE colgando
git -C "$LR2REPO" checkout -q -b feat/hecha miDevelop >/dev/null 2>&1
printf 'x\n' > "$LR2REPO/f.txt"; git -C "$LR2REPO" add f.txt >/dev/null 2>&1; git -C "$LR2REPO" commit -qm hecha >/dev/null 2>&1
git -C "$LR2REPO" push -q -u origin feat/hecha >/dev/null 2>&1
git -C "$LR2REPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$LR2REPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$LR2REPO" commit -qm "squash feat/hecha" >/dev/null 2>&1
# feat/viva: pusheada + commits propios NO integrados → CONSERVAR (su remota NO se debe tocar)
git -C "$LR2REPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
printf 'y\n' > "$LR2REPO/g.txt"; git -C "$LR2REPO" add g.txt >/dev/null 2>&1; git -C "$LR2REPO" commit -qm viva >/dev/null 2>&1
git -C "$LR2REPO" push -q -u origin feat/viva >/dev/null 2>&1
git -C "$LR2REPO" checkout -q miDevelop >/dev/null 2>&1
# teeth: ambas remotas existen ANTES del barrido
git -C "$LR2REPO" ls-remote --exit-code --heads origin feat/hecha >/dev/null 2>&1 && ok "b3c2(teeth): la remota de feat/hecha existe antes del barrido" || bad "b3c2(teeth): la remota de feat/hecha no existía (test mal armado)"
lr2out="$(cd "$LR2REPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
! git -C "$LR2REPO" ls-remote --exit-code --heads origin feat/hecha >/dev/null 2>&1 && ok "b3c2: 1a — la remota de feat/hecha YA no existe (se borró de verdad)" || bad "b3c2: la remota de feat/hecha seguía existiendo tras el barrido"
git -C "$LR2REPO" ls-remote --exit-code --heads origin feat/viva >/dev/null 2>&1 && ok "b3c2: 1a — la remota de feat/viva (trabajo vivo) NO se tocó" || bad "b3c2: BORRÓ la remota de una rama con trabajo vivo (PÉRDIDA DE DATOS)"
# la local viva también se conserva
git -C "$LR2REPO" rev-parse --verify -q refs/heads/feat/viva >/dev/null 2>&1 && ok "b3c2: la local feat/viva se conserva" || bad "b3c2: borró la local viva"
rm -rf "$LR2ROOT"
