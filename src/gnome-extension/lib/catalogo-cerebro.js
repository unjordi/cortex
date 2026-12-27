// Árbol del cerebro para la pestaña Cerebro. Qué piezas hay y sus textos vienen en la lectura de brain-scan.sh
// (brain/catalogo.json, tal como lo dejó install-brain en esta máquina). Módulo puro (sin gi://): lo importa también node.

const inArr = (a, x) => Array.isArray(a) && a.indexOf(x) !== -1;

// Lectura de brain-scan.sh → {ok, tiers, tipo: {nombre: "hook"|"norma"|"skill"|"agente"}}, con los {CLAVE:valor} de los
// textos cambiados por la configuración vigente. Sin lectura todavía, o sin catálogo → {ok: false, error}.
export function catalogo(st) {
    if (!st)
        return {ok: false, error: 'todavía no se lee ~/.claude'};
    if (!st.catalogo || !Array.isArray(st.catalogo.niveles))
        return {ok: false, error: 'este cerebro no trae catálogo; actualízalo o dale a Curar'};
    const a = st.ajustes || {};
    const tiers = JSON.parse(JSON.stringify(st.catalogo.niveles).replace(/\{([A-Z0-9_]+):([^{}]*)\}/g,
        (m, k, d) => a[k] ? JSON.stringify(`${a[k]}`).slice(1, -1) : d));
    const tipo = {};
    for (const t of tiers) {
        for (const it of t.items)
            tipo[it.name] = t.tipo;
    }
    return {ok: true, tiers, tipo};
}

// ---- Lógica de estado (la misma de brainStatus / isBrainLive / brainTotal… de main.qml) ----
// "" | "installed" | "presentNotWired" | "absent" | "builtin"
export function status(cat, st, name) {
    if (!st)
        return '';
    switch (cat.tipo[name]) {
    case 'hook': {
        const p = inArr(st.present, name), w = inArr(st.wired, name);
        return p && w ? 'installed' : (p ? 'presentNotWired' : 'absent');
    }
    case 'norma':
        return st.hasNorms ? 'installed' : 'absent';
    case 'agente':
        return 'builtin';
    }
    return inArr(st.skills, name) ? 'installed' : 'absent';
}

// Una skill se muestra y cuenta solo si está instalada (una retirada no lo está); lo demás, siempre.
export function isLive(cat, st, name) {
    return !st || cat.tipo[name] !== 'skill' || inArr(st.skills, name);
}

// {total, active, missing, incomplete} de las piezas vivas.
export function health(cat, st) {
    if (!st)
        return {total: 0, active: 0, missing: 0, incomplete: false};
    let total = 0, active = 0;
    for (const t of cat.tiers) {
        for (const it of t.items) {
            if (!isLive(cat, st, it.name))
                continue;
            const s = status(cat, st, it.name);
            if (s === 'builtin')   // los agentes siempre están: no son salud
                continue;
            total++;
            if (s === 'installed')
                active++;
        }
    }
    return {total, active, missing: total - active, incomplete: active < total};
}

// Hooks cableados en settings.json fuera del catálogo (sección "➕ OTROS").
export function extras(cat, st) {
    if (!st || !Array.isArray(st.wired))
        return [];
    return st.wired.filter(w => cat.tipo[w] !== 'hook').sort();
}

export function dot(s) {
    if (s === 'installed')
        return '✓';
    if (s === 'builtin')
        return '●';
    if (s === '')
        return '';
    return '！';
}

export function dotColor(s) {
    if (s === 'installed')
        return '#3aa76d';
    if (s === 'builtin')
        return '#9d7bd8';
    return '#dc3545';
}

export function statusLabel(s) {
    if (s === 'installed')
        return 'instalado + cableado en tu ~/.claude';
    if (s === 'presentNotWired')
        return 'el script existe pero NO está cableado en settings.json';
    if (s === 'builtin')
        return 'integrado en Claude Code — siempre disponible';
    return 'no instalado en tu ~/.claude';
}
