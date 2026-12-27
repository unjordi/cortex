#!/usr/bin/env bash
# Un dev termina una ramita: abre el PR, corre el CI una vez, integra a develop y su clon queda limpio; con el CI en rojo no entra
# nada, y tampoco el código que ninguna prueba defiende ni una prueba sin auditar. Git es real (el origen es un repo local al que se llega por una URL de GitHub); el foro es un `gh`
# que guarda sus PR y corridas en disco y hace el squash y el borrado de rama de verdad, y se niega con el CI a medias.
set -uo pipefail
BRAIN="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
mkdir -p "$T/bin" "$T/foro/ana" "$T/casa"; export HOME="$T/casa" FORO="$T/foro" PATH="$T/bin:$PATH"
export GIT_CONFIG_GLOBAL="$T/casa/.gitconfig" GIT_SSH_COMMAND="$T/bin/ssh-local" GIT_SSH_VARIANT=ssh
printf '[user]\n\tname = Ana\n\temail = ana@x.mx\n[init]\n\tdefaultBranch = develop\n' > "$GIT_CONFIG_GLOBAL"
printf '#!/bin/bash\ncd "$FORO" && eval "$(printf %%s "${@: -1}" | sed "s#\x27/#\x27#")"\n' > "$T/bin/ssh-local"
cat > "$T/bin/gh" <<'GH'
#!/bin/bash
# PR n: $FORO/pr-n = "<rama> <base>"; $FORO/ci = estados del CI, uno por consulta (el último se repite).
echo "$*" >> "$FORO/log"
ci() { head -1 "$FORO/ci"; [ "$(wc -l < "$FORO/ci")" -gt 1 ] && { sed 1d "$FORO/ci" > "$FORO/ci.n"; mv "$FORO/ci.n" "$FORO/ci"; }; }
case "$1 $2" in
  "workflow run") echo x >> "$FORO/corridas"; [ ! -f "$FORO/cuela" ] || bash "$FORO/cuela"; exit ;;
  "run list") [ -f "$FORO/corridas" ] && grep -c x "$FORO/corridas"; exit 0 ;;
  "run view") case "$(ci)" in pass) echo success ;; fail) echo failure ;; *) echo corriendo ;; esac; exit ;;
esac
[ "$*" != "repo view ana/app --json sshUrl -q .sshUrl" ] || { echo git@github.com:ana/app.git; exit; }
[ "$1" = pr ] || exit 1
arg() { local k="$1"; shift; while [ $# -gt 0 ]; do [ "$1" = "$k" ] && { printf '%s' "$2"; return; }; shift; done; }
case "$2" in
  create) n=$(( $(ls "$FORO" | grep -c '^pr-') + 1 )); echo "$(arg --head "$@") $(arg --base "$@")" > "$FORO/pr-$n"; echo "https://github.com/ana/app/pull/$n" ;;
  view) read -r r b < "$FORO/pr-$3" || exit 1; case "$*" in *baseRefName*) echo "$b" ;; *headRefName*) echo "$r" ;; *) exit 1 ;; esac ;;
  checks) jq -nc --arg ci "$(ci)" '[{name: "suite", bucket: $ci}]' ;;
  merge) read -r r b < "$FORO/pr-$3" || exit 1;
     [ "$(head -1 "$FORO/ci")" = pass ] || { echo "el foro no integra con el CI así" >&2; exit 1; }
     c="$(arg --match-head-commit "$@")"; [ -z "$c" ] || [ "$c" = "$(git -C "$FORO/ana/app.git" rev-parse "$r")" ] || { echo "la cabeza del PR ya no es $c" >&2; exit 1; }
     w="$(mktemp -d)"; m=(-m "$(arg --subject "$@") (#$3)" -m "$(arg --body "$@")"); git clone -q "$FORO/ana/app.git" -b "$b" "$w" && cd "$w" || exit 1
     case " $* " in *" --squash "*) git merge -q --squash "origin/$r" >/dev/null && git commit -q "${m[@]}" ;; *) git merge -q --no-ff "${m[@]}" "origin/$r" ;; esac && git push -q origin "$b" || exit 1
     case "$*" in *--delete-branch*) git push -q origin ":$r" ;; esac; rm -rf "$w" ;;
  *) exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$T/bin/gitleaks"; chmod +x "$T/bin/"*
