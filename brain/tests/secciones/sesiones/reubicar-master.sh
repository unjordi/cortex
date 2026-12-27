# ═════════════════════════════════════════════════════════════════════════════
# (e2e) reubicar-master DE PUNTA A PUNTA en un $HOME falso: generar → verificar → dry → full → s7.
# Es la prueba que faltaba: los pasos destructivos de este skill solo se habían grepeado, nunca EJECUTADO.
# Un candado de presencia-de-texto certificó un handoff que no arrancaba; esto lo corre de verdad contra un
# ecosistema simulado (transcript, masters.json, alias, repos git).
# Todo vive bajo un mktemp que se borra al salir: no toca el ~/.claude real.
echo ""
echo "== (e2e) reubicar-master: la mudanza COMPLETA sobre un \$HOME falso =="
E2ESH="$SCRIPT_DIR/skills/reubicar-master/reubicar-master.sh"
E2EBIN="$SCRIPT_DIR/../bin"
if ! command -v node >/dev/null 2>&1; then echo "  SKIP (e2e): sin node"
else
E2EFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-e2e-rm.XXXXXX")"
E2EHOME="$E2EFIX/home"
E2EDRIVE="$E2EFIX/drive"
E2ESRC="$E2EHOME/code/origen"
E2EDST="$E2EHOME/code/destino"
E2EID="deadbeef-e2e0-0000-0000-00000000e2e0"
mkdir -p "$E2EHOME/.claude/projects" "$E2EDRIVE" "$E2ESRC" "$E2EDST/.claude/memory"
for _r in "$E2ESRC" "$E2EDST"; do
  git init -q "$_r"
  git -C "$_r" symbolic-ref HEAD refs/heads/DevelopUnjordi
  git -C "$_r" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
done
# Opción A (#2): reubicar UPSERTa el roster LOCAL ~/.claude/masters.json, no el del Drive. Siembro AMBOS con
# el nombre viejo: el LOCAL es el que reubicar debe ACTUALIZAR; el del Drive es legacy y debe quedar INTACTO.
printf '{"masters":[{"id":"%s","name":"viejo-master","target":"code/origen"}]}\n' "$E2EID" > "$E2EHOME/.claude/masters.json"
printf '{"masters":[{"id":"%s","name":"viejo-master","target":"code/origen"}]}\n' "$E2EID" > "$E2EDRIVE/masters.json"
# el slug sale de la ruta FÍSICA (pwd -P), la misma que deriva el script: con $TMPDIR bajo un symlink
# (macOS /var→/private/var) la ruta cruda daría otro slug.
E2ESRCP="$(cd "$E2ESRC" && pwd -P)"
E2ESLUG="$(node -e 'process.stdout.write(require(process.argv[1]).slugFromCwd(process.argv[2]))' "$E2EBIN/session-lib.js" "$E2ESRCP")"
mkdir -p "$E2EHOME/.claude/projects/$E2ESLUG"
E2EJSONL="$E2EHOME/.claude/projects/$E2ESLUG/$E2EID.jsonl"
printf '{"type":"user","timestamp":"2026-01-01T00:00:00.000Z","cwd":"%s","gitBranch":"DevelopUnjordi"}\n' "$E2ESRCP" > "$E2EJSONL"
chmod 600 "$E2EJSONL"
# G-LIVENESS exige el transcript FRÍO (>=15m): se envejece a 3h. GNU primero, BSD de respaldo.
touch -t "$(date -d '-3 hours' '+%Y%m%d%H%M' 2>/dev/null || date -v-3H '+%Y%m%d%H%M')" "$E2EJSONL"

# H1 (SIDECAR): el mismo master real citaba 76 ids de subagente propios y 24 rutas a su sidecar — se
# siembra AQUÍ, en la mudanza REAL de punta a punta, para que el G-SIDECAR de _postcondiciones y el
# session-move.js real se ejerciten juntos (no solo en el sandbox aislado del `g13` de arriba).
E2ESIDE="$(dirname "$E2EJSONL")/$E2EID"
mkdir -p "$E2ESIDE/subagents" "$E2ESIDE/tool-results" "$E2ESIDE/workflows"
echo '{"agent":1}' > "$E2ESIDE/subagents/agent-1.jsonl"
echo '{"tr":1}'    > "$E2ESIDE/tool-results/tr1.json"
echo '{"wf":1}'    > "$E2ESIDE/workflows/wf1.json"

E2EDSTP="$(cd "$E2EDST" && pwd -P)"
E2ENSLUG="$(node -e 'process.stdout.write(require(process.argv[1]).slugFromCwd(process.argv[2]))' "$E2EBIN/session-lib.js" "$E2EDSTP")"

e2e(){ env -u REUBICAR_MODO -u REUBICAR_LIVENESS_OK -u REUBICAR_QUIESCE_OK \
        HOME="$E2EHOME" CLAUDE_CONFIG_DIR="$E2EHOME/.claude" CORTEX_BIN="$E2EBIN" \
        CLAUDECODE= CLAUDE_CODE_ENTRYPOINT= "$@"; }
E2EOUT="$E2EFIX/gen.log"
if e2e bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master \
       --nombre-nuevo nuevo-master --src-repo "$E2ESRC" --drive "$E2EDRIVE" > "$E2EOUT" 2>&1; then
  ok "(e2e) el script GENERA el handoff en un proceso (sin 'córrelo en la misma shell' que equivocar)"
