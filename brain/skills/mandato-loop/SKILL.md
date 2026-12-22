---
name: mandato-loop
description: El MOLDE con el que cualquier master redacta un mandato de `/loop` — la plantilla versionada del lote/épica. Úsalo cuando vayas a lanzar un `/loop` de épica/lote y necesites escribir su mandato: cómo se redacta (sin trazabilidad, sin «el LISTO lo da el usuario», criterio por fila, nada de colas ajenas) + el bloque `text` completo con todas sus secciones. NO es para `turno-nocturno` (ese es otro skill); esto es la plantilla del mandato en sí.
---

# Plantilla de mandato de loop

Un mandato de loop vive versionado en `docs/loop-<tema>.md` del repo, con la frase «Texto con el que se lanza `/loop <intervalo> …`. Fuente única: si cambia, se cambia aquí y se relanza». Abajo va UN bloque `text` con estas secciones, en este orden. Lo que va entre `<…>` se llena.

## Cómo se redacta
- Sin trazabilidad: ni citas, ni fechas, ni «decidido el…», ni números de PR de referencia. Se releen en cada vuelta y no ayudan. Las citas del usuario sirven para REDACTAR bien cada instrucción, en sus términos; la procedencia vive en la memoria y en el commit.
- Lo mismo vale para los comentarios del código que entregue el loop: la plantilla los acota en PRUEBAS §3.
- Sin «el LISTO lo da <usuario>»: el loop termina cuando el criterio se cumple medido, y lo que pide al usuario es revisar evidencia, no autorizar un cierre.
- Lo que el loop debe hacer se escribe completo, no como puntero («§3 del doc», «según el estándar»): si es criterio, va el criterio.
- Solo el trabajo del plan: nada de colas ajenas (buzón, triage) en un loop de épica; eso es otro loop.

