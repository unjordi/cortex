#!/usr/bin/env bash
# install-brain.sh — instalador del CEREBRO GLOBAL compartible de Claude Code (cortex).
# "Corre una vez y tu máquina queda con los guardrails, la gobernanza de costo de delegación,
# la skill de cierre, el dashboard y las normas globales." Re-correrlo es SEGURO (idempotente).
#
# Instala GLOBAL (en ~/.claude, aplica a TODOS los repos de esta máquina):
#   (a) HOOKS de tier {global} en ~/.claude/hooks/ — la LISTA se DERIVA de brain/hooks/MANIFEST
#       (fuente única). Incluye
#       proteger-arbol (PreToolUse/Bash), delegacion-gate + limite-gasto (PreToolUse/Task),
#       delegacion-registrar (PostToolUse/Task), rehidratar-hilo + aviso-contexto (SessionStart/
#       PostToolUse) + libs `delegacion-comun.sh`, `analizar-comando-git.sh`
#       + agentes-costo.json (config). La lista EXACTA se deriva de brain/hooks/MANIFEST.
#   (b) CABLEADO en ~/.claude/settings.json con "shell":"bash" (idempotente).
#   (c) SKILLS genéricas (cerrar-slice, checkpoint, rehidratar-hilo, turno-nocturno,
#       diagramar, cosechar-sesion, unificar-cerebro, auditar-suficiencia-operativa,
#       desinflar-memorias) en ~/.claude/skills/. La copia GLOBBEA brain/skills/*/
#       → basta con crear la carpeta de la skill; esta lista es descriptiva.
#   (d) DASHBOARD del cerebro + como-trabajar-con-<usuario>.md sembrados en la memoria GLOBAL (slug del
#       HOME) si faltan, y el entorno LEAN ~/.claude/entorno-maquina.md (+ su @import) — per-máquina, NO viajan por git.
#   (e) NORMAS globales inyectadas en ~/.claude/CLAUDE.md (bloque con marcador, solo si faltan).
#
# REGLA DE ENV VARS DEL BRAIN (norma dura del instalador): las env vars que configuran el
# comportamiento del cerebro se SIEMBRAN en `settings.json` (bloque `.env`) — que Claude Code exporta a
# TODA sesión —, NUNCA se dejan viviendo solo en el env de una sesión suelta. Motivo: ni el instalador
# ni el widget (las 3 GUIs) leen el env de una sesión; leen settings.json / archivos en disco. Una var
# seteada ad-hoc en UNA terminal se pierde al cerrarla y MIENTE al resto (drama real de
# CLAUDE_SESSIONS_DRIVE seteada en una sesión y ausente en las demás). Dos mecanismos, no confundir:
#   · set_env_default  → PLANTA un valor fijo SOLO si la clave falta (defaults portables: Opus 4.8, 70%).
#   · persist_env_active → CAPTURA el valor ACTIVO del entorno si la var está exportada al correr el
#                          bootstrap (para las tunables que el dev elige). Ambos idempotentes.
#
# OS-agnóstico: los hooks corren bajo bash en Mac/Linux/Windows(Git Bash). FAIL-SAFE sin jq (avisa;
# los hooks fallan ABIERTO — no bloquean — hasta que instales jq).
set -u

# Las opciones se leen antes de tocar nada: con --help, o con algo que no se entiende, no se instala.
LIMPIAR_REPO=0; LIMPIAR_APPLY=0; LIMPIAR_ROOT=""
for _a in "$@"; do
  case "$_a" in
    -h|--help)
      cat <<'USO'
install-brain.sh — instala o actualiza el cerebro global de cortex en ~/.claude. Correrlo otra vez es seguro.
  (sin opciones)                    instala
  --limpiar-repo [<ruta>]           dice qué copias del cerebro quitaría del .claude/ de un repo (por default, el actual)
  --limpiar-repo [<ruta>] --apply   las quita y deja un respaldo en la carpeta temporal
  -h, --help                        esta ayuda, sin tocar nada
Respeta CLAUDE_CONFIG_DIR (por default, ~/.claude).
USO
      exit 0 ;;
    --limpiar-repo) LIMPIAR_REPO=1 ;;
    --apply)        LIMPIAR_APPLY=1 ;;
    -*) echo "install-brain: opción desconocida: $_a (usa --help). No instalé nada." >&2; exit 2 ;;
    *)  [ -z "$LIMPIAR_ROOT" ] || { echo "install-brain: sobra el argumento: $_a (usa --help). No toqué nada." >&2; exit 2; }
        LIMPIAR_ROOT="$_a" ;;
  esac
done
if [ "$LIMPIAR_REPO" = 0 ] && { [ -n "$LIMPIAR_ROOT" ] || [ "$LIMPIAR_APPLY" = 1 ]; }; then
  echo "install-brain: la ruta y --apply solo van con --limpiar-repo (usa --help). No instalé nada." >&2; exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_HOOKS="$SCRIPT_DIR/hooks"
SRC_SKILLS="$SCRIPT_DIR/skills"
SRC_NORMS="$SCRIPT_DIR/norms"
SRC_LIB="$SCRIPT_DIR/lib"

# Lib de INSTALACIÓN (no es un hook): detección cross-shell de aliases que muerden binarios reales, para
# el bloque detectado-por-bootstrap de ~/.claude/entorno-maquina.md.
# Fail-safe: si falta, se degrada (las funciones ds_* no existen → los usos van guardados con command -v).
# shellcheck source=lib/detectar-shells.sh
[ -f "$SRC_LIB/detectar-shells.sh" ] && . "$SRC_LIB/detectar-shells.sh"

# Honra CLAUDE_CONFIG_DIR (el override de Claude Code para ~/.claude): si está, el cerebro se instala ahí.
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
HOOKS_DIR="$CLAUDE_DIR/hooks"
SKILLS_DIR="$CLAUDE_DIR/skills"
GSET="$CLAUDE_DIR/settings.json"
GCLAUDE="$CLAUDE_DIR/CLAUDE.md"
# Base (con expansión DIFERIDA a runtime) del comando de hook que se escribe en settings.json: con
# CLAUDE_CONFIG_DIR puesto, los hooks viven en $CLAUDE_CONFIG_DIR/hooks y el comando debe apuntar ahí.
if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then HOOK_CMD_BASE='$CLAUDE_CONFIG_DIR/hooks'; else HOOK_CMD_BASE='$HOME/.claude/hooks'; fi

# ¿jq SIRVE? Que esté en el PATH no basta: en Windows, el jq de winget puede ser un enlace que Git Bash no deja
# ejecutar ("Permission denied"), y cada fallo se leía como "settings.json es JSON INVÁLIDO" con el JSON sano.
JQ_OK=0; printf '{}' | jq empty >/dev/null 2>&1 && JQ_OK=1

