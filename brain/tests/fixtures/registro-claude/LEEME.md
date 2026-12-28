# Filas reales del registro de Claude Code

Una fila por archivo, de registros de **Claude Code 2.1.352** (macOS), diciembre de 2026. Las pruebas de `forzar-revision` arman con ellas
el registro de una sesión. Se sacan con `python3 -I capturar-fila.py <registro.jsonl> <renglón> [<texto del mensaje>]`: conserva los
campos y su orden, y cambia todo texto que no esté en su lista de campos inofensivos (el repo es público).

- **`master-turno`, `master-medio-turno`:** el mensaje de otra sesión, como turno propio y a medio turno (`attachment` `queued_command`).
- **`mensaje-mandado`:** la llamada a `SendMessage` con la que esta sesión le escribe a otra.
- **`agente-turno`, `agente-medio-turno`:** el reporte de un agente (`origin.handback: true`), en las mismas dos formas. Es igual para un
  agente en primer plano. **`agente-primer-plano`:** el resultado que ese deja además en la misma llamada.
- **`agente-lanzado`, `aviso-agente-espera`, `aviso-agente-termino`:** lo que deja un agente en segundo plano y no es su entrega.
- **`ficha-general-purpose`, `ficha-web-fetch`:** `<registro sin .jsonl>/subagents/agent-<id>.meta.json`, de donde sale su tipo.
- **`skill-estandar`:** la invocación de la skill `estandar-pruebas`. **`compactacion`:** el resumen que abre la conversación compactada.

- **`leido-completo`, `leido-tramo`, `edicion-propia`, `archivo-creado`:** lo que dejan `Read` entero, `Read` con `offset` y `limit`, `Edit` y
  `Write` de un archivo nuevo, en una sesión de Haiku con un archivo de 50 renglones. `numLines` y `totalLines` cuentan uno más cuando el
  archivo acaba en salto de línea. **`lectura-que-no-cupo`:** un `Read` rechazado por tamaño (de la 2.1.311).

- **`turno-con-checkpoint.jsonl`** (de la 2.1.358): un turno completo, 24 filas de usuario y asistente, en orden. Al 80 % invoca la skill `checkpoint`,
  escribe el hilo, pregunta si compactan y cierra al 82 %. Se corta el tramo a un archivo y se saca fila por fila, dejando el nombre del modelo:
  `n=$(sed -n '<n>p' tramo | jq -r '.message.model // empty')`; `capturar-fila.py tramo <n> | jq -c --arg m "$n" 'if $m != "" then .message.model = $m else . end'`.

Los eventos con los que Claude Code llama a los hooks están en `../eventos-claude/`.
