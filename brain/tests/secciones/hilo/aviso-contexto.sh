# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b6) aviso-contexto: HUB que HACE — umbral ALTO/CRÍTICO, dispara el checkpoint mecánico, no gotea (rediseño 2026-09-17) =="
# Contrato: el hook DEJA de reportar cada 5% y de deferir ("tú decides"). SILENCIO total bajo el umbral
# ALTO (80% del punto REAL de compact = GOV); al CRUZARLO EJECUTA el checkpoint MECÁNICO (vuelca el andamio
# a disco, cero tokens de modelo) y emite UNA orden; UNA escalada más al CRÍTICO (92%). El denominador es el
# punto real (autoCompactWindow si el auto-compact está ACTIVO; si no, la ventana del modelo) y NO miente
# cuando autoCompactEnabled=false. Cada aserción marcada [↯viejo] FALLA contra un hook que gotee por escalón
# de 5% y nunca dispare un checkpoint, y pasa con este contrato.
ACHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-achome.XXXXXX")"   # HOME aislado: la capa user real no contamina
BRAINREPO="$SCRIPT_DIR/.."                                     # trae bin/checkpoint-mecanico.js → el disparo es REAL
# ac_run <ctx> <window|''> <settingsjson|''> [sid] → deja el mensaje en $ACMSG y el root usado en $ACLAST
ac_run() {
  local ctx="$1" win="$2" set="$3" sid="${4:-s1}" root
  root="$(mktemp -d "${TMPDIR:-/tmp}/brain-ac.XXXXXX")/r"; mkdir -p "$root/.claude/memory"
  [ -n "$set" ] && printf '%s' "$set" > "$root/.claude/settings.json"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"hola"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$ctx}}}" > "$root/t.jsonl"
  local envw=(); [ -n "$win" ] && envw=(AVISO_CONTEXTO_WINDOW_TOKENS="$win")
  # bash-3.2-safe: "${envw[@]}" sobre un array VACÍO bajo `set -u` lanza "unbound variable" en bash <4.4
  # (el /bin/bash 3.2 de macOS) → mataba la substitución ANTES de correr el hook en los casos win="" (ventana
  # derivada del modelo) → ACMSG vacío (los 15 FP de b6). El idiom ${arr[@]+"${arr[@]}"} expande a nada sin error.
  ACMSG="$(printf '%s' "{\"session_id\":\"$sid\",\"transcript_path\":\"$root/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" ${envw[@]+"${envw[@]}"} CLAUDE_PROJECT_DIR="$root" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty')"
  ACLAST="$root"
}

