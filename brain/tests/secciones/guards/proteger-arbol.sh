# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3) proteger-arbol: avisa si un git destructivo orfanaría commits sin pushear =="
PABARE="$(mktemp -d "${TMPDIR:-/tmp}/brain-pa.XXXXXX")/remote.git"
PAREPO="$(mktemp -d "${TMPDIR:-/tmp}/brain-pa.XXXXXX")/wt"
git init --bare -q "$PABARE" >/dev/null 2>&1
git clone -q "$PABARE" "$PAREPO" >/dev/null 2>&1
git -C "$PAREPO" config user.email t@t >/dev/null 2>&1
git -C "$PAREPO" config user.name  tester >/dev/null 2>&1
printf 'base\n' > "$PAREPO/a.txt"; git -C "$PAREPO" add a.txt >/dev/null 2>&1
git -C "$PAREPO" commit -q -m base >/dev/null 2>&1
git -C "$PAREPO" push -q origin HEAD >/dev/null 2>&1
git -C "$PAREPO" branch --set-upstream-to=origin/"$(git -C "$PAREPO" rev-parse --abbrev-ref HEAD)" >/dev/null 2>&1
pa() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" \
       | CLAUDE_PROJECT_DIR="$PAREPO" bash "$HOOKS/proteger-arbol.sh"; }
# sin commits en riesgo (todo pusheado) → reset --hard silencioso
o="$(pa 'git reset --hard HEAD')"
[ -z "$o" ] && ok "proteger-arbol: reset sin commits en riesgo → silencio" || bad "proteger-arbol avisó sin riesgo; got: $o"
# ahora 1 commit local SIN pushear → en riesgo
printf 'local\n' >> "$PAREPO/a.txt"; git -C "$PAREPO" add a.txt >/dev/null 2>&1
git -C "$PAREPO" commit -q -m local >/dev/null 2>&1
o="$(pa 'git reset --hard HEAD~1')"
printf '%s' "$o" | grep -q 'ORFANAR' && ok "proteger-arbol: reset --hard con commit sin pushear → AVISA" || bad "proteger-arbol NO avisó con commit en riesgo; got: $o"
# comando no-destructivo → silencio aunque haya riesgo
o="$(pa 'git status')"
[ -z "$o" ] && ok "proteger-arbol: comando no-destructivo → silencio" || bad "proteger-arbol reaccionó a no-destructivo; got: $o"
# 'git reset' entrecomillado (dato de un grep) → silencio
o="$(pa "grep -r 'git reset --hard' .")"
[ -z "$o" ] && ok "proteger-arbol: 'git reset' entrecomillado (dato) → silencio" || bad "proteger-arbol matcheó texto entrecomillado; got: $o"

# Worktree AISLADO: ahí no se pueden orfanar commits del árbol compartido, y un agente que arranca con
# `reset --hard <su rama objetivo>` no debe ver la alarma. Escenario: aislado con 1 commit adelante de su upstream.
DEFB="$(git -C "$PAREPO" rev-parse --abbrev-ref HEAD)"
PAWT="$(mktemp -d "${TMPDIR:-/tmp}/brain-pawt.XXXXXX")/iso"
git -C "$PAREPO" worktree add -q -b wtiso "$PAWT" "origin/$DEFB" >/dev/null 2>&1
git -C "$PAWT" branch --set-upstream-to=origin/"$DEFB" wtiso >/dev/null 2>&1
printf 'iso\n' >> "$PAWT/a.txt"; git -C "$PAWT" add a.txt >/dev/null 2>&1
git -C "$PAWT" commit -q -m iso >/dev/null 2>&1   # 1 commit adelante del upstream → n=1
paw() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" \
        | CLAUDE_PROJECT_DIR="$PAWT" bash "$HOOKS/proteger-arbol.sh"; }
