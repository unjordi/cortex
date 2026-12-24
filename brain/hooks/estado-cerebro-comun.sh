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
