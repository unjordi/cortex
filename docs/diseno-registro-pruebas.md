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
  - **huella**: `sha256` COMPLETO (64 hex) del CONTENIDO normalizado de la prueba (su cuerpo; el adaptador lo extrae —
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
- Modos: `--informar` (cuenta y sale 0; el día a día) · `--cierre <archivo>` (el de cerrar-slice: solo lo que el PR agrega o cambia) · `--frenar` (sale ≠0 si hay sin-auditar/cambió; lo
  llaman `cerrar-slice` y el cierre de épica). Así la consistencia no depende de quien audita.

### Fallas del código que destapa la auditoría (filas `HUECO`)
Mandato de unjordi: "si la auditoría de pruebas no sirve para que de paso vayan arreglando todos los huecos, entonces
no entendieron la misión." El alcance son las pruebas revisadas Y el código que defienden; la falla se arregla en la
misma tanda, con la prueba que falla contra el código anterior.
- Fila: `HUECO \t lote \t falla \t estado \t referencia \t fecha`. `arreglado` exige una prueba VIVA cuyo nombre contenga
  la referencia; `decision` exige opciones y recomendación; `abierto` frena.
- `--cerrar-lote <n> --huecos <k>` cierra una tanda: sin `--huecos` pregunta y no pasa; `k` debe casar con las filas del
  lote, y no puede quedar ninguna sin resolver, de ese lote ni de otro. `--frenar` también las revisa.
- Límite: la sonda no puede saber de una falla que nadie declaró; por eso el 0 también se declara a mano.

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
- **Nunca da verde sin haber corrido**: cero proyectos, o una entrada que ya no encuentra archivos, son error; y cada
  comando corre sin entrada, para que uno que lea de ella no se coma los proyectos que siguen.
- En cortex las entradas son TODOS los archivos del repo: la suite prueba también instaladores, libs, fixtures y docs.
- Es distinta del registro: «auditada» vive en el repo y caduca al cambiar la prueba; «ya corrió en verde» vive
  en la caché y caduca al cambiar cualquier entrada.

## A qué pruebas se les pide fila — decidido por unjordi el 2026-12-25
[user, vía claudio: "Aunque no esté implementado o adoptado en un repo Y por lo tanto no tenga inicializado su registro y revisadas todas las
pruebas anteriores., de todos modos aplica para todo lo que se programe a partir de que caiga esta versión"]. Reemplaza al "todo desde el
primer día" del 2026-12-22, que solo valía en un repo que ya hubiera creado su registro.
- **Al cerrar** (`cerrar-slice.sh` → `gate-registro.sh` → `sonda-registro.sh --cierre`): el adaptador de la rama lista las pruebas del ancestro
  común con develop y las de la rama; lo que solo está en la rama pide su fila. Lo demás se cuenta y no frena. Filas huérfanas, mal formadas y
  fallas abiertas frenan siempre. En un repo auditado completo da lo mismo que antes, porque toda fila que falte es nueva.
- **El corte:** `CORTE_AUDITORIA` en `brain/skills/cerrar-slice/pruebas-del-pr.sh`, una sola fecha, la del release que lo estrena; vacía, no hay
  corte y el script lo dice. Una mini con semanas de trabajo trae pruebas de antes: las que ya vivían en su último commit con fecha de AUTOR
  anterior al corte no piden fila. Tres límites, los tres de los días del corte: una ramita aplastada hacia la mini después del corte trae
  commit de hoy; el árbol elegido puede traer debajo un commit posterior intercalado; lo escrito antes y commiteado después cuenta como nuevo.
- **El adaptador** es lo que dice qué pruebas hay: sin él, un PR con pruebas se detiene y dice cómo ponerlo. El de .NET se copia de
  `brain/skills/estandar-pruebas/adaptador-dotnet.sh`: huella = el método con sus atributos y lo que no es prueba en su clase; lo de otro
  archivo no la caduca. Contó lo mismo que los atributos en ocho repos de la empresa. El de cortex toma el párrafo de la prueba en
  `brain/test-brain.sh`: lo que vive en `brain/tests/` tampoco la caduca, y `cerrar-slice` nombra esos archivos.
- **Adoptar** un repo es auditar también lo de antes, como su propia tanda (`--frenar` lo exige; por lotes, con `--cerrar-lote`).

## Pruebas TRASLADADAS de otro repo (decisión mía — dato de claudio desde Heimdall)
La huella es del CONTENIDO de la prueba, así que una prueba copiada verbatim tiene la MISMA huella en ambos
repos; pero el registro es POR REPO, y el destino no tiene su fila hasta que alguien la agregue. Decisión:
- **Se registra en el repo DESTINO** (ahí viven la prueba y el código que defiende; la fila autoritativa es la
  del repo que corre la prueba).
- La fila puede citar el origen como base —`modo=copia:<repo-origen>`, veredicto `CONSERVAR`— **solo si quien
  audita confirma que la prueba Y el código que defiende son copia idéntica** (misma huella + mismo código). Si
  solo se copió la prueba y el código difiere, es **auditoría FRESCA aquí**. Así el traslado es barato sin un
  pase ciego, y nunca se hereda un verde sobre código distinto.
