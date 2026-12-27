# Rediseño de aviso-contexto — DATO CRUDO, cada quién decide (unjordi 2026-09-01)

> ⚠️ **SUPERSEDIDO por la REVISIÓN 2026-09-17 (unjordi) — ver la sección al final.** El diseño de abajo
> ("reportero tonto, cada quién decide, debounce por escalón de 5%") fue REVERTIDO por el dueño: el hook
> ahora HACE trabajo (dispara el checkpoint mecánico al umbral real) y ORDENA, en vez de gotear y deferir.
> El código VIVO es `brain/hooks/aviso-contexto.sh` (revisión 2026-09-17); lo que sigue queda como registro
> histórico de por qué el hook dejó de mentir sobre el techo — esa parte (números honestos) SÍ sobrevive.

**Decisión (unjordi):** *"que arroje el dato CRUDO y el estado actual y CADA QUIÉN DECIDE cómo morirse.
autoCompactWindow suena perfecto."* El hook DEJA de derivar un techo frágil (allowlist de modelos ×
pct de una env que no se propaga) y de gritar bandas escaladas ("INMINENTE, compacta YA"). En su lugar
**EMITE los HECHOS CRUDOS + el estado actual**, y el LECTOR (Claude + `/context`, que es autoritativo)
decide cuándo/cómo compactar.

**Por qué:** mata la RAÍZ de las torpezas (H1 allowlist→200K, H2 env→92) — el hook no puede MENTIR sobre
un techo que ya NO calcula. El dato duro (ctx del usage, autoCompactWindow de settings) no miente.

**Qué reporta (crudo):** ctx actual (tokens del usage) · `autoCompactWindow` LEÍDO de settings.json (o
"no seteado") · ventana detectada (con corrección por invariante físico) · % de esa ventana + % libre
(reservando 5% para el propio checkpoint). Sin veredicto de urgencia inventado. Recuerda: `/context` manda;
tú decides.

**Corrección post-implementación (unjordi, mismo 2026-09-01):** este párrafo originalmente prometía reportar
también `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` (o "no seteado"). Al implementarlo se descartó: es un valor
FANTASMA — si el env dice 70% pero el CLI no compacta a ese %, reportarlo MIENTE ("me suena MUY falso").
El código (`brain/hooks/aviso-contexto.sh`, bloque `NOTA`) documenta esta razón inline. El código manda;
este doc queda corregido para no prometer un dato que el hook ya no emite.

**Superado (2026-12-24):** el override SÍ gobierna el corte; medido en dos máquinas, con 95 corta en ~883K y con 100 en ~917K. `medir-contexto.sh` ya lo usa [user vía claudio: "si el instalador pone 70% y lo modifiqué a 95% debería respetarse ese 95%"].

**Conserva:** fail-open, debounce (no disparar cada tool-call), medición por TOKENS del usage.
**Descartado:** consultar `api/oauth/usage` por-tool (undocumented/inestable + costo de red por cada tool).
- **Corolario (unjordi): el
hook
en
sh
no
puede
ser
más
listo
que
un
LLM → el hook es un REPORTERO TONTO de datos, NO un juez.** Se le quita TODA la lógica lista (derivar techo ventana×pct, bandas de urgencia 1/2/3, veredictos INMINENTE). Solo SURFACE lo que el LLM no puede ver a mitad de una corrida (ctx en tokens, autoCompactWindow). El LLM (listo) + /context deciden.

