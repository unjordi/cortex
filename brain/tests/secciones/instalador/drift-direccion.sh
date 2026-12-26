echo ""
echo "== (dd) el aviso de drift dice qué lado cambió: lo instalado, o la fuente =="
# El cerebro se instala de verdad en un HOME falso y luego cambia un lado u otro. El aviso
# tiene que decir cuál, porque su remedio es opuesto: reinstalar desde una fuente atrasada borraría lo más nuevo.
DDF="$(mktemp -d "${TMPDIR:-/tmp}/brain-dd.XXXXXX")"; DDH="$DDF/home"; DDS="$DDF/clon"; mkdir -p "$DDH" "$DDS"
cp -R "$SCRIPT_DIR" "$DDS/brain"; rm -rf "$DDS/brain/tests"; echo 0.2.500 > "$DDS/brain/.version-completa"
dd_env() { env -u CLAUDE_CONFIG_DIR HOME="$DDH" CLAUDE_BRAIN_DIR="$DDS" "$@"; }
dd_env bash "$DDS/brain/install-brain.sh" >/dev/null 2>&1
dd_todo() { dd_env bash -c '. "$1/brain/hooks/drift-cerebro-comun.sh"; drift_skills_global; drift_hooks_global; drift_norms_global' _ "$DDS"; }
DD0="$(dd_todo)"
# la fuente vuelve a un release anterior, con otro contenido en un hook, una skill y las normas; nadie tocó lo instalado
echo 0.2.400 > "$DDS/brain/.version-completa"
cp "$DDS/brain/norms/global-claude-md.md" "$DDF/normas"; cp "$DDS/brain/hooks/proteger-arbol.sh" "$DDF/hook"
echo '# viejo' >> "$DDS/brain/hooks/proteger-arbol.sh"; echo viejo >> "$DDS/brain/skills/to-do/SKILL.md"
sed 's/^## Documentación/## Doc vieja/' "$DDF/normas" > "$DDS/brain/norms/global-claude-md.md"
touch -t 202001010000 "$DDS/brain/hooks/proteger-arbol.sh" "$DDS/brain/skills/to-do/SKILL.md"
DD1="$(dd_todo)"
{ [ -s "$DDH/.claude/.brain-instalado" ] && [ -z "$DD0" ]; } && ok "drift: recién instalado no avisa nada" || bad "drift: avisa recién instalado: $(printf '%s' "$DD0" | head -c 200)"

{ [ "$(printf '%s\n' "$DD1" | grep -c 'va ATRÁS de lo instalado')" = 3 ] && ! printf '%s' "$DD1" | grep -qE 'EDITADOS|EDITÓ|Remedio: actualiza'; } \
  && ok "drift: con la fuente en una versión anterior dice que la atrasada es ella, en skills, hooks y normas, y no manda reinstalar" \
  || bad "drift: fuente atrasada mal señalada: $(printf '%s' "$DD1" | tr '\n' ' ' | head -c 400)"

# la misma diferencia, con la fuente ya en una versión más nueva → falta actualizar
echo 0.2.600 > "$DDS/brain/.version-completa"; DD2="$(dd_todo)"
{ [ "$(printf '%s\n' "$DD2" | grep -c 'Remedio: actualiza con el botón')" = 3 ] && ! printf '%s' "$DD2" | grep -qE 'EDITADOS|EDITÓ|va ATRÁS de lo instalado'; } \
  && ok "drift: con la fuente más nueva dice que falta actualizar" \
  || bad "drift: fuente más nueva mal señalada: $(printf '%s' "$DD2" | tr '\n' ' ' | head -c 400)"

# alguien edita lo instalado, y un git pull deja la fuente con fecha posterior: sigue siendo una edición a mano
cp "$DDF/hook" "$DDS/brain/hooks/proteger-arbol.sh"; cp "$DDF/normas" "$DDS/brain/norms/global-claude-md.md"; cp "$DDH/.claude/skills/to-do/SKILL.md" "$DDS/brain/skills/to-do/SKILL.md"
echo '# a mano' >> "$DDH/.claude/hooks/proteger-arbol.sh"; touch -t 202001010000 "$DDH/.claude/hooks/proteger-arbol.sh"
sed -i.b 's/^## Documentación/## Mi regla/' "$DDH/.claude/CLAUDE.md"; DD3="$(dd_todo)"
{ printf '%s' "$DD3" | grep -q 'EDITADOS EN VIVO.*hooks/proteger-arbol.sh' && printf '%s' "$DD3" | grep -q 'se EDITÓ a mano' && ! printf '%s' "$DD3" | grep -q 'Remedio: actualiza'; } \
  && ok "drift: una edición a mano se reconoce aunque la fuente tenga fecha posterior" \
  || bad "drift: no reconoció la edición a mano: $(printf '%s' "$DD3" | tr '\n' ' ' | head -c 400)"
rm -rf "$DDF"
