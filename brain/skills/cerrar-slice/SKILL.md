---
name: cerrar-slice
description: Ejecuta el ritual de CIERRE de un slice — verifica (build/tests/lint según tu stack), actualiza la memoria, confirma con el usuario, lo lleva por el flujo de git (ramita→MR/PR→develop) y cosecha los aprendizajes genéricos a skills/cerebro global. Úsala cuando creas que terminaste un slice, para no declarar "listo" sin evidencia ni saltarte el flujo.
---

# Cerrar un slice (definición de terminado + flujo)

Encapsula la **"definición de terminado" con evidencia** y el **flujo de git**. La "definición de LISTO" y
el dashboard + doc=realidad (Paso 2) son **self-check** tuyo (contrato, no hook). La regla de git (ramita →
MR → develop con squash + borrar rama; main release-only) la sostienen las **ramas protegidas del servidor**,
el **clasificador de auto mode** (lee la marca `.claude/repo-compartido` + los grants) y la **receta
`cerrar-slice.sh`**. Sigue el orden — no te saltes pasos. Versión **genérica** (agnóstica de stack): sirve
para cualquier proyecto que use este cerebro.

**La maquinaria del merge vive en el script `cerrar-slice.sh` (junto a este SKILL.md).** Este documento se
queda con el JUICIO (¿está LISTO? ¿el mensaje cuenta el cambio neto?); el script arma el comando correcto
(squash, con rastro, borrando la rama; `--auto-merge` opcional). Ver Paso 4.

## 1. Verifica (evidencia real, no tu memoria del chat)
- Corre la **verificación técnica que aplique a tu stack** y **CITA la salida real** (0 errores):
  build + tests + lint. Ejemplos: `npm run build && npm test`, `dotnet build && dotnet test`,
  `cargo build && cargo test`, `go build ./... && go test ./...`, `pytest`, `make`.
- Revisa el **contrato de arquitectura** (`AGENTS.md` si el repo lo tiene) si tocaste capas/estructura.
  Si es **MIGRACIÓN**: revisa el inventario de paridad **Y** el módulo real de la app legada; marca el
  ítem como migrado solo si pasó la verificación.
- **Runtime-safe, no solo compila:** para cambios de **API / DTO / repos / SQL**, corre un **smoke E2E**
  (en Docker si aplica) que golpee el endpoint/flujo tocado — build+unit NO ven bugs de runtime (una
  firma que rompe la materialización Dapper → 500; `Ok(string)` text/plain que cuelga un diálogo; SQL
  dinámico mal armado → 0 filas; todos pasaron build+tests y reventaron en vivo, incluso llegaron a producción).
- **Cambio DESTRUCTIVO = pausa + OK.** Si el diff ELIMINA funcionalidad/entidades/tablas o mucho código,
  es destructivo y **NO transitivo** aunque un doc lo respalde: preséntalo al usuario como PÉRDIDA explícita
  ("esto borra X que costó Y") y pide su OK ANTES de ejecutarlo/cerrarlo.
- **QA de NO-REGRESIÓN visual.** Tras tocar un layout/estilo COMPARTIDO, re-verifica los 2-3 ajustes
  previos del mismo componente: un fix de layout puede romper otro que ya estaba bien.
