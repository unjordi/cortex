# (b3-uso) Un agente trabaja en su worktree y el barrido no se lo borra; lo
# integrado y vacío sí se barre. Se mira la CARPETA y la RAMA después de barrer de verdad, no el reporte. El clon tiene
# su mini un commit atrás de origin, como queda tras un fetch sin pull. La ruta lleva acento y espacio.
echo ""
echo "== (b3-uso) limpiar-worktrees: no borra un worktree en uso ni recién creado; sí el integrado sin nadie adentro =="
USTMP="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-uso.XXXXXX")" && pwd -P)"; USROOT="$USTMP/código wt"; mkdir -p "$USROOT"; USO="$USROOT/origen"; USR="$USROOT/repo"
usg() { git -c user.email=t@t -c user.name=t "$@" >/dev/null 2>&1; }
usc() { printf '%s\n' "$2" > "$1/$2.txt"; usg -C "$1" add "$2.txt"; usg -C "$1" commit -qm "$2"; }   # dir · nombre → un commit
usbarre() { ( cd "$1" && shift && env -u LC_ALL -u LC_CTYPE -u LANG "$@" bash "$HOOKS/limpiar.sh" worktrees 2>&1 ); }   # dir · VAR=x…
usrama() { git -C "$USR" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
usg init -q -b develop "$USO"; usc "$USO" base; usg -C "$USO" checkout -q -b DevelopAna; usc "$USO" a
usg clone -q -b DevelopAna "$USO" "$USR"; usg -C "$USR" branch develop origin/develop
for _w in ocupada sola; do   # integradas de verdad, con commits propios: una con un proceso adentro y otra sola
  usg -C "$USR" worktree add -b "feat/$_w" "$USROOT/$_w" DevelopAna; usc "$USROOT/$_w" "$_w"
  usg -C "$USR" merge --no-ff -m "merge $_w" "feat/$_w"
done
usc "$USO" b; usg -C "$USR" fetch -q
usg -C "$USR" worktree add -b feat/nueva "$USROOT/nueva" origin/DevelopAna
mkdir -p "$USROOT/ocupada/sub"
( cd "$USROOT/ocupada/sub" && exec sleep 120 ) >/dev/null 2>&1 & USPID=$!
[ "$(git -C "$USR" rev-list --count DevelopAna..feat/nueva 2>/dev/null)" = 1 ] && [ -d "$USROOT/sola" ] && kill -0 "$USPID" 2>/dev/null \
  && ok "b3-uso(teeth): feat/nueva sale de origin/DevelopAna con la mini local atrás, y hay un proceso en feat/ocupada" || bad "b3-uso(teeth): escenario mal armado"
usout="$(usbarre "$USR" CLAUDE_WT_RECIEN_HORAS=0)"   # sin nadie adentro de feat/nueva y sin contar su edad: la protege la base remota
[ -d "$USROOT/nueva" ] && ok "b3-uso: el worktree recién creado desde origin/<mini> sobrevive con la mini local atrás" || bad "b3-uso: BORRÓ el worktree recién creado; got: $usout"
[ -d "$USROOT/ocupada" ] && ok "b3-uso: el worktree con un proceso adentro sobrevive aunque su rama ya esté integrada" || bad "b3-uso: BORRÓ un worktree con un proceso adentro; got: $usout"
[ -d "$USROOT/sola" ] && bad "b3-uso: dejó de barrer un worktree integrado sin nadie adentro; got: $usout" || ok "b3-uso: el worktree integrado y sin nadie adentro se barre"
( cd "$USR" && bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
usrama feat/nueva && usrama feat/ocupada && ok "b3-uso: el barrido de ramas tampoco borra las de los worktrees conservados" || bad "b3-uso: el barrido de ramas borró la rama de un worktree conservado"
usrama feat/sola && bad "b3-uso: la rama integrada sin worktree no se barrió" || ok "b3-uso: la rama integrada que quedó sin worktree se barre"
kill "$USPID" 2>/dev/null; wait "$USPID" 2>/dev/null
usout="$(usbarre "$USR")"
[ -d "$USROOT/ocupada" ] && bad "b3-uso: el proceso ya salió y el worktree integrado sigue sin barrerse; got: $usout" || ok "b3-uso: al salir el proceso, el worktree integrado se barre"
# dos minis locales y HEAD en ninguna: la base cae a develop, donde la mini entró por squash. Ninguna cuenta de
# commits da 0; protege la edad de la rama, y esa protección vence.
usg -C "$USR" branch DevelopBeto develop; usg -C "$USR" checkout -q -b otra develop
usg -C "$USO" checkout -q develop; usg -C "$USO" merge --squash DevelopAna; usg -C "$USO" commit -qm "squash de la mini"; usg -C "$USR" fetch -q
usout="$(usbarre "$USR")"
[ -d "$USROOT/nueva" ] && ok "b3-uso: recién creada desde otra mini que la base resuelta → sobrevive por su edad" || bad "b3-uso: BORRÓ una rama recién creada desde otra mini; got: $usout"
usout="$(usbarre "$USR" CLAUDE_WT_RECIEN_HORAS=0)"
[ -d "$USROOT/nueva" ] && bad "b3-uso: vencida la edad, el worktree integrado sin trabajo no se barre; got: $usout" || ok "b3-uso: vencida la edad, se barre"
# sin forma de ver los procesos, conserva
usg -C "$USR" checkout -q DevelopAna; usg -C "$USR" branch -D DevelopBeto
usg -C "$USR" worktree add -b feat/ciega "$USROOT/ciega" DevelopAna; usc "$USROOT/ciega" ciega; usg -C "$USR" merge --no-ff -m c feat/ciega
mkdir -p "$USTMP/hooks" "$USTMP/home"; cp "$HOOKS"/*.sh "$USTMP/hooks/"
sed 's/^_listar_cwds() {.*/_listar_cwds() { return 0/' "$HOOKS/limpiar-impl-worktrees.sh" > "$USTMP/hooks/limpiar-impl-worktrees.sh"
usout="$( cd "$USR" && bash "$USTMP/hooks/limpiar.sh" worktrees 2>&1 )"
[ -d "$USROOT/ciega" ] && ok "b3-uso: si no puede ver los procesos, conserva" || bad "b3-uso: sin poder ver los procesos BORRÓ; got: $usout"
# el disparo real tras un merge corrido DESDE el worktree que se integró: el lanzador no se cuenta a sí mismo
jq -n --arg d "$USROOT/ciega" '{tool_name:"Bash",cwd:$d,tool_input:{command:"gh pr merge 1 --squash"}}' \
  | ( cd / && HOME="$USTMP/home" CLAUDE_CONFIG_DIR="$USTMP/home/.claude" CLAUDE_PROJECT_DIR="$USR" bash "$HOOKS/barrer-ramas.sh" >/dev/null 2>&1 )
_i=0; while [ "$_i" -lt 150 ] && usrama feat/ciega; do _i=$((_i+1)); sleep 0.1; done
usout="$(cat "$USTMP"/home/.claude/memory/.barrer-ramas/*.log 2>/dev/null)"
[ -d "$USROOT/ciega" ] && bad "b3-uso: tras el merge, no barrió el worktree integrado desde el que se lanzó; got: $usout" || ok "b3-uso: tras un merge desde el propio worktree, ese worktree se barre"
usrama feat/ciega && bad "b3-uso: borrado el worktree desde el que se lanzó, no barrió su rama; got: $usout" || ok "b3-uso: y su rama se barre en la misma pasada"
rm -rf "$USTMP"

# Un agente abre su worktree con un commit vacío de marca y tarda en guardar algo; mientras, develop avanza en el servidor. Otro se puso al día con
# un rebase y otro abrió el suyo desde la mini de Ana. Otros tres ya terminaron: el trabajo de uno, un cherry-pick, entró a develop
# por fast-forward y el de dos, aplastado; uno de ellos además bajó develop. Los dos últimos no dejan marca y solo han bajado develop, con merge o con pull. Todos nacieron hoy y el clon no ha hecho pull.
MKT="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-marca.XXXXXX")" && pwd -P)"; MKR="$MKT/repo"; usg init -q -b develop "$MKT/o"; usc "$MKT/o" base; usg -C "$MKT/o" checkout -q -b DevelopAna; usc "$MKT/o" de-ana; usg -C "$MKT/o" checkout -q -b suelta develop; usc "$MKT/o" trabajo-unida; usg -C "$MKT/o" checkout -q develop; usg clone -q "$MKT/o" "$MKR"
for _w in marcada aldia deana hecha bajada unida; do _b=develop; [ $_w != deana ] || _b=DevelopAna; usg -C "$MKR" worktree add -b "feat/$_w" "$MKT/$_w" origin/$_b; usg -C "$MKT/$_w" commit --allow-empty -m "marca de $_w"; done
usg -C "$MKT/unida" cherry-pick origin/suelta; for _w in conmerge conpull; do usg -C "$MKR" worktree add -b "feat/$_w" "$MKT/$_w" origin/develop; done; usg -C "$MKT/o" fetch "$MKR" feat/unida; usg -C "$MKT/o" merge --ff-only FETCH_HEAD
usg -C "$MKT/o" merge --squash DevelopAna; usg -C "$MKT/o" commit -m otro; usg -C "$MKR" fetch -q; usg -C "$MKT/aldia" rebase origin/develop; usg -C "$MKT/conmerge" merge --ff-only origin/develop; usg -C "$MKT/conpull" pull --ff-only origin develop
for _w in hecha bajada; do usc "$MKT/$_w" "trabajo-$_w"; usg -C "$MKT/o" fetch "$MKR" "feat/$_w"; usg -C "$MKT/o" merge --squash FETCH_HEAD; usg -C "$MKT/o" commit -m "entra $_w"; done
usg -C "$MKR" fetch -q; usg -C "$MKT/bajada" merge --no-edit origin/develop; usc "$MKT/o" final; usg -C "$MKR" fetch -q
mk_quedan() { usbarre "$MKR" "$@" > "$MKT/log"; ( cd "$MKR" && bash "$HOOKS/limpiar.sh" ramas --no-fetch >> "$MKT/log" 2>&1 ); (cd "$MKT" && ls -d marcada aldia deana hecha bajada unida conmerge conpull 2>/dev/null | tr '\n' ' '); git -C "$MKR" for-each-ref --format='%(refname:short)' refs/heads/feat | tr '\n' ' '; }   # carpetas y ramas después de barrer
r="$(git -C "$MKR" rev-list --count develop..origin/develop) $(git -C "$MKT/marcada" log --format=%s -1) $(git -C "$MKT/aldia" log --format=%s -2 | tr '\n' ' ')$(git -C "$MKT/bajada" ls-files | wc -l | tr -d ' ') $(ls "$MKT/deana" | tr '\n' ' ')"; _q="$(mk_quedan)"
{ [ "$r" = "6 marca de marcada marca de aldia otro 5 base.txt de-ana.txt " ] && [ "$(printf '%s' "$_q" | grep -oE '(feat/)?(marcada|aldia|deana)' | tr '\n' ' ')" = "aldia deana marcada feat/aldia feat/deana feat/marcada " ]; } \
  && ok "b3-uso: el worktree recién abierto que solo trae su commit de marca sobrevive aunque develop avance, también si se puso al día o salió de una mini" || bad "b3-uso: BORRÓ el worktree o la rama de un agente que apenas dejó su marca; escenario: $r quedan: $_q"
printf '%s' "$_q" | grep -qE 'hecha|bajada|unida' && bad "b3-uso: por su marca dejó de barrer lo ya integrado; quedan: $_q" || ok "b3-uso: con marca y el trabajo ya integrado se barre sin esperar la edad, también si bajó develop"
[ "$(git -C "$MKR" log -g --format=%gs feat/conmerge feat/conpull | grep -c 'Fast-forward$') $(printf '%s' "$_q" | grep -oE '(feat/)?con(merge|pull)' | tr '\n' ' ')" = "2 conmerge conpull feat/conmerge feat/conpull " ] \
  && ok "b3-uso: el worktree sin commits que solo bajó develop, con merge o con pull, sobrevive aunque develop siga avanzando" || bad "b3-uso: BORRÓ el worktree o la rama de un agente que solo se había puesto al día; quedan: $_q"
_q="$(mk_quedan CLAUDE_WT_RECIEN_HORAS=0)"; [ -z "$_q" ] && ok "b3-uso: vencida la edad, el worktree que solo trae su marca, o que solo bajó develop, se barre con su rama" || bad "b3-uso: la marca protege para siempre; quedan: $_q"
rm -rf "$MKT"
