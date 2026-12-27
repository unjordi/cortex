#!/usr/bin/env bash
# cerrar-slice.sh — MAQUINARIA DETERMINISTA del merge de un slice a develop. Es el ÚNICO ejecutable del skill
# `cerrar-slice`: el SKILL.md se queda con el JUICIO (¿está LISTO? ¿el mensaje cuenta el cambio neto?) e INVOCA
# este script para el CÓMO. Baja a UN comando la integración correcta: fuerza `--squash`, borra la rama de origen
# (`--remove-source-branch` glab / `--delete-branch` gh), arma el `--squash-message` con la traza rama→commit
# (Rama: … / MR|PR: …), y opcionalmente encola el merge con `--auto-merge`/`--auto`. Mapea glab↔gh (recetas gemelas).
#
# POR QUÉ UN SCRIPT (patrón reubicar-master.sh): la receta vivía SOLO como bloque de markdown en el SKILL.md —
# copiada, y por tanto driftando (un flag aquí, otro allá). La maquinaria vive en UN dueño (este archivo); el
# markdown la INVOCA/APUNTA, no la re-enuncia. Fuente única del comando de merge = fin del drift. ES el mecanismo
# operativo de la regla de flujo de git, junto con las ramas protegidas del servidor y el clasificador de auto mode.
#
# ALCANCE: integración coordinada a `develop` (con squash). Un RELEASE `develop→main` es OTRO acto, deliberado y
# SIN squash (conserva historia) — este script lo REHÚSA a propósito y te remite al flujo de release.
#
# AUTORIZACIÓN: la definición de LISTO (el OK EXPRESO del usuario para integrar) es el Paso 3 del SKILL.md y
# responsabilidad de quien invoca; el clasificador de auto mode la respalda en los repos con marca.
#
#   USO   cerrar-slice.sh --id <id> (--message-file <f> | --message "<txt>") [--forge glab|gh] [--repo <slug>]
#                         [--branch <feat/…>] [--wait-ci] [--dry-run]
#         cerrar-slice.sh --abrir --branch <feat/…> [--repo <slug>] [--forge glab|gh] [--dry-run]
set -u

_uso() { cat <<'USO'
cerrar-slice.sh — arma el merge de un slice a develop (squash, con rastro; --auto-merge opcional).

  cerrar-slice.sh --id <id> --message-file <resumen.md> [opciones]
  cerrar-slice.sh --id <id> --message "<título curado>\n\ncuerpo…\nRama: feat/x\nMR: !12" [opciones]

  --id <id>            id del MR (glab) / PR (gh) a integrar. REQUERIDO.
  --message-file <f>   archivo con el resumen curado del squash (recomendado: --message "$(cat f)" queda inline).
  --message "<txt>"    resumen curado inline (alternativa a --message-file).
  --forge glab|gh      forge a usar. Default: autodetecta por el HOST del remoto origin (github.com→gh;
                       gitlab.com o uno donde glab tenga sesión→glab); si nadie tiene sesión en el host, corre
                       lo que solo necesita git y se detiene al integrar, diciendo cómo entrar (no adivina).
  --repo <slug>        org/grupo/repo LITERAL (no una $VAR). Se integra desde su clon, en esta carpeta o en una vecina; si no
                       está clonado se detiene y da la orden para clonarlo. Se pasa a glab -R / gh -R.
  --branch <feat/…>    nombre de la ramita (informativo; para el rastro si el mensaje no lo trae — NO lo inventa).
  --wait-ci            si queda algún check corriendo, espera a que esté en verde (acotado) y mergea.
  --auto|--auto-merge  encola el merge para cuando pase el pipeline (glab --auto-merge / gh --auto), en vez de
                       mergear al instante. El OK para integrar ya se dio (quien corre esto es quien integra).
  --dry-run            imprime el comando exacto y NO lo ejecuta.
  --abrir              en vez de mergear, ABRE el MR/PR de --branch hacia develop, ejecutando desde el clon local
                       de --repo (aunque el cwd sea otro repo). No pide --id ni mensaje.
  -h|--help            esta ayuda.

Antes de mergear LANZA el pipeline de la rama y lo espera (con --auto-merge lo deja corriendo): en GitHub el workflow
ci.yml, u otro en CERRAR_SLICE_WORKFLOW; en GitLab, el de la rama. Si la rama no lo trae o no acepta corrida manual, no
lanza nada y lo dice. Luego consulta el CI, con o sin banderas: verde o sin CI → mergea; rojo o ilegible → aborta;
pendiente → aborta, salvo con --wait-ci (espera) o --auto-merge (encola).

Reglas de la receta (mecanismo de la regla de flujo de git; ya no hay hook que la haga cumplir):
  · SIEMPRE --squash (a develop = 1 commit limpio por slice).
  · Borra la rama de origen (--remove-source-branch / --delete-branch), salvo una mini Develop<Usuario>:
    esa se conserva siempre.
  · --auto-merge es OPCIONAL (encola al pasar el pipeline) — ya no está prohibido.
  · Traza rama→commit en el mensaje ("Rama: <…>" + "MR:/PR: !<id>"/#<id>): si falta, cerrar-slice la AGREGA
    sola (del --branch/el forge).
USO
}

_err() { printf 'cerrar-slice: %s\n' "$1" >&2; exit 1; }

# Decide el forge por el HOST del remoto origin, NO por "cuál CLI está instalada": en una Mac con glab instalado, un repo de GitHub NO debe
# usar glab. Pone FORGE si está vacío (host desconocido / sin origin → sigue vacío y el llamador da un error claro; NO se adivina), y le
# dice a glab en qué servidor vive el repo.
_forge_por_origin() {
  local f _lib
  if ! command -v bz_foro >/dev/null 2>&1; then
    for _lib in "$(dirname "$0")/../../hooks/ramas-zombie.sh" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/ramas-zombie.sh"; do
      # shellcheck source=/dev/null
      [ -f "$_lib" ] && { . "$_lib"; break; }
    done
    command -v bz_foro >/dev/null 2>&1 || _err "no encontré la lib ramas-zombie.sh para saber en qué foro vive el repo."
  fi
  f="$(bz_foro "$(git remote get-url origin 2>/dev/null)")"
  [ -n "$FORGE" ] || FORGE="${f%% *}"
  case "$FORGE $f" in "glab glab "*) export GITLAB_HOST="${f#glab }" ;; "gh gh "*) export GH_HOST="${f#gh }" ;; esac
}
_sin_foro() { local h; h="$(bz_host "$(git remote get-url origin 2>/dev/null)")"; printf 'no sé quién atiende el servidor del origin (%s): ni glab ni gh tienen sesión ahí. Entra con: glab auth login --hostname %s (o gh auth login --hostname %s), o pásame --forge glab|gh' "${h:-sin origin}" "${h:-<servidor>}" "${h:-<servidor>}"; }

