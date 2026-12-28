# `brain/` — el cerebro global compartible de Claude Code (doc interna)

Esta carpeta **es** el cerebro: los guardrails, la gobernanza de costo de delegación, la definición
de "LISTO", las normas de git del equipo y una skill genérica de cierre. Todo es **agnóstico de
stack** (no trae nada de .NET ni de repos de la empresa) para que cualquier proyecto lo adopte.

Doc para **contribuidores del cerebro**. El README de la raíz es para *usuarios* (instalar el widget
+ el cerebro); este explica las piezas por dentro, cómo probarlas y cómo instalar/desinstalar.

Todos los hooks corren bajo **bash** en Mac/Linux/Windows (Git Bash) — un solo juego de `.sh`, sin
drift `.sh`/`.ps1`. Dependen de **`jq`**; sin `jq` fallan **abierto** (no bloquean) y el instalador
no puede cablear `settings.json`.

Los permisos de cada máquina van en `~/.claude/permisos-locales.json` y el instalador los suma a `settings.json`; sin ese
archivo no toca ninguno. Formato: [`docs/man/install-brain.md`](../docs/man/install-brain.md).

## Layout

```
brain/
├── install-brain.sh      # instalador GLOBAL idempotente (hooks + cableado + skill + dashboard + normas)
├── install-brain.ps1     # lanzador Windows: verifica bash+jq y delega en install-brain.sh
├── uninstall-brain.sh    # inverso EXACTO del instalador (idempotente)
├── test-brain.sh         # corre las pruebas (contra un $HOME falso aislado)
├── tests/                # las pruebas: secciones/<proyecto>/, recorridos/, fixtures/ y su arranque común
├── README.md             # este archivo
├── hooks/                # los hooks .sh + libs sourceables + agentes-costo.json + dashboard_cerebro.template.md
├── catalogo.json         # lo que muestra la pestaña Cerebro de los widgets: piezas y textos
├── lib/                  # libs de INSTALACIÓN (sourceables, NO hooks): detectar-shells.sh (aliases cross-shell)
├── skills/               # skills genéricas: cerrar-slice, checkpoint, rehidratar-hilo, turno-nocturno (SKILL.md c/u)
└── norms/global-claude-md.md  # bloque de normas que se inyecta en ~/.claude/CLAUDE.md
```

**Aliases que muerden comandos → `~/.claude/entorno-maquina.md`.** El instalador detecta, cross-shell, los
aliases/funciones que **sombrean un binario real** (`brain/lib/detectar-shells.sh` enumera zsh/bash/fish
instalados) y los escribe en el bloque `detectado-por-bootstrap` de `~/.claude/entorno-maquina.md` (que el
`CLAUDE.md` global ya importa), con el ESCAPE answer-first (`command <cmd>`). El artefacto separado
`aliases-activos.md` + su `@import` se RETIRARON: eran una copia redundante; el instalador borra el archivo y
quita su `@import` del `CLAUDE.md` global si una instalación anterior los dejó.

## Hooks vs skills — por qué unos bloquean y otros no

La diferencia no es de tema, es de **mecanismo de ejecución**:
- Un **hook** es un `.sh` que el CLI corre AUTOMÁTICAMENTE en un evento (PreToolUse, Stop, SessionStart…),
  **sin turno del modelo**. Es el ÚNICO que puede **DENEGAR/BLOQUEAR** (`deny`/`block`) — su fuerza viene
  de correr FUERA del turno.
- Un **skill** es markdown que **ejecuta el modelo** con su juicio, dentro de un turno. **No puede
  bloquear** nada: es una guía que TÚ (o el modelo) invoca.

De ahí la regla de diseño del cerebro:
- **Enforcement** (los dientes: `deny`/`block`) → SOLO puede ser hook.
- **Lógica/cómputo** (¿empuja a develop? ¿hay un secreto? ¿destino=develop?) → se comparte en una **lib
  `.sh`** (p. ej. `delegacion-comun.sh`) que el hook llama — misma lógica, sin duplicar ni divergir.
