namespace Cortex;

/// Los guiones de PowerShell que corre el botón ⬆ de Windows, en un proceso aparte que sobrevive a que se cierre
/// el widget. windows/pruebas/logica los corre de verdad contra un clon y una descarga locales.
public static class GuionActualizar
{
    private static string Lit(string s) => "'" + s.Replace("'", "''") + "'";

    // Alinea $repo a origin/main aunque esté en otra rama o con commits locales; lo que haya sin commitear
    // queda en un stash (sin él, un archivo tocado a mano aborta el checkout en cada intento).
    private const string Alinear =
        "git -C $repo fetch origin\n" +
        "$alineado = $LASTEXITCODE -eq 0\n" +
        "if ($alineado) {\n" +
        "  git -C $repo stash push -u -m pre-widget-update\n" +
        "  git -C $repo checkout -B main origin/main\n" +
        "  $alineado = $LASTEXITCODE -eq 0\n" +
        "}\n";

    /// Con clon y sin release: alinea y reinstala. Solo el clon con el nombre viejo (claude-brain-repo) se muda
    /// a cortex-repo; un clon propio se queda en su sitio. Si no se pudo alinear, el widget sigue como estaba.
    public static string DesdeClon(string repo) =>
        "$ErrorActionPreference = 'SilentlyContinue'\n" +
        $"$repo = {Lit(repo)}\n" +
        "$viejo = Join-Path $env:LOCALAPPDATA 'claude-brain-repo'\n" +
        "$canon = Join-Path $env:LOCALAPPDATA 'cortex-repo'\n" +
        "if ($repo -eq $viejo -and -not (Test-Path $canon)) { Move-Item -LiteralPath $repo -Destination $canon; if (Test-Path $canon) { $repo = $canon } }\n" +
        "Start-Sleep -Seconds 1\n" +
        Alinear +
        "if (-not $alineado) { exit 1 }\n" +
        "& (Join-Path $repo 'windows/install.ps1')\n";

    /// Con release: baja el exe y lo cambia; no necesita clon ni SDK. El widget solo se detiene si la descarga
    /// fue válida (existe y pesa MBs). Con clon, refresca además el cerebro empaquetado junto al exe, que es el
    /// que instalan este guion y el botón 🩹.
    public static string DesdeRelease(string url, string exe, string repo, string sha) =>
        "$ErrorActionPreference='SilentlyContinue'\n" +
        $"$url={Lit(url)}\n$exe={Lit(exe)}\n$repo={Lit(repo)}\n$sha={Lit(sha)}\n" +
        "$dir=Split-Path $exe\n" +
        "$tmp=Join-Path $env:TEMP 'Cortex.new.exe'\n" +
        "Start-Sleep -Seconds 1\n" +
        "try { Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing } catch { exit 1 }\n" +
        "if (-not (Test-Path $tmp) -or (Get-Item $tmp).Length -lt 1000000) { exit 1 }\n" +
        "Get-Process Cortex -ErrorAction SilentlyContinue | Stop-Process -Force\n" +
        "Start-Sleep -Milliseconds 900\n" +
        "Copy-Item $tmp $exe -Force\n" +
        "if (-not $?) { Start-Process $exe; exit 1 }\n" +   // no se pudo copiar → relanza la anterior
        "$vj = @{ sha=$sha; date=''; repo=$repo; branch='main' } | ConvertTo-Json -Compress\n" +
        "Set-Content -Path (Join-Path $dir 'version.json') -Value $vj -Encoding utf8\n" +
        "if ($repo -and (Test-Path (Join-Path $repo '.git'))) {\n" +
        Alinear +
        "  $bsrc = Join-Path $repo 'brain'; $bdst = Join-Path $dir 'brain'\n" +
        // Se borra antes de copiar: Copy-Item sobre una carpeta que ya existe la anida (brain\\brain).
        "  if ($alineado -and (Test-Path $bsrc)) { Remove-Item $bdst -Recurse -Force; Copy-Item $bsrc $bdst -Recurse -Force }\n" +
        "}\n" +
        "$bi = Join-Path $dir 'brain/install-brain.ps1'\n" +
        "if (Test-Path $bi) { try { & $bi } catch {} }\n" +
        "$sm=[Environment]::GetFolderPath('Programs')\n" +
        "Remove-Item (Join-Path $sm 'Claude Quota.lnk') -Force -EA SilentlyContinue\n" +
        "try { $ws=New-Object -ComObject WScript.Shell; $lk=$ws.CreateShortcut((Join-Path $sm 'Cortex.lnk')); $lk.TargetPath=$exe; $lk.WorkingDirectory=$dir; $lk.IconLocation=$exe; $lk.Description='Cortex Widget'; $lk.Save() } catch {}\n" +
        "Remove-Item $tmp -Force\n" +
        "Start-Process $exe\n";
}
