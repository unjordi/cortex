echo "== (b1-compound) B1(c): proteger-arbol — 'git merge X && git branch -D X' en un comando → X segura =="
# feat/b tiene un commit sin integrar a develop. 'branch -D feat/b' SOLO → AVISA (control). El compound
# 'git merge feat/b && git branch -D feat/b' → el merge la integra en el acto → SILENCIO. El código viejo
# avisaba en AMBOS (no reconocía el merge del mismo comando).
PAB="$(mktemp -d)"
( cd "$PAB" && git init -q && git config user.email t@t && git config user.name t \
    && git checkout -q -b develop && git commit -q --allow-empty -m base \
    && git checkout -q -b feat/b && git commit -q --allow-empty -m trabajo \
    && git checkout -q develop ) >/dev/null 2>&1
PA="$SCRIPT_DIR/hooks/proteger-arbol.sh"
{
  _pa() { printf '{"tool_input":{"command":%s},"cwd":%s}' "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$PAB" | jq -R .)" | bash "$PA" 2>/dev/null; }
  solo="$(_pa 'git branch -D feat/b')"
  comp="$(_pa 'git merge feat/b && git branch -D feat/b')"
  if printf '%s' "$solo" | grep -q 'feat/b'; then
    ok "B1(c) control: 'branch -D feat/b' sin integrar → AVISA (la rama tiene trabajo propio)"
  else bad "B1(c) control: 'branch -D feat/b' sin integrar NO avisó (got '$solo')"; fi
  # (2026-10-22) PIN del SCOPE de la señal (p): feat/b es un commit VACÍO → su árbol es IDÉNTICO al de develop,
  # así que en el BARRIDO (p) lo declararía integrado. PERO proteger-arbol pregunta "¿orfanaría un COMMIT sin
  # pushear?" y un commit vacío SÍ se orfana → NO recibe modo=barrido y SIGUE avisando. Guarda contra que (p)
  # se cuele en proteger-arbol.
  _bt_dev="$(git -C "$PAB" rev-parse develop^{tree} 2>/dev/null)"; _mt_fb="$(git -C "$PAB" merge-tree --write-tree develop feat/b 2>/dev/null | head -1)"
  { [ -n "$_bt_dev" ] && [ "$_bt_dev" = "$_mt_fb" ] && printf '%s' "$solo" | grep -q 'feat/b'; } \
    && ok "B1(c) scope-(p): feat/b tiene árbol IDÉNTICO a develop (p lo cazaría en el barrido) PERO proteger-arbol SIGUE avisando (no usa modo=barrido; un commit vacío se orfana igual)" \
    || bad "B1(c) scope-(p): el árbol no era idéntico o proteger-arbol dejó de avisar (¿se coló (p) en proteger-arbol?)"
  if [ -z "$(printf '%s' "$comp" | tr -d '[:space:]')" ]; then
    ok "B1(c): 'git merge feat/b && git branch -D feat/b' → SILENCIO (mergeada en el mismo comando)"
  else bad "B1(c): el compound merge&&branch-D siguió avisando (got '$comp')"; fi
  # H7 (revisión-4, PÉRDIDA DE DATOS): con un separador que NO garantiza el ÉXITO del merge, el -D correría
  # aunque el merge CHOCARA → la regla (c) NO debe eximir. El código VIEJO callaba en los 3 separadores.
  compsemi="$(_pa 'git merge feat/b ; git branch -D feat/b')"
  if printf '%s' "$compsemi" | grep -q 'feat/b'; then
    ok "H7 (pérdida de datos): 'git merge feat/b ; git branch -D feat/b' (punto-y-coma) → AVISA (el ; corre el -D aunque el merge choque)"
  else bad "H7: el compound con punto-y-coma quedó SILENCIOSO (borraría la rama sin integrar)"; fi
  compor="$(_pa 'git merge feat/b || git branch -D feat/b')"
  if printf '%s' "$compor" | grep -q 'feat/b'; then
    ok "H7 (pérdida de datos): 'git merge feat/b || git branch -D feat/b' (barra-doble) → AVISA (el || corre el -D JUSTO si el merge falló)"
  else bad "H7: el compound con || quedó SILENCIOSO (pérdida de datos)"; fi
}
rm -rf "$PAB"
