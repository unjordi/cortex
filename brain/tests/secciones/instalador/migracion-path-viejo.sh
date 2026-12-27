# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e8) installer: la migración de rebrand barre el bloque PATH viejo 'claude-quota' del rc =="
# Regresión: la migración claude-quota→cortex limpiaba cache/launchd/app pero NO el bloque PATH
# viejo del rc (marcador '(claude, claude-quota-fetch)') → al actualizar quedaba un 2º bloque PATH
# duplicado (inofensivo, pero cruft). ensure_path_local_bin (en install.sh y macos/install.sh) ahora
# lo barre. Se extrae la función y se corre contra un rc falso con el bloque viejo.
# El marcador VIEJO real que las eras previas SÍ escribieron lleva el prefijo '# claude-brain:'
# (era claude-brain). El rename #312 renombró mecánicamente el old_marker a '# cortex: …', string que
# NUNCA se escribió en ningún rc → sembrarlo aquí probaba un fantasma. ensure_path_local_bin barre el real.
CASE_LINE='case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac'
for inst in "$SCRIPT_DIR/../install.sh" "$SCRIPT_DIR/../macos/install.sh"; do
  iname="$(basename "$(dirname "$inst")")/$(basename "$inst")"
  if [ ! -f "$inst" ]; then bad "e8: no encuentro el instalador $iname"; continue; fi
  EP="$(mktemp -d "${TMPDIR:-/tmp}/brain-ep.XXXXXX")"
  # los dos marcadores que sí se escribieron en rc reales, cada uno con su línea 'case'
  printf '%s\n' 'export FOO=1' '# claude-brain: ~/.local/bin en el PATH (claude, claude-quota-fetch)' "$CASE_LINE" 'alias ll=ls' \
    '# claude-brain: ~/.local/bin en el PATH (claude, claude-brain-fetch)' "$CASE_LINE" 'alias la=ls' > "$EP/.zshrc"
  fn="$(sed -n '/^ensure_path_local_bin()/,/^}/p' "$inst")"
  ( eval "$fn"; HOME="$EP" ensure_path_local_bin ) >/dev/null 2>&1
  _e8q="$(printf '%s\n' 'export FOO=1' 'alias ll=ls' 'alias la=ls' '' '# cortex: ~/.local/bin en el PATH (claude, cortex-fetch)' "$CASE_LINE")"
  [ "$(cat "$EP/.zshrc")" = "$_e8q" ] \
    && ok "e8: $iname barre los dos bloques viejos y deja 1 bloque nuevo, sin tocar el resto" \
    || bad "e8: $iname dejó otro .zshrc: $(tr '\n' '|' < "$EP/.zshrc")"
  ( eval "$fn"; HOME="$EP" ensure_path_local_bin ) >/dev/null 2>&1
  [ "$(cat "$EP/.zshrc")" = "$_e8q" ] && ok "e8: $iname idempotente (la 2ª corrida no cambia el rc)" || bad "e8: $iname NO es idempotente: $(tr '\n' '|' < "$EP/.zshrc")"
  rm -rf "$EP"
done
