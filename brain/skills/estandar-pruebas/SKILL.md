---
name: estandar-pruebas
description: El estándar único de pruebas de todos los proyectos — la regla (una prueba defiende un caso de uso: entra por donde entra el usuario con su identidad real y lee donde él lee), un ejemplo trabajado, las firmas de rechazo, cómo se escribe una prueba nueva, cómo se revisa una existente, y cómo se revisa una entrega propia o de un agente. Úsalo al escribir o revisar cualquier prueba, cuando el usuario encuentra un bug, y al redactar las pruebas de aceptación de un mandato. La revisión semántica de cada ítem y la pasada de limpieza del cierre viven en cerrar-slice.
---

# Estándar de pruebas

La pregunta que gobierna todo: **¿el código hace lo que DEBE hacer, y se niega a hacer lo que NO debe?**
No «¿corre sin tronar?». Un verde que no significa nada es peor que no tener prueba: da confianza falsa.
La cobertura es un dato, nunca una meta: una prueba que sube la cobertura sin defender un caso de uso se retira.

## 1 · La regla
Una prueba defiende un caso de uso: **quién hace qué y qué obtiene**, en una línea. Si no cabe, todavía no sabes qué probar.
1. **Entra por donde entra el usuario** (la petición, el clic, la tecla, el archivo, el job programado) **con su identidad y sus permisos reales**, no con un administrador ni un superusuario.
2. **Lee donde él lee**: la respuesta, la pantalla ya cargada, el archivo descargado, la fila guardada. No el estado interno ni «el mock recibió».
3. **Las dos direcciones**: lo que debe pasar pasa y lo que debe negarse se niega, medido por **el efecto concreto que no debía ocurrir**, no por «algo cambió»: un hash o un diff se mueve con cualquier perturbación, incluida la de la propia prueba.
4. **Cada sustituto cumple el contrato real** del servicio que sustituye: si el real pregunta por permisos, el fake pregunta por permisos; si el real tarda o falla, el fake puede tardar o fallar. Un fake que contesta lo que sea esconde justo los bugs de la unión.
5. **Puede fallar y falla contra el código viejo**: existe un estado del mundo en el que da rojo, Y revertido el cambio (o contra un mutante de la parte que el cambio toca, si no debe alterar el comportamiento —optimización, refactor—) la prueba falla, corrida y con la salida citada. Es **necesario, no suficiente**: casi cualquier aserto escrito junto con el cambio lo pasa; sin caso de uso (los puntos de arriba), se retira.

**Un bug que encuentra el usuario son dos fallas: la del código y la de las pruebas que lo dejaron pasar.** Antes de arreglarlo, contesta: ¿qué prueba en verde debió cacharlo y por qué no lo vio? «No había prueba» no es respuesta; di qué clase de cosa no mira ninguna. Luego busca esa misma clase en todo lo demás, porque el bug es una muestra, no el caso.

**Probar la pieza no prueba que el producto la use.** Por cada pieza revisa la unión: ¿**quién** la llama y **cuándo** (y si el dato cambia sin que el usuario toque nada)? ¿**Con qué** la llama, le llega todo lo que acepta? ¿**Quién se entera** del resultado, llega hasta donde el usuario lo ve? El ítem se cierra con una prueba que entra por donde entra el usuario y lee donde él lee.

## 2 · Un ejemplo trabajado (caso real, MRP)
Caso de uso: «un empleado con solo el permiso de *Mis checadas* ve sus checadas con su nombre, CURP y puesto de NOI».
- **Prueba mala** (pasaba en verde con el bug adentro): usuario de prueba con **todos** los permisos; el cliente de NOI sustituido por un fake que devuelve el empleado **sin mirar quién pregunta**. Verde. En producción el MRP reenvía el token del empleado a noiWebapi, noiWebapi le pregunta al MRP si ese token puede leer NOI, el MRP exige un permiso de RRHH que el empleado no tiene → **403** y la pantalla dice «No se pudo consultar NOI».
- **Prueba buena**: usuario con **SOLO** ese permiso; el noiWebapi de prueba **cumple su contrato**: con la cabecera `Authorization` que recibe llama a la autorización REAL del MRP en el mismo host de pruebas y responde 403 o datos según conteste. Dirección 1: el empleado ve sus días con los datos de NOI. Dirección 2: ese mismo token, directo contra la autorización de NOI, recibe 403 (frena el arreglo equivocado de abrirle NOI completo a todos). Rojo contra el código de ese día, con la salida citada.

Las dos reglas que lo habrían cachado: el sustituto **cumple el contrato real** (§1.4) y la prueba corre con la **identidad y los permisos reales** de quien la usa (§1.1).

