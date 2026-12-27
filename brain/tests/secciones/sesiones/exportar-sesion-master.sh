# ─────────────────────────────────────────────────────────────────────────────
echo ""
# ── exportar-sesion-master: corre el hook con el MOTOR REAL (bin/session-export.js) sobre un HOME falso ──
echo "== exportar-sesion-master: respaldo de sesiones *-master =="
if command -v node >/dev/null 2>&1; then
EXFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-ex.XXXXXX")"; EXHOME="$EXFIX/home"; EXPROJ="$EXHOME/.claude/projects/-x"; mkdir -p "$EXPROJ" "$EXHOME/.local/bin"
ex_sesion() { printf '{"type":"custom-title","customTitle":"%s"}\n{"type":"user","cwd":"/x/code/demo"}\n' "$2" > "$EXPROJ/$1.jsonl"; }  # <sid> <título>
ex_hook() {  # <sid> <evento> [VAR=valor…] — corre el hook y espera a que termine el respaldo en 2º plano
  local sid="$1" ev="$2" i; shift 2
  printf '{"session_id":"%s","transcript_path":"%s","cwd":"/x","hook_event_name":"%s"}' "$sid" "$EXPROJ/$sid.jsonl" "$ev" \
    | env -u CLAUDE_SESSIONS_LOCAL -u CLAUDE_SESSIONS_DRIVE -u CLAUDE_CONFIG_DIR -u CLAUDE_PROJECTS_DIR -u CLAUDE_SESSIONS_DEBOUNCE_MIN \
      HOME="$EXHOME" CLAUDE_BRAIN_DIR="$SCRIPT_DIR/.." "$@" bash "$HOOKS/exportar-sesion-master.sh" >/dev/null 2>&1
  for i in $(seq 1 100); do [ -e "$EXHOME/.claude-sessions/.export-$sid.lock" ] || [ -e "$EXFIX/otra/.export-$sid.lock" ] || break; sleep 0.1; done
}
EXL="$EXHOME/.claude-sessions"
ex_label() { jq -r '.label // empty' "$EXL/$1.meta.json" 2>/dev/null; }
# (1) sin configurar nada: respaldo íntegro en ~/.claude-sessions, y nada en la nube ni en un roster existente
mkdir -p "$EXL"; printf '{"masters":[]}\n' > "$EXL/masters.json"
ex_sesion s1 demo-master; ex_hook s1 SessionEnd CLAUDE_SESSIONS_DRIVE="$EXFIX/nube"
{ [ "$(gzip -dc "$EXL/s1.jsonl.gz" 2>/dev/null)" = "$(cat "$EXPROJ/s1.jsonl")" ] && [ "$(ex_label s1)" = demo-master ]; } \
  && ok "exportar-sesion-master: al cerrar un master deja su transcript íntegro y su nombre en ~/.claude-sessions" \
  || bad "exportar-sesion-master: el respaldo de un master no quedó íntegro en ~/.claude-sessions (label='$(ex_label s1)')"
{ [ -f "$EXL/s1.jsonl.gz" ] && [ ! -e "$EXFIX/nube" ] && [ "$(cat "$EXL/masters.json")" = '{"masters":[]}' ]; } \
  && ok "exportar-sesion-master: no escribe en la carpeta de nube ni en masters.json" \
  || bad "exportar-sesion-master: escribió en la carpeta de nube o en masters.json"
