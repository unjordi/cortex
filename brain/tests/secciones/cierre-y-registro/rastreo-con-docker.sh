echo ""
echo "== (rastreo) los dos rastreos completos, con Docker, sobre repos de juguete =="
# Lo que usa.py recibe aquí sale de una corrida de verdad, no de una traza guardada. Los contenedores bajan sus paquetes de la red.
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  RD="$(mktemp -d "$FAKEHOME/rastreo.XXXXXX")"; RDN="$RD/net"; cp -R "$SCRIPT_DIR/tests/fixtures/uso-dotnet/repo" "$RDN"; git -C "$RDN" init -q; mv "$RDN/App.Tests" "$RDN/Las Pruebas"
  # una clase que omite un caso, dentro de otra que no omite nada
  echo 'using Xunit; namespace App.Tests; public class FueraTests { [Fact] public void Bien() => Assert.True(true); public class Vacia { [Fact] public void Bien() => Assert.True(true); [Fact(Skip = "aquí no se puede")] public void Omitida() => Assert.True(true); } }' > "$RDN/Las Pruebas/FueraTests.cs"
  r="$( cd "$RDN"; export ESTANDAR_PRUEBAS_DIR="$SCRIPT_DIR/skills/estandar-pruebas"; . "$ESTANDAR_PRUEBAS_DIR/adaptador-dotnet.sh"; us=(); while IFS= read -r u; do us+=("$u"); done < <(adaptador_unidades | cut -f3 | sort -u); adaptador_rastrear "${us[@]}" 2>"$RD/err"; echo "rc $?" )"
  usa_rd() { printf '%s\n' "$r" | awk -F'\t' -v u="$1" '$1 == u { print $2 }'; }
  A="Las Pruebas/App.Tests.csproj:App.Tests"; sin_red() { ! grep -q 'no pude preparar el contenedor' "$RD/err" || echo "  SKIP rastreo de $1: el contenedor no pudo bajar sus paquetes"; }
  if [ -n "$(sin_red C#)" ]; then sin_red C#; else
  { [ "$(printf '%s\n' "$r" | tail -n 1)" = "rc 1" ] && [ -z "$(usa_rd "$A.RotaTests")" ] && grep -q 'App.Tests.RotaTests no corrió completa' "$RD/err"; } \
    && case " $(usa_rd "$A.PrecioTests") " in *" ?"*|*" App/SinPrueba.cs "*) false ;; " App/Precio.cs App/TasasDeArchivo.cs App/tasas.json Las%20Pruebas/Base/ConPrecio.cs Las%20Pruebas/PrecioTests.cs "*) true ;; *) false ;; esac \
    && ok "rastreo: en C#, de la clase que pasa dice qué código y qué datos usa; de la que falla no dice nada, y avisa cuál fue" \
    || bad "rastreo: en C# inventó lo que usa la que falla, o perdió o dio de más en la que pasa; got: $r / $(tail -n 3 "$RD/err")"
  case "$(usa_rd "$A.FueraTests")|$(usa_rd "$A.FueraTests+Vacia")" in *"?"*"|"*) false ;; "Las%20Pruebas/FueraTests.cs"*"|"*" ?") true ;; *) false ;; esac \
    && ok "rastreo: en C#, la clase anidada que omitió un caso queda marcada para correrse siempre; la que la contiene, no" || bad "rastreo: en C# dio por vista una clase que omitió casos, o marcó a otra; got: $r"
  fi

  # el de cortex, sobre este mismo cerebro con tres secciones de juguete y un archivo que git ignora (estado-cerebro-comun.sh y el
  # MANIFEST los lee el arranque en todas)
  RDC="$RD/cortex"; mkdir -p "$RDC"; ( cd "$SCRIPT_DIR/.." && tar -cf - .claude/estandar-pruebas-adaptador.sh brain/hooks brain/skills brain/test-brain.sh brain/tests/arranque.sh brain/tests/rastrear.sh brain/tests/rastrear.adentro.sh ) | tar -xf - -C "$RDC"
  S="$RDC/brain/tests/secciones/p"; mkdir -p "$S"; echo .env > "$RDC/.gitignore"; echo CLAVE=x > "$RDC/.env"; echo dato > "$RDC/brain/hooks/año nuevo.txt"; git -C "$RDC" init -q
  echo '[ ! -e "$SCRIPT_DIR/../.env" ] && bash "$SCRIPT_DIR/hooks/bien.sh" "$(cat "$SCRIPT_DIR/hooks/año nuevo.txt")" && ok "bien" || bad mal' > "$S/bien.sh"; echo '[ "$1" = dato ]' > "$RDC/brain/hooks/bien.sh"
  echo 'cat "$SCRIPT_DIR/hooks/bien.sh" >/dev/null; bad mal' > "$S/mal.sh"; echo 'ok "algo"; echo "  SKIP: aquí no se corre $SCRIPT_DIR/tests/solo-mac.test.sh, que no es $SCRIPT_DIR/tests/secciones/p/bien.sh"' > "$S/omite.sh"
  echo 'bash "$B/hooks/solo-mac.sh"' > "$RDC/brain/tests/solo-mac.test.sh"; echo : > "$RDC/brain/hooks/solo-mac.sh"
  r="$(cd "$RDC"; bash brain/tests/rastrear.sh p 2>"$RD/err"; echo "rc $?"; bash brain/tests/rastrear.sh p/omite p/no-existe 2>&1 | grep 'no existe'; echo "rc ${PIPESTATUS[0]}")"
  if [ -n "$(sin_red cortex)" ]; then sin_red cortex; else
  { [ "$(printf '%s\n' "$r" | grep -v '^p/')" = "rc 1
[rastrear] no existe brain/tests/secciones/p/no-existe.sh
rc 1" ] && [ "$(usa_rd p/bien | tr ' ' '\n' | grep '^brain/hooks' | grep -vE 'estado-cerebro-comun|MANIFEST' | tr '\n' ' ')" = "brain/hooks/año%20nuevo.txt brain/hooks/bien.sh " ] && [ -z "$(usa_rd p/mal)" ] && grep -q 'p/mal falló bajo el rastreo' "$RD/err"; } \
    && case " $(usa_rd p/omite)" in *" brain/hooks/bien.sh "*) false ;; *" brain/hooks/solo-mac.sh "*" ?") true ;; *) false ;; esac \
    && ok "rastreo: en cortex dice qué usa la sección que pasa, marca la que omitió, con lo que prueba en otro sistema, y avisa de la que falla o no existe; lo que git ignora no entra al contenedor" \
    || bad "rastreo: en cortex perdió lo que usa una sección, calló una que falló o que no existe, o metió al contenedor lo que git ignora; got: $r / $(tail -n 3 "$RD/err")"
  fi
else echo "  SKIP rastreo de C# y de cortex: sin Docker"; fi
