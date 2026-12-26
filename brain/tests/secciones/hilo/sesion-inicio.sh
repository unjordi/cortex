# ─────────────────────────────────────────────────────────────────────────────
# TIERS: sesion-inicio y recordar-cosechar son tier `global` (ya NO
# `both`/dedupe — el cerebro no viaja por-repo). Lo que se verifica: (B) corren DENTRO de un repo git,
# (B2) CALLAN fuera de un repo git (gate git).
echo ""
TIERSHOME="$(mktemp -d)"; mkdir -p "$TIERSHOME/.claude/hooks"
git -C "$TIERSHOME" init -q >/dev/null 2>&1; git -C "$TIERSHOME" symbolic-ref HEAD refs/heads/feat/tiers   # repo git: sesion-inicio solo inyecta DENTRO de un repo
# (B) DENTRO de un repo git → la copia CORRE (inyecta contexto, salida no vacía). cd a un cwd VÁLIDO: una
# corrida larga puede dejar el cwd de test-brain borrado por un mktemp previo → el `bash` abortaría con getcwd.
si_run="$( cd "$TIERSHOME" && printf '%s' '{"source":"startup"}' | HOME="$TIERSHOME" CLAUDE_PROJECT_DIR="$TIERSHOME" bash "$HOOKS/sesion-inicio.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
printf '%s' "$si_run" | grep -q "Rama actual: feat/tiers\." && ok "tiers: sesion-inicio — DENTRO de un repo git CORRE (inyecta contexto)" || bad "tiers: sesion-inicio no corrió dentro de un repo git"
rm -rf "$TIERSHOME"
# (B2) FUERA de un repo git (carpeta cualquiera: ~, Downloads, Juegos…) → CALLA (rc 0, sin inyección del
# bloque del repo). Como hook global corre en TODA sesión, no solo en un repo.
TIERSNOGIT="$(mktemp -d)"
si_nogit="$( cd "$TIERSNOGIT" && printf '%s' '{"source":"startup"}' | HOME="$TIERSNOGIT" CLAUDE_PROJECT_DIR="$TIERSNOGIT" bash "$HOOKS/sesion-inicio.sh" 2>&1)"
[ -z "$si_nogit" ] && ok "tiers: sesion-inicio FUERA de un repo git → CALLA (no inyecta el bloque del repo)" || bad "tiers: sesion-inicio inyectó en una carpeta no-repo: ${si_nogit:0:60}"
rm -rf "$TIERSNOGIT"
