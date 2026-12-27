# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3g) bz_es_zombie: señal (d) 'PR/MR mergeado' PODA el MR-squash multi-commit que (b)/(c) conservaban =="
# EL HUECO (queja real de unjordi): un MR-squash de VARIOS commits a uno NO empareja patch-id (git cherry
# marca '+') → (b)/(c) CONSERVABAN la clase MÁS común del flujo → nunca se podaba. (d) pregunta al host si
# el PR/MR se mergeó (mockeado aquí con CLAUDE_BZ_PRCACHE, sin red) y NO borra trabajo post-merge.
DZROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-dz.XXXXXX")"; DZBARE="$DZROOT/remote.git"; DZREPO="$DZROOT/repo"
git init -q --bare "$DZBARE" >/dev/null 2>&1
git init -q "$DZREPO" >/dev/null 2>&1
git -C "$DZREPO" symbolic-ref HEAD refs/heads/develop >/dev/null 2>&1
git -C "$DZREPO" config user.email t@t >/dev/null 2>&1; git -C "$DZREPO" config user.name tester >/dev/null 2>&1
git -C "$DZREPO" remote add origin "$DZBARE" >/dev/null 2>&1
printf 'base\n' > "$DZREPO/base.txt"; git -C "$DZREPO" add base.txt >/dev/null 2>&1; git -C "$DZREPO" commit -qm base >/dev/null 2>&1
# feat/multi: 3 commits → el squash a uno NO empareja patch-id (git cherry marca '+')
git -C "$DZREPO" checkout -q -b feat/multi develop >/dev/null 2>&1
for n in 1 2 3; do printf 'x\n' > "$DZREPO/f$n.txt"; git -C "$DZREPO" add "f$n.txt" >/dev/null 2>&1; git -C "$DZREPO" commit -qm "c$n" >/dev/null 2>&1; done
DZ_OID="$(git -C "$DZREPO" rev-parse feat/multi)"
git -C "$DZREPO" checkout -q develop >/dev/null 2>&1
git -C "$DZREPO" merge --squash feat/multi >/dev/null 2>&1; git -C "$DZREPO" commit -qm "squash feat/multi (#PR)" >/dev/null 2>&1  # MR-squash 3→1
DZCACHE="$DZROOT/prcache"; printf 'feat/multi\t%s\n' "$DZ_OID" > "$DZCACHE"   # mock del host: feat/multi → head mergeado
git -C "$DZREPO" branch feat/viva-sinpr feat/multi >/dev/null 2>&1            # rama viva SIN PR en el cache
# Se sourcea en ESTE scope (no en subshell) para que ok/bad cuenten y un FAIL falle la suite; la
# memoización del cache se resetea a mano entre asserts que cambian CLAUDE_BZ_PRCACHE.
. "$HOOKS/ramas-zombie.sh"
_bz_reset() { _BZ_PRCACHE_ROOT=""; _BZ_PRCACHE_FILE=""; }
# teeth: el squash multi-commit deja git cherry con '+' (por eso (b)/(c) conservaban)
git -C "$DZREPO" cherry develop feat/multi 2>/dev/null | grep -q '^+' \
  && ok "b3g(teeth): MR-squash multi-commit → git cherry con '+' (la clase que (b)/(c) conservaban)" \
  || bad "b3g(teeth): el squash emparejó patch-id — test mal armado"
# teeth: SIN señal (d) (fail-open: origin local, host no reconocido) → conserva = el bug histórico
_bz_reset; unset CLAUDE_BZ_PRCACHE
bz_es_zombie "$DZREPO" feat/multi develop \
  && bad "b3g(teeth): sin (d) declaró zombie — no reproduce el bug" \
  || ok "b3g(teeth): sin PR-cache (fail-open) → conserva (el bug que (d) arregla)"
