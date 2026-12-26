echo ""
echo "== (usa) qué archivos del repo usa cada prueba: de ahí sale qué volver a correr y qué código no defiende nadie =="
# El repo de juguete usa cada archivo de una manera, y traza.log es lo que strace vio al correrlo (fixtures/uso/capturar.sh la rehace).
US="$(mktemp -d "$FAKEHOME/uso.XXXXXX")"; US="$(cd "$US" && pwd -P)"; cp -R "$SCRIPT_DIR/tests/fixtures/uso/repo/." "$US"
for f in traza traza-red traza-clon; do sed "s#</w\([/>]\)#<$US\1#g" "$SCRIPT_DIR/tests/fixtures/uso/$f.log" | gzip > "$FAKEHOME/$f.gz"; done; git -C "$US" init -q; git -C "$US" add -A
usa() { ( cd "$US" && printf "$1" | python3 "$SCRIPT_DIR/skills/estandar-pruebas/usa.py" ); }

r="$(usa "u1\t$FAKEHOME/traza.gz\t-\t-\n")"
[ "$r" = "u1	carga.sh con%20espacio/nota.txt config.json corre.sh cotización.sh datos/1.txt datos/2.txt datos/3.txt directo.sh fijos/1.txt fijos/2.txt fijos/3.txt hooks/copiado-y-corrido.sh prueba.sh ~LEEME.md ~hooks/solo-copiado.sh ~solo-buscado.sh ~solo-revisa.sh @datos @fijos @hooks" ] \
  && ok "usa: lo que la prueba ejecuta, o lee sin ser programa, lo defiende; lo que solo lee o copia vuelve a correrla y no más; lo que no toca, no sale, ni lo de afuera que nada más se llama igual; y si lista una carpeta, o la defiende completa, le importa lo que entre ahí" \
  || bad "usa: tomó por defendido algo que no ejecuta, o perdió un archivo que sí usa; got: $r"

# con varios procesos a la vez, strace parte cada llamada en dos renglones; aquí, todas las de la misma traza
ut="$r"; gzip -dc "$FAKEHOME/traza.gz" | perl -pe 's/^(\d+ )(openat\(.*)\) +(= .*)$/$1$2 <unfinished ...>\n$1<... openat resumed>)             $3/' | gzip > "$FAKEHOME/partida.gz"; n="$(gzip -dc "$FAKEHOME/partida.gz" | grep -c 'unfinished')"
r="$(usa "u1\t$FAKEHOME/partida.gz\t-\t-\n")"; r2="$(usa "u4\t$FAKEHOME/traza-clon.gz\t-\t-\n")"
[ "$n" -gt 10 ] && [ "$r" = "$ut" ] \
  && ok "usa: con procesos a la vez, da lo mismo que uno por uno: no pierde las carpetas que revisa ni toma lo que escribe por algo que lee" || bad "usa: con las llamadas partidas perdió una carpeta o cambió lo que usa; got: $r"
[ "$r2" = "u4	clonado.sh hooks/copiado-y-corrido.sh" ] \
  && ok "usa: lo que corre desde un git clone del repo cuenta como del repo, aunque nadie abra el original" || bad "usa: perdió lo que corre desde un clon del repo; got: $r2"

echo 'aquí no hay con qué correr nadie-lo-usa.sh' > "$FAKEHOME/omitida.sh"
r="$(usa "u2\t$FAKEHOME/traza.gz\t-\t$FAKEHOME/omitida.sh\n")"
r2="$(usa "u3\t$FAKEHOME/traza-red.gz\t-\t-\n")|$(usa "u5\t-\t-\t?\n")"
case "$r" in *" nadie-lo-usa.sh "*" ?") [ "$r2" = "u3	config.json red.sh ?|u5	?" ];; *) false;; esac \
  && ok "usa: la prueba que aquí se omitió, y la que se conectó a la red, quedan marcadas para correrse siempre, también si no se halla el archivo de la omitida; si se halla, cuentan los que nombra" || bad "usa: dio por visto todo lo que usa una prueba que se omitió o que usa la red; got: $r / $r2"

