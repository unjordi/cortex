#!/usr/bin/env pwsh
# install-brain.ps1 - lanzador DELGADO de Windows para el instalador del cerebro (cortex).
# Los hooks del cerebro corren bajo BASH en TODAS las plataformas (decision "bash en todos lados",
# sin drift .sh/.ps1). En Windows eso lo provee Git Bash (viene con Git for Windows). Este script
# NO reimplementa la logica: solo verifica bash + jq y delega en `bash brain/install-brain.sh`,
# que es idempotente y hace todo el trabajo real (hooks, cableado, skill, dashboard, normas).
# Correr tras clonar:  pwsh -File brain\install-brain.ps1
$ErrorActionPreference = 'Continue'

# No lleva opciones. Con cualquier argumento explica y sale antes de tocar nada.
if ($args.Count -gt 0) {
  Write-Host "install-brain.ps1 - instala o actualiza el cerebro global de cortex en ~\.claude. No lleva opciones."
  Write-Host "  Las de limpiar un repo estan en el .sh:  bash brain/install-brain.sh --help"
  if ($args.Count -eq 1 -and $args[0] -in @('-h', '--help', '-help', '-?', '/?')) { exit 0 }
  Write-Host "ERROR: no entiendo '$args'. No instale nada."
  exit 2
}

