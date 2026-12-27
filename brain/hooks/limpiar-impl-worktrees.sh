#!/usr/bin/env bash
# limpiar-impl-worktrees.sh — barre los worktrees de git de ESTE repo tras un fan-out: BORRA los de ramas
# ya mergeadas (zombies) y DEJA los de ramas vivas/a-medias, anotando su pendiente en la bitácora para
# quien lo retome. Antídoto a los worktrees zombies que se acumulan. SEGURO: nunca toca
# el worktree principal, nunca toca una rama PROTEGIDA (base/actual/develop/main/Develop*/keep/*), y
# nunca destruye trabajo sin commitear; ante duda (offline, sin señal clara) CONSERVA. Invócalo vía
# `limpiar.sh worktrees` — es implementación interna del dispatcher `limpiar.sh`.
#   uso: limpiar.sh worktrees [--dry-run] [--purgar-sucios]   (desde cualquier lugar del repo)
#
# "Mergeada" es QUÍNTUPLE porque el flujo SQUASHEA (la rama NO queda de ancestro): (a) ancestro de la base
# O (e) el squash trae "Rama: <rama>" en su mensaje (señal local/offline) O (d) su PR/MR se MERGEÓ en el
# host (gh/glab) O (c) sus commits ya están en la base por EQUIVALENCIA de parche (git cherry) O (b) la
# rama fue pusheada y su rama remota YA no existe Y NO trae commits propios. Detalle en ramas-zombie.sh.
#
# Protecciones contra PÉRDIDA DE DATOS:
#   protegidas: usa `bz_protegida` (mini-develop y `keep/*` nunca son zombie),
#        LA MISMA que limpiar-ramas.sh (una sola definición, sin divergencia).
#   sin --force: el veredicto de zombie es SOLO sobre la rama, nunca sobre el estado del árbol. Se intenta
#        SIN --force primero; si hay algo sin commitear se REPORTA y se CONSERVA, salvo con el flag explícito
#        --purgar-sucios. Con submódulos git exige --force: se usa solo tras comprobar que no hay nada que perder.
#   opciones: un typo en la única opción reconocida (`--dry-run`) caía a modo destructivo con rc=0. Cualquier
#        opción desconocida aborta con rc=2 (igual que limpiar-ramas.sh).
#   M-4: un worktree `prunable` (su directorio ya no existe) se reportaba "vivo" y retenía su rama para
#        siempre. Ahora se poda (`git worktree prune`) ANTES del bucle, también en dry-run (no destruye
#        nada: solo depura registros de directorios que ya no existen).
#   M-6: `MAIN_WT` se calculaba como el toplevel del CWD (no el worktree PRINCIPAL real) — corriendo desde
#        un worktree enlazado, el principal quedaba SIN protección. Ahora es la primera entrada de
#        `git worktree list --porcelain` (git siempre lista el principal primero).
set -u
DRY=0; PURGAR_SUCIOS=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --purgar-sucios) PURGAR_SUCIOS=1 ;;
    *) echo "limpiar-worktrees: opción desconocida '$a' (usa --dry-run / --purgar-sucios)" >&2; exit 2 ;;
  esac
done
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "limpiar-worktrees: no es un repo git" >&2; exit 1; }
# M-4: podar ANTES de listar — un worktree "prunable" (directorio borrado a mano, p. ej. un scratchpad
# efímero) no debe contarse como "vivo" reteniendo su rama. `worktree prune` es no-destructivo: solo
# depura registros de directorios que YA no existen, nunca toca archivos. Seguro también en dry-run.
git -C "$ROOT" worktree prune 2>/dev/null
# M-6: el worktree PRINCIPAL es la primera entrada de la lista (git la ordena así siempre), no el
# toplevel del cwd — si este script corre DESDE un worktree enlazado, el principal debe seguir protegido.
MAIN_WT="$(git -C "$ROOT" worktree list --porcelain 2>/dev/null | sed -n 's#^worktree ##p' | head -1)"
BITA="$ROOT/.claude/memory/bitacora.md"
# La lógica de "rama mergeada" (robusta al squash) + "protegida" + la base de integración viven en la lib
# compartida ramas-zombie.sh — la MISMA que usa limpiar-ramas.sh (una sola definición, sin divergencia).
# shellcheck source=ramas-zombie.sh
. "$(dirname "$0")/ramas-zombie.sh"
base="$(bz_resolver_base "$ROOT")"
# gemelo estructural del candado de limpiar-ramas — sin una base que EXISTA
# ninguna señal de integración es evaluable, y aquí el borrado se lleva un worktree entero. Se aborta.
if ! bz_base_valida "$ROOT" "$base"; then
  echo "limpiar-worktrees: base de integración irresoluble ('$base') — NO se barre nada. Crea la base o exporta CLAUDE_INTEGRACION_BASE con una rama que exista, y reintenta." >&2
  exit 1
