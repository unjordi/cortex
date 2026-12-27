# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3a2) proteger-fuente-cerebro: AVISA al editar la copia INSTALADA que TIENE fuente (regenerable) =="
# Hueco real: una regla escrita en la copia INSTALADA (~/.claude/skills|hooks) muere en el próximo
# install-brain. El guard avisa (no bloquea) si el file_path cae ahí Y existe la fuente correspondiente.
PFFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-pf.XXXXXX")"
PFH="$PFFIX/home"; PFB="$PFFIX/clon"
mkdir -p "$PFH/.claude/hooks" "$PFH/.claude/skills/cerrar-slice" "$PFB/brain/hooks" "$PFB/brain/skills/cerrar-slice"
printf 'installed\n' > "$PFH/.claude/hooks/no-bypass-deploy.sh"          # hook con fuente
printf 'source\n'    > "$PFB/brain/hooks/no-bypass-deploy.sh"
printf 'installed\n' > "$PFH/.claude/skills/cerrar-slice/SKILL.md"       # skill con fuente
printf 'source\n'    > "$PFB/brain/skills/cerrar-slice/SKILL.md"
printf 'local\n'     > "$PFH/.claude/hooks/mi-hook-local.sh"             # hook LOCAL (sin fuente)
pf() { printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$1\"}}" \
       | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" bash "$HOOKS/proteger-fuente-cerebro.sh"; }
has_ctx() { printf '%s' "$1" | jq -e '.hookSpecificOutput.additionalContext | test("proteger-fuente-cerebro")' >/dev/null 2>&1; }
# (1) editar hook INSTALADO que tiene fuente → AVISA
o="$(pf "$PFH/.claude/hooks/no-bypass-deploy.sh")"
has_ctx "$o" && ok "proteger-fuente: editar hook instalado CON fuente → AVISA" || bad "proteger-fuente: no avisó del hook instalado; got: $o"
# (2) editar skill INSTALADA que tiene fuente → AVISA (y nombra la ruta de la fuente)
o="$(pf "$PFH/.claude/skills/cerrar-slice/SKILL.md")"
{ has_ctx "$o" && printf '%s' "$o" | jq -r '.hookSpecificOutput.additionalContext' | grep -qF "$PFB/brain/skills/cerrar-slice/SKILL.md"; } \
  && ok "proteger-fuente: editar skill instalada CON fuente → AVISA y nombra la fuente" || bad "proteger-fuente: no avisó/no nombró la fuente de la skill; got: $o"
# (3) editar hook LOCAL (sin fuente) → silencio
o="$(pf "$PFH/.claude/hooks/mi-hook-local.sh")"
[ -z "$o" ] && ok "proteger-fuente: hook local SIN fuente → silencio" || bad "proteger-fuente: avisó de un hook local; got: $o"
# (4) archivo fuera de ~/.claude/skills|hooks → silencio
o="$(pf "$PFFIX/random.txt")"
[ -z "$o" ] && ok "proteger-fuente: archivo fuera de skills|hooks → silencio (fuera de alcance)" || bad "proteger-fuente: reaccionó fuera de alcance; got: $o"
# (5) escape CLAUDE_SKIP_PROTEGER_FUENTE=1 → silencio aunque haya fuente
o="$(printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$PFH/.claude/hooks/no-bypass-deploy.sh\"}}" \
     | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" CLAUDE_SKIP_PROTEGER_FUENTE=1 bash "$HOOKS/proteger-fuente-cerebro.sh")"
[ -z "$o" ] && ok "proteger-fuente: escape CLAUDE_SKIP_PROTEGER_FUENTE=1 → silencio" || bad "proteger-fuente: el escape no calló; got: $o"
# (6) fail-open SIN jq (PATH sin jq; bash por ruta absoluta para no depender del PATH) → silencio
BASHBIN="$(command -v bash)"
o="$(printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$PFH/.claude/hooks/no-bypass-deploy.sh\"}}" \
     | PATH="/nonexistent-dir" HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" "$BASHBIN" "$HOOKS/proteger-fuente-cerebro.sh")"; rc=$?
[ -z "$o" ] && [ "$rc" = 0 ] && ok "proteger-fuente: fail-open sin jq → silencio (no bloquea)" || bad "proteger-fuente: no falló abierto sin jq; got: $o"
# (7) editar el CLON INFRA en sitio (~/.cortex/brain/…) → AVISA "CLON INFRA" (el caso que hizo axon-master)
o="$(pf "$PFH/.cortex/brain/skills/checkpoint/SKILL.md")"
{ has_ctx "$o" && printf '%s' "$o" | jq -r '.hookSpecificOutput.additionalContext' | grep -qF "CLON INFRA"; } \
  && ok "proteger-fuente: editar ~/.cortex/brain en sitio → AVISA (clon infra regenerable)" || bad "proteger-fuente: no avisó del clon infra; got: $o"
# (7b) idem bajo el nombre pre-rename ~/.claude-brain/brain/…
o="$(pf "$PFH/.claude-brain/brain/hooks/git-branch-guard.sh")"
has_ctx "$o" && ok "proteger-fuente: editar ~/.claude-brain/brain en sitio → AVISA" || bad "proteger-fuente: no avisó del clon infra pre-rename; got: $o"
# (7c) ANTI-FALSO-POSITIVO: un clon de DESARROLLO (ruta NO oculta), aunque CLAUDE_BRAIN_DIR apunte ahí,
#      es fuente EDITABLE → silencio (no confundirlo con el clon infra oculto)
o="$(printf '%s' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$PFH/code/cortex/brain/skills/checkpoint/SKILL.md\"}}" \
     | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFH/code/cortex" bash "$HOOKS/proteger-fuente-cerebro.sh")"
[ -z "$o" ] && ok "proteger-fuente: editar clon de DESARROLLO (no oculto) → silencio (anti-falso-positivo)" || bad "proteger-fuente: avisó de un clon de desarrollo; got: $o"
# (8) settings.json: solo avisa si el cambio descablea un hook del cerebro o agrega un escape de guard; un permiso o
# el tema, no.
printf 'proteger-arbol global hook\nno-bypass-deploy global hook\n' > "$PFB/brain/hooks/MANIFEST"
pfset() {  # $1=old_string $2=new_string → additionalContext de un Edit a ~/.claude/settings.json
  jq -nc --arg f "$PFH/.claude/settings.json" --arg o "$1" --arg n "$2" '{tool_name:"Edit",tool_input:{file_path:$f,old_string:$o,new_string:$n}}' \
    | HOME="$PFH" CLAUDE_BRAIN_DIR="$PFB" bash "$HOOKS/proteger-fuente-cerebro.sh" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null
}
o="$(pfset '{"command":"bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/proteger-arbol.sh\""}' '')"
printf '%s' "$o" | grep -q 'proteger-arbol' \
  && ok "proteger-fuente settings: quitar el cableado de un hook del cerebro → AVISA (tu propio candado)" \
  || bad "proteger-fuente settings: no avisó al decablear un hook del cerebro; got: $o"
