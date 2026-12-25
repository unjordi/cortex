#!/usr/bin/env bash
# Un dev termina una ramita: abre el PR, espera el CI, integra a develop y su clon queda limpio; con el CI en rojo
# no entra nada. Git es real (el origen es un repo local al que se llega por una URL de GitHub); el foro es un `gh`
# que guarda sus PR en disco y hace el squash y el borrado de rama de verdad, y se niega con el CI a medias.
set -uo pipefail
BRAIN="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
mkdir -p "$T/bin" "$T/foro/ana" "$T/casa"; export HOME="$T/casa" FORO="$T/foro" PATH="$T/bin:$PATH"
export GIT_CONFIG_GLOBAL="$T/casa/.gitconfig" GIT_SSH_COMMAND="$T/bin/ssh-local"
printf '[user]\n\tname = Ana\n\temail = ana@x.mx\n[init]\n\tdefaultBranch = develop\n' > "$GIT_CONFIG_GLOBAL"
printf '#!/bin/bash\ncd "$FORO" && eval "${@: -1}"\n' > "$T/bin/ssh-local"
cat > "$T/bin/gh" <<'GH'
#!/bin/bash
# PR n: $FORO/pr-n = "<rama> <base>"; $FORO/ci = estados del CI, uno por consulta (el último se repite)
echo "$*" >> "$FORO/log"; [ "$1" = pr ] || exit 1
arg() { local k="$1"; shift; while [ $# -gt 0 ]; do [ "$1" = "$k" ] && { printf '%s' "$2"; return; }; shift; done; }
case "$2" in
  create) n=$(( $(ls "$FORO" | grep -c '^pr-') + 1 )); echo "$(arg --head "$@") $(arg --base "$@")" > "$FORO/pr-$n"; echo "https://github.com/ana/app/pull/$n" ;;
  view) read -r r b < "$FORO/pr-$3" || exit 1; case "$*" in *baseRefName*) echo "$b" ;; *headRefName*) echo "$r" ;; *) exit 1 ;; esac ;;
  checks) e="$(head -1 "$FORO/ci")"; [ "$(wc -l < "$FORO/ci")" -gt 1 ] && { sed 1d "$FORO/ci" > "$FORO/ci.n"; mv "$FORO/ci.n" "$FORO/ci"; }
     echo "[{\"bucket\":\"$e\"}]" ;;
  merge) read -r r b < "$FORO/pr-$3" || exit 1; [ "$(head -1 "$FORO/ci")" = pass ] || { echo "el foro no integra con el CI así" >&2; exit 1; }
     w="$(mktemp -d)"; git clone -q "$FORO/ana/app.git" -b "$b" "$w" && cd "$w" && git merge -q --squash "origin/$r" >/dev/null \
       && git commit -q -m "$(arg --subject "$@") (#$3)" -m "$(arg --body "$@")" && git push -q origin "$b" || exit 1
     case "$*" in *--delete-branch*) git push -q origin ":$r" ;; esac; rm -rf "$w" ;;
  *) exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$T/bin/gitleaks"; chmod +x "$T/bin/"*
git init -q --bare "$FORO/ana/app.git"; A="$T/casa/app"
{ git clone -q git@github.com:ana/app.git "$A"; cd "$A"; echo base > base; git add .; git commit -qm base; git push -q -u origin develop; } 2>/dev/null
[ "$(git -C "$A" remote get-url origin) $(git -C "$FORO/ana/app.git" rev-list --count develop)" = "git@github.com:ana/app.git 1" ] || { echo "no se montó el repo"; exit 2; }
CS="$BRAIN/skills/cerrar-slice/cerrar-slice.sh"; remota() { git -C "$FORO/ana/app.git" "$@"; }
ramita() { git checkout -q -b "$1" develop; echo "$2" > "$2"; git add .; git commit -qm "avance 1 de $2"; echo más >> "$2"; git commit -qam "avance 2 de $2"; git push -q -u origin "$1" 2>/dev/null; }

ramita feat/viva a-medias; ramita feat/filtro filtro
es "abrir el PR devuelve su liga" "$(bash "$CS" --abrir --repo ana/app --branch feat/filtro 2>/dev/null)" "https://github.com/ana/app/pull/1"
printf 'pending\npending\npass\n' > "$FORO/ci"
rc=0; CERRAR_SLICE_CI_POLL=1 bash "$CS" --id 1 --repo ana/app --branch feat/filtro --wait-ci --message 'feat(reporte): filtro por fechas

El reporte ya se puede acotar a un rango, porque el mes completo tardaba demasiado.' > "$T/log" 2>&1 || rc=$?
es "con el CI a medias espera, y al pasar integra" "$rc" 0; [ $rc = 0 ] || tail -4 "$T/log"
es "develop recibe el trabajo completo en un solo commit" "$(remota rev-list --count develop) $(remota show develop:filtro | tr '\n' ' ')" "2 filtro más "
es "el commit cuenta qué cambió y de qué rama y PR salió" "$(remota log -1 --format=%B develop | grep -cE '^feat\(reporte\): filtro por fechas|^El reporte ya se puede acotar|^Rama: feat/filtro$|^PR: #1$')" 4
es "la rama ya no está en el foro; la otra sí" "$(remota branch --format='%(refname:short)' | tr '\n' ' ')" "develop feat/viva "

git checkout -q develop; git pull -q --ff-only 2>/dev/null
bash "$BRAIN/hooks/limpiar.sh" ramas > "$T/log" 2>&1
es "al barrer, en su clon queda solo lo que sigue vivo" "$(git branch --format='%(refname:short)' | tr '\n' ' ')" "develop feat/viva "

ramita fix/roto roto; bash "$CS" --abrir --repo ana/app --branch fix/roto >/dev/null 2>&1; echo fail > "$FORO/ci"
rc=0; bash "$CS" --id 2 --repo ana/app --branch fix/roto --wait-ci --message 'fix: algo que no pasa el CI' > "$T/log" 2>&1 || rc=$?
es "con el CI en rojo se detiene y lo dice" "$([ $rc != 0 ] && echo si) $(grep -c 'ROJO' "$T/log")" "si 1"
es "y no entra nada a develop ni se pierde la rama" "$(remota rev-list --count develop) $(remota branch --list fix/roto | tr -d ' ')" "2 fix/roto"
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
