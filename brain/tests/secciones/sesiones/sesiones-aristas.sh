BINRM="$SCRIPT_DIR/../bin"                           

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (si) session-infra: aristas §9 del skill (tie-break/freshness/masters.json-hand-maintained/prune-backups) =="
SIFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-sessinfra.XXXXXX")"
SIHOME="$SIFIX/home"
SIPROJ="$SIHOME/.claude/projects"
mkdir -p "$SIPROJ"
LIB="$BINRM/session-lib.js"

# ── s1: findSession TIE-BREAK determinista + collisions. Con ts Y bytes EMPATADOS a propósito
#        (ambas copias son `{"type":"user"}\n`, sin `timestamp`), el desempate real cae en el TERCER
#        criterio (mtimeMs). Este caso por sí solo NO distingue el algoritmo nuevo (ts→bytes→mtime→slug)
#        del viejo (solo mtime→slug) — para eso están s1b/s1c, que sí empatan ts o bytes a propósito y
#        dejan un mtime CONTRARIO al resultado esperado.
SID1="aa110000-0000-0000-0000-000000000001"
mkdir -p "$SIPROJ/-slug-a-vieja" "$SIPROJ/-slug-b-nueva"
printf '{"type":"user"}\n' > "$SIPROJ/-slug-a-vieja/$SID1.jsonl"
printf '{"type":"user"}\n' > "$SIPROJ/-slug-b-nueva/$SID1.jsonl"
node -e 'const fs=require("fs");fs.utimesSync(process.argv[1],new Date("2026-08-01"),new Date("2026-08-01"));fs.utimesSync(process.argv[2],new Date("2026-08-08"),new Date("2026-08-08"));' \
  "$SIPROJ/-slug-a-vieja/$SID1.jsonl" "$SIPROJ/-slug-b-nueva/$SID1.jsonl"
r1="$(HOME="$SIHOME" node -e 'const r=require(process.argv[1]).findSession(process.argv[2]);process.stdout.write(r.slug+"|"+r.collisions.length)' "$LIB" "$SID1")"
r2="$(HOME="$SIHOME" node -e 'const r=require(process.argv[1]).findSession(process.argv[2]);process.stdout.write(r.slug+"|"+r.collisions.length)' "$LIB" "$SID1")"
{ [ "$r1" = "-slug-b-nueva|1" ] && [ "$r1" = "$r2" ]; } \
  && ok "s1 tie-break: con ts/bytes empatados, findSession decide por mtimeMs DETERMINISTA y reporta la colisión" \
  || bad "s1 tie-break: no determinista o sin colisión (r1=$r1 r2=$r2)"

# ── s1b: ts MANDA sobre un mtime más fresco — el caso real que motivó el fix (vuelta 3, #9 abajo).
#         Copia MUERTA = un respaldo viejo restaurado HOY (mtime fresco, ts viejo); copia VIVA = ts más
#         reciente pero mtime más viejo (no se ha tocado desde que se escribió). El algoritmo correcto
#         (ts primero) debe elegir la VIVA aunque su mtime pierda contra la muerta.
SID1B="aa110000-0000-0000-0000-000000000011"
mkdir -p "$SIPROJ/-slug-muerta-restaurada" "$SIPROJ/-slug-viva"
printf '{"type":"user","timestamp":"2026-01-01T00:00:00.000Z"}\n' > "$SIPROJ/-slug-muerta-restaurada/$SID1B.jsonl"
printf '{"type":"user","timestamp":"2026-09-01T00:00:00.000Z"}\n' > "$SIPROJ/-slug-viva/$SID1B.jsonl"
node -e 'const fs=require("fs");fs.utimesSync(process.argv[1],new Date(),new Date());fs.utimesSync(process.argv[2],new Date("2026-08-01"),new Date("2026-08-01"));' \
  "$SIPROJ/-slug-muerta-restaurada/$SID1B.jsonl" "$SIPROJ/-slug-viva/$SID1B.jsonl"