# ¿la rama es una mini Develop<Usuario>? Nunca se borra al integrarla: es la rama viva de esa persona.
_es_mini() { case "$1" in Develop*) return 0 ;; *) return 1 ;; esac; }

# _rango_slice: imprime el rango de commits que de verdad se integran, <base>..<rama del MR>. La rama sale de
# --branch o del forge (no del HEAD del cwd, que puede ser develop/la mini); parado EN una ramita sin poder
# resolverla, su HEAD. Vacío si no hay base o si el cwd es develop/main/HEAD sin rama resoluble.
_rango_slice() {
  local base head cur
  base="$(git rev-parse --verify -q origin/develop || git rev-parse --verify -q develop)" || return 0
  head="$BRANCH"
  if [ -z "$head" ] && [ -n "$ID" ]; then
    if [ "$FORGE" = gh ]; then
      head="$(gh pr view "$ID" ${REPO:+-R "$REPO"} --json headRefName -q .headRefName 2>/dev/null || true)"
    elif [ "$FORGE" = glab ]; then
      head="$(glab mr view "$ID" ${REPO:+-R "$REPO"} -F json 2>/dev/null | jq -r '.source_branch // empty' 2>/dev/null || true)"
    fi
  fi
  if [ -n "$head" ]; then
    git fetch -q origin "$head" 2>/dev/null || true
    if   git rev-parse --verify -q "origin/$head" >/dev/null 2>&1; then printf '%s..origin/%s' "$base" "$head"; return 0
    elif git rev-parse --verify -q "$head"        >/dev/null 2>&1; then printf '%s..%s' "$base" "$head"; return 0
    fi
  fi
  cur="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo HEAD)"
  case "$cur" in develop|main|HEAD) return 0 ;; *) printf '%s..HEAD' "$base" ;; esac
}

# Gate de gitleaks ANTES de integrar: escanea los commits del slice y PARA si halla un secreto. Las excepciones
# son por HUELLA y explícitas —`.gitleaksignore`/`.gitleaks.toml` del repo, que gitleaks lee solo—, NUNCA por
# palabra. Sin gitleaks instalado: avisa fuerte y NO bloquea (el CI de gitleaks es el backstop server-side).
_gitleaks_gate() {
  local rng out modo=git
  if ! command -v gitleaks >/dev/null 2>&1; then
    printf 'cerrar-slice: ⚠️ gitleaks NO instalado — sin gate local de secretos (el CI lo corre server-side). Instálalo: brew install gitleaks · apt install gitleaks.\n' >&2
    return 0
  fi
  git rev-parse --verify -q origin/develop >/dev/null 2>&1 || git rev-parse --verify -q develop >/dev/null 2>&1 \
    || { printf 'cerrar-slice: no ubico origin/develop para el rango de gitleaks — omito el gate local (el CI lo cubre).\n' >&2; return 0; }
  rng="$(_rango_slice)"
  [ -n "$rng" ] || _err "no pude resolver la rama del MR #$ID (sin --branch y sin poder leerla de $FORGE) y estás parado en '$(git rev-parse --abbrev-ref HEAD 2>/dev/null)', NO en la ramita → no puedo escanear los commits que se integrarán y NO declaro 'limpio' a ciegas. Párate en la ramita del MR, pásame --branch <feat/…>, o confía en el CI de gitleaks (backstop server-side)."
  # el gitleaks de apt es anterior a "gitleaks git": sin esto, no conocer el comando se leía como un secreto encontrado
  gitleaks git --help >/dev/null 2>&1 || modo=detect
  if ! out="$(gitleaks "$modo" --log-opts="$rng" --redact --no-banner 2>&1)"; then
    printf '%s\n' "$out" | tail -20 >&2
    _err "gitleaks detectó un posible SECRETO en los commits del slice ($rng). NO integro. Saca el secreto (rótalo si ya se commiteó) o, si es un FALSO POSITIVO, agrégalo por HUELLA a .gitleaksignore/.gitleaks.toml y reintenta — nunca lo marques por palabra."
  fi
  printf 'cerrar-slice: gitleaks limpio en %s.\n' "$rng" >&2
}