## Residuos BAJO ACEPTADOS (re-auditoría R2, convergencia limpia 2026-09-01)
El loop auditor→fixer→re-auditar CONVERGIÓ: S1 (caer a 200K y gritar en falso) y S2 (mentir "92% override
deliberado") RESUELTAS. Residuos BAJO documentados y aceptados (cosméticos / edge-cases forzados por el usuario):
1. El mensaje no cita la FUENTE de la ventana (settings/modelo/invariante). El LLM lo infiere; `/context` manda.
2. Si `AVISO_CONTEXTO_WINDOW_TOKENS` se fuerza < ctx, el % podría pasar de 100 — pero el invariante físico
   (ctx>ventana→1M) lo corrige antes; residual solo si se fuerza una ventana absurda a mano.
3. `autoCompactWindow` se reporta CRUDO sin validar que sea número — es el diseño ("reportero tonto": reporta el dato tal cual).
4. La marca de debounce se escribe antes del check de emisión — cubierto por fail-open.

Metodología del loop: auditor FMEA one-shot con zapatos (referencia-cli + hook) → fixer con la dirección
"reportero tonto" → orquestador cazó/arregló la regresión del debounce (grueso por pasos de 50K) → re-auditor
declaró CONVERGENCIA. Verificado: bash -n, fail-open, happy-path emite dato crudo, debounce por-escalón.

## Follow-up 2026-09-03 — dos FP que el rediseño no tocó (rama fix/tune-aviso-contexto)
La auditoría `docs/audit-aviso-contexto-2026-09-03.md` confirmó que el rediseño cambió QUÉ se reporta pero
NO cómo se localiza el dato ni el cierre del mensaje. Dos arreglos de PRECISIÓN (test doble cada uno):
1. **Staleness post-compact (ALTO).** El `usage` que el hook tomaba era el ÚLTIMO en disco — que justo tras
   un `/compact` es el de la llamada interna de resumen (manda el contexto completo → su `input_tokens` es el
   tamaño VIEJO pre-compact). Ahora la medición se **ANCLA al último boundary `isCompactSummary:true`**: un
   `reduce` descarta todo `usage` anterior al compact; si aún no hay `usage` fresco después del boundary → ctx
   vacío → fail-open (silencio), en vez de gritar el tamaño viejo. La señal real (ctx alto SIN compact) SIGUE
   reportándose.
2. **Des-veredictar el "Recordatorio" (MEDIO).** La línea "sin checkpoint el auto-compact te BORRA el cerebro
   fresco → mejor checkpoint + /compact" era una RECOMENDACIÓN de acción, no un dato — contra el principio
   "reportero tonto". Sustituida por un cierre NEUTRO que solo reporta (dónde manda `/context`, qué hace el
   CLI) y defiere la decisión al lector. Lock-in test añadido para que no se cuele otro imperativo.

## REVISIÓN 2026-09-17 — el hook HACE, no reporta (unjordi REVIERTE "cada quién decide")

**Decisión (unjordi):** el diseño "reportero tonto / cada quién decide" quedó INÚTIL y JODÓN — goteaba
cada ~5% (30/35/40/45%…), lo que se ignora, y solo AVISABA. La auditoría lo confirmó: **los hooks que
solo avisan se ignoran** (los 4 `recordar-*` = 5 usos en total); el único con tracción es `checkpoint`
(80 usos) porque su hook **HACE trabajo real**. Así que el dueño autoriza EXPLÍCITAMENTE que este hook
**haga MÁS, no menos**: que EMPUJE, no que reporte.

**Qué cambió (código vivo `brain/hooks/aviso-contexto.sh`):**
1. **Deja de gotear.** SILENCIO total por debajo del umbral. Debounce por **BANDA**, no por escalón de 5%:
   banda 0 = bajo el umbral ALTO (silencio); banda 1 = cruzó **ALTO (80% de GOV)**; banda 2 = cruzó
   **CRÍTICO (92% de GOV)**. Dispara **UNA vez** al cruzar ALTO, con **a lo sumo UNA escalada** al CRÍTICO.
   Al compactar (ctx baja) la banda baja → se re-arma sola. Los umbrales se miden contra el **punto REAL de
   compact (GOV)**, no contra el 1M pelón.
2. **Números honestos (esto SÍ se conserva del diseño de arriba).** El denominador es GOV = el punto real
   de compact: `autoCompactWindow` si está seteado y el auto-compact ACTIVO; si no, la ventana efectiva del
   modelo. Lee `autoCompactEnabled`: si está en **false**, NO dice "el auto-compact dispara al llenarse la
   ventana" (era mentira) — dice la verdad: **auto-compact APAGADO → el corte lo decides tú / `/compact`
   manual**.
3. **HACE: al cruzar el umbral EJECUTA el checkpoint MECÁNICO.** Invoca el volcado mecánico de estado a
   disco (`bin/checkpoint-mecanico.js`) — el 🗂️ árbol, RESUELTO HOY, citas del usuario, métricas — a
   `hilo-mental-actual.andamio.md`, a CERO tokens de modelo. El lanzador se **factorizó** a la lib
   `brain/hooks/checkpoint-mecanico-comun.sh` (detached · lock por-sid · escritura atómica · anti-recursión),
   **compartida** con el hook `checkpoint-mecanico.sh` (PreCompact) → una sola definición, sin drift, y con
   el mismo lock **coordinan** (no vuelcan dos veces seguidas). El checkpoint EN PROSA sigue necesitando al
   modelo — esto es la red mecánica que corre sola, no su reemplazo; por eso la orden empuja a `/checkpoint`
   + `/compact`.
4. **Menos jodón:** salida mínima. Cuando habla (en el umbral) es **UNA línea en tono de ORDEN** — el HUB
   manda ("volqué el andamio mecánico; haz /checkpoint y considera /compact"), sin el "TÚ decides" de cada
   turno. El CRÍTICO escala el tono (🚨 RAYANDO el compact · /compact YA).

**Nace-con-test:** los tests `(b6)` de `brain/test-brain.sh` demuestran (a) no dispara bajo el umbral / no
gotea por-5%, (b) al umbral DISPARA el checkpoint mecánico (el andamio aparece en disco), (c) el denominador
es el punto real (mockeando `autoCompactWindow`), (d) respeta `autoCompactEnabled=false`. Cada uno marcado
`[↯viejo]` FALLA contra el hook viejo y pasa con el nuevo (verificado: 14 FAIL al correr la suite contra la
versión vieja del hook).
