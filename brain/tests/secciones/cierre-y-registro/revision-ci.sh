CS="$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh"

# ─────────────────────────────────────────────────────────────────────────────
# revision-ci.sh, el paso del pipeline. Un PR arregla una suma: agrega una prueba que cae contra el código de antes y retoca otra que ya
# pasaba. Repo real con registro y adaptador; de GitHub se sustituye solo la respuesta de `gh pr list` (PR abierto y sus comentarios).
echo ""
echo "== (rci) revision-ci: el PR que toca algo más que documentación trae su revisión, y sus pruebas caen contra el código anterior =="
RCI="$SCRIPT_DIR/skills/cerrar-slice/revision-ci.sh"; RCIT="$(mktemp -d "${TMPDIR:-/tmp}/brain-rci.XXXXXX")"; RCIR="$RCIT/repo"; mkdir -p "$RCIT/bin" "$RCIR/tests" "$RCIR/docs" "$RCIR/.claude"
printf '#!/usr/bin/env bash\ncase "$*" in "pr list --head "*) cat "%s/pr.json" ;; *) exit 1 ;; esac\n' "$RCIT" > "$RCIT/bin/gh"; chmod +x "$RCIT/bin/gh"
cat > "$RCIR/.claude/estandar-pruebas-adaptador.sh" <<'EOF'
adaptador_listar_pruebas() { sed -n 's/^.*mal "\([^"]*\)".*$/\1/p' tests/suma.sh | while IFS= read -r n; do printf '%s\t%s\n' "$(grep -F "$n" tests/suma.sh | cksum | cut -d' ' -f1)" "$n"; done; }
adaptador_correr_bateria() { bash tests/suma.sh; }
EOF
rci_suite() { printf 'mal() { echo "  FAIL: $1"; }\n%s\n' "$1" > "$RCIR/tests/suma.sh"; }
rci_pr() { [ $# = 0 ] && echo '[]' > "$RCIT/pr.json" || jq -n '[{number: 7, comments: ($ARGS.positional | map({body: .}))}]' --args "gracias" "$@" > "$RCIT/pr.json"; }   # un comentario por argumento
rci() { ( cd "$RCIR" && PATH="$RCIT/bin:$PATH" GITHUB_REF_NAME="$(git rev-parse --abbrev-ref HEAD)" bash "$RCI" --develop develop 2>&1 ); }
rci_rama() { git -C "$RCIR" checkout -q -b "$1" "${2:-develop}"; }; rci_guarda() { git -C "$RCIR" add -A && git -C "$RCIR" commit -q -m "$1"; }
RCI_IGUALES='r=$(bash calc.sh 2 2); [ "$r" = 4 ] || mal "suma dos iguales — sin signo"'; RCI_VIEJA='r=$(bash calc.sh 0 0); [ "$r" = 0 ] || mal "suma ceros"'
( cd "$RCIR" && git init -q -b develop && git config user.email t@t && git config user.name t )
echo 'echo $(($1 + $1))' > "$RCIR/calc.sh"; echo '# registro' > "$RCIR/docs/registro-pruebas.tsv"; rci_suite "$RCI_IGUALES
$RCI_VIEJA"; rci_guarda base
rci_rama fix/suma; echo 'echo $(($1 + $2))' > "$RCIR/calc.sh"; rci_suite "$RCI_IGUALES # con dos cifras
$RCI_VIEJA
r=\$(bash calc.sh 2 3; echo fin); [ \"\$r\" = \"\$(printf '5\nfin')\" ] || mal \"suma dos distintos; dio \$r en vez de 5\""; rci_guarda arreglo   # lo que imprime al caer lleva dos renglones
RCI_M='<!-- revision-estandar-pruebas -->'; rci_rev() { printf '%s\n%s\nRevisado en %s.' "$RCI_M" "$1" "$(git -C "$RCIR" rev-parse "${2:-HEAD}" | cut -c1-8)"; }   # la que publica cerrar-slice

rci_pr "Se ve bien, va $(git -C "$RCIR" rev-parse HEAD)"; o1="$(rci)"; r1=$?; rci_pr; o2="$(rci)"; r2=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q 'PR #7 no trae su revisión' && [ $r2 != 0 ] && printf '%s' "$o2" | grep -q 'no tiene un PR abierto'; } \
  && ok "rci: sin la revisión escrita en el PR el paso falla, aunque haya otros comentarios; sin PR, también" || bad "rci: dejó pasar un PR sin su revisión; rc=$r1/$r2 got: $o1 / $o2"

# La revisión es de un commit: la de antes de los últimos cambios no vale. Basta con que una nombre la cabeza, aunque después comenten otra cosa.
rci_pr "$(rci_rev "Leí las dos." develop)"; o1="$(rci)"; r1=$?; rci_pr "$(rci_rev "Leí las dos.
No cae contra la base: suma dos iguales — sin signo — sigue igual")" "$(rci_rev "la de otro día" develop)"; o2="$(rci)"; r2=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q "espera $(git -C "$RCIR" rev-parse HEAD | cut -c1-12)" && ! printf '%s' "$o1" | grep -q 'batería corrida' && [ $r2 = 0 ]; } \
  && ok "rci: la revisión de otro commit no vale y dice cuál espera; la de la cabeza del PR, sí" || bad "rci: aceptó la revisión de otro commit, o no la de la cabeza; rc=$r1/$r2 got: $o1 / $o2"

rci_pr "$(rci_rev "Leí las dos.")"; o1="$(rci)"; r1=$?; _l="$(printf '%s\n' "$o1" | grep '^No cae contra la base:')"
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -A1 'cayó: suma dos distintos' | grep -q 'FAIL: suma dos distintos; dio 4 fin en vez de 5' && printf '%s' "$o1" | grep -q 'NO CAYÓ: suma dos iguales' && ! printf '%s' "$o1" | grep -q 'suma ceros'; } \
  && ok "rci: dice qué prueba cayó y con qué línea, y falla por la que no cae; la que el PR no toca ni se menciona" || bad "rci: no distinguió la que cae de la que no; rc=$r1 got: $o1"

