# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b5) compactación: rehidratar-hilo (inyecta + gate de staleness) =="
# rehidratar-hilo (SessionStart): con hilo → inyecta additionalContext; sin/vacío → silencio
RHROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rh.XXXXXX")"
mkdir -p "$RHROOT/.claude/memory"
rh() { printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHROOT" bash "$HOOKS/rehidratar-hilo.sh"; }
# (2026-10-22, decisión unjordi) rehidratar YA NO exige estado-proyecto.md: la señal de "usa el sistema"
# es `.claude/`. Carpeta con `.claude/` y SIN hilo → en resume emite la orden reconstruir-contexto Y SIEMBRA
# estado-proyecto.md (no existía). FALLA contra el código viejo (gateaba por estado-proyecto.md → callaba y
# no creaba nada).
rh_nohilo="$(rh)"
printf '%s' "$rh_nohilo" | grep -q 'reconstruir-contexto' \
  && ok "rehidratar-hilo (2026-10-22): .claude/ + sin hilo + resume → emite la orden reconstruir-contexto (systemMessage; ya no exige estado-proyecto.md)" \
  || bad "rehidratar-hilo (2026-10-22): no emitió la orden en una carpeta con .claude/ sin hilo; got: $rh_nohilo"
[ -f "$RHROOT/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo (2026-10-22): SEMBRÓ estado-proyecto.md porque la carpeta tiene .claude/ y faltaba" \
  || bad "rehidratar-hilo (2026-10-22): no creó estado-proyecto.md pese a tener .claude/"
# control de la DECISIÓN (1): una carpeta AJENA (sin `.claude/`) → silencio y NO se siembra nada
RHAJENA="$(mktemp -d "${TMPDIR:-/tmp}/brain-rha.XXXXXX")"
rhajena="$(printf '%s' '{"source":"compact","transcript_path":"/tmp/t.jsonl"}' | CLAUDE_PROJECT_DIR="$RHAJENA" bash "$HOOKS/rehidratar-hilo.sh")"
is_silent "$rhajena" && ok "rehidratar-hilo (2026-10-22): carpeta SIN .claude/ (ajena) → silencio aun en compact" || bad "rehidratar-hilo: una carpeta ajena no calló; got: $rhajena"
[ ! -f "$RHAJENA/.claude/memory/estado-proyecto.md" ] && ok "rehidratar-hilo (2026-10-22): NO siembra estado-proyecto.md en una carpeta sin .claude/ (decisión 1)" || bad "rehidratar-hilo: sembró estado-proyecto en una carpeta ajena"
rm -rf "$RHAJENA"
# control del BUG (claudio 2026-10-22): el `.claude/` de CONFIG de Claude Code NO es un proyecto. Con
# ROOT==$HOME (sesión abierta en el home) y $HOME/.claude existente, el hook NO debe sembrar estado-proyecto.md
# ahí (contaminaría la config). Falla contra el código previo (9c1b1a8, sin la exclusión).
RHCFG="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhcfg.XXXXXX")"; mkdir -p "$RHCFG/.claude/memory"
printf '%s' '{"source":"resume"}' | HOME="$RHCFG" CLAUDE_PROJECT_DIR="$RHCFG" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ ! -f "$RHCFG/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: ROOT==\$HOME (config de Claude Code, no proyecto) → NO siembra estado-proyecto.md" \
  || bad "rehidratar-hilo: sembró estado-proyecto.md en ~/.claude (config dir) — BUG claudio 2026-10-22"
# y el caso CLAUDE_CONFIG_DIR: ROOT/.claude ES el config dir → tampoco siembra
RHCFG2="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhcfg2.XXXXXX")"; mkdir -p "$RHCFG2/proj/.claude/memory"
printf '%s' '{"source":"resume"}' | CLAUDE_CONFIG_DIR="$RHCFG2/proj/.claude" CLAUDE_PROJECT_DIR="$RHCFG2/proj" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ ! -f "$RHCFG2/proj/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: ROOT/.claude == \$CLAUDE_CONFIG_DIR → NO siembra (no es un proyecto)" \
  || bad "rehidratar-hilo: sembró en un ROOT/.claude que es el CLAUDE_CONFIG_DIR"
rm -rf "$RHCFG" "$RHCFG2"
# DECISIÓN unjordi 2026-10-22 (punto 3): un `.claude/` con SOLO settings.local.json NO es un proyecto
# (Claude Code lo crea al aceptar un permiso en cualquier carpeta) → NO usa el sistema ni siembra.
RHSL="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhsl.XXXXXX")"; mkdir -p "$RHSL/.claude"
printf '{}\n' > "$RHSL/.claude/settings.local.json"
printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHSL" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ ! -f "$RHSL/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: .claude/ con SOLO settings.local.json → NO es proyecto, NO siembra (decisión unjordi p3)" \
  || bad "rehidratar-hilo: sembró en un .claude/ que solo tiene settings.local.json"
# la otra dirección: un `.claude/` con algo MÁS (CLAUDE.md) SÍ es proyecto → siembra
printf '# proyecto\n' > "$RHSL/.claude/CLAUDE.md"
printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHSL" bash "$HOOKS/rehidratar-hilo.sh" >/dev/null 2>&1
[ -f "$RHSL/.claude/memory/estado-proyecto.md" ] \
  && ok "rehidratar-hilo: .claude/ con CLAUDE.md (algo más que el json) → ES proyecto → siembra" \
  || bad "rehidratar-hilo: no sembró en un .claude/ con contenido de proyecto"
rm -rf "$RHSL"
# hilo VACÍO (archivo existe pero sin contenido) = tratado como sin-hilo: NO reinyecta un hilo vacío como contenido
: > "$RHROOT/.claude/memory/hilo-mental-actual.md"
printf '%s' "$(rh)" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null | grep -q 'HILO MENTAL ACTUAL' \
  && bad "rehidratar-hilo: un hilo VACÍO no debe reinyectarse como contenido" \
  || ok "rehidratar-hilo: hilo vacío = sin-hilo → NO reinyecta el encabezado del hilo (solo la orden/silencio)"
printf '# Hilo mental actual\n## En qué estamos AHORA\nMARCA_HILO_XYZ\n' > "$RHROOT/.claude/memory/hilo-mental-actual.md"
rhout="$(rh)"
printf '%s' "$rhout" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"' >/dev/null 2>&1 \
  && ok "rehidratar-hilo: emite hookSpecificOutput SessionStart válido" || bad "rehidratar-hilo: JSON SessionStart inválido; got: $rhout"
printf '%s' "$rhout" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'MARCA_HILO_XYZ' \
  && ok "rehidratar-hilo: el cuerpo del hilo viaja en additionalContext" || bad "rehidratar-hilo: no encontré el cuerpo del hilo"

# staleness (A): hilo FRESCO → encabezado normal
printf '# Hilo mental actual\n> Última actualización: 2026-07-13 · rama %s\nMARCA_FRESCO\n' \
  "$(git -C "$RHROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo sinrepo)" \
  > "$RHROOT/.claude/memory/hilo-mental-actual.md"
printf '%s' "$(rh)" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'HILO MENTAL ACTUAL' \
  && ok "rehidratar-hilo: hilo fresco → encabezado normal" || bad "rehidratar-hilo: esperaba encabezado normal en fresco"
# staleness (B): mtime ANTIGUO (> umbral) → OBSOLETO
touch -t 202001010000 "$RHROOT/.claude/memory/hilo-mental-actual.md" 2>/dev/null
printf '%s' "$(rh)" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'POSIBLEMENTE OBSOLETO' \
  && ok "rehidratar-hilo: hilo viejo (mtime > umbral) → OBSOLETO" || bad "rehidratar-hilo: esperaba OBSOLETO en viejo"
