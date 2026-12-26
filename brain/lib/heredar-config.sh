#!/usr/bin/env bash
# heredar-config.sh — lo usan install.sh y macos/install.sh al actualizar desde un nombre anterior del widget.
# heredar_config <carpeta nueva> <carpeta anterior>…  copia a la nueva cada archivo de las anteriores que ahí falte: topes y
# carpeta compartida (limits.env), identidad de la máquina (machine-id), cuenta fijada, token del broker. Lo que la nueva ya
# tiene manda; entre las anteriores, la primera que se nombra. No borra nada. Sale 1 si algo no se pudo copiar.
heredar_config() {
  local nueva="$1" vieja f rc=0; shift
  for vieja in "$@"; do
    [ -d "$vieja" ] || continue
    for f in "$vieja"/*; do
      [ -f "$f" ] && [ ! -e "$nueva/${f##*/}" ] || continue
      if mkdir -p "$nueva" && cp -p "$f" "$nueva/${f##*/}"; then echo "    conservé ${f##*/} de $vieja"
      else echo "    no pude copiar $f; dejo $vieja como está" >&2; rc=1; fi
    done
  done
  return "$rc"
}
