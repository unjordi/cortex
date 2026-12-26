CS="$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh"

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