# staleness (C): fresco pero de OTRA rama → OBSOLETO (umbral alto aísla la edad)
RHGIT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhg.XXXXXX")"
git -C "$RHGIT" init -q >/dev/null 2>&1; git -C "$RHGIT" config user.email t@t >/dev/null 2>&1
git -C "$RHGIT" config user.name tester >/dev/null 2>&1; git -C "$RHGIT" checkout -q -b rama-actual >/dev/null 2>&1
git -C "$RHGIT" commit -q --allow-empty -m base >/dev/null 2>&1
mkdir -p "$RHGIT/.claude/memory"
printf '# Hilo mental actual\n> Última actualización: 2026-07-13 · rama otra-rama-vieja\nMARCA_RAMA\n' > "$RHGIT/.claude/memory/hilo-mental-actual.md"
rhbranch="$(printf '%s' '{"source":"resume"}' | HILO_STALE_HORAS=100000 CLAUDE_PROJECT_DIR="$RHGIT" bash "$HOOKS/rehidratar-hilo.sh")"
printf '%s' "$rhbranch" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q 'POSIBLEMENTE OBSOLETO' \
  && ok "rehidratar-hilo: hilo de OTRA rama → OBSOLETO (aunque fresco)" || bad "rehidratar-hilo: esperaba OBSOLETO por rama; got: $rhbranch"
# staleness (A8): hilo de la rama ACTUAL con mtime VIEJO (>12h) → NO obsoleto (la vigencia la manda la
# rama, no el reloj). Antes, una sesión larga (>12h) en la misma rama enterraba su PROPIO hilo vigente.
RHSAME="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhs.XXXXXX")"
git -C "$RHSAME" init -q >/dev/null 2>&1; git -C "$RHSAME" config user.email t@t >/dev/null 2>&1
git -C "$RHSAME" config user.name tester >/dev/null 2>&1; git -C "$RHSAME" checkout -q -b trabajo-actual >/dev/null 2>&1
printf 'x\n' > "$RHSAME/a.txt"; git -C "$RHSAME" add a.txt >/dev/null 2>&1; git -C "$RHSAME" commit -qm base >/dev/null 2>&1   # rama con commit → HEAD nombrado (no unborn)
mkdir -p "$RHSAME/.claude/memory"
printf '# Hilo mental actual\n> Última actualización: 2026-07-13 · rama trabajo-actual\nMARCA_SAME\n' > "$RHSAME/.claude/memory/hilo-mental-actual.md"
touch -t 202001010000 "$RHSAME/.claude/memory/hilo-mental-actual.md" 2>/dev/null   # 6 años → age stale por reloj
rhsame="$(printf '%s' '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$RHSAME" bash "$HOOKS/rehidratar-hilo.sh")"
rhsame_ctx="$(printf '%s' "$rhsame" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
printf '%s' "$rhsame_ctx" | grep -q 'POSIBLEMENTE OBSOLETO' \
  && bad "rehidratar-hilo A8: hilo de la rama ACTUAL con mtime 13h+ se marcó OBSOLETO por edad (falso positivo)" \
  || ok "rehidratar-hilo A8: hilo de la rama actual con mtime viejo → NO obsoleto (vigencia por rama)"
printf '%s' "$rhsame_ctx" | grep -q 'HILO MENTAL ACTUAL' \
  && ok "rehidratar-hilo A8: encabezado normal (rehidrata el hilo vigente pese a la edad)" || bad "rehidratar-hilo A8: no reinyectó con encabezado normal; got: $rhsame_ctx"
rm -rf "$RHSAME"
# Rec3: sin hilo NO es siempre silencio. Post-compact en una carpeta con
# el sistema de memoria (señal `.claude/` desde 2026-10-22) y sin hilo fresco → aviso VISIBLE (systemMessage)
# que apunta al transcript sobreviviente. El modo de falla es que la pérdida de detalle es INVISIBLE → el
# checkpoint se ignora. Solo dispara en source=compact Y con `.claude/` (gate-de-sistema); startup o carpeta
# sin `.claude/` → silencio (un arranque limpio no tiene hilo, avisar sería ruido).
RHREC3="$(mktemp -d "${TMPDIR:-/tmp}/brain-rh3.XXXXXX")"
mkdir -p "$RHREC3/.claude/memory"
: > "$RHREC3/.claude/memory/estado-proyecto.md"   # carpeta que SÍ usa el sistema (.claude/), pero SIN hilo fresco
rh3() { printf '%s' "{\"source\":\"$1\",\"transcript_path\":\"/tmp/t.jsonl\"}" | CLAUDE_PROJECT_DIR="$RHREC3" bash "$HOOKS/rehidratar-hilo.sh"; }
rh3c="$(rh3 compact)"
printf '%s' "$rh3c" | jq -r '.systemMessage' 2>/dev/null | grep -q 'SIN hilo.*(/tmp/t.jsonl)' \
  && ok "rehidratar-hilo Rec3: compact sin hilo ni andamio → aviso VISIBLE de la pérdida, con la ruta del transcript" || bad "rehidratar-hilo Rec3: no avisó la pérdida o no dijo de qué transcript reconstruir; got: $rh3c"
is_silent "$(rh3 startup)" \
  && ok "rehidratar-hilo Rec3: startup (no compact) + sin hilo → silencio (arranque limpio, sin ruido)" || bad "rehidratar-hilo Rec3: startup sin hilo debió ser silencio"
# CONTRA LA FALLA: el aviso se emite solo si faltan LOS DOS
# artefactos. Con andamio presente la máquina YA cubrió la pérdida con evidencia, y avisar ahí sería
# alarmar por algo que no se perdió — justo el ruido que erosiona a un aviso hasta que se ignora.
printf '%s\n' '# Andamio mecánico' '- rama X · 3 commits' \
  > "$RHREC3/.claude/memory/hilo-mental-actual.andamio.md"   # sin hilo, pero CON andamio NO VACÍO
printf '%s' "$(rh3 compact)" | jq -e '.systemMessage' >/dev/null 2>&1 \
  && bad "rehidratar-hilo: con andamio presente NO debe avisar de pérdida (el andamio la cubre)" \
  || ok "rehidratar-hilo: sin hilo pero CON andamio → no avisa de pérdida (la máquina ya dejó la traza)"
rm -f "$RHREC3/.claude/memory/hilo-mental-actual.andamio.md"

rm -rf "$RHREC3"

# ── A7: FARO anti-truncado. El harness trunca la salida de los hooks de arranque a
#    ~2KB de preview; si el §SIGUIENTE del hilo no cae ahí (p. ej. porque el hilo abre con un árbol largo),
#    el modelo retoma a ciegas. El hook antepone un FARO (grito «HILO TRUNCADO» + §SIGUIENTE extraído)
#    cuando el bloque supera el umbral, y el chequeo final de no-vacío es O(n) (la expansión `${ctx//…}`
#    que vivía ahí era O(n²) y COLGABA el SessionStart con un hilo de ~40KB bajo /bin/bash 3.2).
RHFARO="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhfaro.XXXXXX")"
mkdir -p "$RHFARO/.claude/memory"
# `timeout` opcional: si alguien revierte el fix O(n), el test FALLA (output vacío) en vez de colgar el CI.
_fto=""; command -v timeout  >/dev/null 2>&1 && _fto="timeout 30"
command -v gtimeout >/dev/null 2>&1 && _fto="gtimeout 30"
rhf() { printf '%s' '{"source":"compact","session_id":"sF","transcript_path":"/dev/null"}' \
  | $_fto env CLAUDE_PROJECT_DIR="$RHFARO" bash "$HOOKS/rehidratar-hilo.sh"; }
# (1) hilo PEQUEÑO answer-first → SIN faro (cabe entero, no se trunca)
printf '# Hilo mental actual\n> Última actualización: 2026-10-12 · rama x\n\n## SIGUIENTE PASO\nSeguir con A8.\n' \
  > "$RHFARO/.claude/memory/hilo-mental-actual.md"
