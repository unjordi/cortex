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