# Lo que toca el PR, para el gate del registro: sus pruebas ("<A|M|D><TAB><prueba>"), y el commit que se integra.
. "$(dirname "$0")/pruebas-del-pr.sh"
TOCA=""; CABEZA=""
_lee_pr() {
  local rng
  rng="$(_rango_slice)"; [ -n "$rng" ] || _err "no sé qué rama se integra, o el clon no tiene develop: no puedo ver qué toca el PR. Pásala con --branch <feat/…>."
  TOCA="$(pruebas_del_pr "${rng%%..*}" "${rng##*..}")" || exit 1
  CABEZA="$(git rev-parse "${rng##*..}")"
}

# Lanza el pipeline de la rama, una vez por integración, y espera SU resultado. Con --auto-merge no espera.
SIN_ESPERAR=""
_corre_ci() {
  local rama wf="${CERRAR_SLICE_WORKFLOW:-ci.yml}" ref arch antes id="" e
  ref="$(_rango_slice)"; ref="${ref##*..}"; rama="${ref#origin/}"; [ "$rama" != HEAD ] || rama="$(git rev-parse --abbrev-ref HEAD)"
  arch=".gitlab-ci.yml"; [ "$FORGE" = glab ] || arch=".github/workflows/$wf"
  if ! git cat-file -e "$ref:$arch" 2>/dev/null; then echo "cerrar-slice: la rama no trae $arch → no lanzo pipeline." >&2; return 0; fi
  if [ "$FORGE" = gh ] && ! git show "$ref:$arch" | grep -q 'workflow_dispatch'; then echo "cerrar-slice: $arch no acepta corrida manual → no lanzo pipeline." >&2; return 0; fi
  if [ "$DRY" = 1 ]; then printf 'cerrar-slice (dry-run) — lanzaría el pipeline de %s (%s) y lo esperaría.\n' "$rama" "$arch" >&2; return 0; fi
  if [ "$FORGE" = gh ]; then
    antes="$(_corrida_gh "$wf" "$rama")"
    gh workflow run "$wf" --ref "$rama" ${REPO:+-R "$REPO"} >&2 || _err "no pude lanzar $wf sobre $rama."
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do id="$(_corrida_gh "$wf" "$rama")"; [ -n "$id" ] && [ "$id" != "$antes" ] && break; id=""; sleep "${CERRAR_SLICE_CI_ARRANQUE:-5}"; done
  else
    id="$(glab ci run -b "$rama" ${REPO:+-R "$REPO"} 2>&1 | sed -nE 's/.*id: ?([0-9]+).*/\1/p' | head -1)"
  fi
  [ -n "$id" ] || _err "lancé el pipeline de $rama y no encuentro la corrida. NO mergeo a ciegas."
  [ "$AUTO_MERGE" != 1 ] || { SIN_ESPERAR=1; echo "cerrar-slice: pipeline $id lanzado sobre $rama; no lo espero (--auto-merge)." >&2; return 0; }
  echo "cerrar-slice: pipeline $id lanzado sobre $rama; lo espero…" >&2
  _ci_slept=0
  while :; do
    if [ "$FORGE" = gh ]; then e="$(gh run view "$id" ${REPO:+-R "$REPO"} --json status,conclusion -q 'if .status == "completed" then .conclusion else "corriendo" end' 2>/dev/null)"
    else e="$(glab api "projects/$(printf '%s' "${REPO:-:fullpath}" | sed 's#/#%2F#g')/pipelines/$id" 2>/dev/null | jq -r '.status // empty')"; fi
    case "$e" in
      success) echo "cerrar-slice: pipeline $id en verde." >&2; return 0 ;;
      failure|failed|cancelled|canceled|timed_out|startup_failure|action_required|skipped) _err "el pipeline $id de $rama terminó en ROJO ($e). NO mergeo: arréglalo y reintenta." ;;
    esac
    [ "$_ci_slept" -lt "$_ci_max" ] || _err "el pipeline $id de $rama sigue sin terminar tras ${_ci_max}s. NO mergeo: espera a que termine y reintenta."
    sleep "$_ci_step"; _ci_slept=$((_ci_slept + _ci_step))
  done
}
_corrida_gh() { gh run list --workflow "$1" --branch "$2" --event workflow_dispatch -L 1 --json databaseId -q '.[0].databaseId // empty' ${REPO:+-R "$REPO"} 2>/dev/null; }