- **Pasada de pruebas del slice** (la base de la prueba es el skill `estandar-pruebas`; aquí vive el detalle
  del cierre). Acotada a lo que toca el slice; al cerrar una **épica**, sobre toda ella. Con su doc de salida y
  un veredicto por ítem. TRES fases, en orden:
  1. **Re-verifica lo que el slice declara cerrado.** Por cada ítem ✅: qué prueba lo cierra y si mide lo que
     ve el usuario o un modelo; si su contraprueba falla contra el código viejo; si su revisión semántica (abajo)
     existe y el cierre se relata **sin matices**. Veredicto: *sostiene* (repetido, con comando y salida) ·
     *reabierto* (vuelve a ⬜ con lo que le falta) · *sin evidencia*.
  2. **Audita cada prueba nueva o tocada** (`estandar-pruebas` §5). Para cada prueba nueva, **cita su rojo
     contra la base** con `contraprueba.sh --base origin/<base> --cmd '<comando de pruebas>' -- <archivos de prueba nuevos>`
     (junto a este SKILL.md): monta la base en un worktree temporal, le pone encima las pruebas nuevas y exige
     que fallen. Sin esa cita la prueba no cuenta; si pasa contra la base, es R1 o no tiene contraprueba, salvo que sea la
     dirección contraria: entonces la revisión lo dice en una línea `No cae contra la base: <prueba> — <por qué>`.
     La cita va en el mensaje del squash, una línea `Contraprueba: <archivo> — FAIL en <aserto> contra develop`
     por prueba: `cerrar-slice.sh` no integra un slice que agrega pruebas sin esa línea. Veredicto por prueba:
     *conservar · arreglar · nueva · retirar*. Cada auditoría deja su **fila en el registro de pruebas del repo**
     (huella · IDs Q/R/E aplicados y pasados · veredicto · leído/corrido, §7): la **sonda** del registro frena el
     cierre mientras quede CUALQUIER prueba del repo sin su fila (todo desde el primer día), diciendo cuántas y
     cuáles, y mientras quede una falla del código destapada por la auditoría sin resolver (fila `HUECO`). Y el **paso final de §5**: lista los recorridos del
     caso de uso que toca el slice y marca el que no tenga ninguna prueba que lo defienda (ese hueco no lo
     encuentra auditar prueba por prueba).
  3. **Revisión semántica del código tocado**, pieza por pieza: contrato y qué hace al fallar, variantes que
     ninguna prueba fija, efecto sobre lo vecino, lo que solo funciona en un entorno, comentarios que dicen lo
     vigente. Cada hallazgo con severidad y su resolución medida.
- **Revisión semántica de CADA ítem** (dentro de la pasada, una por ítem; la de la épica completa va aparte,
  encima, nunca en su lugar). La hace **quien revisa** (no quien construyó: el master), va escrita **junto al
  ítem que cierra**: el archivo que pasas en `--revision` (§4), que queda como comentario del PR y el squash cita. Un verde no cierra un ítem; esto sí.
  - **Vuelve al porqué**: lee el origen del ítem y pregúntate si ese problema ya no podría repetirse. Úsalo en
    vivo sobre una copia como lo usaría quien lo pidió; si para entender la salida hay que excavar, no está
    resuelto aunque pase.
  - **Lee quién la llama, no solo la función** (la unión): ¿**cuándo** corre —al cambiar algo, en cada ciclo,
    al abrir la pantalla— y qué pasa si el dato cambia y ese momento no llega? ¿**Con qué** corre, le llegan
    todas las entradas que acepta o alguien filtra antes? ¿**Quién se entera**: si cambia el resultado, se
    actualiza todo lo que lo muestra o lo guarda? ¿Qué **rama no se ejercitó**? (se escribe y se trata como R11).
    Si se porta o reemplaza un sistema, las cuatro se contestan también para el original y se comparan.
  - **Formas de fallar que la prueba no fija**: ¿se recupera?, ¿castiga de más?, ¿la variante parecida en
    palabras pero no en sentido? Cada una es un caso nuevo, no un comentario.
  - **Qué le hace al resto**: corre los recorridos vecinos que el cambio puede tocar y compara con antes.
  - **Diseño contra la arquitectura**: capa correcta, sin un segundo mecanismo para lo mismo, salida
    accionable, valores configurables.
  - **Contra las decisiones previas del usuario**: el ítem puede funcionar y aun así contradecir algo que él
    ya decidió sobre el tema; se contrasta con sus decisiones registradas, no solo con que la prueba pase.
  - **Una medición que no dice nada no es evidencia**: «lo calculé leyendo el código» (dicho así) vale más
    que «corrí 200 pruebas en verde» que no responden la pregunta. El cierre se relata por lo que se revisó.
  - **¿Esto lo decidimos nosotros?** (R9): si lo que un aserto fija es una decisión de diseño propia —un
    orden, un texto, una posición, un píxel—, ningún caso de uso se rompe si cambia; no lleva prueba, se cierra
    con la QA visual del usuario. La sintaxis NO lo caza: se caza preguntándoselo aquí, ítem por ítem.
  - **Si al relatar el cierre hay que matizar, todavía no está.**
