echo ""
echo "== (llenar) la máquina llena su parte del registro, y un cambio que toca código sin prueba no se cierra =="
# Un repo con dos pruebas, cada una en su sección, que se llama igual; la que lleva guion va en la de lo que está antes ("suma-doble", en suma).
# Su adaptador cumple el contrato con el rastreo de mentiras: usos.tsv dice qué usa cada sección, y pedidas anota cuáles se mandó mirar; una que
# no está en usos.tsv es una que falló al rastrearla.
SONDA="$SCRIPT_DIR/skills/estandar-pruebas/sonda-registro.sh"; LL="$(mktemp -d "$FAKEHOME/llenar.XXXXXX")"; REGL="$LL/docs/registro-pruebas.tsv"
mkdir -p "$LL/.claude" "$LL/tests" "$LL/src/lista" "$LL/iconos"; echo a > "$LL/src/lista/a.txt"; git -C "$LL" init -q
cat > "$LL/.claude/estandar-pruebas-adaptador.sh" <<'A'
adaptador_listar_pruebas() { local f; for f in tests/*.sh; do printf '%s\t%s\n' "$(cksum < "$f" | cut -d' ' -f1)" "$(basename "$f" .sh)"; done; }
adaptador_unidades() { adaptador_listar_pruebas | awk -F'\t' '{ s = $2; sub(/-.*/, "", s); print $1 "\tunico\t" s }'; }
adaptador_rastrear() { local u mal=0; for u in "$@"; do echo "$u" >> ../pedidas; grep "^$u$(printf '\t')" ../usos.tsv || mal=1; done; return $mal; }
adaptador_codigo() { grep -v '^tests/' || true; }
A
echo 'suma 2 y 2' > "$LL/tests/suma.sh"; echo 'resta' > "$LL/tests/resta.sh"
for f in suma resta "con espacio" nadie; do echo "echo $f" > "$LL/src/$f.sh"; done; echo 'public interface IReloj { int Hora(); }' > "$LL/src/IReloj.cs"
echo 'public class Reloj { public int Hora() => 1; }' > "$LL/src/Reloj.cs"; echo x > "$LL/iconos/a.svg"; echo doc > "$LL/LEEME.md"; echo '.claude/' > "$LL/.gitignore"
printf 'suma\tsrc/suma.sh src/con%%20espacio.sh ~src/nadie.sh ~LEEME.md\nresta\tsrc/resta.sh @src/lista\n' > "$FAKEHOME/usos.tsv"
git -C "$LL" add -A; git -C "$LL" -c user.name=t -c user.email=t@t commit -qm base
sonda() { : > "$FAKEHOME/pedidas"; ( cd "$LL" && bash "$SONDA" "$@" 2>&1 ); }
columna() { awk -F'\t' -v p="$1" -v n="$2" '$1 != "UNIDAD" && $2 == p { print $n }' "$REGL"; }     # columna <prueba> <n>
usa() { awk -F'\t' -v u="$1" '$1 == "UNIDAD" && $2 == u { print $3 }' "$REGL"; }            # los archivos que el registro le anota a una sección
audita() { perl -pi -e 'my @f = split /\t/, $_, -1; if ($f[0] ne "UNIDAD" && $f[1] eq "'"$1"'") { @f[2, 3, 5] = ("Q1,Q2", "CONSERVAR", "'"$2"'"); $_ = join "\t", @f }' "$REGL"; }

o="$(sonda --llenar)"; rc=$?
[ "$rc" = 0 ] && [ "$(usa suma)|$(usa resta)|$(columna suma 7)|$(columna suma 5)" = "src/suma.sh src/con%20espacio.sh ~src/nadie.sh ~LEEME.md|src/resta.sh @src/lista|suma|corrido" ] && [ -z "$(columna suma 3)$(columna suma 4)" ] \
  && sonda --informar | grep -q "2 pruebas vivas · 0 auditadas · 2 sin auditar" \
  && ok "llenar: en un repo sin registro crea un renglón por prueba, dice en qué sección corre y qué usa esa sección, y ninguna cuenta como auditada" || bad "llenar: el primer registro salió mal o dio algo por auditado (rc=$rc); got: $o / $(cat "$REGL")"

