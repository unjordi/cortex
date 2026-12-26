---
name: md-a-tex-pdf
description: Convertir uno o varios .md a LaTeX (.tex) + PDF de forma DESATENDIDA con pandoc + tectonic, cuando el entregable necesita control tipográfico fino / calidad de imprenta (no el md→HTML→pdf rápido de `markdown-a-pdf`). Firma (md, sty) → (tex, pdf): el contenido va en el .md, TODO el formato en un .sty swappable; SIEMPRE conserva el .tex para hand-tuning. Contrato .md rico: diagramas ```mermaid```/```dot``` renderizados por filtro, recuadros `::: recuadro`/`::: nota`/`::: aviso` → tcolorbox, código por lenguaje con listings, header/footer/portada desde front-matter YAML. Incluye los gotchas reales de tectonic/XeTeX (minted no corre; unicode en verbatim; \pageref*; fontspec por-archivo). Úsala para reportes formales, documentos con diagramas editables desde el .md, o cuando quieras el .tex como artefacto.
---

# Markdown → LaTeX (.tex) → PDF, desatendido (pandoc + tectonic)

> El PRIMO LaTeX de `markdown-a-pdf`. Aquel hace md→HTML→pdf (Chromium) para PDFs
> rápidos y con CSS. Este hace md→**.tex**→pdf (pipeline LaTeX real, tectonic/XeTeX)
> cuando quieres control tipográfico fino, calidad de imprenta, o **el `.tex` como
> artefacto** para retocar a mano.

## Cómo se usa (el comando típico)

```bash
# firma:  (md, sty) -> (tex, pdf)   — el .sty es opcional (default: el del skill)
bash ~/.claude/skills/md-a-tex-pdf/scripts/md2texpdf.sh documento.md
# -> genera  documento.tex  +  documento.pdf  junto al .md

# con TU propio estilo (formato) y varios .md a un directorio:
bash ~/.claude/skills/md-a-tex-pdf/scripts/md2texpdf.sh *.md --sty mi-estilo.sty --out build --toc
# --out a otro dir NO rompe imágenes ni includes relativos al .md:
# tectonic los resuelve con -Z search-path=<dir del .md> (ver §6).
```

Corre de punta a punta SIN pedir input, con defaults sensatos, e **idempotente**
(re-correr regenera limpio). Conserva SIEMPRE el `.tex`. Sale con **exit 0** solo si
tectonic compiló y el PDF tiene ≥1 página (QA automática con `pdfinfo`); si algo falla,
imprime el error REAL de tectonic (no muere mudo).

## Cuándo este skill vs `markdown-a-pdf`

| Usa **`md-a-tex-pdf`** (este) | Usa **`markdown-a-pdf`** |
|---|---|
| Reporte formal / imprenta / control tipográfico fino | PDF rápido, iteración con CSS |
| Quieres el **`.tex`** para retocar a mano | Solo quieres el PDF |
| Diagramas ```mermaid```/```dot``` embebidos, recuadros tcolorbox, código resaltado | Tablas largas, calcar un layout con CSS |
| LaTeX (pandoc + tectonic), sin navegador | HTML/CSS (Chromium vía `md-to-pdf`) |

## La firma: `(md, sty) → (tex, pdf)` — contenido vs formato

Separación DURA: **el `.md` lleva el contenido, el `.sty` lleva TODO el formato.**
El `.tex` generado es solo `\documentclass` + plumbing de pandoc + `\usepackage{<tu-sty>}`
+ el cuerpo. Cero formato incrustado en el `.md`.

- Sin `--sty` → usa el estilo default `assets/md2texpdf.sty` (fallback sensato).
- Con `--sty mi-estilo.sty` → tu `.sty` es la **única palanca de estilo**. El tooling lo
  copia junto al `.tex` para que tectonic lo encuentre y el `.tex` lo `\usepackage`ea.
- **Para tu propio estilo:** copia `assets/md2texpdf.sty`, edítalo (colores, márgenes,
  fuentes, recuadros) y pásalo con `--sty`. El punto de entrada rápido es
  `\definecolor{accent}{HTML}{...}` (re-marca títulos, recuadros y encabezado de un jalón)
  y el bloque `geometry` (márgenes). Ver "Escribir tu propio .sty" abajo.

