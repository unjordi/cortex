# Adaptador de cortex para el mecanismo del registro de auditoría (skill estandar-pruebas §7).
# Lo consumen brain/skills/estandar-pruebas/sonda-registro.sh y correr-pruebas.sh (genéricos).
# La suite de cortex es brain/test-brain.sh: bash PLANO (no xUnit). La unidad de «prueba» es cada aserto
# `ok "..."` / `bad "..."`; su huella es la línea que lo contiene. Una suite estructurada (xUnit) daría una
# huella por método, más robusta — este es el adaptador de REFERENCIA del contrato, no el caso ideal.
_TB="brain/test-brain.sh"

adaptador_sdk() { bash --version 2>/dev/null | head -1; }

# UN solo proyecto de pruebas: toda la batería. Entradas de huella = la suite + lo que de verdad prueba
# (los hooks y las libs/skills .sh). test-brain aísla lo suyo (FAKEHOME/sandbox) → no toca el entorno (0).
adaptador_listar_proyectos() {
  printf 'test-brain\tbash %s\t%s\t0\n' "$_TB" 'brain/test-brain.sh brain/hooks/*.sh brain/skills/*/*.sh'
}

# Cada `ok "<desc>"` / `bad "<desc>"` → una prueba: nombre = la descripción, huella = sha256 de la línea.
# UN solo proceso (perl + Digest::SHA) para no forkear un shasum por línea (la suite tiene ~1500 asertos).
adaptador_listar_pruebas() {
  perl -MDigest::SHA=sha256_hex -ne '
    next if /\b(?:ok|bad)\(\)/;                 # salta la definición de las funciones ok()/bad()
    next unless /(?:ok|bad)\s+"([^"]*)"/;
    my $desc = $1; next unless length $desc;
    (my $line = $_) =~ s/\r?\n$//;
    print sha256_hex($line), "\t", $desc, "\n";
  ' "$_TB"
}