# ── (a) NO gotea: silencio total bajo el umbral, aunque el ctx trepe muchos escalones de 5% ──
GOTEO_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-goteo.XXXXXX")/r"; mkdir -p "$GOTEO_ROOT/.claude/memory"
ac_step() { # $1=ctx, MISMA sesión/root, ventana 1M forzada
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$GOTEO_ROOT/t.jsonl"
  printf '%s' "{\"session_id\":\"goteo\",\"transcript_path\":\"$GOTEO_ROOT/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$GOTEO_ROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
goteo=0
for c in 300000 400000 500000 600000 700000 750000 780000; do   # 30%→78% de 1M, subiendo
  [ -n "$(ac_step "$c")" ] && goteo=1
done
[ "$goteo" = 0 ] \
  && ok "[↯viejo] b6a: barrido 30%→78% (misma sesión) → SILENCIO TOTAL, no gotea (el viejo emitía en CADA escalón de 5%)" \
  || bad "b6a: el hook emitió por debajo del umbral ALTO (¿volvió el goteo por escalón?)"
rm -rf "$(dirname "$GOTEO_ROOT")"

# ── (b) al umbral DISPARA el checkpoint mecánico (andamio a disco) + orden, no reporte ──
ac_run 700000 1000000 ""
{ [ -z "$ACMSG" ] && [ ! -f "$ACLAST/.claude/memory/hilo-mental-actual.andamio.md" ]; } \
  && ok "[↯viejo] b6b: bajo el umbral (70% de 1M) → SILENCIO y SIN checkpoint (no dispara nada)" \
  || bad "b6b: por debajo del umbral habló o disparó un checkpoint; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"
ac_run 820000 1000000 ""
{ printf '%s' "$ACMSG" | grep -q '/checkpoint' && printf '%s' "$ACMSG" | grep -q '/compact'; } && ok "b6b: cruza el umbral ALTO (82%) → ordena /checkpoint y /compact" || bad "b6b: al cruzar el umbral ALTO no ordenó /checkpoint y /compact; got: $ACMSG"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do [ -f "$ACLAST/.claude/memory/hilo-mental-actual.andamio.md" ] && break; sleep 0.3; done
[ -s "$ACLAST/.claude/memory/hilo-mental-actual.andamio.md" ] \
  && ok "[↯viejo] b6b: cruza el umbral → DISPARA el checkpoint mecánico (andamio volcado a disco, cero tokens) — el viejo nunca hacía trabajo" \
  || bad "b6b: el andamio NO apareció al cruzar el umbral (el hook no disparó el checkpoint mecánico)"
rm -rf "$(dirname "$ACLAST")"

# ── escalada ALTO→CRÍTICO y re-arme tras compact (una sola escalada, sin goteo dentro de banda) ──
ESC_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-esc.XXXXXX")/r"; mkdir -p "$ESC_ROOT/.claude/memory"
ac_esc() { # $1=ctx, MISMA sesión/root, ventana 1M
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$ESC_ROOT/t.jsonl"
  printf '%s' "{\"session_id\":\"esc\",\"transcript_path\":\"$ESC_ROOT/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$ESC_ROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
e1="$(ac_esc 820000)"   # cruza ALTO (82%) → emite (banda 1)
e2="$(ac_esc 850000)"   # sigue en banda 1 (85% < 92%) → SILENCIO (no gotea dentro de banda)
e3="$(ac_esc 940000)"   # cruza CRÍTICO (94%) → escala (banda 2)
e4="$(ac_esc 960000)"   # sigue en banda 2 → SILENCIO
{ [ -n "$e1" ] && [ -z "$e2" ] && [ -n "$e3" ] && [ -z "$e4" ]; } \
  && ok "[↯viejo] b6-escalada: ALTO emite, 85% CALLA (misma banda), CRÍTICO escala, 96% CALLA — a lo sumo 2 disparos, sin goteo" \
  || bad "b6-escalada: cadencia mal (e1=$e1 · e2=$e2 · e3=$e3 · e4=$e4)"
printf '%s' "$e3" | grep -q '🚨' \
  && ok "b6-escalada: el disparo CRÍTICO va en tono más urgente (🚨 RAYANDO el compact)" || bad "b6-escalada: el crítico no escaló el tono; got: $e3"
e5="$(ac_esc 300000)"   # ctx baja (compact) → banda 0 → silencio y RE-ARMA
e6="$(ac_esc 820000)"   # vuelve a subir → emite de nuevo
{ [ -z "$e5" ] && [ -n "$e6" ]; } \
  && ok "b6-escalada: tras compact (ctx baja) se RE-ARMA sola → vuelve a disparar al re-cruzar el umbral" || bad "b6-escalada: no se re-armó (e5=$e5 · e6=$e6)"
rm -rf "$(dirname "$ESC_ROOT")"

# ── (c) DENOMINADOR = el punto REAL de compact (mockea autoCompactWindow) ──
# ctx 760K con autoCompactWindow 900K en un modelo 1M: el CLI corta en 867K → va al 87% de ahí.
ac_run 760000 "" '{"model":"claude-opus-4-8","autoCompactWindow":900000,"autoCompactEnabled":true}'
printf '%s' "$ACMSG" | grep -q '~87% de tu punto de compact 867K' \
  && ok "b6c: 760K → 87% del punto de compact (867K), no de autoCompactWindow ni de la ventana del modelo" \
  || bad "b6c: no midió contra el punto de compact; got: $ACMSG"
printf '%s' "$ACMSG" | grep -q 'ventana del modelo: 1000K' \
  && ok "b6c: la ventana del modelo (1000K) va como dato extra honesto" || bad "b6c: perdió la ventana del modelo como dato extra; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# (c2) El override adelanta el corte: con 95 el aviso crítico llega antes de los 883K donde el CLI corta de verdad.
acov() { ac_run "$1" "" "{\"model\":\"claude-opus-4-8\",\"autoCompactWindow\":950000,\"env\":{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"$2\"}}"; rm -rf "$(dirname "$ACLAST")"; }
acov 815000 95; printf '%s' "$ACMSG" | grep -q 'RAYANDO' && printf '%s' "$ACMSG" | grep -q '~92% de tu punto de compact 883K' \
  && ok "b6c2: override 95 en settings, 815K → aviso crítico contra 883K" || bad "b6c2: override 95 a 815K no dio el aviso crítico; got: $ACMSG"
acov 700000 95; [ -z "$ACMSG" ] && ok "b6c2: override 95, 700K → silencio" || bad "b6c2: override 95 avisó a 700K; got: $ACMSG"
acov 800000 100; printf '%s' "$ACMSG" | grep -q 'punto de compact 917K' && ok "b6c2: override 100 → el corte es 917K, no 950K" || bad "b6c2: override 100 no dio 917K; got: $ACMSG"
acov 600000 70; printf '%s' "$ACMSG" | grep -q 'punto de compact 651K' && ok "b6c2: override 70, 600K → avisa antes de los 651K" || bad "b6c2: override 70 calló a 600K; got: $ACMSG"
# el entorno del proceso manda sobre settings
ACMSG=""; export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=70; acov 600000 100; unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
printf '%s' "$ACMSG" | grep -q 'punto de compact 651K' && ok "b6c2: el override del entorno manda sobre el de settings" || bad "b6c2: ignoró el override del entorno; got: $ACMSG"
# (c3) contra la realidad: la línea compact_boundary es la que escribe el CLI (2.1.352), con otro número de tokens
acmed() { local r; r="$(mktemp -d "${TMPDIR:-/tmp}/brain-acm.XXXXXX")"; mkdir -p "$r/.claude/memory"
  printf '%s' '{"model":"claude-opus-4-8","autoCompactWindow":950000,"env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"95"}}' > "$r/.claude/settings.json"
  printf '%s\n' '{"parentUuid":null,"isSidechain":false,"type":"system","subtype":"compact_boundary","content":"Conversation compacted","level":"info","compactMetadata":{"trigger":"'"$2"'","preTokens":'"$1"',"postTokens":39554,"durationMs":75733}}' '{"message":{"usage":{"cache_read_input_tokens":820000}}}' > "$r/t.jsonl"
  printf '{"session_id":"m","transcript_path":"%s"}' "$r/t.jsonl" | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" CLAUDE_PROJECT_DIR="$r" bash "$HOOKS/aviso-contexto.sh" | jq -r '.hookSpecificOutput.additionalContext // empty'; rm -rf "$r"; }
o="$(acmed 760000 auto)"; printf '%s' "$o" | grep -q 'cortó en 760K, no en 883K' && ok "b6c3: el último compact automático cayó lejos de lo calculado → lo dice" || bad "b6c3: calló un corte real lejos del calculado; got: $o"
o="$(acmed 884500 auto)"; case "$o" in *'cortó en'*) bad "b6c3: avisó con un corte real que cuadra; got: $o" ;; *'883K'*) ok "b6c3: el corte real cuadra → sin advertencia" ;; *) bad "b6c3: no emitió el aviso; got: $o" ;; esac
o="$(acmed 500000 manual)"; case "$o" in *'cortó en'*) bad "b6c3: tomó un /compact manual como corte del CLI; got: $o" ;; *'883K'*) ok "b6c3: un /compact manual no cuenta como corte del CLI" ;; *) bad "b6c3: no emitió el aviso; got: $o" ;; esac