r1b="$(HOME="$SIHOME" node -e 'process.stdout.write(require(process.argv[1]).findSession(process.argv[2]).slug)' "$LIB" "$SID1B")"
[ "$r1b" = "-slug-viva" ] \
  && ok "s1b tie-break: el ts más reciente gana aunque el mtime de la copia MUERTA sea de HOY (restaurada)" \
  || bad "s1b tie-break: ganó la copia MUERTA por mtime más fresco (r1b=$r1b, esperado -slug-viva)"

# ── s1c: ts EMPATADO → decide bytes, no mtime. La copia CHICA tiene el mtime más fresco a propósito;
#         la GRANDE (más bytes) debe ganar porque el ts de ambas es idéntico.
SID1C="aa110000-0000-0000-0000-000000000012"
mkdir -p "$SIPROJ/-slug-chica" "$SIPROJ/-slug-grande"
printf '{"type":"user","timestamp":"2026-05-05T00:00:00.000Z"}\n' > "$SIPROJ/-slug-chica/$SID1C.jsonl"
printf '{"type":"user","timestamp":"2026-05-05T00:00:00.000Z","relleno":"%s"}\n' "$(printf 'X%.0s' $(seq 1 200))" > "$SIPROJ/-slug-grande/$SID1C.jsonl"
node -e 'const fs=require("fs");fs.utimesSync(process.argv[1],new Date(),new Date());fs.utimesSync(process.argv[2],new Date("2026-01-01"),new Date("2026-01-01"));' \
  "$SIPROJ/-slug-chica/$SID1C.jsonl" "$SIPROJ/-slug-grande/$SID1C.jsonl"
r1c="$(HOME="$SIHOME" node -e 'process.stdout.write(require(process.argv[1]).findSession(process.argv[2]).slug)' "$LIB" "$SID1C")"
[ "$r1c" = "-slug-grande" ] \
  && ok "s1c tie-break: con ts empatado gana la copia de MÁS bytes, aunque la chica tenga mtime más fresco" \
  || bad "s1c tie-break: ganó la copia CHICA por mtime más fresco (r1c=$r1c, esperado -slug-grande)"

# ── s2: session-import FRESHNESS GATE — --force NO regresa una sesión más viva; --force-stale sí ──
SREPO="$SIHOME/code/proj-s2"; mkdir -p "$SREPO"
S2REAL="$(cd "$SREPO" && pwd -P)"
S2SLUG="$(printf '%s' "$S2REAL" | sed 's/[^a-zA-Z0-9]/-/g')"
SDRIVE="$SIFIX/drive-s2"; mkdir -p "$SDRIVE" "$SIPROJ/$S2SLUG"
SID2="bb220000-0000-0000-0000-000000000002"
# local dest = FRESCO (3 líneas, timestamps 08-08)
printf '{"type":"user","cwd":"%s","timestamp":"2026-08-08T00:00:00.000Z"}\n{"type":"assistant","cwd":"%s","timestamp":"2026-08-08T00:01:00.000Z"}\n{"type":"user","cwd":"%s","timestamp":"2026-08-08T00:02:00.000Z"}\n' \
  "$S2REAL" "$S2REAL" "$S2REAL" > "$SIPROJ/$S2SLUG/$SID2.jsonl"
# .gz entrante = VIEJO (2 líneas, timestamps 08-01)
node -e 'const z=require("zlib"),fs=require("fs");const c=`{"type":"user","cwd":"/old","timestamp":"2026-08-01T00:00:00.000Z"}\n{"type":"assistant","cwd":"/old","timestamp":"2026-08-01T00:01:00.000Z"}\n`;fs.writeFileSync(process.argv[1],z.gzipSync(Buffer.from(c)));' "$SDRIVE/$SID2.jsonl.gz"
o2="$(HOME="$SIHOME" node "$BINRM/session-import.js" --repo "$SREPO" --sessions-dir "$SDRIVE" --only "$SID2" --force 2>&1)"
lc="$(grep -c . "$SIPROJ/$S2SLUG/$SID2.jsonl")"
{ printf '%s' "$o2" | grep -qi 'más fresco' && [ "$lc" -eq 3 ]; } \
  && ok "s2 freshness: --force NO regresa la sesión viva (salta 'local más fresco', dest intacto=3)" \
  || bad "s2 freshness: --force pisó o no reportó (lc=$lc)"
