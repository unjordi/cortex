# shellcheck shell=bash
# Adaptador de .NET para el registro de auditoría (skill estandar-pruebas §7), listo para copiar a un repo:
#   cp ~/.claude/skills/estandar-pruebas/adaptador-dotnet.sh .claude/estandar-pruebas-adaptador.sh
# Lo consumen sonda-registro.sh, cerrar-slice.sh y correr-pruebas.sh. No compila nada: lee los .cs con perl.
#
# Una prueba = un método con [Fact], [Theory] o un derivado suyo, [Test], [TestCase], [TestMethod] o [DataTestMethod], en un proyecto de pruebas.
#   nombre   Proyecto/Clase.Método; si se repite, con su espacio de nombres y sus parámetros. No lleva la ruta: mover el archivo no pide nada.
#   huella   el método con sus atributos y lo que no es prueba en su misma clase (atributos, base, campos, constructor, auxiliares), sin
#            comentarios ni sangría.
# LÍMITE: lo que vive en otro archivo (una clase base, una fábrica, datos) no caduca la fila de las pruebas que lo usan.

adaptador_sdk() { dotnet --version 2>/dev/null; }

# Un proyecto por renglón. Van como "tocan el entorno" (1): corren siempre, porque desde aquí no se sabe cuáles usan una base o la red. Al que
# sea puro cálculo se le puede poner 0, y entonces se omite mientras no cambie nada del repo.
adaptador_listar_proyectos() {
  local p entradas
  entradas="$(git ls-files -co --exclude-standard | while IFS= read -r f; do [ -f "$f" ] && printf '%s ' "$f"; done)"
  _dotnet_pruebas proyectos | while IFS= read -r p; do printf '%s\tdotnet test %s --nologo\t%s\t1\n' "$(basename "$p" .csproj)" "$p" "$entradas"; done
}

adaptador_listar_pruebas() { _dotnet_pruebas pruebas; }