# ── (d) RESPETA autoCompactEnabled=false — no miente sobre el auto-compact ──
# 850K = 85% de la ventana del modelo (claude-opus-4-8 = 1M CONOCIDO). Con el auto-compact APAGADO, ACW no
# gobierna y el corte NO es automático: el mensaje dice la VERDAD y NUNCA afirma "el auto-compact ... dispara
# al llenarse la ventana" (la línea FIJA que el hook viejo imprimía SIEMPRE, mintiendo cuando estaba apagado).
ac_run 850000 "" '{"model":"claude-opus-4-8","autoCompactWindow":900000,"autoCompactEnabled":false}'
{ printf '%s' "$ACMSG" | grep -qi 'auto-compact APAGADO' && ! printf '%s' "$ACMSG" | grep -q 'cortará'; } \
  && ok "b6d: autoCompactEnabled=false → dice 'auto-compact APAGADO → el corte lo decides tú'" \
  || bad "b6d: no comunicó que el auto-compact está apagado; got: $ACMSG"
printf '%s' "$ACMSG" | grep -q '~85% de tu ventana 1000K' \
  && ok "b6d: ACW no gobierna con el auto-compact apagado → mide contra la ventana del modelo (85% de 1000K)" \
  || bad "b6d: usó autoCompactWindow como techo pese al auto-compact apagado; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# ── (b6-ventana) detección de la VENTANA del modelo, leída en el denominador nombrado ──
acden() { ac_run "$1" "" "{\"model\":\"$2\"}"; printf '%s' "$ACMSG"; }
printf '%s' "$(acden 850000 'opus[1m]')" | grep -q 'tu ventana 1000K' \
  && ok "b6-ventana: marcador '[1m]' → 1000K" || bad "b6-ventana: [1m] mal derivado"
b6v_unk="$(acden 170000 'opus')"
[ -z "$b6v_unk" ] \
  && ok "b6-ventana: modelo DESCONOCIDO (sin [1m] ni listado) → SIN ventana → SILENCIO (ya no inventa 200K)" \
  || bad "b6-ventana: un modelo desconocido inventó ventana y emitió; got: $b6v_unk"
for nativo in claude-opus-4-8 claude-opus-5 claude-opus-4-7 claude-sonnet-5 claude-fable-5 claude-mythos-5; do
  printf '%s' "$(acden 850000 "$nativo")" | grep -q 'tu ventana 1000K' \
    && ok "b6-ventana 1M-nativo: $nativo → 1000K" || bad "b6-ventana 1M-nativo: $nativo NO detectado como 1M"
done
b6v_s45="$(acden 170000 'claude-sonnet-4-5')"
[ -z "$b6v_s45" ] \
  && ok "b6-ventana: sonnet-4-5 (parecido pero NO listado) → DESCONOCIDO → SILENCIO (ni 1M por error ni 200K inventado)" \
  || bad "b6-ventana: sonnet-4-5 derivó una ventana que no debía; got: $b6v_s45"

# ── (b6-invariante) modelo DESCONOCIDO → NO se inventa ventana, ni con ctx enorme ("si no sabe, que no
# invente"). Un código que cayera a 200K y, por el invariante físico, promoviera a 1M, EMITIRÍA; aquí calla.
# Estos asertos FALLAN contra ese código. La auto-corrección física sigue viva SOLO cuando la ventana YA se
# estableció por EVIDENCIA (override/[1m]/modelo listado) — se ejercita en b6-escape-hatch. ──
b6i_big="$(acden 850000 'opus')"
[ -z "$b6i_big" ] \
  && ok "b6-invariante: modelo desconocido + ctx 850K → SILENCIO (no inventa 200K ni promueve a 1M)" \
  || bad "b6-invariante: inventó ventana para un modelo desconocido y emitió; got: $b6i_big"

