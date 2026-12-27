echo ""
echo "== (correr) al trabajar corre solo lo que cambió, y al integrar los proyectos donde cambió algo =="
# Un repo con el proyecto A (pruebas a1 y a2) y el B (b1). Cada corrida deja en "corrio" qué se corrió: el proyecto completo, o la prueba
# suelta en minúscula. Las que se nombran en "fallan", fallan; con DICE=/dev/null, el proyecto completo no dice cuáles. Las de "omiten" dicen SKIP.
CR="$(mktemp -d "$FAKEHOME/correr.XXXXXX")"; export CR; CRR="$CR/repo"; mkdir -p "$CRR/.claude" "$CRR/docs" "$CRR/t" "$CRR/src/lista"; git -C "$CRR" init -q; echo -n > "$CR/fallan"; : > "$CR/omiten"
cat > "$CRR/.claude/estandar-pruebas-adaptador.sh" <<'A'
adaptador_sdk() { echo juguete 1; }
adaptador_listar_pruebas() { local f; for f in t/*.sh; do printf '%s\t%s\n' "$(cat "$f")" "$(basename "$f" .sh)"; done; }
adaptador_unidades() { adaptador_listar_pruebas | awk -F'\t' '{ print $1 "\t" toupper(substr($2, 1, 1)) "\t" $2 }'; }
adaptador_listar_proyectos() { printf 'A\tproyecto A a\tsrc/interfaz%%20de%%20año.cs src/uno.sh\t0\nB\tproyecto B b\t\t0\n'; }
proyecto() { echo "$1" >> "$CR/corrio"; grep "^$2" "$CR/omiten" >> "$SALTARON"; ! grep "^$2" "$CR/fallan" >> "${DICE-$FALLARON}"; }
adaptador_correr() { local u mal=0; for u in "$@"; do echo "$u" >> "$CR/corrio"; ! grep -x "$u" "$CR/omiten" >> "$SALTARON" || true; ! grep -qx "$u" "$CR/fallan" || { echo "$u" >> "$FALLARON"; mal=1; }; done; return $mal; }
A
for f in a1 a2 b1; do echo "h-$f" > "$CRR/t/$f.sh"; done; for f in uno.sh dos.sh leido.sh "interfaz de año.cs" nadie.sh lista/x.txt; do echo 1 > "$CRR/src/$f"; done
cr_reg() { printf 'h-a1\ta1\tQ1\tCONSERVAR\tcorrido\tx\ta1\nh-a2\ta2\tQ1\tCONSERVAR\tcorrido\tx\ta2\nh-b1\tb1\tQ1\tCONSERVAR\tcorrido\tx\tb1\nUNIDAD\ta1\tsrc/uno.sh ~src/leido.sh\nUNIDAD\ta2\tsrc/dos.sh @src/lista\n%s' "${1-UNIDAD	b1	src/dos.sh
}" > "$CRR/docs/registro-pruebas.tsv"; }
cr_reg; git -C "$CRR" add -A
corre() { : > "$CR/corrio"; ( cd "$CRR" && bash "$SCRIPT_DIR/skills/estandar-pruebas/correr-pruebas.sh" --cache-dir "$CR/verde" "$@" ) > "$CR/dijo" 2>&1; echo $? > "$CR/rc"; tr '\n' ' ' < "$CR/corrio"; }
tras() { local f="$1"; shift; echo "otra $RANDOM$RANDOM" > "$CRR/$f"; corre "$@"; }     # tras <archivo que cambia> [opciones]

r="$(corre)|$(corre)"; o="$(cat "$CR/dijo")"
[ "$r" = "A B |" ] && printf '%s' "$o" | grep -q '0 corridos · 3 omitidos' \
  && ok "correr: la primera vez corre todo; si no cambió nada, no repite ninguna y dice cuántas omitió" || bad "correr: repitió lo que ya había pasado, o no dijo que lo omitió; got: $r / $o"

r="$(tras src/uno.sh)|$(tras src/leido.sh)|$(tras src/dos.sh)|$(tras src/nadie.sh)"
[ "$r" = "a1 |a1 |a2 B |" ] \
  && ok "correr: al cambiar un archivo corre solo las pruebas que lo usan, aunque solo lo lean" || bad "correr: corrió de más, o dejó escapar una prueba que usa lo que cambió; got: $r"

r="$(tras src/lista/x.txt)|$(tras src/lista/nuevo.txt)"; rm "$CRR/src/lista/nuevo.txt"; r="$r|$(corre)"
[ "$r" = "|a2 |" ] \
  && ok "correr: un archivo nuevo en una carpeta que la prueba revisa la vuelve a correr; al quitarlo, vuelve a valer el verde de antes" || bad "correr: no se enteró de un archivo nuevo, o corrió por uno que no abre; got: $r"

r="$(tras "src/interfaz de año.cs")"; echo h-a1-cambiada > "$CRR/t/a1.sh"; r="$r|$(corre)|$(corre)"; echo h-a1 > "$CRR/t/a1.sh"; r="$r|$(corre)"
[ "$r" = "A |a1 |a1 |" ] \
  && ok "correr: lo que solo se compila vuelve a correr su proyecto; la prueba que cambió corre siempre hasta que se sepa qué usa" || bad "correr: dio por buena una prueba que cambió, o ignoró lo que se compila; got: $r"

r="$(tras src/uno.sh --integrar)|$(corre --integrar)|$(corre --completa)"
[ "$r" = "A ||A B " ] \
  && ok "correr --integrar: corre completo el proyecto donde algo cambió y omite los demás; --completa no omite nada" || bad "correr --integrar: corrió suelta, corrió de más o --completa omitió algo; got: $r"

echo a1 > "$CR/fallan"; echo z > "$CRR/src/uno.sh"; echo z > "$CRR/src/leido.sh"; r="$(corre)$(cat "$CR/rc")"; r="$r|$(corre)"; r="$r$(cat "$CR/rc")"; o="$(cat "$CR/dijo")"; : > "$CR/fallan"; r="$r|$(corre)|$(corre)"
corre >/dev/null; echo y > "$CRR/src/uno.sh"; echo y > "$CRR/src/lista/z.txt"; echo a1 > "$CR/fallan"; r="$r/$(DICE=/dev/null corre --integrar)"; : > "$CR/fallan"; r="$r|$(corre)"
echo a1 > "$CR/fallan"; r="$r/$(corre --completa)"; rm -rf "$CR/verde"; r="$r|$(corre --integrar)"; : > "$CR/fallan"; r="$r|$(corre)"
printf 'a1\na9\n' > "$CR/fallan"; rm -rf "$CR/verde"; r="$r/$(corre --integrar)"; : > "$CR/fallan"; r="$r|$(corre)"
[ "$r" = "a1 1|a1 1|a1 |/A |A /A B |A B |a1 /A B |A " ] && printf '%s' "$o" | grep -A1 FALLIDOS | grep -q '· A: a1' \
  && ok "correr: la que falla se dice por su nombre y se corre otra vez hasta que pase, sin repetir a las que sí pasaron; si el proyecto no dice cuál, o dice una que no se conoce, todas las suyas" || bad "correr: guardó como verde una que falló, o le quitó el suyo a una que pasó; got: $r / $o"

rm -rf "$CR/verde"; printf 'a1\nb1\n' > "$CR/omiten"; r="$(corre)"; o="$(cat "$CR/dijo")"; r="$r|$(corre)|$(corre --integrar)"; : > "$CR/omiten"; r="$r|$(corre)|$(corre)"; rm -rf "$CR/verde"; echo a9 > "$CR/omiten"; corre >/dev/null; : > "$CR/omiten"; r="$r/$(corre)"
[ "$r" = "A B |a1 B |a1 B |a1 B |/A " ] && printf '%s' "$o" | grep -q '2 dijeron SKIP' \
  && ok "correr: la que dijo SKIP no queda como ya pasada: vuelve a correr hasta que aquí se pueda; si no se sabe cuál fue, ninguna de su proyecto" || bad "correr: guardó como verde una que se omitió; got: $r / $o"

# en A, a1 siempre se corre: primero porque dice SKIP, luego porque usa la red. Cambian: nada, lo que usa a2, lo que usa a1
sin_mover() { rm -rf "$CR/verde"; corre --integrar >/dev/null; echo "$(corre --integrar)|$(tras src/dos.sh --integrar)|$(tras src/uno.sh --integrar)|$(corre --integrar)"; }
echo a1 > "$CR/omiten"; r="$(sin_mover)"; : > "$CR/omiten"; r="$r|$(corre --integrar)|$(corre --integrar)"; perl -pi -e 's/^UNIDAD\ta1\t.*/$& ?/' "$CRR/docs/registro-pruebas.tsv"; r="$r/$(sin_mover)"; cr_reg; corre >/dev/null
[ "$r" = "a1 |A B |A |a1 |a1 |/a1 |A B |A |a1 " ] \
  && ok "correr --integrar: una prueba que siempre se corre no arrastra a su proyecto si ahí nada cambió; si algo cambió, corre completo" || bad "correr --integrar: repitió un proyecto donde nada cambió, o no corrió completo uno donde sí; got: $r"

cr_reg "UNIDAD	b1	src/dos.sh ?
"; r="$(corre)|$(corre)"; cr_reg ""; r="$r|$(corre)|$(corre)"
[ "$r" = "B |B |B |B " ] \
  && ok "correr: una prueba de la que no se sabe todo lo que usa, o sin renglón, corre siempre" || bad "correr: omitió una prueba sin saber qué usa; got: $r"

# al terminar dice qué falta por auditar. La copia trae una sonda que truena
CS2="$CR/rota"; cp -R "$SCRIPT_DIR/skills/estandar-pruebas" "$CS2"; echo 'echo "sonda: tronó"; exit 3' > "$CS2/sonda-registro.sh"
sondea() { ( cd "$CRR" && bash "$1/correr-pruebas.sh" --cache-dir "$CR/verde" ) 2>&1; echo "salió $?"; }
cr_reg; echo h-b1-cambiada > "$CRR/t/b1.sh"; o="$(sondea "$SCRIPT_DIR/skills/estandar-pruebas")"; echo b1 > "$CR/fallan"; o2="$(sondea "$SCRIPT_DIR/skills/estandar-pruebas")"
o3="$(sondea "$CS2")"; : > "$CR/fallan"; o4="$(sondea "$CS2")"; mv "$CRR/docs/registro-pruebas.tsv" "$CR/reg"; o5="$(sondea "$CS2")"; mv "$CR/reg" "$CRR/docs/registro-pruebas.tsv"; echo h-b1 > "$CRR/t/b1.sh"
case "$o$o2" in *"no se sabe qué falta"*) false ;; esac && case "$o" in *"0 fallidos"*"3 pruebas vivas · 2 auditadas"*"salió 0") true ;; *) false ;; esac && case "$o2" in *"1 fallidos"*"2 auditadas"*"salió 1") true ;; *) false ;; esac \
  && ok "correr: al terminar dice cuántas pruebas faltan por auditar, pase o falle la batería" || bad "correr: no dijo qué falta por auditar, o eso cambió el resultado; got: $o / $o2"