## El contrato del `.md` (cómo debe verse el Markdown)

Todo el "documento rico" se expresa en Markdown puro + convenciones de pandoc — **cero
LaTeX en el `.md`** (salvo la escotilla de escape, último recurso).

### 1. Front-matter YAML → portada + header/footer
```yaml
---
title: "Título del reporte"
subtitle: "Subtítulo opcional"
author: "Nombre"
fecha: "2026-08-28"          # (o `date:`)
zona: "CDMX (UTC-6)"
confidencial: "CONFIDENCIAL — no distribuir"
---
```
El `.sty` (vía el template) los lee: `title`/`subtitle`/`author`/`fecha`/`confidencial`
arman la **portada**; `title`→header izq., `confidencial`→header der., `fecha`/`zona`→pie.

### 2. Diagramas editables → ```mermaid``` / ```dot```
Se escriben como bloques de código; un **filtro de pandoc** los renderiza a imagen embebida
(mermaid→PNG con mermaid-cli, dot→PDF vectorial con graphviz). Diagramas versionables desde
el `.md`, sin TikZ a mano.
````markdown
```mermaid
graph TD
  A[Markdown] --> B[pandoc] --> C[tectonic] --> D[PDF]
```

```dot
digraph { rankdir=LR; a -> b -> c; }
```
````

### 3. Recuadros / textboxes → fenced divs semánticos
Un **filtro Lua** mapea la clase al entorno tcolorbox que el `.sty` define. Cero LaTeX:
```markdown
::: recuadro
Caja de marca (sin título).
:::

::: {.recuadro title="Con título"}
Recuadro con barra de título.
:::

::: nota
Nota informativa (azul).
:::

::: aviso
Advertencia (rojo).
:::
```

