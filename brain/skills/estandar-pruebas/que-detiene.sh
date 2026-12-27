# shellcheck shell=bash
# que-detiene.sh — UN solo lugar para decidir si un archivo versionado sin prueba detiene un cierre o solo se informa.
# La usan sonda-registro.sh y, a través de ella, cerrar-slice.sh.
#
#   que_detiene   lee rutas por la entrada (una por renglón, parado en la raíz del repo) y devuelve las que detienen
#
# Detiene lo que tiene algo que ejecutar. No detienen: la documentación (.md), lo que no es un programa (iconos, estilos, configuración,
# proyectos) ni un .cs que solo declara (interfaces, enums, constantes): ninguna prueba los puede correr.
que_detiene() {
  perl -ne '
    chomp; my $f = $_; next unless length $f && -f $f;
    my ($n) = $f =~ m{([^/]+)$}; my $ext = $n =~ /.\.([A-Za-z0-9]+)$/ ? lc $1 : "";
    if ($ext eq "") { open my $h, "<", $f or next; my $l = <$h> // ""; print "$f\n" if $l =~ /^#!/; next }
    next unless $ext =~ /^(?:sh|bash|zsh|ps1|psm1|bat|cmd|js|mjs|cjs|ts|tsx|jsx|vue|svelte|py|pl|rb|php|go|rs|java|kt|swift|c|cc|cpp|m|mm|cs|razor|cshtml|vb|fs|qml|sql|lua)$/;
    if ($ext eq "cs") {
      open my $h, "<", $f or next; local $/; my $t = <$h> // "";
      $t =~ s{//[^\n]*|/\*.*?\*/|\@?"(?:[^"\\\n]|\\.)*"}{}gs;
      next unless $t =~ /\b(?:class|struct|record)\b/ && $t =~ /=>|\)\s*(?::\s*(?:base|this)\s*\([^()]*\)\s*)?\{|\b(?:get|set|init)\s*[;{]|=\s*new\b/ || $t !~ /\b(?:class|struct|record|interface|enum|namespace|delegate)\b/;
    }
    print "$f\n";
  '
}