# En C# lo que se ejecuta lo dice coverlet; cobertura.xml es la de una clase del repo de juguete (fixtures/uso-dotnet/capturar.sh la rehace).
UN="$(mktemp -d "$FAKEHOME/net.XXXXXX")"; UN="$(cd "$UN" && pwd -P)"; cp -R "$SCRIPT_DIR/tests/fixtures/uso-dotnet/repo/." "$UN"; git -C "$UN" init -q; git -C "$UN" add -A
sed -e "s#filename=\"w/#filename=\"${UN#/}/#" -e "s#<source>/w/#<source>$UN/#" "$SCRIPT_DIR/tests/fixtures/uso-dotnet/cobertura.xml" > "$FAKEHOME/cobertura.xml"
r="$( cd "$UN" && printf 'c1\t-\t%s\t-\n' "$FAKEHOME/cobertura.xml" | python3 "$SCRIPT_DIR/skills/estandar-pruebas/usa.py" )"
[ "$r" = "c1	App/Precio.cs App/TasasDeArchivo.cs App.Tests/Base/ConPrecio.cs App.Tests/PrecioTests.cs" ] \
  && ok "usa: en C# defiende el código que la clase ejecutó, con lo que vive en otro archivo de pruebas; lo compilado que no corrió, no" \
  || bad "usa: en C# dio por defendido lo que no corrió, o perdió lo que sí; got: $r"

# coverlet guarda los datos de cada ensamblado al terminar el proceso, y puede perder los de uno: la misma cobertura con App en ceros, y App.dll
# cargado por el proceso. El proceso lee también tasas.json, de donde lo dejó la compilación.
perl -0pe 's{(<package name="App" .*?</package>)}{ $1 =~ s/hits="\d+"/hits="0"/gr }se' "$FAKEHOME/cobertura.xml" > "$FAKEHOME/perdida.xml"
printf '1 openat(AT_FDCWD<%s>, "App.dll", O_RDONLY) = 3<%s/bin/App.dll>\n1 openat(AT_FDCWD<%s>, "tasas.json", O_RDONLY) = 3<%s/App.Tests/bin/tasas.json>\n' "$UN" "$UN" "$UN" "$UN" | gzip > "$FAKEHOME/carga.gz"
r="$( cd "$UN" && printf 'c1\t%s\t%s\t-\n' "$FAKEHOME/carga.gz" "$FAKEHOME/perdida.xml" | python3 "$SCRIPT_DIR/skills/estandar-pruebas/usa.py" )"
[ "$r" = "c1	App/tasas.json App.Tests/Base/ConPrecio.cs App.Tests/PrecioTests.cs ~App/Precio.cs ~App/SinPrueba.cs ~App/TasasDeArchivo.cs" ] \
  && ok "usa: en C#, si de un ensamblado que se cargó no llegó ningún dato, sus archivos vuelven a correr la clase, sin darlos por defendidos; y cuenta el dato que lee de la carpeta de compilados" \
  || bad "usa: en C# perdió los archivos de un ensamblado sin datos o un dato copiado al compilar, o los dio por defendidos; got: $r"

# Las unidades que da cada adaptador son lo que se le pide correr y rastrear: a toda prueba listada le toca una.
r="$( cd "$SCRIPT_DIR/.." && . .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas | cut -f1 > "$FAKEHOME/l"; adaptador_unidades > "$FAKEHOME/u"; cut -f1 "$FAKEHOME/u" | cmp -s "$FAKEHOME/l" - && [ -s "$FAKEHOME/l" ] && echo casan
  cut -f3 "$FAKEHOME/u" | sort -u | while IFS= read -r u; do [ -f "brain/tests/secciones/$u.sh" ] || echo "sin archivo: $u"; done )"
