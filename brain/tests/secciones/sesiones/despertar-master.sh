# ─────────────────────────────────────────────────────────────────────────────
echo "== (dm) coordinar-claudes/despertar-master.sh: resuelve desde TRANSCRIPTS (newest-per-name · viva→no-relanza · cwd real) =="
# Contrato por EFECTO: la skill NO confía en masters.json; resuelve nombre/cwd/vida del transcript, el MÁS
# reciente por nombre gana, y una sesión viva NO se relanza. Un impl que (a) tomara el transcript viejo, o
# (b) relanzara una sesión fresca, FALLA estos asserts. 'screen' se stubea para capturar si hubo lanzamiento.
DM="$SCRIPT_DIR/skills/coordinar-claudes/despertar-master.sh"
{
  DMROOT="$(mktemp -d)"
  PROJ="$DMROOT/projects"; mkdir -p "$PROJ/slug-a" "$PROJ/slug-b" "$PROJ/slug-c" "$DMROOT/repoC" "$DMROOT/bin"
  # foo-master VIEJO (cwd repoA) y su duplicado " (2)" MÁS NUEVO (cwd repoB, fresco=viva) → debe ganar repoB.
  printf '{"cwd":"%s","customTitle":"foo-master"}\n'     "$DMROOT/repoA" > "$PROJ/slug-a/aaa.jsonl"
  printf '{"cwd":"%s","customTitle":"foo-master (2)"}\n' "$DMROOT/repoB" > "$PROJ/slug-b/bbb.jsonl"
  # bar-master VIEJO (idle, cwd repoC existe) → debe intentar relanzar.
  printf '{"cwd":"%s","customTitle":"bar-master"}\n'     "$DMROOT/repoC" > "$PROJ/slug-c/ccc.jsonl"
  touch -t 202001010000 "$PROJ/slug-a/aaa.jsonl" "$PROJ/slug-c/ccc.jsonl"   # viejos (portable GNU/BSD)
  # bbb queda con mtime = ahora (fresco) → newest-per-name + viva.
  SCREENLOG="$DMROOT/screen.log"; SESSF="$DMROOT/sessions"; : > "$SCREENLOG"; : > "$SESSF"
  # stub de screen CON ESTADO: `-dmS NAME` registra NAME como sesión viva; `-ls` las lista en el formato
  # que parsea _screen_nombres (`\t<pid>.<name>\t…`) → permite probar que un 2º lanzamiento ve la 1ª viva.
  cat > "$DMROOT/bin/screen" <<SH
#!/usr/bin/env bash
case "\$1" in
  -ls) [ -s "$SESSF" ] && while IFS= read -r n; do printf '\t12345.%s\t(Detached)\n' "\$n"; done < "$SESSF"; exit 1 ;;
  -dmS) echo "SCREEN \$*" >> "$SCREENLOG"; printf '%s\n' "\$2" >> "$SESSF" ;;
  *) echo "SCREEN \$*" >> "$SCREENLOG"
     case "\$* \${SCREEN_TERCO:-}" in *"-X quit ") grep -vxF "\$2" "$SESSF" > "$SESSF.n"; mv "$SESSF.n" "$SESSF" ;; esac ;;