rci_pr "$(rci_rev "Leí las dos.
$(printf '%s' "$_l" | sed 's/<por qué>/es la dirección contraria/')")"; o1="$(rci)"; r1=$?; rci_pr "$(rci_rev "No cae contra la base: suma dos iguales — porque sí")"; o2="$(rci)"; r2=$?
{ [ -n "$_l" ] && [ $r1 = 0 ] && printf '%s' "$o1" | grep -A1 'no cae, declarada: suma dos iguales' | grep -q 'es la dirección contraria' && [ $r2 != 0 ]; } \
  && ok "rci: declarada en la revisión con la línea que el paso imprime, pasa; con un pedazo del nombre, no" || bad "rci: la declaración no sirvió, o un pedazo del nombre cubrió la prueba; rc=$r1/$r2 got: $o1 / $o2"

# Dos que caen, y otra que no y se les parece: empieza como una y acaba como la otra. No cuenta como caída.
rci_rama fix/parecidas; echo 'echo $(($1 - $2))' > "$RCIR/resta.sh"; rci_suite 'r=$(bash resta.sh 5 3 2>/dev/null)
[ "$r" = 2 ] || mal "resta; dio $r y debía dar 2"
[ "$r" != 9 ] || mal "resta; dio $r y sobra"
[ "$r" = 2 ] || mal "no hay resta y sobra"'; rci_guarda parecidas; rci_pr "$(rci_rev ok)"; o1="$(rci)"; r1=$?
{ [ $r1 != 0 ] && [ "$(printf '%s\n' "$o1" | grep -c '^  cayó: ')" = 2 ] && printf '%s' "$o1" | grep -qF 'NO CAYÓ: resta; dio $r y sobra'; } && ok "rci: no confunde la prueba que no cae con las que caen a su lado" || bad "rci: dio por caída una prueba por lo que dicen las de al lado; rc=$r1 got: $o1"

# La batería se muere contra la base antes de llegar a la prueba nueva: eso no es verla caer.
rci_rama fix/muere fix/suma; echo 'echo $(($1 + $2))' > "$RCIR/lib.sh"; rci_suite '[ -f lib.sh ] || { echo "falta lib.sh"; exit 1; }
r=$(bash lib.sh 2 3); [ "$r" = 5 ] || mal "suma con la biblioteca"'; rci_guarda muere; rci_pr "$(rci_rev ok)"; o1="$(rci)"; r1=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q 'NO CAYÓ: suma con la biblioteca' && printf '%s' "$o1" | grep -q 'Última línea: falta lib.sh'; } && ok "rci: si la batería muere antes de llegar a la prueba, no cuenta como caída y se ve en qué murió" \
  || bad "rci: dio por caída una prueba que nunca corrió; rc=$r1 got: $o1"

# La documentación pasa sin revisión, también si develop avanzó con pruebas de otros. El código que no toca pruebas la pide, y no hay nada que correr.
rci_rama docs/guía; echo hola > "$RCIR/guía.md"; rci_guarda nota; git -C "$RCIR" checkout -q develop; rci_suite "$RCI_IGUALES
$RCI_VIEJA
mal \"la de otro\""; rci_guarda otro; git -C "$RCIR" checkout -q docs/guía; rci_pr; o1="$(rci)"; r1=$?
rci_rama feat/lib docs/guía; echo x > "$RCIR/lib.sh"; rci_guarda lib; rci_pr "nada"; o2="$(rci)"; r2=$?; rci_pr "$(rci_rev "Sin prueba lib.sh: solo guarda una constante")"; o3="$(rci)"; r3=$?
{ [ $r1 = 0 ] && printf '%s' "$o1" | grep -q 'solo toca .md' && [ $r2 != 0 ] && printf '%s' "$o2" | grep -q 'no trae su revisión' && [ $r3 = 0 ] && ! printf '%s' "$o3" | grep -qE 'batería corrida|la de otro'; } \
  && ok "rci: un PR de documentación pasa solo; uno de código sin pruebas pide su revisión y con ella pasa" || bad "rci: pidió revisión a la documentación, o dejó pasar código sin ella; rc=$r1/$r2/$r3 got: $o1 / $o2 / $o3"