rhf_small="$(rhf | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
printf '%s' "$rhf_small" | grep -q 'HILO TRUNCADO' \
  && bad "rehidratar-hilo faro: hilo chico NO debe llevar faro" \
  || ok "rehidratar-hilo faro: hilo chico → sin faro (header normal)"
# (2) hilo GRANDE con el árbol ARRIBA y el §SIGUIENTE al final, fuera del preview → FARO con §SIGUIENTE
{ printf '# Hilo mental actual\n> Última actualización: 2026-10-12 · rama x\n\n## ARBOL\n'
  i=1; while [ "$i" -le 500 ]; do printf 'MARCA_RELLENO_ARBOL brain/hooks/x-%s.sh relleno para pasar el umbral del harness\n' "$i"; i=$((i+1)); done
  printf '\n## SIGUIENTE PASO\nMARCA_SIGUIENTE_FARO — seguir con A8.\n'
} > "$RHFARO/.claude/memory/hilo-mental-actual.md"
rhf_big="$(rhf | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
printf '%s' "$rhf_big" | grep -q 'HILO TRUNCADO' \
  && ok "rehidratar-hilo faro: hilo grande → antepone el faro 'HILO TRUNCADO'" \
  || bad "rehidratar-hilo faro: esperaba faro en hilo grande (¿colgó el chequeo O(n²)?)"
# PROPÓSITO (no plomería): el §SIGUIENTE extraído aparece ANTES del relleno del árbol — es todo el punto.
pos_sig="$(printf '%s' "$rhf_big" | grep -n 'MARCA_SIGUIENTE_FARO' | head -n1 | cut -d: -f1)"
pos_rel="$(printf '%s' "$rhf_big" | grep -n 'MARCA_RELLENO_ARBOL' | head -n1 | cut -d: -f1)"
{ [ -n "$pos_sig" ] && [ -n "$pos_rel" ] && [ "$pos_sig" -lt "$pos_rel" ]; } \
  && ok "rehidratar-hilo faro: el §SIGUIENTE lidera, ANTES del árbol (sobrevive el truncado a 2KB)" \
  || bad "rehidratar-hilo faro: el §SIGUIENTE no quedó antes del árbol (sig=$pos_sig rel=$pos_rel)"
# (2b) C2: hilo de ~11K — ENTRE el default (9000) y un umbral viejo más alto (13000). Con el default dispara
# el faro; un umbral de 13000 lo dejaría truncado SIN faro (el bug: el harness corta ~10K). ~130 líneas de
# relleno ≈ 11KB. Se asevera, además, que el ctx cae en la banda (9000,13000) para que el test siga
# discriminando si alguien vuelve a tocar el umbral.
{ printf '# Hilo mental actual\n> Última actualización: 2026-10-12 · rama x\n\n## SIGUIENTE PASO\nMARCA_11K — seguir con A8.\n\n## ARBOL\n'
  i=1; while [ "$i" -le 130 ]; do printf 'MARCA_RELLENO_ARBOL brain/hooks/x-%s.sh relleno para pasar el umbral del harness\n' "$i"; i=$((i+1)); done
} > "$RHFARO/.claude/memory/hilo-mental-actual.md"
rhf_11k="$(rhf | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null)"
rhf_11k_bytes=$(printf '%s' "$rhf_11k" | wc -c | tr -d ' ')
{ [ "$rhf_11k_bytes" -gt 9000 ] && [ "$rhf_11k_bytes" -lt 13000 ]; } \
  && ok "rehidratar-hilo faro: el hilo de prueba cae en la banda (9000,13000) B — discrimina el umbral ($rhf_11k_bytes B)" \
  || bad "rehidratar-hilo faro: el hilo de prueba quedó FUERA de (9000,13000) B ($rhf_11k_bytes B) — ajusta el relleno o el test deja de discriminar"
printf '%s' "$rhf_11k" | grep -q 'HILO TRUNCADO' \
  && ok "rehidratar-hilo faro: hilo ~11K → faro (default 9000, bajo el corte del harness ~10K)" \
  || bad "rehidratar-hilo faro: hilo ~11K NO disparó faro → default sigue en 13000, se trunca SIN faro entre 10K y 13K"
rm -rf "$RHFARO"

rm -rf "$RHGIT" "$RHROOT"

# ── (rh-watchdog) TOPE DE TIEMPO DURO: el hook NUNCA bloquea el SessionStart minutos, aunque una
#    operación FUTURA se vuelva lenta. El O(n²) del strip ya se arregló (ver faro arriba); este guard
#    ESTRUCTURAL mata CUALQUIER cuelgue tras REHIDRATAR_TIMEOUT_S. Se prueba sobre una COPIA del hook con
#    un `sleep 30` inyectado (simula un op lento imprevisto) + un tope chico: con watchdog muere en ~tope;
#    SIN watchdog correría el sleep completo. FALLA contra el código pre-watchdog (sin el tope el dur ≥ cota).
RHWD="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhwd.XXXXXX")"
mkdir -p "$RHWD/.claude/memory"
printf '# Hilo\n> Última actualización: 2026-10-12 · rama x\n\n## SIGUIENTE\nseguir\n' \
  > "$RHWD/.claude/memory/hilo-mental-actual.md"
# copia del hook con un `sleep 30` inyectado DESPUÉS de armar el watchdog (tras la línea ROOT=), para que
# el tope ya esté activo cuando llega la operación lenta simulada.
awk '/^ROOT=/ && !d {print; print "sleep 30  # INYECTADO por el test del watchdog"; d=1; next} {print}' \
  "$HOOKS/rehidratar-hilo.sh" > "$RHWD/hook.sh"
# guard externo por si el watchdog estuviera roto/ausente: no colgar el CI más de ~12s
_wto=""; command -v timeout  >/dev/null 2>&1 && _wto="timeout 12"
command -v gtimeout >/dev/null 2>&1 && _wto="gtimeout 12"
_wt0=$(date +%s)
printf '%s' '{"source":"compact","session_id":"sW","transcript_path":"/dev/null"}' \
  | $_wto env REHIDRATAR_TIMEOUT_S=2 CLAUDE_PROJECT_DIR="$RHWD" bash "$RHWD/hook.sh" >/dev/null 2>&1
_wt1=$(date +%s); dur_wd=$((_wt1 - _wt0))
[ "$dur_wd" -lt 6 ] \
  && ok "rehidratar-hilo watchdog: op lento inyectado (sleep 30) cortado por el tope (REHIDRATAR_TIMEOUT_S=2) en ${dur_wd}s" \
  || bad "rehidratar-hilo watchdog: NO acotó el tiempo (${dur_wd}s ≥ 6) — el hook podría colgar el SessionStart"
rm -rf "$RHWD"

# ── (rh-reconstruir) ORDEN de reconstruir-contexto en compact/resume + H11 (watchdog no retiene el stdio)
#    Diseño 2026-10-19 (diseno-reconstruir-contexto-post-compact.md): tras compact|resume el hook antepone,
#    como PRIMERA línea y DENTRO del preview de ~2 KB (por ENCIMA del faro), la orden de correr el skill
#    reconstruir-contexto; startup/clear quedan byte a byte como antes. H11 (revisión-7): el watchdog ya no
#    hereda el stdio → el EOF del stdout llega en <1s, no a los 8s del tope. Ambos deben FALLAR vs 52d2d8c.
RHRC="$(mktemp -d "${TMPDIR:-/tmp}/brain-rhrc.XXXXXX")"
mkdir -p "$RHRC/.claude/memory"
rhrc() { printf '%s' "{\"source\":\"$1\",\"session_id\":\"sRC\"}" | CLAUDE_PROJECT_DIR="$RHRC" bash "$HOOKS/rehidratar-hilo.sh" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null; }
# hilo GRANDE (dispara también el faro) → la orden debe LIDERAR, arriba del faro Y del árbol de relleno
{ printf '# Hilo mental actual\n> Última actualización: 2026-10-21 · rama x\n\n## SIGUIENTE PASO\nMARCA_SIG — seguir.\n\n## ARBOL\n'
  i=1; while [ "$i" -le 500 ]; do printf 'MARCA_RELLENO brain/hooks/x-%s.sh relleno para pasar el umbral\n' "$i"; i=$((i+1)); done
} > "$RHRC/.claude/memory/hilo-mental-actual.md"
for src in compact resume; do
  out="$(rhrc "$src")"
  first="$(printf '%s' "$out" | head -n1)"
  { printf '%s' "$first" | grep -q "PRIMER ACTO (tras $src.*reconstruir-contexto" && printf '%s' "$out" | grep -q 'HILO TRUNCADO'; } \
    && ok "rehidratar-hilo reconstruir: $src → la 1ª línea es la orden, antes del faro y del hilo (sobrevive el corte del preview)" \
    || bad "rehidratar-hilo reconstruir: $src → la 1ª línea NO es la orden, o el hilo grande no llevó faro; got: $first"
