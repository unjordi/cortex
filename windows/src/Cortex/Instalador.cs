using System.Diagnostics;
using Microsoft.Win32;

namespace Cortex;

/// Instala y pone al día el widget desde el propio exe. Entradas: `Cortex.exe --instalar` (lo que corre
/// bootstrap.ps1), abrir el exe descargado con doble clic, y abrir una versión nueva ya en su sitio.
internal static class Instalador
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Cortex";
    private static readonly string[] NombresViejos = ["ClaudeQuota", "ClaudeBrain"];

    private static string Local => Environment.GetEnvironmentVariable("LOCALAPPDATA")
        ?? Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    public static string Destino => Path.Combine(Local, "Programs", "Cortex");
    private static string Exe => Path.Combine(Destino, "Cortex.exe");
    private static string SinCerebro => Path.Combine(Destino, "sin-cerebro");   // se pidió solo el widget
    private static string Registro => Path.Combine(Local, "cortex", "instalar-cerebro.log");

    public static bool EnSuSitio => string.Equals(
        Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory), Destino, StringComparison.OrdinalIgnoreCase);

    /// Copia este exe a su sitio y lo deja listo. 0 = todo; 3 = el widget quedó, el cerebro no.
    public static int Instalar(bool autoarranque, bool abrir, bool cerebro, bool esperarCerebro)
    {
        string yo = Environment.ProcessPath!;
        Directory.CreateDirectory(Destino);
        if (!EnSuSitio)
        {
            CerrarInstalados();
            // por flujo y no File.Copy: la copia no arrastra la marca "descargado de internet"
            using var de = File.OpenRead(yo);
            using var a = File.Create(Exe);
            de.CopyTo(a);
        }
        QuitarNombresViejos();
        using (var run = Registry.CurrentUser.CreateSubKey(RunKey))
            if (autoarranque) run.SetValue("Cortex", $"\"{Exe}\""); else run.DeleteValue("Cortex", false);
        if (cerebro) File.Delete(SinCerebro); else File.WriteAllText(SinCerebro, "");
        int rc = 0;
        if (esperarCerebro)
        {
            Desempacar();
            if (cerebro) rc = InstalarCerebro(out string error) == 0 ? 0 : 3;
        }
        if (abrir) Process.Start(new ProcessStartInfo(Exe) { UseShellExecute = true });
        return rc;
    }

    /// Al abrir desde su sitio con una versión nueva. Devuelve true si falta instalar el cerebro.
    public static bool Desempacar()
    {
        using var zip = Paquete.Abrir();
        if (zip == null || Paquete.AlDia(Destino, zip)) return false;
        Paquete.Desempacar(zip, Destino);
        Accesos();
        return !File.Exists(SinCerebro);
    }

    /// Corre el install-brain.ps1 desempacado. La salida queda en %LOCALAPPDATA%\cortex\instalar-cerebro.log.
    public static int InstalarCerebro(out string error)
    {
        error = "";
        foreach (var shell in new[] { "pwsh", "powershell" })
        {
            var psi = new ProcessStartInfo(shell)
            {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
            };
            foreach (var a in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", Path.Combine(Destino, "brain", "install-brain.ps1") })
                psi.ArgumentList.Add(a);
            Process? p;
            try { p = Process.Start(psi); } catch (System.ComponentModel.Win32Exception) { continue; }   // ese PowerShell no está
            if (p == null) continue;
            var err = p.StandardError.ReadToEndAsync();
            string sal = p.StandardOutput.ReadToEnd() + err.Result;
            p.WaitForExit();
            try { Directory.CreateDirectory(Path.GetDirectoryName(Registro)!); File.WriteAllText(Registro, sal); } catch { }
            error = sal.Split('\n').Select(l => l.Trim()).FirstOrDefault(l => l.StartsWith("ERROR")) ?? "";
            return p.ExitCode;
        }
        error = "ERROR: no hay PowerShell en el PATH";
        return 1;
    }

    private static void CerrarInstalados()
    {
        string programas = Path.Combine(Local, "Programs") + Path.DirectorySeparatorChar;
        foreach (string n in (string[])["Cortex", .. NombresViejos])
            foreach (var p in Process.GetProcessesByName(n))
                try
                {
                    // por ruta: otros programas también se llaman Cortex
                    if (p.Id != Environment.ProcessId && p.MainModule?.FileName is string f && f.StartsWith(programas, StringComparison.OrdinalIgnoreCase))
                    { p.Kill(); p.WaitForExit(5000); }
                }
                catch { }
    }

    private static void QuitarNombresViejos()
    {
        using var run = Registry.CurrentUser.CreateSubKey(RunKey);
        foreach (string n in NombresViejos)
        {
            run.DeleteValue(n, false);
            Borrar(Path.Combine(Local, "Programs", n));
        }
        string[] datos = [Path.Combine(Local, "claude-brain"), Path.Combine(Local, "claude-quota")];
        if (ConfigHeredada.Heredar(Path.Combine(Local, "cortex"), datos)) foreach (string d in datos) Borrar(d);
        static void Borrar(string d) { try { if (Directory.Exists(d)) Directory.Delete(d, true); } catch { } }
    }

    /// Acceso directo en el menú Inicio y entrada en "Aplicaciones instaladas" para desinstalar desde Windows.
    private static void Accesos()
    {
        try
        {
            // Create: sin él, una carpeta que aún no existe sale "" y el acceso directo cae en el directorio actual.
            string inicio = Environment.GetFolderPath(Environment.SpecialFolder.Programs, Environment.SpecialFolderOption.Create);
            foreach (string v in new[] { "Claude Quota.lnk", "Claude Brain.lnk" }) File.Delete(Path.Combine(inicio, v));
            dynamic ws = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell")!)!;
            dynamic l = ws.CreateShortcut(Path.Combine(inicio, "Cortex.lnk"));
            l.TargetPath = Exe; l.WorkingDirectory = Destino; l.IconLocation = Exe; l.Description = "Cortex Widget";
            l.Save();
        }
        catch { }
        using var u = Registry.CurrentUser.CreateSubKey(UninstallKey);
        u.SetValue("DisplayName", "Cortex");
        u.SetValue("DisplayIcon", Exe);
        u.SetValue("Publisher", "unjordi");
        u.SetValue("InstallLocation", Destino);
        u.SetValue("NoModify", 1);
        u.SetValue("NoRepair", 1);
        u.SetValue("UninstallString", $"powershell -NoProfile -ExecutionPolicy Bypass -File \"{Path.Combine(Destino, "uninstall.ps1")}\"");
    }
}