case "$o3" in *"sonda: tronó"*"no se sabe qué falta por auditar"*"salió 1") true ;; *) false ;; esac && case "$o4" in *"sonda: tronó"*"no se sabe"*"salió 0") true ;; *) false ;; esac \
  && case "$o5" in *sonda*) false ;; *"3 corridos"*"salió 0") true ;; *) false ;; esac \
  && ok "correr: si la sonda truena se dice y el resultado de las pruebas queda igual; en un repo sin registro no se corre" || bad "correr: calló que la sonda tronó, dejó que cambiara el resultado, o la corrió sin registro; got: $o3 / $o4 / $o5"

# el adaptador de este repo, con un test-brain.sh de juguete que anota lo que le piden
CX="$CR/cortex"; mkdir -p "$CX/.claude" "$CX/docs" "$CX/brain/tests/secciones/p" "$CX/brain/hooks"; cp "$SCRIPT_DIR/../.claude/estandar-pruebas-adaptador.sh" "$CX/.claude/"; git -C "$CX" init -q
echo 'echo "$@" >> "$CR/corrio"' > "$CX/brain/test-brain.sh"; : > "$CX/brain/tests/arranque.sh"; echo "bad 'uno'" > "$CX/brain/tests/secciones/p/s1.sh"; echo "bad 'dos'" > "$CX/brain/tests/secciones/p/s2.sh"; echo 1 > "$CX/brain/hooks/h.sh"
( cd "$CX"; perl -pi -e "s/'(uno|dos)'/\x22\$1\x22/" brain/tests/secciones/p/*.sh; . .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas | awk -F'\t' '{ print $0 "\tQ1\tCONSERVAR\tcorrido\tx\tp/" ($2 == "uno" ? "s1" : "s2") } END { print "UNIDAD\tp/s1\tbrain/hooks/h.sh\nUNIDAD\tp/s2\t~brain/tests/arranque.sh" }' > docs/registro-pruebas.tsv ); CRR="$CX"
r="$(corre)|$(corre)|$(tras brain/hooks/h.sh)|$(tras brain/hooks/h.sh --integrar)|$(tras brain/tests/arranque.sh)"
[ "$r" = "p ||brain/tests/secciones/p/s1.sh |p |brain/tests/secciones/p/s2.sh " ] \
  && ok "correr: en cortex, cambiar un hook corre nada más las secciones que lo usan; al integrar, su proyecto" || bad "correr: en cortex corrió de más o de menos; got: $r"

# la suite de este repo con tres secciones de juguete: el nombre que entrega tiene que ser el de la unidad, que es con el que compara el corredor
SU="$CR/suite/brain"; mkdir -p "$SU/tests/secciones/p"; for f in "$SCRIPT_DIR"/*; do [ "${f##*/}" = tests ] || ln -s "$f" "$SU/"; done; ln -s "$SCRIPT_DIR/tests/arranque.sh" "$SU/tests/"
echo 'ok "bien"' > "$SU/tests/secciones/p/bien.sh"; echo 'ok "algo"; exit 0' > "$SU/tests/secciones/p/corta.sh"; echo "bad 'mal'" > "$SU/tests/secciones/p/mal.sh"; echo 'ok "algo"; echo "  SKIP: aquí no"' > "$SU/tests/secciones/p/omite.sh"
r="$(cd "$CR/suite"; for a in p brain/tests/secciones/p/mal.sh; do : > "$CR/f"; FALLARON="$CR/f" bash brain/test-brain.sh $a >/dev/null 2>&1; tr '\n' ' ' < "$CR/f"; done; SALTARON="$CR/f2" bash brain/test-brain.sh p >/dev/null 2>&1; cat "$CR/f2")"
[ "$r" = "p/corta p/mal p/mal p/omite" ] \
  && ok "correr: la suite entrega cuáles secciones fallaron y cuáles omitieron algo, con el nombre de su unidad; también la que se cortó" || bad "correr: la suite no dijo cuál falló o cuál omitió, o señaló a una que pasó; got: $r"