o="$(paw 'git reset --hard wtiso')"
[ -z "$o" ] && ok "proteger-arbol H14: aislado + reset a su PROPIA rama → SUPRIME (silencio)" || bad "H14: no suprimió el reset a la propia rama; got: $o"
o="$(paw 'git reset --hard develop')"
[ -z "$o" ] && ok "proteger-arbol H14: aislado + reset a una BASE (develop) → SUPRIME (workaround H15)" || bad "H14: no suprimió el reset a base; got: $o"
o="$(paw 'git reset --hard HEAD~1')"
{ printf '%s' "$o" | grep -q 'Nota (proteger-arbol)' && ! printf '%s' "$o" | grep -q 'ORFANAR'; } \
  && ok "proteger-arbol H14: aislado + OTRO objetivo → nota SUAVE (no alarma de árbol compartido)" \
  || bad "H14: aislado hacia otro objetivo no dio nota suave; got: $o"
git -C "$PAREPO" worktree remove --force "$PAWT" >/dev/null 2>&1; rm -rf "$PAWT"

# --- Borrar ramas: solo avisa si la rama NOMBRADA tiene trabajo propio sin integrar. La rama actual trae 1 commit sin
# pushear, que no debe contar. CLAUDE_INTEGRACION_BASE declara la base porque el fixture no tiene develop. ---
DEFB2="$(git -C "$PAREPO" rev-parse --abbrev-ref HEAD)"
paz() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" \
        | CLAUDE_PROJECT_DIR="$PAREPO" CLAUDE_INTEGRACION_BASE="$DEFB2" bash "$HOOKS/proteger-arbol.sh"; }
# (1) rama ANCESTRO de la base (apunta a un commit ya en la base) → zombie → SILENCIO
git -C "$PAREPO" branch pa/ancestro HEAD~1 >/dev/null 2>&1
o="$(paz 'git branch -D pa/ancestro')"
[ -z "$o" ] && ok "proteger-arbol: branch -D de rama ANCESTRO de la base → silencio (mata FP dominante)" || bad "proteger-arbol avisó al borrar rama ancestro; got: $o"
# (2) rama SQUASH/cherry: su parche ya está en la base por equivalencia → zombie → SILENCIO
git -C "$PAREPO" checkout -q -b pa/squash >/dev/null 2>&1
printf 'sq\n' >> "$PAREPO/a.txt"; git -C "$PAREPO" add a.txt >/dev/null 2>&1; git -C "$PAREPO" commit -q -m sq >/dev/null 2>&1
git -C "$PAREPO" checkout -q "$DEFB2" >/dev/null 2>&1
git -C "$PAREPO" cherry-pick pa/squash >/dev/null 2>&1
o="$(paz 'git branch -D pa/squash')"
[ -z "$o" ] && ok "proteger-arbol: branch -D de rama SQUASH/cherry (parche ya en base) → silencio" || bad "proteger-arbol avisó al borrar rama squash-equivalente; got: $o"
# (3) rama con trabajo PROPIO no integrado → NO zombie → AVISA (acotado a esa rama)
git -C "$PAREPO" checkout -q -b pa/viva >/dev/null 2>&1
printf 'viva\n' >> "$PAREPO/a.txt"; git -C "$PAREPO" add a.txt >/dev/null 2>&1; git -C "$PAREPO" commit -q -m viva >/dev/null 2>&1
git -C "$PAREPO" checkout -q "$DEFB2" >/dev/null 2>&1
o="$(paz 'git branch -D pa/viva')"
printf '%s' "$o" | grep -q 'NO integrados' && ok "proteger-arbol: branch -D de rama con trabajo PROPIO no integrado → AVISA (acotado)" || bad "proteger-arbol NO avisó al borrar rama con trabajo vivo; got: $o"
# --- El borrado se reconoce por cada forma que el código distingue: grupo corto con la d al inicio o al final, y
# --delete. ---
for _f13 in '-df' '-fd' '--delete'; do
  o="$(paz "git branch $_f13 pa/viva")"
  printf '%s' "$o" | grep -q 'NO integrados' \
    && ok "proteger-arbol #13: 'git branch $_f13 <rama viva>' → AVISA " \
    || bad "proteger-arbol #13: 'git branch $_f13' no detectó el borrado de una rama con trabajo vivo; got: $o"
