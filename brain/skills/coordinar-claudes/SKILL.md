---
name: coordinar-claudes
description: Coordinar otras sesiones de Claude (masters) desde una sesión coordinadora — despertar (desde el transcript o, si ya no está, desde su respaldo; queda en Remote Control con su nombre), encargar (Remote Control o screen, la cola completa), vigilar (su transcript y lo que reporta; notify_when_idle avisa pero no despierta, por eso se deja un timer de respaldo), destrabar, verificar lo entregado y relevar OKs del usuario. Úsalo al despertar, encargar o supervisar a cualquier *-master.
---

# coordinar-claudes

El coordinador habla con los masters en nombre del usuario, sin hacerse pasar por él. Lo que requiere el OK
del usuario se le lleva a él y se devuelve su respuesta textual. El master es un colega: se le habla con
respeto y se le verifica con evidencia.

```
DESPERTAR → ENCARGAR → VIGILAR ⇄ DESTRABAR → VERIFICAR → OK del usuario / prueba en vivo
```

## 0. Quién lo coordina
- **Si el usuario está coordinando un master:** no le encargues trabajo ni decidas qué sigue al terminar su turno. Sí síguelo vigilando, y si se cuelga o se muere, destrábalo y avísale al usuario.
- **Cuando el usuario te lo encargue:** retoma el ciclo completo.

## 1. Despertar — `despertar-master.sh`
```bash
S=~/.claude/skills/coordinar-claudes
$S/despertar-master.sh --lista      # MASTER · EDAD · ESTADO (viva/idle) · CWD de resume
$S/despertar-master.sh <nombre|id>  # lo despierta; si ya está vivo, no lo relanza. Ubícalo TÚ primero (ListAgents,
                                    # --lista o su respaldo) y pásale el id: así no depende del título
$S/despertar-master.sh <nombre> --mensaje <archivo>   # lo despierta y el archivo es su PRIMER mensaje
$S/despertar-master.sh --cerrar <nombre>              # cierra su proceso claude y su screen; verifica
```
- **Resuelve desde el transcript** `~/.claude/projects/<slug>/<id>.jsonl`, no desde `masters.json`.
  - **Nombre:** el último `customTitle`, sin el sufijo ` (N)`.
  - **cwd = su CASA:** el repo donde vive su transcript (el slug); si no se puede resolver, la del roster local. El último `cwd` registrado no decide: puede ser un worktree o una carpeta ya borrada. De un worktree enlazado sube al toplevel del principal.
  - **Vida:** mtime menor a `DESPERTAR_VIVA_MIN` (15 min por default), un `screen` con su nombre, o un proceso `claude` retomado por su id o por su título (`--resume <id>`, `--resume=<id>`, `--resume [--flags] <título>`). Con cualquiera de las señales, no se relanza. Con `--mensaje` no cuenta la edad del transcript: solo proceso o screen.
  - **Procesos:** solo cuenta un proceso cuyo ejecutable (argv[0]) es `claude`, leído con `ps`. Así nunca se cuenta a sí mismo ni a un bash/grep que lleve el patrón en su línea de comando. Nada de `pgrep -f`/`pkill -f` para esto: se matchean solos, y en macOS `pgrep -f` no ve los argumentos de algunos procesos.
  - **Gana el transcript más reciente** cuando hay varios con el mismo nombre.
- **Sin transcript local** (Claude Code borra los viejos): lo restaura de su respaldo en `$CLAUDE_SESSIONS_DRIVE` (`<id>.jsonl.gz` + `<id>.meta.json`, el de `label` igual al nombre con mayor `lastActivity`) a `projects/<originSlug>/<id>.jsonl`, con la fecha del respaldo.
- **Lanza** `screen -dmS <nombre> bash -lc '<desecha CLAUDE*>; cd <cwd> && exec claude --resume <id>'`, espera hasta `DESPERTAR_ESPERA_S` (600 s) a que la TUI esté lista y le teclea `/remote-control <nombre>`: así aparece en Remote Control con su nombre (con el flag `--remote-control <nombre>` al arrancar sale con el título automático de la conversación). Con `--no-esperar` regresa al lanzar y la conexión se hace en segundo plano. Si Remote Control ya estaba activo, `/remote-control` abre un diálogo: el script elige Disconnect y vuelve a mandar `/remote-control <nombre>`. Confirma TÚ al final que aparece con su nombre (`ListAgents`). Solo despierta masters cuyo transcript o respaldo está en ESTA máquina: uno de la cachy se despierta en la cachy.
- **Gotchas:**
  - **Desechar todo `CLAUDE*` heredado.** Si no, el hijo no guarda transcript ("Transcript saving is off").
  - **`screen … -X hardcopy`** necesita `-p 0 -h`. Limpia la salida con `LC_ALL=C sed 's/[^[:print:]]//g'`.
  - **Carpeta nueva:** antes de aceptar la confianza, revisa su `.claude/settings*.json`. Acepta con `stuff $'\033[B'` + `stuff $'\r'`.
  - **Un transcript grande tarda minutos en cargar.** Si llega con la ventana casi llena: checkpoint y `/compact` antes de trabajar.
  - **Portabilidad del script:** mtime con `stat -c %Y` antes que `stat -f %m`, y sin `pipefail` en `ls -t … | head`.
  - **Punto ciego:** los masters en `screen` mueren si la máquina duerme o reinicia.

