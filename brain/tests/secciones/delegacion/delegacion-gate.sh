# ─────────────────────────────────────────────────────────────────────────────
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b) gate de delegación (\$HOME falso, snapshot de cuota de prueba) =="

# Quien delega por primera vez ve QUÉ le va a costar: local, cubierto por su ventana, excedente o de pago por token.
ask_dice() { is_ask "$1" && printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -q "$2"; }
rm -f "$CONS"; write_state 19
out="$(run_gate "$(payload S1 ollama '')")"
ask_dice "$out" 'sin costo por token' && ok "costo · agente local → pregunta y dice que no cuesta" || bad "costo: agente local; got: $out"
out="$(run_gate "$(payload S1 '' sonnet)")"
ask_dice "$out" 'sin costo marginal' && ok "costo · Claude con ventana al 19% → pregunta y dice que ya está cubierto" || bad "costo: Claude dentro de la ventana; got: $out"
write_state 99
out="$(run_gate "$(payload S1 '' sonnet)")"
ask_dice "$out" 'OVERAGE' && ok "costo · Claude con ventana al 99% → pregunta y dice que es gasto extra" || bad "costo: Claude fuera de la ventana; got: $out"
out="$(run_gate "$(payload S1 '' gpt-4o)")"
ask_dice "$out" 'pago por token' && ok "costo · API externa → pregunta y dice que se paga por token" || bad "costo: API externa; got: $out"
out="$(run_gate "$(payload S1 general-purpose modelo-que-nadie-conoce)")"
ask_dice "$out" 'pago por token' && ok "costo · un modelo sin clasificar → se trata como de pago" || bad "costo: un modelo sin clasificar no se trató como de pago; got: $out"

# Un agente lanzado sin decir modelo (el caso más común) hereda el de la sesión, que viene en el evento. sin_modelo <% de la
# ventana> <modelo de la sesión>: el lanzamiento capturado de Claude Code (pre-tool-use-agente.json).
sin_modelo() { write_state "$1"; rm -rf "$CDIR"/.delegacion-ask.*.lock; run_gate "$(jq -c --arg m "$2" '.model=$m' "$EVENTOS/pre-tool-use-agente.json")"; }
_mr="$(jq -r .model "$EVENTOS/pre-tool-use-agente.json")"
o1="$(sin_modelo 19 "$_mr")"; o2="$(sin_modelo 99 "$_mr")"; o3="$(sin_modelo 19 modelo-que-nadie-conoce)"
ask_dice "$o1" 'sin costo marginal' && ask_dice "$o2" 'OVERAGE' && ask_dice "$o3" 'pago por token' \
  && ok "costo · agente sin modelo en la llamada → cuesta lo que el modelo de la sesión" || bad "costo: un agente que hereda el modelo de la sesión dijo otro costo; got: $o1 / $o2 / $o3"
rm -rf "$CDIR"/.delegacion-ask.*.lock "$CDIR/.delegacion-pregunta"


# Lo que no cuesta se autoriza UNA vez por computadora: en otra sesión ya no pregunta.
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 19
for _c in "local:ollama:" "Claude dentro de la ventana::sonnet"; do
  _n="${_c%%:*}"; _r="${_c#*:}"
  run_gate "$(payload SESION-A "${_r%%:*}" "${_r#*:}")" >/dev/null; run_registrar "$(payload SESION-A "${_r%%:*}" "${_r#*:}")" >/dev/null
  out="$(run_gate "$(payload SESION-B "${_r%%:*}" "${_r#*:}")")"
  is_aviso_solo "$out" && ok "autorizado una vez · $_n → otra sesión ya no pregunta" || bad "autorizado una vez: $_n volvió a preguntar en otra sesión; got: $out"
done

# Un no-Task no debe incumbir al gate (silencio)
out="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache" bash "$HOOKS/delegacion-gate.sh")"
is_silent "$out" && ok "no-Task (Bash) → gate silencioso" || bad "no-Task → esperaba silencio; got: $out"

