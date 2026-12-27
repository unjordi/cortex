# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (f1) CONTINUIDAD · el LAZO del andamio: contrato-hilo + rehidratar lo LEE + --ensure/--self =="
# F1: el andamio mecánico externalizó la PRODUCCIÓN (hook de PreCompact) y dejó el CONSUMO dentro del modelo
# — si `rehidratar-hilo.sh` abriera UN archivo que no es el andamio, en el único escenario que lo motiva (el
# auto-compact GANA la carrera) el hilo reinyectado sería el VIEJO y el andamio —que describe justo el tramo
# perdido— se quedaría sin lector. Aquí se prueba el lazo COMPLETO.

F1LIB="$HOOKS/contrato-hilo.sh"
# (el [-f] de contrato-hilo.sh, su línea en el MANIFEST y el grep de "rehidratar sourcea contrato-hilo"
#  se retiraron: el E2E del lazo de abajo SOURCEA y EJECUTA verificar_hilo/hilo_rama/hilo_edad_legible, y
#  su efecto falla si la lib no existe / no se sourcea; la declaración en el MANIFEST la cubre la paridad e2.)
F1D="$(mktemp -d "${TMPDIR:-/tmp}/brain-f1.XXXXXX")"
printf '%s\n' '# Hilo mental actual' '> Última actualización: 2026-09-11 · nivel COMPLETO.' '' '## En qué estamos' 'x' > "$F1D/sin-rama.md"
printf '%s\n' '# Hilo mental actual' '> Última actualización: 2026-09-11 · rama DevelopUnjordi · nivel COMPLETO.' '' '## En qué estamos' 'x' > "$F1D/con-rama.md"
printf '%s\n' '# Hilo mental actual' '> Última actualización: hoy · rama X · nivel ligero.' > "$F1D/sin-fecha.md"
printf '%s\n' '# Hilo mental actual' '> Última actualización: 2026-09-11 · rama feat/diagrama-x · nivel ligero.' > "$F1D/rama-golosa.md"

# (f1a) CONTRA LA FALLA — un hilo sin el footer `· rama` degrada su hilo VIGENTE a "⚠️ POSIBLEMENTE
# OBSOLETO" en cada rehidratado. Nadie lo verificaba: la skill lo PRESCRIBÍA y el hook lo CONSUMÍA, sin gate
# en medio.
( . "$F1LIB"; verificar_hilo "$F1D/sin-rama.md" ) >/dev/null 2>&1 \
  && bad "f1a CONTRA LA FALLA: un hilo SIN '· rama <x>' PASÓ el contrato (rehidratar lo enterraría como obsoleto)" \
  || ok "f1a CONTRA LA FALLA: un hilo SIN footer '· rama <x>' FALLA el contrato (es el estado real de 2 de 9 hilos de ~/code)"
( . "$F1LIB"; verificar_hilo "$F1D/con-rama.md" ) >/dev/null 2>&1 \
  && ok "f1a: un hilo CON footer y fecha absoluta pasa el contrato" \
  || bad "f1a: un hilo bien formado NO pasó el contrato (falso positivo del verificador)"
( . "$F1LIB"; verificar_hilo "$F1D/sin-fecha.md" ) >/dev/null 2>&1 \
  && bad "f1a: un hilo con fecha RELATIVA ('hoy') pasó el contrato" \
  || ok "f1a: un hilo sin fecha ABSOLUTA falla el contrato (una fecha relativa miente sobre su antigüedad)"
# (f1-fresco) FRESCURA (2º arg "fresco", camino del ESCRITOR/checkpoint): caza un Write del hilo que FALLÓ y
# dejó el hilo de hace horas (caso real cps-master 2026-10-21: verificar_hilo dio rc=0 sobre el hilo de 13:42 y
# la sesión anotó un checkpoint que no existió). El footer (rama+fecha) PASA; lo que delata el Write-fallido es
# el MTIME. El LECTOR (rehidratar) NO pasa el flag → sigue leyendo hilos legítimamente viejos.
( . "$F1LIB"; verificar_hilo "$F1D/con-rama.md" fresco ) >/dev/null 2>&1 \
  && ok "f1-fresco: hilo RECIÉN escrito (mtime fresco) + 'fresco' → pasa" \
  || bad "f1-fresco: un hilo recién escrito falló la frescura (falso positivo)"