- **Los hallazgos de la pasada:** un error confirmado **DENTRO** del alcance lo corrige quien revisa, con su
  prueba, en la misma rebanada, antes del merge («a un paso del plan» no es resolver). Un problema DENTRO del
  alcance que **no se pudo diagnosticar** entra al plan como **paso propio con criterio de cierre medible**; si
  arreglarlo obliga a **adelantar un ítem fuera del slice**, se avisa en el momento. **El alcance de la pasada son
  las pruebas revisadas Y el código que defienden** (ejemplos en `estandar-pruebas` §5): una falla de ese código
  se arregla en esta tanda aunque el slice no la haya causado, con la prueba que falla contra el código anterior.
  Lo que cae **FUERA** de eso, o pide una decisión de diseño del usuario (con opciones y tu recomendación), es **pregunta abierta** (sección propia de `estado-proyecto.md`, con
  severidad y de dónde salió) y **NO entra al backlog como pendiente** hasta que el usuario decida.
- **El avance de una épica se reporta en RECORRIDOS del usuario** que funcionan de punta a punta, no en
  funciones, pruebas ni archivos (el conteo de piezas es un dato interno). Un recorrido cuenta cuando alguien
  lo usó como el usuario, con sus variantes (las teclas, los estados raros, lo que se mueve solo), no cuando la
  pantalla abrió.
- Recuerda: **verde técnico ≠ LISTO.** Es *verificado técnicamente*: peldaño necesario, insuficiente
  para declarar LISTO (falta (1) confirmación funcional del usuario o (2) su autorización expresa).

## 2. Actualiza la memoria Y la doc (en la misma tanda — doc = realidad)
Este paso ES el "volcado" del skill `checkpoint`: **cerrar-slice = ese volcado + verificar + git + cosecha.**
Modelo de estado (tres archivos, un dato en UN lugar — ver la norma «Delegar a agentes»): **`estado-proyecto.md`
= hub vivo** (dónde estamos + backlog + prioridad); **`bitacora.md` = log append-only** (qué pasó);
**`hilo-mental-actual.md` = el hilo de trabajo vivo** (de qué va ESTO ahora — lo sobrescribe `checkpoint`, lo
rehidrata el hook `rehidratar-hilo` al retomar/compactar). Al cerrar, **refresca (o vacía) `hilo-mental-actual.md`**
para que no quede apuntando a un tema ya terminado.
- `.claude/memory/estado-proyecto.md`: mueve el ítem a **HECHO** (commit+fecha al mergear); registra
  **DECISIONES**; lo descartado a propósito va en **FUERA POR DECISIÓN** (no en pendiente). **Estado
  BIDIRECCIONAL:** ni dejes "pendiente" algo que YA está hecho, ni marques "hecho" algo sin verificar —
  la doc miente en ambos sentidos y cuesta auditorías.
- **Nada se queda solo narrado, pero son PREGUNTAS, no pendientes:** si este slice viene de una lista de
  hallazgos/opciones que TÚ generaste (una auditoría, una revisión, un diagnóstico) y el usuario solo actuó
  sobre un subconjunto, **los ítems restantes se escriben AHORA como PREGUNTA ABIERTA** (su sección propia de
  `estado-proyecto.md`, con severidad y origen) — nunca se quedan solo narrados en el chat; **pasan al backlog
  como pendiente solo cuando el usuario decide que entran**. Y esa elección del usuario **NO es "el alcance que él acordó"**:
  el corte lo pusiste tú al redactar las opciones; no lo cites como instrucción suya para justificar no
  tocar el resto (ver norma "Ningún hallazgo tuyo se queda solo narrado en el chat").
