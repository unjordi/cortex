# analizar-comando-git.sh — LIB compartida (NO es un hook; se hace `source`). Razona sobre un comando
# git/glab/gh para los hooks y scripts que la sourcean → UNA sola lógica, no diverge.
# bash-3.2-safe. El consumidor verifica
# jq/git si los necesita. Vive junto a los hooks (como delegacion-comun.sh) → viaja en el mismo copy.
# shellcheck shell=bash

# ── PATH-AUGMENT para gh/glab ────────────────────────────────────────────────────────────────────────
# En un launch GUI de Claude Code el subproceso-hook hereda el PATH MÍNIMO de launchd (/usr/bin:/bin:…),
# donde jq SÍ está (el guard corre) pero gh/glab NO (viven en /opt/homebrew/bin —Apple Silicon— o
# /usr/local/bin —Intel/Linux—) → TODA consulta de destino/lista de MR por API salía VACÍA y el fail-safe
# frenaba merges/releases LEGÍTIMOS ya autorizados ("la consulta de la base falló en el entorno del hook").
# Se AÑADEN (al FINAL, JAMÁS al frente: un gh/glab ya alcanzable —o un MOCK de test en el PATH— SIEMPRE
# gana; solo rescatamos el caso en que NO estaba) los dirs canónicos donde viven estos CLIs. PRECISIÓN
# PURA — NO afloja ningún gate: solo hace RESOLUBLE un destino que antes fallaba por ENTORNO; un destino
# 'main' resuelto sigue disparando el gate estricto de release, y un merge sin OK sigue frenando.
#   · ACG_EXTRA_BIN (colon-sep, opcional) se antepone a la lista canónica → escape hatch de config Y gancho
#     de test (inyectar un dir con un mock sin tocar el sistema).
#   · ACG_PATH_AUGMENT=0 lo DESACTIVA → un test puede simular fielmente "gh/glab genuinamente ausente".
# Idempotente (no re-agrega un dir ya en PATH) · bash-3.2-safe · corre 1× al sourcear la lib.
acg__augmenta_path() {
  [ "${ACG_PATH_AUGMENT:-1}" = 0 ] && return 0
  local d IFS=:
  for d in ${ACG_EXTRA_BIN:-} /opt/homebrew/bin /usr/local/bin "$HOME/.linuxbrew/bin" "$HOME/.local/bin" "$HOME/bin"; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    case ":$PATH:" in *":$d:"*) : ;; *) PATH="$PATH:$d" ;; esac
  done
  export PATH
}
acg__augmenta_path

# ── SEGMENTACIÓN ejecutor-aware — ENTRADA ÚNICA de los 9 guards que antes
# copiaban a mano "quita lo entrecomillado" (7 sitios, 3 políticas de despoje distintas). Cierra DOS
# huecos OPUESTOS con el MISMO criterio (nunca hay que elegir un lado):
#   (a) FALSO NEGATIVO — `eval "git push origin develop"` / `bash -c "…"` / `sh -c '…'`: el span
#       entrecomillado ES shell que el intérprete va a EJECUTAR, no dato inerte → antes acg_despoja_comillas
#       lo borraba entero y los 5 git-guards quedaban ciegos al comando real. Se REINYECTA sin comillas.
#   (b) el CUERPO de un heredoc (`<<[-]DELIM … DELIM`) es STDIN: dato si alimenta un ESCRITOR (cat/tee/
#       >>archivo/…) — nunca se ejecuta — pero ES CÓDIGO si alimenta un INTÉRPRETE (bash/sh/zsh/dash/ksh/
#       python[3]/perl/ruby/pwsh: `bash <<EOF … EOF`). El filtro viejo de proteger-arbol descartaba TODO
#       heredoc sin mirar el consumidor: cerraba el FP de `cat >> doc.md <<EOF` pero abría el FN simétrico
#       de `bash <<EOF … EOF` (commit invisible). Un solo criterio decide los dos: el TOKEN antes de `<<`.
# acg_segmentos_ejecutables(cmd) → cmd con los heredocs resueltos (cuerpo conservado o descartado según el
# consumidor) y los spans entrecomillados de un EJECUTOR reinyectados; el resto de comillas (dato) las
# quita acg_despoja_comillas (abajo), que ahora es un WRAPPER de esta función — cada caller que ya la usaba
# (16 sitios en esta lib + 3 hooks) hereda el fix sin tocar su propio código.
# Una comilla que es DATO (un `-m "…"`, un grep) puede traer adentro el texto de un ejecutor: `-m "nunca bash -c
# \"git reset --hard\""`. Eso no corre. Aquí se quitan las comillas INTERNAS de esos spans, para que la reinyección
# de abajo no lo tome por código. El span de un ejecutor real (eval, bash -c) se entrega sin sus comillas, como lo
# recibe el shell que lo corre (`\"` → `"`). Con una comilla sin cerrar, el texto se deja como está.
acg__aplana_dato_citado() {   # $1=texto → spans de dato sin comillas adentro; spans de ejecutor, abiertos
  printf '%s' "$1" | tr '\n' '\001' | awk '
    BEGIN{ sp="[ \t\001]"; nsp="[^ \t\001]"
      ej="(^|" sp ")(eval|(" nsp "*/)?(bash|sh|zsh|dash|ksh)(\\.exe)?(" sp "+(-[oO]" sp "+" nsp "+|--(rcfile|init-file)" sp "+" nsp "+|--[A-Za-z][A-Za-z0-9-]*|-[A-Za-z]+))*" sp "+-[A-Za-z]*c(" sp "+--)?)" sp "+$" }
    { n=length($0); out=""; q=""
      for(i=1;i<=n;i++){ c=substr($0,i,1)
        if(q==""){
          if(c=="\\"){ out=out c substr($0,i+1,1); i++; continue }
          if(c=="\"" || c=="\047"){ q=c; crudo=""; plano=""; cod=(out ~ ej); continue }
          out=out c; continue }
        if(c==q){ out=out (cod ? crudo : q plano q); q=""; continue }
        if(c=="\\" && q=="\""){ d=substr($0,i+1,1); i++; if(d=="\"") crudo=crudo d; else { crudo=crudo c d; plano=plano c d }; continue }
        crudo=crudo c; if(c!="\"" && c!="\047") plano=plano c }
      print (q=="" ? out : $0) }' | tr '\001' '\n'
}

acg_segmentos_ejecutables() {   # $1=cmd → texto con heredocs resueltos + comillas de EJECUTOR reinyectadas
  local cmd="$1" t
  t=$(printf '%s' "$cmd" | awk -v sq="'" -v dq='"' '
    BEGIN{ inhd=0; keep=0 }
    inhd==1 {
      s=$0; sub(/^[ \t]*/,"",s)
      if (s==delim) { inhd=0; next }
      if (keep==1) print
      next
    }
    {
      re="<<-?[ \t]*[" sq dq "]?[A-Za-z_][A-Za-z0-9_]*[" sq dq "]?"
      if (match($0, re)) {
        pre = substr($0, 1, RSTART-1)
        sub(/[ \t]+$/, "", pre)                        # quita el espacio pegado a "<<" (si no, el gsub de
        tok = pre                                       # abajo se come TODO el token: greedy hasta el ÚLTIMO separador)
        gsub(/^.*[ \t;&|]/, "", tok)                 # último token antes de "<<" (el comando que consume)
        gsub(/\.exe$/, "", tok)                        # tolera el binario Windows (bash.exe, sh.exe)
        d = substr($0, RSTART, RLENGTH); sub(/^<<-?[ \t]*/,"",d); gsub("[" sq dq "]","",d)
        delim = d; inhd = 1
        keep = (tok ~ /^(bash|sh|zsh|dash|ksh|python3?|perl|ruby|pwsh)$/) ? 1 : 0
      }
      print
    }')
  t=$(acg__aplana_dato_citado "$t")
  # Spans entrecomillados precedidos de un EJECUTOR → REINYECTA el contenido SIN comillas (es código). El resto
  # de comillas (dato) las quita acg_despoja_comillas. DOS ejecutores: (1) `eval "…"`; (2) un SHELL (bash/sh/
  # zsh/dash/ksh, con ruta o env delante) con `-c` en CUALQUIER bundle de flags que termine en c (`-lc`,`-ec`,
  # `-l -c`…). R4 #1 (auditoría 2026-10-23): antes solo casaba el token EXACTO `-c` → `bash -lc 'git push …'`,
  # `sh -lc …`, `bash -ec …`, `env bash -lc …` EVADÍAN. Anclar a un SHELL (no un `grep -c` cualquiera) evita el
  # FP de un `-c` de conteo. R5-3 (auditoría 2026-10-23, claudio): el flag-skip `([[:space:]]+-[A-Za-z]+)*` solo
  # casaba bundles de flags CORTOS → `bash --noprofile -c`, `--norc`, `-o pipefail -c`, `-O extglob -c`, `-c --`
  # EVADÍAN. Ahora el flag-skip reconoce: value-eaters cortos `-o/-O VALUE`, value-eaters largos
  # `--rcfile/--init-file VALUE`, flags largos `--xxx`, bundles cortos `-xxx`, y un `--` opcional TRAS el `-c`
  # (grupo 8) antes del código (grupo 9). (Residual conocido: `ssh host 'git push'` corre en el host REMOTO,
  # fuera de alcance; un flag largo value-eater distinto de --rcfile/--init-file dejaría su valor sin consumir.)
  t=$(printf '%s' "$t" | sed -E 's/(^|[[:space:]])eval[[:space:]]+"([^"]*)"/\1eval \2/g')
  t=$(printf '%s' "$t" | sed -E "s/(^|[[:space:]])eval[[:space:]]+'([^']*)'/\1eval \2/g")
  t=$(printf '%s' "$t" | sed -E 's/((^|[[:space:]])([^[:space:]]*\/)?(bash|sh|zsh|dash|ksh)(\.exe)?([[:space:]]+(-[oO][[:space:]]+[^[:space:]]+|--rcfile[[:space:]]+[^[:space:]]+|--init-file[[:space:]]+[^[:space:]]+|--[A-Za-z][A-Za-z0-9-]*|-[A-Za-z]+))*[[:space:]]+-[A-Za-z]*c)([[:space:]]+--)?[[:space:]]+"([^"]*)"/\1 \9/g')
  t=$(printf '%s' "$t" | sed -E "s/((^|[[:space:]])([^[:space:]]*\/)?(bash|sh|zsh|dash|ksh)(\.exe)?([[:space:]]+(-[oO][[:space:]]+[^[:space:]]+|--rcfile[[:space:]]+[^[:space:]]+|--init-file[[:space:]]+[^[:space:]]+|--[A-Za-z][A-Za-z0-9-]*|-[A-Za-z]+))*[[:space:]]+-[A-Za-z]*c)([[:space:]]+--)?[[:space:]]+'([^']*)'/\1 \9/g")
  printf '%s\n' "$t"
}

# Colapsa un salto de línea DENTRO de comillas ' o " a un ESPACIO (fuera de comillas, intacto). Sin esto, el sed
# LINE-BASED de acg_despoja_comillas/acg_comillas_a_marca NO elimina un VALOR entrecomillado MULTILÍNEA (un
# --body/--squash-message curado con sus líneas `PR: #…`/`Rama: …`): su `"` de apertura y cierre viven en líneas
# distintas, así `s/"[^"]*"//g` (una línea a la vez) no casa el span y su CONTENIDO se filtra como tokens reales.
# Un `#504` de trazabilidad que quede en la 1ª línea física del body envenenaba el conteo de posicionales
# (acg_mrid veía DOS candidatos de id → irresoluble → destino DESCONOCIDO:SIN-MRID → freno de un merge LEGÍTIMO).
# PORTABLE: convierte \n→\001 (sentinela) ANTES del awk — el BWK awk de macOS interpreta RS="\0" como RS=""
# (modo PÁRRAFO, parte en líneas en blanco), así que NO se puede confiar en "un solo registro" vía RS; con el
# sentinela el awk lee UNA sola línea, rastrea comillas char-a-char (escape-aware como acg_partir_subcomandos) y
# restaura \001→\n SOLO fuera de comillas. Un \n dentro de comillas → espacio (contenido literal, luego lo borra
# el sed de abajo). (\001 es seguro: un comando no trae ese byte de control.)
acg__nl_citado_a_espacio() {
  printf '%s' "$1" | tr '\n' '\001' | awk '{
    out=""; q=""; n=length($0);
    for(i=1;i<=n;i++){ c=substr($0,i,1);
      if(c=="\\" && q!="s"){ out=out c substr($0,i+1,1); i++; continue }
      if(q==""){
        if(c=="\001"){ out=out "\n" }
        else { if(c=="\047"){q="s"} else if(c=="\""){q="d"}; out=out c }
      } else if(q=="s"){ if(c=="\001") out=out " "; else { out=out c; if(c=="\047") q="" } }
      else { if(c=="\001") out=out " "; else { out=out c; if(c=="\"") q="" } } }
    print out }'
}

# Quita literales entre comillas simples o dobles → un "git push a develop" dentro de un mensaje de
# commit / dato de un grep / doc NO dispara los guards (Fix #2 · H13), PERO ya no a ciegas: primero pasa
# por acg_segmentos_ejecutables (arriba), que resuelve heredocs y reinyecta lo que un ejecutor SÍ corre, y
# por acg__nl_citado_a_espacio, que vuelve monolínea los valores entrecomillados multilínea para que el sed sí los quite.
acg_despoja_comillas() { printf '%s' "$(acg__nl_citado_a_espacio "$(acg_segmentos_ejecutables "$1")")" | sed "s/'[^']*'//g; s/\"[^\"]*\"//g"; }
# Como acg_despoja_comillas, pero deja la marca _Q_ en lugar del texto entrecomillado: para contar posicionales,
# un `-o 'a;b'` o un `origin "feat/x"` conserva su token (vaciarlo hacía que `-o` se comiera el remoto).
acg_comillas_a_marca() { printf '%s' "$(acg__nl_citado_a_espacio "$(acg_segmentos_ejecutables "$1")")" | sed "s/'[^']*'/_Q_/g; s/\"[^\"]*\"/_Q_/g"; }

