---
name: estandar-pruebas
description: El estándar único de pruebas de todos los proyectos — la regla (una prueba defiende un caso de uso), las firmas de rechazo, cómo se escribe una prueba, cómo se auditan una por una, la revisión semántica de cada ítem o entrega y la pasada de limpieza. Úsalo al escribir, auditar o revisar cualquier prueba, al recibir una entrega propia, de un agente o de otro master, cuando el usuario encuentra un bug, al redactar las pruebas de aceptación de un mandato y al cerrar un slice o una épica.
---

# 🧪 Estándar de pruebas

**Lee este skill COMPLETO, con `Read`, antes de escribir, auditar o revisar. De memoria no cuenta.**

La pregunta que gobierna todo: **¿el código hace lo que DEBE hacer, y se niega a hacer lo que NO debe?**
Un verde que no significa nada es peor que no tener prueba: da confianza falsa. La cobertura es un dato, nunca
una meta.

| Vas a…                                  | Sigue                     |
| --------------------------------------- | ------------------------- |
| Escribir una prueba                     | §1 y §4                   |
| Auditar pruebas que ya existen          | §5                        |
| Revisar una entrega o cerrar un ítem    | §6, la revisión semántica |
| Arreglar un bug que encontró el usuario | §2                        |
| Cerrar un slice, una épica o un release | §8, la pasada de limpieza |

---

## 📐 1 · La regla
Una prueba defiende un **caso de uso: quién hace qué y qué obtiene**, en una línea. Si no cabe, todavía no sabes
qué probar.

- **Q1 · Entra por donde entra el usuario,** con su identidad y sus permisos reales, no con un administrador.

- **Q2 · Lee donde él lee:** la respuesta, la pantalla ya cargada, el archivo, la fila guardada.

- **Q3 · Las dos direcciones:** lo que debe pasar pasa y lo que debe negarse se niega, medido por el efecto
  concreto que no debía ocurrir, no por "algo cambió".

- **Q4 · Cada sustituto cumple el contrato real:** si el servicio real pregunta permisos, tarda o falla, el
  falso también.

- **Q5 · Puede fallar, y falla contra el código anterior.** Revertido y corrido, no supuesto, y se cita la
  salida. Si el cambio no altera el comportamiento, falla contra una alteración de lo que se tocó.

**De dónde sale el caso de uso: de una persona, no del código.**
1. Describe a una persona concreta: qué sabe, qué no, con qué equipo llega.
2. Escribe su recorrido completo, paso a paso, y marca dónde se atora. Son suposiciones hasta que lo mires.
3. Descártalo con el dueño del proceso, un paso a la vez: fuera de nuestro alcance, restricción que se respeta,
   procede, o tan raro que no se diseña para él.
4. De lo que quede salen las pruebas, como historias: "un trabajador sin cuenta abre la liga de su correo, ve su
   semana y pide aclarar un día".

**Si el proyecto no tiene usuarios con permisos** (un juego que copia a un original, una biblioteca, un
instalador), antes de usar este estándar su doc de pruebas escribe:

1. **Quién define lo correcto:** un usuario con su rol, un original, una especificación u otro sistema.

2. **Q1–Q5 en esos términos.** Donde difieran, manda ese doc; los números no cambian.

Ejemplo, un juego que se compara con su original:
- *Q1* entra por donde entra el juego (un clic, una tecla, un archivo, el paso del tiempo), en una situación que
  se da jugando.
- *Q2* mira lo que le importa al jugador; un dato interno solo cuenta comparado con ese mismo dato en el
  original.
- *Q3* prueba lo que hace y lo que se niega a hacer, por su efecto.
- *Q4* lo que sustituye al original se comporta como él: azar, disco, pantalla.
- *Q5* se pone roja cuando el juego se aparta del original.

---

## 🐞 2 · Cuando el usuario encuentra un bug
Son **dos fallas: la del código y la de las pruebas que lo dejaron pasar.** Antes de arreglarlo:
1. ¿Qué prueba en verde debió cacharlo y por qué no lo vio? "No había prueba" no es respuesta: di qué clase de
   cosa no mira ninguna.
