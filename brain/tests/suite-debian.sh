#!/usr/bin/env bash
# suite-debian.sh — corre la suite del cerebro COMPLETA en un Debian de Docker (mawk, jq 1.6, stat de GNU), como
# usuario normal y sobre una copia del árbol. En la Mac no se ven las diferencias de esas herramientas: córrela
# antes de cada release y cuando toques fechas de archivos, awk o jq.
#   bash brain/tests/suite-debian.sh [raíz del clon]      sale 0 solo con 0 FAIL
set -uo pipefail
R="$(cd "${1:-$(dirname "$0")/../..}" && pwd)"
docker run --rm -v "$R":/src:ro node:22-bookworm bash -c '
  apt-get update -qq >/dev/null; apt-get install -y -qq jq python3 procps shfmt lsof graphviz >/dev/null 2>&1
  cp -r /src /w; cd /w; rm -rf .git
  git config --global user.name t; git config --global user.email t@t; git config --global init.defaultBranch main
  git init -q .; git add -A; git commit -qm copia; git branch develop
  useradd -m ana; chown -R ana /w; cp ~/.gitconfig ~ana/; chown ana ~ana/.gitconfig
  su ana -c "bash brain/test-brain.sh" > /tmp/o 2>&1
  grep -E "^ *(FAIL|SKIP)|resultado:" /tmp/o | cut -c1-300; grep -q "resultado:.* 0 FAIL" /tmp/o'
