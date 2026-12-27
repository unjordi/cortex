# El árbol del cerebro — dónde está escrito y qué lo mantiene igual

| Dónde | Qué trae | Quién lo revisa |
|---|---|---|
| `brain/catalogo.json` | lo que muestra la pestaña Cerebro de los cuatro widgets: niveles, piezas, textos, evento y detalle | sección `catalogos/catalogo-widgets` |
| `README.md` (raíz) y `.claude/memory/MEMORY.md` (entre `<!-- ARBOL:START/END -->`) | el árbol de texto, con descripciones cortas | `docs/flowcharts/verificar-arbol-sync.sh`, que corre en la suite |

## Cómo llega a los widgets
1. `install-brain.sh` deja en `~/.claude/catalogo-cerebro.json` el catálogo de esa máquina: los hooks que su `MANIFEST` instala. Uno
   retirado no sale; uno sin describir sale con su nombre.
2. El widget lee ese archivo. Si no está o no se puede leer, usa el `brain/catalogo.json` que trae empaquetado.
3. Los `{CLAVE:valor}` de los textos se cambian por esa variable de `settings.json` (`env`), o por el valor si no está. El valor tiene
   que ser el de fábrica del hook; la suite lo compara.

El `tipo` del nivel dice cómo se sabe si una pieza está: `hook` (archivo y conexión en `settings.json`), `norma` (el bloque en
`~/.claude/CLAUDE.md`), `skill` (su carpeta; si no está instalada no se muestra) o `agente` (integrado en Claude Code: solo se muestra en
Linux y no cuenta para la salud). Ningún widget lleva una lista de nombres.

Lo leen: `BrainInspector.swift` (macOS), `BrainInspector.cs` (Windows) y `brain-scan.sh`, que lo entrega a KDE (`main.qml`) y a GNOME
(`lib/catalogo-cerebro.js`).

## Regla
Al agregar, renombrar o retirar una pieza: `brain/catalogo.json` + `README.md` + `MEMORY.md` en la misma tanda, y las leyendas de los
diagramas con `gen-leyenda-arbol.sh --inject` y `gen-charts.sh`. No hay que tocar ni compilar ningún widget.

## Gradiente de estabilidad: CLAUDE = main · MEMORY = develop · hojas = ramitas
- **`CLAUDE.md`**: solo estructura, sin fechas ni estado. Cambia cuando cambia una capacidad.
- **`MEMORY.md`**: el detalle de cada punto y el árbol. Tampoco lleva fechas ni estado; `verificar-arbol-sync.sh` lo comprueba en el árbol.
- **Memorias, `bitacora.md` y `estado-proyecto.md`**: aquí va todo lo que cambia: fechas, resultados, historia.