# Parte un comando en SUBCOMANDOS por ; && || & | — QUOTE-AWARE (R5-4, auditoría 2026-10-23, claudio): un
# ;/&/| DENTRO de comillas ' o " NO parte. Antes un `awk '{gsub(/[;&|]/,"\n")}'` partía a ciegas →
# `git push -o 'a;b' origin develop`, `--push-option='a|b'`, `git -c 'http.extraHeader=a;b' push …`,
# `git -C 'dir;x' push …` quedaban cortados y el destino `develop` caía en un segmento que ya no era un
# `git push` → EVADÍAN. Las comillas de un EJECUTOR (eval/-c) ya fueron reinyectadas por
# acg_segmentos_ejecutables (sus separadores SÍ parten = subcomandos reales); las de DATO (-m '…') protegen
# su separador. Sobre un texto YA despojado (sin comillas) es idéntico al gsub viejo. Portable BSD+GNU.
# R6 (auditoría 2026-10-23, claudio — REGRESIÓN de R5-4): un backslash-escape `\"`/`\'` abría una comilla
# FALSA y se tragaba el `&& git push` que seguía (`bash -c "cd \"/a b\" && git push origin develop"`,
# `git commit -m "say \"hi" && git push origin develop`). FUERA de comilla SIMPLE (donde el shell trata el
# `\` como literal, no como escape) un `\<char>` consume AMBOS literalmente → el `"`/`'` escapado NO alterna
# el estado de comilla. Así el `&&` tras un `\"` vuelve a partir.
acg_partir_subcomandos() {   # $1=texto → un subcomando por línea
  # M9 (auditoría 2026-11-09): el input se procesa como UN registro (RS="\0") para que el estado de comilla NO se
  # reinicie en cada renglón. Antes el awk leía línea por línea (q="" al inicio de cada record) → un salto de
  # línea DENTRO de una comilla (un `git commit -m 'l1\nl2 git push origin develop'`) partía el string y el
  # `git push origin develop` de la línea 2 quedaba como su propio subcomando → FP. Ahora: un `\n` DENTRO de
  # comillas → espacio (contenido literal, luego lo borra despoja_comillas); un `\n` FUERA de comillas → separador
  # (como `;` — en shell un newline suelto separa comandos). (RS="\0" es seguro: un comando no trae bytes NUL.)
  printf '%s' "$1" | awk 'BEGIN{RS="\0"} {
    out=""; q=""; n=length($0);
    for(i=1;i<=n;i++){ c=substr($0,i,1);
      if(c=="\\" && q!="s"){ out=out c substr($0,i+1,1); i++; continue }
      if(q==""){
        if(c=="\047"){q="s"; out=out c}
        else if(c=="\""){q="d"; out=out c}
        else if(c==";"||c=="&"||c=="|"||c=="\n"){out=out "\n"}
        else out=out c
      } else if(q=="s"){ if(c=="\n") out=out " "; else { out=out c; if(c=="\047") q="" } }
      else { if(c=="\n") out=out " "; else { out=out c; if(c=="\"") q="" } } }
    print out }'
}

# ¿el comando contiene un `git commit`? (mismo ancla que acg_es_push — evita el drift de "grep sin
# frontera" que ya divergió en 2 de los hooks que hacían su propia copia a mano).
acg_es_commit() { printf '%s' "$1" | grep -qE 'git[[:space:]]+commit([[:space:]]|$)'; }

# Quita el VALOR de --repo/-R (p. ej. "-R org/develop") para que un repo cuyo nombre termine en
# /develop|/main NO genere un falso positivo de destino. (H11.)
acg_sin_flag_repo() { printf '%s' "$1" | sed -E 's/(--repo|-R)[[:space:]=]+[^[:space:]]+//g'; }

# Colapsa el PREFIJO de opciones globales de git entre `git` y su subcomando → `git --no-pager push …`,
# `git -c http.sslVerify=false push …`, `git --work-tree=/tmp push …` se normalizan a `git push …`. Sin
# esto, la adyacencia `git+push`/`git+commit` que exigen las detecciones se rompía y el comando evadía
# tanto los git-guards como el escaneo de secretos.
# Casos del VALOR de un value-eater (-c/-C/--git-dir/…) que la regex debe consumir como UNA unidad:
#   · git acepta MUCHAS globales además de `-c`/`-C` (`--no-pager`, `-p`/`-P`, `--work-tree`,
#     `--git-dir`, `--namespace`, `--exec-path`, `--no-replace-objects`, `--literal-pathspecs`, …) → cada
#     una rompía la adyacencia y evadía TODO el guard de flujo (crítico) y el escaneo de secretos. Se generaliza a la CLASE,
#     no a la enumeración: (a) el set que consume un VALOR por espacio o `=` (debe ir 1º en la alternación
#     para comerse ese valor) y (b) CUALQUIER otro token dash-led (flag booleano o `--x=val`), así una
#     global NUEVA de git ya no reabre el hueco. `(…)+` en ERE lo soportan GNU y BSD sed; POSIX
#     leftmost-longest hace que (a) gane sobre (b) cuando puede comerse el valor.
#   · el valor puede ir ENTRECOMILLADO con ESPACIOS —
#     `git -C "/ruta con espacios/repo" push origin develop`. Un `[^[:space:]]+` se cortaría en el 1er
#     espacio, dejaría `espacios/repo" push…` colgando y rompería la adyacencia (evasión TOTAL) → el valor
#     se hace QUOTE-AWARE: `"..."` / `'...'`
#     (con espacios adentro) se consume como UNA unidad. IMPORTANTE: este normalizador corre sobre el RAW
#     (comillas intactas) ANTES de cualquier despoje — un consumidor que primero despoje comillas debe
#     invertir el orden (normalizar el raw, luego despojar) o el valor entrecomillado queda vacío.
#   · la comilla puede ir EN MEDIO del valor — `git -c user.name="a b" push …` (shell-válido, cotidiano).
#     El valor MIXTO `key="val con espacio"` no es ni bare-completo ni quoted-completo, así que un
#     `[^space]+` se cortaría en el espacio interno y rompería la adyacencia (evasión TOTAL). El VALOR se
#     modela como una SECUENCIA
#     de (char que no es espacio ni comilla | run "…" | run '…'): `([^[:space:]"']|"[^"]*"|'[^']*')+` — así
#     `user.name="a b"` = `user.name=` + `"a b"` casa entero, y las comillas donde sea dentro del token se respetan.
#   · el espacio del valor puede ir ESCAPADO CON BACKSLASH en vez de entrecomillado
#     (`git -c a=b\ c push …` — el shell lo tokeniza como `-c "a=b c"`). Si el `\` se trata como char normal
#     la secuencia se corta en el espacio real (misma evasión) → se añade `\\.` (backslash+cualquier char)
#     como alternativa de la secuencia → el par escapado se consume como parte del valor.
# Solo casa opciones INMEDIATAMENTE tras `git` y se detiene en el 1er token NO-dash (el subcomando) → el
# `-c` de `git commit -c <commit>` (tras el subcomando) NO se toca, y `git push -u …` (0 globales) queda intacto.
#   · en Windows el binario es `git.exe`; `git.exe push origin develop` rompe el `git`+espacio que exigen
#     TODOS los detectores (evasión total en un OS que la plantilla soporta vía Git Bash) → el 1er sed
#     colapsa `git.exe`→`git` en posición de ejecutable (inicio / tras separador) antes de todo lo demás.
acg_normaliza_git_prefijo() {
  printf '%s' "$1" \
    | sed -E 's/(^|[^[:alnum:]._-])git\.exe([[:space:]])/\1git\2/g' \
    | sed -E "s/git[[:space:]]+((((-c|-C|--exec-path|--git-dir|--work-tree|--namespace|--attr-source|--config-env|--super-prefix)([[:space:]]+|=)([^[:space:]\"']|\"[^\"]*\"|'[^']*'|\\\\.)+)|(--?[a-zA-Z][a-zA-Z-]*(=([^[:space:]\"']|\"[^\"]*\"|'[^']*'|\\\\.)+)?))[[:space:]]+)+/git /g"
}

# Rama actual del repo OBJETIVO. $1=target_dir (opcional). Retro-compat: SIN arg cae a CLAUDE_PROJECT_DIR
# (= conducta de hoy, el repo de la SESIÓN); con arg evalúa la rama del repo que el comando REALMENTE toca.
acg_rama_actual() { git -C "${1:-${CLAUDE_PROJECT_DIR:-.}}" rev-parse --abbrev-ref HEAD 2>/dev/null; }

# ── RESOLVEDOR DE TARGET (cimiento cross-repo) ─────────────────────────────────────────────────────────
# Los git-guards keyeaban el "repo objetivo" desde CLAUDE_PROJECT_DIR (el repo donde ARRANCÓ la sesión), no
# desde el repo que el comando REALMENTE toca (otro cwd, un `-C <dir>`, un `cd <dir>`, un `--repo/-R`). Eso
# producía FN (dejar pasar un push a base en OTRO repo) y FP (gatear/bloquear el repo equivocado). Estos dos
# helpers resuelven el target por PRECEDENCIA explícita, fuente ÚNICA para los tres guards (no divergen).
# El `cwd` del payload es la señal correcta para el caso PELÓN: gh/glab/git sin destino resuelven desde el
# cwd, EXACTAMENTE el dato que la herramienta usaría. bash-3.2-safe · BSD+GNU sed.

# acg_expande_home(ruta) → la ruta con el `~` / `$HOME` INICIAL resuelto a $HOME. El shell expande esos
# prefijos ANTES de que el binario los vea (`cd ~/code/axon` → /home/…/code/axon), pero los guards leen el
# TEXTO del comando, donde el `~` sigue literal → `git -C '~/code/axon'` FALLA y el repo objetivo quedaba
# IRRESOLUBLE. Si TARGET_ROOT no resuelve a un repo git ⇒ (a) el slug del remoto sale VACÍO y la consulta
# de la base corre contra el
# repo del cwd del hook (otro repo, otro foro) → "no pude CONFIRMAR el destino"; (b) el `--repo` explícito
# no casaba con el slug local ⇒ INCIERTO ⇒ gateaba repos PERSONALES que están FUERA del alcance del guard.
# Corrección de DETECCIÓN de target (no afloja nada: solo hace que el dir que el guard inspecciona sea el
# MISMO que el shell usó). Solo el prefijo INICIAL, y solo `~`/`~/…`/`$HOME`/`${HOME}` (no `~otrousuario`,
# que no podemos resolver de forma portable). bash-3.2-safe, sin `eval`.
acg_expande_home() {   # $1=ruta → ruta con ~ / $HOME inicial expandido
  local p="$1"
  case "$p" in
    '~')            printf '%s' "$HOME" ;;
    '~/'*)          printf '%s/%s' "$HOME" "${p#\~/}" ;;
    '$HOME')        printf '%s' "$HOME" ;;
    '${HOME}')      printf '%s' "$HOME" ;;
    '$HOME/'*)      printf '%s/%s' "$HOME" "${p#\$HOME/}" ;;
    '${HOME}/'*)    printf '%s/%s' "$HOME" "${p#\$\{HOME\}/}" ;;
    *)              printf '%s' "$p" ;;
  esac
}

