// Decisiones sin interfaz ni GLib: las corre también src/pruebas con node.
import {shq} from './fmt.js';

// ¿Adelantar la lectura porque una ventana ya pasó su reset? La edad corre desde el último INTENTO
// (fetched_at): con la lectura fallando (stale), reintentar le toca al timer de 5 min.
export function tocaConsultar(snap, resetPasado, ahora) {
    if (!snap || !resetPasado || snap.stale === true)
        return false;
    const t = Date.parse(snap.fetched_at || snap.updated_at || '');
    return !isNaN(t) && ahora - t > 60000;
}

// ¿La cuenta activa es otra que la del último intento (auth)? Los números pueden seguir siendo de la anterior.
export function cambioDeCuenta(snap, activa) {
    if (!activa)
        return false;
    return activa !== (snap?.auth?.account_uuid || snap?.account_uuid || '');
}

// Lo que corre el botón ⬆ (el bash interno). Alinea el clon a origin/main aunque esté en otra rama; lo que haya
// sin commitear queda en un stash. Solo el clon con el nombre viejo (~/.claude-brain) se muda a ~/.cortex.
// GNOME no recarga extensiones en caliente: la versión nueva carga al volver a entrar.
export function comandoActualizar(clon) {
    return [
        `DIR=${shq(clon)}; CANON="$HOME/.cortex"`,
        '[ "$DIR" = "$HOME/.claude-brain" ] && [ ! -e "$CANON" ] && mv "$DIR" "$CANON"',
        '[ -d "$CANON/.git" ] && DIR="$CANON"',
        'cd "$DIR" && git fetch origin --quiet || exit 1',
        'git stash push -u -m pre-widget-update >/dev/null 2>&1 || true',
        'git checkout -B main origin/main || exit 1',
        'bash "$DIR/install.sh" --gnome --no-reload-shell',
    ].join('\n');
}