# Dónde se clona $REPO, según el foro: una línea "<dirección ssh><TAB><servidor de glab>" por cada repo distinto con ese nombre. Sin clon no se
# sabe en qué servidor vive, así que se le pregunta a cada uno donde glab tiene sesión.
_direcciones() {
  local h
  { [ "$FORGE" = glab ] || gh repo view "$REPO" --json sshUrl -q .sshUrl 2>/dev/null
    [ "$FORGE" = gh ] || for h in ${GITLAB_HOST:-$(glab auth status 2>&1 | awk '/^[^ ]+$/')}; do
      GITLAB_HOST="$h" glab api "projects/$(printf '%s' "$REPO" | sed 's#/#%2F#g')" 2>/dev/null | jq -r --arg h "$h" '.ssh_url_to_repo // empty | . + "\t" + $h' 2>/dev/null
    done; } | awk -F'\t' '$1 != "" && !ya[$1]++'
}
# Qué hacer sin clon: la orden, lista para pegar, que lo clona junto a los demás repos y repite esta integración desde ahí. Si el foro no da la
# dirección, o da más de una, lo dice.
_como_clonar() {
  local dirs h dir a ant=""
  dirs="$(_direcciones)"
  case "$(printf '%s' "$dirs" | grep -c .)" in
    1) ;;
    0) printf 'Clónalo junto a los demás y repite desde ahí; no pude obtener su dirección: ni gh ni glab la dieron (revisa el nombre, la sesión y la red).'; return ;;
    *) printf 'Está en más de un servidor (%s): repite con --forge gh, o con GITLAB_HOST=<servidor> y --forge glab.' "$(printf '%s\n' "$dirs" | cut -f1 | paste -sd' ' -)"; return ;;
  esac
  h="$(printf '%s' "$dirs" | cut -sf2)"
  dir="$(cd "$(git rev-parse --git-common-dir 2>/dev/null || echo .)" && pwd)"; [ "${dir##*/}" != .git ] || dir="$(dirname "$(dirname "$dir")")"
  printf 'Clónalo e intégralo desde ahí:\n  cd %q && git clone %s && cd %q && ' "$dir" "$(printf '%s' "$dirs" | cut -f1)" "${REPO##*/}"
  # el servidor va dicho: el clon puede quedar con una dirección que glab no reconoce como suya
  [ -z "$h" ] || printf 'GITLAB_HOST=%q ' "$h"
  printf 'bash %q' "$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  for a in "${ARGS[@]}"; do
    case "$ant $a" in "--message-file /"*) ;; "--message-file "*) a="$PWD/$a" ;; esac
    printf ' %q' "$a"; ant="$a"
  done
  { [ -z "$h" ] || [ -n "$FORGE" ]; } || printf ' --forge glab'
}

# ── parseo de args ──
ARGS=("$@")
ID=""; MSG=""; MSG_FILE=""; FORGE=""; REPO=""; BRANCH=""; WAIT_CI=0; DRY=0; ABRIR=0; AUTO_MERGE=0
while [ $# -gt 0 ]; do
  case "$1" in --id|--message|--message-file|--forge|--repo|--branch) [ $# -gt 1 ] || _err "a $1 le falta su valor (usa --help)." ;; esac
  case "$1" in
    --id)            ID="${2:-}"; shift 2 ;;
    --message)       MSG="${2:-}"; shift 2 ;;
    --message-file)  MSG_FILE="${2:-}"; shift 2 ;;
    --forge)         FORGE="${2:-}"; shift 2 ;;
    --repo)          REPO="${2:-}"; shift 2 ;;
    --branch)        BRANCH="${2:-}"; shift 2 ;;
    --wait-ci)       WAIT_CI=1; shift ;;
    --dry-run)       DRY=1; shift ;;
    --abrir)         ABRIR=1; shift ;;
    --auto|--auto-merge)
      AUTO_MERGE=1; shift ;;
    -h|--help)       _uso; exit 0 ;;
    *)               _err "opción desconocida: $1 (usa --help)" ;;
  esac
done

# ── --abrir: abre el MR/PR desde el clon de --repo (glab/gh fallan si el cwd es OTRO repo) ──
if [ "$ABRIR" = 1 ]; then
  [ -n "$BRANCH" ] || _err "--abrir necesita --branch <feat/…>."
  case "$REPO" in *'$'*|*'`'*) _err "--repo trae una variable de shell sin expandir ('$REPO'): pásale el SLUG LITERAL." ;; esac
  if [ -n "$REPO" ]; then
    for _lib in "$(dirname "$0")/../../hooks/analizar-comando-git.sh" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/analizar-comando-git.sh"; do
      [ -f "$_lib" ] && { . "$_lib"; break; }
    done
    command -v acg_clon_local_de_slug >/dev/null 2>&1 || _err "no encontré la lib analizar-comando-git.sh para ubicar el clon de $REPO."
    _clon="$(acg_clon_local_de_slug "$REPO" .)" || _clon=""
    [ -n "$_clon" ] || _err "no encontré un clon local de $REPO (ni el repo actual ni sus hermanos)."
    cd "$_clon" || _err "no pude entrar a $_clon."
  fi
  _forge_por_origin
  case "$FORGE" in
    gh)   set -- gh pr create --base develop --head "$BRANCH" --fill ${REPO:+-R "$REPO"} ;;
    glab) # sin --fill: glab --fill PUSHEA el HEAD del cwd a --source-branch (el clon puede estar en otra rama).
          git fetch -q origin "$BRANCH" 2>/dev/null || true
          _tit="$(git log -1 --format=%s "origin/$BRANCH" 2>/dev/null)"; [ -n "$_tit" ] || _tit="$BRANCH"
          _desc="$(git log -1 --format=%b "origin/$BRANCH" 2>/dev/null)"; [ -n "$_desc" ] || _desc="$_tit"
          set -- glab mr create --source-branch "$BRANCH" --target-branch develop --title "$_tit" --description "$_desc" --squash-before-merge --yes ${REPO:+-R "$REPO"}
          # el flag queda GRABADO en el MR: con una mini la borraría aunque el merge no lo repita.
          _es_mini "$BRANCH" || set -- "$@" --remove-source-branch ;;
    *)    _err "$(_sin_foro)." ;;
  esac
  printf 'cerrar-slice: (%s) %s\n' "$(pwd)" "$*" >&2
  [ "$DRY" = 1 ] && exit 0
  exec "$@"