done
# startup NO lleva la orden (salida intacta) — el 🧵 header normal lidera
printf '%s' "$(rhrc startup)" | grep -q 'PRIMER ACTO' \
  && bad "rehidratar-hilo reconstruir: startup NO debe llevar la orden (debe quedar igual que antes)" \
  || ok "rehidratar-hilo reconstruir: startup → sin orden (salida intacta)"
# H11: el watchdog ya no retiene el stdout hasta el tope. Con un hilo real presente, el EOF del stdout debe
# llegar en <1s (viejo: ~8s = REHIDRATAR_TIMEOUT_S por defecto, porque el `sleep` heredaba el pipe de stdout).
printf '# Hilo\n> Última actualización: 2026-10-21 · rama x\n\n## SIGUIENTE\nseguir\n' > "$RHRC/.claude/memory/hilo-mental-actual.md"
if command -v python3 >/dev/null 2>&1; then
  eof_s="$(python3 - "$HOOKS/rehidratar-hilo.sh" "$RHRC" <<'PY'
import subprocess,time,json,os,sys
h,proj=sys.argv[1],sys.argv[2]
t=time.time(); p=subprocess.Popen(["bash",h],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=dict(os.environ,CLAUDE_PROJECT_DIR=proj))
p.stdin.write(json.dumps({"session_id":"x","hook_event_name":"SessionStart","source":"compact"}).encode()); p.stdin.close()
p.wait(); p.stdout.read(); p.stderr.read(); print(f"{time.time()-t:.2f}")
PY
)"
  awk -v e="$eof_s" 'BEGIN{exit !(e+0<1.0)}' \
    && ok "rehidratar-hilo H11: el EOF del stdout llega en ${eof_s}s (<1s — el watchdog no hereda el stdio)" \
    || bad "rehidratar-hilo H11: el EOF tardó ${eof_s}s (≥1s — el watchdog retiene el pipe hasta el tope)"
else
  echo "  SKIP: rehidratar-hilo H11 (sin python3 para medir el EOF sub-segundo)"
fi
rm -rf "$RHRC"

# ─────────────────────────────────────────────────────────────────────────────
echo ""
# ── (b8-mig) MIGRACIÓN B8: aviso-drift cablea el @import donde FALTA — un repo con conocimiento-propio pero
# SIN @import arrancaría SIN identidad. Idempotente, a CLAUDE.local.md (gitignored → en un repo COMPARTIDO no
# mete un @import per-usuario al CLAUDE.md del equipo).
B8M="$(mktemp -d "${TMPDIR:-/tmp}/brain-b8m.XXXXXX")"; mkdir -p "$B8M/home" "$B8M/clon/brain"
b8m_run() { printf '%s' '{"source":"startup"}' | HOME="$B8M/home" CLAUDE_BRAIN_DIR="$B8M/clon" CLAUDE_PROJECT_DIR="$1" bash "$HOOKS/aviso-drift-cerebro.sh" >/dev/null 2>&1; }
# caso 1: identidad SIN @import → lo cablea UNA vez a CLAUDE.local.md
R1="$B8M/r1"; mkdir -p "$R1/.claude/memory"; printf '# id\ncontenido\n' > "$R1/.claude/memory/conocimiento-propio.local.md"
b8m_run "$R1"
{ [ -f "$R1/CLAUDE.local.md" ] && grep -qF '@.claude/memory/conocimiento-propio.local.md' "$R1/CLAUDE.local.md"; } \
  && ok "b8-mig: repo con identidad y SIN @import → cablea el @import a CLAUDE.local.md" || bad "b8-mig: NO cableó el @import de identidad"
b8m_run "$R1"   # 2ª sesión: idempotente, sin duplicar
[ "$(grep -cF '@.claude/memory/conocimiento-propio.local.md' "$R1/CLAUDE.local.md" 2>/dev/null)" = 1 ] \
  && ok "b8-mig: idempotente — una 2ª sesión NO duplica el @import" || bad "b8-mig: duplicó el @import (no idempotente)"
# caso 2: identidad CON @import ya presente en CLAUDE.md → NO toca (no crea CLAUDE.local.md)
R2="$B8M/r2"; mkdir -p "$R2/.claude/memory"; printf '# id\n' > "$R2/.claude/memory/conocimiento-propio.local.md"
printf '@.claude/memory/conocimiento-propio.local.md\n' > "$R2/CLAUDE.md"
b8m_run "$R2"
[ ! -f "$R2/CLAUDE.local.md" ] && ok "b8-mig: @import ya presente en CLAUDE.md → NO cablea de más" || bad "b8-mig: cableó teniendo ya el @import"
# caso 3: SIN conocimiento-propio → NO crea nada
R3="$B8M/r3"; mkdir -p "$R3/.claude/memory"
b8m_run "$R3"
[ ! -f "$R3/CLAUDE.local.md" ] && ok "b8-mig: repo sin conocimiento-propio → NO crea CLAUDE.local.md" || bad "b8-mig: creó CLAUDE.local.md sin identidad"
# caso 4 (hueco claudio): repo GIT donde CLAUDE.local.md NO está ignorado → el hook lo agrega a
# .git/info/exclude ANTES de crearlo, así `git status` NO lo muestra (no se cuela a un commit).
R4="$B8M/r4"; mkdir -p "$R4/.claude/memory"; git -C "$R4" init -q >/dev/null 2>&1
printf '# id\n' > "$R4/.claude/memory/conocimiento-propio.local.md"
git -C "$R4" check-ignore -q CLAUDE.local.md 2>/dev/null && pre_ign=si || pre_ign=no   # control: ANTES NO está ignorado
b8m_run "$R4"
{ [ -f "$R4/CLAUDE.local.md" ] && [ "$pre_ign" = no ] && ! git -C "$R4" status --porcelain 2>/dev/null | grep -q 'CLAUDE.local.md'; } \
  && ok "b8-mig: creó CLAUDE.local.md en repo git sin la regla → lo excluyó (.git/info/exclude), git status NO lo muestra" \
  || bad "b8-mig: CLAUDE.local.md quedó visible en git status (se colaría a un commit); pre_ign=$pre_ign"
rm -rf "$B8M"