cp "$F1D/con-rama.md" "$F1D/viejo.md"; touch -t 202601010000 "$F1D/viejo.md"   # mtime 2026-01-01 → stale
( . "$F1LIB"; verificar_hilo "$F1D/viejo.md" fresco ) >/dev/null 2>&1 \
  && bad "f1-fresco CONTRA LA FALLA: un hilo VIEJO (Write falló, mtime stale) PASÓ con 'fresco' (anotaría un checkpoint que no existió)" \
  || ok "f1-fresco CONTRA LA FALLA: un hilo VIEJO (mtime stale) FALLA con 'fresco' (el escritor se entera de que su Write no ocurrió)"
( . "$F1LIB"; verificar_hilo "$F1D/viejo.md" ) >/dev/null 2>&1 \
  && ok "f1-fresco: el MISMO hilo viejo SIN el flag → pasa (el LECTOR/rehidratar no se afecta; lee hilos viejos de otras sesiones)" \
  || bad "f1-fresco: la frescura se aplicó sin el flag (rompería el rehidratado de un hilo legítimamente viejo)"
# el §SIGUIENTE tiene que caber en el preview que deja el harness (~2 KB): al escribir el hilo se rechaza uno largo
{ sed -n '1,3p' "$F1D/con-rama.md"; printf '## SIGUIENTE\n'; i=0; while [ "$i" -lt 20 ]; do echo 'un detalle que debería ir en las secciones de abajo del hilo'; i=$((i+1)); done; printf '## Otra\nx\n'; } > "$F1D/sig-largo.md"
F1SL="$( . "$F1LIB"; verificar_hilo "$F1D/sig-largo.md" fresco 2>&1 )" \
  && bad "f1a: un §SIGUIENTE de más de 900 bytes pasó el contrato (en el preview queda cortado)" \
  || { printf '%s' "$F1SL" | grep -q 'queda CORTADO' && ok "f1a: un §SIGUIENTE de más de 900 bytes se rechaza al escribir el hilo" || bad "f1a: rechazó el hilo por otra razón; got: $F1SL"; }
[ "$( . "$F1LIB"; hilo_rama "$F1D/rama-golosa.md" )" = "feat/diagrama-x" ] \
  && ok "f1a regresión A8: la rama sale ANCLADA al '·' (una rama que CONTIENE 'rama' no parte la extracción)" \
  || bad "f1a regresión A8: hilo_rama devolvió '$( . "$F1LIB"; hilo_rama "$F1D/rama-golosa.md" )' en vez de feat/diagrama-x"
[ "$( . "$F1LIB"; hilo_edad_legible 183600 )" = "2d 3h" ] \
  && ok "f1a: hilo_edad_legible formatea la edad en prosa corta (183600 s = 2d 3h)" \
  || bad "f1a: hilo_edad_legible dio '$( . "$F1LIB"; hilo_edad_legible 183600 )'"