# acg_target_dir(cmd, payload_cwd) → DIRECTORIO del repo objetivo. Precedencia: -C > cd/pushd > payload_cwd
# > CLAUDE_PROJECT_DIR > '.'. Opera sobre el cmd CON comillas INTACTAS (para leer una ruta entrecomillada de
# -C/cd) y ANTES de acg_normaliza_git_prefijo (que DESPOJA el -C) → por eso el consumidor pasa el segmento
# ORIGINAL, no el normalizado. El modelo de valor (bare | "…" | '…' | \escapado) reusa el de normaliza_git_prefijo.
acg_target_dir() {   # $1=cmd  $2=payload_cwd → imprime el dir objetivo
  local cmd="$1" pcwd="${2:-}" d=""
  # (1) -C <dir> del git (quote-aware; el `.*` codicioso toma el ÚLTIMO -C, normalmente el único)
  d=$(printf '%s' "$cmd" | sed -nE "s/.*(^|[^[:alnum:]])-C[[:space:]=]+(\"[^\"]*\"|'[^']*'|([^[:space:]\"']|\\\\.)+).*/\2/p" | head -1)
  d=$(printf '%s' "$d" | sed -E "s/^[\"']//; s/[\"']\$//")
  d=$(acg_expande_home "$d")   # ~ y $HOME/${HOME} se expanden ANTES de juzgar opacidad
  # Un -C/cd con valor OPACO (una sustitución de shell $VAR/$(..)/`..` que NO era $HOME/~) no es un dir
  # resoluble en PreToolUse: se IGNORA y se cae a la siguiente precedencia (el cwd real), en vez de devolver un
  # dir inexistente que daría DIR-IRRESOLUBLE y frenaría en falso. FP real (corpus 2026-10-08, axon #442): un
  # `-C $M` de un comando LATERAL del compound —`gh pr merge … --repo org/x … ; git -C $M pull`— contaminaba el
  # dir del merge, aunque el merge trae --repo LITERAL. (El SCOPING no se afloja: un comando SIN --repo literal
  # cuyo cwd es opaco por un `cd $X &&` lo detecta acg_dir_opaco y GATEA — ver merge-develop-guard PASO 3b.)
  case "$d" in *'$'*|*'`'*) d="" ;; esac
  # `-C .` / `-C ./` = "el directorio ACTUAL" (equivale a sin -C) → NO es un dir distinto: se cae a la
  # precedencia del cwd real (cd previo > payload_cwd > PROJECT_DIR), que es lo que el shell usaría. Sin esto,
  # un `git -C . branch -D` resolvía el dir a `.` LITERAL (el cwd del PROCESO del hook, no el del comando) y la
  # detección del repo objetivo fallaba → evasión (M5 R3 2026-10-23). Un `-C ./subdir` SÍ es un dir distinto y se conserva.
  case "$d" in .|./) d="" ;; esac
  if [ -n "$d" ]; then printf '%s' "$d"; return 0; fi
  # (1b) A2 (auditoría 2026-11-09): GIT_DIR/--git-dir/--work-tree redirigen el repo que el push REALMENTE toca;
  # sin esto un `GIT_DIR=/otro/.git git push` (o `git --git-dir=… push`) parado en develop se juzgaba por la rama
  # del CWD → evasión. --work-tree ES el árbol de trabajo (ese dir); --git-dir/GIT_DIR apuntan a un `.git` → el
  # repo es su dir PADRE (si termina en /.git). Opaco ($VAR) → se ignora y cae a la siguiente precedencia.
  d=$(printf '%s' "$cmd" | sed -nE "s/.*(^|[^[:alnum:]])--work-tree[[:space:]=]+(\"[^\"]*\"|'[^']*'|([^[:space:]\"';&|]|\\\\.)+).*/\2/p" | head -1)
  [ -z "$d" ] && d=$(printf '%s' "$cmd" | sed -nE "s/.*(^|[^[:alnum:]])(--git-dir|GIT_DIR)[[:space:]=]+(\"[^\"]*\"|'[^']*'|([^[:space:]\"';&|]|\\\\.)+).*/\3/p" | head -1 | sed -E 's#/\.git/?$##')
  d=$(printf '%s' "$d" | sed -E "s/^[\"']//; s/[\"']\$//")
  d=$(acg_expande_home "$d")
  case "$d" in *'$'*|*'`'*) d="" ;; esac
  if [ -n "$d" ]; then printf '%s' "$d"; return 0; fi
  # (2) cd/pushd <dir> en el segmento (quote-aware; el valor NO cruza ;&|)
  d=$(printf '%s' "$cmd" | sed -nE "s/.*(^|[^[:alnum:]])(cd|pushd)[[:space:]]+(\"[^\"]*\"|'[^']*'|([^[:space:]\"';&|]|\\\\.)+).*/\3/p" | head -1)
  d=$(printf '%s' "$d" | sed -E "s/^[\"']//; s/[\"']\$//")
  d=$(acg_expande_home "$d")
  case "$d" in *'$'*|*'`'*) d="" ;; esac
  if [ -n "$d" ]; then printf '%s' "$d"; return 0; fi
  # (3) payload cwd  (4) CLAUDE_PROJECT_DIR  (5) '.'
  if [ -n "$pcwd" ]; then printf '%s' "$pcwd"; return 0; fi
  printf '%s' "${CLAUDE_PROJECT_DIR:-.}"
}

# acg_target_remote(cmd, payload_cwd) → slug `org/repo` del remoto objetivo (para gh/glab). Precedencia:
# --repo/-R explícito > remoto `origin` del DIR objetivo (que a su vez sigue -C > cd > cwd > PROJECT_DIR).

# Extrae el valor de --repo/-R como UNIDAD (bare | "…" | '…'), no con
# `[^[:space:]]+` que se corta en el primer espacio. Con `--repo "$R" --squash` sobre el cmd RAW,
# `[^[:space:]]+` capturaba `"$R"` completo (con comillas) → `acg_target_remote` devolvía el slug CON
# comillas → la consulta fallaba garantizado. Y si el CALLER despojaba comillas ANTES de grep (como hacía
# merge-develop-guard) el valor `"$R"` se BORRABA entero, dejando `--repo  --squash`, y el grep se comía
# el FLAG SIGUIENTE (`--squash`) como si fuera el slug — el guard creía que el repo se llamaba "--squash".
# Devuelve el slug LITERAL, o el token "OPACO" si el valor contiene una sustitución de shell ($/`/${) — un
# --repo "$VAR" es OPACO (no sabemos a qué repo apunta), NO "otro repo": el caller debe caer al remoto del
# dir objetivo (lo que el shell habría resuelto), NUNCA tratarlo como "repo ajeno ⇒ incierto ⇒ gatea".
acg_repo_explicito() {   # $1=cmd(RAW, comillas intactas) → slug LITERAL | "OPACO" | vacío
  local cmd="$1" m v
  m=$(printf '%s' "$cmd" | grep -oE "(--repo|-R)[[:space:]=]+(\"[^\"]*\"|'[^']*'|[^[:space:]]+)" | head -1)
  [ -n "$m" ] || { printf ''; return 0; }
  v=$(printf '%s' "$m" | sed -E "s/^(--repo|-R)[[:space:]=]+//")
  case "$v" in
    \"*\") v="${v#\"}"; v="${v%\"}" ;;
    \'*\') v="${v#\'}"; v="${v%\'}" ;;
  esac
  case "$v" in *'$'*|*'`'*) printf 'OPACO'; return 0 ;; esac
  printf '%s' "$v"
}

# ¿el --repo/-R del comando trae una VARIABLE de shell sin expandir ($VAR/${..}/$(..)/`..`)? El guard lee
# el STRING CRUDO en PreToolUse: un valor opaco no se resuelve a un slug, la consulta de destino cae al
# remoto local (que puede ser OTRO repo) y falla en críptico ("la consulta de base falló"). Detectarlo deja
# emitir un mensaje ACCIONABLE ("usa el slug LITERAL") en vez del genérico. Reusa acg_repo_explicito (==OPACO).
acg_repo_opaco() { [ "$(acg_repo_explicito "$1")" = "OPACO" ]; }   # $1=cmd(RAW) → 0=--repo trae $VAR/backtick · 1=no

# ¿el comando cambia el cwd a un valor OPACO (`cd $X && …` / `pushd \`…\``) ANTES de correr el merge-de-MR?
# gh/glab merge corren en el cwd → un `cd` opaco mueve el merge a un repo que el guard NO puede identificar
# (lee el string CRUDO). SIN un --repo LITERAL que fije el repo afectado, no se puede confirmar que el merge
# cae en el repo PERSONAL del cwd de la sesión → el SCOPING debe GATEAR al juez (como el --repo opaco), nunca
# asumir personal. Mira SOLO cd/pushd (no `-C`): `-C` es per-comando de git y NO cambia el cwd de un gh/glab
# subsiguiente, así que un `-C $M` de un `git pull` LATERAL no debe gatear un merge con --repo literal (FP axon #442).
acg_dir_opaco() {   # $1=cmd(RAW) → 0=hay un cd/pushd a $VAR/backtick · 1=no
  local v
  v=$(printf '%s' "$1" | sed -nE "s/.*(^|[^[:alnum:]])(cd|pushd)[[:space:]]+(\"[^\"]*\"|'[^']*'|([^[:space:]\"';&|]|\\\\.)+).*/\3/p" | head -1)
  case "$v" in *'$'*|*'`'*) return 0 ;; esac
  return 1
}

acg_target_remote() {   # $1=cmd  $2=payload_cwd → imprime "org/repo" | vacío
  local cmd="$1" pcwd="${2:-}" repo dir
  repo=$(acg_repo_explicito "$cmd")
  if [ -n "$repo" ] && [ "$repo" != "OPACO" ]; then printf '%s' "$repo"; return 0; fi
  # --repo OPACO ($VAR): el guard lee el string CRUDO y NO sabe a qué repo apunta. NO caer al remoto del cwd —
  # el merge afecta lo que $VAR nombra, NO el cwd, así que resolver el MR por el remoto del cwd sería el REPO
  # EQUIVOCADO (podría colar un merge del repo del cwd como destino). Devuelve VACÍO → el destino sale
  # DESCONOCIDO:REPO-VARIABLE → el juez decide (fail-safe), nunca se resuelve por el cwd. (Endurece M9 "opaco ≈
  # cwd" → "opaco = irresoluble ⇒ al juez", por la decisión de unjordi #3/#4: el repo se resuelve por git, y un
  # $VAR sin expandir no es resoluble.)
  if [ "$repo" = "OPACO" ]; then printf ''; return 0; fi
  dir=$(acg_target_dir "$cmd" "$pcwd")
  git -C "$dir" remote get-url origin 2>/dev/null | sed -E 's#^(git@[^:]+:|https?://[^/]+/)##; s#\.git$##'
}

# ¿el comando contiene un `git push`?
# `git push` debe estar en POSICIÓN DE COMANDO: al inicio del segmento, o tras un prefijo que lo EJECUTA —
# agrupación/subst `( $( { ` `` ` `` `, asignación `x=`, o wrappers `eval|sudo|env …|time|nice|nohup|command|
# builtin|xargs|(ba)?sh -c`. NO como ARGUMENTO de un comando que NO lo ejecuta (`pgrep -af 'git push…'`,
# `grep 'git push origin develop'`, `echo`): esas palabras no son consumibles por el prefijo → no casa.
# Antes casaba en cualquier posición → FP de mención (corpus L145); anclar sin los ejecutores daba FN (eval/
# bash -c/subshell evadían, tests M1/G3). El segmento llega normalizado (acg_normaliza_git_prefijo colapsa
# `git -c/-C`). SEGURIDAD: un FN aquí = un push-a-base que se cuela, así que el prefijo cubre los ejecutores.
# La asignación `VAR=valor` DEBE consumir su valor: sin eso, `FOO=1 git push`/`GIT_SSH_COMMAND=ssh git push`
# rompían la adyacencia `VAR=…git` y evadían el PASO 0 (CRÍTICO C1, auditoría 2026-10-22). El valor es
# `[^[:space:]$`()]*` (excluye `$`,backtick,`(`,`)`): así un valor que ABRE una command-subst —`x=$(git push)`—
# NO se traga el `$(`, y el `git push` DE ADENTRO cae a la clase de char-class y SÍ se detecta (regresión del
# primer fix, gbg G3). El espacio final es `[[:space:]]*` (opcional) para que el caso subst case igual. El valor
# entrecomillado con espacios (`FOO="a b"`) ya lo neutraliza acg_despoja_comillas aguas arriba (el único caller,
# acg_push_toca_base, despoja ANTES) → aquí basta el no-quote.
# C2 (auditoría R3 2026-10-23): el regex de arriba era una LISTA CERRADA de envoltorios → `\git push`,
# `/usr/bin/git push`, `timeout 30 git push`, `stdbuf/ionice/setsid/caffeinate/arch … git push` (wrappers NO
# listados) y `FOO=a\ b git push` EVADÍAN el PASO 0 (un push a base que se cuela = FN, el peor error). Fix de
# FONDO (no otra lista): recorre los tokens del segmento buscando `git` en POSICIÓN DE COMANDO. El basename
# de-backslasheado de cada token revela `git` tras `\`, una ruta absoluta (`/usr/bin/git`) o un wrapper
# arbitrario. Un token que precede a `git` y NO es una asignación/flag/`git` se trata como WRAPPER (lo salta y
# sigue buscando) SALVO que sea un CONSUMIDOR DE DATOS conocido (echo/grep/printf/cat/awk/sed…): ahí `git push`
# es un ARGUMENTO (dato), no un comando → no cuenta. Si el PRIMER `git` trae otro subcomando (`git commit -m …
# git push`), el resto son SUS args → se corta ahí (no se re-detecta el `git push` entrecomillado, preserva H13
# y la mención del corpus L145). El segmento llega despojado de comillas + normalizado (`git -C` colapsado) por
# el caller. Fail-SAFE: ante un wrapper desconocido se SIGUE buscando git (sesga a DETECTAR, nunca a dejar pasar).
acg_es_push() {
  local seg base tok i n
  local -a T
  seg=$(printf '%s' "$1" | tr '(){}`' '     ')   # neutraliza agrupación/subshell → `git` tras `( { $(` queda token propio
  IFS=' ' read -ra T <<< "$seg"
  n=${#T[@]}; i=0
  while [ "$i" -lt "$n" ]; do
    tok="${T[$i]}"
    case "$tok" in
      ''|[A-Za-z_][A-Za-z0-9_]*=*) i=$((i+1)); continue ;;   # vacío o asignación VAR=val → prefijo, salta
    esac
    base="${tok##*/}"; base="${base#\\}"                      # basename sin `\` de escape ni ruta (→ `\git`,`/usr/bin/git`)
    case "$base" in
      git)
        i=$((i+1))                                            # el siguiente token NO-flag debe ser `push`
        while [ "$i" -lt "$n" ]; do case "${T[$i]}" in -*) i=$((i+1)) ;; *) break ;; esac; done
        { [ "$i" -lt "$n" ] && [ "${T[$i]}" = push ]; } && return 0
        return 1                                              # `git <otro-subcomando>` → el resto son SUS args, no otro comando
        ;;
      echo|printf|print|grep|egrep|fgrep|rg|ag|pgrep|pkill|cat|tac|nl|awk|sed|tee|less|more|head|tail|xxd|od|hexdump|strings|test|'['|:|true|false|yes)
        return 1 ;;                                           # consumidor de DATOS → `git push` es argumento, no comando
      *) i=$((i+1)) ;;                                        # wrapper arbitrario (o su arg posicional/flag) → sigue buscando git
    esac
  done
  return 1
}

# acg_slug_de_dir(dir) → slug `org/repo` del remoto `origin` de un dir git (sin esquema ni `.git`), o vacío.
acg_slug_de_dir() { git -C "$1" remote get-url origin 2>/dev/null | sed -E 's#^(git@[^:]+:|ssh://[^/]+/|https?://[^/]+/)##; s#\.git$##'; }