2. Busca esa misma clase de falla en todo lo demás. El bug es una muestra, no el caso.

**Ejemplo.** "Un empleado con solo el permiso de Mis checadas ve sus checadas."
- *La prueba que lo dejó pasar:* usuario con todos los permisos y un NOI falso que contesta sin mirar quién
  pregunta. En producción, 403.
- *La que lo cacha:* usuario con solo ese permiso y un NOI falso que sí pregunta por la autorización real. Ve lo
  suyo, y ese mismo usuario recibe 403 en lo que no le toca.

---

## 🚫 3 · Firmas de rechazo
Imagina el cambio de código que haría fallar la prueba. **¿Alguien notaría que algo que necesita dejó de
funcionar?** Si no, es plomería. Si calza con una firma, se arregla o se retira.

- **R1 · No puede fallar.** Se compara consigo misma, busca un texto que siempre está, acepta "el mejor de N",
  su respuesta se adivina desde la pregunta, o pasa por construcción ("el archivo tiene tamaño").

- **R2 · Mide el andamio.** Que existe, que se llamó, que salió 0, que compila; una constante contra su propio
  texto.
  - También: un método privado por reflexión, la opción que la propia prueba puso, la forma de los datos de
    prueba, el framework, o lo que devuelve el propio falso.

- **R3 · El escenario no se montó.** La entrada nunca llegó, el servicio no respondió o el bucle no corrió, y
  prueba el caso vacío.

- **R4 · Mide otra cosa.** El proceso de la prueba en vez del medido, un modelo en vez de la pantalla, la misma
  fórmula que el código, o algo que no observa lo que el cambio toca.

- **R5 · El esperado es viejo o inventado.** Texto exacto que evoluciona, o datos a mano que la herramienta real
  no produce.

- **R6 · Depende del entorno.** Un servicio vivo, una ruta, una sesión. Lo que no se puede correr dice SKIP,
  nunca OK.

- **R7 · Media prueba.** Solo una dirección.

- **R8 · Repetida.**
  - Casos que caen en la misma rama: `""` junto a `null` cuando el código hace `IsNullOrWhiteSpace`. Los
    elementos de un conjunto sí cuentan aparte.
  - La misma regla completa en varias capas: completa en su casa; en las demás, un caso que confirme que está
    conectada.
  - Una prueba contenida en otra del mismo escenario.

- **R9 · Fija una decisión de diseño nuestra.** Orden, posición, textos. Eso lo cierra el usuario mirando la
  pantalla, sin prueba.

- **R10 · La pieza sin su unión.** La función acierta, pero nadie comprueba que el producto la llama. No cierra
  el ítem.

- **R11 · Verde con hueco anotado.** "Igual, salvo X" es PARCIAL: se cuenta aparte y el hueco lleva dueño.

**Zonas grises, las decide quien revisa:**

|                                | Funcional                                  | Plomería                       |
| ------------------------------ | ------------------------------------------ | ------------------------------ |
| Texto que consume otro sistema | asevera una regla: qué se permite y qué no | asevera formato o presencia    |
| Constante en dos lugares       | asevera que coinciden                      | la compara con su propio texto |
| Conexión entre piezas          | observa el efecto                          | lee la bandera que lo decide   |

---

## ✍️ 4 · Cómo se escribe una prueba nueva
Además de Q1–Q5:

- **E1 · Comprueba que el escenario existe** antes de aseverar sobre él: la entrada llegó, el estado cargó, el
  bucle corrió N veces.

- **E2 · Oráculo exacto y repetible.** La referencia es del mismo instante. Si no es repetible, primero se hace.

- **E3 · Valida el instrumento** con un caso de respuesta conocida: un medidor mal hecho miente igual que el
  sistema.

