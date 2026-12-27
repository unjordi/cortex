# ─────────────────────────────────────────────────────────────────────────────
# ─────────────────────────────────────────────────────────────────────────────
echo "== (g5) verificar-firma-canonica: DETECTOR de la firma-árbol canónica en un cerebro instanciado =="
VFC="$SCRIPT_DIR/verificar-firma-canonica.sh"   # lo EJERCITAN los casos de abajo; su sintaxis cae ahí si rompe

# Helper: monta un cerebro instanciado de mentira en un dir temporal.
mk_good_brain() { # <root>
  local R="$1"; mkdir -p "$R/.claude/memory"
  cat > "$R/CLAUDE.md" <<'EOF'
# ⚡ Proyecto Demo — app de prueba
🎯 Eres el claude que mantiene Demo.
🧠 ANTES de construir: LEE los skills + estado-proyecto.md (MEMORY.md auto-carga vía @import).
## 📁 Dónde va cada cosa
```
📄 CLAUDE.md ─ LA firma
│   ├─ 🖋️ LA FIRMA — índice de MEMORY.md
│   └─ 🛡️ Reglas duras
▼ 📄 MEMORY.md
```
## 🛡️ Reglas duras
- 📄 Doc = realidad.
@.claude/memory/MEMORY.md
EOF
  cat > "$R/.claude/memory/MEMORY.md" <<'EOF'
# Memoria del proyecto Demo
## 🧭 Núcleo
- [Estado del proyecto](estado-proyecto.md) — el hub vivo.
- [Bitácora](bitacora.md) — journal.
## 🗄️ dom- · dominio
- [dom-modelo](dom-modelo.md) — agregados.
## 🛠️ dev- · desarrollo
- [dev-correr-en-local](dev-correr-en-local.md) — cómo correrlo.
EOF
  : > "$R/.claude/memory/estado-proyecto.md"
  : > "$R/.claude/memory/bitacora.md"
  : > "$R/.claude/memory/dom-modelo.md"
  : > "$R/.claude/memory/dev-correr-en-local.md"
}

# (1) cerebro CANÓNICO → 0 fail, exit 0; con los archivos de NÚCLEO que el propio cerebro genera (andamio/overflow del hilo, grants) → siguen en 0 fail
NB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-nucleo.XXXXXX")"
mk_good_brain "$NB"
for n in hilo-mental-actual.andamio hilo-mental-actual-overflow autorizaciones-vigentes; do
  : > "$NB/.claude/memory/$n.md"; printf -- '- [%s](%s.md) — núcleo.\n' "$n" "$n" >> "$NB/.claude/memory/MEMORY.md"
done
OUT="$(bash "$VFC" "$NB" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'FIRMA-CANONICA: 0 fail'; } \
  && ok "g5: andamio/overflow del hilo + autorizaciones-vigentes cuentan como núcleo" \
  || bad "g5: núcleo generado marcado como sin prefijo (rc=$RC): $(printf '%s' "$OUT" | grep -E 'FAIL|FIRMA-CANONICA')"

# (2) cada desviación, sola sobre un cerebro sano, sale con SU hallazgo y su severidad. El renglón que se exige
#     trae la causa: "🖋️ LA FIRMA" o el nombre del archivo salen también cuando la sección o la memoria están bien.
g5_caso() {  # <nombre> <rc esperado> <regex del hallazgo> <shell que rompe, parado en el cerebro>
  local _r _o _c; _r="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-caso.XXXXXX")"; mk_good_brain "$_r"
  ( cd "$_r" && eval "$4" ) || { r="$r [$1: no se montó]"; rm -rf "$_r"; return; }
  _o="$(bash "$VFC" "$_r" 2>&1)"; _c=$?
  { [ "$_c" -eq "$2" ] && printf '%s' "$_o" | grep -qE "$3" && printf '%s' "$_o" | grep -qE 'FIRMA-CANONICA: (1 fail · 0 warn|0 fail · 1 warn)'; } \
    || r="$r [$1: rc=$_c $(printf '%s' "$_o" | grep 'FIRMA-CANONICA')]"
  rm -rf "$_r"; }
