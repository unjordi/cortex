# Ver o manejar la GUI por SSH no debe abrir una ventana de terminal encima de lo que se quiere ver.
# Corre cada script del kit que despacha a la sesion del usuario, con schtasks sustituido, y mira que
# programa quedaria lanzando la tarea y que hace su lanzador. Tambien que el C# que manda compile en PowerShell 5.1:
# si usa System.Drawing tiene que referenciarlo. No necesita Windows. Sale 1 si algo falla.
param([Parameter(Mandatory)][string]$Kit)
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("winssh" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force $tmp | Out-Null
$global:creadas = @()
function global:schtasks { if ($args -contains '/create') { $global:creadas += [string]$args[[array]::IndexOf($args, '/tr') + 1] } }
$valores = @{ Window = 'V'; X = 1; Y = 1; Keys = 'a'; Path = 'notepad.exe'; Set = 'x' }
$fallas = 0; $vistos = 0
foreach ($s in Get-ChildItem $Kit -Filter *.ps1) {
    $par = (Get-Command $s.FullName).Parameters
    if (-not $par.ContainsKey('User')) { continue }   # sin -User no despacha a la sesion de nadie (procesos)
    $a = @{ User = 'PC\ana'; WaitMs = 1 }
    if ($par.ContainsKey('WorkDir')) { $a.WorkDir = $tmp }
    foreach ($n in ($par.GetEnumerator() | ForEach-Object Key)) {   # .Keys no: send-keys tiene un parametro Keys que lo tapa
        if ($n -in 'Set', 'Window' -or $par[$n].Attributes.Mandatory -contains $true) { $a[$n] = $valores[$n] } }
    if ($par.ContainsKey('Out')) { $a.Out = Join-Path $tmp 'x.png' }
    $global:creadas = @(); & $s.FullName @a *> $null
    $vistos++
    $tr = $global:creadas -join ' | '; $mal = ''
    if ($global:creadas.Count -ne 1) { $mal = "creo $($global:creadas.Count) tareas" }
    elseif ($tr -notmatch '^wscript\.exe //B //Nologo (\S+\.vbs)$') { $mal = "la tarea lanza: $tr" }
    else {
        $v = Get-Content $Matches[1] -Raw
        if ($v -notmatch '^CreateObject\("WScript\.Shell"\)\.Run "powershell [^"]*-File (\S+\.ps1)", 0, True\s*$') { $mal = "lanzador: $v" }
        elseif (-not (Test-Path $Matches[1])) { $mal = "el lanzador llama a algo que no existe: $($Matches[1])" }
    }
    if (-not $mal) {
        $c = Get-Content $Matches[1] -Raw
        foreach ($m in [regex]::Matches($c, "(?s)Add-Type @'(.*?)\n'@(.*?)(\r?\n|$)")) {
            if ($m.Groups[1].Value -match 'using System\.Drawing' -and $m.Groups[2].Value -notmatch 'System\.Drawing') { $mal = 'su C# usa System.Drawing sin referenciarlo' }
        }
    }
    if ($mal) { "FALLA $($s.Name): $mal"; $fallas++ }
}
Remove-Item $tmp -Recurse -Force
"scripts que despachan: $vistos - fallas: $fallas"
if ($fallas -or $vistos -eq 0) { exit 1 }