else
  bad "(e2e) el script falló al generar: $(tail -3 "$E2EOUT" | tr '\n' ' ')"
fi

# ── M1/M2/H4: T2_LOCAL trae el hilo por DEFAULT, --t2-local SUMA (no reemplaza), --t2-local-solo SÍ
#    reemplaza, y --salida se RESPETA. Cada variante genera a su PROPIO --salida (nunca toca $E2EH). ──
_t2arr(){ node -e '
  const fs=require("fs"); const s=fs.readFileSync(process.argv[1],"utf8");
  const m=s.match(/^T2_LOCAL=\(([^)]*)\)/m); if(!m){console.log("");process.exit(0);}
  console.log(m[1].trim());
' "$1"; }
E2ET2A="$E2EFIX/handoff-t2-default.sh"; _h4="$(cksum < "$E2EDRIVE/handoff-$E2EID.sh")"
e2e bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master --src-repo "$E2ESRC" \
    --drive "$E2EDRIVE" --salida "$E2ET2A" >/dev/null 2>&1
t2a="$(_t2arr "$E2ET2A")"
{ [ -f "$E2ET2A" ] && printf '%s' "$t2a" | grep -q 'hilo-mental-actual.md' \
    && printf '%s' "$t2a" | grep -q 'conocimiento-propio.local.md'; } \
  && ok "(e2e) M1: hilo-mental-actual.md viaja en el T2_LOCAL por DEFAULT (junto a identidad/autorizaciones)" \
  || bad "(e2e) M1: el default de T2_LOCAL no trae el hilo: [$t2a]"
{ [ -f "$E2ET2A" ] && [ "$(cksum < "$E2EDRIVE/handoff-$E2EID.sh")" = "$_h4" ]; } \
  && ok "(e2e) H4: --salida SÍ se respeta (el handoff salió donde se pidió, no en el Drive por default)" \
  || bad "(e2e) H4: --salida no funcionó"

E2ET2B="$E2EFIX/handoff-t2-suma.sh"
e2e bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master --src-repo "$E2ESRC" \
    --drive "$E2EDRIVE" --salida "$E2ET2B" --t2-local extra-del-operador.local.md >/dev/null 2>&1
t2b="$(_t2arr "$E2ET2B")"
{ printf '%s' "$t2b" | grep -q 'conocimiento-propio.local.md' \
    && printf '%s' "$t2b" | grep -q 'autorizaciones-vigentes.local.md' \
    && printf '%s' "$t2b" | grep -q 'hilo-mental-actual.md' \
    && printf '%s' "$t2b" | grep -q 'extra-del-operador.local.md'; } \
  && ok "(e2e) M2 CONTRA LA FALLA: --t2-local SUMA al default (identidad+autorizaciones+hilo+el nuevo, los 4)" \
  || bad "(e2e) M2: --t2-local siguió reemplazando el default (footgun sin arreglar): [$t2b]"

E2ET2C="$E2EFIX/handoff-t2-solo.sh"
e2e bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master --src-repo "$E2ESRC" \
    --drive "$E2EDRIVE" --salida "$E2ET2C" --t2-local-solo solo-esto.local.md >/dev/null 2>&1
t2c="$(_t2arr "$E2ET2C")"
{ printf '%s' "$t2c" | grep -q 'solo-esto.local.md' \
    && ! printf '%s' "$t2c" | grep -q 'conocimiento-propio.local.md' \
    && ! printf '%s' "$t2c" | grep -q 'hilo-mental-actual.md'; } \
  && ok "(e2e) --t2-local-solo SÍ reemplaza el default (el escape hatch explícito que M2 pedía)" \
  || bad "(e2e) --t2-local-solo no reemplazó el default: [$t2c]"
rm -f "$E2ET2A" "$E2ET2B" "$E2ET2C"

E2EH="$E2EDRIVE/handoff-$E2EID.sh"
E2EPRE="$E2EHOME/.claude/reubicar-preludio.sh"
e2e bash "$E2ESH" verificar "$E2EH" >/dev/null 2>&1 \
  && ok "(e2e) el subcomando 'verificar' acepta un handoff bueno" \
  || bad "(e2e) 'verificar' RECHAZA un handoff que el propio script acaba de generar"
# … y RECHAZA uno roto, con sintaxis impecable: sin el preludio (moriría en 'DST_CWD: unbound variable'), con un
# paso degradado a comentario, con CRLF, o que cree un symlink
r=""; for _q in preludio comentado crlf symlink; do
  Q=$_q node -e 'const fs=require("fs"),[h,p,o]=process.argv.slice(1);let s=fs.readFileSync(h,"utf8"),t=s;const q=process.env.Q;
    if(q==="preludio")t=s.replace(fs.readFileSync(p,"utf8"),()=>"");
    if(q==="comentado")t=s.split("\n").map(l=>l.includes("chmod 600")||l.includes("S4-2c")?"# "+l:l).join("\n")+"\n";
    if(q==="crlf")t=s.replace("\n","\r\n");
    if(q==="symlink")t=s+"\nln -s /a /b\n";
    if(t===s)process.exit(9);fs.writeFileSync(o,t)' "$E2EH" "$E2EPRE" "$E2EFIX/roto.sh" || r="$r [$_q: no se montó]"
  e2e bash "$E2ESH" verificar "$E2EFIX/roto.sh" >/dev/null 2>&1 && r="$r [$_q]"; done
