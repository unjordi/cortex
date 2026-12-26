using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Cortex;

/// <summary>
/// Estado de instalación de una pieza del cerebro, leído de la realidad (`~/.claude`).
/// Espejo 1:1 del enum `BrainStatus` de la GUI macOS (BrainInspector.swift).
/// </summary>
public enum BrainStatus
{
    Installed,        // global: script presente + cableado, o norma/skill presente
    PresentNotWired,  // global: el script existe pero NO está cableado en settings.json
    Absent,           // global: se esperaba y no está
}

/// <summary>Una pieza del árbol del cerebro. `Event` y `Detail` se muestran al expandirla.</summary>
public sealed record BrainItem(string Emoji, string Name, string Desc, string Event, string Detail);

/// <summary>Un nivel del árbol. `Tipo` dice cómo se sabe si sus piezas están: "hook", "norma" o "skill".</summary>
public sealed record BrainTier(string Tipo, string Emoji, string Title, string Color, string Subtitle, BrainItem[] Items);

/// <summary>
/// Qué piezas hay y sus textos: el catálogo que install-brain dejó en esta máquina o, si no hay, el del cerebro que trae
/// el widget. Los {CLAVE:valor} de los textos se cambian por la configuración vigente (env de settings.json).
/// </summary>
public static class BrainCatalog
{
    private static readonly Regex Rx = new(@"\{([A-Z0-9_]+):([^{}]*)\}", RegexOptions.Compiled);

    public static BrainTier[] Load(string claude, string? paquete, IReadOnlyDictionary<string, string> env)
    {
        foreach (var f in new[] { Path.Combine(claude, "catalogo-cerebro.json"), paquete is null ? "" : Path.Combine(paquete, "brain", "catalogo.json") })
        {
            try
            {
                if (!File.Exists(f)) continue;
                var t = Parse(File.ReadAllText(f, Encoding.UTF8), env);
                if (t.Length > 0) return t;
            }
            catch { /* ilegible: se prueba el siguiente */ }
        }
        return [];
    }

    private static BrainTier[] Parse(string json, IReadOnlyDictionary<string, string> env)
    {
        using var doc = JsonDocument.Parse(json);
        string S(JsonElement e, string k) => Fill(e.TryGetProperty(k, out var v) ? v.GetString() ?? "" : "", env);
        return doc.RootElement.GetProperty("niveles").EnumerateArray()
            .Where(n => S(n, "tipo") != "agente")   // los agentes integrados solo se muestran en Linux
            .Select(n => new BrainTier(S(n, "tipo"), S(n, "emoji"), S(n, "title"), S(n, "color"), S(n, "subtitle"),
                n.GetProperty("items").EnumerateArray()
                    .Select(i => new BrainItem(S(i, "emoji"), S(i, "name"), S(i, "desc"), S(i, "event"), S(i, "detail"))).ToArray()))
            .ToArray();
    }

    private static string Fill(string txt, IReadOnlyDictionary<string, string> env)
        => Rx.Replace(txt, m => env.TryGetValue(m.Groups[1].Value, out var v) && v.Length > 0 ? v : m.Groups[2].Value);
}

/// <summary>
/// Evidencia real leída de `~/.claude` en un instante dado. Puro I/O de lectura, tolerante a
/// fallos. Espejo del struct `BrainState` de Swift.
/// </summary>
public sealed class BrainState
{
    public HashSet<string> PresentHooks { get; } = new();   // basenames sin .sh en ~/.claude/hooks
    public HashSet<string> WiredHooks { get; } = new();     // basenames referenciados en settings.json
    public bool HasNorms { get; set; }                      // ~/.claude/CLAUDE.md trae marcador/normas
    public HashSet<string> Skills { get; } = new();         // subcarpetas de ~/.claude/skills con SKILL.md
    public List<string> Extras { get; set; } = new();       // hooks cableados fuera del catálogo
    public string? Version { get; set; }                    // sello ~/.claude/.brain-version (línea 1); null si no está
    public string? VersionDate { get; set; }                // fecha del sello (línea 2, YYYY-MM-DD); null en formato viejo de 1 línea
    public DateTime ScannedAt { get; set; } = DateTime.Now;