- **Nudge/inyección** (recordar el dashboard, rehidratar el hilo) → puede tener un **gemelo skill**
  invocable a mano: `checkpoint` (escribe el hilo) y `rehidratar-hilo` (lo lee, hook + skill gemelo).
  Así sobrevive si un update del CLI rompe el evento/canal del hook.

Escalera de resiliencia: `hook` (auto + puede enforce) → `skill` (manual, sin enforce) → `lib .sh`
invocable como comando → `prompt` a mano (no depende de ninguna feature del CLI).

## Los hooks — qué hace cada uno

Se dividen en **tiers** según su alcance (más el tier `retirado`, que no despliega nada — ver abajo):

### Tier GLOBAL (los instala `install-brain.sh` en `~/.claude/hooks/`, aplican a TODOS los repos)

| Hook | Evento | Qué hace |
|---|---|---|
| `proteger-arbol.sh` | PreToolUse/Bash | AVISA (no bloquea) antes de un git que puede dejar commits huérfanos (`reset --hard`, `rebase`, `checkout -f`, borrar una rama), solo si de verdad hay commits sin subir en riesgo. |
| `proteger-fuente-cerebro.sh` | PreToolUse/Edit\|Write\|MultiEdit | AVISA (no bloquea, fail-open) al editar la copia INSTALADA de un hook/skill del cerebro cuando existe su FUENTE en el clon canónico (`~/.cortex` o `$CLAUDE_BRAIN_DIR`): la edición a la instalada se perdería en el próximo `install`/sync y no viajaría por git. Redirige a editar la fuente. Escape: `CLAUDE_SKIP_PROTEGER_FUENTE=1`. Su gemelo de detección tardía es el drift-check de `verificar-cerebro`. |
| `leer-antes-de-editar.sh` | PreToolUse/Edit\|Write\|MultiEdit | FRENA editar `como-trabajar-con-<user>.md` si no se leyó completo con Read desde el último compact. Varias lecturas por tramos valen si lo cubren. Qué archivos cuida: `LEER_ANTES_DE_EDITAR`. Escape: `CLAUDE_SKIP_LEER_ANTES_DE_EDITAR=1`. Fail-open sin jq o transcript. |
| `limite-gasto.sh` | PreToolUse/Task | FRENO DURO: bloquea reclutar agentes cuando la ventana de 5 h está agotada (`LIMITE_GASTO_5H_PCT`, 99) y el sobreuso no tiene holgura (`LIMITE_GASTO_OVERAGE_PCT`, 100); una sola no frena. Complementa al gate (que pregunta). |
| `forzar-checkpoint.sh` | Stop | Al CRUZAR el 80%, el 90% y el 97% de GOV (el punto real de compact; `AVISO_CONTEXTO_HIGH_PCT`, `AVISO_CONTEXTO_CRIT_PCT`, `FORZAR_CHECKPOINT_TOPE_PCT`; en el 97% pide además un `AskUserQuestion` para compactar) frena el cierre del turno (`decision:block`) con la orden de invocar la skill `checkpoint` + `systemMessage` visible + sonido en la Mac (solo en el primer freno). Sigue frenando en cada Stop hasta que el transcript, después del primer freno, muestre la skill invocada (`Skill` con `skill=checkpoint` o el `/checkpoint` tecleado) o un `/compact`; editar el hilo o la bitácora a mano no cuenta. No frena si al cruzar ya hay un checkpoint que escribió el hilo, hecho ya pasado ese umbral o en los últimos `FORZAR_CHECKPOINT_RECIENTE_MINUTOS` (5); en el 97% pide entonces solo la pregunta. Tampoco frena, en ningún umbral, si el mensaje ya entrega un `/compact` con un checkpoint que vale. También frena si se entrega un `/compact` y el último checkpoint que escribió el hilo tiene ya `FORZAR_CHECKPOINT_RECIENTE_TURNOS` (5) turnos o más y pasó de esos minutos. Tope `FORZAR_CHECKPOINT_MAX_FRENOS` (3) por turno: al llegar, avisa y suelta el turno para no encerrar la sesión; desde el 92% (`FORZAR_CHECKPOINT_INSISTE_PCT`) el turno siguiente vuelve a frenar. **Con un loop activo** (`session_crons` del evento Stop con `loop:true`; una tarea recurrente o `/loop <intervalo>` no cuenta) pide el checkpoint y seguir: sin compactar, sin pregunta, sin sonido y sin el escalón del 97%; con el auto-compact apagado se comporta normal. Re-arma cuando ctx baja tras un compact. Mide con la lib COMPARTIDA `medir-contexto.sh` (misma medición que `aviso-contexto`). Fail-open silencioso sin jq/transcript/usage/ventana. |
| `forzar-revision.sh` | UserPromptSubmit + Stop | Si llega una ENTREGA hay que invocar la skill `estandar-pruebas` para revisarla. Al llegar como turno se lo dice a Claude; al cerrar el turno, si después de la llegada no se invocó, frena (tope por turno `FORZAR_REVISION_MAX_FRENOS`, 3; el siguiente vuelve a frenar). Se apaga con el archivo `~/.claude/state/forzar-revision/apagado` (la máquina) o `apagado.<session_id>` (una sesión, aunque ya esté abierta), y se enciende borrándolo: lo decide la persona. Entrega = el reporte de un agente (`origin.handback`), salvo los tipos de solo consulta (`FORZAR_REVISION_CONSULTA`), o un mensaje de otra sesión cuyo primer renglón trae `PR #n`, `MR !n` o un commit que esta sesión no nombró antes (si lo nombró, es una respuesta); cada uno se olvida a los `FORZAR_REVISION_OLVIDA_DIAS` (14) de su última mención. Obliga el momento; no comprueba que la revisión esté bien hecha. Lo que no puede leer no frena, y lo dice; tampoco sin `jq` o sin `perl`. |
| `fondo-por-tiempo.sh` | PreToolUse · Bash | Baja el `timeout` de cada llamada Bash en primer plano a `CLAUDE_FONDO_MS` (15000). Lo que no termina en ese tiempo lo pasa Claude Code al fondo y avisa al terminar. No toca las llamadas con `run_in_background` ni las que piden menos tiempo; una llamada sin `timeout` se mide contra `BASH_DEFAULT_TIMEOUT_MS`, y si ese default ya cabe no se reescribe (reescribirla deja al clasificador de auto mode sin veredicto). El default lo fija `configurar-permisos.sh` en 15000; el hook sigue haciendo falta para el `timeout` que pasa el modelo. |
| `entorno-maquina-guard.sh` | PreToolUse/Bash | AVISA (no bloquea) si un `git commit` mete al `.claude/memory/` del repo algo específico-de-esta-máquina (un `entorno-maquina.md`, aliases personales, rutas de un `$HOME`, "Rosetta" sin condicional) — viajaría por git y mentiría al clonar en otra compu/OS. Eso vive SOLO en el entorno GLOBAL per-máquina (`~/.claude/entorno-maquina.md`, LEAN, @import); el repo deja lo portable/condicional. Mecanismo de la norma dura homónima. |
| `no-bypass-deploy.sh` | PreToolUse/Bash | AVISA (no bloquea, fail-safe) cuando se corre A MANO el instalador/deploy de un proyecto en vez de su HERRAMIENTA OFICIAL: el cerebro/widget se actualiza con el **WIDGET** (su updater ⬆), nunca con `install-brain.sh`/`install.sh` a pelo; generalizado a cualquier install/deploy (`deploy.sh`, `make deploy`…). Correr el script crudo se salta backup/atomicidad/sello-de-versión/re-cableado/verificación. Juzga cada subcomando por separado: NO dispara si ESE trae `--dry-run`/`--help`/`-n` (en helm/kubectl `-n` es el namespace y sí avisa), ni en CI, ni sobre una mención entrecomillada; una ruta entre comillas en posición de ejecución sí cuenta. Mecanismo de la norma dura homónima. |
| `rehidratar-hilo.sh` | SessionStart | **El LECTOR de los DOS artefactos de continuidad.** (1) REINYECTA `.claude/memory/hilo-mental-actual.md` (el hilo mental, que escribe el skill `checkpoint`) con su **gate de frescura**: si es de otra rama —o la rama es indeterminada y pasó de `HILO_STALE_HORAS` (def 12 h)— degrada el encabezado a "⚠️ posiblemente OBSOLETO"; el encabezado reporta **siempre la EDAD** del volcado, porque en una rama PERMANENTE la rama nunca cambia y el gate daría FRESCO por construcción (la edad es DATO, no veredicto). (2) Si `hilo-mental-actual.andamio.md` es **MÁS FRESCO que el hilo** (o no hay hilo), inyecta **también el andamio**, con encabezado propio y etiquetado como EVIDENCIA mecánica — nunca como juicio; acotado a `ANDAMIO_MAX_LINEAS` (def 140) con puntero al resto, y marcado **"DE OTRA SESIÓN"** si su `sid` no es el de esta sesión (tras una mudanza, el andamio del repo destino es del stream que ya vivía ahí). Si el hilo es más fresco, solo lo MENCIONA. Silencioso si no hay ninguno de los dos. El contrato del footer lo comparte con el escritor vía la lib `contrato-hilo.sh`. |
| `contrato-hilo.sh` (lib) | — | **El CONTRATO del hilo, en UNA definición.** El footer `> Última actualización: <AAAA-MM-DD> · rama <rama> · nivel <x>` no es decoración: con él `rehidratar-hilo` decide vigencia. La lib expone `hilo_rama` / `hilo_fecha` / `hilo_edad_legible` / `verificar_hilo`; el hook la SOURCEA (con fallback inline si falta: fail-open) y el skill `checkpoint` la corre al volcar (fail-loud). Sin el footer, un hilo vigente se presenta como "OBSOLETO". |
| `aviso-contexto.sh` | PostToolUse | Calla hasta el 80% del punto real de compact (`AVISO_CONTEXTO_HIGH_PCT`). Al cruzarlo vuelca el andamio mecánico del hilo y le pide a Claude el `/checkpoint` y el `/compact`; lo repite una vez al 90% (`AVISO_CONTEXTO_CRIT_PCT`) y se re-arma al compactar. Si el checkpoint ya está hecho, calla (el mismo criterio que `forzar-checkpoint`). Con un loop activo pide el checkpoint y seguir. Mide los tokens del último `usage` después del último `/compact`, con `medir-contexto.sh`. También avisa de la cuota: 5 h al 80% y 95%, semanal al 80% (`AVISO_CUOTA_5H_HIGH`, `AVISO_CUOTA_5H_CRIT`, `AVISO_CUOTA_SEM_HIGH`), una vez por ventana; si la lectura está vieja, la vuelve a pedir, y si falla lo dice. |
| `aviso-drift-cerebro.sh` | SessionStart | Anti-drift de la copia **GLOBAL** del cerebro: al iniciar sesión compara `~/.claude/{hooks,skills}` y el bloque de normas de `~/.claude/CLAUDE.md` vs la fuente única (`drift-cerebro-comun.sh`: `drift_hooks_global`/`drift_skills_global`/`drift_norms_global`), cada frente con su throttle (def 6h en limpios). Si una copia quedó atrás o se editó en vivo → AVISA (warn-only) con el remedio: portar a la FUENTE + re-correr `install-brain`. **El cerebro ya no viaja por-repo (solo global, 2026-11-01)** → este hook ya NO chequea ni auto-sincroniza una copia por-repo (ese `drift_chequea_repo` se retiró). Conserva el cableado del `@import` de identidad (B8). |
| `exportar-sesion-master.sh` | Stop 🔔 Automático · SessionEnd · PreCompact | **Auto-export de las sesiones `*-master`:** exporta el transcript comprimido a la CARPETA DE SESIONES (`~/.claude-sessions` por default; `$CLAUDE_SESSIONS_DRIVE` para apuntarla a una nube y que las sesiones VIAJEN entre máquinas) → sobrevive el cleanup de 30 días de Claude Code. Gatillos Stop(debounce)+SessionEnd+PreCompact; el export corre DETACHED (nohup + lock por-sid) → no se ahoga en los transcripts grandes (transcripts de cientos de MB). El MOTOR (`session-export.js`) lo aporta el brain; la mitad "sembrar" es `brain/sesiones-master/seed.sh`. |
| `checkpoint-mecanico.sh` | PreCompact 🔔 Automático | **El 80% del checkpoint a CERO tokens de modelo:** en el MISMO evento que `exportar-sesion-master` (mismo `transcript_path`), corre DETACHED (nohup + lock por-sid) el extractor `bin/checkpoint-mecanico.js` — lee el transcript en streaming (memoria acotada, medido ~130-190 MB de pico sobre un transcript de 756 MB) y saca, sin criterio: archivos tocados (Write/Edit/NotebookEdit), skills invocadas, mensajes de **`git commit` en TODAS las formas que la norma del equipo obliga** (`-m`, `-F -`+heredoc, `-F <archivo>` con marca honesta de "no recuperable") **y las integraciones por squash del foro** (`gh pr merge --subject`, `glab mr merge --squash-message`) — deduplicadas, y sin colar como commit real la prosa/código que solo MENCIONA un patrón de commit (exige arrancar tras un separador de shell), ramas/cwds vistos, los archivos escritos **desde Bash** (redirección/`tee`, heurística declarada aparte — en modo auto casi nada pasa por Write/Edit: medido 0 vs 45 en el tramo vivo de un master real; descarta destinos con una variable `$VAR` sin expandir en vez de inventar la ruta) y los últimos mensajes del usuario VERBATIM, **filtrando la plomería del harness** (`<local-command-*>`, `<task-notification>`, `<command-name>`, `<system-reminder>`, `## Context Usage`, `/compact` pelón) para no atribuirle al usuario lo que no dijo. El top de comandos **excluye de verdad** la navegación/inspección (`cd`, `ls`, `grep`…) y las asignaciones de variable sin comando encadenado (despojando la asignación antes de clasificar). La CLAVE deja de ser "los 2 primeros tokens desde el inicio": un `cd <repo> &&`/`cd <repo>;` inicial (87 de 101 comandos del tramo medido) y los envoltorios `sudo`/`timeout N`/`command`/`env`/`nohup` se SALTAN antes de tomarla (`saltarCdEncadenado`/`despojarEnvoltorios`) — sin ellos, el primer token era casi siempre `cd` y `esNavegacion` descartaba la línea ENTERA, dejando un top honesto pero VACÍO de significado (4 entradas genéricas: dos invocaciones de intérprete, `mkdir -p`, `df -h`); la clave ahora toma la herramienta + hasta 2 tokens de subcomando (`tomarClaveConSubcomando`, corta en la primera flag/número/cadena-citada/operador) para que `gh pr merge`/`gh pr view`/`gh pr checks` no colapsen en una sola entrada. El top de escrituras-por-bash sigue priorizando el repo sobre `/tmp` sin ocultarlo del todo (tope: nunca más temporales que señal real), y descarta el cierre de una etiqueta (`<tag>/algo</tag>`) leído como redirección más la puntuación de cierre ajena (`archivo.md",`) pegada al destino, para no partir el conteo del mismo archivo en dos entradas. Los encabezados **"top N de M"** (escrituras Write/Edit, escrituras-por-bash, comandos) usan el largo REAL de lo renderizado, nunca `TOP_N` a secas. **Su ventana es el TRAMO VIVO** (desde la última frontera de `/compact`): con el archivo entero, los top-N los ganaba el trabajo VIEJO Y TERMINADO por volumen acumulado; lo histórico se cuenta aparte y etiquetado. Escribe (atómico, tmp+rename) `.claude/memory/hilo-mental-actual.andamio.md` — un SIDECAR que el skill `checkpoint` fusiona; nunca pisa `hilo-mental-actual.md` (eso lo sigue escribiendo el modelo, con juicio). El hook **no es el único productor**: el skill lo regenera con `checkpoint-mecanico.js --self --ensure` (la mayoría de los checkpoints NO vienen de un compact). `--self` YA NO falla cerrado por `CLAUDE_CODE_CHILD_SESSION` (medido: esa variable vale `1` también en el hilo principal, no distingue padre de hijo); en su lugar hace una VERIFICACIÓN POSITIVA por filesystem (sidecar de sub-agente más fresco que el transcript resuelto) y AVISA sin bloquear cuando la encuentra. |
| `barrer-ramas.sh` | SessionStart + PostToolUse/Bash 🔔 Automático | Da TRIGGER al barrido de ramas locales + worktrees ya integrados por DOS vías que comparten `limpiar-ramas.sh` **y** `limpiar-worktrees.sh` (mismo trigger, mismo detach): **(A) SessionStart** — al abrir sesión, ≤1× por `BARRER_RAMAS_HORAS` (def 24), backstop oportunista; **(B) PostToolUse/Bash AL PUNTO DE MERGE** — justo tras un `glab mr merge\|accept` / `gh pr merge` (lo detecta `acg_es_merge_mr`), que es cuando nace el zombie (squash → remota borrada → local `: gone`); debounce corto `BARRER_RAMAS_MERGE_DEBOUNCE` (def 30s) para no relanzar en una ráfaga. Ambas lanzan EN SEGUNDO PLANO, CONSERVAN todo trabajo sin integrar y NUNCA tocan la actual/base/`develop`/`main`/`Develop*`/`keep/*`; `limpiar-ramas` además borra la **rama REMOTA huérfana** que un squash-merge dejó colgando (fail-open sin red). Vías INDEPENDIENTES (B no toca el throttle de A → A sigue de backstop). Es el MECANISMO que dispara a los `script` `limpiar-ramas`/`limpiar-worktrees` (que nadie más ejecutaba → ramas y worktrees squasheados se acumulaban). |
| `delegacion-gate.sh` | PreToolUse/Task | Pide consentimiento de COSTO al reclutar un agente (ver modelo de costo abajo). En fan-out paralelo **coalesce** los asks (gratis/incluido): el 1er gate del lote pregunta, los hermanos pasan en silencio. |
| `delegacion-registrar.sh` | PostToolUse/Task | Materializa el "pregunta 1×": registra el consentimiento tras un `ask` aprobado. |
| `delegacion-comun.sh` | — (lib) | Librería compartida por el gate y el registrador (`source`). Clasifica el nivel de costo y arma la línea de estado de cuota. **No es un hook por sí sola.** |

