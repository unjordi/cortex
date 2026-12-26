# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e7c) install-brain: PODA DE SKILLS RETIRADAS (lápidas del SKILLS-MANIFEST) — MISMA mecánica que"
echo "        los hooks (e7b), sin cableado (folder markdown); nunca toca una skill PROPIA del usuario =="
# El retiro de hooks tiene RETIRED+lápida+auto-poda; las skills necesitan lo mismo — si no, quedan skills
# fantasma (consolidar-cerebro, unificar-cerebro, claude-proyecto-autocontenido, cosechar-sesion,
# revisar-entregables-agentes) todavía instaladas en ~/.claude/skills pese a estar retiradas en el repo
# fuente. Simula esa máquina VIEJA: la carpeta sigue instalada de antes del retiro.
E9H="$(mktemp -d "${TMPDIR:-/tmp}/brain-e9.XXXXXX")"; mkdir -p "$E9H/.claude/skills/consolidar-cerebro" "$E9H/.claude/skills/mi-skill-usuario-e9"
printf 'v-vieja\n' > "$E9H/.claude/skills/consolidar-cerebro/SKILL.md"          # LÁPIDA del SKILLS-MANIFEST
printf 'propia del usuario, ajena al brain\n' > "$E9H/.claude/skills/mi-skill-usuario-e9/SKILL.md"
e9out1="$(HOME="$E9H" bash "$INSTALLER" 2>&1)"
[ ! -d "$E9H/.claude/skills/consolidar-cerebro" ] \
  && ok "e7c: 1ª corrida — borró ~/.claude/skills/consolidar-cerebro (tier retirado, skill fantasma real)" \
  || bad "e7c: consolidar-cerebro (retirado) sobrevivió a install-brain"
printf '%s' "$e9out1" | grep -qE "poda:.*skill 'consolidar-cerebro'.*retirado.*ABSORBIDA por canonizar-cerebro" \
  && ok "e7c: install-brain LO DICE — reporta el nombre + el motivo del SKILLS-MANIFEST (poda no silenciosa)" \
  || bad "e7c: install-brain no reportó la poda de consolidar-cerebro con nombre+motivo; got: $(printf '%s' "$e9out1" | grep -i 'consolidar-cerebro')"
[ -f "$E9H/.claude/skills/mi-skill-usuario-e9/SKILL.md" ] \
  && ok "e7c: la skill PROPIA del usuario (ajena al brain) NO se tocó" \
  || bad "e7c: ¡install-brain borró una skill ajena del usuario!"
# Idempotencia: 2ª corrida sin nada que podar → sin el mensaje de poda, sin error, skill propia intacta.
e9out2="$(HOME="$E9H" bash "$INSTALLER" 2>&1)"; e9rc2=$?
[ "$e9rc2" = 0 ] && ok "e7c: 2ª corrida (idempotente) sale con éxito (exit 0)" || bad "e7c: 2ª corrida falló (exit $e9rc2)"
printf '%s' "$e9out2" | grep -q "poda:.*skill 'consolidar-cerebro'" \
  && bad "e7c: la 2ª corrida REPORTÓ podar consolidar-cerebro de nuevo (no era idempotente)" \
  || ok "e7c: 2ª corrida NO reporta re-podar consolidar-cerebro (ya no hay nada que hacer; idempotente y silenciosa)"
rm -rf "$E9H"

# ─────────────────────────────────────────────────────────────────────────────
# (e6) COHERENCIA DE RUTAS CROSS-OS — batch de paridad que FALLA si se olvida un OS.
# Aserciones ESTÁTICAS sobre el fuente (estilo e4): cada instalador/updater/lector de las 3 GUIs
# (bash/PowerShell · Swift/macOS · C#/Windows · QML/KDE) mantiene el MISMO contrato de rutas. Origen:
# docs/auditoria-procesos-fmea-2026-07-30.md, ANEXO "Coherencia de RUTAS cross-OS".
PR="$SCRIPT_DIR/.."
