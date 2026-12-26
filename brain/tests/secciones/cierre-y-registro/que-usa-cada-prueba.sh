echo ""
echo "== (usa) qué archivos del repo usa cada prueba: de ahí sale qué volver a correr y qué código no defiende nadie =="
# El repo de juguete usa cada archivo de una manera, y traza.log es lo que strace vio al correrlo (fixtures/uso/capturar.sh la rehace).
US="$(mktemp -d "$FAKEHOME/uso.XXXXXX")"; US="$(cd "$US" && pwd -P)"; cp -R "$SCRIPT_DIR/tests/fixtures/uso/repo/." "$US"
for f in traza traza-red; do sed "s#</w\([/>]\)#<$US\1#g" "$SCRIPT_DIR/tests/fixtures/uso/$f.log" | gzip > "$FAKEHOME/$f.gz"; done; git -C "$US" init -q; git -C "$US" add -A
usa() { ( cd "$US" && printf "$1" | python3 "$SCRIPT_DIR/skills/estandar-pruebas/usa.py" ); }

r="$(usa "u1\t$FAKEHOME/traza.gz\t-\t-\n")"
[ "$r" = "u1	carga.sh con%20espacio/nota.txt config.json corre.sh datos/ hooks/copiado-y-corrido.sh prueba.sh ~LEEME.md ~hooks/solo-copiado.sh ~solo-buscado.sh ~solo-revisa.sh @hooks" ] \
  && ok "usa: lo que la prueba ejecuta, o lee sin ser programa, lo defiende; lo que solo lee o copia vuelve a correrla y no más; lo que no toca, no sale; y si lista una carpeta, lo dice" \
  || bad "usa: tomó por defendido algo que no ejecuta, o perdió un archivo que sí usa; got: $r"

echo 'aquí no hay con qué correr nadie-lo-usa.sh' > "$FAKEHOME/omitida.sh"
r="$(usa "u2\t$FAKEHOME/traza.gz\t-\t$FAKEHOME/omitida.sh\n")"
r2="$(usa "u3\t$FAKEHOME/traza-red.gz\t-\t-\n")"
case "$r" in *" nadie-lo-usa.sh "*" ?") [ "$r2" = "u3	config.json red.sh ?" ];; *) false;; esac \
  && ok "usa: la prueba que aquí se omitió, y la que se conectó a la red, quedan marcadas para correrse siempre; de la omitida cuentan los archivos que nombra" || bad "usa: dio por visto todo lo que usa una prueba que se omitió o que usa la red; got: $r / $r2"

# En C# lo que se ejecuta lo dice coverlet; cobertura.xml es la de una clase del repo de juguete (fixtures/uso-dotnet/capturar.sh la rehace).
UN="$(mktemp -d "$FAKEHOME/net.XXXXXX")"; UN="$(cd "$UN" && pwd -P)"; cp -R "$SCRIPT_DIR/tests/fixtures/uso-dotnet/repo/." "$UN"; git -C "$UN" init -q; git -C "$UN" add -A
sed -e "s#filename=\"w/#filename=\"${UN#/}/#" -e "s#<source>/w/#<source>$UN/#" "$SCRIPT_DIR/tests/fixtures/uso-dotnet/cobertura.xml" > "$FAKEHOME/cobertura.xml"
r="$( cd "$UN" && printf 'c1\t-\t%s\t-\n' "$FAKEHOME/cobertura.xml" | python3 "$SCRIPT_DIR/skills/estandar-pruebas/usa.py" )"
[ "$r" = "c1	App/Precio.cs App/TasasDeArchivo.cs App.Tests/Base/ConPrecio.cs App.Tests/PrecioTests.cs" ] \
  && ok "usa: en C# defiende el código que la clase ejecutó, con lo que vive en otro archivo de pruebas; lo compilado que no corrió, no" \
  || bad "usa: en C# dio por defendido lo que no corrió, o perdió lo que sí; got: $r"

# coverlet guarda los datos de cada ensamblado al terminar el proceso, y puede perder los de uno: la misma cobertura con App en ceros, y App.dll
# cargado por el proceso.
perl -0pe 's{(<package name="App" .*?</package>)}{ $1 =~ s/hits="\d+"/hits="0"/gr }se' "$FAKEHOME/cobertura.xml" > "$FAKEHOME/perdida.xml"
printf '1 openat(AT_FDCWD<%s>, "App.dll", O_RDONLY) = 3<%s/bin/App.dll>\n' "$UN" "$UN" | gzip > "$FAKEHOME/carga.gz"
r="$( cd "$UN" && printf 'c1\t%s\t%s\t-\n' "$FAKEHOME/carga.gz" "$FAKEHOME/perdida.xml" | python3 "$SCRIPT_DIR/skills/estandar-pruebas/usa.py" )"
[ "$r" = "c1	App.Tests/Base/ConPrecio.cs App.Tests/PrecioTests.cs ~App/Precio.cs ~App/SinPrueba.cs ~App/TasasDeArchivo.cs" ] \
  && ok "usa: en C#, si de un ensamblado que se cargó no llegó ningún dato, sus archivos vuelven a correr la clase, sin darlos por defendidos" \
  || bad "usa: en C# perdió los archivos de un ensamblado sin datos, o los dio por defendidos; got: $r"

# Las unidades que da cada adaptador son lo que se le pide correr y rastrear: a toda prueba listada le toca una.
r="$( cd "$SCRIPT_DIR/.." && . .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas | cut -f1 > "$FAKEHOME/l"; adaptador_unidades > "$FAKEHOME/u"; cut -f1 "$FAKEHOME/u" | cmp -s "$FAKEHOME/l" - && [ -s "$FAKEHOME/l" ] && echo casan
  cut -f3 "$FAKEHOME/u" | sort -u | while IFS= read -r u; do [ -f "brain/tests/secciones/$u.sh" ] || echo "sin archivo: $u"; done )"
r2="$( cd "$UN" && . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_unidades | cut -f2,3 | tr '\t\n' ' |' )"
r3="$( cd "$SCRIPT_DIR/tests/fixtures/repo-dotnet" && . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_unidades | cut -f3 | grep Vacia | sort -u )"
[ "$r" = casan ] && [ "$r2" = "App.Tests App.Tests/App.Tests.csproj:App.Tests.PrecioTests|App.Tests App.Tests/App.Tests.csproj:App.Tests.RotaTests|" ] && [ "$r3" = "App.Tests/App.Tests.csproj:App.Tests.Pantallas.ListaTests+Vacia" ] \
  && ok "adaptadores: a cada prueba le toca la unidad que la corre: su sección en cortex, su clase en C# (también anidada)" \
  || bad "adaptadores: una prueba quedó sin unidad o con una que no existe; got: $r / $r2 / $r3"