_dotnet_pruebas() {
  perl - "$1" <<'PERL'
use strict; use warnings; use File::Find; use Digest::SHA qw(sha256_hex);
# submódulos y copias de trabajo (carpetas con su propio .git) quedan fuera
my $modo = shift @ARGV; my (@cs, %proy);
sub lee { open my $h, '<:raw', $_[0] or die "no pude leer $_[0]\n"; local $/; my $t = <$h>; $t //= ''; $t =~ s/^\xEF\xBB\xBF//; $t =~ s/\r\n/\n/g; utf8::decode($t); $t }
find({ no_chdir => 1, preprocess => sub { grep { !/^(?:bin|obj|node_modules|\.[^.].*)$/ && !-e "$File::Find::dir/$_/.git" } sort @_ }, wanted => sub {
  if (/\.csproj$/) { my ($d) = m{^(.*)/[^/]*$}; $proy{$d} = $_ } elsif (/\.cs$/) { push @cs, $_ } } }, '.');
my %prueba = map { $_ => 1 } grep { $proy{$_} =~ /(?:Tests?|Pruebas)\.csproj$/i || lee($proy{$_}) =~ /Microsoft\.NET\.Test\.Sdk|xunit|NUnit|MSTest/i } keys %proy;
if ($modo eq 'proyectos') { print "$_\n" for map { s{^\./}{}r } map { $proy{$_} } sort keys %prueba; exit }

# Quita comentarios y directivas; devuelve el texto y una máscara del mismo largo con el contenido de las cadenas borrado, para contar llaves.
sub limpia {
  my $t = shift; my ($x, $m) = ('', '');
  pos($t) = 0;
  while (pos($t) < length $t) {
    if ($t =~ m{\G(?://[^\n]*|/\*.*?\*/)}gcs) { next }
    if ($t =~ /\G(?<![^\n])[ \t]*#[^\n]*/gc) { next }
    my $c;
    if    ($t =~ /\G(\$*("{3,}).*?\2"*)/gcs) { $c = $1 }                                       # """cruda"""
    elsif ($t =~ /\G((?:\$@|@\$|@)"(?:[^"]|"")*")/gcs) { $c = $1 }                             # @"literal"
    elsif ($t =~ /\G(\$?"(?:[^"\\\n]|\\.)*")/gcs) { $c = $1 }
    elsif ($t =~ /\G('(?:[^'\\\n]|\\[^\n]{1,9}?)')/gc) { $c = $1 }
    if (defined $c) { $x .= $c; $m .= '"' x length $c; next }
    $t =~ /\G(.)/gcs; $x .= $1; $m .= $1;
  }
  return ($x, $m);
}
# Parte el cuerpo de una clase en sus miembros: cada uno acaba en el ";" o la "}" que lo cierra.
sub miembros {
  my ($x, $m) = @_; my (@r, $n, $ini, $igual) = (); $n = 0; $ini = 0; $igual = 0;
  while ($m =~ /([{}()\[\];=])/g) {
    my ($c, $p) = ($1, pos($m));
    if ($c =~ /[{(\[]/) { $n++ } elsif ($c =~ /[)\]]/) { $n-- } elsif ($c eq '}') { $n-- } elsif ($c eq '=') { $igual = 1 if !$n && substr($m, $ini, $p - $ini) !~ /\boperator\s*[=!<>]+$/; next }
    next if $n || !($c eq ';' || ($c eq '}' && !$igual));
    push @r, [substr($x, $ini, $p - $ini), substr($m, $ini, $p - $ini)]; $ini = $p; $igual = 0;
  }
  return @r;
}
my $GRUPO; $GRUPO = qr/\[(?:[^\[\]]++|(??{$GRUPO}))*\]/;
sub seco { my $t = shift; join "\n", grep { length } map { s/^\s+|\s+$//gr } split /\n/, $t }
my @sale;
sub clase {
  my ($proy, $ns, $fuera, $x, $m) = @_;
  $m =~ /\b(?:class|struct|record)\s+(?:(?:class|struct)\s+)?(\w+)[^{;]*\{/ or return 0;
  my ($nombre, $abre) = ("$fuera$1", $+[0]); my $cierra = rindex($m, '}'); return 0 if $cierra < $abre;
  my (@metodos, @resto, $hay); push @resto, substr($x, 0, $abre);
  for (miembros(substr($x, $abre, $cierra - $abre), substr($m, $abre, $cierra - $abre))) {
    my ($mx, $mm) = @$_; my ($atr) = $mm =~ /^((?:\s*$GRUPO)*)/; my $sin = substr($mm, length $atr);
    if ($sin =~ /^\s*(?:\w+\s+)*?(?:class|struct|record)\s+\w/ && clase($proy, $ns, "$nombre.", $mx, $mm)) { $hay = 1; next }
    if ($atr =~ /[\[,\s.](?:\w*(?:Fact|Theory)|Test|TestCase(?:Source)?|TestMethod|DataTestMethod)(?:Attribute)?\s*[\](,]/ && $sin =~ /(\w+)\s*(?:<[^<>()]*>)?\s*(\((?:[^()]++|(?2))*\))/) {
      push @metodos, [$1, substr($mx, length($atr) + $-[2], $+[2] - $-[2]), $mx]; next;
    }
    push @resto, $mx;
  }
  my $r = join "\0", map { seco($_) } $resto[0], sort @resto[1 .. $#resto];
  push @sale, { corto => "$proy/$nombre.$_->[0]", largo => "$proy/" . ($ns ? "$ns." : '') . "$nombre.$_->[0]" . ($_->[1] =~ s/\s+/ /gr), h => seco($_->[2]) . "\0" . $r } for @metodos;
  return $hay || @metodos;
}
for my $f (@cs) {
  my $d = $f; 1 while $d =~ s{/[^/]*$}{} && !$proy{$d} && $d ne '.'; next unless $prueba{$d};
  my ($p) = $proy{$d} =~ m{([^/]+)\.csproj$}; utf8::decode($p); my ($x, $m) = limpia(lee($f));
  my ($ns) = $m =~ /\bnamespace\s+([\w.]+)/;
  # las clases de primer nivel: se entra a los namespace con llaves
  my @pend = ([$x, $m]);
  while (my $t = shift @pend) {
    for (miembros(@$t)) {
      my ($mx, $mm) = @$_;
      if ($mm =~ /^\s*namespace\s+[\w.]+\s*\{/) { my $a = $+[0]; my $c = rindex($mm, '}'); push @pend, [substr($mx, $a, $c - $a), substr($mm, $a, $c - $a)]; next }
      clase($p, $ns, '', $mx, $mm);
    }
  }
}
my %veces; $veces{$_->{corto}}++ for @sale;
for (sort { $a->{corto} cmp $b->{corto} || $a->{largo} cmp $b->{largo} } @sale) {
  my $n = $veces{$_->{corto}} > 1 ? $_->{largo} : $_->{corto}; utf8::encode($_) for $n, $_->{h}; print sha256_hex("$n\0$_->{h}"), "\t$n\n";
}
PERL
}