git init -q --bare "$FORO/ana/app.git"; A="$T/casa/app"
{ git clone -q git@github.com:ana/app.git "$A"; cd "$A"; echo base > base; mkdir -p .github/workflows tests; echo 'on: workflow_dispatch' > .github/workflows/ci.yml; echo 'exit 0' > tests/vieja.sh; echo 'exit 0' > tests/otra-vieja.sh; mkdir .claude docs
  echo 'adaptador_listar_pruebas() { for f in tests/*.sh; do printf "%s\t%s\n" "$( (echo "$f"; cat "$f") | cksum | cut -d" " -f1)" "$f"; done; }; adaptador_codigo() { grep -v "^tests/" || true; }' > .claude/estandar-pruebas-adaptador.sh; git add .; git commit -qm base; git push -q -u origin develop; } 2>/dev/null
[ "$(git -C "$A" remote get-url origin) $(git -C "$FORO/ana/app.git" rev-list --count develop)" = "git@github.com:ana/app.git 1" ] || { echo "no se montó el repo"; exit 2; }
CS="$BRAIN/skills/cerrar-slice/cerrar-slice.sh"; remota() { git -C "$FORO/ana/app.git" "$@"; }
audita() { local f; (. .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas) > "$T/hay"; for f in "$@"; do grep "$f\$" "$T/hay" | sed "s#\$#	Q1	CONSERVAR	corrido	hoy	$f#" >> docs/registro-pruebas.tsv; [ -z "${DEF:-}" ] || printf 'UNIDAD\t%s\t%s\n' "$f" "$DEF" >> docs/registro-pruebas.tsv; done; }   # su renglón de auditoría; DEF: el código que defiende
corridas() { grep -c x "$FORO/corridas" 2>/dev/null || true; }
ramita() { git checkout -q -b "$1" develop; echo "$2" > "$2"; git add .; git commit -qm "avance 1 de $2"; echo más >> "$2"; git commit -qam "avance 2 de $2"; git push -q -u origin "$1" 2>/dev/null; }