# ── (b6-transcript) la VENTANA se deriva del MODELO DE RUNTIME del transcript, no solo de settings.json ──
# Causa del FP 200K REAL (vivido en vivo): el modelo elegido en runtime (p. ej. Opus 5.5) NO queda escrito en
# settings.json → sin leer el transcript, model="" → desconocido → hoy SILENCIO (antes: default 200K → urgencia
# falsa en una sesión de 1M con ctx<200K). Fix: leer .message.model del transcript (gana sobre settings.json).
actx() { # $1=ctx $2=model-en-transcript $3=settings(o '') → deja ACMSG/ACLAST
  local R; R="$(mktemp -d "${TMPDIR:-/tmp}/brain-actx.XXXXXX")/r"; mkdir -p "$R/.claude/memory"
  [ -n "$3" ] && printf '%s' "$3" > "$R/.claude/settings.json"
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' \
    "{\"type\":\"assistant\",\"isSidechain\":false,\"message\":{\"model\":\"$2\",\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$R/t.jsonl"
  ACMSG="$(printf '%s' "{\"session_id\":\"stx-$RANDOM\",\"transcript_path\":\"$R/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" CLAUDE_PROJECT_DIR="$R" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty')"
  ACLAST="$R"
}
actx 850000 'claude-opus-5-5' ''
printf '%s' "$ACMSG" | grep -q 'tu ventana 1000K' \
  && ok "b6-transcript: Opus5.5@850K → ventana 1M DERIVADA DEL TRANSCRIPT (85% emite)" \
  || bad "b6-transcript: no derivó 1M del modelo del transcript; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"
actx 850000 'claude-opus-5-5' '{"model":"claude-haiku-4-5"}'
printf '%s' "$ACMSG" | grep -q 'tu ventana 1000K' \
  && ok "b6-transcript: el modelo de runtime del transcript (opus-5, listado 1M) GANA sobre settings.json (haiku, no listado)" \
  || bad "b6-transcript: settings.json pisó al modelo de runtime del transcript; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# (b6-transcript-synthetic) C3/A3: un modelo "<synthetic>" (límite de sesión / error
# de API / interrupción) NO debe TAPAR el último modelo REAL anterior. Transcript: assistant opus-5-5 (1M) y
# LUEGO assistant <synthetic>; con ctx 850K el reduce salta "<synthetic>" → deriva 1M del opus-5-5 → EMITE 85%.
SYNR="$(mktemp -d "${TMPDIR:-/tmp}/brain-syn.XXXXXX")/r"; mkdir -p "$SYNR/.claude/memory"
printf '%s\n' \
  '{"type":"user","message":{"role":"user"}}' \
  '{"type":"assistant","isSidechain":false,"message":{"model":"claude-opus-5-5","usage":{"cache_read_input_tokens":850000}}}' \
  '{"type":"assistant","isSidechain":false,"message":{"model":"<synthetic>","usage":{"cache_read_input_tokens":850000}}}' > "$SYNR/t.jsonl"
SYNMSG="$(printf '%s' "{\"session_id\":\"syn\",\"transcript_path\":\"$SYNR/t.jsonl\"}" \
  | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" CLAUDE_PROJECT_DIR="$SYNR" bash "$HOOKS/aviso-contexto.sh" \
  | jq -r '.hookSpecificOutput.additionalContext // empty')"
printf '%s' "$SYNMSG" | grep -q 'tu ventana 1000K' \
  && ok "b6-transcript: '<synthetic>' NO tapa el modelo real anterior (opus-5-5 → 1M, emite 85%)" \
  || bad "b6-transcript: '<synthetic>' tapó el modelo real → ventana perdida/silencio; got: $SYNMSG"
rm -rf "$(dirname "$SYNR")"

# ── (b6-escape-hatch) AVISO_CONTEXTO_WINDOW_TOKENS fija la ventana, distinto del fallback del invariante ──
ac_run 425000 500000 ""
printf '%s' "$ACMSG" | grep -q 'tu ventana 500K' \
  && ok "b6-escape-hatch: WINDOW_TOKENS=500K forzada (85%) → respeta 500K" || bad "b6-escape-hatch: no respetó el override; got: $ACMSG"
rm -rf "$(dirname "$ACLAST")"

# ── (b6-estado-fuera) los sellos de throttle van bajo $HOME/.claude/state/<cksum>, no dentro del repo ──
# El canal del usuario es `git status` del repo: debe quedar limpio de sellos.
ac_run 820000 1000000 ""
b6ef_root="$ACLAST"; b6ef_state="$( HOME="$ACHOME" cortex_state_dir "$b6ef_root" )"
{ [ -n "$ACMSG" ] && [ -z "$(find "$b6ef_root/.claude" -name '.contexto-aviso*' -o -name '.cuota-fetch-forzado' 2>/dev/null)" ]; } \
  && ok "b6-estado-fuera: con banda cruzada, el repo queda SIN sellos de throttle (git status limpio)" \
  || bad "b6-estado-fuera: dejó un sello dentro del repo"
[ -n "$(find "$b6ef_state" -type f 2>/dev/null)" ] \
  && ok "b6-estado-fuera: el sello vive en \$HOME/.claude/state/<cksum del repo>" \
  || bad "b6-estado-fuera: no encontré el sello bajo \$HOME/.claude/state/"
rm -rf "$(dirname "$b6ef_root")"
# self-heal: un sello que una versión anterior dejó dentro del repo se retira al correr el hook
b6sh_root="$(mktemp -d "${TMPDIR:-/tmp}/brain-ac.XXXXXX")/r"; mkdir -p "$b6sh_root/.claude/memory"
: > "$b6sh_root/.claude/memory/.cuota-fetch-forzado"; : > "$b6sh_root/.claude/memory/.contexto-aviso"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"hola"}}' '{"message":{"usage":{"cache_read_input_tokens":820000}}}' > "$b6sh_root/t.jsonl"
printf '%s' "{\"session_id\":\"sh\",\"transcript_path\":\"$b6sh_root/t.jsonl\"}" \
  | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$b6sh_root" bash "$HOOKS/aviso-contexto.sh" >/dev/null 2>&1