    public BrainTier[] Tiers { get; set; } = [];            // el catálogo, con los textos ya rellenados

    /// Estado de una pieza contra la evidencia leída. Espejo de `status(_:_:)` de Swift.
    public BrainStatus StatusOf(string name, string tipo)
    {
        switch (tipo)
        {
            case "hook":
                bool p = PresentHooks.Contains(name), w = WiredHooks.Contains(name);
                return p && w ? BrainStatus.Installed : (p ? BrainStatus.PresentNotWired : BrainStatus.Absent);
            case "norma": return HasNorms ? BrainStatus.Installed : BrainStatus.Absent;
            default: return Skills.Contains(name) ? BrainStatus.Installed : BrainStatus.Absent;
        }
    }

    /// Las piezas de un nivel que se muestran y cuentan: una skill, solo si está instalada (una retirada no lo está).
    public BrainItem[] Live(BrainTier t) => t.Tipo == "skill" ? Array.FindAll(t.Items, i => Skills.Contains(i.Name)) : t.Items;

    /// Cuántas piezas faltan. Lo usan el recuadro de salud, el badge 🩹 y el botón de curar.
    public int Missing => Tiers.Length == 0 ? 1 : Tiers.Sum(t => Live(t).Count(i => StatusOf(i.Name, t.Tipo) != BrainStatus.Installed));
}

/// <summary>
/// Lee `~/.claude` y arma un `BrainState`. Todo el I/O es de LECTURA y fail-safe (si algo falta,
/// esa pieza queda como ausente en vez de romper). Así la pestaña Cerebro refleja la realidad.
/// Réplica en .NET de `BrainInspector.inspect()` (Swift). En Windows el ~/.claude vive en el HOME
/// del usuario (UserProfile), así que usamos esa carpeta.
/// </summary>
public static class BrainInspector
{
    // Regex: basenames referenciados como /hooks/<nombre>.sh en los comandos de settings.json.
    private static readonly Regex HookRefRx =
        new(@"/hooks/([A-Za-z0-9._-]+)\.sh", RegexOptions.Compiled);

