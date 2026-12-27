# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b3j) limpiar-ramas: C-1 — NUNCA borra la rama REMOTA si va ADELANTE del tip local (colega con commits nuevos) =="
C1ROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-c1.XXXXXX")"; C1BARE="$C1ROOT/remote.git"; C1A="$C1ROOT/clonA"; C1B="$C1ROOT/clonB"
git init -q --bare "$C1BARE" >/dev/null 2>&1
git init -q "$C1A" >/dev/null 2>&1
git -C "$C1A" symbolic-ref HEAD refs/heads/miDevelop >/dev/null 2>&1
git -C "$C1A" config user.email t@t >/dev/null 2>&1; git -C "$C1A" config user.name tester >/dev/null 2>&1
git -C "$C1A" remote add origin "$C1BARE" >/dev/null 2>&1
printf 'base\n' > "$C1A/base.txt"; git -C "$C1A" add base.txt >/dev/null 2>&1; git -C "$C1A" commit -qm base >/dev/null 2>&1
git -C "$C1A" push -q -u origin miDevelop >/dev/null 2>&1
git -C "$C1A" checkout -q -b feat/compartida miDevelop >/dev/null 2>&1
printf 'x\n' > "$C1A/f.txt"; git -C "$C1A" add f.txt >/dev/null 2>&1; git -C "$C1A" commit -qm "base compartida" >/dev/null 2>&1
git -C "$C1A" push -q -u origin feat/compartida >/dev/null 2>&1
git clone -q "$C1BARE" "$C1B" >/dev/null 2>&1
git -C "$C1B" checkout -q feat/compartida >/dev/null 2>&1
git -C "$C1B" config user.email col@t >/dev/null 2>&1; git -C "$C1B" config user.name colega >/dev/null 2>&1
printf 'ORO DEL COLEGA\n' > "$C1B/oro.txt"; git -C "$C1B" add oro.txt >/dev/null 2>&1; git -C "$C1B" commit -qm "trabajo nuevo del colega" >/dev/null 2>&1
git -C "$C1B" push -q origin feat/compartida >/dev/null 2>&1
git -C "$C1A" checkout -q miDevelop >/dev/null 2>&1
git -C "$C1A" merge --squash feat/compartida >/dev/null 2>&1; git -C "$C1A" commit -qm "squash feat/compartida" >/dev/null 2>&1
. "$HOOKS/ramas-zombie.sh"
bz_es_zombie "$C1A" feat/compartida miDevelop && ok "b3j(teeth): feat/compartida (tip local, SIN el commit del colega) es zombie por contenido" || bad "b3j(teeth): test mal armado, no detectó zombie"
git -C "$C1A" ls-remote --exit-code --heads origin feat/compartida >/dev/null 2>&1 && ok "b3j(teeth): la remota feat/compartida existe ANTES del barrido (con el commit del colega)" || bad "b3j(teeth): remota no existía, test mal armado"
c1out="$(cd "$C1A" && CLAUDE_INTEGRACION_BASE=miDevelop bash "$HOOKS/limpiar.sh" ramas 2>&1)"
printf '%s' "$c1out" | grep -q 'ADELANTE del tip local' && ok "b3j: C-1 — reportó que la remota va ADELANTE del tip local (NO se borra)" || bad "b3j: no avisó que la remota va adelante; got: $c1out"
git -C "$C1A" fetch -q origin >/dev/null 2>&1
git -C "$C1A" log origin/feat/compartida --format=%s 2>/dev/null | grep -q "trabajo nuevo del colega" && ok "b3j: el commit del colega sigue en la remota" || bad "b3j: PÉRDIDA DE DATOS — el commit del colega ya no aparece en la remota"
rm -rf "$C1ROOT"

# (b3j-nombre) El servidor tiene dos ramas que terminan igual (feat/x y aaa/feat/x). git ls-remote contesta las dos si se
# le pregunta por "feat/x", y la ajena sale primero. Se mira el servidor después de barrer.
JNR="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/brain-jn.XXXXXX")" && pwd -P)"; JNA="$JNR/yo"; JNB="$JNR/colega"
jng() { git -c user.email=t@t -c user.name=t "$@" >/dev/null 2>&1; }
jnc() { printf '%s\n' "$2" > "$1/$2.txt"; jng -C "$1" add "$2.txt"; jng -C "$1" commit -qm "$2"; }   # clon · nombre → un commit
jnsrv() { git -C "$JNR/srv.git" log -1 --format=%s "refs/heads/$1" 2>/dev/null; }                      # rama → su último commit en el servidor
jng init -q --bare -b develop "$JNR/srv.git"; jng init -q -b develop "$JNA"; jng -C "$JNA" remote add origin "$JNR/srv.git"; jnc "$JNA" base
for _b in x y z w; do   # integradas y subidas
  jng -C "$JNA" checkout -q -b "feat/$_b" develop; jnc "$JNA" "$_b"; jng -C "$JNA" push -q -u origin "feat/$_b"
  jng -C "$JNA" checkout -q develop; jng -C "$JNA" merge --no-ff -m "m $_b" "feat/$_b"
