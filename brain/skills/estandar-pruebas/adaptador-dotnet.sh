# shellcheck shell=bash
# Adaptador de .NET para el registro de auditoría (skill estandar-pruebas §7), listo para copiar a un repo:
#   cp ~/.claude/skills/estandar-pruebas/adaptador-dotnet.sh .claude/estandar-pruebas-adaptador.sh
# Lo consumen sonda-registro.sh, cerrar-slice.sh y correr-pruebas.sh. No compila nada: lee los .cs con perl.
#
# Una prueba = un método con [Fact], [Theory] o un derivado suyo, [Test], [TestCase], [TestMethod] o [DataTestMethod], en un proyecto de pruebas.
#   nombre   Proyecto/Clase.Método; si se repite, con su espacio de nombres y sus parámetros. No lleva la ruta: mover el archivo no pide nada.
#   huella   el método con sus atributos y lo que no es prueba en su misma clase (atributos, base, campos, constructor, auxiliares), sin
#            comentarios ni sangría.
# LÍMITE: lo que vive en otro archivo (una clase base, una fábrica, datos) no caduca la fila de las pruebas que lo usan; está entre los archivos
# que usan, y si cambia se vuelven a correr.

adaptador_sdk() { dotnet --version 2>/dev/null; }

# Un proyecto por renglón. Entradas: lo que se compila en él y en los proyectos que referencia, porque al correr no se ve (una interfaz, un
# enum, el .csproj); un espacio en una ruta va como %20. El rastreo ve cuáles usan la red, y esas corren siempre; al que use algo externo por otra vía, ponle 1.
adaptador_listar_proyectos() {
  local p; _dotnet_pruebas proyectos | while IFS= read -r p; do printf '%s\tadaptador_correr_proyecto %q\t%s\t0\n' "$(basename "$p" .csproj)" "$p" "$(_dotnet_entradas "$p" | tr '\n' ' ')"; done
}
_dotnet_entradas() {   # <proyecto.csproj>
  git -c core.quotepath=off ls-files -co --exclude-standard | perl -e '
    use File::Spec; my @f = <STDIN>; chomp @f; my (%v, @p) = (); push @p, $ARGV[0]; my @d;
    while (my $p = shift @p) { next if $v{$p}++; (my $d = $p) =~ s{[^/]*$}{}; push @d, $d; open my $h, "<", $p or next;
      while (<$h>) { while (/<ProjectReference\s[^>]*Include="([^"]+)"/g) { (my $r = $1) =~ tr{\\}{/}; my @c; for (split m{/}, "$d$r") { if ($_ eq "..") { pop @c } elsif ($_ ne "." && $_ ne "") { push @c, $_ } } push @p, join "/", @c } } }
    for my $f (@f) { next unless -f $f && $f !~ /\.md$/; print $f =~ s/ /%20/gr, "\n" if $f =~ m{(?:^|/)(?:Directory\.[^/]*\.(?:props|targets)|nuget\.config|global\.json)$}i || grep { index($f, $_) == 0 } @d }
  ' "$1"
}

adaptador_listar_pruebas() { _dotnet_pruebas pruebas; }

# La unidad es la clase, lo más chico cuyos archivos se pueden ver completos: "<proyecto.csproj>:<Espacio.Clase>".
adaptador_unidades() { _dotnet_pruebas unidades; }

adaptador_rastrear() { bash "${ESTANDAR_PRUEBAS_DIR:-$HOME/.claude/skills/estandar-pruebas}/rastrear-dotnet.sh" "$@"; }

# _dotnet_corre <archivo> <proyecto> [opciones]: corre dotnet test y deja en <archivo> los renglones "Passed|Failed|Skipped <prueba> [<tiempo>]".
_dotnet_corre() {
  local r="$1" rc; shift
  DOTNET_CLI_UI_LANGUAGE=en dotnet test "$@" --nologo --logger 'console;verbosity=normal' 2>&1 </dev/null | tee "$r.todo"; rc=${PIPESTATUS[0]}
  grep -E '^ *(Passed|Failed|Skipped) .*\[[^]]*\]$' "$r.todo" > "$r"; return "$rc"
}
# _dotnet_clases <proyecto> <Failed|Skipped> <archivo>: de esos renglones, las unidades.
_dotnet_clases() { P="$1" Q="$2" perl -ne 'if (/^ *$ENV{Q} (.*) \[[^]]*\]$/) { my $n = $1; $n =~ s/\(.*//; $n =~ s/\.[^.]*$//; $v{$n}++ or print "$ENV{P}:$n\n" }' "$3"; }

# _dotnet_sin_salir <archivo>: de las unidades que lee, las que no tienen ningún renglón ahí.
_dotnet_sin_salir() { local u; while IFS= read -r u; do grep -qF -e " ${u#*:}." "$1" || printf '%s\n' "$u"; done; }

# El proyecto completo: es el comando que da adaptador_listar_proyectos. Si algo falló, la clase de la que no salió nada (la corrida se cortó, o es
# una clase base) no cuenta como pasada: va con las que omitieron algo.
adaptador_correr_proyecto() (
  t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT; _dotnet_corre "$t/r" "$1"; rc=$?
  _dotnet_clases "$1" Failed "$t/r" >> "${FALLARON:-/dev/null}"; _dotnet_clases "$1" Skipped "$t/r" >> "${SALTARON:-/dev/null}"
  [ "$rc" = 0 ] || adaptador_unidades | cut -f3 | sort -u | while IFS= read -r u; do [ "${u%%:*}" != "$1" ] || printf '%s\n' "$u"; done | _dotnet_sin_salir "$t/r" >> "${SALTARON:-/dev/null}"
  return "$rc"
)

# Una clase base con pruebas no corre sola: sus pruebas salen con el nombre de quien la hereda, y pedirla por el suyo da "ninguna coincide" y un
# verde sin haber corrido nada. Si de alguna no aparece ninguna prueba, se corre su proyecto completo, aunque otra de las pedidas haya fallado.
adaptador_correr() (
  mal=0; t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT; printf '%s\n' "$@" | cut -d: -f1 | sort -u > "$t/proyectos"
  while IFS= read -r p; do
    f=""; for u in "$@"; do [ "${u%%:*}" != "$p" ] || f="$f${f:+|}FullyQualifiedName~${u#*:}."; done
    _dotnet_corre "$t/r" "$p" --filter "$f"; rc=$?
    _dotnet_clases "$p" Skipped "$t/r" >> "${SALTARON:-/dev/null}"; _dotnet_clases "$p" Failed "$t/r" > "$t/f"; cat "$t/f" >> "${FALLARON:-/dev/null}"
    for u in "$@"; do [ "${u%%:*}" != "$p" ] || echo "$u"; done > "$t/suyas"; _dotnet_sin_salir "$t/r" < "$t/suyas" > "$t/solas"
    if [ "$rc" != 0 ] && [ ! -s "$t/f" ]; then cat "$t/suyas" >> "${FALLARON:-/dev/null}"      # no compiló, o se cayó: todas
    elif [ -s "$t/solas" ]; then
      _dotnet_corre "$t/r" "$p" --no-build || { rc=1; cat "$t/solas" >> "${FALLARON:-/dev/null}"; }
      ! grep -q '^ *Skipped ' "$t/r" || cat "$t/solas" >> "${SALTARON:-/dev/null}"
    fi
    [ "$rc" = 0 ] || mal=1
  done < "$t/proyectos"
  return $mal
)

# De las rutas que lee, las que no están en un proyecto de pruebas.
adaptador_codigo() { awk 'NR == FNR { sub(/[^\/]*$/, ""); d[++n] = $0; next } { for (i = 1; i <= n; i++) if (index($0, d[i]) == 1) next; print }' <(_dotnet_pruebas proyectos) -; }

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
my (@sale, $RUTA);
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
  my $u = "$RUTA:" . ($ns ? "$ns." : '') . ($nombre =~ s/\./+/gr);
  push @sale, { proy => $proy, u => $u, corto => "$proy/$nombre.$_->[0]", largo => "$proy/" . ($ns ? "$ns." : '') . "$nombre.$_->[0]" . ($_->[1] =~ s/\s+/ /gr), h => seco($_->[2]) . "\0" . $r } for @metodos;
  return $hay || @metodos;
}
for my $f (@cs) {
  my $d = $f; 1 while $d =~ s{/[^/]*$}{} && !$proy{$d} && $d ne '.'; next unless $prueba{$d};
  my ($p) = $proy{$d} =~ m{([^/]+)\.csproj$}; utf8::decode($p); $RUTA = $proy{$d} =~ s{^\./}{}r; my ($x, $m) = limpia(lee($f));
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
  my $n = $veces{$_->{corto}} > 1 ? $_->{largo} : $_->{corto}; utf8::encode($_) for $n, $_->{h}, $_->{proy}, $_->{u}; print sha256_hex("$n\0$_->{h}"), "\t", ($modo eq 'unidades' ? "$_->{proy}\t$_->{u}" : $n), "\n";
}
PERL
}
