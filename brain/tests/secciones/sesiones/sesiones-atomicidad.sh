BINRM="$SCRIPT_DIR/../bin"                           

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (sm) session-maquinaria: atomicidad, modo, slug normalizado, techo de tamaño, alias =="
SMFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-sessmaq.XXXXXX")"
SMHOME="$SMFIX/home"
SMPROJ="$SMHOME/.claude/projects"
mkdir -p "$SMPROJ"
SMLIB="$BINRM/session-lib.js"
SMSLUG() { HOME="$SMHOME" node -e 'process.stdout.write(require(process.argv[1]).slugForRepo(process.argv[2]))' "$SMLIB" "$1"; }

# ── sm1: NORMALIZACIÓN del slug — barra final, ruta relativa y prefijo symlink dan UN SOLO slug,
#         y es el MISMO que derivaría el harness de su process.cwd(). Antes cada forma daba otro slug
#         y el transcript aterrizaba en un dir fantasma que `--resume` nunca mira.
SMD="$SMFIX/destino con espacio"; mkdir -p "$SMD"
sm_a="$(SMSLUG "$SMD")"; sm_b="$(SMSLUG "$SMD/")"; sm_c="$(cd "$SMFIX" && SMSLUG "./destino con espacio")"
sm_h="$(cd "$SMD" && node -e 'process.stdout.write(process.cwd().replace(/[^a-zA-Z0-9]/g,"-"))')"
{ [ "$sm_a" = "$sm_b" ] && [ "$sm_a" = "$sm_c" ] && [ "$sm_a" = "$sm_h" ]; } \
  && ok "sm1 slug: barra final / relativa / física convergen al slug que usa el harness" \
  || bad "sm1 slug: divergen (sin barra=$sm_a conBarra=$sm_b relativa=$sm_c harness=$sm_h)"
# una ruta estilo Windows en una máquina POSIX no puede resolverse → debe FALLAR, no inventar un slug
# (en Windows sí es resoluble, así que ahí la exigencia no aplica)
smw="$(HOME="$SMHOME" node -e 'try{require(process.argv[1]).slugForRepo("C:\\Users\\u\\x");console.log("no-fallo")}catch(e){console.log("fallo")}' "$SMLIB")"
{ [ "$smw" = "fallo" ] || [ "$(node -e 'console.log(process.platform)')" = "win32" ]; } \
  && ok "sm1 slug: una ruta que no se puede resolver falla explícito (sin slug fantasma)" \
  || bad "sm1 slug: aceptó una ruta irresoluble y fabricó un slug"

# ── sm2: ATOMICIDAD + MODO — el destino se publica con rename (nunca truncado) y hereda el modo del
#         origen (600), no el del umask (644). Y la última línea TRUNCADA de una sesión viva sobrevive.
SMS="$SMFIX/src"; SMT="$SMFIX/dst"; mkdir -p "$SMS" "$SMT"
sms="$(SMSLUG "$SMS")"; smt="$(SMSLUG "$SMT")"; mkdir -p "$SMPROJ/$sms" "$SMPROJ/$smt"
SMID="ee550000-0000-0000-0000-000000000001"
{ printf '{"type":"user","cwd":"%s","gitBranch":"vieja"}\n' "$(cd "$SMS" && pwd -P)"
  printf '{"type":"assistant","uuid":"z","cwd":"%s","message":{"role":"assist' "$(cd "$SMS" && pwd -P)"; } \
  > "$SMPROJ/$sms/$SMID.jsonl"
chmod 600 "$SMPROJ/$sms/$SMID.jsonl"
: > "$SMPROJ/$smt/$SMID.jsonl.part.99"   # resto de un intento que murió a media escritura
HOME="$SMHOME" node "$BINRM/session-move.js" "$SMID" --to-cwd "$SMT" >/dev/null 2>&1
smmode="$(node -e 'console.log((require("fs").statSync(process.argv[1]).mode & 0o777).toString(8))' "$SMPROJ/$smt/$SMID.jsonl" 2>/dev/null || echo none)"
[ "$smmode" = "600" ] \
  && ok "sm2 modo: el .jsonl movido conserva el 600 del origen (no el 644 del umask)" \
  || bad "sm2 modo: quedó en $smmode (el resto del slug está en 600)"
