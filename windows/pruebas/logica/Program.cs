using System.Text.Json;
using Cortex;

int pass = 0, fail = 0;
void Es(string que, string obtuvo, string esperaba)
{
    if (obtuvo == esperaba) pass++;
    else { fail++; Console.WriteLine($"  ✗ {que}: [{obtuvo}] (esperaba [{esperaba}])"); }
}
string Modelos(string json)
{
    var u = JsonSerializer.Deserialize<OAuthUsage>(json)!;
    return string.Join(" · ", LimitesPorModelo.Desde(u.Limits).Select(m => $"{m.Model},{m.Percent?.ToString() ?? "null"},{m.ResetsAt ?? "null"},{m.Severity ?? "null"}"));
}
const string Base = "\"five_hour\":{\"utilization\":10},\"seven_day\":{\"utilization\":40}";

// Respuesta con la forma real del endpoint: solo los weekly_scoped con modelo salen, con su reset en Z
Es("límite por modelo", Modelos("{" + Base + ",\"limits\":[{\"kind\":\"session\",\"percent\":37,\"scope\":null},{\"kind\":\"weekly_all\",\"percent\":42,\"scope\":null},{\"kind\":\"weekly_scoped\",\"percent\":49,\"severity\":\"normal\",\"resets_at\":\"2026-12-30T14:00:00.123+00:00\",\"scope\":{\"model\":{\"display_name\":\"Fable\"}}}]}"),
   "Fable,49,2026-12-30T14:00:00Z,normal");
Es("dos modelos", Modelos("{" + Base + ",\"limits\":[{\"kind\":\"weekly_scoped\",\"percent\":1,\"scope\":{\"model\":{\"display_name\":\"Fable\"}}},{\"kind\":\"weekly_scoped\",\"percent\":\"2.5\",\"scope\":{\"model\":{\"display_name\":\"Opus\"}}}]}"),
   "Fable,1,null,null · Opus,2.5,null,null");
Es("sin limits", Modelos("{" + Base + "}"), "");
Es("limits null", Modelos("{" + Base + ",\"limits\":null}"), "");
Es("formas inesperadas no tumban la lectura", Modelos("{" + Base + ",\"limits\":[7,{\"kind\":\"weekly_scoped\",\"scope\":\"x\"},{\"kind\":\"weekly_scoped\",\"percent\":{},\"scope\":{\"model\":{\"display_name\":\"Opus\"}}}]}"),
   "Opus,null,null,null");

// Estado del login: mismas señales que cortex-fetch
var ahora = DateTimeOffset.UtcNow;
long En(double horas) => ahora.AddHours(horas).ToUnixTimeMilliseconds();
Es("sin sesión", EstadoAuth.De(false, null, null, ahora), "no_credentials");
Es("401", EstadoAuth.De(true, 401, En(900), ahora), "expired");
Es("403", EstadoAuth.De(true, 403, null, ahora), "expired");
Es("refresh vencido", EstadoAuth.De(true, null, En(-1), ahora), "expired");
Es("por vencer", EstadoAuth.De(true, 200, En(71), ahora), "expiring");
Es("sano", EstadoAuth.De(true, 200, En(73), ahora), "ok");
Es("red caída no es login expirado", EstadoAuth.De(true, null, En(900), ahora), "ok");
Es("error del servidor no es login expirado", EstadoAuth.De(true, 500, null, ahora), "ok");

// Una lectura vieja con error se muestra con su antigüedad; solo sin números es "sin dato"
bool SinDato(string j) => JsonSerializer.Deserialize<Snapshot>(j)!.SinDato;
Es("lectura preservada", SinDato("{\"error\":\"red\",\"stale\":true,\"five_hour\":{\"percent\":55}}").ToString(), "False");
Es("sin lectura", SinDato("{\"error\":\"red\",\"stale\":true,\"five_hour\":null,\"weekly\":null}").ToString(), "True");

