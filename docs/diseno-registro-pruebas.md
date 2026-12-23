# Diseño — registro de auditoría de pruebas + lista «ya corrió en verde»

> Encargo de unjordi (vía claudio, 2026-12-22, nota `.claude/feedbackUsuarios/2026-12-22-auditar-pruebas-una-por-una-con-registro.md`).
> El PROCEDIMIENTO y el vocabulario de IDs ya están en el skill `estandar-pruebas` §5 + §7 (commit 0bd99e92).
> Este doc es el diseño del MECANISMO (scripts) que lo hace cumplir. Decisiones de diseño = mías; la pregunta
> abierta de unjordi va marcada ⬅️ UNJORDI.

## Arquitectura (decisión mía)
El estándar es UNIVERSAL pero cada repo tiene un stack de pruebas distinto (bash/test-brain, .NET/xUnit…). Por eso:
- El **skill** define el contrato (hecho).
- `brain/skills/estandar-pruebas/` trae dos scripts **genéricos** que viajan a todas las máquinas con el brain:
  `sonda-registro.sh` y `correr-pruebas.sh`. No saben de ningún stack.
- Cada repo provee un **adaptador** pequeño (unas funciones) que enseña al genérico a (a) enumerar sus pruebas
  con su huella y (b) enumerar sus proyectos de prueba con su comando y sus entradas de huella.
- **cortex es la implementación de referencia** (adaptador sobre `test-brain.sh`, bash). Los repos .NET
  (plantilladotnet y los instanciados) escriben su adaptador cuando adopten — no se fuerza de golpe.

## 1 · Registro de auditoría (versionado, por repo)
- Archivo: **`docs/registro-pruebas.tsv`** (TSV = parseo determinista, diff legible). Una fila por prueba:
  `huella \t prueba \t ids \t veredicto \t modo \t fecha`
  - **huella**: `sha256` (12 hex) del CONTENIDO normalizado de la prueba (su cuerpo; el adaptador lo extrae —
    la función en bash, el método `[Fact]`/`[Test]` en .NET —, con whitespace de borde recortado). La llave real.
  - **prueba**: nombre/id estable de la prueba.
  - **ids**: lista de los IDs del estándar aplicados **y pasados**, p. ej. `Q1-Q5,R1,R4,E1,E6,E12`.
  - **veredicto**: `CONSERVAR` · `ARREGLADA` · `RETIRADA`.
  - **modo**: `corrido` (la falla-contra-el-viejo/mutante de Q5/E9 se ejecutó) o `leido` (solo se razonó).
  - **fecha**: informativa; la llave es la huella (sobrevive al squash, caduca al cambiar la prueba).
- Una fila `RETIRADA` se conserva como lápida corta (para no re-proponer la prueba borrada).

## 2 · Sonda (`sonda-registro.sh`, genérica + adaptador del repo)
- El adaptador expone `listar_pruebas` → una línea `huella<TAB>nombre` por prueba viva.
- La sonda cruza con `docs/registro-pruebas.tsv`: **sin fila = «sin auditar»** · **huella distinta = «cambió,
  reauditar»** · **fila sin prueba = se borra** (lo reporta).
- Modos: `--informar` (cuenta y sale 0; el día a día) · `--frenar` (sale ≠0 si hay sin-auditar/cambió; lo
  llaman `cerrar-slice` y el cierre de épica). Así la consistencia no depende de quien audita.

## 3 · Lista «ya corrió en verde» (`correr-pruebas.sh`, caché NO versionada)
- UN solo script, idéntico en local y en CI. El adaptador expone `listar_proyectos` → por cada proyecto de
  prueba: su comando de corrida, sus **entradas de huella** (fuentes + proyectos referenciados + versiones de
  paquetes) y una marca `toca-entorno` (sí/no).
- **Llave de caché** por PROYECTO (decisión de unjordi): `sha256(entradas-en-disco) + versión-SDK + OS`.
  Sobre los archivos EN DISCO → lo sin commitear invalida el verde.
- Caché: `${XDG_CACHE_HOME:-~/.cache}/cortex/verde/<repo>/<proyecto>/<llave>` (vacío = pasó). Cada máquina y el
  CI guardan su propio verde.
- **Nunca se omite**: un proyecto `toca-entorno` (contenedores, red real, sudo, BD), ni NADA con `--completa`
  (cierre de épica / antes de un release). El reporte dice cuántos se omitieron y por qué; **ante la duda, se
  corre** (una omisión equivocada es un verde falso).
- Es distinta del registro: «auditada» vive en el repo y caduca al cambiar la prueba; «ya corrió en verde» vive
  en la caché y caduca al cambiar cualquier entrada.

## Pregunta abierta — ⬅️ UNJORDI
**Rollout de la consistencia (backfill).** Cuando la sonda arranca en un repo que YA tiene muchas pruebas sin
registrar: ¿la sonda **frena `cerrar-slice` de inmediato** exigiendo auditar+registrar TODAS antes del próximo
cierre (backfill masivo de golpe), o **frena solo sobre las pruebas NUEVAS o CAMBIADAS** y lo viejo se hereda sin
fila, con el conteo diario presionando el backfill incremental?
- **Mi recomendación:** lo segundo. «SUPER CONSISTENTE» se logra igual —toda prueba, al tocarla, exige su fila, y
  el conteo diario empuja a cerrar el resto— sin paralizar un repo con 100 pruebas viejas el día que se instala.
- Si unjordi quiere el backfill completo de entrada, se puede, pero conviene hacerlo como su propia tanda
  (auditar todo el repo) y no mezclado con el primer slice que toque el repo.