# (d) ON: el PR de feat/multi se mergeó y su head == tip actual → ZOMBIE (se poda el MR-squash)
_bz_reset; export CLAUDE_BZ_PRCACHE="$DZCACHE"
bz_es_zombie "$DZREPO" feat/multi develop \
  && ok "b3g: (d) PR mergeado + head contiene el tip → ZOMBIE (poda el MR-squash)" \
  || bad "b3g: (d) no podó una rama con PR mergeado"
# SAFETY: rama viva SIN entrada de PR en el cache → (d) no aplica → CONSERVA
_bz_reset
bz_es_zombie "$DZREPO" feat/viva-sinpr develop \
  && bad "b3g: podó una rama SIN PR mergeado (PÉRDIDA DE DATOS)" \
  || ok "b3g: rama sin entrada de PR en el cache → (d) no aplica → conserva"
# SAFETY: trabajo POST-MERGE (commit MÁS ALLÁ del head mergeado) → CONSERVA pese al PR mergeado
git -C "$DZREPO" checkout -q feat/multi >/dev/null 2>&1
printf 'post\n' > "$DZREPO/post.txt"; git -C "$DZREPO" add post.txt >/dev/null 2>&1; git -C "$DZREPO" commit -qm post-merge >/dev/null 2>&1
git -C "$DZREPO" checkout -q develop >/dev/null 2>&1
_bz_reset
bz_es_zombie "$DZREPO" feat/multi develop \
  && bad "b3g: BORRÓ trabajo post-merge (commit más allá del head del PR)" \
  || ok "b3g: commit post-merge (más allá del head mergeado) → CONSERVA pese al PR mergeado"
unset CLAUDE_BZ_PRCACHE
rm -rf "$DZROOT"

# (b3g-ind) señal (d): gh/glab FALLA (sin red/auth) → INDETERMINADO, NO un falso "vivo" =======================
# MEDIO auditoría 2026-10-22: `_BZ_D_INTENTADO=1` se marcaba ANTES de correr gh/glab → un fallo de red daba un
# falso "vivo" (como si hubiéramos CONFIRMADO que la rama no entró). Ahora intentado=1 SOLO si la consulta tuvo
# ÉXITO (exit 0); un fallo deja el 3er estado INDETERMINADO. FALLA contra el código viejo (daba BZ_RAZON=vivo).
BIROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-bi.XXXXXX")"; BIREPO="$BIROOT/repo"; BIBIN="$BIROOT/bin"; mkdir -p "$BIBIN"
git init -q "$BIREPO" >/dev/null 2>&1
git -C "$BIREPO" config user.email t@t >/dev/null 2>&1; git -C "$BIREPO" config user.name t >/dev/null 2>&1
git -C "$BIREPO" checkout -q -b develop >/dev/null 2>&1; printf 'b\n' > "$BIREPO/b"; git -C "$BIREPO" add b >/dev/null 2>&1; git -C "$BIREPO" commit -qm b >/dev/null 2>&1
git -C "$BIREPO" checkout -q -b feat/sinpr develop >/dev/null 2>&1; printf 'x\n' > "$BIREPO/x"; git -C "$BIREPO" add x >/dev/null 2>&1; git -C "$BIREPO" commit -qm x >/dev/null 2>&1
git -C "$BIREPO" checkout -q develop >/dev/null 2>&1
git -C "$BIREPO" remote add origin 'git@gitlab.com:org/repo.git' >/dev/null 2>&1   # remoto de RED → (d) APLICA en teoría
( . "$HOOKS/ramas-zombie.sh"
  _bz_ireset() { _BZ_PRCACHE_ROOT=""; _BZ_PRCACHE_FILE=""; _BZ_D_INTENTADO=0; _BZ_D_APLICABLE=0; }
  unset CLAUDE_BZ_PRCACHE
  printf '#!/usr/bin/env bash\nexit 1\n' > "$BIBIN/glab"; chmod +x "$BIBIN/glab"   # glab FALLA (sin red/auth)
  _bz_ireset; PATH="$BIBIN:/usr/bin:/bin" bz_es_zombie "$BIREPO" feat/sinpr develop
  [ "$BZ_RAZON" = indeterminado ] \
    && ok "b3g-ind: glab FALLA (sin red) + remoto de red → BZ_RAZON=indeterminado (no un falso 'vivo')" \
    || bad "b3g-ind: glab-falla dio BZ_RAZON='$BZ_RAZON' (esperaba indeterminado)"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BIBIN/glab"; chmod +x "$BIBIN/glab"   # glab OK, 0 MRs mergeados
  _bz_ireset; PATH="$BIBIN:/usr/bin:/bin" bz_es_zombie "$BIREPO" feat/sinpr develop
  [ "$BZ_RAZON" = vivo ] \
    && ok "b3g-ind control: glab OK (0 MRs) → SÍ consultamos → BZ_RAZON=vivo (no indeterminado)" \
    || bad "b3g-ind control: glab OK dio BZ_RAZON='$BZ_RAZON' (esperaba vivo)"
)
rm -rf "$BIROOT"

