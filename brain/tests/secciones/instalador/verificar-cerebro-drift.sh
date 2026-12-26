# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3a3) verificar-cerebro: drift-check instalada-vs-fuente (idéntica→0; difiere→la lista; local→ignora) =="
DVFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-dv.XXXXXX")"
DVH="$DVFIX/home"; DVB="$DVFIX/clon"
mkdir -p "$DVH/.claude/hooks" "$DVH/.claude/skills" "$DVB/brain/hooks" "$DVB/brain/skills"
printf '%s\n' 'alpha  global  hook' > "$DVB/brain/hooks/MANIFEST"   # MANIFEST mínimo para no ensuciar
dv() { HOME="$DVH" CLAUDE_BRAIN_DIR="$DVB" bash "$HOOKS/verificar-cerebro.sh" 2>&1; }
# Fase 1 — instalada idéntica a la fuente → 0 drift
printf 'same\n' > "$DVH/.claude/hooks/alpha.sh"
printf 'same\n' > "$DVB/brain/hooks/alpha.sh"
dvout="$(dv)"
printf '%s' "$dvout" | grep -q 'sin drift instalada-vs-fuente en hooks' \
  && ok "verificar-cerebro drift: instalada idéntica → 0 drift" || bad "verificar-cerebro drift: no reportó 'sin drift'; got: $dvout"
# Fase 2 — instalada con una línea EXTRA (y más nueva) → la lista con dirección; un local (sin fuente) → se ignora
printf 'orig\n'          > "$DVB/brain/hooks/beta.sh";  touch -t 200001010000 "$DVB/brain/hooks/beta.sh"
printf 'orig\nEXTRA\n'   > "$DVH/.claude/hooks/beta.sh"                       # difiere y es más nueva
printf 'solo-local\n'    > "$DVH/.claude/hooks/gamma.sh"                      # sin fuente → NO es este drift
dvout2="$(dv)"
printf '%s' "$dvout2" | grep -q 'drift instalada≠fuente (hooks): beta.sh' \
  && ok "verificar-cerebro drift: instalada que difiere → la LISTA" || bad "verificar-cerebro drift: no listó beta.sh; got: $dvout2"
printf '%s' "$dvout2" | grep -q 'beta.sh.*MÁS NUEVA' \
  && ok "verificar-cerebro drift: distingue dirección (instalada más nueva → portar a la fuente)" || bad "verificar-cerebro drift: no marcó la dirección; got: $dvout2"
printf '%s' "$dvout2" | grep -q 'gamma.sh' \
  && bad "verificar-cerebro drift: reportó un archivo LOCAL sin fuente (falso positivo); got: $dvout2" \
  || ok "verificar-cerebro drift: archivo local sin fuente → NO se reporta"
rm -rf "$DVFIX"
