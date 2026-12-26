# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (f) parity del árbol: README ↔ MEMORY.md ↔ brain/skills/ =="
if bash "$SCRIPT_DIR/../docs/flowcharts/verificar-arbol-sync.sh" >/dev/null 2>&1; then
  ok "arbol: README ↔ MEMORY.md ↔ brain/skills/ en paridad (verificar-arbol-sync.sh)"
else
  bad "arbol: DRIFT entre catálogos → corre docs/flowcharts/verificar-arbol-sync.sh para ver cuál"
fi