fi
bz_aviso="$(bz_aviso_base "$ROOT")"
[ -n "$bz_aviso" ] && echo "  (aviso: $bz_aviso — Base: $base)"   # M-2
es_zombie() { bz_es_zombie "$ROOT" "$1" "$base" barrido; }  # $1 = rama · modo=barrido → activa la señal (p) presencia-por-contenido

# WORKTREE EN USO: hay dos protecciones, y basta una para conservarlo. El veredicto de zombie no cambia.
#
# 1) RECIÉN NACIDO. Una rama recién creada, sin commits, es ancestro de su base e indistinguible de "ya
# integrada". Se conserva si el árbol está LIMPIO (el sucio lo cubre _intentar_borrar), su reflog no tiene
# trabajo, y además no trae commits propios contra la base local NI contra la remota, o nació hace menos de
# CLAUDE_WT_RECIEN_HORAS (24). La base remota cuenta porque bz_es_zombie también la mira: una rama salida de
# origin/<mini> con la mini local atrás tiene commits "propios" contra la local y aun así se daba por integrada.
# La edad cubre las bases que aquí no se resuelven (varias minis locales → la base cae a develop).
# Lo mismo la rama donde nunca se ha guardado un archivo: solo trae commits vacíos (la marca con la que un agente abre su worktree) o solo se puso al
# día con la base. Para la señal (p) una rama sin contenido está integrada en cuanto la base avanza. A ella solo la protege la edad.
_sin_archivos_guardados() {  # $1=reflog ("<qué>|<commit>|<fecha>") → 0 si ningún commit hecho en la rama tocó un archivo
  local hechos
  # del reflog y no de base..rama: no hay que saber cuál es su base, y la que ya se integró está contenida en ella aunque trajera trabajo
  hechos="$(printf '%s\n' "$1" | grep -E '^(commit|cherry-pick|am|revert)\b' | awk -F'|' '{print $(NF-1)}')"
  # shellcheck disable=SC2086
  [ -z "$hechos" ] || [ -z "$(git -C "$ROOT" show --format= --name-only $hechos 2>/dev/null | head -1)" ]
}
_worktree_recien_nacido() {  # $1=wt $2=rama → 0 si PROTEGER
  local wt="$1" br="$2" rl nacida horas baserem reciente=""
  # El reflog distingue al recién nacido de una rama integrada por fast-forward o merge-commit: ambas quedan
  # sin commits por delante, pero la integrada tiene entradas de TRABAJO. Reflog vacío (logging off) → no se protege.
  rl=$(git -C "$ROOT" reflog show --date=unix --format='%gs|%H|%gd' "$br" 2>/dev/null)
  [ -n "$rl" ] || return 1
  [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || return 1
  horas="${CLAUDE_WT_RECIEN_HORAS:-24}"; case "$horas" in ''|*[!0-9]*) horas=24 ;; esac
  nacida=$(printf '%s\n' "$rl" | tail -1 | sed -n 's/.*@{\([0-9]*\)}$/\1/p')
  [ -n "$nacida" ] && [ $(( $(date +%s) - nacida )) -lt $(( horas * 3600 )) ] && reciente=1
  if printf '%s\n' "$rl" | grep -qE '^(commit|merge|rebase|cherry-pick|pull|am|revert)\b'; then
    [ -n "$reciente" ] && _sin_archivos_guardados "$rl"; return
  fi
  [ "$(git -C "$ROOT" rev-list --count "$base..$br" 2>/dev/null)" = 0 ] && return 0
  baserem="$(_bz_base_remota "$ROOT" "$base")" \
    && [ "$(git -C "$ROOT" rev-list --count "$baserem..$br" 2>/dev/null)" = 0 ] && return 0
  [ -n "$reciente" ]
}

