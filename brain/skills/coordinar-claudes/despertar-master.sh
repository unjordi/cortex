#!/usr/bin/env bash
# despertar-master.sh — resuelve y DESPIERTA una sesión master de Claude Code desde la FUENTE
# CONFIABLE (los transcripts locales), NO desde masters.json (que driftea y genera conflictos de sync).
#
# Fuente de verdad cada transcript ~/.claude/projects/<slug>/<id>.jsonl trae el
# NOMBRE en su último `"customTitle"` (el CLI le agrega " (N)" al duplicar un nombre), el folder de
# resume en su CASA (el repo donde vive el transcript, ver _casa), y la vida en el mtime del archivo. Por NOMBRE gana el transcript MÁS
# RECIENTE — así "<x>-master (2)" (vivo) le gana a "<x>-master" (viejo), sin preguntarle a nadie.
#
# Modos:
#   despertar-master.sh                 lista los masters (igual que --lista)
#   despertar-master.sh --lista|-l      tabla: nombre · id · edad · estado (viva/idle) · cwd
#   despertar-master.sh <nombre|id>     despierta ese master (o avisa que ya está vivo y NO lo relanza); con el id
#                                       de sesión no depende del título: lo usa tal cual (transcript o respaldo)
#   despertar-master.sh <nombre> --no-esperar   lanza y regresa sin esperar a que cargue
#   despertar-master.sh <nombre> --mensaje <archivo> [--no-esperar]   lo despierta y le entrega <archivo> como su primer
#                                       mensaje (prompt inicial del resume; no depende de teclear en la TUI)
#   despertar-master.sh --cerrar <nombre>   cierra la sesión (proceso claude + screen) y verifica que cerró
#   despertar-master.sh --curar         (re)genera el roster LOCAL ~/.claude/masters.json desde los
#                                       transcripts vivos de *-master (curado de ids idle se conserva)
#   despertar-master.sh --help|-h       esta ayuda
#
# Overrides: $DESPERTAR_VIVA_MIN (min para considerar viva una sesión, def 15) ·
#            $DESPERTAR_ESPERA_S (seg a esperar la carga tras lanzar, def 600: un transcript grande tarda minutos) ·
#            $CLAUDE_PROJECTS_DIR (carpeta de transcripts, def ${CLAUDE_CONFIG_DIR:-~/.claude}/projects) ·
#            $CLAUDE_SESSIONS_DRIVE (respaldos <id>.jsonl.gz + <id>.meta.json; def ~/claude-sessions): si un
#            master no tiene transcript local, se restaura de ahí antes de despertarlo.
set -u

VIVA_MIN="${DESPERTAR_VIVA_MIN:-15}"
ESPERA_S="${DESPERTAR_ESPERA_S:-600}"
# Default honra CLAUDE_CONFIG_DIR (Claude Code reubica TODO su estado ahí, incluidos projects/) — antes
# fijaba $HOME/.claude/projects y no veía los transcripts con un CLAUDE_CONFIG_DIR custom (MEDIO 2026-10-22).
PROJECTS="${CLAUDE_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
RESPALDOS="${CLAUDE_SESSIONS_DRIVE:-$HOME/claude-sessions}"

