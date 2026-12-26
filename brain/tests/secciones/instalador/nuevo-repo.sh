# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (nr-seed) nuevo-repo: siembra SOLO main+develop (+tags), NO todas las ramas del template =="
# Corre el script COMPLETO: glab falso por PATH y git@gitlab.com: reescrito a repos bare de juguete.
NRSH="$SCRIPT_DIR/nuevo-repo.sh"
if [ -f "$NRSH" ]; then
  NRW="$(mktemp -d "${TMPDIR:-/tmp}/nrseed.XXXXXX")"; mkdir -p "$NRW/bin" "$NRW/t" "$NRW/g"
  git init -q --bare "$NRW/t/plantilla.git" >/dev/null 2>&1; git init -q --bare -b main "$NRW/g/nuevo.git" >/dev/null 2>&1
  ( git init -q "$NRW/work"; cd "$NRW/work"; git config user.email t@t; git config user.name t
    git checkout -q -b main; echo a > a; git add a; git commit -qm a; git tag v1.0
    git checkout -q -b develop; echo b > b; git add b; git commit -qm b
    git checkout -q -b feat/x; echo c > c; git add c; git commit -qm c
    git remote add origin "$NRW/t/plantilla.git"; git push -q origin --all; git push -q origin --tags ) >/dev/null 2>&1
  cat > "$NRW/bin/glab" <<'GLABMOCK'
#!/usr/bin/env bash
echo "$*" >> "$NRLOG"
case "$*" in
  *api\ groups/*) echo '{"id":42,"name":"g","projects":[{"id":901},{"id":902}]}';;
  *projects/g%2Fnuevo*) echo '{"id":77}';;
  *DELETE*|*POST*) : ;;
  *protected_branches/*) exit 1;;
  *projects/77*) echo '{"default_branch":"main"}';;
esac
GLABMOCK
  chmod +x "$NRW/bin/glab"
  _nrout="$(NRLOG="$NRW/log" HOME="$NRW" PATH="$NRW/bin:$PATH" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$NRW/.insteadOf" GIT_CONFIG_VALUE_0="git@gitlab.com:" \
    bash "$NRSH" g/nuevo --from t/plantilla --dir "$NRW/clon" 2>&1)"; _nrrc=$?
  _nrrefs="$(git -C "$NRW/g/nuevo.git" show-ref 2>/dev/null | sed 's|.* ||' | sort | tr '\n' ' ')"
  { git -C "$NRW/t/plantilla.git" show-ref --verify --quiet refs/heads/feat/x && [ "$_nrrefs" = "refs/heads/develop refs/heads/main refs/tags/v1.0 " ]; } \
    && ok "nr-seed: el repo nuevo nace con main+develop+tags y SIN feat/x (ya no --mirror de todas las ramas)" \
    || bad "nr-seed: el repo nuevo no nació con main+develop+tags exactos: [$_nrrefs]"
  grep -q 'POST projects .*namespace_id=42 ' "$NRW/log" \
    && ok "nr-seed: el proyecto se crea en el grupo pedido (42), no en el id de un proyecto anidado" \
    || bad "nr-seed: el proyecto se creó en otro grupo: $(grep 'POST projects ' "$NRW/log")"
  { [ "$_nrrc" = 0 ] && [ "$(grep -c 'POST projects/77/protected_branches' "$NRW/log")" = 2 ] && [ -f "$NRW/clon/a" ]; } \
    && ok "nr-seed: termina con las dos ramas protegidas y el repo clonado" \
    || bad "nr-seed: no protegió las dos ramas o no clonó (rc=$_nrrc): $(printf '%s' "$_nrout" | tail -3 | tr '\n' '|')"
  rm -rf "$NRW"
fi