HOME="$SIHOME" node "$BINRM/session-import.js" --repo "$SREPO" --sessions-dir "$SDRIVE" --only "$SID2" --force-stale >/dev/null 2>&1
lc2="$(grep -c . "$SIPROJ/$S2SLUG/$SID2.jsonl")"
{ [ "$lc2" -eq 2 ] && grep -q "\"cwd\":\"$S2REAL\"" "$SIPROJ/$S2SLUG/$SID2.jsonl"; } \
  && ok "s2 freshness: --force-stale SÍ pisa a propósito (dest=2 líneas, cwd reescrito)" \
  || bad "s2 freshness: --force-stale no pisó (lc2=$lc2)"

# mismo timestamp, pero la local trae un renglón más (un rename se escribe SIN timestamp) → tampoco se pisa
SID2B="bb220000-0000-0000-0000-000000000003"; _l='{"type":"user","cwd":"/o","timestamp":"2026-08-01T00:00:00.000Z"}'
printf '%s\n' "$_l" | gzip > "$SDRIVE/$SID2B.jsonl.gz"
printf '%s\n{"type":"custom-title","customTitle":"renombrada"}\n' "$_l" > "$SIPROJ/$S2SLUG/$SID2B.jsonl"
HOME="$SIHOME" node "$BINRM/session-import.js" --repo "$SREPO" --sessions-dir "$SDRIVE" --only "$SID2B" --force >/dev/null 2>&1
grep -q renombrada "$SIPROJ/$S2SLUG/$SID2B.jsonl" \
  && ok "s2 freshness: con el mismo timestamp, --force no borra los renglones que solo tiene la copia local" \
  || bad "s2 freshness: --force borró el rename local con el timestamp empatado"

# ── s4: session-move PODA ~/.claude/session-move-backups (conserva KEEP recientes; .bak no crecen sin fin) ──
S4OLD="$SIHOME/code/s4old"; S4NEW="$SIHOME/code/s4new"; mkdir -p "$S4OLD" "$S4NEW"
S4SLUG="$(cd "$S4OLD" && pwd -P | sed 's/[^a-zA-Z0-9]/-/g')"
SID4="dd440000-0000-0000-0000-000000000004"
mkdir -p "$SIPROJ/$S4SLUG"
printf '{"type":"user","cwd":"%s"}\n' "$S4OLD" > "$SIPROJ/$S4SLUG/$SID4.jsonl"
BKDIR="$SIHOME/.claude/session-move-backups"; mkdir -p "$BKDIR"
node -e 'const fs=require("fs"),p=require("path");const d=process.argv[1];for(let i=1;i<=12;i++){const f=p.join(d,"old."+i+".jsonl.bak");fs.writeFileSync(f,"x");const t=new Date(2026,0,i);fs.utimesSync(f,t,t);}' "$BKDIR"
HOME="$SIHOME" CLAUDE_SESSION_MOVE_BACKUPS_KEEP=5 node "$BINRM/session-move.js" "$SID4" --to-cwd "$S4NEW" >/dev/null 2>&1
cnt="$(find "$BKDIR" -name '*.jsonl.bak' | wc -l | tr -d ' ')"
{ [ "$cnt" -eq 5 ] && [ -n "$(ls "$BKDIR/$SID4".*.jsonl.bak 2>/dev/null)" ] && [ -f "$BKDIR/old.12.jsonl.bak" ] && [ -f "$BKDIR/old.9.jsonl.bak" ]; } \
  && ok "s4 prune: session-move deja los 5 respaldos MÁS RECIENTES, el de este move incluido" \
  || bad "s4 prune: no quedaron los 5 respaldos más recientes (quedaron $cnt: $(ls "$BKDIR" | tr '\n' ' '))"

