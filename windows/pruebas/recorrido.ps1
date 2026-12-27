# Recorrido completo del widget en un Windows real: instalar, usar un hook, jq que bash no ejecuta, venir de un
# widget anterior y desinstalar. Usa un perfil falso en C:\cortex-pruebas y al final repone lo que toco del usuario
# (autoarranque, variables de entorno, acceso directo) y lo compara con la foto del principio.
# Preparar: C:\cortex-pruebas\ con Cortex.exe (dotnet publish -c Release), bootstrap.ps1 y este archivo, y nada mas: lo que deja una
# corrida anterior (claude-brain-repo) hace fallar "no clona nada".
# Correr:   powershell -NoProfile -ExecutionPolicy Bypass -File C:\cortex-pruebas\recorrido.ps1
# Requiere Git for Windows y Node. Sale 1 si algo no quedo como debe. Al terminar se borra C:\cortex-pruebas.
$ErrorActionPreference='Continue'; New-Item -ItemType Directory -Force C:\cortex-pruebas\cwd | Out-Null; Set-Location C:\cortex-pruebas\cwd; $ProgressPreference='SilentlyContinue'
$R='C:\cortex-pruebas'; $yo=$env:USERPROFILE; $yoLocal=$env:LOCALAPPDATA; $casa="$R\casa"; $local="$R\local"
$lnk=Join-Path ([Environment]::GetFolderPath('Programs')) 'Cortex.lnk'
$run='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; $un='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Cortex'
function Foto { $e=Get-Item 'HKCU:\Environment'; $o=@(); foreach($n in $e.GetValueNames()|sort){$o+="env $n="+$e.GetValue($n,'','DoNotExpandEnvironmentNames')+' '+$e.GetValueKind($n)}; $k=Get-Item $run; foreach($n in $k.GetValueNames()|sort){$o+="run $n="+$k.GetValue($n)}; $o+="un "+(Test-Path $un); $o+="lnk "+(Get-FileHash $lnk -EA SilentlyContinue).Hash; $o+="claude "+(Get-ChildItem "$yo\.claude\settings.json","$yo\.claude\CLAUDE.md" -EA SilentlyContinue|Get-FileHash|% Hash); $o+="bin "+(Test-Path "$yo\bin"); $o+="app "+(Get-FileHash "$yoLocal\Programs\Cortex\Cortex.exe" -EA SilentlyContinue).Hash; $o+="pid "+((Get-Process Cortex -EA SilentlyContinue|? Path -like "$yo\*").Id -join ','); $o }
$antes=Foto; $antes | Set-Content "$R\antes.txt"; Copy-Item $lnk "$R\Cortex.lnk.antes" -EA SilentlyContinue
$envk=Get-Item 'HKCU:\Environment'; $guarda=@{}; foreach($n in 'Path','CLAUDE_BRAIN_DIR','CLAUDE_CODE_GIT_BASH_PATH'){ $guarda[$n]=@($envk.GetValue($n,$null,'DoNotExpandEnvironmentNames'),$(if($envk.GetValueNames() -contains $n){$envk.GetValueKind($n)}else{$null})) }
$runv=(Get-ItemProperty $run).Cortex
$env:USERPROFILE=$casa; $env:LOCALAPPDATA=$local; $env:HOME=$casa; $env:CORTEX_CACHE_DIR="$local\cortex"; Remove-Item Env:CLAUDE_BRAIN_DIR -EA SilentlyContinue
New-Item -ItemType Directory -Force $casa,$local | Out-Null
$bash='C:\Program Files\Git\bin\bash.exe'; $app="$local\Programs\Cortex"
function Cableados { $s="$casa\.claude\settings.json"; if(Test-Path $s){ $j=Get-Content $s -Raw|ConvertFrom-Json; $n=0; $j.hooks.PSObject.Properties|%{ $_.Value|%{ $n+=@($_.hooks).Count } }; $n } else {'sin settings'} }
$script:fallas=0; function Debe($que,$ok) { if($ok){ "  PASA $que" } else { "  FALLA $que"; $script:fallas++ } }
function Normas { [bool]((Get-Content "$casa\.claude\CLAUDE.md" -Raw -EA SilentlyContinue) -match 'Normas globales del cerebro') }
$lnkCasa="$casa\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Cortex.lnk"
function Sueltos { (Get-ChildItem "$R\cwd",$yo -File -Filter *.lnk | % FullName) -join " " }
try {
 "== 1. one-liner en una maquina sin nada"
 $srv=Start-Process node -ArgumentList "-e","`"require('http').createServer((q,r)=>require('fs').createReadStream('C:/cortex-pruebas/Cortex.exe').pipe(r)).listen(18099)`"" -PassThru -WindowStyle Hidden; Start-Sleep 1
 $env:CORTEX_EXE_URL='http://127.0.0.1:18099/Cortex.exe'
 $sal = & powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-Content '$R\bootstrap.ps1' -Raw | Invoke-Expression" 2>&1; $sal | % { "   $_" }
 Stop-Process $srv -Force
 "archivos: " + ((Get-ChildItem $app | % Name) -join ' ')
 "version: " + (Get-Content "$app\version.json"); "sello: " + ((Get-Content "$casa\.claude\.brain-version") -join ' ')
 "normas: $(Normas)"
 "acceso directo en Inicio: $(Test-Path $lnkCasa)  sueltos: [$(Sueltos)]"
 "hooks cableados: $(Cableados)   skills: " + (Get-ChildItem "$casa\.claude\skills").Count
 "CLAUDE_BRAIN_DIR usuario: " + [Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR','User')
 "clones: " + ((Get-ChildItem $local | % Name) -join ' ')
 "autoarranque: " + (Get-ItemProperty $run).Cortex; "en Aplicaciones: " + (Test-Path $un)
 $w=Get-Process Cortex -EA SilentlyContinue | ? Path -like "$R*"; "widget abierto: " + [bool]$w
 $base=Cableados; $vNueva=Get-Content "$app\version.json" -Raw
 Debe 'el one-liner deja el widget abierto y con autoarranque' ($w -and (Get-ItemProperty $run).Cortex -like "*$app*")
 Debe 'instala hooks, skills y normas' (($base -is [int]) -and $base -gt 0 -and (Test-Path "$casa\.claude\skills\checkpoint") -and (Normas))
 Debe 'no clona nada' (-not (Get-ChildItem $local -Directory -Filter '*repo*'))
 Debe 'aparece en Aplicaciones y en el menu Inicio, sin accesos sueltos' ((Test-Path $un) -and (Test-Path $lnkCasa) -and -not (Sueltos))
 Get-Content "$local\cortex\instalar-cerebro.log" | ? { $_ -match 'ERROR|INCOMPLETO|ADVERTENCIA|warn' } | % { "   log: $_" }
 "== hook real, como lo corre Claude Code"
 New-Item -ItemType Directory -Force "$R\repo" | Out-Null; git -C "$R\repo" init -q
 $c=((Get-Content "$casa\.claude\settings.json" -Raw|ConvertFrom-Json).hooks.SessionStart | % { $_.hooks } | ? command -like '*sesion-inicio*').command
 Push-Location "$R\repo"; $resp = '{"source":"startup"}' | & $bash -c $c; Pop-Location; Debe 'un hook contesta corrido por Git Bash' ([bool]($resp -match 'NORMA DE GIT'))
 $w | Stop-Process -Force; Start-Sleep 1

 "== 2. jq que bash no puede ejecutar"
 New-Item -ItemType Directory -Force "$R\malo" | Out-Null; 'no soy un exe' | Set-Content "$R\malo\jq.exe"
 $camino=$env:PATH; $env:PATH="$R\malo;"+(($camino -split ';' | ? { $_ -notmatch 'WinGet\\Links' }) -join ';')
 Remove-Item "$casa\.claude" -Recurse -Force; Remove-Item "$casa\bin" -Recurse -Force -EA SilentlyContinue
 "antes, bash con ese jq: " + (& $bash -c "printf '{}' | jq empty 2>&1 | head -c 90")
 & powershell -NoProfile -ExecutionPolicy Bypass -File "$app\brain\install-brain.ps1" 2>&1 | ? { $_ -match 'jq|ERROR|INCOMPLETO|listo' } | % { "   $_" }; "rc=$LASTEXITCODE  hooks cableados: $(Cableados)  copia: " + (Test-Path "$casa\bin\jq.exe")
 Debe 'pone un jq que Git Bash si ejecuta' (((& $bash -c "printf '{}' | '$("$casa\bin\jq.exe" -replace '\\','/')' -c .") -eq '{}') -and (Cableados) -eq $base)
 $env:PATH=$camino

 "== 3. widget anterior: ya cambio el exe, pero con el cerebro viejo"
 Remove-Item "$app\paquete.json","$app\uninstall.ps1" -Force; Remove-Item "$app\brain","$app\bin","$casa\.claude" -Recurse -Force
 New-Item -ItemType Directory -Force "$app\brain\hooks" | Out-Null; 'exit 0' | Set-Content "$app\brain\hooks\dod-verificar.sh"; '{"sha":"429bb1a","date":"","repo":"","branch":"main"}' | Set-Content "$app\version.json"
 New-Item -ItemType Directory -Force "$local\claude-brain-repo" | Out-Null; [Environment]::SetEnvironmentVariable('CLAUDE_BRAIN_DIR',("$local\claude-brain-repo" -replace '\\','/'),'User')
 Remove-Item "$local\cortex\instalar-cerebro.log" -Force -EA SilentlyContinue
 $p=Start-Process "$app\Cortex.exe" -PassThru
 for($i=0;$i -lt 90 -and -not ((Get-Content "$local\cortex\instalar-cerebro.log" -EA SilentlyContinue) -match 'listo: cerebro' -and (Test-Path "$casa\.claude\.brain-version"));$i++){ Start-Sleep 1 }
 "al abrir, solo: en ${i}s - version " + (Get-Content "$app\version.json") + " - retirado aun ahi: " + (Test-Path "$app\brain\hooks\dod-verificar.sh") + " - hooks cableados: $(Cableados) - CLAUDE_BRAIN_DIR: " + [Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR','User')
 "sigue abierto: " + (-not $p.HasExited)
 Debe 'al abrir pone al dia el cerebro viejo' (((Get-Content "$app\version.json" -Raw) -eq $vNueva) -and -not (Test-Path "$app\brain\hooks\dod-verificar.sh") -and (Cableados) -eq $base -and (Normas))
 Debe 'deja de apuntar al clon del instalador anterior' ([Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR','User') -eq ($app -replace '\\','/'))
 Debe 'y sigue abierto' (-not $p.HasExited)

 "== 4. desinstalar"
 [Environment]::SetEnvironmentVariable('Path',$guarda['Path'][0],'User')
 & powershell -NoProfile -ExecutionPolicy Bypass -File "$app\uninstall.ps1" 2>&1 | % { "   $_" }; "rc=$LASTEXITCODE"
 "acceso directo en Inicio: $(Test-Path $lnkCasa)  sueltos: [$(Sueltos)]"
 "queda en local: " + ((Get-ChildItem $local | % Name) -join ' ')
 "queda en casa: " + ((Get-ChildItem $casa -Recurse -File -Force | % { $_.FullName.Substring($casa.Length) }) -join ' ')
 "autoarranque: [" + (Get-ItemProperty $run).Cortex + "]  Aplicaciones: " + (Test-Path $un) + "  CLAUDE_BRAIN_DIR: [" + [Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR','User') + "]"
 Debe 'desinstalar no deja widget, hooks, skills ni normas' (-not (Test-Path $app) -and -not (Test-Path "$local\cortex") -and -not (Get-ChildItem "$casa\.claude\hooks","$casa\.claude\skills" -File -Recurse -EA SilentlyContinue) -and -not (Normas))
 Debe 'ni autoarranque, accesos, entrada en Aplicaciones o variable' (-not (Get-ItemProperty $run).Cortex -and -not (Test-Path $un) -and -not (Test-Path $lnkCasa) -and -not [Environment]::GetEnvironmentVariable('CLAUDE_BRAIN_DIR','User'))
} finally {
 Get-Process Cortex -EA SilentlyContinue | ? Path -like "$R*" | Stop-Process -Force
 foreach($n in $guarda.Keys){ if($guarda[$n][1]){ Set-ItemProperty 'HKCU:\Environment' -Name $n -Value $guarda[$n][0] -Type $guarda[$n][1] } else { Remove-ItemProperty 'HKCU:\Environment' -Name $n -EA SilentlyContinue } }
 if($runv){ Set-ItemProperty $run -Name Cortex -Value $runv }; Remove-Item $un -Recurse -Force -EA SilentlyContinue
 if(Test-Path "$R\Cortex.lnk.antes"){ Copy-Item "$R\Cortex.lnk.antes" $lnk -Force }
 "== restaurado"; $d=Compare-Object $antes (Foto); if($d){ $d | % { "DIFERENTE $($_.SideIndicator) $($_.InputObject)" }; $script:fallas++ } else { 'identico a como estaba' }
}
"resultado: $script:fallas fallas"; if($script:fallas){ exit 1 }