# ── (f1b) el LAZO: rehidratar INYECTA el andamio cuando es MÁS FRESCO que el hilo ────────────────────
f1reh() { printf '%s' "$1" | env CLAUDE_PROJECT_DIR="$2" bash "$HOOKS/rehidratar-hilo.sh"; }
f1ctx() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
F1R="$F1D/repo"; mkdir -p "$F1R/.claude/memory"
F1H="$F1R/.claude/memory/hilo-mental-actual.md"
F1A="$F1R/.claude/memory/hilo-mental-actual.andamio.md"
printf '%s\n' '# Hilo mental actual' '> Última actualización: 2026-01-01 · rama main · nivel ligero.' '' 'EL-HILO-VIEJO-DE-ENERO' > "$F1H"
printf '%s\n' '# Andamio mecánico del checkpoint (auto-generado — NO es el hilo)' '' 'EL-ANDAMIO-RECIEN-HECHO' > "$F1A"
touch -t 202601010000 "$F1H"          # hilo VIEJO · andamio recién escrito (mtime = ahora)
F1OUT="$(f1ctx "$(f1reh '{"source":"compact"}' "$F1R")")"
printf '%s' "$F1OUT" | grep -q 'EL-ANDAMIO-RECIEN-HECHO' \
  && ok "f1b CONTRA LA FALLA: con el andamio MÁS FRESCO que el hilo, rehidratar lo INYECTA (antes: rehidratar abría un solo archivo y no era éste)" \
  || bad "f1b CONTRA LA FALLA: el andamio fresco NO llegó al additionalContext — el lazo sigue abierto"
printf '%s' "$F1OUT" | grep -q 'EL-HILO-VIEJO-DE-ENERO' \
  && ok "f1b: el hilo se sigue inyectando junto al andamio (el andamio SUMA, no sustituye)" \
  || bad "f1b: al añadir el andamio se perdió el hilo"
printf '%s' "$F1OUT" | grep -q 'ANDAMIO MECÁNICO' && printf '%s' "$F1OUT" | grep -qE 'HILO (MENTAL ACTUAL|POSIBLEMENTE)' \
  && ok "f1b: los DOS van con encabezados DISTINTOS (evidencia vs juicio) — el andamio nunca se presenta como el hilo" \
  || bad "f1b: falta alguno de los dos encabezados distintos (¿se fusionaron?)"
# (f1b2) ¿de QUIÉN es este andamio? Es per-REPO pero lo escribe UNA sesión. Tras una mudanza —o con otro
# stream trabajando en el mismo repo— el del disco es AJENO, y inyectarlo callado repite con la EVIDENCIA
# el modo de falla que el gate del hilo evita con el JUICIO: presentar contexto ajeno como propio.
printf '%s\n' '# Andamio mecánico del checkpoint (auto-generado — NO es el hilo)' '' '## Corte (para juzgar su frescura)' '- Sesión (sid): OTRA-SESION-AJENA' '' 'EL-ANDAMIO-RECIEN-HECHO' > "$F1A"
F1OUTX="$(f1ctx "$(f1reh '{"source":"compact","session_id":"MI-SESION"}' "$F1R")")"
printf '%s' "$F1OUTX" | grep -q 'DE OTRA SESIÓN' \
  && ok "f1b2 CONTRA LA FALLA: un andamio de OTRA sesión se inyecta ETIQUETADO como ajeno (tras una mudanza, el andamio del repo destino NO es del master que acaba de llegar)" \
  || bad "f1b2 CONTRA LA FALLA: el andamio ajeno se presentó como propio"
printf '%s\n' '# Andamio mecánico del checkpoint (auto-generado — NO es el hilo)' '' '## Corte (para juzgar su frescura)' '- Sesión (sid): MI-SESION' '' 'EL-ANDAMIO-RECIEN-HECHO' > "$F1A"
printf '%s' "$(f1ctx "$(f1reh '{"source":"compact","session_id":"MI-SESION"}' "$F1R")")" | grep -q 'DE OTRA SESIÓN' \
  && bad "f1b2: marcó como ajeno un andamio de la PROPIA sesión (falso positivo)" \
  || ok "f1b2: el andamio de la propia sesión NO lleva la advertencia (la etiqueta discrimina, no adorna)"

# (f1c) al revés: hilo MÁS FRESCO ⇒ el andamio ya se fusionó al volcar ⇒ se MENCIONA, no se re-inyecta
touch "$F1H"                          # ahora el hilo es el más fresco
F1OUT2="$(f1ctx "$(f1reh '{"source":"startup"}' "$F1R")")"
printf '%s' "$F1OUT2" | grep -q 'EL-ANDAMIO-RECIEN-HECHO' \
  && bad "f1c: se re-inyectó un andamio MÁS VIEJO que el hilo (gasta ventana dos veces)" \
  || ok "f1c: con el hilo más fresco, el andamio NO se re-inyecta (solo se menciona) — no se paga ventana dos veces"