# ── s6: H5 — cwdLines es el invariante que DISCRIMINA una corrupción de CONTENIDO que la cardinalidad
#         (nº de renglones) sola no ve. rewriteTranscriptStream cuenta, DEL ORIGEN, los renglones con un
#         `cwd` de primer nivel; scanTranscriptFile mide lo MISMO en el destino ya escrito.
S6SRC="$SIFIX/s6-src.jsonl"
printf '{"type":"user","cwd":"/a"}\n{"type":"assistant","cwd":"/a"}\n{"type":"user","no_cwd_here":1}\n' > "$S6SRC"
S6DST="$SIFIX/s6-dst.jsonl"
node -e '
  const lib=require(process.argv[1]), fs=require("fs");
  lib.rewriteTranscriptStream(fs.createReadStream(process.argv[2]), process.argv[3], {toCwd:"/b"})
    .then(r=>{ fs.writeFileSync(process.argv[4], JSON.stringify(r)); })
    .catch(e=>{ console.error(e); process.exit(1); });
' "$LIB" "$S6SRC" "$S6DST" "$S6DST.meta.json"
r_cwdlines="$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).cwdLines)' "$S6DST.meta.json")"
[ "$r_cwdlines" -eq 2 ] \
  && ok "s6 cwdLines: rewriteTranscriptStream cuenta 2 renglones con cwd del ORIGEN (de 3 renglones totales)" \
  || bad "s6 cwdLines: r.cwdLines=$r_cwdlines, esperaba 2"
# CONTRA LA FALLA: corrompo el DESTINO ya escrito quitándole el 'cwd' a un renglón, SIN cambiar el
# número de renglones — el modo de falla exacto que un candado solo-por-cardinalidad no vería.
node -e '
  const fs=require("fs");
  const lines=fs.readFileSync(process.argv[1],"utf8").split("\n");
  const o=JSON.parse(lines[0]); delete o.cwd; lines[0]=JSON.stringify(o);
  fs.writeFileSync(process.argv[1], lines.join("\n"));
' "$S6DST"
check_lines="$(node -e 'console.log(require(process.argv[1]).scanTranscriptFile(process.argv[2]).lines)' "$LIB" "$S6DST")"
check_cwdlines="$(node -e 'console.log(require(process.argv[1]).scanTranscriptFile(process.argv[2]).cwdLines)' "$LIB" "$S6DST")"
{ [ "$check_lines" -eq 3 ] && [ "$check_cwdlines" -eq 1 ]; } \
  && ok "s6 cwdLines CONTRA LA FALLA: la corrupción preserva 'lines' (3=3, invisible por cardinalidad) pero cambia 'cwdLines' (2→1, detectada)" \
  || bad "s6 cwdLines: no se reprodujo el escenario (lines=$check_lines cwdLines=$check_cwdlines)"
