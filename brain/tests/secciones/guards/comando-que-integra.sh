# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b2c) acg_es_merge_mr: qué comandos cuentan como integrar un PR/MR (dispara el barrido de barrer-ramas) =="
# Contrato: cuenta el merge que se EJECUTA (directo, Windows, dentro de eval/bash -c, encadenado); no cuenta el que
# solo se menciona, se imprime, se escribe a un archivo o se consulta con --help/--dry-run.
_esm() { ( . "$HOOKS/analizar-comando-git.sh"; acg_es_merge_mr "$1" ); }
_esm_si() { _esm "$1" && ok "es_merge_mr: cuenta → $2" || bad "es_merge_mr: NO reconoció → $2"; }
_esm_no() { ! _esm "$1" && ok "es_merge_mr: no cuenta → $2" || bad "es_merge_mr: contó como merge → $2"; }
_esm_si 'gh pr merge 5 --squash'                       'gh pr merge'
_esm_si 'glab mr accept 5'                             'glab mr accept'
_esm_si 'glab.exe mr merge 48 --yes'                   'binario de Windows'
_esm_si 'glab mr merge 5 --yes && git status'          'encadenado con otro comando'
_esm_si 'eval "glab mr merge 91 --yes"'                'dentro de eval'
_esm_si 'bash -c "glab mr merge 92 --yes"'             'dentro de bash -c'
_esm_si "bash -lc 'gh pr merge 5 --squash'"            'dentro de bash -lc (flags pegados)'
_esm_si 'env bash -ec "gh pr merge 5 --squash"'        'dentro de env bash -ec'
_esm_si 'bash -c "cd \"/a b\" && gh pr merge 5"'       'tras una ruta con comillas escapadas dentro de bash -c'
_esm_si 'git commit -m "di \"hola" && gh pr merge 5'   'tras un mensaje con una comilla escapada'
_esm_si 'GH_TOKEN=x gh pr merge 5'                     'con una variable de entorno delante'
_esm_no "grep -c 'gh pr merge 5' notas.md"             'búsqueda con grep -c (no es bash -c)'
_esm_no 'git commit -m "luego corre gh pr merge 5"'    'mención en un mensaje de commit'
_esm_no 'echo gh pr merge 5 --squash'                  'texto impreso con echo'
_esm_no 'cat > nota.md <<< gh pr merge 5'              'texto que se escribe a un archivo'
_esm_no 'gh pr merge --help'                           'ayuda'
_esm_no 'gh pr view 5'                                 'consulta del PR'
_esm_no 'git merge feat/x'                             'merge local'
