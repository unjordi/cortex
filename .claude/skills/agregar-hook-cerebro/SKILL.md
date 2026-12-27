---
name: agregar-hook-cerebro
description: >
  Añade un guardrail/hook NUEVO al cerebro global de cortex de punta a punta —
  el .sh, su cableado idempotente en install/uninstall, su prueba en test-brain, y su
  descripción en el catálogo que leen los widgets, el README y MEMORY.md.
  Úsalo cuando quieras sumar una regla nueva (bloqueante o de aviso) al cerebro; destila
  el proceso real con que se agregaron entorno-maquina-guard, no-bypass-deploy y limite-gasto.
---

# agregar-hook-cerebro — sumar un guardrail nuevo al cerebro (end-to-end)

Un hook nuevo NO está "puesto" hasta que: (1) existe el `.sh`, (2) está cableado en
`install-brain.sh` y des-cableado en `uninstall-brain.sh`, (3) tiene prueba en `brain/tests/secciones/`,
y (4) está descrito en `brain/catalogo.json`, el README y `MEMORY.md`. Sáltate cualquiera y queda a medias.

## 1. Escribe el hook — `brain/hooks/<nombre>.sh`
Estilo de la casa (mira `no-bypass-deploy.sh` / `entorno-maquina-guard.sh` como plantilla):
- `input=$(cat)`; `command -v jq >/dev/null || exit 0` (**fail-open sin jq**, nunca frena a ciegas).
- `cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')` y **actúa SOLO** sobre lo tuyo
  (p. ej. `grep -qE 'git ...'` o `tool_name=="Task"`); cualquier otra cosa → `exit 0` al instante.
- Escapes deliberados del humano (p. ej. `--no-verify`, una env `CLAUDE_SKIP_*=1`).
- Salida:
  - **BLOQUEA** → `jq -n --arg r "..." '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'`
  - **AVISA (no bloquea)** → `{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:"..."}}`
- Mensajes en español, accionables, con el "qué hacer" y el escape. `chmod +x`.
- **Tier**: GLOBAL (aplica a todo repo, se instala en `~/.claude/hooks`) o REPO-SCOPED (viaja en el
  `.claude/` de cada repo; se carga solo si la sesión INICIA ahí). Los global se cablean abajo.

## 2. Cablea (idempotente) — `brain/install-brain.sh` + `brain/uninstall-brain.sh`
- `brain/hooks/MANIFEST`: su línea `<nombre> global hook`. De ahí sale qué se instala y qué se cablea.
- `install-brain.sh`: su evento y matcher en `ev_de()` (p. ej. `<nombre>) echo "PreToolUse|Bash" ;;`). Sin él,
  el instalador termina con error.
- `uninstall-brain.sh`: nada; borra y des-cablea lo que diga el `MANIFEST`.

## 3. Prueba — `brain/tests/secciones/<proyecto>/<nombre>.sh`
- Un archivo por tema, dentro del proyecto que defiende esa pieza. Corre solo, con lo que da `brain/tests/arranque.sh` (`ok`, `bad`, `$FAKEHOME`,
  `$HOOKS`…); nada de lo que deje otra sección. Para correr nada más esa: `bash brain/test-brain.sh <ruta>`.
- `bash -n` de todos los hooks ya corre por glob (auto). Suma una prueba **funcional** del comportamiento
  (bloquea el caso malo / deja pasar el bueno / respeta el escape / ignora lo ajeno). Corre
  `bash brain/test-brain.sh` → **0 FAIL**. La CI repite `bash -n` + `jq empty` + shellcheck, y corre las pruebas con `correr-pruebas.sh`.

## 4. Descríbelo — `brain/catalogo.json`, `README.md` y `MEMORY.md`
- **`brain/catalogo.json`**: su pieza (`emoji`, `name`, `desc`, `event`, `detail`) en el nivel que toque: Forzosos si bloquea, Automático si
  avisa. De ahí la leen los cuatro widgets; no hay que tocarlos ni compilarlos. Un número configurable se escribe `{CLAVE:valor}`, con el
  valor de fábrica que usa el hook.
- **`README.md`** y **`.claude/memory/MEMORY.md`**: su renglón en el árbol, en la misma familia. En `MEMORY.md` también su párrafo.
- Las leyendas de los diagramas: `gen-leyenda-arbol.sh --inject` en cada `.dot` y `gen-charts.sh`.
- Detalle: memoria [[arbol-cerebro-sync]].

## 5. Verifica y cierra
`bash brain/test-brain.sh` (0 FAIL). Actualiza `brain/README.md` (tabla) y el dashboard. Cierra por
el flujo de git (ver skill `publicar-widget`).

> Gemelo del delegado: el gate de costo `delegacion-gate` es un hook que PREGUNTA en vez de bloquear;
> `limite-gasto` es el que BLOQUEA por techo. Distínguelos al diseñar (ask vs deny).