# CONVERSIÓN a comportamiento (FAULT-INJECTION): el guard de cwdLines evita PUBLICAR un transcript
# corrompido (pérdida de datos) y solo dispara ante una REGRESIÓN de transformLine (output corrupto, no
# un input corrupto). Se INYECTA el bug: una copia de session-lib.js donde transformLine BORRA el `cwd` en
# vez de reescribirlo → el destino escrito pierde renglones-con-cwd que el origen sí tenía (sin cambiar el
# nº de líneas) → el move DEBE abortar y no tocar nada. Control con la lib SANA: el mismo move sí publica.
S6M="$SIFIX/fault"; mkdir -p "$S6M/bin"
cp "$BINRM/session-move.js" "$S6M/bin/session-move.js"
sed 's/o\.cwd = toCwd;/delete o.cwd;/' "$LIB" > "$S6M/bin/session-lib.js"   # lib ROTA: transformLine borra el cwd
S6H="$S6M/home"; mkdir -p "$S6H/code/src" "$S6H/code/dst" "$S6H/.claude/projects"
S6SR="$(cd "$S6H/code/src" && pwd -P)"; S6DR="$(cd "$S6H/code/dst" && pwd -P)"
S6OS="$(printf '%s' "$S6SR" | sed 's/[^a-zA-Z0-9]/-/g')"; S6NS="$(printf '%s' "$S6DR" | sed 's/[^a-zA-Z0-9]/-/g')"
mkdir -p "$S6H/.claude/projects/$S6OS" "$S6H/.claude/projects/$S6NS"
S6ID="fa010000-0000-0000-0000-000000000006"; S6SRCJ="$S6H/.claude/projects/$S6OS/$S6ID.jsonl"
printf '{"type":"user","cwd":"%s"}\n{"type":"assistant","cwd":"%s"}\n{"type":"user","x":1}\n' "$S6SR" "$S6SR" > "$S6SRCJ"
S6SUM0="$(cksum < "$S6SRCJ")"
# (1) FALLA: con la lib ROTA el move ABORTA citando el nº de cwd y NO toca nada
s6out="$(HOME="$S6H" node "$S6M/bin/session-move.js" "$S6ID" --to-cwd "$S6DR" 2>&1)"; s6rc=$?
{ [ "$s6rc" -ne 0 ] && printf '%s' "$s6out" | grep -qi 'cwd.*no cuadra'; } \
  && ok "s6 cwdLines GUARD: transformLine roto (cwd borrado) → el move ABORTA citando el nº de renglones con cwd" \
  || bad "s6 cwdLines GUARD: NO abortó ante la corrupción de contenido (rc=$s6rc · out=${s6out:0:80})"
[ "$(cksum < "$S6SRCJ")" = "$S6SUM0" ] \
  && ok "s6 cwdLines GUARD: el transcript ORIGEN quedó byte-idéntico tras el abort (cero pérdida de datos)" \
  || bad "s6 cwdLines GUARD: el origen cambió tras el abort (PÉRDIDA DE DATOS)"
{ [ -z "$(ls "$S6H/.claude/projects/$S6NS"/*.part* 2>/dev/null)" ] && [ ! -f "$S6H/.claude/projects/$S6NS/$S6ID.jsonl" ]; } \
  && ok "s6 cwdLines GUARD: no quedó un .part a medias ni un destino publicado" \
  || bad "s6 cwdLines GUARD: quedó residuo .part o un destino publicado tras el abort"
# (1b) FALLA de cardinalidad: la lib pierde un renglón SIN cwd (el nº de cwd cuadra; solo lo ve el de renglones)
sed 's/push(t\.out);/if (lines !== 3) push(t.out);/' "$LIB" > "$S6M/bin/session-lib.js"
HOME="$S6H" node "$S6M/bin/session-move.js" "$S6ID" --to-cwd "$S6DR" >/dev/null 2>&1; s6rc=$?
{ [ "$s6rc" -ne 0 ] && [ "$(cksum < "$S6SRCJ")" = "$S6SUM0" ] && [ -z "$(ls "$S6H/.claude/projects/$S6NS")" ]; } \
  && ok "s6 GUARD: si la copia pierde un renglón, el move aborta con el origen intacto y sin residuo" \
  || bad "s6 GUARD: publicó (o dejó a medias) una copia a la que le falta un renglón (rc=$s6rc)"
# (2) CONTROL: con la lib SANA el MISMO move sí publica (el guard no es un falso-freno)
cp "$LIB" "$S6M/bin/session-lib.js"
HOME="$S6H" node "$S6M/bin/session-move.js" "$S6ID" --to-cwd "$S6DR" >/dev/null 2>&1
{ [ -f "$S6H/.claude/projects/$S6NS/$S6ID.jsonl" ] && [ ! -f "$S6SRCJ" ]; } \
  && ok "s6 cwdLines CONTROL: con la lib SANA el move publica el destino y retira el origen (no es falso-freno)" \
  || bad "s6 cwdLines CONTROL: la lib sana no completó el move"

rm -rf "$SIFIX"
