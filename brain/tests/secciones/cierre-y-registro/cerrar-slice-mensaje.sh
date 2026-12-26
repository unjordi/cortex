# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3cs-msg) cerrar-slice: el mensaje es AYUDA (advierte + ARMA la traza), ya NO aborta (A2, unjordi 2026-10-21) =="
# El guard pasó de FRENO a RECORDATORIO para el squash-message; cerrar-slice (herramienta opt-in) se alinea:
# ya no aborta por el mensaje (traza/sustancia) — ADVIERTE y, si falta la traza, la ARMA (rama del forge/--branch,
# id del --id). Falla vs 52d2d8c (donde _err "falta la línea de traza Rama:" abortaba un mensaje sin traza).
CSMSG_SH="$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh"
CSMSG_BIN=$(mktemp -d "${TMPDIR:-/tmp}/csmsg.XXXXXX")
# glab FALSO por PATH: responde source_branch (para armar «Rama:») y target_branch=develop (para la base-check,
# que ya NO se mockea por env — MEDIO mock-env 2026-10-22). Mismo JSON sirve a _rama_del_mr y a _pr_base_branch.
printf '#!/usr/bin/env bash\necho %s\n' "'{\"source_branch\":\"feat/iva\",\"target_branch\":\"develop\"}'" > "$CSMSG_BIN/glab"; chmod +x "$CSMSG_BIN/glab"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CSMSG_BIN/gitleaks"; chmod +x "$CSMSG_BIN/gitleaks"   # escaneo de secretos → limpio (determinista)
# HERMETICIDAD (MEDIO claudio 2026-10-22): las pruebas de cerrar-slice corren en un TOY REPO en feat/x, NO en
# el repo donde corre la suite. El gitleaks gate, al no resolver el head como ref, cae a la rama ACTUAL; con
# feat/x (no develop/main/HEAD) escanea ${base}..HEAD y el stub la da limpia. En un checkout DETACHED (CI) la
# rama actual es 'HEAD' → cerrar-slice ABORTABA ("estás parado en 'HEAD'") y la suite pasaba solo en un worktree.
CSTOY="$(mktemp -d "${TMPDIR:-/tmp}/cstoy.XXXXXX")"
( git init -q --bare "$CSTOY/o.git"; git init -q "$CSTOY/r"; cd "$CSTOY/r"
  git config user.email t@t; git config user.name t
  git checkout -q -b develop; printf 'base\n' > base.txt; git add base.txt; git commit -qm base
  git remote add origin "$CSTOY/o.git"; git push -q origin develop
  git checkout -q -b feat/x; printf 'x\n' > x.md; git add x.md; git commit -qm x ) >/dev/null 2>&1   # solo documentación: no pide revisión
out_csm="$(cd "$CSTOY/r" && PATH="$CSMSG_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "corrige el IVA" --forge glab --dry-run 2>/dev/null)"
{ printf '%s' "$out_csm" | grep -q 'dry-run' && printf '%s' "$out_csm" | grep -q 'Rama: feat/iva' && printf '%s' "$out_csm" | grep -q 'MR: !7'; } \
  && ok "cerrar-slice: mensaje corto SIN traza → NO aborta; ARMA «Rama: feat/iva» (del forge) + «MR: !7» (del --id) y planea el merge" \
  || bad "cerrar-slice: abortó por el mensaje o no armó la traza; got: $out_csm"
out_csm2="$(cd "$CSTOY/r" && PATH="$CSMSG_BIN:$PATH" bash "$CSMSG_SH" --id 8 --message "corrige el calculo del IVA en las facturas del periodo fiscal vigente. Rama: fix/x, MR: !8" --forge glab --dry-run 2>/dev/null)"
{ printf '%s' "$out_csm2" | grep -q 'dry-run' && [ "$(printf '%s' "$out_csm2" | grep -o 'Rama:' | grep -c .)" = 1 ]; } \
  && ok "cerrar-slice: mensaje con traza propia → se respeta (no re-arma ni duplica Rama:)" \
  || bad "cerrar-slice: duplicó o perdió la traza propia; got: $out_csm2"