- **E4 · Datos capturados de la herramienta real,** y la prueba cita el comando que los regenera. Al auditar se
  corre y se compara byte a byte. Sin comando, o si no salen idénticos, es R5.
  - Si llevan horas o identificadores que cambian siempre, el comando dice cómo se sustituyen y se compara lo ya
    sustituido.

- **E5 · El caso que duele,** no el benigno: con dueño vivo, no solo con candado huérfano.

- **E6 · Monta lo que monta producción,** por la entrada que usa el producto. Lo que producción no llama, la
  prueba tampoco lo llama a mano: definido no es conectado.
  - Si la monta por piezas, su renglón dice por qué. Quien encarga un bloque escribe esa entrada en el mandato.

- **E7 · Esperado derivado, nombre honesto, dependencia declarada.**

- **E8 · Las opciones que cambian el estado viajan juntas:** guardar y cargar, medir y comparar.

- **E9 · Regresiones ancladas a un commit fijo,** nunca a una rama.

- **E10 · Una contraprueba por cada cosa que se protege,** no una que apaga tres.

- **E11 · Sin casos extremos:** lo que solo corre en un evento raro no lleva prueba ni se anota como faltante.

- **E12 · Una prueba de unión por recorrido principal,** contra el producto corriendo. Elige el caso que cambia
  sin que el usuario toque nada.

- **E13 · Perillas.** Cada una se cuestiona contra lo que pidió el diseño.
  - Las que son solo para pruebas no se llaman desde producción, y lo dicen en su encabezado, comentarios y
    documentación.
  - Las que usa producción se configuran todas, al compilar o al ejecutar; ninguna queda fija en el código.
  - Un texto del producto que menciona su valor (ayuda, descripción, aviso) lee el que está vigente en ese
    momento; no lo repite a mano. Un documento no puede leerlo: nombra la perilla y dice que ese es el valor de
    fábrica.

---

## 🔍 5 · Auditar las pruebas, una por una
La auditoría inicial de un repo la hace su master. La continua, sobre trabajo nuevo, la hace quien revisa.

**Antes de la primera prueba, audita los instrumentos** (arneses, capturas, comparadores, dobles compartidos):
- Escribe de cada uno qué imita, qué sustituye y qué apaga.
- Nada de lo apagado esconde una diferencia, o esa diferencia ya se midió.
- Con un caso conocido dice "igual" cuando lo es y "distinto" cuando le cambias algo.

Un arnés que calla en el original lo que le falta al producto hace que todas sus pruebas digan "iguales".

1. **Lee los criterios:** este skill completo, al empezar cada lote y después de cada compactación.

2. **Lee el código ANTES que la prueba** y escribe qué debe hacer. Así no llegas creyendo lo que la prueba
   afirma.

3. **Abre UNA sola prueba y cuestiónala con las listas A, B y C,** en ese orden. Contesta con lo que viste, no
   con un "sí".

4. **Dictamina aserto por aserto y márcala:** conservar, arreglar (cuál y con qué) o retirar, con su renglón en
   el registro (§7).
   - Si lo retirado importaba, falta una prueba de caso de uso. Si el nombre prometía de más, se corrige.

5. **Registra esa y solo esa; luego abre la siguiente.** Leídas de corrido y registradas en tanda, se rehacen
   aunque se vean bien.

6. **Al terminar, lista los recorridos sin prueba** (E12). Ese hueco no lo encuentra auditar una por una.

### A · La prueba completa
1. ¿Qué hace el usuario y qué obtiene, en una línea? Si no sale, no defiende nada.
2. ¿Por dónde entra? ¿Lo provoca lo mismo que en el producto, en una situación que se da usándolo? (Q1, E6)
3. ¿Quién llama a ese código en el producto, cuándo y con qué datos? (R10)
4. Cada sustituto, ¿se comporta como el real o calla algo? (Q4)
5. ¿De dónde salieron los datos? Regenéralos con su comando y compáralos byte a byte. (E3, E4)
6. ¿Se montó el escenario? Hay casos, el objeto existe, el tiempo corrió. (R3, E1)
7. ¿Las opciones que cambian el resultado son iguales en los dos lados que se comparan? (E8)
8. Córrela sola y dentro de su suite. Si el resultado cambia, depende de algo ajeno. (R4, R6)
9. ¿Qué perillas usa? ¿Producción llama a alguna de pruebas, o una de producción quedó fija en el código? (E13)