## 3 · Firmas de rechazo
La pregunta base: imagina el cambio de código que haría fallar la prueba. **¿Alguien lo notaría porque algo que necesita deja de funcionar** (no porque se ve distinto)? Si solo falla cuando alguien edita a propósito un texto, un nombre o un detalle interno, es plomería y sale. Lo que solo **se ve distinto** en pantalla se revisa **mirando la pantalla** (QA visual), no con un aserto sobre coordenadas o sobre un valor que decidimos nosotros (R4/R9).
Si una prueba calza con alguna firma, se arregla o se retira. (sistema · API · pantalla.)
- **R1 · No puede fallar.** Compara un valor consigo mismo o con algo derivado de sus entradas; grepea un patrón que siempre está; el oráculo es «el mejor de N candidatos»; una métrica agregada que pasa por construcción. *Sistema:* IoU de máscaras, «no está en negro», «el archivo tiene tamaño». *API:* el test arma el cuerpo esperado con la misma función que el handler. *Pantalla:* «la tabla tiene ≥0 filas».
- **R2 · Mide el andamio, no el efecto.** Que el archivo existe, que la función se llamó, que el mock recibió la llamada, que salió 0, que el log trae cierta línea, que compila, que el módulo vive en tal carpeta; una constante comparada con su propio texto, un método privado por reflexión, una propiedad que solo refleja la configuración que la prueba acaba de poner, la forma del fixture, el comportamiento del framework (`Enum.Parse`, `ToString`) y el valor que devuelve el propio fake. *API:* «el endpoint se llamó» / «el servicio recibió la petición» sin mirar la respuesta. *Pantalla:* «se llamó al método de render» en vez de leer lo renderizado.
- **R3 · El escenario no se montó.** El setup falló en silencio (la entrada nunca llegó, el estado no cargó, el servicio no respondió, el bucle no corrió) y el aserto prueba el caso vacío. *API:* el seed falló y el GET devuelve `[]`, que es justo lo que la prueba esperaba. *Pantalla:* se asevera antes de que el componente cargue sus datos (la lista aún vacía).
- **R4 · Mide el objeto equivocado.** El número es real pero no es del sujeto: el proceso de la prueba en vez del medido; un **modelo en vez de la pantalla**; un oráculo que recalcula con la misma fórmula que el código; **un oráculo que no observa lo que el cambio toca** (un hash o un diff que no cubre la parte modificada). *API:* se mide el status 200 cuando el bug está en el cuerpo. *Pantalla:* se asevera la coordenada del widget en el modelo de la interfaz, no lo que se ve.
- **R5 · El esperado quedó viejo o inventado.** Igualdad exacta contra un mensaje o un default que evoluciona a propósito; un fixture escrito a mano con valores que la herramienta real nunca produce. *API:* el JSON esperado tecleado a mano en vez de capturado del servicio real. *Pantalla:* el texto exacto de un aviso que cambia de redacción.
- **R6 · El verde depende del entorno.** Pasa porque aquí hay un servicio vivo, un modelo cargado, una ruta o una sesión ssh. Lo que no se puede correr dice **SKIP**, nunca OK. *API:* pega al servicio real de staging. *Pantalla:* necesita un navegador con sesión abierta.
- **R7 · Media prueba.** Solo una dirección: rechaza lo inválido pero no comprueba que acepta lo válido, o al revés. *API:* prueba el 400 del input inválido pero no el 200 del válido. *Pantalla:* comprueba que el aviso aparece con datos malos, no que desaparece con buenos.
- **R8 · Repetida.** Ejercita lo mismo que otra (un segundo corredor de la batería, el mismo caso con el mismo insumo). Cuesta tiempo y finge cobertura.
  - **Casos de una teoría que caen en la misma rama del código.** `""` junto a `null` o `"   "` cuando el código hace `IsNullOrWhiteSpace`; `12x`, `x12`, `-5` cuando la regla es «solo dígitos». Cada caso se queda solo si llega a una regla que ningún otro valor ejercita. Los elementos de un conjunto (cada carácter prohibido, cada lista con su punto de llamada) sí cuentan como reglas distintas.
  - **La misma regla probada en varias capas.** Se prueba completa en la clase de la función que la implementa; en las otras capas basta un caso que confirme el cableado. Lo que solo vivía en la otra capa se muda a la casa de la regla antes de quitarlo.
  - **Una prueba subsumida por otra del mismo escenario.** Tres «no hay X, Y, Z» cuando otra asevera que hay exactamente uno; una prueba con un usuario que repite la de dos.