[ "$(grep -c 'role":"assist$' "$SMPROJ/$smt/$SMID.jsonl" 2>/dev/null || echo 0)" -eq 1 ] \
  && ok "sm2 tolerancia: la última línea TRUNCADA viajó verbatim (no aborta ni se corrompe)" \
  || bad "sm2 tolerancia: se perdió/alteró la última línea truncada"
[ "$(ls "$SMPROJ/$smt")" = "$SMID.jsonl" ] \
  && ok "sm2 atomicidad: el resto de un intento muerto no frena el reintento y queda barrido" \
  || bad "sm2 atomicidad: el destino no quedó solo con el transcript: $(ls "$SMPROJ/$smt" | tr '\n' ' ')"

# ── sm3: destino INEXISTENTE — el slug saldría de una ruta que el harness nunca tendrá como cwd, así
#         que se ABORTA sin tocar el origen (con --allow-missing-cwd se permite a propósito).
SMID3="ee550000-0000-0000-0000-000000000003"
printf '{"type":"user","cwd":"x"}\n' > "$SMPROJ/$sms/$SMID3.jsonl"
smo="$(HOME="$SMHOME" node "$BINRM/session-move.js" "$SMID3" --to-cwd "$SMFIX/no-existe" 2>&1)"
{ printf '%s' "$smo" | grep -q '"ok":false' && [ -f "$SMPROJ/$sms/$SMID3.jsonl" ]; } \
  && ok "sm3 slug fantasma: aborta si el destino no existe y deja el origen intacto" \
  || bad "sm3 slug fantasma: no abortó ante un destino inexistente"
HOME="$SMHOME" node "$BINRM/session-move.js" "$SMID3" --to-cwd "$SMFIX/no-existe" --allow-missing-cwd >/dev/null 2>&1
{ [ ! -f "$SMPROJ/$sms/$SMID3.jsonl" ] && [ -f "$SMPROJ/$(SMSLUG "$SMFIX/no-existe")/$SMID3.jsonl" ]; } \
  && ok "sm3 slug fantasma: con --allow-missing-cwd sí se mueve a propósito" \
  || bad "sm3 slug fantasma: --allow-missing-cwd no movió la sesión"

# ── sm4: TECHO de ~512 MiB — el camino de TEXTO explica el motivo en vez de reventar en V8, y el
#         camino de streaming sí puede con un archivo por encima del techo (transcript real de 457 MB).
SMBIG="$SMFIX/big.jsonl"
node -e 'const fs=require("fs");const fd=fs.openSync(process.argv[1],"w");fs.ftruncateSync(fd,600*1024*1024);fs.closeSync(fd);' "$SMBIG"
[ "$(node -e 'try{require(process.argv[1]).readTranscriptText(process.argv[2]);console.log("no")}catch(e){console.log(/techo de un string/.test(e.message)?"si":"no")}' "$SMLIB" "$SMBIG")" = "si" ] \
  && ok "sm4 techo: readTranscriptText falla temprano DICIENDO que el archivo no cabe en un string" \
  || bad "sm4 techo: un transcript sobre el techo no produce un mensaje explicativo"
[ "$(node -e 'console.log(require(process.argv[1]).scanTranscriptFile(process.argv[2]).bytes)' "$SMLIB" "$SMBIG")" = "$((600*1024*1024))" ] \
  && ok "sm4 techo: el barrido en streaming SÍ puede con un archivo sobre el techo" \
  || bad "sm4 techo: el barrido en streaming también topa con el techo"
rm -f "$SMBIG"

# ── sm5: writeAlias — un JSON de alias ILEGIBLE no se degrada a {} (eso borraba TODOS los alias):
#         se respalda, se avisa, y la escritura es atómica.
mkdir -p "$SMHOME/.claude"
printf '{"a":"uno","b":"dos"}\n' > "$SMHOME/.claude/sesiones-alias.json"
HOME="$SMHOME" node -e 'require(process.argv[1]).writeAlias("c","tres")' "$SMLIB" 2>/dev/null
[ "$(HOME="$SMHOME" node -e 'console.log(Object.keys(require(process.argv[1]).sessionAliases()).sort().join(","))' "$SMLIB")" = "a,b,c" ] \
  && ok "sm5 alias: el merge normal conserva los alias previos" || bad "sm5 alias: el merge perdió alias"