# ── install-brain --limpiar-repo: saca de UN repo la copia del cerebro (hooks, su cableado, sellos y skills) y deja lo
#    del proyecto. Sin --apply solo dice qué haría.
LRFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-lr.XXXXXX")"; LRR="$LRFIX/repo"; mkdir -p "$LRFIX/home" "$LRFIX/tmp"
lr() { HOME="$LRFIX/home" TMPDIR="$LRFIX/tmp" bash "$INSTALLER" --limpiar-repo "$@" 2>&1; }
lr_arbol() { (cd "$1" && find . -type f -exec cksum {} + | sort -k3); }
# un hook cableado como lo dejaba el sync por-repo: lr_cmd <nombre.sh>
lr_cmd() { printf '{"type":"command","command":"bash \\"$CLAUDE_PROJECT_DIR/.claude/hooks/%s\\"","timeout":10}' "$1"; }
lr_nombres() { jq -r '[.hooks[]?[]?.hooks[]?.command | scan("[^/\"\\s]+\\.sh")] | sort | join(" ")' "$1" 2>/dev/null; }
mkdir -p "$LRR/.claude/hooks" "$LRR/.claude/skills/mi-skill-proyecto" "$LRR/.claude/memory/.contexto-aviso.d"
for h in dod-verificar merge-develop-guard mi-hook-propio mi-merge-develop-guard; do echo "#$h" > "$LRR/.claude/hooks/$h.sh"; done   # retirado · otro del cerebro · propio · propio que termina igual que uno del cerebro
printf '{"hooks":{"Stop":[{"hooks":[%s,%s]}],"PreToolUse":[{"matcher":"Bash","hooks":[%s]},{"matcher":"Bash","hooks":[%s]}]},"permissions":{"allow":["Bash(ls:*)"]}}\n' \
  "$(lr_cmd dod-verificar.sh)" "$(lr_cmd mi-hook-propio.sh)" "$(lr_cmd merge-develop-guard.sh)" "$(lr_cmd mi-merge-develop-guard.sh)" > "$LRR/.claude/settings.json"
printf '{"hooks":{"Stop":[{"hooks":[%s,%s]}]},"env":{"MIO":"1"}}\n' "$(lr_cmd merge-develop-guard.sh)" "$(lr_cmd mi-hook-propio.sh)" > "$LRR/.claude/settings.local.json"   # el de cada quien, que no viaja por git
echo v1 > "$LRR/.claude/hooks/.brain-version"; echo v0 > "$LRR/.claude/.brain-version"
cp "$SCRIPT_DIR/hooks/dashboard_cerebro.template.md" "$LRR/.claude/hooks/"; echo '# del repo' > "$LRR/.claude/hooks/notas-del-repo.md"
cp -R "$SCRIPT_DIR/skills/cerrar-slice" "$SCRIPT_DIR/skills/checkpoint" "$SCRIPT_DIR/skills/reconstruir-contexto" "$LRR/.claude/skills/"
echo 'EDICION LOCAL' >> "$LRR/.claude/skills/checkpoint/SKILL.md"; echo '# propia' > "$LRR/.claude/skills/mi-skill-proyecto/SKILL.md"
LR_VIEJA=52d2d8ca   # commit con una versión anterior de reconstruir-contexto
git -C "$SCRIPT_DIR/.." show "$LR_VIEJA:brain/skills/reconstruir-contexto/SKILL.md" > "$LRFIX/vieja.md" 2>/dev/null
{ [ -s "$LRFIX/vieja.md" ] && ! cmp -s "$LRFIX/vieja.md" "$SCRIPT_DIR/skills/reconstruir-contexto/SKILL.md"; } && lr_historia=1 || lr_historia=0
[ "$lr_historia" = 1 ] && cp "$LRFIX/vieja.md" "$LRR/.claude/skills/reconstruir-contexto/SKILL.md"
echo 'BACKLOG proyecto' > "$LRR/.claude/memory/estado-proyecto.md"
for s in .contexto-aviso .contexto-aviso.d/s1 .cuota-fetch-forzado .ramas-huerfanas-estado; do echo sello > "$LRR/.claude/memory/$s"; done
cp -R "$LRR" "$LRFIX/antes"

lr_plan="$(lr "$LRR")"
{ printf '%s' "$lr_plan" | grep -q '\[hook\].*dod-verificar.sh' && printf '%s' "$lr_plan" | grep -q '\[skill cerebro\].*cerrar-slice' && [ "$(lr_arbol "$LRR")" = "$(lr_arbol "$LRFIX/antes")" ]; } \
  && ok "--limpiar-repo: sin --apply dice qué quitaría y no cambia ningún archivo" || bad "--limpiar-repo: el plan no listó lo que quitaría, o cambió el repo: $(diff <(lr_arbol "$LRFIX/antes") <(lr_arbol "$LRR") | head -5)"

lr_sal="$(lr "$LRR" --apply)"
[ "$(cd "$LRR/.claude/hooks" && ls -A | sort | tr '\n' ' ')" = "mi-hook-propio.sh mi-merge-develop-guard.sh notas-del-repo.md " ] \
  && ok "--limpiar-repo: de la carpeta de hooks saca los del cerebro y deja los del repo, aun con nombre parecido" || bad "--limpiar-repo: en hooks/ quedó: $(ls -A "$LRR/.claude/hooks" | tr '\n' ' ')"

{ [ "$(lr_nombres "$LRFIX/antes/.claude/settings.json")" = "dod-verificar.sh merge-develop-guard.sh mi-hook-propio.sh mi-merge-develop-guard.sh" ] \
  && [ "$(lr_nombres "$LRR/.claude/settings.json")" = "mi-hook-propio.sh mi-merge-develop-guard.sh" ] && [ "$(jq -c .permissions "$LRR/.claude/settings.json")" = '{"allow":["Bash(ls:*)"]}' ] \
  && [ "$(lr_nombres "$LRR/.claude/settings.local.json") $(jq -c .env "$LRR/.claude/settings.local.json")" = 'mi-hook-propio.sh {"MIO":"1"}' ]; } \
  && ok "--limpiar-repo: descablea los hooks del cerebro, también en settings.local.json; los del repo y lo demás siguen, aun en una entrada compartida" || bad "--limpiar-repo: dejó conectado un hook del cerebro o quitó algo del repo; quedaron: $(jq -c . "$LRR/.claude/settings.json" "$LRR/.claude/settings.local.json" 2>&1 | tr '\n' ' ')"

{ [ ! -e "$LRR/.claude/skills/cerrar-slice" ] && [ -f "$LRR/.claude/skills/mi-skill-proyecto/SKILL.md" ]; } \
  && ok "--limpiar-repo: saca la skill copiada del cerebro y deja la del proyecto" || bad "--limpiar-repo: dejó la copia de una skill del cerebro o borró la del proyecto; quedan: $(ls "$LRR/.claude/skills" | tr '\n' ' ')"

{ grep -q 'EDICION LOCAL' "$LRR/.claude/skills/checkpoint/SKILL.md" 2>/dev/null && printf '%s' "$lr_sal" | grep -q 'DIFIERE.*checkpoint'; } \
  && ok "--limpiar-repo: una skill del cerebro editada en el repo se queda, y lo dice" || bad "--limpiar-repo: borró una skill editada en el repo, o la dejó sin avisar"

if [ "$lr_historia" = 1 ]; then
  [ ! -e "$LRR/.claude/skills/reconstruir-contexto" ] \
    && ok "--limpiar-repo: una versión anterior de una skill del cerebro también es copia, y sale" || bad "--limpiar-repo: tomó por edición del repo una versión anterior del cerebro"
else
  echo "  SKIP --limpiar-repo: este clon no trae el commit $LR_VIEJA para el caso de una versión anterior"
fi

[ "$(cd "$LRR/.claude" && find memory .brain-version -type f 2>/dev/null)" = memory/estado-proyecto.md ] && grep -qx 'BACKLOG proyecto' "$LRR/.claude/memory/estado-proyecto.md" \
  && ok "--limpiar-repo: saca los sellos del cerebro y deja la memoria del proyecto" || bad "--limpiar-repo: dejó sellos o tocó la memoria; queda: $(cd "$LRR/.claude" && find memory .brain-version -type f 2>/dev/null | tr '\n' ' ')"

