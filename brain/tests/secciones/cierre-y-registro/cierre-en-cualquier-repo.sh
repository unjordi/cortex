# ─────────────────────────────────────────────────────────────────────────────
# Un repo que nunca auditó sus pruebas: lo que se programa de aquí en adelante lleva su fila; lo de antes se cuenta y no estorba. Se corre
# cerrar-slice.sh en --dry-run: si llega a armar el merge, dejó pasar. El foro solo dice que el PR va a develop y que no tiene CI.
echo ""
echo "== (ln) lo nuevo se audita en cualquier repo =="
LN="$(mktemp -d "${TMPDIR:-/tmp}/brain-ln.XXXXXX")"; mkdir -p "$LN/bin" "$LN/repo/tests"; cp -R "$SCRIPT_DIR/skills" "$HOOKS" "$LN/"
printf '#!/bin/sh\nexit 0\n' > "$LN/bin/gitleaks"; printf '#!/bin/sh\ncase "$*" in *baseRefName*) echo develop ;; *checks*) echo "[]" ;; *) exit 1 ;; esac\n' > "$LN/bin/gh"; chmod +x "$LN/bin/"*
ln_git() { git -C "$LN/repo" "$@" >/dev/null 2>&1; }
ln_pon() { echo "echo $1" > "$LN/repo/$1"; ln_git add -A; GIT_AUTHOR_DATE="$(( $(date +%s) - ${2:-0} * 86400 )) +0000" ln_git commit -m "$1"; }     # <archivo> [hace cuántos días]
ln_corte() { sed "s/^CORTE_AUDITORIA=.*/CORTE_AUDITORIA='$1'/" "$SCRIPT_DIR/skills/cerrar-slice/pruebas-del-pr.sh" > "$LN/skills/cerrar-slice/pruebas-del-pr.sh"; }
ln_audita() { (cd "$LN/repo"; mkdir -p docs; . .claude/estandar-pruebas-adaptador.sh; adaptador_listar_pruebas | grep "$1\$" | sed 's/$/	Q1	CONSERVAR	corrido	hoy/' >> docs/registro-pruebas.tsv); ln_git add -A; ln_git commit -m "fila de $1"; }
ln_cierra() { ( cd "$LN/repo"; PATH="$LN/bin:$PATH" bash "$LN/skills/cerrar-slice/cerrar-slice.sh" --id 1 --forge gh --branch "$(git rev-parse --abbrev-ref HEAD)" --dry-run --message x > ../log 2>&1 ) && printf 'entra ' || printf 'no '; sed -n '/^FRENO/,$s/^  · \([^ ]*\).*/\1/p' "$LN/log" | tr '\n' ' '; }     # si entra, y qué lo frena
ln_git init -b develop; ln_git config user.email t@t; ln_git config user.name t; for _t in a b c; do ln_pon tests/$_t.sh 60; done

# Sin adaptador nadie sabe qué pruebas hay ni qué defienden: si el PR trae código o una prueba, se detiene y dice cómo ponerlo; con documentación o
# algo sin nada que ejecutar, no estorba. Tampoco con código escrito antes del corte.
ln_git checkout -b feat/codigo; ln_pon lib.sh; o1="$(ln_cierra)$(sed -n 's/^  · código: //p' "$LN/log")"; ln_git checkout -b feat/guia develop; ln_pon guia.md; ln_pon icono.svg; trae() { git -C "$LN/repo" diff --name-only develop | tr '\n' ' '; }; o1="$o1|$(ln_cierra)$(trae)"
ln_corte "$(( $(date +%s) - 10 * 86400 ))"; ln_git checkout -b feat/de-antes develop; ln_pon vieja.sh 20; o1="$o1|$(ln_cierra)$(trae)"; ln_corte ''; ln_git checkout -b feat/sinadap develop; ln_pon tests/d.sh; o2="$(ln_cierra)"
{ [ "$o1" = "no lib.sh|entra guia.md icono.svg |entra vieja.sh " ] && [ "$o2" = "no " ] && grep -q "cp .*/adaptador-dotnet.sh .claude/estandar-pruebas-adaptador.sh" "$LN/log" && [ -f "$(sed -n 's/.*: cp \(.*adaptador-dotnet.sh\) .*/\1/p' "$LN/log")" ]; } \
  && ok "ln: repo sin adaptador → un PR con código o con pruebas se detiene y dice cómo ponerlo; la documentación y lo de antes del corte entran" || bad "ln: sin adaptador dejó pasar código o pruebas, no dijo cómo ponerlo o frenó lo que no debía; got: $o1/ $o2/ $(tail -2 "$LN/log")"

