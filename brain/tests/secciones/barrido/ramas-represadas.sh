# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c3) limpiar-ramas: REPORTA (nunca borra) las ramas REPRESADAS — viejas y sin integrar (el patrón de nombre es ya solo un filtro OPCIONAL) =="
# Queja real (2026-09): "qué pasa con lo que deja detrás... no todo eran ramas con worktree". Un fan-out
# (isolation:worktree) deja la rama viva si el agente cambió algo; si nadie decide mergear/descartar, la
# rama queda CONSERVADA (bz_es_zombie nunca la toca: tiene commits propios) y se acumula EN SILENCIO. La
# clase nueva: reportar (jamás borrar) esas puntas viejas+sin-worktree a la bitácora, una sola vez.
LR3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr3.XXXXXX")"; LR3REPO="$LR3ROOT/repo"; mkdir -p "$LR3REPO/.claude/memory"
LR3HOME="$LR3ROOT/home"; mkdir -p "$LR3HOME/.claude"   # HOME aislado: el estado de dedupe vive en ~/.claude/state/<cksum>, no en el repo
printf '# bitacora\n' > "$LR3REPO/.claude/memory/bitacora.md"
git -C "$LR3REPO" init -q >/dev/null 2>&1
git -C "$LR3REPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$LR3REPO" config user.email t@t >/dev/null 2>&1; git -C "$LR3REPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$LR3REPO/base.txt"; git -C "$LR3REPO" add base.txt >/dev/null 2>&1; git -C "$LR3REPO" commit -qm base >/dev/null 2>&1
OLDTS=$(( $(date +%s) - 28*86400 ))
# (1) rama de fan-out VIEJA (28d), sin worktree, con trabajo único → candidata a reportar
git -C "$LR3REPO" checkout -q -b worktree-agent-oldstale develop >/dev/null 2>&1
printf 'x\n' > "$LR3REPO/f.txt"; git -C "$LR3REPO" add f.txt >/dev/null 2>&1
GIT_COMMITTER_DATE="@$OLDTS" git -C "$LR3REPO" commit -q -m "trabajo viejo del agente" --date "@$OLDTS" >/dev/null 2>&1
# (2) rama de fan-out RECIENTE (misma convención) → NO debe reportarse (fan-out aún en curso)
git -C "$LR3REPO" checkout -q -b worktree-agent-recent develop >/dev/null 2>&1
printf 'y\n' > "$LR3REPO/g.txt"; git -C "$LR3REPO" add g.txt >/dev/null 2>&1; git -C "$LR3REPO" commit -qm "trabajo reciente" >/dev/null 2>&1
# (3) rama vieja normal (NO matchea el patrón) → nunca se reporta ni se toca
git -C "$LR3REPO" checkout -q -b feat/normal-vieja develop >/dev/null 2>&1
printf 'z\n' > "$LR3REPO/h.txt"; git -C "$LR3REPO" add h.txt >/dev/null 2>&1
GIT_COMMITTER_DATE="@$OLDTS" git -C "$LR3REPO" commit -q -m "feature legítima vieja" --date "@$OLDTS" >/dev/null 2>&1
git -C "$LR3REPO" checkout -q develop >/dev/null 2>&1

lr3dry="$(cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lr3dry" | grep -q 'REPRESADA.*worktree-agent-oldstale' \
  && ok "b3c3: dry-run detecta la rama vieja sin integrar (worktree-agent-oldstale)" || bad "b3c3: no la detectó; got: $lr3dry"
printf '%s' "$lr3dry" | grep -q 'worktree-agent-recent.*REPRESADA\|REPRESADA.*worktree-agent-recent' \
  && bad "b3c3: reportó la rama RECIENTE (aún en curso) — no debía" || ok "b3c3: la rama reciente NO se reporta (todavía en curso, la edad sigue siendo el gate)"
[ "$(cat "$LR3REPO/.claude/memory/bitacora.md")" = "$(printf '# bitacora')" ] \
  && ok "b3c3: dry-run NO escribe nada a la bitácora" || bad "b3c3: dry-run mutó la bitácora"

( cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
git -C "$LR3REPO" rev-parse --verify -q refs/heads/worktree-agent-oldstale >/dev/null 2>&1 \
  && ok "b3c3: la rama represada NUNCA se borra (solo se reporta)" || bad "b3c3: ¡BORRÓ la rama represada! (pérdida de datos)"
grep -q 'worktree-agent-oldstale' "$LR3REPO/.claude/memory/bitacora.md" \
  && ok "b3c3: la represada quedó anotada en la bitácora del repo" || bad "b3c3: no la anotó en la bitácora"
grep -q 'worktree-agent-recent' "$LR3REPO/.claude/memory/bitacora.md" \
  && bad "b3c3: anotó la rama reciente (no debía)" || ok "b3c3: la reciente no quedó anotada"
# FIX-5 / A-4: el detector ya NO depende de un patrón de NOMBRE. Una rama vieja y sin integrar se
# reporta LLAMÉ COMO SE LLAME — el gate por `worktree-agent-*` lo dejaba inerte en cualquier repo cuyo
# fan-out nombre las ramas de otra forma (en cortex: audit/*, docs/*, fix/*; o sea, NINGUNA matcheaba).
grep -q 'feat/normal-vieja' "$LR3REPO/.claude/memory/bitacora.md" \
  && ok "FIX-5: una rama vieja sin integrar se reporta AUNQUE no matchee ningún patrón de fan-out" \
  || bad "FIX-5: feat/normal-vieja (28d, sin integrar) no se reportó — el detector sigue inerte fuera de worktree-agent-*"
# el patrón sigue disponible como FILTRO OPCIONAL (control de la otra dirección). El stamp de dedupe se
# respalda y se restaura: sin eso, vaciarlo aquí haría que la corrida siguiente re-reportara y el aserto de
# idempotencia de más abajo fallara por culpa del andamio, no del código.
LR3STATE="$( CLAUDE_CONFIG_DIR="$LR3HOME/.claude" cortex_state_dir "$(git -C "$LR3REPO" rev-parse --show-toplevel)" )/.ramas-huerfanas-estado"
[ -f "$LR3STATE" ] && { cp "$LR3STATE" "$LR3ROOT/estado.bak" 2>/dev/null; : > "$LR3STATE"; }
lr3filt="$(cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop LIMPIAR_RAMAS_PATRON_HUERFANA='worktree-agent-*' bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lr3filt" | grep -q 'REPRESADA.*feat/normal-vieja' \
  && bad "FIX-5: con el filtro de patrón puesto, feat/normal-vieja no debía reportarse" \
  || ok "FIX-5: LIMPIAR_RAMAS_PATRON_HUERFANA sigue acotando el reporte cuando se pide (filtro opcional)"
printf '%s' "$lr3filt" | grep -q 'REPRESADA.*worktree-agent-oldstale' \
  && ok "FIX-5: y con el filtro puesto SÍ sigue reportando lo que matchea (el filtro no rompe nada)" \
  || bad "FIX-5: con el filtro puesto dejó de reportar hasta lo que matchea; got: $lr3filt"
[ -f "$LR3ROOT/estado.bak" ] && cp "$LR3ROOT/estado.bak" "$LR3STATE" 2>/dev/null
n_lineas_antes="$(grep -c 'worktree-agent-oldstale' "$LR3REPO/.claude/memory/bitacora.md")"
( cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
n_lineas_despues="$(grep -c 'worktree-agent-oldstale' "$LR3REPO/.claude/memory/bitacora.md")"
[ "$n_lineas_antes" = "$n_lineas_despues" ] \
  && ok "b3c3: dedupe — una 2ª corrida NO repite el aviso de la misma punta" || bad "b3c3: repitió el aviso (spam de bitácora); antes=$n_lineas_antes después=$n_lineas_despues"
# patrón/edad configurables
lr3cfg="$(cd "$LR3REPO" && HOME="$LR3HOME" CLAUDE_CONFIG_DIR="$LR3HOME/.claude" CLAUDE_INTEGRACION_BASE=develop LIMPIAR_RAMAS_DIAS_HUERFANA=999 bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$lr3cfg" | grep -q 'REPRESADA' \
  && bad "b3c3: LIMPIAR_RAMAS_DIAS_HUERFANA=999 debía silenciar el aviso (nada es tan vieja)" \
  || ok "b3c3: LIMPIAR_RAMAS_DIAS_HUERFANA configurable (umbral alto → sin avisos)"
rm -rf "$LR3ROOT"
