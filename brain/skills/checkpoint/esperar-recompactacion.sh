#!/usr/bin/env bash
# esperar-recompactacion.sh — AUTO-WAKE: que el Claude que acaba de compactar se despierte SOLO.
#
# Lo lanza el skill `checkpoint` (nivel COMPLETO) con Bash run_in_background, ANTES del mensaje final con el
# /compact, SOLO cuando el checkpoint precede un /compact. Vigila el MARCADOR por session_id que `rehidratar-hilo`
# TOCA en el SessionStart(source=compact) de la sesión YA compactada. La tarea de fondo SOBREVIVE al compact y su
# task-notification re-invoca la sesión nueva (mismo session_id/task-id), con rehidratar-hilo ya corrido → al ver
# el marcador imprime la orden de releer el hilo y seguir, y el Claude compactado retoma el §SIGUIENTE sin que el
# usuario lo reactive.
#
# El MARCADOR se keya SOLO por session_id (único), NO por repo: `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/state/
# wake-postcompact/<sid>` — el mismo cálculo que rehidratar-hilo. Así despierta aunque el master esté parado en un
# worktree o en otro repo (el cwd ya no entra en la ruta). Si vence el TOPE sin compact, el texto ORDENA no hacer
# nada (la task-notification re-invoca igual al terminar: "sale callado" no existe).
set -u

SID="${CLAUDE_CODE_SESSION_ID:-}"
[ -n "$SID" ] || { echo "esperar-recompactacion: sin CLAUDE_CODE_SESSION_ID — no puedo vigilar por sesión; no hago nada."; exit 0; }
sid=$(printf '%s' "$SID" | tr -c 'A-Za-z0-9_-' '_')
MARK="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/state/wake-postcompact/$sid"
mkdir -p "$(dirname "$MARK")" 2>/dev/null || true

_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }   # GNU primero: su `stat -f` imprime basura
base=$(_mtime "$MARK"); case "$base" in ''|*[!0-9]*) base=0 ;; esac

TOPE="${ESPERAR_RECOMPACT_TOPE_S:-1800}"; case "$TOPE" in ''|*[!0-9]*|0) TOPE=1800 ;; esac   # tope sin compact (30 min)
POST="${ESPERAR_RECOMPACT_POST_S:-60}";   case "$POST" in ''|*[!0-9]*) POST=60 ;; esac       # colchón tras ver el marcador
PASO="${ESPERAR_RECOMPACT_PASO_S:-5}";    case "$PASO" in ''|*[!0-9]*|0) PASO=5 ;; esac       # intervalo de sondeo
start=$(date +%s); case "$start" in ''|*[!0-9]*) exit 0 ;; esac                               # sin date → fail-safe silencioso

while :; do
  now=$(date +%s); case "$now" in ''|*[!0-9]*) now=$start ;; esac
  if [ $(( now - start )) -ge "$TOPE" ]; then
    # TOPE vencido SIN compact. La task-notification re-invoca la sesión igual al salir, así que el texto debe
    # ORDENAR no hacer nada (no «sigue como ibas», que invita a trabajar sin que haya pasado un compact).
    echo "esperar-recompactacion: vencí el tope (~$((TOPE/60)) min) y el marcador no cambió. No hubo compactación. No hagas nada ni le escribas al usuario; termina el turno."
    exit 0
  fi
  cur=$(_mtime "$MARK"); case "$cur" in ''|*[!0-9]*) cur=0 ;; esac
  if [ "$cur" -gt "$base" ]; then
    # rehidratar-hilo tocó el marcador en el SessionStart post-compact → la compactación ocurrió.
    sleep "$POST"
    echo "✅ COMPACTACIÓN TERMINADA — despierta solo. RELEE COMPLETO .claude/memory/hilo-mental-actual.md y CONTINÚA desde su §SIGUIENTE, sin esperar al usuario. (Si el detalle quedó fundido, corre antes el skill reconstruir-contexto.)"
    exit 0
  fi
  sleep "$PASO"
done