printf '%s' "$F1OUT2" | grep -q 'MÁS VIEJO que este hilo' \
  && ok "f1c: pero SÍ se menciona que existe (el modelo puede abrirlo si duda)" \
  || bad "f1c: no se menciona el andamio existente"

# (f1d) el caso PEOR: nunca hubo checkpoint (no hay hilo) y el compact ganó ⇒ el andamio es lo ÚNICO
rm -f "$F1H"
F1OUT3="$(f1ctx "$(f1reh '{"source":"compact"}' "$F1R")")"
printf '%s' "$F1OUT3" | grep -q 'EL-ANDAMIO-RECIEN-HECHO' \
  && ok "f1d CONTRA LA FALLA: SIN hilo pero CON andamio, rehidratar inyecta el andamio (antes: exit 0 silencioso, se perdía todo)" \
  || bad "f1d CONTRA LA FALLA: sin hilo, el andamio no se inyectó — el peor caso sigue sin cubrirse"
# (f1e) la EDAD como DATO en el encabezado: en una rama PERMANENTE el gate de rama no discrimina nunca
F1G="$F1D/repogit"; mkdir -p "$F1G/.claude/memory"
git -C "$F1G" init -q 2>/dev/null; git -C "$F1G" config user.email t@t >/dev/null 2>&1
git -C "$F1G" config user.name t >/dev/null 2>&1; git -C "$F1G" checkout -q -b develop 2>/dev/null
printf 'r\n' > "$F1G/README.md"; git -C "$F1G" add -A >/dev/null 2>&1; git -C "$F1G" commit -qm i >/dev/null 2>&1
printf '%s\n' '# Hilo mental actual' '> Última actualización: 2026-01-01 · rama develop · nivel ligero.' '' 'HILO-EN-RAMA-PERMANENTE' \
  > "$F1G/.claude/memory/hilo-mental-actual.md"
touch -t 202601010000 "$F1G/.claude/memory/hilo-mental-actual.md"
F1OUT4="$(f1ctx "$(f1reh '{"source":"startup"}' "$F1G")")"
printf '%s' "$F1OUT4" | grep -q 'volcado hace' \
  && ok "f1e: el encabezado reporta la EDAD del volcado — en rama permanente la rama NO discrimina y sin la edad un hilo de meses pasa por vigente" \
  || bad "f1e: el encabezado no trae la edad del hilo"
# ── (f1f) `--ensure` / `--self`: el SKILL puede regenerar el andamio SIN depender de PreCompact ──────
# Restricción dura del dueño (textual): "no que PreCompact sea el único mecanismo". Sin esto, un
# /checkpoint a mano encuentra el andamio viejo O ausente y no puede distinguir cuál.
F1S="$F1D/self"; mkdir -p "$F1S/.claude/memory" "$F1D/cfg/projects"
F1SID="11111111-2222-3333-4444-555555555555"
F1SLUG="$(node -e 'console.log(require(process.argv[1]).slugForRepo(process.argv[2]))' "$SCRIPT_DIR/../bin/session-lib.js" "$F1S" 2>/dev/null)"
mkdir -p "$F1D/cfg/projects/$F1SLUG"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"arregla el lazo del andamio"}}' \
              '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Bash","input":{"command":"git commit -m \"fix: el lazo\""}}]}}' \
  > "$F1D/cfg/projects/$F1SLUG/$F1SID.jsonl"
f1self() { ( cd "$F1S" && env CLAUDE_CONFIG_DIR="$F1D/cfg" CLAUDE_CODE_SESSION_ID="$F1SID" \
            CLAUDE_CODE_CHILD_SESSION="${1:-}" node "$SCRIPT_DIR/../bin/checkpoint-mecanico.js" --self --ensure ); }
