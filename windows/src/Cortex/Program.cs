using System.Drawing;
using Microsoft.Win32;

namespace Cortex;

/// <summary>
/// Entry point + tray host — the Windows analogue of macOS AppDelegate.
/// Polls the cache every 10s and redraws the two-row tray icon; the in-process
/// fetch runs on a 5.5-min stale floor (and on demand from the popup / menu).
/// </summary>
internal static class Program
{
    private const string AppName = "Cortex";   // exe + nombre del valor de autostart
    private const string OldAppName = "ClaudeQuota"; // migración: limpiar el autostart viejo
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    [STAThread]
    private static void Main(string[] args)
    {
        // Dev/verify hook: `--shot <dir>` fetches once, renders every popup tab
        // to PNGs in <dir>, and exits. Lets the UI be checked headlessly.
        var shot = args.FirstOrDefault(a => a.StartsWith("--shot"));
        if (shot != null)
        {
            string dir = args.SkipWhile(a => a != shot).Skip(1).FirstOrDefault() ?? ".";
            ApplicationConfiguration.Initialize();
            ShotMode(dir);
            return;
        }

        // Instalar: lo pide bootstrap.ps1, o es el exe del release abierto desde donde se descargó.
        bool traePaquete; using (var pq = Paquete.Abrir()) traePaquete = pq != null;
        if (traePaquete && args.Contains("--instalar"))
        {
            Environment.ExitCode = Instalador.Instalar(!args.Contains("--sin-autoarranque"), !args.Contains("--sin-abrir"),
                !args.Contains("--sin-cerebro"), esperarCerebro: true);
            return;
        }
        if (traePaquete && !Instalador.EnSuSitio)
        {
            Instalador.Instalar(autoarranque: true, abrir: true, cerebro: true, esperarCerebro: false);
            return;   // sigue la copia instalada: desempaca y pone el cerebro
        }

        // Single instance.
        using var mutex = new Mutex(true, "io.github.unjordi.cortex", out bool isNew);
        if (!isNew) return;

        ApplicationConfiguration.Initialize();
        Application.Run(new TrayContext());
    }

    private static void ShotMode(string dir)
    {
        Directory.CreateDirectory(dir);
        var svc = new QuotaService();
        svc.FetchAsync().GetAwaiter().GetResult();
        using var popup = new PopupForm(svc, () => { }, () => { }) { ShotMode = true };
        popup.StartPosition = FormStartPosition.Manual;
        popup.Location = new Point(0, 0);
        popup.Show();
        Application.DoEvents();
        string[] names = { "limites", "resumen", "modelos", "proyectos", "chats", "cerebro" };
        for (int t = 0; t < names.Length; t++)
        {
            popup.SelectTab(t);
            popup.Refresh();
            Application.DoEvents();
            using var bmp = new Bitmap(popup.Width, popup.Height);
            popup.DrawToBitmap(bmp, new Rectangle(0, 0, popup.Width, popup.Height));
            bmp.Save(Path.Combine(dir, $"popup-{names[t]}.png"),
                System.Drawing.Imaging.ImageFormat.Png);
        }
        popup.Close();

        // Tray icon at a few sizes (blown up 8x so the two rows are inspectable).
        foreach (int sz in new[] { 16, 24, 32 })
        {
            var (icon, handle) = TrayIconRenderer.Render(
                new TrayIconRenderer.Row(svc.FivePct),
                new TrayIconRenderer.Row(svc.WeekPct),
                svc.StatusKey == "error", sz);
            using (var src = icon.ToBitmap())
            using (var big = new Bitmap(sz * 8, sz * 8))
            {
                using (var g = Graphics.FromImage(big))
                {
                    g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.NearestNeighbor;
                    g.Clear(Color.FromArgb(0x30, 0x30, 0x30));
                    g.DrawImage(src, 0, 0, sz * 8, sz * 8);
                }
                big.Save(Path.Combine(dir, $"tray-{sz}.png"), System.Drawing.Imaging.ImageFormat.Png);
            }
            icon.Dispose();
            TrayIconRenderer.Release(handle);
        }
    }

    private sealed class TrayContext : ApplicationContext
    {
        private readonly QuotaService _svc = new();
        private readonly NotifyIcon _tray;
        private readonly System.Windows.Forms.Timer _timer;
        private readonly PopupForm _popup;
        private IntPtr _iconHandle = IntPtr.Zero;
        private bool _fetching;
        // Último chequeo de cambio de cuenta (cada 30s, no en cada tick de 10s).
        private DateTime _lastAccountCheck = DateTime.MinValue;

