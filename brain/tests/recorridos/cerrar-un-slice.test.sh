#!/usr/bin/env bash
# Un dev termina una ramita: abre el PR, corre el CI una vez, integra a develop y su clon queda limpio; con el CI en rojo no entra
# nada, y un PR que toca pruebas no entra sin la revisión escrita de quien lo revisó. Git es real (el origen es un repo local al que se llega por una URL de GitHub); el foro es un `gh`
# que guarda sus PR, comentarios y corridas en disco y hace el squash y el borrado de rama de verdad, y se niega con el CI a medias.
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
echo "$*" >> "$FORO/log"
ci() { head -1 "$FORO/ci"; [ "$(wc -l < "$FORO/ci")" -gt 1 ] && { sed 1d "$FORO/ci" > "$FORO/ci.n"; mv "$FORO/ci.n" "$FORO/ci"; }; }
case "$1 $2" in
  "workflow run") echo x >> "$FORO/corridas"; exit ;;
  "run list") [ -f "$FORO/corridas" ] && grep -c x "$FORO/corridas"; exit 0 ;;
  "run view") case "$(ci)" in pass) echo success ;; fail) echo failure ;; *) echo corriendo ;; esac; exit ;;
esac
[ "$1" = pr ] || exit 1
arg() { local k="$1"; shift; while [ $# -gt 0 ]; do [ "$1" = "$k" ] && { printf '%s' "$2"; return; }; shift; done; }
case "$2" in
  create) n=$(( $(ls "$FORO" | grep -c '^pr-') + 1 )); echo "$(arg --head "$@") $(arg --base "$@")" > "$FORO/pr-$n"; echo "https://github.com/ana/app/pull/$n" ;;
  comment) n=$(( $(ls "$FORO" | grep -c '^nota-') + 1 )); cat > "$FORO/nota-$n-pr$3"; echo "https://github.com/ana/app/pull/$3#nota-$n" ;;
  view) read -r r b < "$FORO/pr-$3" || exit 1; case "$*" in *"--json comments"*) for f in "$FORO"/nota-*-pr"$3"; do [ -f "$f" ] && { n="${f##*/nota-}"; jq -Rs --arg u "https://github.com/ana/app/pull/$3#nota-${n%%-*}" '{body: ., url: $u}' "$f"; }; done | jq -s '{comments: .}' ;; *baseRefName*) echo "$b" ;; *headRefName*) echo "$r" ;; *) exit 1 ;; esac ;;
  checks) echo "[{\"bucket\":\"$(ci)\"}]" ;;
  merge) read -r r b < "$FORO/pr-$3" || exit 1; [ "$(head -1 "$FORO/ci")" = pass ] || { echo "el foro no integra con el CI así" >&2; exit 1; }
     w="$(mktemp -d)"; m=(-m "$(arg --subject "$@") (#$3)" -m "$(arg --body "$@")"); git clone -q "$FORO/ana/app.git" -b "$b" "$w" && cd "$w" || exit 1
     case " $* " in *" --squash "*) git merge -q --squash "origin/$r" >/dev/null && git commit -q "${m[@]}" ;; *) git merge -q --no-ff "${m[@]}" "origin/$r" ;; esac && git push -q origin "$b" || exit 1
     case "$*" in *--delete-branch*) git push -q origin ":$r" ;; esac; rm -rf "$w" ;;
  *) exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$T/bin/gitleaks"; chmod +x "$T/bin/"*
git init -q --bare "$FORO/ana/app.git"; A="$T/casa/app"
{ git clone -q git@github.com:ana/app.git "$A"; cd "$A"; echo base > base; mkdir -p .github/workflows tests; echo 'on: workflow_dispatch' > .github/workflows/ci.yml; echo 'exit 0' > tests/vieja.sh; git add .; git commit -qm base; git push -q -u origin develop; } 2>/dev/null
[ "$(git -C "$A" remote get-url origin) $(git -C "$FORO/ana/app.git" rev-list --count develop)" = "git@github.com:ana/app.git 1" ] || { echo "no se montó el repo"; exit 2; }
CS="$BRAIN/skills/cerrar-slice/cerrar-slice.sh"; remota() { git -C "$FORO/ana/app.git" "$@"; }
ramita() { git checkout -q -b "$1" develop; echo "$2" > "$2"; git add .; git commit -qm "avance 1 de $2"; echo más >> "$2"; git commit -qam "avance 2 de $2"; git push -q -u origin "$1" 2>/dev/null; }