esac
SH
  chmod +x "$DMROOT/bin/screen"
  # DESPERTAR_ESPERA_S=0 (R6, auditoría 2026-10-23, claudio): sin él, un `_dm … --mensaje` (que NO pasa
  # --no-esperar) espera el default de ~240s a que la sesión relanzada "viva" → la suite tardaba de más. El
  # relanzamiento (lo que el test comprueba) ocurre igual; solo se omite la espera de aliveness.
  _dm() { PATH="$DMROOT/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=0 bash "$DM" "$@" 2>&1; }

  L="$(_dm --lista)"
  # newest-per-name: UNA fila foo-master, con el cwd del duplicado NUEVO (repoB), NO el viejo (repoA).
  nfoo=$(printf '%s\n' "$L" | grep -c '^foo-master ')
  if [ "$nfoo" = 1 ] && printf '%s' "$L" | grep -q "foo-master .*$DMROOT/repoB" \
     && ! printf '%s' "$L" | grep -q "$DMROOT/repoA"; then
    ok "despertar-master --lista: newest-per-name gana (foo-master → repoB del dup, no repoA viejo)"
  else bad "despertar-master --lista: no resolvió al transcript MÁS reciente por nombre (got: $(printf '%s' "$L" | grep foo-master))"; fi
  # estado: foo-master (fresco) = viva ; bar-master (viejo) = idle.
  { printf '%s' "$L" | grep -q 'foo-master .*viva' && printf '%s' "$L" | grep -q 'bar-master .*idle'; } \
    && ok "despertar-master --lista: estado por mtime (fresco=viva, viejo=idle)" \
    || bad "despertar-master --lista: estado de vida mal derivado del mtime"

  # viva → NO relanza: foo-master fresco reporta VIVA y NO invoca screen.
  Vfoo="$(_dm foo-master)"
  if printf '%s' "$Vfoo" | grep -qi 'VIVA' && ! grep -q 'foo-master' "$SCREENLOG"; then
    ok "despertar-master: sesión VIVA no se relanza (reporta viva, screen NO invocado)"
  else bad "despertar-master: relanzó (o no detectó) una sesión viva — screen.log: $(cat "$SCREENLOG")"; fi

  # idle → relanza: bar-master viejo invoca screen con su id (ccc) y resume.
  : > "$SCREENLOG"
  Bbar="$(_dm bar-master --no-esperar)"
  if grep -q 'bar-master' "$SCREENLOG" && grep -q 'ccc' "$SCREENLOG"; then
    ok "despertar-master: sesión IDLE se relanza (screen -dmS bar-master … --resume ccc)"
  else bad "despertar-master: NO relanzó una sesión idle — screen.log: $(cat "$SCREENLOG")"; fi

  # sesión de FONDO: un master con mtime VIEJO (idle por mtime) pero con un proceso de fondo vivo cuyo
  # ejecutable es el binario VERSIONADO (…/versions/<x.y.z>/…, basename ≠ claude) con --resume <id> →
  # _pids_master lo detecta → --lista lo da VIVA y despertar NO relanza. `ps` se stubea; otro id no se toca.
  mkdir -p "$PROJ/slug-bg"
  printf '{"cwd":"%s","customTitle":"bg-master"}\n' "$DMROOT/repoC" > "$PROJ/slug-bg/bg.jsonl"
  touch -t 202001010000 "$PROJ/slug-bg/bg.jsonl"   # viejo → idle por mtime (la señal de vida es el proceso)
  PSBIN="$DMROOT/binps"; mkdir -p "$PSBIN"
  cat > "$PSBIN/ps" <<'PSS'
#!/usr/bin/env bash
printf '%s\n' "55501 /Users/u/.local/state/claude/versions/2.0.14/bin/node --resume bg --remote-control bg-master"
PSS
  chmod +x "$PSBIN/ps"
  _dmbg() { PATH="$PSBIN:$DMROOT/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=0 bash "$DM" "$@" 2>&1; }
  : > "$SCREENLOG"
  Lbg="$(_dmbg --lista)"
  printf '%s' "$Lbg" | grep -q 'bg-master .*viva' \
    && ok "despertar-master: sesión de FONDO (ejecutable versionado + --resume) → VIVA aunque el mtime sea viejo" \
    || bad "despertar-master: no detectó la sesión de fondo; got: $(printf '%s' "$Lbg" | grep bg-master)"
  Vbg="$(_dmbg bg-master)"
  { printf '%s' "$Vbg" | grep -qi 'VIVA' && ! grep -q 'bg-master' "$SCREENLOG"; } \
    && ok "despertar-master: sesión de fondo VIVA no se relanza (screen NO invocado)" \
    || bad "despertar-master: relanzó una sesión de fondo viva — screen.log: $(cat "$SCREENLOG")"

  # --mensaje: el prompt inicial va DESPUÉS de '--' (fin de opciones) → un mensaje que EMPIEZA con '-'
  # (lista markdown "- x", "--- Reporte ---") no se parsea como flag de claude (MEDIO auditoría 2026-10-22).
  : > "$SCREENLOG"; : > "$SESSF"   # bar-master vuelve a idle (sin señal de screen) para que relance
  printf -- '--- Reporte ---\nhola' > "$DMROOT/msg.txt"
  PATH="$DMROOT/bin:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=0 \
    bash "$DM" bar-master --mensaje "$DMROOT/msg.txt" >/dev/null 2>&1
  grep -q "dmS bar-master .*--resume ccc -- .*--- Reporte ---.*hola" "$SCREENLOG" \
    && ok "despertar-master --mensaje: el archivo entra como primer mensaje, tras '--' (aunque empiece con '-')" \
    || bad "despertar-master --mensaje: no entregó el mensaje tras '--' — screen.log: $(cat "$SCREENLOG")"

  # respaldo + Remote Control con nombre. Un master SIN transcript local pero con respaldo (<id>.jsonl.gz +
  # <id>.meta.json en $CLAUDE_SESSIONS_DRIVE) se restaura a projects/<originSlug>/<id>.jsonl y se despierta;
  # al cargar, se conecta a Remote Control con `/remote-control <nombre>` DENTRO de la sesión (el flag de
  # arranque la publica con el título automático). El stub de screen pinta una TUI lista y la URL.
  RESP="$DMROOT/respaldos"; mkdir -p "$RESP" "$DMROOT/binrc"
  printf '{"cwd":"%s","customTitle":"resp-master"}\n' "$DMROOT/repoC" | gzip -c > "$RESP/rrr.jsonl.gz"
  touch -t 202001010000 "$RESP/rrr.jsonl.gz"   # respaldo viejo: el transcript restaurado conserva su fecha (idle)
  printf '{"id":"rrr","label":"resp-master","originCwd":"%s","originSlug":"slug-r","lastActivity":1}\n' "$DMROOT/repoC" > "$RESP/rrr.meta.json"
  RCLOG="$DMROOT/rc.log"; : > "$RCLOG"
  cat > "$DMROOT/binrc/screen" <<SH
#!/usr/bin/env bash
case "\$1" in
  -ls) exit 1 ;;
  -dmS) echo "LANZA \$*" >> "$RCLOG" ;;
  *) case "\$*" in
       *hardcopy*) f="\${@: -1}"; printf '  auto mode on (shift+tab to cycle)\n  https://claude.ai/code/session_PRUEBA\n' > "\$f" ;;
       *stuff*) echo "TECLEA \$*" >> "$RCLOG" ;;
     esac ;;
