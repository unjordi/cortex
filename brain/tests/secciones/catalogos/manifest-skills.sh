# ─────────────────────────────────────────────────────────────────────────────
echo "== (e2-skills) drift-check: el SKILLS-MANIFEST es COMPLETO — toda brain/skills/*/SKILL.md declarada, sin huérfanos =="
# Hermano del (e2) de arriba: (e2) ya exige que TODO brain/hooks/*.sh esté en el hooks/MANIFEST (bloques 1/2);
# ESTE hace lo MISMO para las SKILLS contra brain/skills/MANIFEST — la mitad que faltaba. RIESGO que cierra
# (detectado por unjordi): una skill en brain/skills/<n>/SKILL.md que NO esté en brain/skills/MANIFEST la
# OMITE en SILENCIO el install-brain global (deriva del mismo MANIFEST) → nunca se instala y nada lo
# detecta. Bidireccional: también caza una entrada del MANIFEST que apunte a una skill
# inexistente (huérfana). Formato del SKILLS-MANIFEST: "<nombre> <tier>" (2 columnas; '#'/blancos se ignoran).
# EXCEPCIÓN a propósito (igual que el hooks/MANIFEST): tier `retirado` es la LÁPIDA — su carpeta YA se
# borró de brain/skills/ a propósito, así que (1) y (2) la EXCLUYEN con $2!="retirado" (si no, una lápida
# real se leería como "huérfana"/"falta agregarla", ruido que además invitaría a re-crear la carpeta).
MFS="$SCRIPT_DIR/skills/MANIFEST"
if [ ! -f "$MFS" ]; then
  bad "drift-skills: falta el SKILLS-MANIFEST ($MFS)"
else
  # (1) toda skill REAL (dir con SKILL.md) de brain/skills está declarada en el SKILLS-MANIFEST
  miss_sk=0
  for d in "$SCRIPT_DIR"/skills/*/; do
    [ -f "${d}SKILL.md" ] || continue
    b="$(basename "$d")"
    awk '$1!~/^#/ && NF>=2 && $2!="retirado"{print $1}' "$MFS" | grep -qxF "$b" \
      || { bad "drift-skills: la skill '$b' (brain/skills/$b/SKILL.md) NO está en el SKILLS-MANIFEST → el sync/install la OMITE en silencio"; miss_sk=1; }
  done
  [ "$miss_sk" = 0 ] && ok "drift-skills: toda brain/skills/*/SKILL.md está declarada en el SKILLS-MANIFEST"
  # (2) toda entrada VIVA del SKILLS-MANIFEST tiene su carpeta con SKILL.md (ninguna entrada apunta a la nada)
  miss_skfile=0
  for b in $(awk '$1!~/^#/ && NF>=2 && $2!="retirado"{print $1}' "$MFS"); do
    [ -f "$SCRIPT_DIR/skills/$b/SKILL.md" ] \
      || { bad "drift-skills: el SKILLS-MANIFEST lista '$b' pero falta brain/skills/$b/SKILL.md (entrada huérfana)"; miss_skfile=1; }
  done
  [ "$miss_skfile" = 0 ] && ok "drift-skills: toda entrada VIVA del SKILLS-MANIFEST tiene su carpeta con SKILL.md"
  # (3) gemelo de la LÁPIDA de hooks: una entrada tier=retirado NUNCA debe seguir teniendo carpeta real
  # (si la tiene, o no se borró la carpeta, o alguien re-declaró viva una skill que el brain ya mató).
  ret_bad=0
  for b in $(awk '$1!~/^#/ && NF>=2 && $2=="retirado"{print $1}' "$MFS"); do
    [ -d "$SCRIPT_DIR/skills/$b" ] \
      && { bad "drift-skills: '$b' es tier retirado (lápida) pero brain/skills/$b/ TODAVÍA existe — bórrala o quita la lápida"; ret_bad=1; }
  done
  [ "$ret_bad" = 0 ] && ok "drift-skills: ninguna skill retirada (lápida) sigue teniendo carpeta real en brain/skills/"
fi
