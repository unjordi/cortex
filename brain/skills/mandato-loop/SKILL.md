---
name: mandato-loop description: El MOLDE con el que cualquier master redacta un mandato de `/loop` — la
plantilla versionada del lote/épica. Úsalo cuando vayas a lanzar un `/loop` de épica/lote y necesites escribir
su mandato. Trae cómo se lanza, cómo se redacta (sin trazabilidad, criterio por fila, nada de colas ajenas) y la
plantilla completa con todas sus secciones. NO es para `turno-nocturno` (ese es otro skill); esto es la
plantilla del mandato en sí.
---

# 🔁 Plantilla de mandato de loop

El loop existe para avanzar **sin depender del usuario**: tú delegas, revisas, cuidas tu contexto y sigues.

---

## 🚀 Cómo se lanza

1. **Lee esta plantilla completa y úsala entera.**
   Solo se reemplaza lo que va entre `<…>`. No se resume ni se le quitan secciones.

2. **Haz todas las preguntas al usuario antes de lanzar,** no a media corrida.

3. **Guarda el mandato en `docs/loop-<tema>.md`** del repo. Es la fuente única: si cambia, se cambia ahí y se
   relanza.

4. **Lánzalo con `/loop <mandato>`, sin intervalo.** El loop se programa solo en cada ronda.
   ❌ `/loop 30m …` queda como una tarea recurrente cualquiera.

---

## ✍️ Cómo se redacta

- **Sin trazabilidad.** Ni citas, ni fechas, ni números de PR. Las palabras del usuario sirven para redactar
  bien cada instrucción; de dónde salió vive en la memoria y en el commit.

- **Sin "el LISTO lo da el usuario".** El loop termina cuando el criterio se cumple medido.

- **El criterio va escrito, no como puntero.** Nada de "según el doc".
  Única excepción: las pruebas, que se invocan con el skill `estandar-pruebas`.

- **Solo el trabajo del plan.** Nada de colas ajenas (buzón, triage); eso es otro loop.

- **Los comentarios del código** que entregue el loop:
  - Dicen qué hace y su contrato: entradas, salida, qué pasa al fallar.
  - El porqué, solo si no es obvio: una o dos líneas, donde se mete la pata, apuntando a la prueba que lo frena.
  - Sin nombres, fechas, números de PR, "antes/ahora" ni historia. Eso va al commit.
  - Uno de más de tres líneas se parte o se va al doc.

---

<!-- ✂️ LA PLANTILLA EMPIEZA AQUÍ: copia desde este punto hasta el final -->

# 🎯 Objetivo

Trabaja en **`<REPO>`** (`<ruta>`) y no te detengas hasta **`<OBJETIVO en una frase, en los términos del
usuario>`**.

|                             |                                                                                   |
| --------------------------- | --------------------------------------------------------------------------------- |
| **Punto de partida**        | `<commit>`: `<cuántas filas; cuáles cerradas, verificadas sin cerrar y abiertas>` |
| **Propósito de la épica**   | `<en una frase>`                                                                  |
| **Doc de pruebas del repo** | `<ruta>`                                                                          |


## 📋 Filas, en este orden

**1. `<rebanada>` · #`<fila>`**
- **Cambia:** `<archivos, funciones, contrato>`
- **Cierra cuando:** `<lo que el usuario hace y obtiene, medido en el sistema corriendo: acepta lo válido y dice
  por qué no a lo inválido>`

**2.** …

**Antes de tocar una fila,** lee su detalle y escribe su caso de uso: qué hace el usuario y qué debe obtener.

**Una fila está ✅ cuando tiene todo esto:**
- [ ] Su "cierra cuando" se cumple, medido corriendo.
- [ ] Su prueba falla contra `<base>` y pasa con el cambio.
- [ ] `<gates del repo>` en verde.
- [ ] TÚ hiciste su revisión semántica (`estandar-pruebas` §6), con calma y a detalle.
- [ ] Sus comentarios de código cumplen la regla de "Cómo se redacta".
- [ ] Su celda del roadmap está en ✅.


## 🔄 Cada ronda