# ── Helpers de DE-CABLEADO de settings.json (reusables: los usa la poda de retirados de abajo Y el modo
# --limpiar-repo). bash-3.2-safe. ──
# El match es por NOMBRE EXACTO (lista del MANIFEST), NO por regex: de cada `command` se extrae el/los
# basename(s) `.sh` que invoca (`scan` toma lo que va tras el
# último `/`) y solo casa si ese nombre está en la lista. Así un hook PROPIO del repo cuyo nombre TERMINE
# igual (`mi-limpiar.sh`, `pre-sesion-inicio.sh`) NUNCA se de-cablea — un regex `limpiar\.sh` sí lo casaría.
# _settings_wires <settings> <nombre.sh>... → 0 si algún hook del archivo invoca uno de esos basenames.
_settings_wires() {
  local sf="$1"; shift
  [ -f "$sf" ] || return 1
  [ "$#" -gt 0 ] || return 1
  [ "$JQ_OK" = 1 ] || return 1
  jq empty "$sf" 2>/dev/null || return 1
  jq -e 'any(.hooks[]?[]?.hooks[]?;
            [(.command // "") | scan("[^/\"\\s]+\\.sh")] | any(. as $n | $ARGS.positional | index($n)))' \
    "$sf" --args "$@" >/dev/null 2>&1
}
# _dewire_from_settings <settings> <nombre.sh>... → quita POR-COMANDO los hooks que invocan uno de esos
# basenames; borra eventos/entradas que quedan vacíos; preserva el resto (nunca toca entradas ni hermanos
# ajenos). Escribe solo si cambió. 0 ok (o nada que hacer), 1 error (JSON inválido / jq falló) sin tocar.
_dewire_from_settings() {
  local sf="$1"; shift
  local tmp
  [ -f "$sf" ] || return 0
  [ "$#" -gt 0 ] || return 0
  [ "$JQ_OK" = 1 ] || return 0
  jq empty "$sf" 2>/dev/null || return 1
  _settings_wires "$sf" "$@" || return 0
  tmp="$(mktemp)" || return 1
  # Filtra POR-COMANDO dentro de cada entrada (B-01): quita SOLO los comandos que invocan un nombre de la
  # lista y CONSERVA un hermano no-casante de la MISMA entrada; dropea la entrada si queda sin hooks, y el
  # evento si queda sin entradas. El match (basename exacto) es idéntico al de _settings_wires (def brain).
  if jq '
      def brain($c): [($c // "") | scan("[^/\"\\s]+\\.sh")] | any(. as $n | $ARGS.positional | index($n));
      if (.hooks|type)=="object" then
        .hooks |= ( to_entries
          | map(.value |= ( map(.hooks |= map(select(brain(.command)|not)))
                            | map(select((.hooks|type)=="array" and (.hooks|length)>0)) ))
          | map(select((.value|type)=="array" and (.value|length)>0)) | from_entries )
        | (if (.hooks|length)==0 then del(.hooks) else . end)
      else . end
    ' "$sf" --args "$@" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
    mv "$tmp" "$sf"; return 0
  else
    rm -f "$tmp"; return 1
  fi
}
# _skill_es_copia_del_cerebro <skd> <sk> → 0 si el skill-dir copiado <skd> es una copia del cerebro: igual a
# la fuente ACTUAL, o cada archivo igual a ALGÚN blob HISTÓRICO de su misma ruta en brain/skills/<sk> (git de
# cortex). 1 si algún archivo no casa ninguna versión (lo modificó el proyecto → se conserva). Un regenerable
# viejo que difiere de la fuente actual pero sí fue del cerebro se reconoce por la historia y se retira.
_skill_es_copia_del_cerebro() {
  local skd="$1" sk="$2" gitroot rel h hist f
  [ -d "$SRC_SKILLS/$sk" ] && diff -rq "$skd" "$SRC_SKILLS/$sk" >/dev/null 2>&1 && return 0
  command -v git >/dev/null 2>&1 || return 1
  gitroot="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -n "$gitroot" ] || return 1
  while IFS= read -r f; do
    rel="${f#"$skd"/}"
    h="$(git hash-object "$f" 2>/dev/null)"; [ -n "$h" ] || return 1
    hist="$(git -C "$gitroot" log --all --format=%H -- "brain/skills/$sk/$rel" 2>/dev/null \
            | while IFS= read -r c; do git -C "$gitroot" rev-parse "$c:brain/skills/$sk/$rel" 2>/dev/null; done)"
    printf '%s\n' "$hist" | grep -qxF "$h" || return 1
  done < <(find "$skd" -type f)
  return 0
}

# ── MODO --limpiar-repo [<root>] [--apply]: retira el cerebro POR-REPO de UN repo (migración "solo cerebro
# global": el cerebro vive solo en global por máquina; ningún repo debe cargar copias de sus
# hooks). Quita de <root>/.claude: los hooks/libs del cerebro (.sh + su cableado en settings.json/.local),
# el sello .brain-version y las skills del cerebro — SOLO las del ledger .brain-skills o del MANIFEST cuyo
# CONTENIDO coincide con la fuente (una que difiera se REPORTA, no se borra). NUNCA toca la memoria/estado
# del proyecto ni sus skills propias. Default: PLAN (dry-run); muta solo con --apply (lo quitado va a un
# respaldo en la carpeta temporal). Se corre en cada repo y se commitea por SU flujo de git.
if [ "$LIMPIAR_REPO" = 1 ]; then
  root="${LIMPIAR_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
  rcd="$root/.claude"
  if [ ! -d "$rcd" ]; then echo "limpiar-repo: $root no tiene .claude/ — nada que hacer"; exit 0; fi
  if [ "$LIMPIAR_APPLY" = 1 ]; then modo="APLICA"; else modo="PLAN (dry-run; usa --apply para ejecutar)"; fi
  echo "==> cortex --limpiar-repo [$modo]: retiro del cerebro por-repo en $root"
  # Corrido desde el home, este .claude/ es el cerebro INSTALADO de la máquina, no la copia de un repo.
  for _g in "$CLAUDE_DIR" "$HOME/.claude"; do
    if [ -d "$_g" ] && [ "$(cd "$_g" && pwd -P)" = "$(cd "$rcd" && pwd -P)" ]; then
      echo "ERROR: $rcd es la instalación global del cerebro, no la copia de un repo; no quito nada. Pásame la ruta del repo." >&2; exit 1
    fi
  done
  # Nombres de hooks/libs del cerebro (TODO tier, kind hook+lib) del MANIFEST = lo que NO debe vivir por-repo.
  brain_names=""
  [ -f "$SRC_HOOKS/MANIFEST" ] && brain_names="$(awk '$1!~/^#/ && NF>=3 && ($3=="hook"||$3=="lib"){print $1}' "$SRC_HOOKS/MANIFEST")"
  # Match por LISTA EXACTA de nombres (no regex): un hook PROPIO cuyo nombre TERMINE igual NO se de-cablea.
  brain_sh=(); for n in $brain_names; do brain_sh+=("$n.sh"); done
  # Un settings que cita hooks del cerebro y no se puede editar: quitar los .sh lo dejaría llamando a archivos que no existen.
  for sf in "$rcd/settings.json" "$rcd/settings.local.json"; do
    [ -f "$sf" ] && printf '%s\n' ${brain_sh[@]+"${brain_sh[@]}"} | grep -qFf - "$sf" || continue
    if [ "$JQ_OK" != 1 ]; then echo "ERROR: $sf cita hooks del cerebro y no hay un jq que corra para quitarlos; no quito nada. Instala jq y re-corre." >&2; exit 1; fi
    if ! jq empty "$sf" 2>/dev/null; then echo "ERROR: $sf es JSON inválido y cita hooks del cerebro; no quito nada. Repáralo (jq . \"$sf\") y re-corre." >&2; exit 1; fi
  done
  bdir=""
  if [ "$LIMPIAR_APPLY" = 1 ]; then
    bdir="$(mktemp -d "${TMPDIR:-/tmp}/cortex-limpiar-repo-$(date +%Y%m%d-%H%M%S).XXXXXX")" || { echo "ERROR: no pude crear la carpeta de respaldo; no quito nada." >&2; exit 1; }
    echo "   respaldo recuperable en: $bdir"
  fi
  tocado=0
  # _respalda <ruta>: copia al respaldo con su ruta dentro de .claude/. Si falla, se detiene ahí: nada sale sin respaldo.
  _respalda() {
    local rel="${1#"$rcd"/}"
    mkdir -p "$bdir/$(dirname "$rel")" && cp -Rp "$1" "$bdir/$rel" && return 0
    echo "ERROR: no pude respaldar $1; me detengo sin quitarlo. Lo quitado hasta aquí está en $bdir" >&2; exit 1
  }
  # _quita <etiqueta> <ruta>: lo anuncia; con --apply lo respalda y lo borra
  _quita() { tocado=1; echo "   [$1] $2"; [ "$LIMPIAR_APPLY" = 1 ] || return 0; _respalda "$2"; rm -rf "$2"; }
  # 1) cableado en settings.json / settings.local.json — antes que los .sh, para no dejar cableado a un archivo borrado
  for sf in "$rcd/settings.json" "$rcd/settings.local.json"; do
    if [ "${#brain_sh[@]}" -gt 0 ] && _settings_wires "$sf" "${brain_sh[@]}"; then
      tocado=1; echo "   [cableado] $sf cita hooks del cerebro"
      if [ "$LIMPIAR_APPLY" = 1 ]; then
        _respalda "$sf"
        _dewire_from_settings "$sf" "${brain_sh[@]}" || { echo "ERROR: no pude de-cablear $sf; dejo los hooks en su lugar." >&2; exit 1; }
      fi
    fi
  done
  # 2) hooks/libs .sh del cerebro copiados en <root>/.claude/hooks/
  for n in $brain_names; do
    [ -f "$rcd/hooks/$n.sh" ] && _quita hook "$rcd/hooks/$n.sh"
  done
  # 2b) artefactos NO-.sh del cerebro (MANIFEST, RETIRED, *.template.md, agentes-costo.json) que un sync
  #     por-repo viejo copió a <root>/.claude/hooks/ — se reconocen por existir con el MISMO nombre en la fuente.
  for sf_art in "$SRC_HOOKS"/*; do
    case "$sf_art" in *.sh) continue ;; esac
    art="$rcd/hooks/$(basename "$sf_art")"
    [ -f "$sf_art" ] && [ -f "$art" ] && _quita artefacto "$art"
  done
  # 3) sello .brain-version (vive en .claude/hooks/.brain-version; algunos clones viejos lo tienen en .claude/)
  for _bv in "$rcd/hooks/.brain-version" "$rcd/.brain-version"; do
    [ -f "$_bv" ] && _quita sello "$_bv"
  done
  # 3b) sellos de throttle que una versión anterior dejó dentro del repo (hoy viven en ~/.claude/state/)
  for _st in "$rcd/memory/.contexto-aviso" "$rcd/memory/.contexto-aviso.d" "$rcd/memory/.cuota-fetch-forzado" "$rcd/memory/.ramas-huerfanas-estado"; do
    [ -e "$_st" ] && _quita sello-viejo "$_st"
  done
  # 4) skills del cerebro — SOLO candidatas (ledger .brain-skills o nombre en el MANIFEST) cuyo CONTENIDO
  #    coincide con la fuente; una que DIFIERA (o sin fuente) se REPORTA y NO se borra. Jamás toca skills del proyecto.
  if [ -d "$rcd/skills" ]; then
    man_sk=""; [ -f "$SRC_SKILLS/MANIFEST" ] && man_sk="$(awk '$1!~/^#/ && NF>=2{print $1}' "$SRC_SKILLS/MANIFEST")"
    led_sk=""; [ -f "$rcd/skills/.brain-skills" ] && led_sk="$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$rcd/skills/.brain-skills" 2>/dev/null)"
    for sk in $(printf '%s\n%s\n' "$man_sk" "$led_sk" | sort -u); do
      skd="$rcd/skills/$sk"; [ -d "$skd" ] || continue
      if _skill_es_copia_del_cerebro "$skd" "$sk"; then _quita "skill cerebro" "$skd"
      else echo "   [skill DIFIERE de toda versión del cerebro — NO la toco, revísala a mano] $skd"; fi
    done
  fi
  [ "$tocado" = 0 ] && echo "   nada del cerebro por-repo encontrado (ya está limpio)."
  echo "   (la memoria/estado y las skills propias del proyecto NO se tocan)"
  [ "$LIMPIAR_APPLY" = 1 ] || echo "   PLAN: nada se modificó. Re-corre con --apply (y commitea el cambio por el flujo del repo)."
  exit 0
fi

echo "==> cortex: instalando cerebro global en $CLAUDE_DIR"
mkdir -p "$HOOKS_DIR" "$SKILLS_DIR"

# Dependencia de los hooks: jq. Sin jq, los guards y el gate de delegación fallan ABIERTO.
if [ "$JQ_OK" != 1 ]; then
  if command -v jq >/dev/null 2>&1; then
    echo "ERROR: 'jq' está en $(command -v jq) pero NO se puede ejecutar desde este bash: $(printf '{}' | jq empty 2>&1 | head -1)" >&2
    echo "  Tu settings.json NO tiene nada malo. Los hooks del cerebro necesitan un jq que corra; instalo lo demás y no cableo." >&2
    echo "    Windows (winget dejó un enlace): copia el jq.exe real de %LOCALAPPDATA%\\Microsoft\\WinGet\\Packages a una carpeta del PATH y re-corre." >&2
  else
    echo "ADVERTENCIA: 'jq' no está en el PATH. Los hooks del cerebro lo REQUIEREN (sin jq los guards"
    echo "  fallan abierto y no bloquean, y no puedo cablear el settings.json). Instálalo y re-corre:"
    echo "    macOS: brew install jq · Debian/Ubuntu: apt install jq · Windows: winget install jqlang.jq"
  fi
fi

# ── (a) Copiar hooks de tier global + la lib compartida ──
# Los de tier {global} salen del MANIFEST (fuente única) → esta lista ya NO se cura a mano (antídoto a H2:
# dos listas divergían). El drift-check de test-brain verifica que install/uninstall coincidan con el manifiesto.
if [ -f "$SRC_HOOKS/MANIFEST" ]; then
  GLOBAL_HOOKS="$(awk '$1!~/^#/ && NF>=3 && $2=="global"{print $1".sh"}' "$SRC_HOOKS/MANIFEST")"
else
  echo "warn: falta $SRC_HOOKS/MANIFEST; no puedo derivar la lista de hooks globales"; GLOBAL_HOOKS=""
fi
# Instalación ATÓMICA: cp a un tmp en el MISMO dir + mv (rename atómico). El updater ⬆ puede reescribir
# ~/.claude/hooks con una sesión VIVA; un `cp -f` in-situ deja una ventana en la que un hook que hace
# `source` de una lib (p. ej. analizar-comando-git.sh) la leería a medio sobrescribir. El mv/rename es
# atómico en el mismo filesystem → el hook ve la versión vieja COMPLETA o la nueva COMPLETA, nunca media.
atomic_install() {  # <src> <dst> [exec]
  local src="$1" dst="$2" mode="${3:-}" tmp
  tmp="$(dirname "$dst")/.$(basename "$dst").tmp.$$"
  if cp -f "$src" "$tmp" 2>/dev/null; then
    [ "$mode" = exec ] && chmod +x "$tmp" 2>/dev/null
    mv -f "$tmp" "$dst" 2>/dev/null || { rm -f "$tmp"; return 1; }
  else
    rm -f "$tmp" 2>/dev/null; return 1
  fi
}
for h in $GLOBAL_HOOKS; do
  if [ -f "$SRC_HOOKS/$h" ]; then
    atomic_install "$SRC_HOOKS/$h" "$HOOKS_DIR/$h" exec || echo "warn: no pude instalar el hook $h"
  else
    echo "warn: falta el hook fuente $h"
  fi
done
# (El tier `repo` se retiró con el cerebro por-repo: ya no hay hooks que vivan solo per-repo,
#  así que no hay poda de repo-tier huérfano. La poda de lápidas `retirado` sigue abajo.)
# ── (a3) PODA DE RETIRADOS (LÁPIDAS del MANIFEST) ───────────────────────────────────────────── ──
# Un tier `retirado` es una LÁPIDA: el brain ya mató este hook (su .sh se borró de brain/hooks/), pero
# quitar la entrada del MANIFEST NO alcanza para limpiar una máquina que YA lo tenía instalado — el .sh
# copiado y su cableado en settings.json se quedan ahí, disparando ya invisibles para el MANIFEST.
# Este bloque SÍ poda: por cada retirado, borra
# su $HOOKS_DIR/<nombre>.sh y de-cablea ÚNICAMENTE su propia entrada de $GSET (nunca toca hooks ajenos).
# Idempotente (si ya no está ni instalado ni cableado, no reporta nada — no es un error) y lo DICE
# cuando sí actúa (con el nombre y el motivo del MANIFEST, si lo trae). Fail-safe con $GSET inválido:
# NO lo reescribe a medias — avisa y deja el cableado intacto (aun así borra el .sh, que ya es código
# muerto y no arriesga nada por sí solo).
if [ -f "$SRC_HOOKS/MANIFEST" ]; then
  RETIRED_ENTRIES="$(awk '$1!~/^#/ && NF>=3 && $2=="retirado"{ reason=""; for(i=5;i<=NF;i++) reason=reason (i>5?" ":"") $i; print $1"\t"reason }' "$SRC_HOOKS/MANIFEST")"
else
  RETIRED_ENTRIES=""
fi
if [ -n "$RETIRED_ENTRIES" ]; then
  while IFS="$(printf '\t')" read -r rname rreason; do
    [ -z "$rname" ] && continue
    podado_sh=0
    if [ -f "$HOOKS_DIR/$rname.sh" ]; then
      rm -f "$HOOKS_DIR/$rname.sh" && podado_sh=1
    fi
    podado_wire=0
    if [ "$JQ_OK" = 1 ] && [ -f "$GSET" ]; then
      if ! jq empty "$GSET" 2>/dev/null; then
        echo "ERROR: $GSET es JSON INVÁLIDO — NO podo el cableado retirado de '$rname' para no arriesgar el archivo (settings corrupto te deja sin NINGÚN guard). Repáralo (jq . \"$GSET\") y re-corre." >&2
      elif _settings_wires "$GSET" "$rname.sh"; then
        if _dewire_from_settings "$GSET" "$rname.sh"; then podado_wire=1
        else echo "warn: no pude de-cablear el hook retirado '$rname' de $GSET"; fi
      fi
    fi
    if [ "$podado_sh" = 1 ] || [ "$podado_wire" = 1 ]; then
      motivo_txt=""; [ -n "$rreason" ] && motivo_txt=" — motivo del retiro: $rreason"
      accion=""
      [ "$podado_sh" = 1 ] && accion="borré $HOOKS_DIR/$rname.sh"
      if [ "$podado_wire" = 1 ]; then
        [ -n "$accion" ] && accion="$accion + "
        accion="${accion}de-cableé su entrada en $GSET"
      fi
      echo "poda: '$rname' es tier retirado (lápida del MANIFEST) → $accion$motivo_txt"
    fi
  done <<EOF
$RETIRED_ENTRIES
EOF
fi
# Config de clasificación de costo (la lee delegacion-comun.sh en $HOME/.claude/agentes-costo.json)
if [ -f "$SRC_HOOKS/agentes-costo.json" ]; then
  atomic_install "$SRC_HOOKS/agentes-costo.json" "$CLAUDE_DIR/agentes-costo.json" || echo "warn: no pude instalar agentes-costo.json"
fi
echo "ok: hooks globales + lib + config de costo copiados a $HOOKS_DIR"

# ── (b) Cablear en settings.json (idempotente) ──
# register_hook <event> <matcher> <comando> <nombre>. Reconoce lo ya cableado por el basename EXACTO del .sh
# (como _settings_wires): un hook del usuario llamado mi-<nombre>.sh es otro hook.
register_hook() {
  local ev="$1" m="$2" cmd="$3" pat="$4" tmp
  [ "$JQ_OK" = 1 ] || return   # ya se avisó arriba, una sola vez
  [ -f "$GSET" ] || echo '{}' > "$GSET"
  tmp="$(mktemp)" || return
  if jq --arg ev "$ev" --arg m "$m" --arg cmd "$cmd" --arg sh "$pat.sh" '
      def suyo: any(.hooks[]?.command // ""; [scan("[^/\"\\s]+\\.sh")] | index($sh));
      .hooks = (.hooks // {}) |
      .hooks[$ev] = (.hooks[$ev] // []) |
      if any(.hooks[$ev][]?; suyo)
      then .hooks[$ev] = [ .hooks[$ev][] | if suyo then (if $m=="" then del(.matcher) else .matcher=$m end) else . end ]
      else .hooks[$ev] += [ (if $m=="" then {} else {"matcher":$m} end) + {"hooks":[{"type":"command","command":$cmd,"shell":"bash"}]} ] end
    ' "$GSET" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
    mv "$tmp" "$GSET"
  else
    rm -f "$tmp"
    if ! jq empty "$GSET" 2>/dev/null; then
      echo "ERROR: $GSET es JSON INVÁLIDO — los guards NO se cablearon. Repáralo (jq . \"$GSET\") o bórralo y re-corre install-brain." >&2
      exit 1
    fi
    echo "warn: no pude fusionar hook ($pat)"
  fi
}

# Evento+matcher de cada hook GLOBAL a cablear. El MANIFEST declara tier/kind pero NO el evento →
# esta tabla lo mapea.
# Matcher vacío ⇒ se omite la clave ⇒ casa TODAS las fuentes (SessionStart: startup/resume/compact/clear;
# PostToolUse: toda tool). Al AGREGAR un hook global nuevo al MANIFEST: añádelo aquí — si falta, el loop
# de abajo AVISA y el drift-check de test-brain (e2) FALLA (no se cablea en silencio).
ev_de() {
  case "$1" in
    entorno-maquina-guard|no-bypass-deploy|proteger-arbol) echo "PreToolUse|Bash" ;;
    proteger-fuente-cerebro|leer-antes-de-editar) echo "PreToolUse|Edit|Write|MultiEdit" ;;
    limite-gasto|delegacion-gate) echo "PreToolUse|Task|Agent" ;;   # Task|Agent: el tool se renombró Agent (antes Task); casar AMBOS o el gate nunca dispara
    delegacion-registrar) echo "PostToolUse|Task|Agent" ;;
    rehidratar-hilo|aviso-drift-cerebro|sesion-inicio) echo "SessionStart|" ;;
    recordar-cosechar) echo "Stop|" ;;       # estado-proyecto.md "en todos lados" → global por bootstrap. Fail-open/no-op sin los archivos del proyecto.
    aviso-contexto) echo "PostToolUse|" ;;   # casa TODA tool (sin matcher): mide el ctx para el volcado del checkpoint mecánico
    forzar-checkpoint) echo "Stop|" ;;       # Stop: al CRUZAR el 80%, el 90% y el 97% de GOV (desde el 92%, en cada turno) frena el cierre del turno hasta que se invoque la skill checkpoint (comparte la medición de aviso-contexto vía medir-contexto.sh)
    forzar-revision) echo "UserPromptSubmit| Stop|" ;;   # al llegar una entrega se lo dice a Claude; al cerrar el turno frena si no se invocó estandar-pruebas
    fondo-por-tiempo) echo "PreToolUse|Bash" ;;   # baja el timeout de Bash en primer plano → lo largo pasa solo al fondo
    # barrer-ramas: DOBLE trigger del barrido — SessionStart (oportunista, throttled) + PostToolUse/Bash
    # (al punto de merge, detecta glab/gh merge vía acg_es_merge_mr). Multi-evento como exportar-sesion-master.
    barrer-ramas) echo "SessionStart| PostToolUse|Bash" ;;
    # Multi-evento: ev_de puede devolver VARIOS pares "Event|Matcher" separados por espacio; el loop de
    # cablear registra cada uno. exportar-sesion-master necesita los 3 (Stop=backbone con debounce,
    # SessionEnd=estado final, PreCompact=bonus) — ver su encabezado.
    exportar-sesion-master) echo "Stop| SessionEnd| PreCompact|" ;;
    # checkpoint-mecanico: SOLO PreCompact — es el único punto donde ya
    # sabemos que la ventana se pierde AHORA; no necesita el respaldo continuo de Stop/SessionEnd que sí
    # justifica exportar-sesion-master (ese cubre sesiones de vida larga que nunca "terminan").
    checkpoint-mecanico) echo "PreCompact|" ;;
    *) echo "" ;;
  esac
}

# ── Cablear DERIVANDO del MANIFEST (fuente única), no una lista paralela hardcodeada (antídoto al drift
# latente: antes la COPIA se derivaba del MANIFEST pero el CABLEADO eran 16 register_hook a mano → un
# hook global nuevo se copiaba pero no se cableaba). Los mismos hooks/eventos que antes; el evento sale
# de ev_de(). El command conserva el literal `$HOME` (se expande al correr el hook, no aquí). ──
WIRE_HOOKS="$(awk '$1!~/^#/ && NF>=3 && $2=="global" && $3=="hook"{print $1}' "$SRC_HOOKS/MANIFEST" 2>/dev/null)"
wired_names=""
unwired_names=""
for h in $WIRE_HOOKS; do
  evm="$(ev_de "$h")"
  if [ -z "$evm" ]; then
    echo "warn: no tengo evento para cablear el hook global '$h' (agrégalo a ev_de en install-brain.sh) — NO cableado"
    unwired_names="$unwired_names $h"
    continue
  fi
  # evm puede traer VARIOS pares "Event|Matcher" (space-separated) → cablear cada uno (multi-evento).
  # register_hook dedupe POR-evento con el patrón $h, así que re-correr no duplica.
  for pair in $evm; do
    register_hook "${pair%%|*}" "${pair#*|}" "bash \"$HOOK_CMD_BASE/$h.sh\"" "$h"
  done
  wired_names="$wired_names $h"
done
if [ -n "$unwired_names" ]; then
  echo "ERROR: hooks COPIADOS pero SIN cablear:$unwired_names — agrega su evento en ev_de() (install-brain.sh). El cerebro quedaría con guards inertes." >&2
  exit 1
fi
# Mensaje HONESTO: sin jq, register_hook hizo return sin cablear nada → NO afirmar "cableados" (mentiría).
# Fail-open se CONSERVA (no exit 1: memorias/skills sí se instalaron), pero se dice la verdad: guards inertes
# hasta que haya jq. (Antes: el loop sumaba el hook a wired_names aunque register_hook no cableara sin jq.)
if [ "$JQ_OK" = 1 ]; then
  echo "ok: hooks cableados en $GSET (derivados del MANIFEST):$wired_names"
else
  echo "ADVERTENCIA: hooks COPIADOS a $HOOKS_DIR pero NO CABLEADOS en $GSET (no hay un jq que corra) — los guards NO disparan (fail-open) hasta que instales jq y re-corras. Esto NO es una instalación completa de guards."
fi

# ── (c) Skills genéricas del cerebro (cerrar-slice, checkpoint, …) — tier {global} del
# brain/skills/MANIFEST (fuente única de tiers; hoy TODAS son `global`). Copia el ÁRBOL COMPLETO de cada
# skill (no solo SKILL.md — algunas traen reference/ o bootstrap-claude.sh; el `cp -f SKILL.md` anterior los
# DEJABA FUERA → aparecían como "falta"/drift eterno en verificar-cerebro y en el nuevo drift de skills).
SKILLS_MANIFEST="$SRC_SKILLS/MANIFEST"
if [ -d "$SRC_SKILLS" ]; then
  # Nombres a instalar: del MANIFEST {global}; si no hay manifiesto, fallback = todas las carpetas.
  if [ -f "$SKILLS_MANIFEST" ]; then
    _sk_names="$(awk '$1!~/^#/ && NF>=2 && $2=="global"{print $1}' "$SKILLS_MANIFEST")"
  else
    _sk_names="$(for d in "$SRC_SKILLS"/*/; do [ -d "$d" ] && basename "$d"; done)"
  fi
  for name in $_sk_names; do
    sk="$SRC_SKILLS/$name"
    [ -f "$sk/SKILL.md" ] || { echo "warn: skill '$name' en el manifiesto pero falta $sk/SKILL.md"; continue; }
    mkdir -p "$SKILLS_DIR"
    t="$(mktemp -d "$SKILLS_DIR/.tmp.$name.XXXX")" || { echo "warn: no pude crear tmp para skill $name"; continue; }
    cp -Rf "$sk"/. "$t"/ || { rm -rf "$t"; echo "warn: no pude copiar skill $name"; continue; }
    # Swap con rollback (NO `rm -rf` antes del `mv`): aparta la vieja, entra la nueva, restaura si falla.
    # Un `rm -rf` previo dejaría una VENTANA sin skill (una sesión viva leería "not found") y, peor, BORRARÍA
    # sin reemplazo si el `mv` falla (disk full/permisos). Con el swap, la skill vieja sobrevive hasta que la
    # nueva entra; ambos `mv` son renames atómicos en el mismo filesystem (ventana ~0).
    old=""
    if [ -e "$SKILLS_DIR/$name" ]; then
      old="$SKILLS_DIR/.old.$name.$$"
      mv "$SKILLS_DIR/$name" "$old" || { rm -rf "$t"; echo "warn: no pude apartar la skill vieja $name"; continue; }
    fi
    if mv "$t" "$SKILLS_DIR/$name"; then
      [ -n "$old" ] && rm -rf "$old"
      echo "ok: skill $name instalada (árbol completo, swap atómico con rollback) en $SKILLS_DIR/$name"
    else
      [ -n "$old" ] && mv "$old" "$SKILLS_DIR/$name"    # rollback: la vieja vuelve a su sitio
      rm -rf "$t"
      echo "warn: no pude instalar skill $name (rollback aplicado; la versión previa sigue en su sitio)"
    fi
  done
fi

# ── (c2) PODA DE SKILLS RETIRADAS (LÁPIDAS del SKILLS-MANIFEST) ────────────────────────────────── ──
# MISMA mecánica de lápida que (a3) para hooks — ver ese bloque para el porqué completo — con la ÚNICA
# diferencia de que una skill NO tiene cableado en settings.json (es un folder markdown que se LEE, no un
# script que se EJECUTE): aquí basta borrar la carpeta instalada, sin de-cablear nada. Sin esto, una
# máquina que ya corrió install-brain ANTES del retiro se queda con la carpeta zombie para siempre — el
# MANIFEST deja de listarla como global, pero nada la borra, y el listado de skills de CUALQUIER
# sesión en esa máquina sigue ofreciéndola junto a su reemplazo, sin señal de cuál es el dueño vigente
# Idempotente (si la carpeta ya no está, no reporta nada) y lo DICE cuando sí actúa (nombre + motivo).
if [ -f "$SKILLS_MANIFEST" ]; then
  RETIRED_SK_ENTRIES="$(awk '$1!~/^#/ && NF>=2 && $2=="retirado"{ reason=""; for(i=4;i<=NF;i++) reason=reason (i>4?" ":"") $i; print $1"\t"reason }' "$SKILLS_MANIFEST")"
else
  RETIRED_SK_ENTRIES=""
fi
if [ -n "$RETIRED_SK_ENTRIES" ]; then
  while IFS="$(printf '\t')" read -r rskname rskreason; do
    [ -z "$rskname" ] && continue
    if [ -d "$SKILLS_DIR/$rskname" ]; then
      rm -rf "${SKILLS_DIR:?}/${rskname:?}"
      motivo_txt=""; [ -n "$rskreason" ] && motivo_txt=" — motivo del retiro: $rskreason"
      echo "poda: skill '$rskname' es tier retirado (lápida del SKILLS-MANIFEST) → borré $SKILLS_DIR/$rskname$motivo_txt"
    fi
  done <<EOF
$RETIRED_SK_ENTRIES
EOF
fi

# ── (c1b) Opción de modelo Opus 4.8 en el picker + autocompact 70% (bloque `env` de settings.json) ──
# Es config de Claude Code PORTABLE (no de máquina), por eso va
# en el brain. Idempotente y NO destructivo: setea CADA clave SOLO si falta → un dev que ya eligió otra cosa
# (o que no quiere Opus 4.8) la conserva; una máquina fresca la recibe. NO toca `.model` (el default del dev).
set_env_default() {  # <clave> <valor>
  local k="$1" v="$2" tmp
  [ "$JQ_OK" = 1 ] || return
  [ -f "$GSET" ] || echo '{}' > "$GSET"
  tmp="$(mktemp)" || return
  if jq --arg k "$k" --arg v "$v" '.env = (.env // {}) | (if .env[$k]==null then .env[$k]=$v else . end)' "$GSET" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
    mv "$tmp" "$GSET"
  else rm -f "$tmp"; fi
}
set_env_default ANTHROPIC_CUSTOM_MODEL_OPTION "claude-opus-4-8"
set_env_default ANTHROPIC_CUSTOM_MODEL_OPTION_NAME "Opus 4.8"
set_env_default ANTHROPIC_CUSTOM_MODEL_OPTION_DESCRIPTION "Modelo previo - oculto del picker desde Opus 5"
set_env_default CLAUDE_AUTOCOMPACT_PCT_OVERRIDE "70"
[ "$JQ_OK" = 1 ] && echo "ok: Opus 4.8 en el picker + autocompact 70% asegurados en $GSET (env; no pisa tu elección ni tu .model)"

# ── (c1c) Persistir env vars ACTIVAS del brain (su valor REAL del entorno, NO un default) en settings.json
# .env, para que TODA sesión las herede sin setearlas a mano en cada arranque. A diferencia de
# set_env_default (planta un valor fijo si falta), esto CAPTURA lo que ya está activo. Antídoto al drama
# de CLAUDE_SESSIONS_DRIVE seteada ad-hoc en UNA sesión (en vez de asentada por el instalador): si la
# tienes exportada al correr el bootstrap, se persiste sola. SET/UPDATE si la var está activa y no vacía;
# si NO está activa, no toca lo que ya hubiera en settings. Idempotente. ──
persist_env_active() {  # <clave>
  local k="$1" v tmp
  [ "$JQ_OK" = 1 ] || return
  v="${!k:-}"                    # expansión indirecta (bash); "" si no está activa
  [ -n "$v" ] || return          # no activa → no tocamos settings
  [ -f "$GSET" ] || echo '{}' > "$GSET"
  tmp="$(mktemp)" || return
  if jq --arg k "$k" --arg v "$v" '.env = (.env // {}) | .env[$k]=$v' "$GSET" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
    mv "$tmp" "$GSET"; echo "ok: env $k persistida en settings.json (.env) = '$v' (valor ACTIVO del entorno)"
  else rm -f "$tmp"; fi
}
# El SET COMPLETO de env vars del brain que se CAPTURAN-si-activas Solo van aquí
# las tunables DURABLES, GLOBAL-seguras y elegidas por el dev. Deliberadamente EXCLUIDAS:
#   · rutas que fija el harness/bootstrap (CLAUDE_PROJECT_DIR, CLAUDE_BRAIN_DIR, CLAUDE_DIR, XDG_CACHE_HOME);
#   · mocks/live de test (CLAUDE_*_JUEZ_MOCK|LIVE|MODEL|TIMEOUT…) — de prueba, jamás persistidas;
#   · escapes por-invocación (CLAUDE_SKIP_*) — deben morir con el comando, no quedar globales;
#   · overrides per-repo autodetectados (CLAUDE_INTEGRACION_BASE) — persistirlos GLOBAL mentiría al
#     siguiente repo (su valor correcto lo autodetecta cada guard). Hoy el brain no expone otra tunable
#     global-segura → el set son las 2 del export de sesiones-master. Al AGREGAR una tunable así, añádela aquí.
for _bv in CLAUDE_SESSIONS_DRIVE CLAUDE_SESSIONS_DEBOUNCE_MIN; do persist_env_active "$_bv"; done

# ── (c1d) Permisos y autoMode de esta máquina: los pone quien la usa en ~/.claude/permisos-locales.json; sin él, nada cambia ──
if [ "$JQ_OK" = 1 ]; then . "$SCRIPT_DIR/lib/permisos-locales.sh"; aplicar_permisos_locales "$CLAUDE_DIR" || true; fi

# ── (c1e) Catálogo para la pestaña Cerebro de los widgets: las piezas que ESTE cerebro instala ──
# Los hooks salen del MANIFEST: uno retirado no se espera, y uno sin descripción en el catálogo sale con su nombre.
if [ "$JQ_OK" = 1 ] && [ -f "$SCRIPT_DIR/catalogo.json" ]; then
  _cat="$(mktemp)"
  if jq --arg h "$(awk '$1!~/^#/ && NF>=3 && $2=="global" && $3=="hook"{print $1}' "$SCRIPT_DIR/hooks/MANIFEST")" '
      ($h | split("\n") | map(select(. != "")) | if length == 0 then error("sin hooks") else . end) as $vivos | [.niveles[] | select(.tipo == "hook") | .items[].name] as $descritos
      | .niveles |= map(if .tipo == "hook" then .items |= map(select(.name as $n | $vivos | index($n))) else . end)
      | (first(.niveles[] | select(.tipo == "hook" and (.title | test("Forzosos") | not))) | .title) as $auto
      | .niveles |= map(if .title == $auto then .items += (($vivos - $descritos) | map({emoji: "🔧", name: ., desc: "sin descripción en el catálogo", event: "hook", detail: "Lo declara el MANIFEST de este cerebro; falta describirlo en brain/catalogo.json."})) else . end)
    ' "$SCRIPT_DIR/catalogo.json" > "$_cat" 2>/dev/null && [ -s "$_cat" ]; then cat "$_cat" > "$CLAUDE_DIR/catalogo-cerebro.json"
  else echo "aviso: no pude armar $CLAUDE_DIR/catalogo-cerebro.json; el widget usa el que trae." >&2; fi
  rm -f "$_cat"
fi

# ── (c2) Sello de VERSIÓN del cerebro instalado ──
# El widget (tab Cerebro de las 3 GUIs) lee ~/.claude/.brain-version — NO el repo — para mostrar
# qué versión del brain quedó instalada en ESTA máquina. Contrato de DOS LÍNEAS:
#   línea 1 = versión = "<PREFIJO>.<commit-count>"  (PREFIJO = brain/VERSION, ej. 0.1 · count = git rev-list)
#   línea 2 = fecha de instalación "YYYY-MM-DD"
# La versión AUTO-INCREMENTA con cada commit (el count crece). Si este
# script corre EMPAQUETADO (p.ej. dentro del .app de un widget, vía el botón "Curar cerebro global"),
# $SCRIPT_DIR no es un repo git y `git rev-list` daría COUNT=0 (sello falso). Si SCRIPT_DIR no es git, intenta resolver el CLON REAL de instalación (misma lógica
# resolve_brain_dir() que usan los 3 widgets — $CLAUDE_BRAIN_DIR → ~/.cortex → ~/.claude-brain) y estampa
# desde AHÍ; si tampoco ese es un repo git, NO TOCA el .brain-version existente (mejor un sello viejo que
# uno falso). Idempotente: re-correr re-estampa la versión y fecha actuales cuando sí puede resolver el count.
GIT_SRC=""
if git -C "$SCRIPT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  GIT_SRC="$SCRIPT_DIR"
else
  DCC="$SCRIPT_DIR/hooks/drift-cerebro-comun.sh"
  if [ -f "$DCC" ]; then
    # shellcheck disable=SC1090
    . "$DCC"
    CAND="$(resolve_brain_dir 2>/dev/null)"
    if [ -n "$CAND" ] && git -C "$CAND" rev-parse --git-dir >/dev/null 2>&1; then
      GIT_SRC="$CAND"
    fi
  fi
fi

if [ -f "$SCRIPT_DIR/.version-completa" ]; then   # cerebro empaquetado: trae su versión, no hay clon que consultar
  { head -1 "$SCRIPT_DIR/.version-completa"; date +%Y-%m-%d; } > "$CLAUDE_DIR/.brain-version"
  echo "ok: versión del cerebro estampada en $CLAUDE_DIR/.brain-version (v$(head -1 "$SCRIPT_DIR/.version-completa"))"
elif [ -n "$GIT_SRC" ] && [ -f "$SCRIPT_DIR/VERSION" ]; then
  PREFIJO="$(head -1 "$SCRIPT_DIR/VERSION" | tr -d '[:space:]')"
  COUNT="$(git -C "$GIT_SRC" rev-list --count HEAD 2>/dev/null || echo 0)"
  { echo "$PREFIJO.$COUNT"; date +%Y-%m-%d; } > "$CLAUDE_DIR/.brain-version"
  echo "ok: versión del cerebro estampada en $CLAUDE_DIR/.brain-version (v$PREFIJO.$COUNT · $(date +%Y-%m-%d))"
elif [ ! -f "$SCRIPT_DIR/VERSION" ]; then
  echo "warn: falta $SCRIPT_DIR/VERSION; no estampé .brain-version"
else
  echo "warn: $SCRIPT_DIR no es un repo git (ni pude resolver el clon real) — conservo .brain-version existente sin regresarlo a un count falso"
fi

# ── (d) Dashboard del cerebro en la memoria GLOBAL (slug del HOME) si falta ──
HOME_SLUG="$(printf '%s' "$HOME" | sed 's/[^a-zA-Z0-9]/-/g')"
DASH="$CLAUDE_DIR/projects/$HOME_SLUG/memory/dashboard_cerebro.md"
if [ ! -f "$DASH" ]; then
  mkdir -p "$(dirname "$DASH")"
  if [ -f "$SRC_HOOKS/dashboard_cerebro.template.md" ]; then
    cp "$SRC_HOOKS/dashboard_cerebro.template.md" "$DASH"
  else
    printf '# Dashboard del cerebro (memoria GLOBAL de esta compu)\n\n## Mapa\n## Infra clave\n## Cabos sueltos\n## Bitacora (mas reciente ABAJO — appendea con >>, append-safe entre sesiones)\n' > "$DASH"
  fi
  echo "ok: dashboard sembrado en $DASH"
else
  echo "ok: dashboard ya existe ($DASH)"
fi

# ── (d2) Entorno de ESTA máquina: ~/.claude/entorno-maquina.md (LEAN, FUENTE ÚNICA, @import) ──
# Norma dura "el entorno de MÁQUINA vive GLOBAL, jamás en el repo de un proyecto ni en tu slug". Vive en ~/.claude/entorno-maquina.md
# (NO viaja por git), en formato LEAN, siempre en contexto vía @import del CLAUDE.md global. Es la ÚNICA
# copia: no hay versión detallada en la memoria del slug. IDEMPOTENTE y no-destructivo: si no existe →
# lo crea (encabezado LEAN + bloque detectado); si existe CON el bloque <!-- detectado-por-bootstrap -->
# → refresca SOLO ese bloque; si existe SIN marcadores (curado a mano) → NO lo toca.
ENTORNO="$CLAUDE_DIR/entorno-maquina.md"
ENTORNO_LEGACY="$CLAUDE_DIR/projects/$HOME_SLUG/memory/entorno-esta-maquina.md"

# --- detección (best-effort; todo fail-safe a "?") ---
det_os="$(uname -srm 2>/dev/null || echo '?')"
det_shell_path="${SHELL:-}"; det_shell="$(basename "${det_shell_path:-sh}")"
# Aliases que MUERDEN: detección CROSS-SHELL (zsh/bash/fish INSTALADOS) vía la lib detectar-shells.sh,
# filtrando a los que SOMBREAN un binario real (no una lista fija). Antes: solo login shell + lista fija
# de 5 (ls/rm/cp/mv/grep) → se le escapaban `mkdir -p`, `vi`→nvim, y todo lo de fish/otro shell. Fail-safe:
# si la lib no cargó, cae a una nota mínima.
if command -v ds_render_posix_bullets >/dev/null 2>&1; then
  alias_block="$(ds_render_posix_bullets 2>/dev/null || true)"
else
  alias_block="Muerden: (no pude detectar — falta la lib detectar-shells.sh; salta cualquier alias con \`command <cmd>\`)"
fi
tool_bullets=""
for t in eza trash rg fd bat docker colima; do
  if p="$(command -v "$t" 2>/dev/null)" && [ -n "$p" ]; then tool_bullets="${tool_bullets}  - \`$t\` ✓ (\`$p\`)\n"
  else tool_bullets="${tool_bullets}  - \`$t\` ✗ (no está)\n"; fi
done

# El bloque DETECTADO (con sus marcadores) — se regenera en cada corrida.
blk="$(mktemp)" || blk=""
if [ -n "$blk" ]; then
  {
    printf '<!-- detectado-por-bootstrap:INICIO — install-brain REFRESCA esto en cada corrida; edita FUERA de estos marcadores -->\n'
    printf '## Detectado por el bootstrap (%s)\n' "$(date +%Y-%m-%d 2>/dev/null || echo '?')"
    printf -- '- **OS / arch:** `%s`\n' "$det_os"
    printf -- '- **Shell de login:** `%s` (`%s`)\n' "$det_shell" "${det_shell_path:-?}"
    printf -- '- **Aliases que muerden comandos** (salta con `command <cmd>` — NUNCA `/bin/<cmd>`: la ruta varía por OS y `rg`/`eza`/etc. no están en `/bin`; en fish `\\<cmd>` tampoco salta una función):\n'
    printf '%s\n' "$alias_block" | sed 's/^/  /'
    printf -- '- **Tools clave (presencia):**\n'
    printf '%b' "$tool_bullets"
    printf '<!-- detectado-por-bootstrap:FIN -->\n'
  } > "$blk"
fi

if [ -z "$blk" ]; then
  echo "warn: no pude crear el bloque detectado (mktemp); omito el sembrado de entorno-maquina.md"
elif [ ! -f "$ENTORNO" ]; then
  mkdir -p "$(dirname "$ENTORNO")"
  {
    printf '# Entorno de ESTA máquina — LEAN, FUENTE ÚNICA\n'
    printf '<!-- LEAN — MANTENER ASÍ: un hecho/regla por línea, seco, en presente. NADA de drama, citas,\n'
    printf '     fechas, nombres, "caso real…", trazabilidad ("antes era…"). Conserva TODO dato técnico\n'
    printf '     (comando/ruta/flag/valor/gotcha); corta solo prosa y justificación larga. Per-máquina: NO\n'
    printf '     viaja por git. El bloque detectado-por-bootstrap lo REFRESCA install-brain; edita FUERA de él. -->\n\n'
    cat "$blk"
    printf '\n'
  } > "$ENTORNO"
  echo "ok: entorno-maquina.md sembrado en $ENTORNO"
elif grep -q 'detectado-por-bootstrap:INICIO' "$ENTORNO"; then
  tmp="$(mktemp)" || tmp=""
  if [ -n "$tmp" ] && awk -v b="$blk" '
      /<!-- detectado-por-bootstrap:INICIO/ { while ((getline l < b) > 0) print l; close(b); skip=1; next }
      /<!-- detectado-por-bootstrap:FIN/    { skip=0; next }
      skip==0 { print }
    ' "$ENTORNO" > "$tmp" && [ -s "$tmp" ]; then
    mv "$tmp" "$ENTORNO"
    echo "ok: entorno-maquina.md — bloque detectado REFRESCADO ($ENTORNO)"
  else
    rm -f "$tmp"; echo "warn: no pude refrescar el bloque detectado en $ENTORNO (lo dejo intacto)"
  fi
else
  echo "ok: entorno-maquina.md ya existe y está CURADO a mano (sin bloque detectado) — no lo toco ($ENTORNO)"
fi
rm -f "$blk" 2>/dev/null || true
[ -f "$ENTORNO_LEGACY" ] && echo "warn: existe la copia vieja $ENTORNO_LEGACY — la fuente única es $ENTORNO: pasa lo útil y vigente a la LEAN y bórrala"

# ── (d2b) "Cómo trabajar con <usuario>" en la memoria GLOBAL per-máquina si falta ──
# Manual de TRATO de la PERSONA (cómo le gusta que le comuniquen/decidan/trabajen). Misma norma dura que
# el entorno y el dashboard: es de UNA persona-instancia, no de un proyecto → en un repo viajaría por git
# y sería ruido para otro dev que clone. Por eso vive AQUÍ (memoria global per-máquina, NO viaja por git).
# El bootstrap SIEMBRA el esqueleto (barebones de la raíz del brain) con el nombre del usuario real;
# después ‹usuario›/Claude lo llenan con lo REAL. IDEMPOTENTE y no-destructivo: si ya existe, no lo toca.
USUARIO="$(id -un 2>/dev/null || echo "${USER:-usuario}")"
COMOTRAB="$CLAUDE_DIR/projects/$HOME_SLUG/memory/como-trabajar-con-$USUARIO.md"
BAREBONES_CT="$SCRIPT_DIR/../como-trabajar-con-usuario.example-barebones.md"
if [ ! -f "$COMOTRAB" ]; then
  mkdir -p "$(dirname "$COMOTRAB")"
  if [ -f "$BAREBONES_CT" ]; then
    cp "$BAREBONES_CT" "$COMOTRAB"
  else
    printf -- '---\nname: como-trabajar-con-%s\ndescription: Cómo le gusta a %s que Claude le comunique, decida y trabaje — TRATO personal, no normas del brain. Per-máquina, NO viaja por git.\nmetadata:\n  node_type: memory\n  type: feedback\n---\n\n# Cómo trabajar con %s\n\n> TRATO de esta PERSONA (comunicación, decisiones, proceso, git, preferencias). NO dupliques las normas\n> UNIVERSALES del brain (viven en ~/.claude/CLAUDE.md) — aquí SOLO lo personal. Per-máquina, NO viaja por git.\n\n## 🗣️ Comunicación y trato\n## ✅ Decisiones y autorización\n## 🛠️ Proceso de trabajo\n## 🌿 Git / repos\n## 🎯 Preferencias concretas\n' "$USUARIO" "$USUARIO" "$USUARIO" > "$COMOTRAB"
  fi
  echo "ok: como-trabajar-con-$USUARIO.md sembrado en $COMOTRAB (esqueleto; ‹usuario›/Claude lo llenan)"
else
  echo "ok: como-trabajar-con-$USUARIO.md ya existe ($COMOTRAB)"
fi

# ── (e) Normas globales en ~/.claude/CLAUDE.md (bloque con marcador; REFRESCA, no solo siembra) ──
# Idempotente Y actualizable: si el bloque BEGIN/END ya existe, se REEMPLAZA EN SU LUGAR con la versión
# actual (así las normas nuevas SÍ llegan a instalaciones existentes al re-correr); si no existe, se
# agrega al final. Conserva intacto todo lo que el usuario tenga fuera del bloque. RED DE SEGURIDAD (la
# sección personal del usuario NO vive en git): respalda a CLAUDE.md.bak antes del mv, y si hay BEGIN sin
# END NO toca el archivo (ese caso borraría todo lo posterior al BEGIN).
if [ ! -f "$SRC_NORMS/global-claude-md.md" ]; then
  echo "warn: no encuentro $SRC_NORMS/global-claude-md.md; no inyecté normas"
elif [ -f "$GCLAUDE" ] && grep -q 'BEGIN cortex' "$GCLAUDE"; then
  # Guarda anti-truncado: con BEGIN pero SIN END, el awk deja skip=1 para siempre → BORRARÍA todo lo que
  # venga tras el BEGIN (incluida la sección PERSONAL del usuario). Si falta el END, NO tocamos el archivo.
  if ! grep -q 'END cortex' "$GCLAUDE"; then
    echo "warn: $GCLAUDE tiene 'BEGIN cortex' SIN su 'END' — NO lo toco (evito borrar tu sección personal). Ciérralo a mano y re-corre."
  else
    tmp="$(mktemp)" || tmp=""
    if [ -n "$tmp" ] && awk -v src="$SRC_NORMS/global-claude-md.md" '
        /<!-- BEGIN cortex/ { skip=1; while ((getline l < src) > 0) print l; close(src) }
        skip==0 { print }
        /<!-- END cortex -->/ { skip=0 }
      ' "$GCLAUDE" > "$tmp" && [ -s "$tmp" ]; then
      if cmp -s "$tmp" "$GCLAUDE"; then   # sin cambios no se pisa el respaldo
        rm -f "$tmp"; echo "ok: normas globales del cerebro ya al día en $GCLAUDE"
      else
        # Red de seguridad: CLAUDE.md trae la sección PERSONAL del usuario, que NO vive en git → backup antes del mv.
        cp "$GCLAUDE" "$GCLAUDE.bak" 2>/dev/null || true
        mv "$tmp" "$GCLAUDE"
        echo "ok: normas globales del cerebro REFRESCADAS en $GCLAUDE (bloque reemplazado en su lugar; respaldo en $GCLAUDE.bak)"
      fi
    else
      rm -f "$tmp"; echo "warn: no pude refrescar el bloque de normas en $GCLAUDE"
    fi
  fi
else
  { [ -f "$GCLAUDE" ] && printf '\n'; cat "$SRC_NORMS/global-claude-md.md"; } >> "$GCLAUDE"
  echo "ok: normas globales del cerebro agregadas a $GCLAUDE"
fi

# ── (d3) RETIRO del artefacto LEAN de aliases + su @import ──
# Los aliases que muerden ya viven en ~/.claude/entorno-maquina.md (bloque detectado-por-bootstrap, arriba),
# que está en contexto por su propio @import. El artefacto separado aliases-activos.md + su @import eran una
# copia redundante → se retiran: se borra el archivo y se quita su línea @import del CLAUDE.md global (con la
# misma GUARDA anti-truncado: un CLAUDE.md con BEGIN sin END NO se toca, para no arriesgar la sección personal).
ART="$CLAUDE_DIR/aliases-activos.md"
[ -f "$ART" ] && { rm -f "$ART"; echo "ok: retirado el artefacto LEAN de aliases ($ART)"; }
if [ -f "$GCLAUDE" ] && grep -q 'brain:import-aliases' "$GCLAUDE" 2>/dev/null; then
  if grep -q 'BEGIN cortex' "$GCLAUDE" 2>/dev/null && ! grep -q 'END cortex' "$GCLAUDE" 2>/dev/null; then
    echo "warn: $GCLAUDE tiene BEGIN sin END — NO retiro el @import de aliases (no toco un archivo en estado peligroso). Ciérralo y re-corre."
  else
    tmp="$(mktemp)" || tmp=""
    # Quita el comentario marcador 'brain:import-aliases' y la línea '@aliases-activos.md' que le sigue.
    if [ -n "$tmp" ] && awk '
        /brain:import-aliases/ { skipnext=1; next }
        skipnext==1 && /^@aliases-activos\.md[[:space:]]*$/ { skipnext=0; next }
        { skipnext=0; print }
      ' "$GCLAUDE" > "$tmp" && [ -s "$tmp" ]; then
      cp "$GCLAUDE" "$GCLAUDE.bak" 2>/dev/null || true
      mv "$tmp" "$GCLAUDE"
      echo "ok: retirado el @import de aliases-activos.md de $GCLAUDE (respaldo en $GCLAUDE.bak)"
    else
      rm -f "$tmp"; echo "warn: no pude retirar el @import de aliases de $GCLAUDE"
    fi
  fi
fi

# @import del entorno LEAN (d2), idempotente con marcador propio. Si el CLAUDE.md ya trae un
# `@entorno-maquina.md` cableado a mano (sin marcador), se respeta y no se duplica.
if [ ! -f "$ENTORNO" ]; then
  echo "warn: no existe $ENTORNO; omito su @import"
elif [ -f "$GCLAUDE" ] && grep -q 'BEGIN cortex' "$GCLAUDE" 2>/dev/null && ! grep -q 'END cortex' "$GCLAUDE" 2>/dev/null; then
  echo "warn: $GCLAUDE tiene BEGIN sin END — NO cablo el @import del entorno. Ciérralo y re-corre."
elif [ -f "$GCLAUDE" ] && grep -qE '^@entorno-maquina\.md[[:space:]]*$' "$GCLAUDE" 2>/dev/null; then
  echo "ok: @import de entorno-maquina.md ya cableado en $GCLAUDE (idempotente)"
else
  {
    [ -f "$GCLAUDE" ] && printf '\n'
    printf '<!-- brain:import-entorno — entorno LEAN de ESTA máquina; per-máquina, NO viaja por git -->\n'
    printf '@entorno-maquina.md\n'
  } >> "$GCLAUDE"
  echo "ok: @import de entorno-maquina.md cableado en $GCLAUDE (siempre en contexto)"
fi

# fetch.prune global: que `git fetch` borre solos los refs remotos ya eliminados (surface de las ramas
# `: gone`). Es lo que mantiene fresco el marcador que usa limpiar-ramas.sh. Idempotente y no destructivo.
if [ "$(git config --global --get fetch.prune 2>/dev/null)" != "true" ]; then
  git config --global fetch.prune true 2>/dev/null && echo "ok: git config --global fetch.prune=true (ramas remotas borradas se limpian solas al hacer fetch)"
fi

# Huella de cada archivo del cerebro que quedó puesto: con ella el aviso de drift distingue una edición a mano de una
# fuente atrasada (drift_direccion, en drift-cerebro-comun.sh).
if [ -f "$SRC_HOOKS/drift-cerebro-comun.sh" ]; then
  # shellcheck source=hooks/drift-cerebro-comun.sh
  . "$SRC_HOOKS/drift-cerebro-comun.sh"
  {
    awk '$1!~/^#/ && NF>=3 && $2=="global"{print $1".sh"}' "$SRC_HOOKS/MANIFEST" | while IFS= read -r _f; do
      [ -f "$CLAUDE_DIR/hooks/$_f" ] && printf '%s\thooks/%s\n' "$(drift_huella "$CLAUDE_DIR/hooks/$_f")" "$_f"
    done
    awk '$1!~/^#/ && NF>=2 && $2=="global"{print $1}' "$SCRIPT_DIR/skills/MANIFEST" | while IFS= read -r _s; do
      (cd "$SCRIPT_DIR/skills/$_s" 2>/dev/null && find . -type f) | sed 's|^\./||' | while IFS= read -r _f; do
        [ -f "$CLAUDE_DIR/skills/$_s/$_f" ] && printf '%s\tskills/%s/%s\n' "$(drift_huella "$CLAUDE_DIR/skills/$_s/$_f")" "$_s" "$_f"
      done
    done
    [ -f "$SRC_NORMS/global-claude-md.md" ] && printf '%s\tnormas\n' "$(drift_huella "$SRC_NORMS/global-claude-md.md")"
  } > "$CLAUDE_DIR/.brain-instalado.tmp" 2>/dev/null && mv "$CLAUDE_DIR/.brain-instalado.tmp" "$CLAUDE_DIR/.brain-instalado"
fi

if [ "$JQ_OK" != 1 ] && command -v jq >/dev/null 2>&1; then
  echo "INCOMPLETO: hooks, skills y normas instalados, pero los hooks NO quedaron cableados (jq no se puede ejecutar; ver el ERROR de arriba)." >&2
  exit 1
fi
echo "listo: cerebro global instalado (hooks + cableado + skill + sello de versión + dashboard + entorno + como-trabajar + normas)."
echo "       Todos los hooks del cerebro son GLOBALES (solo cerebro global por máquina): ningún hook viaja por-repo."
