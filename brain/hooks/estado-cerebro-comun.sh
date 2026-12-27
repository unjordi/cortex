#!/usr/bin/env bash
# Lib compartida: la ruta del dir de estado per-repo del cerebro (sellos de throttle/dedupe), FUERA del repo.
# Una sola definición para los hooks que escriben sellos (aviso-contexto, limpiar-impl-ramas) y sus tests,
# para que no driften. No crea el dir; solo lo calcula.

# cortex_state_dir <root> -> ${CLAUDE_CONFIG_DIR:-~/.claude}/state/<cksum del root>
# <root> es el mismo valor que el hook usa como ROOT (CLAUDE_PROJECT_DIR o `git rev-parse --show-toplevel`):
# el cksum se calcula sobre esa cadena, así que el llamador debe pasar el mismo root para casar la ruta.
cortex_state_dir() {
  printf '%s/state/%s' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" \
    "$(printf '%s' "$1" | cksum 2>/dev/null | awk '{print $1}')"
}

# cortex_raiz [pista] -> raíz del proyecto donde vive la memoria. CLAUDE_PROJECT_DIR es la carpeta donde arrancó la
# sesión; si es una SUBCARPETA del repo no tiene `.claude/memory` y los hooks callarían: entonces se sube al toplevel
# de git, solo si ahí sí está. En cualquier otro caso devuelve la carpeta de partida.
cortex_raiz() {
  local r="${CLAUDE_PROJECT_DIR:-${1:-}}" t
  [ -n "$r" ] || r="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  if [ ! -d "$r/.claude/memory" ]; then
    t="$(git -C "$r" rev-parse --show-toplevel 2>/dev/null)"
    [ -n "$t" ] && [ -d "$t/.claude/memory" ] && r="$t"
  fi
  printf '%s' "$r"
}

# ── ¿Hay un loop activo en esta sesión? Con uno, el auto-compact y el loop se encargan: nadie se detiene a pedir que compacten.
# Claude Code lo dice en `session_crons` del evento Stop: solo el loop que se auto-programa trae `loop:true`. Una tarea recurrente
# (`recurring:true`) no cuenta: `/loop <intervalo>` y un recordatorio llegan iguales. PostToolUse no recibe ese campo: ahí se lee la
# marca que dejó el último Stop, o la que deja ScheduleWakeup al armar o parar el loop.
# cortex_loop_anota <payload> <dir de estado> <sid>   (solo los eventos que lo saben cambian la marca)
cortex_loop_anota() {
  local v; v=$(printf '%s' "$1" | jq -r '
    if .hook_event_name == "Stop" or has("session_crons") then ([.session_crons[]? | select(.loop == true)] | length > 0)
    elif .tool_name == "ScheduleWakeup" then (.tool_input.stop != true)
    else empty end' 2>/dev/null)
  [ -n "$v" ] && find "$2/.loop.d" -type f -mtime +14 -delete 2>/dev/null   # las de sesiones que ya no volvieron
  case "$v" in
    true)  mkdir -p "$2/.loop.d" 2>/dev/null && : > "$2/.loop.d/$3" 2>/dev/null ;;
    false) rm -f "$2/.loop.d/$3" 2>/dev/null ;;
  esac
  return 0
}
cortex_loop_activo() { [ -n "$2" ] && [ -f "$1/.loop.d/$2" ]; }   # <dir de estado> <sid>