### 4. Código → fenced con lenguaje
` ```bash `, ` ```yara `, etc. → `--listings` (minted NO corre en tectonic). El `.sty`
define el estilo; los lenguajes que listings no trae de fábrica (p. ej. `yara`) se declaran
en el `.sty` con `\lstdefinelanguage`. Verbatim plano (``` sin lenguaje) se enmarca igual.

### 5. Tablas → Markdown normal
Tablas GFM normales; el `.sty` re-estiliza las longtable de pandoc (regla de acento,
interlínea). Para rayado zebra, el `.sty` trae el color `zebra` (aplícalo al hand-tunear).

### 6. Escotilla de escape → raw LaTeX + `\input` de un `.tex` suelto (ÚLTIMO recurso)
El tooling habilita la extensión **`raw_attribute`** de pandoc, así que el bloque
` ```{=latex} ` **se emite como LaTeX de verdad** (no como texto literal). Úsalo para
un dibujo irreductible que no se pueda expresar arriba, o para **incluir un `.tex` suelto**:
````markdown
```{=latex}
\begin{tikzpicture}...\end{tikzpicture}
```

```{=latex}
\input{diagrama-hecho-a-mano.tex}
```
````
**Tier de includes — cómo insertar un `.tex` externo:** el `.tex` a incluir vive **junto al
`.md`** (o das su ruta relativa al `.md`). tectonic lo resuelve porque el tooling le pasa
**`-Z search-path=<dir del .md>`** (tectonic **IGNORA `TEXINPUTS`**; `-Z search-path` es la
vía real). Funciona **aunque uses `--out otro-dir`** — el `search-path` sigue apuntando al
directorio del `.md`. Lo mismo aplica a **imágenes relativas** (`![](foto.png)` con `foto.png`
junto al `.md`): entran aunque la salida sea otro dir.

Si el `.tex` incluido **no existe**, tectonic **falla FUERTE** (exit ≠ 0 con `File not found`),
no en silencio. Úsala lo mínimo: rompe la separación contenido/formato.

## Flags del tooling

| Flag | Efecto |
|---|---|
| `--sty <archivo.sty>` | Paquete de estilo (default: `assets/md2texpdf.sty`) |
| `--out <dir>` | Directorio de salida (default: junto a cada `.md`) |
| `--toc` | Inserta tabla de contenidos |
| `--keep-tex` / `--standalone` | No-ops (el `.tex` SIEMPRE se conserva y es standalone) |
| `-h` / `--help` | Ayuda |

Posicionales: 1..N `.md` (o globs). Por cada `entrada.md` → `<out>/entrada.tex` + `<out>/entrada.pdf`.

## Pipeline (qué hace por dentro)

1. Copia el `.sty` elegido junto al `.tex` (para que tectonic lo resuelva).
2. **pandoc** `.md` → `.tex` (standalone) con: template mínimo (`assets/pandoc-template.tex`),
   `--variable=stylepkg:<sty>`, `--listings`, y los dos filtros
   (`filtro-diagramas.lua` → imágenes; `filtro-divs.lua` → entornos tcolorbox).
3. **tectonic** `.tex` → `.pdf` (XeTeX; descarga paquetes/fuentes de su bundle solo).
   Se invoca con **`-Z search-path=<dir del .md>`** para resolver `\input{...}` e imágenes
   **relativas al `.md`** aunque `--out` sea otro dir (tectonic ignora `TEXINPUTS`).
4. **QA automática:** exit 0 de tectonic + `pdfinfo` con ≥1 página; si falla, `grep`ea el
   error real de tectonic y lo reporta.

## Herramientas que necesita
- Obligatorias: **pandoc** (3.x) y **tectonic**. Para comprobar las páginas: **pdfinfo** (poppler). Para diagramas: **graphviz** (`dot`) y **node/npx**.
- **mermaid-cli (`mmdc`)**: si no está instalado, el filtro usa `npx -y @mermaid-js/mermaid-cli`
  (la 1ª vez descarga Chromium — cacheado después). Si prefieres, `npm i -g @mermaid-js/mermaid-cli`.
- Se instalan con el gestor del sistema (`brew install pandoc tectonic poppler graphviz`, o el equivalente de `pacman`, `apt` o `winget`).
  El tooling detecta ausencias de diagramas y **avisa** (no muere mudo); el diagrama sale
  como recuadro de aviso en el PDF.

## GOTCHAS REALES de tectonic/XeTeX (ya manejados)

- **`minted` NO corre en tectonic** (necesita shell-escape + pygments). Se usa **`listings`**.
- **tectonic es XeTeX-only.** Un preámbulo estilo pdfLaTeX (`inputenc`/`fontenc T1`/`helvet`)
  compila, pero XeTeX **suelta silenciosamente** el unicode que la fuente no cubre
  ("Missing character U+2192/U+2014"). Manejo en el `.sty`:
  - **Cuerpo:** helvet/T1. pandoc convierte em/en-dash de PROSA a
    ligaduras `---`/`--`, y `newunicodechar` remapea flechas/símbolos → la prosa sale bien.
  - **Código:** la tabla `literate` de listings **NO intercepta no-ASCII bajo XeTeX**
    (limitación conocida). Solución: el `.sty` carga **Latin Modern Mono** con fontspec
    **por ARCHIVO** (`\newfontfamily\codefont{lmmono10-regular.otf}`) — fuente del **bundle**
    de tectonic (no del sistema), con unicode nativo (em-dash, flechas) dentro de verbatim.
- **fontspec por NOMBRE de familia falla en tectonic** (no hay fontconfig):
  `\setmainfont{TeX Gyre Heros}` → "font cannot be found". Cárgala **por archivo `.otf`**
  (tectonic resuelve los del bundle: `lmmono10-regular.otf`, `texgyrecursor-regular.otf`, …).
- **`\pageref{LastPage}` con hyperref en el pie** → "Annotation out of page boundary".
  Se usa **`\pageref*`** (sin hipervínculo) + `\PassOptionsToPackage{hidelinks}{hyperref}`.
- **`\ifstrempty{#1}{...}` dentro de las claves de `\newtcolorbox`** rompe pgfkeys
  ("Illegal parameter number"). `title={#1}` pelón sí funciona → el `.sty` usa un **wrapper**
  que elige entre caja con/sin título fuera de la lista de claves.
- **Comentarios `%` en el template pandoc:** pandoc interpola sus variables `$var$` **incluso
  dentro de comentarios** → nunca escribas `$stylepkg$`/`$body$` con signos `$` en los
  comentarios del template (se sustituyen y mutilan el archivo). Ya está saneado.
- **Warning `Deprecated: --listings`** (pandoc 3.10): es solo un aviso; `--listings` sigue
  emitiendo `lstlisting`, que es lo que el `.sty` estiliza. Se ignora.
- **`~~tachado~~` de GFM emite `\st`** (pandoc 3.x, del paquete `soul`), no `\sout`. El template
  no carga `soul` (frágil bajo XeTeX) → define `\providecommand{\st}[1]{\sout{#1}}` mapeándolo a
  `ulem` (ya cargado). Sin ese mapeo, cualquier `~~texto~~` rompía con "Undefined control sequence".
- **Includes/imágenes relativas con `--out` a otro dir:** tectonic **ignora `TEXINPUTS`**; la vía
  real es **`-Z search-path=<dir del .md>`** (ya cableado en el tooling). Así `\input{snip.tex}`
  y `![](foto.png)` (junto al `.md`) se resuelven aunque la salida vaya a otro directorio.

## Escribir tu propio `.sty` (la única palanca de estilo)

Copia `assets/md2texpdf.sty` y edita. Reglas para que compile en tectonic:
- **NO recargues `hyperref`** (lo carga el template al final); ajústalo con `\hypersetup`.
- El template ya carga el **plumbing** (graphicx, longtable/booktabs, listings, amssymb, y las
  macros de pandoc `\tightlist`/`\pandocbounded`/`\passthrough`) → tu `.sty` solo pone **formato**.
- Fuentes: por **archivo `.otf`** vía fontspec, o NFSS (helvet/T1). Nunca `\setmainfont` por nombre.
- Palancas rápidas: `\definecolor{accent}{HTML}{...}` (acento global), el bloque `geometry`
  (márgenes), los `\newtcolorbox`/wrapper `recuadro`/`nota`/`aviso`, el `\lstset`.
- Metadata: consume `\mfTitle`/`\mfSubtitle`/`\mfConfidencial`/`\mfFecha`/`\mfZona`
  (el template las define desde el front-matter; el `.sty` les da default vacío).
- Lenguajes de código nuevos: `\lstdefinelanguage{<lang>}{...}` (como el `yara` incluido).

## Estructura del skill
```
md-a-tex-pdf/
├── SKILL.md
├── scripts/md2texpdf.sh          # el tooling (md, sty) -> (tex, pdf)
└── assets/
    ├── md2texpdf.sty             # estilo default (swappable con --sty)
    ├── pandoc-template.tex       # template mínimo (plumbing + \usepackage{<sty>})
    ├── filtro-divs.lua           # ::: recuadro/nota/aviso -> tcolorbox
    └── filtro-diagramas.lua      # ```mermaid```/```dot``` -> imagen embebida
```

## Límites conocidos / pendientes
- **Escotilla raw-LaTeX y `\input` de un `.tex` suelto: FUNCIONAN** (ver §6) — `raw_attribute` en
  pandoc + `-Z search-path` en tectonic. Un include faltante **falla fuerte** (no en silencio).
  Sigue siendo último recurso (rompe la separación contenido/formato).
- `--syntax-highlighting=idiomatic` (reemplazo de `--listings` en pandoc futuro): migrar cuando
  se retire `--listings`. Hoy `--listings` funciona (solo warning).
- Estilo **por-lenguaje** de código: hoy hay un `\lstset` global + `yara` definido; afinar
  paletas por lenguaje es trabajo de hand-tuning del `.sty`.
- **Zebra** en tablas: el color existe en el `.sty` pero no se aplica automático a las longtable
  de pandoc (romper booktabs es frágil) → opt-in al retocar el `.tex`.
- mermaid depende de Chromium (vía npx): en un entorno sin red/headless-roto, el diagrama sale
  como aviso — no rompe la compilación.