- **R9 · Fija una decisión de diseño propia.** Asevera cómo quedó algo que decidimos nosotros: el orden de los renglones de una lista, dónde se ancla un panel, qué texto lleva un botón nuevo, en qué píxel cae un widget. Si la decisión cambia, ningún caso de uso se rompe: cambió la decisión. Se cierra con la **QA visual del usuario, sin prueba**. No aplica a lo que se copia de una referencia externa (un original que se porta, un contrato con otro sistema): ahí la prueba es la comparación contra la referencia. *API:* el orden de las claves del JSON que nadie consume por posición. *Pantalla:* «Full Screen» va primero en el menú. **QUÉ se muestra vs CÓMO se ve:** el HTML renderizado (DOM, bUnit) vale para QUÉ se muestra —las filas siguen, el aviso dice tal cosa, el botón aparece—; el CÓMO se ve —posición, píxeles, orden o texto que decidimos nosotros— va a la QA visual del usuario, sin prueba.
- **R10 · La pieza sin su unión.** La prueba llama directo a la función y comprueba su resultado, pero nadie comprueba que el producto la llama: en el momento debido, con los datos reales, y que el resultado llega a donde el usuario lo ve. Vale para la pieza; **no cierra el ítem**. Para cerrarlo hace falta una prueba que entre por donde entra el usuario (la tecla, el clic, la petición, el archivo que sube) y lea por donde él lee. *Sistema:* el cálculo del cursor acierta 600 casos, pero el juego solo lo llama al mover el ratón, no en cada cuadro. *API:* el validador rechaza bien y el endpoint nuevo no lo llama. *Pantalla:* la regla de cálculo tiene 40 pruebas y la pantalla no refresca el total al cambiar la moneda.
- **R11 · El verde con hueco anotado.** El resultado dice «igual» o «pasa» y la nota de al lado dice «salvo X», «sin Y», «falta Z». Con un hueco anotado el estado es **PARCIAL**: se cuenta aparte y el hueco es una fila de trabajo con dueño. Un total de avance nunca suma parciales como hechos. *Sistema:* una tabla de paridad con el tick de la partida en «igual» y la nota «sin pausa». *API:* un endpoint marcado «ok» con la nota «falta paginación». *Pantalla:* «la vista pinta», con la nota «sin el estado de error».

## 4 · Cómo se escribe una prueba nueva
El caso de uso y las cinco reglas de §1 (por dónde entra, dónde lee, las dos direcciones, el sustituto con contrato real, falla contra el viejo) ya mandan; aquí va el resto:
1. **Comprueba que el escenario existe** antes de aseverar sobre él: la entrada llegó, el estado cargó, el servicio respondió, el bucle corrió N veces (el resumen afirma el conteo).
2. **Oráculo exacto y determinista**: la referencia del mismo instante o estado. Si no es determinista, primero se hace determinista y se mide que repetirla dé lo mismo.
3. **Valida el instrumento** con un caso de respuesta conocida antes de creerle: un medidor mal hecho miente igual que el sistema.
4. **Fixtures capturados de la herramienta real** (`systemctl show`, `launchctl print`, la respuesta de la API), no escritos a mano.
5. **El caso que duele**, no el benigno: con dueño vivo y no solo con lock huérfano; con el archivo ajeno presente y no solo con el propio en su sitio.
6. **Lo que monta producción**: si el arranque real no llama al setup, la prueba tampoco lo llama a mano. Y lo que se verifica está **invocado desde el camino real**: un predicado definido que nadie llama no protege nada (definido ≠ cableado).
7. **Esperado derivado**, no transcrito; **nombre honesto** (dice lo que mide); **dependencia declarada** (offline y determinista, o en el carril que levanta lo que necesita).
8. **Las configuraciones que cambian el estado viajan juntas**: guardar y cargar, medir y comparar, con la misma opción; la prueba lo fija.
9. **Regresiones ancladas a un SHA fijo**, nunca a una rama que se mueve.
10. **Una contraprueba por interruptor**: cada cosa que se protege tiene su contraprueba propia, no una que apaga tres.
11. **Sin pruebas de casos extremos**: un mecanismo que solo corre en un evento raro (subir la versión de un esquema, un montaje en `/`) no lleva prueba propia, ni se registra como faltante en una pasada.
12. **Una prueba de unión por recorrido principal**: cada recorrido lleva al menos una prueba contra el producto corriendo. Son pocas y valen más que cientos de piezas. Se eligen por **el caso que cambia SIN que el usuario toque nada** (el que las pruebas de piezas no ven).