F1SOUT="$(f1self 2>&1)"; F1SRC=$?
[ "$F1SRC" -eq 0 ] && [ -s "$F1S/.claude/memory/hilo-mental-actual.andamio.md" ] \
  && ok "f1f CONTRA LA FALLA: '--self --ensure' resuelve su PROPIO transcript y deja el andamio escrito, SIN que haya ocurrido un PreCompact" \
  || bad "f1f CONTRA LA FALLA: --self --ensure no produjo el andamio (rc=$F1SRC): $(printf '%s' "$F1SOUT" | tail -2 | tr '\n' ' ')"
grep -q 'fix: el lazo' "$F1S/.claude/memory/hilo-mental-actual.andamio.md" 2>/dev/null \
  && ok "f1f: el andamio regenerado trae el commit del tramo (el extractor corrió de verdad, no tocó un archivo vacío)" \
  || bad "f1f: el andamio regenerado no trae el contenido esperado"
F1SOUT2="$(f1self 2>&1)"
printf '%s' "$F1SOUT2" | jq -e '.ensure == "no-op"' >/dev/null 2>&1 \
  && ok "f1f: re-invocarlo con el andamio ya fresco es un no-op VERIFICADO (lo dice, no calla)" \
  || bad "f1f: --ensure regeneró de nuevo un andamio ya fresco (o no reportó el no-op); got: $(printf '%s' "$F1SOUT2" | head -3 | tr '\n' ' ')"
touch -t 202601010000 "$F1S/.claude/memory/hilo-mental-actual.andamio.md"
printf '%s' "$(f1self 2>&1)" | jq -e '.ensure == "regenerado"' >/dev/null 2>&1 \
  && ok "f1f: con el andamio ATRÁS del transcript, --ensure lo regenera" \
  || bad "f1f: --ensure no regeneró un andamio stale"
# Un sidecar de sub-agente MÁS FRESCO que el transcript resuelto se AVISA (stderr, no bloquea): mejor un andamio con la
# duda anotada que ninguno.
F1SIDECAR="$F1D/cfg/projects/$F1SLUG/$F1SID/subagents"; mkdir -p "$F1SIDECAR"
printf '%s\n' '{"type":"assistant"}' > "$F1SIDECAR/agent-fresco.jsonl"
touch -t 202601010000 "$F1S/.claude/memory/hilo-mental-actual.andamio.md"
F1SERR="$(f1self 2>&1 >/dev/null)"
printf '%s' "$F1SERR" | grep -qi 'sub-agente' \
  && ok "f1f: con un sidecar de sub-agente MÁS FRESCO que el transcript resuelto, --self AVISA por stderr (verificación positiva, no un env var que no distingue)" \
  || bad "f1f: no avisó habiendo un sidecar de sub-agente más fresco"
rm -rf "$F1SIDECAR"
( cd "$F1S" && env CLAUDE_CONFIG_DIR="$F1D/cfg" CLAUDE_CODE_SESSION_ID= \
  node "$SCRIPT_DIR/../bin/checkpoint-mecanico.js" --self --ensure ) >/dev/null 2>&1 \
  && bad "f1f: --self corrió sin CLAUDE_CODE_SESSION_ID (¿contra qué transcript?)" \
  || ok "f1f: --self sin session-id en el entorno falla cerrado, no adivina"