ex_hook s1 SessionEnd CLAUDE_SESSIONS_LOCAL="$EXFIX/otra"
[ -f "$EXFIX/otra/s1.jsonl.gz" ] && ok "exportar-sesion-master: CLAUDE_SESSIONS_LOCAL cambia la carpeta del respaldo" || bad "exportar-sesion-master: ignoró CLAUDE_SESSIONS_LOCAL"
# (2) qué títulos son de un master, y con qué nombre se guardan (el CLI agrega " (N)" al continuar una sesión)
_exm=""; _exi=0
while IFS='|' read -r _t _q; do _exi=$((_exi+1)); ex_sesion "t$_exi" "$_t"; ex_hook "t$_exi" SessionEnd; [ "$(ex_label "t$_exi")" = "$_q" ] || _exm="$_exm [$_t → '$(ex_label "t$_exi")']"; done <<'TIT'
cortex-master (2)|cortex-master
axon-master (10)|axon-master
claudio-master-3000|claudio-master-3000
claudio-master-3000 (2)|claudio-master-3000
TIT
[ -z "$_exm" ] && ok "exportar-sesion-master: respalda '<x>-master (N)' y '<x>-master-<sufijo>' con su nombre base" || bad "exportar-sesion-master: no respaldó con su nombre base:$_exm"
_exm=""
for _t in cortex-developer mi-master-plan.md master masterclass; do _exi=$((_exi+1)); ex_sesion "t$_exi" "$_t"; ex_hook "t$_exi" SessionEnd; [ ! -e "$EXL/t$_exi.jsonl.gz" ] || _exm="$_exm $_t"; done
[ -z "$_exm" ] && ok "exportar-sesion-master: una sesión que no es master no se respalda" || bad "exportar-sesion-master: respaldó sesiones que no son master:$_exm"
# (3) al final de cada turno: con un respaldo reciente no repite; con uno viejo lo pone al día
echo '{"type":"user","message":"turno nuevo"}' >> "$EXPROJ/s1.jsonl"; ex_hook s1 Stop
_ex1="$(gzip -dc "$EXL/s1.jsonl.gz" | grep -c 'turno nuevo')"; touch -t 202601010000 "$EXL/s1.jsonl.gz"; ex_hook s1 Stop
{ [ "$_ex1" = 0 ] && [ "$(gzip -dc "$EXL/s1.jsonl.gz" | grep -c 'turno nuevo')" = 1 ]; } \
  && ok "exportar-sesion-master: en cada turno solo rehace el respaldo si ya está viejo" || bad "exportar-sesion-master: rehízo un respaldo reciente o no puso al día uno viejo (reciente=$_ex1)"
# (4) un motor lento no detiene el turno, y dos avisos seguidos no lanzan dos respaldos de la misma sesión
printf 'require("fs").appendFileSync(process.env.EXLOG,"x\\n"); setTimeout(()=>{},4000)\n' > "$EXHOME/.local/bin/session-export.js"
_exj="{\"session_id\":\"s1\",\"transcript_path\":\"$EXPROJ/s1.jsonl\",\"hook_event_name\":\"PreCompact\"}"; _ex0=$SECONDS
for _k in 1 2; do printf '%s' "$_exj" | env -u CLAUDE_SESSIONS_LOCAL EXLOG="$EXFIX/log" HOME="$EXHOME" bash "$HOOKS/exportar-sesion-master.sh" >/dev/null 2>&1; done
_exs=$((SECONDS-_ex0)); sleep 1
{ [ "$_exs" -lt 3 ] && [ "$(grep -c x "$EXFIX/log")" = 1 ]; } \
  && ok "exportar-sesion-master: el respaldo corre en segundo plano y no se encima" || bad "exportar-sesion-master: detuvo el turno ${_exs}s o lanzó $(grep -c x "$EXFIX/log" 2>/dev/null) respaldos a la vez"
rm -f "$EXL/.export-s1.lock"
# (5) una exportación rota no pisa el respaldo bueno
printf 'const p=process.argv,fs=require("fs"),d=p[p.indexOf("--repo")+1]+"/.claude/sessions";fs.mkdirSync(d,{recursive:true});fs.writeFileSync(d+"/s1.jsonl.gz","basura");fs.writeFileSync(process.env.EXLOG,"corrio")\n' > "$EXHOME/.local/bin/session-export.js"
ex_hook s1 SessionEnd EXLOG="$EXFIX/log"
{ [ "$(cat "$EXFIX/log")" = corrio ] && gzip -t "$EXL/s1.jsonl.gz" 2>/dev/null; } \
  && ok "exportar-sesion-master: una exportación corrupta no pisa el respaldo bueno" || bad "exportar-sesion-master: una exportación corrupta pisó el respaldo bueno"
rm -rf "$EXFIX"
else echo "  SKIP exportar-sesion-master: sin node"; fi
