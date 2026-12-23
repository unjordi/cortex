#!/usr/bin/env bash
# esperar-recompactacion.sh — AUTO-WAKE tras compactar (encargo de unjordi 2026-12-23: que el Claude que
# acaba de compactar se despierte SOLO, sin que él lo reactive).
#
# Lo lanza el skill `checkpoint` (nivel COMPLETO) con Bash run_in_background como ÚLTIMO acto, SOLO cuando el
# checkpoint precede un /compact. Vigila el MARCADOR por session_id que `rehidratar-hilo` TOCA en el
# SessionStart(source=compact) de la sesión YA compactada. Medido (claudio-master, Mac, 2026-12-23): una
# tarea de fondo lanzada ANTES del /compact SOBREVIVE al compact y su task-notification re-invoca la sesión
# NUEVA (mismo session_id, mismo task-id), con rehidratar-hilo ya corrido. Así, al ver el marcador, imprime
# la orden de releer el hilo y seguir → el Claude compactado retoma el §SIGUIENTE sin intervención.
#
# DOS cuidados (claudio): (1) el texto que imprime dice QUÉ hacer al despertar (releer el hilo + §SIGUIENTE);
# (2) si vence el TOPE sin compact (el usuario nunca pegó el /compact), sale con un texto NEUTRAL — NUNCA
# finge un «ya compactaste». Por session_id → dos masters compactando a la vez no se cruzan. STATE se computa
# IGUAL que en rehidratar-hilo (cortex_state_dir inline) para que ambos apunten al MISMO marcador.
set -u

SID="${CLAUDE_CODE_SESSION_ID:-}"
[ -n "$SID" ] || { echo "esperar-recompactacion: sin CLAUDE_CODE_SESSION_ID — no puedo vigilar por sesión; no hago nada."; exit 0; }
ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
STATE="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/state/$(printf '%s' "$ROOT" | cksum 2>/dev/null | awk '{print $1}')"
sid=$(printf '%s' "$SID" | tr -c 'A-Za-z0-9_-' '_')
MARK="$STATE/.wake-postcompact/$sid"
mkdir -p "$(dirname "$MARK")" 2>/dev/null || true

_mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null || echo 0; }
base=$(_mtime "$MARK"); case "$base" in ''|*[!0-9]*) base=0 ;; esac

TOPE="${ESPERAR_RECOMPACT_TOPE_S:-1800}"; case "$TOPE" in ''|*[!0-9]*|0) TOPE=1800 ;; esac   # tope sin compact (30 min)
POST="${ESPERAR_RECOMPACT_POST_S:-4}";    case "$POST" in ''|*[!0-9]*) POST=4 ;; esac        # colchón tras ver el marcador
PASO="${ESPERAR_RECOMPACT_PASO_S:-5}";    case "$PASO" in ''|*[!0-9]*|0) PASO=5 ;; esac       # intervalo de sondeo
start=$(date +%s); case "$start" in ''|*[!0-9]*) exit 0 ;; esac                               # sin date → fail-safe silencioso

while :; do
  now=$(date +%s); case "$now" in ''|*[!0-9]*) now=$start ;; esac
  if [ $(( now - start )) -ge "$TOPE" ]; then
    # TOPE vencido SIN compact → texto NEUTRAL (no despierta con un falso «ya compactaste»).
    echo "esperar-recompactacion: esperé un /compact ~$((TOPE/60)) min y no ocurrió (el marcador no cambió). Sin acción — no hubo compactación; sigue como ibas."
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