```text
Trabaja en <REPO> (<ruta>; un worktree por fila en .claude/worktrees/<fila> desde origin/<base> con commit marcador; PR a <base> con squash, --delete-branch y Rama:/PR:, citando el grant de <archivo de grants>; tras cada merge sincroniza el folder principal sin perder las memorias sin commitear y verifica el despliegue) y no te detengas hasta <OBJETIVO en una frase, en los términos del usuario>. Tras un compact o un corte, relee completos <hilo-mental-actual.md, estado-proyecto, roadmap, doc de la épica> y este mandato; con el contexto vivo no hace falta releerlos en cada ronda, no re-investigues lo que ya está ahí. El estado de un tablero se obtiene leyéndolo completo.

PUNTO DE PARTIDA (<commit>): <cuántas filas; cuáles cerradas, cuáles verificadas sin cerrar, cuáles abiertas>. Se actualiza en cada relanzamiento.

FILAS (en este orden). Antes de tocar una, lee su detalle y escribe su caso de uso: qué hace el usuario y qué debe obtener. Cada fila tiene su CIERRA CUANDO, medido corriendo; el piso de todas es su prueba en rojo contra <base>, la contraprueba, <gates del repo> verdes, la revisión semántica (PRUEBAS §8) y su celda del roadmap en ✅.
1. <rebanada> #<fila> — <qué cambia: archivos, funciones, contrato>.
   CIERRA CUANDO: <lo que el usuario hace y obtiene, medido en el sistema corriendo; las dos direcciones: acepta lo válido y dice por qué no a lo inválido>.
2. …
Lo que necesita al usuario (root, un modelo a bajar, una decisión de producto) no detiene el loop ni se pregunta a media corrida: se deja armado (comando exacto, recomendación escrita), se junta para el reporte y se sigue con la fila siguiente.

LA ÉPICA ESTÁ TERMINADA cuando todas las filas están ✅ y su propósito se cumple en el sistema corriendo, medido por procesos y no por código. Cada fila está ✅ cuando su propio criterio de cierre se cumple, pasa sus pruebas, su diff no agrega comentarios fuera de PRUEBAS §3, y TÚ ya realizaste la revisión semántica con los criterios de PRUEBAS §8, con calma y a detalle. El propósito de la épica —<propósito en una frase>— se mide con todo integrado y desplegado, porque ninguna fila lo mide sola: <el recorrido integrado, en cada perfil/escenario que importe, y qué pasa si falta una pieza>.
Al llegar ahí, haz una revisión semántica de la épica completa y luego pruébala como se usa: con todo lo integrado y desplegado, <el uso real: p. ej. abrir la copia de un master en el harness donde trabaja>. No se mide como código ni es un examen de tecnicismos: interésate por su proyecto y platica de verdad con él; trabaja con él, como colega, en lo que está haciendo, y mientras tanto revisa en vivo que todo funcione <qué mirar>. No le escarbes las memorias antes para armarle preguntas con respuesta conocida. Lo que se rompa se vuelve fila nueva y la épica sigue abierta; lo que te entregue se conserva como prueba de integración.
Si todo sale limpio, detén el loop y reporta:
- por fila: qué se corrió para medir su CIERRA CUANDO y qué salió, y lo que encontró su revisión semántica;
- de la épica: el recorrido integrado en cada perfil: qué funcionó, qué dijo por qué no y qué pasó al faltar cada pieza;
- del uso real: en qué se trabajó, qué se rompió y en qué fila quedó, y dónde está lo entregado y su transcript para revisarlo.
Antes de eso, cada reporte dice qué filas faltan.

CADA RONDA:
0) Re-arma el loop antes de trabajar y lee la cuota del snapshot del widget (macOS `~/Library/Caches/cortex/state.json`, Linux `~/.cache/cortex/state.json`): `jq '{h5: .five_hour.percent, h5_reset: .five_hour.resets_at, semana: .weekly.percent, semana_reset: .weekly.resets_at, updated_at}'`. 5h ≥ <umbral 5h> ⇒ solo locales; semanal ≥ <umbral semanal> ⇒ <qué se frena>; un `updated_at` de más de ~10 min ⇒ sin dato: trátalo como cuota alta.
1) Estado de lo delegado (<ps, logs, worktrees>). Lo que terminó: revísalo TÚ (diff, base, gates, el contraste de la misma prueba en el commit previo y el nuevo, corrida en vivo sobre una COPIA); si pasa, integra; si falla, corrígelo o anota el tropiezo en la bitácora de prompts y relanza con el prompt pulido. Nunca integres mientras un agente trabaja en el mismo árbol. Antes de commitear, lee una por una las líneas de comentario que agrega el diff (`git diff --cached -U0`) y deja solo lo que cumple §4; la historia que encuentres la mueves al mensaje del commit.
2) Lanza la siguiente fila con su mandato literal (archivos, funciones, cambios exactos) y sus pruebas de aceptación ya escritas por ti; exígele la sección final «qué NO verifiqué y dónde está mi punto ciego»: esa sección dirige tu revisión.
3) En la misma tanda de cada cierre concilia todos los tableros (<roadmap, estado-proyecto, lista de tareas>) antes de reportar.
4) Lo que destape la fila: si es un error confirmado DENTRO del propósito de la épica, se arregla en la misma fila; si pide su propio diseño, es fila nueva de esta cola. Lo que está FUERA del alcance o pide una decisión del usuario se anota como pregunta abierta en su sección de estado-proyecto, con severidad y origen, y NO entra al backlog hasta que él decida. Nada se queda solo en el chat.

DELEGACIÓN: el diseño de cada fila, sus pruebas de aceptación, la revisión y la medición del cierre son tuyos. Lo mecánico con salida verificable se delega por costo: script → <agente local> → <modelo grande> solo para lo rudo en serio. Uno a la vez por máquina, sin max-turns corto, con commit por paso y sus insumos commiteados. Lo que reporte un agente es una afirmación hasta que lo midas. APRENDIDO (se agrega aquí lo que cada tanda enseñe del ritmo y del prompt): <…>.

MÁQUINAS (si aplica): qué corre dónde, cómo viajan los commits entre ellas; lo que no pueda correrse se anota «pendiente en <máquina>», nunca verde.

PRUEBAS (el detalle vive en el skill `estandar-pruebas`; el repo agrega su mecanismo y sus casos en <doc de pruebas del repo>; la pasada de limpieza y la revisión semántica de cada ítem, en `cerrar-slice`). La pregunta que gobierna todo: ¿el código hace lo que DEBE hacer y se niega a hacer lo que NO debe? No «¿corre sin tronar?». Un verde que no significa nada es peor que no tener prueba, y la cobertura no es meta. Las de aceptación las construyes tú antes de lanzar un agente, junto con su mandato.
- §1 Una prueba defiende un caso de uso: quién hace qué y qué obtiene, en una línea. Si no cabe, todavía no sabes qué probar.
  · Entra por donde entra el usuario (el comando, el clic, la petición, el archivo, el job) con su identidad, su configuración y sus permisos reales, y con el armado de producción, nunca uno que no existe.
  · Lee donde él lee: la respuesta, la pantalla ya cargada, el archivo, la fila guardada, el código de salida. No el estado interno ni «el mock recibió».
  · Las dos direcciones, y el negativo medido por el efecto concreto que no debía ocurrir.
  · Cada sustituto cumple el contrato real de lo que sustituye: si el real pide llave, tarda, se corta o falla, el falso también puede. Uno que contesta lo que sea esconde justo los bugs de la unión.
  · Falla contra el código viejo, revertido y corrido, con la salida citada; si el cambio no debe alterar el comportamiento, contra un mutante de la parte tocada. Es necesario, no suficiente: casi cualquier aserto escrito junto con el cambio lo pasa. Sin caso de uso, se retira.
- §2 Firmas de rechazo; la que calce se arregla o se retira. Antes de todas: ¿alguien lo notaría porque algo que necesita deja de funcionar, no porque se ve distinto? R1 no puede fallar · R2 mide el andamio (existe, se llamó, salió 0, el log trae X) · R3 el escenario no se montó · R4 mide el objeto equivocado, o su oráculo no mira lo que el cambio toca · R5 el esperado quedó viejo o se inventó · R6 depende del entorno: lo que no se puede correr dice SKIP, nunca OK · R7 una sola dirección · R8 repetida: misma rama del código, misma regla completa en varias capas, o contenida en otra · R9 fija una decisión de diseño propia (un orden, un texto, una posición): eso se mira (QA visual), no se asevera; lo copiado de una referencia externa sí se compara contra ella · R10 la pieza sin su unión: nadie comprueba que el producto la llama, con datos reales, y que el resultado llega a donde se ve · R11 verde con hueco anotado: «pasa, salvo X» es PARCIAL, se cuenta aparte y el hueco tiene dueño.
- §3 Comentarios, en pruebas y en código: sirven para operar lo que está ahí. Qué monta o qué hace, su contrato y qué pasa al fallar, la perilla que lo gobierna, y el porqué no obvio en una o dos líneas apuntando a lo que lo frena. Sin historia, nombres, citas, fechas, números de fila o PR, ni «antes/ahora»: eso va al commit y a la bitácora. Un comentario de más de tres líneas se parte o se va al doc.
- §4 La unión, para cada pieza: ¿quién la llama y cuándo, y si el dato cambia sin que nadie toque nada? ¿Con qué la llama, le llega todo lo que acepta o alguien filtra antes? ¿Quién se entera del resultado, llega a todo lo que lo muestra o lo guarda? ¿Qué rama no se ejercitó? Cada recorrido principal lleva al menos una prueba contra el producto corriendo, elegida por lo que cambia sin que el usuario toque nada.
- §5 Al escribirla: comprueba que el escenario existe antes de aseverar sobre él; oráculo exacto y determinista; instrumento validado con una respuesta conocida; insumos capturados de la herramienta real; el caso que duele, no el benigno; esperado derivado y nombre honesto; regresiones ancladas a un SHA fijo; una contraprueba por interruptor. Sin pruebas de eventos raros de la vida del sistema ni respuestas que se adivinen desde la pregunta.
- §6 Cuando aparece un bug, tuyo o del usuario, son dos fallas: la del código y la de las pruebas. Antes de arreglarlo, escribe qué prueba en verde debió cacharlo y qué clase de cosa no mira ninguna; luego busca esa clase en todo lo demás. El bug es una muestra.
- §7 Fallas silenciosas: lo que se descarta o degrada deja un contador o aviso, con un interruptor para provocarlo, y las pruebas de efecto fallan si no está en 0.
- §8 Revisión semántica de CADA fila, tuya (no de quien construyó), escrita en su detalle y citada en el PR. Un verde no cierra una fila; esto sí.
  · Vuelve al porqué: ¿ese problema ya no podría repetirse? Úsalo en vivo sobre una copia como lo usaría quien lo pidió; si para entender la salida hay que excavar, no está resuelto aunque pase.
  · Lee la respuesta COMPLETA del agente y el registro de lo que hizo, no el veredicto de la prueba, y contrasta lo que afirma con lo que de verdad corrió: que abriera una página no significa que la leyó.
  · Formas de fallar que la prueba no fija: ¿se recupera?, ¿castiga de más?, ¿la variante parecida en palabras pero no en sentido? Cada una es un caso nuevo.
  · Corre los recorridos vecinos y compara con antes.
  · Diseño contra la arquitectura: capa correcta, sin segundo mecanismo para lo mismo, errores claros, valores configurables.
  · Revisar es corregir: un error confirmado dentro del alcance lo arreglas tú, con su prueba, en la misma fila. La revisión también miente: una sospecha se confirma en la fuente antes de mencionarla.
  · El cierre se relata por lo que leíste, corriste y viste, no por el verde. Si hay que matizar, todavía no está.
- §9 Al revisar una prueba existente: sola y dentro de la suite; §1 y §2 por aserto; conservar, arreglar o retirar, y nombre corregido si promete más de lo que mide.
- §10 La pasada de limpieza corre en `cerrar-slice` (en cada cierre de slice sobre lo que toca y al cerrar la épica sobre toda ella): re-verificar lo cerrado · prueba por prueba con §9 · releer el código tocado buscando lo que ninguna prueba fija. Lo de dentro del alcance se resuelve antes del merge; lo de fuera es pregunta abierta.
- El avance de una épica se reporta en recorridos del usuario que funcionan de punta a punta, no en piezas. «Verde» y «listo» solo con la batería COMPLETA al cerrar la tanda, en la máquina donde corre lo probado.

HIGIENE MENTAL (el cerebro):
- El compact es del loop: en este loop NO se le pide al usuario que compacte, NO se usa AskUserQuestion para eso ni se espera su respuesta (la regla de como-trabajar de preguntar antes de compactar no aplica en un loop, que se detendría a esperar en cada ciclo de contexto). Al aviso de contexto: checkpoint COMPLETO y se sigue trabajando; el autocompact llega solo.
- Checkpoint COMPLETO con el skill /checkpoint ante el aviso de contexto, al integrar una fila y cada ~2 h de trabajo; nunca dos con menos de media hora y sin trabajo en medio (cada uno re-comprime el hilo). Para lo demás basta la bitácora. Escribir el hilo a mano no es checkpoint. Cada uno sube lo durable a estado-proyecto.md antes de sobrescribir, conserva lo vivo que no sepas por qué desapareció, appendea una línea a bitacora.md con `>>`, y cierra con `. ~/.claude/hooks/contrato-hilo.sh && verificar_hilo .claude/memory/hilo-mental-actual.md fresco` en 0, citado en el reporte de la ronda.
- El hilo abre con la fila en curso, su rama, su worktree, su último commit, lo que está corriendo y el siguiente paso exacto; di ahí que hay un loop activo y que este archivo es su mandato. Si pasa de ~200 líneas, lo viejo va a hilo-mental-actual-overflow.md. La memoria viaja en el PR de la fila.
- Lo aprendido del trato con el usuario va a su como-trabajar global (con el mismo parche en sus máquinas; su sección de Pruebas no se resume ni se mueve); lo del proyecto, a su memoria. HUD = esta cola de filas.

REGLAS: <las duras del proyecto>. Código y commits utilitarios; los comentarios, según PRUEBAS §3 (la historia va al commit, nunca al código). Todo valor elegible configurable. Nada de --no-verify. Sin paliativos que apaguen piezas: causa raíz medida. Pruebas solo sobre copias. Matar solo por PID. De noche (22:00–08:00) sin avisos sonoros ni diálogos de root. No te detengas a preguntar si sigues; con varias opciones válidas, elige, asienta el porqué y sigue.
```
