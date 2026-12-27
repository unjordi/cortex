# ── despertar-master --curar (Opción A, #1 claudio): el CURADOR del roster LOCAL, que faltaba ──
echo "== despertar-master --curar: (re)genera ~/.claude/masters.json desde los transcripts vivos de *-master =="
DM="$HOOKS/../skills/coordinar-claudes/despertar-master.sh"
if [ -f "$DM" ] && command -v node >/dev/null 2>&1; then
  CURR="$(mktemp -d "${TMPDIR:-/tmp}/brain-curar.XXXXXX")"; CRH="$CURR/home"; CRP="$CURR/proj"; CRC="$CURR/cfg"
  mkdir -p "$CRH/code/cortex" "$CRP/slug1" "$CRC"
  printf '{"type":"user"}\n{"customTitle":"cortex-master"}\n{"cwd":"%s/code/cortex"}\n' "$CRH" > "$CRP/slug1/a6d50000-0000-0000-0000-000000000001.jsonl"
  # roster PREEXISTENTE: (a) id idle curado NO vivo → CONSERVAR; (b) una entrada VIEJA del MISMO nombre que
  # el vivo (cortex-master cambió de sesión: id distinto) → DESCARTAR por nombre (el vivo gana; cierra N8).
  printf '{"masters":[{"id":"old-idle-id","name":"axon-master","target":"code/axon"},{"id":"stale-cortex-id","name":"cortex-master","target":"code/old"}]}\n' > "$CRC/masters.json"
  HOME="$CRH" CLAUDE_CONFIG_DIR="$CRC" CLAUDE_PROJECTS_DIR="$CRP" DESPERTAR_VIVA_MIN=0 bash "$DM" --curar >/dev/null 2>&1
  # el master VIVO quedó en el roster LOCAL con su target derivado (cwd sin el prefijo $HOME)
  cr_live="$(node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; const e=m.find(x=>x.name==="cortex-master"); process.stdout.write(e?e.target:"")' "$CRC/masters.json" 2>/dev/null)"
  [ "$cr_live" = "code/cortex" ] \
    && ok "--curar: el master VIVO se escribe al roster LOCAL con su target derivado (cwd sin el prefijo \$HOME)" \
    || bad "--curar: no escribió el master vivo con el target correcto (got '$cr_live', esperado 'code/cortex')"
  # el honrado de CLAUDE_CONFIG_DIR: el roster se escribió ahí, NO en ~/.claude
  { [ -f "$CRC/masters.json" ] && [ ! -f "$CRH/.claude/masters.json" ]; } \
    && ok "--curar: escribe el roster en \$CLAUDE_CONFIG_DIR/masters.json (no en ~/.claude)" \
    || bad "--curar: no honró CLAUDE_CONFIG_DIR al escribir el roster"
  # el id idle PREEXISTENTE (no vivo) se CONSERVA (no se borra un master idle del roster curado)
  node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; process.exit(m.some(x=>x.id==="old-idle-id")?0:1)' "$CRC/masters.json" 2>/dev/null \
    && ok "--curar: una entrada curada de un id NO vivo se CONSERVA (no se borra un master idle)" \
    || bad "--curar: borró una entrada curada que no estaba viva"
  # NAME-DEDUP (claudio): el vivo GANA por NOMBRE → la entrada VIEJA 'stale-cortex-id' del mismo nombre
  # (cortex-master cambió de sesión) se DESCARTA; queda SOLO el id vivo. Falla contra 039facf (merge por id).
  node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; const c=m.filter(x=>x.name==="cortex-master"); process.exit((c.length===1 && c[0].id==="a6d50000-0000-0000-0000-000000000001")?0:1)' "$CRC/masters.json" 2>/dev/null \
    && ok "--curar: el vivo GANA por nombre — una entrada vieja del mismo nombre (otra sesión) se DESCARTA (no acumula ids rancios; cierra N8)" \
    || bad "--curar: quedó más de una entrada 'cortex-master' o el id rancio sobrevivió (merge por id revive el N8)"
  # LOCK (MEDIO auditoría 2026-10-22): --curar toma masters.json.lock (compartido con reubicar-master, que
  # reescribe el MISMO roster). Con un lock FRESCO ocupado → REHÚSA y NO reescribe (no pisa una mudanza
  # concurrente); con DESPERTAR_LOCK_SLEEP=0 no espera los ~20s. Falla vs el viejo (que no tomaba lock).
  mkdir -p "$CRC/masters.json.lock"   # lock FRESCO, "otro proceso" lo tiene
  cp "$CRC/masters.json" "$CRC/masters.json.before"
  clk="$(HOME="$CRH" CLAUDE_CONFIG_DIR="$CRC" CLAUDE_PROJECTS_DIR="$CRP" DESPERTAR_VIVA_MIN=0 DESPERTAR_LOCK_SLEEP=0 bash "$DM" --curar 2>&1)"
  { printf '%s' "$clk" | grep -qi 'no pude tomar' && diff -q "$CRC/masters.json" "$CRC/masters.json.before" >/dev/null 2>&1; } \
    && ok "--curar LOCK: con el lock ocupado REHÚSA y NO reescribe el roster (no pisa una mudanza concurrente)" \
    || bad "--curar LOCK: escribió el roster pese al lock ocupado (sin lock); got: $clk"
  # lock HUÉRFANO (>5min) → se recupera y curar escribe (no bloqueado para siempre), y libera el lock al final.
  touch -t 202001010000 "$CRC/masters.json.lock"
  HOME="$CRH" CLAUDE_CONFIG_DIR="$CRC" CLAUDE_PROJECTS_DIR="$CRP" DESPERTAR_VIVA_MIN=0 DESPERTAR_LOCK_SLEEP=0 bash "$DM" --curar >/dev/null 2>&1
  { [ ! -d "$CRC/masters.json.lock" ] && node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).masters; process.exit(m.some(x=>x.name==="cortex-master")?0:1)' "$CRC/masters.json" 2>/dev/null; } \
    && ok "--curar LOCK: un lock HUÉRFANO (>5min) se recupera → curar escribe y libera el lock al final" \
    || bad "--curar LOCK: no recuperó el lock huérfano o no lo liberó"
  rm -f "$CRC/masters.json.before"
  rm -rf "$CURR"
else
  echo "  SKIP --curar: falta despertar-master.sh o node"
fi
