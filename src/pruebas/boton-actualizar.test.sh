#!/usr/bin/env bash
# El botón ⬆ de cada widget (Mac, KDE, GNOME): corre el comando REAL que arma el widget, contra un origen de git
# local y un HOME falso. El instalador del origen solo anota desde dónde corrió y qué versión traía.
set -uo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"; RAIZ="$(cd "$AQUI/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; WPID=""; trap '[ -n "$WPID" ] && kill "$WPID" 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
g() { git -c user.name=t -c user.email=t@t "$@"; }

ORIGEN="$T/origen"; mkdir -p "$ORIGEN/macos"; g init -q -b main "$ORIGEN"
inst='#!/usr/bin/env bash
R="$(cd "$(dirname "$0")'; printf '%s" && pwd)"; echo "$(cat "$R/v") en ${R#$HOME/}" >> "$HOME/instalado"\n' "$inst" > "$ORIGEN/install.sh"
printf '%s/.." && pwd)"; echo "$(cat "$R/v") en ${R#$HOME/}" >> "$HOME/instalado"\n' "$inst" > "$ORIGEN/macos/install.sh"
echo v1 > "$ORIGEN/v"; g -C "$ORIGEN" add -A; g -C "$ORIGEN" commit -qm v1
V1="$(g -C "$ORIGEN" rev-parse HEAD)"; echo v2 > "$ORIGEN/v"; g -C "$ORIGEN" commit -qam v2

if [ "$(uname)" = Darwin ] && command -v swiftc >/dev/null 2>&1; then
  echo 'print(Updater.comandoActualizar(clon: CommandLine.arguments[1]), terminator: "")' > "$T/main.swift"
  swiftc -o "$T/mac" "$RAIZ/macos/Sources/Cortex/Updater.swift" "$T/main.swift" 2> "$T/err" || { echo "no compiló:"; head -5 "$T/err"; exit 2; }
  WIDGETS="mac kde gnome"
else WIDGETS="kde gnome"; fi

# caso <widget> <escenario> <ruta del clon bajo HOME>: HOME nuevo con el clon en v1, en una rama vieja y con un
# archivo tocado a mano, y un proceso que hace de widget abierto. `pgrep` está sustituido: solo encuentra a ese.
preparar() {
  H="$T/$1-$2"; mkdir -p "$H/stubs"; CLON="$H/$3"; mkdir -p "$(dirname "$CLON")"
  g clone -q "$ORIGEN" "$CLON"; g -C "$CLON" checkout -q -B rama-vieja "$V1"; echo "a mano" >> "$CLON/v"
  [ -n "$WPID" ] && kill "$WPID" 2>/dev/null; sleep 300 & WPID=$!; disown
  printf '#!/bin/sh\necho %s\n' "$WPID" > "$H/stubs/pgrep"; chmod +x "$H/stubs/pgrep"
  echo "export PATH=\"$H/stubs:$PATH\"" > "$H/.bash_profile"
  [ "$(env -i HOME="$H" /bin/bash -lc 'command -v pgrep')" = "$H/stubs/pgrep" ] || { echo "no se pudo aislar pgrep"; exit 2; }
}
pulsar() {
  local w="$1" cmd lk="$H/Library/Caches/cortex/.updating" i visto=0
  if [ "$w" = mac ]; then cmd="$("$T/mac" "$CLON")"; else cmd="$(node "$AQUI/widget-linux.mjs" "$w" comando "$CLON")"; fi
  cmd="${cmd//\/tmp\/cortex-update.log/$H/log}"
  env -i HOME="$H" GIT_CONFIG_GLOBAL=/dev/null /bin/bash -lc "$cmd" > "$H/log2" 2>&1
  [ "$w" = mac ] || return 0
  # Corre desprendido y con un segundo de espera: se da por terminado cuando soltó su candado, o cuando avisó
  # que no iba a correr.
  for i in $(seq 300); do
    sleep 0.1; [ -d "$lk" ] && visto=1
    grep -q 'abortando' "$H/log" 2>/dev/null && return 0
    [ "${visto:-0}" = 1 ] && [ ! -d "$lk" ] && return 0
  done
}
instalado() { cat "$H/instalado" 2>/dev/null | tr '\n' '|'; }
existe() { [ -e "$1" ] && echo si || echo no; }
vivo() { kill -0 "$WPID" 2>/dev/null && echo si || echo no; }

for w in $WIDGETS; do
  preparar $w viejo .claude-brain; pulsar $w
  es "$w: el clon con el nombre viejo se muda y se instala lo último" "$(instalado)" "v2 en .cortex|"
  es "$w: no queda el clon viejo" "$(existe "$H/.claude-brain")" no
  es "$w: lo tocado a mano queda en un stash" "$(g -C "$H/.cortex" stash show -p 2>/dev/null | grep -c '^+a mano')" 1
  [ $w = mac ] && es "mac: cierra el widget anterior para abrir el nuevo" "$(vivo)" no

  preparar $w propio "mis cosas/cortex"; pulsar $w
  es "$w: un clon propio se actualiza en su sitio" "$(instalado)" "v2 en mis cosas/cortex|"
  es "$w: y no aparece otro en ~/.cortex" "$(existe "$H/.cortex")" no

  preparar $w sinred .cortex; g -C "$CLON" remote set-url origin "$T/no-existe"; pulsar $w
  es "$w: sin red no instala nada" "$(instalado)" ""
  es "$w: sin red conserva lo tocado a mano en su lugar" "$(tail -1 "$CLON/v")" "a mano"
  es "$w: sin red el widget sigue abierto" "$(vivo)" si
done
if [ -x "$T/mac" ]; then   # el candado contra dos clics: solo cede si quien lo tomó ya no vive
  preparar mac encurso .cortex; mkdir -p "$H/Library/Caches/cortex/.updating"; echo $$ > "$H/Library/Caches/cortex/.updating/pid"
  pulsar mac; es "mac: con otra actualización en curso no arranca una segunda" "$(instalado)$(grep -c 'en curso' "$H/log")" 1
  preparar mac huerfano .cortex; mkdir -p "$H/Library/Caches/cortex/.updating"; (exit 0) & muerto=$!; wait $muerto; echo $muerto > "$H/Library/Caches/cortex/.updating/pid"
  pulsar mac; for i in $(seq 30); do [ -s "$H/instalado" ] && break; sleep 0.1; done   # el candado muerto también se suelta
  es "mac: un candado que dejó una actualización muerta no bloquea el botón" "$(instalado)" "v2 en .cortex|"
fi
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