// El pie se corta por la derecha: lo primero que diga una lectura vieja es que lo es
Es("pie de una lectura vieja", Pie.De("a@b.c", false, true, "3h"), "⏳ sin refrescar · últ. act. hace: 3h · a@b.c");
Es("pie de una lectura fresca", Pie.De("a@b.c", false, false, "2m"), "a@b.c · ⟳ 5 min + al reset 5h · últ. act. hace: 2m");
Es("pie con otra cuenta", Pie.De("a@b.c", true, false, "2m"), "⚠ a@b.c no es la cuenta fijada · ⟳ 5 min + al reset 5h · últ. act. hace: 2m");

// Transcripts: con una carpeta enlazada y una negada adentro, lista los propios y no se cae
var raiz = Directory.CreateTempSubdirectory("cortex-logica").FullName;
string P(params string[] x) => Path.Combine([raiz, .. x]);
foreach (var d in new[] { P("proy", "sub"), P("proy", "negada"), P("ajena") }) Directory.CreateDirectory(d);
foreach (var f in new[] { P("proy", "a.jsonl"), P("proy", "sub", "b.jsonl"), P("proy", "nota.md"), P("proy", "negada", "n.jsonl"), P("ajena", "c.jsonl") }) File.WriteAllText(f, "{}");
Directory.CreateSymbolicLink(P("proy", "memory"), P("ajena"));
Directory.CreateSymbolicLink(P("proy", "rota"), P("no-existe"));
if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(P("proy", "negada"), UnixFileMode.None);
string lista;
try { lista = string.Join(",", Transcripts.De(P("proy")).Select(f => Path.GetFileName(f)!).Where(n => n != "n.jsonl").Order()); }
catch (Exception e) { lista = e.GetType().Name; }
Es("transcripts con carpetas enlazadas y negadas", lista, "a.jsonl,b.jsonl");
if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(P("proy", "negada"), UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
Directory.Delete(raiz, true);

// Una persona entra con otra cuenta y la primera consulta falla: los números siguen a nombre de la anterior
string Hace(double seg) => DateTimeOffset.UtcNow.AddSeconds(-seg).ToString("yyyy-MM-ddTHH:mm:ssZ");
Snapshot Leida(double lectura, double intento, bool vieja, double reset) => JsonSerializer.Deserialize<Snapshot>(
    $"{{\"updated_at\":\"{Hace(lectura)}\",\"fetched_at\":\"{Hace(intento)}\",\"stale\":{(vieja ? "true" : "false")},\"account_email\":\"ana@x.mx\",\"account_uuid\":\"ana\",\"five_hour\":{{\"percent\":42,\"resets_at\":\"{Hace(reset)}\"}}}}")!;
var cambio = Leida(9000, 9000, false, -60);
Es("al entrar otra cuenta vuelve a consultar", Ritmo.CambioDeCuenta(cambio, "beto").ToString(), "True");
Es("con la misma cuenta no", Ritmo.CambioDeCuenta(cambio, "ana").ToString(), "False");
Es("sin poder leer la cuenta activa no", Ritmo.CambioDeCuenta(cambio, null).ToString(), "False");
cambio.Preservar(new AuthInfo { State = "ok", AccountEmail = "beto@x.mx", AccountUuid = "beto" }, Hace(0), "sin red");
Es("la lectura vieja conserva su cuenta y sus números", $"{cambio.AccountEmail} {cambio.FiveHour?.Percent}% viejo={cambio.Stale}", "ana@x.mx 42% viejo=True");
Es("y no insiste en cada vuelta", $"{Ritmo.CambioDeCuenta(cambio, "beto")} {Ritmo.TocaConsultar(cambio, DateTimeOffset.UtcNow)}", "False False");

// El ritmo: la edad corre desde el último intento, no desde la última lectura buena
bool Toca(Snapshot s, double? relogin = null)
{
    Ritmo.ReloginPedido = relogin is double r ? DateTimeOffset.UtcNow.AddSeconds(-r) : null;
    return Ritmo.TocaConsultar(s, DateTimeOffset.UtcNow);
}
Es("ventana ya reiniciada", Toca(Leida(120, 120, false, 30)).ToString(), "True");
Es("recién leída", Toca(Leida(20, 20, false, 10)).ToString(), "False");
Es("lectura buena a los 5.5 min", Toca(Leida(340, 340, false, -60)).ToString(), "True");
Es("fallando, a los 2 min", Toca(Leida(9000, 120, true, 3000)).ToString(), "False");
Es("fallando, a los 5.5 min", Toca(Leida(9000, 340, true, 3000)).ToString(), "True");
Es("fallando, recién pedido el re-login", Toca(Leida(9000, 40, true, -60), 60).ToString(), "True");
Es("fallando, re-login de hace rato", Toca(Leida(9000, 40, true, -60), 700).ToString(), "False");

// El botón ⬆: corre los guiones REALES con pwsh contra un clon y una descarga locales. Get-Process, Stop-Process y
// Start-Process van sustituidos (en una Mac, Get-Process Cortex es el widget de quien corre la prueba).
string Corre(string prog, string dir, IDictionary<string, string>? env, params string[] args)
{
    var psi = new System.Diagnostics.ProcessStartInfo(prog) { WorkingDirectory = dir, RedirectStandardOutput = true, RedirectStandardError = true };
    foreach (var a in args) psi.ArgumentList.Add(a);
    foreach (var (k, v) in env ?? new Dictionary<string, string>()) psi.Environment[k] = v;
    psi.Environment["GIT_CONFIG_GLOBAL"] = "/dev/null";
    using var p = System.Diagnostics.Process.Start(psi)!;
    var err = p.StandardError.ReadToEndAsync();
    string sal = p.StandardOutput.ReadToEnd(); p.WaitForExit();
    return sal + err.Result;
}
string pwsh = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator).Select(d => Path.Combine(d, "pwsh")).FirstOrDefault(File.Exists) ?? "";
if (OperatingSystem.IsWindows() || pwsh == "") Console.WriteLine("SKIP botón de actualizar: necesita pwsh fuera de Windows");
else
{
    void Git(string dir, params string[] a) => Corre("git", dir, null, ["-c", "user.name=t", "-c", "user.email=t@t", .. a]);
    string Lee(string f) => File.Exists(f) ? File.ReadAllText(f).Trim().ReplaceLineEndings("|") : "";
    // Origen con dos versiones: el instalador del cerebro y el del widget anotan cuál son
    void Version(string d, string v)
    {
        foreach (var s in new[] { "brain", "windows" }) Directory.CreateDirectory(Path.Combine(d, s));
        File.WriteAllText(Path.Combine(d, "brain", "install-brain.ps1"), $"Add-Content $env:ANOTA 'cerebro {v}'\n");
        File.WriteAllText(Path.Combine(d, "windows", "install.ps1"), $"Add-Content $env:ANOTA \"widget {v} en $(Split-Path (Split-Path $PSScriptRoot) -Leaf)\"\n");
        Git(d, "add", "-A"); Git(d, "commit", "-qm", v);
    }
    string origen = P("origen"); Directory.CreateDirectory(origen);
    Git(origen, "init", "-q", "-b", "main"); Version(origen, "v1");

    using var http = new System.Net.HttpListener();
    int puerto; using (var l = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, 0)) { l.Start(); puerto = ((System.Net.IPEndPoint)l.LocalEndpoint).Port; }
    http.Prefixes.Add($"http://127.0.0.1:{puerto}/"); http.Start();
    _ = Task.Run(async () =>
    {
        while (http.IsListening)
        {
            var c = await http.GetContextAsync();
            var cuerpo = new byte[c.Request.Url!.AbsolutePath == "/bueno" ? 1_500_000 : 200]; cuerpo[0] = 2;
            await c.Response.OutputStream.WriteAsync(cuerpo); c.Response.Close();
        }
    });

    // Una máquina en v1: LOCALAPPDATA propio, el clon con un archivo tocado a mano y el widget ya instalado
    (string local, string clon, string app, string anota) Maquina(string nombre, string carpetaClon)
    {
        string local = P(nombre), clon = Path.Combine(local, carpetaClon), app = Path.Combine(local, "Programs", "Cortex");
        Directory.CreateDirectory(Path.Combine(app, "brain"));
        Corre("git", raiz, null, "clone", "-q", origen, clon);
        File.AppendAllText(Path.Combine(clon, "brain", "install-brain.ps1"), "# tocado a mano\n");
        File.Copy(Path.Combine(origen, "brain", "install-brain.ps1"), Path.Combine(app, "brain", "install-brain.ps1"));
        File.WriteAllBytes(Path.Combine(app, "Cortex.exe"), [1]);
        return (local, clon, app, Path.Combine(local, "anota"));
    }
    void Pulsa(string guion, (string local, string clon, string app, string anota) m)
    {
        string f = Path.Combine(m.local, "guion.ps1"), pre = Path.Combine(m.local, "pre.ps1");
        File.WriteAllText(f, guion);
        File.WriteAllText(pre, "function global:Get-Process { [pscustomobject]@{Name='Cortex'} }\nfunction global:Stop-Process { process { Add-Content $env:ANOTA 'cierra' } }\nfunction global:Start-Process { Add-Content $env:ANOTA 'abre' }\n");
        Corre(pwsh, m.local, new Dictionary<string, string> { ["LOCALAPPDATA"] = m.local, ["TEMP"] = m.local, ["ANOTA"] = m.anota }, "-NoProfile", "-Command", $". '{pre}'; & '{f}'");
    }
    byte Exe((string local, string clon, string app, string anota) m) => File.ReadAllBytes(Path.Combine(m.app, "Cortex.exe"))[0];

    var bien = Maquina("descarga", "cortex-repo"); var mala = Maquina("descarga-mala", "cortex-repo");
    var viejo = Maquina("clon-viejo", "claude-brain-repo"); var propio = Maquina("clon-propio", "mis cosas"); var sinred = Maquina("sin-red", "cortex-repo");
    Version(origen, "v2");

    Pulsa(GuionActualizar.DesdeRelease($"http://127.0.0.1:{puerto}/bueno", Path.Combine(bien.app, "Cortex.exe"), bien.clon, "abc1234"), bien);
    Es("descarga: cambia el exe, instala el cerebro NUEVO y abre el widget", $"{Exe(bien)} {Lee(bien.anota)}", "2 cierra|cerebro v2|abre");
    File.Delete(bien.anota);
    Corre(pwsh, bien.local, new Dictionary<string, string> { ["ANOTA"] = bien.anota }, "-NoProfile", "-File", Path.Combine(bien.app, "brain", "install-brain.ps1"));
    Es("después, el botón 🩹 cura con el cerebro nuevo", Lee(bien.anota), "cerebro v2");

    Pulsa(GuionActualizar.DesdeRelease($"http://127.0.0.1:{puerto}/cortado", Path.Combine(mala.app, "Cortex.exe"), mala.clon, "abc1234"), mala);
    Es("descarga incompleta: el widget sigue como estaba", $"{Exe(mala)} [{Lee(mala.anota)}]", "1 []");

    Pulsa(GuionActualizar.DesdeClon(viejo.clon), viejo);
    Es("clon con el nombre viejo: se muda y se instala lo último", $"{Lee(viejo.anota)} viejo={Directory.Exists(viejo.clon)}", "widget v2 en cortex-repo viejo=False");
    Es("lo tocado a mano queda en un stash", Corre("git", Path.Combine(viejo.local, "cortex-repo"), null, "stash", "show", "-p").Contains("+# tocado a mano").ToString(), "True");
    Pulsa(GuionActualizar.DesdeClon(propio.clon), propio);
    Es("un clon propio se actualiza en su sitio", $"{Lee(propio.anota)} otro={Directory.Exists(Path.Combine(propio.local, "cortex-repo"))}", "widget v2 en mis cosas otro=False");
    Git(sinred.clon, "remote", "set-url", "origin", P("no-existe"));
    Pulsa(GuionActualizar.DesdeClon(sinred.clon), sinred);
    Es("sin red no instala nada", Lee(sinred.anota), "");
    http.Stop();
    Directory.Delete(raiz, true);
}

Console.WriteLine($"PASS={pass} FAIL={fail}");
return fail == 0 ? 0 : 1;
