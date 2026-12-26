# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3c5) FIX-5 / A-4: DETECTOR DE REPRESA — la rama que envejece sin integrarse se reporta CON el estado de su PR =="
# A-4: recorriendo el ciclo actor por actor, dos transiciones no las
# vigila NADIE — "rama pusheada → PR abierto" (la rama se queda en origin sin PR y nadie lo nota) y
# "PR cerrado SIN mergear" (bz_pr_mergeado solo mira --state merged, así que un PR CLOSED es
# indistinguible de "sin PR" y se conserva mudo para siempre). Aquí no falló la escoba: falló el CIERRE, y
# barrer mejor no abre un PR. El estado del PR se inyecta con CLAUDE_BZ_STCACHE (sin red).
A4ROOT2="$(mktemp -d "${TMPDIR:-/tmp}/brain-a4r.XXXXXX")"; A4REPO2="$A4ROOT2/repo"; mkdir -p "$A4REPO2/.claude/memory"
A4HOME2="$A4ROOT2/home"; mkdir -p "$A4HOME2/.claude"   # HOME aislado: el estado de dedupe vive en ~/.claude/state/<cksum>
printf '# bitacora\n' > "$A4REPO2/.claude/memory/bitacora.md"
git -C "$A4REPO2" init -q >/dev/null 2>&1
git -C "$A4REPO2" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$A4REPO2" config user.email t@t >/dev/null 2>&1; git -C "$A4REPO2" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$A4REPO2/base.txt"; git -C "$A4REPO2" add base.txt >/dev/null 2>&1; git -C "$A4REPO2" commit -qm base >/dev/null 2>&1
OLDTS2=$(( $(date +%s) - 20*86400 ))
# tres ramas de 20 días: una INTEGRADA (se barre), una SIN PR y otra con PR CERRADO sin merge (se reportan)
for _b in integrada sinpr cerrada; do
  git -C "$A4REPO2" checkout -q -b "feat/$_b" develop >/dev/null 2>&1
  printf '%s\n' "$_b" > "$A4REPO2/$_b.txt"; git -C "$A4REPO2" add "$_b.txt" >/dev/null 2>&1
  GIT_COMMITTER_DATE="@$OLDTS2" git -C "$A4REPO2" commit -q -m "trabajo $_b" --date "@$OLDTS2" >/dev/null 2>&1
done
git -C "$A4REPO2" checkout -q develop >/dev/null 2>&1
git -C "$A4REPO2" merge --squash feat/integrada >/dev/null 2>&1
git -C "$A4REPO2" commit -qm "squash de feat/integrada

Rama: feat/integrada" >/dev/null 2>&1                         # señal (e): integrada de verdad
# mapa de estados inyectado (rama<TAB>ESTADO<TAB>id), como lo devolvería el foro
A4ST="$A4ROOT2/estados.tsv"
printf 'feat/cerrada\tCLOSED\t77\n' > "$A4ST"                 # feat/sinpr NO aparece → "SIN PR"
a4out="$(cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop CLAUDE_BZ_STCACHE="$A4ST" bash "$HOOKS/limpiar.sh" ramas --no-fetch 2>&1)"
# la integrada se barre; las otras dos NO se borran y AMBAS generan línea de bitácora con su motivo
! git -C "$A4REPO2" rev-parse --verify -q refs/heads/feat/integrada >/dev/null 2>&1 \
  && ok "FIX-5: la rama vieja pero INTEGRADA se barre (el detector no estorba al barrido)" \
  || bad "FIX-5: no barrió feat/integrada; got: $a4out"
{ git -C "$A4REPO2" rev-parse --verify -q refs/heads/feat/sinpr >/dev/null 2>&1 \
  && git -C "$A4REPO2" rev-parse --verify -q refs/heads/feat/cerrada >/dev/null 2>&1; } \
  && ok "FIX-5: las represadas NO se borran (el detector solo reporta, jamás borra)" \
  || bad "FIX-5: BORRÓ una rama represada — pérdida de datos"