        public TrayContext()
        {
            // Versión nueva: el cerebro que trae el exe se desempaca antes de abrir y se instala en segundo plano.
            bool faltaCerebro = false; string fallo = "";
            if (Instalador.EnSuSitio) try { faltaCerebro = Instalador.Desempacar(); } catch (Exception e) { fallo = e.Message; }

            _popup = new PopupForm(_svc, () => RunFetch(), ExitApp);

            // Abrir la app a mano RESTAURA el autostart que ⏻ quitó para sobrevivir el reinicio (apagado = Run
            // key fuera). La marca dice que ⏻ lo apagó con el autostart activo; al abrir se re-activa y se borra.
            if (File.Exists(QuotaService.ApagadoMarker))
            {
                SetAutostart(true);
                try { File.Delete(QuotaService.ApagadoMarker); } catch { }
            }

            _tray = new NotifyIcon
            {
                Visible = true,
                Text = "Cortex Widget",
                ContextMenuStrip = BuildMenu(),
            };
            _tray.MouseClick += OnTrayClick;
            if (fallo.Length > 0) _tray.ShowBalloonTip(15000, "Cortex no se pudo actualizar", fallo, ToolTipIcon.Warning);
            if (faltaCerebro) PonerCerebro();

            _svc.Reload();
            RedrawIcon();

            // First real fetch shortly after launch (off the UI thread).
            RunFetch();

            _timer = new System.Windows.Forms.Timer { Interval = 10_000 };
            _timer.Tick += (_, _) => Poll();
            _timer.Start();
        }

        private async void PonerCerebro()
        {
            string error = "";
            int rc = await Task.Run(() => Instalador.InstalarCerebro(out error));
            if (rc == 0) _tray.ShowBalloonTip(8000, "Cortex", "Instalado: el widget y el cerebro están al día.", ToolTipIcon.Info);
            else _tray.ShowBalloonTip(15000, "Cortex: el cerebro no quedó completo", error.Length > 0 ? error : "Ábrelo y pulsa 🩹 en la pestaña Cerebro.", ToolTipIcon.Warning);
            if (_popup.Visible) _popup.RefreshData();
        }

        private void Poll()
        {
            _svc.Reload();
            RedrawIcon();
            if (Ritmo.TocaConsultar(_svc.Snapshot, DateTimeOffset.UtcNow)) RunFetch();
            // Cambio de CUENTA: cada 30s compara la cuenta activa (~/.claude.json) con la del último intento; si
            // difiere → refetch (el guard `_fetching` de RunFetch evita solapes). Un cambio de cuenta no es
            // "stale" ni "reset pasado" → sin esto el widget mostraba la cuota de la cuenta anterior hasta
            // 5.5 min. unjordi: "no hace falta que sea tan ansioso" → 30s. Espeja refresh() de AppDelegate.swift.
            if ((DateTime.UtcNow - _lastAccountCheck).TotalSeconds >= 30)
            {
                _lastAccountCheck = DateTime.UtcNow;
                var active = _svc.ActiveAccountUuid();
                if (Ritmo.CambioDeCuenta(_svc.Snapshot, active)) RunFetch();
            }
        }

        private async void RunFetch()
        {
            if (_fetching) return;
            _fetching = true;
            try { await Task.Run(() => _svc.FetchAsync()); }
            catch { /* keep last good snapshot */ }
            finally
            {
                _fetching = false;
                _svc.Reload();
                RedrawIcon();
                if (_popup.Visible) _popup.RefreshData();
            }
        }

        private void RedrawIcon()
        {
            int size = Math.Max(16, SystemInformation.SmallIconSize.Width);
            var (icon, handle) = TrayIconRenderer.Render(
                new TrayIconRenderer.Row(_svc.FivePct),
                new TrayIconRenderer.Row(_svc.WeekPct),
                _svc.StatusKey == "error", size);

            var oldHandle = _iconHandle;
            var oldIcon = _tray.Icon;
            _tray.Icon = icon;
            _iconHandle = handle;
            oldIcon?.Dispose();
            TrayIconRenderer.Release(oldHandle);

            _tray.Text = Truncate(_svc.Tooltip, 63);
        }

        private static string Truncate(string s, int n) => s.Length <= n ? s : s[..n];

        private void OnTrayClick(object? sender, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left) return;
            if (_popup.Visible) { _popup.Hide(); return; }

            _svc.Reload();
            if (Ritmo.TocaConsultar(_svc.Snapshot, DateTimeOffset.UtcNow)) RunFetch();
            _popup.RefreshData();
            PositionPopup();
            _popup.Show();
            _popup.Activate();
        }