fi

[ -n "$ID" ] || _err "falta --id <id del MR/PR>."
# el id debe ser un entero (sin # ni $VAR) — un valor opaco no se resuelve en el forge.
case "$ID" in ''|*[!0-9]*) _err "--id debe ser un ENTERO literal (ej. 42), no '$ID' — nada de #, \$VAR ni comodines." ;; esac
# el --repo, si se da, debe ser un SLUG LITERAL (no una variable de shell sin expandir).
case "$REPO" in *'$'*|*'`'*) _err "--repo trae una variable de shell sin expandir ('$REPO'): pásale el SLUG LITERAL (ej. org/grupo/repo)." ;; esac

# ── mensaje del squash (inline o archivo) ──
if [ -n "$MSG_FILE" ]; then
  [ -f "$MSG_FILE" ] || _err "el --message-file '$MSG_FILE' no existe."
  MSG="$(cat "$MSG_FILE")"
fi
[ -n "$MSG" ] || _err "falta el resumen del squash: pásalo con --message \"…\" o --message-file <f>."

# Con --repo <slug> todo se decide y se comprueba desde el clon de ESE repo, no desde la carpeta donde se corre. Sin clon no hay con qué
# comprobar secretos ni registro: se detiene aquí, antes de publicar o lanzar nada, también con pura documentación.
if [ -n "$REPO" ]; then
  for _lib in "$(dirname "$0")/../../hooks/analizar-comando-git.sh" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/analizar-comando-git.sh"; do
    [ -f "$_lib" ] && { . "$_lib"; break; }
  done
  command -v acg_clon_local_de_slug >/dev/null 2>&1 || _err "no encontré la lib analizar-comando-git.sh para ubicar el clon de $REPO."
  _clon="$(acg_clon_local_de_slug "$REPO" .)" || _clon=""
  [ -n "$_clon" ] || _err "no hay un clon de $REPO en esta carpeta ni en las vecinas, y sin él no se integra: no puedo comprobar secretos ni registro. $(_como_clonar)"
  cd "$_clon" || _err "no pude entrar a $_clon."
fi

# ── traza + sustancia del mensaje: AYUDA, no revisión (el mensaje lo redacta
#    quien mergea; no se frena por la calidad del mensaje). cerrar-slice ARMA la
#    traza rama→commit si el redactor la omitió y ADVIERTE la sustancia, pero NUNCA aborta por el mensaje. El
#    squash borra el merge-commit con el #id → el rastro «Rama:/MR:» debe vivir en el mensaje para que
#    `git log develop` diga de qué ramita salió el commit; por eso lo agregamos nosotros si falta.
_warn() { printf 'cerrar-slice: %s\n' "⚠️  $1" >&2; }
_forge_por_origin; _fg="$FORGE"
# (a) líneas Rama: — una por CADA rama integrada en este merge: la FUENTE y toda SUB-RAMA CONTENIDA en ella
#     (tip ancestro de la fuente y NO de la base develop). ramas-zombie ya LEE múltiples `Rama:`; el ESCRITOR
#     era el eslabón roto (cerrar-slice solo nombraba la contenedora → las sub-ramas que entraron DENTRO de
#     una épica/integración quedaban "vivas" para siempre; medido 2026-10-22, 19 ramas). Se agrega SOLO la que
#     FALTE en el mensaje (no duplica las que el redactor ya puso). La señal por contenido de ramas-zombie es
#     la red para lo YA mergeado sin estas líneas.
_rama="$BRANCH"
if [ -z "$_rama" ] && [ "$_fg" = glab ]; then _rama="$(glab mr view "$ID" ${REPO:+-R "$REPO"} -F json 2>/dev/null | jq -r '.source_branch // empty' 2>/dev/null || true)"; fi
if [ -z "$_rama" ] && [ "$_fg" = gh ];   then _rama="$(gh pr view "$ID" ${REPO:+-R "$REPO"} --json headRefName -q .headRefName 2>/dev/null || true)"; fi
[ -z "$_rama" ] && _rama="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
_fuente=""
[ -n "$_rama" ] && [ "$_rama" != HEAD ] && _fuente="$(git rev-parse --verify -q "refs/heads/$_rama" 2>/dev/null || git rev-parse --verify -q "refs/remotes/origin/$_rama" 2>/dev/null || true)"
if [ -n "$_fuente" ]; then
  # fuente RESUELTA localmente → el conjunto CONTENIDO se puede computar: la fuente + cada rama cuyo tip es
  # ancestro de la fuente y NO de la base (= entró DENTRO de la fuente, no estaba ya en develop).
  _base="$(git rev-parse --verify -q origin/develop 2>/dev/null || git rev-parse --verify -q develop 2>/dev/null || true)"
  _contenidas="$_rama"
  if [ -n "$_base" ]; then
    while IFS=' ' read -r _bn _bt; do
      [ -n "$_bn" ] && [ -n "$_bt" ] || continue
      _nn="${_bn#origin/}"
      case "$_nn" in develop|main|HEAD|"$_rama") continue ;; esac
      case " $_contenidas " in *" $_nn "*) continue ;; esac
      git merge-base --is-ancestor "$_bt" "$_fuente" 2>/dev/null || continue   # tip contenido en la fuente
      git merge-base --is-ancestor "$_bt" "$_base"   2>/dev/null && continue   # … pero YA en develop → no es de este merge
      _contenidas="$_contenidas $_nn"
    done <<EOF
