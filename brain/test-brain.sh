#!/usr/bin/env bash
# test-brain.sh — pruebas VERSIONADAS y REPETIBLES del cerebro (cortex). No toca tu ~/.claude:
# todo corre contra un $HOME FALSO aislado (mktemp) que se borra al final.
#
# Cubre:
#   (b) gate de delegación: casos gratis / incluido / metered(overage) / metered(externo) /
#       desconocido, el ciclo gate→registrar→gate-silencioso, y la transición dentro/fuera de la
#       ventana de 5h (incluido → metered al agotarse la ventana).
#   (b5) compactación: precompact RETIRADO (ya no existe el .sh) + rehidratar-hilo inyecta/silencia
#        según exista el hilo, con gate de frescura (viejo/otra-rama → "⚠️ posiblemente OBSOLETO").
#   (c) idempotencia: install-brain.sh corrido 2× contra el $HOME falso → cada hook queda 1× en
#       settings.json y hay 1 solo bloque de normas en CLAUDE.md.
#
# NOTA anti-auto-bloqueo: este script NO escribe el literal del comando de merge de GitLab en sus
# pruebas (lo arma partido) para no disparar el guard global merge-squash-guard sobre sí mismo.
set -u

# HERMÉTICO: ninguna prueba debe alcanzar la carpeta REAL de sesiones (un publicar-roster/seed que herede
# CLAUDE_SESSIONS_DRIVE/_LOCAL del entorno filtraría fixtures a ~/claude-sessions — pasó el 2026-10-14).
unset CLAUDE_SESSIONS_DRIVE CLAUDE_SESSIONS_LOCAL 2>/dev/null || true

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HOOKS="$SCRIPT_DIR/hooks"
INSTALLER="$SCRIPT_DIR/install-brain.sh"
# cortex_state_dir: ruta determinista del dir de estado del cerebro, calculada IGUAL que los hooks (misma
# función), para que las baterías de sellos no la busquen con find (find encontraría otra cosa o nada).
. "$HOOKS/estado-cerebro-comun.sh" 2>/dev/null
unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE GITLAB_HOST   # la configuración de quien corre la suite no decide el resultado
unset CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID CLAUDE_INTEGRACION_BASE   # lo que una sesión de Claude le deja a sus comandos: con ellas, un script miraría el repo real

# CONTADOR inmune a subshells: muchos bloques corren sus aserciones dentro de `( … )`, donde un
# `PASS=$((PASS+1))` ocurre en el proceso hijo y muere con él (el padre nunca lo ve); un `bad` dentro de
# un subshell tampoco subiría $FAIL. Por eso el conteo real vive en un ARCHIVO (un `>>` sobrevive
# cualquier fork()), no en una variable — inmune a cualquier profundidad de subshell.
CALLLOG="$(mktemp "${TMPDIR:-/tmp}/brain-test-calllog.XXXXXX")"
ok()   { printf '  PASS: %s\n' "$1"; printf 'OK\n'  >> "$CALLLOG"; }
bad()  { printf '  FAIL: %s\n' "$1"; printf 'BAD\n' >> "$CALLLOG"; }

command -v jq >/dev/null 2>&1 || { echo "ERROR: se requiere jq para las pruebas"; exit 1; }

# $HOME falso aislado (se limpia al salir)
FAKEHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-test.XXXXXX")"
# stderr de toda la suite → archivo (se muestra al salir). Un helper que no existe da salida VACÍA, y un aserto de
# "silencio" pasaría sin haber probado nada: el lint del final lo busca aquí.
ERRLOG="$(mktemp "${TMPDIR:-/tmp}/brain-test-err.XXXXXX")"; exec 3>&2 2>"$ERRLOG"
cleanup() { exec 2>&3; cat "$ERRLOG" >&2; rm -rf "$FAKEHOME" "$CALLLOG" "$ERRLOG"; }
trap cleanup EXIT

echo "==> cortex test — \$HOME falso: $FAKEHOME"

# ── Sandbox BIN (B-11 / patrón #4): un PATH = ESPEJO de /usr/bin:/bin pero SIN glab/gh, para los casos que
# fijan PATH a /usr/bin:/bin. En Arch (cachy) glab/gh VIVEN en /usr/bin → acg/limpiar alcanzaban el glab REAL
# y la suite se colgó 1.5h en un `timeout glab` real. Con el espejo-sin-glab, glab/gh quedan AUSENTES
# (command -v falla → fail-safe determinista, sin red, sin cuelgue), preservando la disponibilidad de jq
# POR-MÁQUINA (no se agrega jq: el espejo refleja lo que cada máquina tiene en /usr/bin:/bin, así cada caso se
# comporta igual que hoy en esa máquina, solo sin el glab real) y sin estorbar los mocks ACG_EXTRA_BIN/FRONTBIN
# (viven en dirs aparte). Úsese como `PATH="$SBIN"` donde antes iba `/usr/bin:/bin`.
SBIN="$FAKEHOME/sandbox-bin"; mkdir -p "$SBIN"
for _d in /usr/bin /bin; do
  [ -d "$_d" ] || continue
  for _f in "$_d"/*; do [ -e "$_f" ] && ln -sf "$_f" "$SBIN/$(basename "$_f")" 2>/dev/null; done
done
rm -f "$SBIN/glab" "$SBIN/gh" "$SBIN/glab.exe" "$SBIN/gh.exe"   # el PUNTO de B-11: glab/gh NO alcanzables desde este PATH
# Verificación de sandbox: glab/gh NO deben resolverse bajo $SBIN (si están en /usr/bin, el espejo los habría
# copiado y el rm los quita; este aserto FALLA en cachy contra el código viejo, donde PATH="$SBIN" sí traía glab).
PATH="$SBIN" command -v glab >/dev/null 2>&1 && bad "B-11 sandbox: glab AÚN resoluble bajo \$SBIN (la suite puede colgarse en glab real)" || ok "B-11 sandbox: glab NO resoluble bajo \$SBIN (fail-safe determinista, sin cuelgue)"
PATH="$SBIN" command -v gh   >/dev/null 2>&1 && bad "B-11 sandbox: gh AÚN resoluble bajo \$SBIN" || ok "B-11 sandbox: gh NO resoluble bajo \$SBIN"
# ── sanidad: las utilidades que la lib/los scripts necesitan SÍ están en el espejo (si faltan, el espejo no sirve) ──
for _u in git awk grep sed; do PATH="$SBIN" command -v "$_u" >/dev/null 2>&1 || bad "B-11 sandbox: falta '$_u' en \$SBIN (el espejo de /usr/bin:/bin no lo trajo)"; done

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b) gate de delegación (\$HOME falso, snapshot de cuota de prueba) =="

CDIR="$FAKEHOME/.claude"
CACHE="$FAKEHOME/.cache/cortex"
CONS="$CDIR/delegacion-consentimiento.json"
mkdir -p "$CDIR" "$CACHE"
cp "$HOOKS/agentes-costo.json" "$CDIR/agentes-costo.json"

# escribe un state.json de prueba con el % de ventana 5h indicado (y una semanal)
write_state() {
  cat > "$CACHE/state.json" <<EOF
{
   "five_hour": { "percent": $1, "equiv_session_cost_usd": 2.48, "session_tokens_used": 3700000, "severity": "ok" },
   "weekly":     { "percent": 57, "equiv_weekly_cost_usd": 401, "weekly_tokens_used": 8000000, "severity": "warn", "week_start": "2026-06-10T00:00:00Z", "resets_at": "2026-06-17T00:00:00Z", "by_model": [ { "model": "sonnet", "percent": 40, "resets_at": "2026-06-17T00:00:00Z", "severity": "ok" } ] }
}
EOF
}

# corre el gate con el $HOME falso; devuelve su stdout
run_gate() {
  HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache" bash "$HOOKS/delegacion-gate.sh" <<<"$1"
}
# corre el registrador (materializa el consentimiento tras un ask aprobado). Recibe el mismo payload que el gate y le manda el
# PostToolUse real de ese uso. El tool_use_id sale de CADA evento capturado: si uno dejara de traerlo, el permiso no se guardaría.
run_registrar() {
  local e; e="$(jq -c --argjson p "$1" --slurpfile pre "$EVENTOS/pre-tool-use.json" '.session_id=$p.session_id | .tool_name=$p.tool_name | .tool_input=$p.tool_input
    | if ($p | has("tool_use_id") | not) then del(.tool_use_id) elif has("tool_use_id") and $p.tool_use_id != $pre[0].tool_use_id then .tool_use_id=$p.tool_use_id else . end' "$EVENTOS/post-tool-use.json")"
  HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache" bash "$HOOKS/delegacion-registrar.sh" <<<"$e"
}
is_ask()    { printf '%s' "$1" | jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1; }
is_silent() { [ -z "$(printf '%s' "$1" | tr -d '[:space:]')" ]; }
# El aviso al delegar (additionalContext) sale en CADA lanzamiento; un Task CONSENTIDO ya no es silencio,
# emite el aviso SIN ask. is_aviso_solo = trae el aviso y NO es ask.
is_aviso_solo() { printf '%s' "$1" | jq -e '.hookSpecificOutput | (.additionalContext // "" | test("Ningún agente entra a un servidor de producción")) and (.permissionDecision != "ask")' >/dev/null 2>&1; }
has_aviso()     { printf '%s' "$1" | jq -e '.hookSpecificOutput.additionalContext // "" | test("Ningún agente entra a un servidor de producción")' >/dev/null 2>&1; }

# El arnés construye sus PATHs restringidos ("sin jq") con symlinks a los binarios reales. Bajo el Bash
# tool de Claude Code, `grep` (y a veces otros coreutils) puede estar cableado como FUNCIÓN de shell
# exportada (envoltorio del harness), y ahí `command -v` devuelve el NOMBRE ("grep"), no una ruta: un
# `ln -s "$(command -v grep)"` crearía un symlink "grep -> grep" que se apunta a sí mismo y el binario
# "desaparece" del PATH restringido, de forma no determinista según el shell que lance la corrida. Por eso
# `_mkbin_real` resuelve SIEMPRE contra las rutas CANÓNICAS del sistema (nunca `command -v`, inmune a
# funciones de shell exportadas).
_mkbin_real() {   # _mkbin_real <dir-destino> <tool...>
  local dir="$1" t d; shift
  mkdir -p "$dir"
  for t in "$@"; do
    for d in /usr/bin /bin /usr/local/bin /opt/homebrew/bin; do
      if [ -x "$d/$t" ]; then ln -sf "$d/$t" "$dir/$t"; break; fi
    done
  done
}

# PreToolUse real (fixtures/eventos-claude) con los campos de un agente; sin [tool_use_id] se queda el del evento capturado.
EVENTOS="$SCRIPT_DIR/tests/fixtures/eventos-claude"
payload() { # payload <session> <subagent_type> <model> [tool_name=Task] [tool_use_id]
  jq -c --arg s "$1" --arg t "$2" --arg m "$3" --arg tn "${4:-Task}" --arg i "${5:-}" \
    '.session_id=$s | .tool_name=$tn
     | .tool_input={description:"Revisar", prompt:"Revisa el repo"} + (if $m=="" then {} else {model:$m} end) + (if $t=="" then {} else {subagent_type:$t} end)
     | if $i!="" and has("tool_use_id") then .tool_use_id=$i else . end' "$EVENTOS/pre-tool-use.json"
}

# Quien delega por primera vez ve QUÉ le va a costar: local, cubierto por su ventana, excedente o de pago por token.
ask_dice() { is_ask "$1" && printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -q "$2"; }
rm -f "$CONS"; write_state 19
out="$(run_gate "$(payload S1 ollama '')")"
ask_dice "$out" 'sin costo por token' && ok "costo · agente local → pregunta y dice que no cuesta" || bad "costo: agente local; got: $out"
out="$(run_gate "$(payload S1 '' sonnet)")"
ask_dice "$out" 'sin costo marginal' && ok "costo · Claude con ventana al 19% → pregunta y dice que ya está cubierto" || bad "costo: Claude dentro de la ventana; got: $out"
write_state 99
out="$(run_gate "$(payload S1 '' sonnet)")"
ask_dice "$out" 'OVERAGE' && ok "costo · Claude con ventana al 99% → pregunta y dice que es gasto extra" || bad "costo: Claude fuera de la ventana; got: $out"
out="$(run_gate "$(payload S1 '' gpt-4o)")"
ask_dice "$out" 'pago por token' && ok "costo · API externa → pregunta y dice que se paga por token" || bad "costo: API externa; got: $out"
out="$(run_gate "$(payload S1 general-purpose modelo-que-nadie-conoce)")"
ask_dice "$out" 'pago por token' && ok "costo · un modelo sin clasificar → se trata como de pago" || bad "costo: un modelo sin clasificar no se trató como de pago; got: $out"

# Un agente lanzado sin decir modelo (el caso más común) hereda el de la sesión, que viene en el evento. sin_modelo <% de la
# ventana> <modelo de la sesión>: el lanzamiento capturado de Claude Code (pre-tool-use-agente.json).
sin_modelo() { write_state "$1"; rm -rf "$CDIR"/.delegacion-ask.*.lock; run_gate "$(jq -c --arg m "$2" '.model=$m' "$EVENTOS/pre-tool-use-agente.json")"; }
_mr="$(jq -r .model "$EVENTOS/pre-tool-use-agente.json")"
o1="$(sin_modelo 19 "$_mr")"; o2="$(sin_modelo 99 "$_mr")"; o3="$(sin_modelo 19 modelo-que-nadie-conoce)"
ask_dice "$o1" 'sin costo marginal' && ask_dice "$o2" 'OVERAGE' && ask_dice "$o3" 'pago por token' \
  && ok "costo · agente sin modelo en la llamada → cuesta lo que el modelo de la sesión" || bad "costo: un agente que hereda el modelo de la sesión dijo otro costo; got: $o1 / $o2 / $o3"
rm -rf "$CDIR"/.delegacion-ask.*.lock "$CDIR/.delegacion-pregunta"


# Lo que no cuesta se autoriza UNA vez por computadora: en otra sesión ya no pregunta.
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 19
for _c in "local:ollama:" "Claude dentro de la ventana::sonnet"; do
  _n="${_c%%:*}"; _r="${_c#*:}"
  run_gate "$(payload SESION-A "${_r%%:*}" "${_r#*:}")" >/dev/null; run_registrar "$(payload SESION-A "${_r%%:*}" "${_r#*:}")" >/dev/null
  out="$(run_gate "$(payload SESION-B "${_r%%:*}" "${_r#*:}")")"
  is_aviso_solo "$out" && ok "autorizado una vez · $_n → otra sesión ya no pregunta" || bad "autorizado una vez: $_n volvió a preguntar en otra sesión; got: $out"
done

# Un no-Task no debe incumbir al gate (silencio)
out="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache" bash "$HOOKS/delegacion-gate.sh")"
is_silent "$out" && ok "no-Task (Bash) → gate silencioso" || bad "no-Task → esperaba silencio; got: $out"

# El tool de subagentes llega con dos nombres (Task y Agent): el gate pregunta con ambos.
rm -f "$CONS"; write_state 99
out="$(run_gate "$(payload SAG '' sonnet Agent)")"
is_ask "$out" && ok "#42 · tool 'Agent' (nombre nuevo) → gate pregunta" || bad "#42 · Agent → esperaba ask; got: $out"

# Ciclo metered: gate(pregunta) → registrar → gate(silencioso) EN EL MISMO workflow
rm -f "$CONS"; write_state 99
P="$(payload WF1 '' gpt-4o)"
o1="$(run_gate "$P")"
run_registrar "$P"
out="$(run_gate "$P")";      is_ask "$o1" && is_aviso_solo "$out" && ok "ciclo metered · pregunta, y tras registrar → aviso al delegar (sin ask)" || bad "ciclo metered 2º → aviso-solo; got: $out"
# … pero OTRO workflow (session distinta) con costo vuelve a preguntar
out="$(run_gate "$(payload WF2 '' gpt-4o)")"; is_ask "$out" && ok "ciclo metered · otro workflow → pregunta" || bad "otro workflow → ask; got: $out"

# Transición dentro/fuera de ventana: incluido (consentido por compu) → metered al agotarse
rm -f "$CONS"; write_state 19
Q="$(payload WFA '' sonnet)"
o1="$(run_gate "$Q")"
run_registrar "$Q"
out="$(run_gate "$Q")";      is_ask "$o1" && is_aviso_solo "$out" && ok "ventana · pregunta, y ya consentido → aviso al delegar (sin ask)"  || bad "ventana incluido 2º → aviso-solo; got: $out"
# El aviso al delegar sale TAMBIÉN en el ask (1er lanzamiento), no solo en el consentido
out="$(run_gate "$(payload WFAVISO '' gpt-4o)")"; has_aviso "$out" && is_ask "$out" && ok "aviso al delegar · viaja en el ask del 1er lanzamiento" || bad "aviso en ask; got: $out"
write_state 99   # se agota la ventana → mismo agente pasa a metered
out="$(run_gate "$Q")";      is_ask "$out"    && ok "ventana · agotada → vuelve a preguntar (metered)" || bad "ventana agotada → ask; got: $out"

# Varios agentes en un mismo mensaje: si no cuestan, basta una pregunta; si son de pago, se confirma cada uno.
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 19
B="$(payload BATCH '' sonnet)"   # incluido (ventana 19% < 90%)
o1="$(run_gate "$B")"; out="$(run_gate "$B")"
is_ask "$o1" && is_silent "$out" && ok "varios agentes a la vez · pregunta el primero y sus hermanos callan" || bad "varios agentes a la vez: el hermano volvió a preguntar o el primero calló; got: $o1 / $out"
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 99
M="$(payload BATCHM '' gpt-4o)"  # metered (API externa de pago)
o1="$(run_gate "$M")"; out="$(run_gate "$M")"
is_ask "$o1" && is_ask "$out" && ok "varios agentes de pago a la vez · pregunta por cada uno" || bad "varios agentes de pago a la vez: alguno pasó sin preguntar; got: $o1 / $out"

# El usuario dice que no (el agente no corre, nada se registra) y Claude lo intenta otra vez: 10 s después ya no es un hermano del
# mismo mensaje, es otro intento, y se vuelve a preguntar. turno_hace <segundos>: envejece el turno que dejó la primera pregunta.
turno_hace() { touch -t "$(date -v-"$1"S +%Y%m%d%H%M.%S 2>/dev/null || date -d "-$1 seconds" +%Y%m%d%H%M.%S)" "$CDIR"/.delegacion-ask.*.lock; }
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 19
H6P="$(payload H6SESS '' sonnet)"; o1="$(run_gate "$H6P")"
turno_hace 4; o2="$(run_gate "$H6P")"; turno_hace 12; o3="$(run_gate "$H6P")"
{ is_ask "$o1" && is_silent "$o2" && is_ask "$o3"; } && ok "dijo que no · a los 12 s el reintento vuelve a preguntar; a los 4 s todavía es hermano del primero" || bad "dijo que no: el reintento pasó sin preguntar, o un hermano repitió la pregunta; got: $o1 / $o2 / $o3"

# Delegar no deja carpetas sueltas en ~/.claude: el turno del lote se suelta cuando el agente aceptado termina.
turnos() { find "$CDIR" -maxdepth 1 -name '.delegacion-ask.*.lock' | grep -c .; }
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock; write_state 19; P="$(payload TURNO '' sonnet)"
run_gate "$P" >/dev/null; _antes="$(turnos)"; run_registrar "$P" >/dev/null; _luego="$(turnos)"
{ [ "$_antes" = 1 ] && [ "$_luego" = 0 ]; } && ok "aceptar un agente · no deja la carpeta del turno en ~/.claude" || bad "delegar: quedó la carpeta del turno en ~/.claude, o nunca se creó; había $_antes, quedan $_luego"

# Lo que se autoriza es lo que se preguntó. Mientras el agente trabaja la ventana de 5 h se mueve, y el permiso se guarda al
# terminar. cs_ <función> <tool_use_id> <% de la ventana>: el mismo agente de Claude, en la sesión COSTO.
cs_limpio() { rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock "$CDIR/.delegacion-pregunta" 2>/dev/null; }
cs_() { write_state "$3"; "$1" "$(payload "${4:-COSTO}" '' sonnet Agent "$2")"; }
cs_limpio; o1="$(cs_ run_gate toolu_1 88)"; cs_ run_registrar toolu_1 92 >/dev/null; out="$(cs_ run_gate toolu_2 92)"
ask_dice "$o1" 'sin costo marginal' && ask_dice "$out" 'OVERAGE' \
  && ok "costo · autorizó uno cubierto por su ventana, que terminó con la ventana agotada → el siguiente, de pago, se pregunta" || bad "costo: un permiso para algo cubierto quedó como permiso para gastar; got: $o1 / $out"
cs_limpio; o1="$(cs_ run_gate toolu_1 95)"; cs_ run_registrar toolu_1 5 >/dev/null; out="$(cs_ run_gate toolu_2 95)"; o2="$(cs_ run_gate toolu_3 5 OTRA)"
ask_dice "$o1" 'OVERAGE' && is_aviso_solo "$out" && ask_dice "$o2" 'sin costo marginal' \
  && ok "costo · autorizó gastar en esta sesión y la ventana se renovó a medio agente → su permiso vale, y solo para eso" || bad "costo: el permiso de pago se perdió o se volvió otro; got: $o1 / $out / $o2"
# dos agentes en un mensaje: al primero le dicen que no, y el hermano que calló sí corre
cs_limpio; o1="$(cs_ run_gate toolu_1 19)"; o2="$(cs_ run_gate toolu_2 19)"; cs_ run_registrar toolu_2 19 >/dev/null
out="$(CLAUDE_DELEG_COALESCE_S=0 cs_ run_gate toolu_3 19)"
is_ask "$o1" && is_silent "$o2" && is_ask "$out" \
  && ok "costo · un no, y un hermano que corrió sin preguntar → no queda autorizado para siempre" || bad "costo: un hermano que nadie autorizó dejó el permiso puesto; got: $o1 / $o2 / $out"
# Un Claude Code que no mande tool_use_id: no se sabe de cuál agente es la respuesta. cs_dos <evento> <% de la ventana>: preguntar,
# correr y lanzar otro igual → qué dijo la primera vez / la segunda.
cs_dos() { cs_limpio; write_state "$2"; o1="$(run_gate "$1")"; run_registrar "$1" >/dev/null; out="$(CLAUDE_DELEG_COALESCE_S=0 run_gate "$1")"; }
for _p in 19 95; do
  _ev="$(payload COSTO '' sonnet Agent)"
  cs_dos "$_ev" $_p; is_ask "$o1" && is_aviso_solo "$out"; _con=$?
  cs_dos "$(jq -c 'del(.tool_use_id)' <<<"$_ev")" $_p
  [ $_con = 0 ] && is_ask "$o1" && is_ask "$out" \
    && ok "costo · ventana al $_p%: con identificador del agente el permiso se guarda; sin él, se pregunta cada vez" || bad "costo: al $_p% guardó un permiso sin saber de cuál agente, o perdió el que sí se sabía; got: con=$_con $o1 / $out"
done
cs_limpio

# == Registro de auditoría de pruebas: sonda-registro.sh + correr-pruebas.sh + gate de cerrar-slice ==
# Historias (cada una con su rojo contra el código de hoy donde aplica). Entorno aislado en un temp propio.
RPDIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-registro.XXXXXX")"
SONDA="$SCRIPT_DIR/skills/estandar-pruebas/sonda-registro.sh"
RUNNER="$SCRIPT_DIR/skills/estandar-pruebas/correr-pruebas.sh"
cat > "$RPDIR/adap.sh" <<'RA'
adaptador_sdk() { echo "toy 1.0"; }
adaptador_listar_pruebas() { printf 'h1\tP1\n'; printf 'h2\tP2\n'; }
RA
_rpreg() { local out="$1"; shift; printf '# huella\tprueba\tids\tveredicto\tmodo\tfecha\n' > "$out"; local r; for r in "$@"; do printf '%s\n' "$r" >> "$out"; done; }

# sonda · todas con fila válida → pasa (exit 0)
_rpreg "$RPDIR/r-ok.tsv" "h1	P1	Q1-Q5,R1	CONSERVAR	corrido	x" "h2	P2	Q1-Q5	ARREGLADA	leido	x"
bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-ok.tsv" >/dev/null 2>&1 \
  && ok "registro · todas con fila válida → sonda --frenar pasa" || bad "registro: todas con fila y aun así frenó"
# sonda · una prueba SIN fila → frena y la NOMBRA
_rpreg "$RPDIR/r-falta.tsv" "h1	P1	Q1-Q5	CONSERVAR	corrido	x"
o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-falta.tsv" 2>&1)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -q 'P2'; } && ok "registro · prueba sin fila → frena y la nombra" || bad "registro: sin fila no frenó/no la nombró; got: $o"
# sonda · prueba CAMBIADA (nombre con fila, huella distinta) → frena «reauditar»
_rpreg "$RPDIR/r-cambio.tsv" "hVIEJA	P1	Q1-Q5	CONSERVAR	corrido	x" "h2	P2	Q1	CONSERVAR	leido	x"
o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-cambio.tsv" 2>&1)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -qi 'cambió'; } && ok "registro · prueba cambiada → frena (reauditar)" || bad "registro: cambiada no frenó; got: $o"
# sonda · fila INVÁLIDA (ids vacío) no cuenta como auditada y se lista
_rpreg "$RPDIR/r-inval.tsv" "h1	P1		CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x"
o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-inval.tsv" 2>&1)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -qi 'inválida'; } && ok "registro · fila inválida no cuenta como auditada (se lista)" || bad "registro: fila inválida contó como auditada; got: $o"
# sonda · fallas del código que destapó la auditoría (filas HUECO): se arreglan en la misma tanda
OKF="h1	P1	Q1	CONSERVAR	leido	x"; OKF2="h2	P2	Q1	CONSERVAR	leido	x"
_hue() { _rpreg "$RPDIR/r-hue.tsv" "$OKF" "$OKF2" "$@"; }
_lote() { bash "$SONDA" --cerrar-lote "$@" --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-hue.tsv" 2>&1; }
_fre() { bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-hue.tsv" 2>&1; }
_hue; o="$(_lote 8)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -q '¿Cuántas fallas'; } && ok "registro · cerrar un lote sin decir cuántas fallas destapó → no cierra y lo pregunta" || bad "registro: cerró un lote sin preguntar por las fallas que destapó; rc=$rc got: $o"
_lote 8 --huecos 0 >/dev/null && ok "registro · un lote que declara 0 fallas cierra" || bad "registro: no cerró un lote sin fallas"
_hue "HUECO	8	el total no refresca	abierto		x"; o="$(_lote 8 --huecos 1)"; rc=$?; o2="$(_fre)"; rc2=$?
{ [ $rc -ne 0 ] && [ $rc2 -ne 0 ] && printf '%s' "$o" | grep -q 'el total no refresca' && printf '%s' "$o2" | grep -q 'el total no refresca'; } \
  && ok "registro · una falla abierta no deja cerrar el lote ni integrar, y la nombra" || bad "registro: una falla abierta dejó cerrar (lote rc=$rc, frenar rc=$rc2)"
_lote 9 --huecos 0 >/dev/null && bad "registro: cerró el lote 9 con una falla abierta del lote 8" || ok "registro · una falla abierta de un lote anterior tampoco deja cerrar el siguiente"
_hue "HUECO	8	el total no refresca	arreglado	P2	x"
{ _lote 8 --huecos 1 >/dev/null && _fre >/dev/null; } && ok "registro · arreglada y con su prueba viva → cierra e integra" || bad "registro: frenó una falla arreglada con su prueba viva"
_lote 8 --huecos 0 >/dev/null && bad "registro: aceptó declarar 0 fallas habiendo 1 en el lote" || ok "registro · lo declarado tiene que casar con las filas del lote"
_hue "HUECO	8	el total no refresca	arreglado	PRUEBA-QUE-NO-EXISTE	x"
_fre >/dev/null && bad "registro: dio por arreglada una falla cuya prueba no existe" || ok "registro · arreglada sin una prueba viva que la defienda → frena"
_hue "HUECO	8	¿un solo total?	decision	falta decidir	x"; _fre >/dev/null; rc=$?
_hue "HUECO	8	¿un solo total?	decision	A) por moneda B) convertido. Recomiendo A	x"; _fre >/dev/null; rc2=$?
{ [ $rc -ne 0 ] && [ $rc2 = 0 ]; } && ok "registro · lo que decide el usuario pasa solo con opciones y recomendación" || bad "registro: decisión sin recomendación rc=$rc (debía frenar), con ella rc=$rc2 (debía pasar)"
# sonda · adaptador que lista NADA → error (no «todo auditado»)
printf 'adaptador_listar_pruebas() { :; }\n' > "$RPDIR/vacio.sh"
bash "$SONDA" --frenar --adaptador "$RPDIR/vacio.sh" --registro "$RPDIR/r-ok.tsv" >/dev/null 2>&1 \
  && bad "registro: adaptador vacío dio verde (0 pruebas debía ser error)" || ok "registro · adaptador que lista NADA → error, no verde"

# correr-pruebas · quien ya corrió su batería y no cambió nada no la vuelve a esperar; ante cualquier duda, corre. Cada
# corrida del comando deja una línea en "veces"; rp_corre dice cuántas dejó esta vez.
RSRC="$RPDIR/src"; mkdir -p "$RSRC"; printf 'linea-a\nlinea-b\n' > "$RSRC/f1.txt"; printf 'linea-c\n' > "$RSRC/f2.txt"
rp_adap() { printf 'adaptador_sdk() { %s; }\nadaptador_listar_proyectos() { cat <<"L"\n%s\nL\n}\n' "${RPSDK-echo toy 1.0}" "$2" > "$RPDIR/$1.sh"; }
rp() { local a="$1"; shift; bash "$RUNNER" --adaptador "$RPDIR/$a.sh" --cache-dir "$RPDIR/cache/$a" "$@" 2>&1; }
rp_corre() { : > "$RPDIR/veces"; rp "$@" >/dev/null; wc -l < "$RPDIR/veces" | tr -d ' '; }
RPC="echo . >> $RPDIR/veces"
rp_adap normal "P	$RPC	$RSRC/f1.txt $RSRC/f2.txt	0"
rp1="$(rp_corre normal)"; rp2="$(rp_corre normal)"; rpsal="$(rp normal)"
[ "$rp1 $rp2" = "1 0" ] && printf '%s' "$rpsal" | grep -q '1 omitidos' && ok "correr-pruebas · la primera vez corre; si nada cambió, la segunda la omite y lo dice" || bad "correr-pruebas: corridas $rp1 y $rp2 (debían ser 1 y 0), o no dijo que omitió: $rpsal"
printf 'linea-a\nlinea-B-cambiada\n' > "$RSRC/f1.txt"; rp1="$(rp_corre normal)"
[ "$rp1" = 1 ] && ok "correr-pruebas · cambió un archivo → vuelve a correr" || bad "correr-pruebas: cambió un archivo y no corrió"
rp1="$(rp_corre normal --completa)"
[ "$rp1" = 1 ] && ok "correr-pruebas · --completa corre lo que ya estaba en verde" || bad "correr-pruebas: --completa omitió algo"
# una línea que se muda al final de otro archivo deja el mismo texto en conjunto, pero no es el mismo código
printf 'linea-a\nlinea-B-cambiada\nlinea-c\n' > "$RSRC/f1.txt"; : > "$RSRC/f2.txt"; rp1="$(rp_corre normal)"
[ "$rp1" = 1 ] && ok "correr-pruebas · una línea que se muda de archivo → vuelve a correr" || bad "correr-pruebas: mover una línea entre archivos conservó el verde"

rp_adap falla "F	$RPC; false	$RSRC/f1.txt	0"; rp falla >/dev/null; rc1=$?; rp1="$(rp_corre falla)"; o="$(rp falla)"; rc2=$?
{ [ $rc1 -eq 1 ] && [ $rc2 -eq 1 ] && [ "$rp1" = 1 ] && printf '%s' "$o" | grep -A1 'FALLIDOS' | grep -q '· F'; } \
  && ok "correr-pruebas · un proyecto que falla sale en rojo cada vez, con su nombre" || bad "correr-pruebas: un proyecto que falla dio verde o se omitió (rc=$rc1/$rc2, corridas $rp1): $o"

# un comando que lee de la entrada no se come la lista: el proyecto que sigue también corre
rp_adap lee "L	cat >/dev/null	$RSRC/f1.txt	0
F	false	$RSRC/f1.txt	0"; o="$(rp lee)"; rc=$?
{ [ $rc -eq 1 ] && printf '%s' "$o" | grep -A1 'FALLIDOS' | grep -q '· F'; } \
  && ok "correr-pruebas · si un proyecto lee de la entrada, los que siguen también corren" || bad "correr-pruebas: el proyecto que seguía nunca corrió y dio verde (rc=$rc): $o"

rp_adap entorno "E	$RPC	$RSRC/f1.txt	1"; rp1="$(rp_corre entorno)"; rp2="$(rp_corre entorno)"
[ "$rp1 $rp2" = "1 1" ] && ok "correr-pruebas · un proyecto que toca el entorno corre siempre" || bad "correr-pruebas: omitió uno que toca el entorno (corridas $rp1 y $rp2)"
RPSDK=: rp_adap nosdk "S	$RPC	$RSRC/f1.txt	0"; rp1="$(rp_corre nosdk)"; rp2="$(rp_corre nosdk)"
[ "$rp1 $rp2" = "1 1" ] && ok "correr-pruebas · sin saber la versión de las herramientas, corre siempre" || bad "correr-pruebas: guardó un verde sin saber con qué versión pasó (corridas $rp1 y $rp2)"

# una de sus rutas ya no encuentra archivos: si se ignorara, cambiar esos archivos no volvería a correr nada
rp_adap muerta "M	$RPC	$RSRC/f1.txt $RPDIR/muerto-*.none	0"; o="$(rp muerta)"; rc=$?
{ [ $rc -eq 1 ] && printf '%s' "$o" | grep -q '· M (entrada de huella sin archivos'; } && ok "correr-pruebas · una ruta que ya no encuentra archivos → error, con el proyecto" || bad "correr-pruebas: una ruta muerta se perdió en silencio (rc=$rc): $o"
rp_adap ninguno ""; o="$(rp ninguno)"; rc=$?
{ [ $rc -eq 2 ] && printf '%s' "$o" | grep -q 'CERO proyectos'; } && ok "correr-pruebas · un adaptador que no lista ningún proyecto → error, no verde" || bad "correr-pruebas: sin proyectos que correr dio verde (rc=$rc): $o"

# el adaptador de este repo: la suite prueba también al instalador, sus libs y los fixtures; cambiar cualquiera la vuelve a correr
RPR="$RPDIR/cortex"; mkdir -p "$RPR/.claude" "$RPR/brain/lib" "$RPR/brain/tests/fixtures" "$RPR/brain/hooks" "$RPR/brain/skills/x"; cp "$SCRIPT_DIR/../.claude/estandar-pruebas-adaptador.sh" "$RPR/.claude/"
echo "$RPC" > "$RPR/brain/test-brain.sh"; for f in brain/install-brain.sh brain/lib/l.sh brain/tests/fixtures/e.json brain/hooks/h.sh brain/skills/x/x.sh; do echo a > "$RPR/$f"; done; git -C "$RPR" init -q
rp_cortex() { : > "$RPDIR/veces"; (cd "$RPR" && bash "$RUNNER" --cache-dir "$RPDIR/cache/cortex" >/dev/null 2>&1); wc -l < "$RPDIR/veces" | tr -d ' '; }
rpmal="$(rp_cortex)$(rp_cortex)"; [ "$rpmal" = 10 ] && rpmal="" || rpmal=" [sin cambios: $rpmal]"
for f in brain/install-brain.sh brain/lib/l.sh brain/tests/fixtures/e.json; do echo b >> "$RPR/$f"; [ "$(rp_cortex)" = 1 ] || rpmal="$rpmal [$f]"; done
[ -z "$rpmal" ] && ok "correr-pruebas · en cortex, cambiar el instalador, una lib o un fixture vuelve a correr la suite" || bad "correr-pruebas: en cortex omitió la suite tras cambiar:$rpmal"

# sonda · si el awk del cruce falla, la sonda da error y no verde. El awk falso deja pasar la 1ª llamada (el conteo
# de pruebas vivas) y falla en la 2ª (el cruce).
REALAWK="$(command -v awk)"; FAKEAWK="$RPDIR/fakeawk"; mkdir -p "$FAKEAWK"; CNTF="$RPDIR/awkcnt"; : > "$CNTF"
cat > "$FAKEAWK/awk" <<FA
#!/bin/sh
n=\$(cat "$CNTF" 2>/dev/null || echo 0); n=\$((n+1)); echo "\$n" > "$CNTF"
[ "\$n" = 2 ] && exit 2
exec "$REALAWK" "\$@"
FA
chmod +x "$FAKEAWK/awk"
PATH="$FAKEAWK:$PATH" bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-ok.tsv" >/dev/null 2>&1 \
  && bad "registro: el cruce (awk) falló pero la sonda dio verde" || ok "registro · el cruce (awk) falla → sonda error, nunca verde"

# Alguien borra una prueba y deja su fila: el registro diría que se defiende algo que ya nadie prueba. Frena y la nombra; retirada con su
# lápida, o borrada la fila, cierra.
_rpreg "$RPDIR/r-huerf.tsv" "h1	P1	Q1	CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x" "hX	P9 ya no existe	Q1	CONSERVAR	leido	x"; o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-huerf.tsv" 2>&1)"; rc=$?
_rpreg "$RPDIR/r-huerf.tsv" "h1	P1	Q1	CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x" "hX	P9 ya no existe	Q1	RETIRADA	leido	x"; o2="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-huerf.tsv" 2>&1)"; rc2=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -q 'P9 ya no existe' && [ $rc2 = 0 ]; } && ok "registro · la fila de una prueba borrada frena y se nombra; retirada, no" || bad "registro: una prueba borrada siguió contando como auditada, o su lápida frenó; rc=$rc/$rc2 got: $o / $o2"

# Quien cierra un slice en un repo que adoptó el registro: con una prueba sin auditar, cerrar-slice.sh se detiene y
# la nombra; con todas registradas, llega al merge. Se juzga la rama que se integra, se corra desde donde se corra.
# Corre el script real en un repo de juguete con foro falso.
GREPO="$RPDIR/gaterepo"; mkdir -p "$GREPO/docs" "$GREPO/.claude" "$RPDIR/csbin"
echo 'adaptador_listar_pruebas() { cat pruebas.tsv 2>/dev/null; }' > "$GREPO/.claude/estandar-pruebas-adaptador.sh"; printf 'h1\tP1\nh2\tP2\n' > "$GREPO/pruebas.tsv"
( cd "$GREPO" && git init -q && git config user.email t@t && git config user.name t && git checkout -q -b develop \
  && git commit -q --allow-empty -m base && git checkout -q -b feat/x && git commit -q --allow-empty -m x ) >/dev/null 2>&1
printf '#!/usr/bin/env bash\nexit 0\n' > "$RPDIR/csbin/gitleaks"
printf '#!/usr/bin/env bash\ncase "$*" in *baseRefName*) echo develop ;; *checks*) echo "[]" ;; esac\n' > "$RPDIR/csbin/gh"; chmod +x "$RPDIR/csbin"/*
cierra_slice() { ( cd "$GREPO" && git add -A && git commit -qm registro && { git rev-parse HEAD; for _a in .claude/estandar-pruebas-adaptador.sh pruebas.tsv docs/registro-pruebas.tsv vuelta; do echo "Sin prueba $_a: de juguete"; done; } > "$RPDIR/revision" && git checkout -q "$1" && PATH="$RPDIR/csbin:$PATH" bash "$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh" --id 5 --forge gh --dry-run --branch feat/x --revision "$RPDIR/revision" --message "cierra el slice de prueba
Contraprueba: corrida" 2>&1 ); r=$?; git -C "$GREPO" checkout -q feat/x; return $r; }
_rpreg "$GREPO/docs/registro-pruebas.tsv" "h1	P1	Q1	CONSERVAR	leido	x"   # falta P2
for _d in feat/x develop; do
  o="$(cierra_slice $_d)"; rc=$?; echo "$_d" >> "$GREPO/vuelta"
  { [ "$rc" -ne 0 ] && [ "$(printf '%s\n' "$o" | sed -n '/^FRENO/,$s/^  · //p')" = P2 ] && ! printf '%s' "$o" | grep -q 'correría'; } \
    && ok "cerrar-slice · desde $_d, la rama trae una prueba sin auditar → se detiene y la nombra" || bad "cerrar-slice: no se detuvo por la prueba sin auditar de la rama, desde $_d; rc=$rc got: $o"
done
_rpreg "$GREPO/docs/registro-pruebas.tsv" "h1	P1	Q1	CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x"
o="$(cierra_slice develop)"; rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$o" | grep -q 'correría'; } \
  && ok "cerrar-slice · con todas las pruebas de la rama registradas → llega al merge" || bad "cerrar-slice: se detuvo con todo registrado; rc=$rc got: $o"
rm -rf "$RPDIR"
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null
write_state 19

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b1b) limite-gasto: FRENA solo con la AND (ventana agotada Y overage sin holgura) =="
write_state_lg() { cat > "$CACHE/state.json" <<EOF
{ "five_hour":{"percent":$1}, "extra_usage":{"utilization":$2,"enabled":$3} }
EOF
}
run_limite() { HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache" bash "$HOOKS/limite-gasto.sh" <<<"$1"; }
is_deny()    { printf '%s' "$1" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; }
TP="$(payload WL general-purpose '')"
write_state_lg 10  100 true;  is_silent "$(run_limite "$TP")" && ok "lg: ventana fresca + overage topado → NO frena (plan cubre)"      || bad "lg: frenó con ventana fresca"
write_state_lg 100 50  true;  is_silent "$(run_limite "$TP")" && ok "lg: ventana agotada + overage con saldo → NO frena (gate pregunta)" || bad "lg: frenó teniendo saldo de overage"
write_state_lg 100 100 true;  is_deny   "$(run_limite "$TP")" && ok "lg: ventana agotada + overage topado → FRENA (sin capacidad)"      || bad "lg: NO frenó con ambos agotados"
write_state_lg 100 0   false; is_deny   "$(run_limite "$TP")" && ok "lg: ventana agotada + overage deshabilitado → FRENA"               || bad "lg: NO frenó sin overage y sin ventana"
write_state 19   # restablece el state.json de ventana para lo que siga

# --- Frescura: cuenta updated_at (cuándo se leyó), no el mtime: el daemon reescribe el archivo aunque conserve una
# lectura vieja. ---
LG_OLD="$(date -u -v-40M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '40 min ago' +%Y-%m-%dT%H:%M:%SZ)"
LG_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
LG_RECENT="$(date -u -v-2M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '2 min ago' +%Y-%m-%dT%H:%M:%SZ)"
write_state_raw() { mkdir -p "$FAKEHOME/.cache/cortex"; printf '%s' "$1" > "$FAKEHOME/.cache/cortex/state.json"; }
# preservado VIEJO (mtime fresco, updated_at 40min, agotado total) → NO frena (updated_at manda sobre mtime)
write_state_raw "{\"updated_at\":\"$LG_OLD\",\"stale\":true,\"five_hour\":{\"percent\":100},\"extra_usage\":{\"enabled\":false}}"
is_silent "$(run_limite "$TP")" && ok "lg: preservado VIEJO (updated_at 40min, mtime fresco) → NO frena " || bad "lg: frenó con lectura preservada vieja (mtime engañó)"
# preservado RECIENTE (updated_at 2min, agotado total) → SÍ frena (una lectura real reciente aún vale; no sobre-fail-open por el flag stale)
write_state_raw "{\"updated_at\":\"$LG_RECENT\",\"stale\":true,\"five_hour\":{\"percent\":100},\"extra_usage\":{\"enabled\":false}}"
is_deny "$(run_limite "$TP")" && ok "lg: preservado RECIENTE (updated_at 2min, agotado) → FRENA (no sobre-fail-open por stale)" || bad "lg: NO frenó con lectura reciente agotada"
# no-data (five_hour null) → NO frena (no se puede medir)
write_state_raw "{\"updated_at\":\"$LG_NOW\",\"stale\":true,\"basis\":null,\"status\":\"error\",\"five_hour\":null,\"weekly\":null}"
is_silent "$(run_limite "$TP")" && ok "lg: no-data (five_hour null) → NO frena" || bad "lg: frenó con no-data"
# linea_cuota marca el motivo de auth cuando la lectura es preservada
LC_OUT="$( export XDG_CACHE_HOME="$FAKEHOME/.cache" HOME="$FAKEHOME"; write_state_raw "{\"updated_at\":\"$LG_OLD\",\"stale\":true,\"auth\":{\"state\":\"expired\"},\"five_hour\":{\"percent\":55}}"; . "$HOOKS/delegacion-comun.sh"; linea_cuota )"
printf '%s' "$LC_OUT" | grep -q 'login expirado' && ok "linea_cuota: lectura preservada con auth=expired → marca 'login expirado'" || bad "linea_cuota: no marcó el login expirado (got: $LC_OUT)"
# (dg-frescura) El gate no trata como cubierto por la ventana lo que mide un snapshot rancio o marcado stale.
(
  export HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache"
  . "$HOOKS/delegacion-comun.sh"
  _DGP="$(payload S1 '' sonnet)"
  write_state_raw "{\"updated_at\":\"$LG_OLD\",\"five_hour\":{\"percent\":19}}"        # updated_at 40min, mtime recién escrito
  clasificar_delegacion "$_DGP"
  [ "$DG_NIVEL" = metered ] && ok "dg-frescura: updated_at VIEJO (mtime fresco) + pct 19 → metered (rancio), NO incluido" || bad "dg-frescura: snapshot rancio dio DG_NIVEL='$DG_NIVEL' (esperaba metered)"
  write_state_raw "{\"updated_at\":\"$LG_NOW\",\"stale\":true,\"five_hour\":{\"percent\":19}}"
  clasificar_delegacion "$_DGP"
  [ "$DG_NIVEL" = metered ] && ok "dg-frescura: stale:true (aunque updated_at fresco) → metered (conservador)" || bad "dg-frescura: stale:true dio '$DG_NIVEL'"
  write_state_raw "{\"updated_at\":\"$LG_NOW\",\"five_hour\":{\"percent\":19}}"
  clasificar_delegacion "$_DGP"
  [ "$DG_NIVEL" = incluido ] && ok "dg-frescura control: updated_at FRESCO + pct 19 < umbral → incluido" || bad "dg-frescura control: fresco dio '$DG_NIVEL' (esperaba incluido)"
)
write_state 19   # restablece de nuevo

# ── (b1d-lib) acg_target_dir: PRECEDENCIA del resolvedor (determinista, sin repos) ──
( . "$HOOKS/analizar-comando-git.sh"
  CLAUDE_PROJECT_DIR=/proj
  [ "$(acg_target_dir 'git push' '')" = /proj ]            && ok "target_dir: sin señal → CLAUDE_PROJECT_DIR (fallback retro-compat)" || bad "target_dir: no cayó a CLAUDE_PROJECT_DIR"
  [ "$(acg_target_dir 'git push' '/cwd')" = /cwd ]         && ok "target_dir: payload_cwd > CLAUDE_PROJECT_DIR" || bad "target_dir: cwd no ganó a PROJECT_DIR"
  [ "$(acg_target_dir 'git -C /dc push' '/cwd')" = /dc ]   && ok "target_dir: -C > payload_cwd" || bad "target_dir: -C no ganó a cwd"
  [ "$(acg_target_dir 'cd /cdt && git push' '/cwd')" = /cdt ] && ok "target_dir: cd > payload_cwd" || bad "target_dir: cd no ganó a cwd"
  [ "$(acg_target_dir 'cd /cdt && git -C /dc push' '')" = /dc ] && ok "target_dir: -C > cd (precedencia máxima)" || bad "target_dir: -C no ganó a cd"
  [ "$(acg_target_dir 'git -C "/a b/repo" push' '')" = '/a b/repo' ] && ok "target_dir: -C con ruta ENTRECOMILLADA con espacio (quote-aware)" || bad "target_dir: -C entrecomillado con espacio se cortó"
)

# ── (b1d-lib) acg_expande_home: el `~`/`$HOME` INICIAL se resuelve ──
# El shell expande `cd ~/code/axon` ANTES de que el binario lo vea, pero el guard lee el TEXTO del comando,
# donde el `~` sigue literal → `git -C '~/code/axon'` FALLA ⇒ target irresoluble ⇒ (a) slug vacío y la
# consulta de la base corriendo contra el repo del cwd del hook ("no pude CONFIRMAR el destino del MR 87")
# y (b) `--repo` que no casa con el slug local ⇒ INCIERTO ⇒ gateo de repos PERSONALES fuera de alcance.
( . "$HOOKS/analizar-comando-git.sh"
  HOME=/tmp/fakehome-acg
  CLAUDE_PROJECT_DIR=/proj
  [ "$(acg_target_dir 'cd ~/code/axon && gh pr merge 87 --squash --delete-branch' '/otro/cwd')" = /tmp/fakehome-acg/code/axon ] \
    && ok "target_dir: 'cd ~/code/axon && …' → \$HOME/code/axon (era el bug: '~/code/axon' literal)" \
    || bad "target_dir: el ~ de cd NO se expandió (FP 2026-09-08 vivo)"
  [ "$(acg_target_dir 'git -C ~/code/axon push' '')" = /tmp/fakehome-acg/code/axon ] \
    && ok "target_dir: '-C ~/code/axon' → \$HOME/code/axon" || bad "target_dir: el ~ de -C NO se expandió"
  [ "$(acg_target_dir 'cd $HOME/code/axon && gh pr merge 9' '')" = /tmp/fakehome-acg/code/axon ] \
    && ok "target_dir: 'cd \$HOME/code/axon' → \$HOME/code/axon (misma clase que el ~)" || bad "target_dir: '\$HOME/…' NO se expandió"
  [ "$(acg_target_dir 'cd ~ && gh pr merge 9' '')" = /tmp/fakehome-acg ] \
    && ok "target_dir: 'cd ~' pelón → \$HOME" || bad "target_dir: 'cd ~' pelón no dio \$HOME"
  # un `~otrousuario` no es resoluble de forma portable: se deja tal cual
  [ "$(acg_target_dir 'cd ~otro/x && git push' '')" = '~otro/x' ] \
    && ok "target_dir: '~otrousuario' NO se toca (no es resoluble portable)" || bad "target_dir: expandió un ~usuario que no debía"
)

# ── (b4-lib) acg_clon_local_de_slug: mapea un --repo <slug> a su CLON LOCAL (B4, FIX DE CLASE 2026-10) ──
# FP recurrente de merge-develop-guard (corpus 2026-09-21, ~10 rondas): el repo DESTINO de un `… merge --repo
# <slug>` es el del SLUG, no el del cwd de la sesión → resolver la marca repo-compartido Y el grant por el cwd
# leía el repo EQUIVOCADO (frenó un merge AUTORIZADO porque el grant vivía en el OTRO repo). El resolver mapea el
# slug a su clon local (dir-pista o un HERMANO). Ambas direcciones + FAIL-SAFE (slug no-local → vacío → gatea).
( . "$HOOKS/analizar-comando-git.sh"
  B4T=$(mktemp -d "${TMPDIR:-/tmp}/brain-b4.XXXXXX")
  mkdir -p "$B4T/cwdrepo" "$B4T/tgtrepo" "$B4T/nogit"
  git -C "$B4T/cwdrepo" init -q >/dev/null 2>&1; git -C "$B4T/cwdrepo" remote add origin https://github.com/org/cwdrepo.git
  git -C "$B4T/tgtrepo" init -q >/dev/null 2>&1; git -C "$B4T/tgtrepo" remote add origin git@gitlab.com:grp/sub/tgtrepo.git
  [ "$(acg_slug_de_dir "$B4T/cwdrepo")" = org/cwdrepo ]     && ok "b4: acg_slug_de_dir normaliza origin https → org/cwdrepo" || bad "b4: slug_de_dir https mal"
  [ "$(acg_slug_de_dir "$B4T/tgtrepo")" = grp/sub/tgtrepo ] && ok "b4: acg_slug_de_dir normaliza origin ssh con subgrupo → grp/sub/tgtrepo" || bad "b4: slug_de_dir ssh mal"
  [ "$(acg_clon_local_de_slug 'grp/sub/tgtrepo' "$B4T/cwdrepo")" = "$(git -C "$B4T/tgtrepo" rev-parse --show-toplevel)" ] \
    && ok "b4: --repo del HERMANO → su clon local (no el cwd) — cierra el FP recurrente" || bad "b4: no resolvió el --repo hermano a su clon"
  [ "$(acg_clon_local_de_slug 'org/cwdrepo' "$B4T/cwdrepo")" = "$(git -C "$B4T/cwdrepo" rev-parse --show-toplevel)" ] \
    && ok "b4: --repo == el propio cwd → se resuelve a sí mismo" || bad "b4: no resolvió el propio slug"
  [ -z "$(acg_clon_local_de_slug 'org/no-local' "$B4T/cwdrepo")" ] \
    && ok "b4: slug SIN clon local → vacío (FAIL-SAFE: el caller se queda con cwd y GATEA, como hoy)" || bad "b4: devolvió algo para un slug no-local"
  rm -rf "$B4T"
)

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b1d-m1) M1 (auditoría 2026-09-15): segmentación ejecutor-aware — eval/bash -c/heredoc =="
# merge-develop-guard se retiró 2026-12-23, pero acg_segmentos_ejecutables sigue VIVA — la usa
# acg_despoja_comillas, que a su vez usan proteger-arbol y entorno-maquina-guard. Se prueba la REINYECCIÓN
# del ejecutor DIRECTO en la lib: un comando dentro de un ejecutor (eval/bash -c/heredoc) queda VISIBLE tras
# despojar (acg_segmentos_ejecutables lo reinyecta sin comillas); un comando que es DATO (mensaje de commit,
# heredoc a un escritor) se borra como el resto del texto entrecomillado. Un solo criterio cubre ambos.
_m1_desp() { ( . "$HOOKS/analizar-comando-git.sh"; acg_despoja_comillas "$1" ); }
_m1_ve()  { case "$1" in *"push origin develop"*) ok "$2" ;; *) bad "$3" ;; esac; }   # VISIBLE (ejecutor reinyectado)
_m1_no()  { case "$1" in *"push origin develop"*) bad "$3" ;; *) ok "$2" ;; esac; }   # NO visible (dato)
_m1_ve "$(_m1_desp 'eval "git push origin develop"')" \
  "M1: 'eval \"…\"' reinyecta el push → queda visible tras despojar" "M1: FN — eval NO reinyectó (acg_segmentos_ejecutables falló)"
_m1_ve "$(_m1_desp 'bash -c "git push origin develop"')" \
  "M1: 'bash -c \"…\"' reinyecta el push" "M1: FN — bash -c no reinyectó"
_m1_ve "$(_m1_desp "sh -c 'git push origin develop'")" \
  "M1: \"sh -c '…'\" (comilla simple) reinyecta el push" "M1: FN — sh -c con comilla simple no reinyectó"
_m1_no "$(_m1_desp "$(printf 'cat > d.md <<EOF\ngit push origin develop\nEOF')")" \
  "M1: heredoc a 'cat' (DATO) → el push NO queda visible (FP heredoc cerrado)" "M1: FP — heredoc a un escritor dejó el push visible"
_m1_ve "$(_m1_desp "$(printf 'bash <<EOF\ngit push origin develop\nEOF')")" \
  "M1: heredoc a 'bash' (ejecutor) → el push queda visible" "M1: FN — heredoc a un intérprete no reinyectó"
# A4b (claudio 2026-12-23): acg__nl_citado_a_espacio colapsa el \n DENTRO de comillas ANTES del sed line-based,
# así un VALOR entrecomillado MULTILÍNEA (un --body/--squash-message curado) SÍ se despoja. acg_despoja_comillas
# la usan proteger-arbol y entorno-maquina-guard (ambos VIVOS), así que su cobertura vive a nivel lib. Un push
# citado dentro de un --body multilínea es DATO → NO debe quedar visible tras despojar.
_m1_no "$(_m1_desp "$(printf 'gh pr merge 9 --body "fix del parser\n\nver: git push origin develop\nRama: feat/x"')")" \
  "M1/A4b: un push dentro de un --body MULTILÍNEA (span entrecomillado con \\n) → NO visible (acg__nl_citado_a_espacio colapsa y despoja)" \
  "M1/A4b: el --body multilínea no se colapsó → el push citado quedó visible (acg__nl_citado_a_espacio falló; proteger-arbol/entorno-maquina heredarían el FP)"
# (El caso H13 "un `bash -c` citado dentro de un MENSAJE de commit no dispara" era propiedad del HOOK
#  merge-develop-guard, retirado 2026-12-23: a nivel LIB acg_segmentos_ejecutables reinyecta cualquier
#  ejecutor que reconozca, sin el contexto de "esto es el -m de un commit". No es una regresión del retiro.)

# R5-3 (auditoría 2026-10-23, claudio): el flag-skip de la reinyección shell -c solo casaba bundles CORTOS
# (`-lc`) → flags LARGOS, value-eaters y `-c --` evadían (el push quedaba invisible dentro del -c). Se prueba
# a nivel lib: tras despojar, el push del ejecutor debe quedar VISIBLE.
for _r53 in \
  'bash --noprofile -c "git push origin develop"' \
  'bash --norc -c "git push origin develop"' \
  'bash -o pipefail -c "git push origin develop"' \
  'bash -O extglob -c "git push origin develop"' \
  'bash -c -- "git push origin develop"' \
  "bash --rcfile /tmp/x -c 'git push origin develop'" \
  "/bin/bash -ec 'git push origin develop'" \
  ; do
  _m1_ve "$(_m1_desp "$_r53")" \
    "M1/R5-3: '${_r53:0:38}…' reinyecta el -c (push visible)" \
    "M1/R5-3: FN — la reinyección no cubrió el flag largo/value-eater/-- : $_r53"
done

# proteger-arbol: MISMOS dos casos, con la dirección del filtro OPUESTA.
PAM1BARE="$(mktemp -d "${TMPDIR:-/tmp}/brain-pam1.XXXXXX")/remote.git"
PAM1="$(mktemp -d "${TMPDIR:-/tmp}/brain-pam1.XXXXXX")/wt"
git init --bare -q "$PAM1BARE" >/dev/null 2>&1
git clone -q "$PAM1BARE" "$PAM1" >/dev/null 2>&1
git -C "$PAM1" config user.email t@t >/dev/null 2>&1; git -C "$PAM1" config user.name t >/dev/null 2>&1
git -C "$PAM1" commit -q --allow-empty -m base >/dev/null 2>&1
git -C "$PAM1" push -q origin HEAD >/dev/null 2>&1
git -C "$PAM1" branch --set-upstream-to=origin/"$(git -C "$PAM1" rev-parse --abbrev-ref HEAD)" >/dev/null 2>&1
git -C "$PAM1" commit -q --allow-empty -m sinpush >/dev/null 2>&1   # 1 commit sin pushear → hay riesgo que avisar
pam1() { jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' \
         | CLAUDE_PROJECT_DIR="$PAM1" bash "$HOOKS/proteger-arbol.sh"; }
o="$(pam1 "$(printf 'cat >> n.md <<EOF\ngit reset --hard HEAD~1\nEOF')")"
[ -z "$o" ] && ok "M1: proteger-arbol — heredoc a 'cat' con 'reset --hard' de PROSA → silencio" || bad "M1: proteger-arbol FP — heredoc-escritor disparó; got: $o"
o="$(pam1 "$(printf 'bash <<EOF\ngit reset --hard HEAD~1\nEOF')")"
printf '%s' "$o" | grep -q 'ORFANAR' && ok "M1: proteger-arbol — heredoc a 'bash' con el reset REAL adentro → AVISA (el FN viejo, cerrado)" \
  || bad "M1: proteger-arbol FN — heredoc-ejecutor quedó invisible; got: $o"
rm -rf "$PAM1"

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

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b1d-critico1) CRÍTICO-1 (auditoría FMEA 2026-09-16 §1.1, CONFIRMADO): un error de SINTAXIS en la"
echo "   lib compartida NO tumba los guards en silencio — fallan RUIDOSO/CERRADO en vez de desaparecer =="
# Copia los guards + la lib a un sandbox, inyecta un error de sintaxis REAL (un `then` reservado huérfano en
# acg_despoja_comillas — el bug más mundano) y alimenta cada guard con un comando que DEBE bloquear. Con la
# lib rota, un guard que muriera con stdout VACÍO y exit=1 (que el harness trata como NO-bloqueante) dejaría
# el sistema sin NINGÚN candado, en silencio. El contrato: cada uno responde (deny ruidoso, o degrada a su
# propio fallback) en vez de esfumarse.
C1SB="$(mktemp -d "${TMPDIR:-/tmp}/brain-crit1.XXXXXX")"; mkdir -p "$C1SB/hooks" "$C1SB/home"
for f in analizar-comando-git.sh proteger-arbol.sh ramas-zombie.sh; do
  cp "$HOOKS/$f" "$C1SB/hooks/$f" 2>/dev/null
done
# Inyecta un TOKEN RESERVADO huérfano (`then` sin `if`) tras la apertura de acg_despoja_comillas: bash -n lo
# rechaza INEQUÍVOCAMENTE ("unexpected token `then'"). (Antes quitaba el `)` de un `$(…)`, cuyo efecto de
# sintaxis depende del BALANCE global de paréntesis del archivo → se re-equilibraba si otra función agregaba un
# `case … )` y el setup dejaba de romper la lib — frágil ante cualquier edición de la lib, p. ej. acg_dir_opaco.)
perl -0pi -e "s/acg_despoja_comillas\(\) \{ printf/acg_despoja_comillas() { then printf/" "$C1SB/hooks/analizar-comando-git.sh"
bash -n "$C1SB/hooks/analizar-comando-git.sh" >/dev/null 2>&1 \
  && bad "CRÍTICO-1 (setup): la inyección de sintaxis no rompió la lib — el test no prueba nada" \
  || ok "CRÍTICO-1 (setup): lib con error de sintaxis REAL confirmada (bash -n falla) — arranca la prueba"
c1out() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$2\"}}" | HOME="$C1SB/home" CLAUDE_PROJECT_DIR="${3:-$C1SB/home}" bash "$C1SB/hooks/$1" 2>/dev/null; }
C1TREE="$C1SB/treerepo"; mkdir -p "$C1TREE"; git -C "$C1TREE" init -q >/dev/null 2>&1
git -C "$C1TREE" config user.email t@t >/dev/null 2>&1; git -C "$C1TREE" config user.name t >/dev/null 2>&1
echo base > "$C1TREE/a.txt"; git -C "$C1TREE" add a.txt >/dev/null 2>&1; git -C "$C1TREE" commit -qm base >/dev/null 2>&1
git -C "$C1TREE" update-ref refs/remotes/origin/main HEAD >/dev/null 2>&1
git -C "$C1TREE" branch -u origin/main >/dev/null 2>&1
echo work > "$C1TREE/a.txt"; git -C "$C1TREE" commit -qam work >/dev/null 2>&1
out=$(c1out proteger-arbol.sh 'git reset --hard HEAD~1' "$C1TREE")
printf '%s' "$out" | grep -qi 'ORFANAR' \
  && ok "CRÍTICO-1: lib ROTA + proteger-arbol + reset destructivo con commit sin pushear → DEGRADA a su fallback heredoc-ciego y SIGUE avisando (antes: exit=1 silencioso, cero aviso)" \
  || bad "CRÍTICO-1: REGRESIÓN — proteger-arbol con lib rota dejó de avisar sobre un reset destructivo real"
rm -rf "$C1SB"

echo ""
echo "== (b1d-m9) M9 (auditoría 2026-09-15 §2.5): --repo \"\$VAR\" es OPACO, no OTRO repo =="
# El valor de --repo se lee como una unidad: entrecomillado no arrastra las comillas ni se come el flag siguiente.
. "$HOOKS/analizar-comando-git.sh"
[ "$(acg_repo_explicito 'gh pr merge 12 --repo org/proyecto --squash')" = "org/proyecto" ] \
  && ok "M9: --repo con slug LITERAL → se lee tal cual" || bad "M9: no leyó el slug literal"
[ "$(acg_repo_explicito 'gh pr merge 12 --repo "$R" --squash')" = "OPACO" ] \
  && ok "M9: --repo \"\$R\" (sustitución de shell) → OPACO, NUNCA '--squash' ni con comillas" \
  || bad "M9: no detectó el valor opaco (regresó al bug viejo)"
[ -z "$(acg_repo_explicito 'gh pr merge 12 --squash')" ] \
  && ok "M9: sin --repo → vacío (no inventa un slug)" || bad "M9: inventó un slug sin --repo"

# ── (b-decis34) B (decisiones #3/#4 de unjordi: el repo/destino va POR GIT en el dir real, NO por análisis de
#    TEXTO). acg_dir_opaco (cd/pushd a $VAR → gatea) + acg_target_dir ignora un -C/cd opaco (cae a pcwd). La lib
#    ya está sourced inline desde el bloque M9 de arriba.
echo ""
echo "== (b-decis34) decisiones #3/#4: resolución por git — acg_dir_opaco + acg_target_dir ignora -C/cd opaco =="
acg_dir_opaco 'cd "$D" && glab mr merge 5'                    && ok "B/acg_dir_opaco: 'cd \$D' (sustitución de shell) → opaco (gatea)" || bad "B/acg_dir_opaco: no detectó un cd a \$VAR"
acg_dir_opaco 'pushd "$P" ; glab mr merge 5'                  && ok "B/acg_dir_opaco: 'pushd \$P' → opaco (gatea)" || bad "B/acg_dir_opaco: no detectó un pushd a \$VAR"
acg_dir_opaco 'cd /ruta/literal && glab mr merge 5'          && bad "B/acg_dir_opaco: FP — un cd a ruta LITERAL marcado opaco" || ok "B/acg_dir_opaco: 'cd /ruta/literal' → NO opaco (literal se resuelve)"
acg_dir_opaco 'glab mr merge 5 --repo org/x ; git -C $M pull' && bad "B/acg_dir_opaco: FP — un '-C \$M' (no cd/pushd) re-rompería el FP L167" || ok "B/acg_dir_opaco: '-C \$M' (no cd/pushd) → NO opaco (el -C lateral no gatea; lo ignora acg_target_dir)"
[ "$(acg_target_dir 'glab mr merge 5 --repo org/x ; git -C $M pull' '/tmp/cwdreal')" = "/tmp/cwdreal" ] \
  && ok "B/acg_target_dir: un '-C \$M' opaco LATERAL se IGNORA → cae al pcwd real (FP axon #442)" || bad "B/acg_target_dir: el '-C \$M' opaco contaminó el dir del merge (debió caer a pcwd)"
[ "$(acg_target_dir 'git -C "$HOME/sub" status' '')" = "$HOME/sub" ] \
  && ok "B/acg_target_dir: '-C \$HOME/sub' se EXPANDE (no se trata como opaco)" || bad "B/acg_target_dir: rompió un -C \$HOME/… (regresión del fix de opacidad)"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b2b) entorno-maquina-guard: AVISA (no bloquea) si entra algo machine-specific al .claude/memory/ del repo =="
EMREPO="$(mktemp -d "${TMPDIR:-/tmp}/brain-em.XXXXXX")"
git -C "$EMREPO" init -q >/dev/null 2>&1
git -C "$EMREPO" config user.email t@t >/dev/null 2>&1
git -C "$EMREPO" config user.name  tester >/dev/null 2>&1
mkdir -p "$EMREPO/.claude/memory"
# HOME sin copia global del guard → la dedupe no cede (corre la copia bajo prueba).
emg() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" \
        | HOME="$EMREPO" CLAUDE_PROJECT_DIR="$EMREPO" bash "$HOOKS/entorno-maquina-guard.sh"; }
emreset() { git -C "$EMREPO" reset -q >/dev/null 2>&1; rm -f "$EMREPO"/.claude/memory/*.md 2>/dev/null; }
# (1) FILENAME-trampa entorno-maquina.md staged → AVISA (additionalContext, NO deny)
printf 'contenido portable\n' > "$EMREPO/.claude/memory/entorno-maquina.md"
git -C "$EMREPO" add .claude/memory/entorno-maquina.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
printf '%s' "$o" | jq -e '.hookSpecificOutput.additionalContext' >/dev/null 2>&1 \
  && ! printf '%s' "$o" | grep -q '"deny"' \
  && ok "entorno-maquina-guard: filename-trampa entorno-maquina.md → AVISA (no bloquea)" \
  || bad "entorno-maquina-guard: no avisó (o bloqueó) el filename-trampa; got: $o"
# (2) CONTENIDO machine-specific (alias + ruta de \$HOME + Rosetta sin condicional) → AVISA
emreset
printf 'alias ls=eza\nruta /Users/fulano/code/x\nSQL corre via Rosetta.\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
printf '%s' "$o" | grep -q 'CONTENIDO machine-specific' \
  && ok "entorno-maquina-guard: contenido machine-specific → AVISA con detalle" \
  || bad "entorno-maquina-guard: no detectó contenido machine-specific; got: $o"
# (3) contenido PORTABLE/CONDICIONAL → silencio (sin falso positivo)
emreset
printf 'Si estas en Apple Silicon usa platform: linux/amd64 (SQL via Rosetta, condicional).\nEn Windows usa Git Bash.\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
[ -z "$o" ] && ok "entorno-maquina-guard: contenido portable/condicional → silencio (sin falso positivo)" || bad "entorno-maquina-guard: falso positivo en contenido condicional; got: $o"
# (4) con contenido que SÍ avisaría ya staged, para que el silencio se deba al comando
emreset
printf 'alias ls=eza\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
# mención entrecomillada de 'git commit' en un grep → silencio
o="$(emg 'grep -r \"git commit\" .')"
[ -z "$o" ] && ok "entorno-maquina-guard: 'git commit' entrecomillado (grep) → silencio" || bad "entorno-maquina-guard: mordió una mención entrecomillada; got: $o"
# (6) archivo machine-specific FUERA de .claude/memory/ → silencio (fuera de alcance)
emreset
printf 'alias ls=eza\n' > "$EMREPO/notas.md"
git -C "$EMREPO" add notas.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
[ -z "$o" ] && ok "entorno-maquina-guard: archivo fuera de .claude/memory/ → silencio (fuera de alcance)" || bad "entorno-maquina-guard: reaccionó fuera de .claude/memory/; got: $o"
# Un commit que corre dentro de `bash -c` también cuenta.
emreset
printf 'alias ls=eza\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg "bash -c 'git commit -m x'")"
printf '%s' "$o" | grep -q 'CONTENIDO machine-specific' \
  && ok "M1: entorno-maquina-guard — 'bash -c \"git commit …\"' ya no evade (unificado con la lib)" \
  || bad "M1: entorno-maquina-guard — 'bash -c' evadió el aviso; got: $o"
# (7) una línea de Rosetta con condicional no tapa a otra sin condicional
emreset
printf 'Si estas en Apple Silicon: Rosetta aplica (condicional).\nSQL corre via Rosetta por defecto.\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
printf '%s' "$o" | grep -q 'Rosetta sin condicional' \
  && ok "entorno-maquina-guard: una línea Rosetta condicional NO silencia a otra incondicional (per-línea)" \
  || bad "entorno-maquina-guard: la condicional silenció a la línea Rosetta incondicional; got: $o"
# (8) 'git -C <otro-repo> commit': se revisa el repo del commit, no el de la sesión
emreset
EMREPO2="$(mktemp -d "${TMPDIR:-/tmp}/brain-em2.XXXXXX")"
git -C "$EMREPO2" init -q >/dev/null 2>&1; git -C "$EMREPO2" config user.email t@t >/dev/null 2>&1; git -C "$EMREPO2" config user.name t >/dev/null 2>&1
mkdir -p "$EMREPO2/.claude/memory"; printf 'x\n' > "$EMREPO2/.claude/memory/entorno-maquina.md"
git -C "$EMREPO2" add .claude/memory/entorno-maquina.md >/dev/null 2>&1
o="$(emg "git -C $EMREPO2 commit -m x")"   # CLAUDE_PROJECT_DIR=EMREPO (limpio); el commit va a EMREPO2 vía -C
printf '%s' "$o" | grep -q 'FILENAME-trampa' \
  && ok "entorno-maquina-guard: 'git -C <repo> commit' honra el -C (analiza el repo del commit, no el cwd)" \
  || bad "entorno-maquina-guard: ignoró el -C (analizó el cwd en vez del repo del commit); got: $o"
rm -rf "$EMREPO2"
# (9) 'git commit -a' mete lo modificado sin stagear; 'git commit -- <ruta>' deja fuera lo demás aunque esté staged
emreset
printf 'portable\n' > "$EMREPO/.claude/memory/correr-en-local.md"; printf 'x\n' > "$EMREPO/otro.txt"
git -C "$EMREPO" add -A >/dev/null 2>&1; git -C "$EMREPO" commit -q -m base >/dev/null 2>&1
printf 'alias ls=eza\n' >> "$EMREPO/.claude/memory/correr-en-local.md"
o="$(emg 'git commit -am x')"; o2="$(emg 'git commit -m x')"
{ printf '%s' "$o" | grep -q 'CONTENIDO machine-specific' && [ -z "$o2" ]; } \
  && ok "entorno-maquina-guard: 'commit -a' revisa lo modificado sin stagear; sin -a no entra y calla" \
  || bad "entorno-maquina-guard: 'commit -a' no vio lo modificado, o avisó de algo que no entra; got: $o / $o2"
git -C "$EMREPO" add -A >/dev/null 2>&1; printf 'y\n' >> "$EMREPO/otro.txt"
o="$(emg 'git commit -m x -- otro.txt')"; o2="$(emg 'git commit -m x -- .claude/memory')"
{ [ -z "$o" ] && printf '%s' "$o2" | grep -q 'CONTENIDO machine-specific'; } \
  && ok "entorno-maquina-guard: 'commit -- <ruta>' solo revisa esa ruta" \
  || bad "entorno-maquina-guard: 'commit -- <ruta>' revisó de más o de menos; got: $o / $o2"
rm -rf "$EMREPO"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b2c) acg_es_merge_mr: qué comandos cuentan como integrar un PR/MR (dispara el barrido de barrer-ramas) =="
# Contrato: cuenta el merge que se EJECUTA (directo, Windows, dentro de eval/bash -c, encadenado); no cuenta el que
# solo se menciona, se imprime, se escribe a un archivo o se consulta con --help/--dry-run.
_esm() { ( . "$HOOKS/analizar-comando-git.sh"; acg_es_merge_mr "$1" ); }
_esm_si() { _esm "$1" && ok "es_merge_mr: cuenta → $2" || bad "es_merge_mr: NO reconoció → $2"; }
_esm_no() { ! _esm "$1" && ok "es_merge_mr: no cuenta → $2" || bad "es_merge_mr: contó como merge → $2"; }
_esm_si 'gh pr merge 5 --squash'                       'gh pr merge'
_esm_si 'glab mr accept 5'                             'glab mr accept'
_esm_si 'glab.exe mr merge 48 --yes'                   'binario de Windows'
_esm_si 'glab mr merge 5 --yes && git status'          'encadenado con otro comando'
_esm_si 'eval "glab mr merge 91 --yes"'                'dentro de eval'
_esm_si 'bash -c "glab mr merge 92 --yes"'             'dentro de bash -c'
_esm_si "bash -lc 'gh pr merge 5 --squash'"            'dentro de bash -lc (flags pegados)'
_esm_si 'env bash -ec "gh pr merge 5 --squash"'        'dentro de env bash -ec'
_esm_si 'bash -c "cd \"/a b\" && gh pr merge 5"'       'tras una ruta con comillas escapadas dentro de bash -c'
_esm_si 'git commit -m "di \"hola" && gh pr merge 5'   'tras un mensaje con una comilla escapada'
_esm_si 'GH_TOKEN=x gh pr merge 5'                     'con una variable de entorno delante'
_esm_no "grep -c 'gh pr merge 5' notas.md"             'búsqueda con grep -c (no es bash -c)'
_esm_no 'git commit -m "luego corre gh pr merge 5"'    'mención en un mensaje de commit'
_esm_no 'echo gh pr merge 5 --squash'                  'texto impreso con echo'
_esm_no 'cat > nota.md <<< gh pr merge 5'              'texto que se escribe a un archivo'
_esm_no 'gh pr merge --help'                           'ayuda'
_esm_no 'gh pr view 5'                                 'consulta del PR'
_esm_no 'git merge feat/x'                             'merge local'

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

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3a2) proteger-fuente-cerebro: AVISA al editar la copia INSTALADA que TIENE fuente (regenerable) =="
# Hueco real: una regla escrita en la copia INSTALADA (~/.claude/skills|hooks) muere en el próximo
# install-brain. El guard avisa (no bloquea) si el file_path cae ahí Y existe la fuente correspondiente.
PFFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-pf.XXXXXX")"
PFH="$PFFIX/home"; PFB="$PFFIX/clon"
mkdir -p "$PFH/.claude/hooks" "$PFH/.claude/skills/cerrar-slice" "$PFB/brain/hooks" "$PFB/brain/skills/cerrar-slice"
printf 'installed\n' > "$PFH/.claude/hooks/no-bypass-deploy.sh"          # hook con fuente
printf 'source\n'    > "$PFB/brain/hooks/no-bypass-deploy.sh"
printf 'installed\n' > "$PFH/.claude/skills/cerrar-slice/SKILL.md"       # skill con fuente
printf 'source\n'    > "$PFB/brain/skills/cerrar-slice/SKILL.md"
printf 'local\n'     > "$PFH/.claude/hooks/mi-hook-local.sh"             # hook LOCAL (sin fuente)
pf() { printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$1\"}}" \
       | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" bash "$HOOKS/proteger-fuente-cerebro.sh"; }
has_ctx() { printf '%s' "$1" | jq -e '.hookSpecificOutput.additionalContext | test("proteger-fuente-cerebro")' >/dev/null 2>&1; }
# (1) editar hook INSTALADO que tiene fuente → AVISA
o="$(pf "$PFH/.claude/hooks/no-bypass-deploy.sh")"
has_ctx "$o" && ok "proteger-fuente: editar hook instalado CON fuente → AVISA" || bad "proteger-fuente: no avisó del hook instalado; got: $o"
# (2) editar skill INSTALADA que tiene fuente → AVISA (y nombra la ruta de la fuente)
o="$(pf "$PFH/.claude/skills/cerrar-slice/SKILL.md")"
{ has_ctx "$o" && printf '%s' "$o" | jq -r '.hookSpecificOutput.additionalContext' | grep -qF "$PFB/brain/skills/cerrar-slice/SKILL.md"; } \
  && ok "proteger-fuente: editar skill instalada CON fuente → AVISA y nombra la fuente" || bad "proteger-fuente: no avisó/no nombró la fuente de la skill; got: $o"
# (3) editar hook LOCAL (sin fuente) → silencio
o="$(pf "$PFH/.claude/hooks/mi-hook-local.sh")"
[ -z "$o" ] && ok "proteger-fuente: hook local SIN fuente → silencio" || bad "proteger-fuente: avisó de un hook local; got: $o"
# (4) archivo fuera de ~/.claude/skills|hooks → silencio
o="$(pf "$PFFIX/random.txt")"
[ -z "$o" ] && ok "proteger-fuente: archivo fuera de skills|hooks → silencio (fuera de alcance)" || bad "proteger-fuente: reaccionó fuera de alcance; got: $o"
# (5) escape CLAUDE_SKIP_PROTEGER_FUENTE=1 → silencio aunque haya fuente
o="$(printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$PFH/.claude/hooks/no-bypass-deploy.sh\"}}" \
     | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" CLAUDE_SKIP_PROTEGER_FUENTE=1 bash "$HOOKS/proteger-fuente-cerebro.sh")"
[ -z "$o" ] && ok "proteger-fuente: escape CLAUDE_SKIP_PROTEGER_FUENTE=1 → silencio" || bad "proteger-fuente: el escape no calló; got: $o"
# (6) fail-open SIN jq (PATH sin jq; bash por ruta absoluta para no depender del PATH) → silencio
BASHBIN="$(command -v bash)"
o="$(printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$PFH/.claude/hooks/no-bypass-deploy.sh\"}}" \
     | PATH="/nonexistent-dir" HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" "$BASHBIN" "$HOOKS/proteger-fuente-cerebro.sh")"; rc=$?
[ -z "$o" ] && [ "$rc" = 0 ] && ok "proteger-fuente: fail-open sin jq → silencio (no bloquea)" || bad "proteger-fuente: no falló abierto sin jq; got: $o"
# (7) editar el CLON INFRA en sitio (~/.cortex/brain/…) → AVISA "CLON INFRA" (el caso que hizo axon-master)
o="$(pf "$PFH/.cortex/brain/skills/checkpoint/SKILL.md")"
{ has_ctx "$o" && printf '%s' "$o" | jq -r '.hookSpecificOutput.additionalContext' | grep -qF "CLON INFRA"; } \
  && ok "proteger-fuente: editar ~/.cortex/brain en sitio → AVISA (clon infra regenerable)" || bad "proteger-fuente: no avisó del clon infra; got: $o"
# (7b) idem bajo el nombre pre-rename ~/.claude-brain/brain/…
o="$(pf "$PFH/.claude-brain/brain/hooks/git-branch-guard.sh")"
has_ctx "$o" && ok "proteger-fuente: editar ~/.claude-brain/brain en sitio → AVISA" || bad "proteger-fuente: no avisó del clon infra pre-rename; got: $o"
# (7c) ANTI-FALSO-POSITIVO: un clon de DESARROLLO (ruta NO oculta), aunque CLAUDE_BRAIN_DIR apunte ahí,
#      es fuente EDITABLE → silencio (no confundirlo con el clon infra oculto)
o="$(printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$PFH/code/cortex/brain/skills/checkpoint/SKILL.md\"}}" \
     | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFH/code/cortex" bash "$HOOKS/proteger-fuente-cerebro.sh")"
[ -z "$o" ] && ok "proteger-fuente: editar clon de DESARROLLO (no oculto) → silencio (anti-falso-positivo)" || bad "proteger-fuente: avisó de un clon de desarrollo; got: $o"
# (8) settings.json: solo avisa si el cambio descablea un hook del cerebro o agrega un escape de guard; un permiso o
# el tema, no.
printf 'proteger-arbol global hook\nno-bypass-deploy global hook\n' > "$PFB/brain/hooks/MANIFEST"
pfset() {  # $1=old_string $2=new_string → additionalContext de un Edit a ~/.claude/settings.json
  jq -nc --arg f "$PFH/.claude/settings.json" --arg o "$1" --arg n "$2" '{tool_name:"Edit",tool_input:{file_path:$f,old_string:$o,new_string:$n}}' \
    | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" bash "$HOOKS/proteger-fuente-cerebro.sh" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null
}
o="$(pfset '{"command":"bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/proteger-arbol.sh\""}' '')"
printf '%s' "$o" | grep -q 'proteger-arbol' \
  && ok "proteger-fuente settings: quitar el cableado de un hook del cerebro → AVISA (tu propio candado)" \
  || bad "proteger-fuente settings: no avisó al decablear un hook del cerebro; got: $o"
# Renombrar el command a <hook>.sh.off también lo desactiva.
o="$(pfset '{"command":"bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/proteger-arbol.sh\""}' '{"command":"bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/proteger-arbol.sh.off\""}')"
printf '%s' "$o" | grep -q 'proteger-arbol' \
  && ok "proteger-fuente settings: renombrar el command a <hook>.sh.off (desactivar) → AVISA (frontera de palabra)" \
  || bad "proteger-fuente settings: no avisó al desactivar un hook vía .sh.off (subcadena evadió); got: $o"
o="$(pfset '"env": {' '"env": { "CLAUDE_SKIP_PROTEGER_FUENTE": "1",')"
printf '%s' "$o" | grep -q 'ESCAPE de guard' \
  && ok "proteger-fuente settings: agregar un escape de guard (CLAUDE_SKIP_*) en env → AVISA" \
  || bad "proteger-fuente settings: no avisó al agregar un escape de guard; got: $o"
# Las perillas de la lib de git (ACG_*) también son escapes.
o="$(pfset '"env": {' '"env": { "ACG_PATH_AUGMENT": "0",')"
printf '%s' "$o" | grep -q 'ESCAPE de guard' \
  && ok "proteger-fuente settings: agregar ACG_PATH_AUGMENT (perilla de la lib de git-guards) en env → AVISA" \
  || bad "proteger-fuente settings: no avisó al agregar una perilla ACG_* por env; got: $o"
o="$(pfset '"allow": [' '"allow": [ "Bash(npm test)",')"
[ -z "$o" ] && ok "proteger-fuente settings: agregar un permiso Bash legítimo → silencio (no toda edición avisa)" || bad "proteger-fuente settings: FP en un permiso legítimo; got: $o"
o="$(pfset '"theme": "dark"' '"theme": "light"')"
[ -z "$o" ] && ok "proteger-fuente settings: cambiar una opción benigna (tema) → silencio" || bad "proteger-fuente settings: FP al cambiar el tema; got: $o"
rm -rf "$PFFIX"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3a3) verificar-cerebro: drift-check instalada-vs-fuente (idéntica→0; difiere→la lista; local→ignora) =="
DVFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-dv.XXXXXX")"
DVH="$DVFIX/home"; DVB="$DVFIX/clon"
mkdir -p "$DVH/.claude/hooks" "$DVH/.claude/skills" "$DVB/brain/hooks" "$DVB/brain/skills"
printf '%s\n' 'alpha  global  hook' > "$DVB/brain/hooks/MANIFEST"   # MANIFEST mínimo para no ensuciar
dv() { HOME="$DVH" CLAUDE_BRAIN_DIR="$DVB" bash "$HOOKS/verificar-cerebro.sh" 2>&1; }
# Fase 1 — instalada idéntica a la fuente → 0 drift
printf 'same\n' > "$DVH/.claude/hooks/alpha.sh"
printf 'same\n' > "$DVB/brain/hooks/alpha.sh"
dvout="$(dv)"
printf '%s' "$dvout" | grep -q 'sin drift instalada-vs-fuente en hooks' \
  && ok "verificar-cerebro drift: instalada idéntica → 0 drift" || bad "verificar-cerebro drift: no reportó 'sin drift'; got: $dvout"
# Fase 2 — instalada con una línea EXTRA (y más nueva) → la lista con dirección; un local (sin fuente) → se ignora
printf 'orig\n'          > "$DVB/brain/hooks/beta.sh";  touch -t 200001010000 "$DVB/brain/hooks/beta.sh"
printf 'orig\nEXTRA\n'   > "$DVH/.claude/hooks/beta.sh"                       # difiere y es más nueva
printf 'solo-local\n'    > "$DVH/.claude/hooks/gamma.sh"                      # sin fuente → NO es este drift
dvout2="$(dv)"
printf '%s' "$dvout2" | grep -q 'drift instalada≠fuente (hooks): beta.sh' \
  && ok "verificar-cerebro drift: instalada que difiere → la LISTA" || bad "verificar-cerebro drift: no listó beta.sh; got: $dvout2"
printf '%s' "$dvout2" | grep -q 'beta.sh.*MÁS NUEVA' \
  && ok "verificar-cerebro drift: distingue dirección (instalada más nueva → portar a la fuente)" || bad "verificar-cerebro drift: no marcó la dirección; got: $dvout2"
printf '%s' "$dvout2" | grep -q 'gamma.sh' \
  && bad "verificar-cerebro drift: reportó un archivo LOCAL sin fuente (falso positivo); got: $dvout2" \
  || ok "verificar-cerebro drift: archivo local sin fuente → NO se reporta"
rm -rf "$DVFIX"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (vfc-E) verificar-firma-canonica (E): la denylist de hooks retirados DERIVA del MANIFEST+RETIRED, no fija =="
# Un hook retirado que la memoria describe como vivo se señala; una nota que dice que se retiró, no.
VFC="$SCRIPT_DIR/verificar-firma-canonica.sh"
if [ -f "$VFC" ]; then
  _vfc_mk() { mkdir -p "$1/.claude/memory"; printf '# firma\n' > "$1/CLAUDE.md"; printf '%s\n' "$2" > "$1/.claude/memory/MEMORY.md"; }
  _vfc_E() { bash "$VFC" "$1" 2>&1 | grep -iE 'hook RETIRADO'; }
  # (1) un hook retirado SOLO conocido por el MANIFEST (git-branch-guard), mencionado como VIVO → AVISA.
  VFC1="$(mktemp -d)"; _vfc_mk "$VFC1" '- git-branch-guard: push directo a develop -> denegado (guard vivo)'
  _vfc_E "$VFC1" | grep -q 'git-branch-guard' \
    && ok "vfc-E: un retirado del MANIFEST (git-branch-guard) nombrado como VIVO → WARN (denylist derivada, no fija)" \
    || bad "vfc-E: no detectó git-branch-guard (la denylist sigue fija en precompact-volcar-estado)"
  rm -rf "$VFC1"
  # (2) el MISMO hook en una NOTA DE RETIRO (con marca) → silencio (no FP sobre historia legítima).
  VFC2="$(mktemp -d)"; _vfc_mk "$VFC2" 'git-branch-guard se RETIRO el 2026-10-21 (lapida en el MANIFEST); su logica vive en PASO 0.'
  _vfc_E "$VFC2" | grep -q 'git-branch-guard' \
    && bad "vfc-E: FP — avisó sobre una NOTA DE RETIRO legítima de git-branch-guard" \
    || ok "vfc-E: una nota de retiro (con marca 'RETIRO/lapida/…') NO dispara (per-línea, sin FP)"
  rm -rf "$VFC2"
else
  echo "  (falta verificar-firma-canonica.sh → SKIP vfc-E)"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3h) cementerio.sh: add acuña ID determinista + dedup · verify caza ref huérfana =="
CEMFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-cem.XXXXXX")"
CEMMEM="$CEMFIX/.claude/memory"; mkdir -p "$CEMMEM"
cem() { CLAUDE_MEMORY_DIR="$CEMMEM" bash "$HOOKS/cementerio.sh" "$@"; }
# (1) add acuña un ID content-hash DETERMINISTA (9 hex de sha1 del "qué murió") y devuelve la ref
id1="$(cem add "Mito de prueba" "detalle X" | tr -d '()')"          # (🪦#xxxxxxxxx) → 🪦#xxxxxxxxx
want="🪦#7c266ff86"   # printf 'Mito de prueba' | shasum
[ "$id1" = "$want" ] && ok "cementerio add: ID content-hash determinista ($id1)" || bad "cementerio add: ID no determinista (got '$id1' want '$want')"
# (2) crea cementerio.md con el header + la entrada
{ grep -q 'Cementerio del cerebro' "$CEMMEM/cementerio.md" && grep -q "### $id1 — Mito de prueba" "$CEMMEM/cementerio.md"; } \
  && ok "cementerio add: siembra cementerio.md (header + entrada)" || bad "cementerio add: no sembró header/entrada"
# (3) DEDUP: re-add del MISMO "qué murió" → mismo ID, NO duplica la entrada
cem add "Mito de prueba" "detalle reworded" >/dev/null
n=$(grep -c "### $id1 " "$CEMMEM/cementerio.md")
[ "$n" -eq 1 ] && ok "cementerio add: dedup natural (mismo texto = 1 sola lápida)" || bad "cementerio add: duplicó la lápida (n=$n)"
# (4) verify LIMPIO: una ref real → sin huérfanas → exit 0
printf 'ver la lápida (%s) aquí\n' "$id1" > "$CEMMEM/nota.md"
cem verify >/dev/null 2>&1 && ok "cementerio verify: ref válida → exit 0" || bad "cementerio verify: falló con una ref válida"
# (5) verify HUÉRFANA: ref a un ID inexistente → la reporta + exit != 0
printf 'ref mala (🪦#deadbeef1) sin lápida\n' >> "$CEMMEM/nota.md"
cemout="$(cem verify 2>&1)"; cemrc=$?
{ [ "$cemrc" -ne 0 ] && printf '%s' "$cemout" | grep -q 'deadbeef1'; } \
  && ok "cementerio verify: caza ref HUÉRFANA (exit != 0)" || bad "cementerio verify: no cazó la huérfana (rc=$cemrc)"
rm -rf "$CEMFIX"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3b) limpiar-worktrees: base de integración configurable + detección por cherry (G7) =="
# Flujo mini-develop: la base es una rama PERSONAL (no develop) y las ramitas se integran por merge
# LOCAL (a veces squash) → antes quedaban zombies eternos (base fija a develop + sin detección por
# equivalencia de parche). Ahora: CLAUDE_INTEGRACION_BASE fija la base; git cherry caza el squash local.
G7ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-g7.XXXXXX")"; G7REPO="$G7ROOT/repo"; mkdir -p "$G7REPO"
git -C "$G7REPO" init -q >/dev/null 2>&1
git -C "$G7REPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$G7REPO" config user.email t@t >/dev/null 2>&1
git -C "$G7REPO" config user.name  tester >/dev/null 2>&1
printf 'base\n' > "$G7REPO/base.txt"; git -C "$G7REPO" add base.txt >/dev/null 2>&1; git -C "$G7REPO" commit -qm base >/dev/null 2>&1
# ramita MERGEADA por squash LOCAL a la rama personal (no queda de ancestro, pero su parche sí está)
git -C "$G7REPO" checkout -q -b feat/hecha >/dev/null 2>&1
printf 'x\n' > "$G7REPO/f.txt"; git -C "$G7REPO" add f.txt >/dev/null 2>&1; git -C "$G7REPO" commit -qm hecha >/dev/null 2>&1
git -C "$G7REPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$G7REPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$G7REPO" commit -qm "squash feat/hecha" >/dev/null 2>&1
git -C "$G7REPO" worktree add -q "$G7ROOT/wt-hecha" feat/hecha >/dev/null 2>&1
# ramita VIVA (commits nuevos aún no integrados)
git -C "$G7REPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
printf 'y\n' > "$G7REPO/g.txt"; git -C "$G7REPO" add g.txt >/dev/null 2>&1; git -C "$G7REPO" commit -qm viva >/dev/null 2>&1
git -C "$G7REPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$G7REPO" worktree add -q "$G7ROOT/wt-viva" feat/viva >/dev/null 2>&1
out="$(cd "$G7REPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$out" | grep -q 'zombie.*feat/hecha' && ok "G7: ramita squash-mergeada a rama personal (base configurable) → zombie" || bad "G7: no detectó como zombie la ramita squash-mergeada a la rama personal; got: $out"
printf '%s' "$out" | grep -q 'DEJADO.*feat/viva'  && ok "G7: ramita viva no integrada → conservada"                                     || bad "G7: no conservó la ramita viva; got: $out"
rm -rf "$G7ROOT"

# ── (b3-grave) PROTECCIÓN ANTI-AGENTE-VIVO + anti-regresión (reflog) ────────────────────────────────
# GRAVE 2026-10-20 (axon-master): una rama RECIÉN creada de la base (0 commits) es indistinguible de "ya
# integrada" por equivalencia de parche → el barrido la declaraba zombie y, con el árbol LIMPIO (agente entre
# ediciones), git BORRABA su worktree con el agente dentro (25 turnos perdidos). Fix: una rama recién nacida
# DE VERDAD (0 commits propios + árbol limpio + reflog SOLO «Created from», sin trabajo) se RETIENE antes del
# veredicto de zombie. REGRESIÓN que atrapó claudio: ff/merge-commit dejan 0-ahead+limpio = misma huella que
# un recién nacido → el reflog (con «commit:»/«merge:») las distingue. Las 6 filas de la tabla de claudio:
GVROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-gv.XXXXXX")"; GVREPO="$GVROOT/repo"; mkdir -p "$GVREPO"
git -C "$GVREPO" init -q >/dev/null 2>&1
git -C "$GVREPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$GVREPO" config user.email t@t >/dev/null 2>&1; git -C "$GVREPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$GVREPO/base.txt"; git -C "$GVREPO" add base.txt >/dev/null 2>&1; git -C "$GVREPO" commit -qm base >/dev/null 2>&1
gv_commit() { git -C "$GVREPO" checkout -q -b "$1" miDevelop >/dev/null 2>&1; printf '%s\n' "$1" > "$GVREPO/${2}.txt"; git -C "$GVREPO" add "${2}.txt" >/dev/null 2>&1; git -C "$GVREPO" commit -qm "$2" >/dev/null 2>&1; git -C "$GVREPO" checkout -q miDevelop >/dev/null 2>&1; }
# fila 1 — agente recién arrancado: 0 commits, LIMPIO → conservar (ACTIVO) [el GRAVE]
git -C "$GVREPO" branch feat/recien miDevelop >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-recien" feat/recien >/dev/null 2>&1
# fila 2 — agente trabajando sin commit: 0 commits, SUCIO → conservar por el camino SUCIO (NO ACTIVO)
git -C "$GVREPO" branch feat/sucia miDevelop >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-sucia" feat/sucia >/dev/null 2>&1
printf 'editado sin commitear\n' >> "$GVROOT/wt-sucia/base.txt"
# fila 3 — integrado por FAST-FORWARD (reflog con commit) → barrer (zombie)
gv_commit feat/ff ff; git -C "$GVREPO" merge --ff-only feat/ff >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-ff" feat/ff >/dev/null 2>&1
# fila 4 — integrado por MERGE COMMIT (--no-ff) → barrer (zombie)
gv_commit feat/mc mc; git -C "$GVREPO" merge --no-ff -m "merge mc" feat/mc >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-mc" feat/mc >/dev/null 2>&1
# fila 5 — integrado por SQUASH → barrer (zombie)
gv_commit feat/sq sq; git -C "$GVREPO" merge --squash feat/sq >/dev/null 2>&1; git -C "$GVREPO" commit -qm "squash feat/sq" >/dev/null 2>&1
git -C "$GVREPO" worktree add -q "$GVROOT/wt-sq" feat/sq >/dev/null 2>&1
# fila 6 — commits SIN integrar → conservar (DEJADO vivo)
gv_commit feat/viva viva
git -C "$GVREPO" worktree add -q "$GVROOT/wt-viva" feat/viva >/dev/null 2>&1
# HORAS=0: aquí protege no tener commits propios, no la edad
gvout="$(cd "$GVREPO" && CLAUDE_WT_RECIEN_HORAS=0 CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
# fila 1
if printf '%s' "$gvout" | grep -qE 'ACTIVO.*feat/recien' && ! printf '%s' "$gvout" | grep -qE 'zombie.*feat/recien'; then
  ok "b3-grave 1: recién arrancado (0 commits, limpio) → ACTIVO, NO zombie (el GRAVE; el viejo lo borraba)"
else bad "b3-grave 1: no protegió al recién arrancado (o salió como zombie); got: $gvout"; fi
# fila 2
printf '%s' "$gvout" | grep -qE 'SUCIO \(no se tocaría\).*feat/sucia' \
  && ok "b3-grave 2: trabajando sin commit (sucio) → se conserva y se reporta SUCIO" \
  || bad "b3-grave 2: una rama sin commits con el árbol sucio no se reportó SUCIO; got: $gvout"
# filas 3,4,5 — integrados por ff / merge-commit / squash → DEBEN barrerse (anti-regresión de claudio)
for b in ff mc sq; do
  if printf '%s' "$gvout" | grep -qE "zombie.*feat/$b"; then ok "b3-grave 3-5: integrado por $b → zombie (se barre; reflog lo distingue del recién nacido)"
  else bad "b3-grave 3-5: integrado por $b NO se barrió (REGRESIÓN: 0-ahead+limpio tratado como recién nacido); got: $gvout"; fi
done
# fila 6
printf '%s' "$gvout" | grep -qE 'DEJADO.*feat/viva' \
  && ok "b3-grave 6: commits sin integrar → DEJADO vivo (conservado)" \
  || bad "b3-grave 6: no conservó la rama con commits sin integrar; got: $gvout"
rm -rf "$GVROOT"

# (b3-uso) Un agente trabaja en su worktree y el barrido no se lo borra; lo
# integrado y vacío sí se barre. Se mira la CARPETA y la RAMA después de barrer de verdad, no el reporte. El clon tiene
# su mini un commit atrás de origin, como queda tras un fetch sin pull. La ruta lleva acento y espacio.
echo ""
echo "== (b3-uso) limpiar-worktrees: no borra un worktree en uso ni recién creado; sí el integrado sin nadie adentro =="
USTMP="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-uso.XXXXXX")" && pwd -P)"; USROOT="$USTMP/código wt"; mkdir -p "$USROOT"; USO="$USROOT/origen"; USR="$USROOT/repo"
usg() { git -c user.email=t@t -c user.name=t "$@" >/dev/null 2>&1; }
usc() { printf '%s\n' "$2" > "$1/$2.txt"; usg -C "$1" add "$2.txt"; usg -C "$1" commit -qm "$2"; }   # dir · nombre → un commit
usbarre() { ( cd "$1" && shift && env -u LC_ALL -u LC_CTYPE -u LANG "$@" bash "$HOOKS/limpiar.sh" worktrees 2>&1 ); }   # dir · VAR=x…
usrama() { git -C "$USR" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
usg init -q -b develop "$USO"; usc "$USO" base; usg -C "$USO" checkout -q -b DevelopAna; usc "$USO" a
usg clone -q -b DevelopAna "$USO" "$USR"; usg -C "$USR" branch develop origin/develop
for _w in ocupada sola; do   # integradas de verdad, con commits propios: una con un proceso adentro y otra sola
  usg -C "$USR" worktree add -b "feat/$_w" "$USROOT/$_w" DevelopAna; usc "$USROOT/$_w" "$_w"
  usg -C "$USR" merge --no-ff -m "merge $_w" "feat/$_w"
done
usc "$USO" b; usg -C "$USR" fetch -q
usg -C "$USR" worktree add -b feat/nueva "$USROOT/nueva" origin/DevelopAna
mkdir -p "$USROOT/ocupada/sub"
( cd "$USROOT/ocupada/sub" && exec sleep 120 ) >/dev/null 2>&1 & USPID=$!
[ "$(git -C "$USR" rev-list --count DevelopAna..feat/nueva 2>/dev/null)" = 1 ] && [ -d "$USROOT/sola" ] && kill -0 "$USPID" 2>/dev/null \
  && ok "b3-uso(teeth): feat/nueva sale de origin/DevelopAna con la mini local atrás, y hay un proceso en feat/ocupada" || bad "b3-uso(teeth): escenario mal armado"
usout="$(usbarre "$USR" CLAUDE_WT_RECIEN_HORAS=0)"   # sin nadie adentro de feat/nueva y sin contar su edad: la protege la base remota
[ -d "$USROOT/nueva" ] && ok "b3-uso: el worktree recién creado desde origin/<mini> sobrevive con la mini local atrás" || bad "b3-uso: BORRÓ el worktree recién creado; got: $usout"
[ -d "$USROOT/ocupada" ] && ok "b3-uso: el worktree con un proceso adentro sobrevive aunque su rama ya esté integrada" || bad "b3-uso: BORRÓ un worktree con un proceso adentro; got: $usout"
[ -d "$USROOT/sola" ] && bad "b3-uso: dejó de barrer un worktree integrado sin nadie adentro; got: $usout" || ok "b3-uso: el worktree integrado y sin nadie adentro se barre"
( cd "$USR" && bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
usrama feat/nueva && usrama feat/ocupada && ok "b3-uso: el barrido de ramas tampoco borra las de los worktrees conservados" || bad "b3-uso: el barrido de ramas borró la rama de un worktree conservado"
usrama feat/sola && bad "b3-uso: la rama integrada sin worktree no se barrió" || ok "b3-uso: la rama integrada que quedó sin worktree se barre"
kill "$USPID" 2>/dev/null; wait "$USPID" 2>/dev/null
usout="$(usbarre "$USR")"
[ -d "$USROOT/ocupada" ] && bad "b3-uso: el proceso ya salió y el worktree integrado sigue sin barrerse; got: $usout" || ok "b3-uso: al salir el proceso, el worktree integrado se barre"
# dos minis locales y HEAD en ninguna: la base cae a develop, donde la mini entró por squash. Ninguna cuenta de
# commits da 0; protege la edad de la rama, y esa protección vence.
usg -C "$USR" branch DevelopBeto develop; usg -C "$USR" checkout -q -b otra develop
usg -C "$USO" checkout -q develop; usg -C "$USO" merge --squash DevelopAna; usg -C "$USO" commit -qm "squash de la mini"; usg -C "$USR" fetch -q
usout="$(usbarre "$USR")"
[ -d "$USROOT/nueva" ] && ok "b3-uso: recién creada desde otra mini que la base resuelta → sobrevive por su edad" || bad "b3-uso: BORRÓ una rama recién creada desde otra mini; got: $usout"
usout="$(usbarre "$USR" CLAUDE_WT_RECIEN_HORAS=0)"
[ -d "$USROOT/nueva" ] && bad "b3-uso: vencida la edad, el worktree integrado sin trabajo no se barre; got: $usout" || ok "b3-uso: vencida la edad, se barre"
# sin forma de ver los procesos, conserva
usg -C "$USR" checkout -q DevelopAna; usg -C "$USR" branch -D DevelopBeto
usg -C "$USR" worktree add -b feat/ciega "$USROOT/ciega" DevelopAna; usc "$USROOT/ciega" ciega; usg -C "$USR" merge --no-ff -m c feat/ciega
mkdir -p "$USTMP/hooks" "$USTMP/home"; cp "$HOOKS"/*.sh "$USTMP/hooks/"
sed 's/^_listar_cwds() {.*/_listar_cwds() { return 0/' "$HOOKS/limpiar-impl-worktrees.sh" > "$USTMP/hooks/limpiar-impl-worktrees.sh"
usout="$( cd "$USR" && bash "$USTMP/hooks/limpiar.sh" worktrees 2>&1 )"
[ -d "$USROOT/ciega" ] && ok "b3-uso: si no puede ver los procesos, conserva" || bad "b3-uso: sin poder ver los procesos BORRÓ; got: $usout"
# el disparo real tras un merge corrido DESDE el worktree que se integró: el lanzador no se cuenta a sí mismo
jq -n --arg d "$USROOT/ciega" '{tool_name:"Bash",cwd:$d,tool_input:{command:"gh pr merge 1 --squash"}}' \
  | ( cd / && HOME="$USTMP/home" CLAUDE_CONFIG_DIR="$USTMP/home/.claude" CLAUDE_PROJECT_DIR="$USR" bash "$HOOKS/barrer-ramas.sh" >/dev/null 2>&1 )
_i=0; while [ "$_i" -lt 150 ] && usrama feat/ciega; do _i=$((_i+1)); sleep 0.1; done
usout="$(cat "$USTMP"/home/.claude/memory/.barrer-ramas/*.log 2>/dev/null)"
[ -d "$USROOT/ciega" ] && bad "b3-uso: tras el merge, no barrió el worktree integrado desde el que se lanzó; got: $usout" || ok "b3-uso: tras un merge desde el propio worktree, ese worktree se barre"
usrama feat/ciega && bad "b3-uso: borrado el worktree desde el que se lanzó, no barrió su rama; got: $usout" || ok "b3-uso: y su rama se barre en la misma pasada"
rm -rf "$USTMP"

# Un agente abre su worktree con un commit vacío de marca y tarda en guardar algo; mientras, develop avanza en el servidor. Otro se puso al día con
# un rebase y otro abrió el suyo desde la mini de Ana. Otros tres ya terminaron: el trabajo de uno, un cherry-pick, entró a develop
# por fast-forward y el de dos, aplastado; uno de ellos además bajó develop. Los dos últimos no dejan marca y solo han bajado develop, con merge o con pull. Todos nacieron hoy y el clon no ha hecho pull.
MKT="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-marca.XXXXXX")" && pwd -P)"; MKR="$MKT/repo"; usg init -q -b develop "$MKT/o"; usc "$MKT/o" base; usg -C "$MKT/o" checkout -q -b DevelopAna; usc "$MKT/o" de-ana; usg -C "$MKT/o" checkout -q -b suelta develop; usc "$MKT/o" trabajo-unida; usg -C "$MKT/o" checkout -q develop; usg clone -q "$MKT/o" "$MKR"
for _w in marcada aldia deana hecha bajada unida; do _b=develop; [ $_w != deana ] || _b=DevelopAna; usg -C "$MKR" worktree add -b "feat/$_w" "$MKT/$_w" origin/$_b; usg -C "$MKT/$_w" commit --allow-empty -m "marca de $_w"; done
usg -C "$MKT/unida" cherry-pick origin/suelta; for _w in conmerge conpull; do usg -C "$MKR" worktree add -b "feat/$_w" "$MKT/$_w" origin/develop; done; usg -C "$MKT/o" fetch "$MKR" feat/unida; usg -C "$MKT/o" merge --ff-only FETCH_HEAD
usg -C "$MKT/o" merge --squash DevelopAna; usg -C "$MKT/o" commit -m otro; usg -C "$MKR" fetch -q; usg -C "$MKT/aldia" rebase origin/develop; usg -C "$MKT/conmerge" merge --ff-only origin/develop; usg -C "$MKT/conpull" pull --ff-only origin develop
for _w in hecha bajada; do usc "$MKT/$_w" "trabajo-$_w"; usg -C "$MKT/o" fetch "$MKR" "feat/$_w"; usg -C "$MKT/o" merge --squash FETCH_HEAD; usg -C "$MKT/o" commit -m "entra $_w"; done
usg -C "$MKR" fetch -q; usg -C "$MKT/bajada" merge --no-edit origin/develop; usc "$MKT/o" final; usg -C "$MKR" fetch -q
mk_quedan() { usbarre "$MKR" "$@" > "$MKT/log"; ( cd "$MKR" && bash "$HOOKS/limpiar.sh" ramas --no-fetch >> "$MKT/log" 2>&1 ); (cd "$MKT" && ls -d marcada aldia deana hecha bajada unida conmerge conpull 2>/dev/null | tr '\n' ' '); git -C "$MKR" for-each-ref --format='%(refname:short)' refs/heads/feat | tr '\n' ' '; }   # carpetas y ramas después de barrer
r="$(git -C "$MKR" rev-list --count develop..origin/develop) $(git -C "$MKT/marcada" log --format=%s -1) $(git -C "$MKT/aldia" log --format=%s -2 | tr '\n' ' ')$(git -C "$MKT/bajada" ls-files | wc -l | tr -d ' ') $(ls "$MKT/deana" | tr '\n' ' ')"; _q="$(mk_quedan)"
{ [ "$r" = "6 marca de marcada marca de aldia otro 5 base.txt de-ana.txt " ] && [ "$(printf '%s' "$_q" | grep -oE '(feat/)?(marcada|aldia|deana)' | tr '\n' ' ')" = "aldia deana marcada feat/aldia feat/deana feat/marcada " ]; } \
  && ok "b3-uso: el worktree recién abierto que solo trae su commit de marca sobrevive aunque develop avance, también si se puso al día o salió de una mini" || bad "b3-uso: BORRÓ el worktree o la rama de un agente que apenas dejó su marca; escenario: $r quedan: $_q"
printf '%s' "$_q" | grep -qE 'hecha|bajada|unida' && bad "b3-uso: por su marca dejó de barrer lo ya integrado; quedan: $_q" || ok "b3-uso: con marca y el trabajo ya integrado se barre sin esperar la edad, también si bajó develop"
[ "$(git -C "$MKR" log -g --format=%gs feat/conmerge feat/conpull | grep -c 'Fast-forward$') $(printf '%s' "$_q" | grep -oE '(feat/)?con(merge|pull)' | tr '\n' ' ')" = "2 conmerge conpull feat/conmerge feat/conpull " ] \
  && ok "b3-uso: el worktree sin commits que solo bajó develop, con merge o con pull, sobrevive aunque develop siga avanzando" || bad "b3-uso: BORRÓ el worktree o la rama de un agente que solo se había puesto al día; quedan: $_q"
_q="$(mk_quedan CLAUDE_WT_RECIEN_HORAS=0)"; [ -z "$_q" ] && ok "b3-uso: vencida la edad, el worktree que solo trae su marca, o que solo bajó develop, se barre con su rama" || bad "b3-uso: la marca protege para siempre; quedan: $_q"
rm -rf "$MKT"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (b3c) limpiar-ramas: barre ramas LOCALES integradas (squash) y CONSERVA trabajo vivo + protegidas =="
# El squash rompe `git branch -d` (la rama no queda de ancestro) y `fetch --prune` no toca ramas locales
# → se acumulan. limpiar-ramas usa la MISMA lib zombie (ramas-zombie.sh) que limpiar-worktrees.
LRROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr.XXXXXX")"; LRREPO="$LRROOT/repo"; mkdir -p "$LRREPO"
git -C "$LRREPO" init -q >/dev/null 2>&1
git -C "$LRREPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$LRREPO" config user.email t@t >/dev/null 2>&1; git -C "$LRREPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$LRREPO/base.txt"; git -C "$LRREPO" add base.txt >/dev/null 2>&1; git -C "$LRREPO" commit -qm base >/dev/null 2>&1
# (1) rama integrada por squash local → zombie por cherry → debe borrarse
git -C "$LRREPO" checkout -q -b feat/hecha >/dev/null 2>&1
printf 'x\n' > "$LRREPO/f.txt"; git -C "$LRREPO" add f.txt >/dev/null 2>&1; git -C "$LRREPO" commit -qm hecha >/dev/null 2>&1
git -C "$LRREPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$LRREPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$LRREPO" commit -qm "squash feat/hecha" >/dev/null 2>&1
# (2) rama viva con commits únicos → conservar
git -C "$LRREPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
printf 'y\n' > "$LRREPO/g.txt"; git -C "$LRREPO" add g.txt >/dev/null 2>&1; git -C "$LRREPO" commit -qm viva >/dev/null 2>&1
# (3) rama keep/ integrada (contenido en base) PERO protegida → conservar pese a ser zombie
git -C "$LRREPO" checkout -q -b keep/respaldo miDevelop >/dev/null 2>&1
git -C "$LRREPO" checkout -q miDevelop >/dev/null 2>&1
# (4) rama integrada (ancestro de base) PERO checked-out en un worktree → protegida (git rehúsa branch -D)
git -C "$LRREPO" branch feat/en-wt miDevelop >/dev/null 2>&1
git -C "$LRREPO" worktree add -q "$LRROOT/wt-en" feat/en-wt >/dev/null 2>&1
lrout="$(cd "$LRREPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lrout" | grep -q 'borraría: feat/hecha'      && ok "b3c: rama squash-integrada → se barrería"                  || bad "b3c: no marcó feat/hecha para borrar; got: $lrout"
printf '%s' "$lrout" | grep -q 'CONSERVADA.*feat/viva'     && ok "b3c: rama con trabajo sin integrar → conservada"            || bad "b3c: no conservó feat/viva; got: $lrout"
# A-1: keep/respaldo y feat/en-wt NUNCA deben tratarse como candidatas a borrar/conservar — pero SÍ deben
# nombrarse en el resumen de omitidas (transparencia, "no silent caps").
printf '%s' "$lrout" | grep -qE '(borrar[ií]a|borrada|CONSERVADA[^$]*):? keep/respaldo' && bad "b3c: keep/respaldo tratada como candidata a borrar/conservar (protegida)" || ok "b3c: keep/* protegida (no se trata como candidata)"
printf '%s' "$lrout" | grep -q 'protegida(s) por convención:.*keep/respaldo' && ok "b3c: keep/* aparece NOMBRADA en el resumen de omitidas (A-1, no silent caps)" || bad "b3c: keep/respaldo no aparece en el resumen de omitidas; got: $lrout"
printf '%s' "$lrout" | grep -qE '(borrar[ií]a|borrada|CONSERVADA[^$]*):? feat/en-wt' && bad "b3c: feat/en-wt está checked-out en un worktree → NO debe tratarse como candidata (branch -D la rehúsa); got: $lrout" || ok "b3c: rama checked-out en un worktree → protegida (no se trata como candidata)"
printf '%s' "$lrout" | grep -q 'retenida(s) por worktree:.*feat/en-wt' && ok "b3c: feat/en-wt aparece NOMBRADA en el resumen de omitidas (A-1)" || bad "b3c: feat/en-wt no aparece en el resumen de omitidas; got: $lrout"
git -C "$LRREPO" merge-base --is-ancestor feat/en-wt miDevelop 2>/dev/null && ok "b3c(teeth): feat/en-wt ES ancestro de base (zombie real) → solo la protección de worktree la salva" || bad "b3c(teeth): feat/en-wt no era ancestro (test mal armado)"
# teeth: sin la protección, keep/respaldo sería zombie (ancestro de base) — confirma que la protección es la que lo salva
git -C "$LRREPO" merge-base --is-ancestor keep/respaldo miDevelop 2>/dev/null && ok "b3c(teeth): keep/respaldo ES ancestro de base (zombie real) → solo la protección lo conserva" || bad "b3c(teeth): keep/respaldo no era ancestro (test mal armado)"
# parado en otra rama, a la base solo la protege ser la base (no está abierta en ningún worktree)
git -C "$LRREPO" checkout -q feat/viva >/dev/null 2>&1
( cd "$LRREPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
git -C "$LRREPO" rev-parse -q --verify refs/heads/miDevelop >/dev/null && ! git -C "$LRREPO" rev-parse -q --verify refs/heads/feat/hecha >/dev/null \
  && ok "b3c: parado en otra rama, el barrido borra la integrada y nunca la base" || bad "b3c: parado en otra rama, el barrido borró la base o dejó la integrada"
rm -rf "$LRROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c2) limpiar-ramas: 1a — al barrer un zombie LOCAL, borra su rama REMOTA huérfana (y NUNCA la de trabajo vivo) =="
# GAP 1a: un MR squash-mergeado SIN --delete-branch deja la remota colgando; las señales (a)/(c)/(d) de
# bz_es_zombie declaran zombie CON la remota aún presente → limpiar-ramas ahora la borra también. FAIL-OPEN.
LR2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr2.XXXXXX")"; LR2BARE="$LR2ROOT/remote.git"; LR2REPO="$LR2ROOT/repo"
git init -q --bare "$LR2BARE" >/dev/null 2>&1
git init -q "$LR2REPO" >/dev/null 2>&1
git -C "$LR2REPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$LR2REPO" config user.email t@t >/dev/null 2>&1; git -C "$LR2REPO" config user.name tester >/dev/null 2>&1
git -C "$LR2REPO" remote add origin "$LR2BARE" >/dev/null 2>&1
printf 'base\n' > "$LR2REPO/base.txt"; git -C "$LR2REPO" add base.txt >/dev/null 2>&1; git -C "$LR2REPO" commit -qm base >/dev/null 2>&1
git -C "$LR2REPO" push -q -u origin miDevelop >/dev/null 2>&1
# feat/hecha: pusheada (remota EXISTE, upstream set) + squash-integrada a miDevelop → zombie por (c), remota SIGUE colgando
git -C "$LR2REPO" checkout -q -b feat/hecha miDevelop >/dev/null 2>&1
printf 'x\n' > "$LR2REPO/f.txt"; git -C "$LR2REPO" add f.txt >/dev/null 2>&1; git -C "$LR2REPO" commit -qm hecha >/dev/null 2>&1
git -C "$LR2REPO" push -q -u origin feat/hecha >/dev/null 2>&1
git -C "$LR2REPO" checkout -q miDevelop >/dev/null 2>&1
git -C "$LR2REPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$LR2REPO" commit -qm "squash feat/hecha" >/dev/null 2>&1
# feat/viva: pusheada + commits propios NO integrados → CONSERVAR (su remota NO se debe tocar)
git -C "$LR2REPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
printf 'y\n' > "$LR2REPO/g.txt"; git -C "$LR2REPO" add g.txt >/dev/null 2>&1; git -C "$LR2REPO" commit -qm viva >/dev/null 2>&1
git -C "$LR2REPO" push -q -u origin feat/viva >/dev/null 2>&1
git -C "$LR2REPO" checkout -q miDevelop >/dev/null 2>&1
# teeth: ambas remotas existen ANTES del barrido
git -C "$LR2REPO" ls-remote --exit-code --heads origin feat/hecha >/dev/null 2>&1 && ok "b3c2(teeth): la remota de feat/hecha existe antes del barrido" || bad "b3c2(teeth): la remota de feat/hecha no existía (test mal armado)"
lr2out="$(cd "$LR2REPO" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
! git -C "$LR2REPO" ls-remote --exit-code --heads origin feat/hecha >/dev/null 2>&1 && ok "b3c2: 1a — la remota de feat/hecha YA no existe (se borró de verdad)" || bad "b3c2: la remota de feat/hecha seguía existiendo tras el barrido"
git -C "$LR2REPO" ls-remote --exit-code --heads origin feat/viva >/dev/null 2>&1 && ok "b3c2: 1a — la remota de feat/viva (trabajo vivo) NO se tocó" || bad "b3c2: BORRÓ la remota de una rama con trabajo vivo (PÉRDIDA DE DATOS)"
# la local viva también se conserva
git -C "$LR2REPO" rev-parse --verify -q refs/heads/feat/viva >/dev/null 2>&1 && ok "b3c2: la local feat/viva se conserva" || bad "b3c2: borró la local viva"
rm -rf "$LR2ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c4) FIX-2 / C-2: limpiar-ramas EXAMINA las ramas REMOTAS sin contraparte local (antes: invisibles) =="
# C-2: si el bucle recorriera SOLO `refs/heads`, una rama viva en `origin` sin rama local no se examinaría,
# no se barrería y ni saldría en el resumen como omitida (`barrer_remota()` solo alcanza una remota si su
# LOCAL fue declarada zombie primero — sin local, no hay entrada al código). Por eso limpiar-ramas EXAMINA
# también las remotas sin contraparte local.
C2RAMA_BASE=develop
C2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2r.XXXXXX")"; C2BARE="$C2ROOT/remote.git"; C2REPO="$C2ROOT/repo"
git init -q --bare "$C2BARE" >/dev/null 2>&1
git init -q "$C2REPO" >/dev/null 2>&1
git -C "$C2REPO" symbolic-ref HEAD "refs/heads/$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" config user.email t@t >/dev/null 2>&1; git -C "$C2REPO" config user.name tester >/dev/null 2>&1
git -C "$C2REPO" remote add origin "$C2BARE" >/dev/null 2>&1
printf 'base\n' > "$C2REPO/base.txt"; git -C "$C2REPO" add base.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm base >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin "$C2RAMA_BASE" >/dev/null 2>&1
# feat/D — RESIDUO: squash-integrada a la base, su LOCAL ya se borró, su REMOTA sigue viva. Es el caso
# exacto de las 8 remotas de población A: el trabajo está integrado, solo sobra el puntero.
git -C "$C2REPO" checkout -q -b feat/D "$C2RAMA_BASE" >/dev/null 2>&1
printf 'd\n' > "$C2REPO/d.txt"; git -C "$C2REPO" add d.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm "trabajo D" >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin feat/D >/dev/null 2>&1
git -C "$C2REPO" checkout -q "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" merge --squash feat/D >/dev/null 2>&1; git -C "$C2REPO" commit -qm "squash de feat/D" >/dev/null 2>&1
git -C "$C2REPO" push -q origin "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" branch -D feat/D >/dev/null 2>&1                      # la local se va, la remota queda
# feat/C — POBLACIÓN B: trabajo jamás integrado, sin local, remota viva. NO se toca: es trabajo represado,
# no residuo. Que el mecanismo no lo confunda con basura es la mitad del trabajo de este fix.
git -C "$C2REPO" checkout -q -b feat/C "$C2RAMA_BASE" >/dev/null 2>&1
printf 'TRABAJO REPRESADO\n' > "$C2REPO/c.txt"; git -C "$C2REPO" add c.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm "trabajo C sin integrar" >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin feat/C >/dev/null 2>&1
git -C "$C2REPO" checkout -q "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" branch -D feat/C >/dev/null 2>&1
git -C "$C2REPO" fetch -q --prune origin >/dev/null 2>&1
# teeth: las dos remotas existen y NINGUNA tiene contraparte local (si no, el test no prueba nada)
{ git -C "$C2REPO" ls-remote --exit-code --heads origin feat/D >/dev/null 2>&1 \
  && git -C "$C2REPO" ls-remote --exit-code --heads origin feat/C >/dev/null 2>&1; } \
  && ok "b3c4(teeth): feat/D y feat/C existen en origin antes del barrido" || bad "b3c4(teeth): faltaba alguna remota (test mal armado)"
{ ! git -C "$C2REPO" rev-parse --verify -q refs/heads/feat/D >/dev/null 2>&1 \
  && ! git -C "$C2REPO" rev-parse --verify -q refs/heads/feat/C >/dev/null 2>&1; } \
  && ok "b3c4(teeth): ninguna de las dos tiene contraparte LOCAL (son las invisibles de C-2)" || bad "b3c4(teeth): había local, el caso de C-2 no se ejercita"
# ── dry-run: las remota-only aparecen NOMBRADAS, cada una con su veredicto
c2dry="$(cd "$C2REPO" && CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$c2dry" | grep -q 'borraría: origin/feat/D' \
  && ok "FIX-2: feat/D se clasifica como INTEGRADA (residuo) por señal squash-safe" \
  || bad "FIX-2: no clasificó feat/D como integrada; got: $c2dry"
printf '%s' "$c2dry" | grep -q 'borraría: origin/feat/C' \
  && bad "FIX-2: propone borrar feat/C, que tiene trabajo jamás integrado (población B)" \
  || ok "FIX-2: NO propone borrar feat/C (trabajo represado, no residuo)"
printf '%s' "$c2dry" | grep -q 'CONSERVADA (remota sin local, trabajo sin integrar): origin/feat/C' \
  && ok "FIX-2: feat/C se CONSERVA y se NOMBRA (deja de ser un silent cap)" \
  || bad "FIX-2: feat/C no se reportó; got: $c2dry"
printf '%s' "$c2dry" | grep -q 'Remotas sin local: 2 examinada(s)' \
  && ok "FIX-2: el resumen deja de mentir — cuenta las 2 remotas sin local como universo aparte" \
  || bad "FIX-2: el resumen no cuenta las remotas sin local; got: $c2dry"
# el dry-run no toca nada
git -C "$C2REPO" ls-remote --exit-code --heads origin feat/D >/dev/null 2>&1 \
  && ok "FIX-2: --dry-run NO borró la remota (solo reportó)" || bad "FIX-2: ¡el dry-run borró origin/feat/D!"
# ── corrida REAL: se borra el residuo, sobrevive el trabajo represado
c2real="$(cd "$C2REPO" && CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
! git -C "$C2REPO" ls-remote --exit-code --heads origin feat/D >/dev/null 2>&1 \
  && ok "FIX-2: tras el barrido REAL, origin/feat/D ya no existe (residuo barrido)" \
  || bad "FIX-2: origin/feat/D sobrevivió al barrido real; got: $c2real"
git -C "$C2REPO" ls-remote --exit-code --heads origin feat/C >/dev/null 2>&1 \
  && ok "FIX-2: origin/feat/C (trabajo represado) sigue INTACTA — la población B no se toca" \
  || bad "FIX-2: BORRÓ trabajo jamás integrado (PÉRDIDA DE DATOS)"
# ── la señal (b) NO debe aplicarse a una remota: su premisa es "la remota ya no existe"
( . "$HOOKS/ramas-zombie.sh"
  bz_remota_integrada "$C2REPO" feat/C "origin/feat/C" "origin/$C2RAMA_BASE" \
    && bad "FIX-2: bz_remota_integrada declaró integrada una rama con trabajo propio (¿coló la señal (b)?)" \
    || ok "FIX-2: bz_remota_integrada solo admite señales POSITIVAS squash-safe (razón=$BZ_RRAZON)"
)
# ── las otras formas de haberse integrado, y lo que nunca se borra. Todas sin local; el barrido corre sin fetch.
c2g() { git -C "$C2REPO" "$@" >/dev/null 2>&1; }
c2rama() { local b="$1" f; shift; c2g checkout -q -b "$b" "$C2RAMA_BASE"; for f in "$@"; do printf '%s\n' "$f" > "$C2REPO/$f.txt"; c2g add "$f.txt"; c2g commit -qm "$f"; done; c2g push -q -u origin "$b"; c2g checkout -q "$C2RAMA_BASE"; }
c2rama feat/ancestro anc; c2g merge --no-ff -m "merge" feat/ancestro
c2rama feat/conpie p1 p2; c2g merge --squash feat/conpie; c2g commit -qm "squash

Rama: feat/conpie"
c2rama feat/conpr q1 q2; c2g merge --squash feat/conpr; c2g commit -qm "squash sin pie"
printf 'feat/conpr\t%s\n' "$(git -C "$C2REPO" rev-parse feat/conpr)" > "$C2ROOT/prs"
c2rama feat/movida mov; c2g merge --squash feat/movida; c2g commit -qm "squash movida"
c2rama DevelopBeto; c2rama keep/respaldo
c2g push -q origin "$C2RAMA_BASE"; c2g branch -D feat/ancestro feat/conpie feat/conpr feat/movida DevelopBeto keep/respaldo
C2NUEVO="$(git -C "$C2BARE" -c user.name=colega -c user.email=c@t commit-tree -p feat/movida -m "trabajo nuevo del colega" 'feat/movida^{tree}')"
git -C "$C2BARE" update-ref refs/heads/feat/movida "$C2NUEVO"   # un colega siguió la rama; este clon no lo sabe
[ "$(git -C "$C2BARE" for-each-ref --format=x refs/heads/feat/ancestro refs/heads/feat/conpie refs/heads/feat/conpr refs/heads/feat/movida refs/heads/DevelopBeto refs/heads/keep/respaldo | wc -l | tr -d ' ')" = 6 ] \
  && ok "FIX-2(teeth): las seis remotas existen antes del barrido" || bad "FIX-2(teeth): escenario mal armado"
c2mas="$(cd "$C2REPO" && CLAUDE_BZ_PRCACHE="$C2ROOT/prs" CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
for _b in "feat/ancestro:por merge" "feat/conpie:por squash con su pie Rama:" "feat/conpr:por su PR mergeado"; do
  git -C "$C2BARE" rev-parse -q --verify "refs/heads/${_b%%:*}" >/dev/null && bad "FIX-2: no barrió ${_b%%:*}, integrada ${_b#*:}; got: $c2mas" || ok "FIX-2: remota sin local integrada ${_b#*:} → se barre"
done
[ "$(git -C "$C2BARE" rev-parse -q --verify refs/heads/feat/movida)" = "$C2NUEVO" ] && ok "FIX-2: la remota que avanzó desde el último fetch se conserva con el trabajo nuevo" || bad "FIX-2: BORRÓ una remota con trabajo que este clon no había visto; got: $c2mas"
for _b in DevelopBeto keep/respaldo; do
  git -C "$C2BARE" rev-parse -q --verify "refs/heads/$_b" >/dev/null && ok "FIX-2: $_b remota, sin local y sin commits propios → nunca se borra" || bad "FIX-2: BORRÓ $_b del servidor; got: $c2mas"
done
# ── ESCAPE: LIMPIAR_RAMAS_SIN_REMOTAS=1 salta la pasada entera (control de que la pasada es opcional)
git -C "$C2REPO" checkout -q -b feat/E "$C2RAMA_BASE" >/dev/null 2>&1
printf 'e\n' > "$C2REPO/e.txt"; git -C "$C2REPO" add e.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm "trabajo E" >/dev/null 2>&1
git -C "$C2REPO" push -q -u origin feat/E >/dev/null 2>&1
git -C "$C2REPO" checkout -q "$C2RAMA_BASE" >/dev/null 2>&1
git -C "$C2REPO" merge --squash feat/E >/dev/null 2>&1; git -C "$C2REPO" commit -qm "squash de feat/E" >/dev/null 2>&1
git -C "$C2REPO" branch -D feat/E >/dev/null 2>&1
c2skip="$(cd "$C2REPO" && CLAUDE_INTEGRACION_BASE="$C2RAMA_BASE" LIMPIAR_RAMAS_SIN_REMOTAS=1 bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$c2skip" | grep -q 'Remotas sin local: 0 examinada(s)' \
  && ok "FIX-2: LIMPIAR_RAMAS_SIN_REMOTAS=1 salta la pasada de remotas (escape disponible)" \
  || bad "FIX-2: el escape no funcionó; got: $c2skip"
rm -rf "$C2ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c3) limpiar-ramas: REPORTA (nunca borra) las ramas REPRESADAS — viejas y sin integrar (el patrón de nombre es ya solo un filtro OPCIONAL) =="
# Queja real (2026-09): "qué pasa con lo que deja detrás... no todo eran ramas con worktree". Un fan-out
# (isolation:worktree) deja la rama viva si el agente cambió algo; si nadie decide mergear/descartar, la
# rama queda CONSERVADA (bz_es_zombie nunca la toca: tiene commits propios) y se acumula EN SILENCIO. La
# clase nueva: reportar (jamás borrar) esas puntas viejas+sin-worktree a la bitácora, una sola vez.
LR3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr3.XXXXXX")"; LR3REPO="$LR3ROOT/repo"; mkdir -p "$LR3REPO/.claude/memory"
LR3HOME="$LR3ROOT/home"; mkdir -p "$LR3HOME/.claude"   # HOME aislado: el estado de dedupe vive en ~/.claude/state/<cksum>, no en el repo
printf '# bitacora\n' > "$LR3REPO/.claude/memory/bitacora.md"
git -C "$LR3REPO" init -q >/dev/null 2>&1
git -C "$LR3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$LR3REPO" config user.email t@t >/dev/null 2>&1; git -C "$LR3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$LR3REPO/base.txt"; git -C "$LR3REPO" add base.txt >/dev/null 2>&1; git -C "$LR3REPO" commit -qm base >/dev/null 2>&1
OLDTS=$(( $(date +%s) - 28*86400 ))
# (1) rama de fan-out VIEJA (28d), sin worktree, con trabajo único → candidata a reportar
git -C "$LR3REPO" checkout -q -b worktree-agent-oldstale develop >/dev/null 2>&1
printf 'x\n' > "$LR3REPO/f.txt"; git -C "$LR3REPO" add f.txt >/dev/null 2>&1
GIT_COMMITTER_DATE="@$OLDTS" git -C "$LR3REPO" commit -q -m "trabajo viejo del agente" --date "@$OLDTS" >/dev/null 2>&1
# (2) rama de fan-out RECIENTE (misma convención) → NO debe reportarse (fan-out aún en curso)
git -C "$LR3REPO" checkout -q -b worktree-agent-recent develop >/dev/null 2>&1
printf 'y\n' > "$LR3REPO/g.txt"; git -C "$LR3REPO" add g.txt >/dev/null 2>&1; git -C "$LR3REPO" commit -qm "trabajo reciente" >/dev/null 2>&1
# (3) rama vieja normal (NO matchea el patrón) → nunca se reporta ni se toca
git -C "$LR3REPO" checkout -q -b feat/normal-vieja develop >/dev/null 2>&1
printf 'z\n' > "$LR3REPO/h.txt"; git -C "$LR3REPO" add h.txt >/dev/null 2>&1
GIT_COMMITTER_DATE="@$OLDTS" git -C "$LR3REPO" commit -q -m "feature legítima vieja" --date "@$OLDTS" >/dev/null 2>&1
git -C "$LR3REPO" checkout -q develop >/dev/null 2>&1

lr3dry="$(cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lr3dry" | grep -q 'REPRESADA.*worktree-agent-oldstale' \
  && ok "b3c3: dry-run detecta la rama vieja sin integrar (worktree-agent-oldstale)" || bad "b3c3: no la detectó; got: $lr3dry"
printf '%s' "$lr3dry" | grep -q 'worktree-agent-recent.*REPRESADA\|REPRESADA.*worktree-agent-recent' \
  && bad "b3c3: reportó la rama RECIENTE (aún en curso) — no debía" || ok "b3c3: la rama reciente NO se reporta (todavía en curso, la edad sigue siendo el gate)"
[ "$(cat "$LR3REPO/.claude/memory/bitacora.md")" = "$(printf '# bitacora')" ] \
  && ok "b3c3: dry-run NO escribe nada a la bitácora" || bad "b3c3: dry-run mutó la bitácora"

( cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
git -C "$LR3REPO" rev-parse --verify -q refs/heads/worktree-agent-oldstale >/dev/null 2>&1 \
  && ok "b3c3: la rama represada NUNCA se borra (solo se reporta)" || bad "b3c3: ¡BORRÓ la rama represada! (pérdida de datos)"
grep -q 'worktree-agent-oldstale' "$LR3REPO/.claude/memory/bitacora.md" \
  && ok "b3c3: la represada quedó anotada en la bitácora del repo" || bad "b3c3: no la anotó en la bitácora"
grep -q 'worktree-agent-recent' "$LR3REPO/.claude/memory/bitacora.md" \
  && bad "b3c3: anotó la rama reciente (no debía)" || ok "b3c3: la reciente no quedó anotada"
# FIX-5 / A-4: el detector ya NO depende de un patrón de NOMBRE. Una rama vieja y sin integrar se
# reporta LLAMÉ COMO SE LLAME — el gate por `worktree-agent-*` lo dejaba inerte en cualquier repo cuyo
# fan-out nombre las ramas de otra forma (en cortex: audit/*, docs/*, fix/*; o sea, NINGUNA matcheaba).
grep -q 'feat/normal-vieja' "$LR3REPO/.claude/memory/bitacora.md" \
  && ok "FIX-5: una rama vieja sin integrar se reporta AUNQUE no matchee ningún patrón de fan-out" \
  || bad "FIX-5: feat/normal-vieja (28d, sin integrar) no se reportó — el detector sigue inerte fuera de worktree-agent-*"
# el patrón sigue disponible como FILTRO OPCIONAL (control de la otra dirección). El stamp de dedupe se
# respalda y se restaura: sin eso, vaciarlo aquí haría que la corrida siguiente re-reportara y el aserto de
# idempotencia de más abajo fallara por culpa del andamio, no del código.
LR3STATE="$( CLAUDE_CONFIG_DIR="$LR3HOME/.claude" cortex_state_dir "$(git -C "$LR3REPO" rev-parse --show-toplevel)" )/.ramas-huerfanas-estado"
[ -f "$LR3STATE" ] && { cp "$LR3STATE" "$LR3ROOT/estado.bak" 2>/dev/null; : > "$LR3STATE"; }
lr3filt="$(cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop LIMPIAR_RAMAS_PATRON_HUERFANA='worktree-agent-*' bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lr3filt" | grep -q 'REPRESADA.*feat/normal-vieja' \
  && bad "FIX-5: con el filtro de patrón puesto, feat/normal-vieja no debía reportarse" \
  || ok "FIX-5: LIMPIAR_RAMAS_PATRON_HUERFANA sigue acotando el reporte cuando se pide (filtro opcional)"
printf '%s' "$lr3filt" | grep -q 'REPRESADA.*worktree-agent-oldstale' \
  && ok "FIX-5: y con el filtro puesto SÍ sigue reportando lo que matchea (el filtro no rompe nada)" \
  || bad "FIX-5: con el filtro puesto dejó de reportar hasta lo que matchea; got: $lr3filt"
[ -f "$LR3ROOT/estado.bak" ] && cp "$LR3ROOT/estado.bak" "$LR3STATE" 2>/dev/null
n_lineas_antes="$(grep -c 'worktree-agent-oldstale' "$LR3REPO/.claude/memory/bitacora.md")"
( cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
n_lineas_despues="$(grep -c 'worktree-agent-oldstale' "$LR3REPO/.claude/memory/bitacora.md")"
[ "$n_lineas_antes" = "$n_lineas_despues" ] \
  && ok "b3c3: dedupe — una 2ª corrida NO repite el aviso de la misma punta" || bad "b3c3: repitió el aviso (spam de bitácora); antes=$n_lineas_antes después=$n_lineas_despues"
# patrón/edad configurables
lr3cfg="$(cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop LIMPIAR_RAMAS_DIAS_HUERFANA=999 bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lr3cfg" | grep -q 'REPRESADA' \
  && bad "b3c3: LIMPIAR_RAMAS_DIAS_HUERFANA=999 debía silenciar el aviso (nada es tan vieja)" \
  || ok "b3c3: LIMPIAR_RAMAS_DIAS_HUERFANA configurable (umbral alto → sin avisos)"
rm -rf "$LR3ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c5) FIX-5 / A-4: DETECTOR DE REPRESA — la rama que envejece sin integrarse se reporta CON el estado de su PR =="
# A-4: recorriendo el ciclo actor por actor, dos transiciones no las
# vigila NADIE — "rama pusheada → PR abierto" (la rama se queda en origin sin PR y nadie lo nota) y
# "PR cerrado SIN mergear" (bz_pr_mergeado solo mira --state merged, así que un PR CLOSED es
# indistinguible de "sin PR" y se conserva mudo para siempre). Aquí no falló la escoba: falló el CIERRE, y
# barrer mejor no abre un PR. El estado del PR se inyecta con CLAUDE_BZ_STCACHE (sin red).
A4ROOT2="$(mktemp -d "${TMPDIR:-/tmp}/brain-a4r.XXXXXX")"; A4REPO2="$A4ROOT2/repo"; mkdir -p "$A4REPO2/.claude/memory"
A4HOME2="$A4ROOT2/home"; mkdir -p "$A4HOME2/.claude"   # HOME aislado: el estado de dedupe vive en ~/.claude/state/<cksum>
printf '# bitacora\n' > "$A4REPO2/.claude/memory/bitacora.md"
git -C "$A4REPO2" init -q >/dev/null 2>&1
git -C "$A4REPO2" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A4REPO2" config user.email t@t >/dev/null 2>&1; git -C "$A4REPO2" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A4REPO2/base.txt"; git -C "$A4REPO2" add base.txt >/dev/null 2>&1; git -C "$A4REPO2" commit -qm base >/dev/null 2>&1
OLDTS2=$(( $(date +%s) - 20*86400 ))
# tres ramas de 20 días: una INTEGRADA (se barre), una SIN PR y otra con PR CERRADO sin merge (se reportan)
for _b in integrada sinpr cerrada; do
  git -C "$A4REPO2" checkout -q -b "feat/$_b" develop >/dev/null 2>&1
  printf '%s\n' "$_b" > "$A4REPO2/$_b.txt"; git -C "$A4REPO2" add "$_b.txt" >/dev/null 2>&1
  GIT_COMMITTER_DATE="@$OLDTS2" git -C "$A4REPO2" commit -q -m "trabajo $_b" --date "@$OLDTS2" >/dev/null 2>&1
done
git -C "$A4REPO2" checkout -q develop >/dev/null 2>&1
git -C "$A4REPO2" merge --squash feat/integrada >/dev/null 2>&1
git -C "$A4REPO2" commit -qm "squash de feat/integrada

Rama: feat/integrada" >/dev/null 2>&1                         # señal (e): integrada de verdad
# mapa de estados inyectado (rama<TAB>ESTADO<TAB>id), como lo devolvería el foro
A4ST="$A4ROOT2/estados.tsv"
printf 'feat/cerrada\tCLOSED\t77\n' > "$A4ST"                 # feat/sinpr NO aparece → "SIN PR"
a4out="$(cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop CLAUDE_BZ_STCACHE="$A4ST" bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
# la integrada se barre; las otras dos NO se borran y AMBAS generan línea de bitácora con su motivo
! git -C "$A4REPO2" rev-parse --verify -q refs/heads/feat/integrada >/dev/null 2>&1 \
  && ok "FIX-5: la rama vieja pero INTEGRADA se barre (el detector no estorba al barrido)" \
  || bad "FIX-5: no barrió feat/integrada; got: $a4out"
{ git -C "$A4REPO2" rev-parse --verify -q refs/heads/feat/sinpr >/dev/null 2>&1 \
  && git -C "$A4REPO2" rev-parse --verify -q refs/heads/feat/cerrada >/dev/null 2>&1; } \
  && ok "FIX-5: las represadas NO se borran (el detector solo reporta, jamás borra)" \
  || bad "FIX-5: BORRÓ una rama represada — pérdida de datos"
grep -q 'rama represada.*feat/sinpr.*SIN PR' "$A4REPO2/.claude/memory/bitacora.md" \
  && ok "FIX-5: la rama pusheada SIN PR se reporta y el reporte dice 'SIN PR'" \
  || bad "FIX-5: no reportó feat/sinpr con su motivo; bitácora: $(cat "$A4REPO2/.claude/memory/bitacora.md")"
grep -q 'rama represada.*feat/cerrada.*CERRADO sin merge' "$A4REPO2/.claude/memory/bitacora.md" \
  && ok "FIX-5: el PR CERRADO SIN MERGEAR se distingue de 'sin PR' (antes: indistinguibles, ambos mudos)" \
  || bad "FIX-5: no distinguió el PR cerrado; bitácora: $(cat "$A4REPO2/.claude/memory/bitacora.md")"
grep -q 'feat/integrada' "$A4REPO2/.claude/memory/bitacora.md" \
  && bad "FIX-5: reportó como represada una rama que SÍ estaba integrada (ruido)" \
  || ok "FIX-5: la integrada no ensucia el reporte de represas"
# idempotencia: una 2ª corrida no duplica
n_a4=$(grep -c 'rama represada' "$A4REPO2/.claude/memory/bitacora.md")
( cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop CLAUDE_BZ_STCACHE="$A4ST" bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
n_a4b=$(grep -c 'rama represada' "$A4REPO2/.claude/memory/bitacora.md")
[ "$n_a4" = "$n_a4b" ] && ok "FIX-5: dedupe por punta — la 2ª corrida no repite el aviso ($n_a4 líneas)" \
  || bad "FIX-5: duplicó el reporte ($n_a4 → $n_a4b)"
git -C "$A4REPO2" checkout -q feat/sinpr >/dev/null 2>&1
GIT_COMMITTER_DATE="@$((OLDTS2+86400))" git -C "$A4REPO2" commit -q --allow-empty -m "un avance más" --date "@$((OLDTS2+86400))" >/dev/null 2>&1
git -C "$A4REPO2" checkout -q develop >/dev/null 2>&1
( cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop CLAUDE_BZ_STCACHE="$A4ST" bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
n_a4c=$(grep -c 'rama represada' "$A4REPO2/.claude/memory/bitacora.md")
[ "$n_a4c" = $((n_a4b+1)) ] && ok "FIX-5: la rama que avanzó y volvió a envejecer se reporta de nuevo, solo ella" || bad "FIX-5: tras avanzar una rama hubo $((n_a4c-n_a4b)) avisos nuevos y debía ser 1"
# sin foro que consultar, el reporte lo DICE en vez de inventar un estado
A4STATE="$( CLAUDE_CONFIG_DIR="$A4HOME2/.claude" cortex_state_dir "$(git -C "$A4REPO2" rev-parse --show-toplevel)" )/.ramas-huerfanas-estado"
[ -f "$A4STATE" ] && : > "$A4STATE"
: > "$A4REPO2/.claude/memory/bitacora.md"
a4nd="$(cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop PATH="$SBIN" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$a4nd" | grep -q 'estado del PR desconocido' \
  && ok "FIX-5: sin gh/glab, el reporte DICE que no pudo consultar el foro (no inventa 'SIN PR')" \
  || bad "FIX-5: afirmó un estado de PR que no pudo consultar; got: $a4nd"
rm -rf "$A4ROOT2"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3-fetch) fila 5: el fetch del barrido es ACOTADO y REPORTA el fallo (no se calla con refs viejas) =="
# origin inalcanzable + timeout corto → el fetch falla rápido y el resumen lo DICE («no pude actualizar
# origin … N ramas juzgadas con refs viejas»), en vez de proceder mudo. Falla vs el hook viejo (fetch con
# 2>/dev/null y sin reporte). --no-fetch no debe disparar el aviso (no se intentó).
F5ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-f5.XXXXXX")"; F5REPO="$F5ROOT/repo"; mkdir -p "$F5REPO/.claude/memory"
printf '# bitacora\n' > "$F5REPO/.claude/memory/bitacora.md"
git -C "$F5REPO" init -q >/dev/null 2>&1; git -C "$F5REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$F5REPO" config user.email t@t >/dev/null 2>&1; git -C "$F5REPO" config user.name t >/dev/null 2>&1
printf 'base\n' > "$F5REPO/b.txt"; git -C "$F5REPO" add b.txt >/dev/null 2>&1; git -C "$F5REPO" commit -qm base >/dev/null 2>&1
git -C "$F5REPO" remote add origin "ssh://git@10.255.255.1:22/nope.git" >/dev/null 2>&1   # IP no-ruteable → connect timeout
f5out="$(cd "$F5REPO" && HOME="$F5ROOT/home" CLAUDE_INTEGRACION_BASE=develop LIMPIAR_RAMAS_FETCH_TIMEOUT=6 bash "$HOOKS/limpiar.sh" ramas 2>&1)"
printf '%s' "$f5out" | grep -q 'no pude actualizar origin' \
  && ok "b3-fetch: origin inalcanzable → el resumen REPORTA que no pudo actualizar (no se calla)" \
  || bad "b3-fetch: no reportó el fallo del fetch; got: $(printf '%s' "$f5out" | tail -1)"
f5nf="$(cd "$F5REPO" && HOME="$F5ROOT/home" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
printf '%s' "$f5nf" | grep -q 'no pude actualizar origin' \
  && bad "b3-fetch: --no-fetch disparó el aviso de fallo (no se intentó el fetch)" \
  || ok "b3-fetch: --no-fetch no dispara el aviso de fallo (no se intentó)"
# con una RAMA candidata + origin muerto, el ls-remote por rama NO cuelga (acotado por ConnectTimeout + tope):
# la corrida entera completa en tiempo acotado. Sin el tope colgaba ~75s/rama (connect TCP por defecto).
git -C "$F5REPO" checkout -q -b feat/candidata develop >/dev/null 2>&1
printf 'c\n' > "$F5REPO/c.txt"; git -C "$F5REPO" add c.txt >/dev/null 2>&1; git -C "$F5REPO" commit -qm c >/dev/null 2>&1
git -C "$F5REPO" checkout -q develop >/dev/null 2>&1; git -C "$F5REPO" merge -q --no-ff -m m feat/candidata >/dev/null 2>&1   # integrada: al barrerla se consulta su remota
_f5t0=$(date +%s)
f5cand="$(cd "$F5REPO" && HOME="$F5ROOT/home" CLAUDE_INTEGRACION_BASE=develop LIMPIAR_RAMAS_FETCH_TIMEOUT=6 LIMPIAR_RAMAS_LS_REMOTE_TIMEOUT=6 bash "$HOOKS/limpiar.sh" ramas 2>&1)"
_f5dt=$(( $(date +%s) - _f5t0 ))
printf '%s' "$f5cand" | grep -q 'feat/candidata: no se pudo consultar' && [ "$_f5dt" -lt 40 ] \
  && ok "b3-fetch: con rama candidata + origin muerto el barrido NO cuelga (${_f5dt}s < 40; ls-remote acotado)" \
  || bad "b3-fetch: el barrido colgó (${_f5dt}s) — ls-remote sin tope por rama"
rm -rf "$F5ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3d) bz_resolver_base: AUTO-detecta la mini-develop (Develop<Usuario>) sin CLAUDE_INTEGRACION_BASE =="
# En un repo con flujo mini-develop (rama personal DevelopUnjordi sacada de develop), un resolver que cayera
# a `develop` por existir local vería las ramitas integradas a la MINI como "no integradas" y nunca las
# barrería. La base correcta del dev es su Develop<Usuario>.
RBROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rb.XXXXXX")"; RBREPO="$RBROOT/repo"; mkdir -p "$RBREPO"
git -C "$RBREPO" init -q >/dev/null 2>&1
git -C "$RBREPO" config user.email t@t >/dev/null 2>&1; git -C "$RBREPO" config user.name tester >/dev/null 2>&1
git -C "$RBREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
printf 'base\n' > "$RBREPO/a.txt"; git -C "$RBREPO" add a.txt >/dev/null 2>&1; git -C "$RBREPO" commit -qm base >/dev/null 2>&1
git -C "$RBREPO" branch DevelopUnjordi >/dev/null 2>&1   # mini-develop sacada de develop
( . "$HOOKS/ramas-zombie.sh"
  # (1) HEAD en una ramita, con develop Y DevelopUnjordi locales → base = la MINI (no develop)
  git -C "$RBREPO" checkout -q -b feat/x DevelopUnjordi >/dev/null 2>&1
  [ "$(bz_resolver_base "$RBREPO")" = "DevelopUnjordi" ] && ok "b3d: mini-develop preferida sobre develop (HEAD en ramita)" || bad "b3d: NO detectó DevelopUnjordi; got: $(bz_resolver_base "$RBREPO")"
  # (2) HEAD parado en la propia mini → esa misma
  git -C "$RBREPO" checkout -q DevelopUnjordi >/dev/null 2>&1
  git -C "$RBREPO" branch DevelopAna >/dev/null 2>&1
  [ "$(bz_resolver_base "$RBREPO")" = "DevelopUnjordi" ] && ok "b3d: con la mini de otra persona también local → base = la mini donde está HEAD" || bad "b3d: con dos minis no tomó la de HEAD; got: $(bz_resolver_base "$RBREPO")"
  # (3) override explícito SIEMPRE gana
  [ "$(CLAUDE_INTEGRACION_BASE=otra bz_resolver_base "$RBREPO")" = "otra" ] && ok "b3d: CLAUDE_INTEGRACION_BASE gana sobre la auto-detección" || bad "b3d: el override no ganó"
)
# (4) SIN mini-develop (flujo develop puro) → cae a develop, sin regresión
RB2="$RBROOT/repo2"; mkdir -p "$RB2"; git -C "$RB2" init -q >/dev/null 2>&1
git -C "$RB2" config user.email t@t >/dev/null 2>&1; git -C "$RB2" config user.name tester >/dev/null 2>&1
git -C "$RB2" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
printf 'b\n' > "$RB2/a.txt"; git -C "$RB2" add a.txt >/dev/null 2>&1; git -C "$RB2" commit -qm base >/dev/null 2>&1
( . "$HOOKS/ramas-zombie.sh"
  [ "$(bz_resolver_base "$RB2")" = "develop" ] && ok "b3d: sin Develop<Usuario> local → base = develop (sin regresión)" || bad "b3d: regresión, no cayó a develop; got: $(bz_resolver_base "$RB2")"
)
rm -rf "$RBROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3e) bz_es_zombie: regla (b) 'remota borrada' NO borra a ciegas una rama con commits propios (FMEA A5) =="
# A5/MEDIO-3 (PÉRDIDA DE DATOS): la regla (b) marcaba zombie por "remota ausente" sin re-chequear si la
# rama traía commits VIVOS no integrados → limpiar-ramas/-worktrees hacían `branch -D` irreversible sobre
# trabajo real (remota borrada por rename/limpieza, o commits post-merge sin pushear). Fix: (b) solo
# declara zombie si la rama NO tiene commits propios no equivalentes a la base (git cherry sin '+').
BZROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-bz.XXXXXX")"; BZBARE="$BZROOT/remote.git"; BZREPO="$BZROOT/repo"
git init -q --bare "$BZBARE" >/dev/null 2>&1
git init -q "$BZREPO" >/dev/null 2>&1
git -C "$BZREPO" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$BZREPO" config user.email t@t >/dev/null 2>&1; git -C "$BZREPO" config user.name tester >/dev/null 2>&1
git -C "$BZREPO" remote add origin "$BZBARE" >/dev/null 2>&1
printf 'base\n' > "$BZREPO/base.txt"; git -C "$BZREPO" add base.txt >/dev/null 2>&1; git -C "$BZREPO" commit -qm base >/dev/null 2>&1
git -C "$BZREPO" push -q -u origin miDevelop >/dev/null 2>&1
( . "$HOOKS/ramas-zombie.sh"
  # CASO 1 — remota gone CON commits propios NO equivalentes → CONSERVAR (teeth del fix A5)
  git -C "$BZREPO" checkout -q -b feat/viva miDevelop >/dev/null 2>&1
  printf 'trabajo-vivo\n' > "$BZREPO/viva.txt"; git -C "$BZREPO" add viva.txt >/dev/null 2>&1; git -C "$BZREPO" commit -qm "commit propio no integrado" >/dev/null 2>&1
  git -C "$BZREPO" push -q -u origin feat/viva >/dev/null 2>&1
  git -C "$BZBARE" update-ref -d refs/heads/feat/viva   # borrada en el servidor; este clon aún la cree viva
  git -C "$BZREPO" checkout -q miDevelop >/dev/null 2>&1
  # teeth: la rama SÍ tiene commit propio ('+') y su remota YA no existe → antes (b) la borraba
  git -C "$BZREPO" cherry miDevelop feat/viva 2>/dev/null | grep -q '^+' && ok "b3e(teeth): feat/viva tiene commit propio no equivalente ('+')" || bad "b3e(teeth): test mal armado, feat/viva sin '+'"
  ! git -C "$BZREPO" ls-remote --exit-code --heads origin feat/viva >/dev/null 2>&1 && git -C "$BZREPO" rev-parse -q --verify 'feat/viva@{upstream}' >/dev/null && ok "b3e(teeth): la remota de feat/viva ya no existe y su upstream aún resuelve (lo que dispara la regla b)" || bad "b3e(teeth): el escenario no llega a la regla (b)"
  bz_es_zombie "$BZREPO" feat/viva miDevelop && bad "b3e: A5 REGRESIÓN — remota gone CON commits únicos se declaró zombie (PÉRDIDA DE DATOS)" || ok "b3e: remota gone CON commits únicos no equivalentes → NO zombie (conserva)"
  # CASO 2 — remota gone SIN commits propios (squash-mergeada, patch-equivalente) → zombie (se barre)
  git -C "$BZREPO" checkout -q -b feat/hecha miDevelop >/dev/null 2>&1
  printf 'x\n' > "$BZREPO/f.txt"; git -C "$BZREPO" add f.txt >/dev/null 2>&1; git -C "$BZREPO" commit -qm hecha >/dev/null 2>&1
  git -C "$BZREPO" push -q -u origin feat/hecha >/dev/null 2>&1
  git -C "$BZREPO" checkout -q miDevelop >/dev/null 2>&1
  git -C "$BZREPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$BZREPO" commit -qm "squash feat/hecha" >/dev/null 2>&1   # integra su parche
  git -C "$BZBARE" update-ref -d refs/heads/feat/hecha   # borrada en el servidor al mergear
  bz_es_zombie "$BZREPO" feat/hecha miDevelop && ok "b3e: remota gone SIN commits únicos (patch-equivalente) → zombie (se barre)" || bad "b3e: no barrió una rama genuinamente integrada con remota gone"
)
rm -rf "$BZROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3g) bz_es_zombie: señal (d) 'PR/MR mergeado' PODA el MR-squash multi-commit que (b)/(c) conservaban =="
# EL HUECO (queja real de unjordi): un MR-squash de VARIOS commits a uno NO empareja patch-id (git cherry
# marca '+') → (b)/(c) CONSERVABAN la clase MÁS común del flujo → nunca se podaba. (d) pregunta al host si
# el PR/MR se mergeó (mockeado aquí con CLAUDE_BZ_PRCACHE, sin red) y NO borra trabajo post-merge.
DZROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-dz.XXXXXX")"; DZBARE="$DZROOT/remote.git"; DZREPO="$DZROOT/repo"
git init -q --bare "$DZBARE" >/dev/null 2>&1
git init -q "$DZREPO" >/dev/null 2>&1
git -C "$DZREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$DZREPO" config user.email t@t >/dev/null 2>&1; git -C "$DZREPO" config user.name tester >/dev/null 2>&1
git -C "$DZREPO" remote add origin "$DZBARE" >/dev/null 2>&1
printf 'base\n' > "$DZREPO/base.txt"; git -C "$DZREPO" add base.txt >/dev/null 2>&1; git -C "$DZREPO" commit -qm base >/dev/null 2>&1
# feat/multi: 3 commits → el squash a uno NO empareja patch-id (git cherry marca '+')
git -C "$DZREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$DZREPO/f$n.txt"; git -C "$DZREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$DZREPO" commit -qm "c$n" >/dev/null 2>&1; done
DZ_OID="$(git -C "$DZREPO" rev-parse feat/multi)"
git -C "$DZREPO" checkout -q develop >/dev/null 2>&1
git -C "$DZREPO" merge --squash feat/multi >/dev/null 2>&1; git -C "$DZREPO" commit -qm "squash feat/multi (#PR)" >/dev/null 2>&1  # MR-squash 3→1
DZCACHE="$DZROOT/prcache"; printf 'feat/multi\t%s\n' "$DZ_OID" > "$DZCACHE"   # mock del host: feat/multi → head mergeado
git -C "$DZREPO" branch feat/viva-sinpr feat/multi >/dev/null 2>&1            # rama viva SIN PR en el cache
# Se sourcea en ESTE scope (no en subshell) para que ok/bad cuenten y un FAIL falle la suite; la
# memoización del cache se resetea a mano entre asserts que cambian CLAUDE_BZ_PRCACHE.
. "$HOOKS/ramas-zombie.sh"
_bz_reset() { _BZ_PRCACHE_ROOT=""; _BZ_PRCACHE_FILE=""; }
# teeth: el squash multi-commit deja git cherry con '+' (por eso (b)/(c) conservaban)
git -C "$DZREPO" cherry develop feat/multi 2>/dev/null | grep -q '^+' \
  && ok "b3g(teeth): MR-squash multi-commit → git cherry con '+' (la clase que (b)/(c) conservaban)" \
  || bad "b3g(teeth): el squash emparejó patch-id — test mal armado"
# teeth: SIN señal (d) (fail-open: origin local, host no reconocido) → conserva = el bug histórico
_bz_reset; unset CLAUDE_BZ_PRCACHE
bz_es_zombie "$DZREPO" feat/multi develop \
  && bad "b3g(teeth): sin (d) declaró zombie — no reproduce el bug" \
  || ok "b3g(teeth): sin PR-cache (fail-open) → conserva (el bug que (d) arregla)"
# (d) ON: el PR de feat/multi se mergeó y su head == tip actual → ZOMBIE (se poda el MR-squash)
_bz_reset; export CLAUDE_BZ_PRCACHE="$DZCACHE"
bz_es_zombie "$DZREPO" feat/multi develop \
  && ok "b3g: (d) PR mergeado + head contiene el tip → ZOMBIE (poda el MR-squash)" \
  || bad "b3g: (d) no podó una rama con PR mergeado"
# SAFETY: rama viva SIN entrada de PR en el cache → (d) no aplica → CONSERVA
_bz_reset
bz_es_zombie "$DZREPO" feat/viva-sinpr develop \
  && bad "b3g: podó una rama SIN PR mergeado (PÉRDIDA DE DATOS)" \
  || ok "b3g: rama sin entrada de PR en el cache → (d) no aplica → conserva"
# SAFETY: trabajo POST-MERGE (commit MÁS ALLÁ del head mergeado) → CONSERVA pese al PR mergeado
git -C "$DZREPO" checkout -q feat/multi >/dev/null 2>&1
printf 'post\n' > "$DZREPO/post.txt"; git -C "$DZREPO" add post.txt >/dev/null 2>&1; git -C "$DZREPO" commit -qm post-merge >/dev/null 2>&1
git -C "$DZREPO" checkout -q develop >/dev/null 2>&1
_bz_reset
bz_es_zombie "$DZREPO" feat/multi develop \
  && bad "b3g: BORRÓ trabajo post-merge (commit más allá del head del PR)" \
  || ok "b3g: commit post-merge (más allá del head mergeado) → CONSERVA pese al PR mergeado"
unset CLAUDE_BZ_PRCACHE
rm -rf "$DZROOT"

# (b3g-ind) señal (d): gh/glab FALLA (sin red/auth) → INDETERMINADO, NO un falso "vivo" =======================
# MEDIO auditoría 2026-10-22: `_BZ_D_INTENTADO=1` se marcaba ANTES de correr gh/glab → un fallo de red daba un
# falso "vivo" (como si hubiéramos CONFIRMADO que la rama no entró). Ahora intentado=1 SOLO si la consulta tuvo
# ÉXITO (exit 0); un fallo deja el 3er estado INDETERMINADO. FALLA contra el código viejo (daba BZ_RAZON=vivo).
BIROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-bi.XXXXXX")"; BIREPO="$BIROOT/repo"; BIBIN="$BIROOT/bin"; mkdir -p "$BIBIN"
git init -q "$BIREPO" >/dev/null 2>&1
git -C "$BIREPO" config user.email t@t >/dev/null 2>&1; git -C "$BIREPO" config user.name t >/dev/null 2>&1
git -C "$BIREPO" checkout -q -b develop >/dev/null 2>&1; printf 'b\n' > "$BIREPO/b"; git -C "$BIREPO" add b >/dev/null 2>&1; git -C "$BIREPO" commit -qm b >/dev/null 2>&1
git -C "$BIREPO" checkout -q -b feat/sinpr develop >/dev/null 2>&1; printf 'x\n' > "$BIREPO/x"; git -C "$BIREPO" add x >/dev/null 2>&1; git -C "$BIREPO" commit -qm x >/dev/null 2>&1
git -C "$BIREPO" checkout -q develop >/dev/null 2>&1
git -C "$BIREPO" remote add origin 'git@gitlab.com:org/repo.git' >/dev/null 2>&1   # remoto de RED → (d) APLICA en teoría
( . "$HOOKS/ramas-zombie.sh"
  _bz_ireset() { _BZ_PRCACHE_ROOT=""; _BZ_PRCACHE_FILE=""; _BZ_D_INTENTADO=0; _BZ_D_APLICABLE=0; }
  unset CLAUDE_BZ_PRCACHE
  printf '#!/usr/bin/env bash\nexit 1\n' > "$BIBIN/glab"; chmod +x "$BIBIN/glab"   # glab FALLA (sin red/auth)
  _bz_ireset; PATH="$BIBIN:/usr/bin:/bin" bz_es_zombie "$BIREPO" feat/sinpr develop
  [ "$BZ_RAZON" = indeterminado ] \
    && ok "b3g-ind: glab FALLA (sin red) + remoto de red → BZ_RAZON=indeterminado (no un falso 'vivo')" \
    || bad "b3g-ind: glab-falla dio BZ_RAZON='$BZ_RAZON' (esperaba indeterminado)"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BIBIN/glab"; chmod +x "$BIBIN/glab"   # glab OK, 0 MRs mergeados
  _bz_ireset; PATH="$BIBIN:/usr/bin:/bin" bz_es_zombie "$BIREPO" feat/sinpr develop
  [ "$BZ_RAZON" = vivo ] \
    && ok "b3g-ind control: glab OK (0 MRs) → SÍ consultamos → BZ_RAZON=vivo (no indeterminado)" \
    || bad "b3g-ind control: glab OK dio BZ_RAZON='$BZ_RAZON' (esperaba vivo)"
)
rm -rf "$BIROOT"

# (b3g-p) señal (p) PRESENCIA POR CONTENIDO — SOLO en modo=barrido (2026-10-22). Una sub-rama que entró DENTRO
# de una CONTENEDORA (épica/integración) cuyo squash combinó VARIAS ramas y nombra SOLO la contenedora, y cuya
# contenedora ya fue BORRADA, falla (a)/(e)/(d)/(c)/(t) pero su contenido está 100% en develop → con modo=barrido
# (p) la caza (merge-tree da el árbol de develop). FALLA vs el viejo (la conservaba; medido 2026-10-22, 19 ramas).
PCROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-pc.XXXXXX")"; PCR="$PCROOT/repo"; mkdir -p "$PCR"
( cd "$PCR" && git init -q && git config user.email t@t && git config user.name t \
  && git checkout -q -b develop && echo base > base.txt && git add base.txt && git commit -qm base \
  && git checkout -q -b feat/pa && echo a1 > a.txt && git add a.txt && git commit -qm a1 && echo a2 >> a.txt && git commit -qam a2 \
  && git checkout -q develop && git checkout -q -b feat/pb && echo b1 > b.txt && git add b.txt && git commit -qm b1 \
  && git checkout -q develop && git checkout -q -b epic/px && git merge -q --no-ff feat/pa -m "m a" && git merge -q --no-ff feat/pb -m "m b" \
  && git checkout -q develop && git merge -q --squash epic/px && git commit -qm "integro la épica px
Rama: epic/px" \
  && git branch -D epic/px feat/pb ) >/dev/null 2>&1
BZ_RAZON=""
{ bz_es_zombie "$PCR" feat/pa develop barrido && [ "$BZ_RAZON" = p ]; } \
  && ok "b3g(p): modo=barrido — sub-rama mergeada DENTRO de una contenedora BORRADA (a/e/d/c/t fallan) → ZOMBIE por (p) presencia-por-contenido" \
  || bad "b3g(p): no podó feat/pa por (p) en modo=barrido (razón='$BZ_RAZON')"
# SIN modo=barrido (default, p.ej. proteger-arbol): (p) NO aplica → se conserva (la señal es OPT-IN por el llamador)
BZ_RAZON=""
bz_es_zombie "$PCR" feat/pa develop \
  && bad "b3g(p): SIN modo=barrido declaró zombie por (p) — la señal NO debe estar activa por default (razón='$BZ_RAZON')" \
  || ok "b3g(p): SIN modo=barrido → (p) off → feat/pa se CONSERVA (proteger-arbol y un llamador nuevo no la heredan)"
# CONTROL: una rama con trabajo REAL no-en-develop → merge-tree da OTRO árbol → NO se marca ni en barrido
git -C "$PCR" checkout -q develop >/dev/null 2>&1; git -C "$PCR" checkout -q -b feat/pviva >/dev/null 2>&1
printf 'nuevo-real\n' > "$PCR/viva.txt"; git -C "$PCR" add viva.txt >/dev/null 2>&1; git -C "$PCR" commit -qm viva >/dev/null 2>&1
BZ_RAZON=""
bz_es_zombie "$PCR" feat/pviva develop barrido \
  && bad "b3g(p): marcó zombie una rama con trabajo real no-en-develop (merge-tree debía DIFERIR del árbol de base)" \
  || ok "b3g(p) CONTROL: rama con trabajo real no-en-develop → conserva aun en modo=barrido"
rm -rf "$PCROOT"

# (b3g-p2) señal (p) con SCAN DE HISTORIA (2026-10-22, claudio): probar (p) SOLO contra la PUNTA de develop falla
# cuando develop EVOLUCIONÓ y TOCÓ el mismo archivo tras integrar la rama (merge-tree conflictúa en la punta). La
# rama SÍ entró —íntegra— en un commit histórico. (p) recorre la historia first-parent y la caza ahí. FALLA vs
# bfca1cd (que solo miraba la punta → conservaba). Control: una rama con un cambio que develop NUNCA tuvo → conserva.
P2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-pc2.XXXXXX")"; P2R="$P2ROOT/repo"; mkdir -p "$P2R"
( cd "$P2R" && git init -q && git config user.email t@t && git config user.name t \
  && git checkout -q -b develop && echo base > base.txt && git add base.txt && git commit -qm base \
  && git checkout -q -b feat/hx && echo x1 > f.txt && git add f.txt && git commit -qm x1 \
  && git checkout -q develop && git checkout -q -b feat/hy && echo solo-y > g.txt && git add g.txt && git commit -qm y1 \
  && git checkout -q develop && git checkout -q -b epic/hx && git merge -q --no-ff feat/hx -m "m hx" && echo otra > otra.txt && git add otra.txt && git commit -qm otra \
  && git checkout -q develop && git merge -q --squash epic/hx && git commit -qm "integro epic hx
Rama: epic/hx" \
  && printf 'x1\nMODIFICADO-despues\n' > f.txt && git add f.txt && git commit -qm "develop re-toca f.txt" \
  && git branch -D epic/hx ) >/dev/null 2>&1
# teeth: contra la PUNTA de develop, merge-tree de feat/hx ya NO es no-op (develop re-tocó f.txt) → la (p) vieja conservaba
P2_BT=$(git -C "$P2R" rev-parse 'develop^{tree}' 2>/dev/null)
P2_MT=$(git -C "$P2R" merge-tree --write-tree develop feat/hx 2>/dev/null | head -1)
[ -n "$P2_MT" ] && [ "$P2_MT" != "$P2_BT" ] \
  && ok "b3g-p2(teeth): contra la PUNTA feat/hx ya NO es no-op (develop re-tocó f.txt) — la (p) vieja la conservaba" \
  || bad "b3g-p2(teeth): test mal armado, la punta sigue siendo no-op"
BZ_RAZON=""
{ bz_es_zombie "$P2R" feat/hx develop barrido && [ "$BZ_RAZON" = p ]; } \
  && ok "b3g-p2: (p) con scan de historia caza feat/hx (entró íntegra en la épica) pese a que develop re-tocó el archivo → ZOMBIE por (p)" \
  || bad "b3g-p2: (p) no cazó feat/hx vía scan de historia (razón='$BZ_RAZON')"
BZ_RAZON=""
bz_es_zombie "$P2R" feat/hy develop barrido \
  && bad "b3g-p2: marcó zombie feat/hy — su cambio (g.txt) NUNCA estuvo en develop (razón='$BZ_RAZON')" \
  || ok "b3g-p2 CONTROL: rama con cambio que develop nunca tuvo → conserva aun con scan de historia"
rm -rf "$P2ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3h) bz_es_zombie: señal (e) 'Rama: <rama>' en el squash — determinista, LOCAL, SIN red ni gh/glab (A-3) =="
# (d) es la ÚNICA señal que caza el squash multi-commit y depende de gh/glab (ausentes del PATH de launchd).
# La convención de equipo pone "Rama: <nombre>" en el mensaje de cada squash → (e) prueba la integración sin
# ningún binario externo.
EEROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-ee.XXXXXX")"; EEREPO="$EEROOT/repo"; mkdir -p "$EEREPO"
git -C "$EEREPO" init -q >/dev/null 2>&1
git -C "$EEREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$EEREPO" config user.email t@t >/dev/null 2>&1; git -C "$EEREPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$EEREPO/base.txt"; git -C "$EEREPO" add base.txt >/dev/null 2>&1; git -C "$EEREPO" commit -qm base >/dev/null 2>&1
git -C "$EEREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$EEREPO/f$n.txt"; git -C "$EEREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$EEREPO" commit -qm "c$n" >/dev/null 2>&1; done
git -C "$EEREPO" checkout -q develop >/dev/null 2>&1
git -C "$EEREPO" merge --squash feat/multi >/dev/null 2>&1
git -C "$EEREPO" commit -qm "$(printf 'squash feat/multi\n\nRama: feat/multi\n')" >/dev/null 2>&1
git -C "$EEREPO" checkout -q -b feat/otra-sin-convencion develop >/dev/null 2>&1
printf 'algo\n' > "$EEREPO/otra.txt"; git -C "$EEREPO" add otra.txt >/dev/null 2>&1; git -C "$EEREPO" commit -qm "trabajo aparte, NO integrado (ni por ancestro ni por 'Rama:')" >/dev/null 2>&1
git -C "$EEREPO" checkout -q develop >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
git -C "$EEREPO" cherry develop feat/multi 2>/dev/null | grep -q '^+' \
  && ok "b3h(teeth): squash multi-commit → git cherry con '+' (sin (e)/(d) se conservaría)" \
  || bad "b3h(teeth): test mal armado"
PATH="$SBIN" bz_es_zombie "$EEREPO" feat/multi develop \
  && ok "b3h: (e) 'Rama:' en el log de la base → ZOMBIE, SIN red y SIN gh/glab (PATH mínimo de launchd)" \
  || bad "b3h: (e) no podó el squash multi-commit con la línea 'Rama:' presente"
[ "$BZ_RAZON" = e ] && ok "b3h: BZ_RAZON=e (señal local, no d/host)" || bad "b3h: BZ_RAZON inesperado; got: $BZ_RAZON"
bz_es_zombie "$EEREPO" feat/otra-sin-convencion develop \
  && bad "b3h: SAFETY — podó una rama SIN la línea 'Rama:' (falso positivo del grep)" \
  || ok "b3h: SAFETY — rama sin 'Rama: <ella>' en el log NO se poda por (e)"
rm -rf "$EEROOT"

# (b3h-c3, C3 auditoría 2026-10-22) señal (e): un commit LOCAL hecho ANTES del squash (committer-date ≤ squash)
# pero NUNCA incluido en él (unpushed) NO puede darse por integrado — el committer-date NO prueba contención.
# (e) ahora exige CONTENIDO en la base además del date-check → ese commit único se CONSERVA. FALLA contra 6ce9913
# (que daba por integrada la rama y la borraba con el commit local — PÉRDIDA DE DATOS).
C3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c3.XXXXXX")"; C3REPO="$C3ROOT/repo"; C3BARE="$C3ROOT/remote.git"
git init -q --bare "$C3BARE" >/dev/null 2>&1; git init -q "$C3REPO" >/dev/null 2>&1
git -C "$C3REPO" config user.email t@t >/dev/null 2>&1; git -C "$C3REPO" config user.name t >/dev/null 2>&1
git -C "$C3REPO" checkout -q -b develop; printf 'base\n' > "$C3REPO/base.txt"; git -C "$C3REPO" add base.txt; git -C "$C3REPO" commit -qm base
git -C "$C3REPO" remote add origin "$C3BARE"; git -C "$C3REPO" push -q origin develop
git -C "$C3REPO" checkout -q -b feat/c3
printf 'c1\n' > "$C3REPO/f1.txt"; git -C "$C3REPO" add f1.txt; GIT_COMMITTER_DATE="2026-10-01T10:00:00" git -C "$C3REPO" commit -qm c1 --date="2026-10-01T10:00:00"
git -C "$C3REPO" push -q -u origin feat/c3
# commit LOCAL no pusheado, committer-date 10:03 — ANTERIOR al squash 10:05 (el caso que el date-check dejaba pasar)
printf 'c2 unico\n' > "$C3REPO/f2.txt"; git -C "$C3REPO" add f2.txt; GIT_COMMITTER_DATE="2026-10-01T10:03:00" git -C "$C3REPO" commit -qm c2-local --date="2026-10-01T10:03:00"
git -C "$C3REPO" checkout -q develop
printf 'c1\n' > "$C3REPO/f1.txt"; git -C "$C3REPO" add f1.txt; GIT_COMMITTER_DATE="2026-10-01T10:05:00" git -C "$C3REPO" commit -qm "$(printf 'squash del slice\n\nRama: feat/c3\n')"
git -C "$C3REPO" push -q origin develop; git -C "$C3REPO" push -q origin --delete feat/c3 >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
bz_es_zombie "$C3REPO" feat/c3 develop barrido \
  && bad "b3h-c3: PÉRDIDA DE DATOS — (e) dio por integrada una rama con un commit LOCAL único anterior al squash (solo el date-check, sin contención)" \
  || ok "b3h-c3 (C3): commit local único anterior al squash (unpushed) → CONSERVA (date-check ≤ squash pero contenido NO en base)"
rm -rf "$C3ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3i) limpiar-ramas: sin gh/glab y sin 'Rama:', el squash multi-commit se resuelve por la señal (p) CONTENIDO (modo=barrido) → INTEGRADA offline; nunca 'trabajo sin integrar' a secas =="
DIROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-di.XXXXXX")"; DIREPO="$DIROOT/repo"; mkdir -p "$DIREPO"
git -C "$DIREPO" init -q >/dev/null 2>&1
git -C "$DIREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$DIREPO" config user.email t@t >/dev/null 2>&1; git -C "$DIREPO" config user.name tester >/dev/null 2>&1
git -C "$DIREPO" remote add origin https://gitlab.com/fake/repo.git >/dev/null 2>&1
printf 'base\n' > "$DIREPO/base.txt"; git -C "$DIREPO" add base.txt >/dev/null 2>&1; git -C "$DIREPO" commit -qm base >/dev/null 2>&1
git -C "$DIREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$DIREPO/f$n.txt"; git -C "$DIREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$DIREPO" commit -qm "c$n" >/dev/null 2>&1; done
DI_OID="$(git -C "$DIREPO" rev-parse feat/multi)"
git -C "$DIREPO" checkout -q develop >/dev/null 2>&1
git -C "$DIREPO" merge --squash feat/multi >/dev/null 2>&1; git -C "$DIREPO" commit -qm "squash sin convencion" >/dev/null 2>&1
DICACHE="$DIROOT/prcache"; printf 'feat/multi\t%s\n' "$DI_OID" > "$DICACHE"
diout="$(cd "$DIREPO" && PATH="$SBIN" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$diout" | grep -q 'borraría: feat/multi' && ok "b3i (2026-10-22): sin gh/glab pero con la señal (p) por CONTENIDO (modo=barrido) → feat/multi INTEGRADA y se poda (el contenido lo prueba offline; ya no queda INDETERMINADA)" || bad "b3i: (p) no reportó integrada sin gh/glab; got: $diout"
diout2="$(cd "$DIREPO" && PATH="$SBIN" CLAUDE_BZ_PRCACHE="$DICACHE" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$diout2" | grep -q 'borraría: feat/multi' && ok "b3i: con el PR-cache inyectado (equivalente a tener gh/glab) → integrada, se poda" || bad "b3i: con PR-cache inyectado no podó feat/multi; got: $diout2"
rm -rf "$DIROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3j) limpiar-ramas: C-1 — NUNCA borra la rama REMOTA si va ADELANTE del tip local (colega con commits nuevos) =="
C1ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c1.XXXXXX")"; C1BARE="$C1ROOT/remote.git"; C1A="$C1ROOT/clonA"; C1B="$C1ROOT/clonB"
git init -q --bare "$C1BARE" >/dev/null 2>&1
git init -q "$C1A" >/dev/null 2>&1
git -C "$C1A" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$C1A" config user.email t@t >/dev/null 2>&1; git -C "$C1A" config user.name tester >/dev/null 2>&1
git -C "$C1A" remote add origin "$C1BARE" >/dev/null 2>&1
printf 'base\n' > "$C1A/base.txt"; git -C "$C1A" add base.txt >/dev/null 2>&1; git -C "$C1A" commit -qm base >/dev/null 2>&1
git -C "$C1A" push -q -u origin miDevelop >/dev/null 2>&1
git -C "$C1A" checkout -q -b feat/compartida miDevelop >/dev/null 2>&1
printf 'x\n' > "$C1A/f.txt"; git -C "$C1A" add f.txt >/dev/null 2>&1; git -C "$C1A" commit -qm "base compartida" >/dev/null 2>&1
git -C "$C1A" push -q -u origin feat/compartida >/dev/null 2>&1
git clone -q "$C1BARE" "$C1B" >/dev/null 2>&1
git -C "$C1B" checkout -q feat/compartida >/dev/null 2>&1
git -C "$C1B" config user.email col@t >/dev/null 2>&1; git -C "$C1B" config user.name colega >/dev/null 2>&1
printf 'ORO DEL COLEGA\n' > "$C1B/oro.txt"; git -C "$C1B" add oro.txt >/dev/null 2>&1; git -C "$C1B" commit -qm "trabajo nuevo del colega" >/dev/null 2>&1
git -C "$C1B" push -q origin feat/compartida >/dev/null 2>&1
git -C "$C1A" checkout -q miDevelop >/dev/null 2>&1
git -C "$C1A" merge --squash feat/compartida >/dev/null 2>&1; git -C "$C1A" commit -qm "squash feat/compartida" >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
bz_es_zombie "$C1A" feat/compartida miDevelop && ok "b3j(teeth): feat/compartida (tip local, SIN el commit del colega) es zombie por contenido" || bad "b3j(teeth): test mal armado, no detectó zombie"
git -C "$C1A" ls-remote --exit-code --heads origin feat/compartida >/dev/null 2>&1 && ok "b3j(teeth): la remota feat/compartida existe ANTES del barrido (con el commit del colega)" || bad "b3j(teeth): remota no existía, test mal armado"
c1out="$(cd "$C1A" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas 2>&1)"
printf '%s' "$c1out" | grep -q 'ADELANTE del tip local' && ok "b3j: C-1 — reportó que la remota va ADELANTE del tip local (NO se borra)" || bad "b3j: no avisó que la remota va adelante; got: $c1out"
git -C "$C1A" fetch -q origin >/dev/null 2>&1
git -C "$C1A" log origin/feat/compartida --format=%s 2>/dev/null | grep -q "trabajo nuevo del colega" && ok "b3j: el commit del colega sigue en la remota" || bad "b3j: PÉRDIDA DE DATOS — el commit del colega ya no aparece en la remota"
rm -rf "$C1ROOT"

# (b3j-nombre) El servidor tiene dos ramas que terminan igual (feat/x y aaa/feat/x). git ls-remote contesta las dos si se
# le pregunta por "feat/x", y la ajena sale primero. Se mira el servidor después de barrer.
JNR="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-jn.XXXXXX")" && pwd -P)"; JNA="$JNR/yo"; JNB="$JNR/colega"
jng() { git -c user.email=t@t -c user.name=t "$@" >/dev/null 2>&1; }
jnc() { printf '%s\n' "$2" > "$1/$2.txt"; jng -C "$1" add "$2.txt"; jng -C "$1" commit -qm "$2"; }   # clon · nombre → un commit
jnsrv() { git -C "$JNR/srv.git" log -1 --format=%s "refs/heads/$1" 2>/dev/null; }                      # rama → su último commit en el servidor
jng init -q --bare -b develop "$JNR/srv.git"; jng init -q -b develop "$JNA"; jng -C "$JNA" remote add origin "$JNR/srv.git"; jnc "$JNA" base
for _b in x y z w; do   # integradas y subidas
  jng -C "$JNA" checkout -q -b "feat/$_b" develop; jnc "$JNA" "$_b"; jng -C "$JNA" push -q -u origin "feat/$_b"
  jng -C "$JNA" checkout -q develop; jng -C "$JNA" merge --no-ff -m "m $_b" "feat/$_b"
done
jng -C "$JNA" push -q -u origin develop; jng -C "$JNA" push -q origin feat/x:refs/heads/aaa/feat/x
jng -C "$JNA" branch -D feat/z   # z queda solo en el servidor
jng clone -q "$JNR/srv.git" "$JNB"
jng -C "$JNB" checkout -q feat/x; jnc "$JNB" del-colega; jng -C "$JNB" push -q origin feat/x        # el colega siguió en feat/x
for _b in y z; do jng -C "$JNB" checkout -q -b "aaa/feat/$_b" origin/develop; jnc "$JNB" "ajena-$_b"; jng -C "$JNB" push -q origin "aaa/feat/$_b"; done
# feat/w: el colega sube justo después de que el barrido consulta el servidor y antes de que borre
jng -C "$JNB" checkout -q feat/w; jnc "$JNB" de-ultimo-minuto; mkdir -p "$JNR/bin"
cat > "$JNR/bin/git" <<JNG
#!/bin/sh
"$(command -v git)" "\$@"; rc=\$?
case "\$*" in *ls-remote*feat/w*) "$(command -v git)" -C "$JNB" push -q origin feat/w >/dev/null 2>&1 ;; esac
exit \$rc
JNG
chmod +x "$JNR/bin/git"
[ "$(jnsrv feat/x) $(jnsrv aaa/feat/x) $(jnsrv feat/y) $(jnsrv aaa/feat/y) $(jnsrv feat/z) $(jnsrv aaa/feat/z) $(jnsrv feat/w)" = "del-colega x y ajena-y z ajena-z w" ] \
  && ok "b3j-nombre(teeth): el servidor tiene las siete ramas como se necesitan" || bad "b3j-nombre(teeth): escenario mal armado"
# primero sin la pasada de "remotas sin copia local", que taparía una falla de la otra; luego completo
jnout="$(cd "$JNA" && LIMPIAR_RAMAS_SIN_REMOTAS=1 PATH="$JNR/bin:$PATH" bash "$HOOKS/limpiar.sh" ramas 2>&1)"
{ [ -z "$(jnsrv feat/y)" ] && [ "$(jnsrv feat/z)" = z ]; } && ok "b3j-nombre: al borrar mi copia integrada se va también la del servidor, y lo que no tiene copia local no se toca si así se pidió" || bad "b3j-nombre: con LIMPIAR_RAMAS_SIN_REMOTAS dejó mi rama integrada en el servidor, o tocó una sin copia local; got: $jnout"
jnout="$jnout$(cd "$JNA" && bash "$HOOKS/limpiar.sh" ramas 2>&1)"
[ "$(jnsrv feat/x)" = del-colega ] && ok "b3j-nombre: el colega siguió en feat/x y hay otra rama que termina igual → su commit sigue en el servidor" || bad "b3j-nombre: BORRÓ del servidor el trabajo del colega, confundida con otra rama; got: $jnout"
[ "$(jnsrv feat/w)" = de-ultimo-minuto ] && ok "b3j-nombre: el colega sube entre la consulta y el borrado → su commit sigue en el servidor" || bad "b3j-nombre: BORRÓ lo que el colega subió a media pasada; got: $jnout"
[ -z "$(jnsrv feat/z)" ] && ok "b3j-nombre: integrada y sin copia local se borra del servidor aunque otra termine igual" || bad "b3j-nombre: dejó en el servidor una rama integrada sin copia local porque otra termina igual; got: $jnout"
[ "$(jnsrv aaa/feat/y) $(jnsrv aaa/feat/z)" = "ajena-y ajena-z" ] && ok "b3j-nombre: las ajenas que terminan igual, con trabajo sin integrar, siguen en el servidor" || bad "b3j-nombre: borró una rama ajena que termina igual; got: $jnout"
rm -rf "$JNR"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3k) limpiar-worktrees: C-2 — protege el worktree de una mini-develop (Develop*) y de keep/* (antes: SIN protección alguna) =="
C2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2.XXXXXX")"; C2REPO="$C2ROOT/repo"; mkdir -p "$C2REPO"
git -C "$C2REPO" init -q >/dev/null 2>&1
git -C "$C2REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$C2REPO" config user.email t@t >/dev/null 2>&1; git -C "$C2REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$C2REPO/a.txt"; git -C "$C2REPO" add a.txt >/dev/null 2>&1; git -C "$C2REPO" commit -qm base >/dev/null 2>&1
# Las tres ramas traen un commit ya integrado y su árbol está limpio: sin la protección por nombre se borrarían. Son dos
# minis para que la base sea develop (con una sola, la mini sería la base y la protegería otra regla).
for _b in DevelopUnjordi DevelopAna keep/no-tocar; do
  git -C "$C2REPO" checkout -q -b "$_b" develop >/dev/null 2>&1
  printf 'x\n' > "$C2REPO/${_b##*/}.txt"; git -C "$C2REPO" add . >/dev/null 2>&1; git -C "$C2REPO" commit -qm "$_b" >/dev/null 2>&1
  git -C "$C2REPO" checkout -q develop >/dev/null 2>&1; git -C "$C2REPO" merge -q --ff-only "$_b" >/dev/null 2>&1
done
git -C "$C2REPO" worktree add -q "$C2ROOT/wt-mini" DevelopUnjordi >/dev/null 2>&1
git -C "$C2REPO" worktree add -q "$C2ROOT/wt-keep" keep/no-tocar >/dev/null 2>&1
c2out="$(cd "$C2REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$c2out" | grep -q 'PROTEGIDA.*wt-mini' && ok "b3k: C-2 — el worktree de la mini-develop (DevelopUnjordi) queda PROTEGIDO" || bad "b3k: NO protegió el worktree de la mini; got: $c2out"
printf '%s' "$c2out" | grep -q 'PROTEGIDA.*wt-keep' && ok "b3k: C-2 — el worktree de keep/no-tocar queda PROTEGIDO" || bad "b3k: NO protegió keep/*; got: $c2out"
( cd "$C2REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 )
[ -d "$C2ROOT/wt-mini" ] && ok "b3k: C-2 — el DIRECTORIO del worktree de la mini SOBREVIVE al barrido real" || bad "b3k: C-2 REGRESIÓN — el worktree de la mini fue BORRADO (PÉRDIDA DE DATOS)"
[ -d "$C2ROOT/wt-keep" ] && ok "b3k: C-2 — el worktree de keep/* SOBREVIVE" || bad "b3k: C-2 REGRESIÓN — se borró el worktree de keep/*"
rm -rf "$C2ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3l) limpiar-worktrees: C-3 — un worktree ZOMBIE (rama integrada) con cambios SIN COMMITEAR/untracked NO se destruye =="
C3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c3.XXXXXX")"; C3REPO="$C3ROOT/repo"; mkdir -p "$C3REPO"
git -C "$C3REPO" init -q >/dev/null 2>&1
git -C "$C3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$C3REPO" config user.email t@t >/dev/null 2>&1; git -C "$C3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$C3REPO/a.txt"; git -C "$C3REPO" add a.txt >/dev/null 2>&1; git -C "$C3REPO" commit -qm base >/dev/null 2>&1
git -C "$C3REPO" branch feat/uno develop >/dev/null 2>&1
git -C "$C3REPO" worktree add -q "$C3ROOT/wt-uno" feat/uno >/dev/null 2>&1
printf 'M\n' >> "$C3ROOT/wt-uno/a.txt"
printf 'secreto\n' > "$C3ROOT/wt-uno/.env"
printf 'analisis a medias\n' > "$C3ROOT/wt-uno/borrador.md"
git -C "$C3REPO" merge-base --is-ancestor feat/uno develop 2>/dev/null && ok "b3l(teeth): feat/uno ES zombie por contenido (ancestro de develop)" || bad "b3l(teeth): test mal armado"
[ -n "$(git -C "$C3ROOT/wt-uno" status --porcelain 2>/dev/null)" ] && ok "b3l(teeth): el worktree tiene cambios sin commitear/untracked" || bad "b3l(teeth): test mal armado, árbol limpio"
c3out="$(cd "$C3REPO" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
printf '%s' "$c3out" | grep -q 'SUCIO' && ok "b3l: C-3 — reportó SUCIO en vez de forzar el borrado" || bad "b3l: no reportó SUCIO; got: $c3out"
[ -d "$C3ROOT/wt-uno" ] && ok "b3l: C-3 — el directorio del worktree SOBREVIVE (no se forzó --force)" || bad "b3l: C-3 REGRESIÓN — el worktree fue destruido pese a estar sucio (PÉRDIDA DE DATOS)"
[ -f "$C3ROOT/wt-uno/.env" ] && ok "b3l: C-3 — el .env untracked SOBREVIVE" || bad "b3l: C-3 REGRESIÓN — se perdió el .env untracked"
[ -f "$C3ROOT/wt-uno/borrador.md" ] && ok "b3l: C-3 — el borrador untracked SOBREVIVE" || bad "b3l: C-3 REGRESIÓN — se perdió el borrador"
c3out="$(cd "$C3REPO" && bash "$HOOKS/limpiar.sh" worktrees --purgar-sucios 2>&1)"
{ [ ! -d "$C3ROOT/wt-uno" ] && printf '%s' "$c3out" | grep -q 'pese a 3 archivo'; } \
  && ok "b3l: con --purgar-sucios sí se borra, y dice cuántos archivos se llevó" || bad "b3l: --purgar-sucios no borró el worktree sucio o no lo dijo; got: $c3out"
rm -rf "$C3ROOT"

# (b3-submod) Worktrees integrados de un repo con submódulo. git se niega a quitarlos sin --force, y --force se
# lleva el repositorio del submódulo: se barre el que no tiene nada que perder y se conserva el que sí.
echo "== (b3-submod) limpiar-worktrees: el worktree con submódulo limpio se barre; con trabajo dentro del submódulo, no =="
SMROOT="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-submod.XXXXXX")" && pwd -P)"; SMR="$SMROOT/repo"
smg() { git -c user.email=t@t -c user.name=t -c protocol.file.allow=always "$@" >/dev/null 2>&1; }
smg init -q -b main "$SMROOT/lib"; echo a > "$SMROOT/lib/a"; smg -C "$SMROOT/lib" add .; smg -C "$SMROOT/lib" commit -qm lib
smg init -q -b develop "$SMR"; smg -C "$SMR" submodule add "$SMROOT/lib" vendor/lib; smg -C "$SMR" commit -qm base
mkdir -p "$SMR/.claude/memory"; : > "$SMR/.claude/memory/bitacora.md"
for _w in limpio soltado editado nuevo commit stash oculto; do
  smg -C "$SMR" worktree add "$SMROOT/$_w" -b "feat/$_w" develop; smg -C "$SMROOT/$_w" submodule update --init
  echo "$_w" > "$SMROOT/$_w/$_w.txt"; smg -C "$SMROOT/$_w" add "$_w.txt"; smg -C "$SMROOT/$_w" commit -qm "$_w"; smg -C "$SMR" merge --no-ff -m "m $_w" "feat/$_w"
done
smg -C "$SMROOT/soltado" submodule deinit -f vendor/lib
echo z >> "$SMROOT/editado/vendor/lib/a"
echo z > "$SMROOT/nuevo/vendor/lib/sin-agregar"
( cd "$SMROOT/commit/vendor/lib" && smg checkout -b trabajo && echo c > c && smg add c && smg commit -qm c && smg checkout --detach origin/main )
( cd "$SMROOT/stash/vendor/lib" && echo s >> a && smg stash )
git -C "$SMROOT/oculto" config submodule.vendor/lib.ignore all; echo z >> "$SMROOT/oculto/vendor/lib/a"
{ [ -z "$(git -C "$SMROOT/commit" status --porcelain)$(git -C "$SMROOT/stash" status --porcelain)" ] && [ -f "$SMROOT/limpio/vendor/lib/a" ] \
    && ! git -C "$SMR" worktree remove "$SMROOT/limpio" 2>/dev/null; } \
  && ok "b3-submod(teeth): git se niega a quitar el limpio, y status no delata el commit ni el stash del submódulo" || bad "b3-submod(teeth): escenario mal armado"
smdry="$(cd "$SMR" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"; smout="$(cd "$SMR" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
{ [ ! -d "$SMROOT/limpio" ] && [ ! -d "$SMROOT/soltado" ]; } \
  && ok "b3-submod: integrado y con el submódulo limpio (o soltado con deinit) → se barre" || bad "b3-submod: no barrió el worktree con submódulo limpio; got: $smout"
{ [ -f "$SMROOT/nuevo/vendor/lib/sin-agregar" ] && grep -q z "$SMROOT/editado/vendor/lib/a" && grep -q z "$SMROOT/oculto/vendor/lib/a"; } 2>/dev/null \
  && ok "b3-submod: con archivos sin commitear dentro del submódulo → se conserva, aunque el submódulo esté marcado para ignorarse" || bad "b3-submod: BORRÓ cambios sin commitear de un submódulo; got: $smout"
{ git -C "$SMROOT/commit/vendor/lib" rev-parse -q --verify trabajo && git -C "$SMROOT/stash/vendor/lib" rev-parse -q --verify refs/stash; } >/dev/null 2>&1 \
  && ok "b3-submod: con un commit sin subir o un stash en el submódulo → se conserva" || bad "b3-submod: BORRÓ commits o stashes de un submódulo; got: $smout"
{ printf '%s' "$smout" | grep -q "/commit — 1 commit(s) sin subir en el submódulo vendor/lib" && printf '%s' "$smout" | grep -q "/stash — un stash en el submódulo" && ! grep -q 'por 0 archivo' "$SMR/.claude/memory/bitacora.md"; } \
  && ok "b3-submod: dice por qué lo conserva, y no anota pendientes de 0 archivos" || bad "b3-submod: no dice el motivo real; got: $smout"
[ "$(printf '%s\n' "$smdry" | grep '^limpiar-worktrees:')" = "$(printf '%s\n' "$smout" | grep '^limpiar-worktrees:')" ] \
  && ok "b3-submod: el --dry-run promete lo mismo que hace la corrida" || bad "b3-submod: el dry-run no cuadra con la corrida; dry: $smdry"
smout="$(cd "$SMR" && bash "$HOOKS/limpiar.sh" worktrees --purgar-sucios 2>&1)"
{ [ ! -d "$SMROOT/editado" ] && [ -d "$SMROOT/commit" ] && [ -d "$SMROOT/stash" ]; } \
  && ok "b3-submod: --purgar-sucios se lleva los archivos sueltos, nunca los commits ni el stash de un submódulo" || bad "b3-submod: --purgar-sucios se llevó trabajo del submódulo o no purgó; got: $smout"
rm -rf "$SMROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3l2) FIX-6 / A-1: un worktree ZOMBIE SUCIO deja PENDIENTE en la bitácora (antes: congelaba la rama en silencio) =="
# A-1: conservar el árbol sucio es CORRECTO (C-3), pero si solo la rama `DEJADO (vivo)` alimentara $pend, el
# sucio no anotaría nada. Cadena: worktree retenido → la rama sale como "retenida por worktree" en
# limpiar-ramas → nunca se barre, y SIN registro en ningún lado; sin envejecimiento ni escalación, un solo
# archivo untracked la congelaría indefinidamente aunque la causa raíz del barrido se arreglara.
A1ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a1s.XXXXXX")"; A1REPO="$A1ROOT/repo"; mkdir -p "$A1REPO/.claude/memory"
git -C "$A1REPO" init -q >/dev/null 2>&1
git -C "$A1REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A1REPO" config user.email t@t >/dev/null 2>&1; git -C "$A1REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A1REPO/a.txt"; git -C "$A1REPO" add a.txt >/dev/null 2>&1; git -C "$A1REPO" commit -qm base >/dev/null 2>&1
git -C "$A1REPO" branch feat/integrada develop >/dev/null 2>&1      # ancestro de develop → zombie por (a)
git -C "$A1REPO" worktree add -q "$A1ROOT/wt-sucio" feat/integrada >/dev/null 2>&1
printf 'analisis a medias\n' > "$A1ROOT/wt-sucio/borrador.md"        # UN archivo untracked: eso basta
: > "$A1REPO/.claude/memory/bitacora.md"
# teeth: la rama ES zombie y el árbol SÍ está sucio (si no, el caso de A-1 no se ejercita)
git -C "$A1REPO" merge-base --is-ancestor feat/integrada develop 2>/dev/null \
  && ok "b3l2(teeth): feat/integrada ES zombie (ancestro de develop)" || bad "b3l2(teeth): test mal armado"
[ -n "$(git -C "$A1ROOT/wt-sucio" status --porcelain 2>/dev/null)" ] \
  && ok "b3l2(teeth): el worktree zombie está SUCIO (1 untracked)" || bad "b3l2(teeth): test mal armado, árbol limpio"
a1out="$(cd "$A1REPO" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
printf '%s' "$a1out" | grep -q 'SUCIO' && ok "b3l2: sigue reportando SUCIO y conservando el árbol (C-3 intacto)" || bad "b3l2: regresión de C-3; got: $a1out"
[ -f "$A1ROOT/wt-sucio/borrador.md" ] && ok "b3l2: el untracked SOBREVIVE (nunca se fuerza)" || bad "b3l2: se destruyó trabajo sin commitear"
grep -q 'wt-sucio' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null \
  && ok "FIX-6: el worktree zombie SUCIO deja PENDIENTE en la bitácora (deja de congelar la rama en silencio)" \
  || bad "FIX-6: no quedó rastro del worktree sucio en la bitácora — la rama se congela sin que nadie se entere"
grep -q 'CONGELA esa rama' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null \
  && ok "FIX-6: el pendiente DICE la consecuencia (mientras siga sucio, la rama no se barre)" \
  || bad "FIX-6: el pendiente no explica por qué importa; got: $(cat "$A1REPO/.claude/memory/bitacora.md")"
# idempotencia: 3 corridas más NO duplican el pendiente (mismo dedupe que A-4 para los vivos)
for i in 1 2 3; do ( cd "$A1REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 ); done
a1n=$(grep -c 'wt-sucio' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null || echo 0)
[ "$a1n" = 1 ] && ok "FIX-6: 4 corridas → EXACTAMENTE 1 pendiente (idempotente, como el de los vivos)" \
  || bad "FIX-6: el pendiente del sucio se re-appendeó ($a1n veces)"
# CONTROL de la otra dirección: un worktree zombie REAL (rama CON commits, squash-mergeada) y LIMPIO se
# borra y NO deja pendiente (si el fix anotara siempre, este aserto lo delataría). OJO: la rama lleva un
# commit a propósito — una rama de 0 commits + limpia es el caso del GRAVE (agente recién arrancado) y la
# protege `_worktree_recien_nacido`, NO se barre; aquí probamos el zombie DE VERDAD.
git -C "$A1REPO" checkout -q -b feat/limpia develop >/dev/null 2>&1
printf 'L\n' > "$A1REPO/l.txt"; git -C "$A1REPO" add l.txt >/dev/null 2>&1; git -C "$A1REPO" commit -qm limpia >/dev/null 2>&1
git -C "$A1REPO" checkout -q develop >/dev/null 2>&1
git -C "$A1REPO" merge --squash feat/limpia >/dev/null 2>&1; git -C "$A1REPO" commit -qm "squash feat/limpia" >/dev/null 2>&1
git -C "$A1REPO" worktree add -q "$A1ROOT/wt-limpio" feat/limpia >/dev/null 2>&1
( cd "$A1REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 )
[ ! -d "$A1ROOT/wt-limpio" ] && ok "FIX-6 control: el worktree zombie REAL (con commits) LIMPIO se sigue borrando" || bad "FIX-6 control: dejó de borrar worktrees zombie limpios"
grep -q 'wt-limpio' "$A1REPO/.claude/memory/bitacora.md" 2>/dev/null \
  && bad "FIX-6 control: anotó pendiente de un worktree que SÍ se borró (ruido)" \
  || ok "FIX-6 control: el worktree borrado NO deja pendiente (solo el que de verdad quedó retenido)"
rm -rf "$A1ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3a3) A.3: el RESUMEN del --dry-run CUADRA con el del modo real (un zombie SUCIO cuenta 'sucio', no 'zombie') =="
# A.3: el dry-run contaba un zombie de árbol SUCIO como 'borrados' (= zombie), pero el modo real git rehúsa
# borrarlo → lo cuenta como 'sucio conservado'. El resumen del dry MENTÍA respecto al real. El fix: el dry-run
# cuenta IGUAL que el real (chequea si el árbol está sucio). Fixture fresco y aislado; corro dry PRIMERO (no
# muta) y real DESPUÉS (conserva el sucio), y comparo la línea de resumen COMPLETA.
A3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a3.XXXXXX")"; A3REPO="$A3ROOT/repo"; mkdir -p "$A3REPO/.claude/memory"
git -C "$A3REPO" init -q >/dev/null 2>&1
git -C "$A3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A3REPO" config user.email t@t >/dev/null 2>&1; git -C "$A3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A3REPO/a.txt"; git -C "$A3REPO" add a.txt >/dev/null 2>&1; git -C "$A3REPO" commit -qm base >/dev/null 2>&1
git -C "$A3REPO" branch feat/integrada develop >/dev/null 2>&1       # ancestro → zombie por (a)
git -C "$A3REPO" worktree add -q "$A3ROOT/wt-sucio" feat/integrada >/dev/null 2>&1
printf 'a medias\n' > "$A3ROOT/wt-sucio/borrador.md"                 # untracked → zombie SUCIO
: > "$A3REPO/.claude/memory/bitacora.md"
a3dry="$(cd "$A3REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
a3real="$(cd "$A3REPO" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
_sumdry="$(printf '%s\n'  "$a3dry"  | grep '^limpiar-worktrees:' | sed 's/^limpiar-worktrees: *//')"
_sumreal="$(printf '%s\n' "$a3real" | grep '^limpiar-worktrees:' | sed 's/^limpiar-worktrees: *//')"
[ -n "$_sumreal" ] && [ "$_sumdry" = "$_sumreal" ] \
  && ok "A.3: el resumen del --dry-run == el del real ($_sumreal)" \
  || bad "A.3: el resumen del dry-run NO cuadra con el real — dry:[$_sumdry] real:[$_sumreal]"
# teeth: el dry-run NO cuenta el sucio como zombie (el bug viejo daba '1 zombie(s)' en el dry y '0' en el real)
printf '%s\n' "$a3dry" | grep -qE 'limpiar-worktrees: 0 zombie\(s\)' \
  && ok "A.3(teeth): el dry-run reporta 0 zombie(s) (el sucio NO se cuenta como zombie)" \
  || bad "A.3(teeth): el dry-run contó el zombie SUCIO como 'zombie' (el bug); got: $_sumdry"
printf '%s\n' "$a3dry" | grep -qE '1 sucio\(s\) conservado' \
  && ok "A.3(teeth): el dry-run reporta 1 sucio(s) conservado(s) (lo que el real también dice)" \
  || bad "A.3(teeth): el dry-run no contó el árbol sucio como 'sucio'; got: $_sumdry"
rm -rf "$A3ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3m) limpiar-worktrees: A-2 — una opción DESCONOCIDA (typo) aborta con rc=2, nunca corre en modo destructivo =="
A2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a2.XXXXXX")"; A2REPO="$A2ROOT/repo"; mkdir -p "$A2REPO"
git -C "$A2REPO" init -q >/dev/null 2>&1
git -C "$A2REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A2REPO" config user.email t@t >/dev/null 2>&1; git -C "$A2REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A2REPO/a.txt"; git -C "$A2REPO" add a.txt >/dev/null 2>&1; git -C "$A2REPO" commit -qm base >/dev/null 2>&1
git -C "$A2REPO" checkout -q -b feat/x develop >/dev/null 2>&1
printf 'x\n' > "$A2REPO/x.txt"; git -C "$A2REPO" add x.txt >/dev/null 2>&1; git -C "$A2REPO" commit -qm x >/dev/null 2>&1
git -C "$A2REPO" checkout -q develop >/dev/null 2>&1; git -C "$A2REPO" merge -q --ff-only feat/x >/dev/null 2>&1
git -C "$A2REPO" worktree add -q "$A2ROOT/wt-x" feat/x >/dev/null 2>&1
( cd "$A2REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1 ) | grep -q 'zombie:.*wt-x' \
  && ok "b3m(teeth): sin el typo, wt-x es un worktree que el barrido borraría" || bad "b3m(teeth): test mal armado, wt-x no es barrible"
( cd "$A2REPO" && bash "$HOOKS/limpiar.sh" worktrees --dryrun >/dev/null 2>&1 )
a2rc=$?
[ "$a2rc" = 2 ] && ok "b3m: A-2 — '--dryrun' (typo) aborta con rc=2" || bad "b3m: A-2 — rc inesperado ($a2rc), no abortó"
[ -d "$A2ROOT/wt-x" ] && ok "b3m: A-2 — el worktree SIGUE existiendo (el typo NO ejecutó en modo destructivo)" || bad "b3m: A-2 REGRESIÓN — el typo borró el worktree (PÉRDIDA DE DATOS)"
rm -rf "$A2ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3n) limpiar-worktrees: A-4 — el pendiente de un worktree VIVO no se re-appendea en cada corrida =="
A4ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a4.XXXXXX")"; A4REPO="$A4ROOT/repo"; mkdir -p "$A4REPO/.claude/memory"
git -C "$A4REPO" init -q >/dev/null 2>&1
git -C "$A4REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A4REPO" config user.email t@t >/dev/null 2>&1; git -C "$A4REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A4REPO/a.txt"; git -C "$A4REPO" add a.txt >/dev/null 2>&1; git -C "$A4REPO" commit -qm base >/dev/null 2>&1
git -C "$A4REPO" checkout -q -b feat/viva develop >/dev/null 2>&1
printf 'y\n' > "$A4REPO/g.txt"; git -C "$A4REPO" add g.txt >/dev/null 2>&1; git -C "$A4REPO" commit -qm viva >/dev/null 2>&1
git -C "$A4REPO" checkout -q develop >/dev/null 2>&1
git -C "$A4REPO" worktree add -q "$A4ROOT/wt-viva" feat/viva >/dev/null 2>&1
: > "$A4REPO/.claude/memory/bitacora.md"
( cd "$A4REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run >/dev/null 2>&1 )
[ ! -s "$A4REPO/.claude/memory/bitacora.md" ] && ok "b3n: el --dry-run no anota el pendiente en la bitácora" || bad "b3n: el --dry-run escribió en la bitácora: $(cat "$A4REPO/.claude/memory/bitacora.md")"
for i in 1 2 3; do ( cd "$A4REPO" && bash "$HOOKS/limpiar.sh" worktrees >/dev/null 2>&1 ); done
n_bloques=$(grep -c 'worktrees pendientes tras barrido' "$A4REPO/.claude/memory/bitacora.md" 2>/dev/null || echo 0)
[ "$n_bloques" = 1 ] && ok "b3n: A-4 — 3 corridas → EXACTAMENTE 1 bloque en la bitácora (antes: N idénticos)" || bad "b3n: A-4 — se re-appendeó el pendiente ($n_bloques bloques)"
rm -rf "$A4ROOT"

echo ""
echo "== (b3n2) limpiar-worktrees: A-4 — sin poder consultar el foro (INDETERMINADO) se conserva y no escribe pendiente en la bitácora (no es una afirmación real) =="
A4BROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-a4b.XXXXXX")"; A4BREPO="$A4BROOT/repo"; mkdir -p "$A4BREPO/.claude/memory"
git -C "$A4BREPO" init -q >/dev/null 2>&1
git -C "$A4BREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A4BREPO" config user.email t@t >/dev/null 2>&1; git -C "$A4BREPO" config user.name tester >/dev/null 2>&1
git -C "$A4BREPO" remote add origin https://gitlab.com/fake/otra.git >/dev/null 2>&1
printf 'base\n' > "$A4BREPO/a.txt"; git -C "$A4BREPO" add a.txt >/dev/null 2>&1; git -C "$A4BREPO" commit -qm base >/dev/null 2>&1
git -C "$A4BREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$A4BREPO/f$n.txt"; git -C "$A4BREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$A4BREPO" commit -qm "c$n" >/dev/null 2>&1; done
git -C "$A4BREPO" checkout -q develop >/dev/null 2>&1
git -C "$A4BREPO" worktree add -q "$A4BROOT/wt-multi" feat/multi >/dev/null 2>&1
: > "$A4BREPO/.claude/memory/bitacora.md"
a4bout="$(cd "$A4BREPO" && PATH="$SBIN" bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
{ printf '%s' "$a4bout" | grep -q 'INDETERMINADO.*wt-multi' && [ -d "$A4BROOT/wt-multi" ]; } \
  && ok "b3n2: sin gh/glab, el worktree sale INDETERMINADO y se conserva" || bad "b3n2: sin gh/glab, no salió INDETERMINADO o se borró; got: $a4bout"
grep -q 'worktrees pendientes' "$A4BREPO/.claude/memory/bitacora.md" 2>/dev/null && bad "b3n2: A-4 — escribió un pendiente FALSO para un veredicto INDETERMINADO" || ok "b3n2: A-4 — NO escribió pendiente para un veredicto indeterminado (no miente en la bitácora)"
rm -rf "$A4BROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3cs-msg) cerrar-slice: el mensaje es AYUDA (advierte + ARMA la traza), ya NO aborta (A2, unjordi 2026-10-21) =="
# El guard pasó de FRENO a RECORDATORIO para el squash-message; cerrar-slice (herramienta opt-in) se alinea:
# ya no aborta por el mensaje (traza/sustancia) — ADVIERTE y, si falta la traza, la ARMA (rama del forge/--branch,
# id del --id). Falla vs 52d2d8c (donde _err "falta la línea de traza Rama:" abortaba un mensaje sin traza).
CSMSG_SH="$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh"
CSMSG_BIN=$(mktemp -d "${TMPDIR:-/tmp}/csmsg.XXXXXX")
# glab FALSO por PATH: responde source_branch (para armar «Rama:») y target_branch=develop (para la base-check,
# que ya NO se mockea por env — MEDIO mock-env 2026-10-22). Mismo JSON sirve a _rama_del_mr y a _pr_base_branch.
printf '#!/usr/bin/env bash\necho %s\n' "'{\"source_branch\":\"feat/iva\",\"target_branch\":\"develop\"}'" > "$CSMSG_BIN/glab"; chmod +x "$CSMSG_BIN/glab"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CSMSG_BIN/gitleaks"; chmod +x "$CSMSG_BIN/gitleaks"   # escaneo de secretos → limpio (determinista)
# HERMETICIDAD (MEDIO claudio 2026-10-22): las pruebas de cerrar-slice corren en un TOY REPO en feat/x, NO en
# el repo donde corre la suite. El gitleaks gate, al no resolver el head como ref, cae a la rama ACTUAL; con
# feat/x (no develop/main/HEAD) escanea ${base}..HEAD y el stub la da limpia. En un checkout DETACHED (CI) la
# rama actual es 'HEAD' → cerrar-slice ABORTABA ("estás parado en 'HEAD'") y la suite pasaba solo en un worktree.
CSTOY="$(mktemp -d "${TMPDIR:-/tmp}/cstoy.XXXXXX")"
( git init -q --bare "$CSTOY/o.git"; git init -q "$CSTOY/r"; cd "$CSTOY/r"
  git config user.email t@t; git config user.name t
  git checkout -q -b develop; printf 'base\n' > base.txt; git add base.txt; git commit -qm base
  git remote add origin "$CSTOY/o.git"; git push -q origin develop
  git checkout -q -b feat/x; printf 'x\n' > x.md; git add x.md; git commit -qm x ) >/dev/null 2>&1   # solo documentación: no pide revisión
out_csm="$(cd "$CSTOY/r" && PATH="$CSMSG_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "corrige el IVA" --forge glab --dry-run 2>/dev/null)"
{ printf '%s' "$out_csm" | grep -q 'dry-run' && printf '%s' "$out_csm" | grep -q 'Rama: feat/iva' && printf '%s' "$out_csm" | grep -q 'MR: !7'; } \
  && ok "cerrar-slice: mensaje corto SIN traza → NO aborta; ARMA «Rama: feat/iva» (del forge) + «MR: !7» (del --id) y planea el merge" \
  || bad "cerrar-slice: abortó por el mensaje o no armó la traza; got: $out_csm"
out_csm2="$(cd "$CSTOY/r" && PATH="$CSMSG_BIN:$PATH" bash "$CSMSG_SH" --id 8 --message "corrige el calculo del IVA en las facturas del periodo fiscal vigente. Rama: fix/x, MR: !8" --forge glab --dry-run 2>/dev/null)"
{ printf '%s' "$out_csm2" | grep -q 'dry-run' && [ "$(printf '%s' "$out_csm2" | grep -o 'Rama:' | grep -c .)" = 1 ]; } \
  && ok "cerrar-slice: mensaje con traza propia → se respeta (no re-arma ni duplica Rama:)" \
  || bad "cerrar-slice: duplicó o perdió la traza propia; got: $out_csm2"
# (2026-10-22) ESCRITOR multi-rama: una rama CONTENEDORA (épica/integración) debe llevar un `Rama:` por CADA
# sub-rama contenida (tip ancestro de la fuente y NO de develop), no solo la contenedora — si no, las
# sub-ramas que entraron DENTRO quedan "vivas" para el barrido. FALLA contra el código viejo (solo la contenedora).
CSEP="$(mktemp -d "${TMPDIR:-/tmp}/csep.XXXXXX")"
( cd "$CSEP" && git init -q && git config user.email t@t && git config user.name t \
  && git checkout -q -b develop && echo base > base.txt && git add base.txt && git commit -qm base \
  && git checkout -q -b feat/a && echo a > a.md && git add a.md && git commit -qm a \
  && git checkout -q develop && git checkout -q -b feat/b && echo b > b.md && git add b.md && git commit -qm b \
  && git checkout -q develop && git checkout -q -b epic/afinado \
  && git merge -q --no-ff feat/a -m "merge a" && git merge -q --no-ff feat/b -m "merge b" \
  && git branch feat/ya-en-develop develop && git checkout -q -b feat/ajena develop && echo z > z.txt && git add z.txt && git commit -qm z && git checkout -q epic/afinado ) >/dev/null 2>&1
CSEPB="$(mktemp -d)"; printf '#!/usr/bin/env bash\nexit 0\n' > "$CSEPB/gitleaks"; chmod +x "$CSEPB/gitleaks"
# glab FALSO: solo target_branch=develop (SIN source_branch → _rama_del_mr cae al --branch epic/afinado). La
# base-check ya no se mockea por env (MEDIO mock-env 2026-10-22); antes este stub era `exit 1` + BASE_MOCK.
printf '#!/usr/bin/env bash\necho %s\n' "'{\"target_branch\":\"develop\"}'" > "$CSEPB/glab"; chmod +x "$CSEPB/glab"
csep_out="$(cd "$CSEP" && PATH="$CSEPB:$PATH" bash "$CSMSG_SH" --id 9 --message "integro la épica de afinado" --branch epic/afinado --forge glab --dry-run 2>/dev/null)"
{ printf '%s' "$csep_out" | grep -qF 'Rama: epic/afinado' && printf '%s' "$csep_out" | grep -qF 'Rama: feat/a' && printf '%s' "$csep_out" | grep -qF 'Rama: feat/b'; } \
  && ok "b3cs-msg (2026-10-22): una contenedora lleva un «Rama:» por CADA sub-rama contenida (épica → las 3, no solo la contenedora)" \
  || bad "b3cs-msg (2026-10-22): no nombró todas las sub-ramas contenidas; got: $(printf '%s' "$csep_out" | tr '\n' '|')"
{ printf '%s' "$csep_out" | grep -q 'correría' && ! printf '%s' "$csep_out" | grep -qE 'feat/(ya-en-develop|ajena)'; } \
  && ok "b3cs-msg: la traza no nombra ramas que ya estaban en develop ni las que la épica no contiene" || bad "b3cs-msg: la traza nombró una rama que no entra con este merge; got: $(printf '%s' "$csep_out" | tr '\n' '|')"
# #4-BAJO (R4 2026-10-23): una línea `Rama: a, b` (VARIAS ramas en una línea) YA presente NO debe duplicarse.
# El viejo _ya tomaba solo el 1er token CON su coma (`feat/a,`) → ni feat/a (quedaba `feat/a,`) ni feat/b se
# reconocían → ambas se RE-agregaban (traza duplicada). Ahora _ya parte por coma+espacio → las reconoce. FALLA
# vs el viejo (feat/a y feat/b aparecerían 2 veces).
csdup_out="$(cd "$CSEP" && PATH="$CSEPB:$PATH" bash "$CSMSG_SH" --id 9 --message "integro la épica de afinado con su traza. Rama: feat/a, feat/b" --branch epic/afinado --forge glab --dry-run 2>/dev/null)"
{ [ "$(printf '%s' "$csdup_out" | grep -oF 'feat/a' | grep -c .)" = 1 ] && [ "$(printf '%s' "$csdup_out" | grep -oF 'feat/b' | grep -c .)" = 1 ]; } \
  && ok "cerrar-slice #4-BAJO: línea «Rama: feat/a, feat/b» (multi-rama) ya presente → NO se duplica (cada rama una vez)" \
  || bad "cerrar-slice #4-BAJO: duplicó una rama de una línea «Rama: a, b»; got: $(printf '%s' "$csdup_out" | grep -i rama: | tr '\n' '|')"
# R5-7 (auditoría 2026-10-23, claudio): el regex de _ya `.*[Rr]ama:` casaba la "rama" DENTRO de «programa:»
# → tomaba su cola como ramas YA presentes y NO re-agregaba la traza real. Mensaje con «programa: feat/a» (sin
# un «Rama:» de verdad): el viejo creía feat/a ya presente y la OMITÍA; el nuevo (frontera de palabra) la AGREGA.
csprog_out="$(cd "$CSEP" && PATH="$CSEPB:$PATH" bash "$CSMSG_SH" --id 9 --message "integro la épica; ver el programa: feat/a" --branch epic/afinado --forge glab --dry-run 2>/dev/null)"
printf '%s' "$csprog_out" | grep -qF 'Rama: feat/a' \
  && ok "cerrar-slice R5-7: «programa: feat/a» NO se lee como «Rama:» → la traza real «Rama: feat/a» SÍ se agrega (frontera de palabra; falla vs el regex voraz viejo)" \
  || bad "cerrar-slice R5-7: «programa:» se tomó por «Rama:» y suprimió la traza de feat/a; got: $(printf '%s' "$csprog_out" | grep -i rama: | tr '\n' '|')"
rm -rf "$CSEP" "$CSEPB"
rm -rf "$CSMSG_BIN"
# (b3cs-base, C2 auditoría 2026-10-22) cerrar-slice SOLO integra a develop: resuelve la base del MR/PR y ABORTA
# si no es develop (un release develop→main es OTRO acto, SIN squash) o si no puede verificarla. FALLA contra
# 6ce9913 (que no consultaba la base → mergeaba a main aplastando la historia + borrando la rama).
CSB_BIN=$(mktemp -d "${TMPDIR:-/tmp}/csb.XXXXXX"); printf '#!/usr/bin/env bash\nexit 0\n' > "$CSB_BIN/gitleaks"; chmod +x "$CSB_BIN/gitleaks"
CSB_MSG="corrige el calculo del IVA en las facturas sumando el impuesto por linea. Rama: feat/x MR: !5"
# La base ya NO se mockea por env (MEDIO mock-env 2026-10-22): un gh FALSO por PATH devuelve el baseRefName
# deseado ($1); vacío = base irresoluble (gh sin salida) → el script ABORTA ("no pude verificar la base").
csb() {
  if [ -n "$1" ]; then printf '#!/usr/bin/env bash\ncase "$*" in *checks*) echo "[]" ;; *headRefName*) echo feat/x ;; *) echo %s ;; esac\n' "$1" > "$CSB_BIN/gh"
  else printf '#!/usr/bin/env bash\nexit 0\n' > "$CSB_BIN/gh"; fi
  chmod +x "$CSB_BIN/gh"
  ( cd "$CSTOY/r" && PATH="$CSB_BIN:$PATH" bash "$CSMSG_SH" --id 5 --message "$CSB_MSG" --forge gh --dry-run 2>&1 )
}
o="$(csb main)";    rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -qi 'RELEASE'; }        && ok "C2: cerrar-slice + base=main → ABORTA (release, no mergea con squash)" || bad "C2: cerrar-slice no abortó ante base=main; rc=$rc got: $o"
o="$(csb master)";  rc=$?; [ "$rc" -ne 0 ]                                                       && ok "C2: cerrar-slice + base=master → ABORTA (alias de release)" || bad "C2: cerrar-slice no abortó ante base=master; got: $o"
o="$(csb '')";      rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -qi 'verificar la base'; } && ok "C2: cerrar-slice + base IRRESOLUBLE → ABORTA (no mergea a ciegas)" || bad "C2: cerrar-slice no abortó ante base irresoluble; got: $o"
o="$(csb DevelopAna)"; rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q "apunta a 'DevelopAna'"; } && ok "C2: cerrar-slice + base=una mini → ABORTA (solo integra a develop)" || bad "C2: cerrar-slice no abortó ante base=DevelopAna; got: $o"
o="$(csb develop)"; rc=$?; { [ "$rc" -eq 0 ] && printf '%s' "$o" | grep -q 'dry-run'; }           && ok "C2 control: cerrar-slice + base=develop → PROCEDE (el único destino que integra)" || bad "C2 control: cerrar-slice abortó un merge legítimo a develop; got: $o"
# Un secreto en la ramita, o una prueba nueva sin su contraprueba citada, detienen el merge: el script llama a los dos filtros.
printf '#!/usr/bin/env bash\necho "Finding: api-key"; exit 1\n' > "$CSB_BIN/gitleaks"
o="$(csb develop)"; rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'posible SECRETO' && ! printf '%s' "$o" | grep -q 'correría'; } && ok "cerrar-slice: gitleaks encuentra un secreto → no integra" || bad "cerrar-slice: integró con un secreto detectado; rc=$rc got: $o"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CSB_BIN/gitleaks"
( cd "$CSTOY/r" && mkdir -p tests && echo 'exit 0' > tests/test-nuevo.sh && git add tests && git commit -qm prueba ) >/dev/null 2>&1
o="$(csb develop)"; rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'no trae su contraprueba' && ! printf '%s' "$o" | grep -q 'correría'; } && ok "cerrar-slice: prueba nueva sin contraprueba citada → no integra" || bad "cerrar-slice: integró una prueba nueva sin contraprueba; rc=$rc got: $o"
git -C "$CSTOY/r" reset -q --hard HEAD~1 >/dev/null 2>&1
# Un id o un repo que no son literales no llegan al foro.
for _c in '#5||--id debe ser un ENTERO' '5|org/$REPO|sin expandir'; do
  IFS='|' read -r _i _r _esp <<<"$_c"
  o="$(cd "$CSTOY/r" && PATH="$CSB_BIN:$PATH" bash "$CSMSG_SH" --id "$_i" --repo "$_r" --message "$CSB_MSG" --forge gh --dry-run 2>&1)"; rc=$?
  { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -qF -- "$_esp"; } && ok "cerrar-slice: --id '$_i' --repo '$_r' → se detiene y dice por qué" || bad "cerrar-slice: aceptó --id '$_i' --repo '$_r'; rc=$rc got: $o"
done
rm -rf "$CSB_BIN"
# (b3cs-mini) El dueño de una mini Develop<Usuario> la integra a develop y su mini SIGUE existiendo; una ramita se
# borra al integrarse. Se mira el comando que el script arma (dry-run), en los dos foros. El forge falso responde
# la rama de origen de $1; quien manda es esa, no la de --branch.
CSMI_BIN="$(mktemp -d "${TMPDIR:-/tmp}/csmi.XXXXXX")"; printf '#!/usr/bin/env bash\nexit 0\n' > "$CSMI_BIN/gitleaks"
cat > "$CSMI_BIN/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *baseRefName*) echo develop ;; *headRefName*) printf '%s\n' "$CSMI_RAMA" ;; *checks*) echo '[]' ;; esac
STUB
cat > "$CSMI_BIN/glab" <<'STUB'
#!/usr/bin/env bash
printf '{"source_branch":"%s","target_branch":"develop"}\n' "$CSMI_RAMA"
STUB
chmod +x "$CSMI_BIN"/*
CSMI_MSG="integro el slice con su cambio neto y su porque para la trazabilidad del squash en develop"
csmi() { local f="$1" r="$2"; shift 2   # forge · rama según el forge · args extra → el comando de merge que arma
  ( cd "$CSTOY/r" && CSMI_RAMA="$r" PATH="$CSMI_BIN:$PATH" bash "$CSMSG_SH" --id 5 --message "$CSMI_MSG" --forge "$f" --dry-run "$@" 2>/dev/null ) | tr -s '[:space:]' ' '; }
for _f in gh:--delete-branch glab:--remove-source-branch; do
  _fo="${_f%%:*}"; _fl="${_f#*:}"
  o="$(csmi "$_fo" feat/x --branch feat/x)"
  case "$o" in *" merge 5 "*"$_fl"*) ok "cerrar-slice ($_fo): una ramita → el merge lleva $_fl" ;; *) bad "cerrar-slice ($_fo): una ramita perdió $_fl; got: $o" ;; esac
  case "$o" in *" merge 5 "*"--squash "*) ok "cerrar-slice ($_fo): el merge a develop va con --squash" ;; *) bad "cerrar-slice ($_fo): el merge a develop no lleva --squash; got: $o" ;; esac
  o="$(csmi "$_fo" DevelopAna --branch feat/x)"
  case "$o" in *"$_fl"*) bad "cerrar-slice ($_fo): el merge BORRARÍA la mini DevelopAna; got: $o" ;; *" merge 5 "*) ok "cerrar-slice ($_fo): la mini DevelopAna → el merge va sin $_fl" ;; *) bad "cerrar-slice ($_fo): no armó el merge de la mini; got: $o" ;; esac
done
# --abrir en GitLab: el flag queda grabado en el MR, así que tampoco puede ir con una mini.
csab() { ( cd "$CSTOY/r" && CSMI_RAMA="$1" PATH="$CSMI_BIN:$PATH" bash "$CSMSG_SH" --abrir --branch "$1" --forge glab --dry-run 2>&1 ) | grep 'mr create'; }
o="$(csab feat/x)"; case "$o" in *--remove-source-branch*) ok "cerrar-slice --abrir (glab): una ramita → el MR nace con --remove-source-branch" ;; *) bad "cerrar-slice --abrir: una ramita perdió el borrado; got: $o" ;; esac
o="$(csab DevelopAna)"; case "$o" in *--remove-source-branch*) bad "cerrar-slice --abrir: el MR de la mini nace marcado para borrarla; got: $o" ;; *"mr create"*) ok "cerrar-slice --abrir (glab): la mini DevelopAna → el MR nace sin --remove-source-branch" ;; *) bad "cerrar-slice --abrir: no armó el MR de la mini; got: $o" ;; esac
# Cuándo entra el merge: sin bandera, en el instante; con --auto-merge, encolado. glab encola por su cuenta si no se le
# dice lo contrario; gh no.
for _c in 'glab||--auto-merge=false' 'glab|--auto-merge|--auto-merge' 'gh|--auto-merge|--auto'; do
  IFS='|' read -r _fo _fl _esp <<<"$_c"
  o="$(csmi "$_fo" feat/x --branch feat/x $_fl) "
  case "$o" in *" merge 5 "*" $_esp "*) ok "cerrar-slice ($_fo) con '${_fl:-sin bandera}' → el merge lleva $_esp" ;; *) bad "cerrar-slice ($_fo) con '${_fl:-sin bandera}': el merge no lleva $_esp; got: $o" ;; esac
done
o="$(csmi gh feat/x --branch feat/x)"
case "$o" in *--auto*) bad "cerrar-slice (gh) sin bandera: encoló; got: $o" ;; *" merge 5 "*) ok "cerrar-slice (gh) sin bandera → merge en el instante" ;; *) bad "cerrar-slice (gh) sin bandera: no armó el merge; got: $o" ;; esac
rm -rf "$CSMI_BIN"

# (b3cs-clon) con --repo <slug>, el forge y el gate de gitleaks se deciden DESDE el clon local de ESE slug,
# no del cwd (que puede ser otro repo/forge). Dos repos HERMANOS: el cwd en un forge, el --repo resuelto al
# clon del otro. El comando de merge impreso debe nombrar el forge del CLON del slug, no el del cwd (desde un
# cwd gitlab + --repo github → gh; inverso → glab).
CSFC="$(mktemp -d "${TMPDIR:-/tmp}/csfc.XXXXXX")"
CSFC_BIN="$(mktemp -d "${TMPDIR:-/tmp}/csfcbin.XXXXXX")"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CSFC_BIN/gitleaks"; chmod +x "$CSFC_BIN/gitleaks"
# gh FALSO: baseRefName=develop (base-check) y headRefName VACÍO — así el gate de gitleaks no resuelve rama del
# forge y cae a base..HEAD de la rama actual (sin `git fetch` a la URL del origin, que colgaría offline).
printf '#!/usr/bin/env bash\ncase "$*" in "auth token"*) exit 1 ;; *baseRefName*) echo develop ;; *checks*) echo "[]" ;; esac\n' > "$CSFC_BIN/gh"; chmod +x "$CSFC_BIN/gh"
# glab FALSO: target_branch=develop (base-check); SIN source_branch → rama del forge vacía (mismo motivo).
printf '#!/usr/bin/env bash\necho %s\n' "'{\"target_branch\":\"develop\"}'" > "$CSFC_BIN/glab"; chmod +x "$CSFC_BIN/glab"
# dos repos hermanos bajo $CSFC: uno con origin github (slug org/bar-gh), otro con origin gitlab (slug org/foo-gl).
# Quedan parados en una ramita (no develop/HEAD) para que el gate escanee base..HEAD sin tocar red.
_mk_clon() {  # $1=dir  $2=url-origin
  git init -q "$CSFC/$1"; ( cd "$CSFC/$1"; git config user.email t@t; git config user.name t
    git checkout -q -b develop; echo base > base.txt; git add base.txt; git commit -qm base
    git remote add origin "$2"
    git checkout -q -b feat/slice; echo s > s.md; git add s.md; git commit -qm s ) >/dev/null 2>&1
}
_mk_clon bar-gh 'https://github.com/org/bar-gh.git'
_mk_clon foo-gl 'git@gitlab.com:org/foo-gl.git'
CSFC_MSG="integro el slice con su cambio neto y su porque para la trazabilidad del squash en develop"
# Caso A: cwd en el repo GITLAB, --repo = slug de GITHUB → el forge sale del clon github → gh pr merge.
csfc_a="$(cd "$CSFC/foo-gl" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "$CSFC_MSG" --repo org/bar-gh --dry-run 2>/dev/null)"
{ printf '%s' "$csfc_a" | grep -q 'dry-run' && printf '%s' "$csfc_a" | grep -qE 'gh[[:space:]]+pr[[:space:]]+merge' && printf '%s' "$csfc_a" | grep -qE -- '-R[[:space:]]+org/bar-gh' && ! printf '%s' "$csfc_a" | grep -qE 'glab[[:space:]]+mr[[:space:]]+merge'; } \
  && ok "b3cs-clon: cwd gitlab + --repo github → el forge se decide desde el CLON (gh pr merge -R org/bar-gh), no del cwd" \
  || bad "b3cs-clon: no decidió gh desde el clon github; got: $(printf '%s' "$csfc_a" | tr '\n' '|')"
# Caso B (inverso): cwd en el repo GITHUB, --repo = slug de GITLAB → glab mr merge.
csfc_b="$(cd "$CSFC/bar-gh" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 8 --message "$CSFC_MSG" --repo org/foo-gl --dry-run 2>/dev/null)"
{ printf '%s' "$csfc_b" | grep -q 'dry-run' && printf '%s' "$csfc_b" | grep -qE 'glab[[:space:]]+mr[[:space:]]+merge' && printf '%s' "$csfc_b" | grep -qE -- '-R[[:space:]]+org/foo-gl' && ! printf '%s' "$csfc_b" | grep -qE 'gh[[:space:]]+pr[[:space:]]+merge'; } \
  && ok "b3cs-clon: cwd github + --repo gitlab → el forge se decide desde el CLON (glab mr merge -R org/foo-gl), no del cwd" \
  || bad "b3cs-clon: no decidió glab desde el clon gitlab; got: $(printf '%s' "$csfc_b" | tr '\n' '|')"
# Sin --repo ni --forge, y con las dos CLIs instaladas: manda el host del origin; uno desconocido no se adivina.
_mk_clon propio 'ssh://git@foro.empresa.mx:2222/mx/foo.git'; sed '1a\
[ "$1 $2 $3 $5" != "config get token foro.empresa.mx" ] || { echo tok; exit; }; [ "$1" != config ] || exit 0' "$CSFC_BIN/glab" > "$CSFC_BIN/x"; cat "$CSFC_BIN/x" > "$CSFC_BIN/glab"     # glab solo tiene sesión en ese host
_mk_clon raro 'https://bitbucket.org/x/y.git'
for _c in 'bar-gh|gh pr merge 7|github.com' 'propio|glab mr merge 7|un GitLab propio que no lleva gitlab en el nombre'; do
  IFS='|' read -r _d _esp _q <<<"$_c"
  o="$( ( cd "$CSFC/$_d" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "$CSFC_MSG" --dry-run 2>/dev/null ) | tr -s '[:space:]' ' ')"
  case "$o" in *" $_esp "*) ok "cerrar-slice: sin --forge, origin en $_q → $_esp" ;; *) bad "cerrar-slice: sin --forge, origin en $_q no llevó a '$_esp'; got: $o" ;; esac
done
o="$(cd "$CSFC/raro" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "$CSFC_MSG" --dry-run 2>&1)"; rc=$?
{ [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'glab auth login --hostname bitbucket.org.*--forge glab|gh' && printf '%s' "$o" | grep -q 'gitleaks limpio' && ! printf '%s' "$o" | grep -q 'correría'; } \
  && ok "cerrar-slice: sin --forge, host desconocido → comprueba lo que puede con git, no integra y dice cómo entrar" || bad "cerrar-slice: adivinó un forge para un host desconocido; rc=$rc got: $o"
rm -rf "$CSFC" "$CSFC_BIN"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3o) bz_resolver_base: M-2 — con VARIAS Develop* locales y HEAD en ninguna, NO se adivina (cae a develop + avisa) =="
M2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2.XXXXXX")"; M2REPO="$M2ROOT/repo"; mkdir -p "$M2REPO"
git -C "$M2REPO" init -q >/dev/null 2>&1
git -C "$M2REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$M2REPO" config user.email t@t >/dev/null 2>&1; git -C "$M2REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M2REPO/a.txt"; git -C "$M2REPO" add a.txt >/dev/null 2>&1; git -C "$M2REPO" commit -qm base >/dev/null 2>&1
git -C "$M2REPO" branch DevelopAna >/dev/null 2>&1
git -C "$M2REPO" branch DevelopUnjordi >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
m2base="$(bz_resolver_base "$M2REPO")"; m2aviso="$(bz_aviso_base "$M2REPO")"
[ "$m2base" = "develop" ] && ok "b3o: M-2 — con 2 mini-develop y HEAD en ninguna → cae a develop (no adivina)" || bad "b3o: M-2 — no cayó a develop; got: $m2base"
printf '%s' "$m2aviso" | grep -q 'no se adivina' && ok "b3o: M-2 — deja el aviso de ambigüedad (bz_aviso_base)" || bad "b3o: M-2 — no avisó la ambigüedad; got: $m2aviso"
m2out="$(cd "$M2REPO" && bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$m2out" | grep -q 'aviso:.*no se adivina' && ok "b3o: M-2 — limpiar.sh ramas también imprime el aviso" || bad "b3o: M-2 — limpiar.sh ramas no propagó el aviso; got: $m2out"
rm -rf "$M2ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3o2) FIX-3 / C-3: base IRRESOLUBLE — bz_resolver_base nunca devuelve cadena VACÍA, y sin base los barredores ABORTAN (PÉRDIDA DE DATOS) =="
# C-3: en el fallback (3) el `|| echo main` se ligaba al PIPELINE, y
# el pipeline termina en `sed`, que sale 0 con salida VACÍA cuando `symbolic-ref -q` no encontró origin/HEAD
# → el `echo main` NUNCA corría → base="". Con base vacía TODAS las señales de integración fallan MUDAS
# (is-ancestor contra "", log de "", git cherry de "") y cualquier rama con la remota `gone` cae a la señal
# (b) → se declara "integrada" → `git branch -D` sobre trabajo jamás integrado, en segundo plano y sin
# pedirlo. Sin cobertura hasta hoy: los cuatro tests de base (b3d/b3o) siembran SIEMPRE `develop` o
# `Develop*`, así que la rama (3) del fallback nunca se ejercitaba — "el fixture solo siembra lo que ya
# sabes". Condición nada exótica: `origin/HEAD` lo escribe `git clone`; un `git init` + `remote add`, un
# `remote remove/add`, o un clon cuyo default es master/trunk quedan sin él.
C3RAMA_BASE=main   # la rama por defecto del fixture (en variable: este archivo NO escribe el literal del
                   # push a una rama base, para no disparar git-branch-guard sobre el propio test)
C3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c3b.XXXXXX")"; C3BARE="$C3ROOT/remote.git"; C3REPO="$C3ROOT/repo"
git init -q --bare "$C3BARE" >/dev/null 2>&1
git init -q "$C3REPO" >/dev/null 2>&1
git -C "$C3REPO" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1   # SIN develop y SIN Develop* locales
git -C "$C3REPO" config user.email t@t >/dev/null 2>&1; git -C "$C3REPO" config user.name tester >/dev/null 2>&1
git -C "$C3REPO" remote add origin "$C3BARE" >/dev/null 2>&1          # remote add (no clone) → SIN origin/HEAD
printf 'base\n' > "$C3REPO/base.txt"; git -C "$C3REPO" add base.txt >/dev/null 2>&1; git -C "$C3REPO" commit -qm base >/dev/null 2>&1
git -C "$C3REPO" push -q -u origin "$C3RAMA_BASE" >/dev/null 2>&1
# feat/valioso: TRABAJO IRREMPLAZABLE, jamás integrado, pusheado y con su remota borrada después (el
# gatillo de la señal (b)) — exactamente la población B del dictamen: trabajo represado, NO residuo.
git -C "$C3REPO" checkout -q -b feat/valioso "$C3RAMA_BASE" >/dev/null 2>&1
printf 'TRABAJO IRREMPLAZABLE\n' > "$C3REPO/valioso.txt"; git -C "$C3REPO" add valioso.txt >/dev/null 2>&1
git -C "$C3REPO" commit -qm "trabajo que nadie integro nunca" >/dev/null 2>&1
git -C "$C3REPO" push -q -u origin feat/valioso >/dev/null 2>&1
git -C "$C3REPO" push -q origin --delete feat/valioso >/dev/null 2>&1
git -C "$C3REPO" checkout -q "$C3RAMA_BASE" >/dev/null 2>&1
# teeth: la condición de C-3 está REPRODUCIDA (sin develop, sin Develop*, sin origin/HEAD)
! git -C "$C3REPO" rev-parse --verify -q refs/heads/develop >/dev/null 2>&1 \
  && ok "b3o2(teeth): el fixture NO tiene develop local (condición del fallback (3))" || bad "b3o2(teeth): había develop, el fallback no se ejercita"
! git -C "$C3REPO" symbolic-ref -q refs/remotes/origin/HEAD >/dev/null 2>&1 \
  && ok "b3o2(teeth): el fixture NO tiene origin/HEAD (condición exacta de C-3)" || bad "b3o2(teeth): había origin/HEAD, el fallback no se ejercita"
( . "$HOOKS/ramas-zombie.sh"
  c3base="$(bz_resolver_base "$C3REPO")"
  [ "$c3base" = "$C3RAMA_BASE" ] \
    && ok "FIX-3: sin develop y sin origin/HEAD → la base cae al último fallback (el fallback DISPARA)" \
    || bad "FIX-3: base irresoluble devolvió '$c3base' (vacía = C-3 vivo: toda señal falla muda y (b) borra trabajo)"
  # con la base bien resuelta, la rama con trabajo propio se CONSERVA (cherry marca '+' contra la base)
  bz_es_zombie "$C3REPO" feat/valioso "$c3base" \
    && bad "FIX-3: feat/valioso (trabajo jamás integrado) se declaró ZOMBIE — PÉRDIDA DE DATOS" \
    || ok "FIX-3: feat/valioso se CONSERVA (trabajo propio no integrado, razón=$BZ_RAZON)"
)
# el barredor completo, en dry-run: no debe nombrar feat/valioso como borrable
c3out="$(cd "$C3REPO" && bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$c3out" | grep -q 'integrada → borraría: feat/valioso' \
  && bad "FIX-3: limpiar-ramas propone borrar feat/valioso — en modo real sería branch -D; got: $c3out" \
  || ok "FIX-3: limpiar-ramas NO propone borrar feat/valioso"
printf '%s' "$c3out" | grep -q "Base: $C3RAMA_BASE\." \
  && ok "FIX-3: el resumen reporta la base resuelta (antes: 'Base: .' — la base vacía era visible y nadie la leía)" \
  || bad "FIX-3: el resumen no reporta la base resuelta; got: $c3out"
# CORRIDA REAL (no dry-run): el trabajo sigue ahí. Es el aserto que de verdad mide la pérdida de datos.
( cd "$C3REPO" && bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
git -C "$C3REPO" rev-parse --verify -q refs/heads/feat/valioso >/dev/null 2>&1 \
  && ok "FIX-3: tras el barrido REAL, feat/valioso sigue existiendo (el trabajo no se perdió)" \
  || bad "FIX-3: el barrido REAL BORRÓ feat/valioso — pérdida de datos confirmada"
# ── Candado 2: base que NO RESUELVE ⇒ ABORTAR, nunca barrer. Ninguna señal de integración es evaluable
#    sin base, así que barrer con base irresoluble jamás puede ser correcto, venga el vacío de donde venga.
c3rc=0
c3abort="$(cd "$C3REPO" && CLAUDE_INTEGRACION_BASE=rama-que-no-existe bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)" || c3rc=$?
[ "$c3rc" -ne 0 ] \
  && ok "FIX-3: base que no resuelve → limpiar-ramas ABORTA con rc≠0 (rc=$c3rc)" \
  || bad "FIX-3: base que no resuelve → limpiar-ramas corrió igual (rc=0) y evaluó con una base fantasma"
printf '%s' "$c3abort" | grep -qi 'irresoluble' \
  && ok "FIX-3: el aborto DICE por qué (base irresoluble), no muere mudo" \
  || bad "FIX-3: abortó sin explicar; got: $c3abort"
printf '%s' "$c3abort" | grep -q 'borraría\|borrada:' \
  && bad "FIX-3: con base irresoluble llegó a proponer/ejecutar borrados" \
  || ok "FIX-3: con base irresoluble NO evaluó ni borró ninguna rama"
git -C "$C3REPO" rev-parse --verify -q refs/heads/feat/valioso >/dev/null 2>&1 \
  && ok "FIX-3: tras el aborto, feat/valioso intacto" || bad "FIX-3: el aborto igual se llevó feat/valioso"
# el gemelo estructural: limpiar-worktrees comparte la lib y debe abortar igual
c3wrc=0
c3wout="$(cd "$C3REPO" && CLAUDE_INTEGRACION_BASE=rama-que-no-existe bash "$HOOKS/limpiar.sh" worktrees 2>&1)" || c3wrc=$?
{ [ "$c3wrc" -ne 0 ] && printf '%s' "$c3wout" | grep -qi 'irresoluble'; } \
  && ok "FIX-3: limpiar-worktrees ABORTA igual con base irresoluble (gemelos estructurales)" \
  || bad "FIX-3: limpiar-worktrees NO abortó con base irresoluble (rc=$c3wrc); got: $c3wout"
# ── CONTROL de la otra dirección (media prueba si falta): con base RESOLUBLE, los barredores SIGUEN
#    corriendo y barriendo lo que sí es residuo. Un candado que aborta siempre "pasaría" los asertos de arriba.
git -C "$C3REPO" checkout -q -b feat/hecha "$C3RAMA_BASE" >/dev/null 2>&1
printf 'x\n' > "$C3REPO/f.txt"; git -C "$C3REPO" add f.txt >/dev/null 2>&1; git -C "$C3REPO" commit -qm hecha >/dev/null 2>&1
git -C "$C3REPO" push -q -u origin feat/hecha >/dev/null 2>&1
git -C "$C3REPO" checkout -q "$C3RAMA_BASE" >/dev/null 2>&1
git -C "$C3REPO" merge --squash feat/hecha >/dev/null 2>&1; git -C "$C3REPO" commit -qm "squash de feat/hecha" >/dev/null 2>&1
git -C "$C3REPO" push -q origin --delete feat/hecha >/dev/null 2>&1
c3ok=0
c3okout="$(cd "$C3REPO" && bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)" || c3ok=$?
[ "$c3ok" -eq 0 ] && ok "FIX-3 control: con base RESOLUBLE el barredor NO aborta" || bad "FIX-3 control: abortó con una base perfectamente resoluble (rc=$c3ok)"
! git -C "$C3REPO" rev-parse --verify -q refs/heads/feat/hecha >/dev/null 2>&1 \
  && ok "FIX-3 control: y SÍ barre el residuo genuino (feat/hecha, squash-integrada)" \
  || bad "FIX-3 control: el candado dejó de barrer residuo real; got: $c3okout"
rm -rf "$C3ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3p) limpiar-worktrees: M-4 — un worktree PRUNABLE (directorio ya borrado) no se reporta 'vivo' ni retiene su rama =="
M4ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m4.XXXXXX")"; M4REPO="$M4ROOT/repo"; mkdir -p "$M4REPO"
git -C "$M4REPO" init -q >/dev/null 2>&1
git -C "$M4REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$M4REPO" config user.email t@t >/dev/null 2>&1; git -C "$M4REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M4REPO/a.txt"; git -C "$M4REPO" add a.txt >/dev/null 2>&1; git -C "$M4REPO" commit -qm base >/dev/null 2>&1
git -C "$M4REPO" checkout -q -b feat/p develop >/dev/null 2>&1
printf 'p\n' > "$M4REPO/p.txt"; git -C "$M4REPO" add p.txt >/dev/null 2>&1; git -C "$M4REPO" commit -qm p >/dev/null 2>&1
git -C "$M4REPO" checkout -q develop >/dev/null 2>&1
git -C "$M4REPO" worktree add -q "$M4ROOT/wt-p" feat/p >/dev/null 2>&1
git -C "$M4REPO" worktree list --porcelain 2>/dev/null | grep -q 'wt-p' && ok "b3p(teeth): el worktree wt-p quedó registrado" || bad "b3p(teeth): test mal armado, no hay worktree"
rm -rf "$M4ROOT/wt-p"
m4out="$(cd "$M4REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$m4out" | grep -q 'wt-p' && bad "b3p: M-4 REGRESIÓN — el worktree prunable sigue apareciendo en el reporte (no se podó antes de listar); got: $m4out" || ok "b3p: M-4 — el worktree prunable ya NO aparece (se podó antes de listar)"
git -C "$M4REPO" worktree list --porcelain 2>/dev/null | grep -q 'wt-p' && bad "b3p: M-4 — el registro del worktree prunable NO se limpió" || ok "b3p: M-4 — el registro del worktree prunable se limpió (git worktree prune)"
rm -rf "$M4ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3q) limpiar-worktrees: M-6 — el worktree PRINCIPAL se detecta por la lista de git (no por el cwd de quien corre el script) =="
M6ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m6.XXXXXX")"; M6REPO="$M6ROOT/repo"; mkdir -p "$M6REPO"
git -C "$M6REPO" init -q >/dev/null 2>&1
git -C "$M6REPO" symbolic-ref HEAD refs/heads/feat/main-work >/dev/null 2>&1
git -C "$M6REPO" config user.email t@t >/dev/null 2>&1; git -C "$M6REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M6REPO/a.txt"; git -C "$M6REPO" add a.txt >/dev/null 2>&1; git -C "$M6REPO" commit -qm base >/dev/null 2>&1
git -C "$M6REPO" branch develop >/dev/null 2>&1
git -C "$M6REPO" branch feat/q develop >/dev/null 2>&1
git -C "$M6REPO" worktree add -q "$M6ROOT/wt-q" feat/q >/dev/null 2>&1
git -C "$M6REPO" merge-base --is-ancestor feat/main-work develop 2>/dev/null && ok "b3q(teeth): feat/main-work (rama del worktree PRINCIPAL) ES ancestro de develop (zombie real por contenido)" || bad "b3q(teeth): test mal armado"
# el path REAL (resuelto por git, p. ej. con /private en macOS) puede diferir del literal de $M6REPO
# (mktemp bajo $TMPDIR sin resolver symlinks) — comparar contra el que GIT reporta, no el crudo.
M6REPO_REAL="$(git -C "$M6REPO" rev-parse --show-toplevel)"
m6out="$(cd "$M6ROOT/wt-q" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$m6out" | grep -qF "zombie: $M6REPO_REAL (" && bad "b3q: M-6 REGRESIÓN — el worktree PRINCIPAL se propuso como zombie corriendo desde uno enlazado; got: $m6out" || ok "b3q: M-6 — el worktree principal NO se propone como zombie (protegido pese a correr desde otro worktree)"
rm -rf "$M6ROOT"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3r) limpiar-worktrees: M-3 — un worktree en HEAD DETACHED se NOMBRA (antes: invisible, ni zombie ni vivo, se acumulaba para siempre) =="
M3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-m3.XXXXXX")"; M3REPO="$M3ROOT/repo"; mkdir -p "$M3REPO"
git -C "$M3REPO" init -q >/dev/null 2>&1
git -C "$M3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$M3REPO" config user.email t@t >/dev/null 2>&1; git -C "$M3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$M3REPO/a.txt"; git -C "$M3REPO" add a.txt >/dev/null 2>&1; git -C "$M3REPO" commit -qm base >/dev/null 2>&1
M3SHA="$(git -C "$M3REPO" rev-parse develop)"
git -C "$M3REPO" worktree add -q --detach "$M3ROOT/wt-det" "$M3SHA" >/dev/null 2>&1
git -C "$M3REPO" worktree list --porcelain 2>/dev/null | grep -q '^detached$' && ok "b3r(teeth): el worktree quedó en HEAD detached (sin línea 'branch')" || bad "b3r(teeth): test mal armado"
m3out="$(cd "$M3REPO" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"
printf '%s' "$m3out" | grep -q 'DETACHED.*wt-det' && ok "b3r: M-3 — el worktree detached se NOMBRA explícitamente en el reporte" || bad "b3r: M-3 — el worktree detached sigue invisible; got: $m3out"
rm -rf "$M3ROOT"

# ─────────────────────────────────────────────────────────────────────────────
# (b3f) delegacion-reporte y (b3i) recordar-orquestar: retirados; su regla vive en la norma «Delegar a
# agentes» de brain/norms/global-claude-md.md (ver MANIFEST, tier retirado).

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b5) compactación: rehidratar-hilo (inyecta + gate de staleness) =="
# rehidratar-hilo (SessionStart): con hilo → inyecta additionalContext; sin/vacío → silencio
RHROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rh.XXXXXX")"
mkdir -p "$RHROOT/.claude/memory"
rh() { printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHROOT" bash "$HOOKS/rehidratar-hilo.sh"; }
# (2026-10-22, decisión unjordi) rehidratar YA NO exige estado-proyecto.md: la señal de "usa el sistema"
# es `.claude/`. Carpeta con `.claude/` y SIN hilo → en resume emite la orden reconstruir-contexto Y SIEMBRA
# estado-proyecto.md (no existía). FALLA contra el código viejo (gateaba por estado-proyecto.md → callaba y
# no creaba nada).
rh_nohilo="$(rh)"
printf '%s' "$rh_nohilo" | grep -q 'reconstruir-contexto' \
  && ok "rehidratar-hilo (2026-10-22): .claude/ + sin hilo + resume → emite la orden reconstruir-contexto (systemMessage; ya no exige estado-proyecto.md)" \
  || bad "rehidratar-hilo (2026-10-22): no emitió la orden en una carpeta con .claude/ sin hilo; got: $rh_nohilo"
[ -f "$RHROOT/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo (2026-10-22): SEMBRÓ estado-proyecto.md porque la carpeta tiene .claude/ y faltaba" \
  || bad "rehidratar-hilo (2026-10-22): no creó estado-proyecto.md pese a tener .claude/"
# control de la DECISIÓN (1): una carpeta AJENA (sin `.claude/`) → silencio y NO se siembra nada
RHAJENA="$(mktemp -d "${TMPDIR:-/tmp}/brain-rha.XXXXXX")"
rhajena="$(printf '%s' '{"source":"compact","transcript_path":"/tmp/t.jsonl"}' | CLAUDE_PROJECT_DIR="$RHAJENA" bash "$HOOKS/rehidratar-hilo.sh")"
is_silent "$rhajena" && ok "rehidratar-hilo (2026-10-22): carpeta SIN .claude/ (ajena) → silencio aun en compact" || bad "rehidratar-hilo: una carpeta ajena no calló; got: $rhajena"
[ ! -f "$RHAJENA/.claude/memory/estado-proyecto.md" ] && ok "rehidratar-hilo (2026-10-22): NO siembra estado-proyecto.md en una carpeta sin .claude/ (decisión 1)" || bad "rehidratar-hilo: sembró estado-proyecto en una carpeta ajena"
rm -rf "$RHAJENA"
# control del BUG (claudio 2026-10-22): el `.claude/` de CONFIG de Claude Code NO es un proyecto. Con
# ROOT==$HOME (sesión abierta en el home) y $HOME/.claude existente, el hook NO debe sembrar estado-proyecto.md
# ahí (contaminaría la config). Falla contra el código previo (9c1b1a8, sin la exclusión).
RHCFG="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhcfg.XXXXXX")"; mkdir -p "$RHCFG/.claude/memory"
printf '%s' '{"source":"resume"}' | HOME="$RHCFG" CLAUDE_PROJECT_DIR="$RHCFG" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ ! -f "$RHCFG/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: ROOT==\$HOME (config de Claude Code, no proyecto) → NO siembra estado-proyecto.md" \
  || bad "rehidratar-hilo: sembró estado-proyecto.md en ~/.claude (config dir) — BUG claudio 2026-10-22"
# y el caso CLAUDE_CONFIG_DIR: ROOT/.claude ES el config dir → tampoco siembra
RHCFG2="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhcfg2.XXXXXX")"; mkdir -p "$RHCFG2/proj/.claude/memory"
printf '%s' '{"source":"resume"}' | CLAUDE_CONFIG_DIR="$RHCFG2/proj/.claude" CLAUDE_PROJECT_DIR="$RHCFG2/proj" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ ! -f "$RHCFG2/proj/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: ROOT/.claude == \$CLAUDE_CONFIG_DIR → NO siembra (no es un proyecto)" \
  || bad "rehidratar-hilo: sembró en un ROOT/.claude que es el CLAUDE_CONFIG_DIR"
rm -rf "$RHCFG" "$RHCFG2"
# DECISIÓN unjordi 2026-10-22 (punto 3): un `.claude/` con SOLO settings.local.json NO es un proyecto
# (Claude Code lo crea al aceptar un permiso en cualquier carpeta) → NO usa el sistema ni siembra.
RHSL="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhsl.XXXXXX")"; mkdir -p "$RHSL/.claude"
printf '{}\n' > "$RHSL/.claude/settings.local.json"
printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHSL" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ ! -f "$RHSL/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: .claude/ con SOLO settings.local.json → NO es proyecto, NO siembra (decisión unjordi p3)" \
  || bad "rehidratar-hilo: sembró en un .claude/ que solo tiene settings.local.json"
# la otra dirección: un `.claude/` con algo MÁS (CLAUDE.md) SÍ es proyecto → siembra
printf '# proyecto\n' > "$RHSL/.claude/CLAUDE.md"
printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHSL" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ -f "$RHSL/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: .claude/ con CLAUDE.md (algo más que el json) → ES proyecto → siembra" \
  || bad "rehidratar-hilo: no sembró en un .claude/ con contenido de proyecto"
rm -rf "$RHSL"
# hilo VACÍO (archivo existe pero sin contenido) = tratado como sin-hilo: NO reinyecta un hilo vacío como contenido
: > "$RHROOT/.claude/memory/hilo-mental-actual.md"
printf '%s' "$(rh)" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null | grep -q 'HILO MENTAL ACTUAL' \
  && bad "rehidratar-hilo: un hilo VACÍO no debe reinyectarse como contenido" \
  || ok "rehidratar-hilo: hilo vacío = sin-hilo → NO reinyecta el encabezado del hilo (solo la orden/silencio)"
printf '# Hilo mental actual\n## En qué estamos AHORA\nMARCA_HILO_XYZ\n' > "$RHROOT/.claude/memory/hilo-mental-actual.md"
rhout="$(rh)"
printf '%s' "$rhout" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"' >/dev/null 2>&1 \
  && ok "rehidratar-hilo: emite hookSpecificOutput SessionStart válido" || bad "rehidratar-hilo: JSON SessionStart inválido; got: $rhout"
printf '%s' "$rhout" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'MARCA_HILO_XYZ' \
  && ok "rehidratar-hilo: el cuerpo del hilo viaja en additionalContext" || bad "rehidratar-hilo: no encontré el cuerpo del hilo"

# staleness (A): hilo FRESCO → encabezado normal
printf '# Hilo mental actual\n> Última actualización: 2026-07-13 · rama %s\nMARCA_FRESCO\n' \
  "$(git -C "$RHROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo sinrepo)" \
  > "$RHROOT/.claude/memory/hilo-mental-actual.md"
printf '%s' "$(rh)" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'HILO MENTAL ACTUAL' \
  && ok "rehidratar-hilo: hilo fresco → encabezado normal" || bad "rehidratar-hilo: esperaba encabezado normal en fresco"
# staleness (B): mtime ANTIGUO (> umbral) → OBSOLETO
touch -t 202001010000 "$RHROOT/.claude/memory/hilo-mental-actual.md" 2>/dev/null
printf '%s' "$(rh)" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'POSIBLEMENTE OBSOLETO' \
  && ok "rehidratar-hilo: hilo viejo (mtime > umbral) → OBSOLETO" || bad "rehidratar-hilo: esperaba OBSOLETO en viejo"
# staleness (C): fresco pero de OTRA rama → OBSOLETO (umbral alto aísla la edad)
RHGIT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhg.XXXXXX")"
git -C "$RHGIT" init -q >/dev/null 2>&1; git -C "$RHGIT" config user.email t@t >/dev/null 2>&1
git -C "$RHGIT" config user.name tester >/dev/null 2>&1; git -C "$RHGIT" checkout -q -b rama-actual >/dev/null 2>&1
git -C "$RHGIT" commit -q --allow-empty -m base >/dev/null 2>&1
mkdir -p "$RHGIT/.claude/memory"
printf '# Hilo mental actual\n> Última actualización: 2026-07-13 · rama otra-rama-vieja\nMARCA_RAMA\n' > "$RHGIT/.claude/memory/hilo-mental-actual.md"
rhbranch="$(printf '%s' '{"source":"resume"}' | HILO_STALE_HORAS=100000 CLAUDE_PROJECT_DIR="$RHGIT" bash "$HOOKS/rehidratar-hilo.sh")"
printf '%s' "$rhbranch" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'POSIBLEMENTE OBSOLETO' \
  && ok "rehidratar-hilo: hilo de OTRA rama → OBSOLETO (aunque fresco)" || bad "rehidratar-hilo: esperaba OBSOLETO por rama; got: $rhbranch"
# staleness (A8): hilo de la rama ACTUAL con mtime VIEJO (>12h) → NO obsoleto (la vigencia la manda la
# rama, no el reloj). Antes, una sesión larga (>12h) en la misma rama enterraba su PROPIO hilo vigente.
RHSAME="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhs.XXXXXX")"
git -C "$RHSAME" init -q >/dev/null 2>&1; git -C "$RHSAME" config user.email t@t >/dev/null 2>&1
git -C "$RHSAME" config user.name tester >/dev/null 2>&1; git -C "$RHSAME" checkout -q -b trabajo-actual >/dev/null 2>&1
printf 'x\n' > "$RHSAME/a.txt"; git -C "$RHSAME" add a.txt >/dev/null 2>&1; git -C "$RHSAME" commit -qm base >/dev/null 2>&1   # rama con commit → HEAD nombrado (no unborn)
mkdir -p "$RHSAME/.claude/memory"
printf '# Hilo mental actual\n> Última actualización: 2026-07-13 · rama trabajo-actual\nMARCA_SAME\n' > "$RHSAME/.claude/memory/hilo-mental-actual.md"
touch -t 202001010000 "$RHSAME/.claude/memory/hilo-mental-actual.md" 2>/dev/null   # 6 años → age stale por reloj
rhsame="$(printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHSAME" bash "$HOOKS/rehidratar-hilo.sh")"
rhsame_ctx="$(printf '%s' "$rhsame" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
printf '%s' "$rhsame_ctx" | grep -q 'POSIBLEMENTE OBSOLETO' \
  && bad "rehidratar-hilo A8: hilo de la rama ACTUAL con mtime 13h+ se marcó OBSOLETO por edad (falso positivo)" \
  || ok "rehidratar-hilo A8: hilo de la rama actual con mtime viejo → NO obsoleto (vigencia por rama)"
printf '%s' "$rhsame_ctx" | grep -q 'HILO MENTAL ACTUAL' \
  && ok "rehidratar-hilo A8: encabezado normal (rehidrata el hilo vigente pese a la edad)" || bad "rehidratar-hilo A8: no reinyectó con encabezado normal; got: $rhsame_ctx"
rm -rf "$RHSAME"
# Rec3: sin hilo NO es siempre silencio. Post-compact en una carpeta con
# el sistema de memoria (señal `.claude/` desde 2026-10-22) y sin hilo fresco → aviso VISIBLE (systemMessage)
# que apunta al transcript sobreviviente. El modo de falla es que la pérdida de detalle es INVISIBLE → el
# checkpoint se ignora. Solo dispara en source=compact Y con `.claude/` (gate-de-sistema); startup o carpeta
# sin `.claude/` → silencio (un arranque limpio no tiene hilo, avisar sería ruido).
RHREC3="$(mktemp -d "${TMPDIR:-/tmp}/brain-rh3.XXXXXX")"
mkdir -p "$RHREC3/.claude/memory"
: > "$RHREC3/.claude/memory/estado-proyecto.md"   # carpeta que SÍ usa el sistema (.claude/), pero SIN hilo fresco
rh3() { printf '%s' "{\"source\":\"$1\",\"transcript_path\":\"/tmp/t.jsonl\"}" | CLAUDE_PROJECT_DIR="$RHREC3" bash "$HOOKS/rehidratar-hilo.sh"; }
rh3c="$(rh3 compact)"
printf '%s' "$rh3c" | jq -r '.systemMessage' 2>/dev/null | grep -q 'SIN hilo.*(/tmp/t.jsonl)' \
  && ok "rehidratar-hilo Rec3: compact sin hilo ni andamio → aviso VISIBLE de la pérdida, con la ruta del transcript" || bad "rehidratar-hilo Rec3: no avisó la pérdida o no dijo de qué transcript reconstruir; got: $rh3c"
is_silent "$(rh3 startup)" \
  && ok "rehidratar-hilo Rec3: startup (no compact) + sin hilo → silencio (arranque limpio, sin ruido)" || bad "rehidratar-hilo Rec3: startup sin hilo debió ser silencio"
# CONTRA LA FALLA: el aviso se emite solo si faltan LOS DOS
# artefactos. Con andamio presente la máquina YA cubrió la pérdida con evidencia, y avisar ahí sería
# alarmar por algo que no se perdió — justo el ruido que erosiona a un aviso hasta que se ignora.
printf '%s\n' '# Andamio mecánico' '- rama X · 3 commits' \
  > "$RHREC3/.claude/memory/hilo-mental-actual.andamio.md"   # sin hilo, pero CON andamio NO VACÍO
printf '%s' "$(rh3 compact)" | jq -e '.systemMessage' >/dev/null 2>&1 \
  && bad "rehidratar-hilo: con andamio presente NO debe avisar de pérdida (el andamio la cubre)" \
  || ok "rehidratar-hilo: sin hilo pero CON andamio → no avisa de pérdida (la máquina ya dejó la traza)"
rm -f "$RHREC3/.claude/memory/hilo-mental-actual.andamio.md"

rm -rf "$RHREC3"

# ── A7: FARO anti-truncado. El harness trunca la salida de los hooks de arranque a
#    ~2KB de preview; si el §SIGUIENTE del hilo no cae ahí (p. ej. porque el hilo abre con un árbol largo),
#    el modelo retoma a ciegas. El hook antepone un FARO (grito «HILO TRUNCADO» + §SIGUIENTE extraído)
#    cuando el bloque supera el umbral, y el chequeo final de no-vacío es O(n) (la expansión `${ctx//…}`
#    que vivía ahí era O(n²) y COLGABA el SessionStart con un hilo de ~40KB bajo /bin/bash 3.2).
RHFARO="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhfaro.XXXXXX")"
mkdir -p "$RHFARO/.claude/memory"
# `timeout` opcional: si alguien revierte el fix O(n), el test FALLA (output vacío) en vez de colgar el CI.
_fto=""; command -v timeout  >/dev/null 2>&1 && _fto="timeout 30"
command -v gtimeout >/dev/null 2>&1 && _fto="gtimeout 30"
rhf() { printf '%s' '{"source":"compact","session_id":"sF","transcript_path":"/dev/null"}' \
  | $_fto env CLAUDE_PROJECT_DIR="$RHFARO" bash "$HOOKS/rehidratar-hilo.sh"; }
# (1) hilo PEQUEÑO answer-first → SIN faro (cabe entero, no se trunca)
printf '# Hilo mental actual\n> Última actualización: 2026-10-12 · rama x\n\n## SIGUIENTE PASO\nSeguir con A8.\n' \
  > "$RHFARO/.claude/memory/hilo-mental-actual.md"
rhf_small="$(rhf | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
printf '%s' "$rhf_small" | grep -q 'HILO TRUNCADO' \
  && bad "rehidratar-hilo faro: hilo chico NO debe llevar faro" \
  || ok "rehidratar-hilo faro: hilo chico → sin faro (header normal)"
# (2) hilo GRANDE con el árbol ARRIBA y el §SIGUIENTE al final, fuera del preview → FARO con §SIGUIENTE
{ printf '# Hilo mental actual\n> Última actualización: 2026-10-12 · rama x\n\n## ARBOL\n'
  i=1; while [ "$i" -le 500 ]; do printf 'MARCA_RELLENO_ARBOL brain/hooks/x-%s.sh relleno para pasar el umbral del harness\n' "$i"; i=$((i+1)); done
  printf '\n## SIGUIENTE PASO\nMARCA_SIGUIENTE_FARO — seguir con A8.\n'
} > "$RHFARO/.claude/memory/hilo-mental-actual.md"
rhf_big="$(rhf | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
printf '%s' "$rhf_big" | grep -q 'HILO TRUNCADO' \
  && ok "rehidratar-hilo faro: hilo grande → antepone el faro 'HILO TRUNCADO'" \
  || bad "rehidratar-hilo faro: esperaba faro en hilo grande (¿colgó el chequeo O(n²)?)"
# PROPÓSITO (no plomería): el §SIGUIENTE extraído aparece ANTES del relleno del árbol — es todo el punto.
pos_sig="$(printf '%s' "$rhf_big" | grep -n 'MARCA_SIGUIENTE_FARO' | head -n1 | cut -d: -f1)"
pos_rel="$(printf '%s' "$rhf_big" | grep -n 'MARCA_RELLENO_ARBOL' | head -n1 | cut -d: -f1)"
{ [ -n "$pos_sig" ] && [ -n "$pos_rel" ] && [ "$pos_sig" -lt "$pos_rel" ]; } \
  && ok "rehidratar-hilo faro: el §SIGUIENTE lidera, ANTES del árbol (sobrevive el truncado a 2KB)" \
  || bad "rehidratar-hilo faro: el §SIGUIENTE no quedó antes del árbol (sig=$pos_sig rel=$pos_rel)"
# (2b) C2: hilo de ~11K — ENTRE el default (9000) y un umbral viejo más alto (13000). Con el default dispara
# el faro; un umbral de 13000 lo dejaría truncado SIN faro (el bug: el harness corta ~10K). ~130 líneas de
# relleno ≈ 11KB. Se asevera, además, que el ctx cae en la banda (9000,13000) para que el test siga
# discriminando si alguien vuelve a tocar el umbral.
{ printf '# Hilo mental actual\n> Última actualización: 2026-10-12 · rama x\n\n## SIGUIENTE PASO\nMARCA_11K — seguir con A8.\n\n## ARBOL\n'
  i=1; while [ "$i" -le 130 ]; do printf 'MARCA_RELLENO_ARBOL brain/hooks/x-%s.sh relleno para pasar el umbral del harness\n' "$i"; i=$((i+1)); done
} > "$RHFARO/.claude/memory/hilo-mental-actual.md"
rhf_11k="$(rhf | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
rhf_11k_bytes=$(printf '%s' "$rhf_11k" | wc -c | tr -d ' ')
{ [ "$rhf_11k_bytes" -gt 9000 ] && [ "$rhf_11k_bytes" -lt 13000 ]; } \
  && ok "rehidratar-hilo faro: el hilo de prueba cae en la banda (9000,13000) B — discrimina el umbral ($rhf_11k_bytes B)" \
  || bad "rehidratar-hilo faro: el hilo de prueba quedó FUERA de (9000,13000) B ($rhf_11k_bytes B) — ajusta el relleno o el test deja de discriminar"
printf '%s' "$rhf_11k" | grep -q 'HILO TRUNCADO' \
  && ok "rehidratar-hilo faro: hilo ~11K → faro (default 9000, bajo el corte del harness ~10K)" \
  || bad "rehidratar-hilo faro: hilo ~11K NO disparó faro → default sigue en 13000, se trunca SIN faro entre 10K y 13K"
rm -rf "$RHFARO"

rm -rf "$RHGIT" "$RHROOT"

# ── (rh-watchdog) TOPE DE TIEMPO DURO: el hook NUNCA bloquea el SessionStart minutos, aunque una
#    operación FUTURA se vuelva lenta. El O(n²) del strip ya se arregló (ver faro arriba); este guard
#    ESTRUCTURAL mata CUALQUIER cuelgue tras REHIDRATAR_TIMEOUT_S. Se prueba sobre una COPIA del hook con
#    un `sleep 30` inyectado (simula un op lento imprevisto) + un tope chico: con watchdog muere en ~tope;
#    SIN watchdog correría el sleep completo. FALLA contra el código pre-watchdog (sin el tope el dur ≥ cota).
RHWD="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhwd.XXXXXX")"
mkdir -p "$RHWD/.claude/memory"
printf '# Hilo\n> Última actualización: 2026-10-12 · rama x\n\n## SIGUIENTE\nseguir\n' \
  > "$RHWD/.claude/memory/hilo-mental-actual.md"
# copia del hook con un `sleep 30` inyectado DESPUÉS de armar el watchdog (tras la línea ROOT=), para que
# el tope ya esté activo cuando llega la operación lenta simulada.
awk '/^ROOT=/ && !d {print; print "sleep 30  # INYECTADO por el test del watchdog"; d=1; next} {print}' \
  "$HOOKS/rehidratar-hilo.sh" > "$RHWD/hook.sh"
# guard externo por si el watchdog estuviera roto/ausente: no colgar el CI más de ~12s
_wto=""; command -v timeout  >/dev/null 2>&1 && _wto="timeout 12"
command -v gtimeout >/dev/null 2>&1 && _wto="gtimeout 12"
_wt0=$(date +%s)
printf '%s' '{"source":"compact","session_id":"sW","transcript_path":"/dev/null"}' \
  | $_wto env REHIDRATAR_TIMEOUT_S=2 CLAUDE_PROJECT_DIR="$RHWD" bash "$RHWD/hook.sh" >/dev/null 2>&1
_wt1=$(date +%s); dur_wd=$((_wt1 - _wt0))
[ "$dur_wd" -lt 6 ] \
  && ok "rehidratar-hilo watchdog: op lento inyectado (sleep 30) cortado por el tope (REHIDRATAR_TIMEOUT_S=2) en ${dur_wd}s" \
  || bad "rehidratar-hilo watchdog: NO acotó el tiempo (${dur_wd}s ≥ 6) — el hook podría colgar el SessionStart"
rm -rf "$RHWD"

# ── (rh-reconstruir) ORDEN de reconstruir-contexto en compact/resume + H11 (watchdog no retiene el stdio)
#    Diseño 2026-10-19 (diseno-reconstruir-contexto-post-compact.md): tras compact|resume el hook antepone,
#    como PRIMERA línea y DENTRO del preview de ~2 KB (por ENCIMA del faro), la orden de correr el skill
#    reconstruir-contexto; startup/clear quedan byte a byte como antes. H11 (revisión-7): el watchdog ya no
#    hereda el stdio → el EOF del stdout llega en <1s, no a los 8s del tope. Ambos deben FALLAR vs 52d2d8c.
RHRC="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhrc.XXXXXX")"
mkdir -p "$RHRC/.claude/memory"
rhrc() { printf '%s' "{\"source\":\"$1\",\"session_id\":\"sRC\"}" | CLAUDE_PROJECT_DIR="$RHRC" bash "$HOOKS/rehidratar-hilo.sh" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null; }
# hilo GRANDE (dispara también el faro) → la orden debe LIDERAR, arriba del faro Y del árbol de relleno
{ printf '# Hilo mental actual\n> Última actualización: 2026-10-21 · rama x\n\n## SIGUIENTE PASO\nMARCA_SIG — seguir.\n\n## ARBOL\n'
  i=1; while [ "$i" -le 500 ]; do printf 'MARCA_RELLENO brain/hooks/x-%s.sh relleno para pasar el umbral\n' "$i"; i=$((i+1)); done
} > "$RHRC/.claude/memory/hilo-mental-actual.md"
for src in compact resume; do
  out="$(rhrc "$src")"
  first="$(printf '%s' "$out" | head -n1)"
  { printf '%s' "$first" | grep -q "PRIMER ACTO (tras $src.*reconstruir-contexto" && printf '%s' "$out" | grep -q 'HILO TRUNCADO'; } \
    && ok "rehidratar-hilo reconstruir: $src → la 1ª línea es la orden, antes del faro y del hilo (sobrevive el corte del preview)" \
    || bad "rehidratar-hilo reconstruir: $src → la 1ª línea NO es la orden, o el hilo grande no llevó faro; got: $first"
done
# startup NO lleva la orden (salida intacta) — el 🧵 header normal lidera
printf '%s' "$(rhrc startup)" | grep -q 'PRIMER ACTO' \
  && bad "rehidratar-hilo reconstruir: startup NO debe llevar la orden (debe quedar igual que antes)" \
  || ok "rehidratar-hilo reconstruir: startup → sin orden (salida intacta)"
# H11: el watchdog ya no retiene el stdout hasta el tope. Con un hilo real presente, el EOF del stdout debe
# llegar en <1s (viejo: ~8s = REHIDRATAR_TIMEOUT_S por defecto, porque el `sleep` heredaba el pipe de stdout).
printf '# Hilo\n> Última actualización: 2026-10-21 · rama x\n\n## SIGUIENTE\nseguir\n' > "$RHRC/.claude/memory/hilo-mental-actual.md"
if command -v python3 >/dev/null 2>&1; then
  eof_s="$(python3 - "$HOOKS/rehidratar-hilo.sh" "$RHRC" <<'PY'
import subprocess,time,json,os,sys
h,proj=sys.argv[1],sys.argv[2]
t=time.time(); p=subprocess.Popen(["bash",h],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=dict(os.environ,CLAUDE_PROJECT_DIR=proj))
p.stdin.write(json.dumps({"session_id":"x","hook_event_name":"SessionStart","source":"compact"}).encode()); p.stdin.close()
p.wait(); p.stdout.read(); p.stderr.read(); print(f"{time.time()-t:.2f}")
PY
)"
  awk -v e="$eof_s" 'BEGIN{exit !(e+0<1.0)}' \
    && ok "rehidratar-hilo H11: el EOF del stdout llega en ${eof_s}s (<1s — el watchdog no hereda el stdio)" \
    || bad "rehidratar-hilo H11: el EOF tardó ${eof_s}s (≥1s — el watchdog retiene el pipe hasta el tope)"
else
  echo "  SKIP: rehidratar-hilo H11 (sin python3 para medir el EOF sub-segundo)"
fi
rm -rf "$RHRC"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
# ── (b8-mig) MIGRACIÓN B8: aviso-drift cablea el @import donde FALTA — un repo con conocimiento-propio pero
# SIN @import arrancaría SIN identidad. Idempotente, a CLAUDE.local.md (gitignored → en un repo COMPARTIDO no
# mete un @import per-usuario al CLAUDE.md del equipo).
B8M="$(mktemp -d "${TMPDIR:-/tmp}/brain-b8m.XXXXXX")"; mkdir -p "$B8M/home" "$B8M/clon/brain"
b8m_run() { printf '%s' '{"source":"startup"}' | HOME="$B8M/home" CLAUDE_BRAIN_DIR="$B8M/clon" CLAUDE_PROJECT_DIR="$1" bash "$HOOKS/aviso-drift-cerebro.sh" >/dev/null 2>&1; }
# caso 1: identidad SIN @import → lo cablea UNA vez a CLAUDE.local.md
R1="$B8M/r1"; mkdir -p "$R1/.claude/memory"; printf '# id\ncontenido\n' > "$R1/.claude/memory/conocimiento-propio.local.md"
b8m_run "$R1"
{ [ -f "$R1/CLAUDE.local.md" ] && grep -qF '@.claude/memory/conocimiento-propio.local.md' "$R1/CLAUDE.local.md"; } \
  && ok "b8-mig: repo con identidad y SIN @import → cablea el @import a CLAUDE.local.md" || bad "b8-mig: NO cableó el @import de identidad"
b8m_run "$R1"   # 2ª sesión: idempotente, sin duplicar
[ "$(grep -cF '@.claude/memory/conocimiento-propio.local.md' "$R1/CLAUDE.local.md" 2>/dev/null)" = 1 ] \
  && ok "b8-mig: idempotente — una 2ª sesión NO duplica el @import" || bad "b8-mig: duplicó el @import (no idempotente)"
# caso 2: identidad CON @import ya presente en CLAUDE.md → NO toca (no crea CLAUDE.local.md)
R2="$B8M/r2"; mkdir -p "$R2/.claude/memory"; printf '# id\n' > "$R2/.claude/memory/conocimiento-propio.local.md"
printf '@.claude/memory/conocimiento-propio.local.md\n' > "$R2/CLAUDE.md"
b8m_run "$R2"
[ ! -f "$R2/CLAUDE.local.md" ] && ok "b8-mig: @import ya presente en CLAUDE.md → NO cablea de más" || bad "b8-mig: cableó teniendo ya el @import"
# caso 3: SIN conocimiento-propio → NO crea nada
R3="$B8M/r3"; mkdir -p "$R3/.claude/memory"
b8m_run "$R3"
[ ! -f "$R3/CLAUDE.local.md" ] && ok "b8-mig: repo sin conocimiento-propio → NO crea CLAUDE.local.md" || bad "b8-mig: creó CLAUDE.local.md sin identidad"
# caso 4 (hueco claudio): repo GIT donde CLAUDE.local.md NO está ignorado → el hook lo agrega a
# .git/info/exclude ANTES de crearlo, así `git status` NO lo muestra (no se cuela a un commit).
R4="$B8M/r4"; mkdir -p "$R4/.claude/memory"; git -C "$R4" init -q >/dev/null 2>&1
printf '# id\n' > "$R4/.claude/memory/conocimiento-propio.local.md"
git -C "$R4" check-ignore -q CLAUDE.local.md 2>/dev/null && pre_ign=si || pre_ign=no   # control: ANTES NO está ignorado
b8m_run "$R4"
{ [ -f "$R4/CLAUDE.local.md" ] && [ "$pre_ign" = no ] && ! git -C "$R4" status --porcelain 2>/dev/null | grep -q 'CLAUDE.local.md'; } \
  && ok "b8-mig: creó CLAUDE.local.md en repo git sin la regla → lo excluyó (.git/info/exclude), git status NO lo muestra" \
  || bad "b8-mig: CLAUDE.local.md quedó visible en git status (se colaría a un commit); pre_ign=$pre_ign"
rm -rf "$B8M"

# ── install-brain --limpiar-repo: saca de UN repo la copia del cerebro (hooks, su cableado, sellos y skills) y deja lo
#    del proyecto. Sin --apply solo dice qué haría.
LRFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr.XXXXXX")"; LRR="$LRFIX/repo"; mkdir -p "$LRFIX/home" "$LRFIX/tmp"
lr() { HOME="$LRFIX/home" TMPDIR="$LRFIX/tmp" bash "$INSTALLER" --limpiar-repo "$@" 2>&1; }
lr_arbol() { (cd "$1" && find . -type f -exec cksum {} + | sort -k3); }
# un hook cableado como lo dejaba el sync por-repo: lr_cmd <nombre.sh>
lr_cmd() { printf '{"type":"command","command":"bash \\"$CLAUDE_PROJECT_DIR/.claude/hooks/%s\\"","timeout":10}' "$1"; }
lr_nombres() { jq -r '[.hooks[]?[]?.hooks[]?.command | scan("[^/\"\\s]+\\.sh")] | sort | join(" ")' "$1" 2>/dev/null; }
mkdir -p "$LRR/.claude/hooks" "$LRR/.claude/skills/mi-skill-proyecto" "$LRR/.claude/memory/.contexto-aviso.d"
for h in dod-verificar merge-develop-guard mi-hook-propio mi-merge-develop-guard; do echo "#$h" > "$LRR/.claude/hooks/$h.sh"; done   # retirado · otro del cerebro · propio · propio que termina igual que uno del cerebro
printf '{"hooks":{"Stop":[{"hooks":[%s,%s]}],"PreToolUse":[{"matcher":"Bash","hooks":[%s]},{"matcher":"Bash","hooks":[%s]}]},"permissions":{"allow":["Bash(ls:*)"]}}\n' \
  "$(lr_cmd dod-verificar.sh)" "$(lr_cmd mi-hook-propio.sh)" "$(lr_cmd merge-develop-guard.sh)" "$(lr_cmd mi-merge-develop-guard.sh)" > "$LRR/.claude/settings.json"
echo v1 > "$LRR/.claude/hooks/.brain-version"; echo v0 > "$LRR/.claude/.brain-version"
cp "$SCRIPT_DIR/hooks/dashboard_cerebro.template.md" "$LRR/.claude/hooks/"; echo '# del repo' > "$LRR/.claude/hooks/notas-del-repo.md"
cp -R "$SCRIPT_DIR/skills/cerrar-slice" "$SCRIPT_DIR/skills/checkpoint" "$SCRIPT_DIR/skills/reconstruir-contexto" "$LRR/.claude/skills/"
echo 'EDICION LOCAL' >> "$LRR/.claude/skills/checkpoint/SKILL.md"; echo '# propia' > "$LRR/.claude/skills/mi-skill-proyecto/SKILL.md"
LR_VIEJA=52d2d8ca   # commit con una versión anterior de reconstruir-contexto
git -C "$SCRIPT_DIR/.." show "$LR_VIEJA:brain/skills/reconstruir-contexto/SKILL.md" > "$LRFIX/vieja.md" 2>/dev/null
{ [ -s "$LRFIX/vieja.md" ] && ! cmp -s "$LRFIX/vieja.md" "$SCRIPT_DIR/skills/reconstruir-contexto/SKILL.md"; } && lr_historia=1 || lr_historia=0
[ "$lr_historia" = 1 ] && cp "$LRFIX/vieja.md" "$LRR/.claude/skills/reconstruir-contexto/SKILL.md"
echo 'BACKLOG proyecto' > "$LRR/.claude/memory/estado-proyecto.md"
for s in .contexto-aviso .contexto-aviso.d/s1 .cuota-fetch-forzado .ramas-huerfanas-estado; do echo sello > "$LRR/.claude/memory/$s"; done
cp -R "$LRR" "$LRFIX/antes"

lr_plan="$(lr "$LRR")"
{ printf '%s' "$lr_plan" | grep -q '\[hook\].*dod-verificar.sh' && printf '%s' "$lr_plan" | grep -q '\[skill cerebro\].*cerrar-slice' && [ "$(lr_arbol "$LRR")" = "$(lr_arbol "$LRFIX/antes")" ]; } \
  && ok "--limpiar-repo: sin --apply dice qué quitaría y no cambia ningún archivo" || bad "--limpiar-repo: el plan no listó lo que quitaría, o cambió el repo: $(diff <(lr_arbol "$LRFIX/antes") <(lr_arbol "$LRR") | head -5)"

lr_sal="$(lr "$LRR" --apply)"
[ "$(cd "$LRR/.claude/hooks" && ls -A | sort | tr '\n' ' ')" = "mi-hook-propio.sh mi-merge-develop-guard.sh notas-del-repo.md " ] \
  && ok "--limpiar-repo: de la carpeta de hooks saca los del cerebro y deja los del repo, aun con nombre parecido" || bad "--limpiar-repo: en hooks/ quedó: $(ls -A "$LRR/.claude/hooks" | tr '\n' ' ')"

{ [ "$(lr_nombres "$LRFIX/antes/.claude/settings.json")" = "dod-verificar.sh merge-develop-guard.sh mi-hook-propio.sh mi-merge-develop-guard.sh" ] \
  && [ "$(lr_nombres "$LRR/.claude/settings.json")" = "mi-hook-propio.sh mi-merge-develop-guard.sh" ] && [ "$(jq -c .permissions "$LRR/.claude/settings.json")" = '{"allow":["Bash(ls:*)"]}' ]; } \
  && ok "--limpiar-repo: descablea los hooks del cerebro; los del repo y los permisos siguen, también en una entrada compartida" || bad "--limpiar-repo: el settings.json quedó: $(jq -c . "$LRR/.claude/settings.json" 2>&1)"

{ [ ! -e "$LRR/.claude/skills/cerrar-slice" ] && [ -f "$LRR/.claude/skills/mi-skill-proyecto/SKILL.md" ]; } \
  && ok "--limpiar-repo: saca la skill copiada del cerebro y deja la del proyecto" || bad "--limpiar-repo: dejó la copia de una skill del cerebro o borró la del proyecto; quedan: $(ls "$LRR/.claude/skills" | tr '\n' ' ')"

{ grep -q 'EDICION LOCAL' "$LRR/.claude/skills/checkpoint/SKILL.md" 2>/dev/null && printf '%s' "$lr_sal" | grep -q 'DIFIERE.*checkpoint'; } \
  && ok "--limpiar-repo: una skill del cerebro editada en el repo se queda, y lo dice" || bad "--limpiar-repo: borró una skill editada en el repo, o la dejó sin avisar"

if [ "$lr_historia" = 1 ]; then
  [ ! -e "$LRR/.claude/skills/reconstruir-contexto" ] \
    && ok "--limpiar-repo: una versión anterior de una skill del cerebro también es copia, y sale" || bad "--limpiar-repo: tomó por edición del repo una versión anterior del cerebro"
else
  echo "  SKIP --limpiar-repo: este clon no trae el commit $LR_VIEJA para el caso de una versión anterior"
fi

[ "$(cd "$LRR/.claude" && find memory .brain-version -type f 2>/dev/null)" = memory/estado-proyecto.md ] && grep -qx 'BACKLOG proyecto' "$LRR/.claude/memory/estado-proyecto.md" \
  && ok "--limpiar-repo: saca los sellos del cerebro y deja la memoria del proyecto" || bad "--limpiar-repo: dejó sellos o tocó la memoria; queda: $(cd "$LRR/.claude" && find memory .brain-version -type f 2>/dev/null | tr '\n' ' ')"

# todo lo que salió se puede recuperar: cada archivo que ya no está en el repo está igual en la carpeta que anunció
lr_resp="$(printf '%s\n' "$lr_sal" | sed -n 's/.*respaldo recuperable en: //p')"; lr_falta=""; lr_n=0
while IFS= read -r f; do
  cmp -s "$LRFIX/antes/$f" "$LRR/$f" && continue
  lr_n=$((lr_n+1)); find "${lr_resp:-/no-hay}" -type f -name "$(basename "$f")*" -exec cmp -s "$LRFIX/antes/$f" {} \; -print 2>/dev/null | grep -q . || lr_falta="$lr_falta $f"
done < <(cd "$LRFIX/antes" && find . -type f)
{ [ "$lr_n" -ge 10 ] && [ -z "$lr_falta" ]; } \
  && ok "--limpiar-repo: todo lo que quitó o cambió está igual en el respaldo que anuncia" || bad "--limpiar-repo: de $lr_n archivos quitados, el respaldo ($lr_resp) no tiene:$lr_falta"

# lr_intacto <qué debe decir>: con --apply sale con error, dice por qué y el repo queda idéntico; si no, imprime qué pasó
lr_intacto() { local rc sal; cp -R "$LRR" "$LRFIX/previo"
  sal="$(HOME="$LRFIX/home" TMPDIR="${LR_TMP:-$LRFIX/tmp}" PATH="${LR_BIN:+$LR_BIN:}$PATH" bash "$INSTALLER" --limpiar-repo "$LRR" --apply 2>&1)"; rc=$?
  { [ $rc -ne 0 ] && printf '%s' "$sal" | grep -q "ERROR.*$1" && [ "$(lr_arbol "$LRR")" = "$(lr_arbol "$LRFIX/previo")" ]; } \
    || echo "[rc=$rc; hooks que quedan: $(ls "$LRR/.claude/hooks" | tr '\n' ' '); dijo: $(printf '%s' "$sal" | tail -1 | cut -c1-120)]"
  rm -rf "$LRFIX/previo" "$LRR"; cp -R "$LRFIX/antes" "$LRR"; }
rm -rf "$LRR"; cp -R "$LRFIX/antes" "$LRR"; mkdir -p "$LRFIX/cp-lleno" "$LRFIX/jq-roto"
printf '#!/bin/sh\necho "cp: No space left on device" >&2; exit 1\n' > "$LRFIX/cp-lleno/cp"; printf '#!/bin/sh\nexit 126\n' > "$LRFIX/jq-roto/jq"; chmod +x "$LRFIX"/*-lleno/cp "$LRFIX/jq-roto/jq"

lr_mal="$(LR_TMP="$LRFIX/no-existe" lr_intacto respaldo)$(LR_BIN="$LRFIX/cp-lleno" lr_intacto 'respaldar')"
[ -z "$lr_mal" ] && ok "--limpiar-repo: si no puede respaldar (sin carpeta temporal o con el disco lleno), no quita nada y lo dice" || bad "--limpiar-repo: sin respaldo siguió adelante: $lr_mal"

# settings.json que no se puede editar: quitar los hooks lo dejaría llamando a archivos que ya no existen
lr_mal="$(echo ',' >> "$LRR/.claude/settings.json"; lr_intacto 'settings.json es JSON inválido')$(LR_BIN="$LRFIX/jq-roto" lr_intacto 'settings.json cita.*un jq que corra')"
[ -z "$lr_mal" ] && ok "--limpiar-repo: si no puede editar el settings.json (roto, o sin un jq que corra), no quita nada y dice cuál y por qué" || bad "--limpiar-repo: sin poder descablear siguió adelante: $lr_mal"

# corrido desde el home, `.claude/` es el cerebro instalado de la máquina, no la copia de un repo
cp -R "$LRFIX/antes/.claude" "$LRFIX/home/.claude"
lr_sal="$(cd "$LRFIX/home" && lr --apply)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$lr_sal" | grep -q 'ERROR.*instalación global' && [ "$(lr_arbol "$LRFIX/home/.claude")" = "$(lr_arbol "$LRFIX/antes/.claude")" ]; } \
  && ok "--limpiar-repo: desde el home se niega y no toca el cerebro instalado" || bad "--limpiar-repo: tomó el cerebro instalado por la copia de un repo, o no dijo por qué se negaba (rc=$rc); hooks que quedan: $(ls "$LRFIX/home/.claude/hooks" | tr '\n' ' ')"
rm -rf "$LRFIX"

# ── (b5d3) drift_skills_global: drift de la copia GLOBAL de skills (~/.claude/skills) vs la fuente — el
# equivalente AUTOMÁTICO del doctor verificar-cerebro; antídoto EXACTO al síntoma (~/.claude/skills/to-do
# editado a mano, drifteado, sin detección). Se prueba la función de la lib directamente + vía aviso-drift.
SKGFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-skg.XXXXXX")"
SKGHOME="$SKGFIX/home"; SKGBR="$SKGFIX/brain"
mkdir -p "$SKGHOME/.claude/skills/to-do" "$SKGBR/brain/skills/to-do"
printf 'to-do global\n' > "$SKGBR/brain/skills/MANIFEST"
skg() { ( HOME="$SKGHOME" CLAUDE_BRAIN_DIR="$SKGBR"; . "$HOOKS/drift-cerebro-comun.sh"; drift_skills_global ); }
# (1) instalada EDITADA EN VIVO (más nueva y distinta) → warn "EDITADOS EN VIVO"
printf 'FUENTE\n' > "$SKGBR/brain/skills/to-do/SKILL.md"; touch -t 202401010000 "$SKGBR/brain/skills/to-do/SKILL.md"
printf 'EDIT MANO\n' > "$SKGHOME/.claude/skills/to-do/SKILL.md"; touch -t 202601010000 "$SKGHOME/.claude/skills/to-do/SKILL.md"
printf '%s' "$(skg)" | grep -q 'EDITADOS EN VIVO' \
  && ok "drift-skills-global: copia instalada editada en vivo → warn 'EDITADOS EN VIVO' (portar a la fuente)" || bad "drift-skills-global: no detectó el edit-en-vivo"
# (2) LIMPIA (idénticas) → silencio
cp "$SKGBR/brain/skills/to-do/SKILL.md" "$SKGHOME/.claude/skills/to-do/SKILL.md"; touch -r "$SKGBR/brain/skills/to-do/SKILL.md" "$SKGHOME/.claude/skills/to-do/SKILL.md"
is_silent "$(skg)" && ok "drift-skills-global: copia global == fuente → silencio (sin FP)" || bad "drift-skills-global: warned con copia limpia"
# (3) PRECISIÓN: una skill puramente LOCAL en ~/.claude/skills (sin contraparte fuente) NUNCA se marca
mkdir -p "$SKGHOME/.claude/skills/local-only"; printf 'x\n' > "$SKGHOME/.claude/skills/local-only/SKILL.md"
is_silent "$(skg)" && ok "drift-skills-global: skill local-only (sin fuente) ignorada (cero FP)" || bad "drift-skills-global: marcó una skill local-only"
# (4) fail-open: sin manifiesto de skills en la fuente → silencio (no sé qué es del brain)
rm -f "$SKGBR/brain/skills/MANIFEST"
is_silent "$(skg)" && ok "drift-skills-global: sin SKILLS-MANIFEST → fail-open (silencio)" || bad "drift-skills-global: habló sin manifiesto"
rm -rf "$SKGFIX"

# ── (b5d3b) drift_hooks_global: gemelo de drift_skills_global pero para ~/.claude/hooks vs brain/hooks.
# Antídoto al síntoma real "un guard/lib GLOBAL editado a mano drifteó y nada lo detecta" (el 'global
# congelado con FPs vivos'). Vigila TODO {global} que install COPIA (hooks + libs + scripts), NO solo
# kind=hook. Antes NO tenía NI UN test (su gemelo skills sí) → una regresión lo dejaría mudo.
HKGFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-hkg.XXXXXX")"
HKGHOME="$HKGFIX/home"; HKGBR="$HKGFIX/brain"
mkdir -p "$HKGHOME/.claude/hooks" "$HKGBR/brain/hooks"
# MANIFEST de hooks (3 cols): un {global,hook} + una {global,lib} + un {retirado,hook} (este NO debe vigilarse)
printf '%s\n' 'no-bypass-deploy global hook' 'analizar-comando-git global lib' 'dod-verificar retirado hook' > "$HKGBR/brain/hooks/MANIFEST"
hkg() { ( HOME="$HKGHOME" CLAUDE_BRAIN_DIR="$HKGBR"; . "$HOOKS/drift-cerebro-comun.sh"; drift_hooks_global ); }
# (1) copia instalada EDITADA EN VIVO (más nueva y distinta) → warn "EDITADOS EN VIVO"
printf 'FUENTE\n' > "$HKGBR/brain/hooks/no-bypass-deploy.sh"; touch -t 202401010000 "$HKGBR/brain/hooks/no-bypass-deploy.sh"
printf 'EDIT MANO\n' > "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"; touch -t 202601010000 "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"
printf '%s' "$(hkg)" | grep -q 'EDITADOS EN VIVO' \
  && ok "drift-hooks-global: copia instalada editada en vivo → warn 'EDITADOS EN VIVO' (portar a la fuente)" || bad "drift-hooks-global: no detectó el edit-en-vivo"
# (2) LIMPIA (idénticas) → silencio
cp "$HKGBR/brain/hooks/no-bypass-deploy.sh" "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"; touch -r "$HKGBR/brain/hooks/no-bypass-deploy.sh" "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"
is_silent "$(hkg)" && ok "drift-hooks-global: copia global == fuente → silencio (sin FP)" || bad "drift-hooks-global: warned con copia limpia"
# (3) también vigila una LIB {global,lib} copiada al global, NO solo kind=hook (la lógica git compartida driftada
#     es justo el drift silencioso a cazar): edítala en vivo → warn
printf 'LIB FUENTE\n' > "$HKGBR/brain/hooks/analizar-comando-git.sh"; touch -t 202401010000 "$HKGBR/brain/hooks/analizar-comando-git.sh"
printf 'LIB EDIT\n' > "$HKGHOME/.claude/hooks/analizar-comando-git.sh"; touch -t 202601010000 "$HKGHOME/.claude/hooks/analizar-comando-git.sh"
printf '%s' "$(hkg)" | grep -q 'EDITADOS EN VIVO' \
  && ok "drift-hooks-global: vigila también las LIBS {global,lib}, no solo kind=hook" || bad "drift-hooks-global: no vigiló una lib driftada"
cp "$HKGBR/brain/hooks/analizar-comando-git.sh" "$HKGHOME/.claude/hooks/analizar-comando-git.sh"; touch -r "$HKGBR/brain/hooks/analizar-comando-git.sh" "$HKGHOME/.claude/hooks/analizar-comando-git.sh"
# (4) un hook RETIRADO (dod-verificar) en el global NO lo vigila esta función (no es {global}) → silencio
printf 'RET SRC\n' > "$HKGBR/brain/hooks/dod-verificar.sh"
printf 'RET INST DISTINTO\n' > "$HKGHOME/.claude/hooks/dod-verificar.sh"
is_silent "$(hkg)" && ok "drift-hooks-global: un retirado distinto en el global NO se marca (correcto: no es {global})" || bad "drift-hooks-global: marcó un retirado"
# (5) fail-open: sin HOOKS-MANIFEST → silencio
rm -f "$HKGBR/brain/hooks/MANIFEST"
is_silent "$(hkg)" && ok "drift-hooks-global: sin HOOKS-MANIFEST → fail-open (silencio)" || bad "drift-hooks-global: habló sin manifiesto"
rm -rf "$HKGFIX"

# ── (b5d3c) drift_norms_global: gemelo de drift_hooks_global/drift_skills_global pero para el bloque de
# NORMAS de ~/.claude/CLAUDE.md vs brain/norms/global-claude-md.md. install-brain §(e) SÍ refresca el bloque
# en cada re-corrida, pero nada avisaba que hacía falta re-correrlo — un CLAUDE.md real podía seguir citando
# `recordar-dashboard`, ya retirado, como "un hook te lo recuerda". drift_norms_global es ese aviso.
NMGFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-nmg.XXXXXX")"
NMGHOME="$NMGFIX/home"; NMGBR="$NMGFIX/brain"
mkdir -p "$NMGHOME/.claude" "$NMGBR/brain/norms"
nmg() { ( HOME="$NMGHOME" CLAUDE_BRAIN_DIR="$NMGBR"; . "$HOOKS/drift-cerebro-comun.sh"; drift_norms_global ); }
# (1) sin CLAUDE.md global (bootstrap aún no corrió) → fail-open, silencio (NO es "desactualizado")
# NOTA de fixture: la fuente REAL (brain/norms/global-claude-md.md) empieza EXACTO en su línea 1 con
# "<!-- BEGIN cortex" (sin preámbulo) — install-brain copia el archivo COMPLETO entre marcadores, así que
# "instalado == fuente" solo tiene sentido comparando esa MISMA forma; un preámbulo antes del BEGIN en la
# fuente sintética rompería la comparación por una razón AJENA al drift real (nunca ocurre en la fuente
# real). Se replica esa forma aquí a propósito.
printf '%s\n' '<!-- BEGIN cortex (normas globales) -->' 'regla A' '<!-- END cortex -->' > "$NMGBR/brain/norms/global-claude-md.md"
is_silent "$(nmg)" && ok "drift-norms-global: sin ~/.claude/CLAUDE.md instalado → fail-open (silencio, no 'desactualizado')" || bad "drift-norms-global: habló sin CLAUDE.md instalado"
# (2) instalado BYTE-IDÉNTICO a la fuente (mismo bloque + sección personal fuera) → silencio (sin FP)
{ cat "$NMGBR/brain/norms/global-claude-md.md"; printf '\n# Mi sección personal\nnotas mías\n'; } > "$NMGHOME/.claude/CLAUDE.md"
is_silent "$(nmg)" && ok "drift-norms-global: bloque instalado == fuente (sección personal fuera, intacta) → silencio (sin FP)" || bad "drift-norms-global: warned con el bloque limpio"
# (3) la fuente CAMBIÓ (norma nueva/corregida) y el bloque instalado quedó ATRÁS → warn con remedio
printf '%s\n' '<!-- BEGIN cortex (normas globales) -->' 'regla A corregida' 'regla B nueva' '<!-- END cortex -->' > "$NMGBR/brain/norms/global-claude-md.md"
nmgout="$(nmg)"
printf '%s' "$nmgout" | grep -q 'DRIFT DE NORMAS' \
  && ok "drift-norms-global: fuente cambió → CAZA el drift del bloque instalado" || bad "drift-norms-global: no detectó que la fuente cambió"
# (5) fail-open: sin fuente (brain/norms/global-claude-md.md ausente) → silencio
rm -f "$NMGBR/brain/norms/global-claude-md.md"
is_silent "$(nmg)" && ok "drift-norms-global: sin fuente → fail-open (silencio)" || bad "drift-norms-global: habló sin fuente"
rm -rf "$NMGFIX"

# ── (b5d) sembrar-mini-develop: cada quien crea su rama personal de integración desde develop, y en GitLab queda protegida.
#    El remoto es un GitLab propio, por ssh con puerto y sin "gitlab" en el nombre; detrás hay un repo local. glab es falso: tiene sesión
#    solo en ese host, anota lo que se le pide y a qué servidor, y contesta según GL, con lo que imprimió glab 1.103.0 ante un servidor que responde 201 (ok), 409 (ya),
#    403 (permiso) o corta la conexión (corte).
SMFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-sm.XXXXXX")"; SMREPO="$SMFIX/clon"; mkdir -p "$SMFIX/bin" "$SMFIX/gitlab"
cat > "$SMFIX/bin/glab" <<SMGL
#!/bin/sh
case "\$*" in "config get token --host foro.empresa.mx") echo tok; exit ;; config*) exit ;; esac
echo "\$*" >> "$SMFIX/glab.log"; echo "\$GITLAB_HOST" > "$SMFIX/servidor"
case "\${GL:-ok}" in
  ok) echo '{"id": 1, "name": "DevelopAna"}';;
  ya) echo '{"message": "Protected branch DevelopAna already exists"}'; echo 'glab: Protected branch DevelopAna already exists (HTTP 409)' >&2; exit 1;;
  permiso) echo '{"message": "403 Forbidden"}'; echo 'glab: 403 Forbidden (HTTP 403)' >&2; exit 1;;
  corte) echo '  Post "http://gitlab.com/api/v4/projects/7/protected_branches": EOF.' >&2; exit 1;;
esac
SMGL
printf '#!/bin/bash\neval "$(printf %%s "${@: -1}" | sed "s#\x27/#\x27%s/gitlab/#")"\n' "$SMFIX" > "$SMFIX/bin/ssh-local"; chmod +x "$SMFIX/bin/"*; export GIT_SSH_COMMAND="$SMFIX/bin/ssh-local" GIT_SSH_VARIANT=ssh
sm() { : > "$SMFIX/glab.log"; (cd "$SMREPO" && PATH="$SMFIX/bin:$PATH" bash "$SCRIPT_DIR/sembrar-mini-develop.sh" "$@" 2>&1); }
smg() { git -C "$SMREPO" "$@"; }
sm_remoto() { git -C "$SMFIX/gitlab/remoto.git" for-each-ref --format='%(refname:short) %(objectname)' "refs/heads/$1"; }
git init -q --bare "$SMFIX/gitlab/remoto.git"; git clone -q ssh://git@foro.empresa.mx:2222/remoto.git "$SMREPO" 2>/dev/null
smg config user.email t@t; smg config user.name 'ana torres'; echo base > "$SMREPO/a.txt"; smg add a.txt; smg commit -qm base
smg branch -M trabajo; smg push -q origin trabajo

smout="$(sm)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$smout" | grep -q 'origin/develop' && [ -z "$(sm_remoto 'Develop*')" ]; } \
  && ok "sembrar-mini: en un repo sin develop no crea nada y dice qué falta" || bad "sembrar-mini: sin develop siguió adelante (rc=$rc); remoto: $(sm_remoto '*' | tr '\n' ' ')"

# la persona va adelante de develop, con un commit a medias y cambios sin guardar
smg push -q origin trabajo:develop; sm_dev="$(smg rev-parse trabajo)"; echo medias > "$SMREPO/b.txt"; smg add b.txt; smg commit -qm 'a medias'; echo 'sin guardar' >> "$SMREPO/a.txt"
smout="$(sm)"; rc=$?
{ [ $rc -eq 0 ] && [ "$(sm_remoto DevelopAnatorres | cut -d' ' -f2)" = "$sm_dev" ]; } \
  && ok "sembrar-mini: crea en el remoto la rama con el nombre de la persona, en el punto de develop y sin lo que tiene a medias" || bad "sembrar-mini: no creó DevelopAnatorres en develop (rc=$rc); remoto: $(sm_remoto '*' | tr '\n' ' '); dijo: $smout"

{ [ "$(smg rev-parse --abbrev-ref HEAD)" = trabajo ] && grep -q 'sin guardar' "$SMREPO/a.txt" && [ -n "$(sm_remoto DevelopAnatorres)" ]; } \
  && ok "sembrar-mini: la persona sigue en su rama y con sus cambios sin guardar" || bad "sembrar-mini: movió a la persona de rama o tocó sus cambios; está en $(smg rev-parse --abbrev-ref HEAD)"

{ grep -q 'protected_branches.*POST' "$SMFIX/glab.log" && [ "$(cat "$SMFIX/servidor")" = foro.empresa.mx ] && [ "$(tr ' ' '\n' < "$SMFIX/glab.log" | grep = | sort | tr '\n' ' ')" = "allow_force_push=true merge_access_level=30 name=DevelopAnatorres push_access_level=30 " ]; } \
  && ok "sembrar-mini: pide a GitLab proteger esa rama, con push y merge para desarrolladores" || bad "sembrar-mini: a GitLab le pidió: $(cat "$SMFIX/glab.log") (servidor: $(cat "$SMFIX/servidor"))"

# la mini ya tiene trabajo propio: volver a sembrar no la regresa a develop
smg commit -qam avance; smg push -q origin trabajo:DevelopAnatorres; sm_antes="$(sm_remoto '*')"
smout="$(sm)"; rc=$?
{ [ $rc -eq 0 ] && [ "$(sm_remoto '*')" = "$sm_antes" ] && [ "$(sm_remoto DevelopAnatorres | cut -d' ' -f2)" != "$(sm_remoto develop | cut -d' ' -f2)" ]; } \
  && ok "sembrar-mini: correrlo otra vez no toca el trabajo que ya tiene la mini" || bad "sembrar-mini: la segunda corrida cambió el remoto (rc=$rc): $(sm_remoto '*' | tr '\n' ' ')"

# develop, main y master no son la mini de nadie: aceptarlas abriría esa rama al push directo y forzado
sm_mal=""; for b in develop main master; do sm "$b" >/dev/null; rc=$?
  { [ $rc -ne 0 ] && [ ! -s "$SMFIX/glab.log" ] && [ "$(sm_remoto '*')" = "$sm_antes" ]; } || sm_mal="$sm_mal [$b: rc=$rc; a GitLab: $(cat "$SMFIX/glab.log")]"; done
[ -z "$sm_mal" ] && ok "sembrar-mini: no acepta develop, main ni master, y no les cambia la protección" || bad "sembrar-mini: tomó una rama base por mini:$sm_mal"

# lo que se le dice a la persona sobre la protección es lo que pasó
sm_mal=""; for c in "ok|PROTEGIDA" "ya|ya estaba protegida" "permiso|no pude protegerla" "corte|no pude protegerla"; do smout="$(GL="${c%%|*}" sm)"
  { printf '%s' "$smout" | grep -q "${c#*|}" && [ "$(printf '%s\n' "$smout" | grep -cE 'PROTEGIDA|ya estaba protegida|no pude protegerla')" = 1 ]; } || sm_mal="$sm_mal [${c%%|*}: $(printf '%s' "$smout" | tail -1 | cut -c1-90)]"; done
[ -z "$sm_mal" ] && ok "sembrar-mini: dice que la rama quedó protegida solo si es cierto" || bad "sembrar-mini: dio por protegida una rama que no lo está, o al revés:$sm_mal"

# en un servidor donde glab no tiene sesión no se adivina: la mini se crea, y se dice que falta protegerla
smg remote set-url origin ssh://git@otro.empresa.mx:2222/remoto.git; smout="$(sm DevelopBeto)"; rc=$?
{ [ $rc -eq 0 ] && [ -n "$(sm_remoto DevelopBeto)" ] && [ ! -s "$SMFIX/glab.log" ] && printf '%s' "$smout" | grep -q "protege 'DevelopBeto' a mano" && ! printf '%s' "$smout" | grep -q PROTEGIDA; } \
  && ok "sembrar-mini: en un foro que nadie reconoce crea la mini, no le pide nada a glab y dice que falta protegerla" || bad "sembrar-mini: en un foro desconocido adivinó, o calló que la mini quedó sin proteger (rc=$rc); a GitLab: $(cat "$SMFIX/glab.log"); dijo: $smout"
unset GIT_SSH_COMMAND GIT_SSH_VARIANT; rm -rf "$SMFIX"

# ── (b5e) barrer-ramas: TRIGGER throttled del barrido de ramas (fail-open, lanza, throttle) ──
echo ""
echo "== (b5e) barrer-ramas: da trigger al barrido (fail-open sin git/remoto; lanza; throttle) =="
BRFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-br.XXXXXX")"
BRHOME="$BRFIX/home"; BRHOOKS="$BRFIX/hooks"; BRREPO="$BRFIX/repo"
mkdir -p "$BRHOME" "$BRHOOKS" "$BRREPO"
# Copia el hook + un STUB del dispatcher limpiar.sh junto a él: dirname resuelve a ESTA carpeta → usa el
# stub (sin red). Un solo archivo, dispatcha por $1 (ramas|worktrees) — igual que el limpiar.sh real.
cp "$HOOKS/barrer-ramas.sh" "$BRHOOKS/barrer-ramas.sh"
cat > "$BRHOOKS/limpiar.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in
  ramas)     touch "$BRFIX/.barrido" ;;
  worktrees) touch "$BRFIX/.barrido-wt" ;;
esac
EOF
chmod +x "$BRHOOKS/limpiar.sh"
br() { printf '%s' '{"source":"startup"}' | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRREPO" bash "$BRHOOKS/barrer-ramas.sh"; }
# poll acotado por un marker (los barredores corren detached vía nohup → esperamos su touch, ~ms)
_wait_marker() { local f="$1" i=0; while [ "$i" -lt 40 ]; do [ -f "$f" ] && return 0; i=$((i+1)); sleep 0.05; done; return 1; }
# (1) no es repo git → silencio (fail-open, no estorba)
is_silent "$(br)" && ok "barrer-ramas: no-git → silencio" || bad "barrer-ramas: habló fuera de un repo git"
git -C "$BRREPO" init -q >/dev/null 2>&1
# (2) repo SIN remoto → silencio (sin remoto no hay ramas squasheadas-y-borradas que barrer)
is_silent "$(br)" && ok "barrer-ramas: repo sin remoto → silencio" || bad "barrer-ramas: habló sin remoto"
git -C "$BRREPO" remote add origin /tmp/fake-no-red >/dev/null 2>&1   # URL fake: el hook nunca la contacta
# (3) con remoto y sin stamp → LANZA: SessionStart válido + escribe el stamp de throttle
brout="$(br)"
printf '%s' "$brout" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"' >/dev/null 2>&1 \
  && ok "barrer-ramas: con remoto y sin throttle → emite SessionStart válido" || bad "barrer-ramas: JSON inválido; got: $brout"
# 1b: la MISMA corrida lanzó AMBOS barredores (ramas + worktrees), detached → poll por sus markers
_wait_marker "$BRFIX/.barrido"    && ok "barrer-ramas: lanzó limpiar-ramas (marker)" || bad "barrer-ramas: no lanzó limpiar-ramas"
_wait_marker "$BRFIX/.barrido-wt" && ok "barrer-ramas: 1b — lanzó TAMBIÉN limpiar-worktrees (marker)" || bad "barrer-ramas: 1b — no lanzó limpiar-worktrees"
# (4) throttle: 2ª corrida inmediata → silencio (stamp fresco)
is_silent "$(br)" && ok "barrer-ramas: throttle — 2ª corrida inmediata → silencio" || bad "barrer-ramas: no respetó el throttle"
# ── Vía (B): trigger AL PUNTO DE MERGE (PostToolUse/Bash). Necesita analizar-comando-git.sh a un lado. ──
cp "$HOOKS/analizar-comando-git.sh" "$BRHOOKS/analizar-comando-git.sh"
brm() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRREPO" bash "$BRHOOKS/barrer-ramas.sh"; }
# (5a) un Bash que NO es merge (la inmensa mayoría) → silencio. Va antes del primer merge: después callaría por el debounce.
is_silent "$(brm 'ls -la')" && ok "barrer-ramas(B): Bash no-merge → silencio" || bad "barrer-ramas(B): habló con un Bash que no era merge"
# (5) un `gh pr merge` → LANZA aunque el stamp de SessionStart esté FRESCO (vías independientes): PostToolUse
#     válido + mensaje de merge + stamp .merge propio.
mout="$(brm 'gh pr merge 123 --squash')"
printf '%s' "$mout" | jq -e '.hookSpecificOutput.hookEventName == "PostToolUse"' >/dev/null 2>&1 \
  && ok "barrer-ramas(B): merge de MR/PR → emite PostToolUse válido (independiente del throttle SessionStart)" || bad "barrer-ramas(B): JSON inválido; got: $mout"
# (7) debounce: 2º merge inmediato → silencio (el barrido recién lanzado ya cubre este)
is_silent "$(brm 'glab mr merge 7 --squash')" && ok "barrer-ramas(B): debounce — 2º merge inmediato → silencio" || bad "barrer-ramas(B): no respetó el debounce del merge"

# ── (8) FIX-1 / C-1 · CAUSA RAÍZ del reguero ──────────────────
# Si la vía (B) resolviera ROOT de CLAUDE_PROJECT_DIR — el repo de la SESIÓN — cuando el merge puede ocurrir
# en OTRO repo, el hook diría "barriendo…" y barrería el repo EQUIVOCADO (un repo nunca sellaría su stamp en
# ~/.claude/memory/.barrer-ramas/ mientras un merge suyo sella el de otro). La pieza correcta (acg_target_dir)
# ya la usan los otros git-guards. Oráculo del EFECTO (no solo del stamp): el stub registra EN QUÉ directorio
# lo lanzaron.
BRA="$BRFIX/repoA"; BRB="$BRFIX/repoB"
mkdir -p "$BRA" "$BRB"
for _r in "$BRA" "$BRB"; do
  git -C "$_r" init -q >/dev/null 2>&1
  git -C "$_r" remote add origin /tmp/fake-no-red >/dev/null 2>&1
done
cat > "$BRHOOKS/limpiar.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in
  ramas)     pwd > "$BRFIX/.donde-barrio" ;;
  worktrees) : ;;
esac
EOF
chmod +x "$BRHOOKS/limpiar.sh"
# brm2 CMD CWD — payload PostToolUse/Bash con `.cwd` (como lo manda el harness), CLAUDE_PROJECT_DIR = repoB
brm2() { printf '%s' "{\"tool_name\":\"Bash\",\"cwd\":\"$2\",\"tool_input\":{\"command\":\"$1\"}}" \
           | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRB" bash "$BRHOOKS/barrer-ramas.sh"; }
_mismo_dir() {  # compara dos rutas por su forma FÍSICA (macOS: /var → /private/var)
  local a b; a="$(cd "$1" 2>/dev/null && pwd -P)"; b="$(cd "$2" 2>/dev/null && pwd -P)"
  [ -n "$a" ] && [ "$a" = "$b" ]
}
# (8a) `cd <repoA> && gh pr merge …` con CLAUDE_PROJECT_DIR=repoB → el barrido cae en repoA
rm -f "$BRFIX/.donde-barrio"
brm2 'cd '"$BRA"' && gh pr merge 1 --squash --delete-branch' "$BRA" >/dev/null 2>&1
_wait_marker "$BRFIX/.donde-barrio"
_mismo_dir "$(cat "$BRFIX/.donde-barrio" 2>/dev/null || echo /nonexistent)" "$BRA" \
  && ok "FIX-1: limpiar-ramas se LANZÓ dentro de repoA (efecto, no solo el stamp)" \
  || bad "FIX-1: limpiar-ramas corrió en '$(cat "$BRFIX/.donde-barrio" 2>/dev/null)' en vez de repoA"
# (8b) sin `cd` en el comando, el `.cwd` del payload manda sobre CLAUDE_PROJECT_DIR (merge corrido desde el repo).
rm -rf "$BRFIX/.donde-barrio" "$BRHOME/.claude/memory/.barrer-ramas"
brm2 'gh pr merge 2 --squash --delete-branch' "$BRA" >/dev/null 2>&1
_wait_marker "$BRFIX/.donde-barrio"
_mismo_dir "$(cat "$BRFIX/.donde-barrio" 2>/dev/null || echo /nonexistent)" "$BRA" \
  && ok "FIX-1: sin cd, se barre el repo del .cwd del payload (repoA), no el de CLAUDE_PROJECT_DIR" \
  || bad "FIX-1: sin cd, barrió '$(cat "$BRFIX/.donde-barrio" 2>/dev/null)' en vez del .cwd del payload"
# (8c) al abrir sesión no hay comando que analizar: se barre CLAUDE_PROJECT_DIR.
rm -f "$BRFIX/.donde-barrio"
printf '%s' '{"source":"startup"}' | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRB" bash "$BRHOOKS/barrer-ramas.sh" >/dev/null 2>&1
_wait_marker "$BRFIX/.donde-barrio"
_mismo_dir "$(cat "$BRFIX/.donde-barrio" 2>/dev/null || echo /nonexistent)" "$BRB" \
  && ok "FIX-1 control: al abrir sesión se barre CLAUDE_PROJECT_DIR" \
  || bad "FIX-1 control: al abrir sesión barrió '$(cat "$BRFIX/.donde-barrio" 2>/dev/null)' en vez de CLAUDE_PROJECT_DIR"
rm -rf "$BRFIX"

# ── (b5e2) barrer-ramas: A-5 — lanzar() corre limpiar-worktrees ANTES que limpiar-ramas (SECUENCIAL) ──
echo ""
echo "== (b5e2) barrer-ramas: A-5 — lanzar() corre limpiar-worktrees ANTES que limpiar-ramas (una sola pasada, no en paralelo) =="
# Antes: 'nohup … &' para CADA uno → corrían en paralelo. limpiar-ramas fotografía qué ramas siguen
# checked-out en un worktree AL ARRANCAR; si limpiar-worktrees libera un worktree DESPUÉS de esa foto, la
# rama queda protegida un ciclo entero. Los stubs registran su nombre + un timestamp en ns en un log
# compartido — si worktrees no corre ANTES, el orden (o el timestamp) no lo demuestra.
A5FIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-a5.XXXXXX")"
A5HOME="$A5FIX/home"; A5HOOKS="$A5FIX/hooks"; A5REPO="$A5FIX/repo"
mkdir -p "$A5HOME" "$A5HOOKS" "$A5REPO"
git -C "$A5REPO" init -q >/dev/null 2>&1
git -C "$A5REPO" remote add origin /tmp/fake-no-red-a5 >/dev/null 2>&1
cp "$HOOKS/barrer-ramas.sh" "$A5HOOKS/barrer-ramas.sh"
ORDERLOG="$A5FIX/orden.log"
# Diseño que SÍ discrimina paralelo de secuencial (un simple "quién escribe primero" NO alcanza: si el
# stub de ramas duerme y el de worktrees no, worktrees siempre "gana" la carrera aunque corran en
# paralelo — eso hacía que esta prueba pasara incluso contra el código VIEJO). En cambio: el stub de
# worktrees duerme y AL TERMINAR dej a un marker "wt-done"; el stub de ramas, SIN dormir, revisa AL
# ARRANCAR si "wt-done" ya existe — eso solo es cierto si de verdad ESPERÓ a que worktrees terminara
# (secuencial, mismo proceso). En paralelo, ramas arranca casi al mismo tiempo que worktrees y el marker
# aún no existe.
WTDONE="$A5FIX/wt-done"
# Un solo dispatcher stub (como el limpiar.sh real): dispatcha por $1, worktrees duerme y deja el marker,
# ramas revisa el marker AL ARRANCAR (sin dormir) — solo ve "secuencial" si de verdad esperó.
cat > "$A5HOOKS/limpiar.sh" <<'STUBEOF'
#!/usr/bin/env bash
case "$1" in
  worktrees)
    sleep 0.3
    touch "$(dirname "$0")/../wt-done"
    ;;
  ramas)
    if [ -f "$(dirname "$0")/../wt-done" ]; then
      printf 'secuencial\n' >> "$(dirname "$0")/../orden.log"
    else
      printf 'paralelo\n' >> "$(dirname "$0")/../orden.log"
    fi
    ;;
esac
STUBEOF
chmod +x "$A5HOOKS/limpiar.sh"
printf '%s' '{"source":"startup"}' | HOME="$A5HOME" CLAUDE_PROJECT_DIR="$A5REPO" bash "$A5HOOKS/barrer-ramas.sh" >/dev/null 2>&1
_wait_archivo() { local f="$1" i=0; while [ "$i" -lt 40 ]; do [ -s "$f" ] && return 0; i=$((i+1)); sleep 0.05; done; return 1; }
_wait_archivo "$ORDERLOG"
veredicto="$(cat "$ORDERLOG" 2>/dev/null)"
[ "$veredicto" = "secuencial" ] \
  && ok "A-5: limpiar-ramas arrancó DESPUÉS de que limpiar-worktrees terminara (secuencial, misma pasada — no en paralelo)" \
  || bad "A-5: no corrieron secuenciales (limpiar-ramas no esperó a limpiar-worktrees); got: '$veredicto'"
rm -rf "$A5FIX"

# (b5g) recordar-cosechar NUDGE: el nudge INCONDICIONAL viejo se retiró (puramente advisory, se ignoraba;
# su regla subió a norma en global-claude-md.md § "Ninguna DECISIÓN se queda solo en el chat"). El rediseño
# (sync bidireccional) lo RESTAURÓ ATADO al sync real: solo avisa cuando el espejo mueve ≥1 pendiente vivo —
# no en cada Stop. Se prueba en (b5g2) caso nudge.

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

# (b5h) recordar-unificar-cerebro: RETIRADO (puramente advisory, se ignoraba). Su regla subió a norma en
# brain/norms/global-claude-md.md § "Modelo MINI-DEVELOP".

# ── (b5f) verificar-cerebro: DOCTOR de instalación por-máquina (sano→exit 0, roto→exit 1) ──
echo ""
echo "== (b5f) verificar-cerebro: doctor por-máquina (hooks instalados+cableados+jq) =="
VCFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-vc.XXXXXX")"
VCHOME="$VCFIX/home"; VCBRAIN="$VCFIX/clon"
mkdir -p "$VCHOME/.claude/hooks" "$VCBRAIN/brain/hooks"
# MANIFEST minimal CONTROLADO: un hook global (se exige instalado+cableado) + un script (no se exige cableado)
printf '%s\n' 'foo   global  hook' 'baz   global  script' > "$VCBRAIN/brain/hooks/MANIFEST"
vc() { HOME="$VCHOME" CLAUDE_BRAIN_DIR="$VCBRAIN" bash "$HOOKS/verificar-cerebro.sh" "${1:-}"; }
# (1) SANO: foo.sh instalado + cableado en settings.json → exit 0 y dice "sano"
: > "$VCHOME/.claude/hooks/foo.sh"
printf '{"hooks":{"SessionStart":[{"hooks":[{"command":"bash foo.sh"}]}]}}' > "$VCHOME/.claude/settings.json"
vout="$(vc 2>&1)"; vrc=$?
{ [ "$vrc" = 0 ] && printf '%s' "$vout" | grep -q 'sano'; } \
  && ok "verificar-cerebro: instalación sana → exit 0" || bad "verificar-cerebro: esperaba sano/0; rc=$vrc; out=$vout"
# (2) ROTO: el hook existe pero NO está cableado en settings.json → exit 1 y lo señala
printf '{"hooks":{}}' > "$VCHOME/.claude/settings.json"
vout2="$(vc 2>&1)"; vrc2=$?
{ [ "$vrc2" = 1 ] && printf '%s' "$vout2" | grep -q 'NO cableado'; } \
  && ok "verificar-cerebro: hook sin cablear → exit 1 + lo señala" || bad "verificar-cerebro: esperaba fallo/1 por cableado; rc=$vrc2"
# (3) ROTO: falta el .sh instalado → exit 1
rm -f "$VCHOME/.claude/hooks/foo.sh"
printf '{"hooks":{"SessionStart":[{"hooks":[{"command":"bash foo.sh"}]}]}}' > "$VCHOME/.claude/settings.json"
if vc >/dev/null 2>&1; then bad "verificar-cerebro: esperaba fallo/1 por .sh faltante"; else ok "verificar-cerebro: hook sin instalar → exit 1"; fi
rm -rf "$VCFIX"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b6) aviso-contexto: HUB que HACE — umbral ALTO/CRÍTICO, dispara el checkpoint mecánico, no gotea (rediseño 2026-09-17) =="
# Contrato: el hook DEJA de reportar cada 5% y de deferir ("tú decides"). SILENCIO total bajo el umbral
# ALTO (80% del punto REAL de compact = GOV); al CRUZARLO EJECUTA el checkpoint MECÁNICO (vuelca el andamio
# a disco, cero tokens de modelo) y emite UNA orden; UNA escalada más al CRÍTICO (92%). El denominador es el
# punto real (autoCompactWindow si el auto-compact está ACTIVO; si no, la ventana del modelo) y NO miente
# cuando autoCompactEnabled=false. Cada aserción marcada [↯viejo] FALLA contra un hook que gotee por escalón
# de 5% y nunca dispare un checkpoint, y pasa con este contrato.
ACHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-achome.XXXXXX")"   # HOME aislado: la capa user real no contamina
BRAINREPO="$SCRIPT_DIR/.."                                     # trae bin/checkpoint-mecanico.js → el disparo es REAL
# ac_run <ctx> <window|''> <settingsjson|''> [sid] → deja el mensaje en $ACMSG y el root usado en $ACLAST
ac_run() {
  local ctx="$1" win="$2" set="$3" sid="${4:-s1}" root
  root="$(mktemp -d "${TMPDIR:-/tmp}/brain-ac.XXXXXX")/r"; mkdir -p "$root/.claude/memory"
  [ -n "$set" ] && printf '%s' "$set" > "$root/.claude/settings.json"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"hola"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$ctx}}}" > "$root/t.jsonl"
  local envw=(); [ -n "$win" ] && envw=(AVISO_CONTEXTO_WINDOW_TOKENS="$win")
  # bash-3.2-safe: "${envw[@]}" sobre un array VACÍO bajo `set -u` lanza "unbound variable" en bash <4.4
  # (el /bin/bash 3.2 de macOS) → mataba la substitución ANTES de correr el hook en los casos win="" (ventana
  # derivada del modelo) → ACMSG vacío (los 15 FP de b6). El idiom ${arr[@]+"${arr[@]}"} expande a nada sin error.
  ACMSG="$(printf '%s' "{\"session_id\":\"$sid\",\"transcript_path\":\"$root/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" ${envw[@]+"${envw[@]}"} CLAUDE_PROJECT_DIR="$root" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty')"
  ACLAST="$root"
}

# ── (a) NO gotea: silencio total bajo el umbral, aunque el ctx trepe muchos escalones de 5% ──
GOTEO_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-goteo.XXXXXX")/r"; mkdir -p "$GOTEO_ROOT/.claude/memory"
ac_step() { # $1=ctx, MISMA sesión/root, ventana 1M forzada
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$GOTEO_ROOT/t.jsonl"
  printf '%s' "{\"session_id\":\"goteo\",\"transcript_path\":\"$GOTEO_ROOT/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$GOTEO_ROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
goteo=0
for c in 300000 400000 500000 600000 700000 750000 780000; do   # 30%→78% de 1M, subiendo
  [ -n "$(ac_step "$c")" ] && goteo=1
done
[ "$goteo" = 0 ] \
  && ok "[↯viejo] b6a: barrido 30%→78% (misma sesión) → SILENCIO TOTAL, no gotea (el viejo emitía en CADA escalón de 5%)" \
  || bad "b6a: el hook emitió por debajo del umbral ALTO (¿volvió el goteo por escalón?)"
rm -rf "$(dirname "$GOTEO_ROOT")"

# ── (b) al umbral DISPARA el checkpoint mecánico (andamio a disco) + orden, no reporte ──
ac_run 700000 1000000 ""
{ [ -z "$ACMSG" ] && [ ! -f "$ACLAST/.claude/memory/hilo-mental-actual.andamio.md" ]; } \
  && ok "[↯viejo] b6b: bajo el umbral (70% de 1M) → SILENCIO y SIN checkpoint (no dispara nada)" \
  || bad "b6b: por debajo del umbral habló o disparó un checkpoint; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"
ac_run 820000 1000000 ""
{ printf '%s' "$ACMSG" | grep -q '/checkpoint' && printf '%s' "$ACMSG" | grep -q '/compact'; } && ok "b6b: cruza el umbral ALTO (82%) → ordena /checkpoint y /compact" || bad "b6b: al cruzar el umbral ALTO no ordenó /checkpoint y /compact; got: $ACMSG"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do [ -f "$ACLAST/.claude/memory/hilo-mental-actual.andamio.md" ] && break; sleep 0.3; done
[ -s "$ACLAST/.claude/memory/hilo-mental-actual.andamio.md" ] \
  && ok "[↯viejo] b6b: cruza el umbral → DISPARA el checkpoint mecánico (andamio volcado a disco, cero tokens) — el viejo nunca hacía trabajo" \
  || bad "b6b: el andamio NO apareció al cruzar el umbral (el hook no disparó el checkpoint mecánico)"
rm -rf "$(dirname "$ACLAST")"

# ── escalada ALTO→CRÍTICO y re-arme tras compact (una sola escalada, sin goteo dentro de banda) ──
ESC_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-esc.XXXXXX")/r"; mkdir -p "$ESC_ROOT/.claude/memory"
ac_esc() { # $1=ctx, MISMA sesión/root, ventana 1M
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$ESC_ROOT/t.jsonl"
  printf '%s' "{\"session_id\":\"esc\",\"transcript_path\":\"$ESC_ROOT/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$ESC_ROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
e1="$(ac_esc 820000)"   # cruza ALTO (82%) → emite (banda 1)
e2="$(ac_esc 850000)"   # sigue en banda 1 (85% < 92%) → SILENCIO (no gotea dentro de banda)
e3="$(ac_esc 940000)"   # cruza CRÍTICO (94%) → escala (banda 2)
e4="$(ac_esc 960000)"   # sigue en banda 2 → SILENCIO
{ [ -n "$e1" ] && [ -z "$e2" ] && [ -n "$e3" ] && [ -z "$e4" ]; } \
  && ok "[↯viejo] b6-escalada: ALTO emite, 85% CALLA (misma banda), CRÍTICO escala, 96% CALLA — a lo sumo 2 disparos, sin goteo" \
  || bad "b6-escalada: cadencia mal (e1=$e1 · e2=$e2 · e3=$e3 · e4=$e4)"
printf '%s' "$e3" | grep -q '🚨' \
  && ok "b6-escalada: el disparo CRÍTICO va en tono más urgente (🚨 RAYANDO el compact)" || bad "b6-escalada: el crítico no escaló el tono; got: $e3"
e5="$(ac_esc 300000)"   # ctx baja (compact) → banda 0 → silencio y RE-ARMA
e6="$(ac_esc 820000)"   # vuelve a subir → emite de nuevo
{ [ -z "$e5" ] && [ -n "$e6" ]; } \
  && ok "b6-escalada: tras compact (ctx baja) se RE-ARMA sola → vuelve a disparar al re-cruzar el umbral" || bad "b6-escalada: no se re-armó (e5=$e5 · e6=$e6)"
rm -rf "$(dirname "$ESC_ROOT")"

# ── (c) DENOMINADOR = el punto REAL de compact (mockea autoCompactWindow) ──
# ctx 760K con autoCompactWindow 900K en un modelo 1M: el CLI corta en 867K → va al 87% de ahí.
ac_run 760000 "" '{"model":"claude-opus-4-8","autoCompactWindow":900000,"autoCompactEnabled":true}'
printf '%s' "$ACMSG" | grep -q '~87% de tu punto de compact 867K' \
  && ok "b6c: 760K → 87% del punto de compact (867K), no de autoCompactWindow ni de la ventana del modelo" \
  || bad "b6c: no midió contra el punto de compact; got: $ACMSG"
printf '%s' "$ACMSG" | grep -q 'ventana del modelo: 1000K' \
  && ok "b6c: la ventana del modelo (1000K) va como dato extra honesto" || bad "b6c: perdió la ventana del modelo como dato extra; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# (c2) El override adelanta el corte: con 95 el aviso crítico llega antes de los 883K donde el CLI corta de verdad.
acov() { ac_run "$1" "" "{\"model\":\"claude-opus-4-8\",\"autoCompactWindow\":950000,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"$2\"}}"; rm -rf "$(dirname "$ACLAST")"; }
acov 815000 95; printf '%s' "$ACMSG" | grep -q 'RAYANDO' && printf '%s' "$ACMSG" | grep -q '~92% de tu punto de compact 883K' \
  && ok "b6c2: override 95 en settings, 815K → aviso crítico contra 883K" || bad "b6c2: override 95 a 815K no dio el aviso crítico; got: $ACMSG"
acov 700000 95; [ -z "$ACMSG" ] && ok "b6c2: override 95, 700K → silencio" || bad "b6c2: override 95 avisó a 700K; got: $ACMSG"
acov 800000 100; printf '%s' "$ACMSG" | grep -q 'punto de compact 917K' && ok "b6c2: override 100 → el corte es 917K, no 950K" || bad "b6c2: override 100 no dio 917K; got: $ACMSG"
acov 600000 70; printf '%s' "$ACMSG" | grep -q 'punto de compact 651K' && ok "b6c2: override 70, 600K → avisa antes de los 651K" || bad "b6c2: override 70 calló a 600K; got: $ACMSG"
# el entorno del proceso manda sobre settings
ACMSG=""; export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=70; acov 600000 100; unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
printf '%s' "$ACMSG" | grep -q 'punto de compact 651K' && ok "b6c2: el override del entorno manda sobre el de settings" || bad "b6c2: ignoró el override del entorno; got: $ACMSG"
# (c3) contra la realidad: la línea compact_boundary es la que escribe el CLI (2.1.352), con otro número de tokens
acmed() { local r; r="$(mktemp -d "${TMPDIR:-/tmp}/brain-acm.XXXXXX")"; mkdir -p "$r/.claude/memory"
  printf '%s' '{"model":"claude-opus-4-8","autoCompactWindow":950000,"env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"95"}}' > "$r/.claude/settings.json"
  printf '%s\n' '{"parentUuid":null,"isSidechain":false,"type":"system","subtype":"compact_boundary","content":"Conversation compacted","level":"info","compactMetadata":{"trigger":"'"$2"'","preTokens":'"$1"',"postTokens":39554,"durationMs":75733}}' '{"message":{"usage":{"cache_read_input_tokens":820000}}}' > "$r/t.jsonl"
  printf '{"session_id":"m","transcript_path":"%s"}' "$r/t.jsonl" | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" CLAUDE_PROJECT_DIR="$r" bash "$HOOKS/aviso-contexto.sh" | jq -r '.hookSpecificOutput.additionalContext // empty'; rm -rf "$r"; }
o="$(acmed 760000 auto)"; printf '%s' "$o" | grep -q 'cortó en 760K, no en 883K' && ok "b6c3: el último compact automático cayó lejos de lo calculado → lo dice" || bad "b6c3: calló un corte real lejos del calculado; got: $o"
o="$(acmed 884500 auto)"; case "$o" in *'cortó en'*) bad "b6c3: avisó con un corte real que cuadra; got: $o" ;; *'883K'*) ok "b6c3: el corte real cuadra → sin advertencia" ;; *) bad "b6c3: no emitió el aviso; got: $o" ;; esac
o="$(acmed 500000 manual)"; case "$o" in *'cortó en'*) bad "b6c3: tomó un /compact manual como corte del CLI; got: $o" ;; *'883K'*) ok "b6c3: un /compact manual no cuenta como corte del CLI" ;; *) bad "b6c3: no emitió el aviso; got: $o" ;; esac

# ── (d) RESPETA autoCompactEnabled=false — no miente sobre el auto-compact ──
# 850K = 85% de la ventana del modelo (claude-opus-4-8 = 1M CONOCIDO). Con el auto-compact APAGADO, ACW no
# gobierna y el corte NO es automático: el mensaje dice la VERDAD y NUNCA afirma "el auto-compact ... dispara
# al llenarse la ventana" (la línea FIJA que el hook viejo imprimía SIEMPRE, mintiendo cuando estaba apagado).
ac_run 850000 "" '{"model":"claude-opus-4-8","autoCompactWindow":900000,"autoCompactEnabled":false}'
{ printf '%s' "$ACMSG" | grep -qi 'auto-compact APAGADO' && ! printf '%s' "$ACMSG" | grep -q 'cortará'; } \
  && ok "b6d: autoCompactEnabled=false → dice 'auto-compact APAGADO → el corte lo decides tú'" \
  || bad "b6d: no comunicó que el auto-compact está apagado; got: $ACMSG"
printf '%s' "$ACMSG" | grep -q '~85% de tu ventana 1000K' \
  && ok "b6d: ACW no gobierna con el auto-compact apagado → mide contra la ventana del modelo (85% de 1000K)" \
  || bad "b6d: usó autoCompactWindow como techo pese al auto-compact apagado; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# ── (b6-ventana) detección de la VENTANA del modelo, leída en el denominador nombrado ──
acden() { ac_run "$1" "" "{\"model\":\"$2\"}"; printf '%s' "$ACMSG"; }
printf '%s' "$(acden 850000 'opus[1m]')" | grep -q 'tu ventana 1000K' \
  && ok "b6-ventana: marcador '[1m]' → 1000K" || bad "b6-ventana: [1m] mal derivado"
b6v_unk="$(acden 170000 'opus')"
[ -z "$b6v_unk" ] \
  && ok "b6-ventana: modelo DESCONOCIDO (sin [1m] ni listado) → SIN ventana → SILENCIO (ya no inventa 200K)" \
  || bad "b6-ventana: un modelo desconocido inventó ventana y emitió; got: $b6v_unk"
for nativo in claude-opus-4-8 claude-opus-5 claude-opus-4-7 claude-sonnet-5 claude-fable-5 claude-mythos-5; do
  printf '%s' "$(acden 850000 "$nativo")" | grep -q 'tu ventana 1000K' \
    && ok "b6-ventana 1M-nativo: $nativo → 1000K" || bad "b6-ventana 1M-nativo: $nativo NO detectado como 1M"
done
b6v_s45="$(acden 170000 'claude-sonnet-4-5')"
[ -z "$b6v_s45" ] \
  && ok "b6-ventana: sonnet-4-5 (parecido pero NO listado) → DESCONOCIDO → SILENCIO (ni 1M por error ni 200K inventado)" \
  || bad "b6-ventana: sonnet-4-5 derivó una ventana que no debía; got: $b6v_s45"

# ── (b6-invariante) modelo DESCONOCIDO → NO se inventa ventana, ni con ctx enorme ("si no sabe, que no
# invente"). Un código que cayera a 200K y, por el invariante físico, promoviera a 1M, EMITIRÍA; aquí calla.
# Estos asertos FALLAN contra ese código. La auto-corrección física sigue viva SOLO cuando la ventana YA se
# estableció por EVIDENCIA (override/[1m]/modelo listado) — se ejercita en b6-escape-hatch. ──
b6i_big="$(acden 850000 'opus')"
[ -z "$b6i_big" ] \
  && ok "b6-invariante: modelo desconocido + ctx 850K → SILENCIO (no inventa 200K ni promueve a 1M)" \
  || bad "b6-invariante: inventó ventana para un modelo desconocido y emitió; got: $b6i_big"

# ── (b6-transcript) la VENTANA se deriva del MODELO DE RUNTIME del transcript, no solo de settings.json ──
# Causa del FP 200K REAL (vivido en vivo): el modelo elegido en runtime (p. ej. Opus 5.5) NO queda escrito en
# settings.json → sin leer el transcript, model="" → desconocido → hoy SILENCIO (antes: default 200K → urgencia
# falsa en una sesión de 1M con ctx<200K). Fix: leer .message.model del transcript (gana sobre settings.json).
actx() { # $1=ctx $2=model-en-transcript $3=settings(o '') → deja ACMSG/ACLAST
  local R; R="$(mktemp -d "${TMPDIR:-/tmp}/brain-actx.XXXXXX")/r"; mkdir -p "$R/.claude/memory"
  [ -n "$3" ] && printf '%s' "$3" > "$R/.claude/settings.json"
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' \
    "{\"type\":\"assistant\",\"isSidechain\":false,\"message\":{\"model\":\"$2\",\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$R/t.jsonl"
  ACMSG="$(printf '%s' "{\"session_id\":\"stx-$RANDOM\",\"transcript_path\":\"$R/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" CLAUDE_PROJECT_DIR="$R" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty')"
  ACLAST="$R"
}
actx 850000 'claude-opus-5-5' ''
printf '%s' "$ACMSG" | grep -q 'tu ventana 1000K' \
  && ok "b6-transcript: Opus5.5@850K → ventana 1M DERIVADA DEL TRANSCRIPT (85% emite)" \
  || bad "b6-transcript: no derivó 1M del modelo del transcript; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"
actx 850000 'claude-opus-5-5' '{"model":"claude-haiku-4-5"}'
printf '%s' "$ACMSG" | grep -q 'tu ventana 1000K' \
  && ok "b6-transcript: el modelo de runtime del transcript (opus-5, listado 1M) GANA sobre settings.json (haiku, no listado)" \
  || bad "b6-transcript: settings.json pisó al modelo de runtime del transcript; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# (b6-transcript-synthetic) C3/A3: un modelo "<synthetic>" (límite de sesión / error
# de API / interrupción) NO debe TAPAR el último modelo REAL anterior. Transcript: assistant opus-5-5 (1M) y
# LUEGO assistant <synthetic>; con ctx 850K el reduce salta "<synthetic>" → deriva 1M del opus-5-5 → EMITE 85%.
SYNR="$(mktemp -d "${TMPDIR:-/tmp}/brain-syn.XXXXXX")/r"; mkdir -p "$SYNR/.claude/memory"
printf '%s\n' \
  '{"type":"user","message":{"role":"user"}}' \
  '{"type":"assistant","isSidechain":false,"message":{"model":"claude-opus-5-5","usage":{"cache_read_input_tokens":850000}}}' \
  '{"type":"assistant","isSidechain":false,"message":{"model":"<synthetic>","usage":{"cache_read_input_tokens":850000}}}' > "$SYNR/t.jsonl"
SYNMSG="$(printf '%s' "{\"session_id\":\"syn\",\"transcript_path\":\"$SYNR/t.jsonl\"}" \
  | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" CLAUDE_PROJECT_DIR="$SYNR" bash "$HOOKS/aviso-contexto.sh" \
  | jq -r '.hookSpecificOutput.additionalContext // empty')"
printf '%s' "$SYNMSG" | grep -q 'tu ventana 1000K' \
  && ok "b6-transcript: '<synthetic>' NO tapa el modelo real anterior (opus-5-5 → 1M, emite 85%)" \
  || bad "b6-transcript: '<synthetic>' tapó el modelo real → ventana perdida/silencio; got: $SYNMSG"
rm -rf "$(dirname "$SYNR")"

# ── (b6-escape-hatch) AVISO_CONTEXTO_WINDOW_TOKENS fija la ventana, distinto del fallback del invariante ──
ac_run 425000 500000 ""
printf '%s' "$ACMSG" | grep -q 'tu ventana 500K' \
  && ok "b6-escape-hatch: WINDOW_TOKENS=500K forzada (85%) → respeta 500K" || bad "b6-escape-hatch: no respetó el override; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# ── (b6-estado-fuera) los sellos de throttle van bajo $HOME/.claude/state/<cksum>, no dentro del repo ──
# El canal del usuario es `git status` del repo: debe quedar limpio de sellos.
ac_run 820000 1000000 ""
b6ef_root="$ACLAST"; b6ef_state="$( HOME="$ACHOME" cortex_state_dir "$b6ef_root" )"
{ [ -n "$ACMSG" ] && [ -z "$(find "$b6ef_root/.claude" -name '.contexto-aviso*' -o -name '.cuota-fetch-forzado' 2>/dev/null)" ]; } \
  && ok "b6-estado-fuera: con banda cruzada, el repo queda SIN sellos de throttle (git status limpio)" \
  || bad "b6-estado-fuera: dejó un sello dentro del repo"
[ -n "$(find "$b6ef_state" -type f 2>/dev/null)" ] \
  && ok "b6-estado-fuera: el sello vive en \$HOME/.claude/state/<cksum del repo>" \
  || bad "b6-estado-fuera: no encontré el sello bajo \$HOME/.claude/state/"
rm -rf "$(dirname "$b6ef_root")"
# self-heal: un sello que una versión anterior dejó dentro del repo se retira al correr el hook
b6sh_root="$(mktemp -d "${TMPDIR:-/tmp}/brain-ac.XXXXXX")/r"; mkdir -p "$b6sh_root/.claude/memory"
: > "$b6sh_root/.claude/memory/.cuota-fetch-forzado"; : > "$b6sh_root/.claude/memory/.contexto-aviso"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"hola"}}' '{"message":{"usage":{"cache_read_input_tokens":820000}}}' > "$b6sh_root/t.jsonl"
printf '%s' "{\"session_id\":\"sh\",\"transcript_path\":\"$b6sh_root/t.jsonl\"}" \
  | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$b6sh_root" bash "$HOOKS/aviso-contexto.sh" >/dev/null 2>&1
[ -z "$(find "$b6sh_root/.claude/memory" -name '.contexto-aviso*' -o -name '.cuota-fetch-forzado' 2>/dev/null)" ] \
  && ok "b6-estado-fuera: el hook retira el sello viejo que quedó dentro del repo (self-heal)" \
  || bad "b6-estado-fuera: no retiró el sello viejo dentro del repo"
rm -rf "$(dirname "$b6sh_root")"

# ── (b6-staleness) anclaje al último /compact (FP post-compact) — vía emitir/callar ──
ac_raw() { # $@ = líneas del transcript ; ventana 1M forzada, root fresco
  local root; root="$(mktemp -d "${TMPDIR:-/tmp}/brain-raw.XXXXXX")/r"; mkdir -p "$root/.claude/memory"
  printf '%s\n' "$@" > "$root/t.jsonl"
  ACMSG="$(printf '%s' "{\"session_id\":\"raw\",\"transcript_path\":\"$root/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$root" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty')"
  rm -rf "$(dirname "$root")"
}
ac_raw '{"message":{"usage":{"cache_read_input_tokens":944000}}}' '{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"resumen"}}'
[ -z "$ACMSG" ] \
  && ok "b6-staleness: post-compact SIN usage fresco → SILENCIO (no reporta el 944K PRE-compact como 94%)" || bad "b6-staleness: gritó el tamaño pre-compact; got: $ACMSG"
ac_raw '{"type":"user","message":{"role":"user"}}' '{"message":{"usage":{"cache_read_input_tokens":944000}}}'
{ [ -n "$ACMSG" ] && printf '%s' "$ACMSG" | grep -q '(944K)'; } \
  && ok "b6-staleness: ctx 944K SIN compact → SÍ emite (94%, la señal real sobrevive el anclaje)" || bad "b6-staleness: silenció un contexto genuinamente alto; got: $ACMSG"

# ── (b6-robust) fail-open + exclusión de sidechain + debounce PER-SESIÓN (F3) ──
o="$(printf '%s' '{"transcript_path":"/no/existe"}' | env HOME="$ACHOME" CLAUDE_PROJECT_DIR="$ACHOME" bash "$HOOKS/aviso-contexto.sh")"
is_silent "$o" && ok "b6-robust: sin transcript → silencio (fail-open)" || bad "b6-robust: reaccionó sin transcript; got: $o"
ac_raw '{"type":"user"}'
[ -z "$ACMSG" ] && ok "b6-robust: transcript sin usage → silencio (fail-open)" || bad "b6-robust: reaccionó sin usage; got: $ACMSG"
ac_raw '{"message":{"usage":{"cache_read_input_tokens":50}}}' '{"isSidechain":true,"message":{"usage":{"cache_read_input_tokens":999999}}}'
[ -z "$ACMSG" ] && ok "b6-robust: ignora el usage de sidechain (mide el hilo principal, ctx=50)" || bad "b6-robust: contó el usage del subagente; got: $ACMSG"
F3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-f3.XXXXXX")/r"; mkdir -p "$F3ROOT/.claude/memory"
acf3() { # $1=ctx $2=sid ; MISMO repo/root, ventana 1M
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$F3ROOT/t.jsonl"
  printf '%s' "{\"session_id\":\"$2\",\"transcript_path\":\"$F3ROOT/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$F3ROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
f3a="$(acf3 820000 sesA)"   # A cruza ALTO → emite
f3b="$(acf3 820000 sesA)"   # A misma banda → silencio (su propio stamp)
f3c="$(acf3 820000 sesB)"   # B mismo repo/banda → emite (el stamp de A NO la silencia)
{ [ -n "$f3a" ] && [ -z "$f3b" ] && [ -n "$f3c" ]; } \
  && ok "b6-robust F3: debounce PER-SESIÓN (A emite · A re-silencia su banda · B emite pese al stamp de A, sin thrash per-repo)" \
  || bad "b6-robust F3: el debounce se pisó entre sesiones (a=$f3a · b=$f3b · c=$f3c)"
rm -rf "$(dirname "$F3ROOT")"
rm -rf "$ACHOME"

# ── (b6-cuota) aviso-contexto dispara TAMBIÉN por la cuota (5h/semanal) — diseño 2026-10-19 ──────────
# El hook pone la cuota enfrente del modelo DURANTE el trabajo. Dispara por contexto O por cuota; el mensaje
# trae AMBAS líneas. Debounce por umbral y por VENTANA (re-arma al cambiar resets_at). Snapshot rancio/ausente
# → fuerza cortex-fetch DESPRENDIDO (throttle 5min; espera ~5s el mtime) o calla la cuota. Cada aserto FALLA
# contra el hook pre-cuota (que NUNCA emitía una línea de cuota). HOME/XDG_CACHE aislados: ni ve el snapshot
# real ni dispara el cortex-fetch real (el fetch se inyecta por AVISO_CUOTA_FETCH_CMD; sin él, no busca en PATH).
QHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-qhome.XXXXXX")"
QROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-qr.XXXXXX")/r"; mkdir -p "$QROOT/.claude/memory"
QCACHE="$QHOME/.cache/cortex"; mkdir -p "$QCACHE"
# Los sellos del hook viven en el state dir (cortex_state_dir), no en el .claude/memory del repo: se calcula igual que el hook.
QSTATE="$(HOME="$QHOME" CLAUDE_CONFIG_DIR= bash -c '. "'"$HOOKS"'/estado-cerebro-comun.sh" 2>/dev/null; cortex_state_dir "'"$QROOT"'" 2>/dev/null')"
[ -n "$QSTATE" ] || QSTATE="$QHOME/.claude/state/$(printf '%s' "$QROOT" | cksum | awk '{print $1}')"
printf '%s\n' '{"type":"user","message":{"role":"user"}}' '{"message":{"usage":{"cache_read_input_tokens":100000}}}' > "$QROOT/t.jsonl"   # ctx 10% de 1M → el contexto NO dispara (aísla la cuota)
QNOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
QOLD="$(date -u -v-40M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '40 min ago' +%Y-%m-%dT%H:%M:%SZ)"
mksnap() { printf '{"updated_at":"%s","stale":false,"five_hour":{"percent":%s,"resets_at":"%s","is_active":true},"weekly":{"percent":%s,"resets_at":"2026-10-28T14:00:00Z"}}\n' "$1" "$2" "$3" "$4" > "$QCACHE/state.json"; }
qrun() { local sid="$1" fetch="${2:-}"
  printf '%s' "{\"session_id\":\"$sid\",\"transcript_path\":\"$QROOT/t.jsonl\"}" \
    | env HOME="$QHOME" XDG_CACHE_HOME="$QHOME/.cache" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 AVISO_CUOTA_FETCH_CMD="$fetch" CLAUDE_PROJECT_DIR="$QROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
# (1) ctx bajo + 5h=85 fresco → dispara por cuota, con la línea de cuota Y la de contexto (AMBAS)
mksnap "$QNOW" 85 "2026-10-21T20:00:00Z" 9
q1="$(qrun sA)"
printf '%s' "$q1" | grep -q 'Ventana 5h: 85%' \
  && ok "b6-cuota: ctx bajo + 5h 85% → dispara con la línea de cuota (el hook pre-cuota NUNCA la emitía)" \
  || bad "b6-cuota: no emitió la línea de cuota; got: $q1"
printf '%s' "$q1" | grep -q 'Contexto ~10%' \
  && ok "b6-cuota: el mensaje trae AMBAS líneas (contexto breve + cuota)" \
  || bad "b6-cuota: falta la línea de contexto; got: $q1"
# (2) mismo estado, misma sesión/resets → debounce (no re-emite)
is_silent "$(qrun sA)" \
  && ok "b6-cuota: mismo umbral + misma ventana → silencio (debounce por umbral)" \
  || bad "b6-cuota: re-emitió sin cruzar banda nueva"
# (2b) la misma ventana sube al segundo umbral (95) → vuelve a disparar
mksnap "$QNOW" 96 "2026-10-21T20:00:00Z" 9
printf '%s' "$(qrun sA)" | grep -q 'Ventana 5h: 96%' \
  && ok "b6-cuota: la misma ventana cruza 95% → vuelve a disparar" || bad "b6-cuota: calló al cruzar el 95% de la ventana de 5h"
# (3) resets_at cambia (ventana nueva) → re-arma, vuelve a disparar aunque el % siga igual
mksnap "$QNOW" 85 "2026-10-21T21:00:00Z" 9
printf '%s' "$(qrun sA)" | grep -q 'Ventana 5h: 85%' \
  && ok "b6-cuota: cambia resets_at (ventana nueva) → RE-ARMA y vuelve a disparar" \
  || bad "b6-cuota: no re-armó al cambiar resets_at"
# (4) semanal cruza 80 con 5h baja → dispara por la ventana semanal
mksnap "$QNOW" 30 "2026-10-21T21:00:00Z" 82
printf '%s' "$(qrun sWk)" | grep -q 'Semanal: 82%' \
  && ok "b6-cuota: semanal cruza 80% (5h baja) → dispara por la ventana semanal" \
  || bad "b6-cuota: no disparó por la semanal"
# (5) snapshot RANCIO + cortex-fetch (mock) que reescribe FRESCO 88% → usa el dato NUEVO
mksnap "$QOLD" 50 "2026-10-21T21:00:00Z" 9
QFETCH="$QHOME/fetch-mock.sh"
cat > "$QFETCH" <<'MOCK'
#!/usr/bin/env bash
sleep 0.3
printf '{"updated_at":"%s","stale":false,"five_hour":{"percent":88,"resets_at":"2026-10-21T21:00:00Z","is_active":true},"weekly":{"percent":9,"resets_at":"2026-10-28T14:00:00Z"}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${XDG_CACHE_HOME}/cortex/state.json"
MOCK
chmod +x "$QFETCH"
touch -t 202610210000 "$QCACHE/state.json"   # mtime genuinamente viejo → el cambio del fetch SÍ se detecta por mtime
printf '%s' "$(qrun sF "$QFETCH")" | grep -q 'Ventana 5h: 88%' \
  && ok "b6-cuota: snapshot rancio + cortex-fetch fuerza refresco → usa el dato NUEVO (88%), no el rancio (50%)" \
  || bad "b6-cuota: no usó el snapshot refrescado por el fetch forzado"
# (6) snapshot RANCIO + SIN cortex-fetch (máquina sin widget) → calla la cuota; ctx bajo → silencio total, sin colgar
mksnap "$QOLD" 88 "2026-10-21T23:00:00Z" 9
is_silent "$(qrun sN)" \
  && ok "b6-cuota: snapshot rancio + sin cortex-fetch → calla la cuota (sin widget), no cuelga ni inventa" \
  || bad "b6-cuota: habló con snapshot rancio y sin fetch disponible"
# (7) GATE por fetched_at: el hook relanza cortex-fetch SOLO si el
#     ÚLTIMO fetch corrió hace ≥30 min (por `fetched_at`, cuándo CORRIÓ, NO `updated_at`). Si corrió hace
#     <30 min pero no trajo datos (stale, API caída) NO relanza → no maltrata la compu. Falla vs el hook viejo
#     (que miraba updated_at/stale y relanzaba cada 5 min con la API caída).
QFMARK="$QHOME/fetch-ran.marker"
QFMOCK="$QHOME/fetch-mark.sh"
cat > "$QFMOCK" <<MOCK
#!/usr/bin/env bash
touch "$QFMARK"
printf '{"updated_at":"%s","fetched_at":"%s","stale":false,"five_hour":{"percent":77,"resets_at":"2026-10-21T21:00:00Z","is_active":true},"weekly":{"percent":9,"resets_at":"2026-10-28T14:00:00Z"}}\n' "\$(date -u +%Y-%m-%dT%H:%M:%SZ)" "\$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "\${XDG_CACHE_HOME}/cortex/state.json"
MOCK
chmod +x "$QFMOCK"
# snapshot con fetched_at explícito + stale (la API cayó: corrió pero sin datos nuevos)
mksnapF() { printf '{"updated_at":"%s","fetched_at":"%s","stale":true,"five_hour":{"percent":%s,"resets_at":"2026-10-21T21:00:00Z","is_active":true},"weekly":{"percent":9,"resets_at":"2026-10-28T14:00:00Z"}}\n' "$1" "$2" "$3" > "$QCACHE/state.json"; }
QF10="$(date -u -v-10M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '10 min ago' +%Y-%m-%dT%H:%M:%SZ)"
# (7a) fetched_at hace 40 min (+ stale) → NO ha corrido en 30 min → SÍ relanza (1 vez)
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK"
mksnapF "$QOLD" "$QOLD" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sFa "$QFMOCK" >/dev/null
[ -f "$QFMARK" ] \
  && ok "b6-cuota: fetched_at ≥30 min (no ha corrido) → relanza cortex-fetch (1 vez)" \
  || bad "b6-cuota: no relanzó con fetched_at viejo"
# (7b) fetched_at hace 10 min + stale (corrió pero la API cayó) → NO relanza (no maltrata la compu)
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sFb "$QFMOCK" >/dev/null
[ ! -f "$QFMARK" ] \
  && ok "b6-cuota: fetched_at <30 min + stale (API caída) → NO relanza (previene el maltrato a la compu)" \
  || bad "b6-cuota: relanzó pese a que el fetch corrió hace <30 min (maltrato)"
# (7b2) el fetch se forzó hace menos de 5 min y no dejó dato (murió) → NO relanza en cada llamada
rm -f "$QFMARK"; : > "$QSTATE/.cuota-fetch-forzado"
mksnapF "$QOLD" "$QOLD" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sFb2 "$QFMOCK" >/dev/null
[ ! -f "$QFMARK" ] \
  && ok "b6-cuota: fetch forzado hace <5 min sin dato nuevo → NO relanza" || bad "b6-cuota: relanzó el fetch pese a haberlo forzado hace <5 min"
# (7c) (d.2) AVISO HONESTO «sin datos»: snapshot SIGUE rancio + HAY widget + fetched_at <30min (la lectura
#      corrió pero falló: sin red/API caída). NO relanza (7b) pero AVISA honesto en vez de callar (callar
#      dejaría ver "todo bien" con un dato viejo). Debounce 1 vez por EPISODIO; re-arma con dato fresco.
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK" "$QSTATE/.contexto-aviso.d/sSD.sindatos"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
qSD1="$(qrun sSD "$QFMOCK")"
printf '%s' "$qSD1" | grep -qi 'sin datos: la última lectura' \
  && ok "b6-cuota (d.2): rancio + widget + fetched_at <30min → AVISA «sin datos: la última lectura falló» (no calla)" \
  || bad "b6-cuota (d.2): no avisó del dato stale; got: $qSD1"
# (7d) debounce: misma sesión, mismo episodio stale → silencio (no repite el aviso)
is_silent "$(qrun sSD "$QFMOCK")" \
  && ok "b6-cuota (d.2): mismo episodio stale → silencio (debounce 1×/episodio)" \
  || bad "b6-cuota (d.2): repitió el aviso «sin datos» en el mismo episodio"
# (7e) re-arma: vuelve un dato FRESCO (cierra el episodio, borra el stamp); luego stale otra vez → vuelve a avisar
mksnap "$QNOW" 30 "2026-10-21T21:00:00Z" 9    # fresco + cuota baja → sin disparo, pero cierra el episodio stale
qrun sSD "$QFMOCK" >/dev/null
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
printf '%s' "$(qrun sSD "$QFMOCK")" | grep -qi 'sin datos: la última lectura' \
  && ok "b6-cuota (d.2): tras un dato fresco RE-ARMA → vuelve a avisar en el próximo episodio stale" \
  || bad "b6-cuota (d.2): no re-armó el aviso tras el dato fresco"
# (7f) máquina SIN widget: stale + fetched_at reciente pero sin cortex-fetch → NO avisa (nada que relanzar ni de qué informar), como hoy
rm -f "$QSTATE/.contexto-aviso.d/sSDnw.sindatos"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
is_silent "$(qrun sSDnw)" \
  && ok "b6-cuota (d.2): sin widget (sin cortex-fetch) → calla aunque el dato esté stale (como hoy)" \
  || bad "b6-cuota (d.2): avisó «sin datos» en una máquina sin widget"
# (el "un solo fetch con dos sesiones a la vez" lo garantiza el CANDADO de cortex-fetch —flock/lockf,
#  verificado en el punto 1—, no el hook; no se re-prueba aquí con un mock sin candado.)
# (7g/7h) WIDGET APAGADO: con la marca ~/.cache/cortex/apagado, aviso-contexto NO relanza el fetch (rompería
#     "apagar apaga todo") NI avisa «sin datos» (sin widget corriendo no hay lectura que esperar). Falla vs el
#     hook sin la marca (7a relanzaría, 7c avisaría).
# (7g) marca apagado + fetched_at viejo (que en 7a relanzaría) → NO relanza
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK"
: > "$QCACHE/apagado"
mksnapF "$QOLD" "$QOLD" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sApg "$QFMOCK" >/dev/null
[ ! -f "$QFMARK" ] \
  && ok "b6-cuota (apagado): con la marca de apagado NO relanza el fetch aunque el dato esté viejo (apagar apaga todo)" \
  || bad "b6-cuota (apagado): relanzó el fetch con el widget apagado"
# (7h) marca apagado + fetched_at reciente (que en 7c avisaría «sin datos») → NO avisa
rm -f "$QSTATE/.contexto-aviso.d/sApg2.sindatos"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
is_silent "$(qrun sApg2 "$QFMOCK")" \
  && ok "b6-cuota (apagado): con la marca de apagado NO avisa «sin datos» (sin widget no hay lectura que esperar)" \
  || bad "b6-cuota (apagado): avisó «sin datos» con el widget apagado"
rm -f "$QCACHE/apagado"
rm -rf "$QHOME" "$(dirname "$QROOT")"

echo ""
echo "== (fck) forzar-checkpoint: Stop hook que frena al cruzar el 92% de GOV hasta que se invoque la skill checkpoint =="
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
# (3d) una invocación de la skill ANTERIOR al freno no cuenta
fck_tx 930; fck_add '{"type":"tool_use","name":"Skill","input":{"skill":"checkpoint"}}'
fck_run fckD >/dev/null; O3d="$(fck_run fckD)"
[ "$(fck_dec "$O3d")" = block ] \
  && ok "fck (3d): skill checkpoint de ANTES del freno no lo satisface" \
  || bad "fck (3d): contó una invocación previa al freno; got: $O3d"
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
  _r="$(PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin" command -v "$_x")"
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
f3vieja() { f2u "PRINCIPIO-DEL-REGISTRO" $((FNOW-90000)); f2ck $((FNOW-80000))   # un día de trabajo: 8 turnos y 12 000 resultados
  for _i in 1 2 3 4 5 6 7 8; do f2u "turno $_i" $((FNOW-70000+_i*1000)); f2tr $((FNOW-70000+_i*1000)) | awk '{for(i=0;i<1500;i++) print}'; done; }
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

echo ""
echo "== (aw) auto-wake post-compact: el esperador despierta la sesión tras un /compact (por session_id) =="
# El esperador (skills/checkpoint/esperar-recompactacion.sh) vigila el marcador $STATE/.wake-postcompact/<sid>
# que rehidratar-hilo TOCA en SessionStart(source=compact). Señal vista → sale con la orden de releer el hilo;
# tope sin compact → sale CALLADO (neutral); marcador de OTRO sid → no despierta a éste. Timed con TOPE/PASO/POST
# cortos; el marcador es la señal controlada. El esperador se lanza DIRECTO en 2º plano (no en $()) para que
# `wait "$PID"` opere sobre un hijo directo. Aislado en HOME/CFG temp → nunca toca el ~/.claude real.
AWH="$(mktemp -d "${TMPDIR:-/tmp}/brain-aw.XXXXXX")"; AWCFG="$AWH/cfg"; AWREPO="$AWH/repo"
mkdir -p "$AWCFG" "$AWREPO/.claude/memory"
AWESP="$SCRIPT_DIR/skills/checkpoint/esperar-recompactacion.sh"
aw_mark() { printf '%s/state/wake-postcompact/%s' "$AWCFG" "$1"; }   # keyed SOLO por session_id (NO por repo)
# el esperador se lanza SIN CLAUDE_PROJECT_DIR (como el Bash tool real, que lo trae vacío) → el marcador no
# depende del cwd/repo; así despierta aunque el master esté en un worktree u otro repo.
aw_esp() { CLAUDE_CODE_SESSION_ID="$1" CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" \
  ESPERAR_RECOMPACT_TOPE_S="${3:-20}" ESPERAR_RECOMPACT_POST_S=1 ESPERAR_RECOMPACT_PASO_S=1 bash "$AWESP" > "$2" 2>&1 & }
aw_rehid() { printf '{"source":"%s","session_id":"%s","transcript_path":"/dev/null","cwd":"%s"}' "$1" "$2" "$AWREPO" \
  | CLAUDE_PROJECT_DIR="$AWREPO" CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1; }
# (1) marcador tocado por rehidratar(compact) → el esperador despierta y ordena releer el hilo
aw_esp sidA "$AWH/a.out" 20; AWPID=$!; sleep 2
aw_rehid compact sidA
wait "$AWPID" 2>/dev/null
{ grep -q 'COMPACTACIÓN TERMINADA' "$AWH/a.out" && grep -q 'hilo-mental-actual.md' "$AWH/a.out"; } \
  && ok "aw (1): marcador tocado por rehidratar(compact) → el esperador despierta y ordena releer el hilo" \
  || bad "aw (1): no despertó al tocarse el marcador; got: $(cat "$AWH/a.out")"
# (2) tope vencido SIN compact → sale neutral (no finge un compact)
aw_esp sidB "$AWH/b.out" 2; AWPID=$!; wait "$AWPID" 2>/dev/null
{ ! grep -q 'COMPACTACIÓN TERMINADA' "$AWH/b.out" && grep -qi 'No hagas nada.*termina el turno' "$AWH/b.out"; } \
  && ok "aw (2): tope vencido sin compact → ordena no hacer nada y terminar el turno (no finge un compact)" \
  || bad "aw (2): fingió un compact o no ordenó terminar el turno; got: $(cat "$AWH/b.out")"
# (3) CROSS-SESSION: un compact de OTRO sid (sidD) en el mismo repo NO despierta a sidC
aw_esp sidC "$AWH/c.out" 3; AWPID=$!; sleep 1
aw_rehid compact sidD
wait "$AWPID" 2>/dev/null
{ ! grep -q 'COMPACTACIÓN TERMINADA' "$AWH/c.out"; } \
  && ok "aw (3): compact de OTRO sid en el mismo repo → NO despierta a éste (marcador por session_id)" \
  || bad "aw (3): un compact de otra sesión despertó a ésta; got: $(cat "$AWH/c.out")"
# (4) sin CLAUDE_CODE_SESSION_ID → fail-safe (no vigila, no cuelga)
AWO=$(env -u CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR="$AWREPO" CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" bash "$AWESP" 2>&1)
printf '%s' "$AWO" | grep -qi 'sin CLAUDE_CODE_SESSION_ID' \
  && ok "aw (4): sin session_id → fail-safe (no vigila, no cuelga)" \
  || bad "aw (4): no cayó en el fail-safe sin sid; got: $AWO"
# (5) rehidratar-hilo TOCA el marcador SOLO en source=compact (la señal que el esperador consume)
rm -f "$(aw_mark sidE)"
aw_rehid startup sidE; [ -f "$(aw_mark sidE)" ] && AWS1=si || AWS1=no
aw_rehid compact sidE;  [ -f "$(aw_mark sidE)" ] && AWS2=si || AWS2=no
{ [ "$AWS1" = no ] && [ "$AWS2" = si ]; } \
  && ok "aw (5): rehidratar-hilo toca el marcador SOLO en source=compact (startup=no · compact=sí)" \
  || bad "aw (5): el touch del marcador no está atado a source=compact; startup=$AWS1 compact=$AWS2"
# (6) UNIÓN real (R10): el esperador corre SIN CLAUDE_PROJECT_DIR desde un cwd DISTINTO al repo que el hook ve
# por CLAUDE_PROJECT_DIR (el caso worktree/otro repo: el ROOT difiere entre los dos lados). Como el marcador es
# por session_id y NO por repo, despierta igual. Falla contra el marcador viejo por cksum(ROOT).
( cd "$AWH" && env -u CLAUDE_PROJECT_DIR CLAUDE_CODE_SESSION_ID=sidF CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" \
    ESPERAR_RECOMPACT_TOPE_S=20 ESPERAR_RECOMPACT_POST_S=1 ESPERAR_RECOMPACT_PASO_S=1 bash "$AWESP" > "$AWH/f.out" 2>&1 ) &
AWPID=$!; sleep 2
aw_rehid compact sidF     # el hook con CLAUDE_PROJECT_DIR=$AWREPO → ROOT distinto al cwd del esperador
wait "$AWPID" 2>/dev/null
grep -q 'COMPACTACIÓN TERMINADA' "$AWH/f.out" \
  && ok "aw (6): esperador sin CLAUDE_PROJECT_DIR y cwd ≠ el repo del hook (worktree/otro repo) → despierta igual" \
  || bad "aw (6): no despertó con ROOT distinto entre esperador y hook (regresión del bug del worktree); got: $(cat "$AWH/f.out")"
rm -rf "$AWH"

echo ""
echo "== (fpt) fondo-por-tiempo: baja el timeout de Bash en primer plano para que lo largo pase solo al fondo =="
# Corre el hook con un entorno controlado: $2 = CLAUDE_FONDO_MS, $3 = BASH_DEFAULT_TIMEOUT_MS (vacío = sin la variable).
fpt() { printf '%s' "$1" | env -u CLAUDE_FONDO_MS -u BASH_DEFAULT_TIMEOUT_MS ${2:+CLAUDE_FONDO_MS=$2} ${3:+BASH_DEFAULT_TIMEOUT_MS=$3} bash "$HOOKS/fondo-por-tiempo.sh"; }
fpt_to() { printf '%s' "$1" | jq -r '.hookSpecificOutput.updatedInput.timeout // "none"' 2>/dev/null || echo none; }
F1="$(fpt '{"tool_input":{"command":"sleep 30","timeout":60000,"description":"d"}}')"
{ [ "$(fpt_to "$F1")" = 15000 ] && [ "$(printf '%s' "$F1" | jq -r '.hookSpecificOutput.updatedInput.command')" = "sleep 30" ] \
  && [ "$(printf '%s' "$F1" | jq -r '.hookSpecificOutput.updatedInput.description')" = d ]; } \
  && ok "fpt (1): timeout de 60 s → 15 s, conservando comando y descripción" \
  || bad "fpt (1): no bajó el timeout o perdió campos; got: $F1"
F2="$(fpt '{"tool_input":{"command":"x"}}')"
[ "$(fpt_to "$F2")" = 15000 ] && ok "fpt (2): sin timeout explícito → 15 s" || bad "fpt (2): got: $F2"
F3="$(fpt '{"tool_input":{"command":"x","run_in_background":true,"timeout":60000}}')"
[ -z "$F3" ] && ok "fpt (3): llamada que ya va al fondo → no se toca" || bad "fpt (3): tocó una llamada en fondo; got: $F3"
F4="$(fpt '{"tool_input":{"command":"x","timeout":5000}}')"
[ -z "$F4" ] && ok "fpt (4): timeout menor que el umbral → no se sube" || bad "fpt (4): got: $F4"
F5="$(fpt '{"tool_input":{"command":"x"}}' 30000)"; F6="$(fpt '{"tool_input":{"command":"x"}}' abc)"
{ [ "$(fpt_to "$F5")" = 30000 ] && [ "$(fpt_to "$F6")" = 15000 ]; } \
  && ok "fpt (5): CLAUDE_FONDO_MS configurable; valor inválido → 15 s" \
  || bad "fpt (5): got: $F5 / $F6"
# Un Bash sin timeout nace con BASH_DEFAULT_TIMEOUT_MS: si ya cabe en el umbral, el hook no reescribe la llamada
# (reescribirla deja al clasificador de auto mode sin veredicto); si no cabe, la baja como siempre.
F7="$(fpt '{"tool_input":{"command":"x"}}' "" 15000)"; F8="$(fpt '{"tool_input":{"command":"x"}}' "" 60000)"
F9="$(fpt '{"tool_input":{"command":"x","timeout":60000}}' "" 15000)"; F10="$(fpt '{"tool_input":{"command":"x"}}' "" abc)"
{ [ -z "$F7" ] && [ "$(fpt_to "$F8")" = 15000 ] && [ "$(fpt_to "$F9")" = 15000 ] && [ "$(fpt_to "$F10")" = 15000 ]; } \
  && ok "fpt (6): sin timeout y default de 15 s → no se reescribe; default de 60 s, timeout explícito de 60 s o default inválido → 15 s" \
  || bad "fpt (6): got: [$F7] / $F8 / $F9 / $F10"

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

echo ""
echo "== (m2c) checkpoint-mecanico.js: hallazgos de QA sobre el render real (2026-09-11) =="
# 6 hallazgos medidos corriendo el extractor sobre el transcript VIVO de una sesión real (A-1..A-6). Cada
# uno CONTRA LA FALLA del detector viejo, verificado con el propio código real que los disparó.

# A-1: el detector viejo (`/git commit[^\n]*?-m\s+(["'])…/`) solo veía `-m "…"` — invisible para la forma
# que la norma del equipo OBLIGA (`-F -` + heredoc, mensajes multilínea) y para `-F <archivo>`.
node -e '
  const {extraerCommits} = require(process.argv[1]);
  const stdin = "git commit -q -F - <<'"'"'MSG'"'"'\nfix(x): el arreglo con prosa curada\n\ncuerpo largo\nMSG";
  const r1 = extraerCommits(stdin);
  if (r1.length !== 1 || r1[0] !== "fix(x): el arreglo con prosa curada") { console.error("F-STDIN: " + JSON.stringify(r1)); process.exit(1); }
  const r2 = extraerCommits("git commit -F /tmp/msg.txt");
  if (r2.length !== 1 || !/no recuperable/.test(r2[0]) || !r2[0].includes("/tmp/msg.txt")) { console.error("F-FILE: " + JSON.stringify(r2)); process.exit(1); }
  if (!r2[0].includes("no se inventa")) { console.error("F-FILE sin marca honesta: " + JSON.stringify(r2)); process.exit(1); }
  const r3 = extraerCommits("git commit -m \"chore(y): commit con -m normal\"");
  if (r3.length !== 1 || r3[0] !== "chore(y): commit con -m normal") { console.error("DASH-M: " + JSON.stringify(r3)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-1): \`-F -\`+heredoc y \`-F <archivo>\` se detectan (el viejo solo veía \`-m\`); \`-m\` normal sigue andando" \
  || bad "m2c CONTRA LA FALLA (A-1): el detector de commits no cubre -F -/-F archivo, o rompió -m"

# A-1: la integración de este equipo es por squash-merge desde el foro (gh/glab), no solo git-commit; el
# detector viejo no la veía en absoluto.
node -e '
  const {extraerCommits} = require(process.argv[1]);
  const gh = "gh pr merge 405 --repo unjordi/cortex --squash --delete-branch \\\n  --subject \"fix(gitignore): el andamio (#405)\" \\\n  --body \"cuerpo largo\n multilínea\" 2>&1 | tail -3";
  const r1 = extraerCommits(gh);
  if (r1.length !== 1 || r1[0] !== "fix(gitignore): el andamio (#405)") { console.error("GH: " + JSON.stringify(r1)); process.exit(1); }
  const glab = "glab mr merge 12 --squash --squash-message \"feat(x): título del squash\"";
  const r2 = extraerCommits(glab);
  if (r2.length !== 1 || r2[0] !== "feat(x): título del squash") { console.error("GLAB: " + JSON.stringify(r2)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-1b): \`gh pr merge --subject\` (con line-continuation) y \`glab mr merge --squash-message\` cuentan como resuelto" \
  || bad "m2c CONTRA LA FALLA (A-1b): no detecta la integración por squash del foro"

# A-1 regresión: la prosa que MENCIONA un patrón de commit (documentación, o código de una fixture vieja
# citado dentro de un heredoc que solo ESCRIBE un archivo) no debe leerse como un commit real. Un detector
# ingenuo lee la prosa de un commit que explica el bug ("solo ve `-m \"…\"`") como un commit con mensaje
# "…", y un heredoc que escribe una fixture vieja a disco aporta un commit fantasma con el CÓDIGO PYTHON
# como mensaje.
node -e '
  const {extraerCommits} = require(process.argv[1]);
  const prosa = "cat >> notas.md <<'"'"'MD'"'"'\nEl detector viejo `-m \"…\"` fallaba. Explicación: solo ve `-m \"…\"`.\nEl equipo usa git commit -m \"mensaje de ejemplo\" en los tutoriales.\nMD";
  const r1 = extraerCommits(prosa);
  if (r1.length !== 0) { console.error("PROSA coló un commit fantasma: " + JSON.stringify(r1)); process.exit(1); }
  const fixture = "cat > viejo.py <<'"'"'PY'"'"'\nL.append(bash(\"git commit -m \\\"texto de fixture\\\"\", ts))\nPY";
  const r2 = extraerCommits(fixture);
  if (r2.length !== 0) { console.error("FIXTURE EMBEBIDA coló un commit fantasma: " + JSON.stringify(r2)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-1 regresión): prosa/código citado que solo MENCIONA \"git commit\" no cuenta como un commit real (exige arrancar tras un separador de shell)" \
  || bad "m2c CONTRA LA FALLA (A-1 regresión): coló un commit fantasma desde prosa o una fixture embebida"

# A-2: el rótulo de la sección invita a citar "VERBATIM" — plomería del harness (caveat/stdout de un
# comando local, notificación de agente, /compact pelón) NO debe colarse como si la hubiera escrito el
# usuario; un mensaje real y corto SÍ debe sobrevivir (no es un filtro por longitud).
node -e '
  const {isNoisyUserText} = require(process.argv[1]);
  const ruido = [
    "<local-command-caveat>Caveat: ...</local-command-caveat>",
    "<local-command-stdout>\x1b[2mCompacted\x1b[22m</local-command-stdout>",
    "<task-notification><task-id>abc</task-id><status>failed</status></task-notification>",
    "## Context Usage\n\n**Tokens:** 877.9k / 1m (88%)",
    "/compact",
    "<command-name>/to-do</command-name>",
    "<system-reminder>algo inyectado</system-reminder>",
  ];
  for (const t of ruido) if (!isNoisyUserText(t)) { console.error("NO FILTRÓ: " + JSON.stringify(t)); process.exit(1); }
  const reales = ["haz los merges en ese orden", "adelante", "Córrelo sobre tu transcript"];
  for (const t of reales) if (isNoisyUserText(t)) { console.error("FILTRÓ UNO REAL: " + JSON.stringify(t)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-2): filtra la plomería del harness (local-command/task-notification/system-reminder/Context Usage//compact) y conserva citas reales cortas" \
  || bad "m2c CONTRA LA FALLA (A-2): coló plomería del harness como cita del usuario, o mató una cita real"

# A-4: agrupar por los 2 primeros tokens hace que cd/ls/grep (exploración) ganen por VOLUMEN sobre el
# comando que dice qué se hizo; topComandos debe priorizar señal sobre navegación sin OCULTAR esta última.
node -e '
  const {topComandos} = require(process.argv[1]);
  const m = new Map([["cd /repo", 30], ["grep -n foo", 15], ["bash brain/test-brain.sh", 1]]);
  const t = topComandos(m, 2).map(x => x.item);
  if (t[0] !== "bash brain/test-brain.sh") { console.error("NAV GANÓ EL TOP: " + JSON.stringify(t)); process.exit(1); }
  const t3 = topComandos(m, 3).map(x => x.item);
  if (!t3.includes("cd /repo")) { console.error("LA NAV DESAPARECIÓ DEL TODO: " + JSON.stringify(t3)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-4): el trabajo real sube sobre la navegación de alto volumen, sin ocultarla del todo" \
  || bad "m2c CONTRA LA FALLA (A-4): la navegación sigue monopolizando (o desapareciendo del) el top de comandos"

# A-5: /tmp acumula basura desechable (logs de suite, archivos de paso) en volumen mucho mayor que las
# escrituras al repo (bitácora, docs); topBashEscrituras debe priorizar el repo sin censurar /tmp.
node -e '
  const {topBashEscrituras} = require(process.argv[1]);
  const m = new Map([["/tmp/suite-1.log", 9], ["/tmp/suite-2.log", 7], [".claude/memory/bitacora.md", 1]]);
  const t = topBashEscrituras(m, 2).map(x => x.item);
  if (t[0] !== ".claude/memory/bitacora.md") { console.error("TMP GANÓ EL TOP: " + JSON.stringify(t)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-5): una escritura al repo sube sobre el volumen de /tmp" \
  || bad "m2c CONTRA LA FALLA (A-5): /tmp sigue desplazando al repo en las escrituras por bash"

# A-6: una variable de shell SIN EXPANDIR (`$VAR/…`) pasa el filtro de "parece ruta" (tiene `/` y
# extensión) pero la ruta real es DESCONOCIDA — reproducido tal cual se midió: la escritura vive DENTRO
# del cuerpo de un heredoc de python que arma un comando bash con la variable embebida (no un `> $VAR`
# suelto, que ya filtraba por la falta de "parece archivo").
node -e '
  const {destinosDeEscrituraBash} = require(process.argv[1]);
  const cmd = "python3 - <<'"'"'PY'"'"'\nimport subprocess\nsubprocess.run(\"echo x > $RHREC3/.claude/memory/hilo-mental-actual.andamio.md\", shell=True)\nPY";
  const out = destinosDeEscrituraBash(cmd);
  if (out.some(d => d.includes("$"))) { console.error("VARIABLE SIN EXPANDIR COLÓ: " + JSON.stringify(out)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2c CONTRA LA FALLA (A-6): reproducido con una variable embebida DENTRO de un heredoc de python (como en el render real) y descartado, no inventado" \
  || bad "m2c CONTRA LA FALLA (A-6): una ruta con \$VAR sin expandir se coló en las escrituras por bash"

echo ""
echo "== (m2d) checkpoint-mecanico.js: 2 REGRESIONES del arreglo de A-1..A-6 (QA sobre el render real, 2026-09-11) =="
# B-1: `<command-name>/to-do</command-name>` es una CITA del propio harness (texto de un heredoc-fixture
# de python, no un comando) — pero el '>' de CIERRE de la etiqueta queda pegado a "/to-do" sin espacio,
# y la heurística de redirección lo leyó como `> /to-do`. Repro: un heredoc real que escribe un .py cuyo
# CONTENIDO cita esa etiqueta — la redirección real del propio `cat >` debe sobrevivir, la cita no.
node -e '
  const {destinosDeEscrituraBash} = require(process.argv[1]);
  const cmd = "cat > /tmp/fixture.py <<PY\nL.append(u(\"<command-name>/to-do</command-name>\", \"2026-01-01T03:05:00Z\"))\nPY";
  const out = destinosDeEscrituraBash(cmd);
  if (out.includes("/to-do")) { console.error("LA CITA DEL TAG SE LEYÓ COMO REDIRECCIÓN: " + JSON.stringify(out)); process.exit(1); }
  if (!out.includes("/tmp/fixture.py")) { console.error("SE PERDIÓ LA REDIRECCIÓN REAL DEL cat >: " + JSON.stringify(out)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2d CONTRA LA FALLA (B-1a): \`<command-name>/to-do</command-name>\` (cita del harness dentro de un heredoc) ya no se lee como \`> /to-do\`; la redirección real del mismo comando sí sobrevive" \
  || bad "m2d CONTRA LA FALLA (B-1a): la cita de una etiqueta \`<...>\` se coló como destino de escritura"

# B-1: puntuación de CIERRE ajena (comilla+coma de un heredoc que arma texto/JSON) pegada al destino —
# `.claude/memory/bitacora.md",` en vez de `.claude/memory/bitacora.md` — que además DUPLICABA la
# entrada limpia del mismo archivo (el mismo destino con el conteo partido en dos claves distintas).
node -e '
  const {destinosDeEscrituraBash} = require(process.argv[1]);
  const cmd = "L.append(bash(\"printf %s hola >> .claude/memory/bitacora.md\", \"2026-01-01T08:30:00Z\"))";
  const out = destinosDeEscrituraBash(cmd);
  if (!out.includes(".claude/memory/bitacora.md")) { console.error("NO CAZÓ EL DESTINO: " + JSON.stringify(out)); process.exit(1); }
  if (out.some((d) => d !== ".claude/memory/bitacora.md")) { console.error("DESTINO CON PUNTUACIÓN PEGADA: " + JSON.stringify(out)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2d CONTRA LA FALLA (B-1b): recorta la comilla+coma de cierre pegadas al destino (\`bitacora.md\",\` → \`bitacora.md\`)" \
  || bad "m2d CONTRA LA FALLA (B-1b): el destino sigue saliendo con la puntuación de la sintaxis ajena pegada"

# B-1: esa puntuación pegada, sin recortar, hacía que el MISMO archivo apareciera dos veces en el mapa
# (la entrada limpia y la sucia) con el conteo partido — verificado a nivel de extraer(), no solo del
# extractor de destinos, para probar que el merge de verdad ocurre en el mapa que alimenta el render.
M2DDIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2d.XXXXXX")"
M2DFIX="$M2DDIR/dup.jsonl"
node -e '
  const fs = require("fs");
  const w = fs.createWriteStream(process.argv[1]);
  const L = (o) => w.write(JSON.stringify(o) + "\n");
  const bash = (cmd) => L({ type: "assistant", message: { role: "assistant", content: [{ type: "tool_use", name: "Bash", input: { command: cmd } }] } });
  bash("printf a >> .claude/memory/bitacora.md");
  bash("printf b >> .claude/memory/bitacora.md");
  bash("L.append(bash(\"printf %s hola >> .claude/memory/bitacora.md\", \"2026-01-01T08:30:00Z\"))");
  w.end();
' "$M2DFIX"
node -e '
  const { extraer } = require(process.argv[1]);
  const r = extraer(process.argv[2], 12, { ventana: "todo" });
  const claves = [...r.bashEscrituras.keys()].filter((k) => k.includes("bitacora.md"));
  if (claves.length !== 1 || r.bashEscrituras.get(".claude/memory/bitacora.md") !== 3) {
    console.error("QUEDÓ PARTIDO: " + JSON.stringify([...r.bashEscrituras.entries()])); process.exit(1);
  }
' "$CKPT_MEC" "$M2DFIX" \
  && ok "m2d CONTRA LA FALLA (B-1 dedupe): la entrada sucia y la limpia del MISMO archivo se fusionan en una sola clave con el conteo completo (3), no dos partidas" \
  || bad "m2d CONTRA LA FALLA (B-1 dedupe): el mismo archivo sigue apareciendo dos veces con el conteo partido"
rm -rf "$M2DDIR"

# B-2: `topPriorizado` reordena en dos grupos (señal, ruido) pero el render lo presenta como un top-10
# PLANO — un 37× cae por debajo de entradas de 1× sin que nada declare que hay dos grupos. Repro FIEL a
# las frecuencias medidas [16,3,3,1,1,1,1,37,22,7]: una asignación de variable con un \`cd\` encadenado
# (16×, valor constante) y dos asignaciones SIN comando encadenado (3× y 1×) se colaban como "señal" solo
# porque el primer token no es de navegación — sin decir qué se hizo — mientras 3 comandos de navegación
# de alto volumen (cd 37×, ls 22×, grep 7×) quedaban BAJO cuatro comandos reales de 1×.
M2EDIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2e.XXXXXX")"
M2EFIX="$M2EDIR/b2.jsonl"
node -e '
  const fs = require("fs");
  const w = fs.createWriteStream(process.argv[1]);
  const L = (o) => w.write(JSON.stringify(o) + "\n");
  const bash = (cmd) => L({ type: "assistant", message: { role: "assistant", content: [{ type: "tool_use", name: "Bash", input: { command: cmd } }] } });
  for (let i = 0; i < 16; i++) bash("WT=/private/tmp/fixed; cd /Users/unjordi/code/cortex");
  for (let i = 0; i < 3; i++) bash("DASH=aaaa");
  bash("SP=bbbb");
  for (let i = 0; i < 3; i++) bash("npm test");
  bash("git status");
  bash("node build.js");
  bash("python3 script.py");
  for (let i = 0; i < 37; i++) bash("cd /Users/unjordi/code/cortex");
  for (let i = 0; i < 22; i++) bash("ls -la /tmp");
  for (let i = 0; i < 7; i++) bash("grep -n foo bar.txt");
  w.end();
' "$M2EFIX"
node -e '
  const { extraer, topComandos } = require(process.argv[1]);
  const r = extraer(process.argv[2], 12, { ventana: "todo" });
  const claves = [...r.comandos.keys()];
  const coladas = claves.filter((k) => /^(cd|ls|grep)\b/.test(k) || /^[A-Za-z_][A-Za-z0-9_]*=/.test(k));
  if (coladas.length) { console.error("RUIDO/ASIGNACIÓN SIN DESPOJAR EN comandos: " + JSON.stringify(coladas)); process.exit(1); }
  const t = topComandos(r.comandos, 10);
  const ns = t.map((x) => x.n);
  for (let i = 0; i < ns.length - 1; i++) {
    if (ns[i] < ns[i + 1]) { console.error("EL TOP NO SALE ORDENADO POR FRECUENCIA: " + JSON.stringify(ns)); process.exit(1); }
  }
  if (!t.length || t[0].item !== "npm test" || t[0].n !== 3) {
    console.error("EL COMANDO REAL NO ENCABEZA: " + JSON.stringify(t)); process.exit(1);
  }
' "$CKPT_MEC" "$M2EFIX" \
  && ok "m2d CONTRA LA FALLA (B-2): la navegación (cd/ls/grep) y las asignaciones sin comando encadenado quedan EXCLUIDAS de \`R.comandos\` en la fuente — el top que sale de ahí ya es una sola lista honestamente ordenada por frecuencia, sin reordenar en dos grupos" \
  || bad "m2d CONTRA LA FALLA (B-2): el top de comandos sigue mezclando ruido/asignaciones con la señal real, o sale desordenado por frecuencia"
rm -rf "$M2EDIR"

echo ""
echo "== (m2f) checkpoint-mecanico.js: C-1/C-2, QA sobre el render REAL del 2026-09-11 (loop 3) =="
# C-1: un `cd <repo> &&`/`cd <repo>;` inicial no es EL comando — es el mismo tipo de envoltorio que una
# asignación de variable — pero una clave ingenua (2 primeros tokens DESDE EL INICIO) siempre vería `cd`
# primero y descartaría la línea ENTERA. La mayoría de los comandos de un tramo real arrancan así, y el top
# sobreviviría con entradas que no dicen nada (`python3 -`, `printf`, `mkdir -p`, `df -h`).
node -e '
  const {claveComandoSeñal} = require(process.argv[1]);
  const r1 = claveComandoSeñal("cd /Users/unjordi/code/cortex && git commit -q -F - <<MSG");
  if (r1 !== "git commit") { console.error("cd&&git commit: " + JSON.stringify(r1)); process.exit(1); }
  const r2 = claveComandoSeñal("WT=/tmp/x; cd \"$WT\" && timeout 900 bash brain/test-brain.sh > /tmp/x.log 2>&1");
  if (r2 !== "bash brain/test-brain.sh") { console.error("var+cd+timeout+bash: " + JSON.stringify(r2)); process.exit(1); }
  // un `cd` SIN nada encadenado después sigue siendo navegación pura (A-4/B-2 no cambian).
  const r3 = claveComandoSeñal("cd /Users/unjordi/code/cortex");
  if (r3 !== null) { console.error("cd SOLO debía seguir excluido: " + JSON.stringify(r3)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2f CONTRA LA FALLA (C-1a): un \`cd <repo> &&\` inicial se salta (no se descarta la línea entera); un \`cd\` SIN nada encadenado sigue excluido igual que antes" \
  || bad "m2f CONTRA LA FALLA (C-1a): el \`cd\` inicial sigue escondiendo el comando real, o dejó de excluir la navegación pura"

# C-1: envoltorios `sudo`/`timeout N`/`command`/`env`/`nohup` tampoco son EL comando.
node -e '
  const {claveComandoSeñal} = require(process.argv[1]);
  const r1 = claveComandoSeñal("timeout 540 gh pr checks 406 --repo x --watch --fail-fast");
  if (r1 !== "gh pr checks") { console.error("timeout+gh: " + JSON.stringify(r1)); process.exit(1); }
  const r2 = claveComandoSeñal("sudo systemctl restart nginx");
  if (r2 !== "systemctl restart nginx") { console.error("sudo: " + JSON.stringify(r2)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2f CONTRA LA FALLA (C-1b): \`timeout N\` y \`sudo\` se despojan como envoltorio, no como el comando" \
  || bad "m2f CONTRA LA FALLA (C-1b): un envoltorio (timeout/sudo) se coló como si fuera el comando real"

# C-1: la clave vieja (2 tokens a secas) colapsaba TODOS los subcomandos de `gh pr`/`glab mr` en una sola
# entrada (`gh pr`), mezclando una integración real (`merge`) con una simple consulta (`view`/`checks`).
node -e '
  const {claveComandoSeñal} = require(process.argv[1]);
  const merge = claveComandoSeñal("gh pr merge 405 --repo unjordi/cortex --squash --delete-branch");
  const view = claveComandoSeñal("gh pr view 389 --repo unjordi/cortex --json title");
  if (merge === view) { console.error("gh pr merge/view colapsaron a la misma clave: " + JSON.stringify(merge)); process.exit(1); }
  if (merge !== "gh pr merge") { console.error("gh pr merge: " + JSON.stringify(merge)); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2f CONTRA LA FALLA (C-1c): \`gh pr merge\` y \`gh pr view\` quedan en claves DISTINTAS (antes ambos colapsaban a \`gh pr\`)" \
  || bad "m2f CONTRA LA FALLA (C-1c): distintos subcomandos de \`gh pr\` se siguen mezclando en una sola clave"

# C-1 end-to-end: fixture FIEL a la forma real del tramo medido (cd-prefijado, timeout+suite, squash del
# foro) — sobre el render completo (extraer + renderAndamio), el top debe nombrar al menos una
# herramienta del trabajo. Antes de este arreglo, con este MISMO fixture, las 4 entradas que sobrevivían
# eran genéricas (intérpretes/utilerías) porque el `cd … &&` inicial escondía TODO lo demás.
M2FDIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2f.XXXXXX")"
M2FFIX="$M2FDIR/c1.jsonl"
node -e '
  const fs = require("fs");
  const w = fs.createWriteStream(process.argv[1]);
  const L = (o) => w.write(JSON.stringify(o) + "\n");
  const bash = (cmd) => L({ type: "assistant", message: { role: "assistant", content: [{ type: "tool_use", name: "Bash", input: { command: cmd } }] } });
  for (let i = 0; i < 4; i++) bash("cd /Users/unjordi/code/cortex && python3 -c \"print(1)\"");
  for (let i = 0; i < 3; i++) bash("printf \"%s\\n\" hola");
  bash("mkdir -p /tmp/x");
  bash("df -h");
  bash("cd /Users/unjordi/code/cortex && gh pr merge 405 --repo unjordi/cortex --squash --delete-branch --subject x");
  bash("WT=/tmp/w; cd \"$WT\" && timeout 900 bash brain/test-brain.sh > /tmp/s.log 2>&1");
  w.end();
' "$M2FFIX"
node -e '
  const { extraer, renderAndamio } = require(process.argv[1]);
  const r = extraer(process.argv[2], 12, { ventana: "todo" });
  const md = renderAndamio(r, r, null, null);
  const sec = md.split("Comandos Bash")[1].split("## ")[0];
  const VERBOS = ["ssh", "gh ", "glab", "git ", "node ", "bash ", "docker", "scp"];
  const nombra = sec.split("\n").some((l) => l.startsWith("- ") && VERBOS.some((v) => l.toLowerCase().includes(v)));
  if (!nombra) { console.error("EL TOP SIGUE SIN NOMBRAR UNA HERRAMIENTA DEL TRABAJO:\n" + sec); process.exit(1); }
' "$CKPT_MEC" "$M2FFIX" \
  && ok "m2f CONTRA LA FALLA (C-1 end-to-end): sobre un tramo fiel al real (cd-prefijado, timeout+suite, squash), el top de comandos nombra al menos una herramienta del trabajo" \
  || bad "m2f CONTRA LA FALLA (C-1 end-to-end): el top de comandos sigue sin decir qué se hizo sobre un tramo fiel al real"
rm -rf "$M2FDIR"

# C-2: el encabezado "top N de M" no puede prometer más entradas de las que renderiza. El fixture reproduce
# proporciones realistas (3 escrituras REALES contra 13 temporales, 16 destinos distintos en total):
# `topBashEscrituras(m, 10)` topa las temporales a como máximo tantas como señal real haya (3), así que
# renderiza 6 —no 10— aunque haya 16 destinos distintos ("top 10 de 16" renderizando 6).
node -e '
  const { topBashEscrituras } = require(process.argv[1]);
  const m = new Map();
  for (let i = 0; i < 3; i++) m.set("archivo-repo-" + i + ".md", 1);
  for (let i = 0; i < 13; i++) m.set("/tmp/temporal-" + i + ".log", 1);
  const t = topBashEscrituras(m, 10);
  if (t.length >= 10) { console.error("el repro no reproduce el recorte: " + t.length); process.exit(1); }
  if (t.length !== 6) { console.error("se esperaban 6 (tope = señal real x2), salieron " + t.length); process.exit(1); }
' "$CKPT_MEC" \
  && ok "m2f (repro de apoyo C-2): confirma que \`topBashEscrituras\` SÍ recorta bajo TOP_N cuando hay más temporales que señal (precondición del hallazgo)" \
  || bad "m2f (repro de apoyo C-2): topBashEscrituras dejó de recortar — el repro de C-2 ya no aplica"

node -e '
  const { extraer, renderAndamio } = require(process.argv[1]);
  const fs = require("fs");
  const dir = fs.mkdtempSync("/tmp/brain-m2f-c2-");
  const f = dir + "/t.jsonl";
  const w = fs.createWriteStream(f);
  const L = (o) => w.write(JSON.stringify(o) + "\n");
  const bash = (cmd) => L({ type: "assistant", message: { role: "assistant", content: [{ type: "tool_use", name: "Bash", input: { command: cmd } }] } });
  for (let i = 0; i < 3; i++) bash("cat >> archivo-repo-" + i + ".md <<EOF\nx\nEOF");
  for (let i = 0; i < 13; i++) bash("echo x > /tmp/temporal-" + i + ".log");
  w.end();
  w.on("finish", () => {
    const r = extraer(f, 12, { ventana: "todo" });
    const md = renderAndamio(r, r, null, null);
    fs.rmSync(dir, { recursive: true, force: true });
    const m = md.match(/escritos desde Bash[^\n]*top (\d+) de (\d+)/);
    if (!m) { console.error("no encontré el encabezado"); process.exit(1); }
    const prometidas = parseInt(m[1], 10);
    const sec = md.split("escritos desde Bash")[1].split("## ")[0];
    const renderizadas = sec.split("\n").filter((l) => l.startsWith("- ") && l !== "- (ninguno)").length;
    if (prometidas !== renderizadas) {
      console.error("PROMETE " + prometidas + " PERO RENDERIZA " + renderizadas); process.exit(1);
    }
  });
' "$CKPT_MEC" \
  && ok "m2f CONTRA LA FALLA (C-2): el encabezado de escrituras-por-bash usa el largo REAL de lo renderizado, nunca TOP_N a secas — deja de prometer de más" \
  || bad "m2f CONTRA LA FALLA (C-2): el encabezado sigue prometiendo más entradas de las que renderiza"

echo ""
echo "== (m2b) checkpoint-mecanico.sh: hook de PreCompact — detached, lock por-sid, escritura atómica =="
# La mecánica detached/anti-recursión/sourcing la verifica el E2E de abajo (corre el hook PreCompact y
# mide el efecto: el andamio aparece sin bloquear). La declaración en el MANIFEST la cubre la paridad e2.
M2BDIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-m2b.XXXXXX")/r"
mkdir -p "$M2BDIR/.claude/memory"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"hola"}}' \
              '{"message":{"usage":{"cache_read_input_tokens":123}}}' > "$M2BDIR/t.jsonl"
printf '%s' "{\"session_id\":\"m2b-test\",\"transcript_path\":\"$M2BDIR/t.jsonl\",\"cwd\":\"$M2BDIR\"}" \
  | HOME="$M2BDIR" CLAUDE_PROJECT_DIR="$M2BDIR" CLAUDE_BRAIN_DIR="$SCRIPT_DIR/.." bash "$SCRIPT_DIR/hooks/checkpoint-mecanico.sh" >/dev/null 2>&1
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$M2BDIR/.claude/memory/hilo-mental-actual.andamio.md" ] && break; sleep 0.3; done
[ -s "$M2BDIR/.claude/memory/hilo-mental-actual.andamio.md" ] \
  && ok "m2b: end-to-end — el hook PreCompact deja escrito el andamio (detached, sin bloquear)" \
  || bad "m2b: el andamio NO apareció tras invocar el hook"
[ ! -f "$M2BDIR/.claude/memory/hilo-mental-actual.md" ] \
  && ok "m2b: el hook NUNCA toca hilo-mental-actual.md (solo el sidecar .andamio.md)" \
  || bad "m2b: el hook escribió/creó hilo-mental-actual.md — no debía tocarlo"
# (m2b-log) el disparo deja RASTRO en .checkpoint-mecanico.log (fecha · invocador · sid · detalle): una línea
# `lanzado` al disparar y, cuando node (background) termina, `exit=<n> andamio=<mtime>`.
M2BLOG="$M2BDIR/.claude/memory/.checkpoint-mecanico.log"
grep -q 'precompact · sid=m2b-test · lanzado' "$M2BLOG" 2>/dev/null \
  && ok "m2b-log: el disparo registró 'lanzado' con invocador+sid en .checkpoint-mecanico.log" \
  || bad "m2b-log: no quedó rastro de 'lanzado' en el log; got: $(cat "$M2BLOG" 2>/dev/null)"
for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q 'exit=' "$M2BLOG" 2>/dev/null && break; sleep 0.3; done
grep -qE 'exit=[0-9]+ andamio=' "$M2BLOG" 2>/dev/null \
  && ok "m2b-log: al terminar node, el log registró exit=<n> andamio=<mtime>" \
  || bad "m2b-log: node no registró su exit/andamio; got: $(cat "$M2BLOG" 2>/dev/null)"
rm -rf "$(dirname "$M2BDIR")"

# (m2b-lock) disparo con LOCK VIVO → el log registra 'omitido: lock' (no relanza y DICE por qué; sin este
# logging el disparo se omitía en silencio). El lock corta ANTES de correr node → determinista.
LKFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-cklock.XXXXXX")"
mkdir -p "$LKFIX/home/.local/bin" "$LKFIX/mem"
: > "$LKFIX/home/.local/bin/checkpoint-mecanico.js"   # extractor: solo se chequea -f (el lock corta antes de correrlo)
printf '{}' > "$LKFIX/t.jsonl"
: > "$LKFIX/mem/.checkpoint-mecanico-lk.lock"          # lock FRESCO (vivo)
( . "$HOOKS/checkpoint-mecanico-comun.sh"
  HOME="$LKFIX/home" disparar_checkpoint_mecanico "lk" "$LKFIX/t.jsonl" "$LKFIX" "$LKFIX/mem" "" "aviso" )
grep -q 'aviso · sid=lk · omitido: lock' "$LKFIX/mem/.checkpoint-mecanico.log" 2>/dev/null \
  && ok "m2b-lock: lock vivo → el log registra 'omitido: lock' (ya no se omite en silencio)" \
  || bad "m2b-lock: el lock vivo no dejó 'omitido: lock' en el log; got: $(cat "$LKFIX/mem/.checkpoint-mecanico.log" 2>/dev/null)"
rm -rf "$LKFIX"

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

# (b8) recordar-dashboard: RETIRADO (puramente advisory, se ignoraba).
# doc=realidad + dashboard ya son norma dura en brain/norms/global-claude-md.md (sin mecanismo por-push).

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (ds) detectar-shells.sh: filtrado por SOMBRA (no lista fija), escape, artefacto, fail-safe =="
# La lib es sourceable → se prueba con fixtures deterministas (dump inyectado + verificador-de-sombra
# FALSO), sin depender del PATH ni de un tty. Cubre: alias que sombrea un binario SE detecta; alias que
# NO sombrea se ignora (hueco 'lista fija'); fish space-format; escape `command <cmd>` y NUNCA `/bin/`;
# fail-safe con dump vacío; y el upsert de bloques posix/powershell que coexisten sin pisarse.
DSLIB="$SCRIPT_DIR/lib/detectar-shells.sh"
if [ -f "$DSLIB" ]; then
  # verificador de sombra FALSO: sólo ls/grep/cat/curl "son binarios reales"
  # OJO bash-3.2 (macOS): un `)` de un patrón `case` DENTRO de `$(...)` rompe el matcher de paréntesis
  # ingenuo del parser viejo → el verificador fixture usa grep (sin paréntesis), no `case`.
  ds_out="$(
    . "$DSLIB"
    fake_shadow() { printf ' %s ' ' ls grep cat curl ' | grep -q " $1 "; }
    dump="$(printf '%s\n' "alias ll='ls -la'" "grep='grep --color'" "gs='git status'" "ls='ls -G'")"
    echo "POSIX_BITE_START"
    ds_biting posix fake_shadow "$dump"
    echo "POSIX_BITE_END"
    fdump="$(printf '%s\n' "alias ll ls -la" "alias cat bat" "alias gs git status")"
    echo "FISH_BITE_START"
    ds_biting fish fake_shadow "$fdump"
    echo "FISH_BITE_END"
    echo "EMPTY_START"
    ds_biting posix fake_shadow ""
    echo "EMPTY_END"
  )"
  # posix: ls y grep muerden (sombrean); ll y gs NO (no hay binario homónimo en el fixture)
  posix_bite="$(printf '%s\n' "$ds_out" | sed -n '/POSIX_BITE_START/,/POSIX_BITE_END/p')"
  printf '%s' "$posix_bite" | grep -q '^ls	' && printf '%s' "$posix_bite" | grep -q '^grep	' \
    && ok "ds: alias que SOMBREA un binario real se detecta (ls, grep)" \
    || bad "ds: no detectó el alias que sombrea un binario (ls/grep)"
  printf '%s' "$posix_bite" | grep -q '^gs	' \
    && bad "ds: alias que NO sombrea (gs) se coló (hueco 'lista fija' reabierto)" \
    || ok "ds: alias que NO sombrea un binario se IGNORA (gs, ll) — filtrado por sombra, no lista fija"
  # fish: sólo cat muerde (space-format parseado)
  fish_bite="$(printf '%s\n' "$ds_out" | sed -n '/FISH_BITE_START/,/FISH_BITE_END/p')"
  printf '%s' "$fish_bite" | grep -q '^cat	bat' \
    && ok "ds: fish space-format 'alias cat bat' parseado y filtrado (cat muerde)" \
    || bad "ds: no parseó/filtró el formato fish (esperaba cat→bat)"
  printf '%s' "$fish_bite" | grep -q '^gs	' \
    && bad "ds: fish alias que no sombrea (gs) se coló" \
    || ok "ds: fish alias que no sombrea se ignora"
  # fail-safe: dump vacío ⇒ 0 líneas entre los marcadores
  empty_bite="$(printf '%s\n' "$ds_out" | sed -n '/EMPTY_START/,/EMPTY_END/p' | sed '1d;$d')"
  [ -z "$(printf '%s' "$empty_bite" | tr -d '[:space:]')" ] \
    && ok "ds: fail-safe — dump vacío (shell sin rc/tty) ⇒ 0 aliases (no truena)" \
    || bad "ds: dump vacío produjo salida (esperaba nada); got: $empty_bite"
  # artefacto: header + upsert de posix y powershell coexisten sin pisarse, idempotente
  DSART="$(mktemp)"
  (
    . "$DSLIB"
    ds_ensure_artifact_header "$DSART"
    printf 'posix A\nposix B\n' | ds_upsert_block "$DSART" posix
    printf 'PS uno\n' | ds_upsert_block "$DSART" powershell
    printf 'posix A2\n' | ds_upsert_block "$DSART" posix   # re-upsert posix
    ds_ensure_artifact_header "$DSART"                       # header idempotente
  )
  npos="$(grep -c 'shells:posix:INICIO' "$DSART" 2>/dev/null || echo 0)"
  nps="$(grep -c 'shells:powershell:INICIO' "$DSART" 2>/dev/null || echo 0)"
  nhdr="$(grep -c 'GENERADO por install-brain' "$DSART" 2>/dev/null || echo 0)"
  { [ "$npos" = 1 ] && [ "$nps" = 1 ] && [ "$nhdr" = 1 ]; } \
    && ok "ds: artefacto — header(1) + bloque posix(1) + powershell(1) coexisten, upsert idempotente" \
    || bad "ds: artefacto con conteos inesperados (header=$nhdr posix=$npos ps=$nps; esperaba 1/1/1)"
  grep -q '^posix A2$' "$DSART" && ! grep -q '^posix B$' "$DSART" \
    && ok "ds: re-upsert REEMPLAZA el interior del bloque posix (no acumula)" \
    || bad "ds: el re-upsert no reemplazó el bloque posix"
  grep -q '^PS uno$' "$DSART" \
    && ok "ds: el re-upsert de posix PRESERVA el bloque powershell (no se pisan)" \
    || bad "ds: el bloque powershell se perdió al re-escribir posix"
  rm -f "$DSART"
else
  bad "ds: no encuentro la lib $DSLIB"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (c) idempotencia: install-brain.sh 2× contra el \$HOME falso =="
FAKEHOME2="$(mktemp -d "${TMPDIR:-/tmp}/brain-inst.XXXXXX")"
HOME="$FAKEHOME2" bash "$INSTALLER" >/dev/null 2>&1
HOME="$FAKEHOME2" bash "$INSTALLER" >/dev/null 2>&1
GSET2="$FAKEHOME2/.claude/settings.json"
GCLAUDE2="$FAKEHOME2/.claude/CLAUDE.md"

for pat in proteger-arbol rehidratar-hilo aviso-contexto delegacion-gate delegacion-registrar; do
  n="$(jq --arg p "$pat" '[.hooks[]?[]? | select(([.hooks[]?.command]|join(" "))|test($p))] | length' "$GSET2" 2>/dev/null)"
  if [ "$n" = "1" ]; then ok "settings.json: $pat cableado 1× (idempotente)"; else bad "settings.json: $pat aparece ${n:-?}× (esperaba 1)"; fi
done
b="$(grep -c 'BEGIN cortex' "$GCLAUDE2" 2>/dev/null || echo 0)"
e="$(grep -c 'END cortex'   "$GCLAUDE2" 2>/dev/null || echo 0)"
{ [ "$b" = "1" ] && [ "$e" = "1" ]; } && ok "CLAUDE.md: 1 solo bloque de normas (BEGIN/END)" || bad "CLAUDE.md: BEGIN=$b END=$e (esperaba 1/1)"
# RETIRO de una instalación anterior: un HOME con aliases-activos.md + su @import + contenido propio →
# el instalador borra el archivo y quita SOLO su bloque @import, dejando el resto del CLAUDE.md intacto.
FAKEHOME_AL="$(mktemp -d "${TMPDIR:-/tmp}/brain-al.XXXXXX")"; mkdir -p "$FAKEHOME_AL/.claude"
printf '# mi CLAUDE personal\n\nmi linea 1\n\n<!-- brain:import-aliases — VISTA per-máquina de aliases que muerden; GENERADA, NO viaja por git -->\n@aliases-activos.md\n\nmi linea 2\n' > "$FAKEHOME_AL/.claude/CLAUDE.md"
printf '<!-- GENERADO por install-brain -->\n# viejo\n' > "$FAKEHOME_AL/.claude/aliases-activos.md"
HOME="$FAKEHOME_AL" bash "$INSTALLER" >/dev/null 2>&1
{ [ ! -f "$FAKEHOME_AL/.claude/aliases-activos.md" ] \
  && [ "$(grep -c '^@aliases-activos.md' "$FAKEHOME_AL/.claude/CLAUDE.md" 2>/dev/null || true)" = "0" ] \
  && [ "$(grep -c 'brain:import-aliases' "$FAKEHOME_AL/.claude/CLAUDE.md" 2>/dev/null || true)" = "0" ] \
  && grep -q '^mi linea 1$' "$FAKEHOME_AL/.claude/CLAUDE.md" \
  && grep -q '^mi linea 2$' "$FAKEHOME_AL/.claude/CLAUDE.md"; } \
  && ok "fila9 RETIRO: el instalador borra aliases-activos.md + su @import y deja intacto el resto del CLAUDE.md" \
  || bad "fila9 RETIRO: no retiró el artefacto/@import o tocó el resto; got: $(grep -nE 'aliases|mi linea' "$FAKEHOME_AL/.claude/CLAUDE.md" 2>/dev/null | tr '\n' '|')"
rm -rf "$FAKEHOME_AL"
# entorno de máquina = ~/.claude/entorno-maquina.md + su @import 1×
ENT2="$FAKEHOME2/.claude/entorno-maquina.md"
grep -qF "$(uname -srm)" "$ENT2" 2>/dev/null \
  && ok "entorno-maquina.md sembrado con el sistema de ESTA máquina" || bad "entorno-maquina.md ausente o sin el sistema detectado"
nent="$(grep -c '^@entorno-maquina.md' "$GCLAUDE2" 2>/dev/null || echo 0)"
[ "$nent" = "1" ] && ok "CLAUDE.md: @entorno-maquina.md cableado 1× (idempotente)" || bad "CLAUDE.md: @entorno-maquina.md aparece ${nent}× (esperaba 1)"
# un @import cableado a mano (sin marcador) se respeta: no se duplica; y un entorno CURADO (sin bloque) no se toca
FAKEHOME5="$(mktemp -d "${TMPDIR:-/tmp}/brain-inst.XXXXXX")"; mkdir -p "$FAKEHOME5/.claude"
printf '# mío\n@entorno-maquina.md\n' > "$FAKEHOME5/.claude/CLAUDE.md"
printf '# Entorno curado\n- dato a mano\n' > "$FAKEHOME5/.claude/entorno-maquina.md"
HOME="$FAKEHOME5" bash "$INSTALLER" >/dev/null 2>&1
[ "$(grep -c '^@entorno-maquina.md' "$FAKEHOME5/.claude/CLAUDE.md")" = "1" ] \
  && ok "@entorno-maquina.md cableado a mano → no se duplica" || bad "@entorno-maquina.md duplicado sobre uno cableado a mano"
[ "$(cat "$FAKEHOME5/.claude/entorno-maquina.md")" = "$(printf '# Entorno curado\n- dato a mano')" ] \
  && ok "entorno-maquina.md curado a mano (sin bloque) queda intacto" || bad "install-brain tocó un entorno-maquina.md curado a mano"
rm -rf "$FAKEHOME5"
# como-trabajar-con-<usuario>.md sembrado en la memoria GLOBAL per-máquina (esqueleto de TRATO, NO viaja por git)
CT2="$(find "$FAKEHOME2/.claude/projects" -name "como-trabajar-con-$(id -un).md" -type f 2>/dev/null | head -1)"
{ [ -n "$CT2" ] && grep -q 'Cómo trabajar con' "$CT2"; } \
  && ok "como-trabajar-con-<usuario>.md sembrado en la memoria GLOBAL (esqueleto de TRATO)" \
  || bad "falta como-trabajar-con-<usuario>.md sembrado (o sin encabezado esperado)"
# Skills: el set instalado es el {global} del SKILLS-MANIFEST y cada una llega con su árbol completo.
_skw="$(awk '$1!~/^#/ && $2=="global"{print $1}' "$SCRIPT_DIR/skills/MANIFEST" | sort)"
_skg="$(ls "$FAKEHOME2/.claude/skills" 2>/dev/null | sort)"
_skd=""; for _k in $_skw; do diff -rq "$SCRIPT_DIR/skills/$_k" "$FAKEHOME2/.claude/skills/$_k" >/dev/null 2>&1 || _skd="$_skd $_k"; done
{ [ -n "$_skw" ] && [ "$_skw" = "$_skg" ] && [ -z "$_skd" ]; } \
  && ok "skills: instaladas EXACTAMENTE las {global} del SKILLS-MANIFEST, con su árbol completo" \
  || bad "skills: el set instalado no casa el SKILLS-MANIFEST ($(comm -3 <(printf '%s\n' "$_skw") <(printf '%s\n' "$_skg") | tr -d '\t' | tr '\n' ' ')) o difieren de la fuente:$_skd"
# sello de VERSIÓN del brain instalado en ~/.claude/.brain-version (lo lee el tab Cerebro del widget)
# Contrato de 2 líneas: L1 = "<brain/VERSION>.<commits del repo>" · L2 = fecha de instalación.
_stamp="$(cat "$FAKEHOME2/.claude/.brain-version" 2>/dev/null)"
_stampw="$(cat "$SCRIPT_DIR/VERSION").$(git -C "$SCRIPT_DIR" rev-list --count HEAD)
$(date +%Y-%m-%d)"
[ "$_stamp" = "$_stampw" ] \
  && ok "sello .brain-version = versión.commits + fecha de hoy" \
  || bad "sello .brain-version equivocado (quedó '$_stamp', esperaba '$_stampw')"

# (c2) EL SET de .sh en ~/.claude/hooks == EXACTAMENTE {global} del MANIFEST (todos los kinds: hooks +
# libs + scripts se copian ahí). Sin extras, sin repo-tier filtrado, con TODOS los esperados. Antes NO se
# verificaba el CONJUNTO (e7 solo mira el CABLEADO, no los .sh físicos) → un repo-tier huérfano INERTE
# (dod-verificar) o un extra pasaba invisible. Este es el hueco calibrador del audit de tests.
_want="$(awk '$1!~/^#/ && NF>=3 && $2=="global"{print $1".sh"}' "$SCRIPT_DIR/hooks/MANIFEST" | sort)"
_got="$(ls "$FAKEHOME2/.claude/hooks"/*.sh 2>/dev/null | xargs -n1 basename 2>/dev/null | sort)"
if [ "$_want" = "$_got" ]; then
  ok "set exacto: ~/.claude/hooks == {global} del MANIFEST ($(printf '%s\n' "$_want" | grep -c .) archivos, sin extras ni repo-tier)"
else
  bad "set de ~/.claude/hooks NO casa el MANIFEST (< falta en disco / > sobra en disco):
$(diff <(printf '%s\n' "$_want") <(printf '%s\n' "$_got") | grep -E '^[<>]')"
fi

# Reinstalar NO pisa lo del usuario: dashboard, manual de trato, lo escrito fuera del bloque detectado del
# entorno y un porcentaje de autocompact elegido a mano. El bloque detectado sí se refresca.
DASH2="$(find "$FAKEHOME2/.claude/projects" -name dashboard_cerebro.md 2>/dev/null | head -1)"
printf 'mi cabo suelto\n' >> "${DASH2:-/dev/null}"; printf 'mi trato\n' >> "${CT2:-/dev/null}"
sed 's/^- \*\*OS \/ arch:.*/- **OS \/ arch:** `SISTEMA VIEJO`/' "$ENT2" > "$FAKEHOME2/e.tmp" && mv "$FAKEHOME2/e.tmp" "$ENT2"; printf 'mi dato de la máquina\n' >> "$ENT2"
_pct0="$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$GSET2")"
jq '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE="95"' "$GSET2" > "$FAKEHOME2/s.tmp" && mv "$FAKEHOME2/s.tmp" "$GSET2"
_viejo="$(grep -c 'SISTEMA VIEJO' "$ENT2")"
HOME="$FAKEHOME2" bash "$INSTALLER" >/dev/null 2>&1
{ grep -qx 'mi cabo suelto' "$DASH2" && grep -qx 'mi trato' "$CT2"; } 2>/dev/null \
  && ok "reinstalar conserva el dashboard y el manual de trato ya escritos" || bad "reinstalar pisó el dashboard o el manual de trato del usuario"
{ [ "$_viejo" = 1 ] && ! grep -q 'SISTEMA VIEJO' "$ENT2" && grep -qF "$(uname -srm)" "$ENT2" && grep -qx 'mi dato de la máquina' "$ENT2"; } \
  && ok "reinstalar refresca el bloque detectado del entorno y conserva lo escrito fuera de él" || bad "reinstalar no refrescó el bloque detectado o perdió lo escrito fuera de él"
_pct1="$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$GSET2")"
{ [ "$_pct0" = 70 ] && [ "$_pct1" = 95 ]; } \
  && ok "autocompact: una máquina nueva recibe 70 y un 95 puesto a mano se respeta al reinstalar" || bad "autocompact: nueva=$_pct0 (esperaba 70), tras reinstalar sobre 95=$_pct1"

# C2: persist_env_active captura el VALOR ACTIVO de una env del brain en settings.json .env (no un
# default). Un HOME fresco con CLAUDE_SESSIONS_DRIVE exportada al correr install-brain queda con ese
# valor en .env; SIN la var activa, la clave NO se inventa. (Antídoto a setearla ad-hoc por sesión.)
FAKEHOME3="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2.XXXXXX")"
HOME="$FAKEHOME3" CLAUDE_SESSIONS_DRIVE="/tmp/mi-drive-de-sesiones" bash "$INSTALLER" >/dev/null 2>&1
[ "$(jq -r '.env.CLAUDE_SESSIONS_DRIVE // empty' "$FAKEHOME3/.claude/settings.json" 2>/dev/null)" = "/tmp/mi-drive-de-sesiones" ] \
  && ok "C2: install-brain persiste CLAUDE_SESSIONS_DRIVE ACTIVA en settings.json (.env)" \
  || bad "C2: no persistió el valor activo de CLAUDE_SESSIONS_DRIVE"
FAKEHOME4="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2b.XXXXXX")"
( unset CLAUDE_SESSIONS_DRIVE; HOME="$FAKEHOME4" bash "$INSTALLER" >/dev/null 2>&1 )
[ -z "$(jq -r '.env.CLAUDE_SESSIONS_DRIVE // empty' "$FAKEHOME4/.claude/settings.json" 2>/dev/null)" ] \
  && ok "C2: sin CLAUDE_SESSIONS_DRIVE activa → NO inventa la clave (solo captura lo real)" \
  || bad "C2: inventó CLAUDE_SESSIONS_DRIVE sin estar activa"
rm -rf "$FAKEHOME3" "$FAKEHOME4" 2>/dev/null

# Bonus: el desinstalador deja settings.json sin las entradas del cerebro y sin el bloque de normas
if [ -f "$SCRIPT_DIR/uninstall-brain.sh" ]; then
  # A2 (auditoría 2026-10-22): parseo de args. --help/--dry-run/opción-desconocida NO deben desinstalar.
  # FALLAN contra 6ce9913 (sin parseo: --help ejecutaba la desinstalación REAL). Corren ANTES del uninstall real.
  # Lo del usuario que debe sobrevivir, y los aliases que dejó una versión anterior del instalador.
  mkdir -p "$FAKEHOME2/.claude/skills/mi-skill"; echo mia > "$FAKEHOME2/.claude/skills/mi-skill/SKILL.md"
  echo 'exit 0' > "$FAKEHOME2/.claude/hooks/mi-hook-local.sh"; echo 'lapida' > "$FAKEHOME2/.claude/hooks/dod-verificar.sh"
  jq '.hooks.Stop += [{hooks:[{type:"command",command:"bash \"$HOME/.claude/hooks/mi-hook-local.sh\""}]}]' "$GSET2" > "$FAKEHOME2/s.tmp" && mv "$FAKEHOME2/s.tmp" "$GSET2"
  printf '\nmi norma personal\n\n<!-- brain:import-aliases -->\n@aliases-activos.md\n' >> "$GCLAUDE2"; echo viejo > "$FAKEHOME2/.claude/aliases-activos.md"
  _u_help_rc=0; HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" --help >/dev/null 2>&1 || _u_help_rc=$?
  { [ "$_u_help_rc" = 0 ] && [ -f "$FAKEHOME2/.claude/hooks/proteger-arbol.sh" ]; } \
    && ok "A2: uninstall-brain --help → ayuda (rc 0) y NO desinstala (antes --help ejecutaba la real)" \
    || bad "A2: uninstall-brain --help desinstaló o falló (rc=$_u_help_rc)"
  _u_bad_rc=0; HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" --foo >/dev/null 2>&1 || _u_bad_rc=$?
  { [ "$_u_bad_rc" = 2 ] && [ -f "$FAKEHOME2/.claude/hooks/proteger-arbol.sh" ]; } \
    && ok "A2: opción desconocida → rc=2 y NO desinstala" || bad "A2: opción desconocida no dio rc=2 o mutó (rc=$_u_bad_rc)"
  # --dry-run: ningún archivo de ~/.claude cambia, aparece ni desaparece (cksum: portable).
  _u_foto() { (cd "$FAKEHOME2/.claude" && find . -type f -exec cksum {} + | sort -k3); }
  _u_f1="$(_u_foto)"
  HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" --dry-run >/dev/null 2>&1
  { [ -n "$_u_f1" ] && [ "$_u_f1" = "$(_u_foto)" ]; } \
    && ok "A2: --dry-run no cambia NINGÚN archivo de ~/.claude" || bad "A2: --dry-run modificó la instalación: $(diff <(printf '%s\n' "$_u_f1") <(_u_foto) | grep '^[<>]' | awk '{print $1,$4}' | head -5 | tr '\n' ' ')"
  HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" >/dev/null 2>&1
  # SET COMPLETO {global} kind=hook derivado del MANIFEST (NO un subconjunto hardcodeado): así el test
  # SÍ caza un BRAIN_PAT drifteado que haría que uninstall omitiera hooks y dejara cableados ZOMBIE. Un check
  # que solo mirara los hooks dentro del BRAIN_PAT viejo nunca detectaría el faltante.
  # Match por LISTA EXACTA de basenames (no regex): mismo criterio que _settings_wires del instalador (de
  # cada command se extrae el basename .sh y se compara con el set del MANIFEST). Un regex `nombre\.sh` contaría
  # un hook AJENO lookalike (mi-merge-develop-guard.sh) como "zombie" y fallaría en falso.
  _unames=(); while IFS= read -r _uh; do [ -n "$_uh" ] && _unames+=("$_uh.sh"); done \
    < <(awk '$1!~/^#/ && NF>=3 && $2=="global" && $3=="hook"{print $1}' "$SCRIPT_DIR/hooks/MANIFEST")
  if [ "${#_unames[@]}" -gt 0 ]; then
    left="$(jq '[.hooks[]?[]?.hooks[]? | select([(.command // "")|scan("[^/\"\\s]+\\.sh")] | any(. as $n | $ARGS.positional | index($n)))] | length' "$GSET2" --args "${_unames[@]}" 2>/dev/null)"
  else left="?"; fi
  [ "${left:-x}" = "0" ] && ok "uninstall: 0 cableados del cerebro en settings.json (set COMPLETO {global} kind=hook por nombre EXACTO — cazaría un BRAIN_PAT drifteado)" || bad "uninstall: quedan ${left:-?} cableados ZOMBIE (BRAIN_PAT no cubre todo el set del MANIFEST)"
  grep -q 'BEGIN cortex' "$GCLAUDE2" && bad "uninstall: quedó el bloque de normas" || ok "uninstall: bloque de normas removido"
  [ "$(ls "$FAKEHOME2/.claude/hooks")" = mi-hook-local.sh ] && ok "uninstall: quita todos los .sh del cerebro (vivos y retirados) y deja el hook propio" || bad "uninstall: en hooks/ quedó [$(ls "$FAKEHOME2/.claude/hooks" | tr '\n' ' ')] (esperaba solo mi-hook-local.sh)"
  { [ "$(jq -r '[.hooks[][].hooks[].command]|join(" ")' "$GSET2")" = 'bash "$HOME/.claude/hooks/mi-hook-local.sh"' ] && [ -f "$FAKEHOME2/.claude/skills/mi-skill/SKILL.md" ] && grep -qx 'mi norma personal' "$GCLAUDE2" && [ -f "$DASH2" ]; } \
    && ok "uninstall: conserva lo del usuario (cableado, skill, texto del CLAUDE.md y dashboard)" || bad "uninstall: se llevó algo del usuario (cableado, skill propia, texto del CLAUDE.md o dashboard)"
  [ -f "$FAKEHOME2/.claude/aliases-activos.md" ] && bad "uninstall: quedó el artefacto aliases-activos.md" || ok "uninstall: artefacto aliases-activos.md eliminado"
  grep -qE 'brain:import-aliases|^@aliases-activos' "$GCLAUDE2" 2>/dev/null && bad "uninstall: quedó el @import de aliases en CLAUDE.md" || ok "uninstall: @import de aliases removido de CLAUDE.md"
  grep -qE 'brain:import-entorno|^@entorno-maquina' "$GCLAUDE2" 2>/dev/null && bad "uninstall: quedó el @import del entorno en CLAUDE.md" || ok "uninstall: @import del entorno removido de CLAUDE.md"
  [ -f "$FAKEHOME2/.claude/entorno-maquina.md" ] && ok "uninstall: entorno-maquina.md (dato curado) se conserva" || bad "uninstall: borró entorno-maquina.md"
  # A2 MEDIO: TODAS las skills del brain se quitan (derivadas del glob brain/skills/*), no solo 8 hardcodeadas.
  _sk_left=0
  for _skd in "$SCRIPT_DIR/skills"/*/; do [ -d "$_skd" ] || continue; [ -d "$FAKEHOME2/.claude/skills/$(basename "$_skd")" ] && _sk_left=$((_sk_left+1)); done
  [ "$_sk_left" = 0 ] \
    && ok "A2: uninstall quita TODAS las skills del brain (del glob, no 8 hardcodeadas → antes dejaba ~17)" \
    || bad "A2: quedaron $_sk_left skills del brain tras el uninstall (lista hardcodeada drifteada)"
fi
rm -rf "$FAKEHOME2"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (jq-roto) un jq que está en el PATH pero no se puede ejecutar (el enlace de winget en Git Bash) =="
JRH="$(mktemp -d "${TMPDIR:-/tmp}/brain-jr.XXXXXX")"; mkdir -p "$JRH/bin" "$JRH/.claude"; echo '{"model":"mio"}' > "$JRH/.claude/settings.json"
printf '#!/bin/sh\necho "jq: Permission denied" >&2; exit 126\n' > "$JRH/bin/jq"; chmod +x "$JRH/bin/jq"
jrout="$(HOME="$JRH" PATH="$JRH/bin:$PATH" bash "$INSTALLER" 2>&1)"; jrrc=$?
{ printf '%s' "$jrout" | grep -q 'NO se puede ejecutar.*Permission denied' && ! printf '%s' "$jrout" | grep -q 'JSON INVÁLIDO'; } \
  && ok "jq-roto: el instalador dice que jq no corre y por qué, sin culpar al settings.json" || bad "jq-roto: el instalador no nombró la causa: $(printf '%s' "$jrout" | grep -iE 'error|inv' | head -2)"
{ [ "$jrrc" -ne 0 ] && ! printf '%s' "$jrout" | grep -qE '^(listo:|ok: hooks cableados)'; } \
  && ok "jq-roto: sale con error y no dice que quedó instalado" || bad "jq-roto: salió rc=$jrrc o afirmó haber terminado"
{ [ "$(cat "$JRH/.claude/settings.json")" = '{"model":"mio"}' ] && [ -f "$JRH/.claude/hooks/proteger-arbol.sh" ] && [ -f "$JRH/.claude/skills/checkpoint/SKILL.md" ] && grep -q 'BEGIN cortex' "$JRH/.claude/CLAUDE.md"; } \
  && ok "jq-roto: instala lo demás (hooks, skills y normas) y no toca el settings.json" || bad "jq-roto: dejó a medias hooks, skills o normas, o tocó el settings.json"
HOME="$JRH" CLAUDE_BRAIN_DIR="$SCRIPT_DIR/.." PATH="$JRH/bin:$PATH" bash "$JRH/.claude/hooks/verificar-cerebro.sh" 2>&1 | grep -q 'jq está en .* NO se puede ejecutar' \
  && ok "jq-roto: verificar-cerebro lo señala en vez de dar jq por bueno" || bad "jq-roto: verificar-cerebro da por bueno un jq que no corre"
HOME="$JRH" bash "$INSTALLER" >/dev/null 2>&1
{ [ $? = 0 ] && [ "$(jq -r .model "$JRH/.claude/settings.json")" = mio ] && jq -e '[.hooks[][].hooks[].command]|any(test("proteger-arbol"))' "$JRH/.claude/settings.json" >/dev/null; } \
  && ok "jq-roto: con un jq que sí corre, volver a instalar cablea todo" || bad "jq-roto: tras arreglar jq, reinstalar no cableó"
rm -rf "$JRH"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (hook-propio) un hook del usuario con nombre parecido, o en la misma entrada, no se confunde con uno del cerebro =="
HPH="$(mktemp -d "${TMPDIR:-/tmp}/brain-hp.XXXXXX")"; mkdir -p "$HPH/.claude/hooks"; HPS="$HPH/.claude/settings.json"
HPMIO='bash "$HOME/.claude/hooks/mi-proteger-arbol.sh"'; HPHER='bash /x/hermano-propio.sh'
jq -n --arg c "$HPMIO" '{hooks:{PreToolUse:[{matcher:"Write",hooks:[{type:"command",command:$c}]}]}}' > "$HPS"
hp_n() { jq -r --arg c "$1" '[.hooks[]?[]?.hooks[]?|select(.command==$c)]|length' "$HPS" 2>/dev/null; }
HOME="$HPH" bash "$INSTALLER" >/dev/null 2>&1
[ "$(hp_n 'bash "$HOME/.claude/hooks/proteger-arbol.sh"')" = 1 ] \
  && ok "hook-propio: con un mi-proteger-arbol.sh del usuario, el proteger-arbol del cerebro SÍ se cablea" \
  || bad "hook-propio: el proteger-arbol del cerebro quedó sin cablear por un hook ajeno de nombre parecido"
[ "$(jq -r --arg c "$HPMIO" '.hooks.PreToolUse[]|select(any(.hooks[];.command==$c))|.matcher' "$HPS")" = Write ] \
  && ok "hook-propio: instalar no le cambia el matcher al hook del usuario" || bad "hook-propio: instalar alteró el matcher del hook del usuario"
# verificar-cerebro: quitar el cableado del cerebro deja solo el parecido → debe reportar que falta
jq --arg c 'bash "$HOME/.claude/hooks/proteger-arbol.sh"' '.hooks.PreToolUse |= map(select(all(.hooks[];.command!=$c)))' "$HPS" > "$HPS.t" && mv "$HPS.t" "$HPS"
HOME="$HPH" CLAUDE_BRAIN_DIR="$SCRIPT_DIR/.." bash "$HPH/.claude/hooks/verificar-cerebro.sh" 2>&1 | grep -q 'NO cableado.*proteger-arbol' \
  && ok "hook-propio: verificar-cerebro reporta que falta proteger-arbol aunque haya uno parecido" || bad "hook-propio: verificar-cerebro da por cableado a proteger-arbol por uno parecido"
HOME="$HPH" bash "$INSTALLER" >/dev/null 2>&1
jq --arg c "$HPHER" '(.hooks.PreToolUse[]|select(any(.hooks[];.command|test("fondo-por-tiempo")))|.hooks) += [{type:"command",command:$c}]' "$HPS" > "$HPS.t" && mv "$HPS.t" "$HPS"
HOME="$HPH" bash "$SCRIPT_DIR/uninstall-brain.sh" >/dev/null 2>&1
[ "$(jq -c '[.hooks[]?[]?.hooks[]?.command]|sort' "$HPS")" = "$(jq -nc --arg a "$HPMIO" --arg b "$HPHER" '[$a,$b]|sort')" ] \
  && ok "hook-propio: desinstalar quita los del cerebro y deja los dos del usuario" \
  || bad "hook-propio: desinstalar no dejó exactamente los hooks del usuario: $(jq -c '[.hooks[]?[]?.hooks[]?.command]' "$HPS")"
rm -rf "$HPH"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (a3-pr) proteger-ramas: A3 — un POST de protección fallido → rc≠0 y NO miente 'aplicada' =="
# ANTES (set +e) el script hacía DELETE+POST a ciegas; si el POST fallaba, la rama quedaba DESPROTEGIDA y el
# script igual decía "norma de ramas aplicada" + exit 0. Fix A3: verifica el POST, exit≠0 y mensaje honesto.
# FALLA contra 6ce9913. Hermético por PATH: un glab FALSO se prependea a PATH (el script ya no lee ninguna
# env de mock — honra el PATH, con sus dirs estándar appendeados como fallback). Mismo criterio que el resto
# de guards: en producción NO existe perilla que cambie el veredicto (MEDIO mock-env, auditoría 2026-10-22).
if [ -f "$SCRIPT_DIR/proteger-ramas.sh" ]; then
  A3MB="$(mktemp -d "${TMPDIR:-/tmp}/a3pr.XXXXXX")"
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *protected_branches/main|*protected_branches/develop) exit 1;;
  *DELETE*protected_branches*) exit 0;;
  *POST*protected_branches*) exit 1;;
  *branches/develop*) exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  chmod +x "$A3MB/glab"
  a3rc=0; a3out="$(PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r 2>&1)" || a3rc=$?
  { [ "$a3rc" -ne 0 ] && ! printf '%s' "$a3out" | grep -q 'norma de ramas aplicada'; } \
    && ok "a3-pr: POST de protección FALLÓ → rc≠0 y NO dice 'aplicada' (antes: exit 0 + 'aplicada' con la rama DESPROTEGIDA)" \
    || bad "a3-pr: un POST fallido salió rc=$a3rc o afirmó 'aplicada' (A3 roto)"
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *protected_branches/main|*protected_branches/develop) exit 1;;
  *POST*protected_branches*) echo "$*" >> "$A3LOG"; exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  chmod +x "$A3MB/glab"; export A3LOG="$A3MB/log"; : > "$A3LOG"
  a3_niveles() { grep -c "name=$1&push_access_level=0&merge_access_level=40&allow_force_push=false" "$A3LOG"; }
  a3rc2=0; a3out2="$(PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r 2>&1)" || a3rc2=$?
  { [ "$a3rc2" = 0 ] && printf '%s' "$a3out2" | grep -q 'norma de ramas aplicada' && [ "$(a3_niveles main)" = 1 ] && [ "$(a3_niveles develop)" = 1 ]; } \
    && ok "a3-pr control: ramas sin proteger → main y develop quedan con push=nadie, merge=Maintainer, sin force-push" || bad "a3-pr control: no pidió la protección correcta de main y develop (rc=$a3rc2; pidió: $(tr '\n' ' ' < "$A3LOG"))"
  # Rama protegida pero FLOJA (los developers pueden pushear): se corrige.
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *DELETE*protected_branches*) exit 0;;
  *POST*protected_branches*) echo "$*" >> "$A3LOG"; exit 0;;
  *protected_branches/*) echo '{"push_access_levels":[{"access_level":30}],"merge_access_levels":[{"access_level":40}],"allow_force_push":false}'; exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  : > "$A3LOG"; PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r >/dev/null 2>&1
  { [ "$(a3_niveles main)" = 1 ] && [ "$(a3_niveles develop)" = 1 ]; } \
    && ok "a3-pr: una rama protegida con push abierto a developers se vuelve a proteger con push=nadie" \
    || bad "a3-pr: dejó floja una rama ya protegida con push abierto (pidió: $(tr '\n' ' ' < "$A3LOG"))"
  # BAJO (auditoría 2026-10-23, claudio): si una rama YA está protegida con NUESTRA config exacta (push=0,
  # merge=40, force=false), se DEJA INTACTA — sin DELETE+POST → sin la ventana de desprotección. El mock
  # devuelve la config correcta en el GET y hace FALLAR DELETE y POST (exit 1): si el script los llamara, el
  # POST fallido daría rc≠0 → rc=0 PRUEBA que NI DELETE NI POST se corrieron. Falla vs el viejo (que siempre
  # DELETE+POST → aquí habría llamado el POST que falla → rc≠0).
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *DELETE*protected_branches*|*POST*protected_branches*) echo "$*" >> "$A3LOG"; exit 1;;
  *protected_branches/main|*protected_branches/develop) echo '{"name":"b","push_access_levels":[{"access_level":0}],"merge_access_levels":[{"access_level":40}],"allow_force_push":false}'; exit 0;;
  *branches/develop*) exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  : > "$A3LOG"
  a3rc3=0; a3out3="$(PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r 2>&1)" || a3rc3=$?
  { [ "$a3rc3" = 0 ] && [ ! -s "$A3LOG" ] && printf '%s' "$a3out3" | grep -q 'norma de ramas aplicada'; } \
    && ok "a3-pr: rama YA protegida con la config correcta → NO re-aplica (sin ventana DELETE→POST; rc0 prueba que el POST/DELETE no se llamaron)" \
    || bad "a3-pr: una rama ya correcta re-aplicó (DELETE/POST se llamaron); rc=$a3rc3 out=$(printf '%s' "$a3out3" | tr '\n' '|')"
  rm -rf "$A3MB"; unset A3LOG
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (fr) forzar-revision: lo que entrega un agente u otra sesión se revisa con la skill estandar-pruebas =="
# El registro de la sesión se arma con filas capturadas de Claude Code; cada una lleva su propio uuid, como en uno real.
FILAS="$SCRIPT_DIR/tests/fixtures/registro-claude"; FRH="$(mktemp -d "${TMPDIR:-/tmp}/brain-fr.XXXXXX")"
FRS=11111111-2222-4333-8444-555555555555; FRT="$FRH/$FRS.jsonl"; FRN=0
fr_nueva() { rm -rf "$FRH/$FRS" "$FRH/cfg"; mkdir -p "$FRH/$FRS/subagents" "$FRH/cfg"; : > "$FRT"; }                      # sesión nueva, sin frenos contados
fr_llega() { FRN=$((FRN + 1)); jq -c --arg u "u$FRN" ".uuid=\$u | .timestamp=(now | todate) | ${2:-.}" "$FILAS/$1.json" >> "$FRT"; }                   # <fila> [cambio]
fr_ficha() { for _a in $(jq -r '(.origin // .attachment.origin).senderTaskId' "$FILAS"/agente-turno.json "$FILAS"/agente-medio-turno.json) a0000000000000005; do cp "$FILAS/ficha-$1.json" "$FRH/$FRS/subagents/agent-$_a.meta.json"; done; }   # el tipo del agente que entrega
fr_hook()  { jq -c --arg t "$FRT" ".transcript_path=\$t | ${2:-.}" "$EVENTOS/$1.json" | CLAUDE_CONFIG_DIR="$FRH/cfg" "$FRP" -e "$FRTOPE" bash "$HOOKS/forzar-revision.sh"; }
# Si el hook se cuelga, a los 30 s se corta con todo lo que lanzó: cae la prueba y la suite sigue.
FRTOPE='my $p = fork // exit 1; if (!$p) { setpgrp; exec @ARGV or exit 127 } $SIG{ALRM} = sub { kill 9, -$p; exit 124 }; alarm 30; waitpid $p, 0; exit $? >> 8'
FRP="$(command -v perl)"; fr_espera() { local n=0; until [ -e "$1" ] || [ $((n += 1)) -gt 1000 ]; do sleep 0.01; done; }      # a que aparezca un archivo, unos diez segundos
fr_dice()  { [ -n "$1" ] || { echo nada; return; }; printf '%s' "$1" | jq -r 'if .decision == "block" then "frena" elif .systemMessage then "avisa" elif .hookSpecificOutput.additionalContext then "le dice" else "?" end' 2>/dev/null; }
fr_cita()  { printf '%s' "$1" | jq -r '.reason // .hookSpecificOutput.additionalContext // ""' | grep -q 'Invoca AHORA el skill estandar-pruebas.*§6.*§5'; }

# Un master recibe "PR #12 abierto…" de otro y va a cerrar el turno. Llega como turno propio o a medio turno: es lo mismo.
for _f in master-turno master-medio-turno; do
  fr_nueva; fr_llega $_f; fr_llega skill-estandar '.message.content[0].input.skill="checkpoint"'; o1="$(fr_hook stop)"; fr_llega skill-estandar; o2="$(fr_hook stop)"
  { [ "$(fr_dice "$o1")" = frena ] && fr_cita "$o1" && [ -z "$o2" ]; } && ok "fr: entrega de otra sesión ($_f) → no cierra el turno sin invocar estandar-pruebas, aunque invoque otra; invocada, cierra" \
    || bad "fr: $_f: cerró sin revisar, o siguió frenando ya invocada la skill; got: $o1 / $o2"
done

# En los repos de GitLab lo que se entrega es un MR. Si la sesión ya lo había nombrado, lo que llega es la respuesta.
fr_nueva; fr_llega master-turno '.origin.body="MR !12 abierto: el listado ya filtra por fecha"'; o1="$(fr_hook stop)"
fr_nueva; fr_llega mensaje-mandado '.message.content[0].input.message="MR !12 abierto: el listado ya filtra"'; fr_llega master-turno '.origin.body="MR !12 integrado"'; o2="$(fr_hook stop)"
{ [ "$(fr_dice "$o1")" = frena ] && [ -z "$o2" ]; } && ok "fr: la entrega de un MR de GitLab frena; la respuesta sobre un MR propio, no" || bad "fr: dejó pasar la entrega de un MR, o frenó por la respuesta sobre uno propio; got: $o1 / $o2"

# Le escriben algo que no es una entrega.
fr_nueva; fr_llega master-turno '.origin.body="Estoy al 80 % de contexto, ¿me compactas?\nVoy en el PR #12."'; o1="$(fr_hook stop)"; fr_llega master-turno; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: un mensaje que no entrega nada en su primer renglón no frena, aunque abajo cite un PR" \
  || bad "fr: frenó por un mensaje que no es entrega, o dejó pasar la entrega siguiente; got: $o1 / $o2"

# Un número largo o una palabra hecha de letras de la a a la f se parecen a un commit y no lo son. El commit de verdad, en el mismo lugar, sí frena.
for _m in "4821093 renglones revisados, voy a la mitad" "acabada la lectura, sigo con el registro"; do
  fr_nueva; fr_llega master-turno ".origin.body=\"$_m\""; o1="$(fr_hook stop)"; fr_llega master-turno '.origin.body="a1b2c3d listo, voy a la mitad"'; o2="$(fr_hook stop)"
  { [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: \"${_m%% *}\" no es un commit y no frena; a1b2c3d sí" || bad "fr: tomó $_m por un commit, o dejó pasar uno de verdad; got: $o1 / $o2"
done

# Lanza un agente en segundo plano: al lanzarlo y mientras dice que sigue esperando no pasa nada; cuenta cuando entrega su reporte.
for _f in agente-turno agente-medio-turno; do
  fr_nueva; fr_ficha general-purpose; fr_llega agente-lanzado; fr_llega aviso-agente-espera; o1="$(fr_hook stop)"; fr_llega $_f; o2="$(fr_hook stop)"
  fr_llega skill-estandar; fr_llega aviso-agente-termino; o3="$(fr_hook stop)"
  { [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ] && fr_cita "$o2" && [ -z "$o3" ]; } && ok "fr: un agente ($_f) → frena al entregar su reporte, no al lanzarlo ni por sus avisos" \
    || bad "fr: $_f: frenó antes de la entrega, no frenó con ella o volvió a frenar ya revisada; got: $o1 / $o2 / $o3"
done

# Un agente en primer plano devuelve su resultado en la misma llamada, y además deja su reporte: cuenta igual, según lo que sea.
for _f in general-purpose web-fetch; do fr_nueva; fr_ficha $_f; fr_llega agente-primer-plano; fr_llega agente-medio-turno; [ $_f = web-fetch ] && o2="$(fr_hook stop)" || o1="$(fr_hook stop)"; done
{ [ "$(fr_dice "$o1")" = frena ] && [ -z "$o2" ]; } && ok "fr: el reporte de un agente en primer plano frena; el de uno de consulta, no" || bad "fr: en primer plano dejó pasar el reporte, o frenó por una consulta; got: $o1 / $o2"

# Un agente que solo consulta no entrega trabajo, aunque su reporte cite un PR o un commit.
fr_nueva; fr_ficha web-fetch; fr_llega agente-turno '.origin.body="PR #12 en a1b2c3d"'; o1="$(fr_hook stop)"; fr_llega agente-turno; o2="$(FORZAR_REVISION_CONSULTA="Explore,Plan" fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: un agente de solo consulta no frena; cuáles lo son se configura" \
  || bad "fr: frenó por un agente de consulta, o la lista no se puede cambiar; got: $o1 / $o2"

# Un agente que sigue trabajando le manda una nota a quien lo lanzó: todavía no entrega.
fr_nueva; fr_ficha general-purpose; fr_llega agente-turno 'del(.origin.handback, .origin.handbackReportText, .origin.handbackToolUseId) | .origin.body="Voy en a1b2c3d"'; o1="$(fr_hook stop)"; fr_llega agente-turno; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: la nota de un agente que sigue trabajando no frena; su reporte sí" \
  || bad "fr: frenó por una nota a medio trabajo, o no por el reporte; got: $o1 / $o2"

# Quien ignora el freno no se queda encerrado: a la cuarta avisa y suelta ese turno, aunque en ese rato le llegue otra entrega. En el siguiente vuelve a frenar, hasta que invoque la skill.
fr_nueva; fr_llega master-turno; r=""; for _i in 1 2; do r="$r$(fr_dice "$(fr_hook stop)") "; for _j in 1 2 3 4; do r="$r$(fr_dice "$(fr_hook stop '.stop_hook_active=true')") "; [ $_j != 3 ] || fr_llega master-turno; done; done; fr_llega skill-estandar; r="$r$(fr_dice "$(fr_hook stop)")"
[ "$r" = "frena frena frena avisa nada frena frena frena avisa nada nada" ] && ok "fr: tres frenos por turno, avisa y suelta; el turno siguiente vuelve a frenar, hasta que se invoca la skill" || bad "fr: el tope no soltó el turno, no avisó o apagó el freno para los siguientes; got: $r"

# Quien entregó recibe la respuesta: cita el PR que esta sesión nombró primero, con un commit que nunca había visto. No es una entrega.
fr_nueva; fr_llega mensaje-mandado; fr_llega master-turno '.origin.body="#12 integrado a develop: 6d4f082"'; o1="$(fr_hook stop)$(fr_hook llega-sesion)"
fr_llega master-turno '.origin.body="PR #12 revisado (6d4f082), falta el caso vacío"'; o1="$o1$(fr_hook stop)"; fr_llega master-turno '.origin.body="PR #13 abierto"'; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: la respuesta sobre un PR que esta sesión entregó no frena ni avisa; la entrega de otro PR sí frena" \
  || bad "fr: frenó a quien entregó por la respuesta que le dieron, o calló ante una entrega ajena; got: $o1 / $o2"

# Quien revisa contesta sobre ese mismo PR, y le mandan la corrección: es otra entrega, aunque ya haya hablado del PR.
fr_nueva; fr_llega master-turno; fr_llega skill-estandar; fr_llega mensaje-mandado '.message.content[0].input.message="PR #12: falta el caso vacío"'; o1="$(fr_hook stop)"
fr_llega master-turno '.origin.body="PR #12 corregido, commit 5d314db"'; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: la segunda entrega del mismo PR vuelve a frenar a quien lo revisa" \
  || bad "fr: a quien revisa no lo frenó la corrección, o lo frenó sin que llegara nada; got: $o1 / $o2"

# Un commit cuenta como el mismo aunque lo citen con más o menos caracteres.
fr_nueva; fr_llega mensaje-mandado '.message.content[0].input.message="Listo en a1b2c3d"'; fr_llega master-turno '.origin.body="a1b2c3d4e5 revisado"'; o1="$(fr_hook stop)"; fr_llega master-turno '.origin.body="b1b2c3d4e5 listo"'; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: reconoce el commit propio aunque la respuesta lo cite más largo" || bad "fr: no reconoció el commit propio, o tomó por propio el ajeno; got: $o1 / $o2"

# Sesión larga y ya empezada: parte de la última compactación, lo dice, y en adelante lee solo lo nuevo. Todo lo leído pasa por grep: se anota.
mkdir -p "$FRH/bin"; printf '#!/usr/bin/env bash\ntee -a "%s/leido" | "%s" "$@"\n' "$FRH" "$(type -P grep)" > "$FRH/bin/grep"; chmod +x "$FRH/bin/grep"
fr_paja() { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) printf "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"%0100d\"}]}}\n", i }' >> "$FRT"; }
fr_lee() { : > "$FRH/leido"; PATH="$FRH/bin:$PATH" fr_hook stop; }
fr_nueva; fr_llega master-turno '.origin.body="PR #1 PRINCIPIO"'; fr_paja 30000; fr_llega compactacion; fr_paja 9000
o1="$(fr_lee)"; _ini="$(grep -c PRINCIPIO "$FRH/leido")"; fr_paja 10; fr_llega master-turno; o2="$(fr_lee)"; _lee=$(wc -c < "$FRH/leido")
{ [ "$(fr_dice "$o1")" = avisa ] && [ "$_ini" = 0 ] && [ "$(fr_dice "$o2")" = frena ] && [ "$_lee" -gt 1000 ] && [ "$_lee" -lt 10000 ]; } && ok "fr: registro largo → la primera vez no pasa de la última compactación y lo dice; después lee solo lo nuevo" \
  || bad "fr: leyó el principio del registro, volvió a leer lo ya leído o no dijo que empezó a medias; got: $o1 / principio $_ini, leyó $_lee / $o2"

# El renglón que Claude Code todavía está escribiendo no se pierde.
fr_nueva; fr_llega skill-estandar; fr_hook stop >/dev/null; _l="$(jq -c .uuid=\"cortada\" "$FILAS/master-turno.json")"; printf '%s' "${_l:0:300}" >> "$FRT"; o1="$(fr_hook stop)"; printf '%s\n' "${_l:300}" >> "$FRT"; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: una entrega leída a medio escribir cuenta cuando termina de escribirse" || bad "fr: se perdió la entrega que se estaba escribiendo; got: $o1 / $o2"

# Los números de PR se repiten entre repos y una sesión dura meses: lo que nombró hace 15 días ya no cuenta como suyo; hace 2, sí.
fr_hace() { date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -v-"$1"d +%Y-%m-%dT%H:%M:%S.000Z; }
r=""; for _d in 15 2; do for _junto in si no; do                    # leído todo junto, o en dos fines de turno
  fr_nueva; fr_llega mensaje-mandado ".timestamp=\"$(fr_hace $_d)\""; [ $_junto = si ] || r="$r$(fr_hook stop)"; fr_llega master-turno; r="$r$(fr_dice "$(fr_hook stop)") "
done; done
[ "$r" = "frena frena nada nada " ] && ok "fr: un PR nombrado hace 15 días ya no es de esta sesión y su entrega frena; nombrado hace 2, es la respuesta" || bad "fr: dejó pasar la entrega de un PR con un número viejo, u olvidó el de hace dos días; got: $r"

# Quien ajusta el freno a su gusto: con un solo freno por turno suelta al segundo intento, y con un día de memoria el PR de hace dos ya es ajeno.
fr_nueva; fr_llega master-turno; r="$(FORZAR_REVISION_MAX_FRENOS=1 fr_hook stop | jq -r .decision) $(fr_dice "$(FORZAR_REVISION_MAX_FRENOS=1 fr_hook stop '.stop_hook_active=true')")"
[ "$r" = "block avisa" ] && ok "fr: FORZAR_REVISION_MAX_FRENOS cambia cuántas veces frena en un turno" || bad "fr: no respetó cuántos frenos se le pidieron; got: $r"
r=""; for _o in 1 3; do fr_nueva; fr_llega mensaje-mandado ".timestamp=\"$(fr_hace 2)\""; fr_llega master-turno; r="$r$(fr_dice "$(FORZAR_REVISION_OLVIDA_DIAS=$_o fr_hook stop)") "; done
[ "$r" = "frena nada " ] && ok "fr: FORZAR_REVISION_OLVIDA_DIAS cambia a los cuántos días olvida un PR" || bad "fr: no respetó a los cuántos días olvidar; got: $r"

# El estado de una sesión que no termina nunca no crece sin límite: al guardar se quitan los vencidos.
fr_nueva; fr_llega skill-estandar; fr_hook stop >/dev/null; _e="$FRH/cfg/state/forzar-revision/$FRS.json"; _viejos=$(($(date +%s) - 15 * 86400))
jq -c --argjson t "$_viejos" '.de = ([range(5000) | {key: "#\(.)", value: {q: "yo", t: $t}}] | from_entries)' "$_e" > "$_e.x" && mv "$_e.x" "$_e"; _a=$(wc -c < "$_e"); fr_llega mensaje-mandado; fr_hook stop >/dev/null; _b=$(wc -c < "$_e")
{ [ "$_a" -gt 100000 ] && [ "$_b" -lt 1000 ] && grep -q '#12' "$_e"; } && ok "fr: al guardar, el estado suelta lo vencido y conserva lo de hoy" || bad "fr: el estado de la sesión crece sin límite, o perdió lo reciente; tenía $_a bytes, quedó en $_b"

# El estado se borra a los 14 días sin usarse; el de una sesión que sigue corriendo, no. El PR #77 solo consta en el estado: si se borrara,
# la respuesta frenaría. Su candado tampoco, aunque lleve semanas sin tocarse: si otro evento lo tiene tomado, borrarlo dejaría entrar a dos.
fr_nueva; fr_llega skill-estandar; fr_hook stop >/dev/null; _e="$FRH/cfg/state/forzar-revision/$FRS.json"; jq -c '.de["#77"] = {q: "yo", t: now}' "$_e" > "$_e.x" && mv "$_e.x" "$_e"
cp "$_e" "${_e%/*}/vieja.json"; : > "${_e%/*}/vieja.json.candado"; ln "$_e.candado" "$FRH/mismo"; touch -t 202001010000 "${_e%/*}"/vieja.json* "$_e.candado"; _a="$(ls "${_e%/*}" | grep -c .)"; fr_llega master-turno '.origin.body="PR #77 revisado"'; o1="$(fr_hook stop)"; r="$(ls "${_e%/*}" | tr '\n' ' ')$([ "$_e.candado" -ef "$FRH/mismo" ] || echo "otro candado")"
{ [ "$_a" = 4 ] && [ "$r" = "${_e##*/} ${_e##*/}.candado " ] && [ -z "$o1" ]; } && ok "fr: se borra el estado de las sesiones que ya no corren y se queda el de la viva" || bad "fr: se acumulan estados viejos, o borró el de la sesión viva; había $_a, quedan: $r; got: $o1"

# El registro cambió por debajo (la sesión se mudó de carpeta o de máquina), a uno más chico o a otro más grande: vuelve a empezar y lo dice.
r=""; for _n in 1 60; do
  fr_nueva; fr_llega mensaje-mandado; fr_paja 20; fr_hook stop >/dev/null; : > "$FRT"; fr_paja $_n; fr_llega master-turno '.origin.body="PR #12 revisado"'; r="$r$(fr_dice "$(fr_hook stop)") "; fr_llega master-turno '.origin.body="PR #13 abierto"'; r="$r$(fr_dice "$(fr_hook stop)") "
done
[ "$r" = "avisa frena avisa frena " ] && ok "fr: con otro registro debajo vuelve a empezar, lo dice y no olvida qué PR eran suyos" || bad "fr: leyó desde un punto que no existe, calló o frenó a ciegas; got: $r"

# Dos fines de turno a la vez no se pisan la cuenta. El cruce se provoca siempre: el primero se detiene al leer el registro, ya adentro, hasta que
# el segundo también entre a leer; si el segundo espera su turno, como debe, el primero sigue solo al medio segundo.
mkdir -p "$FRH/lento"; cat > "$FRH/lento/tail" <<'STUB'
#!/bin/bash
n=0; : > "$CRUCE.$QUIEN"
[ "$QUIEN" != a ] || until [ -e "$CRUCE.b" ] || [ $((n += 1)) -gt 50 ]; do sleep 0.01; done
exec /usr/bin/tail "$@"
STUB
chmod +x "$FRH/lento/tail"; export CRUCE="$FRH/cruce"; fr_freno() { grep -ho 'freno [0-9]* de [0-9]*' "$@" | sort -k2n | tr '\n' ' '; }
fr_nueva; fr_llega master-turno; rm -f "$CRUCE".*
QUIEN=a PATH="$FRH/lento:$PATH" fr_hook stop '.stop_hook_active=true' > "$FRH/a" & fr_espera "$CRUCE.a"; QUIEN=b PATH="$FRH/lento:$PATH" fr_hook stop '.stop_hook_active=true' > "$FRH/b"; wait
r="$(fr_freno "$FRH/a" "$FRH/b")"; [ "$r" = "freno 1 de 3 freno 2 de 3 " ] && ok "fr: dos eventos a la vez cuentan dos frenos" || bad "fr: dos eventos se pisaron la cuenta; got: $r"

# Con muchos a la vez, como cuando llegan varios mensajes juntos, cada uno cuenta.
fr_nueva; fr_llega master-turno; rm -f "$FRH"/m*; for _i in 1 2 3 4 5 6 7 8; do FORZAR_REVISION_MAX_FRENOS=20 fr_hook stop '.stop_hook_active=true' > "$FRH/m$_i" & done; wait
r="$(fr_freno "$FRH"/m*)"; [ "$r" = "$(printf 'freno %s de 20 ' 1 2 3 4 5 6 7 8)" ] && ok "fr: ocho eventos a la vez cuentan ocho frenos" || bad "fr: con muchos a la vez se perdieron frenos; got: $r"

# A uno lo matan a media lectura, con el candado tomado: el siguiente entra sin esperar y cuenta.
fr_nueva; fr_llega master-turno; rm -f "$CRUCE".*; jq -c --arg t "$FRT" '.transcript_path=$t' "$EVENTOS/stop.json" > "$FRH/evento"
QUIEN=a PATH="$FRH/lento:$PATH" CLAUDE_CONFIG_DIR="$FRH/cfg" bash "$HOOKS/forzar-revision.sh" < "$FRH/evento" > "$FRH/a" 2>/dev/null & _p=$!; fr_espera "$CRUCE.a"; { kill -9 $_p; wait $_p; } 2>/dev/null
r="[$(cat "$FRH/a")] $(fr_freno <(fr_hook stop))"; [ "$r" = "[] freno 1 de 3 " ] && ok "fr: si a uno lo matan a medias, el siguiente frena como si nada" || bad "fr: el que murió a medias dejó trabado al siguiente; got: $r"

# Si otro no suelta el candado, o no hay con qué tomarlo, no frena y dice cuál de las tres cosas pasó. (El plazo de espera se acorta a un segundo.)
mkdir -p "$FRH/corto" "$FRH/roto" "$FRH/sinperl"; printf '#!/bin/bash\nexec "%s" "${@:1:$#-1}" 1\n' "$(command -v perl)" > "$FRH/corto/perl"; printf '#!/bin/bash\nexit 2\n' > "$FRH/roto/perl"; chmod +x "$FRH"/*/perl
for _t in bash jq cat tr stat find mkdir basename; do ln -s "$(command -v $_t)" "$FRH/sinperl/$_t"; done
fr_nueva; fr_llega master-turno; fr_hook stop >/dev/null; _k="$FRH/cfg/state/forzar-revision/$FRS.json.candado"
r="$( { exec 9>"$_k"; perl -MFcntl=:flock -e 'open(my $f, ">&=", 9); flock($f, LOCK_EX)'; PATH="$FRH/corto:$PATH" fr_hook stop 9>&-; } | jq -r .systemMessage)|$(PATH="$FRH/roto:$PATH" fr_hook stop | jq -r .systemMessage)|$(jq -c --arg t "$FRT" '.transcript_path=$t' "$EVENTOS/stop.json" | PATH="$FRH/sinperl" CLAUDE_CONFIG_DIR="$FRH/cfg" "$BASH" "$HOOKS/forzar-revision.sh" | jq -r .systemMessage)"
case "$r" in *"otro evento"*"no freno"*"|"*"no pude tomar"*"no freno"*"|"*"falta perl"*"no freno"*) ok "fr: con el candado ocupado, sin poder tomarlo o sin perl, no frena y dice cuál de las tres fue" ;; *) bad "fr: sin candado frenó a ciegas o no dijo por qué; got: $r" ;; esac

# Compactar no perdona la entrega que ya se había visto; la que ya se revisó, o la de antes de que el freno empezara a leer la sesión, no vuelve.
fr_nueva; fr_llega master-turno; r="$(fr_dice "$(fr_hook stop)")"; fr_llega compactacion; r="$r $(fr_dice "$(fr_hook stop)")"; fr_llega skill-estandar; fr_llega compactacion; r="$r $(fr_dice "$(fr_hook stop)")"
fr_nueva; fr_llega master-turno; fr_llega compactacion; r="$r $(fr_dice "$(fr_hook stop)")"
[ "$r" = "frena frena nada nada" ] && ok "fr: lo pendiente sigue pendiente después de compactar; lo ya revisado y lo de antes de empezar, no" || bad "fr: compactar borró lo pendiente, o revivió lo que no debía; got: $r"

# La persona lo apaga con un archivo, para una sesión o para la máquina, aunque la sesión ya esté abierta: ni avisa ni frena, y lo dice una vez.
r=""; for _a in apagado.$FRS apagado; do
  fr_nueva; fr_llega master-turno; r="$r$(fr_dice "$(fr_hook stop)")"; _k="$FRH/cfg/state/forzar-revision"; touch "$_k/apagado.otra-sesion"; r="$r $(fr_dice "$(fr_hook stop)")"; touch -t 202001010000 "$_k/$_a"
  o1="$(fr_hook stop)"; r="$r $(fr_dice "$o1") $(fr_dice "$(fr_hook stop)") $(fr_dice "$(fr_hook llega-sesion)")"; printf '%s' "$o1" | grep -q "$_k/$_a: no aviso ni freno" || r="$r sin decir cómo se enciende"
  fr_hook stop '.session_id="otra"' >/dev/null; [ -e "$_k/$_a" ] || r="$r se borró solo"; rm "$_k/$_a"; r="$r $(fr_dice "$(fr_hook stop)") | "
done
[ "$r" = "frena frena avisa nada nada frena | frena frena avisa nada nada frena | " ] && ok "fr: apagado para la sesión o la máquina, ni avisa ni frena y lo dice una vez; al quitar el archivo vuelve" || bad "fr: apagado siguió actuando, calló que lo está o no se pudo volver a encender; got: $r"

# Lo que no se puede leer no frena, y se dice una vez: sin la ficha del agente, o sin registro.
fr_nueva; fr_llega agente-turno; o1="$(fr_hook stop)"; o2="$(fr_hook stop)"; o3="$(fr_hook stop '.transcript_path="/no/existe.jsonl"')"
{ [ "$(fr_dice "$o1")" = avisa ] && [ -z "$o2" ] && [ "$(fr_dice "$o3")" = avisa ]; } && ok "fr: lo que no puede leer no frena y lo dice, sin repetirlo en cada turno" \
  || bad "fr: frenó a ciegas, calló o repitió el aviso; got: $o1 / $o2 / $o3"

# Sin dónde llevar la cuenta de los frenos no hay tope: no frena, y lo dice. Un mensaje que llega sin su texto tampoco frena.
fr_nueva; mkdir -p "$FRH/cfg/state/forzar-revision"; chmod 500 "$FRH/cfg/state/forzar-revision"; fr_llega master-turno; o1="$(fr_hook stop)"; chmod 700 "$FRH/cfg/state/forzar-revision"
fr_nueva; fr_llega master-turno 'del(.origin.body)'; o2="$(fr_hook stop)"
{ [ "$(fr_dice "$o1")" = avisa ] && printf '%s' "$o1" | grep -q 'no puedo guardar' && [ "$(fr_dice "$o2")" = avisa ] && printf '%s' "$o2" | grep -q 'sin su texto'; } && ok "fr: si no puede llevar la cuenta, o el mensaje llega sin texto, no frena y dice por qué" \
  || bad "fr: frenó sin poder contar, o calló que un mensaje llegó sin texto; got: $o1 / $o2"

# Cuando la entrega llega como turno, a Claude se lo dicen ahí mismo; a la persona que escribe, o por una consulta, no le sale nada.
fr_nueva; fr_ficha general-purpose; r="$(fr_dice "$(fr_hook llega-agente)") $(fr_dice "$(fr_hook llega-sesion)")"; o1="$(fr_hook llega-agente)"; o2="$(fr_hook llega-sesion)"
fr_ficha web-fetch; r="$r $(fr_dice "$(fr_hook llega-agente)") $(fr_dice "$(fr_hook llega-sesion '.prompt|=sub("PR #12 abierto: el";"Voy al 80 %: el")')") $(fr_dice "$(fr_hook llega-sesion '.prompt="revisa el PR #12"|.transcript_path="/no/existe.jsonl"')")"
{ [ "$r" = "le dice le dice nada nada nada" ] && fr_cita "$o1" && fr_cita "$o2"; } && ok "fr: al llegar una entrega Claude recibe la orden de revisarla; con una consulta, un aviso o lo que escribe la persona, nada" \
  || bad "fr: a Claude no le llegó la orden de revisar, o le llegó sin que hubiera entrega; got: $r"

# Recién instalado el cerebro, los comandos que quedaron conectados avisan al llegar la entrega y frenan al cerrar el turno.
FRI="$(mktemp -d "${TMPDIR:-/tmp}/brain-fri.XXXXXX")"; HOME="$FRI" bash "$INSTALLER" >/dev/null 2>&1
fr_puesto() { local c; c="$(jq -r --arg e "$2" '.hooks[$e][]?.hooks[]?.command | select(test("forzar-revision"))' "$FRI/.claude/settings.json")"; [ -n "$c" ] && jq -c --arg t "$FRT" '.transcript_path=$t' "$EVENTOS/$1.json" | env -u CLAUDE_CONFIG_DIR HOME="$FRI" bash -c "$c"; }
fr_nueva; o1="$(fr_puesto llega-sesion UserPromptSubmit)"; fr_llega master-turno; o2="$(fr_puesto stop Stop)"
{ [ "$(fr_dice "$o1")" = "le dice" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: instalado, avisa al llegar la entrega y frena al cerrar el turno" || bad "fr: el instalador no lo dejó conectado a sus dos momentos; got: $o1 / $o2"
rm -rf "$FRH" "$FRI"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (nr-seed) nuevo-repo: siembra SOLO main+develop (+tags), NO todas las ramas del template =="
# Corre el script COMPLETO: glab falso por PATH y git@gitlab.com: reescrito a repos bare de juguete.
NRSH="$SCRIPT_DIR/nuevo-repo.sh"
if [ -f "$NRSH" ]; then
  NRW="$(mktemp -d "${TMPDIR:-/tmp}/nrseed.XXXXXX")"; mkdir -p "$NRW/bin" "$NRW/t" "$NRW/g"
  git init -q --bare "$NRW/t/plantilla.git" >/dev/null 2>&1; git init -q --bare -b main "$NRW/g/nuevo.git" >/dev/null 2>&1
  ( git init -q "$NRW/work"; cd "$NRW/work"; git config user.email t@t; git config user.name t
    git checkout -q -b main; echo a > a; git add a; git commit -qm a; git tag v1.0
    git checkout -q -b develop; echo b > b; git add b; git commit -qm b
    git checkout -q -b feat/x; echo c > c; git add c; git commit -qm c
    git remote add origin "$NRW/t/plantilla.git"; git push -q origin --all; git push -q origin --tags ) >/dev/null 2>&1
  cat > "$NRW/bin/glab" <<'GLABMOCK'
#!/usr/bin/env bash
echo "$*" >> "$NRLOG"
case "$*" in
  *api\ groups/*) echo '{"id":42,"name":"g","projects":[{"id":901},{"id":902}]}';;
  *projects/g%2Fnuevo*) echo '{"id":77}';;
  *DELETE*|*POST*) : ;;
  *protected_branches/*) exit 1;;
  *projects/77*) echo '{"default_branch":"main"}';;
esac
GLABMOCK
  chmod +x "$NRW/bin/glab"
  _nrout="$(NRLOG="$NRW/log" HOME="$NRW" PATH="$NRW/bin:$PATH" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$NRW/.insteadOf" GIT_CONFIG_VALUE_0="git@gitlab.com:" \
    bash "$NRSH" g/nuevo --from t/plantilla --dir "$NRW/clon" 2>&1)"; _nrrc=$?
  _nrrefs="$(git -C "$NRW/g/nuevo.git" show-ref 2>/dev/null | sed 's|.* ||' | sort | tr '\n' ' ')"
  { git -C "$NRW/t/plantilla.git" show-ref --verify --quiet refs/heads/feat/x && [ "$_nrrefs" = "refs/heads/develop refs/heads/main refs/tags/v1.0 " ]; } \
    && ok "nr-seed: el repo nuevo nace con main+develop+tags y SIN feat/x (ya no --mirror de todas las ramas)" \
    || bad "nr-seed: el repo nuevo no nació con main+develop+tags exactos: [$_nrrefs]"
  grep -q 'POST projects .*namespace_id=42 ' "$NRW/log" \
    && ok "nr-seed: el proyecto se crea en el grupo pedido (42), no en el id de un proyecto anidado" \
    || bad "nr-seed: el proyecto se creó en otro grupo: $(grep 'POST projects ' "$NRW/log")"
  { [ "$_nrrc" = 0 ] && [ "$(grep -c 'POST projects/77/protected_branches' "$NRW/log")" = 2 ] && [ -f "$NRW/clon/a" ]; } \
    && ok "nr-seed: termina con las dos ramas protegidas y el repo clonado" \
    || bad "nr-seed: no protegió las dos ramas o no clonó (rc=$_nrrc): $(printf '%s' "$_nrout" | tail -3 | tr '\n' '|')"
  rm -rf "$NRW"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (ccd) install-brain honra CLAUDE_CONFIG_DIR (el override de Claude Code para ~/.claude) =="
# Antes install-brain hardcodeaba ~/.claude e IGNORABA CLAUDE_CONFIG_DIR → con el override puesto, el cerebro
# se instalaba en el lugar EQUIVOCADO (~/.claude) y Claude Code, que lee de CLAUDE_CONFIG_DIR, no lo veía.
CCDHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-ccd.XXXXXX")"; CCDCFG="$CCDHOME/cfg-alt"
HOME="$CCDHOME" CLAUDE_CONFIG_DIR="$CCDCFG" bash "$INSTALLER" >/dev/null 2>&1
# los hooks/skills/settings van al CLAUDE_CONFIG_DIR, NO a ~/.claude
[ -f "$CCDCFG/hooks/proteger-arbol.sh" ] \
  && ok "ccd: los hooks se instalan en \$CLAUDE_CONFIG_DIR/hooks (no en ~/.claude)" \
  || bad "ccd: los hooks NO llegaron a \$CLAUDE_CONFIG_DIR/hooks (install-brain ignoró el override)"
[ -f "$CCDCFG/settings.json" ] \
  && ok "ccd: settings.json se escribe en \$CLAUDE_CONFIG_DIR" \
  || bad "ccd: no hay settings.json en \$CLAUDE_CONFIG_DIR"
[ -f "$CCDCFG/skills/cerrar-slice/SKILL.md" ] \
  && ok "ccd: las skills se instalan en \$CLAUDE_CONFIG_DIR/skills" \
  || bad "ccd: las skills NO llegaron a \$CLAUDE_CONFIG_DIR/skills"
# NADA se filtró a ~/.claude (la ruta vieja hardcodeada)
[ ! -d "$CCDHOME/.claude" ] \
  && ok "ccd: con CLAUDE_CONFIG_DIR puesto, NADA se escribe en ~/.claude (no se filtra a la ruta vieja)" \
  || bad "ccd: install-brain TODAVÍA tocó ~/.claude pese al override"
# el comando del hook en settings.json apunta a \$CLAUDE_CONFIG_DIR/hooks (no al ~/.claude literal)
if command -v jq >/dev/null 2>&1; then
  cmd="$(jq -r '[.hooks[]?[]?.hooks[]?.command] | map(select(test("proteger-arbol"))) | first // ""' "$CCDCFG/settings.json" 2>/dev/null)"
  { [ -n "$cmd" ] && echo '{}' | HOME="$CCDHOME" CLAUDE_CONFIG_DIR="$CCDCFG" bash -c "$cmd" >/dev/null 2>&1; } \
    && ok "ccd: el comando cableado CORRE el hook instalado en \$CLAUDE_CONFIG_DIR" \
    || bad "ccd: el comando cableado no encuentra el hook (cmd='$cmd')"
else
  echo "  SKIP ccd: sin jq para inspeccionar el comando del hook"
fi
# (La sub-prueba de dedupe POR-REPO se retiró con el cerebro por-repo: ya no hay copias del
#  cerebro por-repo ni cláusula de dedupe; el cerebro vive solo en global.)
# agentes-costo.json: install lo escribe en $CLAUDE_CONFIG_DIR; delegacion-comun debe LEERLO del mismo dir.
[ -f "$CCDCFG/agentes-costo.json" ] \
  && ok "ccd: install escribe agentes-costo.json en \$CLAUDE_CONFIG_DIR" \
  || bad "ccd: agentes-costo.json NO quedó en \$CLAUDE_CONFIG_DIR"
ccd_regf="$(CLAUDE_CONFIG_DIR="$CCDCFG" bash -c '. "'"$HOOKS"'/delegacion-comun.sh" 2>/dev/null; printf "%s" "${REG_FILE:-}"')"
[ "$ccd_regf" = "$CCDCFG/agentes-costo.json" ] \
  && ok "ccd: delegacion-comun LEE agentes-costo.json del mismo \$CLAUDE_CONFIG_DIR donde install lo escribió" \
  || bad "ccd: delegacion-comun resuelve REG_FILE a la ruta vieja (got '$ccd_regf', esperado '\$CCDCFG/agentes-costo.json')"
rm -rf "$CCDHOME"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (c2) refresh de normas: un bloque VIEJO se REEMPLAZA en su lugar =="
FAKEHOME3="$(mktemp -d "${TMPDIR:-/tmp}/brain-refresh.XXXXXX")"
mkdir -p "$FAKEHOME3/.claude"
G3="$FAKEHOME3/.claude/CLAUDE.md"
printf 'mi config a mano (antes)\n\n<!-- BEGIN cortex -->\nNORMA VIEJA OBSOLETA\n<!-- END cortex -->\n\nmi config a mano (despues)\n' > "$G3"
HOME="$FAKEHOME3" bash "$INSTALLER" >/dev/null 2>&1
grep -q 'NORMA VIEJA OBSOLETA' "$G3" && bad "refresh: quedó la norma vieja (no reemplazó)" || ok "refresh: la norma vieja fue reemplazada"
grep -q 'Definición de' "$G3" && ok "refresh: el bloque nuevo quedó" || bad "refresh: falta el bloque nuevo"
n3="$(grep -c 'BEGIN cortex' "$G3" 2>/dev/null || echo 0)"
[ "$n3" = "1" ] && ok "refresh: 1 solo bloque tras refrescar" || bad "refresh: $n3 bloques (esperaba 1)"
{ grep -q 'mi config a mano (antes)' "$G3" && grep -q 'mi config a mano (despues)' "$G3"; } \
  && ok "refresh: conserva la config del usuario alrededor del bloque" || bad "refresh: se comió config del usuario"
# red de seguridad: al REFRESCAR un bloque existente se deja un respaldo CLAUDE.md.bak (la sección personal NO está en git)
grep -q 'NORMA VIEJA OBSOLETA' "$G3.bak" 2>/dev/null && ok "refresh: CLAUDE.md.bak guarda la versión anterior" || bad "refresh: CLAUDE.md.bak no existe o no guarda la versión anterior"
rm -rf "$FAKEHOME3"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (c3) anti-pérdida: BEGIN cortex SIN su END → NO tocar (no comerse la sección personal) =="
# Caso peligroso: un CLAUDE.md con BEGIN pero sin END (truncado / corrida previa a medias). El awk pondría
# skip=1 para siempre y borraría TODO lo posterior al BEGIN. La guarda debe DETECTARLO y no tocar el archivo.
FAKEHOME4="$(mktemp -d "${TMPDIR:-/tmp}/brain-noend.XXXXXX")"
mkdir -p "$FAKEHOME4/.claude"
G4="$FAKEHOME4/.claude/CLAUDE.md"
printf 'seccion PERSONAL imprescindible\n\n<!-- BEGIN cortex -->\nbloque a medias sin cierre\nMAS config personal DESPUES del begin\n<!-- brain:import-aliases -->\n@aliases-activos.md\n' > "$G4"
G4_before="$(cat "$G4")"
HOME="$FAKEHOME4" bash "$INSTALLER" >/dev/null 2>&1
# fail-safe: no debió reescribir el archivo en ese caso (queda idéntico)
[ "$(cat "$G4")" = "$G4_before" ] && ok "c3: archivo intacto (no tocado ante BEGIN sin END)" || bad "c3: modificó un archivo con BEGIN sin END"
rm -rf "$FAKEHOME4"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (d) los .ps1 son ASCII puro (Windows PowerShell 5.1 lee un .ps1 sin BOM como ANSI, no UTF-8, =="
echo "==     y un no-ASCII -acento, em-dash, emoji- le rompe la tokenización. caso real: un Windows ajeno) =="
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
if command -v perl >/dev/null 2>&1; then
  # perl (no grep): determinista e igual en GNU/BSD/ugrep/Git-Bash. Sale 1 si hay algún byte >0x7F.
  ps1_noascii=0; ps1_n=0
  while IFS= read -r f; do
    ps1_n=$((ps1_n+1))
    if perl -0777 -ne 'exit(/[^\x00-\x7F]/ ? 1 : 0)' "$f" 2>/dev/null; then
      :   # ASCII limpio
    else
      bad "ASCII: $f tiene bytes no-ASCII (romperá PowerShell 5.1)"; ps1_noascii=1
    fi
  done < <(find "$REPO_ROOT" -name '*.ps1' -not -path '*/.git/*' -not -path '*/build/*')
  [ "$ps1_n" -gt 0 ] || { bad "ASCII: no encontré ningún .ps1 que revisar"; ps1_noascii=1; }
  [ "$ps1_noascii" = 0 ] && ok "ASCII: todos los .ps1 son ASCII puro (a prueba de PowerShell 5.1)"
else
  echo "  (perl no disponible -> salto el guard ASCII de .ps1)"
fi

# (La batería d2 del detector de aliases de PowerShell de install-brain.ps1 se retiró junto con Write-PSBlock.)

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e) sin referencias circulares NUEVAS entre elementos del cerebro =="
# Allowlist de pares bidireccionales BENIGNOS conocidos (skill<->hook enforcement / lib<->consumidor /
# hooks-hermanos). Un par NUEVO fuera de aqui = posible referencia circular -> revisalo (peor que una
# contradiccion). El test COMPUTA los pares en cada corrida, no depende de contarlos a mano.
CE_ALLOW="cerrar-slice|estandar-pruebas
estandar-pruebas|forzar-revision
cerrar-slice|dod-verificar
delegacion-comun|delegacion-gate
delegacion-comun|delegacion-registrar
delegacion-gate|limite-gasto
cerrar-slice|checkpoint
cerrar-slice|rehidratar-hilo
checkpoint|rehidratar-hilo
checkpoint|reconstruir-contexto
reconstruir-contexto|rehidratar-hilo
checkpoint|to-do
aviso-contexto|rehidratar-hilo
aviso-contexto|checkpoint
aviso-drift-cerebro|barrer-ramas
aviso-drift-cerebro|drift-cerebro-comun
proteger-fuente-cerebro|verificar-cerebro
aviso-drift-cerebro|verificar-cerebro
auditar-coherencia-cerebro|auditar-proceso-algoritmo
auditar-coherencia-cerebro|auditar-suficiencia-operativa
canonizar-cerebro|desinflar-memorias
canonizar-cerebro|reubicar-master
auditar-coherencia-cerebro|canonizar-cerebro
auditar-suficiencia-operativa|canonizar-cerebro
desinflar-memorias|positivar-doc
drift-cerebro-comun|exportar-sesion-master
drift-cerebro-comun|proteger-fuente-cerebro
drift-cerebro-comun|verificar-cerebro
checkpoint|checkpoint-mecanico
checkpoint|contrato-hilo
analizar-comando-git|proteger-arbol
proteger-arbol|ramas-zombie
aviso-contexto|checkpoint-mecanico-comun
aviso-contexto|checkpoint-mecanico
aviso-contexto|estado-cerebro-comun
estado-cerebro-comun|limpiar-impl-ramas
checkpoint-mecanico|checkpoint-mecanico-comun
limpiar|limpiar-impl-ramas
limpiar|limpiar-impl-worktrees
limpiar|limpiar-impl-residuo
recordar-cosechar|sincronizar-tasklist
recordar-cosechar|to-do
sincronizar-tasklist|to-do
aviso-contexto|medir-contexto
forzar-checkpoint|medir-contexto
aviso-contexto|forzar-checkpoint
checkpoint|forzar-checkpoint
merge-develop-guard|turno-nocturno"
# auditar-coherencia-cerebro|auditar-proceso-algoritmo: FAMILIA declarada, no ciclo — proceso-algoritmo
# es la METODOLOGÍA y apunta a secciones CONCRETAS de coherencia-cerebro (que es su modo-cerebro
# empaquetado) donde vive el detalle; el contenido está en los dos lados, así que el lector no da vueltas.
# Fusión de skills: consolidar-cerebro, unificar-cerebro, cosechar-sesion,
# claude-proyecto-autocontenido y revisar-entregables-agentes se retiraron como skills separados — su
# contenido se absorbió en canonizar-cerebro (modos consolidar/reconciliar/sembrar) y cerrar-slice §5
# (cosecha) / orquestar-fanout (bucle de verificación). Nuevos pares FAMILIA, no ciclo:
# canonizar-cerebro|desinflar-memorias: canonizar (Familia) apunta a desinflar-memorias como higiene de
# CONTENIDO ortogonal a su ESTRUCTURA; desinflar-memorias (modo reconciliar, antes citaba a
# unificar-cerebro) apunta de vuelta a canonizar-cerebro por el mismo dato — mismo handshake documentado
# que ya existía entre los 3 skills fusionados, ahora con el nombre único.
# canonizar-cerebro|reubicar-master: canonizar (modo sembrar, Familia) declara DÓNDE vive el cerebro;
# reubicar-master lo MUEVE de casa y cita a canonizar-cerebro como su hermana (antes citaba a
# claude-proyecto-autocontenido, ya fusionado) — mismo handshake de subordinación que
# canonizar-cerebro|auditar-suficiencia-operativa (definición vive en un lado, el otro solo apunta).
# recordar-unificar-cerebro (SessionStart, puramente advisory) se RETIRÓ —
# su regla subió a norma en global-claude-md.md § "Modelo MINI-DEVELOP"; canonizar-cerebro (modo
# reconciliar) ya no tiene un disparador hook, queda a disciplina (ver MANIFEST tier retirado).
# auditar-coherencia-cerebro|canonizar-cerebro y auditar-suficiencia-operativa|canonizar-cerebro: MISMO
# handshake de subordinación que ya vivía entre estos 2 auditores y consolidar-cerebro (ahora modo
# consolidar de canonizar-cerebro) — la convención CLAUDE.md+MEMORY.md se define UNA vez en
# canonizar-cerebro; cada auditor solo la CITA como su destino de migración. La definición vive en un
# lado, el lector no rebota.
# Los 3 pares de arriba (OLA1): exportar-sesion-master, proteger-fuente-cerebro y verificar-cerebro
# ahora SOURCEAN drift-cerebro-comun.sh para reusar su resolve_brain_dir() — es lib<->consumidor
# (igual que delegacion-comun|delegacion-gate arriba), no una dependencia circular real.
# checkpoint|checkpoint-mecanico: el SKILL.md documenta que debe LEER/FUSIONAR
# el andamio que escribe el hook checkpoint-mecanico.sh, y el hook menciona la skill "checkpoint" en su
# propio encabezado (contexto de por qué existe) — es la misma relación consumidor<->productor documentada
# de un par de arriba, no un ciclo.
# checkpoint|forzar-checkpoint: skill<->hook ENFORCEMENT (igual que el patrón de arriba). El hook
# forzar-checkpoint EXIGE la skill checkpoint (trigger 2: no entregar /compact sin checkpoint reciente), y el
# SKILL.md de checkpoint documenta que ese orden está forzado por el hook — definición en un lado, apunte en el
# otro, no un ciclo.
# merge-squash-guard + confirmar-merge-develop se fusionaron en
# merge-develop-guard — sus pares con analizar-comando-git (lib<->consumidor), git-branch-guard (hooks
# hermanos, ambos sobre acg), juez-comun (lib<->consumidor) y cerrar-slice (skill<->guard, como los demás
# pares de cerrar-slice de arriba) son la MISMA relación benigna de siempre, solo con el nombre nuevo.
# checkpoint|contrato-hilo: la lib es el CONTRATO del footer del hilo — la skill la
# corre al volcar (fail-loud) y la lib documenta a su consumidor. Es lib<->consumidor, como los 3
# pares de drift-cerebro-comun de arriba; el contenido no rebota entre los dos.
# analizar-comando-git|proteger-arbol: proteger-arbol sourcea la lib (si viviera fuera del candado común,
# quedaría ciego a -C/git.exe/cross-repo) — es lib<->consumidor, como
# delegacion-comun|delegacion-gate. La lib solo MENCIONA a proteger-arbol en un comentario (por qué el
# heredoc-aware reemplaza su viejo filtro propio); no hay un source de vuelta ni contenido que rebote.
# proteger-arbol|ramas-zombie: proteger-arbol USA bz_es_zombie (su carril B1 decide el riesgo de un `branch
# -D` por rama) — consumidor→lib; ramas-zombie solo MENCIONA a proteger-arbol en un comentario (por qué la
# señal (p) NO corre ahí: proteger-arbol pregunta por commits orfanados, no por contenido). Sin source de vuelta.
# analizar-comando-git|limpiar-residuo: acg__cache_confiable usa
# CLAUDE_RESIDUO_DIAS_TMP como fallback de TTL para que ambos compartan la MISMA política declarada (7 días)
# sobre la MISMA familia de archivos (acg-mrdest-*) — limpiar-residuo YA mencionaba a analizar-comando-git
# (los barre); ahora la lib menciona a limpiar-residuo EN UN COMENTARIO para explicar de dónde sale el
# default. Ninguno sourcea al otro ni hay contenido que rebote — es acuerdo de POLÍTICA, no dependencia.
# aviso-contexto|checkpoint-mecanico-comun, aviso-contexto|checkpoint-mecanico y
# checkpoint-mecanico|checkpoint-mecanico-comun: el lanzador del
# andamio se FACTORIZÓ a la lib checkpoint-mecanico-comun.sh; aviso-contexto.sh (umbral) y
# checkpoint-mecanico.sh (PreCompact) la SOURCEAN (lib<->consumidor) y son hooks HERMANOS que se mencionan
# en sus encabezados (contexto de por qué existen). No es ciclo — la mecánica vive UNA vez, en la lib.
# limpiar|limpiar-impl-{ramas,worktrees,residuo}: los 3
# ejecutables sueltos limpiar-ramas.sh/limpiar-worktrees.sh/limpiar-residuo.sh
# se renombraron (git mv, misma lógica) a limpiar-impl-*.sh y quedaron RETIRADOS como nombres públicos
# (ver MANIFEST); el dispatcher limpiar.sh es el único punto de entrada. Es dispatcher<->implementación
# (el dispatcher exec-ea cada impl por nombre; cada impl documenta en su cabecera que se invoca vía
# `limpiar.sh <subcomando>`, no un ciclo de contenido — la lógica de cada barrido vive UNA vez, en su impl.
# recordar-cosechar|sincronizar-tasklist, recordar-cosechar|to-do, sincronizar-tasklist|to-do: la
# maquinaria del espejo/sembrado vive UNA vez en la lib
# sincronizar-tasklist.sh; el hook recordar-cosechar.sh la SOURCEA (lib<->consumidor) y el skill to-do la
# EJECUTA para el sentido inverso. Hook y skill se mencionan en sus cabeceras (dos disparadores de la MISMA
# lógica: Stop→durable / /to-do→HUD). No es ciclo — la lógica no rebota, vive en la lib.
# cerrar-slice|estandar-pruebas: la regla de pruebas vive UNA vez en estandar-pruebas; cerrar-slice es su punto
# de ejecución (corre la pasada y trae contraprueba.sh) y el estándar lo nombra como el lugar donde corre. Es
# regla<->punto de ejecución; el contenido no rebota.
# estandar-pruebas|forzar-revision: el hook manda invocar el estándar y el estándar dice qué lo hace cumplir; la regla vive en el estándar.
# checkpoint|reconstruir-contexto y reconstruir-contexto|rehidratar-hilo: la red de emergencia es HERMANA
# del par checkpoint/rehidratar-hilo (como
# checkpoint|rehidratar-hilo arriba) — cada hermana enruta a reconstruir-contexto para el caso en que el
# checkpoint quedó pobre, y reconstruir-contexto cierra el lazo apuntando de vuelta a ambas (excava →
# re-vuelca con checkpoint). Es el MISMO handshake "Qué NO es / punto de entrada" de los demás pares de
# continuidad; el contenido no rebota — cada skill define SU rol y cita al otro como destino.
ce_els=()
for d in "$SCRIPT_DIR"/skills/*/; do [ -d "$d" ] && ce_els+=("$(basename "$d")"); done
for h in "$HOOKS"/*.sh; do [ -e "$h" ] && ce_els+=("$(basename "$h" .sh)"); done
ce_fileof() { if [ -f "$SCRIPT_DIR/skills/$1/SKILL.md" ]; then echo "$SCRIPT_DIR/skills/$1/SKILL.md"; elif [ -f "$HOOKS/$1.sh" ]; then echo "$HOOKS/$1.sh"; fi; }
ce_new=0
for x in "${ce_els[@]}"; do
  fx="$(ce_fileof "$x")"; [ -z "$fx" ] && continue
  for y in "${ce_els[@]}"; do
    [[ "$x" < "$y" ]] || continue
    fy="$(ce_fileof "$y")"; [ -z "$fy" ] && continue
    if grep -qw "$y" "$fx" 2>/dev/null && grep -qw "$x" "$fy" 2>/dev/null; then
      if ! printf '%s\n' "$CE_ALLOW" | grep -qxF "$x|$y"; then
        bad "ref bidireccional NUEVA (¿circular?): $x <-> $y — revísala (o agrégala al allowlist si es benigna)"; ce_new=1
      fi
    fi
  done
done
[ "$ce_new" = 0 ] && ok "sin referencias circulares nuevas (los pares bidireccionales presentes son los benignos del allowlist)"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e2) drift-check: el MANIFEST es la FUENTE ÚNICA — install/uninstall coinciden (A4) =="
MF="$HOOKS/MANIFEST"
if [ ! -f "$MF" ]; then
  bad "drift: falta el MANIFEST ($MF)"
else
  # (1) todo *.sh de brain/hooks está declarado en el manifiesto (ningún hook queda fuera de la fuente única)
  miss_mf=0
  for f in "$HOOKS"/*.sh; do
    b="$(basename "$f" .sh)"
    awk '$1!~/^#/ && NF>=3{print $1}' "$MF" | grep -qxF "$b" || { bad "drift: $b.sh NO está en el MANIFEST (hook sin tier declarado)"; miss_mf=1; }
  done
  [ "$miss_mf" = 0 ] && ok "drift: todo *.sh de brain/hooks está declarado en el MANIFEST"
  # (2) toda entrada del manifiesto tiene su archivo — EXCEPTO tier `retirado` (la LÁPIDA): su .sh se
  #     borró de brain/hooks/ a propósito; exigirlo aquí rompería la lápida misma (un consumidor que no
  #     filtre por tier explícito se traga un `retirado` como si fuera un hook vivo).
  miss_file=0
  for b in $(awk '$1!~/^#/ && NF>=3 && $2!="retirado"{print $1}' "$MF"); do
    [ -f "$HOOKS/$b.sh" ] || { bad "drift: el MANIFEST lista '$b' pero falta $HOOKS/$b.sh"; miss_file=1; }
  done
  [ "$miss_file" = 0 ] && ok "drift: toda entrada del MANIFEST (no-retirada) tiene su .sh"
  # Que lo instalado y lo cableado salgan del MANIFEST lo miden, corriendo el instalador, "set exacto" y e7.
fi

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e2-skills) drift-check: el SKILLS-MANIFEST es COMPLETO — toda brain/skills/*/SKILL.md declarada, sin huérfanos =="
# Hermano del (e2) de arriba: (e2) ya exige que TODO brain/hooks/*.sh esté en el hooks/MANIFEST (bloques 1/2);
# ESTE hace lo MISMO para las SKILLS contra brain/skills/MANIFEST — la mitad que faltaba. RIESGO que cierra
# (detectado por unjordi): una skill en brain/skills/<n>/SKILL.md que NO esté en brain/skills/MANIFEST la
# OMITE en SILENCIO el install-brain global (deriva del mismo MANIFEST) → nunca se instala y nada lo
# detecta. Bidireccional: también caza una entrada del MANIFEST que apunte a una skill
# inexistente (huérfana). Formato del SKILLS-MANIFEST: "<nombre> <tier>" (2 columnas; '#'/blancos se ignoran).
# EXCEPCIÓN a propósito (igual que el hooks/MANIFEST): tier `retirado` es la LÁPIDA — su carpeta YA se
# borró de brain/skills/ a propósito, así que (1) y (2) la EXCLUYEN con $2!="retirado" (si no, una lápida
# real se leería como "huérfana"/"falta agregarla", ruido que además invitaría a re-crear la carpeta).
MFS="$SCRIPT_DIR/skills/MANIFEST"
if [ ! -f "$MFS" ]; then
  bad "drift-skills: falta el SKILLS-MANIFEST ($MFS)"
else
  # (1) toda skill REAL (dir con SKILL.md) de brain/skills está declarada en el SKILLS-MANIFEST
  miss_sk=0
  for d in "$SCRIPT_DIR"/skills/*/; do
    [ -f "${d}SKILL.md" ] || continue
    b="$(basename "$d")"
    awk '$1!~/^#/ && NF>=2 && $2!="retirado"{print $1}' "$MFS" | grep -qxF "$b" \
      || { bad "drift-skills: la skill '$b' (brain/skills/$b/SKILL.md) NO está en el SKILLS-MANIFEST → el sync/install la OMITE en silencio"; miss_sk=1; }
  done
  [ "$miss_sk" = 0 ] && ok "drift-skills: toda brain/skills/*/SKILL.md está declarada en el SKILLS-MANIFEST"
  # (2) toda entrada VIVA del SKILLS-MANIFEST tiene su carpeta con SKILL.md (ninguna entrada apunta a la nada)
  miss_skfile=0
  for b in $(awk '$1!~/^#/ && NF>=2 && $2!="retirado"{print $1}' "$MFS"); do
    [ -f "$SCRIPT_DIR/skills/$b/SKILL.md" ] \
      || { bad "drift-skills: el SKILLS-MANIFEST lista '$b' pero falta brain/skills/$b/SKILL.md (entrada huérfana)"; miss_skfile=1; }
  done
  [ "$miss_skfile" = 0 ] && ok "drift-skills: toda entrada VIVA del SKILLS-MANIFEST tiene su carpeta con SKILL.md"
  # (3) gemelo de la LÁPIDA de hooks: una entrada tier=retirado NUNCA debe seguir teniendo carpeta real
  # (si la tiene, o no se borró la carpeta, o alguien re-declaró viva una skill que el brain ya mató).
  ret_bad=0
  for b in $(awk '$1!~/^#/ && NF>=2 && $2=="retirado"{print $1}' "$MFS"); do
    [ -d "$SCRIPT_DIR/skills/$b" ] \
      && { bad "drift-skills: '$b' es tier retirado (lápida) pero brain/skills/$b/ TODAVÍA existe — bórrala o quita la lápida"; ret_bad=1; }
  done
  [ "$ret_bad" = 0 ] && ok "drift-skills: ninguna skill retirada (lápida) sigue teniendo carpeta real en brain/skills/"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e3) drift-check WIDGET: el catálogo curado del widget coincide con el MANIFEST + skills (antídoto al que un hook nuevo caiga en OTROS y a una skill sin tile) =="
# El widget (Windows/C#, macOS/Swift, plasmoid/QML) trae un catálogo CURADO de piezas del cerebro:
#   (1) el conjunto known-global que clasifica cada hook (si un hook NO está aquí,
#       cae en la sección "OTROS" → drift real que ya nos mordió), y
#   (2) los tiles de display (uno por hook/skill). Esta 3ª lista quedaba FUERA del drift-check e2.
# Invariante: known-global == MANIFEST{global}·hook ·
#             y todo hook del MANIFEST + toda skill de brain/skills tiene un tile en el archivo de display.
ROOT="$SCRIPT_DIR/.."
if [ ! -f "$MF" ]; then
  bad "drift-widget: falta el MANIFEST"
else
  mf_global=$(awk '$1!~/^#/ && NF>=3 && $2=="global" && $3=="hook"{print $1}' "$MF" | sort -u)
  wskills=$(for d in "$SCRIPT_DIR"/skills/*/; do [ -f "${d}SKILL.md" ] && basename "$d"; done | sort -u)
  # quoted tokens con al menos un guion (todos los hooks lo tienen → no captura keywords ni comentarios)
  qtok() { grep -oE '"[a-z][a-z0-9]*(-[a-z0-9]+)+"' | tr -d '"' | sort -u; }
  # Extrae el literal de array desde la línea de la declaración hasta el primer `]`, inclusive en la misma
  # línea: un set VACÍO (`= []`) corta ahí mismo. Un rango sed `/\[/,/\]/` no cierra en la misma línea y se
  # traga código posterior (tokens ajenos). $1=patrón de la declaración, $2=archivo.
  arrlit() { awk -v pat="$1" '$0 ~ pat {f=1} f { if (match($0, /\]/)) { print substr($0,1,RSTART-1); exit } print }' "$2"; }
  cmp_set() {  # label  what  got  want
    if [ "$3" = "$4" ]; then ok "drift-widget[$1]: $2 == MANIFEST"
    else bad "drift-widget[$1]: $2 DIFIERE de MANIFEST · sobran/faltan: $(comm -3 <(printf '%s\n' "$3") <(printf '%s\n' "$4") | tr '\t' '~' | tr '\n' ' ')"; fi
  }
  cover() {  # label  display_file
    miss=0
    for n in $mf_global $wskills; do
      grep -qF "\"$n\"" "$2" || { bad "drift-widget[$1]: '$n' (MANIFEST/skill) sin tile en $(basename "$2")"; miss=1; }
    done
    [ "$miss" = 0 ] && ok "drift-widget[$1]: todo hook del MANIFEST y toda skill tienen tile"
  }
  # (Windows / C#) known-sets en BrainInspector.cs · tiles en PopupForm.cs
  CS="$ROOT/windows/src/Cortex/BrainInspector.cs"; CSD="$ROOT/windows/src/Cortex/PopupForm.cs"
  if [ -f "$CS" ] && [ -f "$CSD" ]; then
    cmp_set win "known-global" "$(sed -n '/KnownGlobalHooks = new()/,/};/p' "$CS" | qtok)" "$mf_global"
    cover   win "$CSD"
  else bad "drift-widget[win]: no encuentro BrainInspector.cs / PopupForm.cs"; fi
  # (macOS / Swift) known-sets en BrainInspector.swift · tiles en PopoverView.swift
  SW="$ROOT/macos/Sources/Cortex/BrainInspector.swift"; SWD="$ROOT/macos/Sources/Cortex/PopoverView.swift"
  if [ -f "$SW" ] && [ -f "$SWD" ]; then
    cmp_set mac "known-global" "$(arrlit 'knownGlobalHooks: Set<String> =' "$SW" | qtok)" "$mf_global"
    cover   mac "$SWD"
  else bad "drift-widget[mac]: no encuentro BrainInspector.swift / PopoverView.swift"; fi
  # (plasmoid / QML) known-sets y tiles en el mismo main.qml
  QML="$ROOT/src/plasmoid/contents/ui/main.qml"
  if [ -f "$QML" ]; then
    cmp_set qml "known-global" "$(grep 'brainGlobalHooks:' "$QML" | qtok)" "$mf_global"
    cover   qml "$QML"
  else bad "drift-widget[qml]: no encuentro main.qml"; fi
fi

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e3b) drift-check STATUS: el clasificador de estado de cada widget resuelve las SKILLS por la FUENTE VIVA (fallthrough a st.skills, SIN lista enumerada) — un retirado no puede colarse ni un vivo salir mal =="
# Un check que exigiera que cada skill estuviera DENTRO de un switch enumerado de StatusOf (o su punto de
# estado saldría rojo en silencio) es frágil. El diseño de RAÍZ elimina ese switch: cualquier nombre que no
# sea hook conocido ni norma se resuelve por su PRESENCIA en los skills instalados (st.skills = los VIVOS
# del MANIFEST tras la poda de install-brain). Con eso NINGUNA skill puede quedar mal clasificada por
# construcción, y un skill RETIRADO no está en st.skills → jamás "installed". El invariante
# (anti-regresión) es doble, sobre la REGIÓN del clasificador (anclas robustas del propio código):
#   (1) el clasificador termina en el FALLTHROUGH a la fuente viva (st.skills / Skills.Contains), y
#   (2) NO enumera nombres de skill (si alguien re-teclea una lista, re-nace el drift que este fix mató).
#   · Swift: `private func status(_ name: String` … primer `^    }`  (PopoverView.swift)
#   · C#   : `public BrainStatus StatusOf(` … primer `^    }`  (BrainInspector.cs)
#   · QML  : `function brainStatus(name)` … primer `^    }`  (main.qml)
ROOT="$SCRIPT_DIR/.."
sk_names=$(for d in "$SCRIPT_DIR"/skills/*/; do [ -f "${d}SKILL.md" ] && basename "$d"; done | sort -u)
status_root() {  # label  region  fallthrough_regex
  printf '%s' "$2" | grep -qE "$3" \
    && ok "drift-status[$1]: el clasificador resuelve las skills por la FUENTE VIVA (fallthrough a los skills instalados)" \
    || bad "drift-status[$1]: NO encuentro el fallthrough a la fuente viva (¿se rompió la derivación de skills?)"
  senum=0
  for n in $sk_names; do
    printf '%s' "$2" | grep -qF "\"$n\"" && { bad "drift-status[$1]: la skill '$n' está ENUMERADA en el clasificador (re-nace la lista drift-prone que el fix eliminó)"; senum=1; }
  done
  [ "$senum" = 0 ] && ok "drift-status[$1]: el clasificador NO enumera nombres de skill (deriva de la fuente viva, sin lista tecleada)"
}
SW="$ROOT/macos/Sources/Cortex/PopoverView.swift"
if [ -f "$SW" ]; then
  status_root mac "$(awk '/private func status\(_ name: String/,/^    }/' "$SW")" 'st\.skills\.contains\(name\)'
else bad "drift-status[mac]: no encuentro PopoverView.swift"; fi
CS="$ROOT/windows/src/Cortex/BrainInspector.cs"
if [ -f "$CS" ]; then
  status_root win "$(awk '/public BrainStatus StatusOf/,/^    }/' "$CS")" 'Skills\.Contains\(name\)'
else bad "drift-status[win]: no encuentro BrainInspector.cs"; fi
QML="$ROOT/src/plasmoid/contents/ui/main.qml"
if [ -f "$QML" ]; then
  # QML es JavaScript: se corre la función real con cada skill instalada y sin instalar.
  if command -v node >/dev/null 2>&1; then
    _qst="$( { echo 'const root={brainState:null,brainGlobalHooks:["un-hook"],brainRepoHooks:[],brainAgentNames:[],brainNormNames:["Una norma"]};'
      grep 'function inArr(' "$QML"; awk '/function brainStatus\(name\)/,/^    }/' "$QML"
      cat <<'JS'
const ns=process.argv.slice(2), st=(o)=>Object.assign({present:[],wired:[],skills:[],hasNorms:false},o), mal=[];
const q=(o,n,w)=>{root.brainState=st(o); const g=brainStatus(n); if(g!==w) mal.push(n+":"+g+"≠"+w)};
for(const n of ns){ q({skills:ns},n,"installed"); q({skills:ns.filter(x=>x!==n)},n,"absent"); }
q({present:["un-hook"],wired:["un-hook"]},"un-hook","installed"); q({present:["un-hook"]},"un-hook","presentNotWired"); q({},"un-hook","absent");
q({hasNorms:true},"Una norma","installed"); q({},"Una norma","absent");
console.log(ns.length>5 && !mal.length ? "BIEN" : "MAL "+ns.length+" "+mal.slice(0,4).join(" "));
JS
      } > "${TMPDIR:-/tmp}/qst.$$.js"; node "${TMPDIR:-/tmp}/qst.$$.js" $sk_names 2>&1 | tail -1; rm -f "${TMPDIR:-/tmp}/qst.$$.js")"
    [ "$_qst" = BIEN ] && ok "drift-status[qml]: cada skill, hook y norma sale con su estado real (instalado, sin cablear o ausente)" \
      || bad "drift-status[qml]: el widget clasifica mal: $_qst"
  else echo "  SKIP drift-status[qml]: sin node"; fi
else bad "drift-status[qml]: no encuentro main.qml"; fi

# ─────────────────────────────────────────────────────────────────────────────
echo "== (a6-fetch) A6: PARIDAD de esquema state.json Linux↔macOS — los campos que QuotaModel.swift+delegacion-comun LEEN =="
# Los dos fetches escriben el MISMO esquema: lo leen QuotaModel.swift y delegacion-comun.sh. Se corre el jq real de
# cada uno con una respuesta simulada; el fetch de ESTA plataforma además se corre completo (a6-real).
A6LF="$ROOT/src/bin/cortex-fetch"; A6MF="$ROOT/macos/bin/cortex-fetch"; A6SW="$ROOT/macos/Sources/Cortex/QuotaModel.swift"
if [ -f "$A6LF" ] && [ -f "$A6MF" ]; then
  _a6prog() { awk '/--argjson crit / { grab=1; next } grab && /> "\$TMP_FILE"/ { exit } grab { print }' "$1"; }
  _A6_BLK='{"blocks":[{"costUSD":5,"totalTokens":1000,"isActive":true,"models":["opus"],"endTime":"2026-10-23T00:00:00Z"}]}'
  _A6_WD='{"daily":[{"totalCost":10,"totalTokens":2000}]}'
  # $1=fetch · $2=respuesta del endpoint · $3=filtro sobre el snapshot. Vacío si el jq abortó.
  _a6run() { local p; p="$(_a6prog "$1")"; [ -z "$p" ] && { echo SIN; return; }
    jq -n --argjson usage "$2" --argjson blocks "$_A6_BLK" --argjson weekly null --argjson weekly_daily "$_A6_WD" \
      --arg ts "2026-10-23T12:00:00Z" --arg next_monday "2026-10-26T00:00:00Z" --arg cur_week "2026-10-19" --arg real_week_start "2026-10-19" \
      --arg prev_week_reset "" --arg prev_five_reset "" --arg email "" --arg account_uuid "" --arg auth_state ok --arg auth_expires "" \
      --argjson account_mismatch false --argjson five_cap 50 --argjson week_cap 200 --argjson warn 80 --argjson crit 95 "$p" 2>/dev/null \
      | jq -r "$3" 2>/dev/null; }
  _A6_USAGE='{"five_hour":{"utilization":100,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"limits":[{"kind":"weekly_scoped","percent":12,"scope":{"model":{"display_name":"Opus"}}}],"extra_usage":{"utilization":30,"is_enabled":true,"used_credits":5,"monthly_limit":100,"currency":"USD"}}'
  for _f6 in "$A6LF" "$A6MF"; do
    _l6="$(printf '%s' "$_f6" | sed 's|.*/\([^/]*/bin/[^/]*\)$|\1|')"
    _g6="$(_a6run "$_f6" "$_A6_USAGE" '[.five_hour.equiv_session_cost_usd,.five_hour.session_tokens_used,.weekly.equiv_weekly_cost_usd,.weekly.weekly_tokens_used]|map(tostring)|join(",")')"
    [ "$_g6" = "5,1000,10,2000" ] && ok "a6-fetch $_l6: el snapshot trae costo y tokens de la sesión y de la semana" \
      || bad "a6-fetch $_l6: costo/tokens de sesión y semana = '$_g6' (esperaba 5,1000,10,2000)"
    # la semana es la ventana móvil real (resets_at − 7 días), no la del lunes
    _g6="$(_a6run "$_f6" "$_A6_USAGE" '.weekly.week_start')"
    [ "$_g6" = "2026-10-21T14:00:00Z" ] && ok "a6-regla $_l6: la semana empieza 7 días antes de su reset real" \
      || bad "a6-regla $_l6: week_start='$_g6' (esperaba 2026-10-21T14:00:00Z)"
    # sin extra_usage, limite-gasto creería que no hay overage y negaría con la ventana de 5 h agotada
    _g6="$(_a6run "$_f6" "$_A6_USAGE" '[.extra_usage.enabled,.extra_usage.utilization,.limits[0].kind,.limits[0].model]|map(tostring)|join(",")')"
    [ "$_g6" = "true,30,weekly_scoped,Opus" ] && ok "a6-overage $_l6: el snapshot trae el overage (lo lee limite-gasto) y limits (lo lee el widget de GNOME)" \
      || bad "a6-overage $_l6: overage y limits = '$_g6' (esperaba true,30,weekly_scoped,Opus)"
  done
  if [ -f "$A6SW" ]; then
    _a6sw=""; for _k in equiv_session_cost_usd session_tokens_used equiv_weekly_cost_usd weekly_tokens_used week_start extra_usage; do grep -q "$_k" "$A6SW" || _a6sw="$_a6sw $_k"; done
    [ -z "$_a6sw" ] && ok "a6-fetch: QuotaModel.swift lee los mismos campos que escriben los fetches" || bad "a6-fetch: QuotaModel.swift no lee:$_a6sw"
  fi
  # (#4-robustez R4 2026-10-23): un resets_at con offset ≠ +00:00 (p.ej. -05:00) NO pasa por isoz→Z, y
  # `fromdateiso8601` (que exige Z) ABORTABA TODO el jq → el snapshot entero se perdía. Fix: `try … catch null`
  # en week_start → degrada ESE campo a null y emite el resto. FALLA contra el código viejo (abortaba → vacío).
  _A6_USAGE_OFF='{"five_hour":{"utilization":10,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00-05:00"},"limits":[]}'
  for _fo in "$A6LF" "$A6MF"; do
    _a6o="$(_a6run "$_fo" "$_A6_USAGE_OFF" '(.updated_at // "ABORT") + "|" + (.weekly.week_start|tostring)')"
    { [ -n "$_a6o" ] && printf '%s' "$_a6o" | grep -qvi 'ABORT' && printf '%s' "$_a6o" | grep -q '|null$'; } \
      && ok "#4-robustez $(printf '%s' "$_fo" | sed 's|.*/\([^/]*/[^/]*\)$|\1|'): resets_at con offset ≠ Z NO aborta el snapshot (week_start→null, el resto se emite)" \
      || bad "#4-robustez $_fo: un resets_at con offset ≠ Z abortó el jq (snapshot vacío) o no degradó week_start a null (got '$_a6o')"
  done
  # (#4-robustez-2 R4 2026-10-23): más campos del endpoint que ABORTABAN todo el jq → snapshot perdido.
  # (a) spend con exponent NULL: `pow(10; null)` ABORTA el jq entero. Fix: try…catch null → spend.used=null,
  #     el resto se emite. FALLA vs el viejo (abortaba → vacío → ABORT).
  _USP='{"five_hour":{"utilization":10,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"spend":{"used":{"amount_minor":1234,"exponent":null,"currency":"USD"},"enabled":true},"limits":[]}'
  # (b) utilization como STRING "50": `"50"*10` (en round1) ABORTA. Fix: numor → 50 numérico.
  _UUT='{"five_hour":{"utilization":"50","resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"limits":[]}'
  for _fr in "$A6LF" "$A6MF"; do
    _frl="$(printf '%s' "$_fr" | sed 's|.*/\([^/]*/[^/]*\)$|\1|')"
    _rsp="$(_a6run "$_fr" "$_USP" '(.updated_at // "ABORT") + "|" + (.spend.used|tostring)')"
    { printf '%s' "$_rsp" | grep -qvi 'ABORT' && printf '%s' "$_rsp" | grep -q '|null$'; } \
      && ok "#4-robustez-2 $_frl (spend): exponent=null NO aborta el snapshot (spend.used→null, el resto se emite)" \
      || bad "#4-robustez-2 $_frl (spend): pow(10;null) abortó el jq o no degradó spend.used a null (got '$_rsp')"
    _rut="$(_a6run "$_fr" "$_UUT" '(.updated_at // "ABORT") + "|" + (.five_hour.percent|tostring)')"
    { printf '%s' "$_rut" | grep -qvi 'ABORT' && printf '%s' "$_rut" | grep -q '|50$'; } \
      && ok "#4-robustez-2 $_frl (utilization string): \"50\" NO aborta (numor→50 → five_hour.percent=50)" \
      || bad "#4-robustez-2 $_frl (utilization string): un utilization string abortó el jq o no se coaccionó (got '$_rut')"
  done

  # Los límites por modelo que pintan los widgets de Mac y KDE salen de weekly.by_model: los DOS fetches lo escriben.
  _A6_USAGE_MOD='{"five_hour":{"utilization":10,"resets_at":"2026-10-23T00:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-10-28T14:00:00Z"},"limits":[{"kind":"weekly_all","percent":40,"severity":"normal"},{"kind":"weekly_scoped","percent":49,"severity":"warning","resets_at":"2026-10-28T14:00:00.123+00:00","scope":{"model":{"display_name":"Fable"}}}]}'
  for _fm in "$A6LF" "$A6MF"; do
    _g6="$(_a6run "$_fm" "$_A6_USAGE_MOD" '[.weekly.severity]+(.weekly.by_model|map(.model,.percent,.resets_at,.severity))|map(tostring)|join(",")')"
    [ "$_g6" = "normal,Fable,49,2026-10-28T14:00:00Z,warning" ] \
      && ok "a6-modelo $(printf '%s' "$_fm" | sed 's|.*/\([^/]*/bin/[^/]*\)$|\1|'): el snapshot trae el límite de cada modelo para el widget" \
      || bad "a6-modelo $_fm: weekly.by_model = '$_g6' (esperaba normal,Fable,49,2026-10-28T14:00:00Z,warning)"
  done
  # (a6-real) el fetch de ESTA plataforma, COMPLETO: sin red (respuesta simulada), con ccusage y el llavero falsos.
  # ccusage reporta un día anterior a la ventana semanal ($100) y uno dentro ($10): la semana suma solo el de dentro.
  case "$(uname -s)" in Darwin) _a6ff="$A6MF" ;; *) _a6ff="$A6LF" ;; esac
  A6T="$(mktemp -d "${TMPDIR:-/tmp}/a6real.XXXXXX")"; mkdir -p "$A6T/bin" "$A6T/cache"
  cat > "$A6T/bin/ccusage" <<'CCU'
#!/usr/bin/env bash
case "$1" in
  blocks) echo '{"blocks":[{"costUSD":5,"totalTokens":1000,"isActive":true,"models":["opus"],"endTime":"2026-10-23T00:00:00Z"}]}';;
  daily)  echo '{"daily":[{"period":"2026-10-20","totalCost":100,"totalTokens":9},{"period":"2026-10-21","totalCost":10,"totalTokens":2000}]}';;
esac
CCU
  printf '#!/usr/bin/env bash\necho tocado >> "$A6SEC"\n' > "$A6T/bin/security"; chmod +x "$A6T/bin/"*
  A6SEC="$A6T/llavero" HOME="$A6T" PATH="$A6T/bin:$PATH" CORTEX_FETCH_CACHE_DIR="$A6T/cache" CORTEX_FETCH_NO_LOCK=1 \
    CORTEX_FETCH_CREDS_JSON='{"claudeAiOauth":{"accessToken":"x"}}' CORTEX_FETCH_HTTP=200 CORTEX_FETCH_USAGE_FIXTURE="$_A6_USAGE" \
    bash "$_a6ff" >/dev/null 2>&1
  _a6real="$(jq -r '[.basis,.five_hour.percent,.weekly.equiv_weekly_cost_usd,.weekly.weekly_tokens_used]|map(tostring)|join(",")' "$A6T/cache/state.json" 2>/dev/null)"
  [ "$_a6real" = "oauth,100,10,2000" ] \
    && ok "a6-real: el fetch completo suma en la semana solo los días dentro de la ventana ($(uname -s))" \
    || bad "a6-real: el snapshot del fetch completo dio '$_a6real' (esperaba oauth,100,10,2000)"
  { [ -n "$_a6real" ] && [ ! -e "$A6T/llavero" ]; } \
    && ok "a6-real: con credenciales de prueba el fetch no toca el llavero" || bad "a6-real: el fetch consultó el llavero real aun con credenciales de prueba"
  rm -rf "$A6T"
else bad "a6-fetch: falta src/bin/cortex-fetch o macos/bin/cortex-fetch"; fi

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e3c) el roster de CADA widget no muestra ningún RETIRADO del MANIFEST (fantasma) =="
# Un widget que hardcodeara su roster sacaría skills RETIRADOS como rojo "incompleto (N)" (bug user-facing).
# e3/e3b ya exigen que cada VIVO tenga tile y se clasifique por la
# fuente viva; ESTE cierra la dirección inversa que faltaba: NINGÚN nombre RETIRADO del MANIFEST puede
# aparecer en el roster del widget (ni como tile ni en el clasificador) → estructuralmente no puede salir
# como fantasma. Un retirado se detecta por su nombre ENTRECOMILLADO exacto ("$r") → NO matchea una mención
# en prosa dentro de un detalle (p. ej. "…consolida a los antiguos merge-squash-guard…" no lleva comillas
# propias alrededor del nombre). PRUEBA: va ROJO contra el código viejo (con los 5 skills fantasma) y VERDE
# tras el fix (roster == VIVOS del MANIFEST).
SKMF="$SCRIPT_DIR/skills/MANIFEST"; MFHK="$SCRIPT_DIR/hooks/MANIFEST"
if [ ! -f "$SKMF" ] || [ ! -f "$MFHK" ]; then
  bad "parity-roster: falta el SKILLS-MANIFEST o el HOOKS-MANIFEST"
else
  # RETIRADOS que el widget NUNCA debe mostrar: skills tier=retirado ∪ hooks tier=retirado (superset
  # inofensivo: incluye scripts/libs retirados, que el widget no lista jamás → no dan falso positivo).
  sk_ret=$( awk '$1!~/^#/ && $2=="retirado"{print $1}' "$SKMF" | sort -u)
  hk_ret=$( awk '$1!~/^#/ && $2=="retirado"{print $1}' "$MFHK" | sort -u)
  ret_all=$( printf '%s\n%s\n' "$sk_ret"  "$hk_ret"  | grep -v '^$' | sort -u)
  parity_roster() {  # label  file1  file2
    pghost=0
    for r in $ret_all; do
      grep -qhF "\"$r\"" "$2" "$3" 2>/dev/null && { bad "parity-roster[$1]: el RETIRADO '$r' aparece en el roster del widget (fantasma: saldría rojo/incompleto)"; pghost=1; }
    done
    [ "$pghost" = 0 ] && ok "parity-roster[$1]: NINGÚN skill/hook RETIRADO del MANIFEST aparece en el roster (sin fantasmas)"
  }
  parity_roster mac "$ROOT/macos/Sources/Cortex/PopoverView.swift" "$ROOT/macos/Sources/Cortex/BrainInspector.swift"
  parity_roster win "$ROOT/windows/src/Cortex/PopupForm.cs"        "$ROOT/windows/src/Cortex/BrainInspector.cs"
  parity_roster qml "$ROOT/src/plasmoid/contents/ui/main.qml"      /dev/null
fi

# ─────────────────────────────────────────────────────────────────────────────
# ─────────────────────────────────────────────────────────────────────────────
echo "== (e7) FIX #3: install-brain DERIVA el cableado del MANIFEST y cablea EXACTAMENTE los {global} kind=hook (mismos hooks/eventos que el hardcode anterior) =="
E7H="$(mktemp -d "${TMPDIR:-/tmp}/brain-e7.XXXXXX")"
HOME="$E7H" bash "$INSTALLER" >/dev/null 2>&1
if [ -f "$E7H/.claude/settings.json" ]; then
  wired=$(jq -r '.hooks[]?[]?.hooks[]?.command' "$E7H/.claude/settings.json" 2>/dev/null | grep -oE '/[a-z-]+\.sh' | sed 's#/##; s#\.sh##' | sort -u)
  want=$(awk '$1!~/^#/ && NF>=3 && $2=="global" && $3=="hook"{print $1}' "$MF" | sort -u)
  if [ "$wired" = "$want" ]; then ok "e7: install-brain cablea EXACTAMENTE los {global} kind=hook del MANIFEST (ni de más ni de menos)"
  else bad "e7: el set cableado DIFIERE del MANIFEST · sobran/faltan: $(comm -3 <(printf '%s\n' "$wired") <(printf '%s\n' "$want") | tr '\t' '~' | tr '\n' ' ')"; fi
  # el EVENTO de cada uno es el correcto (los 4 grupos: Bash, Task, SessionStart sin-matcher, PostToolUse sin-matcher)
  ev_of() { jq -r --arg n "$1" '.hooks | to_entries[] | .key as $k | .value[] | select((([.hooks[]?.command]|join(" "))) | test("/"+$n+"\\.sh")) | ($k + "|" + (.matcher // ""))' "$E7H/.claude/settings.json"; }
  [ "$(ev_of proteger-arbol)" = "PreToolUse|Bash" ]  && ok "e7: proteger-arbol → PreToolUse/Bash"        || bad "e7: proteger-arbol evento incorrecto: $(ev_of proteger-arbol)"
  [ "$(ev_of delegacion-registrar)" = "PostToolUse|Task|Agent" ] && ok "e7: delegacion-registrar → PostToolUse/(Task|Agent)" || bad "e7: delegacion-registrar evento incorrecto: $(ev_of delegacion-registrar)"
  # barrer-ramas es DOBLE evento (SessionStart oportunista + PostToolUse/Bash al punto de merge) → ev_of
  # devuelve DOS líneas; exigimos AMBAS presentes (orden-agnóstico), no igualdad exacta contra una sola.
  ev_br="$(ev_of barrer-ramas)"
  { printf '%s\n' "$ev_br" | grep -qx 'SessionStart|' && printf '%s\n' "$ev_br" | grep -qx 'PostToolUse|Bash'; } \
    && ok "e7: barrer-ramas → SessionStart/(sin matcher) + PostToolUse/Bash (doble trigger)" || bad "e7: barrer-ramas eventos incorrectos: $ev_br"
  [ "$(ev_of aviso-contexto)"     = "PostToolUse|" ]     && ok "e7: aviso-contexto → PostToolUse/(sin matcher)" || bad "e7: aviso-contexto evento incorrecto: $(ev_of aviso-contexto)"
else
  bad "e7: install-brain no generó settings.json"
fi
rm -rf "$E7H"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e7b) install-brain: PODA DE RETIRADOS (lápidas del MANIFEST) — borra .sh + de-cablea SOLO esa"
echo "        entrada, lo dice por nombre, es idempotente y NUNCA toca un hook ajeno del usuario =="
# Simula una máquina VIEJA que instaló rama-vieja ANTES de que se retirara (tier `retirado` en el
# MANIFEST): el .sh sigue copiado y cableado — el HUECO real que motivó este mecanismo.
E8H="$(mktemp -d "${TMPDIR:-/tmp}/brain-e8.XXXXXX")"; mkdir -p "$E8H/.claude/hooks"
printf 'exit 0\n' > "$E8H/.claude/hooks/rama-vieja.sh"
printf ':\n' > "$E8H/.claude/hooks/juez-comun.sh"                 # una LIB retirada (sin cableado)
printf 'exit 0\n' > "$E8H/.claude/hooks/mi-hook-usuario-e8.sh"      # hook PROPIO del usuario, ajeno al brain
printf '%s' '{"hooks":{"PreToolUse":[
  {"hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/rama-vieja.sh\"","shell":"bash"}]},
  {"hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/mi-hook-usuario-e8.sh\"","shell":"bash"}]}
]}}' > "$E8H/.claude/settings.json"
e8out1="$(HOME="$E8H" bash "$INSTALLER" 2>&1)"
{ [ ! -f "$E8H/.claude/hooks/rama-vieja.sh" ] && [ ! -f "$E8H/.claude/hooks/juez-comun.sh" ]; } \
  && ok "e7b: 1ª corrida — borró el hook y la lib retirados de ~/.claude/hooks" \
  || bad "e7b: un hook o una lib retirados sobrevivieron a install-brain"
grep -q 'rama-vieja' "$E8H/.claude/settings.json" 2>/dev/null \
  && bad "e7b: rama-vieja sigue cableado en settings.json tras install-brain" \
  || ok "e7b: rama-vieja quedó de-cableado de settings.json"
printf '%s' "$e8out1" | grep -qE "poda:.*'rama-vieja'.*retirado.*avisar del síntoma" \
  && ok "e7b: install-brain LO DICE — reporta el nombre + el motivo del MANIFEST (poda no silenciosa)" \
  || bad "e7b: install-brain no reportó la poda de rama-vieja con nombre+motivo; got: $(printf '%s' "$e8out1" | grep -i 'rama-vieja')"
[ -f "$E8H/.claude/hooks/mi-hook-usuario-e8.sh" ] \
  && ok "e7b: el hook PROPIO del usuario (ajeno al brain) NO se tocó" \
  || bad "e7b: ¡install-brain borró un hook ajeno del usuario!"
grep -q 'mi-hook-usuario-e8' "$E8H/.claude/settings.json" 2>/dev/null \
  && ok "e7b: el cableado del hook propio del usuario SIGUE intacto en settings.json" \
  || bad "e7b: ¡install-brain de-cableó un hook ajeno del usuario!"
# Idempotencia: 2ª corrida sin nada que podar → sin el mensaje de poda, sin error, hook propio intacto.
e8out2="$(HOME="$E8H" bash "$INSTALLER" 2>&1)"; e8rc2=$?
[ "$e8rc2" = 0 ] && ok "e7b: 2ª corrida (idempotente) sale con éxito (exit 0)" || bad "e7b: 2ª corrida falló (exit $e8rc2)"
printf '%s' "$e8out2" | grep -q "poda:.*rama-vieja" \
  && bad "e7b: la 2ª corrida REPORTÓ podar rama-vieja de nuevo (no era idempotente — ya no había nada que hacer)" \
  || ok "e7b: 2ª corrida NO reporta re-podar rama-vieja (ya no hay nada que hacer; idempotente y silenciosa)"
rm -rf "$E8H"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e7c) install-brain: PODA DE SKILLS RETIRADAS (lápidas del SKILLS-MANIFEST) — MISMA mecánica que"
echo "        los hooks (e7b), sin cableado (folder markdown); nunca toca una skill PROPIA del usuario =="
# El retiro de hooks tiene RETIRED+lápida+auto-poda; las skills necesitan lo mismo — si no, quedan skills
# fantasma (consolidar-cerebro, unificar-cerebro, claude-proyecto-autocontenido, cosechar-sesion,
# revisar-entregables-agentes) todavía instaladas en ~/.claude/skills pese a estar retiradas en el repo
# fuente. Simula esa máquina VIEJA: la carpeta sigue instalada de antes del retiro.
E9H="$(mktemp -d "${TMPDIR:-/tmp}/brain-e9.XXXXXX")"; mkdir -p "$E9H/.claude/skills/consolidar-cerebro" "$E9H/.claude/skills/mi-skill-usuario-e9"
printf 'v-vieja\n' > "$E9H/.claude/skills/consolidar-cerebro/SKILL.md"          # LÁPIDA del SKILLS-MANIFEST
printf 'propia del usuario, ajena al brain\n' > "$E9H/.claude/skills/mi-skill-usuario-e9/SKILL.md"
e9out1="$(HOME="$E9H" bash "$INSTALLER" 2>&1)"
[ ! -d "$E9H/.claude/skills/consolidar-cerebro" ] \
  && ok "e7c: 1ª corrida — borró ~/.claude/skills/consolidar-cerebro (tier retirado, skill fantasma real)" \
  || bad "e7c: consolidar-cerebro (retirado) sobrevivió a install-brain"
printf '%s' "$e9out1" | grep -qE "poda:.*skill 'consolidar-cerebro'.*retirado.*ABSORBIDA por canonizar-cerebro" \
  && ok "e7c: install-brain LO DICE — reporta el nombre + el motivo del SKILLS-MANIFEST (poda no silenciosa)" \
  || bad "e7c: install-brain no reportó la poda de consolidar-cerebro con nombre+motivo; got: $(printf '%s' "$e9out1" | grep -i 'consolidar-cerebro')"
[ -f "$E9H/.claude/skills/mi-skill-usuario-e9/SKILL.md" ] \
  && ok "e7c: la skill PROPIA del usuario (ajena al brain) NO se tocó" \
  || bad "e7c: ¡install-brain borró una skill ajena del usuario!"
# Idempotencia: 2ª corrida sin nada que podar → sin el mensaje de poda, sin error, skill propia intacta.
e9out2="$(HOME="$E9H" bash "$INSTALLER" 2>&1)"; e9rc2=$?
[ "$e9rc2" = 0 ] && ok "e7c: 2ª corrida (idempotente) sale con éxito (exit 0)" || bad "e7c: 2ª corrida falló (exit $e9rc2)"
printf '%s' "$e9out2" | grep -q "poda:.*skill 'consolidar-cerebro'" \
  && bad "e7c: la 2ª corrida REPORTÓ podar consolidar-cerebro de nuevo (no era idempotente)" \
  || ok "e7c: 2ª corrida NO reporta re-podar consolidar-cerebro (ya no hay nada que hacer; idempotente y silenciosa)"
rm -rf "$E9H"

# ─────────────────────────────────────────────────────────────────────────────
# (e6) COHERENCIA DE RUTAS CROSS-OS — batch de paridad que FALLA si se olvida un OS.
# Aserciones ESTÁTICAS sobre el fuente (estilo e4): cada instalador/updater/lector de las 3 GUIs
# (bash/PowerShell · Swift/macOS · C#/Windows · QML/KDE) mantiene el MISMO contrato de rutas. Origen:
# docs/auditoria-procesos-fmea-2026-07-30.md, ANEXO "Coherencia de RUTAS cross-OS".
PR="$SCRIPT_DIR/.."

echo ""
echo "== (e6.3) ningún .sh/.ps1/.swift/.cs/.qml de envío hardcodea un \$HOME absoluto (/Users/·/home/·C:\\Users) =="
# Excepciones legítimas: entorno-maquina-guard.sh (su razón de ser ES detectar esas rutas) y
# test-brain.sh (este harness trae fixtures deliberados con /Users/fulano). Se ignoran comentarios de
# línea completa (# en sh/ps1, // en swift/cs/qml) y los dirs de build (obj/bin).
hp_hits=""
while IFS= read -r f; do
  case "$f" in */entorno-maquina-guard.sh|*/test-brain.sh) continue;; esac
  if sed -E 's://.*$::; s:^[[:space:]]*#.*$::' "$f" 2>/dev/null \
       | grep -qE '/Users/[A-Za-z0-9._-]+|/home/[A-Za-z0-9._-]+|[A-Za-z]:[\\/]Users'; then
    hp_hits="${hp_hits:+$hp_hits }${f#"$PR"/}"
  fi
done < <(cd "$PR" && git ls-files '*.sh' '*.ps1' '*.swift' '*.cs' '*.qml' | grep -vE '/(obj|bin)/' | sed "s|^|$PR/|")
[ -z "$hp_hits" ] \
  && ok "e6.3: sin rutas \$HOME absolutas hardcodeadas en código de envío (todas parametrizadas)" \
  || bad "e6.3: home absoluto hardcodeado en: $hp_hits"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e6) MANIFEST bien formado: 3 campos · tier ∈ {global,retirado} · kind ∈ {hook,lib,script} =="
# El MANIFEST es la FUENTE ÚNICA; una línea mal formada (2 campos, tier/kind con typo) haría que las
# rutas que DERIVAN de él (install/sincronizar/drift-check) clasifiquen mal o salten un hook en silencio.
# EXCEPCIÓN a propósito: tier `retirado` (la LÁPIDA) SÍ tolera columnas EXTRA (fecha de retiro + motivo,
# ambas opcionales) — es el único tier con más de 3 campos por diseño (ver header del MANIFEST).
MF="$HOOKS/MANIFEST"
if [ ! -f "$MF" ]; then
  bad "e6: falta el MANIFEST ($MF)"
else
  mf_bad=0
  while read -r name tier kind extra; do
    [ -z "$name" ] && continue                       # línea en blanco
    case "$name" in \#*) continue;; esac             # comentario
    if [ -z "$kind" ]; then
      bad "e6: línea sin al menos 3 campos: '$name $tier $kind $extra'"; mf_bad=1; continue
    fi
    case "$tier" in
      global)
        if [ -n "$extra" ]; then bad "e6: línea sin EXACTAMENTE 3 campos: '$name $tier $kind $extra'"; mf_bad=1; continue; fi
        ;;
      retirado) : ;;   # tolera fecha+motivo en las columnas 4+ (la lápida)
      *) bad "e6: tier inválido '$tier' (entrada $name) — tras 'solo cerebro global' solo valen global/retirado" ; mf_bad=1; continue ;;
    esac
    case "$kind" in hook|lib|script) ;; *) bad "e6: kind inválido '$kind' (entrada $name)"; mf_bad=1;; esac
  done < "$MF"
  [ "$mf_bad" = 0 ] && ok "e6: toda línea del MANIFEST tiene tier ∈ {global,retirado} y kind ∈ {hook,lib,script} (retirado tolera columnas extra; los demás EXACTAMENTE 3 campos)"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e6b) install-brain: qué corre antes de CADA comando de Bash =="
# Cada hook de aquí se paga en todos los comandos de todas las sesiones: agregar o quitar uno es una decisión.
E6BH="$(mktemp -d "${TMPDIR:-/tmp}/brain-e6b.XXXXXX")"; HOME="$E6BH" bash "$INSTALLER" >/dev/null 2>&1
got_bash="$(jq -r '.hooks.PreToolUse[]|select((.matcher//"")|split("|")|index("Bash"))|.hooks[].command' "$E6BH/.claude/settings.json" 2>/dev/null | sed 's|.*/||; s|\.sh.*||' | sort | tr '\n' ' ')"
[ "$got_bash" = "entorno-maquina-guard fondo-por-tiempo no-bypass-deploy proteger-arbol " ] \
  && ok "e6b: antes de cada Bash corren exactamente los 4 hooks acordados" \
  || bad "e6b: cambió lo que corre antes de cada Bash: [$got_bash]"
rm -rf "$E6BH"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e6c) doc=realidad: cada kind=hook del MANIFEST aparece en el árbol del README (sA2/B1) =="
# El árbol del README omitía recordar-cosechar/recordar-unificar-cerebro/barrer-ramas → doc que miente.
# Tier `retirado` (lápidas) se EXCLUYE a propósito: un hook muerto NO debe seguir en el árbol de hooks
# VIVOS — lo contrario sería la MISMA doc que miente que este chequeo existe para cazar.
RM="$SCRIPT_DIR/README.md"
if [ ! -f "$RM" ] || [ ! -f "$MF" ]; then
  bad "e6c: falta README.md o MANIFEST"
else
  miss_rm=0
  for b in $(awk '$1!~/^#/ && NF>=3 && $2!="retirado" && $3=="hook"{print $1}' "$MF"); do
    grep -qF "\`$b.sh\`" "$RM" || { bad "e6c: el hook '$b' del MANIFEST NO aparece en el árbol del README"; miss_rm=1; }
  done
  [ "$miss_rm" = 0 ] && ok "e6c: todo kind=hook del MANIFEST está documentado en el README"
fi
GEN="$SCRIPT_DIR/../docs/flowcharts/gen-leyenda-arbol.sh"
# e6c4: la leyenda que produce el generador es la que los charts traen incrustada (byte a byte).
if [ -f "$GEN" ]; then
  if bash "$GEN" --check >/dev/null 2>&1; then
    ok "e6c4: la leyenda incrustada en cada .dot es byte-igual a la que genera el árbol del README"
  else
    bad "e6c4: DRIFT de leyenda — algún .dot quedó con una leyenda vieja (corre: bash docs/flowcharts/gen-leyenda-arbol.sh --check para ver cuál, y --inject <f> para regenerarlo)"
  fi
fi

# e6c5: el .svg es una copia DERIVADA del .dot — si alguien edita el .dot y olvida regenerar, el .svg queda
# RANCIO (el dibujo dice algo distinto a su fuente). Se comprueba que el .svg sea el RENDER del .dot VIGENTE
# comparando el TEXTO VISIBLE de los nodos: inmune a la versión de graphviz (cambia coordenadas/ids, NO el
# texto de las etiquetas) porque se comparan los TOKENS de palabra ordenados, no los bytes. «retirado-como-
# vivo» NO se decide aquí — es de f3 sobre el .dot (parser con marca de retiro por línea); un .svg rancio que
# muestre un retirado vivo se caza porque su texto DIFIERE del render del .dot limpio.
FCDIR="$SCRIPT_DIR/../docs/flowcharts"
if command -v dot >/dev/null 2>&1 && [ -d "$FCDIR" ]; then
  # texto visible del SVG → un token de palabra por línea, ordenado (robusto a coordenadas/orden/agrupación)
  _svgtok() { sed 's/&#45;/-/g' | grep -oE '<text[^>]*>[^<]*</text>' | sed -E 's/<[^>]+>//g' | tr -s ' \t' '\n' | grep -v '^$' | LC_ALL=C sort; }
  svg_mal=""; svg_n=0
  for f in "$FCDIR"/[0-9]*.dot; do
    [ -e "$f" ] || continue
    sv="${f%.dot}.svg"
    [ -e "$sv" ] || { svg_mal="$svg_mal $(basename "$f"):sin-svg"; continue; }
    svg_n=$((svg_n+1))
    comp=$(_svgtok < "$sv")
    fresh=$(dot -Tsvg "$f" 2>/dev/null | _svgtok)
    [ "$comp" = "$fresh" ] || svg_mal="$svg_mal $(basename "$sv"):rancio"
  done
  if [ "$svg_n" -gt 0 ] && [ -z "$svg_mal" ]; then
    ok "e6c5: los $svg_n .svg son el render VIGENTE de su .dot (texto idéntico; retirado-como-vivo lo cubre f3)"
  elif [ "$svg_n" = 0 ]; then
    bad "e6c5: no encontré .dot/.svg en $FCDIR (¿se dejaron de commitear?)"
  else
    bad "e6c5: .svg RANCIO (su texto ≠ el render del .dot) —$svg_mal — regenéralos con: bash docs/flowcharts/gen-charts.sh --force"
  fi
else
  echo "  SKIP e6c5: sin graphviz (dot) — el render-compare del .svg se prueba donde dot exista"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e8) installer: la migración de rebrand barre el bloque PATH viejo 'claude-quota' del rc =="
# Regresión: la migración claude-quota→cortex limpiaba cache/launchd/app pero NO el bloque PATH
# viejo del rc (marcador '(claude, claude-quota-fetch)') → al actualizar quedaba un 2º bloque PATH
# duplicado (inofensivo, pero cruft). ensure_path_local_bin (en install.sh y macos/install.sh) ahora
# lo barre. Se extrae la función y se corre contra un rc falso con el bloque viejo.
# El marcador VIEJO real que las eras previas SÍ escribieron lleva el prefijo '# claude-brain:'
# (era claude-brain). El rename #312 renombró mecánicamente el old_marker a '# cortex: …', string que
# NUNCA se escribió en ningún rc → sembrarlo aquí probaba un fantasma. ensure_path_local_bin barre el real.
CASE_LINE='case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac'
for inst in "$SCRIPT_DIR/../install.sh" "$SCRIPT_DIR/../macos/install.sh"; do
  iname="$(basename "$(dirname "$inst")")/$(basename "$inst")"
  if [ ! -f "$inst" ]; then bad "e8: no encuentro el instalador $iname"; continue; fi
  EP="$(mktemp -d "${TMPDIR:-/tmp}/brain-ep.XXXXXX")"
  # los dos marcadores que sí se escribieron en rc reales, cada uno con su línea 'case'
  printf '%s\n' 'export FOO=1' '# claude-brain: ~/.local/bin en el PATH (claude, claude-quota-fetch)' "$CASE_LINE" 'alias ll=ls' \
    '# claude-brain: ~/.local/bin en el PATH (claude, claude-brain-fetch)' "$CASE_LINE" 'alias la=ls' > "$EP/.zshrc"
  fn="$(sed -n '/^ensure_path_local_bin()/,/^}/p' "$inst")"
  ( eval "$fn"; HOME="$EP" ensure_path_local_bin ) >/dev/null 2>&1
  _e8q="$(printf '%s\n' 'export FOO=1' 'alias ll=ls' 'alias la=ls' '' '# cortex: ~/.local/bin en el PATH (claude, cortex-fetch)' "$CASE_LINE")"
  [ "$(cat "$EP/.zshrc")" = "$_e8q" ] \
    && ok "e8: $iname barre los dos bloques viejos y deja 1 bloque nuevo, sin tocar el resto" \
    || bad "e8: $iname dejó otro .zshrc: $(tr '\n' '|' < "$EP/.zshrc")"
  ( eval "$fn"; HOME="$EP" ensure_path_local_bin ) >/dev/null 2>&1
  [ "$(cat "$EP/.zshrc")" = "$_e8q" ] && ok "e8: $iname idempotente (la 2ª corrida no cambia el rc)" || bad "e8: $iname NO es idempotente: $(tr '\n' '|' < "$EP/.zshrc")"
  rm -rf "$EP"
done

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

# ── seed.sh (Opción A): el roster se DERIVA de masters-<host>.json (curado GANA) + <id>.meta.json (respaldo) ──
echo "== seed.sh: roster sin masters.json compartido — curado por-host gana al meta; meta deriva target =="
SDFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-seed.XXXXXX")"; SDHOME="$SDFIX/home"; SDDRIVE="$SDFIX/drive"
mkdir -p "$SDHOME/.local/bin" "$SDHOME/code/cortex" "$SDHOME/code/axon" "$SDDRIVE"
echo 'require("fs").appendFileSync(process.env.SDLOG, process.argv.slice(2).join(" ")+"\n")' > "$SDHOME/.local/bin/session-import.js"   # anota qué se importa y a dónde
export SDLOG="$SDFIX/log"; : > "$SDLOG"; sd_importa() { grep -qx -- "--repo $SDHOME/$2 --sessions-dir $SDDRIVE --only $1" "$SDLOG"; }
# id bbb: meta apunta a un WORKTREE (el bug chafa); el curado por-host lo fija al repo canónico code/cortex.
printf '{"id":"bbb","label":"cortex-master (viejo)","originCwd":"/Users/x/code/cortex/.cortex-wt/A1"}\n' > "$SDDRIVE/bbb.meta.json"
printf '{"masters":[{"id":"bbb","name":"cortex-master","target":"code/cortex"}]}\n' > "$SDDRIVE/masters-host1.json"
# id aaa: SOLO meta (derivado); /home/x stripped → code/axon.
printf '{"id":"aaa","label":"axon-master","originCwd":"/home/x/code/axon"}\n' > "$SDDRIVE/aaa.meta.json"
# id ccc: SOLO en el masters.json LEGACY (con su .gz presente). Mina #2 (claudio): como ya hay un
# masters-<host>.json, el legacy PIERDE del todo → ccc NO debe sembrarse (ids viejos no reviven sesiones muertas).
printf '{"masters":[{"id":"ccc","name":"games-master","target":"code/cortex"}]}\n' > "$SDDRIVE/masters.json"
# id eee: su repo no está clonado en esta máquina.
printf '{"id":"eee","label":"otro-master","originCwd":"/home/x/code/no-clonado"}\n' > "$SDDRIVE/eee.meta.json"; : > "$SDDRIVE/eee.jsonl.gz"
: > "$SDDRIVE/bbb.jsonl.gz"; : > "$SDDRIVE/aaa.jsonl.gz"; : > "$SDDRIVE/ccc.jsonl.gz"
out="$(HOME="$SDHOME" CLAUDE_SESSIONS_DRIVE="$SDDRIVE" bash "$HOOKS/../sesiones-master/seed.sh" 2>&1 || true)"
# bbb debe sembrarse al repo CANÓNICO (code/cortex), no al worktree del meta → curado gana.
sd_importa bbb code/cortex \
  && ok "seed.sh: el curado masters-<host>.json GANA al meta (bbb → code/cortex, no al worktree del meta)" \
  || bad "seed.sh: el roster no priorizó el curado sobre el meta (out: $(printf '%s' "$out" | tr '\n' '|'))"
# aaa derivado del meta (/home/x stripped → code/axon) y sembrado.
sd_importa aaa code/axon \
  && ok "seed.sh: un id SOLO en metas se DERIVA (aaa → code/axon, prefijo de \$HOME de origen quitado)" \
  || bad "seed.sh: no derivó el roster del <id>.meta.json (out: $(printf '%s' "$out" | tr '\n' '|'))"
# mina #2: con un masters-<host>.json presente, el masters.json LEGACY se IGNORA → ccc (solo legacy) NO se siembra.
grep -q -- '--only ccc' "$SDLOG" \
  && bad "seed.sh: el legacy masters.json se leyó pese a haber masters-<host>.json (ccc revivió — ids viejos siembran sesiones muertas)" \
  || ok "seed.sh: con masters-<host>.json presente, el legacy masters.json PIERDE (ccc NO se siembra)"
{ [ -s "$SDLOG" ] && ! grep -q -- '--only eee' "$SDLOG" && [ ! -e "$SDHOME/code/no-clonado" ]; } \
  && ok "seed.sh: una sesión cuyo repo no está en esta máquina se salta" || bad "seed.sh: sembró una sesión cuyo repo no está en esta máquina"
# #3b (claudio): un id del roster CURADO sin .meta.json NI .gz es un FANTASMA (fixture viejo/entrada mala) →
# avisa fuerte en vez de omitir en silencio. ddd solo vive en un masters-<host>.json, sin respaldo alguno.
printf '{"masters":[{"id":"ddd","name":"viejo-master","target":"code/cortex"}]}\n' > "$SDDRIVE/masters-host2.json"
out2="$(HOME="$SDHOME" CLAUDE_SESSIONS_DRIVE="$SDDRIVE" bash "$HOOKS/../sesiones-master/seed.sh" 2>&1 || true)"
{ printf '%s' "$out2" | grep -q 'fantasma' && printf '%s' "$out2" | grep -q 'ddd'; } \
  && ok "seed.sh (#3b): un id curado SIN .meta.json ni .gz → AVISA 'fantasma' (no omite en silencio)" \
  || bad "seed.sh (#3b): no avisó del id fantasma ddd (out: $(printf '%s' "$out2" | tr '\n' '|'))"
# control: bbb SÍ tiene respaldo (.gz + .meta) → NO debe marcarse fantasma
printf '%s' "$out2" | grep -q 'fantasma cortex-master' \
  && bad "seed.sh (#3b): marcó fantasma a bbb que SÍ tiene respaldo (.gz/.meta)" \
  || ok "seed.sh (#3b) control: un id con respaldo (.gz/.meta) NO se marca fantasma"
rm -rf "$SDFIX"; unset SDLOG

# ── publicar-roster.sh (Opción A, slice 2): publica el masters.json LOCAL + respaldos al folder configurado ──
echo "== publicar-roster.sh: el masters.json local → masters-<host>.json + .gz/.meta al folder de sync =="
PR="$HOOKS/../sesiones-master/publicar-roster.sh"
if [ -f "$PR" ]; then
  PRFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-pubr.XXXXXX")"; PH="$PRFIX/home"; PD="$PRFIX/drive"; PL="$PRFIX/local"
  mkdir -p "$PH/.claude" "$PD" "$PL"
  printf '{"masters":[{"id":"x","name":"demo-master","target":"code/demo"}]}\n' > "$PH/.claude/masters.json"
  printf 'GZ' > "$PL/x.jsonl.gz"; printf '{"id":"x"}\n' > "$PL/x.meta.json"
  printf 'GZY' > "$PL/y.jsonl.gz"; printf '{"id":"y"}\n' > "$PL/y.meta.json"   # 'y' NO está en masters.json
  HOME="$PH" CLAUDE_SESSIONS_DRIVE="$PD" CLAUDE_SESSIONS_LOCAL="$PL" bash "$PR" >/dev/null 2>&1
  # el masters.json local debe aparecer como masters-<host>.json (UN solo archivo que casa el patrón del union de seed)
  pub="$(ls "$PD"/masters-*.json 2>/dev/null | head -1)"
  { [ -n "$pub" ] && grep -q 'demo-master' "$pub"; } \
    && ok "publicar-roster: el masters.json local se publica como masters-<host>.json (lo que seed une por-host)" \
    || bad "publicar-roster: no publicó masters-<host>.json con el contenido local (pub='$pub')"
  { [ -f "$PD/x.jsonl.gz" ] && [ -f "$PD/x.meta.json" ]; } \
    && ok "publicar-roster: publica los respaldos de la sesión LISTADA (.gz + .meta) al folder" \
    || bad "publicar-roster: no publicó los respaldos de la sesión listada"
  # FILTRO ("los respaldos de sesiones ahí mencionados" — Jordi): la sesión 'y' NO está en masters.json → su respaldo NO viaja al folder.
  { [ ! -f "$PD/y.jsonl.gz" ] && [ ! -f "$PD/y.meta.json" ]; } \
    && ok "publicar-roster: una sesión NO listada en masters.json NO se publica (filtro por el roster)" \
    || bad "publicar-roster: publicó una sesión NO listada (el filtro por masters.json no funcionó)"
  # frescura: origen MÁS NUEVO re-copia. Envejezco el destino a una fecha fija ANTES de escribir el origen
  # nuevo (si no, la resolución sub-segundo de mtime hace `-nt` flaky: la copia y el printf caen en el mismo s).
  touch -t 202601010000 "$PD/x.jsonl.gz"
  printf 'NEW' > "$PL/x.jsonl.gz"
  HOME="$PH" CLAUDE_SESSIONS_DRIVE="$PD" CLAUDE_SESSIONS_LOCAL="$PL" bash "$PR" >/dev/null 2>&1
  [ "$(cat "$PD/x.jsonl.gz" 2>/dev/null)" = "NEW" ] \
    && ok "publicar-roster: re-copia un respaldo cuando el origen es MÁS NUEVO (frescura)" \
    || bad "publicar-roster: no actualizó el respaldo más nuevo"
  touch -t 202601010000 "$PL/x.jsonl.gz"; printf 'DE OTRA MAQUINA' > "$PD/x.jsonl.gz"
  HOME="$PH" CLAUDE_SESSIONS_DRIVE="$PD" CLAUDE_SESSIONS_LOCAL="$PL" bash "$PR" >/dev/null 2>&1
  [ "$(cat "$PD/x.jsonl.gz")" = 'DE OTRA MAQUINA' ] \
    && ok "publicar-roster: no pisa un respaldo más nuevo que ya estaba en la carpeta" || bad "publicar-roster: pisó con el local un respaldo más nuevo de la carpeta"
  # FALLBACK (migración suave, claudio): SIN masters.json local (aún no curado) → NO apaga en silencio; deriva
  # de los metas locales y sube TODO lo exportado (incluida 'y'). Así el resume cross-máquina sigue vivo hasta
  # que /despertar-master --curar siembre el roster.
  rm -f "$PH/.claude/masters.json" "$PD/y.jsonl.gz" "$PD/y.meta.json"
  HOME="$PH" CLAUDE_SESSIONS_DRIVE="$PD" CLAUDE_SESSIONS_LOCAL="$PL" bash "$PR" >/dev/null 2>&1
  { [ -f "$PD/y.jsonl.gz" ] && [ -f "$PD/y.meta.json" ]; } \
    && ok "publicar-roster: SIN masters.json local → FALLBACK a los metas locales (no apaga el sync en silencio)" \
    || bad "publicar-roster: sin masters.json local no hizo fallback (el resume cross-máquina se apagaría)"
  # sin folder configurado (ni env ni ~/.claude/sessions-drive) → NO-OP silencioso, exit 0
  HOME="$PH" bash "$PR" >/dev/null 2>&1 \
    && ok "publicar-roster: sin folder de sync configurado → no-op silencioso (fail-open)" \
    || bad "publicar-roster: sin folder configurado NO salió limpio (exit≠0)"
  # A4 (auditoría 2026-10-22): con CLAUDE_CONFIG_DIR el roster se lee de ALLÍ, no de $HOME/.claude. FALLA contra
  # 6ce9913 (ruta fija → no veía el roster curado → el FALLBACK subía TODO). HOME sin masters.json; roster en CFG.
  PH2="$PRFIX/home2"; PCFG="$PRFIX/cfg"; PD2="$PRFIX/drive2"; mkdir -p "$PH2/.claude" "$PCFG" "$PD2"
  printf '{"masters":[{"id":"z","name":"cfg-master","target":"code/z"}]}\n' > "$PCFG/masters.json"
  HOME="$PH2" CLAUDE_CONFIG_DIR="$PCFG" CLAUDE_SESSIONS_DRIVE="$PD2" CLAUDE_SESSIONS_LOCAL="$PL" bash "$PR" >/dev/null 2>&1
  pub2="$(ls "$PD2"/masters-*.json 2>/dev/null | head -1)"
  { [ -n "$pub2" ] && grep -q 'cfg-master' "$pub2"; } \
    && ok "A4 publicar-roster: con CLAUDE_CONFIG_DIR lee el roster de ahí (no de \$HOME/.claude) y publica masters-<host>.json" \
    || bad "A4 publicar-roster: ignoró CLAUDE_CONFIG_DIR (no publicó el roster curado de CFG; pub2='$pub2')"
  rm -rf "$PRFIX"
else
  bad "publicar-roster: falta el script $PR"
fi

# ── despertar-master --curar (Opción A, #1 claudio): el CURADOR del roster LOCAL, que faltaba ──
echo "== despertar-master --curar: (re)genera ~/.claude/masters.json desde los transcripts vivos de *-master =="
DM="$HOOKS/../skills/coordinar-claudes/despertar-master.sh"
if [ -f "$DM" ] && command -v node >/dev/null 2>&1; then
  CURR="$(mktemp -d "${TMPDIR:-/tmp}/brain-curar.XXXXXX")"; CRH="$CURR/home"; CRP="$CURR/proj"; CRC="$CURR/cfg"
  mkdir -p "$CRH/code/cortex" "$CRP/slug1" "$CRC"
  printf '{"type":"user"}\n{"customTitle":"cortex-master"}\n{"cwd":"%s/code/cortex"}\n' "$CRH" > "$CRP/slug1/a6d50000-0000-0000-0000-000000000001.jsonl"
  # roster PREEXISTENTE: (a) id idle curado NO vivo → CONSERVAR; (b) una entrada VIEJA del MISMO nombre que
  # el vivo (cortex-master cambió de sesión: id distinto) → DESCARTAR por nombre (el vivo gana; cierra N8).
  printf '{"masters":[{"id":"old-idle-id","name":"axon-master","target":"code/axon"},{"id":"stale-cortex-id","name":"cortex-master","target":"code/old"}]}\n' > "$CRC/masters.json"
  HOME="$CRH" CLAUDE_CONFIG_DIR="$CRC" CLAUDE_PROJECTS_DIR="$CRP" DESPERTAR_VIVA_MIN=0 bash "$DM" --curar >/dev/null 2>&1
  # el master VIVO quedó en el roster LOCAL con su target derivado (cwd sin el prefijo $HOME)
  cr_live="$(node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; const e=m.find(x=>x.name==="cortex-master"); process.stdout.write(e?e.target:"")' "$CRC/masters.json" 2>/dev/null)"
  [ "$cr_live" = "code/cortex" ] \
    && ok "--curar: el master VIVO se escribe al roster LOCAL con su target derivado (cwd sin el prefijo \$HOME)" \
    || bad "--curar: no escribió el master vivo con el target correcto (got '$cr_live', esperado 'code/cortex')"
  # el honrado de CLAUDE_CONFIG_DIR: el roster se escribió ahí, NO en ~/.claude
  { [ -f "$CRC/masters.json" ] && [ ! -f "$CRH/.claude/masters.json" ]; } \
    && ok "--curar: escribe el roster en \$CLAUDE_CONFIG_DIR/masters.json (no en ~/.claude)" \
    || bad "--curar: no honró CLAUDE_CONFIG_DIR al escribir el roster"
  # el id idle PREEXISTENTE (no vivo) se CONSERVA (no se borra un master idle del roster curado)
  node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; process.exit(m.some(x=>x.id==="old-idle-id")?0:1)' "$CRC/masters.json" 2>/dev/null \
    && ok "--curar: una entrada curada de un id NO vivo se CONSERVA (no se borra un master idle)" \
    || bad "--curar: borró una entrada curada que no estaba viva"
  # NAME-DEDUP (claudio): el vivo GANA por NOMBRE → la entrada VIEJA 'stale-cortex-id' del mismo nombre
  # (cortex-master cambió de sesión) se DESCARTA; queda SOLO el id vivo. Falla contra 039facf (merge por id).
  node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; const c=m.filter(x=>x.name==="cortex-master"); process.exit((c.length===1 && c[0].id==="a6d50000-0000-0000-0000-000000000001")?0:1)' "$CRC/masters.json" 2>/dev/null \
    && ok "--curar: el vivo GANA por nombre — una entrada vieja del mismo nombre (otra sesión) se DESCARTA (no acumula ids rancios; cierra N8)" \
    || bad "--curar: quedó más de una entrada 'cortex-master' o el id rancio sobrevivió (merge por id revive el N8)"
  # LOCK (MEDIO auditoría 2026-10-22): --curar toma masters.json.lock (compartido con reubicar-master, que
  # reescribe el MISMO roster). Con un lock FRESCO ocupado → REHÚSA y NO reescribe (no pisa una mudanza
  # concurrente); con DESPERTAR_LOCK_SLEEP=0 no espera los ~20s. Falla vs el viejo (que no tomaba lock).
  mkdir -p "$CRC/masters.json.lock"   # lock FRESCO, "otro proceso" lo tiene
  cp "$CRC/masters.json" "$CRC/masters.json.before"
  clk="$(HOME="$CRH" CLAUDE_CONFIG_DIR="$CRC" CLAUDE_PROJECTS_DIR="$CRP" DESPERTAR_VIVA_MIN=0 DESPERTAR_LOCK_SLEEP=0 bash "$DM" --curar 2>&1)"
  { printf '%s' "$clk" | grep -qi 'no pude tomar' && diff -q "$CRC/masters.json" "$CRC/masters.json.before" >/dev/null 2>&1; } \
    && ok "--curar LOCK: con el lock ocupado REHÚSA y NO reescribe el roster (no pisa una mudanza concurrente)" \
    || bad "--curar LOCK: escribió el roster pese al lock ocupado (sin lock); got: $clk"
  # lock HUÉRFANO (>5min) → se recupera y curar escribe (no bloqueado para siempre), y libera el lock al final.
  touch -t 202001010000 "$CRC/masters.json.lock"
  HOME="$CRH" CLAUDE_CONFIG_DIR="$CRC" CLAUDE_PROJECTS_DIR="$CRP" DESPERTAR_VIVA_MIN=0 DESPERTAR_LOCK_SLEEP=0 bash "$DM" --curar >/dev/null 2>&1
  { [ ! -d "$CRC/masters.json.lock" ] && node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; process.exit(m.some(x=>x.name==="cortex-master")?0:1)' "$CRC/masters.json" 2>/dev/null; } \
    && ok "--curar LOCK: un lock HUÉRFANO (>5min) se recupera → curar escribe y libera el lock al final" \
    || bad "--curar LOCK: no recuperó el lock huérfano o no lo liberó"
  rm -f "$CRC/masters.json.before"
  rm -rf "$CURR"
else
  echo "  SKIP --curar: falta despertar-master.sh o node"
fi

# ── reubicar-master → roster LOCAL (Opción A, #2 claudio): ya NO upserta el masters.json COMPARTIDO del Drive ──
echo "== reubicar-master: el roster que crea/upserta es el LOCAL (~/.claude/masters.json), no el del Drive =="
RMS="$HOOKS/../skills/reubicar-master/reubicar-master.sh"
if [ -f "$RMS" ]; then
  # extrae y corre SOLO la resolución de MJ del script REAL (MJ= … mkdir … [ -f ]||crear) — como el suite
  # hace con _master_base. Prueba el EFECTO (dónde crea el roster), no una frase. Falla contra el código viejo
  # (donde MJ="$DRIVE/masters.json" → crearía/leería el del Drive).
  RM2="$(mktemp -d "${TMPDIR:-/tmp}/brain-rm2.XXXXXX")"; RMCFG="$RM2/cfg"; RMH="$RM2/fakehome"; RMDRIVE="$RM2/drive"
  mkdir -p "$RMDRIVE"
  RM_MJ="$(sed -n '/^MJ="${CLAUDE_CONFIG_DIR/,/^\[ -f "\$MJ"/p' "$RMS")"
  mjo="$(CLAUDE_CONFIG_DIR="$RMCFG" HOME="$RMH" DRIVE="$RMDRIVE" bash -c "$RM_MJ"'; printf "%s" "$MJ"' 2>/dev/null)"
  { [ "$mjo" = "$RMCFG/masters.json" ] && [ -f "$RMCFG/masters.json" ]; } \
    && ok "reubicar-master (#2): el roster se crea/upserta en el LOCAL \$CLAUDE_CONFIG_DIR/masters.json (no en el Drive)" \
    || bad "reubicar-master (#2): MJ no resolvió al roster local (got '$mjo')"
  rm -rf "$RM2"
else
  echo "  SKIP #2: falta reubicar-master.sh"
fi

# ── (b-recipe) las recetas de skills resuelven el binario SIN `ls` (claudio 2026-10-22) ──
echo "== (b-recipe) las recetas de checkpoint y reconstruir-contexto encuentran el extractor aunque \`ls\` sea un alias =="
# Se corren los bucles TAL COMO vienen en los SKILL.md, bajo un zsh cuyo \`ls\` devuelve basura (eza con color).
if command -v zsh >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  RZ="$(mktemp -d "${TMPDIR:-/tmp}/brain-recipe.XXXXXX")"; mkdir -p "$RZ/.cortex/bin"; echo "alias ls=\"printf '\\033[32m%s\\033[0m'\"" > "$RZ/.zshrc"
  echo 'console.log("CORRIO "+process.argv.slice(2).join(" "))' > "$RZ/.cortex/bin/checkpoint-mecanico.js"
  awk '/for _ck in/{f=1} f{print} /^ *done/{f=0}' "$HOOKS/../skills/checkpoint/SKILL.md" "$HOOKS/../skills/reconstruir-contexto/SKILL.md" > "$RZ/recetas.sh"
  rec="$(HOME="$RZ" ZDOTDIR="$RZ" zsh -ic ". '$RZ/recetas.sh'" 2>/dev/null | grep '^CORRIO' | tr '\n' '|')"
  [ "$rec" = "CORRIO --self --ensure|CORRIO --self --ensure|CORRIO --self --ventana previa --out /tmp/andamio-previa.md|" ] \
    && ok "b-recipe: las 3 recetas corren el extractor con sus opciones" || bad "b-recipe: alguna receta no corrió el extractor: [$rec]"
  rm -rf "$RZ"
else echo "  SKIP b-recipe: falta zsh o node"; fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (f) parity del árbol: README ↔ MEMORY.md ↔ brain/skills/ =="
if bash "$SCRIPT_DIR/../docs/flowcharts/verificar-arbol-sync.sh" >/dev/null 2>&1; then
  ok "arbol: README ↔ MEMORY.md ↔ brain/skills/ en paridad (verificar-arbol-sync.sh)"
else
  bad "arbol: DRIFT entre catálogos → corre docs/flowcharts/verificar-arbol-sync.sh para ver cuál"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (f2) verificar-arbol-sync FASE 1B: también CAZA drift de la familia de HOOKS (🔒+🔔) — antes esta"
echo "        Fase 1 SOLO comparaba Skills y daba ✅ FALSO ante un drift de hooks real (CRÍTICO-1) =="
# Fixture: repo git fake con su propio README/MEMORY.md/skills/hooks-MANIFEST — construido copiando el
# ESTADO REAL ya corregido de este mismo repo (para no repetir a mano el árbol completo) y luego
# DRIFTEANDO deliberadamente UN SOLO nombre de hook en la copia de MEMORY.md, dejando README intacto —
# exactamente el patrón del bug (un guard renombrado en un catálogo y no en el otro). Un checker
# que no puede dar rojo ante esto no sirve.
ASFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-asfix.XXXXXX")"
mkdir -p "$ASFIX/.claude/memory" "$ASFIX/brain/hooks" "$ASFIX/docs/flowcharts"
git -C "$ASFIX" init -q >/dev/null 2>&1
cp -R "$SCRIPT_DIR/skills" "$ASFIX/brain/skills"
cp "$HOOKS/MANIFEST" "$ASFIX/brain/hooks/MANIFEST"
cp "$SCRIPT_DIR/../README.md" "$ASFIX/README.md"
cp "$SCRIPT_DIR/../.claude/memory/MEMORY.md" "$ASFIX/.claude/memory/MEMORY.md"
cp "$SCRIPT_DIR/../docs/flowcharts/verificar-arbol-sync.sh" "$ASFIX/docs/flowcharts/verificar-arbol-sync.sh"
f2_drift() {  # <descripción> <nombre que debe señalar> <archivo> <programa awk>
  local f="$ASFIX/$3" antes; cp "$f" "$ASFIX/orig"; bash "$ASFIX/docs/flowcharts/verificar-arbol-sync.sh" >/dev/null 2>&1; antes=$?
  LC_ALL=C awk "$4" "$ASFIX/orig" > "$f"; f2out="$(bash "$ASFIX/docs/flowcharts/verificar-arbol-sync.sh" 2>&1)"; f2rc=$?
  { [ "$antes" = 0 ] && [ "$f2rc" = 1 ] && printf '%s' "$f2out" | grep '❌\|solo en' | grep -q -- "$2"; } \
    && ok "f2: $1 → lo caza y dice cuál" || bad "f2: $1 → no lo cazó o no dijo cuál (antes rc=$antes, después rc=$f2rc)"
  cp "$ASFIX/orig" "$f"
}
f2_drift "un hook renombrado solo en MEMORY.md" delegacion-gate-fantasma .claude/memory/MEMORY.md '/^├─ 💸 delegacion-gate /{sub(/delegacion-gate/,"delegacion-gate-fantasma")} {print}'
f2_drift "un hook retirado que sigue en el árbol" rama-vieja README.md '{print} /^├─ 💸 delegacion-gate /{print "├─ 🧹 rama-vieja  x"}'
f2_drift "un hook vivo del MANIFEST que falta en los dos árboles" hook-recien-creado brain/hooks/MANIFEST '{print} END{print "hook-recien-creado global hook"}'
f2_drift "una skill que falta en el README" mandato-loop README.md '!/^├─ .* mandato-loop /{print}'
rm -rf "$ASFIX"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (f3) verificar-charts-sync (auditoría 2026-10-23): parity de los FLOWCHARTS vs el código =="
# (1) baseline — los charts REALES (ya corregidos esta tanda) en paridad → ✅ (control: no hay falso rojo).
if bash "$SCRIPT_DIR/../docs/flowcharts/verificar-charts-sync.sh" >/dev/null 2>&1; then
  ok "f3: baseline (docs/flowcharts/*.dot + CONVENCIONES reales) → checker en ✅ (sin falso rojo)"
else
  bad "f3: baseline de flowcharts dio ❌ — revisa docs/flowcharts antes de confiar en el resto"
fi
# (2) fixture con los 3 tipos de drift que el checker DEBE cazar + el NO-FP de una mención histórica.
CSX="$(mktemp -d "${TMPDIR:-/tmp}/brain-csx.XXXXXX")"
mkdir -p "$CSX/docs/flowcharts" "$CSX/brain/hooks"
cp "$SCRIPT_DIR/../docs/flowcharts/verificar-charts-sync.sh" "$CSX/docs/flowcharts/"
printf 'ev_de() {\n  case "$1" in\n    merge-develop-guard|entorno-maquina-guard|no-bypass-deploy|proteger-arbol) echo "PreToolUse|Bash" ;;\n  esac\n}\n' > "$CSX/brain/install-brain.sh"
printf 'git-branch-guard retirado hook\nmerge-develop-guard global hook\n' > "$CSX/brain/hooks/MANIFEST"; : > "$CSX/brain/hooks/RETIRED"
csx() { bash "$CSX/docs/flowcharts/verificar-charts-sync.sh" 2>&1; }
# baseline LIMPIO del fixture: tabla con 2 charts que existen, conteo 4, sin retirados vivos → ✅
printf '| N\xc2\xba | T |\n| 03 | git-guards (fan-out de 4) |\n| 07 | zoom |\n' > "$CSX/docs/flowcharts/CONVENCIONES.md"
printf 'digraph{ label="03 fan-out de 4"; }\n' > "$CSX/docs/flowcharts/03-x.dot"
printf 'digraph{ label="07 raíz de 4"; }\n' > "$CSX/docs/flowcharts/07-y.dot"
: > "$CSX/docs/flowcharts/03-x.drawio"; : > "$CSX/docs/flowcharts/07-y.drawio"   # Check 1b: cada .dot tiene su .drawio
csx >/dev/null 2>&1 && ok "f3-fix: fixture LIMPIO (charts existen, conteo 4, sin retirados vivos) → ✅" || bad "f3-fix: el fixture limpio dio ❌ (el derivador de ev_de o los paths fallan)"
# DRIFT A: chart FANTASMA (tabla lista 12, no hay 12-*.dot)
printf '| 12 | orquestar |\n' >> "$CSX/docs/flowcharts/CONVENCIONES.md"
csx | grep -q 'chart fantasma' && ok "f3-fix A: chart listado en CONVENCIONES sin su .dot → CAZA (chart fantasma)" || bad "f3-fix A: no cazó un chart fantasma"
sed -i.bak '/| 12 |/d' "$CSX/docs/flowcharts/CONVENCIONES.md"
printf 'digraph{ label="09 suelto"; }\n' > "$CSX/docs/flowcharts/09-s.dot"; f3h="$(csx)"
{ printf '%s' "$f3h" | grep -q 'chart huérfano' && printf '%s' "$f3h" | grep -q 'falta su 09-s.drawio'; } && ok "f3-fix A2: un .dot sin fila en la tabla y sin su .drawio → CAZA las dos cosas" || bad "f3-fix A2: no cazó un chart huérfano o sin su .drawio"
rm -f "$CSX/docs/flowcharts/09-s.dot"
# DRIFT B: conteo stale 'fan-out de 6' (≠ ev_de=4)
printf 'digraph{ label="08 fan-out de 6"; }\n' > "$CSX/docs/flowcharts/08-z.dot"; : > "$CSX/docs/flowcharts/08-z.drawio"; printf '| 08 | x |\n' >> "$CSX/docs/flowcharts/CONVENCIONES.md"
csx | grep -q 'conteo del fan-out' && ok "f3-fix B: 'fan-out de 6' con ev_de=4 → CAZA el conteo stale" || bad "f3-fix B: no cazó el conteo stale del fan-out"
rm -f "$CSX/docs/flowcharts/08-z.dot" "$CSX/docs/flowcharts/08-z.drawio"; sed -i.bak '/| 08 |/d' "$CSX/docs/flowcharts/CONVENCIONES.md"
# DRIFT C: hook RETIRADO como VIVO (nodo, sin marca de retiro)
printf 'digraph{ N [label="git-branch-guard frena el push directo"]; }\n' > "$CSX/docs/flowcharts/03-x.dot"
csx | grep -q 'RETIRADO' && ok "f3-fix C: hook retirado nombrado como VIVO en un nodo → CAZA" || bad "f3-fix C: no cazó un hook retirado como vivo"
# NO-FP: el MISMO retirado en un comentario // de historia → silencio
printf 'digraph{ // git-branch-guard se CONSOLID\xc3\x93 en merge-develop-guard\n N [label="merge-develop-guard"]; }\n' > "$CSX/docs/flowcharts/03-x.dot"
csx | grep -q 'RETIRADO' && bad "f3-fix: FP — avisó por una mención histórica en un comentario" || ok "f3-fix: mención histórica (comentario //) del retirado → silencio (no-FP, patrón #11)"
rm -rf "$CSX"

# ═════════════════════════════════════════════════════════════════════════════
### F4 SWEEPER
# ─────────────────────────────────────────────────────────────────────────────
echo "== (g1) no-bypass-deploy: AVISA (no bloquea) al correr instalador/deploy a mano; PRECISO (silencio en dry-run/help/CI/mención) =="
NBD="$HOOKS/no-bypass-deploy.sh"
# HOME AISLADO (hermético): no-bypass-deploy es tier `global`; HOME aislado para no heredar settings reales si en
# $HOME/.claude/hooks/ ya hay copia GLOBAL (la instala install-brain). Con un $HOME temporal VACÍO el test
# no depende de si esta máquina tiene el brain global instalado — antes daba falso-VERDE (sin global) y
# tras instalar el global daba falso-ROJO (la copia del repo cedía). Ver #80.
G1H="$(mktemp -d "${TMPDIR:-/tmp}/brain-g1.XXXXXX")"
# alimenta un comando por stdin (JSON) y devuelve el additionalContext (vacío = silencio)
# Y además el hook calla en CI (CI/GITHUB_ACTIONS/GITLAB_CI/BUILD_ID) porque ahí el pipeline ES la
# herramienta. Este test ejercita la vía de AVISO (máquina de dev) → limpia esas env vars también.
# Dos causas de silencio (dedupe-por-global y detección-de-CI), dos blindajes: env -u … + HOME aislado.
nbd_ctx() { printf '{"tool_input":{"command":%s}}' "$(jq -Rn --arg c "$1" '$c')" | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u BUILD_ID HOME="$G1H" bash "$NBD" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
# Listas por regla: cada renglón es un comando tal como lo escribe un Claude. nbd_lista <A avisa|W avisa y manda al
# widget|C calla> → los renglones que NO cumplieron.
nbd_lista() { local _q="$1" _l _v _mal=""; while IFS= read -r _l; do case "$(nbd_ctx "$_l")" in '') _v=C ;; *WIDGET*) _v=W ;; *) _v=A ;; esac; [ "$_v" = "$_q" ] || _mal="$_mal [$_l]"; done; printf '%s' "$_mal"; }

r="$(nbd_lista W <<'X'
bash brain/install-brain.sh
./uninstall-brain.sh
bash ~/.cortex/brain/install-brain.sh
bash $HOME/.cortex/brain/install-brain.sh
bash "$HOME/.cortex/brain/install-brain.sh"
bash 'brain/install-brain.sh'
HOME="$T" bash "brain/install-brain.sh"
pwsh -File install-brain.ps1
bash -c "./install-brain.sh"
X
)"
[ -z "$r" ] && ok "g1: el instalador del cerebro corrido a mano → avisa y manda al widget" || bad "g1: el instalador del cerebro a mano no mandó al widget:$r"

r="$(nbd_lista A <<'X'
bash deploy.sh
./scripts/deploy.sh
/usr/local/bin/install.sh
"./install.sh"
./publish.sh
./deploy.sh -h prod-host
make deploy
just install
X
)"
[ -z "$r" ] && ok "g1: el instalador o deploy de otro proyecto → avisa, sin mandar al widget de cortex" || bad "g1: calló (o mandó al widget) ante un deploy ajeno:$r"

# avisa SIN frenar: la llamada sigue su curso
r="$(printf '{"tool_input":{"command":"./install.sh"}}' | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u BUILD_ID HOME="$G1H" bash "$NBD")"; rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$r" | jq -e '.hookSpecificOutput | .hookEventName=="PreToolUse" and has("additionalContext") and (has("permissionDecision")|not)' >/dev/null; } \
  && ok "g1: avisa sin bloquear" || bad "g1: el aviso bloqueó o no salió por additionalContext (rc=$rc)"

r=""; for v in CI GITHUB_ACTIONS GITLAB_CI BUILD_ID; do
  [ -z "$(printf '{"tool_input":{"command":"./install.sh"}}' | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u BUILD_ID "$v=1" HOME="$G1H" bash "$NBD")" ] || r="$r $v"; done
[ -z "$r" ] && ok "g1: en CI calla (el pipeline ES la herramienta)" || bad "g1: avisó dentro de CI:$r"

r="$(nbd_lista A <<'X'
./install.sh 2>&1 | tail -n 20
./publish.sh | head -n 5
./deploy.sh; ls --help
X
)"
[ -z "$r" ] && ok "g1: el -n o --help de OTRO subcomando no silencia la instalación" || bad "g1: calló por la bandera de otro subcomando:$r"

r="$(nbd_lista A <<'X'
helm install r ./chart
helm upgrade r ./chart -n prod
kubectl apply -f m.yaml -n prod
sudo kubectl apply -f m.yaml
helm -n prod upgrade r ./chart
helm --kube-context x upgrade r ./chart
kubectl -n prod apply -f m.yaml
kubectl apply -k overlays/prod
X
)"
[ -n "$(nbd_ctx "$(printf 'kubectl apply \\\n -f x.yaml')")" ] || r="$r [kubectl apply partido con \\]"
[ -z "$r" ] && ok "g1: helm/kubectl con namespace o banderas antes del verbo → AVISA" || bad "g1: calló ante helm/kubectl con namespace o banderas:$r"

r="$(nbd_lista A <<'X'
sudo ./install.sh
FOO=bar ./install.sh
nohup ./install.sh
sudo nohup ./install.sh
source install.sh
. install.sh
bash -x install.sh
eval ./install.sh
cd x && ./install.sh
sudo -E ./install.sh
sudo -u root ./install.sh
env -i A=1 bash install.sh
(cd x && ./install.sh)
(./install.sh)
if true; then ./install.sh; fi
make -C app deploy
make -j4 install
sudo make install
X
)"
[ -z "$r" ] && ok "g1: envoltorio con banderas, subshell, condicional y make con banderas → AVISA" || bad "g1: calló ante una ejecución envuelta:$r"

r="$(nbd_lista C <<'X'
bash install-brain.sh --dry-run
bash install-brain.sh --help
kubectl apply -f m.yaml --dry-run=client
helm list
bash test-brain.sh
cat install.sh
ls -1 install.sh bootstrap.sh uninstall.sh
ls bootstrap.sh macos/install.sh
git log --since=2026-08-01 -- brain/install-brain.sh
git show HEAD~1:brain/install-brain.sh
git diff -- scripts/deploy.sh
git add ~/proj/install.sh
echo "acuérdate de correr install-brain.sh"
gh pr create --body "corre install-brain.sh para desplegar" --fill
bash -n brain/install-brain.sh
make -n deploy
make -C deploy test
helm -n prod list
kubectl -n prod get -f m.yaml
command -v install.sh
chmod +x "./install.sh"
git add "brain/install-brain.sh"
grep "install.sh" README.md
sudo cat ./install.sh
git commit -m "corre 'install.sh' y ya"
X
)"
{ [ -z "$r" ] && [ -z "$(nbd_ctx "$(printf 'kubectl apply \\\n -f x.yaml \\\n --dry-run=client')")" ] \
    && [ -z "$(nbd_ctx "$(printf 'git commit -F /dev/stdin <<MSG\nfix: x\nbash brain/install-brain.sh adentro del mensaje\nMSG')")" ]; } \
  && ok "g1: revisar, listar o nombrar el instalador (con o sin comillas) NO dispara" || bad "g1: disparó sin que nada se instalara:$r"
rm -rf "$G1H"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (g3) install-brain: SIEMBRA en settings.json .env las env vars ACTIVAS del brain (no en la sesión) =="
G3H="$(mktemp -d "${TMPDIR:-/tmp}/brain-g3.XXXXXX")"
HOME="$G3H" CLAUDE_SESSIONS_DRIVE="/tmp/mi-drive-g3" CLAUDE_SESSIONS_DEBOUNCE_MIN="7" bash "$INSTALLER" >/dev/null 2>&1
[ "$(jq -r '.env.CLAUDE_SESSIONS_DRIVE // ""' "$G3H/.claude/settings.json" 2>/dev/null)" = "/tmp/mi-drive-g3" ] \
  && ok "g3: CLAUDE_SESSIONS_DRIVE ACTIVA se persiste en .env (siembra, no queda en la sesión)" || bad "g3: no persistió CLAUDE_SESSIONS_DRIVE activa"
[ "$(jq -r '.env.CLAUDE_SESSIONS_DEBOUNCE_MIN // ""' "$G3H/.claude/settings.json" 2>/dev/null)" = "7" ] \
  && ok "g3: CLAUDE_SESSIONS_DEBOUNCE_MIN ACTIVA se persiste en .env" || bad "g3: no persistió CLAUDE_SESSIONS_DEBOUNCE_MIN activa"
# sin las vars activas (el caso del widget, que no hereda la terminal) no inventa una ni pierde la que ya estaba
G3H2="$(mktemp -d "${TMPDIR:-/tmp}/brain-g3b.XXXXXX")"; mkdir -p "$G3H2/.claude"
printf '{"env":{"CLAUDE_SESSIONS_DRIVE":"/previo"}}\n' > "$G3H2/.claude/settings.json"
env -u CLAUDE_SESSIONS_DRIVE -u CLAUDE_SESSIONS_DEBOUNCE_MIN HOME="$G3H2" bash "$INSTALLER" >/dev/null 2>&1
[ "$(jq -r '.env | [.CLAUDE_SESSIONS_DRIVE, has("CLAUDE_SESSIONS_DEBOUNCE_MIN"), (length > 1)] | map(tostring) | join(" ")' "$G3H2/.claude/settings.json" 2>/dev/null)" = "/previo false true" ] \
  && ok "g3: sin la var activa conserva la ya guardada y no inventa la otra" || bad "g3: sin la var activa perdió la guardada o inventó una"
rm -rf "$G3H" "$G3H2"

# ─────────────────────────────────────────────────────────────────────────────
# ─────────────────────────────────────────────────────────────────────────────
echo "== (g5) verificar-firma-canonica: DETECTOR de la firma-árbol canónica en un cerebro instanciado =="
VFC="$SCRIPT_DIR/verificar-firma-canonica.sh"   # lo EJERCITAN los casos de abajo; su sintaxis cae ahí si rompe

# Helper: monta un cerebro instanciado de mentira en un dir temporal.
mk_good_brain() { # <root>
  local R="$1"; mkdir -p "$R/.claude/memory"
  cat > "$R/CLAUDE.md" <<'EOF'
# ⚡ Proyecto Demo — app de prueba
🎯 Eres el claude que mantiene Demo.
🧠 ANTES de construir: LEE los skills + estado-proyecto.md (MEMORY.md auto-carga vía @import).
## 📁 Dónde va cada cosa
```
📄 CLAUDE.md ─ LA firma
│   ├─ 🖋️ LA FIRMA — índice de MEMORY.md
│   └─ 🛡️ Reglas duras
▼ 📄 MEMORY.md
```
## 🛡️ Reglas duras
- 📄 Doc = realidad.
@.claude/memory/MEMORY.md
EOF
  cat > "$R/.claude/memory/MEMORY.md" <<'EOF'
# Memoria del proyecto Demo
## 🧭 Núcleo
- [Estado del proyecto](estado-proyecto.md) — el hub vivo.
- [Bitácora](bitacora.md) — journal.
## 🗄️ dom- · dominio
- [dom-modelo](dom-modelo.md) — agregados.
## 🛠️ dev- · desarrollo
- [dev-correr-en-local](dev-correr-en-local.md) — cómo correrlo.
EOF
  : > "$R/.claude/memory/estado-proyecto.md"
  : > "$R/.claude/memory/bitacora.md"
  : > "$R/.claude/memory/dom-modelo.md"
  : > "$R/.claude/memory/dev-correr-en-local.md"
}

# (1) cerebro CANÓNICO → 0 fail, exit 0; con los archivos de NÚCLEO que el propio cerebro genera (andamio/overflow del hilo, grants) → siguen en 0 fail
NB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-nucleo.XXXXXX")"
mk_good_brain "$NB"
for n in hilo-mental-actual.andamio hilo-mental-actual-overflow autorizaciones-vigentes; do
  : > "$NB/.claude/memory/$n.md"; printf -- '- [%s](%s.md) — núcleo.\n' "$n" "$n" >> "$NB/.claude/memory/MEMORY.md"
done
OUT="$(bash "$VFC" "$NB" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'FIRMA-CANONICA: 0 fail'; } \
  && ok "g5: andamio/overflow del hilo + autorizaciones-vigentes cuentan como núcleo" \
  || bad "g5: núcleo generado marcado como sin prefijo (rc=$RC): $(printf '%s' "$OUT" | grep -E 'FAIL|FIRMA-CANONICA')"

# (2) cada desviación, sola sobre un cerebro sano, sale con SU hallazgo y su severidad. El renglón que se exige
#     trae la causa: "🖋️ LA FIRMA" o el nombre del archivo salen también cuando la sección o la memoria están bien.
g5_caso() {  # <nombre> <rc esperado> <regex del hallazgo> <shell que rompe, parado en el cerebro>
  local _r _o _c; _r="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-caso.XXXXXX")"; mk_good_brain "$_r"
  ( cd "$_r" && eval "$4" ) || { r="$r [$1: no se montó]"; rm -rf "$_r"; return; }
  _o="$(bash "$VFC" "$_r" 2>&1)"; _c=$?
  { [ "$_c" -eq "$2" ] && printf '%s' "$_o" | grep -qE "$3" && printf '%s' "$_o" | grep -qE 'FIRMA-CANONICA: (1 fail · 0 warn|0 fail · 1 warn)'; } \
    || r="$r [$1: rc=$_c $(printf '%s' "$_o" | grep 'FIRMA-CANONICA')]"
  rm -rf "$_r"; }
quita() { grep -v -- "$1" "$2" > "$2.n"; [ "$(wc -l < "$2.n")" -lt "$(wc -l < "$2")" ] && mv "$2.n" "$2"; }
r=""; M=.claude/memory
g5_caso 'sin CLAUDE.md' 1 'FAIL: no hay CLAUDE.md' 'rm CLAUDE.md'
g5_caso 'sin misión' 1 'FAIL: .*sin la sección.*Misión' "quita 🎯 CLAUDE.md"
g5_caso 'sin antes de construir' 1 'FAIL: .*sin la sección.*Antes de construir' "quita 🧠 CLAUDE.md"
g5_caso 'sin dónde va' 1 'FAIL: .*sin la sección.*Dónde va' "quita 'Dónde va cada cosa' CLAUDE.md"
g5_caso 'sin la firma' 1 'FAIL: .*sin la sección.*LA FIRMA' "quita 🖋️ CLAUDE.md"
g5_caso 'sin reglas duras' 1 'FAIL: .*sin la sección.*Reglas duras' "quita 🛡️ CLAUDE.md"
g5_caso 'sin @import' 1 'FAIL: .*sin el @import' "quita '^@' CLAUDE.md"
g5_caso 'árbol sin fence' 0 'WARN: .*sin ningún bloque cercado' "quita '^\`\`\`' CLAUDE.md"
[ -z "$r" ] && ok "g5: cada pieza que falta en CLAUDE.md sale con su hallazgo" || bad "g5: no señaló lo que falta en CLAUDE.md:$r"
r=""
g5_caso 'sin MEMORY.md' 1 'FAIL: no hay .claude/memory/MEMORY.md' 'rm $M/MEMORY.md'
g5_caso 'índice plano' 0 'WARN: MEMORY.md no parece agrupar' 'rm $M/dev-*; quita dev- $M/MEMORY.md'
g5_caso 'memoria sin prefijo' 1 'FAIL: memoria SIN prefijo.*notas-sueltas' ': > $M/notas-sueltas.md; echo "[n](notas-sueltas.md)" >> $M/MEMORY.md'
g5_caso 'enlace roto' 1 'FAIL: enlace roto.*dom-inexistente' 'echo "[f](dom-inexistente.md)" >> $M/MEMORY.md'
g5_caso 'wikilink roto' 1 'FAIL: wikilink roto.*dom-fantasma' 'echo "[[dom-fantasma|x]]" >> $M/MEMORY.md'
[ -z "$r" ] && ok "g5: índice ausente o plano, memoria sin prefijo y enlaces rotos salen con su hallazgo" || bad "g5: no señaló una desviación de MEMORY.md:$r"
r=""
g5_caso 'en CLAUDE.md' 0 "WARN: hook RETIRADO 'precompact-volcar-estado'.*CLAUDE.md" 'echo "El hook precompact-volcar-estado vuelca el estado." >> CLAUDE.md'
g5_caso 'en MEMORY.md, otro del MANIFEST' 0 "WARN: hook RETIRADO 'dod-verificar'.*MEMORY.md" 'echo "dod-verificar revisa el cierre." >> $M/MEMORY.md'
[ -z "$r" ] && ok "g5: un hook retirado nombrado como vivo sale como WARN" || bad "g5: no señaló un hook retirado en la prosa:$r"

# (3) memoria real NO indexada → fail (invariante 1:1)
NI="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-noidx.XXXXXX")"
mk_good_brain "$NI"
: > "$NI/.claude/memory/dom-huerfana.md"   # existe pero NO está en MEMORY.md
OUT="$(bash "$VFC" "$NI" 2>&1)"; RC=$?
{ [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q 'NO indexada.*dom-huerfana'; } \
  && ok "g5: caza memoria real no-indexada (rompe 1:1)" || bad "g5: no cazó la memoria huérfana no-indexada"
# *.local.md NO se exige indexar ni prefijar (personal/sensible)
GL="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-local.XXXXXX")"
mk_good_brain "$GL"
: > "$GL/.claude/memory/secretos.local.md"
OUT="$(bash "$VFC" "$GL" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && ! printf '%s' "$OUT" | grep -q 'secretos.local.md'; } \
  && ok "g5: *.local.md se ignora (no exige prefijo ni índice)" || bad "g5: flaggeó un *.local.md (no debería)"

# (4) --strict convierte WARN (drift) en exit 1
WB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-strict.XXXXXX")"
mk_good_brain "$WB"
printf '\n> El hook precompact-volcar-estado ya no existe.\n> dod-verificar se RETIRÓ (nota legítima: no cuenta).\n' >> "$WB/.claude/memory/MEMORY.md"
OUT="$(bash "$VFC" "$WB" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q '1 warn'; } \
  && ok "g5: WARN solo (sin --strict) → exit 0, y una nota de retiro no es drift" || bad "g5: un WARN sin --strict no debía fallar (rc=$RC)"
bash "$VFC" "$WB" --strict >/dev/null 2>&1; RC=$?
[ "$RC" -eq 1 ] && ok "g5: --strict trata el WARN como falla (exit 1) — modo GATE" || bad "g5: --strict no falló con WARN (rc=$RC)"

# (5) el META-repo cortex se SALTA (su firma vive en README, no en CLAUDE.md-firma)
MB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-meta.XXXXXX")"
mkdir -p "$MB/brain/hooks" "$MB/docs/flowcharts"
: > "$MB/brain/hooks/MANIFEST"; : > "$MB/docs/flowcharts/verificar-arbol-sync.sh"
OUT="$(bash "$VFC" "$MB" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'n/a (meta-repo)'; } \
  && ok "g5: el meta-repo cortex se salta (n/a), no se autoflagea" || bad "g5: no detectó el meta-repo (rc=$RC)"

# (6) el índice puede enlazar fuera de memory/; el hilo con sus derivados y lo que el repo ignora no se exigen…
IB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-ignora.XXXXXX")"
mk_good_brain "$IB"; git -C "$IB" init -q
mkdir -p "$IB/.claude/projects"; : > "$IB/.claude/projects/README.md"
printf -- '- [proyectos](../projects/README.md) — índice. Ver [[dom-modelo|el modelo]] y [[dom-modelo#raíz]].\n' >> "$IB/.claude/memory/MEMORY.md"
printf '.claude/memory/borrador*\n' > "$IB/.gitignore"
for n in hilo-mental-actual.andamio hilo-mental-actual.otro-master borrador-x; do : > "$IB/.claude/memory/$n.md"; done
OUT="$(bash "$VFC" "$IB" 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && ok "g5: enlace a ../projects, derivados del hilo y archivos ignorados por git → 0 fail" \
  || bad "g5: falso positivo en un cerebro sano (rc=$RC): $(printf '%s' "$OUT" | grep FAIL)"
# … y una memoria cuyo nombre es el PREFIJO de otra indexada sigue faltando
: > "$IB/.claude/memory/dom-modelo-viejo.md"; : > "$IB/.claude/memory/dom-mod.md"
printf -- '- [viejo](dom-modelo-viejo.md) — x.\n' >> "$IB/.claude/memory/MEMORY.md"
OUT="$(bash "$VFC" "$IB" 2>&1)"
{ printf '%s' "$OUT" | grep -q 'NO indexada.*dom-mod\.md' && printf '%s' "$OUT" | grep -q '1 fail'; } \
  && ok "g5: una memoria no queda indexada porque otra empiece con su nombre" || bad "g5: dio por indexada una memoria por el nombre de otra: $(printf '%s' "$OUT" | grep -E 'FAIL|FIRMA-')"

rm -rf "$NB" "$NI" "$GL" "$WB" "$MB" "$IB"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (rm) reubicar-master: move COMPLETO de un brain-master (no-lobotomía/no-tail/liveness/no-fuga) =="

SKILL="$SCRIPT_DIR/skills/reubicar-master/SKILL.md"
BINRM="$SCRIPT_DIR/../bin"                              # session-move/import/export.js + session-lib.js

# $HOME falso + repos origen/destino simulados
RMFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-reubicar.XXXXXX")"
RMHOME="$RMFIX/home"
SRCREPO="$RMHOME/code/plantilladotnet"
DSTREPO="$RMHOME/code/cortex"
PROJ="$RMHOME/.claude/projects"
mkdir -p "$SRCREPO/.claude/memory" "$SRCREPO/.claude/skills/instanciar-proyecto" \
         "$DSTREPO/.claude/memory" "$DSTREPO/.claude/skills/agregar-hook-cerebro" "$DSTREPO/brain" \
         "$PROJ"
ID="deadbeef-0000-0000-0000-000000000001"
# El slug sale de la ruta FÍSICA (`pwd -P`), que es la que devuelve el `process.cwd()` del harness:
# con un $TMPDIR bajo un symlink (macOS /var→/private/var) la ruta cruda daría otro slug. Igual que s2/s4.
SRCREAL="$(cd "$SRCREPO" && pwd -P)"
DSTREAL="$(cd "$DSTREPO" && pwd -P)"
OLD_SLUG="$(printf '%s' "$SRCREAL" | sed 's/[^a-zA-Z0-9]/-/g')"
NEW_SLUG="$(printf '%s' "$DSTREAL" | sed 's/[^a-zA-Z0-9]/-/g')"
mkdir -p "$PROJ/$OLD_SLUG" "$PROJ/$NEW_SLUG"

# transcript falso en el slug viejo, con cwd = origen en cada línea
printf '{"type":"user","cwd":"%s"}\n{"type":"assistant","cwd":"%s"}\n' "$SRCREPO" "$SRCREPO" \
  > "$PROJ/$OLD_SLUG/$ID.jsonl"
# symlink 'memory' COMPARTIDO del slug viejo (simula las ~130 sesiones) + OTRA sesión que NO se debe tocar
ln -s "$SRCREPO/.claude/memory" "$PROJ/$OLD_SLUG/memory"
printf '{"type":"user","cwd":"%s"}\n' "$SRCREPO" > "$PROJ/$OLD_SLUG/otra-sesion-viva.jsonl"
# symlink 'memory' del slug nuevo → el cerebro completo del destino
ln -s "$DSTREPO/.claude/memory" "$PROJ/$NEW_SLUG/memory"
RUNMOVE() { HOME="$RMHOME" node "$BINRM/session-move.js" "$@"; }
NEWJSONL="$PROJ/$NEW_SLUG/$ID.jsonl"

# (los greps de PROSA del SKILL.md de reubicar-master se retiraron de esta sección: una skill no se
#  EJECUTA para medir un efecto —su "cumplimiento" es lo que Claude hace al leerla, no unit-testeable— y
#  grepear que el SKILL "dice mtime/MISMO bloque/G-GITIGNORE/diff -q/sin SSH/…" es frase fija en prosa,
#  la misma clase g4/m1 que ya se quitó. Lo que SÍ se queda es el E2E del MOTOR —RUNMOVE/writeAlias/diff -q
#  reales— que mide el efecto. Ruling de claudio.)

# ── g2: RE-ANCLAJE — cwd reescrito a destino + jsonl en slug nuevo (comportamiento real del motor) ──
RUNMOVE "$ID" --to-cwd "$DSTREPO" >/dev/null 2>&1
[ -f "$NEWJSONL" ] && ok "g2 re-anclaje: el .jsonl aparece en el slug NUEVO" || bad "g2 re-anclaje: no se creó el jsonl nuevo"
uniqcwd="$(grep -o '"cwd":"[^"]*"' "$NEWJSONL" | sort -u)"
[ "$uniqcwd" = "\"cwd\":\"$DSTREAL\"" ] \
  && ok "g2 re-anclaje: cwd reescrito UNIFORME a destino ($uniqcwd)" \
  || bad "g2 re-anclaje: cwd no uniforme/incorrecto: $uniqcwd"

# ── g3: NO-TAIL / barrido QUIRÚRGICO — exactamente 1 jsonl del id; slug compartido intacto ──
[ ! -f "$PROJ/$OLD_SLUG/$ID.jsonl" ] && ok "g3 no-tail: el jsonl viejo fue removido del slug compartido" || bad "g3 no-tail: quedó residuo en el slug viejo"
{ [ -L "$PROJ/$OLD_SLUG/memory" ] && [ -e "$PROJ/$OLD_SLUG/memory" ] && [ -s "$PROJ/$OLD_SLUG/otra-sesion-viva.jsonl" ]; } \
  && ok "g3 no-tail: las OTRAS sesiones y el 'memory' del slug compartido quedan intactos" \
  || bad "g3 no-tail: el move se llevó algo ajeno del slug compartido"

# (el target y el nombre en masters.json, el alias, el depósito de lo sensible y el respaldo previo los hace
#  reubicar-master.sh: se miden en la mudanza completa, sección (e2e).)

# ── g9: COLISIÓN — el motor ABORTA si el destino ya tiene el id (no pisa) ──
#        La copia del ORIGEN es la viva (timestamp más reciente): es la que el motor escoge mover.
COLID="cafe0000-0000-0000-0000-000000000009"
printf '{"type":"user","cwd":"%s","timestamp":"2026-09-01T00:00:00.000Z"}\n' "$SRCREPO" > "$PROJ/$OLD_SLUG/$COLID.jsonl"
printf '{"type":"user","cwd":"%s","timestamp":"2026-01-01T00:00:00.000Z"}\n' "$DSTREPO" > "$PROJ/$NEW_SLUG/$COLID.jsonl"
antes="$(cat "$PROJ/$OLD_SLUG/$COLID.jsonl" "$PROJ/$NEW_SLUG/$COLID.jsonl")"
RUNMOVE "$COLID" --to-cwd "$DSTREPO" >/dev/null 2>&1; rc=$?
{ [ "$rc" -ne 0 ] && [ "$(cat "$PROJ/$OLD_SLUG/$COLID.jsonl" "$PROJ/$NEW_SLUG/$COLID.jsonl")" = "$antes" ]; } \
  && ok "g9 colisión: si el destino ya tiene el id, no pisa ninguna de las dos copias" \
  || bad "g9 colisión: movió o pisó una copia (rc=$rc)"

# ── g13: SIDECAR (H1) — subagents/tool-results/workflows viajan CON el .jsonl, en un sandbox aislado
#         del session-move.js real (no solo dentro del e2e completo, más abajo). Un master real puede
#         acumular cientos de transcripts de subagente (cientos de MB), citados muchas veces desde su propio transcript.
SCID="ee550000-0000-0000-0000-000000000013"
printf '{"type":"user","cwd":"%s"}\n' "$SRCREPO" > "$PROJ/$OLD_SLUG/$SCID.jsonl"
mkdir -p "$PROJ/$OLD_SLUG/$SCID/subagents" "$PROJ/$OLD_SLUG/$SCID/tool-results" "$PROJ/$OLD_SLUG/$SCID/workflows"
echo '{"agent":1}' > "$PROJ/$OLD_SLUG/$SCID/subagents/agent-1.jsonl"
echo '{"meta":1}'  > "$PROJ/$OLD_SLUG/$SCID/subagents/agent-1.meta.json"
echo '{"tr":1}'    > "$PROJ/$OLD_SLUG/$SCID/tool-results/tr1.json"
echo '{"wf":1}'    > "$PROJ/$OLD_SLUG/$SCID/workflows/wf1.json"
RUNMOVE "$SCID" --to-cwd "$DSTREPO" >/dev/null 2>&1
{ [ -f "$PROJ/$NEW_SLUG/$SCID/subagents/agent-1.jsonl" ] && [ -f "$PROJ/$NEW_SLUG/$SCID/subagents/agent-1.meta.json" ] \
    && [ -f "$PROJ/$NEW_SLUG/$SCID/tool-results/tr1.json" ] && [ -f "$PROJ/$NEW_SLUG/$SCID/workflows/wf1.json" ] \
    && [ ! -e "$PROJ/$OLD_SLUG/$SCID" ]; } \
  && ok "g13 sidecar: subagents/tool-results/workflows viajan íntegros al slug NUEVO (origen barrido)" \
  || bad "g13 sidecar: el sidecar quedó huérfano en el slug viejo, o no llegó completo al nuevo"
# el no-op VERIFICADO: sin sidecar de origen, el move reporta moved:false (no silencio, no falla)
SCID2="ee550000-0000-0000-0000-000000000014"
printf '{"type":"user","cwd":"%s"}\n' "$SRCREPO" > "$PROJ/$OLD_SLUG/$SCID2.jsonl"
out13="$(RUNMOVE "$SCID2" --to-cwd "$DSTREPO" 2>&1)"
printf '%s' "$out13" | grep -q '"sidecar":{"moved":false' \
  && ok "g13 sidecar: sin sidecar de origen, el move reporta 'moved:false' (no-op VERIFICADO, no silencio)" \
  || bad "g13 sidecar: no reportó el no-op del sidecar: $out13"
# el destino ya trae un sidecar de ese id: aborta ANTES de mover, no con el transcript ya del otro lado
SCID3="ee550000-0000-0000-0000-000000000015"
printf '{"type":"user","cwd":"%s"}\n' "$SRCREPO" > "$PROJ/$OLD_SLUG/$SCID3.jsonl"
mkdir -p "$PROJ/$OLD_SLUG/$SCID3" "$PROJ/$NEW_SLUG/$SCID3"; echo mio > "$PROJ/$OLD_SLUG/$SCID3/a"; echo ajeno > "$PROJ/$NEW_SLUG/$SCID3/a"
RUNMOVE "$SCID3" --to-cwd "$DSTREPO" >/dev/null 2>&1; rc=$?
{ [ "$rc" -ne 0 ] && [ -f "$PROJ/$OLD_SLUG/$SCID3.jsonl" ] && [ ! -e "$PROJ/$NEW_SLUG/$SCID3.jsonl" ] \
    && [ "$(cat "$PROJ/$OLD_SLUG/$SCID3/a" "$PROJ/$NEW_SLUG/$SCID3/a" | tr '\n' ,)" = "mio,ajeno," ]; } \
  && ok "g13 sidecar: si el destino ya tiene uno, no se mueve nada (ni transcript ni sidecar)" \
  || bad "g13 sidecar: el choque de sidecar dejó la mudanza a medias (rc=$rc)"
# (el grep del comentario 'no hay más artefactos que mover' se retiró: la HONESTIDAD del no-op ya la mide
#  el behavioral de arriba —el move REPORTA "sidecar moved:false", no silencio— que es el efecto observable.)

rm -rf "$RMFIX"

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

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (r2) maquinaria de sesiones: timestamp de PRIMER NIVEL, rutas de Windows y orden del desempate en la doc =="
R2LIB="$BINRM/session-lib.js"
R2SK="$SCRIPT_DIR/skills/reubicar-master/SKILL.md"      # PROSA (lo que el skill AFIRMA)
R2FIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-r2.XXXXXX")"
R2HOME="$R2FIX/home"
R2PROJ="$R2HOME/.claude/projects"
mkdir -p "$R2PROJ/-slug-muerto" "$R2PROJ/-slug-vivo"

# ── r2-1: el `timestamp` se lee por CAMPO de primer nivel, no por regex sobre el texto crudo. Un
#          `toolUseResult` que embebe la respuesta de una API trae SU propio timestamp (de servidor):
#          contarlo como actividad de la sesión hacía que la copia MUERTA le ganara a la VIVA en el
#          desempate de findSession — y contaminaba igual el freshness gate de session-import.
R2ANID='{"type":"user","toolUseResult":{"timestamp":"2099-12-31T23:59:59.000Z"},"timestamp":"2026-01-01T00:00:01.000Z"}'
R2TLS() { node -e 'process.stdout.write(String(require(process.argv[1]).topLevelString(process.argv[2],"timestamp")))' "$R2LIB" "$1"; }
[ "$(R2TLS "$R2ANID")" = "2026-01-01T00:00:01.000Z" ] \
  && ok "r2-1 timestamp: topLevelString lee el campo de PRIMER NIVEL, no el anidado del toolUseResult" \
  || bad "r2-1 timestamp: el timestamp anidado contamina la lectura de primer nivel"
[ "$(R2TLS '{"a":{"timestamp":"2099-01-01T00:00:00.000Z"}}')" = "null" ] \
  && ok "r2-1 timestamp: sin timestamp de primer nivel devuelve null (no hereda el del sub-objeto)" \
  || bad "r2-1 timestamp: devolvió un timestamp que no era de primer nivel"
# la última línea TRUNCADA de una sesión viva sí conserva su timestamp de primer nivel
[ "$(R2TLS '{"type":"user","timestamp":"2026-03-03T00:00:00.000Z","message":{"role":"assist')" = "2026-03-03T00:00:00.000Z" ] \
  && ok "r2-1 timestamp: la última línea TRUNCADA conserva su timestamp de primer nivel" \
  || bad "r2-1 timestamp: una línea truncada pierde su timestamp"
# y el efecto de punta a punta: findSession elige la copia VIVA, no la muerta con el anidado de 2099
R2ID="dd440000-0000-0000-0000-000000000001"
# (el ajeno, antes y después del propio en el renglón)
printf '{"type":"user","timestamp":"2026-01-01T00:00:00.000Z","cwd":"/x","toolUseResult":{"timestamp":"2099-12-31T23:59:59.000Z"}}\n%s\n' "$R2ANID" \
  > "$R2PROJ/-slug-muerto/$R2ID.jsonl"
printf '{"type":"user","timestamp":"2026-09-09T14:05:00.000Z","cwd":"/y"}\n' > "$R2PROJ/-slug-vivo/$R2ID.jsonl"
[ "$(HOME="$R2HOME" node -e 'process.stdout.write(require(process.argv[1]).findSession(process.argv[2]).slug)' "$R2LIB" "$R2ID")" = "-slug-vivo" ] \
  && ok "r2-1 findSession: elige la copia VIVA aunque la muerta traiga un timestamp anidado de 2099" \
  || bad "r2-1 findSession: eligió la copia MUERTA (un timestamp ajeno le ganó a la actividad real)"

# ── r2-2: Windows. La traducción win32 (/c/, /cygdrive/c/, /mnt/c/ → C:\..) es PURA (win32DriveTranslate,
#          sin fs ni platform) → se EJERCITA con entrada real→salida esperada en el host POSIX, cubriendo
#          las tres formas Y que una ruta POSIX legítima se deja intacta (2ª dirección). Un regex que
#          pierda /mnt/ (el fix WSL) o /cygdrive/ rompe su fila; antes solo se grepeaba el texto del regex.
R2W2() { node -e 'process.stdout.write(require(process.argv[1]).win32DriveTranslate(process.argv[2]))' "$R2LIB" "$1"; }
[ "$(R2W2 '/c/Users/x')" = 'C:\Users\x' ]   && ok "r2-2 win: /c/Users/x → C:\\Users\\x"            || bad "r2-2 win: /c/ no traduce a la forma nativa"
[ "$(R2W2 '/cygdrive/c/x')" = 'C:\x' ]      && ok "r2-2 win: /cygdrive/c/x → C:\\x"                || bad "r2-2 win: /cygdrive/ no traduce"
[ "$(R2W2 '/mnt/c/x')" = 'C:\x' ]           && ok "r2-2 win: /mnt/c/x → C:\\x (interop WSL)"       || bad "r2-2 win: /mnt/ (WSL) no traduce — el fix se perdió"
[ "$(R2W2 '/home/u/p')" = '/home/u/p' ]     && ok "r2-2 win: una ruta POSIX legítima queda intacta" || bad "r2-2 win: mangeó una ruta POSIX que no debía tocar"
# (los impl-greps Windows-Git-Bash de _real()/_slug() —cd+pwd -P vs node, forma nativa vs POSIX— se
#  RETIRARON: su fallo solo se manifiesta en Git Bash/Windows, no ejecutable en el host CI → Checklist QA.)

# ── r3-1: ANCLA POR SÍMBOLO (no por frase) — el tie-break de findSession ya driftó DOS veces (vuelta 2
#          y vuelta 3) porque cada anchor anterior ataba UNA frase concreta a mano. Este extrae el orden
#          REAL de campos de `matches.sort()` en session-lib.js (introspección del cuerpo de la función,
#          no una copia pegada) y lo compara contra TODAS las menciones del tie-break en el SKILL — cierra
#          la CLASE (cualquier reordenamiento futuro de matches.sort revienta esto sin que nadie tenga que
#          acordarse de actualizar una lista de frases).
R3OUT="$(node -e '
const fs = require("fs");
const libPath = process.argv[1], skillPath = process.argv[2];
const src = fs.readFileSync(libPath, "utf8");
const m = src.match(/matches\.sort\(\(a,\s*b\)\s*=>\s*([\s\S]*?)\);/);
if (!m) { console.log("FAIL:no-sort-found"); process.exit(0); }
const body = m[1];
const canon = { ts: "ts", bytes: "bytes", mtimeMs: "mtime", slug: "slug" };
const fre = /\b[ab]\.(ts|bytes|mtimeMs|slug)\b/g;
const real = []; let mm;
while ((mm = fre.exec(body))) { const f = canon[mm[1]]; if (real[real.length-1] !== f) real.push(f); }
const realOrder = real.join(",");
const txt = fs.readFileSync(skillPath, "utf8");
const cre = /(?:\bts\b|timestamp[^→\n]{0,40})\s*→\s*bytes\s*→\s*mtime\w*(?:\s*→\s*slug)?/g;
const claims = []; let cm;
while ((cm = cre.exec(txt))) claims.push(cm[0]);
if (claims.length < 4) { console.log("FAIL:pocas-menciones:" + claims.length); process.exit(0); }
let bad = 0; const details = [];
for (const claim of claims) {
  const seq = [];
  const tre = /\b(ts|timestamp|bytes|mtime\w*|slug)\b/g;
  let tm;
  while ((tm = tre.exec(claim))) {
    let f = tm[1];
    if (f === "timestamp") f = "ts";
    if (/^mtime/.test(f)) f = "mtime";
    if (seq[seq.length-1] !== f) seq.push(f);
  }
  const claimOrder = seq.join(",");
  if (!realOrder.startsWith(claimOrder)) { bad++; details.push(claimOrder + " vs " + realOrder); }
}
if (bad > 0) { console.log("FAIL:" + bad + ":" + details.join(";")); process.exit(0); }
console.log("OK:" + realOrder + ":" + claims.length);
' "$BINRM/session-lib.js" "$R2SK")"
case "$R3OUT" in
  OK:*)
    r3order="$(printf '%s' "$R3OUT" | cut -d: -f2)"; r3n="$(printf '%s' "$R3OUT" | cut -d: -f3)"
    ok "r3-1 ancla-símbolo: las $r3n menciones del tie-break en el SKILL coinciden con el orden REAL ($r3order) extraído de matches.sort()"
    ;;
  *) bad "r3-1 ancla-símbolo: el SKILL diverge del orden real de matches.sort() ($R3OUT)" ;;
esac

rm -rf "$R2FIX"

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

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (h) limpiar-residuo: barre por EDAD (nunca por cantidad) solo patrones RECONOCIDOS, fail-open =="
# Un respaldo existe para recuperar un desastre: se poda por EDAD, nunca "los primeros N", y solo lo que casa con un patrón conocido.
HRESIDUO="$HOOKS/limpiar.sh"
HHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-hresiduo.XXXXXX")"; HTMP="$(mktemp -d "${TMPDIR:-/tmp}/brain-hresiduo-tmp.XXXXXX")"
HRB="$HHOME/.claude/reubicar-backups"; HBR="$HHOME/.claude/memory/.barrer-ramas"; mkdir -p "$HRB" "$HBR"
_old() { touch -t "$(date -v-"${1}"d +%Y%m%d%H%M 2>/dev/null || date -d "-${1} days" +%Y%m%d%H%M)" "$2"; }
h_corre() { CLAUDE_CONFIG_DIR="$HHOME/.claude" TMPDIR="$HTMP" bash "$HRESIDUO" residuo "$@" 2>&1; }
# viejos de cada clase (pasados de SU umbral: 90, 60 y 7 días) …
HVIEJOS="$HRB/a.1.pre-reubicar.jsonl $HRB/a.2.t2 $HBR/11.log $HBR/11.worktrees.log $HBR/11.merge $HBR/11 $HTMP/acg-mrdest-vieja"
# … lo que se queda: los mismos patrones dentro del umbral, y lo ajeno aunque sea viejísimo
HQUEDAN="$HRB/b.1.pre-reubicar.jsonl $HRB/b.2.t2 $HBR/22.log $HBR/22 $HTMP/acg-mrdest-nueva $HRB/README.md $HBR/notas.md $HTMP/otro-archivo"
h_monta() { local f; for f in $HVIEJOS $HQUEDAN; do case "$f" in *.t2) mkdir -p "$f"; : > "$f/x" ;; *) : > "$f" ;; esac; done
  _old 100 "$HRB/a.1.pre-reubicar.jsonl"; _old 100 "$HRB/a.2.t2"; for f in "$HBR"/11*; do _old 70 "$f"; done; _old 10 "$HTMP/acg-mrdest-vieja"
  _old 80 "$HRB/b.1.pre-reubicar.jsonl"; _old 80 "$HRB/b.2.t2"; _old 50 "$HBR/22.log"; _old 50 "$HBR/22"; _old 5 "$HTMP/acg-mrdest-nueva"
  for f in "$HRB/README.md" "$HBR/notas.md" "$HTMP/otro-archivo"; do _old 400 "$f"; done; }
h_faltan() { local f; for f in "$@"; do [ -e "$f" ] || printf ' %s' "${f##*/}"; done; }
h_monta; o="$(h_corre --dry-run)"; r=""; for f in $HVIEJOS; do printf '%s' "$o" | grep -qF "borraría $f " || r="$r ${f##*/}"; done
{ [ -z "$r" ] && [ -z "$(h_faltan $HVIEJOS $HQUEDAN)" ] && printf '%s' "$o" | grep -q ': 7 elemento(s)'; } \
  && ok "h: --dry-run lista los 7 viejos y no borra nada" || bad "h: --dry-run borró algo o no listó lo viejo: sin listar[$r] borrado[$(h_faltan $HVIEJOS $HQUEDAN)]"
o="$(h_corre)"; r=""; for f in $HVIEJOS; do [ -e "$f" ] && r="$r ${f##*/}"; done
{ [ -z "$r" ] && printf '%s' "$o" | grep -q ': 7 elemento(s)'; } \
  && ok "h: barre lo que pasó su umbral en cada clase y dice cuánto" || bad "h: dejó residuo viejo[$r] o contó mal: $(printf '%s' "$o" | tail -1)"
[ -z "$(h_faltan $HQUEDAN)" ] && ok "h: lo que no llega a su umbral y lo ajeno, por viejo que sea, se queda" || bad "h: borró lo que debía quedarse:$(h_faltan $HQUEDAN)"
h_monta; h_corre --dias-backups=200 --dias-logs=75 --dias-tmp=20 >/dev/null; r="$(h_faltan $HVIEJOS)"; h_corre --dias-backups=70 >/dev/null
{ [ -z "$r" ] && [ ! -e "$HRB/b.1.pre-reubicar.jsonl" ] && [ -e "$HBR/22.log" ]; } && ok "h: cada umbral se sube y se baja con su bandera" || bad "h: las banderas de umbral no gobiernan el barrido (borrados de más:[$r])"
h_monta; h_corre --flag-inventado >/dev/null; rc=$?
{ [ "$rc" -ne 0 ] && [ -z "$(h_faltan $HVIEJOS)" ]; } && ok "h: con una opción desconocida sale con error y no borra" || bad "h: una opción desconocida no lo detuvo (rc=$rc)"
rm -rf "$HHOME" "$HTMP"

# ── cerrar-slice: el estado real del CI gobierna el merge, con y sin banderas ──
# Quien integra un slice nunca mete a develop algo con el CI en rojo, y sí integra lo que está en verde. Se mira si
# el script llega a armar el comando de merge (--dry-run), con el foro falso respondiendo cada estado.
echo ""
echo "== cerrar-slice: el estado real del CI gobierna el merge (gh y glab, con y sin banderas) =="
CS="$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh"
{
  CSBIN="$FAKEHOME/csbin"; mkdir -p "$CSBIN"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$CSBIN/gitleaks"; chmod +x "$CSBIN/gitleaks"   # gitleaks limpio (determinista; si no, escanea los commits REALES del repo del cwd y aborta)
  # El veredicto de CI ya NO se mockea por env (MEDIO mock-env 2026-10-22, se quitó CLAUDE_CERRAR_SLICE_CI_MOCK):
  # un gh FALSO por PATH responde el baseRefName=develop (base-check) Y los `pr checks` según el estado deseado,
  # que _cs escribe en un archivo que SOLO el gh FALSO lee (producción no lee ninguna env de mock).
  cat > "$CSBIN/gh" <<'GHCI'
#!/usr/bin/env bash
case "$*" in
  *baseRefName*) echo develop; exit 0 ;;                         # base-check → develop
  *checks*--json*)                                              # veredicto de CI por estado
    case "$(cat "$CSCI_STATE" 2>/dev/null)" in
      VERDE)     echo '[{"bucket":"pass"}]' ;;
      SINCI)     echo '[]' ;;
      ROJO)      echo '[{"bucket":"pass"},{"bucket":"fail"}]' ;;
      CANCELADO) echo '[{"bucket":"pass"},{"bucket":"cancel"}]' ;;
      PENDIENTE) echo '[{"bucket":"pending"}]' ;;
      *)         echo boom >&2; exit 2 ;;                        # INDET: salida NO-JSON
    esac; exit 0 ;;
  *checks*) echo 'fallo de red al consultar el CI' >&2; exit 2 ;; # fallback no-json SIN la frase "no checks" → INDET
  *) exit 0 ;;
esac
GHCI
  cat > "$CSBIN/glab" <<'GLCI'
#!/usr/bin/env bash
# `mr view -F json`: la base y el pipeline salen del mismo objeto. INDET = un estado que el script no conoce.
# CAIDA y BASURA: contesta la base y, al preguntar por el CI (2ª consulta), se cae o devuelve algo que no es JSON.
n=$(( $(cat "$CSCI_STATE.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CSCI_STATE.n"
case "$n:$(cat "$CSCI_STATE" 2>/dev/null)" in 1:*) ;; *:CAIDA) exit 3 ;; *:BASURA) echo 'no soy json'; exit 0 ;; esac
case "$(cat "$CSCI_STATE" 2>/dev/null)" in
  VERDE) p='{"status":"success"}' ;; SINCI) p=null ;; ROJO) p='{"status":"failed"}' ;; CANCELADO) p='{"status":"canceled"}' ;;
  PENDIENTE) p='{"status":"running"}' ;; *) p='{"status":"raro"}' ;;
esac
printf '{"source_branch":"feat/x","target_branch":"develop","pipeline":%s}\n' "$p"
GLCI
  chmod +x "$CSBIN/gh" "$CSBIN/glab"
  CSST="$FAKEHOME/csci-state"
  _csmsg='Afina el wait-ci para decidir por el estado real del CI del MR. Rama: fix/x MR: !999'
  # HERMETICIDAD (claudio 2026-10-22): corre en un TOY REPO en feat/x, no en el repo de la suite (en CI es un
  # checkout DETACHED → la rama actual es 'HEAD' y el gitleaks gate aborta). feat/x (no base) → ${base}..HEAD.
  CSWTOY="$(mktemp -d "${TMPDIR:-/tmp}/cswtoy.XXXXXX")"
  ( git init -q --bare "$CSWTOY/o.git"; git init -q "$CSWTOY/r"; cd "$CSWTOY/r"
    git config user.email t@t; git config user.name t
    git checkout -q -b develop; printf 'b\n' > b.txt; git add b.txt; git commit -qm b
    git remote add origin "$CSWTOY/o.git"; git push -q origin develop
    git checkout -q -b feat/x; printf 'x\n' > x.md; git add x.md; git commit -qm x ) >/dev/null 2>&1   # solo documentación: no pide revisión
  _cs() { local v="$1" f="$2"; shift 2   # estado · forge · banderas → el comando de merge que arma (vacío si aborta)
    printf '%s' "$v" > "$CSST"; rm -f "$CSST.n"
    ( cd "$CSWTOY/r" && CSCI_STATE="$CSST" CERRAR_SLICE_CI_TIMEOUT=0 PATH="$CSBIN:$PATH" \
        bash "$CS" --id 999 --forge "$f" --branch feat/x --message "$_csmsg" --dry-run "$@" 2>"$CSST.err" ) | tr -s '[:space:]' ' '; }
  for _fo in gh glab; do
    for _fl in '' --wait-ci --auto-merge; do
      for v in VERDE SINCI ROJO CANCELADO INDET PENDIENTE; do
        case "$v:$_fl" in VERDE:*|SINCI:*|PENDIENTE:--auto-merge) _esp=mergea ;; *) _esp=aborta ;; esac
        # shellcheck disable=SC2086
        case "$(_cs "$v" "$_fo" $_fl)" in *" merge 999 "*) _got=mergea ;; *) _got=aborta ;; esac
        if [ "$_got" = "$_esp" ]; then ok "cerrar-slice ($_fo) CI $v, ${_fl:-sin bandera} → $_esp"
        else bad "cerrar-slice ($_fo) CI $v, ${_fl:-sin bandera}: $_got y debía ser $_esp; $(tail -1 "$CSST.err")"; fi
      done
    done
    # pendiente sin bandera: quien integra se entera de las dos salidas que tiene
    _cs PENDIENTE "$_fo" >/dev/null
    if grep -q -- '--wait-ci' "$CSST.err" && grep -q -- '--auto-merge' "$CSST.err"; then ok "cerrar-slice ($_fo) CI PENDIENTE sin bandera → dice que uses --wait-ci o --auto-merge"
    else bad "cerrar-slice ($_fo) CI PENDIENTE sin bandera: no dice qué hacer; got: $(tail -1 "$CSST.err")"; fi
  done
  for v in CAIDA BASURA; do
    o="$(_cs "$v" glab)"
    if [ -z "$o" ] && grep -q 'no pude determinar el estado del CI' "$CSST.err"; then ok "cerrar-slice (glab) $v al consultar el CI → no mergea a ciegas"
    else bad "cerrar-slice (glab) $v al consultar el CI: no se detuvo por eso; got: $o $(tail -1 "$CSST.err")"; fi
  done
  case "$(_cs PENDIENTE gh --auto-merge) " in *" --auto "*) ok "cerrar-slice (gh) CI PENDIENTE con --auto-merge → encolado, no inmediato" ;; *) bad "cerrar-slice (gh) CI PENDIENTE con --auto-merge: no encola" ;; esac
  case "$(_cs PENDIENTE glab --auto-merge) " in *" --auto-merge "*) ok "cerrar-slice (glab) CI PENDIENTE con --auto-merge → encolado, no inmediato" ;; *) bad "cerrar-slice (glab) CI PENDIENTE con --auto-merge: no encola" ;; esac
  rm -rf "$CSWTOY"
}

# ─────────────────────────────────────────────────────────────────────────────
echo "== (dm) coordinar-claudes/despertar-master.sh: resuelve desde TRANSCRIPTS (newest-per-name · viva→no-relanza · cwd real) =="
# Contrato por EFECTO: la skill NO confía en masters.json; resuelve nombre/cwd/vida del transcript, el MÁS
# reciente por nombre gana, y una sesión viva NO se relanza. Un impl que (a) tomara el transcript viejo, o
# (b) relanzara una sesión fresca, FALLA estos asserts. 'screen' se stubea para capturar si hubo lanzamiento.
DM="$SCRIPT_DIR/skills/coordinar-claudes/despertar-master.sh"
{
  DMROOT="$(mktemp -d)"
  PROJ="$DMROOT/projects"; mkdir -p "$PROJ/slug-a" "$PROJ/slug-b" "$PROJ/slug-c" "$DMROOT/repoC" "$DMROOT/bin"
  # foo-master VIEJO (cwd repoA) y su duplicado " (2)" MÁS NUEVO (cwd repoB, fresco=viva) → debe ganar repoB.
  printf '{"cwd":"%s","customTitle":"foo-master"}\n'     "$DMROOT/repoA" > "$PROJ/slug-a/aaa.jsonl"
  printf '{"cwd":"%s","customTitle":"foo-master (2)"}\n' "$DMROOT/repoB" > "$PROJ/slug-b/bbb.jsonl"
  # bar-master VIEJO (idle, cwd repoC existe) → debe intentar relanzar.
  printf '{"cwd":"%s","customTitle":"bar-master"}\n'     "$DMROOT/repoC" > "$PROJ/slug-c/ccc.jsonl"
  touch -t 202001010000 "$PROJ/slug-a/aaa.jsonl" "$PROJ/slug-c/ccc.jsonl"   # viejos (portable GNU/BSD)
  # bbb queda con mtime = ahora (fresco) → newest-per-name + viva.
  SCREENLOG="$DMROOT/screen.log"; SESSF="$DMROOT/sessions"; : > "$SCREENLOG"; : > "$SESSF"
  # stub de screen CON ESTADO: `-dmS NAME` registra NAME como sesión viva; `-ls` las lista en el formato
  # que parsea _screen_nombres (`\t<pid>.<name>\t…`) → permite probar que un 2º lanzamiento ve la 1ª viva.
  cat > "$DMROOT/bin/screen" <<SH
#!/usr/bin/env bash
case "\$1" in
  -ls) [ -s "$SESSF" ] && while IFS= read -r n; do printf '\t12345.%s\t(Detached)\n' "\$n"; done < "$SESSF"; exit 1 ;;
  -dmS) echo "SCREEN \$*" >> "$SCREENLOG"; printf '%s\n' "\$2" >> "$SESSF" ;;
  *) echo "SCREEN \$*" >> "$SCREENLOG"
     case "\$* \${SCREEN_TERCO:-}" in *"-X quit ") grep -vxF "\$2" "$SESSF" > "$SESSF.n"; mv "$SESSF.n" "$SESSF" ;; esac ;;
esac
SH
  chmod +x "$DMROOT/bin/screen"
  # DESPERTAR_ESPERA_S=0 (R6, auditoría 2026-10-23, claudio): sin él, un `_dm … --mensaje` (que NO pasa
  # --no-esperar) espera el default de ~240s a que la sesión relanzada "viva" → la suite tardaba de más. El
  # relanzamiento (lo que el test comprueba) ocurre igual; solo se omite la espera de aliveness.
  _dm() { PATH="$DMROOT/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=0 bash "$DM" "$@" 2>&1; }

  L="$(_dm --lista)"
  # newest-per-name: UNA fila foo-master, con el cwd del duplicado NUEVO (repoB), NO el viejo (repoA).
  nfoo=$(printf '%s\n' "$L" | grep -c '^foo-master ')
  if [ "$nfoo" = 1 ] && printf '%s' "$L" | grep -q "foo-master .*$DMROOT/repoB" \
     && ! printf '%s' "$L" | grep -q "$DMROOT/repoA"; then
    ok "despertar-master --lista: newest-per-name gana (foo-master → repoB del dup, no repoA viejo)"
  else bad "despertar-master --lista: no resolvió al transcript MÁS reciente por nombre (got: $(printf '%s' "$L" | grep foo-master))"; fi
  # estado: foo-master (fresco) = viva ; bar-master (viejo) = idle.
  { printf '%s' "$L" | grep -q 'foo-master .*viva' && printf '%s' "$L" | grep -q 'bar-master .*idle'; } \
    && ok "despertar-master --lista: estado por mtime (fresco=viva, viejo=idle)" \
    || bad "despertar-master --lista: estado de vida mal derivado del mtime"

  # viva → NO relanza: foo-master fresco reporta VIVA y NO invoca screen.
  Vfoo="$(_dm foo-master)"
  if printf '%s' "$Vfoo" | grep -qi 'VIVA' && ! grep -q 'foo-master' "$SCREENLOG"; then
    ok "despertar-master: sesión VIVA no se relanza (reporta viva, screen NO invocado)"
  else bad "despertar-master: relanzó (o no detectó) una sesión viva — screen.log: $(cat "$SCREENLOG")"; fi

  # idle → relanza: bar-master viejo invoca screen con su id (ccc) y resume.
  : > "$SCREENLOG"
  Bbar="$(_dm bar-master --no-esperar)"
  if grep -q 'bar-master' "$SCREENLOG" && grep -q 'ccc' "$SCREENLOG"; then
    ok "despertar-master: sesión IDLE se relanza (screen -dmS bar-master … --resume ccc)"
  else bad "despertar-master: NO relanzó una sesión idle — screen.log: $(cat "$SCREENLOG")"; fi

  # sesión de FONDO: un master con mtime VIEJO (idle por mtime) pero con un proceso de fondo vivo cuyo
  # ejecutable es el binario VERSIONADO (…/versions/<x.y.z>/…, basename ≠ claude) con --resume <id> →
  # _pids_master lo detecta → --lista lo da VIVA y despertar NO relanza. `ps` se stubea; otro id no se toca.
  mkdir -p "$PROJ/slug-bg"
  printf '{"cwd":"%s","customTitle":"bg-master"}\n' "$DMROOT/repoC" > "$PROJ/slug-bg/bg.jsonl"
  touch -t 202001010000 "$PROJ/slug-bg/bg.jsonl"   # viejo → idle por mtime (la señal de vida es el proceso)
  PSBIN="$DMROOT/binps"; mkdir -p "$PSBIN"
  cat > "$PSBIN/ps" <<'PSS'
#!/usr/bin/env bash
printf '%s\n' "55501 /Users/u/.local/state/claude/versions/2.0.14/bin/node --resume bg --remote-control bg-master"
PSS
  chmod +x "$PSBIN/ps"
  _dmbg() { PATH="$PSBIN:$DMROOT/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=0 bash "$DM" "$@" 2>&1; }
  : > "$SCREENLOG"
  Lbg="$(_dmbg --lista)"
  printf '%s' "$Lbg" | grep -q 'bg-master .*viva' \
    && ok "despertar-master: sesión de FONDO (ejecutable versionado + --resume) → VIVA aunque el mtime sea viejo" \
    || bad "despertar-master: no detectó la sesión de fondo; got: $(printf '%s' "$Lbg" | grep bg-master)"
  Vbg="$(_dmbg bg-master)"
  { printf '%s' "$Vbg" | grep -qi 'VIVA' && ! grep -q 'bg-master' "$SCREENLOG"; } \
    && ok "despertar-master: sesión de fondo VIVA no se relanza (screen NO invocado)" \
    || bad "despertar-master: relanzó una sesión de fondo viva — screen.log: $(cat "$SCREENLOG")"

  # --mensaje: el prompt inicial va DESPUÉS de '--' (fin de opciones) → un mensaje que EMPIEZA con '-'
  # (lista markdown "- x", "--- Reporte ---") no se parsea como flag de claude (MEDIO auditoría 2026-10-22).
  : > "$SCREENLOG"; : > "$SESSF"   # bar-master vuelve a idle (sin señal de screen) para que relance
  printf -- '--- Reporte ---\nhola' > "$DMROOT/msg.txt"
  PATH="$DMROOT/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=0 \
    bash "$DM" bar-master --mensaje "$DMROOT/msg.txt" >/dev/null 2>&1
  grep -q "dmS bar-master .*--resume ccc -- .*--- Reporte ---.*hola" "$SCREENLOG" \
    && ok "despertar-master --mensaje: el archivo entra como primer mensaje, tras '--' (aunque empiece con '-')" \
    || bad "despertar-master --mensaje: no entregó el mensaje tras '--' — screen.log: $(cat "$SCREENLOG")"

  # respaldo + Remote Control con nombre. Un master SIN transcript local pero con respaldo (<id>.jsonl.gz +
  # <id>.meta.json en $CLAUDE_SESSIONS_DRIVE) se restaura a projects/<originSlug>/<id>.jsonl y se despierta;
  # al cargar, se conecta a Remote Control con `/remote-control <nombre>` DENTRO de la sesión (el flag de
  # arranque la publica con el título automático). El stub de screen pinta una TUI lista y la URL.
  RESP="$DMROOT/respaldos"; mkdir -p "$RESP" "$DMROOT/binrc"
  printf '{"cwd":"%s","customTitle":"resp-master"}\n' "$DMROOT/repoC" | gzip -c > "$RESP/rrr.jsonl.gz"
  touch -t 202001010000 "$RESP/rrr.jsonl.gz"   # respaldo viejo: el transcript restaurado conserva su fecha (idle)
  printf '{"id":"rrr","label":"resp-master","originCwd":"%s","originSlug":"slug-r","lastActivity":1}\n' "$DMROOT/repoC" > "$RESP/rrr.meta.json"
  RCLOG="$DMROOT/rc.log"; : > "$RCLOG"
  cat > "$DMROOT/binrc/screen" <<SH
#!/usr/bin/env bash
case "\$1" in
  -ls) exit 1 ;;
  -dmS) echo "LANZA \$*" >> "$RCLOG" ;;
  *) case "\$*" in
       *hardcopy*) f="\${@: -1}"; printf '  auto mode on (shift+tab to cycle)\n  https://claude.ai/code/session_PRUEBA\n' > "\$f" ;;
       *stuff*) echo "TECLEA \$*" >> "$RCLOG" ;;
     esac ;;
esac
SH
  chmod +x "$DMROOT/binrc/screen"
  Rr="$(PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=20 \
        bash "$DM" resp-master 2>&1)"
  { [ -f "$PROJ/slug-r/rrr.jsonl" ] && grep -q 'LANZA .*resp-master.*--resume rrr' "$RCLOG"; } \
    && ok "despertar-master: master solo en respaldo → restaura su transcript y lo despierta (--resume rrr)" \
    || bad "despertar-master: no restauró ni despertó al master del respaldo — $(cat "$RCLOG")"
  { grep -q 'TECLEA .*resp-master.*stuff /remote-control resp-master' "$RCLOG" && ! grep -q 'LANZA .*--remote-control' "$RCLOG" \
    && printf '%s' "$Rr" | grep -q 'session_PRUEBA'; } \
    && ok "despertar-master: se conecta a Remote Control con /remote-control <nombre> dentro de la sesión, no con el flag de arranque" \
    || bad "despertar-master: no conectó Remote Control con su nombre — $(cat "$RCLOG")"
  # por ID: una sesión SIN título de master se despierta por su id, sin depender del nombre.
  IDS="0123abcd-0000-4000-8000-000000000001"; mkdir -p "$PROJ/slug-id"
  printf '{"cwd":"%s"}\n' "$DMROOT/repoC" > "$PROJ/slug-id/$IDS.jsonl"; touch -t 202001010000 "$PROJ/slug-id/$IDS.jsonl"
  : > "$RCLOG"
  PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" DESPERTAR_ESPERA_S=20 bash "$DM" "$IDS" >/dev/null 2>&1
  grep -q "LANZA .*--resume $IDS" "$RCLOG" \
    && ok "despertar-master: por ID despierta una sesión sin título de master" \
    || bad "despertar-master: no despertó la sesión por su id — $(cat "$RCLOG")"
  # Remote Control ya activo: /remote-control abre un diálogo; se desconecta y se reconecta con el nombre.
  sed -i.bak 's/session_PRUEBA/session_PRUEBA\\n  Disconnect this session/' "$DMROOT/binrc/screen" && rm -f "$DMROOT/binrc/screen.bak"
  rm -f "$PROJ/slug-r/rrr.jsonl"; : > "$RCLOG"
  PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" DESPERTAR_ESPERA_S=20 bash "$DM" resp-master >/dev/null 2>&1
  [ "$(grep -c 'stuff /remote-control resp-master' "$RCLOG")" = 2 ] && grep -q 'TECLEA .*\\033\[A\|TECLEA .*\[A' "$RCLOG" \
    && ok "despertar-master: con Remote Control ya activo, desconecta y reconecta con el nombre" \
    || bad "despertar-master: no manejó el diálogo de Remote Control activo — $(cat "$RCLOG")"
  : > "$RCLOG"
  Nno="$(PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" bash "$DM" nadie-master 2>&1)"
  { printf '%s' "$Nno" | grep -q "no encontré" && [ ! -s "$RCLOG" ]; } \
    && ok "despertar-master: sin transcript ni respaldo → no encontrado, sin lanzar nada" \
    || bad "despertar-master: con un nombre inexistente lanzó algo o no avisó — $(cat "$RCLOG")"

  # --mensaje … --no-esperar: ENTREGA el mensaje (screen con --) Y respeta el no-esperar (regresa por la rama
  # "lanzada en screen", sin esperar la carga) — un dispatch que ignore el --no-esperar y espere falla aquí.
  : > "$SCREENLOG"; : > "$SESSF"
  Mne="$(_dm bar-master --mensaje "$DMROOT/msg.txt" --no-esperar)"
  { grep -q ' -- ' "$SCREENLOG" && printf '%s' "$Mne" | grep -qi 'lanzada en screen'; } \
    && ok "despertar-master --mensaje … --no-esperar: entrega el mensaje y respeta el no-esperar (no espera la carga)" \
    || bad "despertar-master --mensaje … --no-esperar: no respetó el no-esperar o no entregó el mensaje — out: $Mne"

  # PROJECTS default honra CLAUDE_CONFIG_DIR (MEDIO 2026-10-22): SIN CLAUDE_PROJECTS_DIR y con HOME vacío,
  # encuentra los transcripts bajo $CLAUDE_CONFIG_DIR/projects (antes fijaba $HOME/.claude/projects).
  DMCFG="$DMROOT/cfg"; DMEMPTY="$DMROOT/emptyhome"; mkdir -p "$DMCFG/projects/slug-z" "$DMEMPTY/.claude/projects"
  printf '{"cwd":"%s","customTitle":"cfg-master"}\n' "$DMROOT/repoC" > "$DMCFG/projects/slug-z/zzz.jsonl"
  Lcfg="$(PATH="$DMROOT/bin:$PATH" HOME="$DMEMPTY" CLAUDE_CONFIG_DIR="$DMCFG" bash "$DM" --lista 2>&1)"
  printf '%s' "$Lcfg" | grep -q 'cfg-master' \
    && ok "despertar-master: PROJECTS default honra CLAUDE_CONFIG_DIR (transcripts bajo \$CLAUDE_CONFIG_DIR/projects)" \
    || bad "despertar-master: el default ignora CLAUDE_CONFIG_DIR (mira \$HOME/.claude/projects fijo); got: $Lcfg"

  # CASA: se retoma en el repo donde vive el transcript, no en el último cwd que quedó registrado
  DMP="$(cd "$DMROOT" && pwd -P)"; r=""
  casa_caso() {  # <nombre> <carpeta del slug> <cwd registrados, en orden> → la casa que resuelve
    local _d="$PROJ/$(printf '%s' "$2" | sed 's/[^a-zA-Z0-9]/-/g')" _c; mkdir -p "$_d"; : > "$_d/$1.jsonl"
    printf '{"customTitle":"%s-master"}\n' "$1" >> "$_d/$1.jsonl"; shift 2
    for _c in "$@"; do printf '{"cwd":"%s"}\n' "$_c" >> "$_d/$_n.jsonl"; done
    _dm --lista | sed -n "s/^$_n-master  *[^ ]*  *[^ ]*  *//p"; }
  mkdir -p "$DMP/casa uno/.x" "$DMP/otra"; git -C "$DMP/casa uno" init -q
  _n=c1; [ "$(casa_caso c1 "$DMP/casa uno" "$DMP/casa uno" "$DMP/otra")" = "$DMP/casa uno" ] || r="$r [último cwd en otra tarea]"
  _n=c2; [ "$(casa_caso c2 "$DMP/casa uno" "$DMP/casa uno" "$DMP/casa uno/.x/borrado")" = "$DMP/casa uno" ] || r="$r [último cwd borrado]"
  _n=c3; [ "$(casa_caso c3 "$DMP/no-registrada" "$DMP/casa uno/.x/borrado/a")" = "$DMP/casa uno" ] || r="$r [solo un worktree borrado]"
  printf '{"masters":[{"id":"c4","name":"c4-master","target":"%s"}]}\n' "$DMP/casa uno" > "$DMROOT/masters.json"
  _n=c4; [ "$(CLAUDE_CONFIG_DIR="$DMROOT" casa_caso c4 "$DMP/no-registrada" "$DMP/otra")" = "$DMP/casa uno" ] || r="$r [la del roster]"
  _n=c6; [ "$(casa_caso c6 "$DMP/casa uno")" = "$DMP/casa uno" ] || r="$r [sin cwd: el de otra sesión del mismo repo]"
  _n=c7; [ "$(casa_caso c7 "$DMP/vacia")" = '(sin cwd)' ] || r="$r [sin cwd ni hermanas: tomó otra cosa por carpeta]"
  [ -z "$r" ] && ok "despertar-master: retoma a cada master en su casa, no en el último cwd" || bad "despertar-master: no lo retoma en su casa:$r"
  git -C "$DMP/casa uno" -c user.email=t@t -c user.name=t commit -q --allow-empty -m i; git -C "$DMP/casa uno" worktree add -q "$DMP/wt esp" -b wte 2>/dev/null
  _n=c5; [ "$(casa_caso c5 "$DMP/wt esp" "$DMP/wt esp")" = "$DMP/casa uno" ] \
    && ok "despertar-master: de un worktree sube al repo principal aunque la ruta lleve espacios" || bad "despertar-master: no subió del worktree a un repo con espacios en la ruta"

  # doble lanzamiento: un master IDLE por mtime pero YA corriendo en screen NO se relanza (evita un 2º
  # escritor sobre su transcript). Antes el mtime era la ÚNICA señal → relanzaba sobre el mismo id.
  : > "$SESSF"; : > "$SCREENLOG"
  _dm bar-master --no-esperar >/dev/null 2>&1          # 1ª: lanza y registra bar-master como screen vivo
  out2dm="$(_dm bar-master --no-esperar 2>&1)"         # 2ª: screen existe → debe negarse
  nlanz=$(grep -c 'dmS bar-master' "$SCREENLOG" 2>/dev/null)
  if printf '%s' "$out2dm" | grep -qi 'VIVA' && [ "${nlanz:-0}" -eq 1 ]; then
    ok "despertar-master: 2º lanzamiento de un master YA corriendo (screen vivo, idle por mtime) → NO relanza"
  else bad "despertar-master: doble lanzamiento no evitado — lanzamientos=$nlanz · out2='$out2dm'"; fi

  # vida por EJECUTABLE: cuenta el proceso `claude` retomado por id, por título o con --resume=<id>; un bash, un grep o
  # un node que lleven el mismo texto en su línea de comando NO son la sesión.
  r=""; for _n in porid portit igual bash grep node; do mkdir -p "$PROJ/slug-ps"; printf '{"cwd":"%s","customTitle":"%s-master"}\n' "$DMROOT/repoC" "$_n" > "$PROJ/slug-ps/id$_n.jsonl"; touch -t 202001010000 "$PROJ/slug-ps/id$_n.jsonl"; done
  cat > "$PSBIN/ps" <<'PSEOF'
#!/bin/sh
cat <<'ROWS'
 1001 /opt/homebrew/bin/claude --resume idporid --remote-control x
 1002 claude --resume --chrome portit-master
 1006 /opt/homebrew/bin/claude --resume=idigual
 1003 bash -lc claude --resume idbash --remote-control bash-master
 1004 grep claude --resume idgrep
 1005 /usr/bin/node /path/cli.js --resume idnode
ROWS
PSEOF
  L="$(_dmbg --lista)"
  for _n in porid portit igual; do printf '%s' "$L" | grep -q "^$_n-master .*viva" || r="$r [$_n no salió viva]"; done
  for _n in bash grep node; do printf '%s' "$L" | grep -q "^$_n-master .*idle" || r="$r [$_n contó como sesión]"; done
  [ -z "$r" ] && ok "despertar-master: reconoce la sesión por su ejecutable, no por el texto de la línea de comando" || bad "despertar-master: vida mal derivada del proceso:$r"

  : > "$SESSF"; : > "$SCREENLOG"   # el relanzamiento anterior dejó a bar-master "vivo"; limpiar para que el chequeo de archivo (tras el de vida) se alcance
  _dm bar-master --mensaje /no/existe 2>&1 | grep -qi 'no existe el archivo' && ok "despertar-master --mensaje: archivo inexistente → error claro, no lanza" || bad "despertar-master --mensaje: archivo inexistente mal manejado"

  # --cerrar: mata el proceso y el screen de ESE master, y solo entonces dice que cerró
  # (id y nombre propios de ESTA corrida: el proceso es real y otra suite en paralelo lo vería)
  _ci="cerrar$$"; printf '{"cwd":"%s","customTitle":"%s-master"}\n' "$DMROOT/repoC" "$_ci" > "$PROJ/slug-c/$_ci.jsonl"
  : > "$SCREENLOG"; printf '%s-master\notro-master\n' "$_ci" > "$SESSF"; mkfifo "$DMROOT/ff"
  ( exec -a claude bash -c 'read -r _ < "$0"; :' "$DMROOT/ff" --resume "$_ci" ) & _pc=$!
  ( exec -a claude bash -c 'read -r _ < "$0"; :' "$DMROOT/ff" --resume "ajeno$$" ) & _pa=$!
  sleep 0.5; r=""; kill -0 "$_pc" 2>/dev/null || r="$r [no se montó]"
  cout="$(_dm --cerrar "$_ci-master")"; rc=$?
  { [ "$rc" -eq 0 ] && printf '%s' "$cout" | grep -q "'$_ci-master' cerrado"; } || r="$r [no dijo cerrado]"
  for _i in 1 2 3 4 5 6; do kill -0 "$_pc" 2>/dev/null || break; sleep 0.5; done   # con tope: si no murió es un rojo, no una espera eterna
  kill -0 "$_pc" 2>/dev/null && { r="$r [el proceso sigue vivo]"; kill -9 "$_pc"; }; wait "$_pc" 2>/dev/null; kill -0 "$_pa" 2>/dev/null || r="$r [mató una sesión ajena]"
  [ "$(cat "$SESSF")" = otro-master ] || r="$r [screens: $(tr '\n' ' ' < "$SESSF")]"
  kill "$_pa" 2>/dev/null; wait "$_pa" 2>/dev/null
  [ -z "$r" ] && ok "despertar-master --cerrar: cierra el proceso y el screen de ese master, y nada más" || bad "despertar-master --cerrar: no cerró bien:$r — $cout"
  printf '%s-master\n' "$_ci" > "$SESSF"; cout="$(SCREEN_TERCO=1 _dm --cerrar "$_ci-master")"; rc=$?
  { [ "$rc" -ne 0 ] && printf '%s' "$cout" | grep -q 'NO cerró'; } && ok "despertar-master --cerrar: si algo queda vivo lo dice y sale con error" || bad "despertar-master --cerrar: dio por cerrado un master vivo — $cout"

  rm -rf "$DMROOT"
}

# (los greps de las líneas 'coordinar-claudes global' / 'despertar-master retirado' en skills/MANIFEST se
#  retiraron: el EFECTO de esas declaraciones —coordinar se instala, el folder zombie de despertar se poda—
#  lo miden e2-skills (MANIFEST↔skills completo) y e7c (poda de skills retiradas).)

# ═════════════════════════════════════════════════════════════════════════════════════════════════════
echo ""
echo "== (b-rc) reconstruir-contexto: red de emergencia cableada y ALCANZABLE =="
# Una red de emergencia con un [[link]] colgado se rompe en silencio: nadie la encuentra cuando hace falta.
RC_SK="$SCRIPT_DIR/skills/reconstruir-contexto/SKILL.md"
# El skill TRAE wikilinks y ninguno queda COLGADO: cada uno resuelve a un brain/skills/<name> real.
#     Exigir ≥1 link evita el falso PASS en vacío si el skill está ausente (fallaría el setup en silencio).
rc_links="$(grep -oE '\[\[[a-z0-9-]+\]\]' "$RC_SK" 2>/dev/null | tr -d '[]' | sort -u)"
rc_colgados=""
for _l in $rc_links; do
  [ -d "$SCRIPT_DIR/skills/$_l" ] || rc_colgados="$rc_colgados $_l"
done
{ [ -n "$rc_links" ] && [ -z "$rc_colgados" ]; } \
  && ok "reconstruir-contexto: todos sus [[links]] resuelven a skills reales (red sin cabos colgados)" \
  || bad "reconstruir-contexto: [[links]] ausentes o COLGADOS →${rc_colgados:- (ninguno)}"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (b1-transit) B1(a): ramas-zombie — vía TRANSITIVA acotada (BR→X→BASE) cierra el hueco mini-develop =="
# Fixture: develop(base) · epic/mini (X, integrada a develop por 'Rama: epic/mini') · feat/a mergeada a X.
# feat/a NO está directa en develop (ni ancestro, ni 'Rama:', ni patch-equiv) → el código VIEJO la daba por
# VIVA (FP: branch -D avisaría). El NUEVO la ve integrada transitivamente (razón t). Dirección contraria:
# un commit EXTRA en feat/a tras el merge a X rompe el ancestro → sigue conservándose (nada se afloja).
BZT="$(mktemp -d)"
# commits REALES (no --allow-empty: un patch vacío confunde a git cherry → (c) falsearía). feat/a y la
# mini tocan archivos distintos del squash de develop → feat/a NO es patch-equivalente a develop (git
# cherry marca '+') → cae de las señales directas a la TRANSITIVA, que es lo que se prueba.
( cd "$BZT" && git init -q && git config user.email t@t && git config user.name t \
    && git checkout -q -b develop && echo base > base.txt && git add . && git commit -qm base \
    && git checkout -q -b epic/mini && echo m1 > m1.txt && git add . && git commit -qm c1 \
    && git checkout -q -b feat/a && echo a2 > a2.txt && git add . && git commit -qm c2 \
    && git checkout -q epic/mini && git merge -q --no-ff feat/a -m 'merge feat/a a la mini' \
    && git checkout -q develop && git merge --squash epic/mini \
    && git commit -qm "$(printf 'squash de la mini\n\nRama: epic/mini')" ) >/dev/null 2>&1
ZLIB="$SCRIPT_DIR/hooks/ramas-zombie.sh"
{
  # (a) POSITIVO: feat/a entra por transitiva → zombie, razón t.
  rz=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/a develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$BZT")
  case "$rz" in
    Z:t) ok "B1(a): feat/a mergeada a la mini (squasheada a develop) → zombie por TRANSITIVA (razón t)" ;;
    *)   bad "B1(a): feat/a transitivamente integrada NO reconocida (got '$rz')" ;;
  esac
  # dirección contraria: commit EXTRA en feat/a tras el merge → ya NO es ancestro de la mini → conservar.
  ( cd "$BZT" && git checkout -q feat/a && echo a3 > a3.txt && git add . && git commit -qm c3 ) >/dev/null 2>&1
  rz2=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/a develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$BZT")
  case "$rz2" in
    VIVO:*) ok "B1(a): commit EXTRA tras el merge a la mini → NO ancestro → se CONSERVA (nada se afloja)" ;;
    *)      bad "B1(a): un commit sin integrar se dio por zombie (got '$rz2') — SE AFLOJÓ" ;;
  esac
}
rm -rf "$BZT"

echo "== (b1-compound) B1(c): proteger-arbol — 'git merge X && git branch -D X' en un comando → X segura =="
# feat/b tiene un commit sin integrar a develop. 'branch -D feat/b' SOLO → AVISA (control). El compound
# 'git merge feat/b && git branch -D feat/b' → el merge la integra en el acto → SILENCIO. El código viejo
# avisaba en AMBOS (no reconocía el merge del mismo comando).
PAB="$(mktemp -d)"
( cd "$PAB" && git init -q && git config user.email t@t && git config user.name t \
    && git checkout -q -b develop && git commit -q --allow-empty -m base \
    && git checkout -q -b feat/b && git commit -q --allow-empty -m trabajo \
    && git checkout -q develop ) >/dev/null 2>&1
PA="$SCRIPT_DIR/hooks/proteger-arbol.sh"
{
  _pa() { printf '{"tool_input":{"command":%s},"cwd":%s}' "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$PAB" | jq -R .)" | bash "$PA" 2>/dev/null; }
  solo="$(_pa 'git branch -D feat/b')"
  comp="$(_pa 'git merge feat/b && git branch -D feat/b')"
  if printf '%s' "$solo" | grep -q 'feat/b'; then
    ok "B1(c) control: 'branch -D feat/b' sin integrar → AVISA (la rama tiene trabajo propio)"
  else bad "B1(c) control: 'branch -D feat/b' sin integrar NO avisó (got '$solo')"; fi
  # (2026-10-22) PIN del SCOPE de la señal (p): feat/b es un commit VACÍO → su árbol es IDÉNTICO al de develop,
  # así que en el BARRIDO (p) lo declararía integrado. PERO proteger-arbol pregunta "¿orfanaría un COMMIT sin
  # pushear?" y un commit vacío SÍ se orfana → NO recibe modo=barrido y SIGUE avisando. Guarda contra que (p)
  # se cuele en proteger-arbol.
  _bt_dev="$(git -C "$PAB" rev-parse develop^{tree} 2>/dev/null)"; _mt_fb="$(git -C "$PAB" merge-tree --write-tree develop feat/b 2>/dev/null | head -1)"
  { [ -n "$_bt_dev" ] && [ "$_bt_dev" = "$_mt_fb" ] && printf '%s' "$solo" | grep -q 'feat/b'; } \
    && ok "B1(c) scope-(p): feat/b tiene árbol IDÉNTICO a develop (p lo cazaría en el barrido) PERO proteger-arbol SIGUE avisando (no usa modo=barrido; un commit vacío se orfana igual)" \
    || bad "B1(c) scope-(p): el árbol no era idéntico o proteger-arbol dejó de avisar (¿se coló (p) en proteger-arbol?)"
  if [ -z "$(printf '%s' "$comp" | tr -d '[:space:]')" ]; then
    ok "B1(c): 'git merge feat/b && git branch -D feat/b' → SILENCIO (mergeada en el mismo comando)"
  else bad "B1(c): el compound merge&&branch-D siguió avisando (got '$comp')"; fi
  # H7 (revisión-4, PÉRDIDA DE DATOS): con un separador que NO garantiza el ÉXITO del merge, el -D correría
  # aunque el merge CHOCARA → la regla (c) NO debe eximir. El código VIEJO callaba en los 3 separadores.
  compsemi="$(_pa 'git merge feat/b ; git branch -D feat/b')"
  if printf '%s' "$compsemi" | grep -q 'feat/b'; then
    ok "H7 (pérdida de datos): 'git merge feat/b ; git branch -D feat/b' (punto-y-coma) → AVISA (el ; corre el -D aunque el merge choque)"
  else bad "H7: el compound con punto-y-coma quedó SILENCIOSO (borraría la rama sin integrar)"; fi
  compor="$(_pa 'git merge feat/b || git branch -D feat/b')"
  if printf '%s' "$compor" | grep -q 'feat/b'; then
    ok "H7 (pérdida de datos): 'git merge feat/b || git branch -D feat/b' (barra-doble) → AVISA (el || corre el -D JUSTO si el merge falló)"
  else bad "H7: el compound con || quedó SILENCIOSO (pérdida de datos)"; fi
}
rm -rf "$PAB"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (b1b-reuso) B1b/#486: ramas-zombie — la señal (e) 'Rama:' NO borra trabajo POSTERIOR al squash =="
# Fixture con committer-dates EXPLÍCITOS (determinista, sin reloj de pared):
#   develop(base): base · squash de feat/x (pie 'Rama: feat/x', committer-date T_sq=2026-01-02)
#   feat/x: base · cX (2026-01-01, el trabajo que se squasheó) [· cNEW (2026-01-03) en el caso negativo]
# POSITIVO: feat/x NO avanzó tras el squash → (e) vale → zombie razón e (comportamiento de siempre, conservado).
# NEGATIVO: feat/x REUSADA (cNEW más nuevo que el squash) → (e) se acota → NO zombie (se conserva el trabajo).
#   El código VIEJO disparaba (e) por el solo pie 'Rama:' y daba feat/x por zombie → los barredores borrarían
#   cNEW (pérdida de datos). Esta es la dirección que FALLA contra el código viejo.
B1B="$(mktemp -d)"
( cd "$B1B" && git init -q && git config user.email t@t && git config user.name t
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  GIT_AUTHOR_DATE="2026-01-01T00:00:00" GIT_COMMITTER_DATE="2026-01-01T00:00:00" \
    git checkout -q -b develop && echo base > base.txt && git add . \
    && GIT_AUTHOR_DATE="2026-01-01T00:00:00" GIT_COMMITTER_DATE="2026-01-01T00:00:00" git commit -qm base
  GIT_AUTHOR_DATE="2026-01-01T00:00:00" GIT_COMMITTER_DATE="2026-01-01T00:00:00" \
    git checkout -q -b feat/x && echo x > x.txt && git add . \
    && GIT_AUTHOR_DATE="2026-01-01T00:00:00" GIT_COMMITTER_DATE="2026-01-01T00:00:00" git commit -qm cX
  git checkout -q develop && git merge --squash feat/x \
    && GIT_AUTHOR_DATE="2026-01-02T00:00:00" GIT_COMMITTER_DATE="2026-01-02T00:00:00" \
       git commit -qm "$(printf 'squash de feat/x\n\nRama: feat/x')" ) >/dev/null 2>&1
ZLIB="$SCRIPT_DIR/hooks/ramas-zombie.sh"
{
  # POSITIVO: sin reúso → zombie por (e).
  rz=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/x develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$B1B")
  case "$rz" in
    Z:e) ok "B1b: feat/x squasheada y SIN trabajo nuevo → zombie por (e) (comportamiento conservado)" ;;
    *)   bad "B1b: feat/x integrada por (e) NO reconocida (got '$rz')" ;;
  esac
  # NEGATIVO: reúso tras el squash (cNEW más nuevo que T_sq) → se conserva.
  ( cd "$B1B" && git checkout -q feat/x && echo new > new.txt && git add . \
      && GIT_AUTHOR_DATE="2026-01-03T00:00:00" GIT_COMMITTER_DATE="2026-01-03T00:00:00" git commit -qm cNEW \
      && git checkout -q develop ) >/dev/null 2>&1
  rz2=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/x develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$B1B")
  case "$rz2" in
    VIVO:*) ok "B1b: feat/x REUSADA tras su squash (commit más nuevo) → se CONSERVA, (e) acotada (nada se borra)" ;;
    *)      bad "B1b: feat/x se dio por zombie pese al trabajo POSTERIOR al squash (got '$rz2') — PÉRDIDA DE DATOS" ;;
  esac
}
rm -rf "$B1B"

# ─────────────────────────────────────────────────────────────────────────────
echo "== (b1c-remota) B1c: ramas-zombie — base LOCAL atrasada pero origin/<base> ADELANTADA → no FP =="
# FP más frecuente del corpus (claudio 2026-10-14): `git pull --ff-only && git branch -D r2` con la base
# local atrasada. El guard corre ANTES del pull → ve develop local SIN el squash → avisaba en falso. Fix (r):
# si la rama está integrada en origin/<base> (fetcheada, adelantada), su trabajo ya vive en el remoto → un
# branch -D local no pierde nada. Fixture: origin/develop (tracking) = squash de feat/r2; develop LOCAL = base.
B1C="$(mktemp -d)"
( cd "$B1C" && git init -q && git config user.email t@t && git config user.name t
  git checkout -q -b develop && echo base>base.txt && git add . && git commit -qm base
  BASE=$(git rev-parse HEAD)
  git checkout -q -b feat/r2 && echo r2>r2.txt && git add . && git commit -qm "trabajo r2"
  git checkout -q develop && git merge --squash feat/r2 && git commit -qm "$(printf 'squash de feat/r2\n\nRama: feat/r2')"
  git update-ref refs/remotes/origin/develop "$(git rev-parse HEAD)"   # origin/develop FRESCO (con el squash)
  git update-ref refs/heads/develop "$BASE"                            # develop LOCAL atrasado (solo base)
  git symbolic-ref HEAD refs/heads/develop ) >/dev/null 2>&1
ZLIB="$SCRIPT_DIR/hooks/ramas-zombie.sh"
{
  # POSITIVO: origin/develop adelantada → integrada por (r) → zombie (silencio).
  rz=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/r2 develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$B1C")
  case "$rz" in
    Z:r) ok "B1c: develop local atrasada + origin/develop con el squash → integrada por base REMOTA (razón r)" ;;
    *)   bad "B1c: integración por base remota adelantada NO reconocida (got '$rz') — FP del pull-then-branch-D" ;;
  esac
  # NEGATIVO (nada se afloja): origin/develop TAMBIÉN atrasada → se conserva (avisa).
  ( cd "$B1C" && git update-ref refs/remotes/origin/develop "$(git rev-parse develop)" ) >/dev/null 2>&1
  rz2=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/r2 develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$B1C")
  case "$rz2" in
    VIVO:*) ok "B1c: con origin/develop también atrasada (sin evidencia remota) → se CONSERVA (nada se afloja)" ;;
    *)      bad "B1c: feat/r2 dada por integrada sin base remota adelantada (got '$rz2') — SE AFLOJÓ" ;;
  esac
}
rm -rf "$B1C"

# ─────────────────────────────────────────────────────────────────────────────
# TIERS: sesion-inicio y recordar-cosechar son tier `global` (ya NO
# `both`/dedupe — el cerebro no viaja por-repo). Lo que se verifica: (B) corren DENTRO de un repo git,
# (B2) CALLAN fuera de un repo git (gate git).
echo ""
TIERSHOME="$(mktemp -d)"; mkdir -p "$TIERSHOME/.claude/hooks"
git -C "$TIERSHOME" init -q >/dev/null 2>&1; git -C "$TIERSHOME" symbolic-ref HEAD refs/heads/feat/tiers   # repo git: sesion-inicio solo inyecta DENTRO de un repo
# (B) DENTRO de un repo git → la copia CORRE (inyecta contexto, salida no vacía). cd a un cwd VÁLIDO: una
# corrida larga puede dejar el cwd de test-brain borrado por un mktemp previo → el `bash` abortaría con getcwd.
si_run="$( cd "$TIERSHOME" && printf '%s' '{"source":"startup"}' | HOME="$TIERSHOME" CLAUDE_PROJECT_DIR="$TIERSHOME" bash "$HOOKS/sesion-inicio.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
printf '%s' "$si_run" | grep -q "Rama actual: feat/tiers\." && ok "tiers: sesion-inicio — DENTRO de un repo git CORRE (inyecta contexto)" || bad "tiers: sesion-inicio no corrió dentro de un repo git"
rm -rf "$TIERSHOME"
# (B2) FUERA de un repo git (carpeta cualquiera: ~, Downloads, Juegos…) → CALLA (rc 0, sin inyección del
# bloque del repo). Como hook global corre en TODA sesión, no solo en un repo.
TIERSNOGIT="$(mktemp -d)"
si_nogit="$( cd "$TIERSNOGIT" && printf '%s' '{"source":"startup"}' | HOME="$TIERSNOGIT" CLAUDE_PROJECT_DIR="$TIERSNOGIT" bash "$HOOKS/sesion-inicio.sh" 2>&1)"
[ -z "$si_nogit" ] && ok "tiers: sesion-inicio FUERA de un repo git → CALLA (no inyecta el bloque del repo)" || bad "tiers: sesion-inicio inyectó en una carpeta no-repo: ${si_nogit:0:60}"
rm -rf "$TIERSNOGIT"
# ─────────────────────────────────────────────────────────────────────────────
# H18: el gate gitleaks de cerrar-slice escanea la RAMA DEL MR (lo que se integra), no el HEAD del cwd.
# FP real (2026-10-20): parado en develop/la mini con un MR cuya rama trae un secreto → "limpio" en falso.
echo ""
if ! command -v gitleaks >/dev/null 2>&1; then
  echo "  SKIP H18: gitleaks no instalado (el gate se prueba donde gitleaks exista)"
else
  H18LAB="$(mktemp -d)"
  ( set -e; cd "$H18LAB"
    git init -q --bare origin.git
    git clone -q origin.git work; cd work
    git config user.email t@t; git config user.name t
    git commit -q --allow-empty -m seed; git branch -M develop; git push -q origin develop
    git checkout -q -b feat/leak
    # token github-pat construido en RUNTIME (urandom) → sin literal en este archivo commiteado
    S="ghp_$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 36)"
    printf 'token = "%s"\n' "$S" > cfg.txt
    git add cfg.txt; git commit -q -m cfg; git push -q origin feat/leak
    git checkout -q develop ) >/dev/null 2>&1
  H18WORK="$H18LAB/work"
  # el script REAL en --dry-run: el foro falso no sabe qué rama es (caso B); si llega a armar el merge, el gate dejó pasar
  H18BIN="$H18LAB/bin"; mkdir -p "$H18BIN"; printf '#!/bin/sh\nprintf %%s \047{"target_branch":"develop","pipeline":null}\047\n' > "$H18BIN/glab"; chmod +x "$H18BIN/glab"
  h18run() { ( cd "$H18WORK"; PATH="$H18BIN:$PATH" bash "$CS" --id 1 --forge glab ${1:+--branch "$1"} --message 'x
Rama: r
MR: !1' --dry-run 2>&1; printf 'RC=%s\n' "$?" ) | LC_ALL=C tr -s '[:space:]' ' '; }
  # A: parado en develop + --branch feat/leak (con secreto) → ATRAPA (no "limpio")
  o="$(h18run feat/leak)"
  { printf '%s' "$o" | grep -q 'posible SECRETO' && ! printf '%s' "$o" | grep -qE 'limpio|merge 1 |RC=0'; } \
    && ok "H18: en develop + --branch con secreto → ATRAPA la rama (no 'limpio' en falso)" \
    || bad "H18: NO atrapó el secreto de la rama estando en develop (FP): $o"
  # B: parado en develop, sin --branch, forge no resuelve → NO declara "limpio" (frena)
  o="$(h18run)"
  { printf '%s' "$o" | grep -q 'no pude resolver la rama' && ! printf '%s' "$o" | grep -qE 'merge 1 |RC=0'; } \
    && ok "H18: en develop sin rama resoluble → NO declara 'limpio' a ciegas (frena)" \
    || bad "H18: declaró limpio sin poder verificar la rama del MR: $o"
  # C: parado EN la ramita, sin --branch → fallback a HEAD atrapa el secreto
  ( cd "$H18WORK" && git checkout -q feat/leak )
  o="$(h18run)"
  { printf '%s' "$o" | grep -q 'posible SECRETO' && ! printf '%s' "$o" | grep -q 'RC=0'; } \
    && ok "H18: parado EN la ramita (sin --branch) → fallback HEAD atrapa el secreto" \
    || bad "H18: fallback HEAD no atrapó el secreto estando en la ramita: $o"
  ( cd "$H18WORK" && git checkout -q develop )
  # D: la misma rama sin el secreto → pasa
  ( cd "$H18WORK" && git checkout -q -b feat/limpia develop && echo x > x.md && git add x.md && git commit -qm x && git push -q origin feat/limpia && git checkout -q develop ) >/dev/null 2>&1
  o="$(h18run feat/limpia)"
  { printf '%s' "$o" | grep -q 'gitleaks limpio' && printf '%s' "$o" | grep -q 'RC=0'; } \
    && ok "H18: una rama sin secretos pasa y arma el merge" || bad "H18: frenó una rama limpia: $o"
  rm -rf "$H18LAB"
fi

# ─────────────────────────────────────────────────────────────────────────────
# revision-ci.sh, el paso del pipeline. Un PR arregla una suma: agrega una prueba que cae contra el código de antes y retoca otra que ya
# pasaba. Repo real con registro y adaptador; de GitHub se sustituye solo la respuesta de `gh pr list` (PR abierto y sus comentarios).
echo ""
echo "== (rci) revision-ci: el PR que toca algo más que documentación trae su revisión, y sus pruebas caen contra el código anterior =="
RCI="$SCRIPT_DIR/skills/cerrar-slice/revision-ci.sh"; RCIT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rci.XXXXXX")"; RCIR="$RCIT/repo"; mkdir -p "$RCIT/bin" "$RCIR/tests" "$RCIR/docs" "$RCIR/.claude"
printf '#!/usr/bin/env bash\ncase "$*" in "pr list --head "*) cat "%s/pr.json" ;; *) exit 1 ;; esac\n' "$RCIT" > "$RCIT/bin/gh"; chmod +x "$RCIT/bin/gh"
cat > "$RCIR/.claude/estandar-pruebas-adaptador.sh" <<'EOF'
adaptador_listar_pruebas() { sed -n 's/^.*mal "\([^"]*\)".*$/\1/p' tests/suma.sh | while IFS= read -r n; do printf '%s\t%s\n' "$(grep -F "$n" tests/suma.sh | cksum | cut -d' ' -f1)" "$n"; done; }
adaptador_correr_bateria() { bash tests/suma.sh; }
EOF
rci_suite() { printf 'mal() { echo "  FAIL: $1"; }\n%s\n' "$1" > "$RCIR/tests/suma.sh"; }
rci_pr() { [ $# = 0 ] && echo '[]' > "$RCIT/pr.json" || jq -n '[{number: 7, comments: ($ARGS.positional | map({body: .}))}]' --args "gracias" "$@" > "$RCIT/pr.json"; }   # un comentario por argumento
rci() { ( cd "$RCIR" && PATH="$RCIT/bin:$PATH" GITHUB_REF_NAME="$(git rev-parse --abbrev-ref HEAD)" bash "$RCI" --develop develop 2>&1 ); }
rci_rama() { git -C "$RCIR" checkout -q -b "$1" "${2:-develop}"; }; rci_guarda() { git -C "$RCIR" add -A && git -C "$RCIR" commit -q -m "$1"; }
RCI_IGUALES='r=$(bash calc.sh 2 2); [ "$r" = 4 ] || mal "suma dos iguales — sin signo"'; RCI_VIEJA='r=$(bash calc.sh 0 0); [ "$r" = 0 ] || mal "suma ceros"'
( cd "$RCIR" && git init -q -b develop && git config user.email t@t && git config user.name t )
echo 'echo $(($1 + $1))' > "$RCIR/calc.sh"; echo '# registro' > "$RCIR/docs/registro-pruebas.tsv"; rci_suite "$RCI_IGUALES
$RCI_VIEJA"; rci_guarda base
rci_rama fix/suma; echo 'echo $(($1 + $2))' > "$RCIR/calc.sh"; rci_suite "$RCI_IGUALES # con dos cifras
$RCI_VIEJA
r=\$(bash calc.sh 2 3; echo fin); [ \"\$r\" = \"\$(printf '5\nfin')\" ] || mal \"suma dos distintos; dio \$r en vez de 5\""; rci_guarda arreglo   # lo que imprime al caer lleva dos renglones
RCI_M='<!-- revision-estandar-pruebas -->'; rci_rev() { printf '%s\n%s\nRevisado en %s.' "$RCI_M" "$1" "$(git -C "$RCIR" rev-parse "${2:-HEAD}" | cut -c1-8)"; }   # la que publica cerrar-slice

rci_pr "Se ve bien, va $(git -C "$RCIR" rev-parse HEAD)"; o1="$(rci)"; r1=$?; rci_pr; o2="$(rci)"; r2=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q 'PR #7 no trae su revisión' && [ $r2 != 0 ] && printf '%s' "$o2" | grep -q 'no tiene un PR abierto'; } \
  && ok "rci: sin la revisión escrita en el PR el paso falla, aunque haya otros comentarios; sin PR, también" || bad "rci: dejó pasar un PR sin su revisión; rc=$r1/$r2 got: $o1 / $o2"

# La revisión es de un commit: la de antes de los últimos cambios no vale. Basta con que una nombre la cabeza, aunque después comenten otra cosa.
rci_pr "$(rci_rev "Leí las dos." develop)"; o1="$(rci)"; r1=$?; rci_pr "$(rci_rev "Leí las dos.
No cae contra la base: suma dos iguales — sin signo — sigue igual")" "$(rci_rev "la de otro día" develop)"; o2="$(rci)"; r2=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q "espera $(git -C "$RCIR" rev-parse HEAD | cut -c1-12)" && ! printf '%s' "$o1" | grep -q 'batería corrida' && [ $r2 = 0 ]; } \
  && ok "rci: la revisión de otro commit no vale y dice cuál espera; la de la cabeza del PR, sí" || bad "rci: aceptó la revisión de otro commit, o no la de la cabeza; rc=$r1/$r2 got: $o1 / $o2"

rci_pr "$(rci_rev "Leí las dos.")"; o1="$(rci)"; r1=$?; _l="$(printf '%s\n' "$o1" | grep '^No cae contra la base:')"
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -A1 'cayó: suma dos distintos' | grep -q 'FAIL: suma dos distintos; dio 4 fin en vez de 5' && printf '%s' "$o1" | grep -q 'NO CAYÓ: suma dos iguales' && ! printf '%s' "$o1" | grep -q 'suma ceros'; } \
  && ok "rci: dice qué prueba cayó y con qué línea, y falla por la que no cae; la que el PR no toca ni se menciona" || bad "rci: no distinguió la que cae de la que no; rc=$r1 got: $o1"

rci_pr "$(rci_rev "Leí las dos.
$(printf '%s' "$_l" | sed 's/<por qué>/es la dirección contraria/')")"; o1="$(rci)"; r1=$?; rci_pr "$(rci_rev "No cae contra la base: suma dos iguales — porque sí")"; o2="$(rci)"; r2=$?
{ [ -n "$_l" ] && [ $r1 = 0 ] && printf '%s' "$o1" | grep -A1 'no cae, declarada: suma dos iguales' | grep -q 'es la dirección contraria' && [ $r2 != 0 ]; } \
  && ok "rci: declarada en la revisión con la línea que el paso imprime, pasa; con un pedazo del nombre, no" || bad "rci: la declaración no sirvió, o un pedazo del nombre cubrió la prueba; rc=$r1/$r2 got: $o1 / $o2"

# Dos que caen, y otra que no y se les parece: empieza como una y acaba como la otra. No cuenta como caída.
rci_rama fix/parecidas; echo 'echo $(($1 - $2))' > "$RCIR/resta.sh"; rci_suite 'r=$(bash resta.sh 5 3 2>/dev/null)
[ "$r" = 2 ] || mal "resta; dio $r y debía dar 2"
[ "$r" != 9 ] || mal "resta; dio $r y sobra"
[ "$r" = 2 ] || mal "no hay resta y sobra"'; rci_guarda parecidas; rci_pr "$(rci_rev ok)"; o1="$(rci)"; r1=$?
{ [ $r1 != 0 ] && [ "$(printf '%s\n' "$o1" | grep -c '^  cayó: ')" = 2 ] && printf '%s' "$o1" | grep -qF 'NO CAYÓ: resta; dio $r y sobra'; } && ok "rci: no confunde la prueba que no cae con las que caen a su lado" || bad "rci: dio por caída una prueba por lo que dicen las de al lado; rc=$r1 got: $o1"

# La batería se muere contra la base antes de llegar a la prueba nueva: eso no es verla caer.
rci_rama fix/muere fix/suma; echo 'echo $(($1 + $2))' > "$RCIR/lib.sh"; rci_suite '[ -f lib.sh ] || { echo "falta lib.sh"; exit 1; }
r=$(bash lib.sh 2 3); [ "$r" = 5 ] || mal "suma con la biblioteca"'; rci_guarda muere; rci_pr "$(rci_rev ok)"; o1="$(rci)"; r1=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q 'NO CAYÓ: suma con la biblioteca' && printf '%s' "$o1" | grep -q 'Última línea: falta lib.sh'; } && ok "rci: si la batería muere antes de llegar a la prueba, no cuenta como caída y se ve en qué murió" \
  || bad "rci: dio por caída una prueba que nunca corrió; rc=$r1 got: $o1"

# La documentación pasa sin revisión, también si develop avanzó con pruebas de otros. El código que no toca pruebas la pide, y no hay nada que correr.
rci_rama docs/guía; echo hola > "$RCIR/guía.md"; rci_guarda nota; git -C "$RCIR" checkout -q develop; rci_suite "$RCI_IGUALES
$RCI_VIEJA
mal \"la de otro\""; rci_guarda otro; git -C "$RCIR" checkout -q docs/guía; rci_pr; o1="$(rci)"; r1=$?
rci_rama feat/lib docs/guía; echo x > "$RCIR/lib.sh"; rci_guarda lib; rci_pr "nada"; o2="$(rci)"; r2=$?; rci_pr "$(rci_rev "Sin prueba lib.sh: solo guarda una constante")"; o3="$(rci)"; r3=$?
{ [ $r1 = 0 ] && printf '%s' "$o1" | grep -q 'solo toca .md' && [ $r2 != 0 ] && printf '%s' "$o2" | grep -q 'no trae su revisión' && [ $r3 = 0 ] && ! printf '%s' "$o3" | grep -qE 'batería corrida|la de otro'; } \
  && ok "rci: un PR de documentación pasa solo; uno de código sin pruebas pide su revisión y con ella pasa" || bad "rci: pidió revisión a la documentación, o dejó pasar código sin ella; rc=$r1/$r2/$r3 got: $o1 / $o2 / $o3"

# Un PR cambia dos archivos y no trae pruebas: la revisión dice de cada uno qué prueba lo defiende o por qué ninguna. El motivo no se juzga.
rci_rama feat/dos docs/guía; echo 'echo $(($1 + $1 + 0))' > "$RCIR/calc.sh"; echo y > "$RCIR/otra.sh"; rci_guarda dos; r=""; o1=""
for _d in "Defiende calc.sh: suma ceros" "Defiende calc.sh: suma cer
Sin prueba otra.sh: es un dato" "Sin prueba otra.sh:
Defiende calc.sh: suma ceros" "Defiende calc.sh: suma ceros
Sin prueba otra.sh: es un dato"; do rci_pr "$(rci_rev "$_d")"; o="$(rci)"; r="$r$? $(printf '%s' "$o" | sed -n 's/^  · //p' | tr '\n' ',')| "; done
[ "$r" = "1 otra.sh: sin explicar,| 1 calc.sh: cita una prueba que no existe: suma cer,| 1 otra.sh: sin explicar,| 0 | " ] && ok "rci: código sin pruebas nuevas → nombra el archivo que la revisión no explica y la prueba citada que no existe; con todos explicados, pasa" \
  || bad "rci: dejó pasar código sin explicar qué lo defiende, o no aceptó la explicación completa; got: $r"

# Borrar una prueba se revisa, y no hay nada que correr contra la base.
rci_rama chore/quita; rci_suite "$RCI_IGUALES
$RCI_VIEJA"; rci_guarda quita; rci_pr "nada"; o1="$(rci)"; r1=$?; rci_pr "$(rci_rev "La borré por repetida.")"; o2="$(rci)"; r2=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -qx '  D.la de otro' && [ $r2 = 0 ] && ! printf '%s' "$o2" | grep -q 'batería corrida'; } && ok "rci: un PR que borra una prueba la nombra, pide la revisión y no la corre" \
  || bad "rci: no pidió revisión al que borra una prueba, o la quiso correr; rc=$r1/$r2 got: $o1 / $o2"

# Con registro y sin adaptador nadie puede decir qué pruebas toca: se detiene, no da por bueno.
rci_rama fix/sinadap; git -C "$RCIR" rm -q .claude/estandar-pruebas-adaptador.sh; rci_guarda sinadap; rci_pr "$(rci_rev "Sin prueba .claude/estandar-pruebas-adaptador.sh: sobraba")"; o1="$(rci)"; r1=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q 'falta su adaptador'; } && ok "rci: con registro y sin adaptador se detiene" || bad "rci: sin adaptador dio por bueno el PR; rc=$r1 got: $o1"
rm -rf "$RCIT"

# Lo que ve el PR es el estado que el pipeline deja en el commit. Se corren los pasos que lo publican, tomados de ci.yml, sobre un commit con el
# verde de una corrida anterior: el primero del job, donde se queda una corrida cortada, y el último, con cada resultado que le puede llegar.
RCIE="$(mktemp -d "${TMPDIR:-/tmp}/brain-rcie.XXXXXX")"; mkdir -p "$RCIE/bin"
cat > "$RCIE/bin/gh" <<'GH'
#!/bin/bash
# guarda el estado como GitHub: uno por contexto, el último; rechaza otro valor o una descripción de más de 140 caracteres
[ "$1 $2 $3" = "api --silent repos/ana/app/statuses/c0c0c0c" ] || exit 1
shift 3; while [ $# -gt 1 ]; do [ "$1" = -f ] && printf -v "${2%%=*}" %s "${2#*=}"; shift 2; done
case "$state" in error|failure|pending|success) ;; *) exit 1 ;; esac; [ "${#description}" -le 140 ] || exit 1
echo "$state $target_url" > "$RCIE/$context"
GH
chmod +x "$RCIE/bin/gh"
rci_paso() { N="$1" perl -0777 -ne '/^  revision-de-pruebas:\n(.*?)(?=^  \S|\z)/ms or exit; my (undef, @p) = split /^      - /m, $1; print $1 if $p[$ENV{N}] =~ /^ {8}run: \|\n((?: {10}.*\n?)*)/m' "$SCRIPT_DIR/../.github/workflows/ci.yml" > "$RCIE/paso"
  RCIE="$RCIE" PATH="$RCIE/bin:$PATH" GITHUB_REPOSITORY=ana/app GITHUB_SHA=c0c0c0c CORRIDA=https://foro/corrida/7 RESULTADO="$2" bash -e "$RCIE/paso"; }
echo "success https://foro/corrida/6" > "$RCIE/revision-escrita"; rci_paso 0 ""; r="$(cat "$RCIE/revision-escrita")"
for _r in success failure cancelled skipped ""; do echo "success https://foro/corrida/6" > "$RCIE/revision-escrita"; rci_paso -1 "$_r"; r="$r | ${_r:-nada}: $(cat "$RCIE/revision-escrita")"; done
[ "$r" = "$(printf '%s' "pending @ | success: success @ | failure: failure @ | cancelled: error @ | skipped: error @ | nada: error @" | sed 's#@#https://foro/corrida/7#g')" ] \
  && ok "rci: el commit queda en verde solo si la revisión pasó; cortada, cancelada o fallida no conserva el verde anterior, y la liga lleva a la corrida" || bad "rci: el estado del commit no dice lo que pasó en la corrida; got: $r"
rm -rf "$RCIE"

# Quien integra un PR que agrega o cambia pruebas cita en el squash su rojo contra el código anterior; si solo trae código, no se le pide.
echo ""
CPGLAB="$(mktemp -d)"
( set -e; cd "$CPGLAB"
  git init -q --bare origin.git
  git clone -q origin.git work; cd work
  git config user.email t@t; git config user.name t
  mkdir -p tests docs .claude; echo 'exit 0' > tests/test-de-antes.sh; audita() { (. .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas) | sed "s/$/	Q1	CONSERVAR	corrido	hoy/" > docs/registro-pruebas.tsv; }
  echo 'adaptador_listar_pruebas() { for f in tests/*.sh; do printf "%s\t%s\n" "$(cksum < "$f" | cut -d" " -f1)" "$f"; done; }' > .claude/estandar-pruebas-adaptador.sh; audita; git add .; git commit -q -m seed; git branch -M develop; git push -q origin develop
  git checkout -q -b feat/agrega;  echo 'exit 0' > tests/test-nuevo.sh; audita; git add .; git commit -q -m prueba; git push -q origin feat/agrega
  git checkout -q -b feat/cambia develop; echo 'exit 0 # más' > tests/test-de-antes.sh; audita; git commit -qam prueba; git push -q origin feat/cambia
  git checkout -q -b feat/sin-prueba develop; echo y > lib.sh; git add .; git commit -q -m codigo; git push -q origin feat/sin-prueba
  git checkout -q develop ) >/dev/null 2>&1
mkdir -p "$CPGLAB/bin"; printf '#!/bin/sh\nprintf %%s \047{"target_branch":"develop","pipeline":null}\047\n' > "$CPGLAB/bin/glab"; printf '#!/bin/sh\nexit 0\n' > "$CPGLAB/bin/gitleaks"; chmod +x "$CPGLAB/bin"/*
cpgrun() { ( cd "$CPGLAB/work"; { git rev-parse "origin/$1"; echo "Sin prueba lib.sh: de juguete"; } > ../revision.md; PATH="$CPGLAB/bin:$PATH" bash "$CS" --id 1 --forge glab --branch "$1" --revision ../revision.md --message "feat: algo
$2" --dry-run 2>&1; printf 'RC=%s\n' "$?" ) | LC_ALL=C tr -s '[:space:]' ' '; }

for _c in feat/agrega:test-nuevo.sh feat/cambia:test-de-antes.sh; do
  o1="$(cpgrun "${_c%%:*}" "")"; o2="$(cpgrun "${_c%%:*}" "Contraprueba: tests/${_c#*:} - FAIL en el aserto 1 contra develop")"
  { printf '%s' "$o1" | grep -q "tests/${_c#*:}.*no trae su contraprueba" && ! printf '%s' "$o1" | grep -qE 'RC=0| merge 1 ' && printf '%s' "$o2" | grep -q ' merge 1 .*RC=0'; } \
    && ok "contraprueba-gate: ${_c%%:*} → sin la cita se detiene y nombra la prueba; con ella, integra" || bad "contraprueba-gate: ${_c%%:*} entró sin citar su contraprueba, o no entró con ella; got: $o1 / $o2"
done

o="$(cpgrun feat/sin-prueba '')"
printf '%s' "$o" | grep -q ' merge 1 .*RC=0' && ok "contraprueba-gate: slice sin pruebas nuevas → no exige cita" || bad "contraprueba-gate: exigió cita a un slice sin pruebas nuevas: $o"
rm -rf "$CPGLAB"

# ─────────────────────────────────────────────────────────────────────────────
# Un repo que nunca auditó sus pruebas: lo que se programa de aquí en adelante lleva su fila; lo de antes se cuenta y no estorba. Se corre
# cerrar-slice.sh en --dry-run: si llega a armar el merge, dejó pasar. El foro solo dice que el PR va a develop y que no tiene CI.
echo ""
echo "== (ln) lo nuevo se audita en cualquier repo =="
LN="$(mktemp -d "${TMPDIR:-/tmp}/brain-ln.XXXXXX")"; mkdir -p "$LN/bin" "$LN/repo/tests"; cp -R "$SCRIPT_DIR/skills" "$HOOKS" "$LN/"
printf '#!/bin/sh\nexit 0\n' > "$LN/bin/gitleaks"; printf '#!/bin/sh\ncase "$*" in *baseRefName*) echo develop ;; *checks*) echo "[]" ;; *) exit 1 ;; esac\n' > "$LN/bin/gh"; chmod +x "$LN/bin/"*
ln_git() { git -C "$LN/repo" "$@" >/dev/null 2>&1; }
ln_pon() { echo "echo $1" > "$LN/repo/$1"; ln_git add -A; GIT_AUTHOR_DATE="$(( $(date +%s) - ${2:-0} * 86400 )) +0000" ln_git commit -m "$1"; }     # <archivo> [hace cuántos días]
ln_corte() { sed "s/^CORTE_AUDITORIA=.*/CORTE_AUDITORIA='$1'/" "$SCRIPT_DIR/skills/cerrar-slice/pruebas-del-pr.sh" > "$LN/skills/cerrar-slice/pruebas-del-pr.sh"; }
ln_audita() { (cd "$LN/repo"; mkdir -p docs; . .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas | grep "$1\$" | sed 's/$/	Q1	CONSERVAR	corrido	hoy/' >> docs/registro-pruebas.tsv); ln_git add -A; ln_git commit -m "fila de $1"; }
ln_cierra() { ( cd "$LN/repo"; { git rev-parse HEAD; echo 'Sin prueba lib.sh: de juguete'; } > ../rev; PATH="$LN/bin:$PATH" bash "$LN/skills/cerrar-slice/cerrar-slice.sh" --id 1 --forge gh --branch "$(git rev-parse --abbrev-ref HEAD)" ${1---revision ../rev} --dry-run --message 'x
Contraprueba: corrida' > ../log 2>&1 ) && printf 'entra ' || printf 'no '; sed -n '/^FRENO/,$s/^  · \([^ ]*\).*/\1/p' "$LN/log" | tr '\n' ' '; }     # si entra, y qué pruebas frenan
ln_git init -b develop; ln_git config user.email t@t; ln_git config user.name t; for _t in a b c; do ln_pon tests/$_t.sh 60; done

# Sin adaptador nadie sabe qué pruebas hay: si el PR trae una, se detiene y dice cómo ponerlo; si no trae, no estorba.
ln_git checkout -b feat/codigo; ln_pon lib.sh; o1="$(ln_cierra)"; ln_git checkout -b feat/sinadap develop; ln_pon tests/d.sh; o2="$(ln_cierra)"
{ [ "$o1" = "entra " ] && [ "$o2" = "no " ] && grep -q "cp .*/adaptador-dotnet.sh .claude/estandar-pruebas-adaptador.sh" "$LN/log" && [ -f "$(sed -n 's/.*: cp \(.*adaptador-dotnet.sh\) .*/\1/p' "$LN/log")" ]; } \
  && ok "ln: repo sin adaptador → un PR con pruebas se detiene y dice cómo ponerlo; uno sin pruebas entra" || bad "ln: sin adaptador dejó pasar pruebas, no dijo cómo ponerlo o frenó código; got: $o1/ $o2/ $(tail -2 "$LN/log")"

# En ese mismo repo, un PR que cambia una prueba vieja y borra otra: tampoco entra; y a quien le falta la revisión se le dice cuáles tocó.
ln_git checkout -b feat/cambia-sinadap develop; ln_git rm tests/b.sh; ln_pon tests/a.sh; echo '# más' >> "$LN/repo/tests/a.sh"; ln_git commit -am mas
o1="$(ln_cierra)"; ln_cierra "" >/dev/null; o2="$(sed -nE 's/^  · (agrega|cambia|borra): /\1 /p' "$LN/log" | tr '\n' ' ')"
{ [ "$o1" = "no " ] && [ "$o2" = "cambia tests/a.sh borra tests/b.sh " ]; } && ok "ln: repo sin adaptador → cambiar una prueba vieja también se detiene, y quien no trae la revisión ve cuáles cambió y cuáles borró" \
  || bad "ln: sin adaptador dejó entrar la prueba cambiada, o no dijo cuáles tocó el PR; got: $o1/ $o2"

# Con adaptador, y sus tres pruebas viejas sin auditar: la nueva pide su fila; con ella entra y dice cuántas faltan.
ln_git checkout -b feat/adopta develop; mkdir -p "$LN/repo/.claude"; echo 'adaptador_listar_pruebas() { for f in tests/*.sh; do printf "%s\t%s\n" "$(cksum < "$f" | cut -d" " -f1)" "$f"; done; }' > "$LN/repo/.claude/estandar-pruebas-adaptador.sh"
ln_pon tests/d.sh; o1="$(ln_cierra)"; ln_audita tests/d.sh; o2="$(ln_cierra)"
{ [ "$o1" = "no tests/d.sh " ] && [ "$o2" = "entra " ] && grep -q '3 pruebas de antes de este PR siguen sin auditar' "$LN/log"; } && ok "ln: la prueba nueva pide su fila; las tres viejas no, y se dice que faltan" \
  || bad "ln: dejó pasar una prueba nueva sin fila, o frenó por las viejas; got: $o1/ $o2/ $(tail -4 "$LN/log")"

# Cambiar una prueba vieja la vuelve nueva. Una de otro lenguaje, que el adaptador no ve, se dice y no frena.
ln_git checkout -b feat/cambia; echo otra >> "$LN/repo/tests/a.sh"; ln_pon tests/pantalla.spec.js; o1="$(ln_cierra)"; ln_audita tests/a.sh; o2="$(ln_cierra)"; o3="$(sed -n '/parecen prueba y el adaptador no los lista/,$s/^  · //p' "$LN/log" | tr '\n' ' ')"
{ [ "$o1" = "no tests/a.sh " ] && [ "$o2" = "entra " ] && [ "$o3" = "tests/pantalla.spec.js " ]; } && ok "ln: cambiar una prueba vieja pide su fila; la que el adaptador no ve se nombra sin frenar" \
  || bad "ln: dejó pasar la prueba cambiada, frenó por la que el adaptador no ve o la calló; got: $o1/ $o2/ $o3"

# Una mini con semanas de trabajo: con el corte puesto, la prueba escrita antes no pide fila y la de después sí, también tras un rebase. Sin
# fecha no hay corte, y lo dice.
ln_git checkout -b DevelopAna develop; mkdir -p "$LN/repo/.claude"; git -C "$LN/repo" show feat/adopta:.claude/estandar-pruebas-adaptador.sh > "$LN/repo/.claude/estandar-pruebas-adaptador.sh"; ln_pon tests/antes.sh 20; ln_pon tests/despues.sh 1
o1="$(ln_cierra)"; grep -q 'el corte de auditoría no tiene fecha' "$LN/log" || o1="$o1 calló que no hay corte"; ln_corte "$(( $(date +%s) - 10 * 86400 ))"; o2="$(ln_cierra)"
ln_git checkout develop; ln_pon nota.md; ln_git checkout DevelopAna; _v="$(git -C "$LN/repo" rev-parse HEAD)"; ln_git rebase develop; [ "$(git -C "$LN/repo" rev-parse HEAD)" != "$_v" ] || o2="no hubo rebase"; o3="$(ln_cierra)"
{ [ "$o1" = "no tests/antes.sh tests/despues.sh " ] && [ "$o2" = "no tests/despues.sh " ] && [ "$o3" = "$o2" ]; } && ok "ln: lo escrito antes del corte no pide fila, aunque siga en una mini o la rebasen; lo de después, sí" \
  || bad "ln: el corte pidió fila a lo de antes, perdonó lo de después o se perdió con el rebase; got: $o1/ $o2/ $o3"
rm -rf "$LN"

# El adaptador de .NET que se copia a un repo: qué métodos son prueba, cómo se llaman y qué cambio caduca su fila.
echo ""
NET="$(mktemp -d "${TMPDIR:-/tmp}/brain-net.XXXXXX")"; cp -R "$SCRIPT_DIR/tests/fixtures/repo-dotnet/." "$NET"; touch "$NET/externo/.git"      # un submódulo: sus pruebas son de otro repo
net() { ( cd "$NET"; . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_listar_pruebas ); }
net_cambia() { local a; a="$(net)"; "$@"; net | LC_ALL=C sort > "$NET/.b"; printf '%s\n' "$a" | LC_ALL=C sort | LC_ALL=C comm -13 - "$NET/.b" | cut -f2 | LC_ALL=C sort | tr '\n' ' '; }     # las pruebas cuya huella no estaba antes
net_ed() { perl -0pi -e "$2" "$NET/$1"; }
r="$(net | cut -f2 | LC_ALL=C sort)"
[ "$r" = "$(cat "$NET/esperadas.txt")" ] && ok "net: lista cada prueba con su nombre, y no lo que solo lo parece" || bad "net: faltan pruebas o sobran; got: $(printf '%s\n' "$r" | diff "$NET/esperadas.txt" - | grep '^[<>]' | tr '\n' ' ')"

A=App.Tests/ReporteTests
r="$(net_cambia net_ed App.Tests/ReporteTests.cs 's/Assert.Equal\(3/Assert.Equal(4/')| $(net_cambia net_ed App.Tests/ReporteTests.cs 's/InlineData\("2026-01-31"/InlineData("2026-02-28"/')| $(net_cambia net_ed App.Tests/ReporteTests.cs 's/new\(2026, 1, 15\)/new(2026, 1, 16)/')"
[ "$r" = "$A.Filtra_por_año | $A.Acepta_fechas | App.Tests/App.Tests.ReporteTests.Repetida(int n) App.Tests/App.Tests.ReporteTests.Repetida(string s) $A.Acepta_fechas $A.Filtra_por_año " ] && ok "net: cambiar una prueba, o sus datos, caduca solo la suya; cambiar lo que comparte su clase, las de esa clase" \
  || bad "net: un cambio no caducó su prueba, o caducó de más; got: $r"

mkdir "$NET/App.Tests/Otra"; r="$(net_cambia net_ed App.Tests/ReporteTests.cs 's/esperado\n/esperado y algo más\n/; s/    (\[Fact\])/  $1/')| $(net_cambia mv "$NET/App.Tests/ReporteTests.cs" "$NET/App.Tests/Otra/Reporte.cs")| $(net_cambia net_ed App.Tests/Fabrica.cs 's/return 1/return 2/')| $(net_cambia net_ed App.Tests/Otra/Reporte.cs 's/Filtra_por_año/Filtra_por_mes/')"
[ "$r" = "| | | $A.Filtra_por_mes " ] && ok "net: un comentario, la sangría, mover el archivo o tocar otro archivo no caducan nada; cambiarle el nombre a la prueba, sí" || bad "net: caducó filas sin que cambiara la prueba, o no vio el cambio de nombre; got: $r"
rm -rf "$NET"

# ─────────────────────────────────────────────────────────────────────────────
# cortex-fetch: estados de auth + preservación de la última lectura real (contrato 2026-10-21).
# La matriz detallada (7 casos / 26 asserts) vive en macos/pruebas/ para re-correrla directo; aquí
# la invocamos como un gate. Solo macOS (cortex-fetch usa BSD `date`); en Linux su gemelo se prueba aparte.
echo ""
case "$(uname)" in Darwin) _wd=macos ;; Linux) _wd=src ;; *) _wd="" ;; esac
if [ -n "$_wd" ]; then for _q in auth stats; do   # auth: 4 estados y conserva la última lectura · stats: agregados incrementales por archivo
  CF_OUT="$(bash "$SCRIPT_DIR/../$_wd/pruebas/cortex-fetch-$_q.test.sh" 2>&1)" \
    && ok "cortex-fetch ($_wd) $_q: $(printf '%s' "$CF_OUT" | grep -o 'PASS=[0-9]*' | tail -1)" \
    || bad "cortex-fetch FALLÓ ($_wd, $_q): $(printf '%s' "$CF_OUT" | grep -E '✗|FAIL=' | tr '\n' ' ')"
done; else echo "  SKIP cortex-fetch: sin matriz para $(uname)"; fi
if [ "$_wd" = macos ] && command -v swiftc >/dev/null 2>&1; then   # el widget real de la Mac ante una lectura que no se pudo refrescar
  LV_OUT="$(bash "$SCRIPT_DIR/../macos/pruebas/lectura-vieja.test.sh" 2>&1)" \
    && ok "widget macOS: una lectura vieja se muestra con su cuenta y antigüedad; error solo si no hay números" \
    || bad "widget macOS FALLÓ ante una lectura vieja: $(printf '%s' "$LV_OUT" | tr '\n' ' ' | cut -c1-300)"
else echo "  SKIP widget macOS: solo en macOS con swiftc"; fi
# Recorridos completos de una persona con el producto, sobre un HOME falso (corren igual en macOS y en Linux)
_recorrido() { REC_OUT="$(bash "$SCRIPT_DIR/../$1.test.sh" 2>&1)"; }
_fallas() { printf '%s' "$REC_OUT" | tr '\n' ' ' | cut -c1-400; }
case "$(uname)" in Darwin|Linux) command -v node >/dev/null 2>&1 && _hay=1 || _hay= ;; *) _hay= ;; esac
if [ -n "$_hay" ]; then
  _recorrido src/pruebas/instalar-desinstalar \
    && ok "recorrido: instalar con el one-liner, ver su cuota, reinstalar y desinstalar sin dejar rastro" \
    || bad "recorrido FALLÓ al instalar, reinstalar o desinstalar: $(_fallas)"
  _recorrido src/pruebas/boton-actualizar \
    && ok "recorrido: el botón ⬆ de cada widget deja lo último sin perder ni mover lo de la persona" \
    || bad "recorrido FALLÓ con el botón de actualizar: $(_fallas)"
  _recorrido src/pruebas/cambio-de-cuenta \
    && ok "recorrido: al entrar con otra cuenta el widget muestra la suya, y con la lectura fallando no insiste" \
    || bad "recorrido FALLÓ al cambiar de cuenta: $(_fallas)"
  _recorrido brain/tests/recorridos/contexto-lleno \
    && ok "recorrido: se llena el contexto → aviso, checkpoint, /compact, despierta sola y sigue; también la segunda vez" \
    || bad "recorrido FALLÓ al llenarse el contexto: $(_fallas)"
  _recorrido brain/tests/recorridos/cerrar-un-slice \
    && ok "recorrido: abrir el PR, esperar el CI, integrar en un commit con su traza y quedar limpio; en rojo no entra nada" \
    || bad "recorrido FALLÓ al cerrar un slice: $(_fallas)"
  _recorrido brain/tests/recorridos/cambiar-de-maquina \
    && ok "recorrido: un master sigue en otra compu y vuelve con lo avanzado, sin perder un mensaje" \
    || bad "recorrido FALLÓ al cambiar de máquina: $(_fallas)"
else echo "  SKIP recorridos: necesitan node en macOS o Linux"; fi
# la lógica del widget de Windows que no toca la pantalla corre en cualquier sistema con el SDK de .NET
if command -v dotnet >/dev/null 2>&1; then
  WL_OUT="$(dotnet run --project "$SCRIPT_DIR/../windows/pruebas/logica" 2>&1)" \
    && ok "widget Windows, lógica: $(printf '%s' "$WL_OUT" | grep -o 'PASS=[0-9]*')" \
    || bad "widget Windows FALLÓ en su lógica: $(printf '%s' "$WL_OUT" | grep -E '✗|error|FAIL=' | tr '\n' ' ' | cut -c1-300)"
else echo "  SKIP widget Windows: sin el SDK de .NET"; fi

# el recorrido del .exe solo vale en un Windows real; cómo prepararlo, en la cabecera de windows/pruebas/recorrido.ps1
if [ -f /c/cortex-pruebas/Cortex.exe ] && command -v powershell >/dev/null 2>&1; then
  WR_OUT="$(powershell -NoProfile -ExecutionPolicy Bypass -File "$SCRIPT_DIR/../windows/pruebas/recorrido.ps1" 2>&1)" \
    && ok "widget Windows, recorrido: instalar sin clonar, jq que bash no ejecuta, venir de un widget anterior y desinstalar" \
    || bad "recorrido FALLÓ con el .exe en Windows: $(printf '%s' "$WR_OUT" | grep -aE 'FALLA|DIFERENTE|resultado:' | tr '\r\n' '  ' | cut -c1-300)"
else echo "  SKIP recorrido del .exe: solo en Windows con C:\\cortex-pruebas preparada"; fi

# control-gui-remota-por-ssh en Windows: lo que despacha a la sesión del usuario no le abre una terminal encima
if command -v pwsh >/dev/null 2>&1; then
  WS_OUT="$(pwsh -NoProfile -NonInteractive -File "$SCRIPT_DIR/tests/win-ssh/sin-ventana.ps1" -Kit "$SCRIPT_DIR/skills/control-gui-remota-por-ssh/win" </dev/null 2>&1)" \
    && ok "win-ssh: ningún script del kit abre una terminal en la pantalla que va a capturar o manejar" \
    || bad "win-ssh FALLÓ: un script del kit abriría una terminal encima: $(printf '%s' "$WS_OUT" | grep -E 'FALLA|despachan' | tr '\n' ' ' | cut -c1-300)"
else echo "  SKIP win-ssh sin ventana: sin pwsh"; fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (vj) install.sh SIEMPRE deja contents/version.json en el paquete YA instalado =="
# Reproduce el bug REAL (evidencia: cachy, plasmoid en 0.2.352 sin version.json → el botón de
# auto-update nunca aparece): `kpackagetool6 -u` es un NO-OP si `KPlugin.Version` (metadata.json) no
# cambió -- y nada la bumpea en cada release (gotcha ya documentado en cortex.md#39, nunca antes
# probado). Un plasmoid instalado/actualizado alguna vez con un kpackagetool6 real que no recopia se
# queda SIN version.json PARA SIEMPRE: install.sh lo escribe en el árbol FUENTE y lo borra ahí mismo
# tras "empaquetar" (es temporal, no se versiona) -- si kpackagetool6 no lo copió al DESTINO, no
# queda en ningún lado. Este probe stubea kpackagetool6 como ese NO-OP (registra la llamada, no toca
# el destino) y comprueba que el instalador, aun así, garantiza version.json en el paquete instalado.
# install.sh usa `install -D` (GNU); el BSD install de macOS no lo soporta y el instalador tronaría antes
# del paso de version.json. Resuelve un dir con un `install` que acepte -D para el PATH del probe: ninguno
# si el del sistema ya sirve (Linux/CI), o un shim a `ginstall` (homebrew-coreutils). Sin ninguno → SKIP
# (el gate real corre en CI/Linux, donde /usr/bin/install es GNU); nunca un FAIL por falta de herramienta.
VJ_GNU_DIR="__none__"; _vjp="$(mktemp -d "${TMPDIR:-/tmp}/brain-vjp.XXXXXX")"
if install -D -m 0644 /dev/null "$_vjp/sys/x" 2>/dev/null; then VJ_GNU_DIR=""
elif command -v ginstall >/dev/null 2>&1; then
  mkdir -p "$_vjp/bin"; ln -sf "$(command -v ginstall)" "$_vjp/bin/install"; VJ_GNU_DIR="$_vjp/bin"
fi
if [ "$VJ_GNU_DIR" = "__none__" ]; then
  echo "  SKIP vj: sin 'install -D' (GNU coreutils); el gate real corre en CI/Linux"; rm -rf "$_vjp"
else
  VJROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-vj.XXXXXX")"
  VJHOME="$VJROOT/home"; VJSTUBS="$VJROOT/stubs"; mkdir -p "$VJHOME" "$VJSTUBS"
  VJPLASMOID_ID="$(grep -m1 '^PLASMOID_ID=' "$ROOT/install.sh" | sed -E 's/^PLASMOID_ID="([^"]+)".*/\1/')"
  VJCALLS="$VJROOT/kpt-calls.log"; : > "$VJCALLS"

  # Pre-siembra un install "viejo" (como el de cachy): el paquete YA vive en destino, con TODO el
  # contenido actual EXCEPTO version.json -- justo lo que deja un kpackagetool6 -u que nunca copió
  # ese archivo a esa máquina.
  VJDEST="$VJHOME/.local/share/plasma/plasmoids/$VJPLASMOID_ID/contents"
  mkdir -p "$VJDEST"
  cp -R "$ROOT/src/plasmoid/contents/." "$VJDEST/"
  rm -f "$VJDEST/version.json"

  # Stub de kpackagetool6: `-l` responde "ya está instalado" (fuerza la rama `-u`); CUALQUIER llamada
  # solo se registra y sale 0, SIN tocar el destino -- exactamente lo que hace el kpackagetool6 REAL
  # cuando KPlugin.Version no cambió. Si install.sh depende de que kpackagetool6 haga la copia, este
  # probe lo demuestra sin Plasma/red real (mismo patrón que src/term-broker/probe-instalador.sh).
  cat > "$VJSTUBS/kpackagetool6" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$VJCALLS"
case " \$* " in *" -l "*) echo "$VJPLASMOID_ID" ;; esac
exit 0
EOF
  for s in systemctl ccusage npm kquitapp6 kstart plasmashell claude; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$VJSTUBS/$s"
  done
  chmod +x "$VJSTUBS"/*

  ( export HOME="$VJHOME"; export PATH="$VJSTUBS${VJ_GNU_DIR:+:$VJ_GNU_DIR}:/usr/bin:/bin"
    cd "$ROOT" && bash ./install.sh --no-brain --no-claude-code --no-reload-shell ) \
    > "$VJROOT/out.txt" 2>&1
  VJ_RC=$?

  if [ "$VJ_RC" -eq 0 ] && grep -q -- ' -u ' "$VJCALLS" && jq -e '(.sha|length > 0) and (.date|length > 0)' "$VJDEST/version.json" >/dev/null 2>&1; then
    ok "vj: actualizar un plasmoid cuyo kpackagetool6 -u no copia nada deja igual su version.json"
  else
    bad "vj: version.json SIGUE ausente del paquete instalado tras -u (rc=$VJ_RC, $(tail -1 "$VJROOT/out.txt")) -- sin él no hay auto-update"
  fi
  rm -rf "$VJROOT" "$_vjp"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (contraprueba) una prueba nueva tiene que fallar contra la base =="
# Repo de prueba: la base tiene suma() con el bug (resta) y HEAD lo arregla. test-suma.sh mide el efecto
# (suma 2 3 = 5); test-taut.sh no puede fallar. contraprueba.sh corre cada una contra la base.
CPB_SH="$SCRIPT_DIR/skills/cerrar-slice/contraprueba.sh"
CPB="$(mktemp -d "${TMPDIR:-/tmp}/tb-contraprueba.XXXXXX")"
(
  cd "$CPB" && git init -q && git config user.email t@t && git config user.name t \
  && printf 'suma() { echo $(( $1 - $2 )); }\n' > lib.sh && git add lib.sh && git commit -qm base \
  && git tag base \
  && printf 'suma() { echo $(( $1 + $2 )); }\n' > lib.sh && git commit -qam arreglo \
  && printf '. ./lib.sh\n[ "$(suma 2 3)" = 5 ]\n' > test-suma.sh \
  && printf '. ./lib.sh\n[ 1 = 1 ]\n' > test-taut.sh
) >/dev/null 2>&1
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'bash test-suma.sh' -- test-suma.sh 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$o" | grep -q "FALLA contra base" && ( cd "$CPB" && bash test-suma.sh ) \
  && ok "contraprueba: la prueba que mide el efecto falla contra la base (sale 0 y lo dice)" \
  || bad "contraprueba: la prueba buena no se vio fallar contra la base (rc=$rc): $o"
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'bash test-taut.sh' -- test-taut.sh 2>&1)"; rc=$?
[ "$rc" = 1 ] && printf '%s' "$o" | grep -q "PASA contra base" \
  && ok "contraprueba: la prueba que no puede fallar se rechaza (sale 1)" \
  || bad "contraprueba: la tautología no se rechazó (rc=$rc): $o"
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'bash test-suma.sh | tail -n 5' -- test-suma.sh 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$o" | grep -q "FALLA contra base" \
  && ok "contraprueba: un comando con tubería no esconde el rojo de la prueba" \
  || bad "contraprueba: la tubería del comando escondió el rojo (rc=$rc): $o"
o="$(bash "$CPB_SH" --repo "$CPB" --base base --cmd 'true' -- no-existe.sh 2>&1)"; rc=$?
[ "$rc" = 2 ] && ok "contraprueba: un archivo de prueba inexistente es error de uso (sale 2)" \
  || bad "contraprueba: archivo inexistente rc=$rc (esperaba 2): $o"
r=""; for c in 'no-existe-este-comando' 'bash no-existe.sh | tail -n 5'; do bash "$CPB_SH" --repo "$CPB" --base base --cmd "$c" -- test-suma.sh >/dev/null 2>&1; rc=$?; [ "$rc" = 2 ] || r="$r [$c: rc=$rc]"; done
[ -z "$r" ] && ok "contraprueba: un comando que no se pudo ejecutar no cuenta como rojo (sale 2)" \
  || bad "contraprueba: dio por contraprueba un comando que nunca corrió:$r"
[ "$(git -C "$CPB" worktree list | wc -l | tr -d ' ')" = 1 ] \
  && ok "contraprueba: no deja worktrees montados" \
  || bad "contraprueba: dejó worktrees: $(git -C "$CPB" worktree list)"
rm -rf "$CPB"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (lint) la suite no llama a comandos que no existen =="
_noex="$(grep -E "test-brain\.sh: (line|línea) [0-9]+: .*(command not found|no se encontró la orden|orden no encontrada)" "$ERRLOG" | sort -u)"
[ -z "$_noex" ] \
  && ok "lint: todos los comandos que usa la suite existen (ningún aserto pasa por una salida vacía de un helper borrado)" \
  || bad "lint: la suite llama a comandos que no existen, y sus asertos prueban el vacío: $_noex"

echo ""
echo "== (lint) ninguna prueba vive DESPUÉS de la línea del resultado =="
# Una prueba (ok/bad) tras `echo ==> resultado` CORRE pero NO cuenta en el resumen → un fallo ahí daría
# 0 FAIL en falso (caso real: la b1c de week_start quedó tras el resumen al integrar la cuota, 020e3ae).
_self="$SCRIPT_DIR/test-brain.sh"
_rline=$(grep -n 'echo "==> resultado:' "$_self" 2>/dev/null | tail -1 | cut -d: -f1)
_tras=$(awk -v n="${_rline:-0}" 'NR>n && /^[[:space:]]*(ok|bad) "/ {c++} END{print c+0}' "$_self")   # sin esa línea, cuentan todas
[ "$_tras" = 0 ] \
  && ok "lint: no hay pruebas (ok/bad) después de la línea del resultado (todas cuentan en el resumen)" \
  || bad "lint: $_tras prueba(s) ok/bad DESPUÉS del resumen → corren pero no cuentan; muévelas antes de 'echo ==> resultado'"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
PASS=$(grep -c '^OK$'  "$CALLLOG" 2>/dev/null); PASS="${PASS:-0}"
FAIL=$(grep -c '^BAD$' "$CALLLOG" 2>/dev/null); FAIL="${FAIL:-0}"
echo "==> resultado: $PASS PASS · $FAIL FAIL"
[ "$FAIL" -eq 0 ]