# (2026-10-22) ESCRITOR multi-rama: una rama CONTENEDORA (épica/integración) debe llevar un `Rama:` por CADA
# sub-rama contenida (tip ancestro de la fuente y NO de develop), no solo la contenedora — si no, las
# sub-ramas que entraron DENTRO quedan "vivas" para el barrido. FALLA contra el código viejo (solo la contenedora).
CSEP="$(mktemp -d "${TMPDIR:-/tmp}/csep.XXXXXX")"
( cd "$CSEP" && git init -q && git config user.email t@t && git config user.name t \
  && git checkout -q -b develop && echo base > base.txt && git add base.txt && git commit -qm base \
  && git checkout -q -b feat/a && echo a > a.md && git add a.md && git commit -qm a \
  && git checkout -q develop && git checkout -q -b feat/b && echo b > b.md && git add b.md && git commit -qm b \
  && git checkout -q develop && git checkout -q -b epic/afinado \
  && git merge -q --no-ff feat/a -m "merge a" && git merge -q --no-ff feat/b -m "merge b" \
  && git branch feat/ya-en-develop develop && git checkout -q -b feat/ajena develop && echo z > z.txt && git add z.txt && git commit -qm z && git checkout -q epic/afinado ) >/dev/null 2>&1
CSEPB="$(mktemp -d)"; printf '#!/usr/bin/env bash\nexit 0\n' > "$CSEPB/gitleaks"; chmod +x "$CSEPB/gitleaks"
# glab FALSO: solo target_branch=develop (SIN source_branch → _rama_del_mr cae al --branch epic/afinado). La
# base-check ya no se mockea por env (MEDIO mock-env 2026-10-22); antes este stub era `exit 1` + BASE_MOCK.
printf '#!/usr/bin/env bash\necho %s\n' "'{\"target_branch\":\"develop\"}'" > "$CSEPB/glab"; chmod +x "$CSEPB/glab"
csep_out="$(cd "$CSEP" && PATH="$CSEPB:$PATH" bash "$CSMSG_SH" --id 9 --message "integro la épica de afinado" --branch epic/afinado --forge glab --dry-run 2>/dev/null)"
{ printf '%s' "$csep_out" | grep -qF 'Rama: epic/afinado' && printf '%s' "$csep_out" | grep -qF 'Rama: feat/a' && printf '%s' "$csep_out" | grep -qF 'Rama: feat/b'; } \
  && ok "b3cs-msg (2026-10-22): una contenedora lleva un «Rama:» por CADA sub-rama contenida (épica → las 3, no solo la contenedora)" \
  || bad "b3cs-msg (2026-10-22): no nombró todas las sub-ramas contenidas; got: $(printf '%s' "$csep_out" | tr '\n' '|')"
{ printf '%s' "$csep_out" | grep -q 'correría' && ! printf '%s' "$csep_out" | grep -qE 'feat/(ya-en-develop|ajena)'; } \
  && ok "b3cs-msg: la traza no nombra ramas que ya estaban en develop ni las que la épica no contiene" || bad "b3cs-msg: la traza nombró una rama que no entra con este merge; got: $(printf '%s' "$csep_out" | tr '\n' '|')"
# #4-BAJO (R4 2026-10-23): una línea `Rama: a, b` (VARIAS ramas en una línea) YA presente NO debe duplicarse.
# El viejo _ya tomaba solo el 1er token CON su coma (`feat/a,`) → ni feat/a (quedaba `feat/a,`) ni feat/b se
# reconocían → ambas se RE-agregaban (traza duplicada). Ahora _ya parte por coma+espacio → las reconoce. FALLA
# vs el viejo (feat/a y feat/b aparecerían 2 veces).
csdup_out="$(cd "$CSEP" && PATH="$CSEPB:$PATH" bash "$CSMSG_SH" --id 9 --message "integro la épica de afinado con su traza. Rama: feat/a, feat/b" --branch epic/afinado --forge glab --dry-run 2>/dev/null)"
{ [ "$(printf '%s' "$csdup_out" | grep -oF 'feat/a' | grep -c .)" = 1 ] && [ "$(printf '%s' "$csdup_out" | grep -oF 'feat/b' | grep -c .)" = 1 ]; } \
  && ok "cerrar-slice #4-BAJO: línea «Rama: feat/a, feat/b» (multi-rama) ya presente → NO se duplica (cada rama una vez)" \
  || bad "cerrar-slice #4-BAJO: duplicó una rama de una línea «Rama: a, b»; got: $(printf '%s' "$csdup_out" | grep -i rama: | tr '\n' '|')"