# ── (f1g) la VENTANA del andamio: el TRAMO VIVO, no el acumulado de semanas ──────────────────────────
# Con la ventana en el archivo entero, los top-N los ganaría el trabajo VIEJO Y TERMINADO por volumen (un
# .tex citado decenas de veces, los commits de días anteriores, ramas `worktree-agent-*` muertas). Un
# andamio de checkpoint describe lo que está POR PERDERSE = el tramo desde la última frontera de /compact.
F1V="$F1D/ventana.jsonl"
node -e '
  const fs=require("fs"); const w=fs.createWriteStream(process.argv[1]);
  const L=(o)=>w.write(JSON.stringify(o)+"\n");
  L({type:"assistant",gitBranch:"worktree-vieja",message:{role:"assistant",content:[{type:"tool_use",name:"Write",input:{file_path:"/viejo/TERMINADO.tex"}}]}});
  L({type:"assistant",message:{role:"assistant",content:[{type:"tool_use",name:"Bash",input:{command:"git commit -m \"chore: de la semana pasada\""}}]}});
  L({type:"user",message:{role:"user",content:"mensaje VIEJO de otro tramo"}});
  L({type:"user",isCompactSummary:true,message:{role:"user",content:"resumen sintetico"}});
  L({type:"assistant",gitBranch:"DevelopUnjordi",message:{role:"assistant",content:[{type:"tool_use",name:"Write",input:{file_path:"/vivo/DE-HOY.md"}}]}});
  L({type:"user",message:{role:"user",content:"mensaje VIVO del tramo actual"}});
  w.end(()=>{});
' "$F1V"
F1VJ="$(node "$SCRIPT_DIR/../bin/checkpoint-mecanico.js" "$F1V" --json 2>&1)"
printf '%s' "$F1VJ" | jq -e '[.topEscrituras[].item] == ["/vivo/DE-HOY.md"]' >/dev/null 2>&1 \
  && ok "f1g CONTRA LA FALLA: la ventana por default es el TRAMO VIVO — el archivo del tramo anterior ya no encabeza el andamio" \
  || bad "f1g CONTRA LA FALLA: el andamio sigue listando el trabajo de tramos ya compactados; got: $(printf '%s' "$F1VJ" | jq -c '[.topEscrituras[].item]')"
printf '%s' "$F1VJ" | jq -e '.commitsTotal == 0 and (.ramas == ["DevelopUnjordi"]) and (.mensajesUsuario == 1)' >/dev/null 2>&1 \
  && ok "f1g: commits, ramas y mensajes del tramo vivo también (la rama muerta y el commit viejo salieron del listado)" \
  || bad "f1g: algún colector sigue acumulando desde antes del boundary; got: $(printf '%s' "$F1VJ" | jq -c '{commitsTotal,ramas,mensajesUsuario}')"
printf '%s' "$F1VJ" | jq -e '.tramosPrevios.tramos == 1 and .tramosPrevios.commits == 1 and ([.tramosPrevios.ramas[]]|index("worktree-vieja") != null)' >/dev/null 2>&1 \
  && ok "f1g: lo histórico NO se tira — se CUENTA aparte y etiquetado (tramosPrevios), nunca mezclado" \
  || bad "f1g: se perdió la contabilidad de los tramos previos; got: $(printf '%s' "$F1VJ" | jq -c '.tramosPrevios')"
printf '%s' "$(node "$SCRIPT_DIR/../bin/checkpoint-mecanico.js" "$F1V" --json --ventana todo 2>&1)" \
  | jq -e '.ventana == "todo" and ([.topEscrituras[].item]|index("/viejo/TERMINADO.tex") != null)' >/dev/null 2>&1 \
  && ok "f1g: '--ventana todo' sigue dando el acumulado completo (para auditar una sesión, no para un checkpoint)" \
  || bad "f1g: --ventana todo ya no acumula todo el archivo"
# La unión de las dos piezas: rehidratar-hilo reconoce de qué sesión es el andamio que ESCRIBE el extractor.
F1U="$F1D/union"; mkdir -p "$F1U/.claude/memory"
CLAUDE_CODE_SESSION_ID=SESION-AUTORA node "$SCRIPT_DIR/../bin/checkpoint-mecanico.js" "$F1V" --out "$F1U/.claude/memory/hilo-mental-actual.andamio.md" >/dev/null 2>&1
F1U1="$(f1ctx "$(f1reh '{"source":"compact","session_id":"SESION-AUTORA"}' "$F1U")")"; F1U2="$(f1ctx "$(f1reh '{"source":"compact","session_id":"OTRA"}' "$F1U")")"
{ printf '%s' "$F1U1" | grep -q '/vivo/DE-HOY.md' && ! printf '%s' "$F1U1" | grep -q 'DE OTRA SESIÓN' && printf '%s' "$F1U2" | grep -q 'DE OTRA SESIÓN (SESION-AUTORA'; } \
  && ok "f1g: el andamio que escribe el extractor llega a su propia sesión como suyo, y a otra como ajeno" \
  || bad "f1g: rehidratar-hilo no reconoció de qué sesión es el andamio real; got: $(printf '%s' "$F1U2" | head -c 300)"