### 0 · Arranca
- Re-arma el loop antes de trabajar.
- Lee la cuota del widget (macOS `~/Library/Caches/cortex/state.json` · Linux `~/.cache/cortex/state.json`):

  ```bash
  jq '{h5: .five_hour.percent, h5_reset: .five_hour.resets_at,
       semana: .weekly.percent, semana_reset: .weekly.resets_at, updated_at}' <state.json>
  ```

  | Si…                           | Entonces…                         |
  | ----------------------------- | --------------------------------- |
  | 5 h ≥ `<umbral>`              | solo modelos locales              |
  | semana ≥ `<umbral>`           | `<qué se frena>`                  |
  | `updated_at` de más de 10 min | sin dato: trátalo como cuota alta |

### 1 · Revisa lo que terminó
1. Revísalo TÚ con `estandar-pruebas` §6. **Primero lee** el código y las pruebas completos; correr va al final.
2. Comprueba el diff, la base y los gates.
3. Corre sus pruebas específicas en el commit anterior y en el nuevo, y en vivo sobre una COPIA.
4. **Si pasa, integra.** Si falla, corrígelo, o anota el tropiezo y relanza con el prompt pulido.
5. Lee una por una las líneas de comentario del diff (`git diff --cached -U0`) antes de commitear.
6. Borra el worktree de la fila y los temporales de su agente.
   Antes comprueba que no quede nada sin integrar ni un archivo ignorado por git que haga falta.

❌ Nunca integres mientras un agente trabaja en el mismo árbol.

### 2 · Lanza la siguiente fila
- Con su mandato literal (archivos, funciones, cambios exactos) y sus pruebas de aceptación ya escritas por ti.
- Pídele la sección final **"qué NO verifiqué y dónde está mi punto ciego"**: esa dirige tu revisión.
- Su entrega abre con `ENTREGA` y su commit.
- Ponle un timer para que TÚ revises su estado. "Ya me avisará" no es un mecanismo.

### 3 · Concilia los tableros
En la misma tanda de cada cierre: `<roadmap, estado-proyecto, lista de tareas>`. Un tablero se lee completo.

### 4 · Resuelve lo que salga

- **Un error del propósito de la épica, o del código que defienden las pruebas que auditas:**
  se arregla en la misma fila, con su prueba. Anotarlo para luego no es resolverlo.

- **Algo que pide su propio diseño:** fila nueva de esta cola.

- **Algo fuera del alcance, o una decisión de diseño del usuario:**
  pregunta abierta en estado-proyecto, con severidad, origen, opciones y tu recomendación.

- **Algo que necesita al usuario** (root, un modelo, una decisión):
  se deja armado, con el comando exacto, y se sigue con la fila siguiente.

- **Algo que el usuario pide a media fila:**
  se anota en su lugar de la cola, o en el backlog si así lo dice, y se termina la fila en curso.

### 5 · Sigue
Si dices qué viene, hazlo en ese mismo turno. **Anunciar no es hacer.**


## 🤝 Delegación

**Es tuyo:** el diseño de cada fila, sus pruebas de aceptación, la revisión y la medición del cierre.

**Se delega por costo:** script → `<agente local>` → `<modelo grande>`, solo para lo rudo en serio.

**El mandato de cada agente:**
1. Primera línea: la orden obligatoria de leer completo el `como-trabajar-con-<user>.md`.
2. Los criterios de `estandar-pruebas` que le tocan, escritos.
3. Comprueba que compila y corre las pruebas de lo suyo **una vez, al final**. Nunca en loop.
4. Un commit por paso, con sus insumos commiteados.

**Mientras trabaja:**
- Uno a la vez por máquina, y nunca dos sobre el mismo recurso (emulador, base, puerto).
- No le cambies el mandato: déjalo terminar.
- Lo que reporta es una afirmación hasta que lo midas.

**Aprendido** (se agrega lo que enseñe cada tanda): `<…>`


## 🧪 Pruebas

Lee completo el skill **`estandar-pruebas`**: al arrancar el loop, antes de escribir o revisar una prueba, y al
retomar tras un compact. Aquí no se copia, se invoca. Lo propio de este loop:

- Las pruebas de aceptación de cada fila las escribes TÚ antes de lanzar al agente, por su caso de uso.
- Cada entrega se integra con sus pruebas específicas. **La batería completa corre una vez, al cerrar la
  tanda.**
- "Verde" y "listo" solo cuentan con la batería completa, en la máquina donde corre lo probado.
- El avance se reporta en recorridos del usuario, de punta a punta, no en piezas.
- `<lo que este mandato agregue de su propio criterio>`