Config del gate: **`hooks/agentes-costo.json`** (se copia a `~/.claude/`). Clasifica agentes por
regex y fija el umbral de ventana (`umbral_ventana_pct`, def 90).

### Antes repo-scoped/both, ahora GLOBAL (retiro del cerebro por-repo, 2026-11-01)

`sesion-inicio` y `recordar-cosechar` eran tier `both`/`repo` (viajaban por-repo); con "solo cerebro
global" pasan a `global` — se instalan en `~/.claude/hooks` como el resto y corren en toda sesión (dentro
de un repo git; fuera callan).

| Hook | Evento | Qué hace |
|---|---|---|
| `sesion-inicio.sh` | SessionStart | Reinyecta rama + norma de git + orden de leer la memoria al abrir/retomar sesión o tras compactar. (Complementa al global `rehidratar-hilo`: éste hace el hilo, aquél el ritual del proyecto.) |
| `recordar-cosechar.sh` | Stop | **ESPEJO automático e idempotente** del TaskList vivo → bloque fenced `<!-- espejo-tasklist -->` dentro de `.claude/memory/estado-proyecto.md` (serialización DURABLE del HUD que viaja por git). Determinista, SIN LLM; solo si el .md ya existe, no lo crea; solo toca ese bloque. Nunca bloquea. La maquinaria vive en la lib **`sincronizar-tasklist.sh`** (UN dueño; el skill `to-do` la EJECUTA para el sentido inverso bloque→HUD). **Sync bidireccional:** selección de carpeta robusta a la rotación de session_id, ANTI-CLOBBER (nunca pisa un bloque no-vacío con uno vacío) y reensamblado head/tail (sin `awk -v` multilínea, que falla en macOS). El NUDGE solo avisa cuando el sync movió ≥1 pendiente vivo. Regla quién-gana: durante la sesión manda el TaskList vivo (json→durable en el Stop); en los bordes (SessionStart/`/to-do`) manda la durable (el modelo re-siembra el HUD con las tools). **Ojo:** el harness NO re-renderiza el HUD si un proceso externo escribe los json → refrescar el HUD vivo solo es alcanzable vía el skill on-invoke, no por un hook. |

