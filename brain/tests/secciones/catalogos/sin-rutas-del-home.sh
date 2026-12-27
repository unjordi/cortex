PR="$SCRIPT_DIR/.."

echo ""
echo "== (e6.3) ningún .sh/.ps1/.swift/.cs/.qml de envío hardcodea un \$HOME absoluto (/Users/·/home/·C:\\Users) =="
# Excepciones legítimas: entorno-maquina-guard.sh (su razón de ser ES detectar esas rutas) y
# las secciones de la suite (traen a propósito rutas como /Users/fulano). Se ignoran comentarios de
# línea completa (# en sh/ps1, // en swift/cs/qml) y los dirs de build (obj/bin).
hp_hits=""
while IFS= read -r f; do
  case "$f" in */entorno-maquina-guard.sh|*/brain/tests/secciones/*) continue;; esac
  if sed -E 's://.*$::; s:^[[:space:]]*#.*$::' "$f" 2>/dev/null \
       | grep -qE '/Users/[A-Za-z0-9._-]+|/home/[A-Za-z0-9._-]+|[A-Za-z]:[\\/]Users'; then
    hp_hits="${hp_hits:+$hp_hits }${f#"$PR"/}"
  fi
done < <(cd "$PR" && git ls-files '*.sh' '*.ps1' '*.swift' '*.cs' '*.qml' | grep -vE '/(obj|bin)/' | sed "s|^|$PR/|")
[ -z "$hp_hits" ] \
  && ok "e6.3: sin rutas \$HOME absolutas hardcodeadas en código de envío (todas parametrizadas)" \
  || bad "e6.3: home absoluto hardcodeado en: $hp_hits"
