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

Console.WriteLine($"PASS={pass} FAIL={fail}");
return fail == 0 ? 0 : 1;
