# bootstrap.ps1 - instala Cortex en Windows con un solo comando, sin clonar ni compilar:
#
#   irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex
#
# Hace: (1) instala con winget lo que falte (Git, que trae el Git Bash que usan los hooks; Node, opcional, para el
# costo en $), (2) baja Cortex.exe del release y lo instala: el exe trae adentro el widget, el cerebro y jq,
# (3) deja lista la CLI de Claude Code. Idempotente: volver a correrlo actualiza.
#
# Para probar una RAMA (necesita git y el .NET 10 SDK; la compila en una carpeta temporal):
#   $env:CLAUDE_BRAIN_REF='develop'; irm https://raw.githubusercontent.com/unjordi/cortex/develop/bootstrap.ps1 | iex
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # la barra de progreso de PowerShell 5.1 hace eterna la descarga
function Say($m) { Write-Host "cortex > $m" -ForegroundColor DarkYellow }
$url = if ($env:CORTEX_EXE_URL) { $env:CORTEX_EXE_URL } else { 'https://github.com/unjordi/cortex/releases/download/windows-latest/Cortex.exe' }

# -- (1) Prerrequisitos --
$winget = Get-Command winget -ErrorAction SilentlyContinue
foreach ($p in @(@{ id = 'Git.Git'; cmd = 'git'; para = 'los hooks del cerebro' }, @{ id = 'OpenJS.NodeJS'; cmd = 'node'; para = 'el costo en $ y los chats (opcional)' })) {
  if (Get-Command $p.cmd -ErrorAction SilentlyContinue) { continue }
  if (-not $winget) { Say "falta $($p.cmd), para $($p.para), y no hay winget para instalarlo. Instalalo a mano y re-corre."; continue }
  Say "instalando $($p.id) (winget), para $($p.para)..."
  winget install --exact --id $p.id --accept-source-agreements --accept-package-agreements --silent | Out-Null
}
# Lo recien instalado ya esta en el PATH del registro, pero no en el de este proceso.
$env:PATH = (@([Environment]::GetEnvironmentVariable('PATH','Machine'), [Environment]::GetEnvironmentVariable('PATH','User'), $env:PATH) | Where-Object { $_ }) -join ';'

# -- (2) Cortex --
$tmp = Join-Path $env:TEMP ('cortex-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
try {
  if ($env:CLAUDE_BRAIN_REF) {
    Say "compilando la rama '$env:CLAUDE_BRAIN_REF' (QA)..."
    git clone -q --branch $env:CLAUDE_BRAIN_REF https://github.com/unjordi/cortex "$tmp\cortex"
    & ([scriptblock]::Create("Set-ExecutionPolicy -Scope Process Bypass -Force; & '$tmp\cortex\windows\install.ps1'"))
    $rc = $LASTEXITCODE
  } else {
    Say 'bajando Cortex.exe...'
    Invoke-WebRequest -Uri $url -OutFile "$tmp\Cortex.exe" -UseBasicParsing
    if ((Get-Item "$tmp\Cortex.exe").Length -lt 1000000) { throw 'la descarga llego incompleta; vuelve a correrlo.' }
    Say 'instalando el widget y el cerebro...'
    # WaitForExit y no -Wait: PowerShell 5.1 con -Wait espera tambien a los hijos, y el widget que queda abierto es uno
    $p = Start-Process "$tmp\Cortex.exe" -ArgumentList '--instalar' -PassThru; $null = $p.Handle
    $p.WaitForExit(); $rc = $p.ExitCode
  }
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
if ($rc) {
  Say "el widget quedo instalado, pero el cerebro no:"
  Get-Content "$env:LOCALAPPDATA\cortex\instalar-cerebro.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match '^(ERROR|INCOMPLETO)' } | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
}

# -- (3) La CLI de Claude Code: es lo que el widget mide --
# La app de ESCRITORIO tambien registra un claude.exe (AppData\Local\AnthropicClaude), pero no escribe las
# credenciales ni los transcripts que lee el widget: hay que asegurar la CLI, y que gane en el PATH.
function Find-ClaudeCli {
  $native = "$env:USERPROFILE\.local\bin\claude.exe"
  if (Test-Path $native) { return $native }
  Get-Command claude -All -ErrorAction SilentlyContinue | Where-Object { $_.Source -and $_.Source -notmatch 'AnthropicClaude' } | Select-Object -First 1 -ExpandProperty Source
}
$cli = Find-ClaudeCli
if (-not $cli) {
  Say 'instalando la CLI de Claude Code...'
  try { Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression } catch { Say 'no pude instalarla; hazlo a mano: irm https://claude.ai/install.ps1 | iex' }
  $cli = Find-ClaudeCli
}
if ($cli) {
  $dir = Split-Path $cli
  $u = [Environment]::GetEnvironmentVariable('PATH','User')
  $nuevo = (@($dir) + @($u -split ';' | Where-Object { $_ -and $_ -ne $dir })) -join ';'
  if ($nuevo -ne $u) { [Environment]::SetEnvironmentVariable('PATH', $nuevo, 'User') }
  & $cli auth status *> $null
  if ($LASTEXITCODE -ne 0) { Say 'IMPORTANTE: inicia sesion para que el widget muestre tu cuota: abre una terminal nueva, corre  claude  y luego  /login' }
}
if (-not $rc) { Say 'listo: el icono de Cortex (dos barras, 5h y 7d) esta en la bandeja.' }
