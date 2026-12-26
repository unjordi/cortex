echo ""
echo "== (aw) auto-wake post-compact: el esperador despierta la sesión tras un /compact (por session_id) =="
# El esperador (skills/checkpoint/esperar-recompactacion.sh) vigila el marcador $STATE/.wake-postcompact/<sid>
# que rehidratar-hilo TOCA en SessionStart(source=compact). Señal vista → sale con la orden de releer el hilo;
# tope sin compact → sale CALLADO (neutral); marcador de OTRO sid → no despierta a éste. Timed con TOPE/PASO/POST
# cortos; el marcador es la señal controlada. El esperador se lanza DIRECTO en 2º plano (no en $()) para que
# `wait "$PID"` opere sobre un hijo directo. Aislado en HOME/CFG temp → nunca toca el ~/.claude real.
AWH="$(mktemp -d "${TMPDIR:-/tmp}/brain-aw.XXXXXX")"; AWCFG="$AWH/cfg"; AWREPO="$AWH/repo"
mkdir -p "$AWCFG" "$AWREPO/.claude/memory"
AWESP="$SCRIPT_DIR/skills/checkpoint/esperar-recompactacion.sh"
aw_mark() { printf '%s/state/wake-postcompact/%s' "$AWCFG" "$1"; }   # keyed SOLO por session_id (NO por repo)
# el esperador se lanza SIN CLAUDE_PROJECT_DIR (como el Bash tool real, que lo trae vacío) → el marcador no
# depende del cwd/repo; así despierta aunque el master esté en un worktree u otro repo.
aw_esp() { CLAUDE_CODE_SESSION_ID="$1" CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" \
  ESPERAR_RECOMPACT_TOPE_S="${3:-20}" ESPERAR_RECOMPACT_POST_S=1 ESPERAR_RECOMPACT_PASO_S=1 bash "$AWESP" > "$2" 2>&1 & }
aw_rehid() { printf '{"source":"%s","session_id":"%s","transcript_path":"/dev/null","cwd":"%s"}' "$1" "$2" "$AWREPO" \
  | CLAUDE_PROJECT_DIR="$AWREPO" CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1; }
# (1) marcador tocado por rehidratar(compact) → el esperador despierta y ordena releer el hilo
aw_esp sidA "$AWH/a.out" 20; AWPID=$!; sleep 2
aw_rehid compact sidA
wait "$AWPID" 2>/dev/null
{ grep -q 'COMPACTACIÓN TERMINADA' "$AWH/a.out" && grep -q 'hilo-mental-actual.md' "$AWH/a.out"; } \
  && ok "aw (1): marcador tocado por rehidratar(compact) → el esperador despierta y ordena releer el hilo" \
  || bad "aw (1): no despertó al tocarse el marcador; got: $(cat "$AWH/a.out")"
# (2) tope vencido SIN compact → sale neutral (no finge un compact)
aw_esp sidB "$AWH/b.out" 2; AWPID=$!; wait "$AWPID" 2>/dev/null
{ ! grep -q 'COMPACTACIÓN TERMINADA' "$AWH/b.out" && grep -qi 'No hagas nada.*termina el turno' "$AWH/b.out"; } \
  && ok "aw (2): tope vencido sin compact → ordena no hacer nada y terminar el turno (no finge un compact)" \
  || bad "aw (2): fingió un compact o no ordenó terminar el turno; got: $(cat "$AWH/b.out")"
# (3) CROSS-SESSION: un compact de OTRO sid (sidD) en el mismo repo NO despierta a sidC
aw_esp sidC "$AWH/c.out" 3; AWPID=$!; sleep 1
aw_rehid compact sidD
wait "$AWPID" 2>/dev/null
{ ! grep -q 'COMPACTACIÓN TERMINADA' "$AWH/c.out"; } \
  && ok "aw (3): compact de OTRO sid en el mismo repo → NO despierta a éste (marcador por session_id)" \
  || bad "aw (3): un compact de otra sesión despertó a ésta; got: $(cat "$AWH/c.out")"
# (4) sin CLAUDE_CODE_SESSION_ID → fail-safe (no vigila, no cuelga)
AWO=$(env -u CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR="$AWREPO" CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" bash "$AWESP" 2>&1)
printf '%s' "$AWO" | grep -qi 'sin CLAUDE_CODE_SESSION_ID' \
  && ok "aw (4): sin session_id → fail-safe (no vigila, no cuelga)" \
  || bad "aw (4): no cayó en el fail-safe sin sid; got: $AWO"
# (5) rehidratar-hilo TOCA el marcador SOLO en source=compact (la señal que el esperador consume)
rm -f "$(aw_mark sidE)"
aw_rehid startup sidE; [ -f "$(aw_mark sidE)" ] && AWS1=si || AWS1=no
aw_rehid compact sidE;  [ -f "$(aw_mark sidE)" ] && AWS2=si || AWS2=no
{ [ "$AWS1" = no ] && [ "$AWS2" = si ]; } \
  && ok "aw (5): rehidratar-hilo toca el marcador SOLO en source=compact (startup=no · compact=sí)" \
  || bad "aw (5): el touch del marcador no está atado a source=compact; startup=$AWS1 compact=$AWS2"
# (6) UNIÓN real (R10): el esperador corre SIN CLAUDE_PROJECT_DIR desde un cwd DISTINTO al repo que el hook ve
# por CLAUDE_PROJECT_DIR (el caso worktree/otro repo: el ROOT difiere entre los dos lados). Como el marcador es
# por session_id y NO por repo, despierta igual. Falla contra el marcador viejo por cksum(ROOT).
( cd "$AWH" && env -u CLAUDE_PROJECT_DIR CLAUDE_CODE_SESSION_ID=sidF CLAUDE_CONFIG_DIR="$AWCFG" HOME="$AWH" \
    ESPERAR_RECOMPACT_TOPE_S=20 ESPERAR_RECOMPACT_POST_S=1 ESPERAR_RECOMPACT_PASO_S=1 bash "$AWESP" > "$AWH/f.out" 2>&1 ) &
AWPID=$!; sleep 2
aw_rehid compact sidF     # el hook con CLAUDE_PROJECT_DIR=$AWREPO → ROOT distinto al cwd del esperador
wait "$AWPID" 2>/dev/null
grep -q 'COMPACTACIÓN TERMINADA' "$AWH/f.out" \
  && ok "aw (6): esperador sin CLAUDE_PROJECT_DIR y cwd ≠ el repo del hook (worktree/otro repo) → despierta igual" \
  || bad "aw (6): no despertó con ROOT distinto entre esperador y hook (regresión del bug del worktree); got: $(cat "$AWH/f.out")"
rm -rf "$AWH"
