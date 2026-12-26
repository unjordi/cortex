# Adaptador de cortex para el mecanismo del registro de auditoría (skill estandar-pruebas §7).
# Lo consumen brain/skills/estandar-pruebas/sonda-registro.sh y correr-pruebas.sh (genéricos).
# La suite es brain/test-brain.sh, que corre las secciones de brain/tests/secciones/<proyecto>/. La unidad de prueba es cada aserto
# `ok "..."` / `bad "..."` de una sección.
_TB="brain/test-brain.sh"

adaptador_sdk() { bash --version | head -n 1; git --version; jq --version; node --version; perl -e 'print "perl $]\n"'; python3 --version; } 2>/dev/null

# Un proyecto por carpeta de secciones. Ninguna toca el entorno: corren contra un $HOME falso. Lo que usa cada sección lo dice su renglón del
# registro; aquí van solo el corredor y el arranque.
adaptador_listar_proyectos() {
  local d; for d in brain/tests/secciones/*/; do d="$(basename "$d")"; printf '%s\tbash %s %s\tbrain/test-brain.sh brain/tests/arranque.sh\t0\n' "$d" "$_TB" "$d"; done
}

# Una prueba = un `bad "<desc>"` (cada aserto tiene exactamente uno; su `ok` puede ir en otro renglón).
# Huella = sha256 del PÁRRAFO completo (entre líneas en blanco) + la descripción: cubre el escenario que lo
# arma y los casos que llaman a un helper después de definirlo. Cambiar algo del párrafo caduca sus filas; mudarlo de archivo, no.
adaptador_listar_pruebas() { _cortex_pruebas | cut -f1,2; }

# La unidad es la sección, lo más chico que corre solo: "<proyecto>/<sección>".
adaptador_unidades() { _cortex_pruebas | cut -f1,3,4; }

adaptador_rastrear() { bash brain/tests/rastrear.sh "$@"; }

adaptador_correr() { local u; for u in "$@"; do set -- "$@" "brain/tests/secciones/$u.sh"; shift; done; bash "$_TB" "$@"; }

# De las rutas que lee, las que son producto y no pruebas.
adaptador_codigo() { grep -vE '^(brain/tests/|brain/test-brain\.sh$|src/pruebas/|windows/pruebas/|macos/pruebas/|\.claude/estandar-pruebas-adaptador\.sh$)' || true; }

_cortex_pruebas() {
  local f u; find brain/tests/secciones -name '*.sh' -type f | LC_ALL=C sort | while IFS= read -r f; do
  u="${f#brain/tests/secciones/}"; u="${u%.sh}"
  U="${u%%/*}	$u" perl -MDigest::SHA=sha256_hex -00 -ne '
    (my $blk = $_) =~ s/\n+\z/\n\n/;   # al final del archivo no hay línea en blanco
    for my $l (split /\n/, $blk) {
      next if $l =~ /^\s*#/ || $l =~ /\b(?:ok|bad)\(\)/;
      while ($l =~ /(?:^|[^A-Za-z_])bad\s+"((?:[^"\\]|\\.)*)"/g) {
        print sha256_hex($blk . "\0" . $1), "\t$1\t$ENV{U}\n" if length $1;
      }
    }
  ' "$f"; done
}

# Corre la batería parado en la raíz; cada prueba que falla imprime "FAIL: <descripción>". La usa revision-ci.sh sobre el código de la base.
adaptador_correr_bateria() { bash "$_TB"; }
