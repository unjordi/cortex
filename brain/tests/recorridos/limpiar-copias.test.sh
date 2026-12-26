#!/usr/bin/env bash
# Alguien termina una rama en una copia de trabajo, la integra y corre `limpiar.sh worktrees`: la copia se va, salvo que
# traiga un .env o una nota *.local.md que solo exista ahí. Repo real con copias reales; el foro no se consulta.
set -uo pipefail
BRAIN="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1; mkdir -p "$HOME"
git config --global user.name x; git config --global user.email x@x; git config --global init.defaultBranch develop
R="$T/app"; git init -q "$R"; cd "$R" || exit 1
printf '.env\n.env.*\n*.local.md\nnode_modules/\nbin/\n.claude/worktrees/\n' > .gitignore
echo hola > a.txt; git add -A; git commit -qm inicio
echo "CLAVE=principal" > .env

copia() {  # copia NOMBRE → copia de trabajo de una rama con un commit ya integrado a develop
  git worktree add -q -b "feat/$1" "$T/wt/$1" develop
  echo "$1" > "$T/wt/$1/$1.txt"; git -C "$T/wt/$1" add -A; git -C "$T/wt/$1" commit -qm "$1"
  git merge -q --no-ff -m "integra $1" "feat/$1"
}
for n in vacia igual distinto nota regenerable; do copia "$n"; done
cp .env "$T/wt/igual/.env"
echo "CLAVE=otra" > "$T/wt/distinto/.env"
mkdir -p "$T/wt/nota/docs con espacio"; echo "lo que averigüé" > "$T/wt/nota/docs con espacio/ideas.local.md"
mkdir -p "$T/wt/regenerable/node_modules/paquete" "$T/wt/regenerable/bin"
echo "X=1" > "$T/wt/regenerable/node_modules/paquete/.env"; echo binario > "$T/wt/regenerable/bin/app"

quedan() { ls "$T/wt" | tr '\n' ' '; }
limpiar() { bash "$BRAIN/hooks/limpiar.sh" worktrees "$@" 2>&1; }
es "están las cinco copias" "$(quedan)" "distinto igual nota regenerable vacia "
es "y git status no ve nada pendiente en ninguna" "$(for d in "$T"/wt/*; do git -C "$d" status --porcelain; done)" ""

seco="$(limpiar --dry-run)"
es "el ensayo no quita ninguna" "$(quedan)" "distinto igual nota regenerable vacia "
es "y anuncia las mismas tres que se van a ir" "$(printf '%s\n' "$seco" | sed -n 's#.*\[dry\] zombie: .*/wt/\([a-z]*\) .*#\1#p' | sort | tr '\n' ' ')" "igual regenerable vacia "

real="$(limpiar)"
es "se quedan la del .env distinto y la de la nota" "$(quedan)" "distinto nota "
es "con su .env intacto" "$(cat "$T/wt/distinto/.env" 2>/dev/null)" "CLAVE=otra"
es "y su nota intacta" "$(cat "$T/wt/nota/docs con espacio/ideas.local.md" 2>/dev/null)" "lo que averigüé"
es "dice qué archivo detuvo a cada una" "$(printf '%s\n' "$real" | sed -n 's#.*SUCIO.*/wt/\([a-z]*\) — \(.*\): git lo ignora.*#\1=\2#p' | sort | tr '\n' '|')" "distinto=.env|nota=docs con espacio/ideas.local.md|"

cp "$T/wt/distinto/.env" .env; limpiar >/dev/null
es "guardado ese .env en la copia principal, su copia ya se va" "$(quedan)" "nota "
limpiar --purgar-sucios >/dev/null
es "y pidiéndolo expresamente se va la última" "$(quedan)" ""
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
