#!/usr/bin/env bash
# publicar-release.sh — compila el widget de Windows del commit de origin/main y lo publica en el release rolling
# `windows-latest` (el que bajan bootstrap.ps1 y el botón ⬆). Hace lo mismo que release-windows.yml, desde una Mac o
# un Linux con el SDK de .NET: sirve cuando GitHub Actions no corre.
#
# Uso:  bash windows/publicar-release.sh [--sha <commit>] [--forzar] [--dry-run]
#   --sha <commit>   compila ese commit (default: origin/main tras un fetch)
#   --forzar         publica aunque `windows-latest` ya traiga ese build-sha
#   --dry-run        compila y empaqueta, pero no toca el release
# Requisitos: SDK de .NET 10, gh con sesión, git, unzip y red (baja jq la primera vez).

set -euo pipefail

REPO="unjordi/cortex"
TAG="windows-latest"
SHA=""; FORZAR=0; DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --sha) SHA="${2:?falta el commit}"; shift 2 ;;
    --forzar) FORZAR=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 0 ;;
    *) echo "[publicar-release] argumento desconocido: $1" >&2; exit 2 ;;
  esac
done

for c in git dotnet gh unzip; do
  command -v "$c" >/dev/null 2>&1 || { echo "[publicar-release] falta $c" >&2; exit 1; }
done

RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
git -C "$RAIZ" fetch -q origin
[ -n "$SHA" ] || SHA="$(git -C "$RAIZ" rev-parse origin/main)"
SHA="$(git -C "$RAIZ" rev-parse "$SHA^{commit}")"

publicado="$(gh release view "$TAG" --repo "$REPO" --json body -q .body 2>/dev/null | grep -oE 'build-sha: [0-9a-f]+' | head -1 | awk '{print $2}' || true)"
if [ "$publicado" = "$SHA" ] && [ "$FORZAR" -eq 0 ]; then
  echo "[publicar-release] $TAG ya trae $SHA; nada que hacer (--forzar para republicar)"
  exit 0
fi

TMP="$(mktemp -d)"
WT="$TMP/cortex"
limpiar() { git -C "$RAIZ" worktree remove --force "$WT" >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap limpiar EXIT

echo "[publicar-release] compilando ${SHA:0:8} (publicado: ${publicado:0:8}${publicado:+ }${publicado:-ninguno})"
git -C "$RAIZ" worktree add -q --detach "$WT" "$SHA"
dotnet publish "$WT/windows/src/Cortex/Cortex.csproj" -c Release -r win-x64 --self-contained true -p:EnableWindowsTargeting=true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o "$TMP/pub" -v q
EXE="$TMP/pub/Cortex.exe"; PAQ="$WT/windows/src/Cortex/obj/cortex-paquete.zip"
[ -f "$EXE" ] || { echo "[publicar-release] no se generó Cortex.exe" >&2; exit 1; }
traia="$(unzip -p "$PAQ" version.json)"
case "$traia" in *"\"sha\":\"${SHA:0:7}\""*) ;; *) echo "[publicar-release] el paquete del exe trae otra versión: $traia" >&2; exit 1 ;; esac
[ "$(unzip -l "$PAQ" | grep -cE ' (brain/install-brain\.(sh|ps1)|bin/jq\.exe|uninstall\.ps1)$')" = 4 ] || { echo "[publicar-release] al paquete le faltan piezas" >&2; exit 1; }
echo "[publicar-release] $(du -h "$EXE" | cut -f1) · $traia"

if [ "$DRY" -eq 1 ]; then
  echo "[publicar-release] (plan) borraría y recrearía $TAG con $EXE apuntando a $SHA"
  exit 0
fi

gh release delete "$TAG" --repo "$REPO" --cleanup-tag --yes >/dev/null 2>&1 || true
gh release create "$TAG" "$EXE" --repo "$REPO" --target "$SHA" \
  --title "Widget de Windows (rolling)" \
  --notes "Cortex para Windows en un solo exe: el widget, el cerebro y jq. Ábrelo y se instala; no clona ni compila.
build-sha: $SHA
El botón ⬆ del widget baja este exe y lo cambia." >/dev/null

ahora="$(gh release view "$TAG" --repo "$REPO" --json body -q .body | grep -oE 'build-sha: [0-9a-f]+' | awk '{print $2}')"
[ "$ahora" = "$SHA" ] || { echo "[publicar-release] el release quedó con build-sha '$ahora', no $SHA" >&2; exit 1; }
echo "[publicar-release] publicado $TAG @ ${SHA:0:8}"
