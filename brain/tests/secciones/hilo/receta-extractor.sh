# ── (b-recipe) las recetas de skills resuelven el binario SIN `ls` (claudio 2026-10-22) ──
echo "== (b-recipe) las recetas de checkpoint y reconstruir-contexto encuentran el extractor aunque \`ls\` sea un alias =="
# Se corren los bucles TAL COMO vienen en los SKILL.md, bajo un zsh cuyo \`ls\` devuelve basura (eza con color).
if command -v zsh >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  RZ="$(mktemp -d "${TMPDIR:-/tmp}/brain-recipe.XXXXXX")"; mkdir -p "$RZ/.cortex/bin"; echo "alias ls=\"printf '\\033[32m%s\\033[0m'\"" > "$RZ/.zshrc"
  echo 'console.log("CORRIO "+process.argv.slice(2).join(" "))' > "$RZ/.cortex/bin/checkpoint-mecanico.js"
  awk '/for _ck in/{f=1} f{print} /^ *done/{f=0}' "$HOOKS/../skills/checkpoint/SKILL.md" "$HOOKS/../skills/reconstruir-contexto/SKILL.md" > "$RZ/recetas.sh"
  rec="$(HOME="$RZ" ZDOTDIR="$RZ" zsh -ic ". '$RZ/recetas.sh'" 2>/dev/null | grep '^CORRIO' | tr '\n' '|')"
  [ "$rec" = "CORRIO --self --ensure|CORRIO --self --ensure|CORRIO --self --ventana previa --out /tmp/andamio-previa.md|" ] \
    && ok "b-recipe: las 3 recetas corren el extractor con sus opciones" || bad "b-recipe: alguna receta no corrió el extractor: [$rec]"
  rm -rf "$RZ"
else echo "  SKIP b-recipe: falta zsh o node"; fi
