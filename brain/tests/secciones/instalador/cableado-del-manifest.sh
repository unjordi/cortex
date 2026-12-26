MF="$HOOKS/MANIFEST"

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
