#!/usr/bin/env bash
# Alguien deja a un master en una compu, lo sigue en otra y vuelve a la primera con lo avanzado. Dos HOME falsos y
# una carpeta de nube: respaldo al cerrar sesión, publicación del widget, siembra y despertar, con los scripts reales.
set -uo pipefail
BRAIN="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
ID="aaaaaaaa-0000-4000-8000-$(printf '%012d' $$)"; NUBE="$T/nube"; mkdir -p "$NUBE" "$T/bin"
# La misma carpeta con otras mayúsculas, como pasa entre una Mac y un Linux (donde el disco las distingue)
[ -d "$T/NUBE" ] && otra=MiApp || otra=miapp
REPO_uno="$T/Users/ana/code/MiApp"; REPO_dos="$T/home/ana/code/$otra"
casa() { [ "$1" = uno ] && echo "$T/Users/ana" || echo "$T/home/ana"; }
repo() { [ "$1" = uno ] && echo "$REPO_uno" || echo "$REPO_dos"; }
for m in uno dos; do
  h="$(casa $m)"; mkdir -p "$h/.local/bin" "$h/.claude/projects"; cp "$BRAIN"/../bin/session-*.js "$h/.local/bin/"
  git -c init.defaultBranch=main init -q "$(repo $m)"; echo "$NUBE" > "$h/.claude/sessions-drive"
done
printf '#!/bin/bash\ncase "$1" in -ls) exit 1 ;; -dmS) echo "$PWD | $*" >> "$LANZA" ;; esac\n' > "$T/bin/screen"
printf '#!/bin/bash\necho "$MAQUINA"\n' > "$T/bin/hostname"; chmod +x "$T/bin/"*
en() { local m="$1"; shift; env -u CLAUDE_CONFIG_DIR -u CLAUDE_SESSIONS_LOCAL -u CLAUDE_PROJECTS_DIR HOME="$(casa "$m")" MAQUINA="$m" LANZA="$T/lanza-$m" CLAUDE_SESSIONS_DRIVE="$NUBE" DESPERTAR_ESPERA_S=0 PATH="$T/bin:$PATH" "$@"; }
DM="$BRAIN/skills/coordinar-claudes/despertar-master.sh"
slug() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
tx() { echo "$(casa "$1")/.claude/projects/$(slug "$(repo "$1")")/$ID.jsonl"; }
turno() { mkdir -p "$(dirname "$(tx "$1")")"; jq -nc --arg c "$(repo "$1")" --arg s "$ID" --arg x "$2" --arg t "$3" '{type:"user",sessionId:$s,cwd:$c,timestamp:$t,message:{role:"user",content:$x}}' >> "$(tx "$1")"; }
cerrar() {  # cierra la sesión: el hook la respalda en segundo plano; luego el widget publica
  local h; h="$(casa "$1")"; local z="$h/.claude-sessions/$ID.jsonl.gz" i
  jq -nc --arg s "$ID" --arg t "$(tx "$1")" '{hook_event_name:"SessionEnd",session_id:$s,transcript_path:$t}' | en "$1" bash "$BRAIN/hooks/exportar-sesion-master.sh"
  for i in $(seq 100); do [ -f "$z" ] && [ ! -e "$h/.claude-sessions/.export-$ID.lock" ] && break; sleep 0.1; done
  en "$1" bash "$DM" --curar >/dev/null 2>&1
  en "$1" bash "$BRAIN/sesiones-master/publicar-roster.sh"
  touch -t 202601012300 "$NUBE"/*   # lo que sigue pasa otro día: publicar compara fechas con un segundo de resolución
}
platica() { jq -r 'select(.type=="user") | .message.content' "$(tx "$1")" 2>/dev/null | tr '\n' '|'; }

turno uno "empieza el reporte" 2026-01-01T10:00:00.000Z
jq -nc --arg s "$ID" '{type:"custom-title",sessionId:$s,customTitle:"app-master"}' >> "$(tx uno)"
turno uno "sigue con los filtros" 2026-01-01T11:00:00.000Z
cerrar uno
es "al cerrar en la primera, la nube tiene su respaldo y su lista" "$(ls "$NUBE" | sed "s/$ID/ID/" | tr '\n' ' ')" "ID.jsonl.gz ID.meta.json masters-uno.json "

en dos bash "$BRAIN/sesiones-master/seed.sh" > "$T/log" 2>&1
es "en la segunda está la plática completa" "$(platica dos)" "empieza el reporte|sigue con los filtros|"
touch -t 202601011100 "$(tx dos)"
en dos bash "$DM" app-master --no-esperar > "$T/log" 2>&1
es "y despierta en su repo de esa compu, con la misma sesión" "$(sed -E 's/.* cd ([^ ]+) && exec claude --resume ([^ ]+).*/\1 \2/' "$T/lanza-dos" 2>/dev/null)" "$REPO_dos $ID"

turno dos "agrega los totales" 2026-01-02T09:00:00.000Z; cerrar dos
en uno bash "$BRAIN/sesiones-master/seed.sh" --force > "$T/log" 2>&1
es "de vuelta en la primera sigue con lo avanzado" "$(platica uno)" "empieza el reporte|sigue con los filtros|agrega los totales|"
es "y sus rutas son las de esta compu" "$(jq -r '.cwd // empty' "$(tx uno)" | sort -u)" "$REPO_uno"

# al revés: lo local más nuevo que la nube no se pisa
turno uno "y una gráfica" 2026-01-03T09:00:00.000Z
en uno bash "$BRAIN/sesiones-master/seed.sh" --force > "$T/log" 2>&1
es "sembrar otra vez no borra lo que avanzó aquí" "$(platica uno)" "empieza el reporte|sigue con los filtros|agrega los totales|y una gráfica|"
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
