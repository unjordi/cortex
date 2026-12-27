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
// Quien usaba el widget con sus nombres anteriores conserva lo que configuró; lo que ya tiene en el nuevo manda, y los cachés no pasan
void Pon(string archivo, string texto) { Directory.CreateDirectory(Path.GetDirectoryName(archivo)!); File.WriteAllText(archivo, texto); }
Pon(P("brain", "machine-id"), "esta"); Pon(P("brain", "sync-dir"), "auto"); Pon(P("brain", "account"), "vieja"); Pon(P("brain", "state.json"), "{}");
Pon(P("quota", "machine-id"), "mas-vieja"); Pon(P("nuevo", "account"), "ana");
bool paso = ConfigHeredada.Heredar(P("nuevo"), P("brain"), P("quota"), P("no-existe"));
Es("lo configurado pasa al nombre nuevo", paso + " " + string.Join(" ", Directory.GetFiles(P("nuevo")).Order().Select(f => Path.GetFileName(f) + "=" + File.ReadAllText(f))), "True account=ana machine-id=esta sync-dir=auto");
Pon(P("ocupado"), "un archivo donde iría la carpeta");
Es("si no se pudo copiar, lo dice y el original sigue", ConfigHeredada.Heredar(P("ocupado"), P("brain")) + " " + File.ReadAllText(P("brain", "machine-id")), "False esta");

// La carpeta que ya comparten sus compus manda aunque tenga un nombre anterior; en un Drive sin ninguna, la de ahora
string Comparte(string drive) => Path.GetFileName(ConfigHeredada.CarpetaCompartida(P(drive)));
Directory.CreateDirectory(P("drive", "claude-brain-sync")); Directory.CreateDirectory(P("vacio")); string conLaDeAntes = Comparte("drive");
Directory.CreateDirectory(P("drive", "cortex-sync"));
Es("carpeta compartida", $"{conLaDeAntes} {Comparte("drive")} {Comparte("vacio")}", "claude-brain-sync cortex-sync cortex-sync");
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

// Lo que el exe lleva adentro se desempaca junto a él y REEMPLAZA lo anterior
raiz = Directory.CreateTempSubdirectory("cortex-paquete").FullName;
MemoryStream Zip(string v, params string[] archivos)
{
    var m = new MemoryStream();
    using (var z = new System.IO.Compression.ZipArchive(m, System.IO.Compression.ZipArchiveMode.Create, true))
        foreach (var f in archivos.Append("version.json"))
        { using var w = new StreamWriter(z.CreateEntry(f).Open()); w.Write(f == "version.json" ? $"{{\"sha\":\"{v}\"}}" : $"{f} {v}"); }
    m.Position = 0; return m;
}
string Hay(string dir) => string.Join(" ", Directory.GetFiles(dir, "*", SearchOption.AllDirectories).Select(f => Path.GetRelativePath(dir, f).Replace('\\', '/')).Order(StringComparer.Ordinal));
// el widget de antes: su actualizador ya había escrito la versión nueva, pero dejó el cerebro viejo (y uno anidado)
string app = P("Cortex"); Directory.CreateDirectory(P("Cortex", "brain", "brain"));
foreach (var (f, t) in new[] { ("Cortex.exe", "exe"), ("version.json", "{\"sha\":\"v2\"}"), ("brain/hooks-retirado.sh", "v1"), ("brain/install-brain.ps1", "v1"), ("brain/brain/install-brain.ps1", "v2") }) File.WriteAllText(Path.Combine(app, f), t);
using (var v2 = Zip("v2", "brain/install-brain.ps1", "brain/skills/a/SKILL.md", "bin/jq.exe", "uninstall.ps1"))
{
    Es("un widget anterior con version.json nueva no está al día", Paquete.AlDia(app, v2).ToString(), "False");
    Paquete.Desempacar(v2, app);
    Es("queda exactamente lo del paquete, sin las piezas viejas", Hay(app), "Cortex.exe bin/jq.exe brain/install-brain.ps1 brain/skills/a/SKILL.md paquete.json uninstall.ps1 version.json");
    Es("con el contenido nuevo", File.ReadAllText(Path.Combine(app, "brain", "install-brain.ps1")), "brain/install-brain.ps1 v2");
    Es("y ya está al día", Paquete.AlDia(app, v2).ToString(), "True");
}
using (var v3 = Zip("v3", "brain/install-brain.ps1")) Es("un exe más nuevo vuelve a desempacar", Paquete.AlDia(app, v3).ToString(), "False");

