#!/usr/bin/env bash
# capturar.sh [prueba.sh|red.sh|clonado.sh] — rehace traza.log, traza-red.log o traza-clon.log: lo que strace ve al correr ese guion del repo de juguete en un Debian de Docker, con las mismas opciones que
# los rastreos. Los números de proceso cambian en cada corrida; se renumeran desde 1 en orden de aparición, y con eso sale idéntica.
#   bash brain/tests/fixtures/uso/capturar.sh > brain/tests/fixtures/uso/traza.log
#   bash brain/tests/fixtures/uso/capturar.sh red.sh > brain/tests/fixtures/uso/traza-red.log
#   bash brain/tests/fixtures/uso/capturar.sh clonado.sh > brain/tests/fixtures/uso/traza-clon.log
set -euo pipefail
docker run --rm --cap-add SYS_PTRACE -v "$(cd "$(dirname "$0")" && pwd)":/f:ro debian:bookworm bash -c '
  { apt-get update -qq; apt-get install -y -qq strace perl git; } >/dev/null 2>&1; cp -r /f/repo /w; cd /w
  export GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z"; git config --global user.name t; git config --global user.email t@t; git init -q; git add -A; git commit -qm t; unset GIT_AUTHOR_DATE GIT_COMMITTER_DATE
  strace -f -y -s 300 --seccomp-bpf -e trace=execve,connect,open,openat,clone,clone3,fork,vfork -e signal=none -o /t.log bash $0 >/dev/null
  grep -vE "\"/(etc|usr|lib|proc|dev)[^\"]*\", O_|ENOENT|\+\+\+" /t.log | perl -pe "s/^(\d+) +/(\$p{\$1} ||= ++\$n) . q( )/e; s/^(\d+ +(?:(?:v?fork|clone3?)\(|<\.\.\. (?:v?fork|clone3?) resumed>).*= )(\d+)\$/\$1 . (\$p{\$2} ||= ++\$n)/e; s{/\.git/t\w{6}(?=[\">])}{/.git/tXXXXXX}g; s/0x[0-9a-f]+/0x0/g; s/socket:\[\d+\]/socket:[0]/g"' "${1:-prueba.sh}"