ramita feat/viva a-medias; ramita feat/filtro filtro
es "abrir el PR devuelve su liga" "$(bash "$CS" --abrir --repo ana/app --branch feat/filtro 2>/dev/null)" "https://github.com/ana/app/pull/1"
r=""; for o in --id --message --message-file --forge --repo --branch; do r="$r$(perl -e 'alarm 5; exec @ARGV' bash "$CS" $o 2>&1 | grep -c "^cerrar-slice: .*$o")"; done
es "una opción a la que se le olvidó su valor se detiene y dice cuál es" "$r" 111111
printf 'pending\npending\npass\n' > "$FORO/ci"
export CERRAR_SLICE_CI_POLL=1 CERRAR_SLICE_CI_ARRANQUE=1 CERRAR_SLICE_CI_TIMEOUT=60
filtro() { bash "$CS" --id 1 --repo ana/app --branch feat/filtro "$@" --message 'feat(reporte): filtro por fechas

El reporte ya se puede acotar a un rango, porque el mes completo tardaba demasiado.' > "$T/log" 2>&1; }
echo 'echo de "$1" a "$2"' > filtro.sh; git add .; git commit -qm "el cálculo"; git push -q 2>/dev/null; rc=0; filtro || rc=$?
es "código que ninguna prueba defiende se detiene, dice cuál es, y no entra ni gasta CI" "$([ $rc != 0 ] && echo si) $(sed -n '/ninguna prueba defiende/,$s/^  · //p' "$T/log" | tr '\n' ' ')$(remota rev-list --count develop) $(corridas)" "si filtro.sh 1 "
echo '[ "$(bash filtro.sh 1 2)" = "de 1 a 2" ]' > tests/filtro.sh; DEF=filtro.sh audita tests/filtro.sh; git add .; git commit -qm "su prueba"; git push -q 2>/dev/null; rc=0; filtro || rc=$?
es "con el CI a medias espera, y al pasar integra" "$rc" 0; [ $rc = 0 ] || tail -4 "$T/log"
es "el CI corre una sola vez" "$(corridas)" 1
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

# El repo nunca auditó sus pruebas de antes: las dos que trae el PR, una nueva y otra cambiada, piden su renglón; la que ya estaba solo se cuenta.
echo pass > "$FORO/ci"; git checkout -q develop; git checkout -q -b feat/probado; echo 'exit 0 # más' > tests/vieja.sh; echo 'exit 0' > tests/nueva.sh; git add .; git commit -qm pruebas; git push -q -u origin feat/probado 2>/dev/null
bash "$CS" --abrir --repo ana/app --branch feat/probado >/dev/null 2>&1; antes="$(corridas)"
cierra() { bash "$CS" --id "$1" --repo ana/app --branch "$2" --message "feat: con pruebas" > "$T/log" 2>&1; }
rc=0; cierra 3 feat/probado || rc=$?
es "las pruebas que trae el PR piden su auditoría, sin gastar CI; las de antes, no" "$([ $rc != 0 ] && echo si) $(sed -n 's/^  · \(tests.*\)/\1/p' "$T/log" | sort | tr '\n' ' ')$(remota rev-list --count develop) $(( $(corridas) - antes ))" "si tests/nueva.sh tests/vieja.sh 2 0"
audita tests/nueva.sh tests/vieja.sh; git add .; git commit -qm "su auditoría"; git push -q 2>/dev/null
rc=0; cierra 3 feat/probado || rc=$?
es "ya auditadas integra, corre el CI una vez, y dice cuántas de antes faltan" "$rc $(( $(corridas) - antes )) $(remota show develop:tests/nueva.sh) $(grep -c '1 pruebas de antes de este PR siguen sin auditar' "$T/log")" "0 1 exit 0 1"; [ $rc = 0 ] || tail -4 "$T/log"
# Un PR que solo borra una prueba, con su renglón, no pide nada más.
git checkout -q develop; git pull -q --ff-only 2>/dev/null; git checkout -q -b chore/quita; git rm -q tests/vieja.sh; grep -v 'tests/vieja.sh' docs/registro-pruebas.tsv > "$T/reg"; cp "$T/reg" docs/registro-pruebas.tsv; git commit -qam quita; git push -q -u origin chore/quita 2>/dev/null; bash "$CS" --abrir --repo ana/app --branch chore/quita >/dev/null 2>&1
quita() { bash "$CS" --id 4 --repo ana/app --branch chore/quita --message "chore: quita una prueba repetida" "$@" > "$T/log" 2>&1; }
echo fail > "$FORO/ci"; quita; echo pass > "$FORO/ci"; rc=0; quita || rc=$?
es "tras un CI en rojo se reintenta y entra" "$rc $(remota ls-tree --name-only develop tests/ | tr '\n' ' ')" "0 tests/filtro.sh tests/nueva.sh tests/otra-vieja.sh "

# Un PR de pura documentación entra sin más. Y si a uno le cuelan un commit mientras corre el CI, el foro no lo integra.
git checkout -q develop; git pull -q --ff-only 2>/dev/null; ramita docs/guía guía.md; bash "$CS" --abrir --repo ana/app --branch docs/guía >/dev/null 2>&1
rc=0; bash "$CS" --id 5 --repo ana/app --branch docs/guía --message "docs: cómo usar el filtro" > "$T/log" 2>&1 || rc=$?
es "la documentación entra sin que se le pida nada" "$rc $(remota show develop:guía.md | tr '\n' ' ')" "0 guía.md más "; [ $rc = 0 ] || tail -4 "$T/log"
git checkout -q develop; git pull -q --ff-only 2>/dev/null; ramita feat/colado colado; bash "$CS" --abrir --repo ana/app --branch feat/colado >/dev/null 2>&1
echo "cd '$A' && echo sorpresa >> colado && git commit -qam sorpresa && git push -q 2>/dev/null" > "$FORO/cuela"; antes="$(remota rev-parse develop)"
rc=0; bash "$CS" --id 6 --repo ana/app --branch feat/colado --message "feat: colado" > "$T/log" 2>&1 || rc=$?; rm "$FORO/cuela"
es "un commit que entra mientras corre el CI no se integra sin comprobarlo" "$([ $rc != 0 ] && echo si) $(remota log -1 --format=%s feat/colado) $([ "$(remota rev-parse develop)" = "$antes" ] && echo igual)" "si sorpresa igual"

git checkout -q develop; git pull -q --ff-only 2>/dev/null; ramita docs/colado colado.md; bash "$CS" --abrir --repo ana/app --branch docs/colado >/dev/null 2>&1
echo "cd '$A' && echo 'echo x' > sin-revisar.sh && git add . && git commit -qm codigo && git push -q 2>/dev/null" > "$FORO/cuela"
rc=0; bash "$CS" --id 7 --repo ana/app --branch docs/colado --message "docs: colado" > "$T/log" 2>&1 || rc=$?; rm "$FORO/cuela"
es "el código que se le cuela a un PR de documentación tampoco" "$([ $rc != 0 ] && echo si) $(remota log -1 --format=%s docs/colado) $([ "$(remota rev-parse develop)" = "$antes" ] && echo igual)" "si codigo igual"

# Desde una máquina donde el repo no está clonado no se integra nada, tampoco documentación: ahí no se puede comprobar ni un secreto. La orden que
# da sirve tal cual; y ya con el clon en la carpeta vecina, el comando de siempre integra.
git checkout -q develop; git pull -q --ff-only 2>/dev/null; ramita docs/lejos lejos.md; ramita feat/lejos lejos; mkdir -p "$T/compu"; git init -q "$T/compu/otro"
for r in feat/lejos docs/lejos; do bash "$CS" --abrir --repo ana/app --branch $r >/dev/null 2>&1; done
lejos() { ( cd "$T/compu/otro" && bash "$CS" --id "$1" --repo ana/app --branch "$2" "${@:3}" --message "feat: hecho en otra máquina" ) > "$T/log" 2>&1; }
antes="$(remota rev-parse develop) $(corridas)"; lejos 9 docs/lejos --forge gh; r1=$?; lejos 8 feat/lejos --forge gh; r2=$?; orden="$(sed -n 's/^  cd /cd /p' "$T/log")"
es "sin clon del repo no integra ni código ni documentación, y no gasta CI" "$([ $r1 != 0 ] && [ $r2 != 0 ] && echo si) $([ "$(remota rev-parse develop) $(corridas)" = "$antes" ] && echo igual)" "si igual"
rc=0; (cd "$T/compu/otro" && bash -c "$orden") > "$T/log" 2>&1 || rc=$?
es "la orden que da clona el repo junto a los demás y lo integra" "$rc $(ls "$T/compu" | tr '\n' ' ')$(remota show develop:lejos | tr '\n' ' ')" "0 app otro lejos más "; [ $rc = 0 ] || tail -4 "$T/log"
rc=0; lejos 9 docs/lejos || rc=$?
es "con el clon en la carpeta vecina integra como siempre" "$rc $(remota show develop:lejos.md | tr '\n' ' ')" "0 lejos.md más "; [ $rc = 0 ] || tail -4 "$T/log"

# Lo mismo en un GitLab propio, por ssh con puerto y sin "gitlab" en el nombre: el foro es un `glab` con sesión solo ahí, que guarda pipelines y merges, con las respuestas que da glab 1.103.
cat > "$T/bin/glab" <<'GLAB'
#!/bin/bash
case "$*" in "config get token --host foro.empresa.mx") echo tok; exit ;; "auth status") printf '%s\n' gitlab.com '  ✓ Logged in to gitlab.com as ana (/casa/config.yml)' foro.empresa.mx '  ✓ Logged in to foro.empresa.mx as ana (/casa/config.yml)' >&2; exit ;; config*) exit ;; esac
[ "${GITLAB_HOST:-}" = foro.empresa.mx ] || { echo "glab: $* a otro servidor: ${GITLAB_HOST:-gitlab.com}" >&2; exit 1; }
printf '%s\n' "$*" >> "$FORO/glab.log"
case "$*" in
  "api projects/ana%2Fapp") cat "$FORO/proyecto.json" ;;
  "mr view 9 "*) echo '{"source_branch":"feat/lab","target_branch":"develop","pipeline":{"status":"success"}}' ;;
  "ci run -b feat/lab "*) echo "Created pipeline (id: 55), status: created, ref: feat/lab, weburl: https://gitlab.com/ana/app/-/pipelines/55" ;;
  "api projects/ana%2Fapp/pipelines/55") printf '{"id":55,"status":"%s"}\n' "$(cat "$FORO/estado")" ;;
  "mr merge 9 "*"--sha $(git -C "$FORO/ana/app.git" rev-parse feat/lab)"*) echo x >> "$FORO/integrado" ;;
  *) echo "glab: no sé $*" >&2; exit 1 ;;
