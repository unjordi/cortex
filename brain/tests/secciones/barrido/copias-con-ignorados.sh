echo ""
echo "== limpiar.sh worktrees: una copia ya integrada se va, salvo que traiga un .env o una nota local que solo exista ahí =="
# Repo real, sin foro, con una copia por caso; todas tienen su rama integrada y `git status` limpio. .env, *.local.md, el hilo
# mental y node_modules están en el .gitignore, así que git no avisa de ellos.
CI_T="$(cd "$(mktemp -d)" && pwd -P)"; CI_R="$CI_T/app"; mkdir -p "$CI_T/home"
ci_git()     { HOME="$CI_T/home" git -c user.name=x -c user.email=x@x "$@"; }
ci_limpiar() { ( cd "$CI_R" && HOME="$CI_T/home" bash "$HOOKS/limpiar.sh" worktrees "$@" 2>&1 ); }
ci_quedan()  { ls "$CI_T/wt" | tr '\n' ' '; }
ci_git init -q -b develop "$CI_R"; printf '.env\n.env.*\n*.local.md\n.claude/memory/hilo-mental-*\nnode_modules/\nbin/\n' > "$CI_R/.gitignore"
ci_git -C "$CI_R" add -A; ci_git -C "$CI_R" commit -qm inicio; echo "CLAVE=principal" > "$CI_R/.env"
for n in distinto hilo igual nota regenerable vacia; do
  ci_git -C "$CI_R" worktree add -q -b "feat/$n" "$CI_T/wt/$n" develop 2>/dev/null; echo "$n" > "$CI_T/wt/$n/$n.txt"
  ci_git -C "$CI_T/wt/$n" add -A; ci_git -C "$CI_T/wt/$n" commit -qm "$n"; ci_git -C "$CI_R" merge -q --no-ff -m "integra $n" "feat/$n"
done
cp "$CI_R/.env" "$CI_T/wt/igual/.env"; echo "CLAVE=otra" > "$CI_T/wt/distinto/.env"
mkdir -p "$CI_T/wt/nota/notas del año"; echo "lo que averigüé" > "$CI_T/wt/nota/notas del año/ideas.local.md"
mkdir -p "$CI_T/wt/hilo/.claude/memory" "$CI_T/wt/regenerable/.claude/memory"; echo "en qué iba" > "$CI_T/wt/hilo/.claude/memory/hilo-mental-actual.md"; echo "se rehace solo" > "$CI_T/wt/regenerable/.claude/memory/hilo-mental-actual.andamio.md"
mkdir -p "$CI_T/wt/regenerable/node_modules/paquete" "$CI_T/wt/regenerable/bin"
echo "X=1" > "$CI_T/wt/regenerable/node_modules/paquete/.env"; echo binario > "$CI_T/wt/regenerable/bin/app"
ci_limpias="$(for d in "$CI_T"/wt/*; do git -C "$d" status --porcelain && echo limpia; done | sort | uniq -c | tr -s ' \n' ' ')"

ci_seco="$(ci_limpiar --dry-run | sed -n 's#.*\[dry\] zombie: .*/wt/\([a-z]*\) .*#\1#p' | sort | tr '\n' ' ')"; ci_antes="$(ci_quedan)"; ci_dijo="$(ci_limpiar)"
[ "$ci_limpias" = " 6 limpia " ] && [ "$ci_antes" = "distinto hilo igual nota regenerable vacia " ] && [ "$ci_seco" = "igual regenerable vacia " ] && [ "$(ci_quedan)" = "distinto hilo nota " ] \
  && [ "$(cat "$CI_T/wt/distinto/.env")" = "CLAVE=otra" ] && [ "$(cat "$CI_T/wt/nota/notas del año/ideas.local.md")" = "lo que averigüé" ] \
  && ok "copias: se van las que no pierden nada y se quedan, intactas, la del .env distinto, la de la nota y la del hilo mental; el ensayo anuncia las mismas" \
  || bad "copias: el barrido se llevó un .env o una nota que solo existía ahí, o dejó una que no perdía nada; quedan: $(ci_quedan); el ensayo dijo: ${ci_seco}; al empezar:${ci_limpias}"

ci_motivo="$(printf '%s\n' "$ci_dijo" | sed -n 's#.*SUCIO.*/wt/\([a-z]*\) — \(.*\): git lo ignora.*#\1=\2#p' | sort | tr '\n' '|')"
cp "$CI_T/wt/distinto/.env" "$CI_R/.env"; ci_limpiar >/dev/null
[ "$ci_motivo" = "distinto=.env|hilo=.claude/memory/hilo-mental-actual.md|nota=notas del año/ideas.local.md|" ] && [ "$(ci_quedan)" = "hilo nota " ] \
  && ok "copias: dice qué archivo detuvo a cada una, y al guardarlo en la copia principal esa ya se va" \
  || bad "copias: no dijo qué archivo rescatar, o siguió reteniendo la copia ya rescatada; dijo: ${ci_motivo}; quedan: $(ci_quedan)"

ci_limpiar --purgar-sucios >/dev/null
[ "$ci_motivo" != "" ] && [ -z "$(ci_quedan)" ] \
  && ok "copias: con --purgar-sucios se va también la que trae la nota" || bad "copias: --purgar-sucios no se llevó la copia; quedan: $(ci_quedan)"
rm -rf "$CI_T"
