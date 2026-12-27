# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b1d-critico1) CRÍTICO-1 (auditoría FMEA 2026-09-16 §1.1, CONFIRMADO): un error de SINTAXIS en la"
echo "   lib compartida NO tumba los guards en silencio — fallan RUIDOSO/CERRADO en vez de desaparecer =="
# Copia los guards + la lib a un sandbox, inyecta un error de sintaxis REAL (un `then` reservado huérfano en
# acg_despoja_comillas — el bug más mundano) y alimenta cada guard con un comando que DEBE bloquear. Con la
# lib rota, un guard que muriera con stdout VACÍO y exit=1 (que el harness trata como NO-bloqueante) dejaría
# el sistema sin NINGÚN candado, en silencio. El contrato: cada uno responde (deny ruidoso, o degrada a su
# propio fallback) en vez de esfumarse.
C1SB="$(mktemp -d "${TMPDIR:-/tmp}/brain-crit1.XXXXXX")"; mkdir -p "$C1SB/hooks" "$C1SB/home"
for f in analizar-comando-git.sh proteger-arbol.sh ramas-zombie.sh; do
  cp "$HOOKS/$f" "$C1SB/hooks/$f" 2>/dev/null
done
# Inyecta un TOKEN RESERVADO huérfano (`then` sin `if`) tras la apertura de acg_despoja_comillas: bash -n lo
# rechaza INEQUÍVOCAMENTE ("unexpected token `then'"). (Antes quitaba el `)` de un `$(…)`, cuyo efecto de
# sintaxis depende del BALANCE global de paréntesis del archivo → se re-equilibraba si otra función agregaba un
# `case … )` y el setup dejaba de romper la lib — frágil ante cualquier edición de la lib, p. ej. acg_dir_opaco.)
perl -0pi -e "s/acg_despoja_comillas\(\) \{ printf/acg_despoja_comillas() { then printf/" "$C1SB/hooks/analizar-comando-git.sh"
bash -n "$C1SB/hooks/analizar-comando-git.sh" >/dev/null 2>&1 \
  && bad "CRÍTICO-1 (setup): la inyección de sintaxis no rompió la lib — el test no prueba nada" \
  || ok "CRÍTICO-1 (setup): lib con error de sintaxis REAL confirmada (bash -n falla) — arranca la prueba"
c1out() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$2\"}}" | HOME="$C1SB/home" CLAUDE_PROJECT_DIR="${3:-$C1SB/home}" bash "$C1SB/hooks/$1" 2>/dev/null; }
C1TREE="$C1SB/treerepo"; mkdir -p "$C1TREE"; git -C "$C1TREE" init -q >/dev/null 2>&1
git -C "$C1TREE" config user.email t@t >/dev/null 2>&1; git -C "$C1TREE" config user.name t >/dev/null 2>&1
echo base > "$C1TREE/a.txt"; git -C "$C1TREE" add a.txt >/dev/null 2>&1; git -C "$C1TREE" commit -qm base >/dev/null 2>&1
git -C "$C1TREE" update-ref refs/remotes/origin/main HEAD >/dev/null 2>&1
git -C "$C1TREE" branch -u origin/main >/dev/null 2>&1
echo work > "$C1TREE/a.txt"; git -C "$C1TREE" commit -qam work >/dev/null 2>&1
out=$(c1out proteger-arbol.sh 'git reset --hard HEAD~1' "$C1TREE")
printf '%s' "$out" | grep -qi 'ORFANAR' \
  && ok "CRÍTICO-1: lib ROTA + proteger-arbol + reset destructivo con commit sin pushear → DEGRADA a su fallback heredoc-ciego y SIGUE avisando (antes: exit=1 silencioso, cero aviso)" \
  || bad "CRÍTICO-1: REGRESIÓN — proteger-arbol con lib rota dejó de avisar sobre un reset destructivo real"
rm -rf "$C1SB"