grep -q 'rama represada.*feat/sinpr.*SIN PR' "$A4REPO2/.claude/memory/bitacora.md" \
  && ok "FIX-5: la rama pusheada SIN PR se reporta y el reporte dice 'SIN PR'" \
  || bad "FIX-5: no reportó feat/sinpr con su motivo; bitácora: $(cat "$A4REPO2/.claude/memory/bitacora.md")"
grep -q 'rama represada.*feat/cerrada.*CERRADO sin merge' "$A4REPO2/.claude/memory/bitacora.md" \
  && ok "FIX-5: el PR CERRADO SIN MERGEAR se distingue de 'sin PR' (antes: indistinguibles, ambos mudos)" \
  || bad "FIX-5: no distinguió el PR cerrado; bitácora: $(cat "$A4REPO2/.claude/memory/bitacora.md")"
grep -q 'feat/integrada' "$A4REPO2/.claude/memory/bitacora.md" \
  && bad "FIX-5: reportó como represada una rama que SÍ estaba integrada (ruido)" \
  || ok "FIX-5: la integrada no ensucia el reporte de represas"
# idempotencia: una 2ª corrida no duplica
n_a4=$(grep -c 'rama represada' "$A4REPO2/.claude/memory/bitacora.md")
( cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop CLAUDE_BZ_STCACHE="$A4ST" bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
n_a4b=$(grep -c 'rama represada' "$A4REPO2/.claude/memory/bitacora.md")
[ "$n_a4" = "$n_a4b" ] && ok "FIX-5: dedupe por punta — la 2ª corrida no repite el aviso ($n_a4 líneas)" \
  || bad "FIX-5: duplicó el reporte ($n_a4 → $n_a4b)"
git -C "$A4REPO2" checkout -q feat/sinpr >/dev/null 2>&1
GIT_COMMITTER_DATE="@$((OLDTS2+86400))" git -C "$A4REPO2" commit -q --allow-empty -m "un avance más" --date "@$((OLDTS2+86400))" >/dev/null 2>&1
git -C "$A4REPO2" checkout -q develop >/dev/null 2>&1
( cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop CLAUDE_BZ_STCACHE="$A4ST" bash "$HOOKS/limpiar.sh" ramas --no-fetch >/dev/null 2>&1 )
n_a4c=$(grep -c 'rama represada' "$A4REPO2/.claude/memory/bitacora.md")
[ "$n_a4c" = $((n_a4b+1)) ] && ok "FIX-5: la rama que avanzó y volvió a envejecer se reporta de nuevo, solo ella" || bad "FIX-5: tras avanzar una rama hubo $((n_a4c-n_a4b)) avisos nuevos y debía ser 1"
# sin foro que consultar, el reporte lo DICE en vez de inventar un estado
A4STATE="$( CLAUDE_CONFIG_DIR="$A4HOME2/.claude" cortex_state_dir "$(git -C "$A4REPO2" rev-parse --show-toplevel)" )/.ramas-huerfanas-estado"
[ -f "$A4STATE" ] && : > "$A4STATE"
: > "$A4REPO2/.claude/memory/bitacora.md"
a4nd="$(cd "$A4REPO2" && HOME="$A4HOME2" CLAUDE_CONFIG_DIR="$A4HOME2/.claude" CLAUDE_INTEGRACION_BASE=develop PATH="$SBIN" bash "$HOOKS/limpiar.sh" ramas --dry-run --no-fetch 2>&1)"
printf '%s' "$a4nd" | grep -q 'estado del PR desconocido' \
  && ok "FIX-5: sin gh/glab, el reporte DICE que no pudo consultar el foro (no inventa 'SIN PR')" \
  || bad "FIX-5: afirmó un estado de PR que no pudo consultar; got: $a4nd"
rm -rf "$A4ROOT2"
