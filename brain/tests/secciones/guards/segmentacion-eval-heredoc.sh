# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b1d-m1) M1 (auditoría 2026-09-15): segmentación ejecutor-aware — eval/bash -c/heredoc =="
# merge-develop-guard se retiró 2026-12-23, pero acg_segmentos_ejecutables sigue VIVA — la usa
# acg_despoja_comillas, que a su vez usan proteger-arbol y entorno-maquina-guard. Se prueba la REINYECCIÓN
# del ejecutor DIRECTO en la lib: un comando dentro de un ejecutor (eval/bash -c/heredoc) queda VISIBLE tras
# despojar (acg_segmentos_ejecutables lo reinyecta sin comillas); un comando que es DATO (mensaje de commit,
# heredoc a un escritor) se borra como el resto del texto entrecomillado. Un solo criterio cubre ambos.
_m1_desp() { ( . "$HOOKS/analizar-comando-git.sh"; acg_despoja_comillas "$1" ); }
_m1_ve()  { case "$1" in *"push origin develop"*) ok "$2" ;; *) bad "$3" ;; esac; }   # VISIBLE (ejecutor reinyectado)
_m1_no()  { case "$1" in *"push origin develop"*) bad "$3" ;; *) ok "$2" ;; esac; }   # NO visible (dato)
_m1_ve "$(_m1_desp 'eval "git push origin develop"')" \
  "M1: 'eval \"…\"' reinyecta el push → queda visible tras despojar" "M1: FN — eval NO reinyectó (acg_segmentos_ejecutables falló)"
_m1_ve "$(_m1_desp 'bash -c "git push origin develop"')" \
  "M1: 'bash -c \"…\"' reinyecta el push" "M1: FN — bash -c no reinyectó"
_m1_ve "$(_m1_desp "sh -c 'git push origin develop'")" \
  "M1: \"sh -c '…'\" (comilla simple) reinyecta el push" "M1: FN — sh -c con comilla simple no reinyectó"
_m1_no "$(_m1_desp "$(printf 'cat > d.md <<EOF\ngit push origin develop\nEOF')")" \
  "M1: heredoc a 'cat' (DATO) → el push NO queda visible (FP heredoc cerrado)" "M1: FP — heredoc a un escritor dejó el push visible"
_m1_ve "$(_m1_desp "$(printf 'bash <<EOF\ngit push origin develop\nEOF')")" \
  "M1: heredoc a 'bash' (ejecutor) → el push queda visible" "M1: FN — heredoc a un intérprete no reinyectó"
# A4b (claudio 2026-12-23): acg__nl_citado_a_espacio colapsa el \n DENTRO de comillas ANTES del sed line-based,
# así un VALOR entrecomillado MULTILÍNEA (un --body/--squash-message curado) SÍ se despoja. acg_despoja_comillas
# la usan proteger-arbol y entorno-maquina-guard (ambos VIVOS), así que su cobertura vive a nivel lib. Un push
# citado dentro de un --body multilínea es DATO → NO debe quedar visible tras despojar.
_m1_no "$(_m1_desp "$(printf 'gh pr merge 9 --body "fix del parser\n\nver: git push origin develop\nRama: feat/x"')")" \
  "M1/A4b: un push dentro de un --body MULTILÍNEA (span entrecomillado con \\n) → NO visible (acg__nl_citado_a_espacio colapsa y despoja)" \
  "M1/A4b: el --body multilínea no se colapsó → el push citado quedó visible (acg__nl_citado_a_espacio falló; proteger-arbol/entorno-maquina heredarían el FP)"
# (El caso H13 "un `bash -c` citado dentro de un MENSAJE de commit no dispara" era propiedad del HOOK
#  merge-develop-guard, retirado 2026-12-23: a nivel LIB acg_segmentos_ejecutables reinyecta cualquier
#  ejecutor que reconozca, sin el contexto de "esto es el -m de un commit". No es una regresión del retiro.)

# R5-3 (auditoría 2026-10-23, claudio): el flag-skip de la reinyección shell -c solo casaba bundles CORTOS
# (`-lc`) → flags LARGOS, value-eaters y `-c --` evadían (el push quedaba invisible dentro del -c). Se prueba
# a nivel lib: tras despojar, el push del ejecutor debe quedar VISIBLE.
for _r53 in \
  'bash --noprofile -c "git push origin develop"' \
  'bash --norc -c "git push origin develop"' \
  'bash -o pipefail -c "git push origin develop"' \
  'bash -O extglob -c "git push origin develop"' \
  'bash -c -- "git push origin develop"' \
  "bash --rcfile /tmp/x -c 'git push origin develop'" \
  "/bin/bash -ec 'git push origin develop'" \
  ; do
  _m1_ve "$(_m1_desp "$_r53")" \
    "M1/R5-3: '${_r53:0:38}…' reinyecta el -c (push visible)" \
    "M1/R5-3: FN — la reinyección no cubrió el flag largo/value-eater/-- : $_r53"
done

# proteger-arbol: MISMOS dos casos, con la dirección del filtro OPUESTA.
PAM1BARE="$(mktemp -d "${TMPDIR:-/tmp}/brain-pam1.XXXXXX")/remote.git"
PAM1="$(mktemp -d "${TMPDIR:-/tmp}/brain-pam1.XXXXXX")/wt"
git init --bare -q "$PAM1BARE" >/dev/null 2>&1
git clone -q "$PAM1BARE" "$PAM1" >/dev/null 2>&1
git -C "$PAM1" config user.email t@t >/dev/null 2>&1; git -C "$PAM1" config user.name t >/dev/null 2>&1
git -C "$PAM1" commit -q --allow-empty -m base >/dev/null 2>&1
git -C "$PAM1" push -q origin HEAD >/dev/null 2>&1
git -C "$PAM1" branch --set-upstream-to=origin/"$(git -C "$PAM1" rev-parse --abbrev-ref HEAD)" >/dev/null 2>&1
git -C "$PAM1" commit -q --allow-empty -m sinpush >/dev/null 2>&1   # 1 commit sin pushear → hay riesgo que avisar
pam1() { jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' \
         | CLAUDE_PROJECT_DIR="$PAM1" bash "$HOOKS/proteger-arbol.sh"; }
o="$(pam1 "$(printf 'cat >> n.md <<EOF\ngit reset --hard HEAD~1\nEOF')")"
[ -z "$o" ] && ok "M1: proteger-arbol — heredoc a 'cat' con 'reset --hard' de PROSA → silencio" || bad "M1: proteger-arbol FP — heredoc-escritor disparó; got: $o"
o="$(pam1 "$(printf 'bash <<EOF\ngit reset --hard HEAD~1\nEOF')")"
printf '%s' "$o" | grep -q 'ORFANAR' && ok "M1: proteger-arbol — heredoc a 'bash' con el reset REAL adentro → AVISA (el FN viejo, cerrado)" \
  || bad "M1: proteger-arbol FN — heredoc-ejecutor quedó invisible; got: $o"
rm -rf "$PAM1"
