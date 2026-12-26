# Adaptador de cortex para el mecanismo del registro de auditoría (skill estandar-pruebas §7).
# Lo consumen brain/skills/estandar-pruebas/sonda-registro.sh y correr-pruebas.sh (genéricos).
# La suite de cortex es brain/test-brain.sh: bash PLANO (no xUnit). La unidad de «prueba» es cada aserto
# `ok "..."` / `bad "..."`; su huella es la línea que lo contiene. Una suite estructurada (xUnit) daría una
# huella por método, más robusta — este es el adaptador de REFERENCIA del contrato, no el caso ideal.
_TB="brain/test-brain.sh"

adaptador_sdk() { bash --version 2>/dev/null | head -1; }

# UN solo proyecto de pruebas: toda la batería. Entradas de huella = todos los archivos del repo, también los que aún no
# están en git: la suite prueba hooks, skills, instaladores, widgets, documentación y fixtures, y una lista a mano deja fuera
# alguno. test-brain aísla lo suyo (FAKEHOME/sandbox) → no toca el entorno (0).
adaptador_listar_proyectos() {
  printf 'test-brain\tbash %s\t%s\t0\n' "$_TB" \
    "$(git ls-files -co --exclude-standard | while IFS= read -r f; do [ -f "$f" ] && printf '%s ' "$f"; done)"
}

# Una prueba = un `bad "<desc>"` (cada aserto tiene exactamente uno; su `ok` puede ir en otro renglón).
# Huella = sha256 del PÁRRAFO completo (entre líneas en blanco) + la descripción: cubre el escenario que lo
# arma y los casos que llaman a un helper después de definirlo. Cambiar algo del párrafo caduca sus filas.
adaptador_listar_pruebas() {
  perl -MDigest::SHA=sha256_hex -00 -ne '
    my $blk = $_;
    for my $l (split /\n/, $blk) {
      next if $l =~ /^\s*#/ || $l =~ /\b(?:ok|bad)\(\)/;
      while ($l =~ /(?:^|[^A-Za-z_])bad\s+"((?:[^"\\]|\\.)*)"/g) {
        print sha256_hex($blk . "\0" . $1), "\t", $1, "\n" if length $1;
      }
    }
  ' "$_TB"
}

# Corre la batería parado en la raíz; cada prueba que falla imprime "FAIL: <descripción>". La usa revision-ci.sh sobre el código de la base.
adaptador_correr_bateria() { bash "$_TB"; }
