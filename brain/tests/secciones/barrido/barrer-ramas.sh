# ── (b5e) barrer-ramas: TRIGGER throttled del barrido de ramas (fail-open, lanza, throttle) ──
echo ""
echo "== (b5e) barrer-ramas: da trigger al barrido (fail-open sin git/remoto; lanza; throttle) =="
BRFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-br.XXXXXX")"
BRHOME="$BRFIX/home"; BRHOOKS="$BRFIX/hooks"; BRREPO="$BRFIX/repo"
mkdir -p "$BRHOME" "$BRHOOKS" "$BRREPO"
# Copia el hook + un STUB del dispatcher limpiar.sh junto a él: dirname resuelve a ESTA carpeta → usa el
# stub (sin red). Un solo archivo, dispatcha por $1 (ramas|worktrees) — igual que el limpiar.sh real.
cp "$HOOKS/barrer-ramas.sh" "$BRHOOKS/barrer-ramas.sh"
cat > "$BRHOOKS/limpiar.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in
  ramas)     touch "$BRFIX/.barrido" ;;
  worktrees) touch "$BRFIX/.barrido-wt" ;;
esac
EOF
chmod +x "$BRHOOKS/limpiar.sh"
br() { printf '%s' '{"source":"startup"}' | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRREPO" bash "$BRHOOKS/barrer-ramas.sh"; }
# poll acotado por un marker (los barredores corren detached vía nohup → esperamos su touch, ~ms)
_wait_marker() { local f="$1" i=0; while [ "$i" -lt 40 ]; do [ -f "$f" ] && return 0; i=$((i+1)); sleep 0.05; done; return 1; }
# (1) no es repo git → silencio (fail-open, no estorba)
is_silent "$(br)" && ok "barrer-ramas: no-git → silencio" || bad "barrer-ramas: habló fuera de un repo git"
git -C "$BRREPO" init -q >/dev/null 2>&1
# (2) repo SIN remoto → silencio (sin remoto no hay ramas squasheadas-y-borradas que barrer)
is_silent "$(br)" && ok "barrer-ramas: repo sin remoto → silencio" || bad "barrer-ramas: habló sin remoto"
git -C "$BRREPO" remote add origin /tmp/fake-no-red >/dev/null 2>&1   # URL fake: el hook nunca la contacta
# (3) con remoto y sin stamp → LANZA: SessionStart válido + escribe el stamp de throttle
brout="$(br)"
printf '%s' "$brout" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"' >/dev/null 2>&1 \
  && ok "barrer-ramas: con remoto y sin throttle → emite SessionStart válido" || bad "barrer-ramas: JSON inválido; got: $brout"
# 1b: la MISMA corrida lanzó AMBOS barredores (ramas + worktrees), detached → poll por sus markers
_wait_marker "$BRFIX/.barrido"    && ok "barrer-ramas: lanzó limpiar-ramas (marker)" || bad "barrer-ramas: no lanzó limpiar-ramas"
_wait_marker "$BRFIX/.barrido-wt" && ok "barrer-ramas: 1b — lanzó TAMBIÉN limpiar-worktrees (marker)" || bad "barrer-ramas: 1b — no lanzó limpiar-worktrees"
# (4) throttle: 2ª corrida inmediata → silencio (stamp fresco)
is_silent "$(br)" && ok "barrer-ramas: throttle — 2ª corrida inmediata → silencio" || bad "barrer-ramas: no respetó el throttle"
# ── Vía (B): trigger AL PUNTO DE MERGE (PostToolUse/Bash). Necesita analizar-comando-git.sh a un lado. ──
cp "$HOOKS/analizar-comando-git.sh" "$BRHOOKS/analizar-comando-git.sh"
brm() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRREPO" bash "$BRHOOKS/barrer-ramas.sh"; }
# (5a) un Bash que NO es merge (la inmensa mayoría) → silencio. Va antes del primer merge: después callaría por el debounce.
is_silent "$(brm 'ls -la')" && ok "barrer-ramas(B): Bash no-merge → silencio" || bad "barrer-ramas(B): habló con un Bash que no era merge"
# (5) un `gh pr merge` → LANZA aunque el stamp de SessionStart esté FRESCO (vías independientes): PostToolUse
#     válido + mensaje de merge + stamp .merge propio.
mout="$(brm 'gh pr merge 123 --squash')"
printf '%s' "$mout" | jq -e '.hookSpecificOutput.hookEventName == "PostToolUse"' >/dev/null 2>&1 \
  && ok "barrer-ramas(B): merge de MR/PR → emite PostToolUse válido (independiente del throttle SessionStart)" || bad "barrer-ramas(B): JSON inválido; got: $mout"
# (7) debounce: 2º merge inmediato → silencio (el barrido recién lanzado ya cubre este)
is_silent "$(brm 'glab mr merge 7 --squash')" && ok "barrer-ramas(B): debounce — 2º merge inmediato → silencio" || bad "barrer-ramas(B): no respetó el debounce del merge"

# ── (8) FIX-1 / C-1 · CAUSA RAÍZ del reguero ──────────────────
# Si la vía (B) resolviera ROOT de CLAUDE_PROJECT_DIR — el repo de la SESIÓN — cuando el merge puede ocurrir
# en OTRO repo, el hook diría "barriendo…" y barrería el repo EQUIVOCADO (un repo nunca sellaría su stamp en
# ~/.claude/memory/.barrer-ramas/ mientras un merge suyo sella el de otro). La pieza correcta (acg_target_dir)
# ya la usan los otros git-guards. Oráculo del EFECTO (no solo del stamp): el stub registra EN QUÉ directorio
# lo lanzaron.
BRA="$BRFIX/repoA"; BRB="$BRFIX/repoB"
mkdir -p "$BRA" "$BRB"
for _r in "$BRA" "$BRB"; do
  git -C "$_r" init -q >/dev/null 2>&1
  git -C "$_r" remote add origin /tmp/fake-no-red >/dev/null 2>&1
done
cat > "$BRHOOKS/limpiar.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in
  ramas)     pwd > "$BRFIX/.donde-barrio" ;;
  worktrees) : ;;