# ── helpers de lectura del transcript ────────────────────────────────────────────────────────────
# mtime epoch PORTABLE: GNU `stat -c %Y` PRIMERO (falla LIMPIO en BSD, sin ensuciar stdout), luego BSD
# `stat -f %m`. Al revés MUERDE: en GNU `-f` es --file-system y `%m` vuelca basura con exit 0 → rompe
# la aritmética bajo set -u.
_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }
_edad_min() {
  local m now; m="$(_mtime "$1")"; case "$m" in ''|*[!0-9]*) m=0 ;; esac
  now="$(date +%s 2>/dev/null || echo 0)"
  echo $(( (now - m) / 60 ))
}
# último customTitle del transcript, SIN el sufijo " (N)" que el CLI agrega al duplicar nombres.
_titulo() { grep -ao '"customTitle":"[^"]*"' "$1" 2>/dev/null | tail -1 | cut -d'"' -f4 | sed 's/ ([0-9]\{1,\})$//'; }
# CASA del master: la carpeta donde se retoma. Es la del repo donde VIVE su transcript, o sea el cwd registrado
# cuyo slug es el del directorio que lo contiene (`claude --resume` lo busca ahí). El último cwd NO decide: puede ser
# un worktree de trabajo o una carpeta de otra tarea. Vale también el de otra sesión del mismo directorio (hay
# transcripts sin ningún cwd). Sin uno que case y exista, la del roster local; y si tampoco,
# el último cwd o, si ya se borró, su ancestro vivo que esté en un repo git.
_casa() {
  local f="$1" slug cwds c t id
  slug="$(basename "$(dirname "$f")")"; id="$(basename "$f" .jsonl)"
  cwds="$(grep -ao '"cwd":"[^"]*"' "$f" 2>/dev/null | cut -d'"' -f4 | awk '{ if ($0 != p) print; p=$0 }')"
  while IFS= read -r c; do
    [ -n "$c" ] && [ "$(printf '%s' "$c" | LC_ALL=C.UTF-8 sed 's/[^a-zA-Z0-9]/-/g')" = "$slug" ] && [ -d "$c" ] \
      && { _resolver_cwd "$c"; return; }
  done <<< "$(printf '%s\n' "$cwds" | sort -u; for t in "$(dirname "$f")"/*.jsonl; do grep -m1 -ao '"cwd":"[^"]*"' "$t" 2>/dev/null | head -1; done | cut -d'"' -f4 | sort -u)"
  if command -v jq >/dev/null 2>&1; then
    t="$(jq -r --arg id "$id" '.masters[]? | select(.id==$id) | .target // empty' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/masters.json" 2>/dev/null | head -1)"
    case "$t" in '') : ;; /*) c="$t" ;; *) c="$HOME/$t" ;; esac
    [ -n "$t" ] && [ -d "$c" ] && { _resolver_cwd "$c"; return; }
  fi
  c="$(printf '%s\n' "$cwds" | tail -1)"
  if [ -n "$c" ] && [ ! -d "$c" ]; then
    t="$c"; while [ -n "$t" ] && [ "$t" != / ] && [ "$t" != . ] && [ ! -d "$t" ]; do t="$(dirname "$t")"; done
    git -C "$t" rev-parse --show-toplevel >/dev/null 2>&1 && c="$(git -C "$t" rev-parse --show-toplevel)"
  fi
  [ -n "$c" ] || c='(sin cwd)'   # nunca vacío: un campo vacío correría las columnas y se tomaría el transcript por carpeta
  _resolver_cwd "$c"
}
# resume-safe cwd: si el último cwd cae en un worktree ENLAZADO (git-dir != git-common-dir), ese folder
# puede MORIR al borrarse el worktree tras un merge → resuelve al toplevel del worktree PRINCIPAL (1ª
# entrada de `git worktree list`). Un cwd que es el árbol principal o un SUBFOLDER del repo (git-dir ==
# git-common-dir) se deja INTACTO (no se saca a un master que vive a propósito en un subdir). Fuera de un
# repo git, o si el cwd no existe aquí (otra máquina), se devuelve crudo.
_resolver_cwd() {
  local c="$1" gd gcd main
  [ -n "$c" ] && [ -d "$c" ] || { printf '%s' "$c"; return; }
  gd=$(git -C "$c" rev-parse --git-dir 2>/dev/null) || { printf '%s' "$c"; return; }
  gcd=$(git -C "$c" rev-parse --git-common-dir 2>/dev/null)
  if [ -n "$gcd" ] && [ "$gd" != "$gcd" ]; then
    main=$(git -C "$c" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | head -1)
    [ -n "$main" ] && [ -d "$main" ] && { printf '%s' "$main"; return; }
  fi
  printf '%s' "$c"
}

# ── vida por SEÑAL DIRECTA, no solo mtime ─────────────────────────────────────────────────────────
# El mtime del transcript es un PROXY: un master puede estar VIVO pero idle > VIVA_MIN. La señal
# AUTORITATIVA es que corra su `screen` (así lo lanza esta skill) o un proceso `claude --resume <id>`.
# Sin esto, relanzar un master idle crea un 2º escritor sobre su transcript (doble lanzamiento
# sobre el mismo id). Residual conocido: una sesión hospedada
# por `claude daemon`, idle y sin screen, NO trae el id en su cmdline → no se detecta por proceso; el
# mtime la cubre mientras se use (escribe su transcript) y el screen cubre las lanzadas por aquí.
# Fail-open: sin screen/pgrep estas señales no aplican y manda el mtime.
_screen_nombres() { screen -ls 2>/dev/null | sed -n 's/^[[:space:]]*[0-9][0-9]*\.\([^[:space:]]*\).*/\1/p'; }
# _pids_master NOMBRE ID → PIDs de sesiones de Claude retomadas por id o por título.
# El EJECUTABLE (argv[0]) de una sesión de Claude es `claude`, el binario versionado (…/versions/<x.y.z>/…,
# el caso de una sesión de FONDO) o `bg-pty-host`. Exigir además `--resume <id|nombre>` es el discriminador
# que impide contarse a sí mismo o a un bash/grep/script que lleve el patrón (ni ps ni esta awk traen --resume).
# Usa ps: pgrep -f no ve los argumentos de algunos procesos en macOS.
_pids_master() {
  local name="$1" id="$2"
  ps -axo pid=,command= 2>/dev/null | awk -v id="${id:-@@}" -v name="$name" '
    { p=$2; exe=p; sub(/.*\//, "", exe)
      if (exe != "claude" && exe != "bg-pty-host" && p !~ /\/versions\//) next
      for (k=3; k<=NF; k++) if ($k ~ /^--resume/) {
        v=$k; sub(/^--resume=?/, "", v)
        if (v == "") for (m=k+1; m<=NF; m++) if ($m !~ /^--/) { v=$m; break }
        if (v == id || v == name) { print $1; next }
      } }'
}
_vivo_por_senal() {   # NAME ID → 0 si hay un screen con ese nombre o un proceso claude --resume <id>
  local name="$1" id="$2"
  _screen_nombres | grep -qxF "$name" && return 0
  [ -n "$(_pids_master "$name" "$id")" ] && return 0   # por id o por título
  return 1
}
_viva() {   # EDAD NAME ID → 0 si viva por mtime reciente O por señal directa (screen/proceso)
  local edad="$1" name="$2" id="$3"
  [ "${edad:-999999}" -lt "$VIVA_MIN" ] 2>/dev/null && return 0
  _vivo_por_senal "$name" "$id"
}

# imprime "<edad_min>\t<nombre>\t<id>\t<cwd>\t<transcript>" por CADA transcript cuyo título contenga
# "-master", del MÁS NUEVO al más viejo (ls -t). Sin coincidencias → nada (no truena; no hay pipefail).
_enumerar() {
  local f t id edad cwd
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    t="$(_titulo "$f")"
    case "$t" in *-master*) ;; *) continue ;; esac
    id="$(basename "$f" .jsonl)"
    edad="$(_edad_min "$f")"
    cwd="$(_casa "$f")"
    printf '%s\t%s\t%s\t%s\t%s\n' "$edad" "$t" "$id" "$cwd" "$f"
  done < <(ls -t "$PROJECTS"/*/*.jsonl 2>/dev/null)
}

# una fila por NOMBRE: la del transcript MÁS RECIENTE (primera aparición, porque _enumerar va newest-first).
_tabla() { _enumerar | awk -F'\t' '!seen[$2]++'; }

# fila de un master por NOMBRE (el transcript más reciente con ese título) o por ID de sesión (ese transcript,
# tenga o no título de master; el nombre para screen y Remote Control sale de su título o, sin él, del id).
_fila() {
  local q="$1" f t
  case "$q" in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]-*)
      f="$(ls -t "$PROJECTS"/*/"$q".jsonl 2>/dev/null | head -1)"
      [ -n "$f" ] || return 0
      t="$(_titulo "$f")"; [ -n "$t" ] || t="$q"
      printf '%s\t%s\t%s\t%s\t%s\n' "$(_edad_min "$f")" "$t" "$q" "$(_casa "$f")" "$f" ;;
    *) _tabla | awk -F'\t' -v n="$q" '$2==n {print; exit}' ;;
  esac
}

