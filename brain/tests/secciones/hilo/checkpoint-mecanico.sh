echo ""
echo "== (m2) checkpoint-mecanico.js: extractor MECÁNICO en streaming (M2, auditoría 2026-09-11) =="
# El 80% de un checkpoint COMPLETO a CERO tokens de modelo. TEST CONTRA LA FALLA: memoria acotada (RSS
# reportado por el propio proceso, no proporcional a un archivo de decenas de MB), reset del ctxTokens en
# cada boundary de /compact (mismo anclaje que aviso-contexto — anti-staleness), y los mensajes de usuario
# salen TEXTUALES (byte a byte) — nunca los resúmenes SINTÉTICOS de isCompactSummary.
CKPT_MEC="$SCRIPT_DIR/../bin/checkpoint-mecanico.js"   # lo EJERCITA el node de abajo; su ausencia falla ahí
M2DIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2.XXXXXX")"
M2FIX="$M2DIR/fixture.jsonl"
node -e '
  const fs=require("fs");
  const w=fs.createWriteStream(process.argv[1]);
  const L=(o)=>w.write(JSON.stringify(o)+"\n");
  L({type:"user",message:{role:"user"},gitBranch:"main",cwd:"/tmp/proj"});
  L({message:{usage:{cache_read_input_tokens:900000}}});                                   // PRE-compact, grande
  L({type:"user",isCompactSummary:true,message:{role:"user",content:"resumen sintetico 1"}}); // boundary 1 (NO es del usuario)
  for (let i=0;i<4000;i++) L({type:"assistant",message:{role:"assistant",content:[{type:"text",text:"x".repeat(200)+i}]}});
  L({type:"user",message:{role:"user",content:"sigue con el modulo de facturacion, ya casi"}});
  L({type:"assistant",message:{role:"assistant",content:[{type:"tool_use",name:"Bash",input:{command:"git commit -m \"feat: facturacion v1\""}}]}});
  L({message:{usage:{cache_read_input_tokens:40000}}});                                    // fresco, chico, ANTES del 2o boundary
  L({type:"user",isCompactSummary:true,message:{role:"user",content:"resumen sintetico 2"}}); // boundary 2 → resetea ctxTokens (queda null: nada fresco después)
  L({type:"user",message:{role:"user",content:"ultimo mensaje verbatim: revisa el PR #123"}});
  w.end(()=>{});
' "$M2FIX"
# `--ventana todo` a propósito: estas aserciones miden el ACUMULADO del archivo (el default pasó a ser
# el TRAMO VIVO desde el último /compact — ver f1g y la cabecera del script). Se conservan íntegras.
M2OUT="$(node "$CKPT_MEC" "$M2FIX" --json --ventana todo 2>&1)"
[ "$(printf '%s' "$M2OUT" | jq -r '.compactaciones')" = "2" ] \
  && ok "m2: detecta las 2 compactaciones (isCompactSummary) del fixture" \
  || bad "m2: compactaciones mal contadas; got: $(printf '%s' "$M2OUT" | jq -r '.compactaciones')"
[ "$(printf '%s' "$M2OUT" | jq -r '.ctxTokens')" = "null" ] \
  && ok "m2: ctxTokens se RESETEA en el 2º boundary (no arrastra el usage viejo de 900000/40000 — anti-staleness)" \
  || bad "m2: ctxTokens NO se reseteó tras el último boundary; got: $(printf '%s' "$M2OUT" | jq -r '.ctxTokens')"
[ "$(printf '%s' "$M2OUT" | jq -r '.commitsTotal')" = "1" ] && [ "$(printf '%s' "$M2OUT" | jq -r '.commits[0]')" = "feat: facturacion v1" ] \
  && ok "m2: extrae el mensaje de \`git commit -m\` verbatim del Bash tool_use" \
  || bad "m2: no extrajo el commit esperado; got: $(printf '%s' "$M2OUT" | jq -c '.commits')"
[ "$(printf '%s' "$M2OUT" | jq -r '.mensajesUsuario')" = "2" ] \
  && ok "m2: cuenta EXACTAMENTE 2 mensajes de usuario reales (excluye los 2 resúmenes sintéticos de compact)" \
  || bad "m2: contó de más/menos mensajes de usuario (¿coló un resumen sintético?); got: $(printf '%s' "$M2OUT" | jq -r '.mensajesUsuario')"