# ── (f1h) el colector de escrituras VÍA BASH (heurística declarada) ──────────────────────────────────
# En una corrida autónoma casi todo se escribe con heredocs/redirecciones (Bash), no con Write/Edit: sin
# este colector, el 🗂️ árbol sale VACÍO.
F1B="$(node -e '
  const {destinosDeEscrituraBash:d} = require(process.argv[1]);
  const r = {
    redir: d("echo hola > /tmp/a.txt"), append: d("printf x >> docs/b.md"),
    tee: d("cat x | tee -a /var/log/c.log"), fd: d("cmd 2>&1 >/dev/null"),
    flecha: d("node -e \"a.map(s => s.replace(1,2))\""),
    cita: d("cat <<EOF > f.md\n> docs/guia.md dice otra cosa (cita de markdown)\nEOF"),
  };
  console.log(JSON.stringify(r));
' "$SCRIPT_DIR/../bin/checkpoint-mecanico.js" 2>&1)"
printf '%s' "$F1B" | jq -e '.redir == ["/tmp/a.txt"] and .append == ["docs/b.md"] and .tee == ["/var/log/c.log"]' >/dev/null 2>&1 \
  && ok "f1h: la heurística de Bash caza '>', '>>' y 'tee' (en modo auto, la mayoría de las escrituras no pasan por Write/Edit)" \
  || bad "f1h: la heurística no cazó una redirección básica; got: $F1B"
printf '%s' "$F1B" | jq -e '.fd == [] and .flecha == []' >/dev/null 2>&1 \
  && ok "f1h CONTRA LA FALLA: NO confunde '2>&1'/'>/dev/null' ni la flecha '=>' de JS con una escritura" \
  || bad "f1h CONTRA LA FALLA: falsos positivos de fd/flecha; got: $F1B"
printf '%s' "$F1B" | jq -e '.cita == ["f.md"]' >/dev/null 2>&1 \
  && ok "f1h CONTRA LA FALLA: una CITA de markdown ('> texto') dentro de un heredoc no cuenta, y la redirección real del mismo comando sí" \
  || bad "f1h CONTRA LA FALLA: la cita de markdown se coló como destino (era el FP medido '/AUDITOR-' y '/'); got: $F1B"
# Los ARTEFACTOS DE PROCESO del hook (lock por-sid + log) se escriben en .claude/memory de CADA repo con
# el cerebro: sin patrón quedaban como untracked permanente, y el .log puede llevar rutas de la máquina.
# (El andamio en sí lo cubre el patrón de familia `hilo-mental-*`.)
if git -C "$SCRIPT_DIR/.." rev-parse --git-dir >/dev/null 2>&1; then
  git -C "$SCRIPT_DIR/.." check-ignore -q -- ".claude/memory/.checkpoint-mecanico-abc.lock" \
    && git -C "$SCRIPT_DIR/.." check-ignore -q -- ".claude/memory/.checkpoint-mecanico.log" \
    && ok "f1i: el .gitignore de este repo cubre los artefactos de proceso del hook (.checkpoint-mecanico*)" \
    || bad "f1i: .checkpoint-mecanico-<sid>.lock / .log NO están ignorados (untracked permanente en cada repo)"
fi
rm -rf "$F1D"

# (b6c) hud-stale: RETIRADO (puramente advisory, se ignoraba). Su regla ya vivía en
# brain/norms/global-claude-md.md § "Tu lista de TODOs es TU HUD" — solo se retiró el hook.