quita() { grep -v -- "$1" "$2" > "$2.n"; [ "$(wc -l < "$2.n")" -lt "$(wc -l < "$2")" ] && mv "$2.n" "$2"; }
r=""; M=.claude/memory
g5_caso 'sin CLAUDE.md' 1 'FAIL: no hay CLAUDE.md' 'rm CLAUDE.md'
g5_caso 'sin misión' 1 'FAIL: .*sin la sección.*Misión' "quita 🎯 CLAUDE.md"
g5_caso 'sin antes de construir' 1 'FAIL: .*sin la sección.*Antes de construir' "quita 🧠 CLAUDE.md"
g5_caso 'sin dónde va' 1 'FAIL: .*sin la sección.*Dónde va' "quita 'Dónde va cada cosa' CLAUDE.md"
g5_caso 'sin la firma' 1 'FAIL: .*sin la sección.*LA FIRMA' "quita 🖋️ CLAUDE.md"
g5_caso 'sin reglas duras' 1 'FAIL: .*sin la sección.*Reglas duras' "quita 🛡️ CLAUDE.md"
g5_caso 'sin @import' 1 'FAIL: .*sin el @import' "quita '^@' CLAUDE.md"
g5_caso 'árbol sin fence' 0 'WARN: .*sin ningún bloque cercado' "quita '^\`\`\`' CLAUDE.md"
[ -z "$r" ] && ok "g5: cada pieza que falta en CLAUDE.md sale con su hallazgo" || bad "g5: no señaló lo que falta en CLAUDE.md:$r"
r=""
g5_caso 'sin MEMORY.md' 1 'FAIL: no hay .claude/memory/MEMORY.md' 'rm $M/MEMORY.md'
g5_caso 'índice plano' 0 'WARN: MEMORY.md no parece agrupar' 'rm $M/dev-*; quita dev- $M/MEMORY.md'
g5_caso 'memoria sin prefijo' 1 'FAIL: memoria SIN prefijo.*notas-sueltas' ': > $M/notas-sueltas.md; echo "[n](notas-sueltas.md)" >> $M/MEMORY.md'
g5_caso 'enlace roto' 1 'FAIL: enlace roto.*dom-inexistente' 'echo "[f](dom-inexistente.md)" >> $M/MEMORY.md'
g5_caso 'wikilink roto' 1 'FAIL: wikilink roto.*dom-fantasma' 'echo "[[dom-fantasma|x]]" >> $M/MEMORY.md'
[ -z "$r" ] && ok "g5: índice ausente o plano, memoria sin prefijo y enlaces rotos salen con su hallazgo" || bad "g5: no señaló una desviación de MEMORY.md:$r"
r=""
g5_caso 'en CLAUDE.md' 0 "WARN: hook RETIRADO 'precompact-volcar-estado'.*CLAUDE.md" 'echo "El hook precompact-volcar-estado vuelca el estado." >> CLAUDE.md'
g5_caso 'en MEMORY.md, otro del MANIFEST' 0 "WARN: hook RETIRADO 'dod-verificar'.*MEMORY.md" 'echo "dod-verificar revisa el cierre." >> $M/MEMORY.md'
[ -z "$r" ] && ok "g5: un hook retirado nombrado como vivo sale como WARN" || bad "g5: no señaló un hook retirado en la prosa:$r"

# (3) memoria real NO indexada → fail (invariante 1:1)
NI="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-noidx.XXXXXX")"
mk_good_brain "$NI"
: > "$NI/.claude/memory/dom-huerfana.md"   # existe pero NO está en MEMORY.md
OUT="$(bash "$VFC" "$NI" 2>&1)"; RC=$?
{ [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q 'NO indexada.*dom-huerfana'; } \
  && ok "g5: caza memoria real no-indexada (rompe 1:1)" || bad "g5: no cazó la memoria huérfana no-indexada"
# *.local.md NO se exige indexar ni prefijar (personal/sensible)
GL="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-local.XXXXXX")"
mk_good_brain "$GL"
: > "$GL/.claude/memory/secretos.local.md"
OUT="$(bash "$VFC" "$GL" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && ! printf '%s' "$OUT" | grep -q 'secretos.local.md'; } \
  && ok "g5: *.local.md se ignora (no exige prefijo ni índice)" || bad "g5: flaggeó un *.local.md (no debería)"