> **`precompact-volcar-estado.sh` se RETIRÓ** (PreCompact no puede inyectar contexto ni pedir acción): compactar sin perder el hilo lo cubren el skill `checkpoint` (escribe el hilo) + `rehidratar-hilo` (lo relee, con gate de frescura) + el watermark `aviso-contexto` (avisa antes del auto-compact).
> **5 hooks puramente advisory están retirados** — `recordar-dashboard`, `delegacion-reporte`, `recordar-orquestar`, `hud-stale`, `recordar-unificar-cerebro`. Su regla no se perdió: subió a norma en `brain/norms/global-claude-md.md` (secciones "Documentación = reflejo de la realidad", "Delegar a agentes", "Tu lista de TODOs es TU HUD", "Modelo MINI-DEVELOP"). MANIFEST los lista tier `retirado` (con motivo y fecha) para que `install-brain` los pode de máquinas viejas (y de repos con copias viejas vía `install-brain --limpiar-repo`).

> **`rama-vieja.sh` está retirado:** avisar del síntoma (una ramita rezagada) no es el trabajo —
> lo correcto es que los git-guards gobiernen el flujo para que no se acumulen ramas rezagadas en primer
> lugar. Es la primera LÁPIDA del tier `retirado` (ver abajo).

### Tier RETIRADO (lápidas — no despliega nada, solo lo PODA)