# ── modos ────────────────────────────────────────────────────────────────────────────────────────
uso() {
  sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'
}

listar() {
  local edad t id cwd estado n=0
  # Columnas en ASCII puro: un glifo multibyte (●/─) descuadra printf %-Ns (cuenta bytes, no ancho).
  printf '%-26s %-8s %-6s %s\n' "MASTER" "EDAD" "ESTADO" "CWD (resume)"
  printf '%-26s %-8s %-6s %s\n' "--------------------------" "--------" "------" "------------"
  while IFS=$'\t' read -r edad t id cwd _; do
    [ -n "$t" ] || continue
    if _viva "$edad" "$t" "$id"; then estado="viva"; else estado="idle"; fi
    printf '%-26s %-8s %-6s %s\n' "$t" "${edad}m" "$estado" "$cwd"
    n=$((n+1))
  done < <(_tabla)
  [ "$n" -gt 0 ] || echo "(sin sesiones *-master en $PROJECTS)"
}

# captura la pantalla de un screen (NECESITA -p 0 -h; sin eso sale vacía ).
_pantalla() {
  local f out; f="$(mktemp 2>/dev/null)" || return 1
  screen -S "$1" -p 0 -X hardcopy -h "$f" 2>/dev/null || true
  LC_ALL=C sed 's/[^[:print:]]//g' "$f" 2>/dev/null
  rm -f "$f" 2>/dev/null
}