# todo lo que salió se puede recuperar: cada archivo que ya no está en el repo está igual en la carpeta que anunció
lr_resp="$(printf '%s\n' "$lr_sal" | sed -n 's/.*respaldo recuperable en: //p')"; lr_falta=""; lr_n=0
while IFS= read -r f; do
  cmp -s "$LRFIX/antes/$f" "$LRR/$f" && continue
  lr_n=$((lr_n+1)); find "${lr_resp:-/no-hay}" -type f -name "$(basename "$f")*" -exec cmp -s "$LRFIX/antes/$f" {} \; -print 2>/dev/null | grep -q . || lr_falta="$lr_falta $f"
done < <(cd "$LRFIX/antes" && find . -type f)
{ [ "$lr_n" -ge 10 ] && [ -z "$lr_falta" ]; } \
  && ok "--limpiar-repo: todo lo que quitó o cambió está igual en el respaldo que anuncia" || bad "--limpiar-repo: de $lr_n archivos quitados, el respaldo ($lr_resp) no tiene:$lr_falta"

# lr_intacto <qué debe decir>: con --apply sale con error, dice por qué y el repo queda idéntico; si no, imprime qué pasó
lr_intacto() { local rc sal; cp -R "$LRR" "$LRFIX/previo"
  sal="$(HOME="$LRFIX/home" TMPDIR="${LR_TMP:-$LRFIX/tmp}" PATH="${LR_BIN:+$LR_BIN:}$PATH" bash "$INSTALLER" --limpiar-repo "$LRR" --apply 2>&1)"; rc=$?
  { [ $rc -ne 0 ] && printf '%s' "$sal" | grep -q "ERROR.*$1" && [ "$(lr_arbol "$LRR")" = "$(lr_arbol "$LRFIX/previo")" ]; } \
    || echo "[rc=$rc; hooks que quedan: $(ls "$LRR/.claude/hooks" | tr '\n' ' '); dijo: $(printf '%s' "$sal" | tail -1 | cut -c1-120)]"
  rm -rf "$LRFIX/previo" "$LRR"; cp -R "$LRFIX/antes" "$LRR"; }