- **Lo DELEGADO a un artefacto TAMBIÉN va al backlog (con severidad):** si al cerrar empujaste ítems
  FUERA de alcance y los dejaste en el TEXTO de un entregable (sección "Pendientes/Delegados/§ fuera de
  alcance" de un skill, un dictamen, un README), eso **NO los resuelve**: es log disfrazado de backlog.
  **Bárrelos a `estado-proyecto.md` con severidad y origen ANTES de cerrar** y **CALIFÍCALOS** (un bug
  destructivo diferido NO es un "pendiente menor"). La pregunta de 2º orden: *¿lo que empujé fuera del
  muro tiene casa, dueño y severidad, o se evapora?* — un artefacto tidy con su sección numeradita SE
  SIENTE como cierre y no lo es. Un hook no puede juzgar si tu lista de delegados quedó completa → paso
  EXPLÍCITO de esta skill.
- **Appendea UNA línea al FINAL** de `.claude/memory/bitacora.md` (`- fecha · rama · quién · qué`)
  con `>>` (`printf '%s\n' '- …' >> bitacora.md`), **no** con un Edit que reescriba: el append-al-final
  es lo que deja que varias sesiones/agentes escriban la misma bitácora sin pisarse (dos `>>` no chocan;
  un Edit tropieza con "File modified since read").
- Si la feature creció, deja su nota `.claude/memory/<feature>.md` y enlázala en `MEMORY.md`.
- **doc = realidad (NO se pregunta):** si cambiaste comportamiento, config, rutas, una interfaz o un
  hook/skill, actualiza la doc que lo **DESCRIBE** en ESTA misma tanda — README (p. ej. el árbol del
  cerebro + el conteo de checks de `test-brain.sh`), `docs/`, comentarios. **Rastrea las copias** (un
  `grep` del nombre/valor viejo): una doc desincronizada YA es una doc que miente. **RELEE el
  ENCABEZADO/resumen de apertura del doc, no solo la línea que tocaste** — el "arriba" es lo primero que
  se lee; un encabezado stale ("Dos hitos cerrados") mientras el cuerpo ya avanzó es la trampa más común. Y si dos números/valores describen lo mismo (una badge y la prosa), que
  coincidan — desincronizados YA mienten.
- **Dashboard GLOBAL** (`dashboard_cerebro.md`, memoria de ESTA máquina): **appendea** una línea al FINAL
  de su Bitácora con `>>` (no con un Edit) — así no chocas con las otras sesiones de Claude que tocan ese
  archivo a la vez. Ajusta Mapa/Infra/Cabos (secciones curadas, con Edit) solo si cambió el layout de
  repos/memoria/proyectos.
- **El cerebro del repo sigue canónico y legible.** Corre `bash ~/.cortex/brain/verificar-firma-canonica.sh <repo> --strict`
  y deja **0 fail** antes del merge. Si el slice tocó `MEMORY.md`, `CLAUDE.md` o una memoria, **léelos completos** y
  revisa lo que el verificador no mide: cada renglón del índice con título humano (el nombre del archivo solo en el
  enlace), una sola idea por renglón que diga de qué trata la memoria y cuándo abrirla (no su contenido), sin fechas,
  «RESUELTO» ni lápidas (eso va a `bitacora.md`), marcas explicadas; `CLAUDE.md` atemporal y sin `@import` del backlog
  (`estado-proyecto.md` se lee bajo demanda). Lo que se mueve no se pierde: la historia va a la bitácora.
- **Los permisos siguen diciendo la verdad.** Si el slice cambió un hecho que describe la configuración de permisos y
  auto mode del equipo (servidores, qué es producción, rutas, repos, flujos autorizados) o necesita un permiso nuevo,
  actualiza en la MISMA tanda el script o archivo versionado que la escribe (no `settings.json` a mano) y avisa a quien
  lo corre. Un permiso que miente frena a los Claudes igual que uno que falta.
- **(fan-out)** limpia los worktrees zombies con `limpiar.sh worktrees` (deja anotado el pendiente de
  los que sigan vivos).

## 3. Confirma CON EL USUARIO antes del MR/PR
Commit y push a la **ramita** van libres, sin pedir permiso. Pero **antes de integrar a develop,
PREGÚNTALE al usuario si el slice queda cerrado.** El merge a develop no se hace sin esa confirmación
(un release a main, tampoco — eso lo decide el humano deliberadamente).
- **Al INVITAR a QA, el entorno desplegado debe contener TODO lo que le pides revisar.** Antes de
  decir "revísalo", verifica que el commit/rama que está desplegado (p. ej. `:9582`) INCLUYE cada ítem
  de tu lista: si algún fix vive en OTRA rama, recóncilialo (cherry-pick/merge) + **redespliega PRIMERO**.
  Si por lo que sea no puedes dejar el entorno completo, avísalo por ADELANTADO y explícito ("estos N
  ítems NO están en este entorno todavía, sáltalos") — **nunca** a media QA. Reconciliar la divergencia
  de ramas es del ORQUESTADOR, no de quien hace el QA. (Lección real: se pidió QA en un entorno que corría
  una rama sin los fixes → clicks gastados revisando algo que ahí no estaba resuelto.)

## 4. Flujo de git (tras el OK del usuario) — **integra con SQUASH**
La ramita se colapsa a **UN commit limpio** en develop (la regla del flujo de git). Con tu OK para integrar,
puedes mergear al instante (el script corre el pipeline y espera su verde) o encolar con `--auto-merge` para que entre solo
al pasar el pipeline. **El script consulta el CI SIEMPRE, con o sin banderas:**

| CI del MR/PR | sin banderas | `--wait-ci` | `--auto-merge` |
|---|---|---|---|
| verde, o el MR no tiene CI | mergea | mergea | mergea |
| pendiente | aborta y te dice qué bandera usar | espera (acotado) | encola |
| rojo, o no se pudo leer | aborta | aborta | aborta |

**Antes de mergear el script lanza el pipeline de la rama, una vez, y lo espera** (con `--auto-merge` no lo espera): en GitHub `ci.yml`, u otro en
`CERRAR_SLICE_WORKFLOW`; en GitLab, el de la rama. Si la rama no lo trae o no acepta corrida manual, no lanza nada y lo dice.

**Un PR que toca algo más que `.md` entra solo con su revisión escrita, traiga pruebas o no:** `--revision <archivo>`, lo que escribió quien revisa al
seguir `estandar-pruebas` §6 y §5. Un PR donde todos los archivos son `.md` no la pide. El archivo nombra el commit que se integra (7 o más caracteres de
la cabeza del PR, p. ej. "Revisado en a1b2c3d4"): si no lo trae, está vacío o al PR le entraron commits después, el script se detiene y dice cuál espera;
si entra uno mientras corre el CI, el foro no integra, tampoco en un PR de pura documentación. Fuera de eso no lo evalúa: lo publica como comentario del PR, con su marca, y el squash lleva la
liga. **Si el PR cambia código y no
agrega ni cambia ninguna prueba,** la revisión explica cada archivo que no es `.md` ni de prueba, en su línea: `Defiende <archivo>: <nombre exacto de la
prueba>` o `Sin prueba <archivo>: <por qué>`. Falta uno, o la prueba citada no existe → se detiene y lo nombra; el motivo no se juzga. **Las pruebas que
el PR agrega o cambia llevan su fila de auditoría en cualquier repo** (`estandar-pruebas` §7); las de antes solo se cuentan. En un repo cuyo pipeline trae el
paso `revision-ci.sh`, el servidor también la exige (en GitHub, con el estado del commit `revision-escrita`, que publica Actions y cuya liga lleva a la
corrida; un check con el nombre del job no sirve, porque GitHub no cuenta en un PR las corridas lanzadas a mano) y, si el PR agrega o cambia pruebas, vuelve a correrlas contra
el código anterior (cuáles toca sale del adaptador del registro o, si el repo no lo ha adoptado, de los nombres de archivo); donde el servidor no lo
exige, el script lo dice. No hay bandera de emergencia: en una urgencia el usuario apaga la protección de la rama, y la vuelve a poner al terminar:
`gh api -X DELETE repos/<org>/<repo>/branches/develop/protection/required_status_checks`. Para verlo antes de publicar:
`bash <ruta>/revision-ci.sh --rama <rama> --revision <archivo>`.

**El comando de merge lo arma el script `cerrar-slice.sh`** (junto a este SKILL.md) — es la fuente única de
la receta, para que no driftee copiada en el markdown. Tú te encargas del
JUICIO (curar el `resumen.md`); el script arma squash + rastro + borrar la rama (+ `--auto-merge` si lo pasas), y
mapea glab↔gh:

```bash
git push -u origin feat/<tema>
# glab: glab mr create --source-branch feat/<tema> --target-branch develop --squash-before-merge --remove-source-branch --title "…" --description "…" --yes
# gh:   gh pr create --base develop --fill
# o, desde CUALQUIER carpeta (glab/gh fallan si el cwd es otro repo):
#   bash <ruta>/cerrar-slice.sh --abrir --branch feat/<tema> --repo <slug LITERAL>

# … arma el resumen curado en resumen.md (ver abajo) …
bash <ruta>/cerrar-slice.sh --id <id> --message-file resumen.md --revision revision.md   # corre el CI, lo espera en verde y mergea YA
#   (sin --revision si el PR solo toca .md)
#   (autodetecta glab/gh; --dry-run para revisar el comando primero; --repo <slug LITERAL> para integrar otro repo: necesita su clon en
#   una carpeta vecina, y si no lo hay se detiene, también con pura documentación, y da la orden para clonarlo, con la dirección que dice el foro)

git checkout develop && git pull --ff-only
bash ~/.claude/hooks/limpiar.sh ramas              # barre la ramita local (y su remota si quedó)
```

`<ruta>` = `brain/skills/cerrar-slice/cerrar-slice.sh` en el repo cortex, o `~/.claude/skills/cerrar-slice/cerrar-slice.sh`
una vez instalado. Corre `cerrar-slice.sh --help` para las opciones.

**Las dos recetas (glab/gh) son GEMELAS: `--delete-branch` de `gh` es `--remove-source-branch` de `glab`** —
el script las mapea solo. Sin ese flag la rama queda colgando en el remoto tras el squash y nadie la vuelve
a mirar — de ahí sale la acumulación de ramas viejas en `origin`. Por eso la receta lo incluye en toda ramita. Una mini
`Develop<Usuario>` se conserva SIEMPRE: con ella el merge (y el MR que abre `--abrir`) va sin ese flag.

**Para borrar la ramita LOCAL usa `limpiar.sh ramas`, NO `git branch -d`.** En un flujo que integra con
SQUASH, `git branch -d` **rehúsa** ("not fully merged"): el squash crea un commit NUEVO, así que la rama
original no queda de ancestro. Es el método que el mecanismo existe para suplir — ver la regla de abajo.

### `--auto-merge` es OPCIONAL (ya no está prohibido)
Con tu OK para integrar (quien corre `cerrar-slice` es quien integra), puedes encolar el merge con
`--auto-merge` (glab) / `--auto` (gh): lanza el gate y el merge se dispara solo al pasar el pipeline, sin
que vigiles el verde a mano. `cerrar-slice.sh --auto-merge` lo arma. Es cómodo cuando nadie más aprueba el
MR (1–3 devs). El
candado server-side definitivo sigue siendo proteger las ramas + `squash_option=always` (GitLab).

### El mensaje-resumen (`--squash-message`) — redáctalo bien, es lo que queda en develop
Los N commits granulares de la ramita **desaparecen** del histórico de develop; solo queda este mensaje.
Escríbelo como un **resumen curado en prosa**: título Conventional en español + un cuerpo que cuenta el
**cambio neto y su porqué**. **NO** pegues la lista de commits ni el ruido de "quité el botón / lo regresé
/ hotfix del hotfix" — eso es exactamente lo que el squash borra. Termina con el `Co-Authored-By`.

**Incluye la TRAZABILIDAD rama→commit (2a).** El squash BORRA el merge-commit de la plataforma (que traía
el `#id` del MR/PR) → sin un rastro en el propio mensaje, un `git log develop` no dice de qué ramita salió
cada commit. Por eso el cuerpo lleva una línea `Rama: <nombre-rama>` y una `MR/PR: !<id>` (o `#<id>`): si
falta, `cerrar-slice.sh` la **AGREGA sola** (del `--branch`/el forge) — no se bloquea el merge por el mensaje.

**Describe el CÓDIGO, no el PROCESO (sin editorializar).** El resumen dice *qué hace el código ahora* y
*por qué*, **no** cómo llegaste a él. Nada de "se decidió / tras analizar / el asistente notó que / se
identificó que / en esta sesión / se procedió a" — eso es memoria interna del proceso, no el cambio neto.
Y evita el **pegote de acciones** ("se cambió X. Se actualizó Y. Se corrigió Z."):
es la lista de commits que el squash debía RESUMIR, no un resumen.
- ❌ *"Se analizó el middleware y se decidió reemplazar la validación de tokens."* → habla del PROCESO.
- ✅ *"El middleware ahora valida el claim `exp` contra el reloj del servidor en lugar del cliente,
  eliminando la ventana de replay de 30 s. Rama: fix/token-exp · MR: !123"* → habla del CÓDIGO, con traza.

> Gotcha `glab` vs `gh`: para encolar, la flag de `glab` es `--auto-merge` y la de `gh` es `--auto`. `glab mr merge`
> a secas TAMBIÉN encola si el MR tiene pipeline; para mergear en el instante lleva `--auto-merge=false` (el script
> ya lo pone).
>
> Gotchas de commit (gotchas): el mensaje largo va por **heredoc** (`git commit -F -`) o un
> archivo ÚNICO en `/tmp` — **NUNCA dentro del repo** (se cuela al árbol) ni reutilizando uno viejo
> (commit con mensaje equivocado → `--amend`). Y **no encadenes `git commit`/`push` dentro de loops de
> espera en background** (`pgrep`/`pkill`): se truncan y dejan el commit a medias — separa "esperar a que
> algo esté listo" (foreground/Monitor) de las acciones git (atómicas).

## 5. Cosecha de aprendizaje Y de herramientas (¿es genérico? ¿sobrevive al reinicio?)
Antes de dar por cerrado el slice, pregúntate: **¿dejó una lección reutilizable** (un gotcha, una
convención, un patrón, o hasta una skill nueva)? No lo dejes en "ya me acordaré" — cosecharlo es parte
del cierre, no un extra. (Este §5 ES la cosecha; su maquinaria de append vive en el script `cosechar-aprendizaje.sh`,
junto a este SKILL.md.)

### 5a. Relee la sesión y separa el GRANO de la PAJA
Revisa tu propia sesión/transcript y busca los aprendizajes DURABLES — uno se cosecha SOLO si
sobreviviría a esta sesión y le serviría a otro dev / a un Claude futuro:
- **SÍ cosechar** (grano): **feedback del usuario** que corrige un comportamiento o fija una
  preferencia ("no hagas X", "siempre prefiero Y") — salvo que sea TRATO personal (ver 5b); **lecciones
  de proceso** (un enfoque que falló y por qué, un orden de pasos que resultó correcto); **gotchas
  técnicos no-obvios** (una trampa del stack/entorno que costó tiempo); una **decisión** con el usuario
  cuyo porqué conviene preservar (si no vive ya en su doc propio).
- **NO cosechar** (paja): pasos triviales ("corrí el build, pasó"), lo que ya está documentado, el
  detalle efímero de UNA tarea (eso va a la bitácora/estado, no aquí), reformulaciones de normas que ya
  existen, o "aprendizajes" genéricos sin caso real detrás. Si al releer no hay nada durable, **está bien
  no cosechar nada** — cosechar trivialidades ensucia el inbox y le quita señal a la curación. Calidad
  sobre cantidad: 1 aprendizaje real vale más que 5 de relleno.

### 5b. RUTEO — el TRATO personal del usuario NO va al inbox del proyecto: va al archivo GLOBAL
Antes de cosechar, clasifica cada grano por su NATURALEZA: **conocimiento de PROYECTO** (→ inbox del
repo, `aprendizajes.md`) vs **TRATO personal del usuario** (→ archivo GLOBAL, **NO** este inbox).
- **TRATO personal** = cómo le gusta a la PERSONA que le comuniques, decidas y trabajes ("no me
  espejees mi idea", "no me atribuyas tus hipótesis", "no me pidas permiso para avanzar", "arregla por
  el flujo completo"). Eso **NO va al inbox** del repo (**NO lo appendees** a `aprendizajes.md`, **NO
  este inbox**): vive en UN solo lugar, la memoria GLOBAL per-máquina
  `~/.claude/projects/-Users-<user>/memory/como-trabajar-con-<user>.md` — porque es sobre una PERSONA,
  no un proyecto (viajaría mal por git: mentiría al clonar en otra máquina, y expondría trato personal
  en un repo compartido). Escríbelo ahí answer-first / desinflado a 1-2 líneas, en su sección (🗣️
  Comunicación · ✅ Decisiones · 🛠️ Proceso · 🌿 Git · 🎯 Preferencias), **con procedencia** (lo que va
  entre comillas es cita LITERAL del usuario; lo tuyo va marcado `[INFER]`), y **sin duplicar** las
  normas UNIVERSALES del brain (doc=realidad, definición de LISTO, flujo de git…) que ya viven en
  `~/.claude/CLAUDE.md` — **REFERÉNCIALAS** con el sabor personal, no las copies.
- **Preferencia SOBRE OTRO dev** (`· sobre: <handle>`) SÍ sigue por el inbox del repo: así viaja a su
  máquina (no tienes su archivo global local para editarlo).
- **Conocimiento de PROYECTO** (una decisión de este repo con su porqué, un gotcha del stack, una
  lección de proceso genérica) → va al inbox de siempre, como cualquier otro aprendizaje.
- **Nunca re-crees un `feedback-*.md` suelto de TRATO** en `.claude/memory/` del repo — es exactamente
  el drift que esta regla mata (trato duplicado por cada repo, desincronizado entre sí).

### 5c. Appendea con el script (nunca reescribas el archivo a mano)
Por cada aprendizaje de PROYECTO, usa la maquinaria (garantiza formato + append-only, nunca pisa
bloques concurrentes de otra sesión/rama):
```bash
bash <ruta>/cosechar-aprendizaje.sh --handle <tu-handle> --tema "<tema corto>" \
     --texto "<prosa: qué se aprendió, el caso real, por qué importa, cómo aplicarlo>"
#   --sobre <handle>   si el aprendizaje es SOBRE otro dev (no sobre ti)
#   --archivo <ruta>   default: .claude/memory/aprendizajes.md
```
`<ruta>` = `brain/skills/cerrar-slice/cosechar-aprendizaje.sh` en cortex, o
`~/.claude/skills/cerrar-slice/cosechar-aprendizaje.sh` una vez instalado. El `<tu-handle>` sale de la
tabla de handles del proyecto (`_PROTOCOLO.md` si existe) o de preguntarle al usuario cuál usar. **NO
edites bloques viejos** del inbox ni reordenes — el script solo appendea.

### 5d. Genérico → al cerebro global; específico → ya quedó en el repo
- **Genérica** (no atada a este proyecto) → promuévela en la MISMA tanda a la **skill** que le toque
  y/o al **cerebro global** (`cortex` / los hooks y normas de `~/.claude`). Es el punto de
  curación manual: tú y el usuario deciden qué merece subir (no todo sube — evita ensuciar el global
  con ruido específico del proyecto).
- **Específica del proyecto** → ya quedó en la memoria del repo (Paso 2 + 5c); no la subas al global.
- **Solo REPORTA** cuántos aprendizajes appendaste y de qué tratan — no es un cierre aparte: es parte de
  este mismo paso del cierre del slice.

**Persiste las HERRAMIENTAS que construiste en scratch (no solo las lecciones).** Un script/tool
reusable que armaste durante el slice (un extractor, un `analyze.py`, un one-off que resultó útil)
vive en el **scratchpad de la sesión / `/tmp` / un worktree** — y eso **muere al reiniciar la app o
cerrar el worktree**. Si es semilla reusable (no scratch de exploración de un solo uso), **cópialo al
repo** en esta misma tanda (p. ej. `scripts/<tema>/`) y **commitéalo**. Y si un doc o el backlog ya
**referencia una ruta** de esas herramientas (`scripts/etl-ots/`…), **que esa ruta exista** — una
referencia a un archivo que no está es otra doc que miente.

Un hook puede *recordar* este paso, pero no *juzgar* si cosechaste bien (lección vs herramienta,
reusable vs scratch) — por eso vive aquí.
