#!/usr/bin/env bash
# =====================================================================
#  md2texpdf.sh  —  (md, sty) -> (tex, pdf)  DESATENDIDO
#  ---------------------------------------------------------------------
#  Convierte 1..N Markdown a LaTeX (.tex) + PDF con tectonic, sin pedir
#  input. Contenido en el .md, TODO el formato en un .sty (swappable).
#  Conserva SIEMPRE el .tex (es un artefacto de primera clase).
#
#  Uso:
#    md2texpdf.sh <archivo.md> [más .md o globs...] [flags]
#
#  Flags:
#    --sty <archivo.sty>   Paquete de estilo (default: assets/md2texpdf.sty)
#    --out <dir>           Directorio de salida (default: junto a cada .md)
#    --toc                 Insertar tabla de contenidos
#    --keep-tex            (no-op; el .tex SIEMPRE se conserva) — por claridad
#    --standalone          (no-op; la salida SIEMPRE es un .tex compilable)
#    -h | --help           Esta ayuda
#
#  Salida por cada  entrada.md :  <out>/entrada.tex  +  <out>/entrada.pdf
#  Exit 0 solo si TODOS compilaron (tectonic exit 0 y PDF con >=1 página).
# =====================================================================
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEFAULT_STY="$SKILL_DIR/assets/md2texpdf.sty"
TEMPLATE="$SKILL_DIR/assets/pandoc-template.tex"
FILTRO_DIAG="$SKILL_DIR/assets/filtro-diagramas.lua"
FILTRO_DIVS="$SKILL_DIR/assets/filtro-divs.lua"

STY="$DEFAULT_STY"
OUTDIR=""
TOC=0
MDS=()

die() { echo "ERROR: $*" >&2; exit 2; }

usage() { sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0; }

# ---- parse args ----
while [ $# -gt 0 ]; do
  case "$1" in
    --sty)         STY="${2:?--sty requiere una ruta}"; shift 2 ;;
    --out)         OUTDIR="${2:?--out requiere un dir}"; shift 2 ;;
    --toc)         TOC=1; shift ;;
    --keep-tex|--standalone) shift ;;   # el .tex siempre se conserva / siempre standalone
    -h|--help)     usage ;;
    --) shift; while [ $# -gt 0 ]; do MDS+=("$1"); shift; done ;;
    -*) die "flag desconocido: $1" ;;
    *)  MDS+=("$1"); shift ;;
  esac
done