## 5 · Cómo se revisa una prueba existente
En orden, con veredicto **por aserto**, lo hace **quien revisa** (no quien la construyó):
1. Córrela **aislada y dentro de la suite**; si difieren, ya hay R4 o R6.
2. Aplica §1 a cada aserto.
3. Busca las firmas de §3. Para R3, comprueba explícitamente que el escenario se montó.
4. Dictamina: **CONSERVAR** · **ARREGLAR** (qué aserto y con qué) · **RETIRAR** (qué deja de cubrirse; si lo que cubría importa, lo que falta es una prueba de caso de uso).
5. Lo que sobrevive queda con su nombre corregido si prometía más de lo que mide.

Las zonas grises entre funcionalidad y plomería las decide quien revisa:
- **Texto generado que consume otro sistema** (sudoers, reglas de rsyslog, un instalador): funcional si asevera una regla (qué se permite y qué no); plomería si asevera formato o presencia.
- **Constante compartida entre dos lugares**: funcional si asevera que ambos coinciden; plomería si compara la constante con su texto.
- **Cableado**: funcional si observa el efecto (no se disparó nada); plomería si solo lee la bandera que lo decide.

## 6 · Cómo se revisa una entrega (propia o de un agente)
Quien revisa es el **master**, no quien construyó. La revisión de cada ítem va escrita **junto al ítem que cierra** (la fila del plan) y el PR la cita.
- **La entrega de quien construyó no es evidencia.** Su reporte, sus «verificado ✓» y sus contrapruebas citadas son afirmaciones: quien revisa lee el diff y las pruebas, corre él mismo cada contraprueba y corrige lo que esté mal. Lo que no se ha revisado no se le entrega al usuario: primero se revisa.
- **Revisar es corregir, no leer y reportar.** Un error confirmado lo arregla quien revisa, con su prueba, antes de entregar; la entrega lo menciona como hecho, no como «hallazgo», «riesgo» ni pregunta.
- **La revisión también es un instrumento y también miente** (una pantalla leída antes de cargar, una suposición sobre una capa que no se leyó, un dato propio mal puesto en el escenario). Una sospecha se confirma en la fuente antes de existir; sin confirmar, no se menciona.
- **El cierre se relata por lo que se revisó, no por el verde**: qué se leyó, qué se corrió y con qué salida, qué se vio en vivo. «Las pruebas pasan» no es un cierre.
- Solo sube al usuario lo que pide una decisión suya, con la recomendación y lo medido; lo que salga **fuera del alcance** va como **pregunta abierta**, no como pendiente.

## 7 · Mecanismo del repo · batería · fallas silenciosas · comentarios
- **Mecanismo del repo.** Cada repo documenta en su propio doc lo suyo: su comando de batería, la sonda sintáctica que corre en su suite (como mínimo R1 «se compara consigo mismo» y R2 «lee el fuente y lo grepea» o «solo verifica la llamada al mock») y sus casos reales. Una sonda sintáctica caza poco: acota el daño nuevo, no sustituye la lectura. Sondas útiles: R11 (un estado «igual/ok/pasa» cuya nota contenga «sin », «salvo», «falta», «pendiente» o «excepto» sale a revisión) y R10 (listar las clases que reciben entrada o dibujan salida y que ninguna prueba instancia ni recorre).
- **Fallas silenciosas: el log como contrato.** Todo lo que el sistema descarta o degrada (filas, texturas, claves inválidas, reintentos, mensajes) deja un contador o un aviso, con un interruptor para provocarlo, y las pruebas de efecto fallan si el contador no está en 0. Así un verde no esconde una degradación.
- **La batería y quien la espera.** Distingue «terminé» de «me morí»: un centinela (`trap EXIT`) que sale distinto de 0 si no llegó al final. Lo que monta algo real corre aislado (sandbox, copia, VM); lo que pueda tocar la máquina real va atrapado. Un vigilante espera la **línea de resultado** o un marcador que solo escribe el final feliz; nunca `pgrep -f` (se encuentra a sí mismo) ni «el proceso terminó» (una ayuda impresa también termina). **Cada entrega se integra con sus pruebas específicas; «verde» y «listo» solo cuentan con la batería COMPLETA al cerrar la tanda, en la máquina donde corre lo probado.**
- **Comentarios en las pruebas.** Sirven para OPERAR la prueba: qué monta el escenario y por qué hace falta, qué contrato verifica, qué perilla la gobierna, dónde está el contrato vigente que replica. No llevan la historia del incidente, números de PR, fechas ni «antes/ahora»: eso va al commit y a la bitácora.

## La revisión semántica de cada ítem y la pasada de limpieza → `cerrar-slice`
Al cerrar un slice o una épica, cada ítem lleva su **revisión semántica** y corre la **pasada de limpieza** (re-verificar lo cerrado · prueba por prueba · revisión semántica del código tocado), con los hallazgos fuera del alcance como **preguntas abiertas**. El detalle vive en el skill `cerrar-slice`.