# El tool de subagentes llega con dos nombres (Task y Agent): el gate pregunta con ambos.
rm -f "$CONS"; write_state 99
out="$(run_gate "$(payload SAG '' sonnet Agent)")"
is_ask "$out" && ok "#42 · tool 'Agent' (nombre nuevo) → gate pregunta" || bad "#42 · Agent → esperaba ask; got: $out"

# Ciclo metered: gate(pregunta) → registrar → gate(silencioso) EN EL MISMO workflow
rm -f "$CONS"; write_state 99
P="$(payload WF1 '' gpt-4o)"
o1="$(run_gate "$P")"
run_registrar "$P"
out="$(run_gate "$P")";      is_ask "$o1" && is_aviso_solo "$out" && ok "ciclo metered · pregunta, y tras registrar → aviso al delegar (sin ask)" || bad "ciclo metered 2º → aviso-solo; got: $out"
# … pero OTRO workflow (session distinta) con costo vuelve a preguntar
out="$(run_gate "$(payload WF2 '' gpt-4o)")"; is_ask "$out" && ok "ciclo metered · otro workflow → pregunta" || bad "otro workflow → ask; got: $out"

# Transición dentro/fuera de ventana: incluido (consentido por compu) → metered al agotarse
rm -f "$CONS"; write_state 19
Q="$(payload WFA '' sonnet)"
o1="$(run_gate "$Q")"
run_registrar "$Q"
out="$(run_gate "$Q")";      is_ask "$o1" && is_aviso_solo "$out" && ok "ventana · pregunta, y ya consentido → aviso al delegar (sin ask)"  || bad "ventana incluido 2º → aviso-solo; got: $out"
# El aviso al delegar sale TAMBIÉN en el ask (1er lanzamiento), no solo en el consentido
out="$(run_gate "$(payload WFAVISO '' gpt-4o)")"; has_aviso "$out" && is_ask "$out" && ok "aviso al delegar · viaja en el ask del 1er lanzamiento" || bad "aviso en ask; got: $out"
write_state 99   # se agota la ventana → mismo agente pasa a metered
out="$(run_gate "$Q")";      is_ask "$out"    && ok "ventana · agotada → vuelve a preguntar (metered)" || bad "ventana agotada → ask; got: $out"

# Varios agentes en un mismo mensaje: si no cuestan, basta una pregunta; si son de pago, se confirma cada uno.
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 19
B="$(payload BATCH '' sonnet)"   # incluido (ventana 19% < 90%)
o1="$(run_gate "$B")"; out="$(run_gate "$B")"
is_ask "$o1" && is_silent "$out" && ok "varios agentes a la vez · pregunta el primero y sus hermanos callan" || bad "varios agentes a la vez: el hermano volvió a preguntar o el primero calló; got: $o1 / $out"
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 99
M="$(payload BATCHM '' gpt-4o)"  # metered (API externa de pago)
o1="$(run_gate "$M")"; out="$(run_gate "$M")"
is_ask "$o1" && is_ask "$out" && ok "varios agentes de pago a la vez · pregunta por cada uno" || bad "varios agentes de pago a la vez: alguno pasó sin preguntar; got: $o1 / $out"

# El usuario dice que no (el agente no corre, nada se registra) y Claude lo intenta otra vez: 10 s después ya no es un hermano del
# mismo mensaje, es otro intento, y se vuelve a preguntar. turno_hace <segundos>: envejece el turno que dejó la primera pregunta.
turno_hace() { touch -t "$(date -v-"$1"S +%Y%m%d%H%M.%S 2>/dev/null || date -d "-$1 seconds" +%Y%m%d%H%M.%S)" "$CDIR"/.delegacion-ask.*.lock; }
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null; write_state 19
H6P="$(payload H6SESS '' sonnet)"; o1="$(run_gate "$H6P")"
turno_hace 4; o2="$(run_gate "$H6P")"; turno_hace 12; o3="$(run_gate "$H6P")"
{ is_ask "$o1" && is_silent "$o2" && is_ask "$o3"; } && ok "dijo que no · a los 12 s el reintento vuelve a preguntar; a los 4 s todavía es hermano del primero" || bad "dijo que no: el reintento pasó sin preguntar, o un hermano repitió la pregunta; got: $o1 / $o2 / $o3"