ramita feat/viva a-medias; ramita feat/filtro filtro
es "abrir el PR devuelve su liga" "$(bash "$CS" --abrir --repo ana/app --branch feat/filtro 2>/dev/null)" "https://github.com/ana/app/pull/1"
printf 'pending\npending\npass\n' > "$FORO/ci"
export CERRAR_SLICE_CI_POLL=1 CERRAR_SLICE_CI_ARRANQUE=1
rc=0; bash "$CS" --id 1 --repo ana/app --branch feat/filtro --message 'feat(reporte): filtro por fechas

El reporte ya se puede acotar a un rango, porque el mes completo tardaba demasiado.' > "$T/log" 2>&1 || rc=$?
es "con el CI a medias espera, y al pasar integra" "$rc" 0; [ $rc = 0 ] || tail -4 "$T/log"
es "sin pruebas de por medio no pide revisión ni comenta, y corre el CI una sola vez" "$(grep -c 'falta la revisión' "$T/log") $(ls "$FORO" | grep -c '^nota-') $(grep -c x "$FORO/corridas")" "0 0 1"
es "develop recibe el trabajo completo en un solo commit" "$(remota rev-list --count develop) $(remota show develop:filtro | tr '\n' ' ')" "2 filtro más "
es "el commit cuenta qué cambió y de qué rama y PR salió" "$(remota log -1 --format=%B develop | grep -cE '^feat\(reporte\): filtro por fechas|^El reporte ya se puede acotar|^Rama: feat/filtro$|^PR: #1$')" 4
es "la rama ya no está en el foro; la otra sí" "$(remota branch --format='%(refname:short)' | tr '\n' ' ')" "develop feat/viva "

git checkout -q develop; git pull -q --ff-only 2>/dev/null
bash "$BRAIN/hooks/limpiar.sh" ramas > "$T/log" 2>&1
es "al barrer, en su clon queda solo lo que sigue vivo" "$(git branch --format='%(refname:short)' | tr '\n' ' ')" "develop feat/viva "

ramita fix/roto roto; bash "$CS" --abrir --repo ana/app --branch fix/roto >/dev/null 2>&1; printf 'fail\npass\n' > "$FORO/ci"   # el pipeline que lanzó sale en rojo aunque el foro no se lo cuelgue al PR
rc=0; bash "$CS" --id 2 --repo ana/app --branch fix/roto --message 'fix: algo que no pasa el CI' > "$T/log" 2>&1 || rc=$?
es "con el CI en rojo se detiene y lo dice" "$([ $rc != 0 ] && echo si) $(grep -c 'ROJO' "$T/log")" "si 1"
es "y no entra nada a develop ni se pierde la rama" "$(remota rev-list --count develop) $(remota branch --list fix/roto | tr -d ' ')" "2 fix/roto"

