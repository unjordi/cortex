#!/usr/bin/env bash
# capturar.sh [prueba.sh|red.sh] — rehace traza.log, o traza-red.log: lo que strace ve al correr ese guion del repo de juguete en un Debian de Docker, con las mismas opciones que
# los rastreos. Los números de proceso cambian en cada corrida; se renumeran desde 1 en orden de aparición, y con eso sale idéntica.
#   bash brain/tests/fixtures/uso/capturar.sh > brain/tests/fixtures/uso/traza.log
#   bash brain/tests/fixtures/uso/capturar.sh red.sh > brain/tests/fixtures/uso/traza-red.log
set -euo pipefail
docker run --rm --cap-add SYS_PTRACE -v "$(cd "$(dirname "$0")" && pwd)":/f:ro debian:bookworm bash -c '
  { apt-get update -qq; apt-get install -y -qq strace perl; } >/dev/null 2>&1; cp -r /f/repo /w; cd /w
  strace -f -y -s 300 --seccomp-bpf -e trace=execve,connect,open,openat,clone,clone3,fork,vfork -e signal=none -o /t.log bash $0 >/dev/null
  grep -vE "\"/(etc|usr|lib|proc|dev)[^\"]*\", O_|ENOENT|\+\+\+" /t.log | perl -pe "s/^(\d+)/\$p{\$1} ||= ++\$n/e; s/^(\d+ +(?:v?fork|clone3?)\(.*= )(\d+)\$/\$1 . (\$p{\$2} ||= ++\$n)/e; s/0x[0-9a-f]+/0x0/g; s/socket:\[\d+\]/socket:[0]/g"' "${1:-prueba.sh}"