$(git for-each-ref --format='%(refname:short) %(objectname)' refs/heads refs/remotes/origin 2>/dev/null)
EOF
  fi
  # TODOS los nombres ya presentes: una línea `Rama:` puede traer VARIAS ramas (coma/espacio: `Rama: a, b`) y
  # el marcador puede ir MID-LINE (la convención del SKILL lo permite: «…replay de 30 s. Rama: fix/x · MR: !1»).
  # Antes se tomaba solo el 1er token CON su coma (`a,`), anclado a inicio de línea → ni `a` (quedaba `a,`) ni
  # `b`, ni un `Rama:` mid-line se reconocían → se RE-agregaban (traza duplicada). Ahora: quita TODO hasta el
  # `Rama:` (donde esté), parte por coma y espacio, deja los tokens. (Prosa tras un «Rama:» que no sea una rama
  # cae en _ya pero es inofensivo: a lo más NO re-agrega una rama homónima, caso irreal.)
  # R5-7 (auditoría 2026-10-23): `[Rr]ama` con FRONTERA de palabra ((^|[^A-Za-z]) antes) — el regex
  # voraz casaba la "rama" DENTRO de "progRAMA:"/"diagRAMA:"/"panoRAMA:" y tomaba su cola por nombres de rama.
  _ya="$(printf '%s\n' "$MSG" | sed -nE 's/.*(^|[^A-Za-z])[Rr]ama[[:space:]]*:[[:space:]]*//p' | tr ',' ' ' | tr -s '[:space:]' '\n' | grep -v '^$' | tr '\n' ' ')"
  _added=""
  for _c in $_contenidas; do
    case " $_ya " in *" $_c "*) continue ;; esac
    MSG="$(printf '%s\nRama: %s' "$MSG" "$_c")"; _added="$_added $_c"
  done
  [ -n "$_added" ] && _warn "agregué traza «Rama:» para:${_added} (la fuente y sus sub-ramas contenidas); revísalas."
else
  # fuente NO resuelta localmente (solo del forge, o desconocida) → no se puede computar containment:
  # comportamiento clásico (nombrar la fuente, o avisar) SOLO si el mensaje no trae ya una línea Rama:.
  if ! printf '%s' "$MSG" | grep -qiE '(^|[[:space:]])rama[[:space:]]*:[[:space:]]*[^[:space:]]'; then
    if [ -n "$_rama" ] && [ "$_rama" != HEAD ]; then MSG="$(printf '%s\nRama: %s' "$MSG" "$_rama")"; _warn "agregué la traza «Rama: ${_rama}» (faltaba en el resumen); revísala."
    else _warn "al resumen le falta «Rama: <feat/…>» y no pude resolver la rama — agrégala a mano (sin ella, 'git log develop' no dice de qué ramita salió el commit)."; fi
  fi
fi
# (b) ref MR/PR — si falta, se ARMA con el --id (entero literal ya validado).
if ! printf '%s' "$MSG" | grep -qiE '((mr|pr)[[:space:]]*:[[:space:]]*[!#]?[0-9]+|[!#][0-9]+)'; then
  if [ "$_fg" = gh ]; then MSG="$(printf '%s\nPR: #%s' "$MSG" "$ID")"; _warn "agregué la referencia «PR: #${ID}» (faltaba)."
  else MSG="$(printf '%s\nMR: !%s' "$MSG" "$ID")"; _warn "agregué la referencia «MR: !${ID}» (faltaba)."; fi
fi
# (c) sustancia: ADVIERTE si <12 palabras (NO aborta — tú decides si el resumen cuenta el cambio neto y su porqué).
_nwords=$(printf '%s' "$MSG" | tr -s '[:space:]' '\n' | grep -c '[^[:space:]]' || true)
[ "${_nwords:-0}" -ge 12 ] || _warn "el resumen es CORTO ($_nwords palabras): idealmente cuenta el cambio neto y su porqué en prosa. No bloqueo."

# ── forge: ya se autodetectó por el HOST del origin si no se dio. Sin saber quién lo atiende se corre todo lo que solo necesita git, y se
#    detiene al llegar a integrar. ──
case "$FORGE" in glab|gh|'') : ;; *) _err "--forge debe ser glab o gh (dado: '$FORGE')." ;; esac
[ -z "$FORGE" ] || command -v "$FORGE" >/dev/null 2>&1 || _err "'$FORGE' no está en el PATH."

