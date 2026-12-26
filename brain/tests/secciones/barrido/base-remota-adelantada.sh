# ─────────────────────────────────────────────────────────────────────────────
echo "== (b1c-remota) B1c: ramas-zombie — base LOCAL atrasada pero origin/<base> ADELANTADA → no FP =="
# FP más frecuente del corpus (claudio 2026-10-14): `git pull --ff-only && git branch -D r2` con la base
# local atrasada. El guard corre ANTES del pull → ve develop local SIN el squash → avisaba en falso. Fix (r):
# si la rama está integrada en origin/<base> (fetcheada, adelantada), su trabajo ya vive en el remoto → un
# branch -D local no pierde nada. Fixture: origin/develop (tracking) = squash de feat/r2; develop LOCAL = base.
B1C="$(mktemp -d)"
( cd "$B1C" && git init -q && git config user.email t@t && git config user.name t
  git checkout -q -b develop && echo base>base.txt && git add . && git commit -qm base
  BASE=$(git rev-parse HEAD)
  git checkout -q -b feat/r2 && echo r2>r2.txt && git add . && git commit -qm "trabajo r2"
  git checkout -q develop && git merge --squash feat/r2 && git commit -qm "$(printf 'squash de feat/r2\n\nRama: feat/r2')"
  git update-ref refs/remotes/origin/develop "$(git rev-parse HEAD)"   # origin/develop FRESCO (con el squash)
  git update-ref refs/heads/develop "$BASE"                            # develop LOCAL atrasado (solo base)
  git symbolic-ref HEAD refs/heads/develop ) >/dev/null 2>&1
ZLIB="$SCRIPT_DIR/hooks/ramas-zombie.sh"
{
  # POSITIVO: origin/develop adelantada → integrada por (r) → zombie (silencio).
  rz=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/r2 develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$B1C")
  case "$rz" in
    Z:r) ok "B1c: develop local atrasada + origin/develop con el squash → integrada por base REMOTA (razón r)" ;;
    *)   bad "B1c: integración por base remota adelantada NO reconocida (got '$rz') — FP del pull-then-branch-D" ;;
  esac
  # NEGATIVO (nada se afloja): origin/develop TAMBIÉN atrasada → se conserva (avisa).
  ( cd "$B1C" && git update-ref refs/remotes/origin/develop "$(git rev-parse develop)" ) >/dev/null 2>&1
  rz2=$(CLAUDE_BZ_PRCACHE="" bash -c '. "$1"; bz_es_zombie "$2" feat/r2 develop && echo "Z:$BZ_RAZON" || echo "VIVO:$BZ_RAZON"' _ "$ZLIB" "$B1C")
  case "$rz2" in
    VIVO:*) ok "B1c: con origin/develop también atrasada (sin evidencia remota) → se CONSERVA (nada se afloja)" ;;
    *)      bad "B1c: feat/r2 dada por integrada sin base remota adelantada (got '$rz2') — SE AFLOJÓ" ;;
  esac
}
rm -rf "$B1C"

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
# ─────────────────────────────────────────────────────────────────────────────
# H18: el gate gitleaks de cerrar-slice escanea la RAMA DEL MR (lo que se integra), no el HEAD del cwd.
# FP real (2026-10-20): parado en develop/la mini con un MR cuya rama trae un secreto → "limpio" en falso.
echo ""
if ! command -v gitleaks >/dev/null 2>&1; then
  echo "  SKIP H18: gitleaks no instalado (el gate se prueba donde gitleaks exista)"
else
  H18LAB="$(mktemp -d)"
  ( set -e; cd "$H18LAB"
    git init -q --bare origin.git
    git clone -q origin.git work; cd work
    git config user.email t@t; git config user.name t
    git commit -q --allow-empty -m seed; git branch -M develop; git push -q origin develop
    git checkout -q -b feat/leak
    # token github-pat construido en RUNTIME (urandom) → sin literal en este archivo commiteado
    S="ghp_$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 36)"
    printf 'token = "%s"\n' "$S" > cfg.txt
    git add cfg.txt; git commit -q -m cfg; git push -q origin feat/leak
    git checkout -q develop ) >/dev/null 2>&1
  H18WORK="$H18LAB/work"
  # el script REAL en --dry-run: el foro falso no sabe qué rama es (caso B); si llega a armar el merge, el gate dejó pasar
  H18BIN="$H18LAB/bin"; mkdir -p "$H18BIN"; printf '#!/bin/sh\nprintf %%s \047{"target_branch":"develop","pipeline":null}\047\n' > "$H18BIN/glab"; chmod +x "$H18BIN/glab"
  h18run() { ( cd "$H18WORK"; PATH="$H18BIN:$PATH" bash "$CS" --id 1 --forge glab ${1:+--branch "$1"} --message 'x
Rama: r
MR: !1' --dry-run 2>&1; printf 'RC=%s\n' "$?" ) | LC_ALL=C tr -s '[:space:]' ' '; }
  # A: parado en develop + --branch feat/leak (con secreto) → ATRAPA (no "limpio")
  o="$(h18run feat/leak)"
  { printf '%s' "$o" | grep -q 'posible SECRETO' && ! printf '%s' "$o" | grep -qE 'limpio|merge 1 |RC=0'; } \
    && ok "H18: en develop + --branch con secreto → ATRAPA la rama (no 'limpio' en falso)" \
    || bad "H18: NO atrapó el secreto de la rama estando en develop (FP): $o"
  # B: parado en develop, sin --branch, forge no resuelve → NO declara "limpio" (frena)
  o="$(h18run)"
  { printf '%s' "$o" | grep -q 'no pude resolver la rama' && ! printf '%s' "$o" | grep -qE 'merge 1 |RC=0'; } \
    && ok "H18: en develop sin rama resoluble → NO declara 'limpio' a ciegas (frena)" \
    || bad "H18: declaró limpio sin poder verificar la rama del MR: $o"
  # C: parado EN la ramita, sin --branch → fallback a HEAD atrapa el secreto
  ( cd "$H18WORK" && git checkout -q feat/leak )
  o="$(h18run)"
  { printf '%s' "$o" | grep -q 'posible SECRETO' && ! printf '%s' "$o" | grep -q 'RC=0'; } \
    && ok "H18: parado EN la ramita (sin --branch) → fallback HEAD atrapa el secreto" \
    || bad "H18: fallback HEAD no atrapó el secreto estando en la ramita: $o"
  ( cd "$H18WORK" && git checkout -q develop )
  # D: la misma rama sin el secreto → pasa
  ( cd "$H18WORK" && git checkout -q -b feat/limpia develop && echo x > x.md && git add x.md && git commit -qm x && git push -q origin feat/limpia && git checkout -q develop ) >/dev/null 2>&1
  o="$(h18run feat/limpia)"
  { printf '%s' "$o" | grep -q 'gitleaks limpio' && printf '%s' "$o" | grep -q 'RC=0'; } \
    && ok "H18: una rama sin secretos pasa y arma el merge" || bad "H18: frenó una rama limpia: $o"
  rm -rf "$H18LAB"
fi
