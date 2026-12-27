# ═════════════════════════════════════════════════════════════════════════════
### F4 SWEEPER
# ─────────────────────────────────────────────────────────────────────────────
echo "== (g1) no-bypass-deploy: AVISA (no bloquea) al correr instalador/deploy a mano; PRECISO (silencio en dry-run/help/CI/mención) =="
NBD="$HOOKS/no-bypass-deploy.sh"
# HOME AISLADO (hermético): no-bypass-deploy es tier `global`; HOME aislado para no heredar settings reales si en
# $HOME/.claude/hooks/ ya hay copia GLOBAL (la instala install-brain). Con un $HOME temporal VACÍO el test
# no depende de si esta máquina tiene el brain global instalado — antes daba falso-VERDE (sin global) y
# tras instalar el global daba falso-ROJO (la copia del repo cedía). Ver #80.
G1H="$(mktemp -d "${TMPDIR:-/tmp}/brain-g1.XXXXXX")"
# alimenta un comando por stdin (JSON) y devuelve el additionalContext (vacío = silencio)
# Y además el hook calla en CI (CI/GITHUB_ACTIONS/GITLAB_CI/BUILD_ID) porque ahí el pipeline ES la
# herramienta. Este test ejercita la vía de AVISO (máquina de dev) → limpia esas env vars también.
# Dos causas de silencio (dedupe-por-global y detección-de-CI), dos blindajes: env -u … + HOME aislado.
nbd_ctx() { printf '{"tool_input":{"command":%s}}' "$(jq -Rn --arg c "$1" '$c')" | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u BUILD_ID HOME="$G1H" bash "$NBD" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
# Listas por regla: cada renglón es un comando tal como lo escribe un Claude. nbd_lista <A avisa|W avisa y manda al
# widget|C calla> → los renglones que NO cumplieron.
nbd_lista() { local _q="$1" _l _v _mal=""; while IFS= read -r _l; do case "$(nbd_ctx "$_l")" in '') _v=C ;; *WIDGET*) _v=W ;; *) _v=A ;; esac; [ "$_v" = "$_q" ] || _mal="$_mal [$_l]"; done; printf '%s' "$_mal"; }

r="$(nbd_lista W <<'X'
bash brain/install-brain.sh
./uninstall-brain.sh
bash ~/.cortex/brain/install-brain.sh
bash $HOME/.cortex/brain/install-brain.sh
bash "$HOME/.cortex/brain/install-brain.sh"
bash 'brain/install-brain.sh'
HOME="$T" bash "brain/install-brain.sh"
pwsh -File install-brain.ps1
bash -c "./install-brain.sh"
X
)"
[ -z "$r" ] && ok "g1: el instalador del cerebro corrido a mano → avisa y manda al widget" || bad "g1: el instalador del cerebro a mano no mandó al widget:$r"

r="$(nbd_lista A <<'X'
bash deploy.sh
./scripts/deploy.sh
/usr/local/bin/install.sh
"./install.sh"
./publish.sh
./deploy.sh -h prod-host
make deploy
just install
X
)"
[ -z "$r" ] && ok "g1: el instalador o deploy de otro proyecto → avisa, sin mandar al widget de cortex" || bad "g1: calló (o mandó al widget) ante un deploy ajeno:$r"

# avisa SIN frenar: la llamada sigue su curso
r="$(printf '{"tool_input":{"command":"./install.sh"}}' | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u BUILD_ID HOME="$G1H" bash "$NBD")"; rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$r" | jq -e '.hookSpecificOutput | .hookEventName=="PreToolUse" and has("additionalContext") and (has("permissionDecision")|not)' >/dev/null; } \
  && ok "g1: avisa sin bloquear" || bad "g1: el aviso bloqueó o no salió por additionalContext (rc=$rc)"

r=""; for v in CI GITHUB_ACTIONS GITLAB_CI BUILD_ID; do
  [ -z "$(printf '{"tool_input":{"command":"./install.sh"}}' | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u BUILD_ID "$v=1" HOME="$G1H" bash "$NBD")" ] || r="$r $v"; done
[ -z "$r" ] && ok "g1: en CI calla (el pipeline ES la herramienta)" || bad "g1: avisó dentro de CI:$r"

r="$(nbd_lista A <<'X'
./install.sh 2>&1 | tail -n 20
./publish.sh | head -n 5
./deploy.sh; ls --help
X
)"
[ -z "$r" ] && ok "g1: el -n o --help de OTRO subcomando no silencia la instalación" || bad "g1: calló por la bandera de otro subcomando:$r"

r="$(nbd_lista A <<'X'
helm install r ./chart
helm upgrade r ./chart -n prod
kubectl apply -f m.yaml -n prod
sudo kubectl apply -f m.yaml
helm -n prod upgrade r ./chart
helm --kube-context x upgrade r ./chart
kubectl -n prod apply -f m.yaml
kubectl apply -k overlays/prod
X
)"
[ -n "$(nbd_ctx "$(printf 'kubectl apply \\\n -f x.yaml')")" ] || r="$r [kubectl apply partido con \\]"
[ -z "$r" ] && ok "g1: helm/kubectl con namespace o banderas antes del verbo → AVISA" || bad "g1: calló ante helm/kubectl con namespace o banderas:$r"

r="$(nbd_lista A <<'X'
sudo ./install.sh
FOO=bar ./install.sh
nohup ./install.sh
sudo nohup ./install.sh
source install.sh
. install.sh
bash -x install.sh
eval ./install.sh
cd x && ./install.sh
sudo -E ./install.sh
sudo -u root ./install.sh
env -i A=1 bash install.sh
(cd x && ./install.sh)
(./install.sh)
if true; then ./install.sh; fi
make -C app deploy
make -j4 install
sudo make install
X
)"
[ -z "$r" ] && ok "g1: envoltorio con banderas, subshell, condicional y make con banderas → AVISA" || bad "g1: calló ante una ejecución envuelta:$r"

r="$(nbd_lista C <<'X'
bash install-brain.sh --dry-run
bash install-brain.sh --help
kubectl apply -f m.yaml --dry-run=client
helm list
bash test-brain.sh
cat install.sh
ls -1 install.sh bootstrap.sh uninstall.sh
ls bootstrap.sh macos/install.sh
git log --since=2026-08-01 -- brain/install-brain.sh
git show HEAD~1:brain/install-brain.sh
git diff -- scripts/deploy.sh
git add ~/proj/install.sh
echo "acuérdate de correr install-brain.sh"
gh pr create --body "corre install-brain.sh para desplegar" --fill
bash -n brain/install-brain.sh
make -n deploy
make -C deploy test
helm -n prod list
kubectl -n prod get -f m.yaml
command -v install.sh
chmod +x "./install.sh"
git add "brain/install-brain.sh"
grep "install.sh" README.md
sudo cat ./install.sh
git commit -m "corre 'install.sh' y ya"
X
)"
{ [ -z "$r" ] && [ -z "$(nbd_ctx "$(printf 'kubectl apply \\\n -f x.yaml \\\n --dry-run=client')")" ] \
    && [ -z "$(nbd_ctx "$(printf 'git commit -F /dev/stdin <<MSG\nfix: x\nbash brain/install-brain.sh adentro del mensaje\nMSG')")" ]; } \
  && ok "g1: revisar, listar o nombrar el instalador (con o sin comillas) NO dispara" || bad "g1: disparó sin que nada se instalara:$r"
rm -rf "$G1H"