# El PR trae una prueba nueva y otra cambiada: sin la revisión escrita se detiene antes de gastar CI y antes de comentar nada.
echo pass > "$FORO/ci"; git checkout -q develop; git checkout -q -b feat/probado; echo 'exit 0 # más' > tests/vieja.sh; echo 'exit 0' > tests/nueva.sh; git add .; git commit -qm pruebas; git push -q -u origin feat/probado 2>/dev/null
bash "$CS" --abrir --repo ana/app --branch feat/probado >/dev/null 2>&1; antes="$(grep -c x "$FORO/corridas")"
cierra() { bash "$CS" --id "$1" --repo ana/app --branch "$2" --message "feat: con pruebas

Contraprueba: tests/nueva.sh — FAIL en el total contra develop" "${@:3}" > "$T/log" 2>&1; }
rc=0; cierra 3 feat/probado || rc=$?
es "un PR que toca pruebas, sin revisión, se detiene y dice cuáles son y qué falta" "$([ $rc != 0 ] && echo si) $(grep -cE 'agrega: tests/nueva.sh|cambia: tests/vieja.sh|falta la revisión.*--revision' "$T/log")" "si 3"
es "y no entró, no comentó y no gastó CI" "$(remota rev-list --count develop) $(ls "$FORO" | grep -c '^nota-') $(( $(grep -c x "$FORO/corridas") - antes ))" "2 0 0"
printf 'Leí las dos pruebas.\nLa nueva cae contra develop.\n' > "$T/rev.md"; mkdir "$T/casa/notas"; cp "$T/rev.md" "$T/casa/notas/"; rc=0; (cd "$T/casa/notas" && cierra 3 feat/probado --revision rev.md) || rc=$?
es "con la revisión, integra" "$rc $(remota show develop:tests/nueva.sh)" "0 exit 0"; [ $rc = 0 ] || tail -4 "$T/log"
es "la revisión quedó en el PR con su marca y completa" "$(tr '\n' '|' < "$FORO/nota-1-pr3")" "<!-- revision-estandar-pruebas -->|Leí las dos pruebas.|La nueva cae contra develop."
es "se publicó antes de correr el CI, que corrió una vez" "$(grep -oE '^(pr comment|workflow run)' "$FORO/log" | tail -2 | tr '\n' ' ')$(( $(grep -c x "$FORO/corridas") - antes ))" "pr comment workflow run 1"
es "el commit de develop lleva la liga a la revisión" "$(remota log -1 --format=%B develop | grep '^Revisión:')" "Revisión: https://github.com/ana/app/pull/3#nota-1"

# Borrar una prueba también se revisa; no hay contraprueba que pedir. Un segundo intento con la misma revisión no la repite.
git checkout -q develop; git pull -q --ff-only 2>/dev/null; git checkout -q -b chore/quita; git rm -q tests/vieja.sh; git commit -qm quita; git push -q -u origin chore/quita 2>/dev/null; bash "$CS" --abrir --repo ana/app --branch chore/quita >/dev/null 2>&1
quita() { bash "$CS" --id 4 --repo ana/app --branch chore/quita --message "chore: quita una prueba repetida" "$@" > "$T/log" 2>&1; }
rc=0; quita || rc=$?; es "un PR que solo borra una prueba pide la revisión" "$([ $rc != 0 ] && echo si) $(grep -cE 'borra: tests/vieja.sh|falta la revisión' "$T/log")" "si 2"
echo fail > "$FORO/ci"; quita --revision "$T/rev.md"; echo pass > "$FORO/ci"; rc=0; quita --revision "$T/rev.md" || rc=$?
es "tras un CI en rojo se reintenta y entra, con la revisión publicada una sola vez" "$rc $(ls "$FORO" | grep -c 'pr4$') $(remota ls-tree --name-only develop tests/ | tr '\n' ' ')" "0 1 tests/nueva.sh "

# Lo mismo en GitLab: el foro es un `glab` que guarda notas, pipelines y merges, con las respuestas que da glab 1.103.
cat > "$T/bin/glab" <<'GLAB'
#!/bin/bash
printf '%s\n' "$*" >> "$FORO/glab.log"
case "$*" in
  "mr view 9 "*) echo '{"source_branch":"feat/lab","target_branch":"develop","pipeline":{"status":"success"}}' ;;
  "api projects/ana%2Fapp/merge_requests/9/notes?per_page=100") cat "$FORO/notas.json" 2>/dev/null || echo '[]' ;;
  "api --method POST projects/ana%2Fapp/merge_requests/9/notes -f body="*) jq -n --arg b "${6#body=}" '[{id: 41, body: $b}]' > "$FORO/notas.json"; jq '.[0]' "$FORO/notas.json" ;;
  "ci run -b feat/lab "*) echo "Created pipeline (id: 55), status: created, ref: feat/lab, weburl: https://gitlab.com/ana/app/-/pipelines/55" ;;
  "api projects/ana%2Fapp/pipelines/55") printf '{"id":55,"status":"%s"}\n' "$(cat "$FORO/estado")" ;;
  "mr merge 9 "*) echo x >> "$FORO/integrado" ;;
  *) echo "glab: no sé $*" >&2; exit 1 ;;
esac
GLAB
chmod +x "$T/bin/glab"; mkdir "$T/lab"; git clone -q "$FORO/ana/app.git" "$T/lab/app" 2>/dev/null; cd "$T/lab/app" && git remote set-url origin git@gitlab.com:ana/app.git
git checkout -q -b feat/lab; echo 'image: x' > .gitlab-ci.yml; echo 'exit 0' > tests/otra.sh; git add .; git commit -qm lab
lab() { bash "$CS" --id 9 --repo ana/app --branch feat/lab --revision "$T/rev.md" --message 'feat: en GitLab

Contraprueba: tests/otra.sh — FAIL en el total contra develop' > "$T/log" 2>&1; }
echo failed > "$FORO/estado"; lab; r1=$?; n1="$(grep -c x "$FORO/integrado" 2>/dev/null)"; echo success > "$FORO/estado"; rc=0; lab || rc=$?
es "en GitLab, con el pipeline en rojo no integra; en verde, sí" "$([ $r1 != 0 ] && echo si) ${n1:-0} $rc $(grep -c x "$FORO/integrado")" "si 0 0 1"; [ $rc = 0 ] || tail -4 "$T/log"
es "la revisión quedó en una nota del MR, una sola vez, y el squash la cita" "$(jq -r '.[0].body' "$FORO/notas.json" | tr '\n' '|') $(grep -c 'method POST' "$FORO/glab.log") $(grep -c '^Revisión: !9 (nota 41)' "$FORO/glab.log")" "<!-- revision-estandar-pruebas -->|Leí las dos pruebas.|La nueva cae contra develop.| 1 1"
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