# ---- preflight ----
command -v pandoc   >/dev/null 2>&1 || die "falta pandoc. Instálalo con el gestor de tu sistema (brew, pacman, apt, winget)"
command -v tectonic >/dev/null 2>&1 || die "falta tectonic. Instálalo con el gestor de tu sistema (brew, pacman) o de tectonic-typesetting.github.io"
command -v pdfinfo  >/dev/null 2>&1 || echo "WARN: falta pdfinfo (poppler); QA de páginas se omite." >&2
[ -f "$TEMPLATE" ] || die "no encuentro el template: $TEMPLATE"
[ -f "$STY" ]      || die "no encuentro el .sty: $STY"
[ ${#MDS[@]} -gt 0 ] || die "no diste ningún .md. Uso: md2texpdf.sh <archivo.md> [flags]"

STYNAME="$(basename "$STY")"; STYNAME="${STYNAME%.sty}"
TOCFLAG=(); [ "$TOC" -eq 1 ] && TOCFLAG=(--toc)

FAILED=0
# Arrays INDEXADOS (no asociativos): bash 3.2 de macOS no trae `declare -A`.
SEEN_TEX=()      # rutas .tex ya usadas en ESTA corrida
SEEN_TEX_MD=()   # .md que produjo cada una (paralelo a SEEN_TEX)
SEEN_OUTDIR=()   # outdirs tocados -> para barrer .pptr.json al final (rm -f idempotente)
for MD in "${MDS[@]}"; do
  [ -f "$MD" ] || { echo "ERROR: no existe: $MD" >&2; FAILED=1; continue; }
  base="$(basename "$MD")"; base="${base%.*}"
  dir_of_md="$(cd "$(dirname "$MD")" && pwd)"
  out="${OUTDIR:-$dir_of_md}"
  mkdir -p "$out" || { echo "ERROR: no pude crear $out" >&2; FAILED=1; continue; }
  out="$(cd "$out" && pwd)"
  tex="$out/$base.tex"
  pdf="$out/$base.pdf"

  # Colisión de basename: dos .md distintos apuntan al MISMO .tex/.pdf de salida
  # (mismo basename hacia el mismo --out) -> el segundo PISARÍA al primero y su
  # PDF se perdería MUDO. Se avisa (mismo estilo que el aviso-al-pisar del .sty).
  prev_md=""
  for i in ${SEEN_TEX[@]+"${!SEEN_TEX[@]}"}; do
    if [ "${SEEN_TEX[$i]}" = "$tex" ]; then prev_md="${SEEN_TEX_MD[$i]}"; break; fi
  done
  if [ -n "$prev_md" ]; then
    echo "   WARN: colisión de salida: '$MD' pisaría el .tex/.pdf de '$prev_md'" >&2
    echo "         (mismo basename '$base' hacia '$out'). Usa --out distinto o renombra." >&2
  fi
  SEEN_TEX+=("$tex"); SEEN_TEX_MD+=("$MD")

  echo ">> $MD"

  # Idempotencia (regenerar LIMPIO): barre los intermedios de diagrama de ESTE
  # stem de corridas previas, para que no queden `-diag-N` HUÉRFANOS si esta vez
  # hay MENOS diagramas. pandoc + los filtros regeneran los vigentes durante el
  # paso (1); el .pptr.json (config transitoria de mermaid) se limpia al FINAL.
  # (El glob `-diag-*` NO toca el PDF final `$base.pdf` — exige `-diag-` primero.)
  rm -f "$out/$base"-diag-*.mmd "$out/$base"-diag-*.dot \
        "$out/$base"-diag-*.pdf "$out/$base"-diag-*.png 2>/dev/null
  SEEN_OUTDIR+=("$out")
  # el .sty debe estar junto al .tex para que tectonic lo encuentre.
  # Aviso si vamos a pisar un homónimo del usuario que NO es nuestra copia
  # (mismo nombre de .sty ya presente en el outdir, distinto del origen).
  sty_dst="$out/$STYNAME.sty"
  if [ -f "$sty_dst" ] && ! cmp -s "$STY" "$sty_dst" 2>/dev/null; then
    if [ "$(cd "$(dirname "$STY")" && pwd)/$(basename "$STY")" != "$sty_dst" ]; then
      echo "   WARN: sobrescribo $sty_dst (ya existía uno distinto en el outdir)." >&2
    fi
  fi
  cp -f "$STY" "$sty_dst"

  # aviso desatendido: si el .md trae diagramas y falta la herramienta.
  # OJO: los backticks del mensaje van ESCAPADOS (\`) para que echo no dispare
  # sustitución de comando (ejecutaría 'mermaid'/'dot' y mutilaría el aviso).
  # El regex acepta fences ``` y ~~~ (ambos válidos en pandoc/GFM) y AMBAS formas
  # del info-string: pelona (```mermaid) y con atributo (```{.mermaid}), que el
  # filtro TAMBIÉN renderiza -> paridad entre el pre-flight y lo que se procesa.
  if grep -qE '^(```+|~~~+)[[:space:]]*(mermaid|\{[^}]*\.mermaid)' "$MD" && ! command -v mmdc >/dev/null 2>&1 && ! command -v npx >/dev/null 2>&1; then
    echo "   WARN: hay bloques \`\`\`mermaid\`\`\` pero no encuentro mmdc ni npx -> saldrán como aviso en el PDF." >&2
  fi
  if grep -qE '^(```+|~~~+)[[:space:]]*(dot|graphviz|\{[^}]*\.(dot|graphviz))' "$MD" && ! command -v dot >/dev/null 2>&1; then
    echo "   WARN: hay bloques \`\`\`dot\`\`\` pero falta graphviz (brew install graphviz) -> saldrán como aviso." >&2
  fi

  # 1) Markdown -> LaTeX (standalone, con template + estilo por .sty + filtros)
  #    filtro-diagramas: ```mermaid```/```dot``` -> imagen (antes que divs, para
  #      que sus avisos de fallo se envuelvan como ::: aviso).
  #    filtro-divs: ::: recuadro/nota/aviso -> entornos tcolorbox del .sty.
  #    --listings: código como lstlisting (minted NO corre en tectonic).
  #    Las imágenes de diagramas se escriben en $out (junto al .tex).
  if ! MD2TEXPDF_ASSETDIR="$out" MD2TEXPDF_STEM="$base" pandoc "$MD" \
        --from=gfm+yaml_metadata_block+fenced_divs+raw_attribute \
        --to=latex \
        --standalone \
        --listings \
        --template="$TEMPLATE" \
        --variable=stylepkg:"$STYNAME" \
        --lua-filter="$FILTRO_DIAG" \
        --lua-filter="$FILTRO_DIVS" \
        --resource-path="$dir_of_md" \
        ${TOCFLAG[@]+"${TOCFLAG[@]}"} \
        --output="$tex"; then
    echo "   FALLO pandoc (.md -> .tex). Ver arriba." >&2
    FAILED=1; continue
  fi

  # 2) LaTeX -> PDF con tectonic (autocontenido; sin shell-escape)
  #    -Z search-path="<dir del .md>": tectonic IGNORA TEXINPUTS; esta es la vía
  #    real para que resuelva \input{snippet.tex} e imágenes RELATIVAS del usuario
  #    aunque --outdir sea otro dir. (El .tex y el .sty ya viven en $out.)
  log="$out/.$base.tectonic.log"
  if tectonic --chatter minimal -Z search-path="$dir_of_md" --outdir "$out" "$tex" >"$log" 2>&1; then
    tec_ok=1
  else
    tec_ok=0
  fi

  if [ "$tec_ok" -ne 1 ]; then
    echo "   FALLO tectonic (.tex -> .pdf). Errores reales:" >&2
    grep -iE "error|fatal|undefined|! " "$log" | head -20 >&2 || true
    echo "   (log completo: $log)" >&2
    FAILED=1; continue
  fi

  # 3) QA automática: PDF existe con >=1 página
  if command -v pdfinfo >/dev/null 2>&1; then
    pages="$(pdfinfo "$pdf" 2>/dev/null | awk '/^Pages:/{print $2}')"
    if [ -z "${pages:-}" ] || [ "$pages" -lt 1 ] 2>/dev/null; then
      echo "   FALLO QA: el PDF no tiene páginas legibles ($pdf)" >&2
      FAILED=1; continue
    fi
    echo "   OK  -> $tex  +  $pdf  ($pages pág.)"
  else
    [ -s "$pdf" ] && echo "   OK  -> $tex  +  $pdf  (páginas: sin pdfinfo)" || { echo "   FALLO: PDF vacío"; FAILED=1; }
  fi
  rm -f "$log"
done

# Limpieza final: la config transitoria de mermaid (.pptr.json) no es un
# entregable -> se retira de cada outdir tocado (rm -f idempotente: repetir un
# mismo outdir es inofensivo, así que no hace falta deduplicar).
for d in ${SEEN_OUTDIR[@]+"${SEEN_OUTDIR[@]}"}; do rm -f "$d/.pptr.json" 2>/dev/null; done

[ "$FAILED" -eq 0 ] && { echo "TODO OK."; exit 0; } || { echo "Hubo fallos (ver arriba)." >&2; exit 1; }