done
o="$(paz 'git branch -df pa/ancestro')"
[ -z "$o" ] && ok "proteger-arbol #13: force-delete '-df' de rama ZOMBIE → silencio (el análisis de riesgo corre en las formas nuevas)" || bad "proteger-arbol #13: '-df' de una zombie avisó en falso; got: $o"
# `--edit-description` trae una "-d" adentro pero no borra nada.
o="$(paz 'git branch --edit-description pa/viva')"
[ -z "$o" ] && ok "proteger-arbol #13: 'git branch --edit-description' (no-borrado, '-d' incrustado) → silencio (pre-filtro anclado, no cae al path de orfandad)" || bad "proteger-arbol #13: '--edit-description' cayó al path de orfandad (FP del pre-filtro); got: $o"
# --- El nombre de la rama puede ir entrecomillado, o ser un glob entrecomillado. ---
o="$(paz "git branch -D 'pa/viva'")"
printf '%s' "$o" | grep -q 'NO integrados' && ok "proteger-arbol #4-BAJO: borrado de rama ENTRECOMILLADA ('pa/viva', con trabajo) → AVISA" || bad "proteger-arbol #4-BAJO: un nombre de rama entrecomillado silenció el aviso; got: $o"
o="$(paz "git branch -D 'pa/vi*'")"
printf '%s' "$o" | grep -q 'NO integrados' && ok "proteger-arbol #4-BAJO: GLOB entrecomillado ('pa/vi*' expande a pa/viva) → AVISA" || bad "proteger-arbol #4-BAJO: un glob entrecomillado silenció el aviso; got: $o"
# regresión: una rama ZOMBIE entrecomillada SIGUE en silencio (el riesgo se evalúa sobre el nombre extraído).
o="$(paz "git branch -D 'pa/squash'")"
[ -z "$o" ] && ok "proteger-arbol #4-BAJO: rama ZOMBIE entrecomillada ('pa/squash') → silencio (riesgo evaluado sobre el nombre real)" || bad "proteger-arbol #4-BAJO: una zombie entrecomillada avisó en falso; got: $o"
# --- Otro flag antes del de borrado, `git -C .` (el dir del comando, no el del hook) y un comando envoltorio. ---
for _m5 in '--force --delete'; do
  o="$(paz "git branch $_m5 pa/viva")"
  printf '%s' "$o" | grep -q 'NO integrados' \
    && ok "proteger-arbol M5: 'git branch $_m5 <viva>' (force ANTES del borrado) → AVISA " \
    || bad "proteger-arbol M5: flag-order '$_m5' no detectó el borrado; got: $o"
done
# `git -C .` (dir actual) debe resolverse al cwd del comando (payload/PROJECT_DIR), no al del hook → detecta pa/viva.
o="$(paz 'git -C . branch -D pa/viva')"
printf '%s' "$o" | grep -q 'NO integrados' \
  && ok "proteger-arbol M5: 'git -C . branch -D <viva>' → AVISA (el dir del comando)" \
  || bad "proteger-arbol M5: 'git -C . branch -D' no detectó el borrado; got: $o"
for _m5w in 'timeout 5 git branch -D pa/viva'; do
  o="$(paz "$_m5w")"
  printf '%s' "$o" | grep -q 'NO integrados' \
    && ok "proteger-arbol M5: '$_m5w' → AVISA (wrapper/abs-path)" \
    || bad "proteger-arbol M5: '$_m5w' no detectó el borrado; got: $o"
done
# NO-borrado con flag previo → sigue silencio (el grupo de flags previos no afloja: EXIGE un flag de borrado):
o="$(paz 'git branch --force --set-upstream-to=develop pa/viva')"
[ -z "$o" ] && ok "proteger-arbol M5: 'git branch --force --set-upstream-to=…' (flags previos pero SIN borrado) → silencio (no-FP)" || bad "proteger-arbol M5: FP — un git branch sin flag de borrado avisó; got: $o"