esac
SH
  chmod +x "$DMROOT/binrc/screen"
  Rr="$(PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" DESPERTAR_VIVA_MIN=15 DESPERTAR_ESPERA_S=20 \
        bash "$DM" resp-master 2>&1)"
  { [ -f "$PROJ/slug-r/rrr.jsonl" ] && grep -q 'LANZA .*resp-master.*--resume rrr' "$RCLOG"; } \
    && ok "despertar-master: master solo en respaldo → restaura su transcript y lo despierta (--resume rrr)" \
    || bad "despertar-master: no restauró ni despertó al master del respaldo — $(cat "$RCLOG")"
  { grep -q 'TECLEA .*resp-master.*stuff /remote-control resp-master' "$RCLOG" && ! grep -q 'LANZA .*--remote-control' "$RCLOG" \
    && printf '%s' "$Rr" | grep -q 'session_PRUEBA'; } \
    && ok "despertar-master: se conecta a Remote Control con /remote-control <nombre> dentro de la sesión, no con el flag de arranque" \
    || bad "despertar-master: no conectó Remote Control con su nombre — $(cat "$RCLOG")"
  # por ID: una sesión SIN título de master se despierta por su id, sin depender del nombre.
  IDS="0123abcd-0000-4000-8000-000000000001"; mkdir -p "$PROJ/slug-id"
  printf '{"cwd":"%s"}\n' "$DMROOT/repoC" > "$PROJ/slug-id/$IDS.jsonl"; touch -t 202001010000 "$PROJ/slug-id/$IDS.jsonl"
  : > "$RCLOG"
  PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" DESPERTAR_ESPERA_S=20 bash "$DM" "$IDS" >/dev/null 2>&1
  grep -q "LANZA .*--resume $IDS" "$RCLOG" \
    && ok "despertar-master: por ID despierta una sesión sin título de master" \
    || bad "despertar-master: no despertó la sesión por su id — $(cat "$RCLOG")"
  # Remote Control ya activo: /remote-control abre un diálogo; se desconecta y se reconecta con el nombre.
  sed -i.bak 's/session_PRUEBA/session_PRUEBA\\n  Disconnect this session/' "$DMROOT/binrc/screen" && rm -f "$DMROOT/binrc/screen.bak"
  rm -f "$PROJ/slug-r/rrr.jsonl"; : > "$RCLOG"
  PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" DESPERTAR_ESPERA_S=20 bash "$DM" resp-master >/dev/null 2>&1
  [ "$(grep -c 'stuff /remote-control resp-master' "$RCLOG")" = 2 ] && grep -q 'TECLEA .*\\033\[A\|TECLEA .*\[A' "$RCLOG" \
    && ok "despertar-master: con Remote Control ya activo, desconecta y reconecta con el nombre" \
    || bad "despertar-master: no manejó el diálogo de Remote Control activo — $(cat "$RCLOG")"
  : > "$RCLOG"
  Nno="$(PATH="$DMROOT/binrc:$PATH" CLAUDE_PROJECTS_DIR="$PROJ" CLAUDE_SESSIONS_DRIVE="$RESP" bash "$DM" nadie-master 2>&1)"
  { printf '%s' "$Nno" | grep -q "no encontré" && [ ! -s "$RCLOG" ]; } \
    && ok "despertar-master: sin transcript ni respaldo → no encontrado, sin lanzar nada" \
    || bad "despertar-master: con un nombre inexistente lanzó algo o no avisó — $(cat "$RCLOG")"

  # --mensaje … --no-esperar: ENTREGA el mensaje (screen con --) Y respeta el no-esperar (regresa por la rama
  # "lanzada en screen", sin esperar la carga) — un dispatch que ignore el --no-esperar y espere falla aquí.
  : > "$SCREENLOG"; : > "$SESSF"
  Mne="$(_dm bar-master --mensaje "$DMROOT/msg.txt" --no-esperar)"
  { grep -q ' -- ' "$SCREENLOG" && printf '%s' "$Mne" | grep -qi 'lanzada en screen'; } \
    && ok "despertar-master --mensaje … --no-esperar: entrega el mensaje y respeta el no-esperar (no espera la carga)" \
    || bad "despertar-master --mensaje … --no-esperar: no respetó el no-esperar o no entregó el mensaje — out: $Mne"

  # PROJECTS default honra CLAUDE_CONFIG_DIR (MEDIO 2026-10-22): SIN CLAUDE_PROJECTS_DIR y con HOME vacío,
  # encuentra los transcripts bajo $CLAUDE_CONFIG_DIR/projects (antes fijaba $HOME/.claude/projects).
  DMCFG="$DMROOT/cfg"; DMEMPTY="$DMROOT/emptyhome"; mkdir -p "$DMCFG/projects/slug-z" "$DMEMPTY/.claude/projects"
  printf '{"cwd":"%s","customTitle":"cfg-master"}\n' "$DMROOT/repoC" > "$DMCFG/projects/slug-z/zzz.jsonl"
  Lcfg="$(PATH="$DMROOT/bin:$PATH" HOME="$DMEMPTY" CLAUDE_CONFIG_DIR="$DMCFG" bash "$DM" --lista 2>&1)"
  printf '%s' "$Lcfg" | grep -q 'cfg-master' \
    && ok "despertar-master: PROJECTS default honra CLAUDE_CONFIG_DIR (transcripts bajo \$CLAUDE_CONFIG_DIR/projects)" \
    || bad "despertar-master: el default ignora CLAUDE_CONFIG_DIR (mira \$HOME/.claude/projects fijo); got: $Lcfg"

  # CASA: se retoma en el repo donde vive el transcript, no en el último cwd que quedó registrado
  DMP="$(cd "$DMROOT" && pwd -P)"; r=""
  casa_caso() {  # <nombre> <carpeta del slug> <cwd registrados, en orden> → la casa que resuelve
    local _d="$PROJ/$(printf '%s' "$2" | sed 's/[^a-zA-Z0-9]/-/g')" _c; mkdir -p "$_d"; : > "$_d/$1.jsonl"
    printf '{"customTitle":"%s-master"}\n' "$1" >> "$_d/$1.jsonl"; shift 2
    for _c in "$@"; do printf '{"cwd":"%s"}\n' "$_c" >> "$_d/$_n.jsonl"; done
    _dm --lista | sed -n "s/^$_n-master  *[^ ]*  *[^ ]*  *//p"; }
  mkdir -p "$DMP/casa uno/.x" "$DMP/otra"; git -C "$DMP/casa uno" init -q
  _n=c1; [ "$(casa_caso c1 "$DMP/casa uno" "$DMP/casa uno" "$DMP/otra")" = "$DMP/casa uno" ] || r="$r [último cwd en otra tarea]"
  _n=c2; [ "$(casa_caso c2 "$DMP/casa uno" "$DMP/casa uno" "$DMP/casa uno/.x/borrado")" = "$DMP/casa uno" ] || r="$r [último cwd borrado]"
  _n=c3; [ "$(casa_caso c3 "$DMP/no-registrada" "$DMP/casa uno/.x/borrado/a")" = "$DMP/casa uno" ] || r="$r [solo un worktree borrado]"
  printf '{"masters":[{"id":"c4","name":"c4-master","target":"%s"}]}\n' "$DMP/casa uno" > "$DMROOT/masters.json"
  _n=c4; [ "$(CLAUDE_CONFIG_DIR="$DMROOT" casa_caso c4 "$DMP/no-registrada" "$DMP/otra")" = "$DMP/casa uno" ] || r="$r [la del roster]"
  _n=c6; [ "$(casa_caso c6 "$DMP/casa uno")" = "$DMP/casa uno" ] || r="$r [sin cwd: el de otra sesión del mismo repo]"
  _n=c7; [ "$(casa_caso c7 "$DMP/vacia")" = '(sin cwd)' ] || r="$r [sin cwd ni hermanas: tomó otra cosa por carpeta]"
  [ -z "$r" ] && ok "despertar-master: retoma a cada master en su casa, no en el último cwd" || bad "despertar-master: no lo retoma en su casa:$r"
  git -C "$DMP/casa uno" -c user.email=t@t -c user.name=t commit -q --allow-empty -m i; git -C "$DMP/casa uno" worktree add -q "$DMP/wt esp" -b wte 2>/dev/null
  _n=c5; [ "$(casa_caso c5 "$DMP/wt esp" "$DMP/wt esp")" = "$DMP/casa uno" ] \
    && ok "despertar-master: de un worktree sube al repo principal aunque la ruta lleve espacios" || bad "despertar-master: no subió del worktree a un repo con espacios en la ruta"

  # doble lanzamiento: un master IDLE por mtime pero YA corriendo en screen NO se relanza (evita un 2º
  # escritor sobre su transcript). Antes el mtime era la ÚNICA señal → relanzaba sobre el mismo id.
  : > "$SESSF"; : > "$SCREENLOG"
  _dm bar-master --no-esperar >/dev/null 2>&1          # 1ª: lanza y registra bar-master como screen vivo
  out2dm="$(_dm bar-master --no-esperar 2>&1)"         # 2ª: screen existe → debe negarse
  nlanz=$(grep -c 'dmS bar-master' "$SCREENLOG" 2>/dev/null)
  if printf '%s' "$out2dm" | grep -qi 'VIVA' && [ "${nlanz:-0}" -eq 1 ]; then
    ok "despertar-master: 2º lanzamiento de un master YA corriendo (screen vivo, idle por mtime) → NO relanza"
  else bad "despertar-master: doble lanzamiento no evitado — lanzamientos=$nlanz · out2='$out2dm'"; fi

  # vida por EJECUTABLE: cuenta el proceso `claude` retomado por id, por título o con --resume=<id>; un bash, un grep o
  # un node que lleven el mismo texto en su línea de comando NO son la sesión.
  r=""; for _n in porid portit igual bash grep node; do mkdir -p "$PROJ/slug-ps"; printf '{"cwd":"%s","customTitle":"%s-master"}\n' "$DMROOT/repoC" "$_n" > "$PROJ/slug-ps/id$_n.jsonl"; touch -t 202001010000 "$PROJ/slug-ps/id$_n.jsonl"; done
  cat > "$PSBIN/ps" <<'PSEOF'