**Si el loop audita pruebas que ya existen** (detalle en `estandar-pruebas` §5):
1. Los instrumentos se auditan antes que las pruebas.
2. El código se lee antes que la prueba.
3. Una sola prueba abierta, y se registra antes de abrir la siguiente.
4. El agente se detiene tras sus primeras cinco para que revises cómo trabaja.
5. Ese orden lo compruebas en su sesión, no en sus notas.
6. Se empieza con un bloque piloto y su costo medido.


## 🧠 Higiene mental

**El compact es del loop, no del usuario.** No le pidas que compacte ni uses AskUserQuestion para eso.
Al aviso de contexto: checkpoint COMPLETO y sigue trabajando; el autocompact llega solo.

**Checkpoint COMPLETO con el skill `/checkpoint`:**
- Ante el aviso de contexto, al integrar una fila y cada ~2 h de trabajo.
- Nunca dos con menos de media hora y sin trabajo en medio. Para lo demás basta la bitácora.
- Escribir el hilo a mano no es checkpoint.

**Cada checkpoint:**
1. Sube lo durable a `estado-proyecto.md` antes de sobrescribir.
2. Conserva lo vivo que no sepas por qué desapareció.
3. Agrega una línea a `bitacora.md` con `>>`.
4. Cierra con esto en 0, citado en el reporte de la ronda:

   ```bash
   . ~/.claude/hooks/contrato-hilo.sh && verificar_hilo .claude/memory/hilo-mental-actual.md fresco
   ```

**El hilo abre con** la fila en curso, su rama, su worktree, su último commit, lo que está corriendo y el
siguiente paso exacto. Dice que hay un loop activo y que este archivo es su mandato. Si pasa de ~200 líneas, lo
viejo va a `hilo-mental-actual-overflow.md`.

**Tras un compact o un corte,** relee completos `<hilo, estado-proyecto, roadmap, doc de la épica>` y este mandato.
Con el contexto vivo no los releas en cada ronda ni re-investigues lo que ya está ahí.

**Cada cosa a su casa:** el trato con el usuario, a su como-trabajar global (mismo parche en sus máquinas; su
sección de Pruebas no se resume ni se mueve). Lo del proyecto, a su memoria, que viaja en el PR de la fila.


## 📏 Reglas

- `<las duras del proyecto>`
- **Git:** un worktree por fila en `.claude/worktrees/<fila>` desde `origin/<base>`, con commit marcador.
  PR a `<base>` con squash, `--delete-branch` y `Rama:`/`PR:`, citando el grant de `<archivo de grants>`.
- **Tras cada merge,** sincroniza el folder principal sin perder memorias sin commitear y verifica el
  despliegue.
- **Máquinas:** `<qué corre dónde y cómo viajan los commits>`. Lo que no pueda correrse se anota
  "pendiente en `<máquina>`", nunca verde.
- Todo valor elegible, configurable. Nada de `--no-verify`.
- Causa raíz medida; sin paliativos que apaguen piezas.
- Pruebas solo sobre copias. Matar solo por PID.
- De noche (22:00–08:00), sin avisos sonoros ni diálogos de root.
- No preguntes si sigues. Con varias opciones válidas, elige, asienta el porqué y sigue.


## 🏁 La épica está terminada cuando…

Todas las filas están ✅ **y** su propósito se cumple en el sistema corriendo, con todo integrado y desplegado:
`<el recorrido integrado, en cada perfil que importe, y qué pasa si falta una pieza>`.

**Al llegar ahí:**
1. Revisión semántica de la épica completa y su pasada de limpieza (`estandar-pruebas` §8).
2. **Pruébala como se usa:** `<el uso real: p. ej. abrir la copia de un master en el harness donde trabaja>`.
   - No es un examen: interésate por su proyecto y trabaja con él, como colega, en lo que está haciendo.
   - Mientras tanto revisa en vivo que todo funcione: `<qué mirar>`.
   - No le escarbes las memorias para armarle preguntas con respuesta conocida.
3. Lo que se rompa se vuelve fila nueva y la épica sigue abierta. Lo que te entregue se conserva como prueba.

**Si todo sale limpio, detén el loop y reporta:**

- **De cada fila:** qué se corrió para medir su cierre, qué salió y qué encontró su revisión semántica.
- **De la épica:** el recorrido en cada perfil: qué funcionó, qué dijo por qué no y qué pasó al faltar cada pieza.
- **Del uso real:** en qué se trabajó, qué se rompió, en qué fila quedó, y dónde está lo entregado y su transcript.

Antes de eso, cada reporte dice qué filas faltan.
