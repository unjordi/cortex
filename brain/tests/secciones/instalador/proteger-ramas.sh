# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (a3-pr) proteger-ramas: A3 — un POST de protección fallido → rc≠0 y NO miente 'aplicada' =="
# ANTES (set +e) el script hacía DELETE+POST a ciegas; si el POST fallaba, la rama quedaba DESPROTEGIDA y el
# script igual decía "norma de ramas aplicada" + exit 0. Fix A3: verifica el POST, exit≠0 y mensaje honesto.
# FALLA contra 6ce9913. Hermético por PATH: un glab FALSO se prependea a PATH (el script ya no lee ninguna
# env de mock — honra el PATH, con sus dirs estándar appendeados como fallback). Mismo criterio que el resto
# de guards: en producción NO existe perilla que cambie el veredicto (MEDIO mock-env, auditoría 2026-10-22).
if [ -f "$SCRIPT_DIR/proteger-ramas.sh" ]; then
  A3MB="$(mktemp -d "${TMPDIR:-/tmp}/a3pr.XXXXXX")"
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *protected_branches/main|*protected_branches/develop) exit 1;;
  *DELETE*protected_branches*) exit 0;;
  *POST*protected_branches*) exit 1;;
  *branches/develop*) exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  chmod +x "$A3MB/glab"
  a3rc=0; a3out="$(PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r 2>&1)" || a3rc=$?
  { [ "$a3rc" -ne 0 ] && ! printf '%s' "$a3out" | grep -q 'norma de ramas aplicada'; } \
    && ok "a3-pr: POST de protección FALLÓ → rc≠0 y NO dice 'aplicada' (antes: exit 0 + 'aplicada' con la rama DESPROTEGIDA)" \
    || bad "a3-pr: un POST fallido salió rc=$a3rc o afirmó 'aplicada' (A3 roto)"
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *protected_branches/main|*protected_branches/develop) exit 1;;
  *POST*protected_branches*) echo "$*" >> "$A3LOG"; exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  chmod +x "$A3MB/glab"; export A3LOG="$A3MB/log"; : > "$A3LOG"
  a3_niveles() { grep -c "name=$1&push_access_level=0&merge_access_level=40&allow_force_push=false" "$A3LOG"; }
  a3rc2=0; a3out2="$(PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r 2>&1)" || a3rc2=$?
  { [ "$a3rc2" = 0 ] && printf '%s' "$a3out2" | grep -q 'norma de ramas aplicada' && [ "$(a3_niveles main)" = 1 ] && [ "$(a3_niveles develop)" = 1 ]; } \
    && ok "a3-pr control: ramas sin proteger → main y develop quedan con push=nadie, merge=Maintainer, sin force-push" || bad "a3-pr control: no pidió la protección correcta de main y develop (rc=$a3rc2; pidió: $(tr '\n' ' ' < "$A3LOG"))"
  # Rama protegida pero FLOJA (los developers pueden pushear): se corrige.
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *DELETE*protected_branches*) exit 0;;
  *POST*protected_branches*) echo "$*" >> "$A3LOG"; exit 0;;
  *protected_branches/*) echo '{"push_access_levels":[{"access_level":30}],"merge_access_levels":[{"access_level":40}],"allow_force_push":false}'; exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  : > "$A3LOG"; PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r >/dev/null 2>&1
  { [ "$(a3_niveles main)" = 1 ] && [ "$(a3_niveles develop)" = 1 ]; } \
    && ok "a3-pr: una rama protegida con push abierto a developers se vuelve a proteger con push=nadie" \
    || bad "a3-pr: dejó floja una rama ya protegida con push abierto (pidió: $(tr '\n' ' ' < "$A3LOG"))"
  # BAJO (auditoría 2026-10-23, claudio): si una rama YA está protegida con NUESTRA config exacta (push=0,
  # merge=40, force=false), se DEJA INTACTA — sin DELETE+POST → sin la ventana de desprotección. El mock
  # devuelve la config correcta en el GET y hace FALLAR DELETE y POST (exit 1): si el script los llamara, el
  # POST fallido daría rc≠0 → rc=0 PRUEBA que NI DELETE NI POST se corrieron. Falla vs el viejo (que siempre
  # DELETE+POST → aquí habría llamado el POST que falla → rc≠0).
  cat > "$A3MB/glab" <<'A3G'
#!/usr/bin/env bash
case "$*" in
  *projects/g%2Fr*) echo '{"id":42}'; exit 0;;
  *DELETE*protected_branches*|*POST*protected_branches*) echo "$*" >> "$A3LOG"; exit 1;;
  *protected_branches/main|*protected_branches/develop) echo '{"name":"b","push_access_levels":[{"access_level":0}],"merge_access_levels":[{"access_level":40}],"allow_force_push":false}'; exit 0;;
  *branches/develop*) exit 0;;
  *projects/42*) echo '{"default_branch":"main"}'; exit 0;;
  *) exit 0;;
esac
A3G
  : > "$A3LOG"
  a3rc3=0; a3out3="$(PATH="$A3MB:$PATH" bash "$SCRIPT_DIR/proteger-ramas.sh" g/r 2>&1)" || a3rc3=$?
  { [ "$a3rc3" = 0 ] && [ ! -s "$A3LOG" ] && printf '%s' "$a3out3" | grep -q 'norma de ramas aplicada'; } \
    && ok "a3-pr: rama YA protegida con la config correcta → NO re-aplica (sin ventana DELETE→POST; rc0 prueba que el POST/DELETE no se llamaron)" \
    || bad "a3-pr: una rama ya correcta re-aplicó (DELETE/POST se llamaron); rc=$a3rc3 out=$(printf '%s' "$a3out3" | tr '\n' '|')"
  rm -rf "$A3MB"; unset A3LOG
fi