# acg_clon_local_de_slug(slug, dir-pista) → toplevel del CLON LOCAL cuyo origin==slug, o vacío.
# El repo DESTINO de un `glab/gh … merge --repo <slug>` es el del SLUG, no el del cwd de la sesión —
# resolver la marca repo-compartido
# y el grant por el cwd lee el repo EQUIVOCADO. Aquí mapeamos el slug a su clon local: (1) el propio dir-pista;
# (2) sus HERMANOS (los repos suelen vivir juntos: ~/code/*) — búsqueda machine-agnóstica (parte del dir-pista,
# no de una ruta hardcodeada). FAIL-SAFE: si NO hay clon local con ese origin → vacío, y el caller se queda con
# su resolución por cwd (que, al no casar el slug, GATEA — el comportamiento conservador de hoy). Solo lee refs
# locales (sin red); un repo con MUCHOS hermanos paga un `git remote get-url` por hermano (barato, local).
acg_clon_local_de_slug() {   # $1=slug  $2=dir-pista → toplevel del clon | vacío
  local slug="$1" pista="${2:-.}" parent d top
  [ -n "$slug" ] && [ "$slug" != OPACO ] || return 1
  top=$(git -C "$pista" rev-parse --show-toplevel 2>/dev/null)
  if [ -n "$top" ] && [ "$(acg_slug_de_dir "$top")" = "$slug" ]; then printf '%s' "$top"; return 0; fi
  # H2 (revisión-1 2026-10-19): desde un WORKTREE, --show-toplevel es el worktree (vive en <repo>/.claude/
  # worktrees/…), así que sus hermanos son otros worktrees, no los repos de ~/code/*. Los hermanos del repo
  # viven junto al PRINCIPAL = dirname(git-common-dir) (git-common-dir = <principal>/.git). En un repo normal
  # git-common-dir es `.git` relativo → main_top = top (comportamiento idéntico de antes).
  local gcd main_top
  gcd=$(git -C "$pista" rev-parse --git-common-dir 2>/dev/null)
  case "$gcd" in /*) : ;; *) gcd="${top:-$pista}/$gcd" ;; esac
  main_top=$(cd "$(dirname "$gcd")" 2>/dev/null && pwd)
  parent=$(dirname "${main_top:-${top:-$pista}}")
  [ -d "$parent" ] || return 1
  for d in "$parent"/*/; do
    [ -d "$d" ] || continue
    git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || continue
    if [ "$(acg_slug_de_dir "$d")" = "$slug" ]; then git -C "$d" rev-parse --show-toplevel 2>/dev/null; return 0; fi
  done
  return 1
}

# Extrae el MR-id del comando: el 1er entero "suelto" (opcional #) tras `mr merge`/`pr merge`, TOLERANTE a
# flags intermedios (`glab mr merge --yes 9` → 9).
# MULTI-COMANDO: primero AÍSLA el SEGMENTO del ÚLTIMO subcomando de merge (parte por ; & |
# y newline con awk gsub→\n real, portable BSD+GNU, igual que acg_push_toca_base) y extrae el id de ESE
# segmento. Antes tomaba el 1er entero del BLOB completo → `gh pr view 272 …; gh pr merge 273 …` devolvía
# 272 (el id EQUIVOCADO, del `view`), no 273 (el `merge` real) → el DENY citaba el MR erróneo.
acg_mrid() {
  # A4 (auditoría 2026-11-09): el id es un POSICIONAL, no el valor de un flag. El viejo "1er entero tras
  # pr merge" tomaba `gh pr merge -t 7 8` como 7 (el VALOR de --subject) en vez de 8 (el PR real) → el guard
  # juzgaba OTRO MR. Ahora se recorren los tokens saltando los flags que CONSUMEN su siguiente token como valor
  # (lista de gh/glab); el id es el ÚNICO posicional numérico. Si hay 0 o ≥2 candidatos → irresoluble (vacío ⇒
  # fail-safe del caller: destino DESCONOCIDO:SIN-MRID). El `=val` pegado y los flags booleanos se ignoran.
  local seg rest tok wantval=0 ids n
  seg=$(acg_partir_subcomandos "$1" \
    | grep -E '(mr[[:space:]]+(merge|accept)|pr[[:space:]]+merge)' | tail -1)
  [ -n "$seg" ] || seg="$1"
  rest=$(printf '%s' "$seg" | sed -E 's/.*(mr[[:space:]]+(merge|accept)|pr[[:space:]]+merge)[[:space:]]+//')
  ids=""
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    if [ "$wantval" = 1 ]; then wantval=0; continue; fi     # este token es el VALOR de un flag previo
    case "$tok" in
      # flags de gh/glab que consumen el SIGUIENTE token como valor (su valor puede ser numérico y NO es el id)
      -t|--subject|-b|--body|-F|--body-file|--author-email|--match-head-commit|-m|--message|--squash-message|--sha|-R|--repo)
        wantval=1 ;;
      *=*)  : ;;                          # --subject=x / -t=x → valor pegado, self-contained
      -*)   : ;;                          # flag booleano
      *)    n=$(printf '%s' "$tok" | tr -d '#')
            case "$n" in ''|*[!0-9]*) : ;; *) ids="$ids $n" ;; esac ;;   # posicional numérico candidato a id
    esac
  done <<EOF
$(printf '%s' "$rest" | tr ' ' '\n')
EOF
  set -- $ids
  [ "$#" = 1 ] && printf '%s' "$1"   # exactamente UN candidato → id; 0 o ≥2 → vacío (fail-safe)
}

# ¿nombra develop/main como DESTINO explícito del push, en el MISMO segmento (no cruza ; && ||),
# precedido por espacio/:/'/'/'+' (no matchea feat/develop-x)? El '+' cubre el FORCE-REFSPEC
# (`git push origin +develop`, `git push -f origin +develop`) — el push FORZADO a base, el más
# peligroso, que sin el '+' en el set de separadores se colaría.
#   · la FRONTERA posterior demasiado estricta (`[[:space:]]|$`) dejaría pasar un
#     metacarácter de shell PEGADO a la base la evadía: `(git push origin develop)` (subshell, `)` pegado)
#     y `git push origin develop>log` (redirect `>` pegado). Se amplía a `([[:space:]]|$|[)>&|;])` — cierra
#     ambos. VERIFICADO: casa `develop)`/`develop>` y NO casa `develop-feature` (frontera posterior).
#   · M9 (auditoría 2026-11-09): el SEPARADOR previo incluía `/` → `git push origin docs/develop`,
#     `chore/main`, `feat/develop` FRENABAN en falso (una ramita cuyo NOMBRE termina en /base no es la base).
#     Ahora el separador es `[[:space:]:+]` (bare/`HEAD:`/`+`force) O el PREFIJO `refs/heads/` (un refspec real
#     a la base: `HEAD:refs/heads/develop`, `:refs/heads/main`). Así `docs/develop` ya no casa, pero
#     `refs/heads/develop` SÍ. (`refs/remotes/...` ya se borra antes — es el ref de seguimiento, no la base.)
acg_push_destino_base() {
  # Un push que actualiza un REMOTE-TRACKING
  # ref (`git push backup develop:refs/remotes/origin/develop` — típico al sincronizar el clon de OTRA máquina)
  # NO toca la RAMA base del remoto; es el ref local de seguimiento. El `/develop` final de
  # `refs/remotes/origin/develop` disparaba el grep de abajo → falso positivo. Se BORRAN esos tokens antes de
  # buscar la base; un destino de RAMA real (bare `develop`, `HEAD:develop`, `:refs/heads/develop`, `:develop`
  # de borrado) se conserva y SÍ bloquea (fail-closed: solo exime el tracking ref, nada más).
  local seg
  # R5-4 (auditoría 2026-10-23): quita el VALOR de `-o`/`--push-option` ANTES de buscar la base. Sin esto, un
  # `git push -o 'a;b' origin develop` (o `--push-option='a|b'`) deja —tras el `tr -d` de comillas de subq— un
  # `;`/`|` del valor que TRUNCA el `[^;&|]*` de abajo antes de llegar a `develop` → EVADÍA. (Mismo strip que
  # acg_push_sin_refspec:440; un `develop` que sea VALOR de -o no es el destino y se quita con razón.)
  seg=$(printf '%s' "$1" | sed -E 's/(-o|--push-option)[[:space:]=]+[^[:space:]]+//g; s#refs/remotes/[^[:space:]:]+##g')
  printf '%s' "$seg" | grep -qE 'git[[:space:]]+push[^;&|]*([[:space:]:+]|refs/heads/)(main|master|develop)([[:space:]]|$|[)>&|;])'
}

# ¿El push nombra un destino OPACO (sustitución
# de shell: $VAR, ${VAR}, `cmd`, $(cmd)) en vez de un literal? Mismo criterio que acg_repo_explicito con
# --repo "$VAR" (M9): la incertidumbre GATEA, nunca se asume "no es la base" solo porque el TEXTO no la
# nombra literal — `git push origin "$RAMA"` podría resolver a develop/main en tiempo de shell y el guard
# quedaría CIEGO (acg_push_destino_base no lo detecta, acg_push_sin_refspec tampoco porque SÍ hay
# un refspec, solo que es opaco). Opera sobre el segmento CON comillas intactas (acg_despoja_comillas
# borraría el '$'/backtick junto con el contenido).
acg_push_destino_opaco() {
  local seg rest tok
  seg=$(printf '%s' "$1" | grep -oE 'git[[:space:]]+push[^;&|]*' | head -1)
  [ -n "$seg" ] || return 1
  rest=$(printf '%s' "$seg" | sed -E 's/^git[[:space:]]+push[[:space:]]*//')
  for tok in $rest; do
    case "$tok" in
      -*) : ;;
      *'$'*|*'`'*) return 0 ;;
    esac
  done
  return 1
}

# ¿el push va SIN un refspec de rama explícito? (pelón, o solo remoto, o `HEAD` → empuja la RAMA
# ACTUAL). Heurística: tras `git push`, quitando opciones (-x/--x/--x=val) y `HEAD`, quedan ≤1
# posicionales (a lo más el remoto). (H1.)
acg_push_sin_refspec() {
  local seg rest tok posargs=0
  seg=$(printf '%s' "$1" | grep -oE 'git[[:space:]]+push[^;&|]*' | head -1)
  [ -n "$seg" ] || return 1
  rest=$(printf '%s' "$seg" | sed -E 's/^git[[:space:]]+push[[:space:]]*//; s/(-o|--push-option)[[:space:]=]+[^[:space:]]+//g')
  for tok in $rest; do
    case "$tok" in
      -*)   : ;;                       # opción → ignora
      HEAD) : ;;                       # HEAD = la rama actual, no un destino explícito
      *)    posargs=$((posargs+1)) ;;  # posicional (remoto o refspec de rama)
    esac
  done
  [ "$posargs" -le 1 ]
}

# ¿un `git checkout/switch` de un segmento PREVIO cambia a QUÉ rama? Imprime "NUEVA <r>" (creada con
# -b/-B/-c/--create → es rama por definición, aunque aún no exista como ref) · "POSIC <r>" (checkout/switch
# a un nombre que PODRÍA ser rama o archivo → el consumidor verifica refs/heads) · vacío (no aplica). Opera
# sobre un segmento YA despojado/normalizado. bash-3.2-safe. (un compuesto `git checkout fix/x && git push`
# debe resolver la rama contra el segmento, no contra el HEAD ANTERIOR —develop— en vez de fix/x.)
acg_checkout_rama() {   # $1=segmento(despojado) → "NUEVA <r>" | "POSIC <r>" | "IRRES <r>" | vacío
  local s="$1" rest tok want_new=0 posname="" npos=0 seenddash=0
  printf '%s' "$s" | grep -qE 'git[[:space:]]+(checkout|switch)([[:space:]]|$)' || return 0
  rest=$(printf '%s' "$s" | sed -E 's/.*git[[:space:]]+(checkout|switch)[[:space:]]*//')
  # Recorre los tokens tras checkout/switch: -b/-B/-c/--create ⇒ el SIGUIENTE token es la rama NUEVA; si no,
  # el 1er posicional (no-flag) es la rama/archivo destino. Parseo por tokens (sin glob): bash-3.2-safe.
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    if [ "$want_new" = 1 ]; then printf 'NUEVA %s' "$tok"; return 0; fi
    case "$tok" in
      --)                seenddash=1 ;;                 # A2: lo que sigue son PATHS → es un restore, no un switch
      -b|-B|-c|--create) want_new=1 ;;
      -)                 printf 'IRRES -'; return 0 ;;  # A2: `checkout -` = rama PREVIA (irresoluble desde el texto)
      -*)                : ;;
      *)                 npos=$((npos+1)); [ -z "$posname" ] && posname="$tok" ;;
    esac
  done <<EOF
$(printf '%s' "$rest" | tr ' ' '\n')
EOF
  # A2 (auditoría 2026-11-09): un `--` (siguen PATHS) o ≥2 posicionales (`checkout <tree-ish> <path>`) = RESTORE
  # de archivo → HEAD NO cambia → vacío (el consumidor usa la rama ACTUAL, correcta: si HEAD es base, el pelón
  # SIGUE bloqueando — antes se tomaba el 1er posicional como "rama destino" y un `checkout feat/x -- f && push`
  # parado en develop PASABA en falso).
  { [ "$seenddash" = 1 ] || [ "$npos" -ge 2 ]; } && return 0
  [ -n "$posname" ] && printf 'POSIC %s' "$posname"
}

# ¿existe una rama de SEGUIMIENTO remota <remote>/<name>? Para el DWIM de `git checkout <name>`: si el nombre
# no es rama LOCAL pero SÍ existe como origin/<name> (o de cualquier remoto), git lo CREA y cambia a esa rama
# (no es un restore de archivo). name con '/' permitido. Solo lee refs locales (sin red). bash-3.2-safe.
acg__rama_remota_existe() {   # $1=dir $2=name → 0=sí
  git -C "$1" for-each-ref --format='%(refname)' refs/remotes 2>/dev/null \
    | sed -E 's#^refs/remotes/[^/]+/##' | grep -qxF "$2"
}

