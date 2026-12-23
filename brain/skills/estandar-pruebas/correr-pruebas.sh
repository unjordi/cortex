#!/usr/bin/env bash
# correr-pruebas.sh — corre la batería del repo omitiendo los proyectos que YA pasaron en verde y no cambiaron.
#
# UN solo script, igual en local y en CI (skill estandar-pruebas §7, decisión de unjordi: granularidad POR
# PROYECTO DE PRUEBAS). Por cada proyecto el adaptador da su comando, sus ENTRADAS de huella y si TOCA EL
# ENTORNO. La llave de caché = sha256(entradas-en-disco) + SDK + OS; se calcula sobre los archivos EN DISCO
# (lo sin commitear invalida el verde). La caché vive SIN versionar, una por máquina/CI.
#   NUNCA se omite: un proyecto que toca el entorno (contenedores, red real, sudo, BD), ni NADA con --completa
#   (cierre de épica / antes de un release). Ante la duda, se corre (una omisión equivocada es un verde falso).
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
REPO_ID="$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")"
SDK="$(command -v adaptador_sdk >/dev/null 2>&1 && adaptador_sdk || echo desconocido)"
OS="$(uname -sm)"

# Huella de un proyecto: el contenido de sus entradas en disco (globs expandidos, orden determinista) + SDK + OS.
huella_proyecto() {
  local entradas="$1" f e
  {
    for e in $entradas; do
      for f in $e; do [ -f "$f" ] && { printf '== %s ==\n' "$f"; cat "$f"; }; done
    done | LC_ALL=C sort
    printf 'SDK:%s\nOS:%s\n' "$SDK" "$OS"
  } | sha256
}

corridos=0 omitidos=0 fallidos=0
detalle_omit=""; detalle_fail=""
while IFS=$'\t' read -r nombre cmd entradas toca; do
  [ -n "${nombre:-}" ] || continue
  llave="$(huella_proyecto "$entradas")"
  marca="$CACHE_DIR/$REPO_ID/$nombre/$llave"
  if [ "$COMPLETA" = 0 ] && [ "${toca:-0}" != 1 ] && [ -f "$marca" ]; then
    omitidos=$((omitidos+1)); detalle_omit="${detalle_omit}  · $nombre (ya en verde, sin cambios)"$'\n'
    continue
  fi
  etiqueta=""; [ "${toca:-0}" = 1 ] && etiqueta=" (toca entorno)"
  echo "[correr-pruebas] corriendo: $nombre$etiqueta" >&2
  if ( eval "$cmd" ); then
    corridos=$((corridos+1))
    mkdir -p "$(dirname "$marca")" && : > "$marca"   # verde → se recuerda (solo si no toca entorno tiene sentido, pero se guarda igual; --completa/toca lo re-corre)
  else
    fallidos=$((fallidos+1)); detalle_fail="${detalle_fail}  · $nombre"$'\n'
  fi
done <<EOF
$(adaptador_listar_proyectos)
EOF

{
  echo "[correr-pruebas] $corridos corridos · $omitidos omitidos (ya en verde) · $fallidos fallidos  [$REPO_ID · $OS]"
  [ "$omitidos" -gt 0 ] && { echo "Omitidos (huella sin cambios; NUNCA se omiten los que tocan el entorno ni con --completa):"; printf '%s' "$detalle_omit"; }
  [ "$fallidos" -gt 0 ] && { echo "FALLIDOS:"; printf '%s' "$detalle_fail"; }
} >&2
[ "$fallidos" -eq 0 ]