# En ese mismo repo, un PR que cambia una prueba vieja y borra otra: tampoco entra, y dice cuáles tocó.
ln_git checkout -b feat/cambia-sinadap develop; ln_git rm tests/b.sh; ln_pon tests/a.sh; echo '# más' >> "$LN/repo/tests/a.sh"; ln_git commit -am mas
o1="$(ln_cierra)"; o2="$(sed -nE 's/^  · (agrega|cambia|borra): /\1 /p' "$LN/log" | tr '\n' ' ')"
{ [ "$o1" = "no " ] && [ "$o2" = "cambia tests/a.sh borra tests/b.sh " ]; } && ok "ln: repo sin adaptador → cambiar una prueba vieja también se detiene, y dice cuáles cambió y cuáles borró" \
  || bad "ln: sin adaptador dejó entrar la prueba cambiada, o no dijo cuáles tocó el PR; got: $o1/ $o2"

# Con adaptador, y sus tres pruebas viejas sin auditar: la nueva pide su fila; con ella entra y dice cuántas faltan.
ln_git checkout -b feat/adopta develop; mkdir -p "$LN/repo/.claude"; echo 'adaptador_listar_pruebas() { for f in tests/*.sh; do printf "%s\t%s\n" "$(cksum < "$f" | cut -d" " -f1)" "$f"; done; }; adaptador_codigo() { grep -v "^tests/" || true; }' > "$LN/repo/.claude/estandar-pruebas-adaptador.sh"
ln_pon tests/d.sh; o1="$(ln_cierra)"; ln_audita tests/d.sh; o2="$(ln_cierra)"
{ [ "$o1" = "no tests/d.sh " ] && [ "$o2" = "entra " ] && grep -q '3 pruebas de antes de este PR siguen sin auditar' "$LN/log"; } && ok "ln: la prueba nueva pide su fila; las tres viejas no, y se dice que faltan" \
  || bad "ln: dejó pasar una prueba nueva sin fila, o frenó por las viejas; got: $o1/ $o2/ $(tail -4 "$LN/log")"

# Cambiar una prueba vieja la vuelve nueva. Una de otro lenguaje, que el adaptador no ve, se dice y no frena.
ln_git checkout -b feat/cambia; echo otra >> "$LN/repo/tests/a.sh"; ln_pon tests/pantalla.spec.js; o1="$(ln_cierra)"; ln_audita tests/a.sh; o2="$(ln_cierra)"; o3="$(sed -n '/parecen prueba y el adaptador no los lista/,$s/^  · //p' "$LN/log" | tr '\n' ' ')"
{ [ "$o1" = "no tests/a.sh " ] && [ "$o2" = "entra " ] && [ "$o3" = "tests/pantalla.spec.js " ]; } && ok "ln: cambiar una prueba vieja pide su fila; la que el adaptador no ve se nombra sin frenar" \
  || bad "ln: dejó pasar la prueba cambiada, frenó por la que el adaptador no ve o la calló; got: $o1/ $o2/ $o3"

