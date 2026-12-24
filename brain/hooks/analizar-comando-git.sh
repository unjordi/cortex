# analizar-comando-git.sh — LIB compartida (NO es un hook; se hace `source`). Razona sobre un comando
# git/glab/gh para los hooks y scripts que la sourcean → UNA sola lógica, no diverge.
# bash-3.2-safe. El consumidor verifica
# jq/git si los necesita. Vive junto a los hooks (como delegacion-comun.sh) → viaja en el mismo copy.
# shellcheck shell=bash

# ── PATH-AUGMENT para gh/glab ────────────────────────────────────────────────────────────────────────
# Lanzado desde la GUI, un hook hereda el PATH mínimo de launchd, donde no están gh ni glab (viven en
# /opt/homebrew/bin o /usr/local/bin). Quien sourcea esta lib puede lanzar el barrido, que le pregunta al foro si
# el PR/MR se mergeó: sin esto la consulta fallaría siempre. Los dirs se añaden al FINAL: un gh/glab ya alcanzable
# (o un mock de prueba) gana.
#   · ACG_EXTRA_BIN (separado por ":") se antepone a la lista canónica.
#   · ACG_PATH_AUGMENT=0 lo desactiva.
# Idempotente · corre 1× al sourcear la lib.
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

# ── SEGMENTACIÓN: distingue lo que un comando EJECUTA de lo que solo cita. Cierra dos huecos opuestos:
#   (a) FALSO NEGATIVO — `eval "git push origin develop"` / `bash -c "…"` / `sh -c '…'`: el span
#       entrecomillado ES shell que el intérprete va a EJECUTAR, no dato inerte. Se REINYECTA sin comillas.
#   (b) el CUERPO de un heredoc (`<<[-]DELIM … DELIM`) es STDIN: dato si alimenta un ESCRITOR (cat/tee/
#       >>archivo/…) — nunca se ejecuta — pero ES CÓDIGO si alimenta un INTÉRPRETE (bash/sh/zsh/dash/ksh/
#       python[3]/perl/ruby/pwsh: `bash <<EOF … EOF`). Decide el TOKEN antes de `<<`.
# acg_segmentos_ejecutables(cmd) → cmd con los heredocs resueltos (cuerpo conservado o descartado según el
# consumidor) y los spans entrecomillados de un EJECUTOR reinyectados; el resto de comillas (dato) las
# quita acg_despoja_comillas (abajo).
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

# Colapsa un salto de línea DENTRO de comillas ' o " a un ESPACIO (fuera de comillas, intacto). El sed de
# acg_despoja_comillas va línea por línea: sin esto no quita un valor citado MULTILÍNEA (el --body de un PR) y su
# contenido se filtraría como si fuera comando.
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

# Parte un comando en SUBCOMANDOS por ; && || & |, respetando comillas: un separador dentro de ' o " NO parte
# (`git -C 'dir;x' commit`). Las comillas de un EJECUTOR ya las reinyectó acg_segmentos_ejecutables, así que sus
# separadores SÍ parten. Fuera de comilla simple, `\<char>` consume los dos: una comilla escapada no abre ni cierra.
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

# ¿el comando contiene un `git commit`?
acg_es_commit() { printf '%s' "$1" | grep -qE 'git[[:space:]]+commit([[:space:]]|$)'; }

# Quita --repo/-R con su valor, para que el nombre de un repo no se lea como parte del comando.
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

# ── RESOLVEDOR DE TARGET (cimiento cross-repo) ─────────────────────────────────────────────────────────
# El repo objetivo es el que el comando REALMENTE toca (un `-C <dir>`, un `cd <dir>`, otro cwd), no el repo donde
# arrancó la sesión. Precedencia explícita, una sola fuente para los hooks que la usan.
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

# Extrae el valor de --repo/-R como UNIDAD (bare | "…" | '…'): se lee del comando con las comillas intactas.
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