# un transcript de 160 MB (los reales pasan de 280): leerlo entero a memoria se iría muy por encima del límite
node -e 'const fs=require("fs"),fd=fs.openSync(process.argv[1],"w"),l=JSON.stringify({type:"assistant",message:{role:"assistant",content:[{type:"text",text:"x".repeat(1000)}]}})+"\n",b=l.repeat(4000);let n=0;while(n<160e6)n+=fs.writeSync(fd,b)' "$M2DIR/grande.jsonl"
M2RSS="$(node "$CKPT_MEC" "$M2DIR/grande.jsonl" --json | jq -r '.rss_MB')"; rm -f "$M2DIR/grande.jsonl"
awk -v v="$M2RSS" 'BEGIN{exit !(v!="" && v+0>0 && v+0<250)}' \
  && ok "m2: memoria ACOTADA — $M2RSS MB al leer un transcript de 160 MB" \
  || bad "m2: $M2RSS MB de memoria al leer un transcript de 160 MB (límite 250)"
node -e '
  const {extraer} = require(process.argv[1]);
  const r = extraer(process.argv[2], 12, {ventana:"todo"});
  const textos = r.mensajesUsuario.map(m=>m.texto);
  const esperado = ["sigue con el modulo de facturacion, ya casi","ultimo mensaje verbatim: revisa el PR #123"];
  if (JSON.stringify(textos) !== JSON.stringify(esperado)) { console.error("NO-MATCH: " + JSON.stringify(textos)); process.exit(1); }
' "$CKPT_MEC" "$M2FIX" \
  && ok "m2: los mensajes de usuario salen TEXTUALES, byte a byte, contra el fixture (sin resumen ni recorte)" \
  || bad "m2: los mensajes de usuario NO coinciden byte a byte con el fixture"
# ── (m2p) `--ventana previa` (reconstruir-contexto B3s2/2026-10): extrae el CONTENIDO del tramo de justo
#    ANTES del último /compact (boundary 2), NO el tramo vivo. En el fixture: el tramo previo trae
#    "sigue con el modulo de facturacion" + el commit; el vivo (tras boundary 2) trae "revisa el PR #123".
#    Falla contra el código viejo: sin 'previa', `extraer` devolvía el tramo vivo (único con/sin flag).
node -e '
  const {extraer} = require(process.argv[1]);
  const prev = extraer(process.argv[2], 12, {ventana:"previa"});
  const viva = extraer(process.argv[2], 12, {ventana:"viva"});
  const okPrev = JSON.stringify(prev.mensajesUsuario.map(m=>m.texto)) === JSON.stringify(["sigue con el modulo de facturacion, ya casi"])
              && JSON.stringify(prev.commits) === JSON.stringify(["feat: facturacion v1"]);
  const okViva = JSON.stringify(viva.mensajesUsuario.map(m=>m.texto)) === JSON.stringify(["ultimo mensaje verbatim: revisa el PR #123"])
              && viva.commits.length === 0;
  if (!okPrev) { console.error("previa NO-MATCH: msgs="+JSON.stringify(prev.mensajesUsuario.map(m=>m.texto))+" commits="+JSON.stringify(prev.commits)); process.exit(1); }
  if (!okViva) { console.error("viva contaminada: msgs="+JSON.stringify(viva.mensajesUsuario.map(m=>m.texto))+" commits="+JSON.stringify(viva.commits)); process.exit(1); }
' "$CKPT_MEC" "$M2FIX" \
  && ok "m2p: --ventana previa extrae el tramo ANTES del último /compact (msg+commit), y --ventana viva sigue trayendo solo el vivo" \
  || bad "m2p: --ventana previa no aisló el tramo previo (o contaminó el vivo)"
