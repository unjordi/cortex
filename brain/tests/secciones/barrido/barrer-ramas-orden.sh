# ── (b5e2) barrer-ramas: A-5 — lanzar() corre limpiar-worktrees ANTES que limpiar-ramas (SECUENCIAL) ──
echo ""
echo "== (b5e2) barrer-ramas: A-5 — lanzar() corre limpiar-worktrees ANTES que limpiar-ramas (una sola pasada, no en paralelo) =="
# Antes: 'nohup … &' para CADA uno → corrían en paralelo. limpiar-ramas fotografía qué ramas siguen
# checked-out en un worktree AL ARRANCAR; si limpiar-worktrees libera un worktree DESPUÉS de esa foto, la
# rama queda protegida un ciclo entero. Los stubs registran su nombre + un timestamp en ns en un log
# compartido — si worktrees no corre ANTES, el orden (o el timestamp) no lo demuestra.
A5FIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-a5.XXXXXX")"
A5HOME="$A5FIX/home"; A5HOOKS="$A5FIX/hooks"; A5REPO="$A5FIX/repo"
mkdir -p "$A5HOME" "$A5HOOKS" "$A5REPO"
git -C "$A5REPO" init -q >/dev/null 2>&1
git -C "$A5REPO" remote add origin /tmp/fake-no-red-a5 >/dev/null 2>&1
cp "$HOOKS/barrer-ramas.sh" "$A5HOOKS/barrer-ramas.sh"
ORDERLOG="$A5FIX/orden.log"
# Diseño que SÍ discrimina paralelo de secuencial (un simple "quién escribe primero" NO alcanza: si el
# stub de ramas duerme y el de worktrees no, worktrees siempre "gana" la carrera aunque corran en
# paralelo — eso hacía que esta prueba pasara incluso contra el código VIEJO). En cambio: el stub de
# worktrees duerme y AL TERMINAR dej a un marker "wt-done"; el stub de ramas, SIN dormir, revisa AL
# ARRANCAR si "wt-done" ya existe — eso solo es cierto si de verdad ESPERÓ a que worktrees terminara
# (secuencial, mismo proceso). En paralelo, ramas arranca casi al mismo tiempo que worktrees y el marker
# aún no existe.
WTDONE="$A5FIX/wt-done"
# Un solo dispatcher stub (como el limpiar.sh real): dispatcha por $1, worktrees duerme y deja el marker,
# ramas revisa el marker AL ARRANCAR (sin dormir) — solo ve "secuencial" si de verdad esperó.
cat > "$A5HOOKS/limpiar.sh" <<'STUBEOF'
#!/usr/bin/env bash
case "$1" in
  worktrees)
    sleep 0.3
    touch "$(dirname "$0")/../wt-done"
    ;;
  ramas)
    if [ -f "$(dirname "$0")/../wt-done" ]; then
      printf 'secuencial\n' >> "$(dirname "$0")/../orden.log"
    else
      printf 'paralelo\n' >> "$(dirname "$0")/../orden.log"
    fi
    ;;
esac
STUBEOF
chmod +x "$A5HOOKS/limpiar.sh"
printf '%s' '{"source":"startup"}' | HOME="$A5HOME" CLAUDE_PROJECT_DIR="$A5REPO" bash "$A5HOOKS/barrer-ramas.sh" >/dev/null 2>&1
_wait_archivo() { local f="$1" i=0; while [ "$i" -lt 40 ]; do [ -s "$f" ] && return 0; i=$((i+1)); sleep 0.05; done; return 1; }
_wait_archivo "$ORDERLOG"
veredicto="$(cat "$ORDERLOG" 2>/dev/null)"
[ "$veredicto" = "secuencial" ] \
  && ok "A-5: limpiar-ramas arrancó DESPUÉS de que limpiar-worktrees terminara (secuencial, misma pasada — no en paralelo)" \
  || bad "A-5: no corrieron secuenciales (limpiar-ramas no esperó a limpiar-worktrees); got: '$veredicto'"
rm -rf "$A5FIX"
