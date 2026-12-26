# ── (b5g2) recordar-cosechar + sincronizar-tasklist: sync bidireccional TaskList ⇄ estado-proyecto.md ──
# Prueba el EFECTO REAL (no el andamio): el bloque durable refleja los pendientes del TaskList, sobrevive
# la ROTACIÓN de session_id (bug "+0 · sin pendientes") y se ACTUALIZA al cambiar las tareas (bug del awk
# de macOS que RECHAZA newline en `-v` → el bloque nunca se re-escribía). Varios de estos asertos FALLAN
# contra el código viejo (verificado a mano: OLD escribe "sin pendientes" en el mismatch, y NO actualiza
# un bloque existente en macOS).
echo ""
echo "== (b5g2) recordar-cosechar: sync bidireccional TaskList ⇄ estado-proyecto.md (efecto real) =="
_em_hcksum() { cksum "$1" 2>/dev/null | awk '{print $1"-"$2}'; }
_em_mkrepo() {  # $1=dest → inicializa repo git con estado-proyecto.md commiteado (fecha vieja)
  mkdir -p "$1/.claude/memory"
  git -C "$1" init -q >/dev/null 2>&1
  git -C "$1" config user.email t@t >/dev/null 2>&1; git -C "$1" config user.name tester >/dev/null 2>&1
  printf '# Estado\n\nprosa curada.\n' > "$1/.claude/memory/estado-proyecto.md"
  git -C "$1" add -A >/dev/null 2>&1
  GIT_AUTHOR_DATE="2020-01-01T00:00:00" GIT_COMMITTER_DATE="2020-01-01T00:00:00" git -C "$1" commit -qm base >/dev/null 2>&1
}
EMFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-em.XXXXXX")"

# ── Caso 1: sid del payload CASA con su carpeta (camino feliz) ──
EMHOME="$EMFIX/c1home"; EMREPO="$EMFIX/c1repo"; EMSID="SESION1"
mkdir -p "$EMHOME/.claude/tasks/$EMSID"; _em_mkrepo "$EMREPO"
EMFILE="$EMREPO/.claude/memory/estado-proyecto.md"
em() { printf '{"session_id":"%s"}' "$1" | HOME="$EMHOME" CLAUDE_PROJECT_DIR="$EMREPO" bash "$HOOKS/recordar-cosechar.sh" 2>/dev/null; }
printf '{"id":"5","subject":"En curso","status":"in_progress"}' > "$EMHOME/.claude/tasks/$EMSID/5.json"
printf '{"id":"12","subject":"Pendiente A","status":"pending"}' > "$EMHOME/.claude/tasks/$EMSID/12.json"
printf '{"id":"3","subject":"Hecha","status":"completed"}' > "$EMHOME/.claude/tasks/$EMSID/3.json"
# 1a: SIN estado-proyecto.md el espejo NO lo crea
EMFILE2="$EMFIX/nofile/repo/.claude/memory/estado-proyecto.md"; mkdir -p "$EMFIX/nofile/repo/.claude/memory"
git -C "$EMFIX/nofile/repo" init -q >/dev/null 2>&1
rm -f "$EMFILE2"; printf '{"session_id":"%s"}' "$EMSID" | HOME="$EMHOME" CLAUDE_PROJECT_DIR="$EMFIX/nofile/repo" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
[ ! -f "$EMFILE2" ] && ok "espejo: no crea estado-proyecto.md si no existe" || bad "espejo: creó el backlog (no debía)"
# 1b: escribe el bloque con pendientes+en-curso, excluye completadas, preserva prosa
em "$EMSID" >/dev/null
{ grep -q 'espejo-tasklist:start' "$EMFILE" && grep -q '#5' "$EMFILE" && grep -q '#12' "$EMFILE"; } \
  && ok "espejo: escribió el bloque con pendientes+en-curso" || bad "espejo: no escribió el bloque esperado"
