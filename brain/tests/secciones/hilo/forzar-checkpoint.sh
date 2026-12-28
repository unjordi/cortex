echo ""
echo "== (fck) forzar-checkpoint: Stop hook que frena al cruzar 80, 90 y 97% de GOV hasta que se invoque la skill checkpoint =="
# GOV = autoCompactWindow (1000) con el auto-compact ACTIVO → % directo. Modelo listado (opus-4-8) para que
# mc_medir tenga ventana. Estos asertos FALLAN contra el código de hoy (no existe el hook). Comparte la
# medición con aviso-contexto vía medir-contexto.sh.
FCKH="$(mktemp -d "${TMPDIR:-/tmp}/brain-fck.XXXXXX")"; FCKCFG="$FCKH/cfg"; FCKREPO="$FCKH/repo"
mkdir -p "$FCKCFG" "$FCKREPO/.claude/memory"
printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
# AISLAMIENTO DEL SONIDO: HOME=temp en cada corrida → el hook SOLO puede alcanzar el aviso-claude.sh STUB de
# aquí (captura en $FCKH/sound.log), NUNCA el ~/code/PowerScripts/macos/aviso-claude.sh REAL de unjordi. Sin esto,
# los casos que detonan le avientan a unjordi una notificación + sonido de «contexto 92%» en CADA corrida de tests.
mkdir -p "$FCKH/code/PowerScripts/macos"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/sound.log"\n' "$FCKH" > "$FCKH/code/PowerScripts/macos/aviso-claude.sh"
chmod +x "$FCKH/code/PowerScripts/macos/aviso-claude.sh"
fck_tx() { printf '{"message":{"model":"claude-opus-4-8","usage":{"input_tokens":%s,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}\n' "$1" > "$FCKREPO/tx.jsonl"; }
fck_ev() { jq -c --arg t "$FCKREPO/tx.jsonl" --arg s "$1" --arg d "$FCKREPO" '.transcript_path=$t | .session_id=$s | .cwd=$d' "$EVENTOS/stop.json"; }   # el fin de turno capturado de Claude Code
fck_run() { fck_ev "$1" \
  | HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/forzar-checkpoint.sh"; }
fck_dec() { [ -n "$1" ] || { echo none; return; }; printf '%s' "$1" | jq -r '.decision // "none"' 2>/dev/null; }

# (2) debajo del 80% con sesión fresca → nada
fck_tx 790; O2="$(fck_run fckB)"
[ "$(fck_dec "$O2")" = none ] \
  && ok "fck (2): 79% (debajo del primer escalón) → no bloquea" \
  || bad "fck (2): bloqueó debajo del umbral; got: $O2"

# (2a) 80%: exige el checkpoint COMPLETO (la skill), no basta el volcado mecánico; hecho, calla hasta el siguiente umbral y ahí vuelve
fck_tx 850; O2a="$(fck_run fckH)"
printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-4-8","usage":{"input_tokens":860},"content":[{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}]}}' >> "$FCKREPO/tx.jsonl"; O2a2="$(fck_run fckH)"
printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-4-8","usage":{"input_tokens":930},"content":[{"type":"text","text":"sigo"}]}}' >> "$FCKREPO/tx.jsonl"; O2a3="$(fck_run fckH)"
{ [ "$(fck_dec "$O2a")" = block ] && printf '%s' "$O2a" | jq -r '.reason' | grep -q 'umbral 80%.*skill=checkpoint'; } && ok "fck (2a): al 80% frena y exige la skill checkpoint" || bad "fck (2a): al 80% no frenó; got: $O2a"
{ [ "$(fck_dec "$O2a2")" = none ] && [ "$(fck_dec "$O2a3")" = block ]; } && ok "fck (2a): con el checkpoint del 80% hecho deja pasar, y al 93% vuelve a frenar" || bad "fck (2a): el checkpoint del 80% no bastó, o valió también para el segundo umbral; got: $O2a2 | $O2a3"

# (3) de golpe al 93% frena; otra vez SIN haber invocado la skill → vuelve a frenar (freno 2 de 3)
fck_tx 930; O1="$(fck_run fckA)"; O3="$(fck_run fckA)"
{ [ "$(fck_dec "$O1")" = block ] && [ "$(fck_dec "$O3")" = block ] && printf '%s' "$O3" | jq -r '.reason' | grep -q 'freno 2 de 3'; } \
  && ok "fck (3): al 93% frena, y sin la skill checkpoint frena otra vez (freno 2 de 3)" \
  || bad "fck (3): dejó pasar el cruce sin que se invocara la skill; got: $O1 | $O3"

# (2b) los umbrales van sobre el corte real: ventana 950K con override 95 → el CLI corta en 883K y el 80% es 706K (sin el
# override serían 917K y 733K: por eso 715K distingue)
printf '{"autoCompactWindow":950000,"model":"claude-opus-4-8","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"95"}}\n' > "$FCKCFG/settings.json"
fck_tx 715000; O2b="$(fck_run fckOv1)"; fck_tx 700000; O2c="$(fck_run fckOv2)"
printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
[ "$(fck_dec "$O2b")" = block ] && ok "fck (2b): override 95, 715K → frena: es el 80% de los 883K donde corta el CLI" || bad "fck (2b): override 95 a 715K no frenó; got: $O2b"
[ "$(fck_dec "$O2c")" = none ] && ok "fck (2b): override 95, 700K → no frena" || bad "fck (2b): frenó a 700K; got: $O2c"
fck_tx 930
fck_add() { printf '{"type":"assistant","message":{"model":"claude-opus-4-8","usage":{"input_tokens":930,"cache_creation_input_tokens":0,"cache_read_input_tokens":0},"content":[%s]}}\n' "$1" >> "$FCKREPO/tx.jsonl"; }

# (3b) editar el hilo a mano y appendear a la bitácora NO cuenta → sigue frenando
fck_tx 930; fck_run fckC >/dev/null
fck_add '{"type":"tool_use","name":"Edit","input":{"file_path":".claude/memory/hilo-mental-actual.md"}},{"type":"tool_use","name":"Bash","input":{"command":"echo x >> .claude/memory/bitacora.md"}}'
O3b="$(fck_run fckC)"
[ "$(fck_dec "$O3b")" = block ] \
  && ok "fck (3b): editar el hilo y la bitácora sin la skill → sigue frenando" \
  || bad "fck (3b): una edición suelta del hilo satisfizo el freno; got: $O3b"

# (3c) la skill checkpoint invocada después del freno → deja pasar, y el cruce queda atendido
fck_add '{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}'
O3c="$(fck_run fckC)"; O3c2="$(fck_run fckC)"
{ [ "$(fck_dec "$O3c")" = none ] && [ "$(fck_dec "$O3c2")" = none ]; } \
  && ok "fck (3c): Skill checkpoint tras el freno → deja pasar y no vuelve a frenar el mismo cruce" \
  || bad "fck (3c): siguió frenando con la skill invocada; got: $O3c / $O3c2"

# (3e) /checkpoint tecleado por el usuario o un /compact después del freno también lo satisfacen
fck_tx 930; fck_run fckE >/dev/null
printf '{"type":"user","message":{"role":"user","content":"<command-name>/checkpoint</command-name>"}}\n' >> "$FCKREPO/tx.jsonl"
O3e="$(fck_run fckE)"
fck_tx 930; fck_run fckF >/dev/null
printf '{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"resumen"}}\n' >> "$FCKREPO/tx.jsonl"
fck_add '{"type":"text","text":"sigo"}'; O3f="$(fck_run fckF)"
{ [ "$(fck_dec "$O3e")" = none ] && [ "$(fck_dec "$O3f")" = none ]; } \
  && ok "fck (3e): /checkpoint tecleado o /compact tras el freno → deja pasar" \
  || bad "fck (3e): no reconoció /checkpoint tecleado o el compact; got: $O3e / $O3f"

# (3f) tope: con FORZAR_CHECKPOINT_MAX_FRENOS=2, el 3er Stop sin skill avisa sin frenar y el 4º calla (debajo del 92%)
fck_tx 910
fck_cap() { fck_ev fckG \
  | FORZAR_CHECKPOINT_MAX_FRENOS=2 HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/forzar-checkpoint.sh"; }
G1="$(fck_cap)"; G2="$(fck_cap)"; G3="$(fck_cap)"; G4="$(fck_cap)"
{ [ "$(fck_dec "$G1")" = block ] && [ "$(fck_dec "$G2")" = block ] && [ "$(fck_dec "$G3")" = none ] \
  && printf '%s' "$G3" | jq -r '.systemMessage // ""' | grep -q 'dejo de frenar' && [ -z "$G4" ]; } \
  && ok "fck (3f): al tope configurable avisa sin frenar y no encierra la sesión" \
  || bad "fck (3f): el tope no funcionó; got: $G1 | $G2 | $G3 | $G4"

# (4) re-arma tras compact: la sesión de (1)(3) baja a 50% (compact) → nada; vuelve a 93% → bloquea otra vez
fck_tx 500; fck_run fckA >/dev/null 2>&1          # baja → re-arma el stamp
fck_tx 930; O4="$(fck_run fckA)"
{ [ "$(fck_dec "$O4")" = block ] && printf '%s' "$O4" | jq -r .reason | grep -q 'freno 1 de 3'; } \
  && ok "fck (4): tras bajar (compact) y volver a cruzar → bloquea otra vez (re-arma)" \
  || bad "fck (4): no re-detonó tras el re-arm; got: $O4"

# (4b) 97%: se hizo el checkpoint al 92% pero nadie compactó y el contexto siguió creciendo → frena otra vez y pide
# checkpoint Y pregunta. (Sesión real del 18-nov: 5 h por encima del 92% sin otro freno, hasta el auto-compact.)
fck_add2() { printf '{"type":"assistant","message":{"model":"claude-opus-4-8","usage":{"input_tokens":%s,"cache_creation_input_tokens":0,"cache_read_input_tokens":0},"content":[%s]}}\n' "$1" "$2" >> "$FCKREPO/tx.jsonl"; }
FCKSK='{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}'; FCKAQ='{"type":"tool_use","name":"AskUserQuestion","input":{"questions":[]}}'; FCKTX='{"type":"text","text":"sigo"}'
fck_a97() { fck_tx 930; fck_run "$1" >/dev/null; fck_add2 930 "$FCKSK"; fck_run "$1" >/dev/null; fck_add2 960 "$FCKTX"; T0="$(fck_run "$1")"; fck_add2 975 "$FCKTX"; T1="$(fck_run "$1")"; }
fck_a97 fckT1
{ [ "$(fck_dec "$T0")" = none ] && [ "$(fck_dec "$T1")" = block ] && printf '%s' "$T1" | jq -r '.systemMessage' | grep -q 'AskUserQuestion'; } \
  && ok "fck (4b): checkpoint al 93% sin compact → calla al 96% y frena al 97% pidiendo checkpoint y pregunta" \
  || bad "fck (4b): no volvió a frenar al 97%; got: $T0 | $T1"
fck_add2 976 "$FCKSK"; T2="$(fck_run fckT1)"; fck_add2 977 "$FCKAQ"; T3="$(fck_run fckT1)"; T4="$(fck_run fckT1)"
{ [ "$(fck_dec "$T2")" = block ] && [ "$(fck_dec "$T3")" = none ] && [ "$(fck_dec "$T4")" = none ]; } \
  && ok "fck (4b): al 97% el checkpoint solo no basta; con la pregunta deja pasar" || bad "fck (4b): el 97% no exigió las dos cosas; got: $T2 | $T3 | $T4"
fck_a97 fckT5; fck_add2 976 "$FCKAQ"; T5="$(fck_run fckT5)"
[ "$(fck_dec "$T5")" = block ] && ok "fck (4b): al 97% la pregunta sin checkpoint tampoco basta" || bad "fck (4b): aceptó la pregunta sin checkpoint; got: $T5"
fck_a97 fckT6; printf '{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"resumen"}}\n' >> "$FCKREPO/tx.jsonl"; fck_add2 400 "$FCKTX"; T6="$(fck_run fckT6)"
fck_add2 930 "$FCKTX"; T7="$(fck_run fckT6)"
{ [ "$(fck_dec "$T6")" = none ] && [ "$(fck_dec "$T7")" = block ]; } && ok "fck (4b): un compact atiende el cruce del 97% y re-arma los dos" || bad "fck (4b): el compact no atendió o no re-armó; got: $T6 | $T7"

# (4c) la sesión arrancó en una SUBCARPETA del repo: la memoria está en la raíz y el freno y el aviso siguen vivos
git -C "$FCKREPO" init -q >/dev/null 2>&1; mkdir -p "$FCKREPO/sub/dir"
fck_sub() { fck_ev "$2" | HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO/sub/dir" bash "$HOOKS/$1.sh"; }
fck_tx 930; O4c="$(fck_sub forzar-checkpoint fckSub)"
[ "$(fck_dec "$O4c")" = block ] && ok "fck (4c): sesión arrancada en una subcarpeta → el freno actúa" || bad "fck (4c): el freno calló desde una subcarpeta; got: $O4c"
fck_sub aviso-contexto fckSub | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null | grep -q 'RAYANDO' && ok "fck (4c): y el aviso de contexto también" || bad "fck (4c): el aviso calló desde una subcarpeta"
printf '# Hilo mental actual\n> Última actualización: 2026-12-24\nHILO-DE-LA-RAIZ\n' > "$FCKREPO/.claude/memory/hilo-mental-actual.md"
printf '{"source":"compact","session_id":"fckSub"}' | HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO/sub/dir" bash "$HOOKS/rehidratar-hilo.sh" 2>/dev/null | grep -q 'HILO-DE-LA-RAIZ' && ok "fck (4c): tras compactar en una subcarpeta se reinyecta el hilo de la raíz" || bad "fck (4c): no reinyectó el hilo de la raíz desde una subcarpeta"
[ ! -e "$FCKREPO/sub/dir/.claude" ] && ok "fck (4c): y nadie siembra un .claude en la subcarpeta" || bad "fck (4c): sembraron un .claude en la subcarpeta"
FCKNM="$FCKH/sinmem"; mkdir -p "$FCKNM/sub"; git -C "$FCKNM" init -q >/dev/null 2>&1; fck_tx 930
O4d="$(fck_ev fckNM | HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKNM/sub" bash "$HOOKS/forzar-checkpoint.sh")"
[ -z "$O4d" ] && ok "fck (4c): repo sin memoria en ningún lado → calla" || bad "fck (4c): frenó en un repo sin memoria; got: $O4d"
rm -f "$FCKREPO/.claude/memory/hilo-mental-actual.md"

# (5) quien está lejos de la terminal oye UN aviso por cruce de día y ninguno de noche. La hora la da un `date` falso.
mkdir -p "$FCKH/reloj"; FCKDATE="$(command -v date)"
printf '#!/usr/bin/env bash\n[ "$*" = "+%%H" ] && { echo "$FCK_HORA"; exit 0; }\nexec "%s" "$@"\n' "$FCKDATE" > "$FCKH/reloj/date"; chmod +x "$FCKH/reloj/date"
fck_hora() { : > "$FCKH/sound.log"; fck_tx 930   # hora · sesión → cuántos avisos sonaron en dos frenos seguidos
  for _ in 1 2; do FCK_HORA="$1" PATH="$FCKH/reloj:$PATH" fck_run "$2" >/dev/null; done
  sleep 0.5; grep -c 'contexto 90%' "$FCKH/sound.log"; }
SD="$(fck_hora 12 fckDia)"; SN="$(fck_hora 23 fckNoche)"
{ [ "$SD" = 1 ] && [ "$SN" = 0 ]; } && ok "fck (5): de día suena una vez por cruce; de noche no suena" || bad "fck (5): sonaron $SD de día (debía 1) y $SN de noche (debía 0)"

# (3a) frenado al 91% y sin checkpoint, la medición baja al 85% sin que nadie compactara: sigue siendo el freno del 90%, y así lo dice
printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
fck_tx 910; fck_run fckUm >/dev/null; fck_tx 850; O3a="$(fck_run fckUm)"
printf '%s' "$O3a" | jq -r '.reason' 2>/dev/null | grep -q '85% .*(umbral 90%), freno 2 de 3' \
  && ok "fck (3a): si la medición baja sin compact, el freno dice el umbral que se cruzó" || bad "fck (3a): dijo otro umbral, o abrió otro cruce; got: $O3a"

# ── (fck2) trigger 2: se ENTREGA un /compact sin checkpoint reciente → frena (independiente del contexto) ──
# Los transcripts NO llevan usage → el trigger 1 (contexto) fail-opea a none; cualquier block viene SOLO del
# trigger 2. Timestamps relativos a now para que la ventana de 5min sea determinista. El hilo (mtime en disco)
# gobierna el gate de frescura. Estos asertos FALLAN contra el código viejo (no existía el trigger 2: sin usage
# el hook daba none). El control (1b) aísla que el block lo causa la LÍNEA /compact, no el contexto.
FNOW=$(date +%s)
f2iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
f2u()  { jq -cn --arg t "$1" --arg ts "$(f2iso "$2")" '{type:"user",message:{content:[{type:"text",text:$t}]},timestamp:$ts}'; }
f2a()  { jq -cn --arg t "$1" --arg ts "$(f2iso "$2")" '{type:"assistant",message:{content:[{type:"text",text:$t}]},timestamp:$ts}'; }
f2ck() { jq -cn --arg ts "$(f2iso "$1")" '{type:"assistant",message:{content:[{type:"tool_use",name:"Skill",input:{skill:"checkpoint"}}]},timestamp:$ts}'; }
# tool_result = línea type:"user" que NO es un turno real (así los emite el harness tras cada tool_use).
f2tr() { jq -cn --arg ts "$(f2iso "$1")" '{type:"user",message:{content:[{type:"tool_result",tool_use_id:"t",content:"ok"}]},timestamp:$ts}'; }
# envoltorio del harness = línea type:"user" con content string (<task-notification>/<system-reminder>/…); NO es turno.
f2note(){ jq -cn --arg t "$1" --arg ts "$(f2iso "$2")" '{type:"user",message:{content:$t},timestamp:$ts}'; }
# pregunta del asistente (AskUserQuestion = un tool_use del asistente, NO turno de usuario).
f2ask(){ jq -cn --arg ts "$(f2iso "$1")" '{type:"assistant",message:{content:[{type:"tool_use",name:"AskUserQuestion",input:{}}]},timestamp:$ts}'; }
# fija el mtime del hilo a un epoch (portable BSD/GNU) — el gate pasa si mtime(hilo) >= ts del checkpoint.
f2hilo(){ touch -t "$(date -r "$1" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$1" +%Y%m%d%H%M.%S)" "$F2HILO"; }
f2run(){ printf '{"transcript_path":"%s","session_id":"%s"}' "$FCKREPO/tx2.jsonl" "$1" \
  | HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/forzar-checkpoint.sh"; }
F2HILO="$FCKREPO/.claude/memory/hilo-mental-actual.md"
F2CMP="$(printf 'Listo. Entrega:\n```\n/compact Lee el hilo\n```')"   # /compact en su propia línea (en fence)
# (1) /compact en el último mensaje, SIN checkpoint → block
{ f2u "compacta plz" $((FNOW-60)); f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
O21="$(f2run f2a)"
{ [ "$(fck_dec "$O21")" = block ] && printf '%s' "$O21" | jq -r '.reason // ""' | grep -q '/checkpoint'; } \
  && ok "fck2 (1): se entrega /compact sin checkpoint reciente → block + orden de /checkpoint" \
  || bad "fck2 (1): no frenó el /compact sin checkpoint; got: $O21"
# (1b) CONTROL/contraprueba: MISMO transcript sin usage pero el asistente NO entrega /compact → none
{ f2u "compacta plz" $((FNOW-60)); f2a "ya quedó todo verde" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
[ "$(fck_dec "$(f2run f2b)")" = none ] \
  && ok "fck2 (1b): sin la línea /compact (y sin usage) → none; el block de (1) lo causa el /compact, no el contexto" \
  || bad "fck2 (1b): frenó sin una línea /compact — el block no está aislado al trigger 2"
# (2) un tramo con la FORMA de un transcript real: checkpoint COMPLETO 5m15s atrás (FUERA de 5 min), tapado
# por 8 tool_result + AskUserQuestion + la respuesta (otro tool_result), y por fin el /compact. 1 solo turno
# REAL → el checkpoint sigue dentro de la ventana por turnos; hilo escrito TRAS el checkpoint → debe PASAR.
{ f2u "ok, prepara el compact" $((FNOW-360)); f2ck $((FNOW-315)); \
  for i in 1 2 3 4 5 6 7 8; do f2tr $((FNOW-310+i*5)); done; \
  f2ask $((FNOW-260)); f2tr $((FNOW-120)); \
  f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
f2hilo $((FNOW-300))   # hilo escrito DESPUÉS del checkpoint (FNOW-300 > FNOW-315)
[ "$(fck_dec "$(f2run f2c)")" = none ] \
  && ok "fck2 (2): checkpoint tapado por tool_results + AskUserQuestion, 5m15s atrás pero dentro de 5 turnos reales → pasa" \
  || bad "fck2 (2): frenó un checkpoint reciente por turnos (lo taparon los tool_result)"
# (3) '/compact' en MEDIO de una frase (no al inicio de línea) → none
{ f2u "q es compact" $((FNOW-60)); f2a "cuando sube el contexto, corre /compact ahora para liberar" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
[ "$(fck_dec "$(f2run f2d)")" = none ] \
  && ok "fck2 (3): '/compact' en medio de una frase (no inicio de línea) → no dispara" \
  || bad "fck2 (3): disparó por una mención de /compact en medio de una frase"
# (4) checkpoint presente pero 20 turnos y 1h atrás (fuera de 5 turnos Y 5min) → block
{ f2ck $((FNOW-3600)); for i in $(seq 1 10); do f2u "t$i" $((FNOW-3000+i*100)); f2a "ok$i" $((FNOW-2990+i*100)); done; f2a "$F2CMP" $((FNOW-5)); } > "$FCKREPO/tx2.jsonl"
: > "$F2HILO"
[ "$(fck_dec "$(f2run f2e)")" = block ] \
  && ok "fck2 (4): checkpoint de hace 20 turnos y 1h (fuera de ventana) → block" \
  || bad "fck2 (4): contó un checkpoint fuera de la ventana de 5 turnos/5min"
# (5) /compact + checkpoint reciente pero hilo STALE (mtime viejo) → block (gate de frescura del hilo)
{ f2u "ya casi" $((FNOW-120)); f2ck $((FNOW-60)); f2u "ok compacta" $((FNOW-40)); f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
touch -t 202601010000 "$F2HILO"   # hilo viejo → no fresco
[ "$(fck_dec "$(f2run f2f)")" = block ] \
  && ok "fck2 (5): checkpoint reciente pero hilo STALE → block (el checkpoint no escribió el hilo)" \
  || bad "fck2 (5): pasó con el hilo stale pese al gate de frescura"
: > "$F2HILO"
# (6) /checkpoint TECLEADO por el usuario reciente + hilo fresco → none
{ f2u "ya casi" $((FNOW-120)); printf '{"type":"user","message":{"role":"user","content":"<command-name>/checkpoint</command-name>"},"timestamp":"%s"}\n' "$(f2iso $((FNOW-60)))"; f2u "ok compacta" $((FNOW-40)); f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
[ "$(fck_dec "$(f2run f2g)")" = none ] \
  && ok "fck2 (6): /checkpoint tecleado reciente + hilo fresco → pasa" \
  || bad "fck2 (6): no reconoció el /checkpoint tecleado reciente"
# (8) checkpoint DENTRO de 5 turnos reales pero FUERA de 5 min → pasa (aísla la ventana por TURNOS; un
# mutante "solo-tiempo" o maxturns=1 bloquearía). 7 turnos reales; el checkpoint 7 min atrás, 4 turnos del final.
{ for i in 1 2 3; do f2u "antes$i" $((FNOW-1200+i*100)); f2a "a$i" $((FNOW-1190+i*100)); done; \
  f2ck $((FNOW-420)); \
  for i in 1 2 3 4; do f2u "desp$i" $((FNOW-380+i*80)); f2a "d$i" $((FNOW-370+i*80)); done; \
  f2a "$F2CMP" $((FNOW-5)); } > "$FCKREPO/tx2.jsonl"
f2hilo $((FNOW-400))
[ "$(fck_dec "$(f2run f2h)")" = none ] \
  && ok "fck2 (8): checkpoint dentro de 5 turnos reales pero fuera de 5 min → pasa (aísla ventana por turnos)" \
  || bad "fck2 (8): frenó un checkpoint reciente por TURNOS (estaba fuera de tiempo)"
# (9) checkpoint FUERA de 5 turnos reales pero DENTRO de 5 min → pasa (aísla la ventana por TIEMPO; un
# mutante "solo-turnos" bloquearía). 6 turnos reales DESPUÉS del checkpoint, todos < 5 min.
{ f2ck $((FNOW-200)); \
  for i in 1 2 3 4 5 6; do f2u "t$i" $((FNOW-180+i*20)); f2a "r$i" $((FNOW-175+i*20)); done; \
  f2a "$F2CMP" $((FNOW-5)); } > "$FCKREPO/tx2.jsonl"
f2hilo $((FNOW-150))
[ "$(fck_dec "$(f2run f2i)")" = none ] \
  && ok "fck2 (9): checkpoint fuera de 5 turnos reales pero dentro de 5 min → pasa (aísla ventana por tiempo)" \
  || bad "fck2 (9): frenó un checkpoint reciente por TIEMPO (estaba fuera de 5 turnos)"
# (11) envoltorios del harness entre el checkpoint y el /compact NO gastan la ventana de turnos (igual que los
# tool_result): checkpoint 7 min atrás + 1 turno real + 9 <task-notification>/<system-reminder> + /compact → pasa.
# Contra el conteo que admite cualquier string no vacío, los 9 envoltorios empujarían el checkpoint fuera de 5
# turnos y, fuera de 5 min, bloquearían (lo verifica el conteo: con exclusión = 1 turno real, sin = 10).
{ f2u "ok prepara" $((FNOW-420)); f2ck $((FNOW-410)); \
  for i in 1 2 3 4 5 6 7 8; do f2note "<task-notification>tarea $i</task-notification>" $((FNOW-400+i*10)); done; \
  f2note "<system-reminder>ojo</system-reminder>" $((FNOW-100)); f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
f2hilo $((FNOW-390))
[ "$(fck_dec "$(f2run f2k)")" = none ] \
  && ok "fck2 (11): envoltorios del harness (task-notification/system-reminder) no cuentan como turno → pasa" \
  || bad "fck2 (11): los envoltorios del harness gastaron la ventana de turnos (como los tool_result)"
# (7) tope: con MAX_FRENOS=2, el 3er /compact-sin-checkpoint avisa sin frenar (no encierra la sesión)
{ f2u "compacta" $((FNOW-60)); f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx2.jsonl"
f2cap(){ printf '{"transcript_path":"%s","session_id":"f2cap"}' "$FCKREPO/tx2.jsonl" \
  | FORZAR_CHECKPOINT_MAX_FRENOS=2 HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/forzar-checkpoint.sh"; }
P1="$(f2cap)"; P2="$(f2cap)"; P3="$(f2cap)"
{ [ "$(fck_dec "$P1")" = block ] && [ "$(fck_dec "$P2")" = block ] && [ "$(fck_dec "$P3")" = none ] \
  && printf '%s' "$P3" | jq -r '.systemMessage // ""' | grep -q 'dejo de frenar'; } \
  && ok "fck2 (7): al tope de /compact-sin-checkpoint avisa sin frenar (no encierra la sesión)" \
  || bad "fck2 (7): el tope del trigger 2 no funcionó; got: $P1 | $P2 | $P3"
rm -rf "$FCKH"

# ── (fck3) quien lleva una sesión larga termina cada turno sin que el hook lea la sesión entera ──
# El registro empieza con una línea marcada. Los programas que usa el hook van envueltos: guardan lo que reciben (por entrada o
# como archivo; tail no, porque lo que importa es lo que entrega). f3leyo = cuántas veces llegó el principio a alguno.
mkdir -p "$FCKCFG" "$FCKREPO/.claude/memory"; printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
F3="$FCKREPO/tx3.jsonl"; F3BIN="$FCKH/bin3"; F3LOG="$FCKH/leido"; mkdir -p "$F3BIN" "$F3LOG"
for _x in jq grep awk sed cat wc head; do
  _r="$(PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin" type -P "$_x")"
  cat > "$F3BIN/$_x" <<EOF
#!/bin/bash
for a in "\$@"; do [ "\$a" = "$F3" ] && /usr/bin/head -c 200 "\$a" > "$F3LOG/\$\$.arg"; done
if [ -p /dev/stdin ] || [ -f /dev/stdin ]; then /usr/bin/tee "$F3LOG/\$\$.ent" | "$_r" "\$@"; else exec "$_r" "\$@"; fi
EOF
  chmod +x "$F3BIN/$_x"
done
f3run() { rm -f "$F3LOG"/*; printf '{"transcript_path":"%s","session_id":"%s"}' "$F3" "$1" \
  | PATH="$F3BIN:$PATH" HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/forzar-checkpoint.sh"; }
f3leyo() { grep -l 'PRINCIPIO-DEL-REGISTRO' "$F3LOG"/* 2>/dev/null | wc -l | tr -d ' '; }
f3vieja() { f2u "PRINCIPIO-DEL-REGISTRO" $((FNOW-90000)); f2ck $((FNOW-80000))   # un día de trabajo: 8 turnos y 12 000 resultados, con el contexto al 50 %
  for _i in 1 2 3 4 5 6 7 8; do f2u "turno $_i" $((FNOW-70000+_i*1000)); f2tr $((FNOW-70000+_i*1000)) | awk '{for(i=0;i<1500;i++) print}'; f3uso 500 '{"type":"text","text":"sigo"}'; done; }
f3uso() { printf '{"type":"assistant","message":{"model":"claude-opus-4-8","usage":{"input_tokens":%s},"content":[%s]}}\n' "$1" "$2"; }
f3vieja > "$FCKH/vieja"
: > "$F2HILO"
{ cat "$FCKH/vieja"; f2a "ya quedó" $((FNOW-10)); f3uso 500 '{"type":"text","text":"ya quedó"}'; } > "$F3"; o1="$(f3run f3a)"; n1="$(f3leyo)"; t1="$(ls "$F3LOG" | wc -l | tr -d ' ')"
{ [ "$(wc -l < "$F3")" -gt 12000 ] && [ "$t1" -gt 0 ] && [ -z "$o1" ] && [ "$n1" = 0 ]; } \
  && ok "fck3: terminar un turno normal en una sesión larga → calla y solo lee el final" \
  || bad "fck3: en un turno normal leyó la sesión desde el principio, o frenó; programas que lo recibieron: $n1; got: $o1"

# sin checkpoint reciente, y con un renglón cortado, como lo deja un cierre a media escritura
{ cat "$FCKH/vieja"; printf '{"type":"user","mess\n'; f2a "$F2CMP" $((FNOW-10)); } > "$F3"; o1="$(f3run f3b)"; n1="$(f3leyo)"
{ [ "$(fck_dec "$o1")" = block ] && [ "$n1" = 0 ]; } \
  && ok "fck3: /compact sin checkpoint en los últimos 5 turnos de una sesión larga → frena sin leer el principio" \
  || bad "fck3: /compact en una sesión larga: no frenó, o leyó desde el principio; programas que lo recibieron: $n1; got: $o1"

# el checkpoint quedó a 2 turnos, pero 3 000 resultados atrás: hay que retroceder hasta él, y no más
{ cat "$FCKH/vieja"; f2u "haz checkpoint" $((FNOW-2000)); f2ck $((FNOW-1900)); f2tr $((FNOW-1800)) | awk '{for(i=0;i<3000;i++) print}'; f2u "y el compact" $((FNOW-60)); f2a "$F2CMP" $((FNOW-10)); } > "$F3"
o1="$(f3run f3c)"; n1="$(f3leyo)"
{ [ "$(fck_dec "$o1")" = none ] && [ "$n1" = 0 ]; } \
  && ok "fck3: el checkpoint de hace 2 turnos vale aunque haya miles de resultados en medio, sin leer el principio" \
  || bad "fck3: no encontró el checkpoint de hace 2 turnos, o leyó desde el principio; programas que lo recibieron: $n1; got: $o1"

# varios mensajes seguidos en menos de 5 minutos: manda la hora, aunque ya sean más de 5 turnos
{ cat "$FCKH/vieja"; f2ck $((FNOW-200)); f2tr $((FNOW-195)) | awk '{for(i=0;i<600;i++) print}'; for i in 1 2 3 4 5 6; do f2u "otro $i" $((FNOW-190+i*20)); done; f2a "$F2CMP" $((FNOW-5)); } > "$F3"
f2hilo $((FNOW-150)); o1="$(f3run f3g)"; n1="$(f3leyo)"; : > "$F2HILO"
{ [ "$(fck_dec "$o1")" = none ] && [ "$n1" = 0 ]; } \
  && ok "fck3: el checkpoint de hace 3 minutos vale aunque ya haya 6 mensajes y muchos resultados después" \
  || bad "fck3: no encontró el checkpoint de hace 3 minutos, o leyó desde el principio; programas que lo recibieron: $n1; got: $o1"

# un Claude que trabaja solo casi no tiene turnos: su checkpoint de antes de compactar no cubre lo hecho después
{ cat "$FCKH/vieja"; f2u "sigue solo" $((FNOW-9000)); f2ck $((FNOW-8000)); jq -cn --arg ts "$(f2iso $((FNOW-7900)))" '{type:"user",isCompactSummary:true,message:{content:"resumen"},timestamp:$ts}'
  f2tr $((FNOW-5000)) | awk '{for(i=0;i<900;i++) print}'; f2a "$F2CMP" $((FNOW-10)); } > "$F3"
o1="$(f3run f3d)"; n1="$(f3leyo)"
{ [ "$(fck_dec "$o1")" = block ] && [ "$n1" = 0 ]; } \
  && ok "fck3: el checkpoint de antes de la última compactación no cubre un /compact nuevo → frena" \
  || bad "fck3: dio por bueno un checkpoint anterior a la última compactación, o leyó desde el principio; programas que lo recibieron: $n1; got: $o1"

# al 93 %: frena, sigue frenando y suelta con la skill, siempre desde el final
{ cat "$FCKH/vieja"; f3uso 930 '{"type":"text","text":"sigo"}'; } > "$F3"; o1="$(f3run f3e)"; n1="$(f3leyo)"; o2="$(f3run f3e)"; n1=$((n1+$(f3leyo)))
{ printf '{"type":"user","mess\n'; f3uso 931 '{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}'; } >> "$F3"; O3="$(f3run f3e)"; n1=$((n1+$(f3leyo)))
O3="$O3$(f3run f3e)"; n1=$((n1+$(f3leyo)))   # y el turno siguiente, ya con el checkpoint hecho
{ [ "$(fck_dec "$o1")" = block ] && [ "$(fck_dec "$o2")" = block ] && [ -z "$O3" ] && [ "$n1" = 0 ]; } \
  && ok "fck3: al 93 % de una sesión larga frena, insiste y suelta con el checkpoint, sin leer el principio" \
  || bad "fck3: al 93 % de una sesión larga no frenó, no soltó o leyó desde el principio; programas que lo recibieron: $n1; got: $o1 / $o2 / $O3"

# el aviso de contexto compara con la última compactación automática: la busca desde el final. Los números son de 950K con override 95
{ cat "$FCKH/vieja"; for i in 1 2 3; do tail -n +2 "$FCKH/vieja"; done; printf '%s\n' '{"type":"system","compactMetadata":{"trigger":"auto","preTokens":700000}}'; f2tr $((FNOW-900)) | awk '{for(i=0;i<9000;i++) print}'; f3uso 815000 '{"type":"text","text":"sigo"}'; } > "$F3"
printf '{"autoCompactWindow":950000,"model":"claude-opus-4-8","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"95"}}\n' > "$FCKCFG/settings.json"
rm -f "$F3LOG"/*; o1="$(printf '{"transcript_path":"%s","session_id":"f3f"}' "$F3" | PATH="$F3BIN:$PATH" HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/aviso-contexto.sh")"; n1="$(f3leyo)"
{ printf '%s' "$o1" | grep -q 'cortó en 700K' && [ "$n1" = 0 ]; } \
  && ok "fck3: el aviso de contexto dice dónde cortó la última vez sin leer la sesión desde el principio" \
  || bad "fck3: el aviso de contexto no dijo dónde cortó la última vez, o leyó desde el principio; programas que lo recibieron: $n1; got: $o1"

# la última fue manual: el corte automático de antes habla de otra configuración y no se cita
{ printf '%s\n' '{"type":"system","compactMetadata":{"trigger":"auto","preTokens":700000}}' '{"type":"system","compactMetadata":{"trigger":"manual","preTokens":500000}}'; f3uso 815000 '{"type":"text","text":"sigo"}'; } > "$F3"
o1="$(printf '{"transcript_path":"%s","session_id":"f3h"}' "$F3" | HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/aviso-contexto.sh")"
{ printf '%s' "$o1" | grep -q '883K' && ! printf '%s' "$o1" | grep -q 'cortó en'; } \
  && ok "fck3: tras un /compact manual el aviso ya no cita el corte automático de antes" \
  || bad "fck3: el aviso citó un corte automático anterior al último /compact, o no salió; got: $o1"

# una sesión que se actualiza a medio freno: su estado viejo contaba renglones; el freno empieza de nuevo y no da por hecho un checkpoint viejo
printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
{ cat "$FCKH/vieja"; f2ck $((FNOW-70000)); f3uso 930 '{"type":"text","text":"sigo"}'; } > "$F3"
F3EST="$(CLAUDE_CONFIG_DIR="$FCKCFG"; . "$HOOKS/estado-cerebro-comun.sh"; cortex_state_dir "$FCKREPO")/.forzar-checkpoint.d"; mkdir -p "$F3EST"; printf '2 1 5000\n' > "$F3EST/f3i_"   # el hook cambia por _ lo que no sea letra o número, también el salto final
o1="$(f3run f3i)"
{ [ "$(fck_dec "$o1")" = block ] && printf '%s' "$o1" | jq -r .reason | grep -q 'freno 1 de 3'; } \
  && ok "fck3: con el estado de la versión anterior a medias, frena desde el principio" \
  || bad "fck3: con el estado de la versión anterior dio el freno por atendido; got: $o1"
rm -rf "$FCKH"

# ── (fck4) el umbral del 90 %, la insistencia por turno desde el 92 % y el comportamiento con un loop activo ──
# f4stop EVENTO SESIÓN [stop_hook_active]: el fin de turno capturado de Claude Code (fixtures/eventos-claude), con este registro.
mkdir -p "$FCKCFG" "$FCKREPO/.claude/memory" "$FCKH/code/PowerScripts/macos"; printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/sound.log"\n' "$FCKH" > "$FCKH/code/PowerScripts/macos/aviso-claude.sh"; chmod +x "$FCKH/code/PowerScripts/macos/aviso-claude.sh"
mkdir -p "$FCKH/reloj"; printf '#!/usr/bin/env bash\n[ "$*" = "+%%H" ] && { echo 12; exit 0; }\nexec "%s" "$@"\n' "$FCKDATE" > "$FCKH/reloj/date"; chmod +x "$FCKH/reloj/date"   # mediodía: de noche no suena nada
f4corre() { PATH="$FCKH/reloj:$PATH" HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/$1.sh"; }
f4ev() { jq -c --arg t "$FCKREPO/tx.jsonl" --arg s "$2" --arg d "$FCKREPO" '.transcript_path=$t | .session_id=$s | .cwd=$d' "$EVENTOS/$1.json"; }
f4stop() { f4ev "$1" "$2" | jq -c --argjson a "${3:-false}" '.stop_hook_active=$a' | f4corre forzar-checkpoint; }
f4aviso() { f4ev post-tool-use "$1" | jq -c "${2:-.}" | f4corre aviso-contexto | jq -r '.hookSpecificOutput.additionalContext // empty'; }
f4sk() { printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-4-8","usage":{"input_tokens":'"$1"'},"content":[{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}]}}' >> "$FCKREPO/tx.jsonl"; }
f4pide() { printf '%s' "$1" | grep -qE 'AskUserQuestion|adelántate con /compact|/compact YA|considera /compact'; }   # ¿manda detenerse a compactar?
# con el checkpoint del 80 % hecho, el segundo freno llega al 90 %
fck_tx 850; f4stop stop f4a >/dev/null; f4sk 860; f4stop stop f4a >/dev/null; fck_add2 890 "$FCKTX"; o1="$(f4stop stop f4a)"; fck_add2 900 "$FCKTX"; o2="$(f4stop stop f4a)"
{ [ -z "$o1" ] && [ "$(fck_dec "$o2")" = block ]; } \
  && ok "fck4: al 89% calla y al 90% vuelve a pedir el checkpoint" || bad "fck4: el segundo umbral no está en 90%; got: $o1 / $o2"
fck_tx 890; o1="$(f4aviso f4b)"; fck_tx 900; o2="$(f4aviso f4b)"
{ ! printf '%s' "$o1" | grep -q RAYANDO && printf '%s' "$o2" | grep -q RAYANDO; } \
  && ok "fck4: el aviso de contexto también sube de tono al 90%" || bad "fck4: el aviso no sube de tono al 90%; got: $o1 / $o2"
# desde el 92 %: tres frenos por turno y el turno termina; el siguiente vuelve a empezar, hasta que haya checkpoint
f4turno() { local r=""; for _a in false true true true; do o="$(f4stop stop "$1" $_a)"; r="$r $(fck_dec "$o")"; done; printf '%s' "$r"; }
fck_tx 920; o1="$(f4turno f4c)"; o2="$(f4turno f4c)"; f4sk 921; O3="$(f4turno f4c)"
{ [ "$o1" = " block block block none" ] && [ "$o2" = "$o1" ] && [ "$O3" = " none none none none" ]; } \
  && ok "fck4: del 92% en adelante frena en cada turno, suelta el turno al tercer freno y calla con el checkpoint" \
  || bad "fck4: del 92% en adelante no insistió en cada turno, encerró el turno o siguió tras el checkpoint; got: $o1 /$o2 /$O3"
fck_tx 910; o1="$(f4turno f4d)"; o2="$(f4turno f4d)"; fck_add2 925 "$FCKTX"; O3="$(f4turno f4d)"
{ [ "$o1" = " block block block none" ] && [ "$o2" = " none none none none" ] && [ "$O3" = " block block block none" ]; } \
  && ok "fck4: entre 90 y 92% frena un turno y ya; al pasar de 92% sin checkpoint, vuelve" || bad "fck4: entre 90 y 92% insistió de más, o no volvió al pasar de 92%; got: $o1 /$o2 /$O3"

# con un loop activo: pide el checkpoint y que siga; ni compactar, ni preguntar, ni sonar
: > "$FCKH/sound.log"; fck_tx 930; o1="$(f4stop stop-loop f4l)"; f4sk 931; f4stop stop-loop f4l >/dev/null; fck_add2 975 "$FCKTX"; o2="$(f4stop stop-loop f4l)"; sleep 0.3
{ [ "$(fck_dec "$o1")" = block ] && printf '%s' "$o1" | jq -r .reason | grep -q 'skill=checkpoint.*SIGUE con el loop' && ! f4pide "$o1" && [ -z "$o2" ] && [ ! -s "$FCKH/sound.log" ]; } \
  && ok "fck4: loop que se auto-programa → exige el checkpoint y seguir; al 97% ya no pide compactar ni pregunta" || bad "fck4: detuvo el loop para compactar, sonó o no exigió el checkpoint; got: $o1 / $o2"

# una tarea programada no es un loop, sea recurrente (así llega también `/loop 30m`) o de una sola vez: alguien tiene que compactar
for _l in stop-loop-intervalo stop-recordatorio; do
  : > "$FCKH/sound.log"; fck_tx 930; o1="$(f4stop $_l "f4$_l")"; f4sk 931; f4stop $_l "f4$_l" >/dev/null; fck_add2 975 "$FCKTX"; o2="$(f4stop $_l "f4$_l")"; sleep 0.3
  { [ "$(fck_dec "$o1")" = block ] && ! printf '%s' "$o1" | grep -q 'SIGUE con el loop' && [ "$(fck_dec "$o2")" = block ] && f4pide "$o2" && [ "$(grep -c . "$FCKH/sound.log")" = 2 ]; } \
    && ok "fck4: $_l → frena, suena, y al 97% exige preguntar si compactan" || bad "fck4: $_l se tomó por un loop: siguió sin sonar o calló al 97%; got: $o1 / $o2 / sonó $(grep -c . "$FCKH/sound.log")"
done

# el aviso de contexto se entera del loop: por el turno anterior o porque se acaba de armar; al pararlo vuelve a lo normal
fck_tx 500; f4stop stop-loop f4e >/dev/null; fck_tx 850; o1="$(f4aviso f4e)"
f4arma() { fck_tx 500; f4aviso "$1" ".tool_name=\"${3:-ScheduleWakeup}\" | .tool_input=$2" >/dev/null; }
f4arma f4f '{"delaySeconds":3600,"reason":"prueba","prompt":"/loop responde ok","noop":false}'; fck_tx 850; o2="$(f4aviso f4f)"
f4arma f4g '{"delaySeconds":3600,"reason":"prueba","prompt":"/loop responde ok","noop":false}'; f4arma f4g '{"stop":true}'; fck_tx 850; O3="$(f4aviso f4g)"
{ printf '%s' "$o1" | grep -q 'SIGUE con el loop' && ! f4pide "$o1" && printf '%s' "$o2" | grep -q 'SIGUE con el loop' && f4pide "$O3"; } \
  && ok "fck4: el aviso de contexto con un loop activo dice checkpoint y seguir; parado el loop, lo normal" || bad "fck4: el aviso mandó detener un loop activo, o siguió creyendo que había uno; got: $o1 / $o2 / $O3"

# programar una tarea recurrente a medio turno tampoco cambia el aviso
f4arma f4k '{"cron":"*/30 * * * *","prompt":"revisa el correo","recurring":true}' CronCreate; fck_tx 850; o1="$(f4aviso f4k)"
{ f4pide "$o1" && ! printf '%s' "$o1" | grep -q 'SIGUE con el loop'; } \
  && ok "fck4: recién programada una tarea recurrente, el aviso de contexto sigue pidiendo compactar" || bad "fck4: el aviso tomó una tarea recurrente por un loop; got: $o1"

# las marcas de loop de sesiones que no volvieron se borran; la de otra sesión con su loop vivo se queda
F4L="$(CLAUDE_CONFIG_DIR="$FCKCFG"; . "$HOOKS/estado-cerebro-comun.sh"; cortex_state_dir "$FCKREPO")/.loop.d"; fck_tx 500
f4stop stop-loop f4vieja >/dev/null; f4stop stop-loop f4viva >/dev/null; _nv="$(ls "$F4L" | grep -cE '^f4(vieja|viva)')"; touch -t 202001010000 "$F4L"/f4vieja*; f4stop stop f4m >/dev/null
{ [ "$_nv" = 2 ] && [ "$(ls "$F4L" | grep -cE '^f4vieja')" = 0 ] && [ "$(ls "$F4L" | grep -cE '^f4viva')" = 1 ]; } \
  && ok "fck4: la marca de loop de una sesión abandonada se borra y la de un loop vivo se queda" || bad "fck4: se acumulan marcas de loops viejos, o borró la de uno vivo; había $_nv, quedan: $(ls "$F4L")"

# con el auto-compact apagado nadie compactaría por el loop: ahí alguien tiene que hacerlo
printf '{"autoCompactEnabled":false,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"; fck_tx 975000; o2="$(f4stop stop-loop f4i)"; O3="$(f4aviso f4i)"
printf '{"autoCompactWindow":1000,"model":"claude-opus-4-8"}\n' > "$FCKCFG/settings.json"
{ f4pide "$o2" && f4pide "$O3"; } \
  && ok "fck4: con un loop pero sin auto-compact, sí pide compactar" || bad "fck4: con un loop y sin auto-compact nadie pidió compactar; got: $o2 / $O3"

# un /compact entregado a medio loop, sin checkpoint: checkpoint y seguir, sin volver a entregarlo
{ f2u "sigue" $((FNOW-60)); f2a "$F2CMP" $((FNOW-10)); } > "$FCKREPO/tx.jsonl"; o1="$(f4stop stop-loop f4j)"
{ [ "$(fck_dec "$o1")" = block ] && printf '%s' "$o1" | jq -r .reason | grep -q 'sin volver a entregar el /compact'; } \
  && ok "fck4: /compact entregado con un loop activo → checkpoint y seguir, sin volver a entregarlo" || bad "fck4: con un loop activo pidió volver a entregar el /compact; got: $o1"
rm -rf "$FCKH"

# ── (fck5) quien cruza el umbral con el checkpoint recién hecho no lo tiene que repetir ──
# Un turno real (fixtures/registro-claude/turno-con-checkpoint.jsonl) con 950K de ventana y override 100, que corta en 917K: al 80 % invoca la skill,
# a los 46 s escribe el hilo, pregunta si compactan y cierra al 82 %, a las 23:48:28. El reloj es falso: los minutos se cuentan desde ese cierre.
mkdir -p "$FCKCFG" "$FCKREPO/.claude/memory" "$FCKH/reloj5"; F5T=1798415308; F5F="$EVENTOS/../registro-claude/turno-con-checkpoint.jsonl"
printf '{"autoCompactWindow":950000,"autoCompactEnabled":true,"model":"claude-opus-5-6","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"100"}}\n' > "$FCKCFG/settings.json"
printf '#!/usr/bin/env bash\ncase "$*" in +%%s) cat "%s/ahora" ;; +%%H) echo 23 ;; *) exec "%s" "$@" ;; esac\n' "$FCKH" "$FCKDATE" > "$FCKH/reloj5/date"; chmod +x "$FCKH/reloj5/date"
f5tx() { jq -c "${1:-.}" "$F5F" > "$FCKREPO/tx.jsonl"; }                                # el turno, con el cambio que se le pida
f5mas() { jq -c --arg t "$(f2iso $((F5T + $1 * 60)))" --argjson c "$2" 'select(input_line_number == '"${3:-24}"') | .timestamp = $t | if .message.usage then .message.usage = {input_tokens: ($c * 9170)} else . end' "$F5F" >> "$FCKREPO/tx.jsonl"; }   # f5mas <minuto> <% de contexto> [renglón del turno que se repite; 24 = la respuesta final, 1 = lo que escribió el usuario]
f5() { echo $((F5T + $2 * 60)) > "$FCKH/ahora"; f2hilo $((F5T + ${3:--26})); fck_ev "$1" | PATH="$FCKH/reloj5:$PATH" HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/forzar-checkpoint.sh"; }   # f5 <sesión> <minuto> [segundo en que se escribió el hilo]
f5dice() { [ "$(fck_dec "$1")" = block ] && printf '%s' "$1" | jq -r .reason | grep -q "$2"; }
F5SK='any(.message.content[]?; .name? == "Skill")'; F5AQ='any(.message.content[]?; .name? == "AskUserQuestion")'

f5tx; o1="$(f5 f5a 0)"; f5mas 2 83; o2="$(f5 f5a 2)"; f5tx "select($F5SK | not)"; o3="$(f5 f5b 0)"
{ [ -z "$o1$o2" ] && f5dice "$o3" 'umbral 80%.*skill=checkpoint'; } \
  && ok "fck5: quien cruza el 80 % con el checkpoint hecho en ese turno cierra sin freno, y el siguiente también; sin él, frena" || bad "fck5: pidió el checkpoint que se acababa de hacer, o no frenó a quien no lo hizo; got: $o1 / $o2 / $o3"

f5tx; o1="$(f5 f5c 0 -90)"
f5dice "$o1" 'umbral 80%' \
  && ok "fck5: invocar la skill sin escribir el hilo no cuenta → frena" || bad "fck5: dio por hecho un checkpoint que no escribió el hilo; got: $o1"

# un turno largo: el checkpoint se hizo ya pasado el 80 % y el cierre llega 12 minutos después, sin mensajes o con cinco interrupciones en medio
f5tx; f5mas 12 85; o1="$(f5 f5d 12)"; f5tx; for _m in 6 7 8 9 10; do f5mas $_m 85 1; done; f5mas 12 85; o2="$(f5 f5o 12)"
[ -z "$o1$o2" ] \
  && ok "fck5: el checkpoint hecho ya pasado el 80 % vale aunque el turno siga 12 minutos o lo interrumpan cinco veces" || bad "fck5: pidió otra vez el checkpoint hecho en ese turno largo; got: $o1 / $o2"

# el mismo turno, con el checkpoint hecho al 62 %; tres horas de trabajo sin mensajes después, cruza el 80 %
F5B='if .message.usage then .message.usage.cache_read_input_tokens -= 165000 else . end'
f5tx "$F5B"; f5mas 180 82; o1="$(f5 f5p 180)"
f5dice "$o1" 'umbral 80%' \
  && ok "fck5: el checkpoint hecho al 62 % hace tres horas no vale al cruzar el 80 %, aunque nadie haya escrito en medio → frena" || bad "fck5: el checkpoint del 62 % valió horas después al 80 %; got: $o1"

f5tx; jq -c . "$EVENTOS/../registro-claude/compactacion.json" >> "$FCKREPO/tx.jsonl"; f5mas 3 82; o1="$(f5 f5e 3)"
f5dice "$o1" 'umbral 80%' \
  && ok "fck5: un checkpoint de antes de la última compactación no cuenta → frena" || bad "fck5: contó un checkpoint anterior a la compactación; got: $o1"

# el usuario tarda 20 minutos en contestar si compactan y, al entregarle el /compact, el contexto ya cruzó el umbral. f5tarda <sesión> <tokens que se
# suman al turno> <% al volver>: el cierre del turno, la respuesta del usuario y la de Claude
f5tarda() { f5tx "select($F5AQ | not) | if .message.usage then .message.usage.cache_read_input_tokens += $2 else . end"; f5 "$1" 0; f5mas 20 "$3" 1; f5mas 21 "$3"; }
f5entrega() { f2a "$F2CMP" $((F5T + $1 * 60)) >> "$FCKREPO/tx.jsonl"; }
o0="$(f5tarda f5w -27000 81)"; f5entrega 21; o1="$(f5 f5w 21)"; o0="$o0$(f5tarda f5x -27000 81)"; o2="$(f5 f5x 21)"
o0="$o0$(f5tarda f5y 130000 98)"; O3="$(f5 f5y 21)"; f5entrega 22; O4="$(f5 f5y 22)"; o0="$o0$(f5tarda f5z 130000 98)"; f5entrega 21; O5="$(f5 f5z 21)"
{ [ -z "$o0$o1$O4$O5" ] && f5dice "$o2" 'umbral 80%' && f5dice "$O3" 'umbral 97%'; } \
  && ok "fck5: con el /compact entregado y su checkpoint hecho al 77 %, cruzar el 80 % o el 97 % no frena; sin entregarlo, sí" || bad "fck5: frenó a quien ya entregaba el /compact, o no frenó a quien no; got: $o0 / $o1 / $o2 / $O3 / $O4 / $O5"

# un Claude que trabaja solo no tiene turnos de usuario: el checkpoint del 80 % no vale horas después, al 90 %
f5tx; f5 f5g 0 >/dev/null; f5mas 180 90; o1="$(f5 f5g 180)"; f5tx; f5mas 3 90; o2="$(f5 f5h 3)"
f5tx 'if .message.usage then .message.usage.cache_read_input_tokens += 95000 else . end'; f5mas 30 91; o3="$(f5 f5i 30)"
{ f5dice "$o1" 'umbral 90%' && [ -z "$o2$o3" ]; } \
  && ok "fck5: al 90 % vuelve a pedirlo si el del 80 % quedó atrás; si se hizo hace menos de 5 minutos, o ya al 90 %, no" || bad "fck5: el checkpoint del 80 % valió horas después al 90 %, o pidió uno recién hecho; got: $o1 / $o2 / $o3"

# al 97 % falta la pregunta: se pide sola, y con ella basta
F5M='if .message.usage then .message.usage.cache_read_input_tokens += 160000 else . end'
f5tx "$F5M | select($F5AQ | not)"; o1="$(f5 f5j 0)"; f5mas 1 98 20; o2="$(f5 f5j 1)"; f5tx "$F5M"; o3="$(f5 f5k 0)"
{ f5dice "$o1" 'umbral 97%.*AskUserQuestion' && ! printf '%s' "$o1" | grep -q 'skill=checkpoint' && [ -z "$o2$o3" ]; } \
  && ok "fck5: al 97 % con el checkpoint recién hecho pide solo la pregunta de compactar, y con ella deja pasar" || bad "fck5: al 97 % pidió otra vez el checkpoint, no exigió la pregunta o no se conformó con ella; got: $o1 / $o2 / $o3"

# el aviso a media tarea, con el mismo criterio
f5av() { echo $((F5T + $2 * 60)) > "$FCKH/ahora"; f2hilo $((F5T - 26)); f4ev post-tool-use "$1" | PATH="$FCKH/reloj5:$PATH" HOME="$FCKH" CLAUDE_CONFIG_DIR="$FCKCFG" CLAUDE_PROJECT_DIR="$FCKREPO" bash "$HOOKS/aviso-contexto.sh" | jq -r '.hookSpecificOutput.additionalContext // empty'; }   # f5av <sesión> <minuto>
f5tx; f5mas 3 90; o1="$(f5av f5l 3)"; f5tx "select($F5SK | not)"; f5mas 3 90; o2="$(f5av f5m 3)"; f5tx; f5mas 180 90; O3="$(f5av f5n 180)"
{ [ -z "$o1" ] && printf '%s' "$o2" | grep -q 'CORRE /checkpoint' && printf '%s' "$O3" | grep -q 'CORRE /checkpoint'; } \
  && ok "fck5: al cruzar el 90 % a media tarea, el aviso no pide el checkpoint hecho hace 3 minutos; sin él, o si ya pasaron 3 horas, sí" || bad "fck5: el aviso pidió el checkpoint recién hecho, o calló cuando hacía falta; got: $o1 / $o2 / $O3"

f5tx "$F5B"; f5mas 3 80; o1="$(f5av f5q 3)"; f5tx "$F5B"; f5mas 180 80; o2="$(f5av f5r 180)"
{ [ -z "$o1" ] && printf '%s' "$o2" | grep -q 'Haz /checkpoint'; } \
  && ok "fck5: al cruzar el 80 %, el aviso pide el checkpoint si el último es de hace tres horas, al 62 %; si es de hace 3 minutos, no" || bad "fck5: al 80 % el aviso calló con un checkpoint viejo, o pidió el recién hecho; got: $o1 / $o2"

# las dos perillas, cada una donde manda: los minutos al cruzar un umbral, los turnos al entregar un /compact
f5tx "$F5B"; f5mas 3 82; o1="$(f5 f5s 3)"; o2="$(FORZAR_CHECKPOINT_RECIENTE_MINUTOS=2 f5 f5t 3)"
f5tx "$F5B"; f5mas 14 70 1; f5mas 15 70 1; f2a "$F2CMP" $((F5T + 900)) >> "$FCKREPO/tx.jsonl"; O3="$(f5 f5u 15)"; O4="$(FORZAR_CHECKPOINT_RECIENTE_TURNOS=2 f5 f5v 15)"
{ [ -z "$o1$O3" ] && f5dice "$o2" 'umbral 80%' && f5dice "$O4" '/compact'; } \
  && ok "fck5: quien acorta los minutos o los turnos en su configuración recibe el freno antes" || bad "fck5: cambiar los minutos o los turnos no cambió nada, o el valor de fábrica es otro; got: $o1 / $o2 / $O3 / $O4"
rm -rf "$FCKH"