# ── base del MR/PR: cerrar-slice SOLO integra a DEVELOP (con squash). Un release develop→main es OTRO acto,
#    deliberado y SIN squash. El forge mergea al destino que el MR DECLARA (este script no lo fija), así que un
#    MR que apunta a main con `--squash --remove-source-branch` HARÍA el release aplastando la historia y
#    borrando la rama. Se resuelve el destino y se ABORTA si no es develop (C2, auditoría 2026-10-22). Base
#    IRRESOLUBLE (red/token/ID) → ABORTA (no mergeo a ciegas a un destino que no puedo verificar), igual que el
#    gate de CI (INDET → aborta). SIN perilla de mock en producción (MEDIO auditoría 2026-10-22): la base sale
#    SOLO del forge; los tests inyectan un gh/glab FALSO por PATH (que responde el baseRefName/target_branch).
_pr_base_branch() {
  if [ "$FORGE" = gh ]; then
    gh pr view "$ID" ${REPO:+-R "$REPO"} --json baseRefName -q .baseRefName 2>/dev/null
  else
    glab mr view "$ID" ${REPO:+-R "$REPO"} -F json 2>/dev/null | jq -r '.target_branch // empty' 2>/dev/null
  fi
}
_base_dst=develop; [ -z "$FORGE" ] || _base_dst="$(_pr_base_branch | sed -n '1p' | tr -d '[:space:]')"
case "$_base_dst" in
  develop) : ;;   # el ÚNICO destino que cerrar-slice integra
  '')          _err "no pude verificar la base del #$ID (API/red/token/ID). NO mergeo a ciegas: cerrar-slice SOLO integra a develop; deja el forge legible (--repo/--forge, red/token) y reintenta." ;;
  main|master) _err "el #$ID apunta a '$_base_dst' — eso es un RELEASE (develop→main), OTRO acto deliberado y SIN squash. cerrar-slice SOLO integra a develop; usa el flujo de release, no este script." ;;
  *)           _err "el #$ID apunta a '$_base_dst', no a develop. cerrar-slice SOLO integra a develop." ;;
esac

# ── CI: se consulta SIEMPRE antes de mergear, con o sin banderas; decide su ESTADO REAL, no un exit-code ──
# SINCI/VERDE → mergea · ROJO → aborta · INDET (no se pudo leer) → aborta, no mergea a ciegas · PENDIENTE → con
# --wait-ci espera (acotado), con --auto-merge encola, sin banderas aborta. El foro no lo frena por su cuenta:
# con `--auto-merge=false` glab mergea aunque el pipeline esté fallido.
_ci_veredicto() {
  # SIN perilla de mock en producción (MEDIO auditoría 2026-10-22): el veredicto sale SOLO del estado REAL del
  # forge; los tests ejercitan esta función con un gh/glab FALSO por PATH (unit-test por extracción, o stub en PATH).
  if [ "$FORGE" = gh ]; then
    local out
    out="$(gh pr checks "$ID" ${REPO:+-R "$REPO"} --json name,bucket 2>/dev/null)"
    if [ -n "$out" ] && printf '%s' "$out" | jq -e 'type=="array"' >/dev/null 2>&1; then
      case "$out" in '[]') echo SINCI; return 0 ;; esac            # arreglo vacío = sin checks configurados
      if printf '%s' "$out" | jq -e 'any(.[]; .bucket=="fail" or .bucket=="cancel")' >/dev/null 2>&1; then echo ROJO; return 0; fi
      if printf '%s' "$out" | jq -e 'any(.[]; .bucket=="pending")' >/dev/null 2>&1; then echo PENDIENTE; return 0; fi
      echo VERDE; return 0                                         # resto = pass/skipping
    fi
    # sin JSON parseable: distingue "no hay checks" (sin-CI, se puede mergear) de un error real (INDET)
    gh pr checks "$ID" ${REPO:+-R "$REPO"} 2>&1 | grep -qi 'no checks' && { echo SINCI; return 0; }
    echo INDET; return 0
  else
    # glab: el estado del pipeline del MR sale de su JSON (.pipeline.status); .pipeline null = sin pipeline.
    # Si glab FALLA (sin red/token/ID malo) su salida NO es un objeto JSON → un
    # `jq … // "NONE"` daría "" → SINCI → mergearía A CIEGAS. Igual que el carril gh, se valida el
    # JSON ANTES: sin objeto parseable → INDET (un fallo de ENTORNO no se vuelve "procede"); SINCI SOLO con
    # JSON válido y `.pipeline == null` (pipeline no configurado).
    local out st
    out="$(glab mr view "$ID" ${REPO:+-R "$REPO"} -F json 2>/dev/null)"
    # vacío aparte: con jq 1.6 `jq -e` sin entrada sale 0 y una caída de glab pasaría por "sin CI"
    if [ -z "$out" ] || ! printf '%s' "$out" | jq -e 'type=="object"' >/dev/null 2>&1; then echo INDET; return 0; fi
    if printf '%s' "$out" | jq -e '.pipeline == null' >/dev/null 2>&1; then echo SINCI; return 0; fi
    st="$(printf '%s' "$out" | jq -r '.pipeline.status // ""' 2>/dev/null)"
    case "$st" in
      success|skipped|manual)                                    echo VERDE ;;
      failed|canceled)                                           echo ROJO ;;
      created|pending|running|waiting_for_resource|preparing|scheduled) echo PENDIENTE ;;
      *)                                                         echo INDET ;;
    esac
  fi
}
# El gate del registro de auditoría (estandar-pruebas §7) vive en su propia lib para poder probarlo aislado
# (historia real, no un grep del fuente). Define _sonda_registro_gate; usa el _err de abajo.
. "$(dirname "$0")/gate-registro.sh"

