// Carga la lógica REAL de los dos widgets de Linux: las funciones de main.qml (KDE) y los módulos de GNOME.
//   node widget-linux.mjs <kde|gnome> comando <clon>            → lo que corre el botón ⬆
//   node widget-linux.mjs <kde|gnome> decide <state.json> <uuid activa>  → "cuenta=<bool> toca=<bool>"
import {readFileSync, mkdtempSync, cpSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, dirname} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';
const src = join(dirname(fileURLToPath(import.meta.url)), '..');
const [,, widget, que, a, b] = process.argv;

function deQml(...nombres) {
    const t = readFileSync(join(src, 'plasmoid/contents/ui/main.qml'), 'utf8');
    const cuerpos = nombres.map(n => {
        const i = t.indexOf(`function ${n}(`);
        if (i < 0) throw new Error(`main.qml no define ${n}`);
        const linea = t.slice(i, t.indexOf('\n', i));
        if (linea.trimEnd().endsWith('}')) return linea;
        return t.slice(i, t.indexOf('\n    }\n', i) + 6);
    });
    return new Function(`${cuerpos.join('\n')}\nreturn {${nombres}}`)();
}
async function deGnome() {
    const d = mkdtempSync(join(tmpdir(), 'cortex-gnome-'));
    for (const f of ['fmt.js', 'logica.js']) cpSync(join(src, 'gnome-extension/lib', f), join(d, f));
    writeFileSync(join(d, 'package.json'), '{"type":"module"}');
    return {...await import(pathToFileURL(join(d, 'fmt.js'))), ...await import(pathToFileURL(join(d, 'logica.js')))};
}
const w = widget === 'kde' ? deQml('shq', 'isPast', 'comandoActualizar', 'tocaConsultar', 'cambioDeCuenta') : await deGnome();
if (que === 'comando') process.stdout.write(w.comandoActualizar(a));
else {
    const s = JSON.parse(readFileSync(a, 'utf8'));
    const paso = [s.five_hour, s.weekly].some(v => !!v && w.isPast(v.resets_at));
    console.log(`cuenta=${w.cambioDeCuenta(s, b)} toca=${w.tocaConsultar(s, paso, Date.now())}`);
}