# (4) --strict convierte WARN (drift) en exit 1
WB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-strict.XXXXXX")"
mk_good_brain "$WB"
printf '\n> El hook precompact-volcar-estado ya no existe.\n> dod-verificar se RETIRÓ (nota legítima: no cuenta).\n' >> "$WB/.claude/memory/MEMORY.md"
OUT="$(bash "$VFC" "$WB" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q '1 warn'; } \
  && ok "g5: WARN solo (sin --strict) → exit 0, y una nota de retiro no es drift" || bad "g5: un WARN sin --strict no debía fallar (rc=$RC)"
bash "$VFC" "$WB" --strict >/dev/null 2>&1; RC=$?
[ "$RC" -eq 1 ] && ok "g5: --strict trata el WARN como falla (exit 1) — modo GATE" || bad "g5: --strict no falló con WARN (rc=$RC)"

# (5) el META-repo cortex se SALTA (su firma vive en README, no en CLAUDE.md-firma)
MB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-meta.XXXXXX")"
mkdir -p "$MB/brain/hooks" "$MB/docs/flowcharts"
: > "$MB/brain/hooks/MANIFEST"; : > "$MB/docs/flowcharts/verificar-arbol-sync.sh"
OUT="$(bash "$VFC" "$MB" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'n/a (meta-repo)'; } \
  && ok "g5: el meta-repo cortex se salta (n/a), no se autoflagea" || bad "g5: no detectó el meta-repo (rc=$RC)"

# (6) el índice puede enlazar fuera de memory/; el hilo con sus derivados y lo que el repo ignora no se exigen…
IB="$(mktemp -d "${TMPDIR:-/tmp}/brain-g5-ignora.XXXXXX")"
mk_good_brain "$IB"; git -C "$IB" init -q
mkdir -p "$IB/.claude/projects"; : > "$IB/.claude/projects/README.md"
printf -- '- [proyectos](../projects/README.md) — índice. Ver [[dom-modelo|el modelo]] y [[dom-modelo#raíz]].\n' >> "$IB/.claude/memory/MEMORY.md"
printf '.claude/memory/borrador*\n' > "$IB/.gitignore"
for n in hilo-mental-actual.andamio hilo-mental-actual.otro-master borrador-x; do : > "$IB/.claude/memory/$n.md"; done
OUT="$(bash "$VFC" "$IB" 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && ok "g5: enlace a ../projects, derivados del hilo y archivos ignorados por git → 0 fail" \
  || bad "g5: falso positivo en un cerebro sano (rc=$RC): $(printf '%s' "$OUT" | grep FAIL)"
# … y una memoria cuyo nombre es el PREFIJO de otra indexada sigue faltando
: > "$IB/.claude/memory/dom-modelo-viejo.md"; : > "$IB/.claude/memory/dom-mod.md"
printf -- '- [viejo](dom-modelo-viejo.md) — x.\n' >> "$IB/.claude/memory/MEMORY.md"
OUT="$(bash "$VFC" "$IB" 2>&1)"
{ printf '%s' "$OUT" | grep -q 'NO indexada.*dom-mod\.md' && printf '%s' "$OUT" | grep -q '1 fail'; } \
  && ok "g5: una memoria no queda indexada porque otra empiece con su nombre" || bad "g5: dio por indexada una memoria por el nombre de otra: $(printf '%s' "$OUT" | grep -E 'FAIL|FIRMA-')"

rm -rf "$NB" "$NI" "$GL" "$WB" "$MB" "$IB"
