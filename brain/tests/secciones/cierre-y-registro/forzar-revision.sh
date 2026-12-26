# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (fr) forzar-revision: lo que entrega un agente u otra sesión se revisa con la skill estandar-pruebas =="
# El registro de la sesión se arma con filas capturadas de Claude Code; cada una lleva su propio uuid, como en uno real.
FILAS="$SCRIPT_DIR/tests/fixtures/registro-claude"; FRH="$(mktemp -d "${TMPDIR:-/tmp}/brain-fr.XXXXXX")"
FRS=11111111-2222-4333-8444-555555555555; FRT="$FRH/$FRS.jsonl"; FRN=0
fr_nueva() { rm -rf "$FRH/$FRS" "$FRH/cfg"; mkdir -p "$FRH/$FRS/subagents" "$FRH/cfg"; : > "$FRT"; }                      # sesión nueva, sin frenos contados
fr_llega() { FRN=$((FRN + 1)); jq -c --arg u "u$FRN" ".uuid=\$u | .timestamp=(now | todate) | ${2:-.}" "$FILAS/$1.json" >> "$FRT"; }                   # <fila> [cambio]
fr_ficha() { for _a in $(jq -r '(.origin // .attachment.origin).senderTaskId' "$FILAS"/agente-turno.json "$FILAS"/agente-medio-turno.json) a0000000000000005; do cp "$FILAS/ficha-$1.json" "$FRH/$FRS/subagents/agent-$_a.meta.json"; done; }   # el tipo del agente que entrega
fr_hook()  { jq -c --arg t "$FRT" ".transcript_path=\$t | ${2:-.}" "$EVENTOS/$1.json" | CLAUDE_CONFIG_DIR="$FRH/cfg" "$FRP" -e "$FRTOPE" bash "$HOOKS/forzar-revision.sh"; }
# Si el hook se cuelga, a los 30 s se corta con todo lo que lanzó: cae la prueba y la suite sigue.
FRTOPE='my $p = fork // exit 1; if (!$p) { setpgrp; exec @ARGV or exit 127 } $SIG{ALRM} = sub { kill 9, -$p; exit 124 }; alarm 30; waitpid $p, 0; exit $? >> 8'
FRP="$(command -v perl)"; fr_espera() { local n=0; until [ -e "$1" ] || [ $((n += 1)) -gt 1000 ]; do sleep 0.01; done; }      # a que aparezca un archivo, unos diez segundos
fr_dice()  { [ -n "$1" ] || { echo nada; return; }; printf '%s' "$1" | jq -r 'if .decision == "block" then "frena" elif .systemMessage then "avisa" elif .hookSpecificOutput.additionalContext then "le dice" else "?" end' 2>/dev/null; }
fr_cita()  { printf '%s' "$1" | jq -r '.reason // .hookSpecificOutput.additionalContext // ""' | grep -q 'Invoca AHORA el skill estandar-pruebas.*§6.*§5'; }

# Un master recibe "PR #12 abierto…" de otro y va a cerrar el turno. Llega como turno propio o a medio turno: es lo mismo.
for _f in master-turno master-medio-turno; do
  fr_nueva; fr_llega $_f; fr_llega skill-estandar '.message.content[0].input.skill="checkpoint"'; o1="$(fr_hook stop)"; fr_llega skill-estandar; o2="$(fr_hook stop)"
  { [ "$(fr_dice "$o1")" = frena ] && fr_cita "$o1" && [ -z "$o2" ]; } && ok "fr: entrega de otra sesión ($_f) → no cierra el turno sin invocar estandar-pruebas, aunque invoque otra; invocada, cierra" \
    || bad "fr: $_f: cerró sin revisar, o siguió frenando ya invocada la skill; got: $o1 / $o2"
done

# En los repos de GitLab lo que se entrega es un MR. Si la sesión ya lo había nombrado, lo que llega es la respuesta.
fr_nueva; fr_llega master-turno '.origin.body="MR !12 abierto: el listado ya filtra por fecha"'; o1="$(fr_hook stop)"
fr_nueva; fr_llega mensaje-mandado '.message.content[0].input.message="MR !12 abierto: el listado ya filtra"'; fr_llega master-turno '.origin.body="MR !12 integrado"'; o2="$(fr_hook stop)"
{ [ "$(fr_dice "$o1")" = frena ] && [ -z "$o2" ]; } && ok "fr: la entrega de un MR de GitLab frena; la respuesta sobre un MR propio, no" || bad "fr: dejó pasar la entrega de un MR, o frenó por la respuesta sobre uno propio; got: $o1 / $o2"