# Delegar no deja carpetas sueltas en ~/.claude: el turno del lote se suelta cuando el agente aceptado termina.
turnos() { find "$CDIR" -maxdepth 1 -name '.delegacion-ask.*.lock' | grep -c .; }
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock; write_state 19; P="$(payload TURNO '' sonnet)"
run_gate "$P" >/dev/null; _antes="$(turnos)"; run_registrar "$P" >/dev/null; _luego="$(turnos)"
{ [ "$_antes" = 1 ] && [ "$_luego" = 0 ]; } && ok "aceptar un agente · no deja la carpeta del turno en ~/.claude" || bad "delegar: quedó la carpeta del turno en ~/.claude, o nunca se creó; había $_antes, quedan $_luego"

# Lo que se autoriza es lo que se preguntó. Mientras el agente trabaja la ventana de 5 h se mueve, y el permiso se guarda al
# terminar. cs_ <función> <tool_use_id> <% de la ventana>: el mismo agente de Claude, en la sesión COSTO.
cs_limpio() { rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock "$CDIR/.delegacion-pregunta" 2>/dev/null; }
cs_() { write_state "$3"; "$1" "$(payload "${4:-COSTO}" '' sonnet Agent "$2")"; }
cs_limpio; o1="$(cs_ run_gate toolu_1 88)"; cs_ run_registrar toolu_1 92 >/dev/null; out="$(cs_ run_gate toolu_2 92)"
ask_dice "$o1" 'sin costo marginal' && ask_dice "$out" 'OVERAGE' \
  && ok "costo · autorizó uno cubierto por su ventana, que terminó con la ventana agotada → el siguiente, de pago, se pregunta" || bad "costo: un permiso para algo cubierto quedó como permiso para gastar; got: $o1 / $out"
cs_limpio; o1="$(cs_ run_gate toolu_1 95)"; cs_ run_registrar toolu_1 5 >/dev/null; out="$(cs_ run_gate toolu_2 95)"; o2="$(cs_ run_gate toolu_3 5 OTRA)"
ask_dice "$o1" 'OVERAGE' && is_aviso_solo "$out" && ask_dice "$o2" 'sin costo marginal' \
  && ok "costo · autorizó gastar en esta sesión y la ventana se renovó a medio agente → su permiso vale, y solo para eso" || bad "costo: el permiso de pago se perdió o se volvió otro; got: $o1 / $out / $o2"
# dos agentes en un mensaje: al primero le dicen que no, y el hermano que calló sí corre
cs_limpio; o1="$(cs_ run_gate toolu_1 19)"; o2="$(cs_ run_gate toolu_2 19)"; cs_ run_registrar toolu_2 19 >/dev/null
out="$(CLAUDE_DELEG_COALESCE_S=0 cs_ run_gate toolu_3 19)"
is_ask "$o1" && is_silent "$o2" && is_ask "$out" \
  && ok "costo · un no, y un hermano que corrió sin preguntar → no queda autorizado para siempre" || bad "costo: un hermano que nadie autorizó dejó el permiso puesto; got: $o1 / $o2 / $out"
# Un Claude Code que no mande tool_use_id: no se sabe de cuál agente es la respuesta. cs_dos <evento> <% de la ventana>: preguntar,
# correr y lanzar otro igual → qué dijo la primera vez / la segunda.
cs_dos() { cs_limpio; write_state "$2"; o1="$(run_gate "$1")"; run_registrar "$1" >/dev/null; out="$(CLAUDE_DELEG_COALESCE_S=0 run_gate "$1")"; }
for _p in 19 95; do
  _ev="$(payload COSTO '' sonnet Agent)"
  cs_dos "$_ev" $_p; is_ask "$o1" && is_aviso_solo "$out"; _con=$?
  cs_dos "$(jq -c 'del(.tool_use_id)' <<<"$_ev")" $_p
  [ $_con = 0 ] && is_ask "$o1" && is_ask "$out" \
    && ok "costo · ventana al $_p%: con identificador del agente el permiso se guarda; sin él, se pregunta cada vez" || bad "costo: al $_p% guardó un permiso sin saber de cuál agente, o perdió el que sí se sabía; got: con=$_con $o1 / $out"
