# Diseño — registro de auditoría de pruebas + lista «ya corrió en verde»

> Encargo de unjordi (vía claudio, 2026-12-22, nota `.claude/feedbackUsuarios/2026-12-22-auditar-pruebas-una-por-una-con-registro.md`).
> El PROCEDIMIENTO y el vocabulario de IDs ya están en el skill `estandar-pruebas` §5 + §7 (commit 0bd99e92).
> Este doc es el diseño del MECANISMO (scripts) que lo hace cumplir. Decisiones de diseño = mías; la pregunta
> abierta de unjordi va marcada ⬅️ UNJORDI.

## Arquitectura
Página aprobada: `.claude/feedbackUsuarios/2026-12-26-encargo-registro-de-pruebas.md`. El skill `estandar-pruebas` define el contrato y trae los
scripts genéricos; cada repo pone un **adaptador** (`.claude/estandar-pruebas-adaptador.sh`), que en .NET se copia de `adaptador-dotnet.sh`.
- `sonda-registro.sh`: el registro. Lo llena, lo cruza con las pruebas vivas y dice qué código no defiende nadie.
- `correr-pruebas.sh`: corre lo que cambió.
- `usa.py`: de lo que se vio al correr una prueba, qué archivos usa. `que-detiene.sh`: qué archivo sin prueba detiene un cierre.
- `rastrear-dotnet.sh`, y en cortex `brain/tests/rastrear.sh`: corren cada unidad en un contenedor, mirándola.

## 1 · Qué usa cada prueba
- **La unidad** es lo más chico que corre en su propio proceso: la clase en C#, la sección en cortex. Lo que un proceso carga una vez (un modelo
  de EF, una lib) solo se vería en la primera prueba que lo toca; por eso la lista es de la unidad y no de la prueba. Va una vez en el registro,
  en el renglón `UNIDAD`, y el de cada prueba dice cuál es la suya (decidido por unjordi el 2026-12-26: repetida en cada prueba pesaba 1.1 MB).
- **Cómo se mira:** strace dice qué abre; en C#, coverlet dice qué código ejecutó. Roslyn se descartó: dejaba escapar 175 de 528 fallas reales
  (controladores, middleware, configuraciones de EF, inyección de dependencias). Con la ejecución por clase, 0 de 528; en cortex, 0 de 122.
- **Dos usos distintos.** Para elegir qué correr cuenta todo lo que abre. Para saber qué código tiene prueba, solo lo que ejecuta (o lee, si no
  es un programa): hay pruebas que leen o copian el repo entero, y con ellas nada saldría sin prueba.
- **Lo que no se ve se corre siempre** (`?`): omitió casos en el contenedor, o usó la red. Lo que solo se compila (interfaces, proyectos) va como
  entrada del proyecto de pruebas.
- **Un archivo nuevo** no está en ningún renglón: se anota qué carpetas revisa cada prueba (`@carpeta`), y también las que defiende completas. Con eso
  vuelve a correr, pero no cuenta como defendido hasta que se vea ejecutar: lo defendido va siempre archivo por archivo.
- **Una copia** cuenta como su original si está en el repo sin versionar (la dejó la compilación), o afuera y el original se abrió antes o git la sacó
  de sus objetos. Un archivo de afuera que solo se llama igual, no.
- Límite: coverlet puede perder los datos de un ensamblado; si se cargó y no trae ninguno, sus archivos cuentan como leídos.
- **Código sin prueba:** detiene el que tiene algo que ejecutar; íconos, estilos, interfaces y enums solo se informan (decidido por unjordi el
  2026-12-26). Lo separa `que-detiene.sh`.

## 2 · El registro y la sonda
`docs/registro-pruebas.tsv`; las columnas y los modos los describe la cabecera de `sonda-registro.sh`, que es su único lugar.
- La **huella** es del contenido, no del commit: sobrevive al squash y caduca al cambiar la prueba.
- Una `RETIRADA` se conserva como lápida corta, para no volver a proponer la prueba.