# Una mini con semanas de trabajo: con el corte puesto, la prueba y el código escritos antes no piden nada y los de después sí, también tras un
# rebase. Sin fecha no hay corte, y lo dice.
ln_git checkout -b DevelopAna develop; mkdir -p "$LN/repo/.claude"; git -C "$LN/repo" show feat/adopta:.claude/estandar-pruebas-adaptador.sh > "$LN/repo/.claude/estandar-pruebas-adaptador.sh"; ln_pon tests/antes.sh 20; ln_pon antes.sh 20; ln_pon tests/despues.sh 1; ln_pon despues.sh 1
o1="$(ln_cierra)"; grep -q 'el corte de auditoría no tiene fecha' "$LN/log" || o1="$o1 calló que no hay corte"; ln_corte "$(( $(date +%s) - 10 * 86400 ))"; o2="$(ln_cierra)"
ln_git checkout develop; ln_pon nota.md; ln_git checkout DevelopAna; _v="$(git -C "$LN/repo" rev-parse HEAD)"; ln_git rebase develop; [ "$(git -C "$LN/repo" rev-parse HEAD)" != "$_v" ] || o2="no hubo rebase"; o3="$(ln_cierra)"
{ [ "$o1" = "no tests/antes.sh tests/despues.sh antes.sh despues.sh " ] && [ "$o2" = "no tests/despues.sh despues.sh " ] && [ "$o3" = "$o2" ]; } && ok "ln: a la prueba y al código escritos antes del corte no se les pide nada, aunque sigan en una mini o la rebasen; a los de después, sí" \
  || bad "ln: el corte pidió fila a lo de antes, perdonó lo de después o se perdió con el rebase; got: $o1/ $o2/ $o3"
rm -rf "$LN"

# El adaptador de .NET que se copia a un repo: qué métodos son prueba, cómo se llaman y qué cambio caduca su fila.
echo ""
NET="$(mktemp -d "${TMPDIR:-/tmp}/brain-net.XXXXXX")"; cp -R "$SCRIPT_DIR/tests/fixtures/repo-dotnet/." "$NET"; touch "$NET/externo/.git"      # un submódulo: sus pruebas son de otro repo
net() { ( cd "$NET"; . "$SCRIPT_DIR/skills/estandar-pruebas/adaptador-dotnet.sh"; adaptador_listar_pruebas ); }
net_cambia() { local a; a="$(net)"; "$@"; net | LC_ALL=C sort > "$NET/.b"; printf '%s\n' "$a" | LC_ALL=C sort | LC_ALL=C comm -13 - "$NET/.b" | cut -f2 | LC_ALL=C sort | tr '\n' ' '; }     # las pruebas cuya huella no estaba antes
net_ed() { perl -0pi -e "$2" "$NET/$1"; }
r="$(net | cut -f2 | LC_ALL=C sort)"
[ "$r" = "$(cat "$NET/esperadas.txt")" ] && ok "net: lista cada prueba con su nombre, y no lo que solo lo parece" || bad "net: faltan pruebas o sobran; got: $(printf '%s\n' "$r" | diff "$NET/esperadas.txt" - | grep '^[<>]' | tr '\n' ' ')"

A=App.Tests/ReporteTests
r="$(net_cambia net_ed App.Tests/ReporteTests.cs 's/Assert.Equal\(3/Assert.Equal(4/')| $(net_cambia net_ed App.Tests/ReporteTests.cs 's/InlineData\("2026-01-31"/InlineData("2026-02-28"/')| $(net_cambia net_ed App.Tests/ReporteTests.cs 's/new\(2026, 1, 15\)/new(2026, 1, 16)/')"
[ "$r" = "$A.Filtra_por_año | $A.Acepta_fechas | App.Tests/App.Tests.ReporteTests.Repetida(int n) App.Tests/App.Tests.ReporteTests.Repetida(string s) $A.Acepta_fechas $A.Filtra_por_año " ] && ok "net: cambiar una prueba, o sus datos, caduca solo la suya; cambiar lo que comparte su clase, las de esa clase" \
  || bad "net: un cambio no caducó su prueba, o caducó de más; got: $r"