[ -z "$(find "$b6sh_root/.claude/memory" -name '.contexto-aviso*' -o -name '.cuota-fetch-forzado' 2>/dev/null)" ] \
  && ok "b6-estado-fuera: el hook retira el sello viejo que quedó dentro del repo (self-heal)" \
  || bad "b6-estado-fuera: no retiró el sello viejo dentro del repo"
rm -rf "$(dirname "$b6sh_root")"

# ── (b6-staleness) anclaje al último /compact (FP post-compact) — vía emitir/callar ──
ac_raw() { # $@ = líneas del transcript ; ventana 1M forzada, root fresco
  local root; root="$(mktemp -d "${TMPDIR:-/tmp}/brain-raw.XXXXXX")/r"; mkdir -p "$root/.claude/memory"
  printf '%s\n' "$@" > "$root/t.jsonl"
  ACMSG="$(printf '%s' "{\"session_id\":\"raw\",\"transcript_path\":\"$root/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$root" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty')"
  rm -rf "$(dirname "$root")"
}
ac_raw '{"message":{"usage":{"cache_read_input_tokens":944000}}}' '{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"resumen"}}'
[ -z "$ACMSG" ] \
  && ok "b6-staleness: post-compact SIN usage fresco → SILENCIO (no reporta el 944K PRE-compact como 94%)" || bad "b6-staleness: gritó el tamaño pre-compact; got: $ACMSG"
ac_raw '{"type":"user","message":{"role":"user"}}' '{"message":{"usage":{"cache_read_input_tokens":944000}}}'
{ [ -n "$ACMSG" ] && printf '%s' "$ACMSG" | grep -q '(944K)'; } \
  && ok "b6-staleness: ctx 944K SIN compact → SÍ emite (94%, la señal real sobrevive el anclaje)" || bad "b6-staleness: silenció un contexto genuinamente alto; got: $ACMSG"

# ── (b6-robust) fail-open + exclusión de sidechain + debounce PER-SESIÓN (F3) ──
o="$(printf '%s' '{"transcript_path":"/no/existe"}' | env HOME="$ACHOME" CLAUDE_PROJECT_DIR="$ACHOME" bash "$HOOKS/aviso-contexto.sh")"
is_silent "$o" && ok "b6-robust: sin transcript → silencio (fail-open)" || bad "b6-robust: reaccionó sin transcript; got: $o"
ac_raw '{"type":"user"}'
[ -z "$ACMSG" ] && ok "b6-robust: transcript sin usage → silencio (fail-open)" || bad "b6-robust: reaccionó sin usage; got: $ACMSG"
ac_raw '{"message":{"usage":{"cache_read_input_tokens":50}}}' '{"isSidechain":true,"message":{"usage":{"cache_read_input_tokens":999999}}}'
[ -z "$ACMSG" ] && ok "b6-robust: ignora el usage de sidechain (mide el hilo principal, ctx=50)" || bad "b6-robust: contó el usage del subagente; got: $ACMSG"
F3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-f3.XXXXXX")/r"; mkdir -p "$F3ROOT/.claude/memory"
acf3() { # $1=ctx $2=sid ; MISMO repo/root, ventana 1M
  printf '%s\n' '{"type":"user","message":{"role":"user"}}' "{\"message\":{\"usage\":{\"cache_read_input_tokens\":$1}}}" > "$F3ROOT/t.jsonl"
  printf '%s' "{\"session_id\":\"$2\",\"transcript_path\":\"$F3ROOT/t.jsonl\"}" \
    | env HOME="$ACHOME" CLAUDE_BRAIN_DIR="$BRAINREPO" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 CLAUDE_PROJECT_DIR="$F3ROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
f3a="$(acf3 820000 sesA)"   # A cruza ALTO → emite
f3b="$(acf3 820000 sesA)"   # A misma banda → silencio (su propio stamp)
f3c="$(acf3 820000 sesB)"   # B mismo repo/banda → emite (el stamp de A NO la silencia)
{ [ -n "$f3a" ] && [ -z "$f3b" ] && [ -n "$f3c" ]; } \
  && ok "b6-robust F3: debounce PER-SESIÓN (A emite · A re-silencia su banda · B emite pese al stamp de A, sin thrash per-repo)" \
  || bad "b6-robust F3: el debounce se pisó entre sesiones (a=$f3a · b=$f3b · c=$f3c)"
rm -rf "$(dirname "$F3ROOT")"
rm -rf "$ACHOME"

# ── (b6-cuota) aviso-contexto dispara TAMBIÉN por la cuota (5h/semanal) — diseño 2026-10-19 ──────────
# El hook pone la cuota enfrente del modelo DURANTE el trabajo. Dispara por contexto O por cuota; el mensaje
# trae AMBAS líneas. Debounce por umbral y por VENTANA (re-arma al cambiar resets_at). Snapshot rancio/ausente
# → fuerza cortex-fetch DESPRENDIDO (throttle 5min; espera ~5s el mtime) o calla la cuota. Cada aserto FALLA
# contra el hook pre-cuota (que NUNCA emitía una línea de cuota). HOME/XDG_CACHE aislados: ni ve el snapshot
# real ni dispara el cortex-fetch real (el fetch se inyecta por AVISO_CUOTA_FETCH_CMD; sin él, no busca en PATH).
QHOME="$(mktemp -d "${TMPDIR:-/tmp}/brain-qhome.XXXXXX")"
QROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-qr.XXXXXX")/r"; mkdir -p "$QROOT/.claude/memory"
QCACHE="$QHOME/.cache/cortex"; mkdir -p "$QCACHE"
# Los sellos del hook viven en el state dir (cortex_state_dir), no en el .claude/memory del repo: se calcula igual que el hook.
QSTATE="$(HOME="$QHOME" CLAUDE_CONFIG_DIR= bash -c '. "'"$HOOKS"'/estado-cerebro-comun.sh" 2>/dev/null; cortex_state_dir "'"$QROOT"'" 2>/dev/null')"
[ -n "$QSTATE" ] || QSTATE="$QHOME/.claude/state/$(printf '%s' "$QROOT" | cksum | awk '{print $1}')"
printf '%s\n' '{"type":"user","message":{"role":"user"}}' '{"message":{"usage":{"cache_read_input_tokens":100000}}}' > "$QROOT/t.jsonl"   # ctx 10% de 1M → el contexto NO dispara (aísla la cuota)
QNOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
QOLD="$(date -u -v-40M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '40 min ago' +%Y-%m-%dT%H:%M:%SZ)"
mksnap() { printf '{"updated_at":"%s","stale":false,"five_hour":{"percent":%s,"resets_at":"%s","is_active":true},"weekly":{"percent":%s,"resets_at":"2026-10-28T14:00:00Z"}}\n' "$1" "$2" "$3" "$4" > "$QCACHE/state.json"; }
qrun() { local sid="$1" fetch="${2:-}"
  printf '%s' "{\"session_id\":\"$sid\",\"transcript_path\":\"$QROOT/t.jsonl\"}" \
    | env HOME="$QHOME" XDG_CACHE_HOME="$QHOME/.cache" AVISO_CONTEXTO_WINDOW_TOKENS=1000000 AVISO_CUOTA_FETCH_CMD="$fetch" CLAUDE_PROJECT_DIR="$QROOT" bash "$HOOKS/aviso-contexto.sh" \
    | jq -r '.hookSpecificOutput.additionalContext // empty'
}
# (1) ctx bajo + 5h=85 fresco → dispara por cuota, con la línea de cuota Y la de contexto (AMBAS)
mksnap "$QNOW" 85 "2026-10-21T20:00:00Z" 9
q1="$(qrun sA)"
printf '%s' "$q1" | grep -q 'Ventana 5h: 85%' \
  && ok "b6-cuota: ctx bajo + 5h 85% → dispara con la línea de cuota (el hook pre-cuota NUNCA la emitía)" \
  || bad "b6-cuota: no emitió la línea de cuota; got: $q1"
printf '%s' "$q1" | grep -q 'Contexto ~10%' \
  && ok "b6-cuota: el mensaje trae AMBAS líneas (contexto breve + cuota)" \
  || bad "b6-cuota: falta la línea de contexto; got: $q1"
# (2) mismo estado, misma sesión/resets → debounce (no re-emite)
is_silent "$(qrun sA)" \
  && ok "b6-cuota: mismo umbral + misma ventana → silencio (debounce por umbral)" \
  || bad "b6-cuota: re-emitió sin cruzar banda nueva"
# (2b) la misma ventana sube al segundo umbral (95) → vuelve a disparar
mksnap "$QNOW" 96 "2026-10-21T20:00:00Z" 9
printf '%s' "$(qrun sA)" | grep -q 'Ventana 5h: 96%' \
  && ok "b6-cuota: la misma ventana cruza 95% → vuelve a disparar" || bad "b6-cuota: calló al cruzar el 95% de la ventana de 5h"
# (3) resets_at cambia (ventana nueva) → re-arma, vuelve a disparar aunque el % siga igual
mksnap "$QNOW" 85 "2026-10-21T21:00:00Z" 9
printf '%s' "$(qrun sA)" | grep -q 'Ventana 5h: 85%' \
  && ok "b6-cuota: cambia resets_at (ventana nueva) → RE-ARMA y vuelve a disparar" \
  || bad "b6-cuota: no re-armó al cambiar resets_at"
# (4) semanal cruza 80 con 5h baja → dispara por la ventana semanal
mksnap "$QNOW" 30 "2026-10-21T21:00:00Z" 82
printf '%s' "$(qrun sWk)" | grep -q 'Semanal: 82%' \
  && ok "b6-cuota: semanal cruza 80% (5h baja) → dispara por la ventana semanal" \
  || bad "b6-cuota: no disparó por la semanal"
# (5) snapshot RANCIO + cortex-fetch (mock) que reescribe FRESCO 88% → usa el dato NUEVO
mksnap "$QOLD" 50 "2026-10-21T21:00:00Z" 9
QFETCH="$QHOME/fetch-mock.sh"
cat > "$QFETCH" <<'MOCK'
#!/usr/bin/env bash
sleep 0.3
printf '{"updated_at":"%s","stale":false,"five_hour":{"percent":88,"resets_at":"2026-10-21T21:00:00Z","is_active":true},"weekly":{"percent":9,"resets_at":"2026-10-28T14:00:00Z"}}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${XDG_CACHE_HOME}/cortex/state.json"
MOCK
chmod +x "$QFETCH"
touch -t 202610210000 "$QCACHE/state.json"   # mtime genuinamente viejo → el cambio del fetch SÍ se detecta por mtime
printf '%s' "$(qrun sF "$QFETCH")" | grep -q 'Ventana 5h: 88%' \
  && ok "b6-cuota: snapshot rancio + cortex-fetch fuerza refresco → usa el dato NUEVO (88%), no el rancio (50%)" \
  || bad "b6-cuota: no usó el snapshot refrescado por el fetch forzado"
# (6) snapshot RANCIO + SIN cortex-fetch (máquina sin widget) → calla la cuota; ctx bajo → silencio total, sin colgar
mksnap "$QOLD" 88 "2026-10-21T23:00:00Z" 9
is_silent "$(qrun sN)" \
  && ok "b6-cuota: snapshot rancio + sin cortex-fetch → calla la cuota (sin widget), no cuelga ni inventa" \
  || bad "b6-cuota: habló con snapshot rancio y sin fetch disponible"
# (7) GATE por fetched_at: el hook relanza cortex-fetch SOLO si el
#     ÚLTIMO fetch corrió hace ≥30 min (por `fetched_at`, cuándo CORRIÓ, NO `updated_at`). Si corrió hace
#     <30 min pero no trajo datos (stale, API caída) NO relanza → no maltrata la compu. Falla vs el hook viejo
#     (que miraba updated_at/stale y relanzaba cada 5 min con la API caída).
QFMARK="$QHOME/fetch-ran.marker"
QFMOCK="$QHOME/fetch-mark.sh"
cat > "$QFMOCK" <<MOCK
#!/usr/bin/env bash
touch "$QFMARK"
printf '{"updated_at":"%s","fetched_at":"%s","stale":false,"five_hour":{"percent":77,"resets_at":"2026-10-21T21:00:00Z","is_active":true},"weekly":{"percent":9,"resets_at":"2026-10-28T14:00:00Z"}}\n' "\$(date -u +%Y-%m-%dT%H:%M:%SZ)" "\$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "\${XDG_CACHE_HOME}/cortex/state.json"
MOCK
chmod +x "$QFMOCK"
# snapshot con fetched_at explícito + stale (la API cayó: corrió pero sin datos nuevos)
mksnapF() { printf '{"updated_at":"%s","fetched_at":"%s","stale":true,"five_hour":{"percent":%s,"resets_at":"2026-10-21T21:00:00Z","is_active":true},"weekly":{"percent":9,"resets_at":"2026-10-28T14:00:00Z"}}\n' "$1" "$2" "$3" > "$QCACHE/state.json"; }
QF10="$(date -u -v-10M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '10 min ago' +%Y-%m-%dT%H:%M:%SZ)"
# (7a) fetched_at hace 40 min (+ stale) → NO ha corrido en 30 min → SÍ relanza (1 vez)
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK"
mksnapF "$QOLD" "$QOLD" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sFa "$QFMOCK" >/dev/null
[ -f "$QFMARK" ] \
  && ok "b6-cuota: fetched_at ≥30 min (no ha corrido) → relanza cortex-fetch (1 vez)" \
  || bad "b6-cuota: no relanzó con fetched_at viejo"
# (7b) fetched_at hace 10 min + stale (corrió pero la API cayó) → NO relanza (no maltrata la compu)
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sFb "$QFMOCK" >/dev/null
[ ! -f "$QFMARK" ] \
  && ok "b6-cuota: fetched_at <30 min + stale (API caída) → NO relanza (previene el maltrato a la compu)" \
  || bad "b6-cuota: relanzó pese a que el fetch corrió hace <30 min (maltrato)"
# (7b2) el fetch se forzó hace menos de 5 min y no dejó dato (murió) → NO relanza en cada llamada
rm -f "$QFMARK"; : > "$QSTATE/.cuota-fetch-forzado"
mksnapF "$QOLD" "$QOLD" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sFb2 "$QFMOCK" >/dev/null
[ ! -f "$QFMARK" ] \
  && ok "b6-cuota: fetch forzado hace <5 min sin dato nuevo → NO relanza" || bad "b6-cuota: relanzó el fetch pese a haberlo forzado hace <5 min"
# (7c) (d.2) AVISO HONESTO «sin datos»: snapshot SIGUE rancio + HAY widget + fetched_at <30min (la lectura
#      corrió pero falló: sin red/API caída). NO relanza (7b) pero AVISA honesto en vez de callar (callar
#      dejaría ver "todo bien" con un dato viejo). Debounce 1 vez por EPISODIO; re-arma con dato fresco.
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK" "$QSTATE/.contexto-aviso.d/sSD.sindatos"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
qSD1="$(qrun sSD "$QFMOCK")"
printf '%s' "$qSD1" | grep -qi 'sin datos: la última lectura' \
  && ok "b6-cuota (d.2): rancio + widget + fetched_at <30min → AVISA «sin datos: la última lectura falló» (no calla)" \
  || bad "b6-cuota (d.2): no avisó del dato stale; got: $qSD1"
# (7d) debounce: misma sesión, mismo episodio stale → silencio (no repite el aviso)
is_silent "$(qrun sSD "$QFMOCK")" \
  && ok "b6-cuota (d.2): mismo episodio stale → silencio (debounce 1×/episodio)" \
  || bad "b6-cuota (d.2): repitió el aviso «sin datos» en el mismo episodio"
# (7e) re-arma: vuelve un dato FRESCO (cierra el episodio, borra el stamp); luego stale otra vez → vuelve a avisar
mksnap "$QNOW" 30 "2026-10-21T21:00:00Z" 9    # fresco + cuota baja → sin disparo, pero cierra el episodio stale
qrun sSD "$QFMOCK" >/dev/null
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
printf '%s' "$(qrun sSD "$QFMOCK")" | grep -qi 'sin datos: la última lectura' \
  && ok "b6-cuota (d.2): tras un dato fresco RE-ARMA → vuelve a avisar en el próximo episodio stale" \
  || bad "b6-cuota (d.2): no re-armó el aviso tras el dato fresco"
# (7f) máquina SIN widget: stale + fetched_at reciente pero sin cortex-fetch → NO avisa (nada que relanzar ni de qué informar), como hoy
rm -f "$QSTATE/.contexto-aviso.d/sSDnw.sindatos"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
is_silent "$(qrun sSDnw)" \
  && ok "b6-cuota (d.2): sin widget (sin cortex-fetch) → calla aunque el dato esté stale (como hoy)" \
  || bad "b6-cuota (d.2): avisó «sin datos» en una máquina sin widget"
# (el "un solo fetch con dos sesiones a la vez" lo garantiza el CANDADO de cortex-fetch —flock/lockf,
#  verificado en el punto 1—, no el hook; no se re-prueba aquí con un mock sin candado.)
# (7g/7h) WIDGET APAGADO: con la marca ~/.cache/cortex/apagado, aviso-contexto NO relanza el fetch (rompería
#     "apagar apaga todo") NI avisa «sin datos» (sin widget corriendo no hay lectura que esperar). Falla vs el
#     hook sin la marca (7a relanzaría, 7c avisaría).
# (7g) marca apagado + fetched_at viejo (que en 7a relanzaría) → NO relanza
rm -f "$QSTATE/.cuota-fetch-forzado" "$QFMARK"
: > "$QCACHE/apagado"
mksnapF "$QOLD" "$QOLD" 50; touch -t 202610210000 "$QCACHE/state.json"
qrun sApg "$QFMOCK" >/dev/null
[ ! -f "$QFMARK" ] \
  && ok "b6-cuota (apagado): con la marca de apagado NO relanza el fetch aunque el dato esté viejo (apagar apaga todo)" \
  || bad "b6-cuota (apagado): relanzó el fetch con el widget apagado"
# (7h) marca apagado + fetched_at reciente (que en 7c avisaría «sin datos») → NO avisa
rm -f "$QSTATE/.contexto-aviso.d/sApg2.sindatos"
mksnapF "$QOLD" "$QF10" 50; touch -t 202610210000 "$QCACHE/state.json"
is_silent "$(qrun sApg2 "$QFMOCK")" \
  && ok "b6-cuota (apagado): con la marca de apagado NO avisa «sin datos» (sin widget no hay lectura que esperar)" \
  || bad "b6-cuota (apagado): avisó «sin datos» con el widget apagado"
rm -f "$QCACHE/apagado"
rm -rf "$QHOME" "$(dirname "$QROOT")"