# ¿el comando EMPUJARÍA a develop/main? — explícito (nombra la rama) O pelón cuando el repo OBJETIVO está
# en develop/main. Opera sobre el cmd SIN comillas ni --repo para la detección; el dir objetivo se resuelve
# CON comillas (acg_target_dir). Cierra H1 (+ H11/H13) y el FN cross-repo (pelón a OTRO repo en base).
# FAIL-SAFE del pelón: si la rama del repo objetivo es IRRESOLUBLE (sin git / dir inexistente / no-git),
# BLOQUEA (nunca fail-open) — backstop adicional = ramas protegidas server-side.
acg_push_toca_base() {   # $1=cmd  $2=payload_cwd(opcional)
  local pcwd="${2:-}" orig sub subu subq cd_prefix="" dir rama co_spec="" _cob _cfg_push=0
  # Recorre CADA subcomando (separado por ; && || & |). Un push a base en CUALQUIERA
  # cuenta — un `git push origin feat/x ; git push origin develop` ya no se cuela por el 2º (el head -1
  # anterior solo miraba el 1º). Cada subcomando se evalúa AISLADO: un "git push …develop" DENTRO del
  # mensaje de un commit entrecomillado NO cuenta (ese subcomando es el commit; su despoja borra el mensaje
  # → es_push=no → se salta; preserva H13). En un subcomando que SÍ es push real evaluamos: A-02
  # (--all/--mirror), destino ENTRECOMILLADO/refspec (A-01/N-01: desquotando ESE subcomando), y el
  # pelón/HEAD por la rama actual DEL REPO OBJETIVO.
  # RESOLVEDOR CROSS-REPO: se itera sobre el cmd ORIGINAL (con -C intacto) y se normaliza
  # CADA segmento (equivalente a normalizar el todo — el prefijo global no cruza ;&|). Para el caso PELÓN,
  # el dir objetivo se resuelve PER-SEGMENTO (el `-C` del propio segmento, o un `cd <dir>` de un segmento
  # PREVIO de la cadena) → la rama se evalúa contra el repo que el push REALMENTE toca, no el de la sesión.
  while IFS= read -r orig; do
    [ -n "$orig" ] || continue
    # un segmento que (tras espacios) EMPIEZA con `#` es un COMENTARIO de shell → NO se ejecuta; saltarlo
    # cierra el FP de `# git push origin develop` (una línea comentada). El split por newline acota el
    # comentario a SU línea: un push real en otra línea es OTRO segmento y sí se evalúa. NO abre evasión — un
    # segmento que empieza con `#` tampoco correría en el shell real (y el push de un push real nunca empieza con `#`).
    printf '%s' "$orig" | grep -qE '^[[:space:]]*#' && continue
    sub=$(acg_normaliza_git_prefijo "$orig")   # A-03: colapsa `git -c/-C …` para no romper la adyacencia git+push
    subu=$(acg_sin_flag_repo "$(acg_despoja_comillas "$sub")")
    # rastrea un `cd/pushd <dir>` para los segmentos POSTERIORES de la cadena (aplica al push que le sigue)
    # El cd puede ir tras un keyword de shell (`do|then|else|elif|!`) o agrupación (`{`/`(`) en el mismo
  # segmento — `for … do cd X && push`, `(cd X && push)` — no solo al inicio pelón; si no se reconoce, el
  # push pelón siguiente se resuelve contra el cwd de la sesión (FP revisión-1 H1 2026-10-19).
  if printf '%s' "$subu" | grep -qE '^[[:space:]]*((do|then|else|elif|!)[[:space:]]+|[({][[:space:]]*)*(cd|pushd)[[:space:]]'; then cd_prefix="$orig"; fi
    # rastrea un `git checkout/switch <rama>` PREVIO: un pelón posterior empuja a ESA rama, no a la de HEAD
    # antes del comando (FP corpus L109). Se guarda el spec; se resuelve contra el repo objetivo en el pelón.
    _cob=$(acg_checkout_rama "$subu"); [ -n "$_cob" ] && co_spec="$_cob"
    # A2 (auditoría 2026-11-09): un `git config` PREVIO que fija el refspec/alias de push (remote.*.push,
    # push.default, alias.*) hace que un pelón POSTERIOR empuje a un destino CONFIG-DRIVEN (posiblemente base)
    # que el texto no nombra → se marca; el pelón de abajo (sin refspec explícito) GATEA.
    printf '%s' "$orig" | grep -qE 'git[[:space:]]+config[^;&|]*(remote\.[^.[:space:]]+\.push|push\.default|alias\.)' && _cfg_push=1
    acg_es_push "$subu" || continue
    # A2 evasiones SEMÁNTICAS (el destino no está LITERAL en el texto) → DENY conservador (no se puede confirmar
    # que NO es base): (1) refspec COMODÍN (`refs/heads/*`, `*:…`, `+*:…`) empuja TODAS las ramas, base incluida;
    # (2) `-c remote.*.push=`/`-c push.default=`/`-c alias.*=` INLINE → destino config-driven (el normalizador
    # quita el `-c`, por eso se mira $orig); (3) el refspec viene de `xargs`/stdin → ilegible desde el texto.
    printf '%s' "$(printf '%s' "$sub" | tr -d "'\"")" | grep -qE '(refs/heads/\*|(^|[[:space:]])\+?\*:)' && return 0   # DESQUOTEADO (tr): despoja_comillas BORRA el refspec entrecomillado `"refs/heads/*:…"` → quedaría vacío
    printf '%s' "$orig" | grep -qE 'git[^;&|]*[[:space:]]-c[[:space:]=]+[^[:space:]]*(remote\.[^.[:space:]]+\.push|push\.default|alias\.)' && return 0
    printf '%s' "$orig" | grep -qE 'xargs[^;&|]*git[[:space:]]+push' && return 0
    printf '%s' "$subu" | grep -qE 'git[[:space:]]+push[^;&|]*[[:space:]](--all|--mirror)([[:space:]]|$)' && return 0
    subq=$(acg_sin_flag_repo "$(printf '%s' "$sub" | tr -d "'\"")")
    acg_push_destino_base "$subq" && return 0
    # destino OPACO (sustitución de shell) → incertidumbre,
    # GATEA (no se asume "no es la base" solo porque el texto no la nombra literal). Se evalúa sobre `$sub`
    # (comillas intactas) ANTES de `acg_push_sin_refspec` porque un refspec opaco SÍ cuenta como refspec
    # (posargs=1) y nunca entraría a la rama pelón de abajo — quedaría silenciosamente sin cubrir.
    acg_push_destino_opaco "$sub" && return 0
    if acg_push_sin_refspec "$(acg_sin_flag_repo "$(acg_comillas_a_marca "$sub")")"; then
      # A2: un pelón precedido por un `git config …push/alias` (flag) empuja a un destino config-driven (posible
      # base) que no se puede leer del texto → GATEA (el refspec EXPLÍCITO ya se habría resuelto arriba; aquí es pelón).
      [ "$_cfg_push" = 1 ] && return 0
      dir=$(acg_target_dir "$cd_prefix $orig" "$pcwd")   # -C del segmento > cd previo > cwd > PROJECT_DIR
      # Si un checkout/switch PREVIO cambió de rama, el pelón empuja a ESA rama (no a la de HEAD antes del
      # comando). NUEVA (-b/-c) es rama por definición; POSIC cambia de rama si el nombre es una rama LOCAL real
      # O una REMOTA de seguimiento (DWIM: `git checkout docs/x` con origin/docs/x la crea y cambia a ella —
      # FP corpus L295 «el guard juzgó con la rama actual develop» porque la rama aún no era ref local). Si el
      # nombre NO es rama en ningún lado (un archivo/typo → `git checkout <file>` RESTAURA sin mover HEAD) cae a
      # acg_rama_actual: fail-safe, si HEAD es base sigue bloqueando. Un nombre de BASE (develop) resuelto por la
      # remota sigue bloqueando abajo (seguridad intacta).
      rama=""
      case "$co_spec" in
        "NUEVA "*) rama="${co_spec#NUEVA }" ;;
        "IRRES "*) return 0 ;;   # A2: `checkout -` (rama previa, irresoluble) antes del pelón → fail-safe DENY
        "POSIC "*) _cob="${co_spec#POSIC }"
                   if git -C "$dir" rev-parse --verify --quiet "refs/heads/$_cob" >/dev/null 2>&1; then rama="$_cob"
                   elif acg__rama_remota_existe "$dir" "$_cob"; then rama="$_cob"; fi ;;
      esac
      [ -n "$rama" ] || rama=$(acg_rama_actual "$dir")
      case "$rama" in
        main|master|develop) return 0 ;;
        "")           return 0 ;;   # FAIL-SAFE: rama IRRESOLUBLE en un pelón ⇒ BLOQUEA (nunca fail-open)
      esac
    fi
  done <<EOF
$(acg_partir_subcomandos "$(acg_segmentos_ejecutables "$1")")
EOF
  return 1
}
# M1 (nota de orden, no repetir el bug): el heredoc se resuelve SOBRE EL TODO, ANTES de partir en líneas/
# subcomandos — un cmd con newlines REALES ya llega partido en registros al loop de arriba, así que si el
# split ocurriera antes, cada línea del CUERPO de un heredoc (p. ej. "git push origin develop" dentro de un
# `cat > d.md <<EOF`) se evaluaría COMO SI fuera su propio subcomando, sin que el consumidor (`cat` vs
# `bash`) fuera visible ya — el contexto de "a quién alimenta" se pierde en cuanto se parte por línea.

# ¿el comando mergea un MR/PR nombrando develop·main como destino? (para el PASO 0 de merge-develop-guard
# —absorbido del antiguo git-branch-guard—: sobre cmd sin comillas ni --repo → H11/H13).
acg_merge_menciona_base() {
  local u; u=$(acg_sin_flag_repo "$(acg_despoja_comillas "$1")")
  # El 1er POSICIONAL de `gh pr merge <arg>` / `glab mr merge <arg>` es el #/rama
  # de ORIGEN del MR, NUNCA el destino — un `gh pr merge develop` de un release develop→main NO nombra base
  # como destino. Tratar CUALQUIER `develop`/`main` tras el subcomando como destino → FP que
  # bloquearía el release por CLI. El destino REAL lo resuelve acg_destino_de_mr (target-aware). Aquí solo
  # cuenta un destino EXPLÍCITO por flag (--base/--target[-branch]/-B). Alineado con acg_es_merge_mr
  # ((\.exe)? Windows + merge|accept).
  printf '%s' "$u" | grep -qE '(glab(\.exe)?[[:space:]]+mr[[:space:]]+(merge|accept)|gh(\.exe)?[[:space:]]+pr[[:space:]]+merge)[^;&|]*[[:space:]](--base|--target|--target-branch|-B)[[:space:]=]+(main|master|develop)([[:space:]]|$|[)>&|;])'
}

# ¿el comando EJECUTA una integración REAL de MR/PR (server-side), no ayuda/inspección? Reconoce el
# subcomando REAL `glab mr (merge|accept)` / `gh pr merge`. Antídoto a H3: el viejo escape de
# merge-develop-guard casaba `status|list|view` como TOKEN SUELTO en CUALQUIER parte del comando,
# así que `glab mr merge 5 --yes && git status` evadía el gate (el `status` del OTRO comando encadenado
# disparaba el escape). Aquí solo `--help`/`-h`/`--dry-run` (inspección genuina) NO cuentan como merge;
# `glab mr list|view`/`gh pr view` tampoco disparan porque no matchean merge|accept. Sobre cmd sin
# comillas ni --repo (H11/H13). Un `git merge` LOCAL no matchea → sigue libre.
acg_es_merge_mr() {
  local u seg head
  u=$(acg_sin_flag_repo "$(acg_despoja_comillas "$1")")
  # TUNING mención-citada (corpus L47/L64/…, ≥5 casos): un `glab/gh … merge` solo cuenta como invocación
  # REAL si es el COMANDO de un segmento ejecutable — NO si aparece como DATO impreso (un echo/printf que CITA
  # el subcomando al loguear/documentar un caso — el FP recurrente) ni tras un REDIRECTOR (texto que se ESCRIBE
  # a un archivo). Se recorre CADA segmento (parte por ; & | y newline, igual que acg_push_toca_base) y para
  # cada uno: (1) si su comando es un emisor de texto (echo/printf/print, tras prefijos VAR=val) el subcomando
  # es DATO → se salta; (2) se trunca en el 1er redirector (<,>,<<,>>,<<<) ANTES de buscar el subcomando — un
  # merge REAL trae su subcomando SIEMPRE ANTES de cualquier redirección, así que truncar nunca pierde uno
  # legítimo. El cuerpo de un heredoc a un ESCRITOR ya lo descartó acg_segmentos_ejecutables; el que alimenta a
  # un intérprete (`bash <<EOF`) lo CONSERVÓ y sigue contando. Un `bash -c "glab mr merge"`/`eval "…"` REAL se
  # preserva: segmentos reinyecta el contenido y su comando (bash/eval) NO es un emisor de texto.
  # `(\.exe)?`: en Windows el binario es `glab.exe`/`gh.exe` (H-R9-01, hermano de B4).
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    printf '%s' "$seg" | grep -qE '^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(echo|printf|print)([[:space:]]|$)' && continue
    head=$(printf '%s' "$seg" | sed -E 's/[<>].*$//')
    printf '%s' "$head" | grep -qE '(glab(\.exe)?[[:space:]]+mr[[:space:]]+(merge|accept)|gh(\.exe)?[[:space:]]+pr[[:space:]]+merge)([[:space:]]|$)' || continue
    printf '%s' "$head" | grep -qE '(^|[[:space:]])(--help|-h|--dry-run)([[:space:]]|$)' && continue
    return 0
  done <<EOF
$(acg_partir_subcomandos "$u")
EOF
  return 1
}