### B · Cada aserto, uno por uno
1. ¿Qué afirma, en palabras del usuario?
2. ¿Le importa al usuario, o solo dice que algo existe o se llamó? (Q2, R2)
3. ¿Mide lo que dice medir, o una copia o un cálculo aparte? (R4)
4. ¿De dónde salió el valor esperado? ¿Es exacto, repetible y vigente? (R5, E2, E7)
5. ¿Es el comportamiento debido o una decisión de diseño nuestra? (R9)
6. ¿Puede fallar? Altera justo lo que defiende, córrela y ve que **ese** aserto se pone rojo. (Q5, R1, E10)
   - Si nació de una falla, contra el commit que la tenía. (E9)

### C · El conjunto
1. ¿Están las dos direcciones, lo que hace y lo que se niega a hacer? (Q3, R7)
2. ¿Usa el caso que duele, sin irse a rarezas? (E5, E11)
3. ¿Otra prueba ya defiende lo mismo? (R8)
4. ¿Dice "igual" o "pasa" con un "salvo" o un "falta" al lado? (R11)
5. ¿El nombre promete justo lo que mide? (E7)

### Al cerrar la auditoría

**Si la prueba destapa una falla del código que defiende, se arregla en la misma tanda:** la prueba que falla,
el arreglo, y la misma clase de falla en lo demás. Lo ajeno a esas pruebas y a su código va como pregunta
abierta.
- *Dentro:* al auditar las pruebas de un instalador se descubre que deja una pieza sin conectar. Esas pruebas
  existen para defender ese código: se arregla ahí mismo, con la prueba que falla contra el código anterior.
- *Fuera:* al auditar esas mismas pruebas se nota que el README de otro repo está desactualizado. Se anota como
  pregunta abierta y se sigue con lo pedido.
- Lo decide qué código defienden esas pruebas, no cuánto trabajo cuesta el arreglo. Que sea grande no lo pone
  fuera.

**Si audita un agente,** se detiene en sus primeras cinco pruebas para que veas cómo trabaja. El orden lo
compruebas en su sesión, no en sus notas.

**Cuánto cuesta.** Lo caro es la contraprueba corrida por aserto y la lectura de quien revisa, que no se delega
y puede llevar el triple que el trabajo del agente.
- Empieza con un bloque piloto, mídelo y reporta al usuario el cálculo de lo que falta antes de repartir el
  resto.
- El límite es quien revisa, no los agentes: no más de dos bloques esperando lectura.
- Reparte por partes del producto (el código con sus pruebas), no por carpetas de pruebas.

---

## 🧠 6 · Revisión semántica de CADA ítem
Cada fila del plan, cada prueba y cada entrega lleva **la suya**, hecha por quien revisa, no por quien
construyó. **Un verde no cierra un ítem; esto sí.** El resultado se anota junto al ítem. La de la épica completa
va aparte y encima.

**Primero lee, al final corre:** el pedido original, el código completo y las pruebas completas y la respuesta
completa de quien entregó. Lo que afirma no es evidencia: contrástalo con lo que de verdad corrió.

1. **Vuelve al porqué.** Pon la frase del pedido junto a las líneas que la cumplen. ¿Ese problema ya no podría
   repetirse? Úsalo en vivo, sobre una copia, como quien lo pidió. Si para entender la salida hay que excavar,
   no está resuelto.

2. **Lee quién lo llama, no solo la función.**
   - ¿Cuándo corre, y si el dato cambia sin que nadie toque nada?
   - ¿Con qué corre? ¿Le llega todo lo que acepta?
   - ¿Quién se entera del resultado?
   - ¿Qué rama no se ejercitó?
   - Si reemplaza a otro sistema, contéstalo también para el original y compáralos.
   - Se cierra con una prueba que entra por donde entra el usuario y lee donde él lee. Probar la pieza no prueba
     que el producto la use.

