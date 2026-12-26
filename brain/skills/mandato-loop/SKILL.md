---
name: mandato-loop
description: El MOLDE con el que cualquier master redacta un mandato de `/loop` — la plantilla versionada del lote/épica. Úsalo cuando vayas a lanzar un `/loop` de épica/lote y necesites escribir su mandato: cómo se redacta (sin trazabilidad, sin "el LISTO lo da el usuario", criterio por fila, nada de colas ajenas) + el bloque `text` completo con todas sus secciones. NO es para `turno-nocturno` (ese es otro skill); esto es la plantilla del mandato en sí.
---

# Plantilla de mandato de loop

Un mandato de loop vive versionado en `docs/loop-<tema>.md` del repo, con la frase "Texto con el que se lanza `/loop <mandato>`, sin intervalo. Fuente única: si cambia, se cambia aquí y se relanza". Abajo va UN bloque `text` con estas secciones, en este orden. Lo que va entre `<…>` se llena.

## Cómo se lanza
1. **Lee esta plantilla completa y úsala entera.** Solo se reemplaza lo que va entre `<…>`; no se resume, no se adapta y no se le quitan secciones.
2. **Haz todas las preguntas al usuario antes de lanzar,** no a media corrida.
3. **Lánzalo con `/loop <mandato>`, sin intervalo:** el loop se programa solo en cada ronda (ScheduleWakeup). ❌ `/loop 30m …`: con intervalo queda como una tarea recurrente cualquiera.

## Cómo se redacta
- Sin trazabilidad: ni citas, ni fechas, ni "decidido el…", ni números de PR de referencia. Se releen en cada vuelta y no ayudan. Las citas del usuario sirven para REDACTAR bien cada instrucción, en sus términos; la procedencia vive en la memoria y en el commit.
- **Comentarios en el código** que entregue el loop (`estandar-pruebas` rige solo los comentarios EN LAS PRUEBAS):
  - Dicen qué hace el código y su contrato: entradas, salida, qué pasa al fallar.
  - Solo si no es obvio, el porqué en una o dos líneas, justo donde se mete la pata, apuntando al test o guard que lo frena.
  - No llevan citas ni nombres de personas, fechas, números de fila, hallazgo, nota, PR o commit, "antes…/ahora…", "corrección de…", ni la historia del incidente: eso va al mensaje del commit y a la memoria.
  - Uno de más de tres líneas se parte o se va al doc.
- Sin "el LISTO lo da <usuario>": el loop termina cuando el criterio se cumple medido, y lo que pide al usuario es revisar evidencia, no autorizar un cierre.
- Lo que el loop debe hacer se escribe completo, no como puntero ("§3 del doc", "según el estándar"): si es criterio, va el criterio. ÚNICA excepción: el estándar de PRUEBAS, que es un skill y driftea si se copia, se INVOCA (ver PRUEBAS); los criterios de cada fila sí van escritos.
- Solo el trabajo del plan: nada de colas ajenas (buzón, triage) en un loop de épica; eso es otro loop.

