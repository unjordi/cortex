echo ""
echo "== (b1d-m2) M2 (auditoría 2026-09-15, CRÍTICO §3.1/§2.4): proteger-arbol deja de ser ciego cross-repo =="
# proteger-arbol resuelve el target por acg_target_dir (misma lib que git-branch-guard): un `git -C <otro-repo>`
# o un cwd distinto (patrón normal de un worktree aislado) no debe evaluar el árbol equivocado.
# Dos repos con su origin/main: A trae un commit sin pushear, B está al día.
M2A="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2a.XXXXXX")"; M2B="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2b.XXXXXX")"
for _r in "$M2A" "$M2B"; do
  git -C "$_r" init -q >/dev/null 2>&1; git -C "$_r" config user.email t@t >/dev/null 2>&1; git -C "$_r" config user.name t >/dev/null 2>&1
  git -C "$_r" commit -q --allow-empty -m base >/dev/null 2>&1; git -C "$_r" update-ref refs/remotes/origin/main HEAD >/dev/null 2>&1
done
git -C "$M2A" commit -q --allow-empty -m sinpush >/dev/null 2>&1
m2() { jq -nc --arg c "git -C $2 reset --hard HEAD~1" --arg d "$1" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' | CLAUDE_PROJECT_DIR="$1" bash "$HOOKS/proteger-arbol.sh"; }   # sesión · repo del -C
o="$(m2 "$M2A" "$M2B")"
[ -z "$o" ] && ok "M2: proteger-arbol — desde un repo con trabajo sin pushear, 'git -C <otro al día> reset --hard' → silencio" \
  || bad "M2: proteger-arbol evaluó el repo de la sesión en vez del -C; got: $o"
o="$(m2 "$M2B" "$M2A")"
printf '%s' "$o" | grep -q 'ORFANAR' && ok "M2: proteger-arbol — desde un repo al día, 'git -C <otro con trabajo sin pushear> reset --hard' → AVISA" \
  || bad "M2: proteger-arbol calló ante el riesgo en el repo del -C; got: $o"
rm -rf "$M2A" "$M2B"
