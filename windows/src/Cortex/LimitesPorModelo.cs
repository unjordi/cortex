using System.Globalization;
using System.Text.Json;

namespace Cortex;

/// <summary>
/// Límites semanales por modelo (weekly.by_model) a partir de `limits[]` del endpoint /usage: mismo contrato
/// que cortex-fetch de Linux y macOS (entradas `weekly_scoped`). Un campo ausente o de otro tipo degrada ese
/// campo a null; una entrada sin modelo se omite porque la UI no tendría cómo nombrarla.
/// </summary>
public static class LimitesPorModelo
{
    public static List<ByModelEntry> Desde(JsonElement limits)
    {
        var res = new List<ByModelEntry>();
        if (limits.ValueKind != JsonValueKind.Array) return res;
        foreach (var l in limits.EnumerateArray())
        {
            if (Texto(l, "kind") != "weekly_scoped") continue;
            string? modelo = Texto(Hijo(Hijo(l, "scope"), "model"), "display_name");
            if (string.IsNullOrEmpty(modelo)) continue;
            res.Add(new ByModelEntry
            {
                Model = modelo,
                Percent = Numero(l, "percent"),
                ResetsAt = Rel.Parse(Texto(l, "resets_at"))?.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture),
                Severity = Texto(l, "severity"),
            });
        }
        return res;
    }

    private static JsonElement Hijo(JsonElement e, string k) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(k, out var v) ? v : default;

    private static string? Texto(JsonElement e, string k)
    {
        var v = Hijo(e, k);
        return v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    }

    private static double? Numero(JsonElement e, string k)
    {
        var v = Hijo(e, k);
        if (v.ValueKind == JsonValueKind.Number) return v.GetDouble();
        return v.ValueKind == JsonValueKind.String &&
               double.TryParse(v.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null;
    }
}
