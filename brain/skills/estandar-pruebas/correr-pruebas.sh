#!/usr/bin/env bash
# correr-pruebas.sh — corre la batería del repo omitiendo los proyectos que YA pasaron en verde y no cambiaron.
#
# UN solo script, igual en local y en CI (skill estandar-pruebas §7, decisión de unjordi: granularidad POR
# PROYECTO DE PRUEBAS). Por cada proyecto el adaptador da su comando, sus ENTRADAS de huella y si TOCA EL
# ENTORNO. La llave de caché = sha256(nombres de archivo ordenados + su contenido en ese orden + comando +
# adaptador + SDK + OS), sobre los archivos EN DISCO (lo sin commitear invalida el verde). La caché vive SIN
# versionar, una por máquina/CI.
#   NUNCA se omite: un proyecto que toca el entorno (contenedores, red real, sudo, BD), ni NADA con --completa
#   (cierre de épica / antes de un release). Ante la duda, se corre (una omisión equivocada es un verde falso):
#   una entrada que no expande a ningún archivo, o un SDK desconocido, NO guardan marca (se re-corre siempre).
#
# Uso: correr-pruebas.sh [--completa] [--adaptador <ruta>] [--cache-dir <ruta>]
#   Adaptador: `adaptador_listar_proyectos` → `<nombre>\t<cmd>\t<entradas>\t<toca_entorno 0|1>` por proyecto;
#              `adaptador_sdk` → cadena con la versión del toolchain (dotnet --version, bash --version, …).
set -uo pipefail

COMPLETA=0 ADAPTADOR="" CACHE_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --completa) COMPLETA=1; shift ;;
    --adaptador) ADAPTADOR="${2:-}"; shift 2 ;;
    --cache-dir) CACHE_DIR="${2:-}"; shift 2 ;;
    *) echo "[correr-pruebas] arg desconocido: $1" >&2; exit 2 ;;
  esac
done
ADAPTADOR="${ADAPTADOR:-./.claude/estandar-pruebas-adaptador.sh}"
CACHE_DIR="${CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/cortex/verde}"

[ -f "$ADAPTADOR" ] || { echo "[correr-pruebas] no hay adaptador en $ADAPTADOR" >&2; exit 2; }
# shellcheck source=/dev/null
. "$ADAPTADOR"
command -v adaptador_listar_proyectos >/dev/null 2>&1 || { echo "[correr-pruebas] el adaptador no define adaptador_listar_proyectos" >&2; exit 2; }

sha256() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | awk '{print $1}'; else sha256sum | awk '{print $1}'; fi; }
# Resolución ABSOLUTA del adaptador para la llave (dos adaptadores con el mismo basename no comparten caché).
ADAP_ABS="$(cd "$(dirname "$ADAPTADOR")" 2>/dev/null && printf '%s/%s' "$(pwd)" "$(basename "$ADAPTADOR")")"
REPO_ID="$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")"
SDK=""; command -v adaptador_sdk >/dev/null 2>&1 && SDK="$(adaptador_sdk 2>/dev/null)"   # vacío si no se conoce
OS="$(uname -sm)"

# Huella de un proyecto. Devuelve la llave por stdout; sale ≠0 si las entradas no expanden a ningún archivo
# (#2: no se cachea). Ordena los NOMBRES de archivo y concatena su contenido EN ESE ORDEN (#1: reordenar una
# línea entre/dentro de archivos SÍ cambia la llave). Incluye comando y adaptador (#3). El SDK (#4) va aparte:
# si está vacío, el llamador NO guarda marca.
huella_proyecto() {
  local entradas="$1" cmd="$2" e f n
  # Validar POR ENTRADA: cada entrada debe expandir a ≥1 archivo. Una entrada muerta (glob mal escrito) NO se
  # pierde en silencio —si no, el verde se conservaría al cambiar esos archivos— : es error (no se cachea).
  for e in $entradas; do
    n=0; for f in $e; do [ -f "$f" ] && n=$((n+1)); done
    [ "$n" -gt 0 ] || return 3
  done
  {
    for e in $entradas; do for f in $e; do [ -f "$f" ] && printf '%s\n' "$f"; done; done | LC_ALL=C sort -u \
      | while IFS= read -r f; do printf '== %s ==\n' "$f"; cat "$f"; done
    printf 'CMD:%s\nADAP:%s\nSDK:%s\nOS:%s\n' "$cmd" "$ADAP_ABS" "$SDK" "$OS"
  } | sha256
}

# CERO proyectos (adaptador roto, lista vacía) es un ERROR, no una batería en verde.
PROYECTOS="$(adaptador_listar_proyectos)" || { echo "[correr-pruebas] el adaptador falló al listar proyectos" >&2; exit 2; }
[ -n "$(printf '%s' "$PROYECTOS" | tr -d '[:space:]')" ] || { echo "[correr-pruebas] el adaptador listó CERO proyectos: no se corrió nada. Revisa $ADAPTADOR." >&2; exit 2; }

corridos=0 omitidos=0 fallidos=0
detalle_omit=""; detalle_fail=""
while IFS=$'\t' read -r nombre cmd entradas toca; do
  [ -n "${nombre:-}" ] || continue
  if ! llave="$(huella_proyecto "$entradas" "$cmd")"; then
    fallidos=$((fallidos+1)); detalle_fail="${detalle_fail}  · $nombre (entrada de huella sin archivos en disco: no se puede fingerprint ni cachear)"$'\n'
    continue
  fi
  marca="$CACHE_DIR/$REPO_ID/$nombre/$llave"
  if [ "$COMPLETA" = 0 ] && [ "${toca:-0}" != 1 ] && [ -f "$marca" ]; then
    omitidos=$((omitidos+1)); detalle_omit="${detalle_omit}  · $nombre (ya en verde, sin cambios)"$'\n'
    continue
  fi
  etiqueta=""; [ "${toca:-0}" = 1 ] && etiqueta=" (toca entorno)"
  echo "[correr-pruebas] corriendo: $nombre$etiqueta" >&2
  if ( eval "$cmd" ) </dev/null; then   # sin esto, un comando que lea de la entrada se come los proyectos que siguen
    corridos=$((corridos+1))
    # Solo se guarda marca si el verde es OMITIBLE con confianza: SDK conocido (#4) y NO toca entorno.
    if [ -n "$SDK" ] && [ "${toca:-0}" != 1 ]; then mkdir -p "$(dirname "$marca")" && : > "$marca"; fi
  else
    fallidos=$((fallidos+1)); detalle_fail="${detalle_fail}  · $nombre"$'\n'
  fi
done <<EOF
$PROYECTOS
EOF

{
  echo "[correr-pruebas] $corridos corridos · $omitidos omitidos (ya en verde) · $fallidos fallidos  [$REPO_ID · $OS · SDK:${SDK:-desconocido}]"
  [ "$omitidos" -gt 0 ] && { echo "Omitidos (huella sin cambios; NUNCA se omiten los que tocan el entorno ni con --completa):"; printf '%s' "$detalle_omit"; }
  [ "$fallidos" -gt 0 ] && { echo "FALLIDOS:"; printf '%s' "$detalle_fail"; }
  [ -z "$SDK" ] && echo "(SDK desconocido: no se guardó ninguna marca de verde — ante la duda, se corre)"
} >&2
[ "$fallidos" -eq 0 ]