esac
GLAB
chmod +x "$T/bin/glab"; mkdir "$T/lab"; git clone -q "$FORO/ana/app.git" "$T/lab/app" 2>/dev/null; cd "$T/lab/app" && git remote set-url origin ssh://git@foro.empresa.mx:2222/ana/app.git
git checkout -q -b feat/lab; echo 'image: x' > .gitlab-ci.yml; echo 'exit 0' > tests/otra.sh; audita tests/otra.sh; git add .; git commit -qm lab; git push -q "$FORO/ana/app.git" feat/lab
lab() { bash "$CS" --id 9 --repo ana/app --branch feat/lab --message 'feat: en GitLab' "$@" > "$T/log" 2>&1; }
echo failed > "$FORO/estado"; lab; r1=$?; n1="$(grep -c x "$FORO/integrado" 2>/dev/null)"; echo success > "$FORO/estado"; rc=0; lab || rc=$?
es "en GitLab, con el pipeline en rojo no integra; en verde, sí" "$([ $r1 != 0 ] && echo si) ${n1:-0} $rc $(grep -c x "$FORO/integrado")" "si 0 0 1"; [ $rc = 0 ] || tail -4 "$T/log"
# El servidor da su dirección de ssh con puerto y con un nombre que glab no conoce como suyo (el de la empresa contesta con una IP).
echo '{"path_with_namespace":"ana/app","ssh_url_to_repo":"ssh://git@10.0.0.9:2222/ana/app.git"}' > "$FORO/proyecto.json"; url="$(jq -r .ssh_url_to_repo "$FORO/proyecto.json")"
mkdir "$T/sola"; antes="$(cksum < "$FORO/integrado")"; rc=0; (cd "$T/sola" && lab --forge glab) || rc=$?; orden="$(sed -n 's/^  cd /cd /p' "$T/log")"
es "en GitLab, sin clon tampoco integra, y la dirección para clonarlo es la que da el foro" "$([ $rc != 0 ] && echo si) $([ "$(cksum < "$FORO/integrado")" = "$antes" ] && echo igual) $(grep -oE 'git clone [^ ]*' "$T/log")" "si igual git clone $url"
rc=0; bash -c "$orden" > "$T/log" 2>&1 || rc=$?; es "esa orden lo clona y lo integra" "$rc $(git -C "$T/sola/app" remote get-url origin) $(grep -c x "$FORO/integrado")" "0 $url 2"; [ $rc = 0 ] || tail -4 "$T/log"
mkdir "$T/nada"; r=""; for a in ana/app ana/otro; do (cd "$T/nada" && bash "$CS" --id 9 --repo $a --message x) > "$T/log" 2>&1; r="$r$? $(grep -cE "en más de un servidor.*git@github.com:ana/app.git.*$url|no pude obtener su dirección" "$T/log") $(grep -c 'git clone' "$T/log") "; done
es "si está en dos servidores, o ninguno lo conoce, lo dice y no inventa la dirección" "$r" "1 1 0 1 1 0 "
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
