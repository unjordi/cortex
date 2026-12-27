# (b3-submod) Worktrees integrados de un repo con submódulo. git se niega a quitarlos sin --force, y --force se
# lleva el repositorio del submódulo: se barre el que no tiene nada que perder y se conserva el que sí.
echo "== (b3-submod) limpiar-worktrees: el worktree con submódulo limpio se barre; con trabajo dentro del submódulo, no =="
SMROOT="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-submod.XXXXXX")" && pwd -P)"; SMR="$SMROOT/repo"
smg() { git -c user.email=t@t -c user.name=t -c protocol.file.allow=always "$@" >/dev/null 2>&1; }
smg init -q -b main "$SMROOT/lib"; echo a > "$SMROOT/lib/a"; smg -C "$SMROOT/lib" add .; smg -C "$SMROOT/lib" commit -qm lib
smg init -q -b develop "$SMR"; smg -C "$SMR" submodule add "$SMROOT/lib" vendor/lib; smg -C "$SMR" commit -qm base
mkdir -p "$SMR/.claude/memory"; : > "$SMR/.claude/memory/bitacora.md"
for _w in limpio soltado editado nuevo commit stash oculto; do
  smg -C "$SMR" worktree add "$SMROOT/$_w" -b "feat/$_w" develop; smg -C "$SMROOT/$_w" submodule update --init
  echo "$_w" > "$SMROOT/$_w/$_w.txt"; smg -C "$SMROOT/$_w" add "$_w.txt"; smg -C "$SMROOT/$_w" commit -qm "$_w"; smg -C "$SMR" merge --no-ff -m "m $_w" "feat/$_w"
done
smg -C "$SMROOT/soltado" submodule deinit -f vendor/lib
echo z >> "$SMROOT/editado/vendor/lib/a"
echo z > "$SMROOT/nuevo/vendor/lib/sin-agregar"
( cd "$SMROOT/commit/vendor/lib" && smg checkout -b trabajo && echo c > c && smg add c && smg commit -qm c && smg checkout --detach origin/main )
( cd "$SMROOT/stash/vendor/lib" && echo s >> a && smg stash )
git -C "$SMROOT/oculto" config submodule.vendor/lib.ignore all; echo z >> "$SMROOT/oculto/vendor/lib/a"
{ [ -z "$(git -C "$SMROOT/commit" status --porcelain)$(git -C "$SMROOT/stash" status --porcelain)" ] && [ -f "$SMROOT/limpio/vendor/lib/a" ] \
    && ! git -C "$SMR" worktree remove "$SMROOT/limpio" 2>/dev/null; } \
  && ok "b3-submod(teeth): git se niega a quitar el limpio, y status no delata el commit ni el stash del submódulo" || bad "b3-submod(teeth): escenario mal armado"
smdry="$(cd "$SMR" && bash "$HOOKS/limpiar.sh" worktrees --dry-run 2>&1)"; smout="$(cd "$SMR" && bash "$HOOKS/limpiar.sh" worktrees 2>&1)"
{ [ ! -d "$SMROOT/limpio" ] && [ ! -d "$SMROOT/soltado" ]; } \
  && ok "b3-submod: integrado y con el submódulo limpio (o soltado con deinit) → se barre" || bad "b3-submod: no barrió el worktree con submódulo limpio; got: $smout"
{ [ -f "$SMROOT/nuevo/vendor/lib/sin-agregar" ] && grep -q z "$SMROOT/editado/vendor/lib/a" && grep -q z "$SMROOT/oculto/vendor/lib/a"; } 2>/dev/null \
  && ok "b3-submod: con archivos sin commitear dentro del submódulo → se conserva, aunque el submódulo esté marcado para ignorarse" || bad "b3-submod: BORRÓ cambios sin commitear de un submódulo; got: $smout"
{ git -C "$SMROOT/commit/vendor/lib" rev-parse -q --verify trabajo && git -C "$SMROOT/stash/vendor/lib" rev-parse -q --verify refs/stash; } >/dev/null 2>&1 \
  && ok "b3-submod: con un commit sin subir o un stash en el submódulo → se conserva" || bad "b3-submod: BORRÓ commits o stashes de un submódulo; got: $smout"
{ printf '%s' "$smout" | grep -q "/commit — 1 commit(s) sin subir en el submódulo vendor/lib" && printf '%s' "$smout" | grep -q "/stash — un stash en el submódulo" && ! grep -q 'por 0 archivo' "$SMR/.claude/memory/bitacora.md"; } \
  && ok "b3-submod: dice por qué lo conserva, y no anota pendientes de 0 archivos" || bad "b3-submod: no dice el motivo real; got: $smout"
[ "$(printf '%s\n' "$smdry" | grep '^limpiar-worktrees:')" = "$(printf '%s\n' "$smout" | grep '^limpiar-worktrees:')" ] \
  && ok "b3-submod: el --dry-run promete lo mismo que hace la corrida" || bad "b3-submod: el dry-run no cuadra con la corrida; dry: $smdry"
smout="$(cd "$SMR" && bash "$HOOKS/limpiar.sh" worktrees --purgar-sucios 2>&1)"
{ [ ! -d "$SMROOT/editado" ] && [ -d "$SMROOT/commit" ] && [ -d "$SMROOT/stash" ]; } \
  && ok "b3-submod: --purgar-sucios se lleva los archivos sueltos, nunca los commits ni el stash de un submódulo" || bad "b3-submod: --purgar-sucios se llevó trabajo del submódulo o no purgó; got: $smout"
rm -rf "$SMROOT"