Un hook `retirado` en el MANIFEST es una **lápida**: el brain ya lo mató (su `.sh` se borró de
`brain/hooks/`), pero la entrada SE CONSERVA con dos columnas extra — fecha de retiro y motivo en pocas
palabras — para que quien lea el MANIFEST en un año entienda por qué murió sin abrir `git log`. Es la
única lápida que este repo permite: en el **código** un comentario-lápida está prohibido (para eso está
git); en un **MANIFEST que gobierna la instalación**, una lápida deja de ser narrativa y pasa a ser
**instrucción ejecutable** — la lista de qué podar.

Quitar un hook del MANIFEST a secas NO lo retira de las máquinas que ya lo tenían instalado (el `.sh`
copiado y su cableado en `settings.json` se quedan, disparando ya invisibles para el MANIFEST — el hueco
real que motivó este tier). Con `retirado`:
- **`install-brain.sh`** deriva la lista de retirados y, por cada uno, borra su `~/.claude/hooks/<n>.sh`
  y de-cablea SOLO esa entrada de `settings.json` — idempotente, conservador con hooks ajenos, y lo DICE
  cuando actúa (con el nombre y el motivo).
- **`install-brain.sh --limpiar-repo`** usa la MISMA lista de retirados (y el resto de nombres del cerebro)
  para limpiar un repo que trae copias viejas por-repo: de-cablea + borra el `.sh` + el sello, sin tocar lo ajeno.