# Le escriben algo que no es una entrega.
fr_nueva; fr_llega master-turno '.origin.body="Estoy al 80 % de contexto, ¿me compactas?\nVoy en el PR #12."'; o1="$(fr_hook stop)"; fr_llega master-turno; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: un mensaje que no entrega nada en su primer renglón no frena, aunque abajo cite un PR" \
  || bad "fr: frenó por un mensaje que no es entrega, o dejó pasar la entrega siguiente; got: $o1 / $o2"

# Un número largo o una palabra hecha de letras de la a a la f se parecen a un commit y no lo son. El commit de verdad, en el mismo lugar, sí frena.
for _m in "4821093 renglones revisados, voy a la mitad" "acabada la lectura, sigo con el registro"; do
  fr_nueva; fr_llega master-turno ".origin.body=\"$_m\""; o1="$(fr_hook stop)"; fr_llega master-turno '.origin.body="a1b2c3d listo, voy a la mitad"'; o2="$(fr_hook stop)"
  { [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: \"${_m%% *}\" no es un commit y no frena; a1b2c3d sí" || bad "fr: tomó $_m por un commit, o dejó pasar uno de verdad; got: $o1 / $o2"
done

# Lanza un agente en segundo plano: al lanzarlo y mientras dice que sigue esperando no pasa nada; cuenta cuando entrega su reporte.
for _f in agente-turno agente-medio-turno; do
  fr_nueva; fr_ficha general-purpose; fr_llega agente-lanzado; fr_llega aviso-agente-espera; o1="$(fr_hook stop)"; fr_llega $_f; o2="$(fr_hook stop)"
  fr_llega skill-estandar; fr_llega aviso-agente-termino; o3="$(fr_hook stop)"
  { [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ] && fr_cita "$o2" && [ -z "$o3" ]; } && ok "fr: un agente ($_f) → frena al entregar su reporte, no al lanzarlo ni por sus avisos" \
    || bad "fr: $_f: frenó antes de la entrega, no frenó con ella o volvió a frenar ya revisada; got: $o1 / $o2 / $o3"
done

# Un agente en primer plano devuelve su resultado en la misma llamada, y además deja su reporte: cuenta igual, según lo que sea.
for _f in general-purpose web-fetch; do fr_nueva; fr_ficha $_f; fr_llega agente-primer-plano; fr_llega agente-medio-turno; [ $_f = web-fetch ] && o2="$(fr_hook stop)" || o1="$(fr_hook stop)"; done
{ [ "$(fr_dice "$o1")" = frena ] && [ -z "$o2" ]; } && ok "fr: el reporte de un agente en primer plano frena; el de uno de consulta, no" || bad "fr: en primer plano dejó pasar el reporte, o frenó por una consulta; got: $o1 / $o2"

# Un agente que solo consulta no entrega trabajo, aunque su reporte cite un PR o un commit.
fr_nueva; fr_ficha web-fetch; fr_llega agente-turno '.origin.body="PR #12 en a1b2c3d"'; o1="$(fr_hook stop)"; fr_llega agente-turno; o2="$(FORZAR_REVISION_CONSULTA="Explore,Plan" fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: un agente de solo consulta no frena; cuáles lo son se configura" \
  || bad "fr: frenó por un agente de consulta, o la lista no se puede cambiar; got: $o1 / $o2"

# Un agente que sigue trabajando le manda una nota a quien lo lanzó: todavía no entrega.
fr_nueva; fr_ficha general-purpose; fr_llega agente-turno 'del(.origin.handback, .origin.handbackReportText, .origin.handbackToolUseId) | .origin.body="Voy en a1b2c3d"'; o1="$(fr_hook stop)"; fr_llega agente-turno; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: la nota de un agente que sigue trabajando no frena; su reporte sí" \
  || bad "fr: frenó por una nota a medio trabajo, o no por el reporte; got: $o1 / $o2"

# Quien ignora el freno no se queda encerrado: a la cuarta avisa y suelta ese turno, aunque en ese rato le llegue otra entrega. En el siguiente vuelve a frenar, hasta que invoque la skill.
fr_nueva; fr_llega master-turno; r=""; for _i in 1 2; do r="$r$(fr_dice "$(fr_hook stop)") "; for _j in 1 2 3 4; do r="$r$(fr_dice "$(fr_hook stop '.stop_hook_active=true')") "; [ $_j != 3 ] || fr_llega master-turno; done; done; fr_llega skill-estandar; r="$r$(fr_dice "$(fr_hook stop)")"
[ "$r" = "frena frena frena avisa nada frena frena frena avisa nada nada" ] && ok "fr: tres frenos por turno, avisa y suelta; el turno siguiente vuelve a frenar, hasta que se invoca la skill" || bad "fr: el tope no soltó el turno, no avisó o apagó el freno para los siguientes; got: $r"

# Quien entregó recibe la respuesta: cita el PR que esta sesión nombró primero, con un commit que nunca había visto. No es una entrega.
fr_nueva; fr_llega mensaje-mandado; fr_llega master-turno '.origin.body="#12 integrado a develop: 6d4f082"'; o1="$(fr_hook stop)$(fr_hook llega-sesion)"
fr_llega master-turno '.origin.body="PR #12 revisado (6d4f082), falta el caso vacío"'; o1="$o1$(fr_hook stop)"; fr_llega master-turno '.origin.body="PR #13 abierto"'; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: la respuesta sobre un PR que esta sesión entregó no frena ni avisa; la entrega de otro PR sí frena" \
  || bad "fr: frenó a quien entregó por la respuesta que le dieron, o calló ante una entrega ajena; got: $o1 / $o2"

# Quien revisa contesta sobre ese mismo PR, y le mandan la corrección: es otra entrega, aunque ya haya hablado del PR.
fr_nueva; fr_llega master-turno; fr_llega skill-estandar; fr_llega mensaje-mandado '.message.content[0].input.message="PR #12: falta el caso vacío"'; o1="$(fr_hook stop)"
fr_llega master-turno '.origin.body="PR #12 corregido, commit 5d314db"'; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: la segunda entrega del mismo PR vuelve a frenar a quien lo revisa" \
  || bad "fr: a quien revisa no lo frenó la corrección, o lo frenó sin que llegara nada; got: $o1 / $o2"

# Un commit cuenta como el mismo aunque lo citen con más o menos caracteres.
fr_nueva; fr_llega mensaje-mandado '.message.content[0].input.message="Listo en a1b2c3d"'; fr_llega master-turno '.origin.body="a1b2c3d4e5 revisado"'; o1="$(fr_hook stop)"; fr_llega master-turno '.origin.body="b1b2c3d4e5 listo"'; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: reconoce el commit propio aunque la respuesta lo cite más largo" || bad "fr: no reconoció el commit propio, o tomó por propio el ajeno; got: $o1 / $o2"

# Sesión larga y ya empezada: parte de la última compactación, lo dice, y en adelante lee solo lo nuevo. Todo lo leído pasa por grep: se anota.
mkdir -p "$FRH/bin"; printf '#!/usr/bin/env bash\ntee -a "%s/leido" | "%s" "$@"\n' "$FRH" "$(type -P grep)" > "$FRH/bin/grep"; chmod +x "$FRH/bin/grep"
fr_paja() { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) printf "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"%0100d\"}]}}\n", i }' >> "$FRT"; }
fr_lee() { : > "$FRH/leido"; PATH="$FRH/bin:$PATH" fr_hook stop; }
fr_nueva; fr_llega master-turno '.origin.body="PR #1 PRINCIPIO"'; fr_paja 30000; fr_llega compactacion; fr_paja 9000
o1="$(fr_lee)"; _ini="$(grep -c PRINCIPIO "$FRH/leido")"; fr_paja 10; fr_llega master-turno; o2="$(fr_lee)"; _lee=$(wc -c < "$FRH/leido")
{ [ "$(fr_dice "$o1")" = avisa ] && [ "$_ini" = 0 ] && [ "$(fr_dice "$o2")" = frena ] && [ "$_lee" -gt 1000 ] && [ "$_lee" -lt 10000 ]; } && ok "fr: registro largo → la primera vez no pasa de la última compactación y lo dice; después lee solo lo nuevo" \
  || bad "fr: leyó el principio del registro, volvió a leer lo ya leído o no dijo que empezó a medias; got: $o1 / principio $_ini, leyó $_lee / $o2"

# El renglón que Claude Code todavía está escribiendo no se pierde.
fr_nueva; fr_llega skill-estandar; fr_hook stop >/dev/null; _l="$(jq -c .uuid=\"cortada\" "$FILAS/master-turno.json")"; printf '%s' "${_l:0:300}" >> "$FRT"; o1="$(fr_hook stop)"; printf '%s\n' "${_l:300}" >> "$FRT"; o2="$(fr_hook stop)"
{ [ -z "$o1" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: una entrega leída a medio escribir cuenta cuando termina de escribirse" || bad "fr: se perdió la entrega que se estaba escribiendo; got: $o1 / $o2"

# Los números de PR se repiten entre repos y una sesión dura meses: lo que nombró hace 15 días ya no cuenta como suyo; hace 2, sí.
fr_hace() { date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -v-"$1"d +%Y-%m-%dT%H:%M:%S.000Z; }
r=""; for _d in 15 2; do for _junto in si no; do                    # leído todo junto, o en dos fines de turno
  fr_nueva; fr_llega mensaje-mandado ".timestamp=\"$(fr_hace $_d)\""; [ $_junto = si ] || r="$r$(fr_hook stop)"; fr_llega master-turno; r="$r$(fr_dice "$(fr_hook stop)") "
done; done
[ "$r" = "frena frena nada nada " ] && ok "fr: un PR nombrado hace 15 días ya no es de esta sesión y su entrega frena; nombrado hace 2, es la respuesta" || bad "fr: dejó pasar la entrega de un PR con un número viejo, u olvidó el de hace dos días; got: $r"

# Quien ajusta el freno a su gusto: con un solo freno por turno suelta al segundo intento, y con un día de memoria el PR de hace dos ya es ajeno.
fr_nueva; fr_llega master-turno; r="$(FORZAR_REVISION_MAX_FRENOS=1 fr_hook stop | jq -r .decision) $(fr_dice "$(FORZAR_REVISION_MAX_FRENOS=1 fr_hook stop '.stop_hook_active=true')")"
[ "$r" = "block avisa" ] && ok "fr: FORZAR_REVISION_MAX_FRENOS cambia cuántas veces frena en un turno" || bad "fr: no respetó cuántos frenos se le pidieron; got: $r"
r=""; for _o in 1 3; do fr_nueva; fr_llega mensaje-mandado ".timestamp=\"$(fr_hace 2)\""; fr_llega master-turno; r="$r$(fr_dice "$(FORZAR_REVISION_OLVIDA_DIAS=$_o fr_hook stop)") "; done
[ "$r" = "frena nada " ] && ok "fr: FORZAR_REVISION_OLVIDA_DIAS cambia a los cuántos días olvida un PR" || bad "fr: no respetó a los cuántos días olvidar; got: $r"

# El estado de una sesión que no termina nunca no crece sin límite: al guardar se quitan los vencidos.
fr_nueva; fr_llega skill-estandar; fr_hook stop >/dev/null; _e="$FRH/cfg/state/forzar-revision/$FRS.json"; _viejos=$(($(date +%s) - 15 * 86400))
jq -c --argjson t "$_viejos" '.de = ([range(5000) | {key: "#\(.)", value: {q: "yo", t: $t}}] | from_entries)' "$_e" > "$_e.x" && mv "$_e.x" "$_e"; _a=$(wc -c < "$_e"); fr_llega mensaje-mandado; fr_hook stop >/dev/null; _b=$(wc -c < "$_e")
{ [ "$_a" -gt 100000 ] && [ "$_b" -lt 1000 ] && grep -q '#12' "$_e"; } && ok "fr: al guardar, el estado suelta lo vencido y conserva lo de hoy" || bad "fr: el estado de la sesión crece sin límite, o perdió lo reciente; tenía $_a bytes, quedó en $_b"

# El estado se borra a los 14 días sin usarse; el de una sesión que sigue corriendo, no. El PR #77 solo consta en el estado: si se borrara,
# la respuesta frenaría. Su candado tampoco, aunque lleve semanas sin tocarse: si otro evento lo tiene tomado, borrarlo dejaría entrar a dos.
fr_nueva; fr_llega skill-estandar; fr_hook stop >/dev/null; _e="$FRH/cfg/state/forzar-revision/$FRS.json"; jq -c '.de["#77"] = {q: "yo", t: now}' "$_e" > "$_e.x" && mv "$_e.x" "$_e"
cp "$_e" "${_e%/*}/vieja.json"; : > "${_e%/*}/vieja.json.candado"; ln "$_e.candado" "$FRH/mismo"; touch -t 202001010000 "${_e%/*}"/vieja.json* "$_e.candado"; _a="$(ls "${_e%/*}" | grep -c .)"; fr_llega master-turno '.origin.body="PR #77 revisado"'; o1="$(fr_hook stop)"; r="$(ls "${_e%/*}" | tr '\n' ' ')$([ "$_e.candado" -ef "$FRH/mismo" ] || echo "otro candado")"
{ [ "$_a" = 4 ] && [ "$r" = "${_e##*/} ${_e##*/}.candado " ] && [ -z "$o1" ]; } && ok "fr: se borra el estado de las sesiones que ya no corren y se queda el de la viva" || bad "fr: se acumulan estados viejos, o borró el de la sesión viva; había $_a, quedan: $r; got: $o1"

# El registro cambió por debajo (la sesión se mudó de carpeta o de máquina), a uno más chico o a otro más grande: vuelve a empezar y lo dice.
r=""; for _n in 1 60; do
  fr_nueva; fr_llega mensaje-mandado; fr_paja 20; fr_hook stop >/dev/null; : > "$FRT"; fr_paja $_n; fr_llega master-turno '.origin.body="PR #12 revisado"'; r="$r$(fr_dice "$(fr_hook stop)") "; fr_llega master-turno '.origin.body="PR #13 abierto"'; r="$r$(fr_dice "$(fr_hook stop)") "
done
[ "$r" = "avisa frena avisa frena " ] && ok "fr: con otro registro debajo vuelve a empezar, lo dice y no olvida qué PR eran suyos" || bad "fr: leyó desde un punto que no existe, calló o frenó a ciegas; got: $r"

# Dos fines de turno a la vez no se pisan la cuenta. El cruce se provoca siempre: el primero se detiene al leer el registro, ya adentro, hasta que
# el segundo también entre a leer; si el segundo espera su turno, como debe, el primero sigue solo al medio segundo.
mkdir -p "$FRH/lento"; cat > "$FRH/lento/tail" <<'STUB'
#!/bin/bash
n=0; : > "$CRUCE.$QUIEN"
[ "$QUIEN" != a ] || until [ -e "$CRUCE.b" ] || [ $((n += 1)) -gt 50 ]; do sleep 0.01; done
exec /usr/bin/tail "$@"
STUB
chmod +x "$FRH/lento/tail"; export CRUCE="$FRH/cruce"; fr_freno() { grep -ho 'freno [0-9]* de [0-9]*' "$@" | sort -k2n | tr '\n' ' '; }
fr_nueva; fr_llega master-turno; rm -f "$CRUCE".*
QUIEN=a PATH="$FRH/lento:$PATH" fr_hook stop '.stop_hook_active=true' > "$FRH/a" & fr_espera "$CRUCE.a"; QUIEN=b PATH="$FRH/lento:$PATH" fr_hook stop '.stop_hook_active=true' > "$FRH/b"; wait
r="$(fr_freno "$FRH/a" "$FRH/b")"; [ "$r" = "freno 1 de 3 freno 2 de 3 " ] && ok "fr: dos eventos a la vez cuentan dos frenos" || bad "fr: dos eventos se pisaron la cuenta; got: $r"

# Con muchos a la vez, como cuando llegan varios mensajes juntos, cada uno cuenta.
fr_nueva; fr_llega master-turno; rm -f "$FRH"/m*; for _i in 1 2 3 4 5 6 7 8; do FORZAR_REVISION_MAX_FRENOS=20 fr_hook stop '.stop_hook_active=true' > "$FRH/m$_i" & done; wait
r="$(fr_freno "$FRH"/m*)"; [ "$r" = "$(printf 'freno %s de 20 ' 1 2 3 4 5 6 7 8)" ] && ok "fr: ocho eventos a la vez cuentan ocho frenos" || bad "fr: con muchos a la vez se perdieron frenos; got: $r"

# A uno lo matan a media lectura, con el candado tomado: el siguiente entra sin esperar y cuenta.
fr_nueva; fr_llega master-turno; rm -f "$CRUCE".*; jq -c --arg t "$FRT" '.transcript_path=$t' "$EVENTOS/stop.json" > "$FRH/evento"
QUIEN=a PATH="$FRH/lento:$PATH" CLAUDE_CONFIG_DIR="$FRH/cfg" bash "$HOOKS/forzar-revision.sh" < "$FRH/evento" > "$FRH/a" 2>/dev/null & _p=$!; fr_espera "$CRUCE.a"; { kill -9 $_p; wait $_p; } 2>/dev/null
r="[$(cat "$FRH/a")] $(fr_freno <(fr_hook stop))"; [ "$r" = "[] freno 1 de 3 " ] && ok "fr: si a uno lo matan a medias, el siguiente frena como si nada" || bad "fr: el que murió a medias dejó trabado al siguiente; got: $r"

# Si otro no suelta el candado, o no hay con qué tomarlo, no frena y dice cuál de las tres cosas pasó. (El plazo de espera se acorta a un segundo.)
mkdir -p "$FRH/corto" "$FRH/roto" "$FRH/sinperl"; printf '#!/bin/bash\nexec "%s" "${@:1:$#-1}" 1\n' "$(command -v perl)" > "$FRH/corto/perl"; printf '#!/bin/bash\nexit 2\n' > "$FRH/roto/perl"; chmod +x "$FRH"/*/perl
for _t in bash jq cat tr stat find mkdir basename; do ln -s "$(command -v $_t)" "$FRH/sinperl/$_t"; done
fr_nueva; fr_llega master-turno; fr_hook stop >/dev/null; _k="$FRH/cfg/state/forzar-revision/$FRS.json.candado"
r="$( { exec 9>"$_k"; perl -MFcntl=:flock -e 'open(my $f, ">&=", 9); flock($f, LOCK_EX)'; PATH="$FRH/corto:$PATH" fr_hook stop 9>&-; } | jq -r .systemMessage)|$(PATH="$FRH/roto:$PATH" fr_hook stop | jq -r .systemMessage)|$(jq -c --arg t "$FRT" '.transcript_path=$t' "$EVENTOS/stop.json" | PATH="$FRH/sinperl" CLAUDE_CONFIG_DIR="$FRH/cfg" "$BASH" "$HOOKS/forzar-revision.sh" | jq -r .systemMessage)"
case "$r" in *"otro evento"*"no freno"*"|"*"no pude tomar"*"no freno"*"|"*"falta perl"*"no freno"*) ok "fr: con el candado ocupado, sin poder tomarlo o sin perl, no frena y dice cuál de las tres fue" ;; *) bad "fr: sin candado frenó a ciegas o no dijo por qué; got: $r" ;; esac

# Compactar no perdona la entrega que ya se había visto; la que ya se revisó, o la de antes de que el freno empezara a leer la sesión, no vuelve.
fr_nueva; fr_llega master-turno; r="$(fr_dice "$(fr_hook stop)")"; fr_llega compactacion; r="$r $(fr_dice "$(fr_hook stop)")"; fr_llega skill-estandar; fr_llega compactacion; r="$r $(fr_dice "$(fr_hook stop)")"
fr_nueva; fr_llega master-turno; fr_llega compactacion; r="$r $(fr_dice "$(fr_hook stop)")"
[ "$r" = "frena frena nada nada" ] && ok "fr: lo pendiente sigue pendiente después de compactar; lo ya revisado y lo de antes de empezar, no" || bad "fr: compactar borró lo pendiente, o revivió lo que no debía; got: $r"

# La persona lo apaga con un archivo, para una sesión o para la máquina, aunque la sesión ya esté abierta: ni avisa ni frena, y lo dice una vez.
r=""; for _a in apagado.$FRS apagado; do
  fr_nueva; fr_llega master-turno; r="$r$(fr_dice "$(fr_hook stop)")"; _k="$FRH/cfg/state/forzar-revision"; touch "$_k/apagado.otra-sesion"; r="$r $(fr_dice "$(fr_hook stop)")"; touch -t 202001010000 "$_k/$_a"
  o1="$(fr_hook stop)"; r="$r $(fr_dice "$o1") $(fr_dice "$(fr_hook stop)") $(fr_dice "$(fr_hook llega-sesion)")"; printf '%s' "$o1" | grep -q "$_k/$_a: no aviso ni freno" || r="$r sin decir cómo se enciende"
  fr_hook stop '.session_id="otra"' >/dev/null; [ -e "$_k/$_a" ] || r="$r se borró solo"; rm "$_k/$_a"; r="$r $(fr_dice "$(fr_hook stop)") | "
done
[ "$r" = "frena frena avisa nada nada frena | frena frena avisa nada nada frena | " ] && ok "fr: apagado para la sesión o la máquina, ni avisa ni frena y lo dice una vez; al quitar el archivo vuelve" || bad "fr: apagado siguió actuando, calló que lo está o no se pudo volver a encender; got: $r"

# Lo que no se puede leer no frena, y se dice una vez: sin la ficha del agente, o sin registro.
fr_nueva; fr_llega agente-turno; o1="$(fr_hook stop)"; o2="$(fr_hook stop)"; o3="$(fr_hook stop '.transcript_path="/no/existe.jsonl"')"
{ [ "$(fr_dice "$o1")" = avisa ] && [ -z "$o2" ] && [ "$(fr_dice "$o3")" = avisa ]; } && ok "fr: lo que no puede leer no frena y lo dice, sin repetirlo en cada turno" \
  || bad "fr: frenó a ciegas, calló o repitió el aviso; got: $o1 / $o2 / $o3"

# Sin dónde llevar la cuenta de los frenos no hay tope: no frena, y lo dice. Un mensaje que llega sin su texto tampoco frena.
fr_nueva; mkdir -p "$FRH/cfg/state/forzar-revision"; chmod 500 "$FRH/cfg/state/forzar-revision"; fr_llega master-turno; o1="$(fr_hook stop)"; chmod 700 "$FRH/cfg/state/forzar-revision"
fr_nueva; fr_llega master-turno 'del(.origin.body)'; o2="$(fr_hook stop)"
{ [ "$(fr_dice "$o1")" = avisa ] && printf '%s' "$o1" | grep -q 'no puedo guardar' && [ "$(fr_dice "$o2")" = avisa ] && printf '%s' "$o2" | grep -q 'sin su texto'; } && ok "fr: si no puede llevar la cuenta, o el mensaje llega sin texto, no frena y dice por qué" \
  || bad "fr: frenó sin poder contar, o calló que un mensaje llegó sin texto; got: $o1 / $o2"

# Cuando la entrega llega como turno, a Claude se lo dicen ahí mismo; a la persona que escribe, o por una consulta, no le sale nada.
fr_nueva; fr_ficha general-purpose; r="$(fr_dice "$(fr_hook llega-agente)") $(fr_dice "$(fr_hook llega-sesion)")"; o1="$(fr_hook llega-agente)"; o2="$(fr_hook llega-sesion)"
fr_ficha web-fetch; r="$r $(fr_dice "$(fr_hook llega-agente)") $(fr_dice "$(fr_hook llega-sesion '.prompt|=sub("PR #12 abierto: el";"Voy al 80 %: el")')") $(fr_dice "$(fr_hook llega-sesion '.prompt="revisa el PR #12"|.transcript_path="/no/existe.jsonl"')")"
{ [ "$r" = "le dice le dice nada nada nada" ] && fr_cita "$o1" && fr_cita "$o2"; } && ok "fr: al llegar una entrega Claude recibe la orden de revisarla; con una consulta, un aviso o lo que escribe la persona, nada" \
  || bad "fr: a Claude no le llegó la orden de revisar, o le llegó sin que hubiera entrega; got: $r"

# Recién instalado el cerebro, los comandos que quedaron conectados avisan al llegar la entrega y frenan al cerrar el turno.
FRI="$(mktemp -d "${TMPDIR:-/tmp}/brain-fri.XXXXXX")"; HOME="$FRI" bash "$INSTALLER" >/dev/null 2>&1
fr_puesto() { local c; c="$(jq -r --arg e "$2" '.hooks[$e][]?.hooks[]?.command | select(test("forzar-revision"))' "$FRI/.claude/settings.json")"; [ -n "$c" ] && jq -c --arg t "$FRT" '.transcript_path=$t' "$EVENTOS/$1.json" | env -u CLAUDE_CONFIG_DIR HOME="$FRI" bash -c "$c"; }
fr_nueva; o1="$(fr_puesto llega-sesion UserPromptSubmit)"; fr_llega master-turno; o2="$(fr_puesto stop Stop)"
{ [ "$(fr_dice "$o1")" = "le dice" ] && [ "$(fr_dice "$o2")" = frena ]; } && ok "fr: instalado, avisa al llegar la entrega y frena al cerrar el turno" || bad "fr: el instalador no lo dejó conectado a sus dos momentos; got: $o1 / $o2"
rm -rf "$FRH" "$FRI"
