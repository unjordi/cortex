using System.Diagnostics;
using System.Globalization;
using System.Net.Http;
using System.Text;
using System.Text.Json;

namespace Cortex;

/// <summary>
/// Autoactualización: compara el sha de version.json (viene en el paquete del exe) con el `build-sha` del release
/// 'windows-latest'. Si difieren, el botón ⬆ baja el exe y lo cambia (GuionActualizar); al abrir, el exe nuevo
/// instala el cerebro que trae adentro. Sin clon, git ni SDK. Fail-open: sin red o sin release, no molesta.
/// </summary>
internal sealed class Updater
{
    public static readonly Updater Shared = new();

    // Estado leído/escrito en el hilo de UI (la comprobación de red marshalea de vuelta vía el
    // callback de CheckIfStale). Simples lecturas para el paint del banner.
    public bool UpdateAvailable { get; private set; }
    public bool Updating { get; set; }
    public string LocalShort { get; private set; } = "?";
    public string RemoteShort { get; private set; } = "?";
    /// Versión legible MAJOR.MINOR.<count> embebida por install.ps1 (campo `version` de version.json).
    /// null en builds viejos sin el campo (fail-open) → la UI simplemente no la muestra.
    public string? LocalVersion { get; private set; }
    /// Fecha del commit con que se buildeó (campo `date` de version.json), UTC. null si falta.
    public DateTime? BuiltAt => _localDate;
    public string? Message { get; set; }
    /// true si el release trae un exe que se pueda bajar.
    public bool CanSelfUpdate { get; private set; }

    private const string BootstrapOneLiner =
        "irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex";
    private static string ManualUpdateHint => $"No puedo auto-actualizar. Corre en PowerShell: {BootstrapOneLiner}";

    private DateTime? _localDate;      // UTC
    private DateTime? _lastCheck;      // UTC
    private bool _loaded;
    private const string Slug = "unjordi/cortex";

