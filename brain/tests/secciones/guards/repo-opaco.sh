echo ""
echo "== (b1d-m9) M9 (auditoría 2026-09-15 §2.5): --repo \"\$VAR\" es OPACO, no OTRO repo =="
# El valor de --repo se lee como una unidad: entrecomillado no arrastra las comillas ni se come el flag siguiente.
. "$HOOKS/analizar-comando-git.sh"
[ "$(acg_repo_explicito 'gh pr merge 12 --repo org/proyecto --squash')" = "org/proyecto" ] \
  && ok "M9: --repo con slug LITERAL → se lee tal cual" || bad "M9: no leyó el slug literal"
[ "$(acg_repo_explicito 'gh pr merge 12 --repo "$R" --squash')" = "OPACO" ] \
  && ok "M9: --repo \"\$R\" (sustitución de shell) → OPACO, NUNCA '--squash' ni con comillas" \
  || bad "M9: no detectó el valor opaco (regresó al bug viejo)"
[ -z "$(acg_repo_explicito 'gh pr merge 12 --squash')" ] \
  && ok "M9: sin --repo → vacío (no inventa un slug)" || bad "M9: inventó un slug sin --repo"