#!/bin/sh
cat <<'ROWS'
 1001 /opt/homebrew/bin/claude --resume idporid --remote-control x
 1002 claude --resume --chrome portit-master
 1006 /opt/homebrew/bin/claude --resume=idigual
 1003 bash -lc claude --resume idbash --remote-control bash-master
 1004 grep claude --resume idgrep
 1005 /usr/bin/node /path/cli.js --resume idnode
ROWS
PSEOF
  L="$(_dmbg --lista)"
  for _n in porid portit igual; do printf '%s' "$L" | grep -q "^$_n-master .*viva" || r="$r [$_n no salió viva]"; done
  for _n in bash grep node; do printf '%s' "$L" | grep -q "^$_n-master .*idle" || r="$r [$_n contó como sesión]"; done
  [ -z "$r" ] && ok "despertar-master: reconoce la sesión por su ejecutable, no por el texto de la línea de comando" || bad "despertar-master: vida mal derivada del proceso:$r"

  : > "$SESSF"; : > "$SCREENLOG"   # el relanzamiento anterior dejó a bar-master "vivo"; limpiar para que el chequeo de archivo (tras el de vida) se alcance
  _dm bar-master --mensaje /no/existe 2>&1 | grep -qi 'no existe el archivo' && ok "despertar-master --mensaje: archivo inexistente → error claro, no lanza" || bad "despertar-master --mensaje: archivo inexistente mal manejado"

  # --cerrar: mata el proceso y el screen de ESE master, y solo entonces dice que cerró
  # (id y nombre propios de ESTA corrida: el proceso es real y otra suite en paralelo lo vería)
  _ci="cerrar$$"; printf '{"cwd":"%s","customTitle":"%s-master"}\n' "$DMROOT/repoC" "$_ci" > "$PROJ/slug-c/$_ci.jsonl"
  : > "$SCREENLOG"; printf '%s-master\notro-master\n' "$_ci" > "$SESSF"; mkfifo "$DMROOT/ff"
  ( exec -a claude bash -c 'read -r _ < "$0"; :' "$DMROOT/ff" --resume "$_ci" ) & _pc=$!
  ( exec -a claude bash -c 'read -r _ < "$0"; :' "$DMROOT/ff" --resume "ajeno$$" ) & _pa=$!
  sleep 0.5; r=""; kill -0 "$_pc" 2>/dev/null || r="$r [no se montó]"
  cout="$(_dm --cerrar "$_ci-master")"; rc=$?
  { [ "$rc" -eq 0 ] && printf '%s' "$cout" | grep -q "'$_ci-master' cerrado"; } || r="$r [no dijo cerrado]"
  for _i in 1 2 3 4 5 6; do kill -0 "$_pc" 2>/dev/null || break; sleep 0.5; done   # con tope: si no murió es un rojo, no una espera eterna
  kill -0 "$_pc" 2>/dev/null && { r="$r [el proceso sigue vivo]"; kill -9 "$_pc"; }; wait "$_pc" 2>/dev/null; kill -0 "$_pa" 2>/dev/null || r="$r [mató una sesión ajena]"
  [ "$(cat "$SESSF")" = otro-master ] || r="$r [screens: $(tr '\n' ' ' < "$SESSF")]"
  kill "$_pa" 2>/dev/null; wait "$_pa" 2>/dev/null
  [ -z "$r" ] && ok "despertar-master --cerrar: cierra el proceso y el screen de ese master, y nada más" || bad "despertar-master --cerrar: no cerró bien:$r — $cout"
  printf '%s-master\n' "$_ci" > "$SESSF"; cout="$(SCREEN_TERCO=1 _dm --cerrar "$_ci-master")"; rc=$?
  { [ "$rc" -ne 0 ] && printf '%s' "$cout" | grep -q 'NO cerró'; } && ok "despertar-master --cerrar: si algo queda vivo lo dice y sale con error" || bad "despertar-master --cerrar: dio por cerrado un master vivo — $cout"

  rm -rf "$DMROOT"
}