esac
EOF
chmod +x "$BRHOOKS/limpiar.sh"
# brm2 CMD CWD — payload PostToolUse/Bash con `.cwd` (como lo manda el harness), CLAUDE_PROJECT_DIR = repoB
brm2() { printf '%s' "{\"tool_name\":\"Bash\",\"cwd\":\"$2\",\"tool_input\":{\"command\":\"$1\"}}" \
           | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRB" bash "$BRHOOKS/barrer-ramas.sh"; }
_mismo_dir() {  # compara dos rutas por su forma FÍSICA (macOS: /var → /private/var)
  local a b; a="$(cd "$1" 2>/dev/null && pwd -P)"; b="$(cd "$2" 2>/dev/null && pwd -P)"
  [ -n "$a" ] && [ "$a" = "$b" ]
}
# (8a) `cd <repoA> && gh pr merge …` con CLAUDE_PROJECT_DIR=repoB → el barrido cae en repoA
rm -f "$BRFIX/.donde-barrio"
brm2 'cd '"$BRA"' && gh pr merge 1 --squash --delete-branch' "$BRA" >/dev/null 2>&1
_wait_marker "$BRFIX/.donde-barrio"
_mismo_dir "$(cat "$BRFIX/.donde-barrio" 2>/dev/null || echo /nonexistent)" "$BRA" \
  && ok "FIX-1: limpiar-ramas se LANZÓ dentro de repoA (efecto, no solo el stamp)" \
  || bad "FIX-1: limpiar-ramas corrió en '$(cat "$BRFIX/.donde-barrio" 2>/dev/null)' en vez de repoA"
# (8b) sin `cd` en el comando, el `.cwd` del payload manda sobre CLAUDE_PROJECT_DIR (merge corrido desde el repo).
rm -rf "$BRFIX/.donde-barrio" "$BRHOME/.claude/memory/.barrer-ramas"
brm2 'gh pr merge 2 --squash --delete-branch' "$BRA" >/dev/null 2>&1
_wait_marker "$BRFIX/.donde-barrio"
_mismo_dir "$(cat "$BRFIX/.donde-barrio" 2>/dev/null || echo /nonexistent)" "$BRA" \
  && ok "FIX-1: sin cd, se barre el repo del .cwd del payload (repoA), no el de CLAUDE_PROJECT_DIR" \
  || bad "FIX-1: sin cd, barrió '$(cat "$BRFIX/.donde-barrio" 2>/dev/null)' en vez del .cwd del payload"
# (8c) al abrir sesión no hay comando que analizar: se barre CLAUDE_PROJECT_DIR.
rm -f "$BRFIX/.donde-barrio"
printf '%s' '{"source":"startup"}' | HOME="$BRHOME" CLAUDE_PROJECT_DIR="$BRB" bash "$BRHOOKS/barrer-ramas.sh" >/dev/null 2>&1
_wait_marker "$BRFIX/.donde-barrio"
_mismo_dir "$(cat "$BRFIX/.donde-barrio" 2>/dev/null || echo /nonexistent)" "$BRB" \
  && ok "FIX-1 control: al abrir sesión se barre CLAUDE_PROJECT_DIR" \
  || bad "FIX-1 control: al abrir sesión barrió '$(cat "$BRFIX/.donde-barrio" 2>/dev/null)' en vez de CLAUDE_PROJECT_DIR"
rm -rf "$BRFIX"