done
cs_limpio

# == Registro de auditoría de pruebas: sonda-registro.sh + correr-pruebas.sh + gate de cerrar-slice ==
# Historias (cada una con su rojo contra el código de hoy donde aplica). Entorno aislado en un temp propio.
RPDIR="$(mktemp -d "${TMPDIR:-/tmp}/brain-registro.XXXXXX")"
SONDA="$SCRIPT_DIR/skills/estandar-pruebas/sonda-registro.sh"
RUNNER="$SCRIPT_DIR/skills/estandar-pruebas/correr-pruebas.sh"
cat > "$RPDIR/adap.sh" <<'RA'
adaptador_sdk() { echo "toy 1.0"; }
adaptador_listar_pruebas() { printf 'h1\tP1\n'; printf 'h2\tP2\n'; }
RA
_rpreg() { local out="$1"; shift; printf '# huella\tprueba\tids\tveredicto\tmodo\tfecha\n' > "$out"; local r; for r in "$@"; do printf '%s\n' "$r" >> "$out"; done; }

# sonda · todas con fila válida → pasa (exit 0)
_rpreg "$RPDIR/r-ok.tsv" "h1	P1	Q1-Q5,R1	CONSERVAR	corrido	x" "h2	P2	Q1-Q5	ARREGLADA	leido	x"
bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-ok.tsv" >/dev/null 2>&1 \
  && ok "registro · todas con fila válida → sonda --frenar pasa" || bad "registro: todas con fila y aun así frenó"