grep -q '#3 ' "$EMFILE" && bad "espejo: incluyó una tarea completada (no debía)" || ok "espejo: excluyó las completadas"
grep -q 'prosa curada' "$EMFILE" && ok "espejo: preservó la prosa curada humana" || bad "espejo: pisó la prosa"
# 1c: idempotente (2ª corrida = mismo archivo)
emh1=$(_em_hcksum "$EMFILE"); em "$EMSID" >/dev/null; emh2=$(_em_hcksum "$EMFILE")
[ "$emh1" = "$emh2" ] && ok "espejo: idempotente (2ª corrida = mismo archivo)" || bad "espejo: no idempotente"
# ── Caso 2 (BUG "+0"): session_id ROTADO — el sid del payload apunta a una carpeta VACÍA, las tareas
#    vivas están en OTRA carpeta reciente. El espejo debe reflejar las REALES, no "sin pendientes". ──
EMHOME2="$EMFIX/c2home"; EMREPO2="$EMFIX/c2repo"
mkdir -p "$EMHOME2/.claude/tasks/GHOST" "$EMHOME2/.claude/tasks/VIVA"; _em_mkrepo "$EMREPO2"
EMFILE_C2="$EMREPO2/.claude/memory/estado-proyecto.md"
printf '{"id":"7","subject":"Tarea viva","status":"pending"}' > "$EMHOME2/.claude/tasks/VIVA/7.json"
touch "$EMHOME2/.claude/tasks/VIVA"   # VIVA = la más reciente no-vacía
printf '{"session_id":"GHOST"}' | HOME="$EMHOME2" CLAUDE_PROJECT_DIR="$EMREPO2" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
grep -q '#7' "$EMFILE_C2" && ok "espejo: rotación de session_id → cae a la carpeta viva y espeja la tarea REAL (#7)" \
  || bad "espejo: no recuperó la carpeta viva tras la rotación de session_id"
# ── Caso 3 (BUG awk macOS): el bloque YA existe y las tareas CAMBIAN → el bloque debe ACTUALIZARSE
#    (el awk de BSD rechazaba newline en -v → nunca re-escribía). ──
EMHOME3="$EMFIX/c3home"; EMREPO3="$EMFIX/c3repo"; S3="SESION3"
mkdir -p "$EMHOME3/.claude/tasks/$S3"; _em_mkrepo "$EMREPO3"
EMFILE_C3="$EMREPO3/.claude/memory/estado-proyecto.md"
em3() { printf '{"session_id":"%s"}' "$S3" | HOME="$EMHOME3" CLAUDE_PROJECT_DIR="$EMREPO3" bash "$HOOKS/recordar-cosechar.sh" 2>/dev/null; }
printf '{"id":"5","subject":"En curso","status":"in_progress"}' > "$EMHOME3/.claude/tasks/$S3/5.json"
printf '{"id":"12","subject":"Pendiente A","status":"pending"}' > "$EMHOME3/.claude/tasks/$S3/12.json"
em3 >/dev/null   # primer espejo (crea el bloque con #5 #12)
# cambia el TaskList: #5 se completa, aparece #20
printf '{"id":"5","subject":"En curso","status":"completed"}' > "$EMHOME3/.claude/tasks/$S3/5.json"
printf '{"id":"20","subject":"Nueva","status":"pending"}' > "$EMHOME3/.claude/tasks/$S3/20.json"
em3 >/dev/null   # re-espejo sobre bloque existente
grep -q '#20' "$EMFILE_C3" && ok "espejo: re-espejo ACTUALIZA el bloque existente (#20 aparece; fix awk-newline macOS)" \
  || bad "espejo: NO actualizó el bloque existente al cambiar el TaskList (bug awk-newline)"
grep -q '#5 ' "$EMFILE_C3" && bad "espejo: #5 (ya completada) sigue listada tras el re-espejo" \
  || ok "espejo: la tarea completada #5 desapareció del bloque al re-espejar"
[ "$(grep -c 'espejo-tasklist:start' "$EMFILE_C3")" = 1 ] && ok "espejo: exactamente UN bloque tras varios re-espejos (no duplica)" \
  || bad "espejo: se duplicó el bloque espejo"
