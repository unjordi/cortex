#!/usr/bin/env pwsh
# Compila el widget de Windows desde ESTE clon y lo instala. Es la via de desarrollo y de QA de una rama; para
# instalar Cortex en una maquina usa el one-liner de bootstrap.ps1, que baja el exe del release y no clona.
# El exe se instala solo (Cortex.exe --instalar): trae adentro el cerebro, los ayudantes y jq.
#
#   pwsh -File windows\install.ps1 [-NoBrain] [-NoAutostart] [-NoLaunch]        requiere el .NET 10 SDK
[CmdletBinding()]
param(
    [switch]$NoAutostart,   # sin "iniciar con Windows"
    [switch]$NoLaunch,      # instala pero no lo abre
    [switch]$NoBrain        # solo el widget, sin hooks ni normas
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw "Falta el .NET 10 SDK para compilar (winget install Microsoft.DotNet.SDK.10). Para instalar sin compilar: irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex" }

$pub = Join-Path $here 'publish'
if (Test-Path $pub) { Remove-Item $pub -Recurse -Force }
dotnet publish (Join-Path $here 'src/Cortex/Cortex.csproj') -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o $pub
if ($LASTEXITCODE -ne 0) { throw "dotnet publish fallo ($LASTEXITCODE)" }

$opciones = @('--instalar')
if ($NoAutostart) { $opciones += '--sin-autoarranque' }
if ($NoLaunch)    { $opciones += '--sin-abrir' }
if ($NoBrain)     { $opciones += '--sin-cerebro' }
# WaitForExit y no -Wait: PowerShell 5.1 con -Wait espera tambien a los hijos, y el widget que queda abierto es uno
$p = Start-Process (Join-Path $pub 'Cortex.exe') -ArgumentList $opciones -PassThru; $null = $p.Handle
$p.WaitForExit()
if ($p.ExitCode -ne 0) { Write-Host "El widget quedo instalado, pero el cerebro no: revisa $env:LOCALAPPDATA\cortex\instalar-cerebro.log" -ForegroundColor Yellow; exit $p.ExitCode }
Write-Host "Listo: widget y cerebro instalados desde este clon." -ForegroundColor Green
