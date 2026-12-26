echo ""
echo "== install-brain: pedir ayuda o equivocarse en una opción no instala nada =="
# Cada caso corre el instalador real con un HOME nuevo y vacío. La última corrida, sin opciones, comprueba que en ese mismo HOME sí instala.
IO_H="$(mktemp -d)"
io_corre() { ( unset CLAUDE_CONFIG_DIR; HOME="$IO_H" bash "$INSTALLER" "$@" ); }
io_hay()   { ls -A "$IO_H" | tr '\n' ' '; }

io_mal=""; for a in --help -h; do o="$(io_corre $a 2>&1)"; r=$?; [ $r = 0 ] && [ -z "$(io_hay)" ] && printf '%s' "$o" | grep -q -- '--limpiar-repo' || io_mal="$io_mal [$a: salió $r, dejó: $(io_hay)]"; done
[ -z "$io_mal" ] && ok "install-brain: con --help y -h dice sus opciones y no toca nada" || bad "install-brain: pedir la ayuda instaló o no la dio:$io_mal"

io_mal=""; for a in "--dry-run" "--hepl" "--apply" "/una/ruta" "--limpiar-repo /a /b"; do o="$(io_corre $a 2>&1)"; r=$?
  [ $r = 2 ] && [ -z "$(io_hay)" ] && printf '%s' "$o" | grep -q -- '--help' || io_mal="$io_mal [$a: salió $r, dejó: $(io_hay)]"; done
io_corre >/dev/null 2>&1; [ -f "$IO_H/.claude/settings.json" ] || io_mal="$io_mal [sin opciones no instaló]"
[ -z "$io_mal" ] && ok "install-brain: con una opción que no conoce se detiene sin tocar nada; sin opciones, instala" || bad "install-brain: instaló con una opción que no entendió, o dejó de instalar:$io_mal"
rm -rf "$IO_H"