grep -q 'prosa curada' "$EMFILE_C3" && ok "espejo: preservó la prosa curada tras el re-espejo" || bad "espejo: pisó la prosa al re-espejar"
# sin nudge: al mover un pendiente vivo, el hook refleja el HUD a la durable en silencio
printf '{"id":"21","subject":"Otra viva","status":"pending"}' > "$EMHOME3/.claude/tasks/$S3/21.json"
em3_out=$(em3)
{ [ -z "$em3_out" ] && grep -q '#21' "$EMFILE_C3"; } \
  && ok "espejo: mover un pendiente vivo actualiza el bloque sin emitir mensaje" \
  || bad "espejo: el sync real emitió mensaje o no actualizó el bloque; got: $em3_out"

# ── Caso 4 (anti-clobber): bloque no-vacío + carpeta resuelta VACÍA (sin fallback) → NO pisa con vacío. ──
EMHOME4="$EMFIX/c4home"; EMREPO4="$EMFIX/c4repo"; S4="SESION4"
mkdir -p "$EMHOME4/.claude/tasks/$S4"; _em_mkrepo "$EMREPO4"
EMFILE_C4="$EMREPO4/.claude/memory/estado-proyecto.md"
printf '{"id":"9","subject":"Persistente","status":"pending"}' > "$EMHOME4/.claude/tasks/$S4/9.json"
printf '{"session_id":"%s"}' "$S4" | HOME="$EMHOME4" CLAUDE_PROJECT_DIR="$EMREPO4" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
rm -f "$EMHOME4/.claude/tasks/$S4"/*.json   # ahora TODAS las carpetas quedan vacías
printf '{"session_id":"%s"}' "$S4" | HOME="$EMHOME4" CLAUDE_PROJECT_DIR="$EMREPO4" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
grep -q '#9' "$EMFILE_C4" && ok "espejo: anti-clobber — no pisa el último bloque bueno con uno vacío" \
  || bad "espejo: pisó un bloque no-vacío con uno vacío (anti-clobber roto)"

# ── Caso 6 (D1, auditoría 2026-10-22): una línea de PROSA que CITA la marca ANTES del bloque NO borra lo curado. ──
# Con `grep -nF` (SUBSTRING) ini_ln apuntaba a la prosa y head/tail borraba todo entre ella y el :end real.
# Fix: `grep -nxF` (línea EXACTA) + exigir EXACTAMENTE 1 par. FALLA contra el código viejo (borraba decision ALFA/BETA).
EMHOME6="$EMFIX/c6home"; EMREPO6="$EMFIX/c6repo"; S6="SESION6"
mkdir -p "$EMHOME6/.claude/tasks/$S6"; _em_mkrepo "$EMREPO6"
EMFILE_C6="$EMREPO6/.claude/memory/estado-proyecto.md"
printf '# Estado\nDocumentando la marca `<!-- espejo-tasklist:start -->` en prosa.\n- decision ALFA\n- decision BETA\n<!-- espejo-tasklist:start -->\n- vieja\n<!-- espejo-tasklist:end -->\n' > "$EMFILE_C6"
printf '{"id":"9","subject":"Nueva","status":"pending"}' > "$EMHOME6/.claude/tasks/$S6/9.json"
printf '{"session_id":"%s"}' "$S6" | HOME="$EMHOME6" CLAUDE_PROJECT_DIR="$EMREPO6" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
{ grep -q 'decision ALFA' "$EMFILE_C6" && grep -q 'decision BETA' "$EMFILE_C6"; } \
  && ok "espejo D1: la marca citada en PROSA NO borra las decisiones curadas (grep -nxF línea exacta)" \
  || bad "espejo D1: PÉRDIDA DE DATOS — la marca en prosa movió ini_ln y borró lo curado"
[ "$(grep -cxF '<!-- espejo-tasklist:start -->' "$EMFILE_C6")" = 1 ] \
  && ok "espejo D1: sigue habiendo UN solo marcador :start exacto (no duplica)" \
  || bad "espejo D1: duplicó o perdió el marcador :start"
# fail-safe: bloque DUPLICADO (2 :start exactos) → NO se toca el archivo
printf '# Estado\n- decision GAMMA\n<!-- espejo-tasklist:start -->\n- a\n<!-- espejo-tasklist:end -->\n<!-- espejo-tasklist:start -->\n- b\n<!-- espejo-tasklist:end -->\n' > "$EMFILE_C6"
before6=$(cat "$EMFILE_C6")
printf '{"session_id":"%s"}' "$S6" | HOME="$EMHOME6" CLAUDE_PROJECT_DIR="$EMREPO6" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
[ "$(cat "$EMFILE_C6")" = "$before6" ] \
  && ok "espejo D1 fail-safe: bloque DUPLICADO (≠1 par) → NO se toca el archivo (conserva lo curado)" \
  || bad "espejo D1 fail-safe: tocó un archivo con marcadores duplicados (riesgo de pérdida)"

# ── Caso 5 (INVERSO / sembrar): el CLI 'sembrar' deriva el set de tareas del bloque durable. ──
sib=$(HOME="$EMHOME3" CLAUDE_PROJECT_DIR="$EMREPO3" bash "$HOOKS/sincronizar-tasklist.sh" sembrar 2>/dev/null)
{ printf '%s\n' "$sib" | grep -q '^pending|20|Nueva$'; } \
  && ok "sembrar: deriva del bloque durable el set correcto (pending|20|Nueva)" \
  || bad "sembrar: no derivó el set esperado del bloque (got: $(printf '%s' "$sib" | tr '\n' ';'))"
{ printf '%s\n' "$sib" | grep -q '|5|'; } && bad "sembrar: incluyó la tarea completada #5 (no debía)" \
  || ok "sembrar: excluyó del set la tarea completada"

# ── Caso 7 (MEDIO auditoría 2026-10-22): carpeta DIRECTA (payload sid) con TODAS las tareas completadas →
#    el bloque se ACTUALIZA a "sin pendientes" (antes el anti-clobber dejaba pendientes FANTASMA para siempre). ──
EMHOME7="$EMFIX/c7home"; EMREPO7="$EMFIX/c7repo"; S7="SESION7"
mkdir -p "$EMHOME7/.claude/tasks/$S7"; _em_mkrepo "$EMREPO7"
EMFILE_C7="$EMREPO7/.claude/memory/estado-proyecto.md"
em7() { printf '{"session_id":"%s"}' "$S7" | HOME="$EMHOME7" CLAUDE_PROJECT_DIR="$EMREPO7" bash "$HOOKS/recordar-cosechar.sh" 2>/dev/null; }
printf '{"id":"12","subject":"Pend A","status":"pending"}' > "$EMHOME7/.claude/tasks/$S7/12.json"
em7 >/dev/null   # bloque con #12
printf '{"id":"12","subject":"Pend A","status":"completed"}' > "$EMHOME7/.claude/tasks/$S7/12.json"
em7 >/dev/null   # ahora TODO completado
grep -q '#12' "$EMFILE_C7" && bad "espejo: carpeta directa todo-completado AÚN muestra #12 (pendiente fantasma)" \
  || ok "espejo: carpeta directa todo-completado → #12 desaparece del bloque"
grep -q 'sin pendientes' "$EMFILE_C7" && ok "espejo: todo-completado → bloque dice 'sin pendientes'" \
  || bad "espejo: todo-completado NO reflejó 'sin pendientes' (anti-clobber dejó stale)"

# ── Caso 8 (MEDIO auditoría 2026-10-22): payload-sid VACÍO + ≥2 carpetas no-vacías recientes (AMBIGUO, p.ej.
#    otro repo/master activo) → NO adopta ninguna (las tasks no llevan repo) → no contamina con tareas ajenas. ──
EMHOME8="$EMFIX/c8home"; EMREPO8="$EMFIX/c8repo"; S8="GHOST8"
mkdir -p "$EMHOME8/.claude/tasks/$S8" "$EMHOME8/.claude/tasks/AJENA1" "$EMHOME8/.claude/tasks/AJENA2"; _em_mkrepo "$EMREPO8"
EMFILE_C8="$EMREPO8/.claude/memory/estado-proyecto.md"
for _n in 1 2; do printf '{"id":"%s","subject":"Ajena","status":"pending"}' "$_n" > "$EMHOME8/.claude/tasks/AJENA$_n/$_n.json"; done
printf '{"session_id":"%s"}' "$S8" | HOME="$EMHOME8" CLAUDE_PROJECT_DIR="$EMREPO8" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
grep -q 'Ajena' "$EMFILE_C8" && bad "espejo: sin bloque previo y con dos carpetas recientes, adoptó tareas ajenas" \
  || ok "espejo: sin bloque previo y con dos carpetas recientes → no adopta ninguna"
rm -f "$EMHOME8"/.claude/tasks/AJENA*/*.json
printf '{"id":"99","subject":"Mia","status":"pending"}' > "$EMHOME8/.claude/tasks/$S8/99.json"
printf '{"session_id":"%s"}' "$S8" | HOME="$EMHOME8" CLAUDE_PROJECT_DIR="$EMREPO8" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
rm -f "$EMHOME8/.claude/tasks/$S8"/*.json   # mi carpeta queda vacía/rotada
printf '{"id":"7","subject":"Ajena A","status":"pending"}' > "$EMHOME8/.claude/tasks/AJENA1/7.json"
printf '{"id":"8","subject":"Ajena B","status":"pending"}' > "$EMHOME8/.claude/tasks/AJENA2/8.json"
touch "$EMHOME8/.claude/tasks/AJENA1" "$EMHOME8/.claude/tasks/AJENA2"
printf '{"session_id":"%s"}' "$S8" | HOME="$EMHOME8" CLAUDE_PROJECT_DIR="$EMREPO8" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
grep -qE '#7|#8' "$EMFILE_C8" && bad "espejo: fallback AMBIGUO adoptó tareas ajenas (#7/#8) → contaminó el repo" \
  || ok "espejo: fallback AMBIGUO (≥2 carpetas) NO adopta → sin contaminar con tareas ajenas"
grep -q '#99' "$EMFILE_C8" && ok "espejo: anti-clobber preserva la #99 propia ante fallback ambiguo" \
  || bad "espejo: perdió la #99 propia (fallback ambiguo pisó el bloque)"

# ── Caso 9 (MEDIO auditoría 2026-10-22): sembrar --write NO resucita una tarea ya completada en la carpeta
#    (el bloque puede venir STALE listándola como pending; el json completed manda). ──
EMHOME9="$EMFIX/c9home"; EMREPO9="$EMFIX/c9repo"; S9="SEED9"
mkdir -p "$EMHOME9/.claude/tasks/$S9"; _em_mkrepo "$EMREPO9"
EMFILE_C9="$EMREPO9/.claude/memory/estado-proyecto.md"
printf '%s\n' '<!-- espejo-tasklist:start -->' '- 🔸 **[pending]** #12 · Pend A' '- ▫️ **[pending]** #13 · Pend B' '<!-- espejo-tasklist:end -->' >> "$EMFILE_C9"
printf '{"id":"12","subject":"Pend A","status":"completed"}' > "$EMHOME9/.claude/tasks/$S9/12.json"
touch "$EMHOME9/.claude/tasks/$S9"
# R4 #3-fix2: sembrar solo escribe en una carpeta de ESTE repo (transcript bajo el slug del proyecto). Lo creamos.
# R5-5: el slug mapea TODO no-alfanumérico → `-` (misma convención de Claude Code), sin la barra final.
_em_slug() { printf '%s' "${1%/}" | sed 's#[^A-Za-z0-9]#-#g'; }
mkdir -p "$EMHOME9/.claude/projects/$(_em_slug "$EMREPO9")"; : > "$EMHOME9/.claude/projects/$(_em_slug "$EMREPO9")/$S9.jsonl"
HOME="$EMHOME9" CLAUDE_PROJECT_DIR="$EMREPO9" bash "$HOOKS/sincronizar-tasklist.sh" sembrar --write >/dev/null 2>&1
[ "$(jq -r '.status // empty' "$EMHOME9/.claude/tasks/$S9/12.json" 2>/dev/null)" = "completed" ] \
  && ok "sembrar --write: respeta una tarea ya completed (no la resucita a pending)" \
  || bad "sembrar --write: RESUCITÓ una tarea completada (la pisó como pending)"
[ "$(jq -r '.status+"|"+.subject' "$EMHOME9/.claude/tasks/$S9/13.json" 2>/dev/null)" = "pending|Pend B" ] \
  && ok "sembrar --write: la pendiente que faltaba en la carpeta sí se siembra" \
  || bad "sembrar --write: no sembró la pendiente #13 del bloque"
rm -rf "$EMHOME9/.claude/projects" "$EMHOME9/.claude/tasks/$S9/13.json"   # la carpeta ya no es de este repo
HOME="$EMHOME9" CLAUDE_PROJECT_DIR="$EMREPO9" bash "$HOOKS/sincronizar-tasklist.sh" sembrar --write >/dev/null 2>&1
[ ! -f "$EMHOME9/.claude/tasks/$S9/13.json" ] \
  && ok "sembrar --write: en la carpeta de otra sesión u otro repo no escribe" \
  || bad "sembrar --write: escribió tareas en una carpeta que no es de este repo"

# ── R5-5 (auditoría 2026-10-23, claudio): el slug de _stl_carpeta_es_de_este_repo mapeaba SOLO `/` y `.` → un
#    path con `_`/espacio (p. ej. pisa_InfraestructuraDigital → el slug real lleva `_`→`-`) NO casaba su
#    transcript → la carpeta del repo se tomaba por AJENA. Ahora `[^A-Za-z0-9]`→`-` + sin barra final. Unit
#    directo sobre la función (BASH_SOURCE guard la deja sourcear). Falla vs el `[/.]` viejo. ──
STLFIX="$(mktemp -d "${TMPDIR:-/tmp}/stl-slug.XXXXXX")"
STLPROJ='/Users/x/code/pisa_Infra Digital/'   # path con `_`, espacio Y barra final (los 3 casos del viejo)
STLSLUG_NEW='-Users-x-code-pisa-Infra-Digital'   # lo que Claude Code produce de ese path
mkdir -p "$STLFIX/.claude/projects/$STLSLUG_NEW"; : > "$STLFIX/.claude/projects/$STLSLUG_NEW/SIDX.jsonl"
if ( unset CLAUDE_CONFIG_DIR; export HOME="$STLFIX" CLAUDE_PROJECT_DIR="$STLPROJ"
     . "$HOOKS/sincronizar-tasklist.sh"; _stl_carpeta_es_de_este_repo SIDX ); then
  ok "sincronizar-tasklist R5-5: slug mapea TODO no-alfanum (\`_\`/espacio/barra-final → \`-\`) → casa el transcript real (falla vs el [/.] viejo)"
else
  bad "sincronizar-tasklist R5-5: el slug no casó un path con \`_\`/espacio (mapeo [^A-Za-z0-9] roto)"
fi
rm -rf "$STLFIX"

# ── Caso 10 (M3+R4#3-fix2, auditoría 2026-10-23): la carpeta resuelta por FALLBACK solo PISA si es de ESTE
#    repo (su transcript vive bajo el slug del CLAUDE_PROJECT_DIR). Una carpeta AJENA (otro master/repo) NO pisa
#    el bloque propio — AUNQUE sus ids SOLAPEN (los ids empiezan en #1 en toda sesión → por eso el chequeo por
#    ids que probé primero no distinguía nada). FALLA contra fdb3091 (n==0-only) Y contra a399cfe (ids-solapan). ──
EMHOME10="$EMFIX/c10home"; EMREPO10="$EMFIX/c10repo"; S10="GHOST10"
mkdir -p "$EMHOME10/.claude/tasks/$S10"; _em_mkrepo "$EMREPO10"
EMFILE_C10="$EMREPO10/.claude/memory/estado-proyecto.md"
# bloque propio: #1 "tarea PROPIA" (escrito directo, como t5.sh)
printf '%s\n' '# estado' '<!-- espejo-tasklist:start -->' '- 🔸 **[pending]** #1 · tarea PROPIA de este repo' '<!-- espejo-tasklist:end -->' > "$EMFILE_C10"
# carpeta AJENA (otro master) con el MISMO id #1 (in_progress) y SIN transcript bajo el slug de ESTE repo
mkdir -p "$EMHOME10/.claude/tasks/OTRA-SESION"; printf '{"id":"1","subject":"TAREA AJENA de otro master","status":"in_progress"}' > "$EMHOME10/.claude/tasks/OTRA-SESION/1.json"; touch "$EMHOME10/.claude/tasks/OTRA-SESION"
printf '{"session_id":"MI-SESION-SIN-TAREAS"}' | HOME="$EMHOME10" CLAUDE_PROJECT_DIR="$EMREPO10" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
grep -q 'TAREA AJENA' "$EMFILE_C10" && bad "espejo R4#3: carpeta AJENA (sin transcript de este repo) con id #1 SOLAPADO pisó el bloque propio (el chequeo por ids no distinguía)" \
  || ok "espejo R4#3: carpeta AJENA (sin transcript de este repo) aunque sus ids SOLAPEN → NO pisa el bloque propio (señal = transcript, no ids)"
grep -q 'tarea PROPIA' "$EMFILE_C10" && ok "espejo R4#3: la tarea PROPIA se PRESERVA ante el fallback ajeno con ids solapados" \
  || bad "espejo R4#3: perdió la tarea propia (el fallback ajeno pisó el bloque)"

# ── Caso 11 (R4 #3, auditoría 2026-10-23): rotación LEGÍTIMA de session_id — mi carpeta rotó a un sid nuevo
#    cuyo transcript SÍ vive bajo el slug de ESTE repo → SÍ se actualiza el espejo, aunque los ids NO solapen
#    (#9 bloque vs #1 carpeta, como t5.sh). FALLA contra fdb3091 (solo-direct: nunca actualizaba) Y contra
#    a399cfe (ids-solapan: no actualizaba porque #9≠#1). ──
EMHOME11="$EMFIX/c11home"; EMREPO11="$EMFIX/c11repo"; S11="ROTADA"
mkdir -p "$EMHOME11/.claude/tasks/$S11"; _em_mkrepo "$EMREPO11"
EMFILE_C11="$EMREPO11/.claude/memory/estado-proyecto.md"
# bloque STALE con #9; la carpeta ROTADA (sid=ROTADA) trae #1 nuevo, y SU transcript vive bajo el slug de este repo
printf '%s\n' '# estado' '<!-- espejo-tasklist:start -->' '- 🔸 **[pending]** #9 · vieja' '<!-- espejo-tasklist:end -->' > "$EMFILE_C11"
printf '{"id":"1","subject":"nueva tarea propia tras rotar","status":"in_progress"}' > "$EMHOME11/.claude/tasks/$S11/1.json"; touch "$EMHOME11/.claude/tasks/$S11"
mkdir -p "$EMHOME11/.claude/projects/$(_em_slug "$EMREPO11")"; : > "$EMHOME11/.claude/projects/$(_em_slug "$EMREPO11")/$S11.jsonl"
printf '{"session_id":"OTRO-SID-ROTADO"}' | HOME="$EMHOME11" CLAUDE_PROJECT_DIR="$EMREPO11" bash "$HOOKS/recordar-cosechar.sh" >/dev/null 2>&1
grep -q '#1' "$EMFILE_C11" && ! grep -q '#9' "$EMFILE_C11" \
  && ok "espejo R4#3: carpeta ROTADA con transcript de ESTE repo (ids NO solapan) → ACTUALIZA el espejo (#1 reemplaza #9)" \
  || bad "espejo R4#3: la rotación legítima (transcript presente, ids ≠) NO actualizó el espejo"

rm -rf "$EMFIX"