        /// Anchor the popup to the bottom-right, above the taskbar.
        private void PositionPopup()
        {
            var wa = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1280, 720);
            int margin = 4;
            int x = wa.Right - _popup.Width - margin;
            int y = wa.Bottom - _popup.Height - margin;
            _popup.Location = new Point(Math.Max(wa.Left, x), Math.Max(wa.Top, y));
        }

        private ContextMenuStrip BuildMenu()
        {
            var menu = new ContextMenuStrip();
            menu.Items.Add("Actualizar ahora", null, (_, _) => RunFetch());

            var auto = new ToolStripMenuItem("Iniciar con Windows")
            {
                Checked = IsAutostart(),
                CheckOnClick = true,
            };
            auto.Click += (_, _) => SetAutostart(auto.Checked);
            menu.Items.Add(auto);

            menu.Items.Add(new ToolStripSeparator());

            // Account guard: pin the active account so a silent flip (the shared
            // credential slot switching identities) shows a ⚠ instead of wrong data.
            var pin = new ToolStripMenuItem("Fijar esta cuenta");
            pin.Click += (_, _) => { PinCurrentAccount(); RunFetch(); };
            menu.Items.Add(pin);
            var unpin = new ToolStripMenuItem("Quitar cuenta fijada");
            unpin.Click += (_, _) => { UnpinAccount(); RunFetch(); };
            menu.Items.Add(unpin);
            menu.Opening += (_, _) =>
            {
                bool pinned = QuotaService.ReadAccountPin() != null;
                pin.Enabled = !pinned;
                unpin.Enabled = pinned;
                pin.Text = _svc.Snapshot?.AccountEmail is string e && !pinned
                    ? $"Fijar esta cuenta ({e})" : "Fijar esta cuenta";
            };

            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Salir", null, (_, _) => ExitApp());
            return menu;
        }

        // Salir APAGA TODO. En Windows el fetcher es IN-PROCESS: el Timer de 10s de ESTE proceso dispara
        // RunFetch → FetchAsync (HttpClient en C#; ccusage/npx son hijos one-shot awaited). NO hay agente
        // externo recurrente (contrasta con macOS LaunchAgent / Linux systemd timer), así que parar el timer
        // y terminar el proceso ES apagar el recolector — no queda nada corriendo con la GUI cerrada. Lo
        // llaman tanto el menú "Salir" como el botón ⏻ del popup; limpia el icono de bandeja antes de salir
        // (ExitThread) para no dejarlo fantasma. Para que el apagado SOBREVIVA el reinicio quita la clave Run
        // del autostart (si estaba activa) y deja una marca; abrir la app a mano la restaura (ver ctor).
        private void ExitApp()
        {
            // Si el autostart estaba activo, ⏻ lo QUITA (clave Run) para que el apagado sobreviva el reinicio
            // —si no, el login relanza el EXE y vuelve a prender todo— y deja la marca para restaurarlo al abrir.
            if (IsAutostart())
            {
                try
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(QuotaService.ApagadoMarker)!);
                    File.WriteAllText(QuotaService.ApagadoMarker, "");
                }
                catch { }
                SetAutostart(false);
            }
            _timer.Stop();
            _tray.Visible = false;
            _tray.Icon?.Dispose();
            TrayIconRenderer.Release(_iconHandle);
            _tray.Dispose();
            ExitThread();
        }

        // ---- account guard (pin file) ----

        private void PinCurrentAccount()
        {
            // Prefer the stable uuid; fall back to email; last resort no-op.
            string? id = _svc.Snapshot?.AccountUuid ?? _svc.Snapshot?.AccountEmail;
            if (string.IsNullOrEmpty(id)) return;
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(QuotaService.AccountPinFile)!);
                File.WriteAllText(QuotaService.AccountPinFile, id);
            }
            catch { }
        }

        private static void UnpinAccount()
        {
            try { if (File.Exists(QuotaService.AccountPinFile)) File.Delete(QuotaService.AccountPinFile); }
            catch { }
        }

        // ---- autostart (registry Run key) ----

        private static bool IsAutostart()
        {
            try
            {
                using var k = Registry.CurrentUser.OpenSubKey(RunKey);
                return k?.GetValue(AppName) != null;
            }
            catch { return false; }
        }

        private static void SetAutostart(bool on)
        {
            try
            {
                using var k = Registry.CurrentUser.CreateSubKey(RunKey);
                if (k == null) return;
                // Migración: borra el valor viejo "ClaudeQuota" (si un install previo lo dejó) para
                // no quedar con dos entradas de autostart tras el rename a Cortex.
                k.DeleteValue(OldAppName, throwOnMissingValue: false);
                if (on) k.SetValue(AppName, $"\"{Application.ExecutablePath}\"");
                else k.DeleteValue(AppName, throwOnMissingValue: false);
            }
            catch { }
        }
    }
}
