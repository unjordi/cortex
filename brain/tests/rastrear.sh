#!/usr/bin/env bash
# rastrear.sh [proyecto|sección …] — qué archivos del repo usa cada sección de la suite. Lo llama el adaptador del registro de pruebas.
# Corre cada sección sola en un Debian de Docker, sobre una copia de lo que git versiona o versionaría, mirando qué abre, e imprime
# "<proyecto>/<sección><TAB><archivos>" como lo describe brain/skills/estandar-pruebas/usa.py. Lo que en Debian se omite (Mac, Windows) no se
# puede mirar: de esas cuenta lo que nombran.
# Sale distinto de 0, sin renglón para ella, si una sección falla o no existe: lo que abrió a medias no dice qué usa.
#   RASTREAR_A_LA_VEZ   cuántas secciones a la vez (los núcleos de Docker)
set -uo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"
L="$(mktemp)" || exit 2; trap 'rm -f "$L"' EXIT
(cd "$R" && git -c core.quotepath=off ls-files -co --exclude-standard | while IFS= read -r f; do { [ ! -f "$f" ] && [ ! -L "$f" ]; } || printf '%s\0' "$f"; done | COPYFILE_DISABLE=1 tar --no-xattrs --null -T - -cf "$L") || exit 2
# la copia va por la entrada y no como carpeta montada: Docker Desktop y colima solo comparten algunas
docker run --rm -i --cap-add SYS_PTRACE -e V="${RASTREAR_A_LA_VEZ:-}" node:22-bookworm bash -c '
  mkdir /w && cd /w && tar -xf - || exit 2; exec </dev/null
  { apt-get update -qq; apt-get install -y -qq jq python3 procps shfmt lsof graphviz zsh strace; } >/dev/null 2>&1 || { echo "[rastrear] no pude preparar el contenedor" >&2; exit 2; }
  git config --system user.name t; git config --system user.email t@t; git config --system init.defaultBranch main
  git init -q .; git add -A; git commit -qm copia; git branch develop; useradd -m ana; mkdir /t; chown -R ana /w /t; cp brain/tests/rastrear.adentro.sh /t/
  export V="${V:-$(nproc)}"; su ana -c "bash /t/rastrear.adentro.sh $*"' _ "$@" < "$L"
