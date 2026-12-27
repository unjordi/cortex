# Eventos reales de Claude Code

Lo que Claude Code **2.1.352** (macOS) mandó por stdin a un hook, capturado el 2026-12-25. Las pruebas de los hooks toman su
entrada de aquí en vez de escribirla a mano.

- **`pre-tool-use.json` y `post-tool-use.json`:** `claude --settings <temporal>` con un hook que guarda su stdin (`cat > archivo`),
  en una carpeta sin `.claude/` ni git, solo con la herramienta Bash y sin MCP, modelo Haiku; un turno que corre `true`. Son del
  mismo uso de la herramienta y traen el mismo `tool_use_id`.
- **`stop.json`, `stop-loop.json`, `stop-loop-intervalo.json` y `stop-recordatorio.json`:** el fin de un turno sin nada programado,
  con un `ScheduleWakeup` pendiente (`loop: true`), con un `/loop 30m` (`recurring: true`, igual que cualquier tarea recurrente) y con un `CronCreate` de una sola vez
  (ninguno de los dos). Lo capturado en cada caso es `session_crons`; el resto del evento es el de `stop.json`, que trae los mismos campos.
- **`llega-agente.json` y `llega-sesion.json`:** `UserPromptSubmit` cuando llega el reporte de un agente en segundo plano y cuando llega
  un mensaje de otra sesión. Sesión con Haiku y un hook que guarda su stdin; el agente contestó una palabra. En ese momento la fila de lo
  que llega todavía no está en el registro. El nombre y la dirección de la otra sesión, y el texto del mensaje, están sustituidos.
- **Sustituido** (el repo es público): `session_id`, `prompt_id` y `tool_use_id` por identificadores de relleno (el
  `tool_use_id`, por el mismo en los dos), y las rutas del home y de la carpeta por `/Users/ana` y `/Users/ana/repo`. Lo demás
  está tal cual, con sus campos y su orden.
- **`pre-tool-use-agente.json`:** el lanzamiento de un agente (`Agent`, `general-purpose`) sin modelo en la llamada, en una sesión de
  Haiku. Se capturó con un hook que guarda su stdin y responde `permissionDecision: deny`: el agente nunca corre. El modelo que
  hereda viene en `model`, fuera de `tool_input`.
- **`pre-tool-use-edicion.json` y `pre-tool-use-edicion-agente.json`:** el `Edit` de la sesión y el de un agente que ella lanzó, con un hook que
  guarda su stdin. El del agente trae `agent_id` y `agent_type`; su `transcript_path` es el de la sesión, y su registro propio está en
  `<sesión sin .jsonl>/subagents/agent-<agent_id>.jsonl`.
- **El fin de un agente** (`PostToolUse`) no se capturó, porque cuesta. Las pruebas ponen sobre `post-tool-use.json` el `tool_name` y el
  `tool_input` del lanzamiento.
- **Al subir de versión de Claude Code:** vuelve a capturar y compara los campos; si cambiaron, actualiza estos archivos.