# 2) PROCESO ADENTRO. _worktree_en_uso WT → 0 si hay que conservarlo; el motivo queda en $EN_USO. Mira el cwd
# de los procesos (no recorre el árbol: `lsof +D` sí lo haría). Si no se puede saber, se CONSERVA. El propio
# barrido no cuenta: se excluye $$ y los listados corren desde `/`.
_listar_cwds() {  # → líneas "pid<TAB>ruta"
  local d p c
  if [ -d /proc/self ]; then
    for d in /proc/[0-9]*; do
      c=$(readlink "$d/cwd" 2>/dev/null) || continue
      p="${d#/proc/}"; printf '%s\t%s\n' "$p" "$c"
    done
  else
    # LC_ALL: sin locale UTF-8 lsof escapa los acentos (\xc3\xb3) y la ruta no casaría. PATH: el de un hook
    # lanzado desde la GUI puede no traer /usr/sbin.
    LC_ALL=en_US.UTF-8 PATH="$PATH:/usr/sbin:/usr/bin" lsof -a -d cwd -Fpn 2>/dev/null \
      | awk '/^p/{p=substr($0,2)} /^n/{print p "\t" substr($0,2)}'
  fi
}
EN_USO=""
_worktree_en_uso() {
  local dir cwds pid
  EN_USO=""
  dir="$(cd "$1" 2>/dev/null && pwd -P)" || return 1   # ya no existe: no hay nada que proteger
  cwds="$(cd / && _listar_cwds)"
  if [ -z "$cwds" ]; then EN_USO="no pude ver qué procesos lo usan"; return 0; fi
  pid="$(printf '%s\n' "$cwds" | YO="$$" DIR="$dir" awk -F'\t' \
    '$1!=ENVIRON["YO"] && ($2==ENVIRON["DIR"] || index($2, ENVIRON["DIR"] "/")==1) {print $1; exit}')"
  [ -n "$pid" ] || return 1
  EN_USO="el proceso $pid está trabajando adentro"
}

# QUÉ SE PERDERÍA al quitar un worktree. El dry-run y la corrida deciden con las mismas dos funciones.
#
# _submodulos_traen_trabajo WT → 0 si hay que conservarlo; el motivo queda en $SUB_POR. El repositorio de cada
# submódulo de un worktree vive en su propio git-dir (.git/worktrees/<wt>/modules) y se borra con él: sus commits
# sin subir y sus stashes no salen en `git status` y no están en ningún otro lado. Lo que no se pueda leer, conserva.
SUB_POR=""
_submodulos_traen_trabajo() {
  local gd rep n
  SUB_POR=""
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || { SUB_POR="no pude leer su repositorio"; return 0; }
  while IFS= read -r rep; do
    [ -n "$rep" ] || continue
    n="$(git --git-dir="$rep" rev-list --count --branches --tags HEAD --not --remotes 2>/dev/null)" \
      || { SUB_POR="no pude leer el submódulo ${rep##*/modules/}"; return 0; }
    [ "$n" = 0 ] || { SUB_POR="$n commit(s) sin subir en el submódulo ${rep##*/modules/}"; return 0; }
    git --git-dir="$rep" rev-parse -q --verify refs/stash >/dev/null 2>&1 \
      && { SUB_POR="un stash en el submódulo ${rep##*/modules/}"; return 0; }
  done <<EOF_SUB
$({ [ -d "$gd/modules" ] && find "$gd/modules" -type d -name objects -prune 2>/dev/null | sed 's#/objects$##'
    git -C "$1" submodule --quiet foreach --recursive 'git rev-parse --absolute-git-dir' 2>/dev/null; } | sort -u)
EOF_SUB
  return 1
}
# _ignorado_que_se_perderia WT → 0 si trae un archivo escrito a mano que git ignora (`git status` no lo muestra) y que
# no está idéntico en la copia principal; cuál, en $IGN_POR. Los nombres que se cuidan, y las carpetas y archivos regenerables
# que no se miran, son globs separados por espacio: CLAUDE_WT_IGNORADOS_CUIDAR y CLAUDE_WT_REGENERABLES. Si no se puede
# leer, conserva.
IGN_POR=""
_ignorado_que_se_perderia() {
  local wt="$1" p f lista n=0 primero="" cuidar regen
  IGN_POR=""
  read -r -a cuidar <<< "${CLAUDE_WT_IGNORADOS_CUIDAR:-.env .env.* *.local.md hilo-mental-*.md}"
  read -r -a regen <<< "${CLAUDE_WT_REGENERABLES:-node_modules bin obj *.andamio.md}"
  set --
  for p in "${cuidar[@]}"; do set -- "$@" ":(glob)**/$p"; done
  for p in "${regen[@]}"; do set -- "$@" ":(exclude,glob)**/$p/**" ":(exclude,glob)**/$p"; done
  lista="$(mktemp)" || { IGN_POR="no pude revisar lo que git ignora"; return 0; }
  if ! git -C "$wt" ls-files -z -o -i --exclude-standard -- "$@" > "$lista" 2>/dev/null; then
    rm -f "$lista"; IGN_POR="no pude revisar lo que git ignora"; return 0
  fi
  while IFS= read -r -d '' f; do
    cmp -s "$wt/$f" "$MAIN_WT/$f" && continue
    n=$((n+1)); [ -n "$primero" ] || primero="$f"
  done < "$lista"
  rm -f "$lista"
  [ "$n" -gt 0 ] || return 1
  IGN_POR="$primero"; [ "$n" = 1 ] || IGN_POR="$primero y $((n-1)) más"
  IGN_POR="$IGN_POR: git lo ignora y no está igual en la copia principal"
}
# _arbol_sucio WT → 0 si el árbol (o el de un submódulo) tiene algo sin commitear, si trae algo ignorado que se
# perdería, o si está bloqueado con `git worktree lock`; el motivo queda en $SUCIO_POR. --ignore-submodules=none: un `ignore = all` en .gitmodules
# escondería los cambios.
SUCIO_POR=""
_arbol_sucio() {
  local st gd
  SUCIO_POR=""
  st="$(git -C "$1" status --porcelain --ignore-submodules=none 2>/dev/null)" || { SUCIO_POR="no pude leer su estado"; return 0; }
  [ -z "$st" ] || { SUCIO_POR="$(printf '%s\n' "$st" | wc -l | tr -d ' ') archivo(s) sin commitear/untracked"; return 0; }
  if _ignorado_que_se_perderia "$1"; then SUCIO_POR="$IGN_POR"; return 0; fi
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)"
  [ ! -f "$gd/locked" ] || { SUCIO_POR="git worktree lock"; return 0; }
  return 1
}