printf '{"a":"uno","b":"do' > "$SMHOME/.claude/sesiones-alias.json"
HOME="$SMHOME" node -e 'require(process.argv[1]).writeAlias("zzz","nuevo")' "$SMLIB" 2>/dev/null
{ grep -q '"a":"uno"' "$SMHOME/.claude"/sesiones-alias.json.ilegible.* 2>/dev/null \
    && [ "$(HOME="$SMHOME" node -e 'console.log(require(process.argv[1]).sessionAliases().zzz||"")' "$SMLIB")" = "nuevo" ]; } \
  && ok "sm5 alias: un JSON ilegible se RESPALDA antes de pisarlo (no se pierde en silencio)" \
  || bad "sm5 alias: un JSON ilegible se pisó sin respaldo"

# ── sm6 · LOCK del mapa de alias. `sesiones-alias.json` lo comparten TODOS los masters de la máquina y
#         escribirlo es read-modify-write: la escritura atómica evita un archivo a medias, no que dos
#         escritores se borren las claves — en silencio y sin que nada lo asevere. Con una mudanza y un
#         `databases-master` vivos a la vez, el riesgo es real y ASIMÉTRICO (pierde quien no
#         está mirando). Se prueba CONTRA LA FALLA: con el lock tomado, escribir debe NEGARSE.
SM6="$SMFIX/alias-lock/.claude"
mkdir -p "$SM6"
sm6(){ env CLAUDE_CONFIG_DIR="$SM6" node -e "$1" "$SMLIB"; }
# varios masters escribiendo A LA VEZ: ninguna clave se pierde
for _w in 1 2 3 4 5 6; do SM6W="$_w" sm6 'const l=require(process.argv[1]);for(let i=0;i<8;i++)l.writeAlias("m"+process.env.SM6W+"-"+i,"x",{intentos:2000,esperaMs:5})' >/dev/null 2>&1 & done; wait
n="$(sm6 'process.stdout.write(String(Object.keys(require(process.argv[1]).sessionAliases()).length))')"
[ "$n" = 48 ] && ok "sm6 alias-lock: 6 procesos escribiendo a la vez conservan las 48 claves" || bad "sm6 alias-lock: escrituras simultáneas perdieron claves (quedaron $n de 48)"
# con el lock ajeno tomado, writeAlias se niega (1 intento, para no esperar los ~20 s del default) y no toca ni el mapa ni el lock
antes="$(cat "$SM6/sesiones-alias.json")"; mkdir "$SM6/sesiones-alias.json.lock"
r="$(sm6 'const l=require(process.argv[1]);process.stdout.write(String(l.writeAlias("ccc","tres-master",{intentos:1,esperaMs:1})))' 2>/dev/null)"
{ [ "$r" = false ] && [ "$(cat "$SM6/sesiones-alias.json")" = "$antes" ] && [ -d "$SM6/sesiones-alias.json.lock" ]; } \
  && ok "sm6 alias-lock: con el lock de otro master tomado no escribe, y lo dice con false" \
  || bad "sm6 alias-lock: con el lock ajeno tomado escribió o se lo robó (devolvió '$r')"
# un lock HUÉRFANO de un crash no puede bloquear el mapa para siempre: se recicla a los 5 min
touch -t "$(date -d '-10 min' '+%Y%m%d%H%M' 2>/dev/null || date -v-10M '+%Y%m%d%H%M')" "$SM6/sesiones-alias.json.lock"
sm6 'require(process.argv[1]).writeAlias("ddd","cuatro-master")' >/dev/null 2>&1
sm6 'process.stdout.write(JSON.stringify(require(process.argv[1]).sessionAliases()))' | grep -q 'cuatro-master' \
  && ok "sm6 alias-lock: el lock HUÉRFANO (>5m) se recicla (un crash no deja el mapa bloqueado)" \
  || bad "sm6 alias-lock: un lock huérfano bloquea el mapa para siempre"

rm -rf "$SMFIX"