# Un PR cambia dos archivos y no trae pruebas: la revisión dice de cada uno qué prueba lo defiende o por qué ninguna. El motivo no se juzga.
rci_rama feat/dos docs/guía; echo 'echo $(($1 + $1 + 0))' > "$RCIR/calc.sh"; echo y > "$RCIR/otra.sh"; rci_guarda dos; r=""; o1=""
for _d in "Defiende calc.sh: suma ceros" "Defiende calc.sh: suma cer
Sin prueba otra.sh: es un dato" "Sin prueba otra.sh:
Defiende calc.sh: suma ceros" "Defiende calc.sh: suma ceros
Sin prueba otra.sh: es un dato"; do rci_pr "$(rci_rev "$_d")"; o="$(rci)"; r="$r$? $(printf '%s' "$o" | sed -n 's/^  · //p' | tr '\n' ',')| "; done
[ "$r" = "1 otra.sh: sin explicar,| 1 calc.sh: cita una prueba que no existe: suma cer,| 1 otra.sh: sin explicar,| 0 | " ] && ok "rci: código sin pruebas nuevas → nombra el archivo que la revisión no explica y la prueba citada que no existe; con todos explicados, pasa" \
  || bad "rci: dejó pasar código sin explicar qué lo defiende, o no aceptó la explicación completa; got: $r"

# Borrar una prueba se revisa, y no hay nada que correr contra la base.
rci_rama chore/quita; rci_suite "$RCI_IGUALES
$RCI_VIEJA"; rci_guarda quita; rci_pr "nada"; o1="$(rci)"; r1=$?; rci_pr "$(rci_rev "La borré por repetida.")"; o2="$(rci)"; r2=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -qx '  D.la de otro' && [ $r2 = 0 ] && ! printf '%s' "$o2" | grep -q 'batería corrida'; } && ok "rci: un PR que borra una prueba la nombra, pide la revisión y no la corre" \
  || bad "rci: no pidió revisión al que borra una prueba, o la quiso correr; rc=$r1/$r2 got: $o1 / $o2"

# Con registro y sin adaptador nadie puede decir qué pruebas toca: se detiene, no da por bueno.
rci_rama fix/sinadap; git -C "$RCIR" rm -q .claude/estandar-pruebas-adaptador.sh; rci_guarda sinadap; rci_pr "$(rci_rev "Sin prueba .claude/estandar-pruebas-adaptador.sh: sobraba")"; o1="$(rci)"; r1=$?
{ [ $r1 != 0 ] && printf '%s' "$o1" | grep -q 'falta su adaptador'; } && ok "rci: con registro y sin adaptador se detiene" || bad "rci: sin adaptador dio por bueno el PR; rc=$r1 got: $o1"
rm -rf "$RCIT"