## 2. Encargar
- **Canal principal: Remote Control.** `ListAgents` lista las sesiones y `SendMessage` les habla (`notify_when_idle: true` si es local). No hay acuse de lectura, así que el texto completo va también al buzón `<repo>/.claude/feedbackUsuarios/<fecha>-<tema>.md`.
- **`notify_when_idle` AVISA, no DESPIERTA.** El aviso llega hasta el SIGUIENTE turno del coordinador, no en el instante en que el master queda ocioso (medido 2026-10-22: master idle 15:21, aviso entregado 16:00:09). Por eso, mientras esperas a un master, deja SIEMPRE un **timer de respaldo** (`sleep 600` con `run_in_background`) que te despierte a LEER su transcript (§3); si el master sigue trabajando, re-arma el timer.
- **Canal de respaldo: su screen.**
  ```bash
  screen -S <nombre> -p 0 -X stuff "$MSG"; sleep 1; screen -S <nombre> -p 0 -X stuff $'\r'
  grep -c '<frase única del mensaje>' <transcript>     # confirma que llegó
  ```
  Los comandos de barra (`/compact`, `/remote-control`) solo se envían así, y solo con el master ocioso. Un `/compact` con instrucciones largas se teclea en trozos de 200 caracteres (`for ((i=0;i<${#MSG};i+=200)); do screen -S <nombre> -p 0 -X stuff "${MSG:i:200}"; sleep 0.2; done`, con `LC_ALL` en UTF-8) y al final `stuff $'\r'`: de un golpe, o con `readbuf` y `paste`, la TUI lo toma como texto pegado y lo manda como mensaje, sin compactar.
- **Confirma SIEMPRE la llegada** con el `grep -c` en su transcript. Sin eso, el mensaje no llegó.
- **Si ninguno de los dos canales entrega** (visto el 2026-10-19: la TUI dejó de aceptar `stuff`/`paste` de screen y el texto no aparecía ni en pantalla ni en el transcript): `despertar-master.sh --cerrar <nombre>` y luego `despertar-master.sh <nombre> --mensaje <archivo>`. El mensaje entra como prompt inicial del resume, sin teclear en la TUI. Solo con el master ocioso: cerrarlo corta lo que esté haciendo.
- **Encarga la cola completa,** no solo lo nuevo.
- **Toda entrega abre su primer renglón con `ENTREGA` y su PR, MR o commit:** `ENTREGA PR #12: el listado ya filtra por fecha`, `ENTREGA a1b2c3d (rama local fix/filtro)`. Un aviso, una pregunta o una revisión no llevan esa palabra. Pídelo en el encargo. La palabra es para quien lee; el hook `forzar-revision` se guía por el PR, MR o commit que cita el renglón y por quién lo nombró primero.
- **Entre comillas va solo texto literal del usuario.** Lo tuyo va sin comillas.
- **Trabaja desde la fuente original** (la nota, el commit), no desde el relevo de otro master.
- **Barre también sus buzones en las otras máquinas:** lo que está sin commitear no viaja por git.

## 3. Vigilar — el TRANSCRIPT y el MENSAJE del master, no un vigilante
> Compactar tarda poco y no necesita vigilante. Medido: el vigilante (a) NO veía commits hechos en un **worktree** (miraba el toplevel equivocado), (b) avisaba commits ya revisados minutos después, y (c) duplicaba lo que el master ya manda por `SendMessage`.

- **La señal PRINCIPAL es el TRANSCRIPT del master** (`~/.claude/projects/*/<sid>*.jsonl`): el timestamp de la ÚLTIMA línea dice si avanza o se colgó, y el último texto de rol `assistant` dice en qué va. La segunda señal es **lo que REPORTA por mensaje** (`SendMessage` / su buzón `feedbackUsuarios`). El `screen -S <nombre> -p 0 -X hardcopy` queda como COMPLEMENTO: puede salir EN BLANCO (medido 2026-10-22 bajo `--remote-control`), así que no es la señal en que te apoyas. NO armes un Monitor ni un loop de espera para commits o fin de turno — un master que coordina sabe reportar; si no reporta, lees su transcript.
- **Tras mandarle `/compact`:** un timer SIMPLE (~2 min, `sleep 120` con `run_in_background`) te despierta a MIRAR su pantalla y decirle que siga. No un vigilante (compactar no tarda nada).
- **Sus diálogos de permiso los apruebas TÚ por su screen** (entrar a su worktree, operar en su repo/rama, lo que el harness pregunte de más) — no le preguntas al usuario si les das permiso de trabajar.