# ¿el comando invoca REALMENTE cerrar-slice.sh para INTEGRAR (no --help/--dry-run, no citado/echo)? cerrar-slice
# corre el `glab/gh … merge` POR DENTRO, así que el guard solo vería `bash cerrar-slice.sh …` y no correría el
# juez de autorización (C2, auditoría 2026-10-22). cerrar-slice SOLO integra a develop (rehúsa cualquier otra
# base), así que una invocación real suya se trata como un merge a develop. Mismo rigor anti-mención que
# acg_es_merge_mr: recorre segmentos, salta emisores de texto, trunca en el 1er redirector, exige el basename
# del script Y un --id (sin id el script aborta → no es un merge). --help/-h/--dry-run/-n NO mutan → no cuenta.
acg_invoca_cerrar_slice() {
  local u seg head
  u=$(acg_despoja_comillas "$1")
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    printf '%s' "$seg" | grep -qE '^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(echo|printf|print)([[:space:]]|$)' && continue
    head=$(printf '%s' "$seg" | sed -E 's/[<>].*$//')
    printf '%s' "$head" | grep -qE 'cerrar-slice\.sh([[:space:]]|$)' || continue
    printf '%s' "$head" | grep -qE '(^|[[:space:]])(--help|-h|--dry-run|-n)([[:space:]]|$)' && continue
    printf '%s' "$head" | grep -qE '(^|[[:space:]])--id([[:space:]]|=)' || continue
    return 0
  done <<EOF
$(acg_partir_subcomandos "$u")
EOF
  return 1
}

# Corre un comando acotado por TIMEOUT (segundos). Usa timeout/gtimeout si existen (Linux, Git Bash,
# macOS con coreutils); si no, un fallback bash puro (corre en bg, un watcher lo mata si excede). Meta:
# que la consulta de red NUNCA cuelgue al hook hasta que el CLI lo mate → evita el fail-open por MUERTE
# del proceso (H5). El watcher redirige su stdout a /dev/null para no retener el pipe hacia jq.
acg__run_timeout() {
  local secs="$1"; shift
  if command -v timeout  >/dev/null 2>&1; then timeout  "$secs" "$@"; return $?; fi
  if command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"; return $?; fi
  local pid w rc
  "$@" & pid=$!
  ( sleep "$secs"; kill -TERM "$pid" 2>/dev/null ) >/dev/null 2>&1 & w=$!
  wait "$pid" 2>/dev/null; rc=$?
  kill -TERM "$w" 2>/dev/null; wait "$w" 2>/dev/null
  return "$rc"
}

# Corre un comando acotado por timeout DESDE el directorio objetivo del comando original. Por qué:
# `gh`/`glab` resuelven el repo del CWD cuando no reciben `-R`, y el hook corre en SU propio cwd (el de la
# sesión), que puede ser OTRO repo — incluso de otro foro (GitLab vs GitHub). Así, un `cd <repo> && gh pr
# merge N` con slug irresoluble consultaba la base en el repo EQUIVOCADO → o fallaba ("no pude CONFIRMAR el
# destino") o —peor— podría devolver la base de otro repo. Corriendo la consulta en
# el dir objetivo, la herramienta resuelve EXACTAMENTE lo que resolvería el comando del usuario. Si el dir
# no existe/no es accesible, se queda en el cwd actual (conducta de antes, nunca peor).
acg__run_en_dir() {   # $1=dir  $2=segundos  $3.. = comando
  local d="$1"; shift
  ( if [ -n "$d" ] && [ -d "$d" ]; then cd "$d" 2>/dev/null || :; fi
    acg__run_timeout "$@" )
}

# C1 (auditoría 2026-11-09): aquí vivía `acg_destino_explicito_del_comando`, que tomaba el destino del MR de un
# --base/-B/--target-branch del COMANDO. RETIRADA: ni `gh pr merge` ni `glab mr merge` aceptan flag de destino,
# así que un --base/-B/--target en el comando es SIEMPRE de otra cosa (un `gh pr create` lateral, un `echo`, un
# `:` previo) y NUNCA el destino de ESTE merge — tomarlo colaba un release a main (`: --base feat/z; gh pr merge
# 8 --merge` daba destino=feat/z→"personal"→pasa). El atajo se justificaba por el PATH mínimo de launchd (gh/glab
# ausentes), pero ESO ya lo resuelve el PATH-augment de arriba: el destino sale SIEMPRE de la API; si falla →
# DESCONOCIDO:<motivo> y el guard gatea conservador.

# Resuelve el target_branch de un MR/PR (glab/gh) para decidir el destino del merge, con:
#  - CACHÉ por (repo,herramienta,mr-id) en TMPDIR → los checks de squash Y de autorización de
#    merge-develop-guard resuelven el destino UNA vez (misma clave) en vez de 2 llamadas de red. Si un hook
#    corre ANTES que el otro (el caso normal), el 2º relee el caché ⇒ 1 llamada de red, no 2. Ojo: NO
#    es un lock — bajo ejecución REALMENTE simultánea ambos podrían leer el caché vacío y llamar los
#    dos (2 llamadas idénticas, inocuo). Solo cachea un resultado NO vacío (un vacío por timeout/error
#    se reintenta la próxima).
#  - TIMEOUT interno corto (ACG_MR_TIMEOUT, default 6s) para que el proceso SIEMPRE termine y EMITA su
#    decisión, en vez de que el CLI lo mate por colgarse y trate el merge como "sin deny" (fail-open por
#    muerte del proceso). Este timeout NO se compara contra
#    "el timeout del hook en settings.json" — install-brain.sh cablea los hooks SIN clave `timeout`
#    (verificado: `ev_de()`/el registrador de hooks no emite ese campo), así que NINGÚN hook de esta
#    familia tiene un timeout EXTERNO que lo mate — la única protección real es este timeout INTERNO.

# ── ACG_DEST_CONF — el destino deja de ser "rama o vacío" y pasa
# a traer, además, la CONFIANZA con que se resolvió. Sin esto, "fuera de alcance" (rama personal, repo
# personal) y "no pude resolver" (parseo/red/PATH/dir) colapsan en el MISMO vacío silencioso, de donde
# salen a la vez el FP dominante (gate que frena por fallo de entorno) y el FN dominante
# (guard que asume mal). TODO consumidor puede distinguir "no aplica" (rama resuelta que no es
# develop/main) de "sí aplica pero no sé cuál" (DESCONOCIDO:<motivo>), y M4/M5/M6/M8 leen ese motivo en vez
# de adivinarlo. Motivos declarados: SIN-CLI (no jq) · DIR-IRRESOLUBLE (target_dir no existe) · SIN-MRID
# (no se ancló ningún id de MR/PR) · REPO-VARIABLE (--repo "$VAR"/backtick sin expandir: el guard lee el string
# CRUDO y no sabe a qué repo apunta — Y el remoto local tampoco resuelve, M9; mensaje accionable "usa el slug LITERAL") ·
# SIN-RED (ni gh ni glab alcanzables en el PATH) · TIMEOUT (la consulta corrió y no volvió a tiempo/vacía).
# acg__destino_de_mr_full(cmd, pcwd) → DOS líneas por stdout: (1) destino | vacío  (2) CONF, uno de
# API|DESCONOCIDO:<motivo> (A3 2026-11-09: EXPLICITO retirado con C1 —el destino nunca viene en el comando— y
# CACHE-DE-CREACION retirado al quitar el caché). El guard lo llama UNA sola vez y captura ambas líneas (así el
# destino y su confianza no divergen ni cuestan 2 consultas); `acg_destino_de_mr`/`acg_destino_conf` son wrappers
# retro-compat (cada uno resuelve en vivo; sin caché que compartir).
ACG_MR_TIMEOUT="${ACG_MR_TIMEOUT:-6}"
# El caché REGULAR (acg-mrdest-<key>, y sus hermanos acg-mrmsg-*/acg-prlist-*) NO se lee SIN verificación
# de dueño, permisos y EDAD: un archivo plantado con destino 'DevelopUnjordi' —o simplemente VIEJO, un MR
# re-apuntado de develop a main (operación normal en GitLab/GitHub)— se serviría como si fuera la respuesta
# de la API de HACE UN SEGUNDO. acg__cache_confiable lo gatea (mismo criterio + TTL): mismo UID, sin permisos
# de grupo/otros, Y no más viejo que ACG_CACHE_TTL_DIAS (default: el MISMO `CLAUDE_RESIDUO_DIAS_TMP` que ya
# declara limpiar.sh residuo para esta familia de archivos, 7 días — aquí se HACE CUMPLIR en LECTURA, no
# solo en el barrido periódico manual). GNU `stat -c` PRIMERO, BSD `stat -f` de fallback: en GNU, `stat -f`
# es `--file-system` y `%u` NO es el uid del archivo (da basura del FS con exit 0) → BSD-primero servía un
# uid falso en ubuntu y el caché NUNCA se confiaba (CI rojo). En BSD, `stat -c` falla limpio (exit≠0) y cae
# al `-f` nativo. Sin `stat`/`date`, fail CERRADO (no confiar es lo seguro; la peor consecuencia es un
# cache-miss que cae al lookup por API).
acg__cache_confiable() {   # $1=path → 0=confiable (uid+perm+TTL) · 1=no
  local f="$1" uid perm mtime now ttl_dias
  uid=$(stat -c '%u' "$f" 2>/dev/null || stat -f '%u' "$f" 2>/dev/null) || return 1
  perm=$(stat -c '%a' "$f" 2>/dev/null || stat -f '%Lp' "$f" 2>/dev/null) || return 1
  mtime=$(stat -c '%Y' "$f" 2>/dev/null || stat -f '%m' "$f" 2>/dev/null) || return 1
  now=$(date +%s) || return 1
  [ "$uid" = "$(id -u)" ] || return 1
  case "$perm" in *00) : ;; *) return 1 ;; esac
  ttl_dias="${ACG_CACHE_TTL_DIAS:-${CLAUDE_RESIDUO_DIAS_TMP:-7}}"
  case "$ttl_dias" in ''|*[!0-9]*) ttl_dias=7 ;; esac
  [ $(( (now - mtime) / 86400 )) -lt "$ttl_dias" ]
}
acg__destino_de_mr_full() {   # $1=comando  $2=payload_cwd(opcional) → 2 líneas: destino \n CONF
  local raw="$1" pcwd="${2:-}" u tool repo mrid dir out
  # C1 (auditoría 2026-11-09): el destino sale SIEMPRE de la API — NO de un --base/--target del comando (un merge
  # nunca lo trae; ver la lápida de acg_destino_explicito_del_comando arriba). El PATH-augment ya hace a gh/glab
  # alcanzable desde el subproceso-hook (era el motivo real del atajo retirado). Sin jq o sin CLI → DESCONOCIDO.
  if ! command -v jq >/dev/null 2>&1; then printf '\nDESCONOCIDO:SIN-CLI\n'; return 0; fi
  dir=$(acg_target_dir "$raw" "$pcwd")   # cwd de la consulta: el dir que el comando REALMENTE toca
  if [ -z "$dir" ] || [ ! -d "$dir" ]; then printf '\nDESCONOCIDO:DIR-IRRESOLUBLE\n'; return 0; fi
  u=$(acg_despoja_comillas "$raw")
  if printf '%s' "$u" | grep -qE 'glab(\.exe)?[[:space:]]+mr'; then tool=glab; else tool=gh; fi  # (\.exe)?: binario Windows (H-R9-01)
  mrid=$(acg_mrid "$u")
  if [ -z "$mrid" ]; then printf '\nDESCONOCIDO:SIN-MRID\n'; return 0; fi
  # Repo objetivo por PRECEDENCIA (--repo/-R > remoto del dir objetivo: -C > cd > cwd > PROJECT_DIR). Antes
  # el fallback leía SIEMPRE el remoto de CLAUDE_PROJECT_DIR → resolvía el destino del repo equivocado.
  repo=$(acg_target_remote "$raw" "$pcwd")
  # M9: un --repo OPACO ($VAR) que ADEMÁS no resuelve al remoto local (repo git sin 'origin', o el dir no es
  # un repo) es REPO-VARIABLE de verdad — no "otro repo", pero tampoco uno que podamos consultar.
  if [ -z "$repo" ] && acg_repo_opaco "$raw"; then printf '\nDESCONOCIDO:REPO-VARIABLE\n'; return 0; fi
  # A3 (auditoría 2026-11-09): SIN caché en disco del destino. El guard es UN proceso (merge-squash-guard y
  # confirmar-merge-develop se consolidaron el 2026-09-17) y resuelve el destino UNA vez (el guard captura las
  # dos líneas destino+CONF de una sola llamada). El caché por (repo,tool,mrid) con TTL de DÍAS servía un destino
  # RANCIO (un MR re-apuntado develop→main dentro del TTL), FORJADO (uid+perm NO protege del propio agente, que
  # ES el usuario y puede plantar un 0600 con el destino que quiera) o COLISIONADO (clave con slug NORMALIZADO:
  # `org/my-app`==`org/my_app` compartían entrada) → el gate de MÁXIMA consecuencia se decidía con un dato falso.
  # Una llamada de red por invocación es barata: el gate corre en un merge DELIBERADO, no en todo comando. El
  # canal CACHE-DE-CREACION (sin escritor legítimo, apagado por default) se retira con él.
  command -v "$tool" >/dev/null 2>&1 || { printf '\nDESCONOCIDO:SIN-RED\n'; return 0; }
  if [ "$tool" = glab ]; then
    out=$(acg__run_en_dir "$dir" "$ACG_MR_TIMEOUT" glab api "projects/:id/merge_requests/$mrid" ${repo:+-R "$repo"} 2>/dev/null | jq -r '.target_branch // empty' 2>/dev/null)
  else
    out=$(acg__run_en_dir "$dir" "$ACG_MR_TIMEOUT" gh pr view "$mrid" ${repo:+-R "$repo"} --json baseRefName -q .baseRefName 2>/dev/null)
  fi
  if [ -n "$out" ]; then printf '%s\nAPI\n' "$out"; return 0; fi
  # $R: si la consulta a la API salió vacía Y el --repo es una VARIABLE de shell sin expandir, la causa más
  # probable es que el remoto local al que caímos (M9) NO es el repo que $R nombraría → REPO-VARIABLE (mensaje
  # accionable "usa el slug literal"), no un "timeout" que despista. Corpus 8b3c52e (nunca promovido hasta hoy).
  if acg_repo_opaco "$raw"; then printf '\nDESCONOCIDO:REPO-VARIABLE\n'; return 0; fi
  printf '\nDESCONOCIDO:TIMEOUT\n'
  return 0
}

