#!/usr/bin/env bash
# capturar-corridas.sh <carpeta> — rehace corridas/: lo que dice dotnet test al pedirle clases del repo de juguete, más una clase base con una
# prueba (Comun), quien la hereda (Uno) y una que omite un caso (OmiteTests). Quedan los renglones de resultado, ordenados y con los tiempos en 0, porque xUnit cambia el orden cada vez;
# con eso salen idénticas.
#   bash brain/tests/fixtures/uso-dotnet/capturar-corridas.sh brain/tests/fixtures/uso-dotnet/corridas
#   una        la clase PrecioTests        dos       PrecioTests y RotaTests, que falla
#   ninguna    la clase Comun              omite     OmiteTests
#   completa   todo el proyecto, con la prueba heredada en rojo
set -euo pipefail
mkdir -p "$1"; docker run --rm -v "$(cd "$(dirname "$0")" && pwd)":/f:ro mcr.microsoft.com/dotnet/sdk:10.0 bash -c '
  cp -r /f/repo /w; cd /w; export DOTNET_CLI_UI_LANGUAGE=en DOTNET_NOLOGO=1
  echo "using Xunit; namespace App.Tests; public abstract class Comun { protected abstract int N { get; } [Fact] public void Positivo() => Assert.True(N > 0); } public class Uno : Comun { protected override int N => -1; } public class OmiteTests { [Fact] public void Bien() => Assert.True(true); [Fact(Skip = \"aquí no\")] public void Falta() => Assert.True(true); }" > App.Tests/Comun.cs
  dotnet build App.Tests/App.Tests.csproj -v q --nologo >&2
  t() { echo "== $1"; shift; dotnet test App.Tests/App.Tests.csproj --nologo --no-build --logger "console;verbosity=normal" "$@" 2>&1 | grep -E "^ *(Passed|Failed|Skipped) |^No test|^Test Run" | sed -E "s/\[.*ms\]/[0 ms]/" | LC_ALL=C sort || true; }
  t una --filter "FullyQualifiedName~App.Tests.PrecioTests."; t dos --filter "FullyQualifiedName~App.Tests.PrecioTests.|FullyQualifiedName~App.Tests.RotaTests."
  t ninguna --filter "FullyQualifiedName~App.Tests.Comun."; t omite --filter "FullyQualifiedName~App.Tests.OmiteTests."; t completa' | awk -v d="$1" '/^== /{ f = d "/" $2 ".txt"; printf "" > f; next } { print > f }'