rm -rf "$LRR"; cp -R "$LRFIX/antes" "$LRR"; mkdir -p "$LRFIX/cp-lleno" "$LRFIX/jq-roto"
printf '#!/bin/sh\necho "cp: No space left on device" >&2; exit 1\n' > "$LRFIX/cp-lleno/cp"; printf '#!/bin/sh\nexit 126\n' > "$LRFIX/jq-roto/jq"; chmod +x "$LRFIX"/*-lleno/cp "$LRFIX/jq-roto/jq"

lr_mal="$(LR_TMP="$LRFIX/no-existe" lr_intacto respaldo)$(LR_BIN="$LRFIX/cp-lleno" lr_intacto 'respaldar')"
[ -z "$lr_mal" ] && ok "--limpiar-repo: si no puede respaldar (sin carpeta temporal o con el disco lleno), no quita nada y lo dice" || bad "--limpiar-repo: sin respaldo siguió adelante: $lr_mal"

# settings.json que no se puede editar: quitar los hooks lo dejaría llamando a archivos que ya no existen
lr_mal="$(echo ',' >> "$LRR/.claude/settings.json"; lr_intacto 'settings.json es JSON inválido')$(echo ',' >> "$LRR/.claude/settings.local.json"; lr_intacto 'settings.local.json es JSON inválido')$(LR_BIN="$LRFIX/jq-roto" lr_intacto 'settings.json cita.*un jq que corra')"
[ -z "$lr_mal" ] && ok "--limpiar-repo: si no puede editar settings.json o settings.local.json (roto, o sin un jq que corra), no quita nada y dice cuál y por qué" || bad "--limpiar-repo: sin poder descablear siguió adelante: $lr_mal"

# corrido desde el home, `.claude/` es el cerebro instalado de la máquina, no la copia de un repo
cp -R "$LRFIX/antes/.claude" "$LRFIX/home/.claude"
lr_sal="$(cd "$LRFIX/home" && lr --apply)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$lr_sal" | grep -q 'ERROR.*instalación global' && [ "$(lr_arbol "$LRFIX/home/.claude")" = "$(lr_arbol "$LRFIX/antes/.claude")" ]; } \
  && ok "--limpiar-repo: desde el home se niega y no toca el cerebro instalado" || bad "--limpiar-repo: tomó el cerebro instalado por la copia de un repo, o no dijo por qué se negaba (rc=$rc); hooks que quedan: $(ls "$LRFIX/home/.claude/hooks" | tr '\n' ' ')"
rm -rf "$LRFIX"

# ── (b5d3) drift_skills_global: drift de la copia GLOBAL de skills (~/.claude/skills) vs la fuente — el
# equivalente AUTOMÁTICO del doctor verificar-cerebro; antídoto EXACTO al síntoma (~/.claude/skills/to-do
# editado a mano, drifteado, sin detección). Se prueba la función de la lib directamente + vía aviso-drift.
SKGFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-skg.XXXXXX")"
SKGHOME="$SKGFIX/home"; SKGBR="$SKGFIX/brain"
mkdir -p "$SKGHOME/.claude/skills/to-do" "$SKGBR/brain/skills/to-do"
printf 'to-do global\n' > "$SKGBR/brain/skills/MANIFEST"
skg() { ( HOME="$SKGHOME" CLAUDE_BRAIN_DIR="$SKGBR"; . "$HOOKS/drift-cerebro-comun.sh"; drift_skills_global ); }
# (1) instalada EDITADA EN VIVO (más nueva y distinta) → warn "EDITADOS EN VIVO"
printf 'FUENTE\n' > "$SKGBR/brain/skills/to-do/SKILL.md"; touch -t 202401010000 "$SKGBR/brain/skills/to-do/SKILL.md"
printf 'EDIT MANO\n' > "$SKGHOME/.claude/skills/to-do/SKILL.md"; touch -t 202601010000 "$SKGHOME/.claude/skills/to-do/SKILL.md"
printf '%s' "$(skg)" | grep -q 'EDITADOS EN VIVO' \
  && ok "drift-skills-global: copia instalada editada en vivo → warn 'EDITADOS EN VIVO' (portar a la fuente)" || bad "drift-skills-global: no detectó el edit-en-vivo"
# (2) LIMPIA (idénticas) → silencio
cp "$SKGBR/brain/skills/to-do/SKILL.md" "$SKGHOME/.claude/skills/to-do/SKILL.md"; touch -r "$SKGBR/brain/skills/to-do/SKILL.md" "$SKGHOME/.claude/skills/to-do/SKILL.md"
is_silent "$(skg)" && ok "drift-skills-global: copia global == fuente → silencio (sin FP)" || bad "drift-skills-global: warned con copia limpia"
# (3) PRECISIÓN: una skill puramente LOCAL en ~/.claude/skills (sin contraparte fuente) NUNCA se marca
mkdir -p "$SKGHOME/.claude/skills/local-only"; printf 'x\n' > "$SKGHOME/.claude/skills/local-only/SKILL.md"
is_silent "$(skg)" && ok "drift-skills-global: skill local-only (sin fuente) ignorada (cero FP)" || bad "drift-skills-global: marcó una skill local-only"
# (4) fail-open: sin manifiesto de skills en la fuente → silencio (no sé qué es del brain)
rm -f "$SKGBR/brain/skills/MANIFEST"
is_silent "$(skg)" && ok "drift-skills-global: sin SKILLS-MANIFEST → fail-open (silencio)" || bad "drift-skills-global: habló sin manifiesto"
rm -rf "$SKGFIX"

# ── (b5d3b) drift_hooks_global: gemelo de drift_skills_global pero para ~/.claude/hooks vs brain/hooks.
# Antídoto al síntoma real "un guard/lib GLOBAL editado a mano drifteó y nada lo detecta" (el 'global
# congelado con FPs vivos'). Vigila TODO {global} que install COPIA (hooks + libs + scripts), NO solo
# kind=hook. Antes NO tenía NI UN test (su gemelo skills sí) → una regresión lo dejaría mudo.
HKGFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-hkg.XXXXXX")"
HKGHOME="$HKGFIX/home"; HKGBR="$HKGFIX/brain"
mkdir -p "$HKGHOME/.claude/hooks" "$HKGBR/brain/hooks"
# MANIFEST de hooks (3 cols): un {global,hook} + una {global,lib} + un {retirado,hook} (este NO debe vigilarse)
printf '%s\n' 'no-bypass-deploy global hook' 'analizar-comando-git global lib' 'dod-verificar retirado hook' > "$HKGBR/brain/hooks/MANIFEST"
hkg() { ( HOME="$HKGHOME" CLAUDE_BRAIN_DIR="$HKGBR"; . "$HOOKS/drift-cerebro-comun.sh"; drift_hooks_global ); }
# (1) copia instalada EDITADA EN VIVO (más nueva y distinta) → warn "EDITADOS EN VIVO"
printf 'FUENTE\n' > "$HKGBR/brain/hooks/no-bypass-deploy.sh"; touch -t 202401010000 "$HKGBR/brain/hooks/no-bypass-deploy.sh"
printf 'EDIT MANO\n' > "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"; touch -t 202601010000 "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"
printf '%s' "$(hkg)" | grep -q 'EDITADOS EN VIVO' \
  && ok "drift-hooks-global: copia instalada editada en vivo → warn 'EDITADOS EN VIVO' (portar a la fuente)" || bad "drift-hooks-global: no detectó el edit-en-vivo"
# (2) LIMPIA (idénticas) → silencio
cp "$HKGBR/brain/hooks/no-bypass-deploy.sh" "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"; touch -r "$HKGBR/brain/hooks/no-bypass-deploy.sh" "$HKGHOME/.claude/hooks/no-bypass-deploy.sh"
is_silent "$(hkg)" && ok "drift-hooks-global: copia global == fuente → silencio (sin FP)" || bad "drift-hooks-global: warned con copia limpia"
# (3) también vigila una LIB {global,lib} copiada al global, NO solo kind=hook (la lógica git compartida driftada
#     es justo el drift silencioso a cazar): edítala en vivo → warn
printf 'LIB FUENTE\n' > "$HKGBR/brain/hooks/analizar-comando-git.sh"; touch -t 202401010000 "$HKGBR/brain/hooks/analizar-comando-git.sh"
printf 'LIB EDIT\n' > "$HKGHOME/.claude/hooks/analizar-comando-git.sh"; touch -t 202601010000 "$HKGHOME/.claude/hooks/analizar-comando-git.sh"
printf '%s' "$(hkg)" | grep -q 'EDITADOS EN VIVO' \
  && ok "drift-hooks-global: vigila también las LIBS {global,lib}, no solo kind=hook" || bad "drift-hooks-global: no vigiló una lib driftada"
cp "$HKGBR/brain/hooks/analizar-comando-git.sh" "$HKGHOME/.claude/hooks/analizar-comando-git.sh"; touch -r "$HKGBR/brain/hooks/analizar-comando-git.sh" "$HKGHOME/.claude/hooks/analizar-comando-git.sh"
# (4) un hook RETIRADO (dod-verificar) en el global NO lo vigila esta función (no es {global}) → silencio
printf 'RET SRC\n' > "$HKGBR/brain/hooks/dod-verificar.sh"
printf 'RET INST DISTINTO\n' > "$HKGHOME/.claude/hooks/dod-verificar.sh"
is_silent "$(hkg)" && ok "drift-hooks-global: un retirado distinto en el global NO se marca (correcto: no es {global})" || bad "drift-hooks-global: marcó un retirado"
# (5) fail-open: sin HOOKS-MANIFEST → silencio
rm -f "$HKGBR/brain/hooks/MANIFEST"
is_silent "$(hkg)" && ok "drift-hooks-global: sin HOOKS-MANIFEST → fail-open (silencio)" || bad "drift-hooks-global: habló sin manifiesto"
rm -rf "$HKGFIX"

# ── (b5d3c) drift_norms_global: gemelo de drift_hooks_global/drift_skills_global pero para el bloque de
# NORMAS de ~/.claude/CLAUDE.md vs brain/norms/global-claude-md.md. install-brain §(e) SÍ refresca el bloque
# en cada re-corrida, pero nada avisaba que hacía falta re-correrlo — un CLAUDE.md real podía seguir citando
# `recordar-dashboard`, ya retirado, como "un hook te lo recuerda". drift_norms_global es ese aviso.
NMGFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-nmg.XXXXXX")"
NMGHOME="$NMGFIX/home"; NMGBR="$NMGFIX/brain"
mkdir -p "$NMGHOME/.claude" "$NMGBR/brain/norms"
nmg() { ( HOME="$NMGHOME" CLAUDE_BRAIN_DIR="$NMGBR"; . "$HOOKS/drift-cerebro-comun.sh"; drift_norms_global ); }
# (1) sin CLAUDE.md global (bootstrap aún no corrió) → fail-open, silencio (NO es "desactualizado")
# NOTA de fixture: la fuente REAL (brain/norms/global-claude-md.md) empieza EXACTO en su línea 1 con
# "<!-- BEGIN cortex" (sin preámbulo) — install-brain copia el archivo COMPLETO entre marcadores, así que
# "instalado == fuente" solo tiene sentido comparando esa MISMA forma; un preámbulo antes del BEGIN en la
# fuente sintética rompería la comparación por una razón AJENA al drift real (nunca ocurre en la fuente
# real). Se replica esa forma aquí a propósito.
printf '%s\n' '<!-- BEGIN cortex (normas globales) -->' 'regla A' '<!-- END cortex -->' > "$NMGBR/brain/norms/global-claude-md.md"
is_silent "$(nmg)" && ok "drift-norms-global: sin ~/.claude/CLAUDE.md instalado → fail-open (silencio, no 'desactualizado')" || bad "drift-norms-global: habló sin CLAUDE.md instalado"
# (2) instalado BYTE-IDÉNTICO a la fuente (mismo bloque + sección personal fuera) → silencio (sin FP)
{ cat "$NMGBR/brain/norms/global-claude-md.md"; printf '\n# Mi sección personal\nnotas mías\n'; } > "$NMGHOME/.claude/CLAUDE.md"
is_silent "$(nmg)" && ok "drift-norms-global: bloque instalado == fuente (sección personal fuera, intacta) → silencio (sin FP)" || bad "drift-norms-global: warned con el bloque limpio"
# (3) la fuente CAMBIÓ (norma nueva/corregida) y el bloque instalado quedó ATRÁS → warn con remedio
printf '%s\n' '<!-- BEGIN cortex (normas globales) -->' 'regla A corregida' 'regla B nueva' '<!-- END cortex -->' > "$NMGBR/brain/norms/global-claude-md.md"
nmgout="$(nmg)"
printf '%s' "$nmgout" | grep -q 'DRIFT DE NORMAS' \
  && ok "drift-norms-global: fuente cambió → CAZA el drift del bloque instalado" || bad "drift-norms-global: no detectó que la fuente cambió"
# (5) fail-open: sin fuente (brain/norms/global-claude-md.md ausente) → silencio
rm -f "$NMGBR/brain/norms/global-claude-md.md"
is_silent "$(nmg)" && ok "drift-norms-global: sin fuente → fail-open (silencio)" || bad "drift-norms-global: habló sin fuente"
rm -rf "$NMGFIX"

# ── (b5d) sembrar-mini-develop: cada quien crea su rama personal de integración desde develop, y en GitLab queda protegida.
#    El remoto es un GitLab propio, por ssh con puerto y sin "gitlab" en el nombre; detrás hay un repo local. glab es falso: tiene sesión
#    solo en ese host, anota lo que se le pide y a qué servidor, y contesta según GL, con lo que imprimió glab 1.103.0 ante un servidor que responde 201 (ok), 409 (ya),
#    403 (permiso) o corta la conexión (corte).
SMFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-sm.XXXXXX")"; SMREPO="$SMFIX/clon"; mkdir -p "$SMFIX/bin" "$SMFIX/gitlab"
cat > "$SMFIX/bin/glab" <<SMGL
#!/bin/sh
case "\$*" in "config get token --host foro.empresa.mx") echo tok; exit ;; config*) exit ;; esac
echo "\$*" >> "$SMFIX/glab.log"; echo "\$GITLAB_HOST" > "$SMFIX/servidor"
case "\${GL:-ok}" in
  ok) echo '{"id": 1, "name": "DevelopAna"}';;
  ya) echo '{"message": "Protected branch DevelopAna already exists"}'; echo 'glab: Protected branch DevelopAna already exists (HTTP 409)' >&2; exit 1;;
  permiso) echo '{"message": "403 Forbidden"}'; echo 'glab: 403 Forbidden (HTTP 403)' >&2; exit 1;;
  corte) echo '  Post "http://gitlab.com/api/v4/projects/7/protected_branches": EOF.' >&2; exit 1;;
esac
SMGL
printf '#!/bin/bash\neval "$(printf %%s "${@: -1}" | sed "s#\x27/#\x27%s/gitlab/#")"\n' "$SMFIX" > "$SMFIX/bin/ssh-local"; chmod +x "$SMFIX/bin/"*; export GIT_SSH_COMMAND="$SMFIX/bin/ssh-local" GIT_SSH_VARIANT=ssh
sm() { : > "$SMFIX/glab.log"; (cd "$SMREPO" && PATH="$SMFIX/bin:$PATH" bash "$SCRIPT_DIR/sembrar-mini-develop.sh" "$@" 2>&1); }
smg() { git -C "$SMREPO" "$@"; }
sm_remoto() { git -C "$SMFIX/gitlab/remoto.git" for-each-ref --format='%(refname:short) %(objectname)' "refs/heads/$1"; }
git init -q --bare "$SMFIX/gitlab/remoto.git"; git clone -q ssh://git@foro.empresa.mx:2222/remoto.git "$SMREPO" 2>/dev/null
smg config user.email t@t; smg config user.name 'ana torres'; echo base > "$SMREPO/a.txt"; smg add a.txt; smg commit -qm base
smg branch -M trabajo; smg push -q origin trabajo

smout="$(sm)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$smout" | grep -q 'origin/develop' && [ -z "$(sm_remoto 'Develop*')" ]; } \
  && ok "sembrar-mini: en un repo sin develop no crea nada y dice qué falta" || bad "sembrar-mini: sin develop siguió adelante (rc=$rc); remoto: $(sm_remoto '*' | tr '\n' ' ')"

# la persona va adelante de develop, con un commit a medias y cambios sin guardar
smg push -q origin trabajo:develop; sm_dev="$(smg rev-parse trabajo)"; echo medias > "$SMREPO/b.txt"; smg add b.txt; smg commit -qm 'a medias'; echo 'sin guardar' >> "$SMREPO/a.txt"
smout="$(sm)"; rc=$?
{ [ $rc -eq 0 ] && [ "$(sm_remoto DevelopAnatorres | cut -d' ' -f2)" = "$sm_dev" ]; } \
  && ok "sembrar-mini: crea en el remoto la rama con el nombre de la persona, en el punto de develop y sin lo que tiene a medias" || bad "sembrar-mini: no creó DevelopAnatorres en develop (rc=$rc); remoto: $(sm_remoto '*' | tr '\n' ' '); dijo: $smout"

{ [ "$(smg rev-parse --abbrev-ref HEAD)" = trabajo ] && grep -q 'sin guardar' "$SMREPO/a.txt" && [ -n "$(sm_remoto DevelopAnatorres)" ]; } \
  && ok "sembrar-mini: la persona sigue en su rama y con sus cambios sin guardar" || bad "sembrar-mini: movió a la persona de rama o tocó sus cambios; está en $(smg rev-parse --abbrev-ref HEAD)"

{ grep -q 'protected_branches.*POST' "$SMFIX/glab.log" && [ "$(cat "$SMFIX/servidor")" = foro.empresa.mx ] && [ "$(tr ' ' '\n' < "$SMFIX/glab.log" | grep '=' | sort | tr '\n' ' ')" = "allow_force_push=true merge_access_level=30 name=DevelopAnatorres push_access_level=30 " ]; } \
  && ok "sembrar-mini: pide a GitLab proteger esa rama, con push y merge para desarrolladores" || bad "sembrar-mini: a GitLab le pidió: $(cat "$SMFIX/glab.log") (servidor: $(cat "$SMFIX/servidor"))"

# la mini ya tiene trabajo propio: volver a sembrar no la regresa a develop
smg commit -qam avance; smg push -q origin trabajo:DevelopAnatorres; sm_antes="$(sm_remoto '*')"
smout="$(sm)"; rc=$?
{ [ $rc -eq 0 ] && [ "$(sm_remoto '*')" = "$sm_antes" ] && [ "$(sm_remoto DevelopAnatorres | cut -d' ' -f2)" != "$(sm_remoto develop | cut -d' ' -f2)" ]; } \
  && ok "sembrar-mini: correrlo otra vez no toca el trabajo que ya tiene la mini" || bad "sembrar-mini: la segunda corrida cambió el remoto (rc=$rc): $(sm_remoto '*' | tr '\n' ' ')"

# develop, main y master no son la mini de nadie: aceptarlas abriría esa rama al push directo y forzado
sm_mal=""; for b in develop main master; do sm "$b" >/dev/null; rc=$?
  { [ $rc -ne 0 ] && [ ! -s "$SMFIX/glab.log" ] && [ "$(sm_remoto '*')" = "$sm_antes" ]; } || sm_mal="$sm_mal [$b: rc=$rc; a GitLab: $(cat "$SMFIX/glab.log")]"; done
[ -z "$sm_mal" ] && ok "sembrar-mini: no acepta develop, main ni master, y no les cambia la protección" || bad "sembrar-mini: tomó una rama base por mini:$sm_mal"

# lo que se le dice a la persona sobre la protección es lo que pasó
sm_mal=""; for c in "ok|PROTEGIDA" "ya|ya estaba protegida" "permiso|no pude protegerla" "corte|no pude protegerla"; do smout="$(GL="${c%%|*}" sm)"
  { printf '%s' "$smout" | grep -q "${c#*|}" && [ "$(printf '%s\n' "$smout" | grep -cE 'PROTEGIDA|ya estaba protegida|no pude protegerla')" = 1 ]; } || sm_mal="$sm_mal [${c%%|*}: $(printf '%s' "$smout" | tail -1 | cut -c1-90)]"; done
[ -z "$sm_mal" ] && ok "sembrar-mini: dice que la rama quedó protegida solo si es cierto" || bad "sembrar-mini: dio por protegida una rama que no lo está, o al revés:$sm_mal"

# en un servidor donde glab no tiene sesión no se adivina: la mini se crea, y se dice que falta protegerla
smg remote set-url origin ssh://git@otro.empresa.mx:2222/remoto.git; smout="$(sm DevelopBeto)"; rc=$?
{ [ $rc -eq 0 ] && [ -n "$(sm_remoto DevelopBeto)" ] && [ ! -s "$SMFIX/glab.log" ] && printf '%s' "$smout" | grep -q "protege 'DevelopBeto' a mano" && ! printf '%s' "$smout" | grep -q PROTEGIDA; } \
  && ok "sembrar-mini: en un foro que nadie reconoce crea la mini, no le pide nada a glab y dice que falta protegerla" || bad "sembrar-mini: en un foro desconocido adivinó, o calló que la mini quedó sin proteger (rc=$rc); a GitLab: $(cat "$SMFIX/glab.log"); dijo: $smout"
unset GIT_SSH_COMMAND GIT_SSH_VARIANT; rm -rf "$SMFIX"
