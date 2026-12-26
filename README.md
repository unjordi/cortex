<sub>CLAUDE CODE · CEREBRO GLOBAL</sub>

# 🧠 cortex

[![CI](https://github.com/unjordi/cortex/actions/workflows/ci.yml/badge.svg)](https://github.com/unjordi/cortex/actions/workflows/ci.yml)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-cerebro%20global-d97757?style=flat-square&logo=claude&logoColor=white)](https://claude.ai/code)
[![macOS](https://img.shields.io/badge/macOS-000000?style=flat-square&logo=apple&logoColor=white)](#un-cerebro-tres-caras)
[![Linux](https://img.shields.io/badge/Linux-333333?style=flat-square&logo=linux&logoColor=white)](#un-cerebro-tres-caras)
[![Windows](https://img.shields.io/badge/Windows-0078D6?style=flat-square&logo=windows&logoColor=white)](#un-cerebro-tres-caras)
[![licencia](https://img.shields.io/badge/licencia-MIT-555?style=flat-square)](LICENSE)

A primera vista es **un widget**: una píldora de color en tu barra —de menú, bandeja o panel— que te
dice de un vistazo cuánto te queda de tu cuota de Claude Code, con su desglose de límites, modelos y
proyectos. Pero **crees que vienes por el widget y te llevas el tesoro**: un cerebro bien afinado y
aceitado —los guardarraíles, la gobernanza y las normas de Claude Code— que **viaja por git**,
**aplica en toda máquina**, se comunica cada vez mejor y **hace siempre el mejor equipo** contigo. 🧠

Un `install-brain.sh` y tu máquina queda con el candado puesto. Idempotente y agnóstico de OS
(todo corre bajo **bash**: macOS, Linux, Windows/Git Bash).

|  |  |  |  |
|:--|:--|:--|:--|
| **16** · hooks globales | **16** · skills | **450+** · checks verdes | **3** · plataformas |

> El cerebro **no es propietario**: no trae skills de proyecto (ni .NET, ni repos de empresa) — solo
> hooks agnósticos, normas y una skill genérica `cerrar-slice` que cualquier proyecto puede adoptar.

## Instalar

**Un solo comando, autocontenido** — jala las dependencias solo (con el gestor del sistema) + clona +
instala. No necesitas nada preinstalado salvo el gestor (`brew`/`apt`/`dnf`/`pacman`/`zypper`, o `winget` en Windows):

```sh
# Linux / macOS
curl -fsSL https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.sh | bash
```
```powershell
# Windows (PowerShell)
irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex
```

En Linux y macOS el bootstrap instala los prereqs que falten (git, `jq`, Node), clona el repo y corre el instalador
maestro (**cerebro + daemon + widget**). En Windows baja **un solo `.exe`** que trae todo adentro y se instala solo, sin
clonar ni compilar. Idempotente. Flags (Linux/macOS):
`curl -fsSL …/bootstrap.sh | bash -s -- --no-gui` (o `--no-brain`, `--no-claude-code`).

> **El widget mide tu uso de Claude Code (el CLI `claude`), no la app de escritorio.** El instalador
> también instala el CLI por ti (instalador nativo; sáltalo con `--no-claude-code`), pero el **login es
> tuyo**: corre `claude` y haz `/login` una vez. Sin sesión de Claude Code el widget solo muestra el
> fallback calibrado, no tu cuota real. (Tu suscripción Pro/Max sirve.)
>
> **Variables de entorno que el widget honra** (las mismas que Claude Code): `CLAUDE_CODE_OAUTH_TOKEN`
> (token de larga vida de `claude setup-token` — el widget lo usa directo, sin necesitar un login en
> este equipo) y `CLAUDE_CONFIG_DIR` (si moviste tu `.claude` de sitio, el widget lo busca ahí).

**O a mano**, si ya tienes los prereqs:

```sh
git clone https://github.com/unjordi/cortex && cd cortex
./install.sh                 # todo  ·  --no-gui (sin widget)  ·  --no-brain (sin cerebro)
```
Puerta por OS: **Linux (KDE o GNOME)** → `./install.sh` · **macOS** → [`macos/`](macos/) · **Windows** →
[`windows/`](windows/) (`pwsh -File windows\install.ps1`, con el SDK de .NET). **Prereq de los guardias: [`jq`](https://jqlang.github.io/jq/)**
(sin él los hooks **fallan abierto** y no se cablea `settings.json`).

## La jerarquía — de lo más duro a la sugerencia leve

El cerebro se ordena por *dureza*: arriba lo que te **bloquea** sin negociar; abajo lo que apenas
**sugiere**. Cada pieza sabe qué evento la dispara. Esta es, tal cual, la pestaña “Cerebro” del widget.
📍 **Versión navegable** (flowcharts por capa, renderizados aquí mismo): [`docs/mapa-cerebro.md`](docs/mapa-cerebro.md).

> **¿Por qué unos bloquean y otros no?** Es cosa del *mecanismo*, no del tema. Un **hook** es un script
> que el CLI corre SOLO, en un evento, **fuera de tu turno** → por eso puede **denegar** una acción (un
> push a `develop`, un cierre sin evidencia). Un **skill** lo ejecuta el modelo **dentro** de su turno:
> no puede bloquear nada, es una guía que invocas tú. De ahí la regla: los **dientes** (deny/block) viven
> en hooks; la **lógica** se comparte en libs `.sh`; los **nudges** (recordar, rehidratar el hilo) pueden
> tener un **gemelo skill** manual (`checkpoint` escribe · `rehidratar-hilo` lee) que sobrevive aunque un
> update del CLI rompa el hook.

```
🔒 Hooks Forzosos — hooks que bloquean (deny) · no negociables
├─ 💸 delegacion-gate          delegar al llegar al 90% de tu ventana 5h → pide tu OK
├─ 🛑 limite-gasto             sin ventana 5h Y sin overage (ambos agotados) → freno duro
├─ 🧵 forzar-checkpoint        Stop: frena el cierre del turno hasta invocar la skill checkpoint — al CRUZAR el 80%, 90% y 97% de GOV y, desde el 92%, en cada turno, o al entregar un /compact sin checkpoint reciente; con un loop activo pide checkpoint y seguir (tope configurable; + visible + sonoro); re-arma tras compact (GLOBAL)
└─ 🔎 forzar-revision          Stop: llega la entrega de un agente o de otra sesión y no se invocó la skill estandar-pruebas → frena el cierre del turno hasta que se invoque (tope de 3 por turno); al llegar se lo avisa a Claude (GLOBAL)

🔔 Automático — inyectan / recuerdan (no bloquean)
├─ ⏳ fondo-por-tiempo         comando Bash en primer plano que tarda más de 15 s (CLAUDE_FONDO_MS) → pasa solo al fondo y avisa al terminar (GLOBAL)
├─ 🖥️  entorno-maquina-guard    commit de algo machine-specific (aliases/rutas de $HOME/Rosetta/entorno-maquina.md) al .claude/memory/ del repo → avisa
├─ 🚧 no-bypass-deploy         correr el instalador/deploy a mano (install-brain.sh/deploy.sh, helm/kubectl apply -f, aun tras sudo/nohup/VAR=/source) en vez de la herramienta oficial (el widget) → avisa (fail-safe: no --dry-run/--help/CI)
├─ 🌳 proteger-arbol           git destructivo que orfanaría commits sin pushear → avisa (fan-out: usa worktree aislado)
├─ 🛡️  proteger-fuente-cerebro  editar la copia INSTALADA de un hook/skill que tiene fuente en el clon → avisa (se perdería en el próximo sync); + un Edit a settings.json que decablea un hook del cerebro o agrega un escape de guard → avisa (tu propio candado) (GLOBAL)
├─ 📖 leer-antes-de-editar     editar como-trabajar-con-<user>.md sin haberlo leído completo desde el último compact → bloquea hasta leerlo (LEER_ANTES_DE_EDITAR; GLOBAL)
├─ 🧹 barrer-ramas             al abrir sesión / al punto del merge barre en 2º plano ramas locales + remota huérfana + worktrees ya integrados (zombie squash-safe; throttle 24h) (GLOBAL)
├─ 💾 exportar-sesion-master   auto-export de las sesiones *-master a ~/.claude-sessions (o Drive); detached, sobrevive el cleanup de 30 días (GLOBAL)
├─ 🗂️ checkpoint-mecanico      PreCompact: extractor mecánico (streaming, 0 tokens) escribe el andamio del TRAMO VIVO a hilo-mental-actual.andamio.md (GLOBAL; el skill lo regenera con --self --ensure)
├─ 📝 delegacion-registrar     materializa el "pregunta una sola vez"
├─ 🧵 rehidratar-hilo          reinyecta hilo-mental-actual.md + el andamio (si es más fresco) al abrir/retomar/compactar (GLOBAL) — gate de frescura + edad
├─ 📈 aviso-contexto           al umbral ALTO del punto REAL de compact (80%/90% de donde corta el CLI, con tu override de %; % honesto, respeta autoCompactEnabled): VUELCA el checkpoint mecánico solito y ORDENA /checkpoint+/compact. No gotea (silencio bajo el umbral, 1 disparo + 1 escalada) (GLOBAL)
├─ 🧬 aviso-drift-cerebro      la copia GLOBAL del cerebro (hooks/libs/skills + el bloque de normas de ~/.claude/CLAUDE.md) quedó atrás de la fuente o se editó en vivo → aviso (warn-only, throttle propio por frente). El cerebro ya no viaja por-repo (solo global). Al moverse el cerebro, NUDGE a correr la DUPLA (suficiencia+coherencia; contra la firma si hay AGENTS.md, si no sugiere instanciarla) (GLOBAL)
├─ 🧭 sesion-inicio            reinyecta rama + norma + memoria al abrir (BOTH)
└─ 🌾 recordar-cosechar        espejo automático del TaskList vivo → bloque fenced en estado-proyecto.md (determinista, sin LLM) (BOTH)
      (💤 precompact-volcar-estado se RETIRÓ: PreCompact no puede inyectar; lo cubren 💾 checkpoint + 🧵 rehidratar-hilo + 📈 aviso-contexto.
       recordar-dashboard/delegacion-reporte/recordar-orquestar/recordar-unificar-cerebro/hud-stale están retirados: su regla
       vive en brain/norms/global-claude-md.md; MANIFEST los lista `retirado`.)

📜 Normas — reglas que Claude se autoimpone (CLAUDE.md)
├─ 🎯 Definition of Done       verde técnico ≠ Done/Listo/Ya Quedó; exige QA o un OK explícito
├─ 🪞 Doc <= realidad          cambió algo → su doc se actualiza en la tanda
├─ 🌿 Flujo de git             ramita → MR → develop; main es release-only
└─ 💰 Costo de delegación      gratis / incluido / con costo, según tu cuota

💡 Skills — opt-in, las invocas tú
├─ 📦 cerrar-slice             build+tests+memoria al día + MR con resumen curado
├─ 💾 checkpoint               vuelca el HILO a memoria para compactar sin perderlo (proactivo)
├─ 🗂️ to-do                    carga la interfaz de tareas del harness desde el backlog durable (estado-proyecto.md)
├─ 💧 rehidratar-hilo          relee el HILO a mano (gemelo del hook; respaldo si un update del CLI rompe el auto-rehidratado)
├─ 🛟 reconstruir-contexto     RED DE EMERGENCIA cuando el checkpoint quedó pobre y /compact fundió el hilo: excava andamio→backlog→transcript y cierra re-volcando con checkpoint
├─ 🗺️ diagramar                diagramas por destino: draw.io por defecto (skill oficial drawio) · Mermaid en .md versionado (verse en GitHub)
├─ 🧪 estandar-pruebas         estándar único de pruebas: el caso de uso de una persona, firmas R1–R11, auditar prueba por prueba con registro, revisión semántica de CADA ítem, pasada de limpieza
├─ 🔬 auditar-proceso-algoritmo  auditor experto read-only (proceso industrial + algoritmo) → hallazgos priorizados; se alimenta de los flowcharts de diagramar
├─ 🩺 auditar-coherencia-cerebro fan-out read-only sobre el PROPIO cerebro (guards+flowcharts+doc): evasiones/huecos/drift, verificado por ejecución → loop hasta converger; modo-cerebro de auditar-proceso-algoritmo
├─ 🧪 auditar-suficiencia-operativa  ¿ALCANZA la doc para HACER el trabajo sin romper nada ni re-investigar? tareas reales ✅/⚠️/❌ con archivo:línea + RE-auditar tras arreglar
├─ 🧬 auditor-semantico        ¿el código HACE lo que queremos? Capa 1 checks deterministas (scripts/, gratis, en CI) + Capa 2 criterio LLM sobre invariantes-semanticos.yml; motor genérico, catálogo por-repo
├─ 📐 canonizar-cerebro        DUEÑO del ciclo de vida del cerebro de un proyecto, 4 modos sobre 1 maquinaria: sembrar (nace nativo, sin symlinks) · canonizar (firma-árbol: git mv a dom-/dev-/ux-/qa-, verifica 1:1 con verificar-firma-canonica.sh) · consolidar (dupla → positivar → desinflar → convergencia → FIRMA) · reconciliar (semanal, minis de devs → develop)
├─ 🪶 desinflar-memorias       adelgaza un árbol de memorias sin perder lecciones: la narrativa se colapsa a su lección, los mitos descartados se mudan al cementerio.md (una lápida por ID content-hash 🪦#<id>)
├─ ☀️ positivar-doc                  reescribe answer-first: 'ESTO SÍ' (método correcto) antes del 'ESTO NO'
├─ 🎓 investigar-dominio             ponte experto en un dominio (fan-out DOC-FIRST) → memorias durables + skills
├─ 📚 construir-missing-manual       fabrica el manual/wiki de referencia exhaustivo que no existe (fan-out que investiga 1× y hornea) → artefacto consultable OFFLINE
├─ 🚚 reubicar-master                muda una sesión master COMPLETA a otro repo (brain-master → cortex) sin residuo: transcript+cwd, cerebro, slug y refs atómicas
├─ 🛰️ coordinar-claudes            coordina otros masters en nombre del usuario: despierta (desde los transcripts, no masters.json) · encarga la cola · vigila (commit/colgado/muerto) · destraba · verifica con evidencia · releva OKs del usuario
├─ 🔍 zoom-screenshot                recorta y amplía regiones de una captura (ffmpeg) para leer texto fino ilegible
├─ 🔩 ingenieria-inversa-gui-db-navegador  ingeniería inversa de app legacy GUI+BD: driving la UI vía navegador + diff de la BD antes/después = doc con evidencia real
├─ 📕 markdown-a-pdf                 convierte .md a PDF pulido y distribuible vía md-to-pdf (npx, sin instalar) con el gotcha de --css y QA visual real
├─ 📗 md-a-tex-pdf                   convierte .md a LaTeX (.tex) + PDF de imprenta con pandoc + tectonic: formato en un .sty, diagramas mermaid/dot, recuadros; conserva el .tex
├─ 🧩 reverse-engineer-anything      ingeniería inversa de binarios, apps y bundles con el servidor MCP REA (de morluto/rea, MIT)
├─ 🕹️ control-gui-remota-por-ssh     ver/operar una GUI remota por SSH sin VNC/RDP — screenshot/click/teclado DPI-aware; Windows·Linux·Mac completos (multi-monitor + captura por-ventana)
├─ 🔁 mandato-loop                   el MOLDE para redactar un mandato de `/loop` de épica/lote (cómo se redacta + el bloque text con todas sus secciones)
└─ 🌙 turno-nocturno           protocolo del turno de noche: eco del contrato, decide-dentro-de-la-cerca, grants durables a disco
```

El cerebro vive **SOLO en global por máquina** (decisión 2026-11-01, "solo cerebro global"): los
hooks/libs/skills se instalan una vez con `install-brain.sh` en `~/.claude/` y aplican a TODA sesión de
esa máquina. **NO viajan por-repo** — un repo no lleva copias de los hooks del cerebro ni su cableado en
`.claude/settings.json`. Lo que sí vive en el `.claude/` de cada repo es el PROYECTO (su memoria, estado,
bitácora, hilo, skills propias e identidad); eso viaja por git, los guards no. `aviso-drift-cerebro`
avisa —warn-only— cuando la copia GLOBAL instalada quedó atrás de la fuente o se editó en vivo.

La marca `.claude/repo-compartido` sobrevive pero con un **solo** rol: declara un repo COORDINADO para
que la regla de auto mode pida tu OK al integrar a `develop` —salvo que haya un grant permanente en su
`autorizaciones-vigentes.local.md`— (un repo sin la marca es PERSONAL y mergea `develop` sin fricción).
Ya no tiene que ver con el cerebro.

Para migrar un repo que todavía trae copias viejas del cerebro (antes de "solo cerebro global"),
`install-brain.sh --limpiar-repo [<root>] [--apply]` las retira de ESE repo: los hooks/libs del cerebro
(`.sh` + su cableado en `settings.json`/`.local`), el sello `.brain-version` y las skills del cerebro —
SOLO las del ledger `.claude/skills/.brain-skills` o del MANIFEST cuyo CONTENIDO coincide con la fuente
(una que difiera se REPORTA, no se borra). NUNCA toca entradas ajenas (hook propio, permissions), las
skills propias del proyecto ni la memoria/estado. DRY-RUN por default; con `--apply` muta y respalda lo
quitado. Si no puede respaldar algo o editar un `settings.json`, se detiene sin quitarlo y sale con error; y se niega a correr
sobre la instalación global (`~/.claude`). Se corre en cada repo y se commitea por SU flujo de git.

El cerebro **se autoprueba**: [`brain/test-brain.sh`](brain/test-brain.sh) corre cientos de checks (el número exacto lo imprime la suite) contra un
`$HOME` aislado, y la CI repite `bash -n` + `jq empty` + `shellcheck` en cada push. Tras un fan-out,
el helper [`limpiar.sh worktrees`](brain/hooks/limpiar-impl-worktrees.sh) (dispatcher: `brain/hooks/limpiar.sh`) barre los worktrees de ramas ya
mergeadas y deja anotado en la bitácora el pendiente de los que sigan vivos; y
[`limpiar.sh ramas`](brain/hooks/limpiar-impl-ramas.sh) barre las **ramas locales** ya integradas (antídoto
a la acumulación de ramitas squasheadas: el squash rompe `git branch -d` y `fetch --prune` no toca
locales) y, si tras borrar la local su **rama REMOTA** aún cuelga (un MR squash-mergeado sin
`--delete-branch`), la borra también (fail-open sin red). En una **segunda pasada** examina además las
ramas **remotas SIN contraparte local** —las que el fan-out en worktrees efímeros, otra máquina o un
`branch -D` suelto dejan vivas en `origin`, invisibles al recorrido de `refs/heads`—: borra las que una
señal POSITIVA squash-safe demuestre integradas (y solo si su punta sigue siendo la que evaluó), y las
que traen trabajo sin integrar las CONSERVA y las NOMBRA. Escape: `LIMPIAR_RAMAS_SIN_REMOTAS=1`. Ambos comparten la lógica "zombie"
([`ramas-zombie.sh`](brain/hooks/ramas-zombie.sh)) → una sola definición de "mergeada", y `barrer-ramas`
los lanza a **ambos** (ramas + worktrees) en el mismo trigger. `limpiar.sh ramas` además REPORTA (nunca
borra) las ramas de fan-out abandonadas (convención `worktree-agent-*`, sin worktree vivo, viejas y sin
integrar): una vez por punta a la bitácora del repo, para que un humano decida.

Más allá de ramas/worktrees git, [`limpiar.sh residuo`](brain/hooks/limpiar-impl-residuo.sh) barre el resto
del residuo de housekeeping que nadie más podaba (queja real, 2026-09: *"qué pasa con lo que deja
detrás... no todo eran ramas con worktree"*): los respaldos del skill de mudanza (`reubicar-backups/`,
antes SIN poda alguna), los logs/stamps de `barrer-ramas` acumulados por repo visitado, y las cachés de
corta vida de `analizar-comando-git`. Retención **por EDAD, nunca por cantidad** (un respaldo existe
para recuperar un desastre; podar "los primeros N" botaría el único bueno tras una ráfaga). Corre
standalone con `--dry-run` para previsualizar, o enganchado a un programado (LaunchAgent/cron) de housekeeping.

### 🗺️ El mapa del cerebro — fuente de verdad visual

[`docs/mapa-cerebro.md`](docs/mapa-cerebro.md) es el **mapa navegable** del cerebro (Mermaid, se
renderiza nativo en GitHub — no hace falta Graphviz ni yEd para *verlo*): un flowchart por capa
(flujo de git y sus guards · ciclo del hilo/contexto · delegación y fan-out · tiers del `MANIFEST`),
**fieles a la lógica real de los `.sh`**, más las 📜 **normas** que hacen cumplir y la leyenda con este
mismo árbol.

Es **doc de record** (norma *doc = realidad*): si cambia un hook/norma/skill —alta, baja o cambio de
lógica— se actualiza `mapa-cerebro.md` **en la misma tanda**, igual que este árbol y el conteo de
checks de `test-brain.sh`. Para el mapa *editable a mano* (draw.io, con `bin/dot2drawio.py`) el flujo va por el skill `diagramar`;
`docs/mapa-flujos.dot` (maestro único en Graphviz) está retirado.

## Lo que lo hace vivo — se refleja, se cura, se actualiza

El widget no dibuja un póster estático: **lee tu `~/.claude` real** y actúa sobre lo que encuentra.

<p align="center"><img src="screenshots/cerebro.png" alt="La pestaña Cerebro" width="360"></p>

- **🪞 Se refleja** — lee qué hooks están presentes y cableados, qué normas y skills tienes, y pinta
  el estado real de cada pieza. De cara al usuario, binario: **verde = bien, rojo = falta algo**.
- **🩹 Se cura** — ¿falta una pieza? Un botón corre el `install-brain.sh` empaquetado en la app y
  re-lee — el cerebro se completa solo, sin abrir la terminal.
- **⬆️ Se actualiza** — cada build embebe su versión, consulta `commits/main` en GitHub y ofrece un
  banner que hace **fast-forward y reinstala**. Fail-open, y **nunca te deja sin widget**.

Esas dos señales viven también en la **barra de menú**, sin abrir el popover: una **flecha** cuando hay
versión nueva y una **cruz** cuando al cerebro le falta una pieza — legibles en barra clara u oscura
(tamaño real `1×` y ampliado `4×`):

<p align="center"><img src="screenshots/indicador-barra.png" alt="Indicador de la barra de menú: flecha naranja (hay versión nueva) y cruz roja (falta curar el cerebro), en barra clara y oscura" width="680"></p>

<!-- Regenerar esta imagen desde el PillImage.swift actual: bash macos/tools/indicador-preview/render.sh -->

## El widget — la cara del cerebro

Un daemon en segundo plano consulta el endpoint OAuth `/usage` de Anthropic y una GUI nativa muestra
una píldora de color (verde → ámbar → rojo conforme te acercas al tope); clic para el desglose. Los
mismos datos que `/usage`, en tu escritorio, desde cualquier lado. Las pestañas comparten el riel:

| | |
|---|---|
| ![Resumen](screenshots/resumen.png) | ![Límites](screenshots/limites.png) |
| **Resumen** — sesiones, mensajes, tokens, rachas, hora pico, modelo favorito, costo API-equiv y el heatmap diario. | **Límites** — ventana de 5 h y semanal, caps por-modelo, y el **gasto real de bolsillo** (spend / overage). |
| ![Modelos](screenshots/modelos.png) | ![Proyectos](screenshots/proyectos.png) |
| **Modelos** — barras apiladas por día + una fila por modelo (tokens in/out, %). | **Proyectos** — barras apiladas por día + una fila por carpeta de proyecto (tokens in/out, %). Desde aquí **renombras** una sesión (con su contexto + un botón "Sugerir nombre") y la **mueves** a otro proyecto. |

## Cómo funciona

`./install.sh` es un solo instalador maestro idempotente; el daemon y el widget van
**intencionalmente separados**; la pestaña **Cerebro** es el puente de vuelta al cerebro:

```
  ┌────────────────────────────────────────────────────────────────┐
  │  ./install.sh   —  un solo instalador maestro, idempotente       │
  └──────────────┬─────────────────────────────────┬────────────────┘
                 │ cerebro (install-brain.sh)       │ daemon + widget
                 ▼                                  ▼
  ┌───────────────────────────┐   ┌────────────────────────────────┐
  │  ~/.claude   (EL CEREBRO)  │   │  cortex-fetch (daemon)   │
  │  hooks/ · settings.json    │   │  systemd / launchd · piso 5 min │
  │  CLAUDE.md · skills/       │   │  bash + jq + curl(OAuth) +ccusage│
  └───────────▲───────────────┘   └────────────────┬───────────────┘
              │ refleja + cura 🩹                   │ escribe
              │  (install-brain.sh)                 ▼
              │                    ┌────────────────────────────────┐
              │                    │  ~/.cache/cortex/         │
              │                    │    state.json · stats.json      │
              │                    └────────────────┬───────────────┘
              │                                     │ lee cada 10 s
  ┌───────────┴─────────────────────────────────────▼──────────────┐
  │  EL WIDGET  (la cara del cerebro)  —  KDE · macOS · Windows      │
  │  píldora  +  popup: Límites · Resumen · Modelos · Proyectos · 🧠  │
  │  🧠 Cerebro refleja el cerebro · 🩹 lo cura · ⬆ se autoactualiza  │
  └─────────────────────────────────────────────────────────────────┘
              ▲ autoupdate:  mira GitHub main  →  git ff + reinstala
```

El **timer impone el piso de 5 min** a nivel del OS (la API de Anthropic avisa si sondeas de más), así
que es la única fuente de cadencia. El widget es una vista pura de `state.json`/`stats.json` (re-leída
cada 10 s), salvo la pestaña Cerebro, que lee `~/.claude` directo para reflejar el cerebro.

**Los porcentajes** salen del endpoint OAuth `/usage` (idénticos a `/usage`, `basis:"oauth"`). Si el
fetch OAuth falla (red caída, login expirado, sin cuenta en el CLI), el estimado por costo **NUNCA**
pisa una lectura real: el widget muestra la **última lectura oauth** marcada `stale:true` con su cuenta
y antigüedad; si no hay lectura previa, dice "no hay dato" (no inventa). El estado de autenticación
viaja en `state.json` (`auth.state` = `ok`/`expiring`/`expired`/`no_credentials`) para que el widget
avise con botón de re-login en vez de dejar de funcionar en silencio. Los montos en dólares (vía
[ccusage](https://github.com/ryoppippi/ccusage), solo en modo oauth) son costo **API-equivalente** (lo
que pagarías por token), no tu factura — una señal de "cuánto me ahorra el plan".

## Opcional: el broker de terminal (apagado por defecto)

Además del daemon de cuota, cortex puede servir **un shell de esta máquina** por un socket unix
(`$XDG_RUNTIME_DIR/axon/term-broker.sock`, `0600`) y por `127.0.0.1:8799`, para que un cliente en
contenedor (el widget de Terminal de Odysseus, vía axon) dé la computadora real y no el interior del
contenedor — la capacidad detrás de un contrato acotado, en vez de un agujero en el aislamiento
(`--pid=host`, `docker.sock`). El socket no es un extra: un contenedor **no alcanza** un bind a
loopback del host, y abrir el puerto a la red sería exponer ejecución de comandos arbitrarios.

Es **opt-in y solo Linux**, porque el precio es real: un servicio `Type=simple` vivo 24/7 y padre de
tus shells (cortex deja de ser solo un recolector periódico), y **quien tenga el token puede correr
cualquier cosa como tú**. Por eso: nada se instala sin la bandera, el token lo **genera** el
instalador (`0600`, nunca uno por defecto ni horneado en el repo), y nada queda expuesto a la red.

```sh
./install.sh --con-term-broker
```

**Lee [`docs/term-broker.md`](docs/term-broker.md) antes** — postura de seguridad, el cambio de
perfil del repo, cómo se comparte el token y cómo se revierte.

## Un cerebro, tres caras

El mismo cerebro y la misma pestaña, nativos en cada sistema — porque los guardarraíles no deben
depender de en qué te toque trabajar.

| OS | GUI | Detalle |
|---|---|---|
| 🍎 **macOS** | app de barra de menú (Swift) | [`macos/README.md`](macos/README.md) — agente `launchd` |
| 🐧 **Linux** | widget KDE Plasma 6 (QML) · extensión GNOME Shell 48–50 (GJS, en port: [`src/gnome-extension/`](src/gnome-extension/)) | [`src/README.md`](src/README.md) — timer `systemd --user`, ajustes y diagnóstico |
| 🪟 **Windows** | app de bandeja (WinForms, .NET) | [`windows/README.md`](windows/README.md) — `.exe` self-contained, sin bash/jq |

## Contribuir al cerebro

Las piezas por dentro (el tier `global` de cada hook —el único vivo: el cerebro vive solo en global—
más el tier `retirado` que marca una LÁPIDA en el MANIFEST para que install-brain pode de las máquinas
que la tenían instalada— cómo probarlas, instalar/desinstalar el cerebro suelto) viven en
**[`brain/README.md`](brain/README.md)** — la doc para contribuidores. Sumar un
guardrail o cortar un release está documentado en las skills del repo:
[`agregar-hook-cerebro`](.claude/skills/agregar-hook-cerebro/SKILL.md) y
[`publicar-widget`](.claude/skills/publicar-widget/SKILL.md).

## Desinstalar

```sh
just uninstall                   # widget + daemon
bash brain/uninstall-brain.sh    # el cerebro (idempotente; conserva tus datos)
```

`uninstall-brain.sh` quita los hooks globales, la config, la skill y el bloque de normas de
`~/.claude/CLAUDE.md`, y des-cablea de `settings.json` solo sus propias entradas — nunca toca tu
memoria, dashboard ni registro de consentimiento.

## Créditos

Nació de [`fuziontech/cortex`](https://github.com/fuziontech/cortex) (MIT),
restyleado según [`FelixDes/claude-kde-usage-widget`](https://github.com/FelixDes/claude-kde-usage-widget),
y luego crecido de "un widget de cuota" a "un cerebro portable de Claude Code con cara de widget".
Licencia **MIT** (ver [LICENSE](LICENSE); copyright original de fuziontech, conservado).

El cerebro del ícono deriva del emoji 🧠 de [Noto Emoji](https://github.com/googlefonts/noto-emoji)
de Google (Apache-2.0); el fondo grafito y el asterisco naranja son propios. Ver [NOTICE](NOTICE).