done
jng -C "$JNA" push -q -u origin develop; jng -C "$JNA" push -q origin feat/x:refs/heads/aaa/feat/x
jng -C "$JNA" branch -D feat/z   # z queda solo en el servidor
jng clone -q "$JNR/srv.git" "$JNB"
jng -C "$JNB" checkout -q feat/x; jnc "$JNB" del-colega; jng -C "$JNB" push -q origin feat/x        # el colega siguió en feat/x
for _b in y z; do jng -C "$JNB" checkout -q -b "aaa/feat/$_b" origin/develop; jnc "$JNB" "ajena-$_b"; jng -C "$JNB" push -q origin "aaa/feat/$_b"; done
# feat/w: el colega sube justo después de que el barrido consulta el servidor y antes de que borre
jng -C "$JNB" checkout -q feat/w; jnc "$JNB" de-ultimo-minuto; mkdir -p "$JNR/bin"
cat > "$JNR/bin/git" <<JNG
#!/bin/sh
"$(command -v git)" "\$@"; rc=\$?
case "\$*" in *ls-remote*feat/w*) "$(command -v git)" -C "$JNB" push -q origin feat/w >/dev/null 2>&1 ;; esac
exit \$rc
JNG
chmod +x "$JNR/bin/git"
[ "$(jnsrv feat/x) $(jnsrv aaa/feat/x) $(jnsrv feat/y) $(jnsrv aaa/feat/y) $(jnsrv feat/z) $(jnsrv aaa/feat/z) $(jnsrv feat/w)" = "del-colega x y ajena-y z ajena-z w" ] \
  && ok "b3j-nombre(teeth): el servidor tiene las siete ramas como se necesitan" || bad "b3j-nombre(teeth): escenario mal armado"
# primero sin la pasada de "remotas sin copia local", que taparía una falla de la otra; luego completo
jnout="$(cd "$JNA" && LIMPIAR_RAMAS_SIN_REMOTAS=1 PATH="$JNR/bin:$PATH" bash "$HOOKS/limpiar.sh" ramas 2>&1)"
{ [ -z "$(jnsrv feat/y)" ] && [ "$(jnsrv feat/z)" = z ]; } && ok "b3j-nombre: al borrar mi copia integrada se va también la del servidor, y lo que no tiene copia local no se toca si así se pidió" || bad "b3j-nombre: con LIMPIAR_RAMAS_SIN_REMOTAS dejó mi rama integrada en el servidor, o tocó una sin copia local; got: $jnout"
jnout="$jnout$(cd "$JNA" && bash "$HOOKS/limpiar.sh" ramas 2>&1)"
[ "$(jnsrv feat/x)" = del-colega ] && ok "b3j-nombre: el colega siguió en feat/x y hay otra rama que termina igual → su commit sigue en el servidor" || bad "b3j-nombre: BORRÓ del servidor el trabajo del colega, confundida con otra rama; got: $jnout"
[ "$(jnsrv feat/w)" = de-ultimo-minuto ] && ok "b3j-nombre: el colega sube entre la consulta y el borrado → su commit sigue en el servidor" || bad "b3j-nombre: BORRÓ lo que el colega subió a media pasada; got: $jnout"
[ -z "$(jnsrv feat/z)" ] && ok "b3j-nombre: integrada y sin copia local se borra del servidor aunque otra termine igual" || bad "b3j-nombre: dejó en el servidor una rama integrada sin copia local porque otra termina igual; got: $jnout"
[ "$(jnsrv aaa/feat/y) $(jnsrv aaa/feat/z)" = "ajena-y ajena-z" ] && ok "b3j-nombre: las ajenas que terminan igual, con trabajo sin integrar, siguen en el servidor" || bad "b3j-nombre: borró una rama ajena que termina igual; got: $jnout"
rm -rf "$JNR"