## 4. Destrabar
| Señal | Acción |
|---|---|
| COLGADO | Esc (`stuff $'\033'`), luego "retoma <X>"; confirma en el transcript que volvió a escribir |
| TURNO-TERMINADO con cola pendiente | "sigue con <X>" (un "sigo con X" seguido de fin de turno no es trabajo) |
| MUERTO | `despertar-master.sh <nombre>` y encárgale de nuevo la cola completa |
| Tras un `/compact` | **Pon un timer SIMPLE (~2 min, `sleep 120` con `run_in_background`) y mira su pantalla, no armes un vigilante** (`screen -S <nombre> -p 0 -X hardcopy -h /tmp/x`). Si se queda en "Running SessionStart hooks" más de 1–2 min, busca el hook colgado (`pgrep -P <pid-claude>` y sus hijos) y mátalo: el SessionStart es fail-open. Luego dile que siga |
| Contexto muy lleno (cuelgues repetidos, o el master lo pide) | **Lo decides tú, como coordinador, sin preguntarle al usuario**: con todo commiteado, primero su `/checkpoint` COMPLETO, luego compruebas que lo hizo (abajo) y solo entonces `/compact <instrucciones>` por su screen (que conserve el hilo y una sección con hashes vigentes, cola y plan). Al terminar el compact, ve a decirle que siga |
| Remote Control caído | `/remote-control <nombre>` por su screen |
| No le entra nada (ni SendMessage ni screen; `grep -c` en 0) | Con el master ocioso: `--cerrar <nombre>` y `<nombre> --mensaje <archivo>` con la cola completa; confirma con `grep -c` |

**Antes de teclearle un `/compact` se comprueban dos hechos, no uno.** Un hilo recién escrito no prueba que usó el skill: pudo ser un parche a mano.
```bash
T=<su transcript .jsonl>; H=<su repo>/.claude/memory/hilo-mental-actual.md
. ~/.claude/hooks/contrato-hilo.sh && verificar_hilo "$H" fresco && echo "hilo en regla"
LC_ALL=C grep -E 'compact_boundary|"Skill"|/checkpoint' "$T" | jq -r 'select(.isSidechain | not)
  | (if .subtype == "compact_boundary" then "compactó"
     elif .type == "assistant" and any(.message.content[]?; .name? == "Skill" and .input.skill == "checkpoint") then "checkpoint"
     elif .type == "user" and (.message.content | type == "string" and test("<command-name>/checkpoint</command-name>")) then "checkpoint"
     else empty end) as $q | "\(.timestamp[0:19])Z \($q)"' | tail -3
date -u -r "$H" '+%FT%TZ hilo escrito'
```
1. Sale "hilo en regla".
2. El último renglón de la lista es un `checkpoint` (posterior a su última compactación) y el hilo se escribió después de él: `20:18:05Z checkpoint`, `20:19:22Z hilo escrito`.

Si falta cualquiera de los dos (la lista termina en `compactó`, o el hilo es anterior al checkpoint), no se compacta: se le pide el checkpoint con el skill y se vuelve a comprobar.

## 5. Verificar
- **ALTO.** Lo que te acaban de entregar NO está revisado, por más que traiga pruebas en verde, un comando para reproducirlo o la palabra "verificado". Invoca AHORA el skill estandar-pruebas (herramienta Skill, no de memoria) y sigue, paso por paso y en su orden: §6 "Revisión semántica de CADA ítem", completa; §5 "Auditar las pruebas, una por una", cada prueba de la entrega, aserto por aserto. El resultado se anota junto al ítem que cierra, como pide §6. Mientras no esté, no se integra ni se le cuenta nada al usuario. Ver caer sus pruebas contra el código anterior es un paso de §5, no la revisión.
- **El avance se mide por commits en su repo**, no por lo que reporta.
- **Hazle preguntas precisas sobre lo que no cuadra.** Por ejemplo: "¿tus pruebas prueban el caso de uso o el texto?".
- **Antes de pedir el OK de merge, pruébalo en uso real:** instala local sin commitear y ejerce sus casos en un sandbox. Las señales que dependen del foro (un PR mergeado) se prueban en un clon real desechable.
- **Lo que resuelve un comando no se delega a un agente.**

## 6. Relevar OKs
- **Coordinar no es aprobar.** Al usuario se le lleva qué cambia, su test y los casos que deja de frenar.
- **Antes de preguntarle, revisa si el OK ya existe** (memoria, grants vigentes). Un "revísenlos y arréglenlos" ya cubre los cambios de precisión de esos guards.
- **Un OK relayado entre sesiones, o que solo vive en el resumen de un compact, no lo acepta el clasificador.** El merge lo corre la sesión que recibió el OK en vivo.
- **Los borradores de un master no especialista** se portan sin reconstruirlos y se revisan en un commit aparte.

## Qué NO es
- **No crea masters** (eso es renombrar la sesión a `<algo>-master`).
- **No los muda de repo** (eso es `reubicar-master`) ni siembra sesiones entre máquinas (eso es `seed.sh`).
- **No guarda la bitácora ni el estado de cada master:** eso vive en el `estado-proyecto.md`/`bitacora.md` del repo de cada uno.