- **Todo lector que clasifica por tier** (el widget, `verificar-cerebro.sh`, `drift-cerebro-comun.sh`, los
  drift-checks de `test-brain.sh`) filtra por tier EXPLÍCITO ({global}), así que un `retirado` no se cuela
  como hook vivo por construcción — no requieren cambio al agregar una lápida.

## Modelo de costo de delegación (3 niveles + ventana + consentimiento)

Reclutar un agente (`Task`) cuesta según su nivel, que resuelve `delegacion-comun.sh`:

- **gratis** — modelo local (regla `clase:"local"`), sin costo por token.
- **incluido** — Claude **dentro** de tu ventana de 5h (uso < `umbral_ventana_pct`): sin costo
  marginal (ya cubierto por la suscripción).
- **metered** — Claude en **overage** (ventana agotada), API externa de pago, o agente **desconocido**
  (default conservador → se trata como con costo).

El nivel es **window-aware**: se lee el `state.json` del daemon de cuota (fresco, < 30 min). El `ask`
muestra el estado real de tus ventanas, p. ej.
`Ventana 5h: 19% ($2.48 de $45; 3.7M tokens) · Semanal: 57% ($401/$4800)` (la semanal se omite si el
snapshot no la trae).

Cadencia del consentimiento:

- **gratis / incluido** → se pregunta **1× por computadora**, luego silencioso (registro en
  `~/.claude/delegacion-consentimiento.json`, clave `maquina`). Si la ventana se agota, el mismo
  agente pasa a `metered` (cambia la clave `nivel:firma`) → se vuelve a preguntar.
