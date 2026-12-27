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