[ -z "$r" ] && ok "(e2e) 'verificar' rechaza un handoff sin preludio, con un paso comentado, con CRLF o que crea un symlink" || bad "(e2e) 'verificar' aceptó un handoff roto:$r"
# ── PREFLIGHT DE CAPACIDAD: un cortex INSTALADO más viejo que el skill se detecta ANTES, no a media
#    mudanza. Un bin instalado puede ir atrás y no traer ni `--git-branch` ni
#    `rewriteTranscriptStream`, las dos cosas que S4 invoca DESPUÉS del punto de no retorno.
E2EBINVIEJO="$E2EFIX/bin-viejo"
mkdir -p "$E2EBINVIEJO"
cp "$E2EBIN/session-lib.js" "$E2EBIN/session-move.js" "$E2EBIN/session-export.js" "$E2EBINVIEJO/"
# se le AMPUTA la capacidad, no se le cambia la fecha: el gate mide lo que el guion invoca
sed -i.bak 's/--git-branch/--rama-vieja/g' "$E2EBINVIEJO/session-move.js" && rm -f "$E2EBINVIEJO/session-move.js.bak"
E2ECAP="$E2EFIX/cap.log"
env -u REUBICAR_MODO HOME="$E2EHOME" CLAUDE_CONFIG_DIR="$E2EHOME/.claude" CORTEX_BIN="$E2EBINVIEJO"      bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master --src-repo "$E2ESRC"      --drive "$E2EDRIVE" > "$E2ECAP" 2>&1; rc=$?
{ [ "$rc" -ne 0 ] && grep -q 'MÁS VIEJA que este skill' "$E2ECAP"; } \
  && ok "(e2e) si el bin instalado no trae lo que el guion invoca, no genera el handoff y lo dice" \
  || bad "(e2e) con un session-move.js SIN --git-branch no frenó por capacidad (rc=$rc): $(tail -2 "$E2ECAP" | tr '\n' ' ')"
# ── `clasificar`: la EVIDENCIA de la Decisión #2. Reemplazó a un `grep -rilEv` de palabras de stack que
#    devolvía 44 de 43 memorias — un descubrimiento que no descarta nada no descubre
#    nada, y empujó a inventar el corte. Se prueba que las CUATRO señales aparecen y que NO hay veredicto.
E2ECLAS="$E2EFIX/clasificar.log"
mkdir -p "$E2ESRC/.claude/memory" "$E2EDST/.claude/memory"
cat > "$E2ESRC/.claude/memory/con-descripcion.md" <<'MEMEOF'
---
name: con-descripcion
description: "una memoria que dice de que es en sus propias palabras"
---
cuerpo
MEMEOF
printf '# Solo un encabezado
' > "$E2ESRC/.claude/memory/solo-encabezado.md"
printf 'linea suelta sin frontmatter ni encabezado
' > "$E2ESRC/.claude/memory/sin-nada.md"
printf 'secreto de identidad
' > "$E2ESRC/.claude/memory/identidad.local.md"
printf 'ya migrada
' > "$E2ESRC/.claude/memory/ya-en-destino.md"
printf 'ya migrada
' > "$E2EDST/.claude/memory/ya-en-destino.md"
git -C "$E2ESRC" add .claude/memory/con-descripcion.md >/dev/null 2>&1
git -C "$E2ESRC" -c user.email=t@t -c user.name=t commit -q -m "mem" >/dev/null 2>&1
e2e bash "$E2ESH" clasificar --src-repo "$E2ESRC" --dst-repo "$E2EDST" > "$E2ECLAS" 2>&1
grep -q 'una memoria que dice de que es' "$E2ECLAS" \
  && ok "(e2e) clasificar: extrae el 'description' del frontmatter (la memoria hablando de sí misma)" \
  || bad "(e2e) clasificar: no extrajo el description del frontmatter"
grep -qxE ' +Solo un encabezado' "$E2ECLAS" \
  && ok "(e2e) clasificar: sin frontmatter cae al encabezado" || bad "(e2e) clasificar: no cayó al encabezado"
grep -q 'linea suelta sin frontmatter' "$E2ECLAS" \
  && ok "(e2e) clasificar: sin description NI encabezado muestra la primera línea útil (no un 'ábrela')" \
  || bad "(e2e) clasificar: no mostró la primera línea útil"
grep -qE '^identidad\.local\.md.*SENSIBLE' "$E2ECLAS" \
  && ok "(e2e) clasificar: marca el sufijo .local como canal SENSIBLE (T2 por convención)" \
  || bad "(e2e) clasificar: no marcó el .local como sensible"
grep -qE '^ya-en-destino\.md +[0-9]+ +YA' "$E2ECLAS" \
  && ok "(e2e) clasificar: distingue lo que YA está en el destino (§1.0.1: nada que mover)" \
  || bad "(e2e) clasificar: no marcó la que ya está en el destino"
{ grep -qE '^con-descripcion\.md.* git ' "$E2ECLAS" && grep -qE '^identidad\.local\.md.* ign ' "$E2ECLAS"; } \
  && ok "(e2e) clasificar: distingue versionada (git) de gitignored (ign) — el aviso del duplicado que drifta" \
  || bad "(e2e) clasificar: no distingue el canal git/ign en el origen"