# sonda · una prueba SIN fila → frena y la NOMBRA
_rpreg "$RPDIR/r-falta.tsv" "h1	P1	Q1-Q5	CONSERVAR	corrido	x"
o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-falta.tsv" 2>&1)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -q 'P2'; } && ok "registro · prueba sin fila → frena y la nombra" || bad "registro: sin fila no frenó/no la nombró; got: $o"
# sonda · prueba CAMBIADA (nombre con fila, huella distinta) → frena «reauditar»
_rpreg "$RPDIR/r-cambio.tsv" "hVIEJA	P1	Q1-Q5	CONSERVAR	corrido	x" "h2	P2	Q1	CONSERVAR	leido	x"
o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-cambio.tsv" 2>&1)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -qi 'cambió'; } && ok "registro · prueba cambiada → frena (reauditar)" || bad "registro: cambiada no frenó; got: $o"
# sonda · fila INVÁLIDA (ids vacío) no cuenta como auditada y se lista
_rpreg "$RPDIR/r-inval.tsv" "h1	P1		CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x"
o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-inval.tsv" 2>&1)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -qi 'inválida'; } && ok "registro · fila inválida no cuenta como auditada (se lista)" || bad "registro: fila inválida contó como auditada; got: $o"
# sonda · fallas del código que destapó la auditoría (filas HUECO): se arreglan en la misma tanda
OKF="h1	P1	Q1	CONSERVAR	leido	x"; OKF2="h2	P2	Q1	CONSERVAR	leido	x"
_hue() { _rpreg "$RPDIR/r-hue.tsv" "$OKF" "$OKF2" "$@"; }
_lote() { bash "$SONDA" --cerrar-lote "$@" --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-hue.tsv" 2>&1; }
_fre() { bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-hue.tsv" 2>&1; }
_hue; o="$(_lote 8)"; rc=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -q '¿Cuántas fallas'; } && ok "registro · cerrar un lote sin decir cuántas fallas destapó → no cierra y lo pregunta" || bad "registro: cerró un lote sin preguntar por las fallas que destapó; rc=$rc got: $o"
_lote 8 --huecos 0 >/dev/null && ok "registro · un lote que declara 0 fallas cierra" || bad "registro: no cerró un lote sin fallas"
_hue "HUECO	8	el total no refresca	abierto		x"; o="$(_lote 8 --huecos 1)"; rc=$?; o2="$(_fre)"; rc2=$?
{ [ $rc -ne 0 ] && [ $rc2 -ne 0 ] && printf '%s' "$o" | grep -q 'el total no refresca' && printf '%s' "$o2" | grep -q 'el total no refresca'; } \
  && ok "registro · una falla abierta no deja cerrar el lote ni integrar, y la nombra" || bad "registro: una falla abierta dejó cerrar (lote rc=$rc, frenar rc=$rc2)"
_lote 9 --huecos 0 >/dev/null && bad "registro: cerró el lote 9 con una falla abierta del lote 8" || ok "registro · una falla abierta de un lote anterior tampoco deja cerrar el siguiente"
_hue "HUECO	8	el total no refresca	arreglado	P2	x"
{ _lote 8 --huecos 1 >/dev/null && _fre >/dev/null; } && ok "registro · arreglada y con su prueba viva → cierra e integra" || bad "registro: frenó una falla arreglada con su prueba viva"
_lote 8 --huecos 0 >/dev/null && bad "registro: aceptó declarar 0 fallas habiendo 1 en el lote" || ok "registro · lo declarado tiene que casar con las filas del lote"
_hue "HUECO	8	el total no refresca	arreglado	PRUEBA-QUE-NO-EXISTE	x"
_fre >/dev/null && bad "registro: dio por arreglada una falla cuya prueba no existe" || ok "registro · arreglada sin una prueba viva que la defienda → frena"
_hue "HUECO	8	¿un solo total?	decision	falta decidir	x"; _fre >/dev/null; rc=$?
_hue "HUECO	8	¿un solo total?	decision	A) por moneda B) convertido. Recomiendo A	x"; _fre >/dev/null; rc2=$?
{ [ $rc -ne 0 ] && [ $rc2 = 0 ]; } && ok "registro · lo que decide el usuario pasa solo con opciones y recomendación" || bad "registro: decisión sin recomendación rc=$rc (debía frenar), con ella rc=$rc2 (debía pasar)"
# sonda · adaptador que lista NADA → error (no «todo auditado»)
printf 'adaptador_listar_pruebas() { :; }\n' > "$RPDIR/vacio.sh"
bash "$SONDA" --frenar --adaptador "$RPDIR/vacio.sh" --registro "$RPDIR/r-ok.tsv" >/dev/null 2>&1 \
  && bad "registro: adaptador vacío dio verde (0 pruebas debía ser error)" || ok "registro · adaptador que lista NADA → error, no verde"

# correr-pruebas · quien ya corrió su batería y no cambió nada no la vuelve a esperar; ante cualquier duda, corre. Cada
# corrida del comando deja una línea en "veces"; rp_corre dice cuántas dejó esta vez.
RSRC="$RPDIR/src"; mkdir -p "$RSRC"; printf 'linea-a\nlinea-b\n' > "$RSRC/f1.txt"; printf 'linea-c\n' > "$RSRC/f2.txt"
rp_adap() { printf 'adaptador_sdk() { %s; }\nadaptador_listar_proyectos() { cat <<"L"\n%s\nL\n}\n' "${RPSDK-echo toy 1.0}" "$2" > "$RPDIR/$1.sh"; }
rp() { local a="$1"; shift; bash "$RUNNER" --adaptador "$RPDIR/$a.sh" --cache-dir "$RPDIR/cache/$a" "$@" 2>&1; }
rp_corre() { : > "$RPDIR/veces"; rp "$@" >/dev/null; wc -l < "$RPDIR/veces" | tr -d ' '; }
RPC="echo . >> $RPDIR/veces"
rp_adap normal "P	$RPC	$RSRC/f1.txt $RSRC/f2.txt	0"
rp1="$(rp_corre normal)"; rp2="$(rp_corre normal)"; rpsal="$(rp normal)"
[ "$rp1 $rp2" = "1 0" ] && printf '%s' "$rpsal" | grep -q '1 omitidos' && ok "correr-pruebas · la primera vez corre; si nada cambió, la segunda la omite y lo dice" || bad "correr-pruebas: corridas $rp1 y $rp2 (debían ser 1 y 0), o no dijo que omitió: $rpsal"
printf 'linea-a\nlinea-B-cambiada\n' > "$RSRC/f1.txt"; rp1="$(rp_corre normal)"
[ "$rp1" = 1 ] && ok "correr-pruebas · cambió un archivo → vuelve a correr" || bad "correr-pruebas: cambió un archivo y no corrió"
rp1="$(rp_corre normal --completa)"
[ "$rp1" = 1 ] && ok "correr-pruebas · --completa corre lo que ya estaba en verde" || bad "correr-pruebas: --completa omitió algo"
# una línea que se muda al final de otro archivo deja el mismo texto en conjunto, pero no es el mismo código
printf 'linea-a\nlinea-B-cambiada\nlinea-c\n' > "$RSRC/f1.txt"; : > "$RSRC/f2.txt"; rp1="$(rp_corre normal)"
[ "$rp1" = 1 ] && ok "correr-pruebas · una línea que se muda de archivo → vuelve a correr" || bad "correr-pruebas: mover una línea entre archivos conservó el verde"

rp_adap falla "F	$RPC; false	$RSRC/f1.txt	0"; rp falla >/dev/null; rc1=$?; rp1="$(rp_corre falla)"; o="$(rp falla)"; rc2=$?
{ [ $rc1 -eq 1 ] && [ $rc2 -eq 1 ] && [ "$rp1" = 1 ] && printf '%s' "$o" | grep -A1 'FALLIDOS' | grep -q '· F'; } \
  && ok "correr-pruebas · un proyecto que falla sale en rojo cada vez, con su nombre" || bad "correr-pruebas: un proyecto que falla dio verde o se omitió (rc=$rc1/$rc2, corridas $rp1): $o"

# un comando que lee de la entrada no se come la lista: el proyecto que sigue también corre
rp_adap lee "L	cat >/dev/null	$RSRC/f1.txt	0
F	false	$RSRC/f1.txt	0"; o="$(rp lee)"; rc=$?
{ [ $rc -eq 1 ] && printf '%s' "$o" | grep -A1 'FALLIDOS' | grep -q '· F'; } \
  && ok "correr-pruebas · si un proyecto lee de la entrada, los que siguen también corren" || bad "correr-pruebas: el proyecto que seguía nunca corrió y dio verde (rc=$rc): $o"

rp_adap entorno "E	$RPC	$RSRC/f1.txt	1"; rp1="$(rp_corre entorno)"; rp2="$(rp_corre entorno)"
[ "$rp1 $rp2" = "1 1" ] && ok "correr-pruebas · un proyecto que toca el entorno corre siempre" || bad "correr-pruebas: omitió uno que toca el entorno (corridas $rp1 y $rp2)"
RPSDK=: rp_adap nosdk "S	$RPC	$RSRC/f1.txt	0"; rp1="$(rp_corre nosdk)"; rp2="$(rp_corre nosdk)"
[ "$rp1 $rp2" = "1 1" ] && ok "correr-pruebas · sin saber la versión de las herramientas, corre siempre" || bad "correr-pruebas: guardó un verde sin saber con qué versión pasó (corridas $rp1 y $rp2)"

# una de sus rutas ya no encuentra archivos: si se ignorara, cambiar esos archivos no volvería a correr nada
rp_adap muerta "M	$RPC	$RSRC/f1.txt $RPDIR/muerto-*.none	0"; o="$(rp muerta)"; rc=$?
{ [ $rc -eq 1 ] && printf '%s' "$o" | grep -q '· M (entrada de huella sin archivos'; } && ok "correr-pruebas · una ruta que ya no encuentra archivos → error, con el proyecto" || bad "correr-pruebas: una ruta muerta se perdió en silencio (rc=$rc): $o"
rp_adap ninguno ""; o="$(rp ninguno)"; rc=$?
{ [ $rc -eq 2 ] && printf '%s' "$o" | grep -q 'CERO proyectos'; } && ok "correr-pruebas · un adaptador que no lista ningún proyecto → error, no verde" || bad "correr-pruebas: sin proyectos que correr dio verde (rc=$rc): $o"

# el adaptador de este repo: la suite prueba también al instalador, sus libs y los fixtures; cambiar cualquiera la vuelve a correr
RPR="$RPDIR/cortex"; mkdir -p "$RPR/.claude" "$RPR/brain/lib" "$RPR/brain/tests/fixtures" "$RPR/brain/hooks" "$RPR/brain/skills/x"; cp "$SCRIPT_DIR/../.claude/estandar-pruebas-adaptador.sh" "$RPR/.claude/"
echo "$RPC" > "$RPR/brain/test-brain.sh"; for f in brain/install-brain.sh brain/lib/l.sh brain/tests/fixtures/e.json brain/hooks/h.sh brain/skills/x/x.sh; do echo a > "$RPR/$f"; done; git -C "$RPR" init -q
rp_cortex() { : > "$RPDIR/veces"; (cd "$RPR" && bash "$RUNNER" --cache-dir "$RPDIR/cache/cortex" >/dev/null 2>&1); wc -l < "$RPDIR/veces" | tr -d ' '; }
rpmal="$(rp_cortex)$(rp_cortex)"; [ "$rpmal" = 10 ] && rpmal="" || rpmal=" [sin cambios: $rpmal]"
for f in brain/install-brain.sh brain/lib/l.sh brain/tests/fixtures/e.json; do echo b >> "$RPR/$f"; [ "$(rp_cortex)" = 1 ] || rpmal="$rpmal [$f]"; done
[ -z "$rpmal" ] && ok "correr-pruebas · en cortex, cambiar el instalador, una lib o un fixture vuelve a correr la suite" || bad "correr-pruebas: en cortex omitió la suite tras cambiar:$rpmal"

# sonda · si el awk del cruce falla, la sonda da error y no verde. El awk falso deja pasar la 1ª llamada (el conteo
# de pruebas vivas) y falla en la 2ª (el cruce).
REALAWK="$(command -v awk)"; FAKEAWK="$RPDIR/fakeawk"; mkdir -p "$FAKEAWK"; CNTF="$RPDIR/awkcnt"; : > "$CNTF"
cat > "$FAKEAWK/awk" <<FA
#!/bin/sh
n=\$(cat "$CNTF" 2>/dev/null || echo 0); n=\$((n+1)); echo "\$n" > "$CNTF"
[ "\$n" = 2 ] && exit 2
exec "$REALAWK" "\$@"
FA
chmod +x "$FAKEAWK/awk"
PATH="$FAKEAWK:$PATH" bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-ok.tsv" >/dev/null 2>&1 \
  && bad "registro: el cruce (awk) falló pero la sonda dio verde" || ok "registro · el cruce (awk) falla → sonda error, nunca verde"

# Alguien borra una prueba y deja su fila: el registro diría que se defiende algo que ya nadie prueba. Frena y la nombra; retirada con su
# lápida, o borrada la fila, cierra.
_rpreg "$RPDIR/r-huerf.tsv" "h1	P1	Q1	CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x" "hX	P9 ya no existe	Q1	CONSERVAR	leido	x"; o="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-huerf.tsv" 2>&1)"; rc=$?
_rpreg "$RPDIR/r-huerf.tsv" "h1	P1	Q1	CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x" "hX	P9 ya no existe	Q1	RETIRADA	leido	x"; o2="$(bash "$SONDA" --frenar --adaptador "$RPDIR/adap.sh" --registro "$RPDIR/r-huerf.tsv" 2>&1)"; rc2=$?
{ [ $rc -ne 0 ] && printf '%s' "$o" | grep -q 'P9 ya no existe' && [ $rc2 = 0 ]; } && ok "registro · la fila de una prueba borrada frena y se nombra; retirada, no" || bad "registro: una prueba borrada siguió contando como auditada, o su lápida frenó; rc=$rc/$rc2 got: $o / $o2"

