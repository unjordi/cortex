#!/usr/bin/env bash
# no-bypass-deploy.sh — PreToolUse/Bash: AVISA (NO bloquea) cuando se corre A MANO el instalador/deploy
# de un proyecto en vez de su HERRAMIENTA OFICIAL. Mecaniza la norma "Actualiza por la herramienta real"
# (B1): el cerebro/widget se actualiza con el WIDGET (su updater ⬆), NUNCA corriendo install-brain.sh /
# install.sh a pelo — generalizado a CUALQUIER install/deploy del proyecto (deploy.sh, publish, make
# install/deploy, just deploy). Correr el script crudo se salta backup/escritura-atómica/sello-de-versión/
# re-cableado/verificación que la herramienta orquesta → deja media instalación o una versión que MIENTE.
#
# FAIL-SAFE: solo AVISA (additionalContext), jamás bloquea; ante duda NO dispara. Precisión: NO dispara
# en --dry-run/-n/--help (no mutan), NI en CI (ahí el pipeline ES la herramienta), NI sobre una
# MENCIÓN entrecomillada del instalador (dato de un grep/echo/mensaje). Fail-open sin jq.
#
command -v jq >/dev/null 2>&1 || exit 0

# CI: el pipeline ES la herramienta oficial → nunca avisamos ahí.
if [ -n "${CI:-}" ] || [ -n "${GITLAB_CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${BUILD_ID:-}" ]; then
  exit 0
fi

input=$(cat 2>/dev/null || true)
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)
[ -z "$cmd" ] && exit 0

# PRE-FILTRO barato (capa determinista, en-proceso): si el comando NO menciona NINGÚN gatillo posible
# (install/deploy/publish/make/just — 'uninstall-brain' contiene 'install'), no puede disparar → early-exit
# ANTES de gastar sed/tr/grep (~5 subprocesos) en el camino COMÚN. Conservador: filtra sobre el cmd CRUDO
# (superset de lo que verían los regex tras des-entrecomillar) → JAMÁS salta un caso que sí debería avisar;
# a lo más CONTINÚA de más (p. ej. 'deploy' dentro de comillas), y ahí el chequeo real decide. nocasematch
# (bash≥3.1, macOS-safe) para cubrir INSTALL/Deploy/etc. sin re-lowercasear aquí.
shopt -s nocasematch 2>/dev/null
case "$cmd" in *install*|*deploy*|*publish*|*make*|*just*|*kubectl*|*helm*) : ;; *) exit 0 ;; esac
shopt -u nocasematch 2>/dev/null

# Quita literales entrecomillados → una MENCIÓN del instalador (grep/echo/doc) no dispara. La lib compartida
# conserva lo que un ejecutor sí corre: `bash -c "install.sh"` o un heredoc que alimenta un intérprete.
# shellcheck source=analizar-comando-git.sh
_ACGLIB="$(dirname "$0")/analizar-comando-git.sh"
[ -f "$_ACGLIB" ] && . "$_ACGLIB"
# Una palabra suelta entre comillas ("$HOME/x/install.sh") es la misma palabra sin ellas: se le quitan ANTES de
# borrar literales, o la ruta citada desaparecería con ellos. Si es ejecución o argumento lo decide su posición.
cmd=$(printf '%s' "$cmd" | sed -E "s#\"([][A-Za-z0-9_./~\${}-]+)\"#\1#g; s#'([A-Za-z0-9_./~-]+)'#\1#g")
if command -v acg_despoja_comillas >/dev/null 2>&1; then
  unquoted=$(acg_despoja_comillas "$cmd")
else
  unquoted=$(printf '%s' "$cmd" | sed "s/'[^']*'//g; s/\"[^\"]*\"//g")
fi

# UN SUBCOMANDO POR LÍNEA (une las continuaciones con '\' y parte en ; & | ` y salto), sin lo que va delante del
# comando real: '(' , palabras del shell, VAR=val y envoltorios con sus banderas. Así una bandera de OTRO
# subcomando (`./install.sh | tail -n 20`, `./deploy.sh; ls --help`) no silencia a éste.
_vb='(-[ugpCDhRTU][[:space:]]+[^[:space:]]+|-[^[:space:]]*)'   # bandera de sudo/env, con o sin valor aparte
_lead="^[[:space:]]*(\\(|[{!][[:space:]]|(then|do|else|if|while)[[:space:]]|[a-z_][a-z0-9_]*=[^[:space:]]*[[:space:]]|(command|((sudo|env|nohup|exec|time)([[:space:]]+${_vb})*))[[:space:]])[[:space:]]*"
segs=$(printf '%s' "$unquoted" | tr 'A-Z' 'a-z' \
  | awk '{ if (sub(/\\$/,"")) printf "%s ",$0; else print }' | tr ';&|`' '\n\n\n\n' \
  | sed -E -e ':a' -e "s/${_lead}//" -e 'ta')