# (b3g-p) señal (p) PRESENCIA POR CONTENIDO — SOLO en modo=barrido (2026-10-22). Una sub-rama que entró DENTRO
# de una CONTENEDORA (épica/integración) cuyo squash combinó VARIAS ramas y nombra SOLO la contenedora, y cuya
# contenedora ya fue BORRADA, falla (a)/(e)/(d)/(c)/(t) pero su contenido está 100% en develop → con modo=barrido
# (p) la caza (merge-tree da el árbol de develop). FALLA vs el viejo (la conservaba; medido 2026-10-22, 19 ramas).
PCROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-pc.XXXXXX")"; PCR="$PCROOT/repo"; mkdir -p "$PCR"
( cd "$PCR" && git init -q && git config user.email t@t && git config user.name t \
  && git checkout -q -b develop && echo base > base.txt && git add base.txt && git commit -qm base \
  && git checkout -q -b feat/pa && echo a1 > a.txt && git add a.txt && git commit -qm a1 && echo a2 >> a.txt && git commit -qam a2 \
  && git checkout -q develop && git checkout -q -b feat/pb && echo b1 > b.txt && git add b.txt && git commit -qm b1 \
  && git checkout -q develop && git checkout -q -b epic/px && git merge -q --no-ff feat/pa -m "m a" && git merge -q --no-ff feat/pb -m "m b" \
  && git checkout -q develop && git merge -q --squash epic/px && git commit -qm "integro la épica px
Rama: epic/px" \
  && git branch -D epic/px feat/pb ) >/dev/null 2>&1
BZ_RAZON=""
{ bz_es_zombie "$PCR" feat/pa develop barrido && [ "$BZ_RAZON" = p ]; } \
  && ok "b3g(p): modo=barrido — sub-rama mergeada DENTRO de una contenedora BORRADA (a/e/d/c/t fallan) → ZOMBIE por (p) presencia-por-contenido" \
  || bad "b3g(p): no podó feat/pa por (p) en modo=barrido (razón='$BZ_RAZON')"
# SIN modo=barrido (default, p.ej. proteger-arbol): (p) NO aplica → se conserva (la señal es OPT-IN por el llamador)
BZ_RAZON=""
bz_es_zombie "$PCR" feat/pa develop \
  && bad "b3g(p): SIN modo=barrido declaró zombie por (p) — la señal NO debe estar activa por default (razón='$BZ_RAZON')" \
  || ok "b3g(p): SIN modo=barrido → (p) off → feat/pa se CONSERVA (proteger-arbol y un llamador nuevo no la heredan)"
# CONTROL: una rama con trabajo REAL no-en-develop → merge-tree da OTRO árbol → NO se marca ni en barrido
git -C "$PCR" checkout -q develop >/dev/null 2>&1; git -C "$PCR" checkout -q -b feat/pviva >/dev/null 2>&1
printf 'nuevo-real\n' > "$PCR/viva.txt"; git -C "$PCR" add viva.txt >/dev/null 2>&1; git -C "$PCR" commit -qm viva >/dev/null 2>&1
BZ_RAZON=""
bz_es_zombie "$PCR" feat/pviva develop barrido \
  && bad "b3g(p): marcó zombie una rama con trabajo real no-en-develop (merge-tree debía DIFERIR del árbol de base)" \
  || ok "b3g(p) CONTROL: rama con trabajo real no-en-develop → conserva aun en modo=barrido"
rm -rf "$PCROOT"

# (b3g-p2) señal (p) con SCAN DE HISTORIA (2026-10-22, claudio): probar (p) SOLO contra la PUNTA de develop falla
# cuando develop EVOLUCIONÓ y TOCÓ el mismo archivo tras integrar la rama (merge-tree conflictúa en la punta). La
# rama SÍ entró —íntegra— en un commit histórico. (p) recorre la historia first-parent y la caza ahí. FALLA vs
# bfca1cd (que solo miraba la punta → conservaba). Control: una rama con un cambio que develop NUNCA tuvo → conserva.
P2ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-pc2.XXXXXX")"; P2R="$P2ROOT/repo"; mkdir -p "$P2R"
( cd "$P2R" && git init -q && git config user.email t@t && git config user.name t \
  && git checkout -q -b develop && echo base > base.txt && git add base.txt && git commit -qm base \
  && git checkout -q -b feat/hx && echo x1 > f.txt && git add f.txt && git commit -qm x1 \
  && git checkout -q develop && git checkout -q -b feat/hy && echo solo-y > g.txt && git add g.txt && git commit -qm y1 \
  && git checkout -q develop && git checkout -q -b epic/hx && git merge -q --no-ff feat/hx -m "m hx" && echo otra > otra.txt && git add otra.txt && git commit -qm otra \
  && git checkout -q develop && git merge -q --squash epic/hx && git commit -qm "integro epic hx
Rama: epic/hx" \
  && printf 'x1\nMODIFICADO-despues\n' > f.txt && git add f.txt && git commit -qm "develop re-toca f.txt" \
  && git branch -D epic/hx ) >/dev/null 2>&1
# teeth: contra la PUNTA de develop, merge-tree de feat/hx ya NO es no-op (develop re-tocó f.txt) → la (p) vieja conservaba
P2_BT=$(git -C "$P2R" rev-parse 'develop^{tree}' 2>/dev/null)
P2_MT=$(git -C "$P2R" merge-tree --write-tree develop feat/hx 2>/dev/null | head -1)
[ -n "$P2_MT" ] && [ "$P2_MT" != "$P2_BT" ] \
  && ok "b3g-p2(teeth): contra la PUNTA feat/hx ya NO es no-op (develop re-tocó f.txt) — la (p) vieja la conservaba" \
  || bad "b3g-p2(teeth): test mal armado, la punta sigue siendo no-op"
BZ_RAZON=""
{ bz_es_zombie "$P2R" feat/hx develop barrido && [ "$BZ_RAZON" = p ]; } \
  && ok "b3g-p2: (p) con scan de historia caza feat/hx (entró íntegra en la épica) pese a que develop re-tocó el archivo → ZOMBIE por (p)" \
  || bad "b3g-p2: (p) no cazó feat/hx vía scan de historia (razón='$BZ_RAZON')"
BZ_RAZON=""
bz_es_zombie "$P2R" feat/hy develop barrido \
  && bad "b3g-p2: marcó zombie feat/hy — su cambio (g.txt) NUNCA estuvo en develop (razón='$BZ_RAZON')" \
  || ok "b3g-p2 CONTROL: rama con cambio que develop nunca tuvo → conserva aun con scan de historia"
rm -rf "$P2ROOT"