# Devuelve el destino por stdout (vacío si no se pudo resolver → el consumidor aplica SU fail-policy:
# confirmar trata vacío como develop = pide OK; squash trata !develop = no fuerza, para no aplastar un
# release por no resolver). Requiere jq (sin jq devuelve vacío). RETRO-COMPAT: mismo contrato de SIEMPRE
# (1 línea, sin newline final) — es un wrapper de acg__destino_de_mr_full que descarta la CONF.
acg_destino_de_mr() { acg__destino_de_mr_full "$1" "${2:-}" | sed -n '1p'; }

# La CONFIANZA con que se resolvió el destino — API | DESCONOCIDO:<motivo>. El consumidor la usa para decidir
# POLÍTICA (el MENSAJE accionable), no solo el valor. Wrapper retro-compat de acg__destino_de_mr_full (el guard
# captura ambas líneas de UNA llamada; A3: sin caché, una invocación suelta resuelve en vivo).
acg_destino_conf() { acg__destino_de_mr_full "$1" "${2:-}" | sed -n '2p'; }

# acg_origen_de_mr: la rama de ORIGEN (source/head) del MR — mirror de acg_destino_de_mr, consulta propia por
# API (glab: .source_branch · gh: --json headRefName) con su propio caché por (repo,tool,mrid). La usa el
# guard para NO exigir BORRAR una rama de INTEGRACIÓN PERSONAL (mini-develop/integracion/epic) al integrarla
# a develop. Vacío = irresoluble (sin jq/binario/red/timeout/sin-mrid/destino-explícito) → el consumidor
# mantiene la exigencia actual (fail-safe).
acg_origen_de_mr() {
  local raw="$1" pcwd="${2:-}" u tool repo mrid key cache dir out
  command -v jq >/dev/null 2>&1 || { printf ''; return 0; }
  dir=$(acg_target_dir "$raw" "$pcwd"); { [ -n "$dir" ] && [ -d "$dir" ]; } || { printf ''; return 0; }
  u=$(acg_despoja_comillas "$raw")
  if printf '%s' "$u" | grep -qE 'glab(\.exe)?[[:space:]]+mr'; then tool=glab; else tool=gh; fi
  mrid=$(acg_mrid "$u"); [ -n "$mrid" ] || { printf ''; return 0; }
  repo=$(acg_target_remote "$raw" "$pcwd")
  key=$(printf '%s' "${repo:-$dir}|${tool}|${mrid}" | sed 's/[^A-Za-z0-9]/_/g')
  cache="${TMPDIR:-/tmp}/acg-mrorigen-${key}"
  if [ -f "$cache" ] && acg__cache_confiable "$cache"; then cat "$cache"; return 0; fi
  command -v "$tool" >/dev/null 2>&1 || { printf ''; return 0; }
  if [ "$tool" = glab ]; then
    out=$(acg__run_en_dir "$dir" "$ACG_MR_TIMEOUT" glab api "projects/:id/merge_requests/$mrid" ${repo:+-R "$repo"} 2>/dev/null | jq -r '.source_branch // empty' 2>/dev/null)
  else
    out=$(acg__run_en_dir "$dir" "$ACG_MR_TIMEOUT" gh pr view "$mrid" ${repo:+-R "$repo"} --json headRefName -q .headRefName 2>/dev/null)
  fi
  [ -n "$out" ] || { printf ''; return 0; }
  printf '%s' "$out" > "$cache" 2>/dev/null; chmod 600 "$cache" 2>/dev/null
  printf '%s' "$out"
}