- **metered** → se pregunta **1× por workflow** (`session_id`), luego silencioso el resto del workflow.

Si el usuario NIEGA el `ask`, el `Task` no corre → `delegacion-registrar` no dispara → no se registra
nada (la próxima vez vuelve a preguntar). Sin `jq` o sin snapshot fresco → se trata como `metered`
(pregunta): fail-safe de gasto.

## Cómo probar

```sh
bash brain/test-brain.sh                    # todas; o: just test-brain
bash brain/test-brain.sh barrido hilo       # las de esos proyectos (carpetas de brain/tests/secciones/)
bash brain/test-brain.sh <ruta.sh>          # una sección
bash brain/skills/estandar-pruebas/correr-pruebas.sh   # solo lo que cambió desde que pasó aquí; con --integrar, lo mismo que corre el CI
bash brain/tests/suite-debian.sh            # todas en Debian (mawk, jq 1.6, stat de GNU): antes de cada release
```

No toca tu `~/.claude`: cada sección corre en su propio proceso, contra un `$HOME` falso que se borra al salir, y no depende
de lo que deje otra. Para agregar una prueba, pon un archivo en `brain/tests/secciones/<proyecto>/`: usa `ok "…"` y `bad "…"`
y lo que da `brain/tests/arranque.sh`. La última línea dice cuántas pasaron y cuántas fallaron; una sección que se corta, que
no probó nada o que llama algo que no existe cuenta como falla.

