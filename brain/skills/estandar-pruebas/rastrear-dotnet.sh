#!/usr/bin/env bash
# rastrear-dotnet.sh <proyecto.csproj>:<Espacio.Clase> … — qué archivos del repo usa cada clase de pruebas. Lo llama el adaptador de .NET,
# parado en la raíz del repo. Corre cada clase en su propio proceso, en un contenedor del SDK y sobre una copia: coverlet dice qué código
# ejecutó y strace qué archivos abrió (configuración, plantillas, SQL). Va por clase, no por método, porque lo que un proceso carga una
# vez (un modelo de EF, un estático) solo se vería en la primera prueba que lo toca.
# Imprime "<unidad><TAB><archivos>" como lo describe usa.py. De una clase que falla o que no corrió nada (le falta una base, la red) no
# imprime renglón y sale distinto de 0: lo que alcanzó a usar no dice qué usa.
#   RASTREAR_IMAGEN     imagen del SDK (mcr.microsoft.com/dotnet/sdk:<versión de los proyectos de pruebas>)
#   RASTREAR_A_LA_VEZ   cuántas clases a la vez (los núcleos de Docker)
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${1:-}" != --adentro ]; then
  R="$(git rev-parse --show-toplevel)" || exit 2
  [ $# -gt 0 ] || { echo "[rastrear-dotnet] di qué clases: <proyecto.csproj>:<Espacio.Clase>" >&2; exit 2; }
  v="$(grep -rhoE '<TargetFrameworks?>[^<]*net[0-9]+\.[0-9]+' --include='*.csproj' --include='Directory.Build.props' "$R" | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -n 1)"
  L="$(mktemp -d)" || exit 2; trap 'rm -rf "$L"' EXIT; printf '%s\n' "$@" > "$L/clases"; cp "$AQUI/usa.py" "$AQUI/rastrear-dotnet.sh" "$L/"
  # Solo lo que git versiona o versionaría, como está en disco: ni .env ni certificados entran al contenedor.
  (cd "$R" && git -c core.quotepath=off ls-files -co --exclude-standard | while IFS= read -r f; do [ ! -f "$f" ] || printf '%s\0' "$f"; done | COPYFILE_DISABLE=1 tar --no-xattrs --null -T - -cf "$L/repo.tar") || exit 2
  mkdir -p "$HOME/.nuget/packages"
  # va por la entrada y no como carpeta montada: Docker Desktop y colima solo comparten algunas
  COPYFILE_DISABLE=1 tar --no-xattrs -C "$L" -cf - . | docker run --rm -i --cap-add SYS_PTRACE -v "$HOME/.nuget/packages":/nuget:ro -e NUGET_FALLBACK_PACKAGES=/nuget -e V="${RASTREAR_A_LA_VEZ:-}" \
    -e DOTNET_CLI_TELEMETRY_OPTOUT=1 -e DOTNET_NOLOGO=1 "${RASTREAR_IMAGEN:-mcr.microsoft.com/dotnet/sdk:${v:-10.0}}" bash -c 'mkdir /r && tar -xf - -C /r && bash /r/rastrear-dotnet.sh --adentro </dev/null'
  exit $?
fi

{ apt-get update -qq; apt-get install -y -qq git python3 strace; } >/dev/null 2>&1 || { echo "[rastrear-dotnet] no pude preparar el contenedor" >&2; exit 2; }
mkdir /w /t; cd /w || exit 2; tar -xf /r/repo.tar; git init -q .; git add -A >/dev/null 2>&1; git -c user.name=t -c user.email=t@t commit -qm copia
cat > /t/ajustes.xml <<'X'
<RunSettings><DataCollectionRunSettings><DataCollectors><DataCollector friendlyName="XPlat Code Coverage"><Configuration><Format>cobertura</Format><IncludeTestAssembly>true</IncludeTestAssembly></Configuration></DataCollector></DataCollectors></DataCollectionRunSettings></RunSettings>
X
mal=0
cut -d: -f1 /r/clases | sort -u > /t/proyectos
while IFS= read -r p; do
  grep -q coverlet.collector "$p" || { echo "[rastrear-dotnet] a $p le falta el paquete coverlet.collector" >&2; exit 2; }
  dotnet build "$p" -v q --nologo > /t/b 2>&1 </dev/null || { echo "[rastrear-dotnet] no compila $p:" >&2; grep -m 5 ' error ' /t/b >&2; exit 2; }
done < /t/proyectos
# corriendo el .dll y no el proyecto hay que decirle dónde está coverlet
COVERLET="$(dirname "$(find /nuget /root/.nuget -name coverlet.collector.dll 2>/dev/null | sort -V | tail -n 1)")"; export COVERLET
export VSTEST_DISABLE_ARTIFACTS_DIRECTORY_VERIFICATION=1   # la carpeta temporal es de este contenedor y de nadie más
export VSTEST_TESTHOST_SHUTDOWN_TIMEOUT=600000   # coverlet guarda sus datos al terminar el proceso, y de fábrica lo cortan a los 100 ms
_una() {   # <n> <proyecto.csproj>:<Espacio.Clase>. Cada clase usa su copia de los compilados: coverlet los reescribe mientras corre.
  local p="${2%%:*}" c="${2#*:}" n="/t/$1" d b; b="$(basename "$p" .csproj)"; d="$(dirname "$(ls -t "$(dirname "$p")"/bin/Debug/*/"$b.dll" | grep -v '/r[0-9]*/' | head -n 1)")"   # las r<n> son las copias de otras clases
  cp -r "$d" "$(dirname "$d")/r$1"; d="$(dirname "$d")/r$1"
  strace -f -y -s 300 --seccomp-bpf -e trace=execve,connect,open,openat,clone,clone3,fork,vfork -e signal=none -o "$n.log" \
    dotnet test "$d/$b.dll" --test-adapter-path "$COVERLET" --test-adapter-path "$d" --filter "FullyQualifiedName~$c." --collect:"XPlat Code Coverage" --settings /t/ajustes.xml --results-directory "$n.r" > "$n.sal" 2>&1 </dev/null
  echo $? > "$n.rc"; gzip -f "$n.log"; rm -rf "$d"
}
export -f _una; i=0; while IFS= read -r l; do i=$((i+1)); printf '%s\0%s\0' "$i" "$l"; done < /r/clases | xargs -0 -n 2 -P "${V:-$(nproc)}" bash -c '_una "$1" "$2"' _
i=0; while IFS= read -r l; do i=$((i+1)); n="/t/$i"; x="$(ls "$n".r/*/coverage.cobertura.xml 2>/dev/null | head -n 1)"
  if [ "$(cat "$n.rc" 2>/dev/null)" != 0 ] || [ -z "$x" ] || ! grep -qE '(Passed|Correctas?|Superado)[^0-9]*[1-9]' "$n.sal"; then
    mal=1; echo "[rastrear-dotnet] ${l#*:} no corrió completa; no digo qué usa: $(grep -m 1 -E 'error|Failed |No test' "$n.sal" | cut -c1-200)" >&2; continue; fi
  o=-; grep -qE 'Skipped: *[1-9]' "$n.sal" && { c="${l##*[.+]}"; o="$(grep -rlE --include='*.cs' "(class|record|struct) $c\b" "$(dirname "${l%%:*}")" | head -n 1)"; o="${o:-?}"; }   # la anidada es Fuera+Dentro
  printf '%s\t%s\t%s\t%s\n' "$l" "$n.log.gz" "$x" "$o"
done < /r/clases > /t/entrada
python3 /r/usa.py < /t/entrada || mal=1
exit $mal
