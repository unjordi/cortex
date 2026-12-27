# ── reubicar-master → roster LOCAL (Opción A, #2 claudio): ya NO upserta el masters.json COMPARTIDO del Drive ──
echo "== reubicar-master: el roster que crea/upserta es el LOCAL (~/.claude/masters.json), no el del Drive =="
RMS="$HOOKS/../skills/reubicar-master/reubicar-master.sh"
if [ -f "$RMS" ]; then
  # extrae y corre SOLO la resolución de MJ del script REAL (MJ= … mkdir … [ -f ]||crear) — como el suite
  # hace con _master_base. Prueba el EFECTO (dónde crea el roster), no una frase. Falla contra el código viejo
  # (donde MJ="$DRIVE/masters.json" → crearía/leería el del Drive).
  RM2="$(mktemp -d "${TMPDIR:-/tmp}/brain-rm2.XXXXXX")"; RMCFG="$RM2/cfg"; RMH="$RM2/fakehome"; RMDRIVE="$RM2/drive"
  mkdir -p "$RMDRIVE"
  RM_MJ="$(sed -n '/^MJ="${CLAUDE_CONFIG_DIR/,/^\[ -f "\$MJ"/p' "$RMS")"
  mjo="$(CLAUDE_CONFIG_DIR="$RMCFG" HOME="$RMH" DRIVE="$RMDRIVE" bash -c "$RM_MJ"'; printf "%s" "$MJ"' 2>/dev/null)"
  { [ "$mjo" = "$RMCFG/masters.json" ] && [ -f "$RMCFG/masters.json" ]; } \
    && ok "reubicar-master (#2): el roster se crea/upserta en el LOCAL \$CLAUDE_CONFIG_DIR/masters.json (no en el Drive)" \
    || bad "reubicar-master (#2): MJ no resolvió al roster local (got '$mjo')"
  rm -rf "$RM2"
else
  echo "  SKIP #2: falta reubicar-master.sh"
fi