    public static BrainState Inspect() => Inspect(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), AppContext.BaseDirectory);

    public static BrainState Inspect(string home, string? paquete)
    {
        var st = new BrainState();
        var env = new Dictionary<string, string>();
        string claude = Path.Combine(home, ".claude");

        // (1) Hooks presentes: *.sh en ~/.claude/hooks
        try
        {
            string hooksDir = Path.Combine(claude, "hooks");
            if (Directory.Exists(hooksDir))
                foreach (var f in Directory.EnumerateFiles(hooksDir, "*.sh"))
                    st.PresentHooks.Add(Path.GetFileNameWithoutExtension(f));
        }
        catch { /* fail-safe: sin hooks presentes */ }

        // (2) Hooks cableados: basenames referenciados en los comandos de settings.json
        try
        {
            string settings = Path.Combine(claude, "settings.json");
            if (File.Exists(settings))
            {
                using var doc = JsonDocument.Parse(File.ReadAllText(settings, Encoding.UTF8));
                if (doc.RootElement.ValueKind == JsonValueKind.Object &&
                    doc.RootElement.TryGetProperty("env", out var vars) && vars.ValueKind == JsonValueKind.Object)
                    foreach (var v in vars.EnumerateObject()) env[v.Name] = v.Value.ToString();
                if (doc.RootElement.ValueKind == JsonValueKind.Object &&
                    doc.RootElement.TryGetProperty("hooks", out var hooks) &&
                    hooks.ValueKind == JsonValueKind.Object)
                {
                    foreach (var evt in hooks.EnumerateObject())
                    {
                        if (evt.Value.ValueKind != JsonValueKind.Array) continue;
                        foreach (var entry in evt.Value.EnumerateArray())
                        {
                            if (entry.ValueKind != JsonValueKind.Object ||
                                !entry.TryGetProperty("hooks", out var hs) ||
                                hs.ValueKind != JsonValueKind.Array) continue;
                            foreach (var h in hs.EnumerateArray())
                            {
                                if (h.ValueKind == JsonValueKind.Object &&
                                    h.TryGetProperty("command", out var cmd) &&
                                    cmd.ValueKind == JsonValueKind.String)
                                {
                                    foreach (Match m in HookRefRx.Matches(cmd.GetString() ?? ""))
                                        st.WiredHooks.Add(m.Groups[1].Value);
                                }
                            }
                        }
                    }
                }
            }
        }
        catch { /* fail-safe: sin cableado */ }

        // (3) Normas: instaladas por marcador de inyección, O presentes por contenido (escritas a
        //     mano). Ambas gobiernan de verdad → cuentan como activas (doc=realidad).
        try
        {
            string claudeMd = Path.Combine(claude, "CLAUDE.md");
            if (File.Exists(claudeMd))
            {
                string txt = File.ReadAllText(claudeMd, Encoding.UTF8);
                st.HasNorms = txt.Contains("BEGIN cortex")
                    || txt.Contains("Definición de \"LISTO\"")
                    || txt.Contains("reflejo de la realidad");
            }
        }
        catch { /* fail-safe: sin normas */ }

        // (4) Skills: subcarpetas de ~/.claude/skills con un SKILL.md
        try
        {
            string skillsDir = Path.Combine(claude, "skills");
            if (Directory.Exists(skillsDir))
                foreach (var d in Directory.EnumerateDirectories(skillsDir))
                    if (File.Exists(Path.Combine(d, "SKILL.md")))
                        st.Skills.Add(Path.GetFileName(d));
        }
        catch { /* fail-safe: sin skills */ }

        // (5) Versión instalada del brain: sello ~/.claude/.brain-version (lo estampa
        //     install-brain.sh copiando brain/VERSION). Formato NUEVO = 2 líneas: línea 1 = versión,
        //     línea 2 = fecha YYYY-MM-DD. Back-compat: si viene 1 sola línea (formato viejo) →
        //     versión = esa línea, fecha = null. Fail-safe: ausente/vacío → null (instalación previa
        //     al sello) y la UI simplemente no muestra versión.
        try
        {
            string verFile = Path.Combine(claude, ".brain-version");
            if (File.Exists(verFile))
            {
                var lines = File.ReadAllLines(verFile, Encoding.UTF8);
                if (lines.Length >= 1 && lines[0].Trim().Length > 0) st.Version = lines[0].Trim();
                if (lines.Length >= 2 && lines[1].Trim().Length > 0) st.VersionDate = lines[1].Trim();
            }
        }
        catch { /* fail-safe: sin versión */ }

        // (6) Catálogo, y los hooks cableados que no están en él
        st.Tiers = BrainCatalog.Load(claude, paquete, env);
        var known = st.Tiers.Where(t => t.Tipo == "hook").SelectMany(t => t.Items).Select(i => i.Name).ToHashSet();
        st.Extras = st.WiredHooks.Where(h => !known.Contains(h)).OrderBy(h => h).ToList();

        st.ScannedAt = DateTime.Now;
        return st;
    }

    // ── Presentación de cada estado (glifo + etiqueta). El color lo resuelve PopupForm. ──
    //
    // De cara al usuario el glifo COLAPSA a binario (espejo de `BrainStatus.symbol` en macOS):
    // ✓ verde = bien; ! rojo = falta algo (sin cablear y ausente se ven igual → "cúralo");
    // El matiz fino sigue en `Label`.

    /// Glifo binario de punto de estado. ✓ instalado · ! atención (sin cablear/ausente).
    public static string Glyph(BrainStatus s) => s switch
    {
        BrainStatus.Installed => "✓",
        BrainStatus.PresentNotWired => "!",
        BrainStatus.Absent => "!",
        _ => "!",
    };

    /// Texto de ayuda al expandir la pieza (espejo de `label` en Swift).
    public static string Label(BrainStatus s) => s switch
    {
        BrainStatus.Installed => "instalado + cableado en tu ~/.claude",
        BrainStatus.PresentNotWired => "el script existe pero NO está cableado en settings.json",
        BrainStatus.Absent => "no instalado en tu ~/.claude",
        _ => "",
    };
}