# -- Dependencia dura: GIT BASH (NO el bash de WSL) --
# OJO: `Get-Command bash` en una maquina con WSL devuelve C:\Windows\System32\bash.exe (el lanzador
# de WSL), que NO entiende rutas Windows (C:/... no existe en WSL, seria /mnt/c/...) ni trae las
# herramientas del cerebro (jq, etc.) -> el instalador fallaba con "No such file or directory" y
# "jq no disponible". Por eso buscamos PRIMERO el bash.exe de Git
# for Windows en sus ubicaciones conocidas, y solo caemos al 'bash' del PATH si NO es el de System32.
$bash = $null
foreach ($p in @("$env:ProgramFiles\Git\bin\bash.exe","${env:ProgramFiles(x86)}\Git\bin\bash.exe","$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) {
  if (Test-Path $p) { $bash = $p; break }
}
if (-not $bash) {
  $cmd = Get-Command bash -ErrorAction SilentlyContinue
  # Ignora el bash de WSL (System32\bash.exe): no sirve para los hooks del cerebro.
  if ($cmd -and $cmd.Source -and ($cmd.Source -notlike "*\System32\*")) { $bash = $cmd.Source }
}
if (-not $bash) {
  Write-Host "ERROR: no encuentro Git Bash. Los hooks del cerebro corren bajo bash (Git Bash, NO WSL)."
  Write-Host "  En Windows instala Git for Windows (trae Git Bash):  winget install Git.Git"
  Write-Host "  (Si 'bash' te resuelve al de WSL en System32, este instalador ahora lo ignora a proposito.)"
  Write-Host "  Luego re-corre: pwsh -File brain\install-brain.ps1"
  exit 1
}
$bashExe = $bash

# -- Puente HOME <-> USERPROFILE (solo Windows) --
# install-brain.sh cabla el cerebro en $HOME/.claude; el widget (BrainInspector.cs/.swift) lo LEE desde
# %USERPROFILE%\.claude. En Windows el $HOME de Git Bash puede DIVERGIR de %USERPROFILE% (p.ej. un
# HOMESHARE de dominio) -> el cerebro quedaria en un ~/.claude que el widget NO mira. Forzamos
# HOME=%USERPROFILE% para este proceso; el bash hijo (install-brain.sh) lo hereda -> ambos apuntan al
# MISMO .claude. Este es un .ps1 (solo Windows), no afecta a Mac/Linux.
if ($env:USERPROFILE) { $env:HOME = $env:USERPROFILE }

# -- PATH: asegurar que 'bash' quede en el PATH de USUARIO (persistente) --
# Git for Windows / winget ponen git.exe (Git\cmd) en el PATH, pero NO bash.exe (vive en Git\bin).
# Claude Code corre los hooks con "shell":"bash" -> si bash no esta en el PATH, los guardrails NO
# aplican. Anadimos Git\bin (bash.exe) al PATH de usuario; NO anadimos Git\usr\bin (evita que
# find/sort de Unix ensombrezcan los de Windows) - bash resuelve sus coreutils solo al arrancar.
$gitBin = Split-Path -Parent $bashExe
$userPath = [Environment]::GetEnvironmentVariable('PATH','User')
if ($null -eq $userPath) { $userPath = '' }
if (($userPath -split ';') -notcontains $gitBin) {
  Write-Host "==> cortex: agrego '$gitBin' al PATH de usuario (Claude Code necesita 'bash' para los hooks)"
  [Environment]::SetEnvironmentVariable('PATH', ($userPath.TrimEnd(';') + ';' + $gitBin), 'User')
  $env:PATH = $env:PATH.TrimEnd(';') + ';' + $gitBin   # visible ya en esta sesion
  $script:pathChanged = $true
}

# -- Forzar que Claude Code (CLI) use ESTE Git Bash, NO el de WSL --
# En una maquina con WSL, 'bash' del PATH resuelve a System32\bash.exe (WSL); Claude Code lo ve como
# "Git Bash no disponible" y corre los hooks con WSL/PowerShell -> los .sh (rutas Windows, jq) fallan
# y los guardrails NO aplican. La env var oficial CLAUDE_CODE_GIT_BASH_PATH apunta a Claude Code al
# bash.exe de Git Bash explicitamente, sin depender del orden del PATH (persistente, por usuario).
# (Fuente: docs de Claude Code, troubleshoot-install.)
if ([Environment]::GetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH','User') -ne $bashExe) {
  [Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', $bashExe, 'User')
  $env:CLAUDE_CODE_GIT_BASH_PATH = $bashExe
  Write-Host "==> cortex: CLAUDE_CODE_GIT_BASH_PATH -> $bashExe (Claude Code usara Git Bash, no WSL)"
}

# -- Auto-sanar CRLF: Git for Windows (core.autocrlf=true) clona los .sh con CRLF y bash muere con el \r --
# El .gitattributes del repo lo previene en clones FUTUROS, pero un clon ya existente (o con config
# rara) sigue con CRLF. Aqui quitamos los CR (byte 0x0D) de TODO .sh del repo antes de correr bash,
# byte a byte para no meter BOM ni tocar la codificacion. Idempotente (si ya esta en LF, no hace nada).
$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
# CLAUDE_BRAIN_DIR dice a los hooks bash donde esta la fuente del cerebro (en FORWARD-SLASH: bash se atraganta con
# los backslashes). Se fija si no esta, si apunta a algo que ya no existe, o si apunta a un clon que dejo un
# instalador anterior y ahora manda el paquete del exe (ese clon ya no se actualiza). Uno propio se respeta.
$brainBash = $RepoRoot -replace '\\','/'
$actual = [Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR','User')
if (-not $actual) { $actual = $env:CLAUDE_BRAIN_DIR }
$deInstalador = @("$env:LOCALAPPDATA\cortex-repo", "$env:LOCALAPPDATA\claude-brain-repo", "$env:USERPROFILE\claude-brain") | ForEach-Object { $_ -replace '\\','/' }
$delPaquete = Test-Path (Join-Path $RepoRoot 'brain/.version-completa')
if (-not $actual -or -not (Test-Path $actual) -or ($delPaquete -and ($deInstalador -contains ($actual -replace '\\','/')))) {
  [Environment]::SetEnvironmentVariable('CLAUDE_BRAIN_DIR', $brainBash, 'User')
  $actual = $brainBash
}
$env:CLAUDE_BRAIN_DIR = $actual
$fixed = 0
Get-ChildItem -Path $RepoRoot -Recurse -Filter *.sh -File -ErrorAction SilentlyContinue | ForEach-Object {
  $bytes = [IO.File]::ReadAllBytes($_.FullName)
  if ($bytes -contains 13) {
    [IO.File]::WriteAllBytes($_.FullName, [byte[]]($bytes | Where-Object { $_ -ne 13 }))
    $fixed++
  }
}
if ($fixed -gt 0) { Write-Host "==> cortex: normalice a LF $fixed script(s) .sh que venian con CRLF (fix Git-for-Windows)" }

# -- jq: los hooks lo REQUIEREN (sin el no actuan y no se cablea settings.json) --
# Cuenta el que Git Bash puede EJECUTAR, no el que PowerShell encuentra: winget deja en WinGet\Links un enlace
# que en algunas maquinas bash no puede correr ("Permission denied"). Si no hay uno que corra, se busca otro (el
# real de winget, el que trae el exe del widget) y se copia a ~\bin, que el bash.exe de Git pone al frente del PATH.
function Test-Jq([string]$ruta) {
  & $bashExe -c "printf '{}' | '$ruta' empty" *> $null
  return ($LASTEXITCODE -eq 0)
}
if (-not (Test-Jq 'jq')) {
  $candidatos = @(Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\jqlang.jq*" -Filter 'jq.exe' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  $candidatos += @(Get-Command jq -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
  $candidatos += (Join-Path $RepoRoot 'bin\jq.exe')
  $casaBin = Join-Path $env:HOME 'bin'
  foreach ($c in $candidatos) {
    if (-not $c -or -not (Test-Path $c) -or -not (Test-Jq ($c -replace '\\','/'))) { continue }
    New-Item -ItemType Directory -Force -Path $casaBin | Out-Null
    Copy-Item $c (Join-Path $casaBin 'jq.exe') -Force
    Write-Host "==> cortex: puse en $casaBin un jq que Git Bash puede ejecutar (de $c)"
    break
  }
  if (-not (Test-Jq 'jq') -and (Test-Path (Join-Path $casaBin 'jq.exe'))) {   # un bash que no agrega ~/bin por su cuenta
    $up = [Environment]::GetEnvironmentVariable('PATH','User')
    if (($up -split ';') -notcontains $casaBin) { [Environment]::SetEnvironmentVariable('PATH', ($casaBin + ';' + $up), 'User'); $script:pathChanged = $true }
    $env:PATH = $casaBin + ';' + $env:PATH
  }
  if (-not (Test-Jq 'jq')) { Write-Host "ERROR: no encontre un jq que Git Bash pueda ejecutar. Instalalo (winget install jqlang.jq) y re-corre." }
}

# -- Detector de aliases de PowerShell NATIVO (bloque <!-- shells:powershell --> del artefacto LEAN) --
# El artefacto aliases-activos.md se retiro: los aliases que muerden viven en entorno-maquina.md (bloque
# detectado-por-bootstrap), que el CLAUDE.md global ya importa. Si una instalacion anterior dejo el archivo,
# se borra aqui; su @import lo retira la fase POSIX (install-brain.sh).
function Remove-AliasesArtifact() {
  $claudeDir = Join-Path $env:HOME '.claude'
  $art = Join-Path $claudeDir 'aliases-activos.md'
  if (Test-Path $art) { Remove-Item $art -Force -ErrorAction SilentlyContinue; Write-Host "==> cortex: retirado $art" }
}

try { Remove-AliasesArtifact } catch { Write-Host "aviso: no pude retirar aliases-activos.md ($($_.Exception.Message)); sigo (bash lo cubre)" }

# -- Delegar TODO el trabajo real al instalador .sh (fuente unica, idempotente) --
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Installer = Join-Path $ScriptDir 'install-brain.sh'
if (-not (Test-Path $Installer)) {
  Write-Host "ERROR: no encuentro el instalador $Installer"
  exit 1
}
Write-Host "==> cortex: delegando en bash $Installer"
# Pasar la ruta a bash con '/' (NO '\'): bash lee cada '\U','\A','\L'... de una ruta Windows como
# secuencia de escape y se COME los backslashes -> "No such file or directory" y el instalador real
# nunca corre. Una ruta con forward-slashes (C:/Users/.../
# install-brain.sh) la entiende Git Bash sin ambiguedad.
& $bashExe ($Installer -replace '\\','/')
$rc = $LASTEXITCODE
if ($script:pathChanged) {
  Write-Host ""
  Write-Host "NOTA: agregue una carpeta (bash y/o jq) al PATH de usuario. Para que Claude Code (y tu"
  Write-Host "  terminal) la vean, ABRE UNA TERMINAL NUEVA (o reinicia Claude Code). En la actual ya quedo lista."
}
exit $rc