# Quien cierra un slice en un repo que adoptó el registro: con una prueba sin auditar, cerrar-slice.sh se detiene y
# la nombra; con todas registradas, llega al merge. Se juzga la rama que se integra, se corra desde donde se corra.
# Corre el script real en un repo de juguete con foro falso.
GREPO="$RPDIR/gaterepo"; mkdir -p "$GREPO/docs" "$GREPO/.claude" "$RPDIR/csbin"
echo 'adaptador_listar_pruebas() { cat pruebas.tsv 2>/dev/null; }' > "$GREPO/.claude/estandar-pruebas-adaptador.sh"; printf 'h1\tP1\nh2\tP2\n' > "$GREPO/pruebas.tsv"
( cd "$GREPO" && git init -q && git config user.email t@t && git config user.name t && git checkout -q -b develop \
  && git commit -q --allow-empty -m base && git checkout -q -b feat/x && git commit -q --allow-empty -m x ) >/dev/null 2>&1
printf '#!/usr/bin/env bash\nexit 0\n' > "$RPDIR/csbin/gitleaks"
printf '#!/usr/bin/env bash\ncase "$*" in *baseRefName*) echo develop ;; *checks*) echo "[]" ;; esac\n' > "$RPDIR/csbin/gh"; chmod +x "$RPDIR/csbin"/*
cierra_slice() { ( cd "$GREPO" && git add -A && git commit -qm registro && { git rev-parse HEAD; for _a in .claude/estandar-pruebas-adaptador.sh pruebas.tsv docs/registro-pruebas.tsv vuelta; do echo "Sin prueba $_a: de juguete"; done; } > "$RPDIR/revision" && git checkout -q "$1" && PATH="$RPDIR/csbin:$PATH" bash "$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh" --id 5 --forge gh --dry-run --branch feat/x --revision "$RPDIR/revision" --message "cierra el slice de prueba
Contraprueba: corrida" 2>&1 ); r=$?; git -C "$GREPO" checkout -q feat/x; return $r; }
_rpreg "$GREPO/docs/registro-pruebas.tsv" "h1	P1	Q1	CONSERVAR	leido	x"   # falta P2
for _d in feat/x develop; do
  o="$(cierra_slice $_d)"; rc=$?; echo "$_d" >> "$GREPO/vuelta"
  { [ "$rc" -ne 0 ] && [ "$(printf '%s\n' "$o" | sed -n '/^FRENO/,$s/^  · //p')" = P2 ] && ! printf '%s' "$o" | grep -q 'correría'; } \
    && ok "cerrar-slice · desde $_d, la rama trae una prueba sin auditar → se detiene y la nombra" || bad "cerrar-slice: no se detuvo por la prueba sin auditar de la rama, desde $_d; rc=$rc got: $o"
done
_rpreg "$GREPO/docs/registro-pruebas.tsv" "h1	P1	Q1	CONSERVAR	leido	x" "h2	P2	Q1	CONSERVAR	leido	x"
o="$(cierra_slice develop)"; rc=$?
{ [ "$rc" -eq 0 ] && printf '%s' "$o" | grep -q 'correría'; } \
  && ok "cerrar-slice · con todas las pruebas de la rama registradas → llega al merge" || bad "cerrar-slice: se detuvo con todo registrado; rc=$rc got: $o"
rm -rf "$RPDIR"
rm -f "$CONS"; rm -rf "$CDIR"/.delegacion-ask.*.lock 2>/dev/null
write_state 19