r="$(cd "$LL" && bash "$SONDA" --sin-prueba 2>"$FAKEHOME/informa" | tr '\n' ' ')|$(sed -n 's/^  · //p' "$FAKEHOME/informa" | tr '\n' ' ')"
[ "$r" = "src/Reloj.cs src/nadie.sh |.gitignore iconos/a.svg src/IReloj.cs src/lista/a.txt " ] \
  && ok "sin prueba: lista el código que ninguna prueba ejecuta, aunque alguna lo lea; lo que no tiene nada que ejecutar va aparte, y un .md no sale" || bad "sin prueba: escondió código sin prueba o listó lo que no se puede probar; got: $r"

audita suma "alguien suma"; audita resta "alguien resta"; echo 'suma 3 y 3' > "$LL/tests/suma.sh"; o="$(sonda --llenar)"; p="$(tr '\n' ' ' < "$FAKEHOME/pedidas")"
[ "$p" = "suma " ] && [ "$(columna suma 1)" = "$(cksum < "$LL/tests/suma.sh" | cut -d' ' -f1)" ] && [ -z "$(columna suma 3)$(columna suma 4)" ] && [ "$(columna suma 6)|$(columna resta 4)" = "alguien suma|CONSERVAR" ] \
  && ok "llenar: la prueba que cambió vuelve a quedar sin auditar y conserva su caso de uso; a las demás no se les toca nada ni se vuelven a correr" \
  || bad "llenar: dio por auditada una prueba que cambió, o rehízo las que no; miró: $p; got: $(cat "$REGL")"

audita suma "alguien suma"; git -C "$LL" add -A; git -C "$LL" -c user.name=t -c user.email=t@t commit -qm dos; echo 'echo otra' > "$LL/src/con espacio.sh"
o="$(sonda --llenar --desde HEAD)"; p="$(tr '\n' ' ' < "$FAKEHOME/pedidas")"; git -C "$LL" checkout -q src
echo b > "$LL/src/lista/a.txt"; o="$(sonda --llenar --desde HEAD)"; p="$p| $(tr '\n' ' ' < "$FAKEHOME/pedidas")"; echo b > "$LL/src/lista/b.txt"; o="$(sonda --llenar --desde HEAD)"; p="$p| $(tr '\n' ' ' < "$FAKEHOME/pedidas")| $(columna suma 4)"
[ "$p" = "suma | | resta | CONSERVAR" ] \
  && ok "llenar --desde: vuelve a mirar solo las pruebas que usan algo que cambió, o que listan una carpeta donde entró un archivo, sin quitarles lo auditado" || bad "llenar --desde: miró de más, de menos, o borró la auditoría; got: $p"
git -C "$LL" checkout -q src; rm "$LL/src/lista/b.txt"

# el cierre: <las que ya estaban> y <lo que toca el PR>
viejas="$FAKEHOME/viejas"; toca="$FAKEHOME/toca"; ( cd "$LL" && . .claude/estandar-pruebas-adaptador.sh && adaptador_listar_pruebas ) > "$viejas"
cierre() { printf '%s\n' "$@" > "$toca"; sonda --cierre "$viejas" --tocados "$toca"; }
o="$(cierre src/suma.sh "src/con espacio.sh" src/IReloj.cs iconos/a.svg LEEME.md tests/suma.sh)"; rc=$?; r="$(printf '%s\n' "$o" | sed -n '/no detienen (/,$s/^  · //p' | tr '\n' ' ')"; o="$(cierre LEEME.md)" && r="$r|$(printf '%s' "$o" | grep -c 'no detienen')"; o2="$(cierre src/suma.sh src/nadie.sh)"; rc2=$?
[ "$rc" = 0 ] && [ "$r" = "src/IReloj.cs iconos/a.svg |0" ] && [ "$rc2" = 1 ] && printf '%s' "$o2" | grep -q '· src/nadie.sh' && ! printf '%s' "$o2" | grep -q '· src/suma.sh' \
  && ok "cierre: se detiene si el PR toca código que ninguna prueba defiende, y dice cuál; lo que no tiene nada que ejecutar solo se informa, y la documentación ni eso" \
  || bad "cierre: dejó pasar código sin prueba, detuvo lo que sí la tiene o no informó lo demás (rc=$rc/$rc2); got: $r / $o / $o2"