3. **Busca cómo falla sin que la prueba lo note.** ¿Se recupera? ¿Castiga de más? ¿Y la variante parecida en
   palabras pero no en sentido? Cada una es un caso nuevo, no un comentario.

4. **Mira qué le hace al resto.** Corre los recorridos vecinos y compara con antes. Si corre en cada turno o
   petición, mide tiempo y memoria con datos de tamaño real.

5. **Compara el diseño contra la arquitectura.** Capa correcta, sin un segundo mecanismo para lo mismo, salida
   accionable, perillas en regla (E13).

6. **Compara contra lo que el usuario ya decidió.** Puede funcionar y aun así contradecirlo.
   - Si la entrega reescribe, mueve o resume algo ya aprobado (código, un texto, una pantalla, una
     configuración), pon lo viejo completo junto a lo nuevo y recorre lo viejo punto por punto: sigue igual, se
     movió (a dónde) o desaparece.
   - Lo que desaparece sin que él lo haya pedido se repone. Si crees que debe salir, o cambiar de lugar, se le
     pregunta nombrándolo, **antes** de pedirle el visto bueno del conjunto.

7. **Audita sus pruebas** con §5, aserto por aserto, y corre tú las contrapruebas. Pregúntate en cada una: ¿esto
   lo decidimos nosotros? (R9).

8. **Corrige lo que encuentres antes de entregar.** Un error confirmado se arregla; una sospecha se confirma en
   la fuente o no se menciona.

9. **Cuenta qué leíste, qué corriste y qué viste.** "Lo calculé leyendo el código" vale más que 200 verdes que
   no contestan la pregunta. Si al contarlo hay que matizar, todavía no está.

**Lo que se integra se revisa completo,** sin muestrear. La entrega trae la salida de la batería y de la sonda:
qué corrió, qué se omitió por estar en verde y qué quedó sin auditar. Al devolver trabajo se repite solo lo que
cambió.

**Al delegar un arreglo,** lee antes el código que se va a tocar. El mandato no lleva suposiciones tuyas ni
permiso para "corregir lo demás".

**Al usuario solo sube** lo que pide una decisión suya, con tu recomendación y lo medido.

---

## ⚙️ 7 · El mecanismo del repo
- **Doc de pruebas del repo:** su comando de batería, sus casos reales y su revisión automática, que busca al
  menos R1 y R2. Esa revisión caza poco: no sustituye la lectura.
- **Registro de auditoría** (`docs/registro-pruebas.tsv`): versionado, un renglón por prueba.
  - *La máquina* (`sonda-registro.sh --llenar`) pone la prueba y su huella, si se corrió o solo se leyó, y en
    qué sección o clase corre. Los archivos van una sola vez por sección, en su renglón `UNIDAD`. Para saberlos
    la corre en un contenedor y mira: lo que ejecuta, o lee sin ser programa, lo **defiende**; lo que solo lee o
    copia (`~`) la vuelve a correr si cambia, y nada más.
  - *Quien audita* pone los números que pasó (Q, R, E), el veredicto y el caso de uso en una línea.
  - Si la prueba cambia, su renglón vence. Si el estándar crece, solo se aplica el punto nuevo; los números no
    se reutilizan.
  - Al adoptarlo en un repo que ya existe, la máquina llena su parte de una vez y la auditoría avanza poco a
    poco, sin que lo viejo frene.
- **La sonda** (`sonda-registro.sh`) corre **siempre junto con la batería** con `--informar`: dice qué falta por
  auditar, sin frenar.
  - `cerrar-slice` la usa para detenerse si a una prueba nueva o cambiada le falta su renglón, o si el cambio
    toca código que ninguna prueba defiende. Con `--sin-prueba` lista ese código; con `--frenar` exige el
    renglón de todas.