    // Ruta de DESCARGA (fase 2): URL del asset Cortex.exe en el release rolling 'windows-latest'
    // + su build-sha. Si está presente, actualizamos bajando el exe (SIN clon ni .NET SDK).
    private string? _assetUrl;

    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(6) };

    /// Lee version.json (escrito por install.ps1 junto al exe) una sola vez. Fail-open: cualquier
    /// problema → LocalShort se queda en "?" y el chequeo no molesta.
    private void LoadLocal()
    {
        if (_loaded) return;
        _loaded = true;
        try
        {
            string path = Path.Combine(AppContext.BaseDirectory, "version.json");
            if (!File.Exists(path)) return;
            using var doc = JsonDocument.Parse(File.ReadAllText(path));
            var root = doc.RootElement;
            LocalShort = root.TryGetProperty("sha", out var sha) ? sha.GetString() ?? "?" : "?";
            LocalVersion = root.TryGetProperty("version", out var ver) ? ver.GetString() : null;
            if (root.TryGetProperty("date", out var d)
                && DateTimeOffset.TryParse(d.GetString(), CultureInfo.InvariantCulture,
                    DateTimeStyles.RoundtripKind, out var dt))
                _localDate = dt.UtcDateTime;
        }
        catch { /* fail-open */ }
    }

    /// Chequea GitHub como mucho 1×/15 min (evita el rate-limit anónimo). Fire-and-forget desde la
    /// vista: corre la red en un Task y, si el estado cambió, invoca `onResult` (fuera del hilo de
    /// UI) para que el llamador re-pinte el popup por su cuenta.
    public void CheckIfStale(Action onResult)
    {
        LoadLocal();
        if (LocalShort == "?") return;   // sin version.json (build viejo) → no molesta
        if (_lastCheck is DateTime lc && (DateTime.UtcNow - lc).TotalSeconds < 900) return;
        _lastCheck = DateTime.UtcNow;
        PublishRoster();   // en el MISMO ciclo de chequeo de versión (Opción A / Jordi)
        _ = Task.Run(async () =>
        {
            bool before = UpdateAvailable;
            await CheckAsync();
            if (UpdateAvailable != before) { try { onResult(); } catch { } }
        });
    }

    /// Publica el `~/.claude/masters.json` LOCAL + los respaldos de sesiones al folder de sync configurado,
    /// con el script COMPARTIDO `brain/sesiones-master/publicar-roster.sh` del paquete, en el ciclo de chequeo de
    /// versión. Fire-and-forget, FAIL-OPEN. Requiere bash en el PATH (Git Bash).
    private static void PublishRoster()
    {
        try
        {
            string script = Path.Combine(AppContext.BaseDirectory, "brain", "sesiones-master", "publicar-roster.sh");
            if (!File.Exists(script)) return;
            script = script.Replace('\\', '/');   // bash espera forward-slash
            var psi = new System.Diagnostics.ProcessStartInfo
            {
                FileName = "bash",
                Arguments = $"\"{script}\"",
                UseShellExecute = false,
                CreateNoWindow = true,
            };
            System.Diagnostics.Process.Start(psi);   // fire-and-forget; no esperamos
        }
        catch { /* fail-open: sin bash / sin clon → silencio */ }
    }

    /// Fuerza el chequeo de versión SALTANDO el throttle de 15 min. Lo dispara el botón ↻ (refrescar
    /// cuota debe además re-chequear versión al instante). Resetea `_lastCheck` y reusa CheckIfStale,
    /// que corre CheckAsync en un Task y llama `onResult` si UpdateAvailable cambió (para que el botón
    /// ⬆/banner aparezcan). Espeja `forceCheck()` de macos/Updater.swift.
    public void ForceCheck(Action onResult)
    {
        _lastCheck = null;
        CheckIfStale(onResult);
    }

    private async Task CheckAsync()
    {
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(6));
            await CheckReleaseAsync(cts.Token);
        }
        catch { /* fail-open: sin red / json raro / timeout → no molesta */ }
    }

    /// Consulta el release rolling 'windows-latest'. Sin release, sin exe o sin build-sha no hay nada que ofrecer.
    private async Task CheckReleaseAsync(CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get,
            $"https://api.github.com/repos/{Slug}/releases/tags/windows-latest");
        req.Headers.UserAgent.ParseAdd("cortex");
        req.Headers.Accept.ParseAdd("application/vnd.github+json");
        using var resp = await Http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode) return;
        var body = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(body);
        var root = doc.RootElement;

        // build-sha del cuerpo del release (lo escribe release-windows.yml).
        string full = "";
        if (root.TryGetProperty("body", out var bodyEl) && bodyEl.GetString() is string b)
        {
            var m = System.Text.RegularExpressions.Regex.Match(b, "build-sha:\\s*([0-9a-fA-F]{7,40})");
            if (m.Success) full = m.Groups[1].Value;
        }
        if (full.Length == 0) return;

        // asset Cortex.exe
        string? url = null;
        if (root.TryGetProperty("assets", out var assets) && assets.ValueKind == JsonValueKind.Array)
            foreach (var a in assets.EnumerateArray())
                if (a.TryGetProperty("name", out var n) && n.GetString() == "Cortex.exe"
                    && a.TryGetProperty("browser_download_url", out var u) && u.GetString() is string dl)
                { url = dl; break; }
        if (url == null) return;

        _assetUrl = url;
        RemoteShort = full.Length >= 7 ? full[..7] : full;
        CanSelfUpdate = true;                          // la descarga no necesita clon
        UpdateAvailable = !full.StartsWith(LocalShort, StringComparison.OrdinalIgnoreCase);
    }

    /// Lanza el update en un proceso aparte. true = se lanzó: si completa, cierra esta app y abre la nueva; si no,
    /// la app sigue como estaba y el llamador resetea el estado por timeout.
    public bool TryLaunchUpdate()
    {
        if (_assetUrl == null || Environment.ProcessPath is not string exe) { Message = ManualUpdateHint; return false; }
        return LaunchDetached(GuionActualizar.DesdeRelease(_assetUrl, exe), "cortex-update-dl.ps1");
    }

    /// Escribe el script a un .ps1 temporal y lo lanza DETACHADO (UseShellExecute + ventana oculta),
    /// para que sobreviva a que el update cierre esta app. pwsh primero, powershell de respaldo.
    private bool LaunchDetached(string script, string tmpName)
    {
        string tmp = Path.Combine(Path.GetTempPath(), tmpName);
        try { File.WriteAllText(tmp, script, new UTF8Encoding(true)); }   // con BOM: sin él, PowerShell 5.1 lee mal una ruta con acentos
        catch { Message = "no pude escribir el script de update"; return false; }

        foreach (var shell in new[] { "pwsh", "powershell" })
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = shell,
                    UseShellExecute = true,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden,
                };
                psi.ArgumentList.Add("-NoProfile");
                psi.ArgumentList.Add("-ExecutionPolicy");
                psi.ArgumentList.Add("Bypass");
                psi.ArgumentList.Add("-File");
                psi.ArgumentList.Add(tmp);
                var p = Process.Start(psi);
                if (p != null) return true;
            }
            catch (System.ComponentModel.Win32Exception)
            {
                // Este PowerShell no está en el PATH → probar el siguiente.
            }
            catch { break; }
        }
        Message = "no encontré pwsh/powershell para lanzar el update";
        return false;
    }
}