# _intentar_borrar WT → 0 si quedó borrado; 1 si se conservó, con el motivo en $SUCIO_POR. Un worktree con
# submódulos solo se puede quitar con --force; se usa cuando ya se comprobó que no hay nada que perder.
# --purgar-sucios (opt-in explícito) se lleva los archivos sin commitear y los ignorados, nunca el trabajo de un submódulo.
_intentar_borrar() {
  local wt="$1" err
  if _submodulos_traen_trabajo "$wt"; then SUCIO_POR="$SUB_POR"
  elif _arbol_sucio "$wt"; then
    if [ "$PURGAR_SUCIOS" = 1 ] && git -C "$ROOT" worktree remove --force "$wt" 2>/dev/null; then
      echo "  (purgado con --purgar-sucios pese a $SUCIO_POR)"; return 0
    fi
  else
    git -C "$ROOT" worktree remove "$wt" 2>/dev/null && return 0
    if git -C "$wt" ls-files -s 2>/dev/null | grep -q '^160000 '; then
      err="$(git -C "$ROOT" worktree remove --force "$wt" 2>&1)" && return 0
    else err="$(git -C "$ROOT" worktree remove "$wt" 2>&1)" && return 0; fi
    SUCIO_POR="git no lo pudo quitar: $(printf '%s' "$err" | head -1)"
  fi
  echo "  SUCIO (no se toca): $wt — $SUCIO_POR"
  return 1
}