mkdir "$NET/App.Tests/Otra"; r="$(net_cambia net_ed App.Tests/ReporteTests.cs 's/esperado\n/esperado y algo más\n/; s/    (\[Fact\])/  $1/')| $(net_cambia mv "$NET/App.Tests/ReporteTests.cs" "$NET/App.Tests/Otra/Reporte.cs")| $(net_cambia net_ed App.Tests/Fabrica.cs 's/return 1/return 2/')| $(net_cambia net_ed App.Tests/Otra/Reporte.cs 's/Filtra_por_año/Filtra_por_mes/')"
[ "$r" = "| | | $A.Filtra_por_mes " ] && ok "net: un comentario, la sangría, mover el archivo o tocar otro archivo no caducan nada; cambiarle el nombre a la prueba, sí" || bad "net: caducó filas sin que cambiara la prueba, o no vio el cambio de nombre; got: $r"
rm -rf "$NET"

# ─────────────────────────────────────────────────────────────────────────────
# cortex-fetch: estados de auth + preservación de la última lectura real (contrato 2026-10-21).
# La matriz detallada (7 casos / 26 asserts) vive en macos/pruebas/ para re-correrla directo; aquí
# la invocamos como un gate. Solo macOS (cortex-fetch usa BSD `date`); en Linux su gemelo se prueba aparte.
echo ""
case "$(uname)" in Darwin) _wd=macos ;; Linux) _wd=src ;; *) _wd="" ;; esac
if [ -n "$_wd" ]; then for _q in auth stats; do   # auth: 4 estados y conserva la última lectura · stats: agregados incrementales por archivo
  CF_OUT="$(bash "$SCRIPT_DIR/../$_wd/pruebas/cortex-fetch-$_q.test.sh" 2>&1)" \
    && ok "cortex-fetch ($_wd) $_q: $(printf '%s' "$CF_OUT" | grep -o 'PASS=[0-9]*' | tail -1)" \
    || bad "cortex-fetch FALLÓ ($_wd, $_q): $(printf '%s' "$CF_OUT" | grep -E '✗|FAIL=' | tr '\n' ' ')"
done; else echo "  SKIP cortex-fetch: sin matriz para $(uname)"; fi
if [ "$_wd" = macos ] && command -v swiftc >/dev/null 2>&1; then   # el widget real de la Mac ante una lectura que no se pudo refrescar
  LV_OUT="$(bash "$SCRIPT_DIR/../macos/pruebas/lectura-vieja.test.sh" 2>&1)" \
    && ok "widget macOS: una lectura vieja se muestra con su cuenta y antigüedad; error solo si no hay números" \
    || bad "widget macOS FALLÓ ante una lectura vieja: $(printf '%s' "$LV_OUT" | tr '\n' ' ' | cut -c1-300)"