- **Un solo script para correr pruebas** (`correr-pruebas.sh`), igual en local y en CI. Al trabajar corre las
  que usan algo que cambió; con `--integrar`, completos los proyectos donde cambió algo; con `--completa`, todo.
  - Omite lo que ya pasó en esa máquina con la misma versión de la prueba y de lo que usa, y dice cuánto omitió
    y por qué. Los verdes viven fuera de git.
  - Ante la duda, corre. Nunca omite lo que dijo SKIP, lo que depende de algo externo ni la batería completa al
    cerrar una épica o antes de un release.
- **El adaptador** (`.claude/estandar-pruebas-adaptador.sh`) le dice a los dos qué pruebas hay, en qué proyecto,
  qué es lo más chico que corre solo y cómo mirar qué usa. En .NET se copia `adaptador-dotnet.sh`.
- **Nada falla en silencio.** Lo que se descarta o degrada (filas, claves inválidas, reintentos) deja un
  contador y un interruptor para provocarlo; las pruebas fallan si no está en 0.
- **La batería distingue "terminé" de "me morí"** con un centinela. Quien la espera busca la línea de resultado;
  nunca `pgrep -f` ni "el proceso terminó".
- **Lo que monta algo real corre aislado,** y lo que pueda tocar la máquina va atrapado. "Listo" solo cuenta con
  la batería completa, en la máquina donde corre lo probado.
- **Los comentarios sirven para operar la prueba:** qué monta y por qué, qué contrato verifica, qué perilla la
  gobierna. Sin historia, fechas ni números de PR.

---

## 🧹 8 · La pasada de limpieza
Corre en `cerrar-slice` sobre lo que toca el slice, y **al cierre de cada épica** sobre toda la épica. Tres
fases, en orden, cada una con su doc y un veredicto por ítem.

1. **Vuelve a verificar lo cerrado.** ¿Qué prueba lo cerró? ¿Mide lo que ve el usuario o un modelo? ¿Falla
   contra el código anterior? ¿Tiene su revisión semántica (§6)? ¿Se relata sin matices?
   - *Sostiene* (repetido, con comando y salida) · *reabierto* (con lo que le falta) · *sin evidencia*.

2. **Audita prueba por prueba** con §5.
   - *Conservar* · *arreglar* · *nueva* · *retirar*.

3. **Revisión semántica del código tocado,** pieza por pieza: su contrato y qué hace al fallar, variantes sin
   prueba, efecto en lo vecino, lo que solo funciona en un entorno, comentarios vigentes.
   - Cada falla con su severidad y su arreglo medido.

**Al cerrar una épica y antes de un release: la lista de lo pedido.** Las tres fases revisan lo que se entregó;
esta busca lo que falta.
1. Saca de los mensajes originales del usuario, desde el release anterior o desde que empezó la épica, cada cosa
   que pidió o corrigió, con su frase. No de un resumen ni de una lista de pendientes. Si cambió de opinión, vale
   lo último que dijo.
2. Junto a cada una, dónde quedó en la rama que se publica: archivo y línea. Ábrelo y comprueba que hace lo que
   dice la frase; encontrar la palabra no basta.
3. Lo pospuesto o retirado cuenta solo con la frase donde **él** lo decidió. Quien construye no saca nada de un
   release por su cuenta.
4. Busca también en las ramas sin integrar y en las notas sin atender: ahí se queda lo que se hizo y no entró.
5. Si algo no tiene lugar, se construye. El release no se propone hasta que la lista esté completa.

**Lo que salga se resuelve ahí mismo, antes de integrar.** Mandarlo a "un paso del plan" no es resolverlo.
- Un problema de adentro sin causa conocida entra al plan como paso propio, con un cierre medible.
- Lo de afuera va como pregunta abierta para el usuario, con su severidad y de dónde salió.
- Si obliga a adelantar algo de otro slice, se avisa en el momento.

**El avance se mide en recorridos que ya funcionan, no en piezas hechas.** Un recorrido cuenta cuando alguien lo
usó como el usuario, con sus variantes; no cuando la pantalla abrió. Los parciales (R11) no se suman.
