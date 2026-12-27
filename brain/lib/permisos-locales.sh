# shellcheck shell=bash
# permisos-locales.sh — pasa a settings.json los permisos que esta persona quiere en esta máquina. La usa install-brain.sh.
#
# Los datos viven en ~/.claude/permisos-locales.json, que escribe la persona y no viaja por git. Sin ese archivo no se toca nada:
#   { "permissions": { "allow": ["Bash(ssh *mi-servidor *)"] },
#     "autoMode": { "environment": ["mi-servidor es mi máquina de desarrollo"], "allow": ["…"] } }
#
# Se suma a lo que ya haya, sin repetir. Una regla suelta que ya cubre otra del archivo que nombra algo después del * (ssh *lab *)
# se quita; bajo "python3 *" o "*" no, porque auto mode suspende esas y la suelta es la que sirve. Lo que se
# quita del archivo se quita también de settings.json, y solo eso: ~/.claude/.permisos-locales-aplicados.json guarda lo que
# se puso la última vez. Una lista de autoMode que no existía nace con "$defaults"; sin él, Claude Code cambia sus reglas
# de fábrica por estas en lugar de sumarlas.
aplicar_permisos_locales() {   # <carpeta .claude>
  local d="$1" mio="$1/permisos-locales.json" antes="$1/.permisos-locales-aplicados.json" s="$1/settings.json" tmp
  [ -f "$mio" ] || [ -f "$antes" ] || return 0
  if [ -f "$mio" ] && ! jq -e 'type == "object" and ([.permissions.allow, .autoMode.environment, .autoMode.allow] | all(. == null or (type == "array" and all(type == "string"))))' "$mio" >/dev/null 2>&1; then
    echo "aviso: $mio no es un JSON con listas de textos; tus permisos se quedan como estaban." >&2; return 1
  fi
  [ -f "$s" ] || echo '{}' > "$s"; tmp="$(mktemp)" || return 1
  if ! jq --slurpfile m <(cat "$mio" 2>/dev/null || echo '{}') --slurpfile a <(cat "$antes" 2>/dev/null || echo '{}') '
    def patron: gsub("(?<c>[\\\\^$.|?+(){}\\[\\]])"; "\\\(.c)") | gsub(":\\*"; "*") | gsub("\\*"; ".*") | "^" + . + "$";
    def une($quiero; $puse; $nace): (. // $nace) | . - ($puse - $quiero) | . + ($quiero - .);
    ($m[0].permissions.allow // []) as $q
    | ([$q[] | select(test("^Bash\\(.*\\*.*[[:alnum:]]")) | patron]) as $amplias
    | (if ($q | length) > 0 or .permissions.allow != null then
        .permissions.allow |= (une($q; $a[0].permissions.allow // []; []) | map(. as $r | select(($q | index($r)) or ($amplias | any(. as $p | $r | test($p)) | not)))) else . end)
    | reduce ("environment", "allow") as $k (.; ($m[0].autoMode[$k] // []) as $q
        | if ($q | length) > 0 or .autoMode[$k] != null then .autoMode[$k] |= une($q; ($a[0].autoMode[$k] // []) - ["$defaults"]; ["$defaults"]) else . end)
  ' "$s" > "$tmp" 2>/dev/null || [ ! -s "$tmp" ]; then rm -f "$tmp"; echo "aviso: no pude sumar $mio a $s; quedó como estaba." >&2; return 1; fi
  cmp -s "$tmp" "$s" || cat "$tmp" > "$s"; rm -f "$tmp"
  if [ -f "$mio" ]; then cp "$mio" "$antes"; else rm -f "$antes"; fi
  echo "ok: permisos de esta máquina puestos en $s (de $mio)"
}