```text
Trabaja en <REPO> (<ruta>) y no te detengas hasta <OBJETIVO en una frase, en los términos del usuario>.
- Un worktree por fila en .claude/worktrees/<fila>, desde origin/<base>, con commit marcador.
- PR a <base> con squash, --delete-branch y Rama:/PR:, citando el grant de <archivo de grants>.
- Tras cada merge sincroniza el folder principal sin perder las memorias sin commitear y verifica el despliegue.
- Tras un compact o un corte, relee completos <hilo-mental-actual.md, estado-proyecto, roadmap, doc de la épica> y este mandato. Con el contexto vivo no los releas en cada ronda ni re-investigues lo que ya está ahí.
- El estado de un tablero se obtiene leyéndolo completo.

PUNTO DE PARTIDA (<commit>): <cuántas filas; cuáles cerradas, cuáles verificadas sin cerrar, cuáles abiertas>. Se actualiza en cada relanzamiento.

FILAS (en este orden). Antes de tocar una, lee su detalle y escribe su caso de uso: qué hace el usuario y qué debe obtener.
Cada fila tiene su CIERRA CUANDO, medido corriendo. El piso de todas:
- su prueba en rojo contra <base> y la contraprueba;
- <gates del repo> verdes;
- la revisión semántica (`estandar-pruebas` §6);
- su celda del roadmap en ✅.
1. <rebanada> #<fila> — <qué cambia: archivos, funciones, contrato>.
   CIERRA CUANDO: <lo que el usuario hace y obtiene, medido en el sistema corriendo; las dos direcciones: acepta lo válido y dice por qué no a lo inválido>.
2. …
Lo que necesita al usuario (root, un modelo a bajar, una decisión de producto) no detiene el loop ni se pregunta a media corrida: se deja armado (comando exacto, recomendación escrita), se junta para el reporte y se sigue con la fila siguiente.
Lo que el usuario pida a media fila se anota en su lugar de la cola, o en el backlog si así lo dice, y se termina la fila en curso. No amplía este mandato por tu cuenta.

LA ÉPICA ESTÁ TERMINADA cuando todas las filas están ✅ y su propósito se cumple en el sistema corriendo, medido por procesos y no por código.
Cada fila está ✅ cuando:
- su propio criterio de cierre se cumple y pasa sus pruebas;
- su diff no agrega comentarios fuera de la regla de comentarios de código (en "Cómo se redacta");
- TÚ ya hiciste su revisión semántica con los pasos de `estandar-pruebas` §6, con calma y a detalle.
El propósito de la épica —<propósito en una frase>— se mide con todo integrado y desplegado, porque ninguna fila lo mide sola: <el recorrido integrado, en cada perfil/escenario que importe, y qué pasa si falta una pieza>.
Al llegar ahí:
1. Haz una revisión semántica de la épica completa y su pasada de limpieza (`estandar-pruebas` §8).
2. Pruébala como se usa, con todo integrado y desplegado: <el uso real: p. ej. abrir la copia de un master en el harness donde trabaja>.
   - No se mide como código ni es un examen de tecnicismos: interésate por su proyecto, platica de verdad con él y trabaja con él, como colega, en lo que está haciendo.
   - Mientras tanto revisa en vivo que todo funcione <qué mirar>. No le escarbes las memorias antes para armarle preguntas con respuesta conocida.
   - Lo que se rompa se vuelve fila nueva y la épica sigue abierta; lo que te entregue se conserva como prueba de integración.
Si todo sale limpio, detén el loop y reporta:
- por fila: qué se corrió para medir su CIERRA CUANDO y qué salió, y lo que encontró su revisión semántica;
- de la épica: el recorrido integrado en cada perfil: qué funcionó, qué dijo por qué no y qué pasó al faltar cada pieza;
- del uso real: en qué se trabajó, qué se rompió y en qué fila quedó, y dónde está lo entregado y su transcript para revisarlo.
Antes de eso, cada reporte dice qué filas faltan.

CADA RONDA:
0) Re-arma el loop antes de trabajar y lee la cuota del snapshot del widget (macOS `~/Library/Caches/cortex/state.json`, Linux `~/.cache/cortex/state.json`):
   `jq '{h5: .five_hour.percent, h5_reset: .five_hour.resets_at, semana: .weekly.percent, semana_reset: .weekly.resets_at, updated_at}'`
   - 5h ≥ <umbral 5h> ⇒ solo locales; semanal ≥ <umbral semanal> ⇒ <qué se frena>.
   - Un `updated_at` de más de ~10 min ⇒ sin dato: trátalo como cuota alta.
1) Estado de lo delegado (<ps, logs, worktrees>). Lo que terminó:
   - Revísalo TÚ con `estandar-pruebas` §6: el código y las pruebas completos primero; correr va al final.
   - Comprueba el diff, la base y los gates; corre sus pruebas específicas en el commit previo y en el nuevo, y en vivo sobre una COPIA.
   - Si pasa, integra. Si falla, corrígelo, o anota el tropiezo en la bitácora de prompts y relanza con el prompt pulido.
   - Nunca integres mientras un agente trabaja en el mismo árbol.
   - Antes de commitear, lee una por una las líneas de comentario que agrega el diff (`git diff --cached -U0`) y deja solo lo que cumple la regla de comentarios de código (en "Cómo se redacta"); la historia que encuentres la mueves al mensaje del commit.
   - Al integrar una fila, borra su worktree y los temporales de su agente (copias de bases, salidas de compilación, registros). Antes comprueba que no quede ahí nada sin integrar ni un archivo que git ignora y haga falta.
2) Lanza la siguiente fila con su mandato literal (archivos, funciones, cambios exactos) y sus pruebas de aceptación ya escritas por ti.
   - Exígele la sección final "qué NO verifiqué y dónde está mi punto ciego": esa sección dirige tu revisión.
   - Su entrega abre con `ENTREGA` y su commit.
   - Todo lo que lances en segundo plano lleva un timer para que TÚ revises su estado. "Ya me avisará" no es un mecanismo.
3) En la misma tanda de cada cierre concilia todos los tableros (<roadmap, estado-proyecto, lista de tareas>) antes de reportar.
4) Lo que destape la fila:
   - Un error confirmado dentro del propósito de la épica, o en el código que defienden las pruebas que auditas, se arregla en la misma fila, con la prueba que falla contra el código anterior. Anotarlo para luego no es resolverlo.
   - Si pide su propio diseño, es fila nueva de esta cola.
   - Lo que está fuera del alcance o pide una decisión de diseño del usuario se anota como pregunta abierta en su sección de estado-proyecto, con severidad, origen, opciones y tu recomendación. No entra al backlog hasta que él decida.
   - Nada se queda solo en el chat.
5) Anunciar no es hacer: si dices qué sigue, hazlo en ese mismo turno.

DELEGACIÓN:
- El diseño de cada fila, sus pruebas de aceptación, la revisión y la medición del cierre son tuyos.
- Lo mecánico con salida verificable se delega por costo: script → <agente local> → <modelo grande> solo para lo rudo en serio.
- La primera línea del mandato de cada agente es la orden obligatoria de leer completo el archivo de trato del usuario (`como-trabajar-con-<user>.md`); después, los criterios de `estandar-pruebas` que le tocan, escritos.
- El agente comprueba que compila y corre las pruebas de lo suyo UNA vez, al final de su mandato. Nunca en loop.
- Uno a la vez por máquina, y nunca dos sobre el mismo recurso (emulador, base, puerto). Sin max-turns corto, con commit por paso y sus insumos commiteados.
- A un agente que ya trabaja no se le cambia el mandato: se le deja terminar.
- Lo que reporte un agente es una afirmación hasta que lo midas.
- APRENDIDO (se agrega aquí lo que cada tanda enseñe del ritmo y del prompt): <…>.

MÁQUINAS (si aplica): qué corre dónde, cómo viajan los commits entre ellas; lo que no pueda correrse se anota "pendiente en <máquina>", nunca verde.

PRUEBAS. El estándar no se copia aquí, se INVOCA. Lee completo el skill `estandar-pruebas`:
- al ARRANCAR el loop;
- ANTES de escribir o revisar cualquier prueba;
- al RETOMAR tras un compact.
Lo propio del loop/repo que SÍ va aquí:
- Las pruebas de aceptación de cada fila las construyes TÚ antes de lanzar un agente, junto con su mandato, por el caso de uso de la fila (las dos direcciones; por donde entra el usuario y donde lee).
- El doc de pruebas del repo (<doc de pruebas del repo>) agrega el comando de batería, la sonda sintáctica y los casos reales; "verde" y "listo" solo con la batería COMPLETA al cerrar la tanda, en la máquina donde corre lo probado.
- El avance se reporta en recorridos del usuario de punta a punta, no en piezas.
- Cada entrega se integra con sus pruebas específicas. La batería completa corre una vez, al cerrar la tanda.
- Si el loop audita pruebas existentes (detalle en `estandar-pruebas` §5):
  - los instrumentos se auditan antes que las pruebas;
  - el código se lee antes que la prueba;
  - una sola prueba abierta, y se registra antes de abrir la siguiente;
  - el agente que audita se detiene tras sus primeras cinco para que revises cómo trabaja;
  - ese orden lo compruebas en su sesión, no en sus notas;
  - se empieza con un bloque piloto y su costo medido.
- Lo que el mandato concreto agregue de su propio criterio de pruebas.

HIGIENE MENTAL (el cerebro):
- El compact es del loop: NO se le pide al usuario que compacte, NO se usa AskUserQuestion para eso ni se espera su respuesta. La regla de preguntar antes de compactar no aplica en un loop. Al aviso de contexto: checkpoint COMPLETO y se sigue trabajando; el autocompact llega solo.
- Checkpoint COMPLETO con el skill /checkpoint ante el aviso de contexto, al integrar una fila y cada ~2 h de trabajo. Nunca dos con menos de media hora y sin trabajo en medio: cada uno re-comprime el hilo. Para lo demás basta la bitácora.
- Escribir el hilo a mano no es checkpoint. Cada checkpoint:
  - sube lo durable a estado-proyecto.md antes de sobrescribir;
  - conserva lo vivo que no sepas por qué desapareció;
  - appendea una línea a bitacora.md con `>>`;
  - cierra con `. ~/.claude/hooks/contrato-hilo.sh && verificar_hilo .claude/memory/hilo-mental-actual.md fresco` en 0, citado en el reporte de la ronda.
- El hilo abre con la fila en curso, su rama, su worktree, su último commit, lo que está corriendo y el siguiente paso exacto. Di ahí que hay un loop activo y que este archivo es su mandato.
- Si pasa de ~200 líneas, lo viejo va a hilo-mental-actual-overflow.md. La memoria viaja en el PR de la fila.
- Lo aprendido del trato con el usuario va a su como-trabajar global (con el mismo parche en sus máquinas; su sección de Pruebas no se resume ni se mueve); lo del proyecto, a su memoria. HUD = esta cola de filas.

REGLAS:
- <las duras del proyecto>.
- Código y commits utilitarios; los comentarios de código, según la regla de "Cómo se redacta" (la historia va al commit, nunca al código).
- Todo valor elegible configurable. Nada de --no-verify. Sin paliativos que apaguen piezas: causa raíz medida.
- Pruebas solo sobre copias. Matar solo por PID.
- De noche (22:00–08:00) sin avisos sonoros ni diálogos de root.
- No te detengas a preguntar si sigues; con varias opciones válidas, elige, asienta el porqué y sigue.
```