borrados=0; dejados=0; protegidas=0; sucios=0; indeterminados=0; detached=0; activos=0; pend=""; wt=""
while IFS= read -r line; do
  case "$line" in
    "worktree "*) wt="${line#worktree }" ;;
    "branch "*)
      br="${line#branch refs/heads/}"
      [ "$wt" = "$MAIN_WT" ] && continue
      if bz_protegida "$br" "$base"; then
        protegidas=$((protegidas+1))
        echo "  PROTEGIDA (no se toca — $BZ_PROT_RAZON): $wt ($br)"
        continue
      fi
      if _worktree_recien_nacido "$wt" "$br"; then
        activos=$((activos+1))
        echo "  ACTIVO (no se toca — rama sin trabajo propio + árbol limpio: agente recién arrancado): $wt ($br)"
        continue
      fi
      if es_zombie "$br"; then
        # se mira justo antes de borrar: es_zombie puede tardar (consulta el foro) y alguien pudo entrar
        if _worktree_en_uso "$wt"; then
          activos=$((activos+1))
          echo "  EN USO (no se toca — $EN_USO): $wt ($br)"
          continue
        fi
        if [ "$DRY" = 1 ]; then
          if _submodulos_traen_trabajo "$wt"; then SUCIO_POR="$SUB_POR"; else _arbol_sucio "$wt"; fi
          if [ -n "$SUCIO_POR" ]; then echo "  [dry] SUCIO (no se tocaría): $wt ($br) — $SUCIO_POR"; sucios=$((sucios+1))
          else echo "  [dry] zombie: $wt ($br)"; borrados=$((borrados+1)); fi
        else
          if _intentar_borrar "$wt"; then borrados=$((borrados+1)); echo "  borrado zombie: $wt ($br)"
          else
            # A-1: el sucio también genera PENDIENTE (mismo formato y mismo dedupe idempotente que el vivo)
            # — si no, la rama que retiene queda congelada para siempre sin dejar rastro en ningún lado.
            sucios=$((sucios+1))
            pend="$pend
  - worktree \`${wt##*/}\` (rama \`$br\`, YA integrada a $base) retenido por $SUCIO_POR — revisar y limpiar; mientras siga sucio CONGELA esa rama y nadie la barrerá."
          fi
        fi
      else
        # A-3/A-4: distinguir "vivo confirmado" de "indeterminado" (no se pudo consultar el host) — el
        # pendiente de bitácora SOLO se escribe cuando el veredicto es una afirmación real (A-4).
        if [ "$BZ_RAZON" = indeterminado ]; then
          indeterminados=$((indeterminados+1))
          echo "  INDETERMINADO (no pude consultar el foro: gh/glab no disponible o host no reconocido): $wt ($br)"
        else
          dejados=$((dejados+1))
          pend="$pend
  - worktree \`${wt##*/}\` (rama \`$br\`) sin mergear a $base — retomar o cerrar."
          echo "  DEJADO (vivo): $wt ($br)"
        fi
      fi ;;
    "detached")
      # M-3: un worktree en HEAD detached no emite línea "branch " → antes era invisible (ni zombie, ni
      # vivo, ni contado) y se acumulaba para siempre. Ahora se nombra explícitamente.
      [ "$wt" = "$MAIN_WT" ] && continue
      detached=$((detached+1))
      echo "  DETACHED (no evaluable, requiere revisión manual): $wt" ;;
  esac
done < <(git -C "$ROOT" worktree list --porcelain 2>/dev/null)

if [ "$DRY" = 0 ]; then
  git -C "$ROOT" worktree prune 2>/dev/null
  if [ -n "$pend" ] && [ -f "$BITA" ]; then
    # A-4: idempotencia — si YA hay un pendiente vigente para este worktree en la bitácora, no lo re-appendees
    # (el append-only nunca se limpia solo; sin esto, cada pasada de 24h/merge duplicaba el MISMO pendiente).
    pend_nuevo=""
    while IFS= read -r wline; do
      [ -z "$wline" ] && continue
      wtname="$(printf '%s' "$wline" | sed -n 's/^  - worktree `\([^`]*\)`.*/\1/p')"
      [ -n "$wtname" ] && grep -qF "worktree \`$wtname\`" "$BITA" 2>/dev/null && continue
      pend_nuevo="$pend_nuevo
$wline"
    done <<EOF_PEND
$pend
EOF_PEND
    if [ -n "$pend_nuevo" ]; then
      printf '%s\n' "- **[worktrees pendientes tras barrido]**$pend_nuevo" >> "$BITA"
      echo "  (pendientes anotados en bitacora.md)"
    fi
  fi
fi
echo "limpiar-worktrees: $borrados zombie(s), $dejados vivo(s) conservado(s), $activos en uso o recién nacido(s) conservado(s), $protegidas protegido(s), $sucios sucio(s) conservado(s), $indeterminados indeterminado(s), $detached detached(s)."