La **CI** (`.github/workflows/ci.yml`) repite en cada push/PR el `bash -n` de todos los `.sh`, el
`jq empty` de los `.json` y `shellcheck --severity=error`. El cerebro se auto-valida antes de
distribuirse.

## Instalar / desinstalar

```sh
# Instalar (idempotente; re-correr es seguro)
bash brain/install-brain.sh                 # Mac/Linux
pwsh -File brain\install-brain.ps1          # Windows (delega en bash brain/install-brain.sh)

# … o por el instalador maestro de la raíz (widget + cerebro):
./install.sh                # todo
./install.sh --no-brain     # solo el widget/daemon, sin el cerebro

# Desinstalar (idempotente; inverso EXACTO del instalador)
bash brain/uninstall-brain.sh
./uninstall.sh              # widget + cerebro
./uninstall.sh --no-brain   # solo el widget, deja el cerebro (y claude-session: lo usa el respaldo de masters)
```

`uninstall-brain.sh` quita los hooks globales, `agentes-costo.json`, la skill y el bloque de normas
de `~/.claude/CLAUDE.md`, y **des-cablea de `settings.json` solo las entradas que apuntan a esos
hooks** (deja intactas las demás, vía `jq`). **NO borra datos del usuario**: conserva el dashboard,
el registro de consentimiento de delegación y toda la memoria de proyectos.

## Con `just` (desde la raíz)

```sh
just install-brain      # bash brain/install-brain.sh
just uninstall-brain    # bash brain/uninstall-brain.sh
just test-brain         # bash brain/test-brain.sh
```
