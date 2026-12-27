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
