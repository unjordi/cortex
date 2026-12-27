# ── seed.sh (Opción A): el roster se DERIVA de masters-<host>.json (curado GANA) + <id>.meta.json (respaldo) ──
echo "== seed.sh: roster sin masters.json compartido — curado por-host gana al meta; meta deriva target =="
SDFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-seed.XXXXXX")"; SDHOME="$SDFIX/home"; SDDRIVE="$SDFIX/drive"
mkdir -p "$SDHOME/.local/bin" "$SDHOME/code/cortex" "$SDHOME/code/axon" "$SDDRIVE"
echo 'require("fs").appendFileSync(process.env.SDLOG, process.argv.slice(2).join(" ")+"\n")' > "$SDHOME/.local/bin/session-import.js"   # anota qué se importa y a dónde
export SDLOG="$SDFIX/log"; : > "$SDLOG"; sd_importa() { grep -qx -- "--repo $SDHOME/$2 --sessions-dir $SDDRIVE --only $1" "$SDLOG"; }
# id bbb: meta apunta a un WORKTREE (el bug chafa); el curado por-host lo fija al repo canónico code/cortex.
printf '{"id":"bbb","label":"cortex-master (viejo)","originCwd":"/Users/x/code/cortex/.cortex-wt/A1"}\n' > "$SDDRIVE/bbb.meta.json"
printf '{"masters":[{"id":"bbb","name":"cortex-master","target":"code/cortex"}]}\n' > "$SDDRIVE/masters-host1.json"
# id aaa: SOLO meta (derivado); /home/x stripped → code/axon.
printf '{"id":"aaa","label":"axon-master","originCwd":"/home/x/code/axon"}\n' > "$SDDRIVE/aaa.meta.json"
# id ccc: SOLO en el masters.json LEGACY (con su .gz presente). Mina #2 (claudio): como ya hay un
# masters-<host>.json, el legacy PIERDE del todo → ccc NO debe sembrarse (ids viejos no reviven sesiones muertas).
printf '{"masters":[{"id":"ccc","name":"games-master","target":"code/cortex"}]}\n' > "$SDDRIVE/masters.json"
# id eee: su repo no está clonado en esta máquina.
printf '{"id":"eee","label":"otro-master","originCwd":"/home/x/code/no-clonado"}\n' > "$SDDRIVE/eee.meta.json"; : > "$SDDRIVE/eee.jsonl.gz"
: > "$SDDRIVE/bbb.jsonl.gz"; : > "$SDDRIVE/aaa.jsonl.gz"; : > "$SDDRIVE/ccc.jsonl.gz"
out="$(HOME="$SDHOME" CLAUDE_SESSIONS_DRIVE="$SDDRIVE" bash "$HOOKS/../sesiones-master/seed.sh" 2>&1 || true)"
# bbb debe sembrarse al repo CANÓNICO (code/cortex), no al worktree del meta → curado gana.
sd_importa bbb code/cortex \
  && ok "seed.sh: el curado masters-<host>.json GANA al meta (bbb → code/cortex, no al worktree del meta)" \
  || bad "seed.sh: el roster no priorizó el curado sobre el meta (out: $(printf '%s' "$out" | tr '\n' '|'))"
# aaa derivado del meta (/home/x stripped → code/axon) y sembrado.
sd_importa aaa code/axon \
  && ok "seed.sh: un id SOLO en metas se DERIVA (aaa → code/axon, prefijo de \$HOME de origen quitado)" \
  || bad "seed.sh: no derivó el roster del <id>.meta.json (out: $(printf '%s' "$out" | tr '\n' '|'))"
# mina #2: con un masters-<host>.json presente, el masters.json LEGACY se IGNORA → ccc (solo legacy) NO se siembra.
grep -q -- '--only ccc' "$SDLOG" \
  && bad "seed.sh: el legacy masters.json se leyó pese a haber masters-<host>.json (ccc revivió — ids viejos siembran sesiones muertas)" \
  || ok "seed.sh: con masters-<host>.json presente, el legacy masters.json PIERDE (ccc NO se siembra)"
{ [ -s "$SDLOG" ] && ! grep -q -- '--only eee' "$SDLOG" && [ ! -e "$SDHOME/code/no-clonado" ]; } \
  && ok "seed.sh: una sesión cuyo repo no está en esta máquina se salta" || bad "seed.sh: sembró una sesión cuyo repo no está en esta máquina"
# #3b (claudio): un id del roster CURADO sin .meta.json NI .gz es un FANTASMA (fixture viejo/entrada mala) →
# avisa fuerte en vez de omitir en silencio. ddd solo vive en un masters-<host>.json, sin respaldo alguno.
printf '{"masters":[{"id":"ddd","name":"viejo-master","target":"code/cortex"}]}\n' > "$SDDRIVE/masters-host2.json"
out2="$(HOME="$SDHOME" CLAUDE_SESSIONS_DRIVE="$SDDRIVE" bash "$HOOKS/../sesiones-master/seed.sh" 2>&1 || true)"
{ printf '%s' "$out2" | grep -q 'fantasma' && printf '%s' "$out2" | grep -q 'ddd'; } \
  && ok "seed.sh (#3b): un id curado SIN .meta.json ni .gz → AVISA 'fantasma' (no omite en silencio)" \
  || bad "seed.sh (#3b): no avisó del id fantasma ddd (out: $(printf '%s' "$out2" | tr '\n' '|'))"
# control: bbb SÍ tiene respaldo (.gz + .meta) → NO debe marcarse fantasma
printf '%s' "$out2" | grep -q 'fantasma cortex-master' \
  && bad "seed.sh (#3b): marcó fantasma a bbb que SÍ tiene respaldo (.gz/.meta)" \
  || ok "seed.sh (#3b) control: un id con respaldo (.gz/.meta) NO se marca fantasma"
rm -rf "$SDFIX"; unset SDLOG
