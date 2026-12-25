#!/usr/bin/env pwsh
# Desinstala Cortex de Windows: el widget, el cerebro (hooks, skills y normas) y lo que el instalador dejo en el
# sistema. No toca tus credenciales ni transcripts de Claude Code, ni tus notas y memorias.
# Viaja junto al exe; tambien corre desde "Aplicaciones instaladas" de Windows.
#
#   powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\Cortex\uninstall.ps1"
#     -KeepCache   deja %LOCALAPPDATA%\cortex
#     -NoBrain     quita solo el widget; el cerebro se queda
[CmdletBinding()]
param([switch]$KeepCache, [switch]$NoBrain)

$ErrorActionPreference = 'SilentlyContinue'
$programas = Join-Path $env:LOCALAPPDATA 'Programs'
$app = Join-Path $programas 'Cortex'
$nombres = @('Cortex', 'ClaudeBrain', 'ClaudeQuota')   # el actual y los de eras anteriores
Set-Location $env:USERPROFILE

Write-Host "==> Cerrando el widget..." -ForegroundColor Cyan
Get-Process $nombres | Where-Object { $_.Path -like "$programas\*" } | Stop-Process -Force
Start-Sleep -Milliseconds 400

if (-not $NoBrain) {
    $bash = @($env:CLAUDE_CODE_GIT_BASH_PATH, "$env:ProgramFiles\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    $quitar = Join-Path $app 'brain\uninstall-brain.sh'
    if ($bash -and (Test-Path $quitar)) {
        Write-Host "==> Quitando el cerebro (hooks, skills y normas)..." -ForegroundColor Cyan
        $env:HOME = $env:USERPROFILE
        & $bash ($quitar -replace '\\', '/')
        if ($LASTEXITCODE -ne 0) { Write-Host "    no se pudo quitar completo (ver arriba)" -ForegroundColor Yellow }
    } else { Write-Host "==> Aviso: sin Git Bash no puedo quitar el cerebro de ~\.claude" -ForegroundColor Yellow }
    # Lo que el instalador puso en el sistema, solo si sigue siendo suyo.
    if ([Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR', 'User') -eq ($app -replace '\\', '/')) { [Environment]::SetEnvironmentVariable('CLAUDE_BRAIN_DIR', $null, 'User') }
    $casaBin = Join-Path $env:USERPROFILE 'bin'; $jq = Join-Path $casaBin 'jq.exe'; $nuestro = Join-Path $app 'bin\jq.exe'
    if ((Test-Path $jq) -and (Test-Path $nuestro) -and ((Get-FileHash $jq).Hash -eq (Get-FileHash $nuestro).Hash)) {
        Remove-Item $jq -Force
        if (-not (Get-ChildItem $casaBin -Force)) { Remove-Item $casaBin -Force }
    }
}

Write-Host "==> Quitando autoarranque, accesos y entrada en Aplicaciones..." -ForegroundColor Cyan
foreach ($n in $nombres) { Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $n }
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Cortex' -Recurse -Force
$inicio = [Environment]::GetFolderPath('Programs')
foreach ($l in 'Cortex.lnk', 'Claude Brain.lnk', 'Claude Quota.lnk') { Remove-Item (Join-Path $inicio $l) -Force }

Write-Host "==> Borrando archivos..." -ForegroundColor Cyan
foreach ($n in $nombres) { Remove-Item (Join-Path $programas $n) -Recurse -Force }
if (-not $KeepCache) { foreach ($c in 'cortex', 'claude-quota', 'claude-brain') { Remove-Item (Join-Path $env:LOCALAPPDATA $c) -Recurse -Force } }

if (Test-Path $app) { Write-Host "Quedaron archivos en $app (en uso?). Borra la carpeta a mano." -ForegroundColor Yellow; exit 1 }
Write-Host "Desinstalado." -ForegroundColor Green
