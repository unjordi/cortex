echo ""
echo "== (pl) permisos de cada máquina: el instalador suma los de ~/.claude/permisos-locales.json y no toca los de nadie más =="
PL="$(mktemp -d "${TMPDIR:-/tmp}/brain-pl.XXXXXX")"; PLS="$PL/.claude/settings.json"; PLM="$PL/.claude/permisos-locales.json"; mkdir -p "$PL/.claude"
pl_instala() { env -u CLAUDE_CONFIG_DIR HOME="$PL" bash "$INSTALLER" 2>&1; }
pl_ve() { jq -c '[.permissions.allow, .autoMode]' "$PLS"; }

echo '{"permissions":{"allow":["Bash(ssh -n lab *)","Bash(ls *)"]},"autoMode":{"allow":["la mía"]}}' > "$PLS"; antes="$(pl_ve)"; pl_instala >/dev/null
[ "$(pl_ve)" = "$antes" ] && [ -s "$PL/.claude/.brain-version" ] && ok "pl: quien no pide permisos conserva los suyos tal cual al instalar" || bad "pl: instalar cambió permisos que nadie pidió cambiar: $(pl_ve)"

# Reglas sueltas de ssh y scp como las va dejando el "permitir siempre", junto a una de git y otra de un servidor distinto.
jq -n '{permissions:{allow:["Bash(ssh -o ConnectTimeout=8 lab *)","Bash(ssh -n lab *)","Bash(ssh lab *)","Bash(scp -q lab:* *)","Bash(ssh -T git@github.com *)","Bash(ssh otro *)","Bash(python3 informe.py)","Read(/etc/hosts)"]}}' > "$PLS"
jq -n '{permissions:{allow:["Bash(ssh *lab *)","Bash(scp *lab:*)","Bash(python3 *)"]},autoMode:{environment:["lab es mi máquina de desarrollo"]}}' > "$PLM"; pl_instala >/dev/null
r="$(pl_ve)"
[ "$r" = '[["Bash(ssh -T git@github.com *)","Bash(ssh otro *)","Bash(python3 informe.py)","Read(/etc/hosts)","Bash(ssh *lab *)","Bash(scp *lab:*)","Bash(python3 *)"],{"environment":["$defaults","lab es mi máquina de desarrollo"]}]' ] \
  && ok "pl: las reglas sueltas quedan en la amplia que las cubre, las ajenas siguen, y lo de auto mode se suma a lo de fábrica" || bad "pl: perdió una regla ajena, dejó las sueltas o reemplazó las reglas de fábrica de auto mode: $r"

cp "$PLS" "$PL/uno"; pl_instala >/dev/null; cmp -s "$PLS" "$PL/uno" && ok "pl: actualizar otra vez deja settings.json idéntico" || bad "pl: cada actualización vuelve a cambiar settings.json: $(diff "$PL/uno" "$PLS" | head -4)"

# La persona corrige su archivo, y aparte se dio un permiso por su cuenta.
jq '.permissions.allow += ["Bash(make *)"]' "$PLS" > "$PL/x" && cat "$PL/x" > "$PLS"
jq -n '{permissions:{allow:["Bash(ssh *lab *)"]},autoMode:{environment:["lab es compartida"]}}' > "$PLM"; pl_instala >/dev/null; r="$(pl_ve)"
[ "$r" = '[["Bash(ssh -T git@github.com *)","Bash(ssh otro *)","Bash(python3 informe.py)","Read(/etc/hosts)","Bash(ssh *lab *)","Bash(make *)"],{"environment":["$defaults","lab es compartida"]}]' ] \
  && ok "pl: lo que se quita del archivo deja de estar permitido; lo que la persona se dio aparte se queda" || bad "pl: un permiso retirado siguió vigente, o se llevó uno ajeno: $r"

antes="$(pl_ve)"; echo '{"permissions":{"allow":"Bash(*)"}}' > "$PLM"; r="$(pl_instala | grep -c 'permisos-locales.json no es un JSON con listas')"
[ "$r" = 1 ] && [ "$(pl_ve)" = "$antes" ] && [ -x "$PL/.claude/hooks/rehidratar-hilo.sh" ] && ok "pl: un archivo mal escrito se avisa, no cambia ningún permiso y no detiene la instalación" || bad "pl: con el archivo mal escrito no avisó ($r) o cambió permisos: $(pl_ve)"
rm -rf "$PL"