else echo "  SKIP widget macOS: solo en macOS con swiftc"; fi
# Recorridos completos de una persona con el producto, sobre un HOME falso (corren igual en macOS y en Linux)
_recorrido() { REC_OUT="$(bash "$SCRIPT_DIR/../$1.test.sh" 2>&1)"; }
_fallas() { printf '%s' "$REC_OUT" | tr '\n' ' ' | cut -c1-400; }
case "$(uname)" in Darwin|Linux) command -v node >/dev/null 2>&1 && _hay=1 || _hay= ;; *) _hay= ;; esac
if [ -n "$_hay" ]; then
  _recorrido src/pruebas/instalar-desinstalar \
    && ok "recorrido: instalar con el one-liner, ver su cuota, reinstalar y desinstalar sin dejar rastro" \
    || bad "recorrido FALLÓ al instalar, reinstalar o desinstalar: $(_fallas)"
  _recorrido src/pruebas/boton-actualizar \
    && ok "recorrido: el botón ⬆ de cada widget deja lo último sin perder ni mover lo de la persona" \
    || bad "recorrido FALLÓ con el botón de actualizar: $(_fallas)"
  _recorrido src/pruebas/cambio-de-cuenta \
    && ok "recorrido: al entrar con otra cuenta el widget muestra la suya, y con la lectura fallando no insiste" \
    || bad "recorrido FALLÓ al cambiar de cuenta: $(_fallas)"
  _recorrido brain/tests/recorridos/contexto-lleno \
    && ok "recorrido: se llena el contexto → aviso, checkpoint, /compact, despierta sola y sigue; también la segunda vez" \
    || bad "recorrido FALLÓ al llenarse el contexto: $(_fallas)"
  _recorrido brain/tests/recorridos/cerrar-un-slice \
    && ok "recorrido: abrir el PR, esperar el CI, integrar en un commit con su traza y quedar limpio; en rojo no entra nada" \
    || bad "recorrido FALLÓ al cerrar un slice: $(_fallas)"
  _recorrido brain/tests/recorridos/cambiar-de-maquina \
    && ok "recorrido: un master sigue en otra compu y vuelve con lo avanzado, sin perder un mensaje" \
    || bad "recorrido FALLÓ al cambiar de máquina: $(_fallas)"
else echo "  SKIP recorridos: necesitan node en macOS o Linux"; fi
# la lógica del widget de Windows que no toca la pantalla corre en cualquier sistema con el SDK de .NET
if command -v dotnet >/dev/null 2>&1; then
  WL_OUT="$(dotnet run --project "$SCRIPT_DIR/../windows/pruebas/logica" 2>&1)" \
    && ok "widget Windows, lógica: $(printf '%s' "$WL_OUT" | grep -o 'PASS=[0-9]*')" \
    || bad "widget Windows FALLÓ en su lógica: $(printf '%s' "$WL_OUT" | grep -E '✗|error|FAIL=' | tr '\n' ' ' | cut -c1-300)"
else echo "  SKIP widget Windows: sin el SDK de .NET"; fi

# el recorrido del .exe solo vale en un Windows real; cómo prepararlo, en la cabecera de windows/pruebas/recorrido.ps1
if [ -f /c/cortex-pruebas/Cortex.exe ] && command -v powershell >/dev/null 2>&1; then
  WR_OUT="$(powershell -NoProfile -ExecutionPolicy Bypass -File "$SCRIPT_DIR/../windows/pruebas/recorrido.ps1" 2>&1)" \
    && ok "widget Windows, recorrido: instalar sin clonar, jq que bash no ejecuta, venir de un widget anterior y desinstalar" \
    || bad "recorrido FALLÓ con el .exe en Windows: $(printf '%s' "$WR_OUT" | grep -aE 'FALLA|DIFERENTE|resultado:' | tr '\r\n' '  ' | cut -c1-300)"
else echo "  SKIP recorrido del .exe: solo en Windows con C:\\cortex-pruebas preparada"; fi

# control-gui-remota-por-ssh en Windows: lo que despacha a la sesión del usuario no le abre una terminal encima
if command -v pwsh >/dev/null 2>&1; then
  WS_OUT="$(pwsh -NoProfile -NonInteractive -File "$SCRIPT_DIR/tests/win-ssh/sin-ventana.ps1" -Kit "$SCRIPT_DIR/skills/control-gui-remota-por-ssh/win" </dev/null 2>&1)" \
    && ok "win-ssh: ningún script del kit abre una terminal en la pantalla que va a capturar o manejar" \
    || bad "win-ssh FALLÓ: un script del kit abriría una terminal encima: $(printf '%s' "$WS_OUT" | grep -E 'FALLA|despachan' | tr '\n' ' ' | cut -c1-300)"
else echo "  SKIP win-ssh sin ventana: sin pwsh"; fi