# Renombrar el command a <hook>.sh.off también lo desactiva.
o="$(pfset '{"command":"bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/proteger-arbol.sh\""}' '{"command":"bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/proteger-arbol.sh.off\""}')"
printf '%s' "$o" | grep -q 'proteger-arbol' \
  && ok "proteger-fuente settings: renombrar el command a <hook>.sh.off (desactivar) → AVISA (frontera de palabra)" \
  || bad "proteger-fuente settings: no avisó al desactivar un hook vía .sh.off (subcadena evadió); got: $o"
o="$(pfset '"env": {' '"env": { "CLAUDE_SKIP_PROTEGER_FUENTE": "1",')"
printf '%s' "$o" | grep -q 'ESCAPE de guard' \
  && ok "proteger-fuente settings: agregar un escape de guard (CLAUDE_SKIP_*) en env → AVISA" \
  || bad "proteger-fuente settings: no avisó al agregar un escape de guard; got: $o"
# Las perillas de la lib de git (ACG_*) también son escapes.
o="$(pfset '"env": {' '"env": { "ACG_PATH_AUGMENT": "0",')"
printf '%s' "$o" | grep -q 'ESCAPE de guard' \
  && ok "proteger-fuente settings: agregar ACG_PATH_AUGMENT (perilla de la lib de git-guards) en env → AVISA" \
  || bad "proteger-fuente settings: no avisó al agregar una perilla ACG_* por env; got: $o"
o="$(pfset '"allow": [' '"allow": [ "Bash(npm test)",')"
[ -z "$o" ] && ok "proteger-fuente settings: agregar un permiso Bash legítimo → silencio (no toda edición avisa)" || bad "proteger-fuente settings: FP en un permiso legítimo; got: $o"
o="$(pfset '"theme": "dark"' '"theme": "light"')"
[ -z "$o" ] && ok "proteger-fuente settings: cambiar una opción benigna (tema) → silencio" || bad "proteger-fuente settings: FP al cambiar el tema; got: $o"
rm -rf "$PFFIX"