# ¿la rama es de INTEGRACIÓN PERSONAL (NO se borra al integrarla a develop)? Convención mini-develop
# (Develop<Usuario>) + las «minis de tema» integracion/* y epic/*.
acg_es_rama_integracion() {
  case "$1" in
    Develop[A-Z]*|integracion/*|epic/*) return 0 ;;
    *) return 1 ;;
  esac
}

# Lista de MR/PR ABIERTOS del repo, DIGERIBLE a un HINT de candidatos para el juez de merge (capa 3
# "contexto de identificación"). UNA sola consulta (`glab mr list` / `gh pr list` según el remoto),
# acotada por timeout y CACHEADA por repo en TMPDIR (clave distinta a la de acg_destino_de_mr). Sirve
# para IDENTIFICAR el target de una referencia vaga ("el release", "de todo esto") cuando hay UN solo
# candidato — NUNCA como autorización (eso lo decide el juez leyendo líneas USUARIO:). Fail-safe: sin
# jq/binario/red/timeout → imprime vacío → el consumidor degrada a "como hoy" (destino por acg + charla).
# Devuelve un JSON array normalizado [{number,title,baseRefName,headRefName,isDraft}] o vacío.
acg_lista_prs_abiertos() {   # $1=comando (para derivar repo/herramienta)  $2=payload_cwd(opcional) → JSON array | vacío
  command -v jq >/dev/null 2>&1 || return 0
  local raw="$1" pcwd="${2:-}" u tool repo key cache out dir
  u=$(acg_despoja_comillas "$raw")
  if printf '%s' "$u" | grep -qE 'glab(\.exe)?[[:space:]]+mr'; then tool=glab; else tool=gh; fi
  repo=$(acg_target_remote "$raw" "$pcwd")   # --repo/-R > remoto del dir objetivo (no siempre PROJECT_DIR)
  dir=$(acg_target_dir "$raw" "$pcwd")       # mismo criterio: la lista se pide EN el dir objetivo
  key=$(printf '%s' "${repo:-$dir}|${tool}|prlist" | sed 's/[^A-Za-z0-9]/_/g')
  cache="${TMPDIR:-/tmp}/acg-prlist-${key}"
  # Mismo patrón sin-validar que el de destino -- misma
  # defensa (uid+perm+TTL, acg__cache_confiable). Esta lista es solo HINT factual (nunca autorización), pero
  # comparte el defecto de fondo del canal.
  if [ -f "$cache" ] && acg__cache_confiable "$cache"; then cat "$cache"; return 0; fi
  if [ "$tool" = glab ]; then
    # glab mr list --output json → array con iid/title/target_branch/source_branch/draft. Normalizo al
    # mismo shape que gh (number,title,baseRefName,headRefName,isDraft) para un solo digestor aguas abajo.
    out=$(acg__run_en_dir "$dir" "$ACG_MR_TIMEOUT" glab mr list ${repo:+-R "$repo"} --output json 2>/dev/null \
          | jq -c '[.[] | {number:(.iid // .number), title:(.title // ""), baseRefName:(.target_branch // ""), headRefName:(.source_branch // ""), isDraft:((.draft // .work_in_progress) // false)}]' 2>/dev/null)
  else
    out=$(acg__run_en_dir "$dir" "$ACG_MR_TIMEOUT" gh pr list ${repo:+-R "$repo"} --state open --limit 50 --json number,title,baseRefName,headRefName,isDraft 2>/dev/null)
  fi
  # Solo cachea un ARRAY no vacío válido (un fallo/timeout → vacío → se reintenta la próxima).
  if [ -n "$out" ] && printf '%s' "$out" | jq -e 'type=="array" and length>0' >/dev/null 2>&1; then
    printf '%s' "$out" > "$cache" 2>/dev/null; chmod 600 "$cache" 2>/dev/null
    printf '%s' "$out"
  fi
  return 0
}

# Digiere el array de acg_lista_prs_abiertos a un BLOQUE de texto plano (HECHOS, no autorización) que
# ayuda al juez a IDENTIFICAR a qué MR se refiere una autorización vaga del USUARIO. Determinista y
# testeable con un array mock (sin red). El conteo "hacia esta base hay exactamente 1" es un HECHO
# computado aquí, no algo que el LLM deba adivinar. Variantes: 1 candidato (INEQUÍVOCO) · ≥2 (exige que
# el USUARIO nombre) · mrid ausente (¿ya mergeado?) · lista no disponible (resuelve solo con la charla).
acg_hint_candidatos() {   # $1=json array(o vacío) $2=destino $3=mrid → bloque de texto | vacío
  command -v jq >/dev/null 2>&1 || return 0
  local arr="$1" destino="$2" mrid="$3" base cnt cands title head b mrline
  local head_ln="--- CONTEXTO FACTUAL DE GIT (no es autorización, solo para IDENTIFICAR el MR) ---"
  local foot_ln="--- fin contexto ---"
  if [ -z "$arr" ] || ! printf '%s' "$arr" | jq -e 'type=="array"' >/dev/null 2>&1; then
    printf '%s\nLista de MRs abiertos: NO DISPONIBLE. Resuelve el referente SOLO con la conversación; ante duda, DENY.\n%s' "$head_ln" "$foot_ln"
    return 0
  fi
  # metadatos del MR juzgado (si figura entre los abiertos)
  title=$(printf '%s' "$arr" | jq -r --arg id "$mrid" 'map(select((.number|tostring)==$id))[0].title // empty' 2>/dev/null | cut -c1-80)
  head=$(printf '%s' "$arr"  | jq -r --arg id "$mrid" 'map(select((.number|tostring)==$id))[0].headRefName // empty' 2>/dev/null)
  b=$(printf '%s' "$arr"     | jq -r --arg id "$mrid" 'map(select((.number|tostring)==$id))[0].baseRefName // empty' 2>/dev/null)
  # base a considerar: el destino resuelto, o (si vacío) el baseRefName del propio MR según la lista
  base="$destino"; [ -z "$base" ] && base="$b"
  if [ -n "$title" ]; then
    mrline="MR juzgado: #$mrid · titulo: \"$title\" · rama: ${head:-?} -> ${b:-?}"
  else
    mrline="MR juzgado: #$mrid · NO figura entre los MRs abiertos (¿ya mergeado/cerrado, o id equivocado?) — no asumas nada sobre el; resuelve solo con la conversacion."
  fi
  if [ -n "$base" ]; then
    cnt=$(printf '%s' "$arr" | jq --arg bs "$base" '[.[]|select(.baseRefName==$bs)]|length' 2>/dev/null)
    cands=$(printf '%s' "$arr" | jq -r --arg bs "$base" '[.[]|select(.baseRefName==$bs)|"#\(.number)"]|join(", ")' 2>/dev/null)
    if [ "${cnt:-0}" = 1 ]; then
      printf '%s\n%s\nMRs abiertos hacia %s ahora mismo: 1 (SOLO %s) => una referencia vaga del USUARIO ("el release","esto","todo esto","de todo esto") hacia esa base es INEQUIVOCA: es %s. (Sigue exigiendo que sea el USUARIO quien autorice; el conteo solo identifica, no autoriza.)\n%s' \
        "$head_ln" "$mrline" "$base" "$cands" "$cands" "$foot_ln"
    elif [ "${cnt:-0}" -ge 2 ] 2>/dev/null; then
      printf '%s\n%s\nMRs abiertos hacia %s ahora mismo: %s (%s) => hay VARIOS candidatos: un OK VAGO del USUARIO NO basta, debe nombrar cual (si no, DENY).\n%s' \
        "$head_ln" "$mrline" "$base" "$cnt" "$cands" "$foot_ln"
    else
      printf '%s\n%s\nMRs abiertos hacia %s ahora mismo: 0 (ninguno figura). No asumas un candidato; resuelve solo con la conversacion.\n%s' \
        "$head_ln" "$mrline" "$base" "$foot_ln"
    fi
  else
    printf '%s\n%s\nNo se pudo determinar la base del MR. Resuelve el referente con la conversacion; ante duda, DENY.\n%s' \
      "$head_ln" "$mrline" "$foot_ln"
  fi
}

# ── UNA sola fuente para "¿hay lenguaje de release / qué dijo el
# usuario recientemente?", viviendo en la lib. Origen: cuando el squash y la autorización eran DOS guards
# separados (merge-squash-guard + confirmar-merge-develop, hoy consolidados en merge-develop-guard), la señal
# vivía SOLO dentro de uno y el otro no podía verla → con un destino IRRESOLUBLE uno reconocía un release
# legítimo por la CONVERSACIÓN mientras el otro, ciego a ella, forzaba squash sobre ESE MISMO release
# (dos guards, el MISMO comando, la MISMA incógnita, CONCLUSIONES OPUESTAS). Vive en la lib para que los
# checks de squash y de autorización —hoy del MISMO guard— resuelvan la incertidumbre con la MISMA información.

# acg_recent_intercalado($tpath) → arma la CONVERSACIÓN reciente intercalada (USUARIO:/ASISTENTE:), del más
# viejo al más nuevo. Ancla en el 10º mensaje de USUARIO desde el final + 4 turnos de arranque (contexto del
# asistente); filtra meta/system-reminder/tool-result puro; surfacea AskUserQuestion (.toolUseResult.answers/
# .annotations) y el mensaje MID-TURN absorbido (queue-operation reason=absorbed_mid_turn →
# {"type":"attachment","attachment":{"type":"queued_command","origin":{"kind":"human"}}}) como turno USUARIO
# — con AUTORIDAD estricta (origin.kind=="human" exacto; cualquier otro valor/ausente NO se surfacea).
acg_recent_intercalado() {  # $1=ruta del transcript .jsonl → imprime la conversación intercalada, o vacío
  [ -n "${1:-}" ] && [ -f "$1" ] || return 0
  tail -n 6000 "$1" 2>/dev/null | jq -rs '
    [ .[]
      | select((.isMeta // false) != true)                # descarta META/inyectados (no son del usuario)
      | select((.isCompactSummary // false) != true)      # el resumen de un /compact es role:user pero lo escribió el MODELO (parafrasea autorizaciones) → NO es el usuario
      | ( if (.type == "attachment")
             and ((.attachment.type? // "") == "queued_command")
             and ((.attachment.origin.kind? // "") == "human")
          then ( (.attachment.prompt? // "") as $p        # .prompt es un string, o un ARRAY de bloques si el OK
                 | if ($p|type) == "array"                # trae imagen: de un array se une el texto de los bloques
                   then ([ $p[] | select((.type?) == "text") | .text ] | join(" "))   # type=="text" (un no-string
                   elif ($p|type) == "string" then $p     # abortaría el test() de más abajo).
                   else "" end )
          else "" end ) as $qc
      | { role: (if $qc != "" then "user" else (.message.role // .type) end),
          text: ( if $qc != "" then $qc else
                  ( (try ([ .toolUseResult.answers[]
                          | select(type=="string" and . != "" and . != "(no option selected)" and . != "(notes only)") ]
                       + [ .toolUseResult.annotations[]?.notes | select(type=="string" and . != "") ]
                       | join(" · ")) catch "") as $aq
                | if $aq != "" then $aq
                  else ((.message.content // [.message])
                        | if type=="array"
                          then (map(if type=="string" then . elif (.type? == "text") then .text else "" end) | join(" "))
                          else (. // "") end)
                  end ) end ) }
      | select(.role=="user" or .role=="assistant")       # solo turnos de conversación (no tool-result puro)
      | select((.text|type) == "string")                  # descarta un text no-string antes del test() de abajo (un no-string lo abortaría)
      | select(.text != "")
      | select(.text | test("<(system-reminder|bash-stdout|bash-stderr|local-command-stdout|local-command-stderr|command-name|command-message|command-args|teammate-message|cross-session-message)>") | not)   # M6 (auditoría 2026-11-09): descarta bloques role:user que NO escribió el usuario — inyecciones (CLAUDE.md/recordatorios), SALIDA de comandos (`! cmd` → <bash-stdout>/<local-command-stdout>), slash-commands, y mensajes de OTRO agente (<teammate-message>/<cross-session-message>). Un `cat notas.txt` con "libera a main…" o el mensaje de otro master JAMÁS son autorización del usuario.
      | { role, text: (.text | gsub("\\s+";" ")) } ] as $t
    | ([ range(0; ($t|length)) | select($t[.].role=="user") ]) as $u
    | (if ($u|length) >= 10 then $u[-10] else ($u[0] // 0) end) as $a
    | (if $a >= 4 then $a-4 else 0 end) as $s
    | $t[$s:]
    | map( if .role=="user" then "USUARIO: " + .text
           else "ASISTENTE: " + (.text[0:700]) end )
    | join("\n")' 2>/dev/null   # conversación intercalada, del más viejo al más nuevo, marcada por rol
}

# acg_user_lineas_hoy_cdmx $transcript → imprime el TEXTO de cada mensaje USUARIO cuyo timestamp cae en el
# día de HOY en hora CDMX (UTC-6 fijo), una línea por mensaje (espacios colapsados). MISMA extracción de
# texto que acg_recent_intercalado (queued_command humano + message.content; descarta META/system-reminder/
# tool-result). Vacío si no hay jq/archivo. Lo usa el juez para ACOTAR al DÍA una autorización de REPO (un OK
# que no nombra el id del MR): la cita del ALLOW debe apoyarse en una de estas líneas (re-verificación en bash,
# no confiada al LLM). fromdateiso8601 NO acepta fracciones de segundo → se strippean antes.
# acg_tiene_user_fechado $transcript → 0 si HAY ≥1 registro USUARIO (o queued_command humano) con .timestamp no
# vacío = transcript DATABLE (producción: Claude Code fecha cada registro). 1 si ninguno trae timestamp (fixture
# de test / transcript malformado) → el consumidor SALTA la cota de día (no hay fecha que verificar). Que la
# cota se salte sin timestamps NO es un hueco: la amenaza es inyección en el CONTENIDO, no forjar el transcript.
acg_tiene_user_fechado() {
  [ -n "${1:-}" ] && [ -f "$1" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  local n
  n=$(tail -n 6000 "$1" 2>/dev/null | jq -rs '
    [ .[] | select((.isMeta // false) != true)
      | select((.isCompactSummary // false) != true)      # un resumen de /compact no cuenta como línea USUARIO fechada
      | select(((.message.role // .type) == "user") or ((.type) == "attachment" and ((.attachment.type? // "") == "queued_command")))
      | select((.timestamp // "") != "") ] | length' 2>/dev/null)
  case "$n" in ''|0) return 1 ;; *) return 0 ;; esac
}

acg_user_lineas_hoy_cdmx() {
  [ -n "${1:-}" ] && [ -f "$1" ] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  tail -n 6000 "$1" 2>/dev/null | jq -rs --argjson off 21600 '
    (now - $off | strftime("%Y-%m-%d")) as $hoy
    | .[]
    | select((.isMeta // false) != true)
    | select((.isCompactSummary // false) != true)      # SEGURIDAD: el resumen de un /compact es role:user pero lo escribió el MODELO (parafrasea «unjordi autorizó…») → jamás cuenta como autorización del usuario
    | select((.timestamp // "") != "")
    | select( (try ((.timestamp | sub("\\.[0-9]+Z$";"Z") | fromdateiso8601) - $off | strftime("%Y-%m-%d")) catch "") == $hoy )
    | ( if (.type == "attachment")
           and ((.attachment.type? // "") == "queued_command")
           and ((.attachment.origin.kind? // "") == "human")
        then ( (.attachment.prompt? // "") as $p
               | if ($p|type) == "array"
                 then ([ $p[] | select((.type?) == "text") | .text ] | join(" "))
                 elif ($p|type) == "string" then $p
                 else "" end )
        else "" end ) as $qc
    | { role: (if $qc != "" then "user" else (.message.role // .type) end),
        text: ( if $qc != "" then $qc else
                ((.message.content // [.message])
                  | if type=="array"
                    then (map(if type=="string" then . elif (.type? == "text") then .text else "" end) | join(" "))
                    else (. // "") end)
                end ) }
    | select(.role == "user")
    | select((.text|type) == "string")
    | select(.text != "")
    | select(.text | test("<(system-reminder|bash-stdout|bash-stderr|local-command-stdout|local-command-stderr|command-name|command-message|command-args|teammate-message|cross-session-message)>") | not)   # M6: mismo filtro que acg_recent_intercalado — salida de comandos / mensaje de otro agente NO es autorización
    | (.text | gsub("\\s+";" "))
  ' 2>/dev/null
}

# ¿Hay lenguaje EXPLÍCITO de release (release/libera/a main/a master) en ALGUNA línea 'USUARIO:' de la
# ventana? Tokens ANCLADOS a límite de palabra (portable BSD+GNU): 'liber' no casa en "deliberada"/
# "libertad", 'a main' no casa en "a maintenance". Fuente ÚNICA para el PISO de main de confirmar-merge-
# develop Y (M4) para el fail-safe de destino-irresoluble de merge-develop-guard — misma pregunta, misma
# respuesta, en vez de que cada guard la conteste con su propia heurística.
acg_lexico_release() {   # $1=mensajes(intercalados USUARIO:/ASISTENTE:) → 0=SÍ hay release · 1=no
  printf '%s\n' "$1" | grep -iE '^[[:space:]]*USUARIO:' | grep -iqE '(^|[^[:alpha:]])(release|(liberar?|liberado|liberaci[oó]n|liber[eé]n?|liber[oó])([^[:alpha:]]|$)|(a|hacia) (main|master)([^[:alpha:]]|$))'
}

# acg_lexico_release mira TODA la ventana, sin
# anclarla al MR de ESTE comando — un "libera a main el PR 390" (OTRO MR) le prestaba su señal al merge del
# PR 391, desactivando la exigencia de --squash de un merge a develop genuino. Ancla la señal a $2 (el mrid
# de ESTE comando, si lo hay): una línea USUARIO con lenguaje de release cuenta SOLO si (a) no nombra NINGÚN
# id de MR/PR (genérico, "libera esto" — sigue aplicando igual que hoy, no se puede anclar lo que no se
# nombra) o (b) nombra justo $2. Si nombra otro id distinto, esa línea NO cuenta. Sin $2 (mrid vacío, p. ej.
# un merge de MR SIN id que integra la rama actual) se comporta EXACTO como acg_lexico_release (no hay a qué
# anclar). No se usa en el piso de main de merge-develop-guard (ese ya recibe el mrid vía $2 del propio
# _juez_merge_uno con otra semántica) — es específico del fail-safe de destino-irresoluble de squash-guard.
acg_lexico_release_para_mr() {   # $1=mensajes  $2=mrid(opcional) → 0=SÍ aplica a este MR · 1=no
  local mrid="${2:-}" linea
  [ -z "$mrid" ] && { acg_lexico_release "$1"; return $?; }
  while IFS= read -r linea; do
    printf '%s' "$linea" | grep -iqE '^[[:space:]]*USUARIO:' || continue
    printf '%s' "$linea" | grep -iqE '(^|[^[:alpha:]])(release|(liberar?|liberado|liberaci[oó]n|liber[eé]n?|liber[oó])([^[:alpha:]]|$)|(a|hacia) (main|master)([^[:alpha:]]|$))' || continue
    if printf '%s' "$linea" | grep -qE '#?[0-9]+'; then
      printf '%s' "$linea" | grep -qE "(^|[^0-9])#?${mrid}([^0-9]|\$)" && return 0
    else
      return 0
    fi
  done <<EOF
$(printf '%s\n' "$1")
EOF
  return 1
}

# M8 (auditoría 2026-11-09): el PISO de main usaba acg_lexico_release (CUALQUIER línea USUARIO con lenguaje de
# release en TODA la ventana) → un "libera a main el PR 390" (OTRO MR) o un "todavía NO hagas el release, espera"
# (NEGACIÓN) satisfacían el piso y dejaban PASAR un release a main sin un OK real de ESTE release. Esta versión
# para el piso: (1) ANCLA al mrid ($2) como acg_lexico_release_para_mr — una línea que nombra OTRO id no cuenta;
# (2) POLARIDAD — una línea con negación/aplazamiento (no/nunca/todavía/aún/espera/sin) NO cuenta (fail-safe del
# gate de MÁXIMA consecuencia: ante duda, NO hay release afirmativo → el piso DENIEGA; sobre-negar un release
# legítimo solo obliga a re-citarlo claro, que es seguro). Un release genuino ("libera a main el 9") sigue contando.
acg_lexico_release_afirmativo_para_mr() {   # $1=mensajes  $2=mrid(opcional) → 0=hay release AFIRMATIVO anclado al MR
  local mrid="${2:-}" linea
  while IFS= read -r linea; do
    printf '%s' "$linea" | grep -iqE '^[[:space:]]*USUARIO:' || continue
    printf '%s' "$linea" | grep -iqE '(^|[^[:alpha:]])(release|(liberar?|liberado|liberaci[oó]n|liber[eé]n?|liber[oó])([^[:alpha:]]|$)|(a|hacia) (main|master)([^[:alpha:]]|$))' || continue
    # POLARIDAD: una negación/aplazamiento en la línea la descarta (ante duda → NO cuenta → piso DENY)
    printf '%s' "$linea" | grep -iqE '(^|[^[:alpha:]])(no|nunca|todav[ií]a|a[uú]n|espera|esp[eé]rate|aguanta|sin)([^[:alpha:]]|$)' && continue
    if [ -n "$mrid" ] && printf '%s' "$linea" | grep -qE '#?[0-9]+'; then
      printf '%s' "$linea" | grep -qE "(^|[^0-9])#?${mrid}([^0-9]|\$)" && return 0
    else
      return 0
    fi
  done <<EOF
$(printf '%s\n' "$1")
EOF
  return 1
}

# Señal de RIESGO amplia para el piso M5-bis de
# merge-develop-guard — a diferencia de acg_lexico_release (que exige la señal en una línea USUARIO real,
# porque SOLO el usuario autoriza), esta mira CUALQUIER rol (USUARIO o ASISTENTE): incluso el propio
# asistente proponiendo un release, o una mención de pasada de 'main'/'master', basta para NO tratar un
# destino DESCONOCIDO como "inequívocamente develop". El piso M5-bis solo se salta cuando esta función NO
# encuentra NINGUNA señal en TODA la ventana — nunca cuando el LLM lo "declara" de sí mismo (el juez es
# probabilístico; esta señal es determinista, verificada en bash, la MISMA doctrina del veto de cita).
acg_lexico_main_amplio() {   # $1=mensajes(CUALQUIER rol) → 0=hay señal de main/release/promover
  printf '%s\n' "$1" | grep -iqE '(^|[^[:alpha:]])(release|liberar?|liberado|liberaci[oó]n|liber[eé]n?|liber[oó]|main|master|promov(er|ida|ido|iendo)?)([^[:alpha:]]|$)'
}

# La MITAD positiva del piso M5-bis. NO basta con "ninguna señal
# de main" (acg_lexico_main_amplio arriba) para saltar el piso — una ventana MUDA que no menciona NI
# main NI develop ("perfecto, mergealo") también pasa esa prueba, y es precisamente el caso peligroso que
# M5 existía para cubrir (destino real podría ser main, la consulta falló, nadie lo dijo). El salto del piso
# exige EVIDENCIA POSITIVA: una línea USUARIO que nombre 'develop' explícitamente como destino — sin eso, el
# silencio NO cuenta como "inequívocamente develop", cuenta como "no sé", y el piso se queda.
acg_lexico_develop_explicito() {   # $1=mensajes → 0=alguna línea USUARIO nombra 'develop' explícitamente
  printf '%s\n' "$1" | grep -iE '^[[:space:]]*USUARIO:' | grep -iqE '(^|[^[:alpha:]])develop([^[:alpha:]]|$)'
}
