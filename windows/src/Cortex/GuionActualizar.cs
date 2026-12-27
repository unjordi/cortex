namespace Cortex;

/// El guion de PowerShell que corre el botón ⬆, en un proceso aparte que sobrevive a que se cierre el widget:
/// baja el exe del release y lo cambia. El exe nuevo trae su cerebro y lo instala al abrir. El widget solo se
/// detiene si la descarga fue válida (existe y pesa MBs). windows/pruebas/logica lo corre de verdad.
public static class GuionActualizar
{
    private static string Lit(string s) => "'" + s.Replace("'", "''") + "'";

    public static string DesdeRelease(string url, string exe) =>
        "$ErrorActionPreference='SilentlyContinue'\n" +
        "$ProgressPreference='SilentlyContinue'\n" +   // la barra de progreso de PowerShell 5.1 hace eterna la descarga
        $"$url={Lit(url)}\n$exe={Lit(exe)}\n" +
        "$tmp=Join-Path $env:TEMP 'Cortex.new.exe'\n" +
        "Start-Sleep -Seconds 1\n" +
        "try { Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing } catch { exit 1 }\n" +
        "if (-not (Test-Path $tmp) -or (Get-Item $tmp).Length -lt 1000000) { exit 1 }\n" +
        "Get-Process Cortex | Where-Object { $_.Path -eq $exe } | Stop-Process -Force\n" +
        "Start-Sleep -Milliseconds 900\n" +
        "Copy-Item $tmp $exe -Force\n" +
        "Remove-Item $tmp -Force\n" +
        "Start-Process $exe\n";   // si la copia falló, abre el anterior
}