r2="$( cd "$UN" && . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_unidades | cut -f2,3 | tr '\t\n' ' |' )"
r3="$( cd "$SCRIPT_DIR/tests/fixtures/repo-dotnet" && . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_unidades | cut -f3 | grep Vacia | sort -u )"
[ "$r" = casan ] && [ "$r2" = "App.Tests App.Tests/App.Tests.csproj:App.Tests.PrecioTests|App.Tests App.Tests/App.Tests.csproj:App.Tests.RotaTests|" ] && [ "$r3" = "App.Tests/App.Tests.csproj:App.Tests.Pantallas.ListaTests+Vacia" ] \
  && ok "adaptadores: a cada prueba le toca la unidad que la corre: su sección en cortex, su clase en C# (también anidada)" \
  || bad "adaptadores: una prueba quedó sin unidad o con una que no existe; got: $r / $r2 / $r3"

echo 'public interface IOtra { }' > "$UN/App/Otra interfaz año.cs"; r="$( cd "$UN" && . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_listar_proyectos | cut -f3 | tr ' ' '\n' | grep '^App/' | LC_ALL=C sort | tr '\n' ' ' )"
[ "$r" = "App/App.csproj App/ITasas.cs App/Otra%20interfaz%20año.cs App/Precio.cs App/SinPrueba.cs App/TasasDeArchivo.cs App/tasas.json " ] \
  && ok "adaptadores: en C#, lo que se compila con las pruebas incluye lo del proyecto que referencian, también los nombres con espacio o acento" || bad "adaptadores: en C# perdió un archivo que se compila con las pruebas; got: $r"

# Correr sueltas unas clases de C#. dotnet contesta lo que dijo el de verdad (fixtures/uso-dotnet/capturar-corridas.sh lo rehace); en "pidio" queda
# cada llamada. Comun es una clase base: sus pruebas corren con el nombre de quien la hereda, y pedirla sola da "ninguna coincide" y sale bien.
DN="$(mktemp -d "$FAKEHOME/dn.XXXXXX")"; export DN; DNF="$SCRIPT_DIR/tests/fixtures/uso-dotnet/corridas"; export DNF
cat > "$DN/dotnet" <<'D'
#!/bin/bash
echo "$*" >> "$DN/pidio"
case "$*" in *--filter*RotaTests*) cat "$DNF/dos.txt"; exit 1 ;; *--filter*PrecioTests*) cat "$DNF/una.txt" ;; *--filter*) cat "$DNF/ninguna.txt" ;; *) [ "$(cat "$DN/completo")" = bien ] || { cat "$DNF/completa.txt"; exit 1; } ;; esac
D
chmod +x "$DN/dotnet"
dn() { : > "$DN/pidio"; : > "$DN/f"; echo "$1" > "$DN/completo"; shift; local a=(); for u in "$@"; do a+=("App.Tests/App.Tests.csproj:App.Tests.$u"); done     # dn <cómo le va al proyecto completo> <clase>…
  ( . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; PATH="$DN:$PATH" FALLARON="$DN/f" adaptador_correr "${a[@]}" ) >/dev/null 2>&1; echo "$? $(grep -c . "$DN/pidio") $(sed 's/.*Tests\.//' "$DN/f" | tr '\n' ' ')"; }
r="$(dn mal PrecioTests)|$(dn mal PrecioTests RotaTests)|$(dn mal PrecioTests Comun)|$(dn bien PrecioTests Comun)"
[ "$r" = "0 1 |1 1 RotaTests |1 2 Comun |0 2 " ] \
  && ok "adaptadores: en C# corre solo las clases pedidas y dice cuál falló; de una clase base corre el proyecto, donde están las que la heredan" \
  || bad "adaptadores: en C# dio por buena una clase de la que no corrió nada, o culpó a otra; got: $r"