# Lo que ve el PR es el estado que el pipeline deja en el commit. Se corren los pasos que lo publican, tomados de ci.yml, sobre un commit con el
# verde de una corrida anterior: el primero del job, donde se queda una corrida cortada, y el último, con cada resultado que le puede llegar.
RCIE="$(mktemp -d "${TMPDIR:-/tmp}/brain-rcie.XXXXXX")"; mkdir -p "$RCIE/bin"
cat > "$RCIE/bin/gh" <<'GH'
#!/bin/bash
# guarda el estado como GitHub: uno por contexto, el último; rechaza otro valor o una descripción de más de 140 caracteres
[ "$1 $2 $3" = "api --silent repos/ana/app/statuses/c0c0c0c" ] || exit 1
shift 3; while [ $# -gt 1 ]; do [ "$1" = -f ] && printf -v "${2%%=*}" %s "${2#*=}"; shift 2; done
case "$state" in error|failure|pending|success) ;; *) exit 1 ;; esac; [ "${#description}" -le 140 ] || exit 1
echo "$state $target_url" > "$RCIE/$context"
GH
chmod +x "$RCIE/bin/gh"
rci_paso() { N="$1" perl -0777 -ne '/^  revision-de-pruebas:\n(.*?)(?=^  \S|\z)/ms or exit; my (undef, @p) = split /^      - /m, $1; print $1 if $p[$ENV{N}] =~ /^ {8}run: \|\n((?: {10}.*\n?)*)/m' "$SCRIPT_DIR/../.github/workflows/ci.yml" > "$RCIE/paso"
  RCIE="$RCIE" PATH="$RCIE/bin:$PATH" GITHUB_REPOSITORY=ana/app GITHUB_SHA=c0c0c0c CORRIDA=https://foro/corrida/7 RESULTADO="$2" bash -e "$RCIE/paso"; }
echo "success https://foro/corrida/6" > "$RCIE/revision-escrita"; rci_paso 0 ""; r="$(cat "$RCIE/revision-escrita")"
for _r in success failure cancelled skipped ""; do echo "success https://foro/corrida/6" > "$RCIE/revision-escrita"; rci_paso -1 "$_r"; r="$r | ${_r:-nada}: $(cat "$RCIE/revision-escrita")"; done
[ "$r" = "$(printf '%s' "pending @ | success: success @ | failure: failure @ | cancelled: error @ | skipped: error @ | nada: error @" | sed 's#@#https://foro/corrida/7#g')" ] \
  && ok "rci: el commit queda en verde solo si la revisión pasó; cortada, cancelada o fallida no conserva el verde anterior, y la liga lleva a la corrida" || bad "rci: el estado del commit no dice lo que pasó en la corrida; got: $r"
rm -rf "$RCIE"

# Quien integra un PR que agrega o cambia pruebas cita en el squash su rojo contra el código anterior; si solo trae código, no se le pide.
echo ""
CPGLAB="$(mktemp -d)"
( set -e; cd "$CPGLAB"
  git init -q --bare origin.git
  git clone -q origin.git work; cd work
  git config user.email t@t; git config user.name t
  mkdir -p tests docs .claude; echo 'exit 0' > tests/test-de-antes.sh; audita() { (. .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas) | sed "s/$/	Q1	CONSERVAR	corrido	hoy/" > docs/registro-pruebas.tsv; }
  echo 'adaptador_listar_pruebas() { for f in tests/*.sh; do printf "%s\t%s\n" "$(cksum < "$f" | cut -d" " -f1)" "$f"; done; }' > .claude/estandar-pruebas-adaptador.sh; audita; git add .; git commit -q -m seed; git branch -M develop; git push -q origin develop
  git checkout -q -b feat/agrega;  echo 'exit 0' > tests/test-nuevo.sh; audita; git add .; git commit -q -m prueba; git push -q origin feat/agrega
  git checkout -q -b feat/cambia develop; echo 'exit 0 # más' > tests/test-de-antes.sh; audita; git commit -qam prueba; git push -q origin feat/cambia
  git checkout -q -b feat/sin-prueba develop; echo y > lib.sh; git add .; git commit -q -m codigo; git push -q origin feat/sin-prueba
  git checkout -q develop ) >/dev/null 2>&1
mkdir -p "$CPGLAB/bin"; printf '#!/bin/sh\nprintf %%s \047{"target_branch":"develop","pipeline":null}\047\n' > "$CPGLAB/bin/glab"; printf '#!/bin/sh\nexit 0\n' > "$CPGLAB/bin/gitleaks"; chmod +x "$CPGLAB/bin"/*
cpgrun() { ( cd "$CPGLAB/work"; { git rev-parse "origin/$1"; echo "Sin prueba lib.sh: de juguete"; } > ../revision.md; PATH="$CPGLAB/bin:$PATH" bash "$CS" --id 1 --forge glab --branch "$1" --revision ../revision.md --message "feat: algo
$2" --dry-run 2>&1; printf 'RC=%s\n' "$?" ) | LC_ALL=C tr -s '[:space:]' ' '; }

for _c in feat/agrega:test-nuevo.sh feat/cambia:test-de-antes.sh; do
  o1="$(cpgrun "${_c%%:*}" "")"; o2="$(cpgrun "${_c%%:*}" "Contraprueba: tests/${_c#*:} - FAIL en el aserto 1 contra develop")"
  { printf '%s' "$o1" | grep -q "tests/${_c#*:}.*no trae su contraprueba" && ! printf '%s' "$o1" | grep -qE 'RC=0| merge 1 ' && printf '%s' "$o2" | grep -q ' merge 1 .*RC=0'; } \
    && ok "contraprueba-gate: ${_c%%:*} → sin la cita se detiene y nombra la prueba; con ella, integra" || bad "contraprueba-gate: ${_c%%:*} entró sin citar su contraprueba, o no entró con ella; got: $o1 / $o2"
done

o="$(cpgrun feat/sin-prueba '')"
printf '%s' "$o" | grep -q ' merge 1 .*RC=0' && ok "contraprueba-gate: slice sin pruebas nuevas → no exige cita" || bad "contraprueba-gate: exigió cita a un slice sin pruebas nuevas: $o"
rm -rf "$CPGLAB"
