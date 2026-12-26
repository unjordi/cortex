# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (f2) verificar-arbol-sync FASE 1B: también CAZA drift de la familia de HOOKS (🔒+🔔) — antes esta"
echo "        Fase 1 SOLO comparaba Skills y daba ✅ FALSO ante un drift de hooks real (CRÍTICO-1) =="
# Fixture: repo git fake con su propio README/MEMORY.md/skills/hooks-MANIFEST — construido copiando el
# ESTADO REAL ya corregido de este mismo repo (para no repetir a mano el árbol completo) y luego
# DRIFTEANDO deliberadamente UN SOLO nombre de hook en la copia de MEMORY.md, dejando README intacto —
# exactamente el patrón del bug (un guard renombrado en un catálogo y no en el otro). Un checker
# que no puede dar rojo ante esto no sirve.
ASFIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-asfix.XXXXXX")"
mkdir -p "$ASFIX/.claude/memory" "$ASFIX/brain/hooks" "$ASFIX/docs/flowcharts"
git -C "$ASFIX" init -q >/dev/null 2>&1
cp -R "$SCRIPT_DIR/skills" "$ASFIX/brain/skills"
cp "$HOOKS/MANIFEST" "$ASFIX/brain/hooks/MANIFEST"
cp "$SCRIPT_DIR/../README.md" "$ASFIX/README.md"
cp "$SCRIPT_DIR/../.claude/memory/MEMORY.md" "$ASFIX/.claude/memory/MEMORY.md"
cp "$SCRIPT_DIR/../docs/flowcharts/verificar-arbol-sync.sh" "$ASFIX/docs/flowcharts/verificar-arbol-sync.sh"
f2_drift() {  # <descripción> <nombre que debe señalar> <archivo> <programa awk>
  local f="$ASFIX/$3" antes; cp "$f" "$ASFIX/orig"; bash "$ASFIX/docs/flowcharts/verificar-arbol-sync.sh" >/dev/null 2>&1; antes=$?
  LC_ALL=C awk "$4" "$ASFIX/orig" > "$f"; f2out="$(bash "$ASFIX/docs/flowcharts/verificar-arbol-sync.sh" 2>&1)"; f2rc=$?
  { [ "$antes" = 0 ] && [ "$f2rc" = 1 ] && printf '%s' "$f2out" | grep '❌\|solo en' | grep -q -- "$2"; } \
    && ok "f2: $1 → lo caza y dice cuál" || bad "f2: $1 → no lo cazó o no dijo cuál (antes rc=$antes, después rc=$f2rc)"
  cp "$ASFIX/orig" "$f"
}
f2_drift "un hook renombrado solo en MEMORY.md" delegacion-gate-fantasma .claude/memory/MEMORY.md '/^├─ 💸 delegacion-gate /{sub(/delegacion-gate/,"delegacion-gate-fantasma")} {print}'
f2_drift "un hook retirado que sigue en el árbol" rama-vieja README.md '{print} /^├─ 💸 delegacion-gate /{print "├─ 🧹 rama-vieja  x"}'
f2_drift "un hook vivo del MANIFEST que falta en los dos árboles" hook-recien-creado brain/hooks/MANIFEST '{print} END{print "hook-recien-creado global hook"}'
f2_drift "una skill que falta en el README" mandato-loop README.md '!/^├─ .* mandato-loop /{print}'
rm -rf "$ASFIX"