command rm -f "$E2ESRC/.claude/memory"/*.md "$E2EDST/.claude/memory/ya-en-destino.md"
# ── `paridad` (G-PARITY ejecutable). Era otro bloque de markdown, y al CORRERLO aparecieron dos defectos
#    que la lectura no vio: (a) exigía `.claude/settings.json` en TODO destino, contradiciendo la norma dura
#    «repo PERSONAL: guards por-repo NUNCA» ⇒ bloqueaba un destino correcto y empujaba a crear el drift que
#    la norma prohíbe; (b) reportaba «FALTA» sobre T2 que estaba en el bundle esperando a S5.
E2EPAR="$E2EFIX/paridad.log"
printf '{"hooks":{}}\n' > "$E2EHOME/.claude/settings.json"    # simula el install GLOBAL de la máquina
printf 'contenido igual\n' > "$E2ESRC/.claude/memory/t1-migrada.md"
printf 'contenido igual\n' > "$E2EDST/.claude/memory/t1-migrada.md"
printf 'solo en el origen\n' > "$E2ESRC/.claude/memory/t1-pendiente.md"
printf 'sensible\n' > "$E2ESRC/.claude/memory/secreta.local.md"
E2EBUNDLE="$E2EFIX/bundle.tgz"
tar -C "$E2ESRC/.claude/memory" -czf "$E2EBUNDLE" secreta.local.md
# (1) destino PERSONAL (sin marca) + T1 presente + T2 en el bundle ⇒ VERDE
if e2e bash "$E2ESH" paridad --src-repo "$E2ESRC" --dst-repo "$E2EDST" --bundle "$E2EBUNDLE" \
     --t1 t1-migrada.md --t2-local secreta.local.md > "$E2EPAR" 2>&1; then
  ok "(e2e) paridad: destino PERSONAL sin settings.json pasa VERDE (la norma prohíbe guards por-repo ahí)"
else
  bad "(e2e) paridad: bloqueó un destino PERSONAL correcto: $(grep -E 'FALTA' "$E2EPAR" | head -2 | tr '\n' ' ')"
fi
# T4 por EFECTO (exit code), dos direcciones: con install global (~/.claude/settings.json) paridad pasa —lo
# probó (1)—; SIN él bloquea (el master despertaría sin candados). No se mide la redacción de la salida.
mv "$E2EHOME/.claude/settings.json" "$E2EHOME/.claude/settings.json.off"
if e2e bash "$E2ESH" paridad --src-repo "$E2ESRC" --dst-repo "$E2EDST" --bundle "$E2EBUNDLE" \
     --t1 t1-migrada.md --t2-local secreta.local.md > "$E2EPAR" 2>&1; then
  bad "(e2e) paridad: T4 pasó SIN install global — el master despertaría sin candados"
else
  ok "(e2e) paridad: T4 bloquea sin install global y pasa con él (efecto, dos direcciones)"
fi
mv "$E2EHOME/.claude/settings.json.off" "$E2EHOME/.claude/settings.json"
grep -qE '^  pend  secreta\.local\.md' "$E2EPAR" \
  && ok "(e2e) paridad: un T2 que viaja en el bundle es 'pend' (lo deposita S5), no un fallo" \
  || bad "(e2e) paridad: cuenta como FALTA un T2 que está en el bundle esperando a S5"
# (3) un T1 que sigue solo en el origen ⇒ FALTA de verdad
e2e bash "$E2ESH" paridad --src-repo "$E2ESRC" --dst-repo "$E2EDST" \
     --t1 t1-pendiente.md --t2-local secreta.local.md > "$E2EPAR" 2>&1; rc=$?
{ [ "$rc" -ne 0 ] && grep -qE '^  FALTA t1-pendiente\.md' "$E2EPAR"; } \
  && ok "(e2e) paridad: un T1 ausente del destino sí es FALTA (sin bundle que lo excuse)" \
  || bad "(e2e) paridad: no frenó por un T1 ausente del destino (rc=$rc)"
# (4) --t2-local SUMA: agregar un archivo no deja de medir la identidad; --t2-local-solo sí acota la lista
echo id > "$E2ESRC/.claude/memory/conocimiento-propio.local.md"; r=""
e2e bash "$E2ESH" paridad --src-repo "$E2ESRC" --dst-repo "$E2EDST" --bundle "$E2EBUNDLE" --t2-local secreta.local.md > "$E2EFIX/p4.log" 2>&1 && r="$r [verde sin la identidad]"
grep -q 'FALTA conocimiento-propio.local.md' "$E2EFIX/p4.log" || r="$r [no la reportó]"
e2e bash "$E2ESH" paridad --src-repo "$E2ESRC" --dst-repo "$E2EDST" --bundle "$E2EBUNDLE" --t2-local-solo secreta.local.md >/dev/null 2>&1 || r="$r [--t2-local-solo no acotó]"
[ -z "$r" ] && ok "(e2e) paridad: agregar un archivo con --t2-local no deja de medir la identidad" || bad "(e2e) paridad: --t2-local dejó de medir la identidad:$r"
grep -q 'rama: DevelopUnjordi' "$E2EPAR" \
  && ok "(e2e) paridad: declara la RAMA del destino (un FALTA puede ser el working tree rotando)" \
  || bad "(e2e) paridad: no declara la rama del destino"
command rm -f "$E2ESRC/.claude/memory"/*.md "$E2EDST/.claude/memory/t1-migrada.md"

# el nombre final sigue el patrón del exportador: '<x>-master' o '<x>-master-<alfanumérico>'
r=""; for _n in otro-master claudio-master-3000; do e2e bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master --nombre-nuevo "$_n" --src-repo "$E2ESRC" --drive "$E2EDRIVE" --salida "$E2EFIX/nombre.sh" >/dev/null 2>&1 || r="$r [rechazó $_n]"; done
for _n in otro mi-master-plan.md; do e2e bash "$E2ESH" --id "$E2EID" --dst-repo "$E2EDST" --master-name viejo-master --nombre-nuevo "$_n" --src-repo "$E2ESRC" --drive "$E2EDRIVE" --salida "$E2EFIX/nombre.sh" >/dev/null 2>&1 && r="$r [aceptó $_n]"; done
[ -z "$r" ] && ok "(e2e) acepta los nombres que el exportador reconoce como master, y solo esos" || bad "(e2e) el nombre final no sigue el patrón del exportador:$r"

# el ID se interpola en rutas ⇒ se valida su forma, y los obligatorios no tienen default
r="$(e2e bash "$E2ESH" --dst-repo "$E2EDST" --master-name x --src-repo "$E2ESRC" --drive "$E2EDRIVE" 2>&1)" && r="generó"
printf '%s' "$r" | grep -q 'falta --id' && ok "(e2e) sin --id no genera, y lo dice" || bad "(e2e) sin --id no frenó por eso"
r="$(e2e bash "$E2ESH" --id '../fuera' --dst-repo "$E2EDST" --master-name x-master --src-repo "$E2ESRC" --drive "$E2EDRIVE" 2>&1)" && r="generó"
printf '%s' "$r" | grep -q 'caracteres fuera de' && ok "(e2e) rechaza un --id que no es [A-Za-z0-9._-] (se interpola en rutas)" || bad "(e2e) no frenó por un --id con '/'"
# ── dry: los gates pasan y NADA se muta ──
if [ -f "$E2EH" ]; then
  E2EDRY="$E2EFIX/dry.log"
  if e2e env REUBICAR_MODO=dry bash "$E2EH" > "$E2EDRY" 2>&1 && grep -q 'dry-run OK' "$E2EDRY"; then
    ok "(e2e) MODO=dry corre limpio y declara el plan"
  else
    bad "(e2e) el dry-run falló: $(tail -2 "$E2EDRY" | tr '\n' ' ')"
  fi
  [ -f "$E2EJSONL" ] && ok "(e2e) el dry NO movió el transcript" || bad "(e2e) el dry mutó el transcript"
  # ── G-QUIESCE afinado: mide lo que la mudanza PUEDE PISAR, no "cualquier sesión de Claude viva".
  #    Antes bloqueaba por un master trabajando en OTRO repo, que no tiene forma de tocar esta mudanza:
  #    el humano tenía que interrumpir su trabajo por un proxy. Ahora bloquea solo por los slugs de
  #    origen/destino, y la relajación se sostiene en que masters.json y el mapa de alias van BAJO LOCK.
  mkdir -p "$E2EHOME/.claude/projects/-slug-de-otro-repo"
  printf '{"type":"user","cwd":"/otro"}\n' > "$E2EHOME/.claude/projects/-slug-de-otro-repo/aaaaaaaa-0000-0000-0000-0000000000aa.jsonl"
  E2EQ="$E2EFIX/quiesce.log"
  if e2e env REUBICAR_MODO=dry bash "$E2EH" > "$E2EQ" 2>&1 && grep -q 'OTROS slugs' "$E2EQ"; then
    ok "(e2e) G-QUIESCE AVISA (no bloquea) por una sesión viva en un repo ajeno a la mudanza"
  else
    bad "(e2e) G-QUIESCE bloquea por una sesión que no puede tocar la mudanza: $(tail -2 "$E2EQ" | tr '\n' ' ')"
  fi
  e2e env REUBICAR_MODO=dry REUBICAR_QUIESCE_ESTRICTO=1 bash "$E2EH" >/dev/null 2>&1 \
    && bad "(e2e) REUBICAR_QUIESCE_ESTRICTO=1 no restauró el todo-o-nada" \
    || ok "(e2e) REUBICAR_QUIESCE_ESTRICTO=1 restaura el todo-o-nada (cero sesiones vivas)"
  # … y en el slug DESTINO sí bloquea: ahí la colisión es real (el .jsonl del destino, el depósito T2)
  mkdir -p "$E2EHOME/.claude/projects/$E2ENSLUG"
  printf '{"type":"user","cwd":"/x"}\n' > "$E2EHOME/.claude/projects/$E2ENSLUG/bbbbbbbb-0000-0000-0000-0000000000bb.jsonl"
  e2e env REUBICAR_MODO=dry bash "$E2EH" > "$E2EQ" 2>&1; rc=$?
  { [ "$rc" -ne 0 ] && grep -q 'ORIGEN o de DESTINO' "$E2EQ"; } \
    && ok "(e2e) G-QUIESCE BLOQUEA por una sesión ajena viva en el slug de origen/destino" \
    || bad "(e2e) G-QUIESCE no bloqueó por la sesión viva del slug DESTINO (rc=$rc)"
  command rm -f "$E2EHOME/.claude/projects/$E2ENSLUG/bbbbbbbb-0000-0000-0000-0000000000bb.jsonl" \
               "$E2EHOME/.claude/projects/-slug-de-otro-repo/aaaaaaaa-0000-0000-0000-0000000000aa.jsonl"
  # ── F2 · el HILO del master viaja en el bundle T2 y el DESTINO ya tiene el SUYO (caso NORMAL, no
  #    excepcional: el mismo master escribe un hilo distinto en cada repo donde trabaja). Antes de este
  #    cambio, esa diferencia era un CONFLICTO T2 y ABORTABA la mudanza pidiendo merge manual de un
  #    archivo volátil — un gate que dispara siempre. Ahora se CO-UBICA.
  E2ET2D="$E2EFIX/t2src"; mkdir -p "$E2ET2D"
  printf '%s\n' 'HILO-DEL-MASTER-QUE-VIAJA' '> Última actualización: 2026-09-11 · rama vieja · nivel COMPLETO.' > "$E2ET2D/hilo-mental-actual.md"
  printf '%s\n' 'identidad-del-master' > "$E2ET2D/conocimiento-propio.local.md"
  echo x > "$E2ET2D/autorizaciones-vigentes.local.md"   # la MISMA que ya tendrá el destino: idéntica no es conflicto
  tar -C "$E2ET2D" -czf "$E2EDRIVE/$E2EID.brain-local.tgz" .
  printf '%s\n' 'HILO-PROPIO-DEL-DESTINO' '> Última actualización: 2026-09-11 · rama destino · nivel ligero.' > "$E2EDST/.claude/memory/hilo-mental-actual.md"
  # ── lo que el DESTINO rechazaría aborta ANTES de mover, en dry y en full, con todo como estaba ──
  e2e_frena() {  # <nombre> <texto que debe decir> : corre dry y full; ambos deben abortar sin mutar nada
    local _m _antes; _antes="$(cat "$E2EJSONL" "$E2EHOME/.claude/masters.json")"
    for _m in dry full; do
      e2e env REUBICAR_MODO=$_m REUBICAR_LIVENESS_OK=1 REUBICAR_QUIESCE_OK=1 bash "$E2EH" > "$E2EFIX/frena.log" 2>&1 && r="$r [$1: $_m no abortó]"
      grep -q "$2" "$E2EFIX/frena.log" || r="$r [$1: $_m no dijo la causa]"
    done
    { [ "$(cat "$E2EJSONL" "$E2EHOME/.claude/masters.json" 2>/dev/null)" = "$_antes" ] && [ ! -e "$E2EHOME/.claude/projects/$E2ENSLUG/$E2EID.jsonl" ] \
        && [ -f "$E2EDRIVE/$E2EID.brain-local.tgz" ]; } || r="$r [$1: dejó la mudanza a medias]"; }
  E2EM="$E2EDST/.claude/memory"; r=""
  e2e_frena 'sin .gitignore' "FUGA: '.claude/memory/conocimiento-propio.local.md' quedaría SIN ignorar"
  printf '%s\n' '.claude/memory/*.local.md' '.claude/memory/hilo-mental-actual.md' >> "$E2EDST/.gitignore"
  e2e_frena 'hilo co-ubicado sin ignorar' "FUGA: '.claude/memory/hilo-mental-actual.nuevo-master.md' quedaría SIN ignorar"
  printf '%s\n' '.claude/memory/hilo-mental-*' >> "$E2EDST/.gitignore"
  [ ! -e "$E2EM/conocimiento-propio.local.md" ] || r="$r [depositó lo sensible]"
  [ -z "$r" ] && ok "(e2e) si lo sensible quedaría sin ignorar en el destino, aborta antes de mover y no deposita nada" || bad "(e2e) la fuga no se detectó a tiempo:$r"
  r=""; echo x > "$E2EM/autorizaciones-vigentes.local.md"; echo x > "$E2EM/hilo-mental-actual-overflow.md"   # el 2º no viaja en el bundle
  for _n in autorizaciones-vigentes.local.md hilo-mental-actual-overflow.md; do
    git -C "$E2EDST" add -f ".claude/memory/$_n"
    e2e_frena "trackeado $_n" "FUGA: '.claude/memory/$_n' está trackeado"
    git -C "$E2EDST" rm -q --cached ".claude/memory/$_n"; done
  rm -f "$E2EM/hilo-mental-actual-overflow.md"
  [ -z "$r" ] && ok "(e2e) si el destino ya trackea un archivo sensible, aborta antes de mover" || bad "(e2e) no frenó por un archivo sensible trackeado:$r"
  r=""; echo 'identidad-DISTINTA' > "$E2EM/conocimiento-propio.local.md"
  e2e_frena 'identidad distinta' "CONFLICTO T2: 'conocimiento-propio.local.md'"
  [ "$(cat "$E2EM/conocimiento-propio.local.md")" = 'identidad-DISTINTA' ] || r="$r [pisó la identidad del destino]"
  rm -f "$E2EM/conocimiento-propio.local.md"
  [ -z "$r" ] && ok "(e2e) si la identidad del destino es distinta, aborta antes de mover y no la pisa" || bad "(e2e) el conflicto de identidad no frenó a tiempo:$r"
  r=""; ln -s /tmp "$E2EDST/.claude/enlace"; e2e_frena 'symlink' 'SYMLINKS en el .claude del destino'; rm "$E2EDST/.claude/enlace"
  [ -z "$r" ] && ok "(e2e) un symlink en el .claude del destino frena antes de mover" || bad "(e2e) el symlink del destino no frenó a tiempo:$r"

  # ── full: los pasos DESTRUCTIVOS, con sus dos citas humanas ──
  E2EFULL="$E2EFIX/full.log"
  if e2e env REUBICAR_LIVENESS_OK=1 REUBICAR_QUIESCE_OK=1 bash "$E2EH" > "$E2EFULL" 2>&1 \
     && grep -q 'Pasos DESTRUCTIVOS verificados' "$E2EFULL"; then
    ok "(e2e) MODO=full ejecuta S3→S4→S5 y TODAS las postcondiciones aseveran en verde"
  else
    bad "(e2e) los pasos destructivos fallaron: $(tail -4 "$E2EFULL" | tr '\n' ' ')"
  fi
  [ -f "$E2EHOME/.claude/projects/$E2ENSLUG/$E2EID.jsonl" ] && [ ! -f "$E2EJSONL" ] \
    && ok "(e2e) el transcript vive en el slug NUEVO y el viejo quedó barrido (quirúrgico)" \
    || bad "(e2e) el transcript no quedó en el slug nuevo, o el viejo sobrevivió"
  # ── H1 SIDECAR, de punta a punta: viajó con el .jsonl real y G-SIDECAR lo confirmó en verde ──
  E2ESIDEDST="$E2EHOME/.claude/projects/$E2ENSLUG/$E2EID"
  { [ -f "$E2ESIDEDST/subagents/agent-1.jsonl" ] && [ -f "$E2ESIDEDST/tool-results/tr1.json" ] \
      && [ -f "$E2ESIDEDST/workflows/wf1.json" ] && [ ! -e "$E2ESIDE" ]; } \
    && ok "(e2e) H1: el sidecar (subagents/tool-results/workflows) viajó con el .jsonl en la mudanza REAL" \
    || bad "(e2e) H1: el sidecar quedó huérfano o incompleto en la mudanza real"
  # ── F2 · política del HILO en la mudanza: CO-UBICAR, no abortar ni pisar ──────────────────────────
  grep -q 'HILO-PROPIO-DEL-DESTINO' "$E2EDST/.claude/memory/hilo-mental-actual.md" \
    && ok "(e2e) F2: el hilo PROPIO del destino quedó INTACTO (el del master no lo pisó)" \
    || bad "(e2e) F2: el hilo del destino fue sobrescrito por el del master"
E2ECO="$E2EDST/.claude/memory/hilo-mental-actual.nuevo-master.md"
  { [ -f "$E2ECO" ] && grep -q 'HILO-DEL-MASTER-QUE-VIAJA' "$E2ECO"; } \
    && ok "(e2e) F2 CONTRA LA FALLA: el hilo del master aterrizó CO-UBICADO ('hilo-mental-actual.<master>.md') — antes la mudanza ABORTABA pidiendo reconciliación humana" \
    || bad "(e2e) F2 CONTRA LA FALLA: no hay hilo co-ubicado en el destino (¿abortó, o lo pisó?)"
  grep -q 'identidad-del-master' "$E2EDST/.claude/memory/conocimiento-propio.local.md" 2>/dev/null \
    && ok "(e2e) F2: la IDENTIDAD (T2 de verdad) sí se depositó — la excepción del hilo no aflojó el resto de T2" \
    || bad "(e2e) F2: no se depositó conocimiento-propio.local.md"
  # Y la regla DURA sigue viva donde nació: un T2 de IDENTIDAD que difiere SÍ aborta.
  printf '%s\n' 'identidad-DISTINTA-en-el-destino' > "$E2EDST/.claude/memory/conocimiento-propio.local.md"
  command mv -f "$E2EDRIVE/$E2EID.brain-local.tgz.aplicado" "$E2EDRIVE/$E2EID.brain-local.tgz" 2>/dev/null
  E2ECONF="$E2EFIX/t2-conflicto.log"
  if e2e env REUBICAR_LIVENESS_OK=1 REUBICAR_QUIESCE_OK=1 bash "$E2EH" > "$E2ECONF" 2>&1; then
    bad "(e2e) F2 CONTRA LA FALLA: un T2 de IDENTIDAD distinto en el destino NO abortó (la excepción del hilo se comió la regla)"
  else
    grep -q 'CONFLICTO T2' "$E2ECONF" \
      && ok "(e2e) F2 CONTRA LA FALLA: identidad/autorizaciones que DIFIEREN siguen abortando (la excepción es SOLO del hilo)" \
      || bad "(e2e) F2: abortó, pero no por el conflicto de T2: $(tail -2 "$E2ECONF" | tr '\n' ' ')"
  fi
  printf '%s\n' 'identidad-del-master' > "$E2EDST/.claude/memory/conocimiento-propio.local.md"
  command mv -f "$E2EDRIVE/$E2EID.brain-local.tgz" "$E2EDRIVE/$E2EID.brain-local.tgz.aplicado" 2>/dev/null
  # G-PARITY (subcomando) entiende el co-ubicado: medir 'idéntico' daría ROTA en el 100% de las mudanzas
  E2EPARH="$E2EFIX/paridad-hilo.log"
  if e2e bash "$E2ESH" paridad --src-repo "$E2ESRC" --dst-repo "$E2EDST" > "$E2EPARH" 2>&1; then
    grep -q 'CO-UBICADO como hilo-mental-actual.nuevo-master.md' "$E2EPARH" \
      && ok "(e2e) F2: G-PARITY reconoce el hilo CO-UBICADO como presencia válida (y lo dice con su nombre)" \
      || bad "(e2e) F2: G-PARITY no reconoció el co-ubicado: $(grep -i hilo "$E2EPARH" | head -2 | tr '\n' ' ')"
  else
    bad "(e2e) F2: G-PARITY bloqueó tras una mudanza correcta: $(grep -E 'FALTA|ROTA' "$E2EPARH" | head -2 | tr '\n' ' ')"
  fi
  # el target es relativo a $HOME o absoluto: se mide a qué carpeta LLEGA
  IFS='|' read -r _en _et <<<"$(jq -r --arg id "$E2EID" '.masters[]|select(.id==$id)|.name+"|"+.target' "$E2EHOME/.claude/masters.json")"
  { [ "$_en" = nuevo-master ] && [ "$(cd "$E2EHOME" && cd "$_et" 2>/dev/null && pwd -P)" = "$E2EDSTP" ]; } \
    && ok "(e2e) el roster LOCAL ~/.claude/masters.json quedó con el nombre NUEVO y apuntando al destino" \
    || bad "(e2e) el roster local no refleja el renombre o sigue apuntando al repo viejo"
  { gzip -dc "$E2EDRIVE/$E2EID.jsonl.gz" 2>/dev/null | grep -qF "\"cwd\":\"$E2ESRCP\"" && [ "$(jq -r .label "$E2EDRIVE/$E2EID.meta.json" 2>/dev/null)" = nuevo-master ]; } \
    && ok "(e2e) antes de mover dejó en el Drive el respaldo de la sesión, con el nombre nuevo" \
    || bad "(e2e) no quedó en el Drive el respaldo previo a la mudanza, o lleva el nombre viejo"
  # Opción A (#2): el masters.json COMPARTIDO del Drive es legacy read-only → reubicar lo deja INTACTO (viejo-master)
  [ "$(jq -r --arg id "$E2EID" '.masters[]|select(.id==$id)|.name' "$E2EDRIVE/masters.json")" = viejo-master ] \
    && ok "(e2e) el masters.json del Drive quedó INTACTO (legacy read-only; reubicar ya no lo escribe)" \
    || bad "(e2e) reubicar TOCÓ el masters.json del Drive (Opción A lo prohíbe)"
  [ "$(HOME="$E2EHOME" CLAUDE_CONFIG_DIR="$E2EHOME/.claude" node -e 'const a=require(process.argv[1]).sessionAliases();process.stdout.write(a[process.argv[2]]||"")' "$E2EBIN/session-lib.js" "$E2EID")" = nuevo-master ] \
    && ok "(e2e) el alias de la sesión quedó en el nombre NUEVO" || bad "(e2e) el alias no se actualizó"
  # ── re-entrancia: el guion se re-corre sin romper (detecta el estado, no adivina) ──
  e2e env REUBICAR_LIVENESS_OK=1 REUBICAR_QUIESCE_OK=1 bash "$E2EH" > "$E2EFIX/full2.log" 2>&1 \
    && grep -q 'ya movido' "$E2EFIX/full2.log" \
    && ok "(e2e) re-correr el full es idempotente (reanuda por ESTADO desde S4 paso 3)" \
    || bad "(e2e) re-correr el full rompe o no detecta que ya se movió"
  # ── s7: las invariantes siguen en pie después del QA (un resume MUTA) ──
  e2e env REUBICAR_MODO=s7 REUBICAR_QUIESCE_OK=1 bash "$E2EH" > "$E2EFIX/s7.log" 2>&1 \
    && grep -q 'S7 verificado' "$E2EFIX/s7.log" \
    && ok "(e2e) MODO=s7 re-verifica las invariantes tras el QA" \
    || bad "(e2e) el s7 falló: $(tail -2 "$E2EFIX/s7.log" | tr '\n' ' ')"
  # ── G-SIDECAR CONTRA LA FALLA: si algo deja un sidecar huérfano en el slug VIEJO (p. ej. una
  #    regresión futura de session-move.js), la POSTCONDICIÓN debe abortar — no depender SOLO de que
  #    session-move.js se porte bien. Se fabrica el orfanato a mano y se re-corre s7.
  mkdir -p "$E2ESIDE/subagents"; echo '{"huerfano":1}' > "$E2ESIDE/subagents/agent-huerfano.jsonl"
  E2ESIDLOG="$E2EFIX/s7-sidecar-huerfano.log"
  if e2e env REUBICAR_MODO=s7 REUBICAR_QUIESCE_OK=1 bash "$E2EH" > "$E2ESIDLOG" 2>&1; then
    bad "(e2e) G-SIDECAR CONTRA LA FALLA: con un sidecar huérfano en el slug viejo, s7 debía ABORTAR y no lo hizo"
  else
    grep -q 'G-SIDECAR' "$E2ESIDLOG" \
      && ok "(e2e) G-SIDECAR CONTRA LA FALLA: un sidecar huérfano en el slug viejo hace ABORTAR a s7" \
      || bad "(e2e) s7 abortó, pero no por G-SIDECAR: $(tail -2 "$E2ESIDLOG" | tr '\n' ' ')"
  fi
  rm -rf "$E2ESIDE"   # limpio el orfanato fabricado: no debe interferir con el resto de la suite
  # ── las citas humanas son GATES REALES, no adorno ──
  r=""; e2e env REUBICAR_LIVENESS_OK=1 bash "$E2EH" 2>&1 | grep -q 'falta la CITA HUMANA de G-QUIESCE' || r="$r [quiesce]"
  e2e env REUBICAR_QUIESCE_OK=1 bash "$E2EH" 2>&1 | grep -q 'falta la CITA HUMANA de G-LIVENESS' || r="$r [liveness]"
  [ -z "$r" ] && ok "(e2e) sin cualquiera de las dos citas humanas, la mudanza se BLOQUEA" || bad "(e2e) la mudanza corrió sin una cita humana:$r"
fi
rm -rf "$E2EFIX"
fi
