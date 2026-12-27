#!/usr/bin/env bash
# arranque.sh <sección> — lo que comparten las secciones de la suite: un $HOME falso, los asertos, un PATH sin glab ni gh, y las
# ayudas del gate de delegación. Carga UNA sección en este proceso y termina con su línea de resultado; sin esa línea, la sección
# murió a medias y test-brain.sh la cuenta como falla. No toca tu ~/.claude: todo corre contra el $HOME falso, que se borra al final.
set -u

# HERMÉTICO: ninguna prueba debe alcanzar la carpeta REAL de sesiones (un publicar-roster o seed que herede
# CLAUDE_SESSIONS_DRIVE/_LOCAL del entorno escribiría datos de prueba en ~/claude-sessions).
unset CLAUDE_SESSIONS_DRIVE CLAUDE_SESSIONS_LOCAL 2>/dev/null || true

SECCION="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"   # brain/
HOOKS="$SCRIPT_DIR/hooks"
INSTALLER="$SCRIPT_DIR/install-brain.sh"
# cortex_state_dir: ruta determinista del dir de estado del cerebro, calculada IGUAL que los hooks (misma
# función), para que las baterías de sellos no la busquen con find (find encontraría otra cosa o nada).
. "$HOOKS/estado-cerebro-comun.sh" 2>/dev/null
unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE GITLAB_HOST   # la configuración de quien corre la suite no decide el resultado
unset CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID CLAUDE_INTEGRACION_BASE   # lo que una sesión de Claude le deja a sus comandos: con ellas, un script miraría el repo real

# Un archivo y no una variable: muchos asertos corren en un subshell, y lo que ahí se cuenta en una variable se pierde.
CALLLOG="$(mktemp "${TMPDIR:-/tmp}/brain-test-calllog.XXXXXX")"
ok()   { printf '  PASS: %s\n' "$1"; printf 'OK\n'  >> "$CALLLOG"; }
bad()  { printf '  FAIL: %s\n' "$1"; printf 'BAD\n' >> "$CALLLOG"; }

command -v jq >/dev/null 2>&1 || { echo "ERROR: se requiere jq para las pruebas"; exit 1; }
# Con jq 1.6, "jq -e" sin entrada sale en 0: un hook que no contestó pasaría por uno que contestó lo que debía. Aquí sale en 4, como en las versiones nuevas.
jq() {
  local a e="" o r
  for a; do case "$a" in --exit-status) e=1 ;; --*) ;; -*e*) e=1 ;; esac; done
  [ -n "$e" ] || { command jq "$@"; return; }
  o="$(command jq "$@")"; r=$?; [ -z "$o" ] || printf '%s\n' "$o"
  if [ "$r" -eq 0 ] && [ -z "$o" ]; then return 4; fi; return "$r"
}

FAKEHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-test.XXXXXX")"
ERRLOG="$(mktemp "${TMPDIR:-/tmp}/brain-test-err.XXXXXX")"; exec 3>&2 2>"$ERRLOG"
# Claude Code decide con lo que contesta un hook Y con su código de salida: si no es 0, tira la respuesta. Cada bash que corre un hook del MANIFEST
# anota aquí con cuál terminó (BASH_ENV se lee al arrancar; bash 3.2 todavía no sabe ahí qué script corre, y por eso el nombre se mira al salir).
SALIDAS="$FAKEHOME.salidas"; : > "$SALIDAS"
_hooks="$(awk '$2=="global" && $3=="hook" {printf "%s%s.sh", (n++ ? "|" : ""), $1}' "$HOOKS/MANIFEST")"; [ -n "$_hooks" ] || { echo "ERROR: el MANIFEST no trae hooks" >&2; exit 1; }
cat > "$FAKEHOME.env" <<EOF
case "\${0##*/}" in $_hooks) ;; *) [ "\${BASH_VERSINFO[0]}" -lt 4 ] && [ -z "\${BASH_EXECUTION_STRING:-}" ] || return 0 ;; esac
_sale() { local r=\$?; [ "\$r" -eq 0 ] || [ "\$BASH_SUBSHELL" -ne 0 ] || case "\${0##*/}" in $_hooks) echo "\${0##*/} salió con \$r" >> "$SALIDAS" ;; esac; return "\$r"; }
trap() { if [ "\${2:-}" = EXIT ] && [ "\$1" != - ]; then builtin trap "_sale; \$1" EXIT; else builtin trap "\$@"; fi; }
builtin trap _sale EXIT
EOF
export BASH_ENV="$FAKEHOME.env"
cleanup() { exec 2>&3; cat "$ERRLOG" >&2; rm -rf "$FAKEHOME" "$CALLLOG" "$ERRLOG" "$SALIDAS" "$BASH_ENV"; }
trap cleanup EXIT

# PATH="$SBIN" en lugar de /usr/bin:/bin: donde glab y gh viven en /usr/bin, un caso alcanzaba el foro real y se colgaba. Es un
# espejo de lo que cada máquina tiene ahí (con o sin jq), menos esos dos.
SBIN="$FAKEHOME/sandbox-bin"; mkdir -p "$SBIN"
for _d in /usr/bin /bin; do ln -s "$_d"/* "$SBIN/" 2>/dev/null; done   # lo que está en las dos se queda con la primera
rm -f "$SBIN/glab" "$SBIN/gh" "$SBIN/glab.exe" "$SBIN/gh.exe"
for _u in glab gh; do PATH="$SBIN" command -v "$_u" >/dev/null 2>&1 && { echo "ERROR: $_u sigue al alcance de las pruebas" >&2; exit 1; }; done
for _u in git awk grep sed; do PATH="$SBIN" command -v "$_u" >/dev/null 2>&1 || { echo "ERROR: falta $_u en el PATH de las pruebas" >&2; exit 1; }; done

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

. "$SECCION"

# Un comando que no existe da salida vacía, y una variable sin definir también: un aserto de "calla" o de "no encontró nada"
# pasaría sin haber probado nada.
_vacio="$(grep -F -e "$SECCION: " -e "$0: " "$ERRLOG" | grep -E "command not found|no se encontró la orden|orden no encontrada|unbound variable|variable sin asignar" | sort -u)"
[ -z "$_vacio" ] || bad "la sección usa algo que no existe, y sus asertos prueban el vacío: $_vacio"
_salidas="$(sort -u "$SALIDAS" | paste -sd, -)"
[ -z "$_salidas" ] || bad "un hook no terminó en 0, y Claude Code tira lo que contestó: $_salidas"
PASS=$(grep -c '^OK$' "$CALLLOG"); FAIL=$(grep -c '^BAD$' "$CALLLOG")
echo "==> sección: $PASS PASS · $FAIL FAIL"
[ "$FAIL" -eq 0 ]