echo 'nueva' > "$LL/tests/nueva.sh"; printf 'nueva\tsrc/nadie.sh\n' >> "$FAKEHOME/usos.tsv"; sonda --llenar >/dev/null; o="$(cierre src/nadie.sh)"; rc=$?; audita nueva ""; o2="$(cierre src/nadie.sh)"; rc2=$?; audita nueva "alguien estrena nadie"; o3="$(cierre src/nadie.sh)"; rc3=$?
[ "$rc$rc2$rc3" = 110 ] && printf '%s' "$o" | grep -q 'Sin auditar (1)' && printf '%s' "$o2" | grep -q 'falta su caso de uso' \
  && ok "cierre: la prueba nueva pide su auditoría y su caso de uso; con las dos, el código que estrena ya cuenta como defendido" || bad "cierre: una prueba nueva entró sin auditar o sin caso (rc=$rc$rc2$rc3); got: $o / $o2 / $o3"

echo 'falla' > "$LL/tests/rota.sh"; o="$(sonda --llenar)"; rc=$?
r="$(usa rota)|$(columna rota 5)"; cp "$REGL" "$FAKEHOME/antes"; echo 'adaptador_rastrear() { return 125; }' >> "$LL/.claude/estandar-pruebas-adaptador.sh"; o2="$(sonda --llenar --todo)"; rc2=$?; perl -ni -e 'print unless /return 125/' "$LL/.claude/estandar-pruebas-adaptador.sh"
[ "$rc" = 1 ] && [ "$r" = "?|leido" ] && printf '%s' "$o" | grep -q 'de 1 unidades no se pudo ver qué usan' && [ "$rc2" = 2 ] && cmp -s "$REGL" "$FAKEHOME/antes" \
  && ok "llenar: de una prueba que falla no inventa qué usa, la marca con ?; si el rastreo no pudo correr, no toca el registro" || bad "llenar: calló que no pudo mirar una prueba, o vació el registro (rc=$rc/$rc2); got: $o / $r / $o2"
rm "$LL/tests/rota.sh"; perl -ni -e 'print unless /\trota\t/' "$REGL"

echo 'dobla' > "$LL/tests/suma-doble.sh"; perl -pi -e 's/^(suma\t.*)/$1 src\/Reloj.cs/' "$FAKEHOME/usos.tsv"; o="$(sonda --llenar)"; p="$(tr '\n' ' ' < "$FAKEHOME/pedidas")"
r="$(grep -c 'src/suma.sh' "$REGL")|$(columna suma 7) $(columna suma-doble 7)|$(columna suma 4)|$(cd "$LL" && bash "$SONDA" --sin-prueba 2>/dev/null | tr '\n' ' ')"; rm "$LL/tests/suma-doble.sh" "$LL/tests/resta.sh"; sonda --llenar >/dev/null; r="$r|$(usa resta)"
[ "$p" = "suma " ] && [ "$r" = "1|suma suma|CONSERVAR||" ] \
  && ok "llenar: una prueba nueva en una sección que ya estaba la vuelve a mirar, con una sola lista para todas; la lista de una sección que ya no existe se va" \
  || bad "llenar: repitió la lista, no vio lo que estrena la prueba nueva, o dejó una sección que ya no existe; miró: $p; got: $r"
git -C "$LL" checkout -q tests; perl -ni -e 'print unless /\tsuma-doble\t/' "$REGL"; perl -pi -e 's/ src\/Reloj.cs$//' "$FAKEHOME/usos.tsv"

# un registro del formato anterior (con fecha y evidencia), el comentario del encabezado, una retirada y una falla resuelta
h="$(columna suma 1)"; printf '# nota del repo\n%s\tsuma\tQ1,R2\tARREGLADA\tcorrido\t2026-12-24\talguien suma\tQ1 el comando; Q2 lo que imprime\tA1 cae con "no suma"\n77\tvieja\tQ1\tRETIRADA\tcorrido\t2026-12-24\tla cubre suma\nHUECO\t1\tno sumaba\tarreglado\tsuma\t2026-12-24\n' "$h" > "$REGL"
sonda --llenar >/dev/null; r="$(head -n 4 "$REGL")|$(usa suma)"
[ "$r" = "# nota del repo
$h	suma	Q1,R2	ARREGLADA	corrido	alguien suma	suma
77	vieja	Q1	RETIRADA	corrido	la cubre suma	
HUECO	1	no sumaba	arreglado	suma	2026-12-24|src/suma.sh src/con%20espacio.sh ~src/nadie.sh ~LEEME.md" ] \
  && ok "llenar: pasa los renglones de antes al formato corto sin perder ninguno ni lo que se auditó" || bad "llenar: al convertir perdió un renglón o lo auditado; got: $r"