// El botón ⬆: corre el guion REAL con pwsh contra una descarga local. Get-Process, Stop-Process y Start-Process van
// sustituidos (en una Mac, Get-Process Cortex es el widget de quien corre la prueba).
string pwsh = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator).Select(d => Path.Combine(d, "pwsh")).FirstOrDefault(File.Exists) ?? "";
if (OperatingSystem.IsWindows() || pwsh == "") Console.WriteLine("SKIP botón de actualizar: necesita pwsh fuera de Windows");
else
{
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
    string Pulsa(string ruta)   // → "<versión del exe> <lo que hizo con los procesos>"
    {
        string casa = Directory.CreateDirectory(P(ruta + " de Ñoño")).FullName, exe = Path.Combine(casa, "Cortex.exe"), anota = Path.Combine(casa, "anota");
        File.WriteAllBytes(exe, [1]); File.WriteAllText(anota, "");
        File.WriteAllText(Path.Combine(casa, "guion.ps1"), GuionActualizar.DesdeRelease($"http://127.0.0.1:{puerto}/{ruta}", exe));
        File.WriteAllText(Path.Combine(casa, "pre.ps1"), "function global:Get-Process { [pscustomobject]@{Name='Cortex';Path=$env:EXE}; [pscustomobject]@{Name='Cortex';Path='/otro/Cortex'} }\nfunction global:Stop-Process { process { Add-Content $env:ANOTA \"cierra $(Split-Path $_.Path -Leaf) $($_.Path -eq $env:EXE)\" } }\nfunction global:Start-Process { Add-Content $env:ANOTA 'abre' }\n");
        var psi = new System.Diagnostics.ProcessStartInfo(pwsh) { RedirectStandardOutput = true, RedirectStandardError = true };
        foreach (var a in new[] { "-NoProfile", "-Command", $". '{casa}/pre.ps1'; & '{casa}/guion.ps1'" }) psi.ArgumentList.Add(a);
        psi.Environment["TEMP"] = casa; psi.Environment["EXE"] = exe; psi.Environment["ANOTA"] = anota;
        using var p = System.Diagnostics.Process.Start(psi)!; p.WaitForExit();
        return $"{File.ReadAllBytes(exe)[0]} {File.ReadAllText(anota).Trim().ReplaceLineEndings("|")}".Trim();
    }
    Es("actualizar: cambia el exe, cierra SOLO este widget y abre el nuevo", Pulsa("bueno"), "2 cierra Cortex.exe True|abre");
    Es("descarga incompleta: el widget sigue como estaba", Pulsa("cortado"), "1");
    http.Stop();
}
// Pestaña Cerebro: el catálogo instalado en la máquina manda, y sus textos llevan la configuración vigente
{
    string casa = P("casa-cerebro"), claude = Path.Combine(casa, ".claude"), paquete = P("paquete-cerebro"), cat = Path.Combine(claude, "catalogo-cerebro.json");
    Directory.CreateDirectory(Path.Combine(claude, "hooks")); Directory.CreateDirectory(Path.Combine(claude, "skills", "una")); Directory.CreateDirectory(Path.Combine(paquete, "brain"));
    string Cat(string hook) => """{"niveles":[{"tipo":"hook","emoji":"🔒","title":"Hooks","color":"#cf5a49","subtitle":"s","items":[{"emoji":"a","name":"HOOK","desc":"al {AVISO:80}% y {OTRO:90}%","event":"Stop","detail":"d"}]},{"tipo":"skill","emoji":"b","title":"Skills","color":"#3aa76d","subtitle":"s","items":[{"emoji":"a","name":"una","desc":"x","event":"e","detail":"d"},{"emoji":"a","name":"retirada","desc":"x","event":"e","detail":"d"}]},{"tipo":"agente","emoji":"b","title":"Agentes","color":"#9d7bd8","subtitle":"s","items":[]}]}""".Replace("HOOK", hook);
    File.WriteAllText(Path.Combine(paquete, "brain", "catalogo.json"), Cat("del-paquete")); File.WriteAllText(cat, Cat("freno"));
    File.WriteAllText(Path.Combine(claude, "hooks", "freno.sh"), ""); File.WriteAllText(Path.Combine(claude, "skills", "una", "SKILL.md"), "x");
    File.WriteAllText(Path.Combine(claude, "settings.json"), """{"env":{"AVISO":"70"},"hooks":{"Stop":[{"hooks":[{"command":"bash ~/.claude/hooks/freno.sh"},{"command":"bash ~/.claude/hooks/mio.sh"}]}]}}""");
    string Ve() { var b = BrainInspector.Inspect(casa, paquete); return string.Join(" ", b.Tiers.SelectMany(t => b.Live(t).Select(i => $"{i.Name}:{b.StatusOf(i.Name, t.Tipo)}"))) + $" faltan={b.Missing} otros={string.Join(",", b.Extras)}"; }
    Es("cerebro: lo instalado sale activo; la skill retirada no se muestra; el hook ajeno va aparte", Ve(), "freno:Installed una:Installed faltan=0 otros=mio");
    Es("cerebro: el texto lleva el valor configurado, y el de fábrica si no hay", BrainInspector.Inspect(casa, paquete).Tiers[0].Items[0].Desc, "al 70% y 90%");
    string ajustes = Path.Combine(claude, "settings.json"), eran = File.ReadAllText(ajustes); File.WriteAllText(ajustes, "{\"env\":{\"AVISO\":\"70\"}}");
    Es("cerebro: un hook que está pero nadie llama no sale activo, y cuenta como faltante", Ve(), "freno:PresentNotWired una:Installed faltan=1 otros="); File.WriteAllText(ajustes, eran);
    File.Delete(Path.Combine(claude, "hooks", "freno.sh")); Es("cerebro: un hook esperado que no está cuenta como faltante", Ve(), "freno:Absent una:Installed faltan=1 otros=mio");
    File.WriteAllText(cat, "{"); Es("cerebro: con el catálogo ilegible usa el que trae el widget", Ve(), "del-paquete:Absent una:Installed faltan=1 otros=freno,mio");
    File.Delete(cat); File.Delete(Path.Combine(paquete, "brain", "catalogo.json")); Es("cerebro: sin catálogo dice que falta, no que está completo", Ve(), " faltan=1 otros=freno,mio");
}
Directory.Delete(raiz, true);

Console.WriteLine($"PASS={pass} FAIL={fail}");
return fail == 0 ? 0 : 1;