# espera hasta ESPERA_S a que la sesión relanzada esté lista para recibir comandos y la conecta a Remote
# Control CON SU NOMBRE (`/remote-control <nombre>` dentro de la sesión; el flag de arranque la publica con
# el título automático de la conversación). Imprime la URL de la sesión. 0 = conectada · 2 = pide confiar
# en el folder · 1 = no cargó a tiempo.
_conectar_rc() {
  local nombre="$1" fin out url
  fin=$(( $(date +%s) + ESPERA_S ))
  while :; do
    out="$(_pantalla "$nombre")"
    case "$out" in
      *"trust this folder"*|*"Do you trust"*|*"trust the files"*) return 2 ;;
      *"shift+tab"*|*"? for shortcuts"*) break ;;
    esac
    [ "$(date +%s)" -lt "$fin" ] || return 1
    sleep 4
  done
  screen -S "$nombre" -p 0 -X stuff "/remote-control $nombre"; sleep 1
  screen -S "$nombre" -p 0 -X stuff $'\r'; sleep 3
  # Remote Control ya activo: el comando abre un diálogo (Disconnect / Show QR / Continue, con Continue
  # seleccionado). Se desconecta y se vuelve a conectar, ya con el nombre.
  case "$(_pantalla "$nombre")" in
    *"Disconnect this session"*)
      screen -S "$nombre" -p 0 -X stuff $'\033[A'; sleep 0.5; screen -S "$nombre" -p 0 -X stuff $'\033[A'; sleep 0.5
      screen -S "$nombre" -p 0 -X stuff $'\r'; sleep 3
      screen -S "$nombre" -p 0 -X stuff "/remote-control $nombre"; sleep 1
      screen -S "$nombre" -p 0 -X stuff $'\r' ;;
  esac
  while :; do
    out="$(_pantalla "$nombre")"
    url="$(printf '%s' "$out" | grep -ao 'https://claude.ai/code/session_[A-Za-z0-9_]*' | tail -1)"
    [ -n "$url" ] && { printf '%s' "$url"; return 0; }
    [ "$(date +%s)" -lt "$fin" ] || return 1
    sleep 4
  done
}