# RUNNER = token entero (no la cola '.sh' de otro nombre), con banderas cortas: `bash -x`, `bash -c`, `. x`.
_bnd='(^|[^[:alnum:]._])'
_pfx="(^[[:space:]]*|${_bnd}(bash|sh|zsh)([[:space:]]+-[a-z]+)*[[:space:]]+|${_bnd}(eval|source|\\.)[[:space:]]+|${_bnd}pwsh[[:space:]]+-file[[:space:]]+|${_bnd}-c[[:space:]]+)"
# La ruta COMPLETA nace justo tras el prefijo; un '/' suelto pegado al nombre (`git add brain/install-brain.sh`)
# es un argumento, no una ejecución.
_path='(~/|\$\{?home\}?/|\./|/)?([a-z0-9_.-]+/)*'
_end='([[:space:]]|$|\))'
brain_re="${_pfx}${_path}(install-brain|uninstall-brain)\\.(sh|ps1)${_end}"
gen_re="${_pfx}${_path}(install|deploy|publish)\\.(sh|ps1)${_end}"
# make/just: antes del target caben banderas; las que llevan valor aparte se lo comen (`make -C deploy test`).
mk_re="^[[:space:]]*(make|just)([[:space:]]+(-[cfiow][[:space:]]+[^[:space:]]+|-j[[:space:]]+[0-9]+|-[^cfiow[:space:]][^[:space:]]*|-[cfiow][^[:space:]]+))*[[:space:]]+(install|deploy|publish)${_end}"
# helm/kubectl: solo las formas MUTANTES; kubectl, dirigido por manifiesto (-f/-k). Antes del verbo caben
# banderas globales con o sin valor (`kubectl -n prod apply`, `helm --kube-context x upgrade`).
_glob='([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*'
helm_re="^[[:space:]]*helm${_glob}[[:space:]]+(install|upgrade|rollback|uninstall)([[:space:]]|$)"
kubectl_re="^[[:space:]]*kubectl${_glob}[[:space:]]+(apply|create|replace|delete|patch)([[:space:]]|$).*(-f|--filename|-k|--kustomize)([[:space:]]|=|$)"

# Lo que NO muta se quita, por subcomando: --help, --dry-run[=valor] y -n (dry-run de make, revisión de sintaxis
# de bash), salvo en helm/kubectl, donde -n es el namespace. El -h suelto no cuenta: en muchos scripts es --host.
low=$(printf '%s\n' "$segs" | grep -vE '(^|[[:space:]])(--help|--dry-run(=[a-z]+)?)([[:space:]]|$)' \
  | awk '/^[[:space:]]*(helm|kubectl)([[:space:]]|$)/ || !/(^|[[:space:]])-n([[:space:]]|$)/')
[ -n "$low" ] || exit 0

msg=""
if printf '%s' "$low" | grep -qE "$brain_re"; then
  msg="AVISO (no-bypass-deploy): estás corriendo el instalador del CEREBRO a mano (install-brain/uninstall-brain). La vía OFICIAL para actualizar el cerebro es el WIDGET (su updater ⬆: backup + escritura atómica + re-cableado + sello de versión + verificación). Correrlo crudo se salta esos pasos y puede dejar media instalación o una versión que MIENTE sobre lo instalado. Si es un bootstrap/depuración deliberada, ignora este aviso."
elif printf '%s' "$low" | grep -qE "$gen_re" || printf '%s' "$low" | grep -qE "$mk_re"; then
  msg="AVISO (no-bypass-deploy): parece que corres un instalador/deploy a mano (install/deploy/publish). Si el proyecto tiene una vía OFICIAL para aplicar el cambio (script de release, pipeline, herramienta dedicada), úsala en vez del script crudo — se salta pasos que la herramienta orquesta (backup, atomicidad, versión, verificación). Si es deliberado (o no hay herramienta oficial), ignora este aviso."
elif printf '%s' "$low" | grep -qE "$helm_re" || printf '%s' "$low" | grep -qE "$kubectl_re"; then
  msg="AVISO (no-bypass-deploy): parece un deploy a mano con helm/kubectl (aplicar un release/manifiesto directo). Si el proyecto tiene una vía OFICIAL (pipeline de release, GitOps/ArgoCD, un script dedicado), úsala — el apply crudo se salta los pasos que esa herramienta orquesta (revisión, versión, rollback controlado). Si kubectl/helm ES la vía oficial aquí o es depuración deliberada, ignora este aviso."
fi

[ -z "$msg" ] && exit 0
jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$m}}'
exit 0