# ── (m2pa) `--ventana previa` trae también lo que el ASISTENTE le escribió al usuario en el tramo que el
#    /compact fundió (sus decisiones y reportes), sin subagentes (isSidechain) ni tool_use; la ventana viva no
#    lo muestra. Falla contra el código viejo: no existía `mensajesAsistente` ni su sección en el render.
M2AFIX="$M2DIR/fixture-asistente.jsonl"
node -e '
  const fs=require("fs"); const L=o=>fs.appendFileSync(process.argv[1], JSON.stringify(o)+"\n");
  L({type:"user",message:{role:"user",content:"revisa las vistas de pedidos"}});
  L({type:"assistant",message:{role:"assistant",content:[{type:"text",text:"Decidí abrir la fila 29: vwVentasPedidos perdió paridad con el backlog."}]}});
  L({type:"assistant",isSidechain:true,message:{role:"assistant",content:[{type:"text",text:"texto de un subagente"}]}});
  L({type:"assistant",message:{role:"assistant",content:[{type:"tool_use",name:"Bash",input:{command:"ls"}}]}});
  L({type:"user",isCompactSummary:true,message:{role:"user",content:"resumen sintetico"}});
  L({type:"assistant",message:{role:"assistant",content:[{type:"text",text:"respuesta tras el compact"}]}});
' "$M2AFIX"
node -e '
  const {extraer}=require(process.argv[1]);
  const prev=extraer(process.argv[2],12,{ventana:"previa"}); const viva=extraer(process.argv[2],12,{ventana:"viva"});
  const p=prev.mensajesAsistente.map(m=>m.texto), v=viva.mensajesAsistente.map(m=>m.texto);
  if (JSON.stringify(p)!==JSON.stringify(["Decidí abrir la fila 29: vwVentasPedidos perdió paridad con el backlog."])) { console.error("previa="+JSON.stringify(p)); process.exit(1); }
  if (JSON.stringify(v)!==JSON.stringify(["respuesta tras el compact"])) { console.error("viva="+JSON.stringify(v)); process.exit(1); }
' "$CKPT_MEC" "$M2AFIX" \
  && ok "m2pa: --ventana previa trae lo que el asistente escribió antes del /compact (sin subagentes ni tool_use)" \
  || bad "m2pa: --ventana previa no trae (o contamina) las respuestas del asistente"
M2AOUT="$M2DIR/andamio-asistente.md"
node "$CKPT_MEC" "$M2AFIX" --ventana previa --out "$M2AOUT" >/dev/null 2>&1
node "$CKPT_MEC" "$M2AFIX" --ventana viva --out "$M2DIR/andamio-asistente-viva.md" >/dev/null 2>&1
{ grep -q "Decidí abrir la fila 29" "$M2AOUT" && ! grep -q "respuestas del asistente" "$M2DIR/andamio-asistente-viva.md"; } \
  && ok "m2pa: el andamio de --ventana previa muestra esas respuestas; el de la ventana viva no agrega la sección" \
  || bad "m2pa: el render no muestra las respuestas del asistente en previa (o las mete en viva)"
# ── (m2p) filtro de ruido del harness: un user line que es <task-notification> o isMeta NO se surfacea
#    como mensaje del usuario (findings 5/10 del reporte: el recipe a mano del skill los colaba; el parser no).
M2NOISE="$M2DIR/noise.jsonl"
node -e '
  const fs=require("fs"); const w=fs.createWriteStream(process.argv[1]); const L=(o)=>w.write(JSON.stringify(o)+"\n");
  L({type:"user",message:{role:"user",content:"<task-notification>\n<task-id>abc</task-id>\n</task-notification>"}});
  L({type:"user",isMeta:true,message:{role:"user",content:"meta inyectado del sistema"}});
  L({type:"user",message:{role:"user",content:"este si es del usuario: arregla el login"}});
  w.end(()=>{});
' "$M2NOISE"
node -e '
  const {extraer} = require(process.argv[1]);
  const r = extraer(process.argv[2], 12, {ventana:"todo"});
  const t = r.mensajesUsuario.map(m=>m.texto);
  if (JSON.stringify(t) !== JSON.stringify(["este si es del usuario: arregla el login"])) { console.error("coló ruido: "+JSON.stringify(t)); process.exit(1); }
' "$CKPT_MEC" "$M2NOISE" \
  && ok "m2p: el parser FILTRA <task-notification> e isMeta de los mensajes de usuario (solo surfacea el genuino)" \
  || bad "m2p: coló ruido del harness (task-notification/isMeta) como mensaje de usuario"
rm -rf "$M2DIR"
