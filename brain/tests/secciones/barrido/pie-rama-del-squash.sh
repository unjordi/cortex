# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3h) bz_es_zombie: señal (e) 'Rama: <rama>' en el squash — determinista, LOCAL, SIN red ni gh/glab (A-3) =="
# (d) es la ÚNICA señal que caza el squash multi-commit y depende de gh/glab (ausentes del PATH de launchd).
# La convención de equipo pone "Rama: <nombre>" en el mensaje de cada squash → (e) prueba la integración sin
# ningún binario externo.
EEROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-ee.XXXXXX")"; EEREPO="$EEROOT/repo"; mkdir -p "$EEREPO"
git -C "$EEREPO" init -q >/dev/null 2>&1
git -C "$EEREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$EEREPO" config user.email t@t >/dev/null 2>&1; git -C "$EEREPO" config user.name tester >/dev/null 2>&1
printf 'base\n' > "$EEREPO/base.txt"; git -C "$EEREPO" add base.txt >/dev/null 2>&1; git -C "$EEREPO" commit -qm base >/dev/null 2>&1
git -C "$EEREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$EEREPO/f$n.txt"; git -C "$EEREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$EEREPO" commit -qm "c$n" >/dev/null 2>&1; done
git -C "$EEREPO" checkout -q develop >/dev/null 2>&1
git -C "$EEREPO" merge --squash feat/multi >/dev/null 2>&1
git -C "$EEREPO" commit -qm "$(printf 'squash feat/multi\n\nRama: feat/multi\n')" >/dev/null 2>&1
git -C "$EEREPO" checkout -q -b feat/otra-sin-convencion develop >/dev/null 2>&1
printf 'algo\n' > "$EEREPO/otra.txt"; git -C "$EEREPO" add otra.txt >/dev/null 2>&1; git -C "$EEREPO" commit -qm "trabajo aparte, NO integrado (ni por ancestro ni por 'Rama:')" >/dev/null 2>&1
git -C "$EEREPO" checkout -q develop >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
git -C "$EEREPO" cherry develop feat/multi 2>/dev/null | grep -q '^+' \
  && ok "b3h(teeth): squash multi-commit → git cherry con '+' (sin (e)/(d) se conservaría)" \
  || bad "b3h(teeth): test mal armado"
PATH="$SBIN" bz_es_zombie "$EEREPO" feat/multi develop \
  && ok "b3h: (e) 'Rama:' en el log de la base → ZOMBIE, SIN red y SIN gh/glab (PATH mínimo de launchd)" \
  || bad "b3h: (e) no podó el squash multi-commit con la línea 'Rama:' presente"
[ "$BZ_RAZON" = e ] && ok "b3h: BZ_RAZON=e (señal local, no d/host)" || bad "b3h: BZ_RAZON inesperado; got: $BZ_RAZON"
bz_es_zombie "$EEREPO" feat/otra-sin-convencion develop \
  && bad "b3h: SAFETY — podó una rama SIN la línea 'Rama:' (falso positivo del grep)" \
  || ok "b3h: SAFETY — rama sin 'Rama: <ella>' en el log NO se poda por (e)"
rm -rf "$EEROOT"

# (b3h-c3, C3 auditoría 2026-10-22) señal (e): un commit LOCAL hecho ANTES del squash (committer-date ≤ squash)
# pero NUNCA incluido en él (unpushed) NO puede darse por integrado — el committer-date NO prueba contención.
# (e) ahora exige CONTENIDO en la base además del date-check → ese commit único se CONSERVA. FALLA contra 6ce9913
# (que daba por integrada la rama y la borraba con el commit local — PÉRDIDA DE DATOS).
C3ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c3.XXXXXX")"; C3REPO="$C3ROOT/repo"; C3BARE="$C3ROOT/remote.git"
git init -q --bare "$C3BARE" >/dev/null 2>&1; git init -q "$C3REPO" >/dev/null 2>&1
git -C "$C3REPO" config user.email t@t >/dev/null 2>&1; git -C "$C3REPO" config user.name t >/dev/null 2>&1
git -C "$C3REPO" checkout -q -b develop; printf 'base\n' > "$C3REPO/base.txt"; git -C "$C3REPO" add base.txt; git -C "$C3REPO" commit -qm base
git -C "$C3REPO" remote add origin "$C3BARE"; git -C "$C3REPO" push -q origin develop
git -C "$C3REPO" checkout -q -b feat/c3
printf 'c1\n' > "$C3REPO/f1.txt"; git -C "$C3REPO" add f1.txt; GIT_COMMITTER_DATE="2026-10-01T10:00:00" git -C "$C3REPO" commit -qm c1 --date="2026-10-01T10:00:00"
git -C "$C3REPO" push -q -u origin feat/c3
# commit LOCAL no pusheado, committer-date 10:03 — ANTERIOR al squash 10:05 (el caso que el date-check dejaba pasar)
printf 'c2 unico\n' > "$C3REPO/f2.txt"; git -C "$C3REPO" add f2.txt; GIT_COMMITTER_DATE="2026-10-01T10:03:00" git -C "$C3REPO" commit -qm c2-local --date="2026-10-01T10:03:00"
git -C "$C3REPO" checkout -q develop
printf 'c1\n' > "$C3REPO/f1.txt"; git -C "$C3REPO" add f1.txt; GIT_COMMITTER_DATE="2026-10-01T10:05:00" git -C "$C3REPO" commit -qm "$(printf 'squash del slice\n\nRama: feat/c3\n')"
git -C "$C3REPO" push -q origin develop; git -C "$C3REPO" push -q origin --delete feat/c3 >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
bz_es_zombie "$C3REPO" feat/c3 develop barrido \
  && bad "b3h-c3: PÉRDIDA DE DATOS — (e) dio por integrada una rama con un commit LOCAL único anterior al squash (solo el date-check, sin contención)" \
  || ok "b3h-c3 (C3): commit local único anterior al squash (unpushed) → CONSERVA (date-check ≤ squash pero contenido NO en base)"
rm -rf "$C3ROOT"
