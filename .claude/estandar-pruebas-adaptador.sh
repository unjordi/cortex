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

# Cada `ok "<desc>"` / `bad "<desc>"` → una prueba: nombre = la descripción. La HUELLA cubre el BLOQUE
# que ARMA la prueba —desde la última línea en blanco (inicio del escenario) hasta el aserto, inclusive—,
# no solo su línea: así cambiar el setup que monta el caso caduca la fila (requisito de adopción). Asertos
# distintos del mismo bloque tienen huellas distintas (cada uno incluye más líneas) y si se toca cualquier
# línea del setup compartido, todas caducan. UN solo proceso (perl + Digest::SHA).
adaptador_listar_pruebas() {
  perl -MDigest::SHA=sha256_hex -ne '
    if (/^\s*$/) { @blk = (); next; }           # línea en blanco = frontera del escenario (reinicia el bloque)
    push @blk, $_;
    next if /\b(?:ok|bad)\(\)/;                 # salta la definición de las funciones ok()/bad()
    next unless /(?:ok|bad)\s+"([^"]*)"/;
    my $desc = $1; next unless length $desc;
    print sha256_hex(join("", @blk)), "\t", $desc, "\n";
  ' "$_TB"
}