# restaura el transcript de <nombre> desde su respaldo más reciente (meta.label == nombre, mayor
# lastActivity) a $PROJECTS/<originSlug>/<id>.jsonl, atómico y con la fecha del respaldo (para que no parezca
# viva). 0 = restaurado o ya estaba · 1 = no hay respaldo utilizable.
_restaurar_respaldo() {
  local nombre="$1" m lab act best="" bestact=0 id slug cwd gz dest
  for m in "$RESPALDOS"/*.meta.json; do
    [ -f "$m" ] || continue
    lab="$(grep -o '"label": *"[^"]*"' "$m" | head -1 | sed 's/.*: *"//; s/"$//')"
    [ "$lab" = "$nombre" ] || [ "$(basename "$m" .meta.json)" = "$nombre" ] || continue
    act="$(grep -o '"lastActivity": *[0-9]*' "$m" | grep -o '[0-9]*$')"
    [ "${act:-0}" -gt "$bestact" ] 2>/dev/null && { best="$m"; bestact="${act:-0}"; }
  done
  [ -n "$best" ] || return 1
  id="$(grep -o '"id": *"[^"]*"' "$best" | head -1 | sed 's/.*: *"//; s/"$//')"
  slug="$(grep -o '"originSlug": *"[^"]*"' "$best" | head -1 | sed 's/.*: *"//; s/"$//')"
  cwd="$(grep -o '"originCwd": *"[^"]*"' "$best" | head -1 | sed 's/.*: *"//; s/"$//')"
  gz="${best%.meta.json}.jsonl.gz"; dest="$PROJECTS/$slug/$id.jsonl"
  [ -f "$dest" ] && return 0
  [ -f "$gz" ] && [ -n "$id" ] && [ -n "$slug" ] || { echo "[despertar-master] el respaldo de '$nombre' está incompleto: $best" >&2; return 1; }
  [ -d "$cwd" ] || { echo "[despertar-master] el respaldo de '$nombre' es de una ruta que no existe aquí: $cwd" >&2; return 1; }
  mkdir -p "$PROJECTS/$slug" && gzip -dc "$gz" > "$dest.part.$$" && chmod 600 "$dest.part.$$" \
    && touch -r "$gz" "$dest.part.$$" && mv "$dest.part.$$" "$dest" \
    || { rm -f "$dest.part.$$"; echo "[despertar-master] no pude restaurar el respaldo de '$nombre'" >&2; return 1; }
  echo "[despertar-master] '$nombre' no tenía transcript local: restaurado de $gz"
}

despertar() {
  local nombre="$1" esperar="${2:-si}" msgf="${3:-}" row edad t id cwd inner
  row="$(_fila "$nombre")"
  if [ -z "$row" ] && _restaurar_respaldo "$nombre"; then
    row="$(_fila "$nombre")"
  fi
  if [ -z "$row" ]; then
    echo "[despertar-master] no encontré un master llamado '$nombre'." >&2
    echo "Masters disponibles:" >&2
    listar >&2
    return 1
  fi
  IFS=$'\t' read -r edad t id cwd _ <<EOF
$row
EOF

  if _viva "$edad" "$t" "$id"; then
    local porque="mtime ${edad}m"
    _vivo_por_senal "$t" "$id" && porque="screen/proceso corriendo"
    echo "[despertar-master] '$t' ya está VIVA ($porque). NO la relanzo (evito un 2º escritor sobre su transcript)."
    echo "   id=$id  cwd=$cwd"
    echo "   (si de verdad quieres otra instancia, resúmela a mano: cd '$cwd' && claude --resume $id)"
    return 0
  fi

  [ -d "$cwd" ] || { echo "[despertar-master] el cwd de '$t' no existe en esta máquina: $cwd" >&2; return 1; }
  command -v screen >/dev/null 2>&1 || { echo "[despertar-master] falta 'screen' en esta máquina." >&2; return 1; }

  # Limpia TODO CLAUDE* heredado antes de lanzar: si el hijo hereda CLAUDECODE/CLAUDE_PID se cree anidado
  # y NO guarda transcript. El claude hijo re-lee su settings.json, así que desechar los CLAUDE* es seguro.
  inner="for v in \$(compgen -e 2>/dev/null | grep '^CLAUDE' 2>/dev/null); do unset \"\$v\"; done; "
  inner="$inner cd $(printf '%q' "$cwd") && exec claude --resume $(printf '%q' "$id")"
  if [ -n "$msgf" ]; then
    [ -f "$msgf" ] || { echo "[despertar-master] no existe el archivo del mensaje: $msgf" >&2; return 1; }
    # `--` ANTES del prompt: fin de opciones. Sin él, un mensaje que EMPIEZA con '-' (una lista markdown
    # "- item", un "--- Reporte ---") lo parsea claude como FLAG y se pierde/truena (MEDIO 2026-10-22).
    inner="$inner -- $(printf '%q' "$(cat "$msgf")")"
  fi
  echo "[despertar-master] lanzando '$t'  (id=$id)  en  $cwd …"
  screen -dmS "$t" bash -lc "$inner"

  if [ "$esperar" = "no" ]; then
    ( _conectar_rc "$t" >/dev/null 2>&1 & )
    echo "   lanzada en screen '$t'; se conecta a Remote Control como '$t' en cuanto cargue. Revisa con: screen -r $t"
    return 0
  fi

  local res rc
  res="$(_conectar_rc "$t")"; rc=$?
  case "$rc" in
    0) echo "   ✅ '$t' cargó y está en Remote Control con su nombre: $res" ;;
    2) echo "   ⚠️ '$t' pide CONFIAR el folder. Entra con 'screen -r $t', acepta (↓ + Enter / 'y') y conéctala: /remote-control $t" ;;
    *) echo "   ⏳ '$t' no cargó en ${ESPERA_S}s (un transcript grande tarda minutos). Cuando cargue: screen -S $t -p 0 -X stuff '/remote-control $t' y Enter" ;;
  esac
}

# ── dispatch ─────────────────────────────────────────────────────────────────────────────────────
# cerrar NOMBRE → cierra el proceso `claude` de ese master (por id o por título) y su screen; verifica.
cerrar() {
  local nombre="$1" row id pids i
  row="$(_tabla | awk -F'\t' -v n="$nombre" '$2==n {print; exit}')"
  [ -n "$row" ] || { echo "[despertar-master] no encontré un master llamado '$nombre'." >&2; return 1; }
  id="$(printf '%s' "$row" | cut -f3)"
  pids="$(_pids_master "$nombre" "$id")"
  [ -n "$pids" ] && kill -TERM $pids 2>/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -n "$(_pids_master "$nombre" "$id")" ] || break; sleep 1
  done
  screen -S "$nombre" -X quit >/dev/null 2>&1 || true
  if [ -n "$(_pids_master "$nombre" "$id")" ] || _screen_nombres | grep -qxF "$nombre"; then
    echo "[despertar-master] '$nombre' NO cerró (proceso o screen vivos)." >&2; return 1
  fi
  echo "[despertar-master] '$nombre' cerrado (sin proceso ni screen)."
}

# --curar → (re)genera el ROSTER LOCAL (~/.claude/masters.json, honra CLAUDE_CONFIG_DIR) desde los
# transcripts VIVOS de *-master: un master vivo ACTUALIZA su entrada {id,name,target} (target = cwd RESUELTO
# —worktree→repo principal— con el prefijo $HOME quitado); las entradas curadas de ids NO vistos ahora se
# CONSERVAN (no se borra un master idle). publicar-roster lo publica como masters-<host>.json y seed lo une.
curar() {
  local roster="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/masters.json" live
  command -v node >/dev/null 2>&1 || { echo "[despertar-master] --curar necesita node" >&2; return 1; }
  mkdir -p "$(dirname "$roster")" 2>/dev/null || true
  # LOCK compartido con reubicar-master (MEDIO auditoría 2026-10-22): reubicar reescribe este MISMO
  # masters.json tomando "$MJ.lock" (mkdir atómico, timeout ~20s, reclamo de huérfano >5min). Sin tomarlo
  # aquí, un --curar concurrente con una mudanza se PISAN: la escritura atómica (tmp+rename) evita CORRUPCIÓN
  # pero no la PÉRDIDA de la actualización del otro (last-rename-wins). Mismo mecanismo y umbral que reubicar.
  local _lock="$roster.lock" _got=0 _i
  for _i in 1 2 3 4 5 6 7 8 9 10; do
    if mkdir "$_lock" 2>/dev/null; then _got=1; break; fi
    if [ -n "$(find "$_lock" -maxdepth 0 -mmin +5 2>/dev/null)" ]; then rm -rf "$_lock" 2>/dev/null || true; continue; fi
    sleep "${DESPERTAR_LOCK_SLEEP:-2}"
  done
  [ "$_got" -eq 1 ] || { echo "[despertar-master] --curar: no pude tomar $_lock en ~20s (otro proceso escribe el roster: ¿una mudanza en curso?)" >&2; return 1; }
  live="$(_tabla | while IFS=$'\t' read -r edad t id cwd _; do
            [ -n "$t" ] && [ -n "$id" ] || continue
            printf '%s\t%s\t%s\n' "$id" "$t" "${cwd#"$HOME/"}"
          done)"
  printf '%s' "$live" | node -e '
    const fs=require("fs"), roster=process.argv[1];
    const live=fs.readFileSync(0,"utf8").split("\n").filter(Boolean)
      .map(ln=>{const [id,name,target]=ln.split("\t");return{id,name:name||id,target:target||""};})
      .filter(e=>e.id);
    const liveNames=new Set(live.map(e=>e.name));
    const m=new Map();
    try{ const j=JSON.parse(fs.readFileSync(roster,"utf8"));
      for(const e of (j.masters||[])){
        if(!e||!e.id) continue;
        // El vivo GANA por NOMBRE: una entrada vieja cuyo nombre está vivo con OTRA sesión (id cambió) se
        // DESCARTA — si no, el roster acumula ids rancios por nombre (el N8 que esta opción cierra). Una
        // curada a mano cuyo nombre NO está vivo se CONSERVA (master idle).
        if(liveNames.has(e.name)) continue;
        m.set(e.id,{id:e.id,name:e.name||e.id,target:e.target||""});
      }
    }catch(_){}
    for(const e of live) m.set(e.id, e);
    const tmp=roster+".curar.tmp."+process.pid;   // escritura ATÓMICA: tmp en el mismo dir + rename
    fs.writeFileSync(tmp, JSON.stringify({masters:[...m.values()]},null,2)+"\n");
    fs.renameSync(tmp, roster);
    process.stderr.write("[despertar-master] roster curado: "+roster+" ("+m.size+" master(s); "+live.length+" vivo(s))\n");
  ' "$roster"
  local _rc=$?
  rmdir "$_lock" 2>/dev/null || true
  return $_rc
}

case "${1:-}" in
  ""|--lista|-l)     listar ;;
  --curar)           curar ;;
  --cerrar)          [ -n "${2:-}" ] || { echo "[despertar-master] uso: --cerrar <nombre>" >&2; exit 2; }; cerrar "$2" ;;
  --help|-h)         uso ;;
  --*)               echo "[despertar-master] opción desconocida: $1" >&2; uso >&2; exit 2 ;;
  *)
    case "${2:-}" in
      --no-esperar) despertar "$1" no ;;
      "")           despertar "$1" si ;;
      --mensaje)    [ -n "${3:-}" ] || { echo "[despertar-master] uso: <nombre> --mensaje <archivo> [--no-esperar]" >&2; exit 2; }
                    _esp=si; [ "${4:-}" = "--no-esperar" ] && _esp=no   # --mensaje … --no-esperar: entrega y regresa
                    VIVA_MIN=0; despertar "$1" "$_esp" "$3" ;;   # edad 0: decide solo por proceso/screen
      *)            echo "[despertar-master] argumento extra desconocido: $2" >&2; exit 2 ;;
    esac
    ;;
esac