# --- El cuerpo de un heredoc que alimenta a un escritor es texto, no un comando. ---
# (a) heredoc plano con 'git reset --hard' como prosa → SILENCIO
o="$(pa 'cat >> aprendizajes.md <<EOF\nleccion: git reset --hard mini borra el arbol compartido\nEOF')"
[ -z "$o" ] && ok "proteger-arbol: 'git reset --hard' como prosa en un heredoc → silencio (FP heredoc)" || bad "proteger-arbol matcheó texto de un heredoc; got: $o"
# (a2) delimitador ENTRECOMILLADO `<<'EOF'` (y otro token git) → SILENCIO
o="$(pa 'cat >> nota.md <<'"'"'EOF'"'"'\ngit rebase -i main\nEOF')"
[ -z "$o" ] && ok "proteger-arbol: heredoc con delimitador entrecomillado → silencio" || bad "proteger-arbol matcheó heredoc <<'EOF'; got: $o"
# (b) TEETH: un git destructivo REAL va FUERA del heredoc (tras el cierre) → el filtro NO lo ciega → AVISA
o="$(pa 'cat >> nota.md <<EOF\ntexto inocuo\nEOF\ngit reset --hard HEAD~1')"
printf '%s' "$o" | grep -q 'ORFANAR' && ok "proteger-arbol: reset REAL tras cerrar el heredoc → AVISA (dientes intactos)" || bad "el filtro de heredoc cegó un reset real; got: $o"

# Un mensaje que CITA un `bash -c "…"` no corre nada; el `bash -c` de verdad sí. HEAD trae commits sin pushear.
paj() { jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' | CLAUDE_PROJECT_DIR="$PAREPO" bash "$HOOKS/proteger-arbol.sh"; }
while IFS= read -r _c; do
  o="$(paj "$_c")"
  [ -z "$o" ] && ok "proteger-arbol: texto citado → silencio: $_c" || bad "proteger-arbol: avisó por un texto citado: $_c"
done <<'CASOS'
git commit -m "nunca bash -c \"git reset --hard HEAD~1\""
git commit -m "nunca eval \"git reset --hard HEAD~1\""
CASOS
while IFS= read -r _c; do
  o="$(paj "$_c")"
  printf '%s' "$o" | grep -q 'ORFANAR' && ok "proteger-arbol: corre de verdad → AVISA: $_c" || bad "proteger-arbol: calló ante un reset que sí corre: $_c"
done <<'CASOS'
bash -c "git reset --hard HEAD~1"
git commit -m "nota \"citada\"" && bash -lc 'git reset --hard HEAD~1'
bash -c "echo \"hola\" && git reset --hard HEAD~1"
CASOS

# --- Poner al día la develop local con su origin: avisa si hay trabajo propio adelante. ---
git -C "$PAREPO" checkout -q -b develop >/dev/null 2>&1; git -C "$PAREPO" push -q -u origin develop >/dev/null 2>&1
git -C "$PAREPO" checkout -q -b feat/atras HEAD~1 >/dev/null 2>&1; git -C "$PAREPO" branch -q --set-upstream-to=origin/develop >/dev/null 2>&1
printf 'f\n' > "$PAREPO/f.txt"; git -C "$PAREPO" add f.txt; git -C "$PAREPO" commit -q -m feat >/dev/null 2>&1
o3="$(pa 'git reset --hard origin/develop')"          # en una ramita con trabajo propio
git -C "$PAREPO" checkout -q develop >/dev/null 2>&1; printf 'n\n' > "$PAREPO/n.txt"; git -C "$PAREPO" add n.txt; git -C "$PAREPO" commit -q -m nuevo >/dev/null 2>&1
o1="$(pa 'git reset --hard origin/develop')"          # develop con 1 commit propio adelante
{ printf '%s' "$o1" | grep -q 'ORFANAR' && printf '%s' "$o3" | grep -q 'ORFANAR'; } \
  && ok "proteger-arbol: reset --hard origin/develop con trabajo propio (en develop y en una ramita) → AVISA" \
  || bad "proteger-arbol: reset --hard origin/develop calló con trabajo propio; got: $o1 / $o3"
rm -rf "$PABARE" "$PAREPO"
