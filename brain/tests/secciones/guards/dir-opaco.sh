. "$HOOKS/analizar-comando-git.sh"

# ── (b-decis34) B (decisiones #3/#4 de unjordi: el repo/destino va POR GIT en el dir real, NO por análisis de
#    TEXTO). acg_dir_opaco (cd/pushd a $VAR → gatea) + acg_target_dir ignora un -C/cd opaco (cae a pcwd). La lib
#    ya está sourced inline desde el bloque M9 de arriba.
echo ""
echo "== (b-decis34) decisiones #3/#4: resolución por git — acg_dir_opaco + acg_target_dir ignora -C/cd opaco =="
acg_dir_opaco 'cd "$D" && glab mr merge 5'                    && ok "B/acg_dir_opaco: 'cd \$D' (sustitución de shell) → opaco (gatea)" || bad "B/acg_dir_opaco: no detectó un cd a \$VAR"
acg_dir_opaco 'pushd "$P" ; glab mr merge 5'                  && ok "B/acg_dir_opaco: 'pushd \$P' → opaco (gatea)" || bad "B/acg_dir_opaco: no detectó un pushd a \$VAR"
acg_dir_opaco 'cd /ruta/literal && glab mr merge 5'          && bad "B/acg_dir_opaco: FP — un cd a ruta LITERAL marcado opaco" || ok "B/acg_dir_opaco: 'cd /ruta/literal' → NO opaco (literal se resuelve)"
acg_dir_opaco 'glab mr merge 5 --repo org/x ; git -C $M pull' && bad "B/acg_dir_opaco: FP — un '-C \$M' (no cd/pushd) re-rompería el FP L167" || ok "B/acg_dir_opaco: '-C \$M' (no cd/pushd) → NO opaco (el -C lateral no gatea; lo ignora acg_target_dir)"
[ "$(acg_target_dir 'glab mr merge 5 --repo org/x ; git -C $M pull' '/tmp/cwdreal')" = "/tmp/cwdreal" ] \
  && ok "B/acg_target_dir: un '-C \$M' opaco LATERAL se IGNORA → cae al pcwd real (FP axon #442)" || bad "B/acg_target_dir: el '-C \$M' opaco contaminó el dir del merge (debió caer a pcwd)"
[ "$(acg_target_dir 'git -C "$HOME/sub" status' '')" = "$HOME/sub" ] \
  && ok "B/acg_target_dir: '-C \$HOME/sub' se EXPANDE (no se trata como opaco)" || bad "B/acg_target_dir: rompió un -C \$HOME/… (regresión del fix de opacidad)"
