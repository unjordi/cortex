#!/usr/bin/env bash
# capturar.sh — rehace cobertura.xml: lo que coverlet dice al correr la clase PrecioTests del repo de juguete, con las mismas opciones que
# rastrear-dotnet.sh. La hora de la corrida se cambia por 0, y con eso sale idéntica.
#   bash brain/tests/fixtures/uso-dotnet/capturar.sh > brain/tests/fixtures/uso-dotnet/cobertura.xml
set -euo pipefail
docker run --rm -v "$(cd "$(dirname "$0")" && pwd)":/f:ro mcr.microsoft.com/dotnet/sdk:10.0 bash -c '
  cp -r /f/repo /w; cd /w; dotnet build App.Tests/App.Tests.csproj -v q --nologo >&2
  echo "<RunSettings><DataCollectionRunSettings><DataCollectors><DataCollector friendlyName=\"XPlat Code Coverage\"><Configuration><Format>cobertura</Format><IncludeTestAssembly>true</IncludeTestAssembly></Configuration></DataCollector></DataCollectors></DataCollectionRunSettings></RunSettings>" > /a.xml
  dotnet test App.Tests/App.Tests.csproj --no-build --filter "FullyQualifiedName~App.Tests.PrecioTests." --collect:"XPlat Code Coverage" --settings /a.xml --results-directory /r >&2
  sed "s/timestamp=\"[0-9]*\"/timestamp=\"0\"/" /r/*/coverage.cobertura.xml'