### Fallas del código que destapa la auditoría (filas `HUECO`)
Mandato de unjordi: "si la auditoría de pruebas no sirve para que de paso vayan arreglando todos los huecos, entonces
no entendieron la misión." El alcance son las pruebas revisadas Y el código que defienden; la falla se arregla en la
misma tanda, con la prueba que falla contra el código anterior.
- Fila: `HUECO \t lote \t falla \t estado \t referencia \t fecha`. `arreglado` exige una prueba VIVA cuyo nombre contenga
  la referencia; `decision` exige opciones y recomendación; `abierto` frena.
- `--cerrar-lote <n> --huecos <k>` cierra una tanda: sin `--huecos` pregunta y no pasa; `k` debe casar con las filas del
  lote, y no puede quedar ninguna sin resolver, de ese lote ni de otro. `--frenar` también las revisa.
- Límite: la sonda no puede saber de una falla que nadie declaró; por eso el 0 también se declara a mano.

## 3 · Correr solo lo que cambió (`correr-pruebas.sh`)
- La llave de un verde junta la prueba, el contenido en disco de lo que usa, las entradas de su proyecto, el adaptador, las herramientas y el
  sistema. Los verdes viven en `${XDG_CACHE_HOME:-~/.cache}/cortex/verde/<repo>/`: cada máquina y el CI guardan el suyo.
- Al trabajar se decide por unidad; al integrar, un proyecto con una sola unidad sin verde corre completo.
- **Nunca da verde sin haber corrido:** cero proyectos, o una entrada que ya no encuentra archivos, son error; y cada comando corre sin entrada,
  para que uno que lea de ella no se coma los proyectos que siguen.
- «Auditada» vive en el repo y caduca al cambiar la prueba; «ya pasó» vive en la caché y caduca al cambiar cualquier cosa que use.

## A qué pruebas se les pide fila — decidido por unjordi el 2026-12-25
[user, vía claudio: "Aunque no esté implementado o adoptado en un repo Y por lo tanto no tenga inicializado su registro y revisadas todas las
pruebas anteriores., de todos modos aplica para todo lo que se programe a partir de que caiga esta versión"]. Reemplaza al "todo desde el
primer día" del 2026-12-22, que solo valía en un repo que ya hubiera creado su registro.
- **Al cerrar** (`cerrar-slice.sh` → `gate-registro.sh` → `sonda-registro.sh --cierre`): el adaptador de la rama lista las pruebas del ancestro
  común con develop y las de la rama; lo que solo está en la rama pide su fila. Lo demás se cuenta y no frena. Filas huérfanas, mal formadas y
  fallas abiertas frenan siempre. También el código que toca el PR y que ninguna prueba defiende. En un repo auditado completo da lo mismo que antes, porque toda fila que falte es nueva.
- **El corte:** `CORTE_AUDITORIA` en `brain/skills/cerrar-slice/pruebas-del-pr.sh`, una sola fecha, la del release que lo estrena; vacía, no hay
  corte y el script lo dice. Una mini con semanas de trabajo trae pruebas de antes: las que ya vivían en su último commit con fecha de AUTOR
  anterior al corte no piden fila. Tres límites, los tres de los días del corte: una ramita aplastada hacia la mini después del corte trae
  commit de hoy; el árbol elegido puede traer debajo un commit posterior intercalado; lo escrito antes y commiteado después cuenta como nuevo.
- **El adaptador** es lo que dice qué pruebas hay: sin él, un PR con pruebas se detiene y dice cómo ponerlo. El de .NET se copia de
  `brain/skills/estandar-pruebas/adaptador-dotnet.sh`: huella = el método con sus atributos y lo que no es prueba en su clase; lo de otro
  archivo no la caduca. Contó lo mismo que los atributos en ocho repos de la empresa. El de cortex toma el párrafo de la prueba en su
  sección (`brain/tests/secciones/<proyecto>/`); mudarla de archivo no la caduca.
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