# R5-7 (auditoría 2026-10-23, claudio): el regex de _ya `.*[Rr]ama:` casaba la "rama" DENTRO de «programa:»
# → tomaba su cola como ramas YA presentes y NO re-agregaba la traza real. Mensaje con «programa: feat/a» (sin
# un «Rama:» de verdad): el viejo creía feat/a ya presente y la OMITÍA; el nuevo (frontera de palabra) la AGREGA.
csprog_out="$(cd "$CSEP" && PATH="$CSEPB:$PATH" bash "$CSMSG_SH" --id 9 --message "integro la épica; ver el programa: feat/a" --branch epic/afinado --forge glab --dry-run 2>/dev/null)"
printf '%s' "$csprog_out" | grep -qF 'Rama: feat/a' \
  && ok "cerrar-slice R5-7: «programa: feat/a» NO se lee como «Rama:» → la traza real «Rama: feat/a» SÍ se agrega (frontera de palabra; falla vs el regex voraz viejo)" \
  || bad "cerrar-slice R5-7: «programa:» se tomó por «Rama:» y suprimió la traza de feat/a; got: $(printf '%s' "$csprog_out" | grep -i rama: | tr '\n' '|')"
rm -rf "$CSEP" "$CSEPB"
rm -rf "$CSMSG_BIN"
# (b3cs-base, C2 auditoría 2026-10-22) cerrar-slice SOLO integra a develop: resuelve la base del MR/PR y ABORTA
# si no es develop (un release develop→main es OTRO acto, SIN squash) o si no puede verificarla. FALLA contra
# 6ce9913 (que no consultaba la base → mergeaba a main aplastando la historia + borrando la rama).
CSB_BIN=$(mktemp -d "${TMPDIR:-/tmp}/csb.XXXXXX"); printf '#!/usr/bin/env bash\nexit 0\n' > "$CSB_BIN/gitleaks"; chmod +x "$CSB_BIN/gitleaks"
CSB_MSG="corrige el calculo del IVA en las facturas sumando el impuesto por linea. Rama: feat/x MR: !5"
# La base ya NO se mockea por env (MEDIO mock-env 2026-10-22): un gh FALSO por PATH devuelve el baseRefName
# deseado ($1); vacío = base irresoluble (gh sin salida) → el script ABORTA ("no pude verificar la base").
csb() {
  if [ -n "$1" ]; then printf '#!/usr/bin/env bash\ncase "$*" in *checks*) echo "[]" ;; *headRefName*) echo feat/x ;; *) echo %s ;; esac\n' "$1" > "$CSB_BIN/gh"
  else printf '#!/usr/bin/env bash\nexit 0\n' > "$CSB_BIN/gh"; fi
  chmod +x "$CSB_BIN/gh"
  ( cd "$CSTOY/r" && PATH="$CSB_BIN:$PATH" bash "$CSMSG_SH" --id 5 --message "$CSB_MSG" --forge gh --dry-run 2>&1 )
}
o="$(csb main)";    rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -qi 'RELEASE'; }        && ok "C2: cerrar-slice + base=main → ABORTA (release, no mergea con squash)" || bad "C2: cerrar-slice no abortó ante base=main; rc=$rc got: $o"
o="$(csb master)";  rc=$?; [ "$rc" -ne 0 ]                                                       && ok "C2: cerrar-slice + base=master → ABORTA (alias de release)" || bad "C2: cerrar-slice no abortó ante base=master; got: $o"
o="$(csb '')";      rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -qi 'verificar la base'; } && ok "C2: cerrar-slice + base IRRESOLUBLE → ABORTA (no mergea a ciegas)" || bad "C2: cerrar-slice no abortó ante base irresoluble; got: $o"
o="$(csb DevelopAna)"; rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q "apunta a 'DevelopAna'"; } && ok "C2: cerrar-slice + base=una mini → ABORTA (solo integra a develop)" || bad "C2: cerrar-slice no abortó ante base=DevelopAna; got: $o"
o="$(csb develop)"; rc=$?; { [ "$rc" -eq 0 ] && printf '%s' "$o" | grep -q 'dry-run'; }           && ok "C2 control: cerrar-slice + base=develop → PROCEDE (el único destino que integra)" || bad "C2 control: cerrar-slice abortó un merge legítimo a develop; got: $o"
# Un secreto en la ramita, o una prueba nueva sin su contraprueba citada, detienen el merge: el script llama a los dos filtros.
printf '#!/usr/bin/env bash\necho "Finding: api-key"; exit 1\n' > "$CSB_BIN/gitleaks"
o="$(csb develop)"; rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'posible SECRETO' && ! printf '%s' "$o" | grep -q 'correría'; } && ok "cerrar-slice: gitleaks encuentra un secreto → no integra" || bad "cerrar-slice: integró con un secreto detectado; rc=$rc got: $o"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CSB_BIN/gitleaks"
( cd "$CSTOY/r" && mkdir -p tests && echo 'exit 0' > tests/test-nuevo.sh && git add tests && git commit -qm prueba ) >/dev/null 2>&1
o="$(csb develop)"; rc=$?; { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'no trae su contraprueba' && ! printf '%s' "$o" | grep -q 'correría'; } && ok "cerrar-slice: prueba nueva sin contraprueba citada → no integra" || bad "cerrar-slice: integró una prueba nueva sin contraprueba; rc=$rc got: $o"
git -C "$CSTOY/r" reset -q --hard HEAD~1 >/dev/null 2>&1
# Un id o un repo que no son literales no llegan al foro.
for _c in '#5||--id debe ser un ENTERO' '5|org/$REPO|sin expandir'; do
  IFS='|' read -r _i _r _esp <<<"$_c"
  o="$(cd "$CSTOY/r" && PATH="$CSB_BIN:$PATH" bash "$CSMSG_SH" --id "$_i" --repo "$_r" --message "$CSB_MSG" --forge gh --dry-run 2>&1)"; rc=$?
  { [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -qF -- "$_esp"; } && ok "cerrar-slice: --id '$_i' --repo '$_r' → se detiene y dice por qué" || bad "cerrar-slice: aceptó --id '$_i' --repo '$_r'; rc=$rc got: $o"
done
rm -rf "$CSB_BIN"
# (b3cs-mini) El dueño de una mini Develop<Usuario> la integra a develop y su mini SIGUE existiendo; una ramita se
# borra al integrarse. Se mira el comando que el script arma (dry-run), en los dos foros. El forge falso responde
# la rama de origen de $1; quien manda es esa, no la de --branch.
CSMI_BIN="$(mktemp -d "${TMPDIR:-/tmp}/csmi.XXXXXX")"; printf '#!/usr/bin/env bash\nexit 0\n' > "$CSMI_BIN/gitleaks"
cat > "$CSMI_BIN/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *baseRefName*) echo develop ;; *headRefName*) printf '%s\n' "$CSMI_RAMA" ;; *checks*) echo '[]' ;; esac
STUB
cat > "$CSMI_BIN/glab" <<'STUB'
#!/usr/bin/env bash
printf '{"source_branch":"%s","target_branch":"develop"}\n' "$CSMI_RAMA"
STUB
chmod +x "$CSMI_BIN"/*
CSMI_MSG="integro el slice con su cambio neto y su porque para la trazabilidad del squash en develop"
csmi() { local f="$1" r="$2"; shift 2   # forge · rama según el forge · args extra → el comando de merge que arma
  ( cd "$CSTOY/r" && CSMI_RAMA="$r" PATH="$CSMI_BIN:$PATH" bash "$CSMSG_SH" --id 5 --message "$CSMI_MSG" --forge "$f" --dry-run "$@" 2>/dev/null ) | tr -s '[:space:]' ' '; }
for _f in gh:--delete-branch glab:--remove-source-branch; do
  _fo="${_f%%:*}"; _fl="${_f#*:}"
  o="$(csmi "$_fo" feat/x --branch feat/x)"
  case "$o" in *" merge 5 "*"$_fl"*) ok "cerrar-slice ($_fo): una ramita → el merge lleva $_fl" ;; *) bad "cerrar-slice ($_fo): una ramita perdió $_fl; got: $o" ;; esac
  case "$o" in *" merge 5 "*"--squash "*) ok "cerrar-slice ($_fo): el merge a develop va con --squash" ;; *) bad "cerrar-slice ($_fo): el merge a develop no lleva --squash; got: $o" ;; esac
  o="$(csmi "$_fo" DevelopAna --branch feat/x)"
  case "$o" in *"$_fl"*) bad "cerrar-slice ($_fo): el merge BORRARÍA la mini DevelopAna; got: $o" ;; *" merge 5 "*) ok "cerrar-slice ($_fo): la mini DevelopAna → el merge va sin $_fl" ;; *) bad "cerrar-slice ($_fo): no armó el merge de la mini; got: $o" ;; esac
done
# --abrir en GitLab: el flag queda grabado en el MR, así que tampoco puede ir con una mini.
csab() { ( cd "$CSTOY/r" && CSMI_RAMA="$1" PATH="$CSMI_BIN:$PATH" bash "$CSMSG_SH" --abrir --branch "$1" --forge glab --dry-run 2>&1 ) | grep 'mr create'; }
o="$(csab feat/x)"; case "$o" in *--remove-source-branch*) ok "cerrar-slice --abrir (glab): una ramita → el MR nace con --remove-source-branch" ;; *) bad "cerrar-slice --abrir: una ramita perdió el borrado; got: $o" ;; esac
o="$(csab DevelopAna)"; case "$o" in *--remove-source-branch*) bad "cerrar-slice --abrir: el MR de la mini nace marcado para borrarla; got: $o" ;; *"mr create"*) ok "cerrar-slice --abrir (glab): la mini DevelopAna → el MR nace sin --remove-source-branch" ;; *) bad "cerrar-slice --abrir: no armó el MR de la mini; got: $o" ;; esac
# Cuándo entra el merge: sin bandera, en el instante; con --auto-merge, encolado. glab encola por su cuenta si no se le
# dice lo contrario; gh no.
for _c in 'glab||--auto-merge=false' 'glab|--auto-merge|--auto-merge' 'gh|--auto-merge|--auto'; do
  IFS='|' read -r _fo _fl _esp <<<"$_c"
  o="$(csmi "$_fo" feat/x --branch feat/x $_fl) "
  case "$o" in *" merge 5 "*" $_esp "*) ok "cerrar-slice ($_fo) con '${_fl:-sin bandera}' → el merge lleva $_esp" ;; *) bad "cerrar-slice ($_fo) con '${_fl:-sin bandera}': el merge no lleva $_esp; got: $o" ;; esac
done
o="$(csmi gh feat/x --branch feat/x)"
case "$o" in *--auto*) bad "cerrar-slice (gh) sin bandera: encoló; got: $o" ;; *" merge 5 "*) ok "cerrar-slice (gh) sin bandera → merge en el instante" ;; *) bad "cerrar-slice (gh) sin bandera: no armó el merge; got: $o" ;; esac
rm -rf "$CSMI_BIN"

# (b3cs-clon) con --repo <slug>, el forge y el gate de gitleaks se deciden DESDE el clon local de ESE slug,
# no del cwd (que puede ser otro repo/forge). Dos repos HERMANOS: el cwd en un forge, el --repo resuelto al
# clon del otro. El comando de merge impreso debe nombrar el forge del CLON del slug, no el del cwd (desde un
# cwd gitlab + --repo github → gh; inverso → glab).
CSFC="$(mktemp -d "${TMPDIR:-/tmp}/csfc.XXXXXX")"
CSFC_BIN="$(mktemp -d "${TMPDIR:-/tmp}/csfcbin.XXXXXX")"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CSFC_BIN/gitleaks"; chmod +x "$CSFC_BIN/gitleaks"
# gh FALSO: baseRefName=develop (base-check) y headRefName VACÍO — así el gate de gitleaks no resuelve rama del
# forge y cae a base..HEAD de la rama actual (sin `git fetch` a la URL del origin, que colgaría offline).
printf '#!/usr/bin/env bash\ncase "$*" in "auth token"*) exit 1 ;; *baseRefName*) echo develop ;; *checks*) echo "[]" ;; esac\n' > "$CSFC_BIN/gh"; chmod +x "$CSFC_BIN/gh"
# glab FALSO: target_branch=develop (base-check); SIN source_branch → rama del forge vacía (mismo motivo).
printf '#!/usr/bin/env bash\necho %s\n' "'{\"target_branch\":\"develop\"}'" > "$CSFC_BIN/glab"; chmod +x "$CSFC_BIN/glab"
# dos repos hermanos bajo $CSFC: uno con origin github (slug org/bar-gh), otro con origin gitlab (slug org/foo-gl).
# Quedan parados en una ramita (no develop/HEAD) para que el gate escanee base..HEAD sin tocar red.
_mk_clon() {  # $1=dir  $2=url-origin
  git init -q "$CSFC/$1"; ( cd "$CSFC/$1"; git config user.email t@t; git config user.name t
    git checkout -q -b develop; echo base > base.txt; git add base.txt; git commit -qm base
    git remote add origin "$2"
    git checkout -q -b feat/slice; echo s > s.md; git add s.md; git commit -qm s ) >/dev/null 2>&1
}
_mk_clon bar-gh 'https://github.com/org/bar-gh.git'
_mk_clon foo-gl 'git@gitlab.com:org/foo-gl.git'
CSFC_MSG="integro el slice con su cambio neto y su porque para la trazabilidad del squash en develop"
# Caso A: cwd en el repo GITLAB, --repo = slug de GITHUB → el forge sale del clon github → gh pr merge.
csfc_a="$(cd "$CSFC/foo-gl" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "$CSFC_MSG" --repo org/bar-gh --dry-run 2>/dev/null)"
{ printf '%s' "$csfc_a" | grep -q 'dry-run' && printf '%s' "$csfc_a" | grep -qE 'gh[[:space:]]+pr[[:space:]]+merge' && printf '%s' "$csfc_a" | grep -qE -- '-R[[:space:]]+org/bar-gh' && ! printf '%s' "$csfc_a" | grep -qE 'glab[[:space:]]+mr[[:space:]]+merge'; } \
  && ok "b3cs-clon: cwd gitlab + --repo github → el forge se decide desde el CLON (gh pr merge -R org/bar-gh), no del cwd" \
  || bad "b3cs-clon: no decidió gh desde el clon github; got: $(printf '%s' "$csfc_a" | tr '\n' '|')"
# Caso B (inverso): cwd en el repo GITHUB, --repo = slug de GITLAB → glab mr merge.
csfc_b="$(cd "$CSFC/bar-gh" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 8 --message "$CSFC_MSG" --repo org/foo-gl --dry-run 2>/dev/null)"
{ printf '%s' "$csfc_b" | grep -q 'dry-run' && printf '%s' "$csfc_b" | grep -qE 'glab[[:space:]]+mr[[:space:]]+merge' && printf '%s' "$csfc_b" | grep -qE -- '-R[[:space:]]+org/foo-gl' && ! printf '%s' "$csfc_b" | grep -qE 'gh[[:space:]]+pr[[:space:]]+merge'; } \
  && ok "b3cs-clon: cwd github + --repo gitlab → el forge se decide desde el CLON (glab mr merge -R org/foo-gl), no del cwd" \
  || bad "b3cs-clon: no decidió glab desde el clon gitlab; got: $(printf '%s' "$csfc_b" | tr '\n' '|')"
# Sin --repo ni --forge, y con las dos CLIs instaladas: manda el host del origin; uno desconocido no se adivina.
_mk_clon propio 'ssh://git@foro.empresa.mx:2222/mx/foo.git'; sed '1a\
[ "$1 $2 $3 $5" != "config get token foro.empresa.mx" ] || { echo tok; exit; }; [ "$1" != config ] || exit 0' "$CSFC_BIN/glab" > "$CSFC_BIN/x"; cat "$CSFC_BIN/x" > "$CSFC_BIN/glab"     # glab solo tiene sesión en ese host
_mk_clon raro 'https://bitbucket.org/x/y.git'
for _c in 'bar-gh|gh pr merge 7|github.com' 'propio|glab mr merge 7|un GitLab propio que no lleva gitlab en el nombre'; do
  IFS='|' read -r _d _esp _q <<<"$_c"
  o="$( ( cd "$CSFC/$_d" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "$CSFC_MSG" --dry-run 2>/dev/null ) | tr -s '[:space:]' ' ')"
  case "$o" in *" $_esp "*) ok "cerrar-slice: sin --forge, origin en $_q → $_esp" ;; *) bad "cerrar-slice: sin --forge, origin en $_q no llevó a '$_esp'; got: $o" ;; esac
done
o="$(cd "$CSFC/raro" && PATH="$CSFC_BIN:$PATH" bash "$CSMSG_SH" --id 7 --message "$CSFC_MSG" --dry-run 2>&1)"; rc=$?
{ [ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'glab auth login --hostname bitbucket.org.*--forge glab|gh' && printf '%s' "$o" | grep -q 'gitleaks limpio' && ! printf '%s' "$o" | grep -q 'correría'; } \
  && ok "cerrar-slice: sin --forge, host desconocido → comprueba lo que puede con git, no integra y dice cómo entrar" || bad "cerrar-slice: adivinó un forge para un host desconocido; rc=$rc got: $o"
rm -rf "$CSFC" "$CSFC_BIN"