_ci_max="${CERRAR_SLICE_CI_TIMEOUT:-1800}"; _ci_step="${CERRAR_SLICE_CI_POLL:-15}"
_gitleaks_gate   # secretos ANTES de integrar (para si halla; .gitleaksignore/.gitleaks.toml = excepción por huella)
_lee_pr
_sonda_registro_gate   # registro de auditoría: las pruebas que el PR agrega o cambia llevan su fila, y el código que toca, su prueba
[ -n "$FORGE" ] || _err "todo lo que se comprueba con git pasó (secretos, registro), pero no integro: $(_sin_foro)."
_corre_ci

echo "cerrar-slice: comprobando el CI del #$ID antes de mergear…" >&2
_ci_slept=0
while :; do
  _v="$(_ci_veredicto)"
  case "$_v" in
    SINCI) echo "cerrar-slice: el MR/repo no tiene pipeline/checks → nada que esperar, procedo." >&2; break ;;
    VERDE) echo "cerrar-slice: CI en verde → procedo al merge." >&2; break ;;
    ROJO)  _err "el CI del #$ID está en ROJO (un check falló/se canceló). NO mergeo: arréglalo y reintenta." ;;
    INDET) _err "no pude determinar el estado del CI del #$ID (API/red/token). NO mergeo a ciegas: deja que el CI sea legible y reintenta." ;;
    PENDIENTE)
      if [ "$WAIT_CI" = 1 ]; then
        [ "$_ci_slept" -ge "$_ci_max" ] && _err "el CI del #$ID sigue PENDIENTE tras ${_ci_max}s. NO mergeo: espera a que termine y reintenta."
        echo "cerrar-slice: CI pendiente… reintento en ${_ci_step}s (llevo ${_ci_slept}s/${_ci_max}s)." >&2
        sleep "$_ci_step"; _ci_slept=$((_ci_slept + _ci_step))
      elif [ "$AUTO_MERGE" = 1 ]; then
        echo "cerrar-slice: CI pendiente → encolo el merge para cuando pase." >&2; break
      else
        _err "el CI del #$ID sigue PENDIENTE. NO mergeo: usa --wait-ci (espera el verde y mergea) o --auto-merge (lo deja encolado)."
      fi ;;
    *) _err "veredicto de CI inesperado ('$_v') — no mergeo." ;;
  esac
done

# ── ¿se borra la rama de origen? La que cuenta es la que el FORGE tiene en el MR/PR (es la que borraría), no
#    solo la de --branch. Una mini se conserva; sin poder leerla, también (no se borra lo que no se identificó).
if [ "$FORGE" = gh ]; then
  _origen="$(gh pr view "$ID" ${REPO:+-R "$REPO"} --json headRefName -q .headRefName 2>/dev/null || true)"
else
  _origen="$(glab mr view "$ID" ${REPO:+-R "$REPO"} -F json 2>/dev/null | jq -r '.source_branch // empty' 2>/dev/null || true)"
fi
[ -n "$_origen" ] || _origen="$BRANCH"
_borra=1; _ramamsg="borrando la rama"
if [ -z "$_origen" ]; then _borra=0; _ramamsg="SIN borrar la rama: no pude leer cuál es"
elif _es_mini "$_origen"; then _borra=0; _ramamsg="conservando la mini $_origen"; fi

# ── arma el comando de merge (recetas GEMELAS glab↔gh) ──
# Con --auto-merge, encola el merge para cuando pase el pipeline (glab `--auto-merge`, gh `--auto`); el OK del
# usuario para integrar ya se dio (es quien corre cerrar-slice). Sin él, el merge es inmediato: a glab hay que
# pedírselo con `--auto-merge=false`, porque por default encola siempre que el MR tenga pipeline (glab 1.103.0).
if [ "$FORGE" = glab ]; then
  set -- glab mr merge "$ID" --squash --squash-message "$MSG" --yes
  [ "$_borra" = 1 ] && set -- "$@" --remove-source-branch
  set -- "$@" --sha "$CABEZA"      # el foro solo integra lo que se leyó: ni lo que entre mientras corre el CI, ni lo que este clon no alcanzó a bajar
  if [ "$AUTO_MERGE" = 1 ]; then set -- "$@" --auto-merge; else set -- "$@" --auto-merge=false; fi
  [ -n "$REPO" ] && set -- "$@" -R "$REPO"
else
  # gh: el subject es la 1ª línea; el body, el resto (la convención pone el resumen curado en el body).
  _subject="$(printf '%s\n' "$MSG" | sed -n '1p')"
  _body="$(printf '%s\n' "$MSG" | sed '1d' | sed -e '/./,$!d')"   # resto sin la 1ª línea, sin blancos iniciales (portable BSD+GNU)
  [ -n "$_body" ] || _body="$MSG"                                 # mensaje de una línea → el body es el mensaje entero (conserva la traza)
  set -- gh pr merge "$ID" --squash --subject "$_subject" --body "$_body"
  [ "$_borra" = 1 ] && set -- "$@" --delete-branch
  set -- "$@" --match-head-commit "$CABEZA"
  [ "$AUTO_MERGE" = 1 ] && set -- "$@" --auto
  [ -n "$REPO" ] && set -- "$@" -R "$REPO"
fi

if [ "$DRY" = 1 ]; then
  printf 'cerrar-slice (dry-run) — correría:\n'
  printf '  %q' "$@"; printf '\n'
  exit 0
fi

_automsg=""; [ "$AUTO_MERGE" = 1 ] && _automsg=", auto-merge al pasar el pipeline"
echo "cerrar-slice: integrando el MR/PR #$ID a develop (squash, $_ramamsg$_automsg)…" >&2
"$@"
