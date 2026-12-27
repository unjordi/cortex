namespace Cortex;

/// <summary>
/// Estado del login según señales reales, con el mismo contrato que cortex-fetch: sin token → no_credentials;
/// 401/403 o refresh token vencido → expired; refresh por vencer (72 h) → expiring; si no, ok. Un fallo de red
/// (código null) NO se reporta como login expirado.
/// </summary>
public static class EstadoAuth
{
    public const int HorasPorVencer = 72;

    public static string De(bool hayToken, int? codigoHttp, long? refreshVenceMs, DateTimeOffset ahora)
    {
        if (!hayToken) return "no_credentials";
        if (codigoHttp is 401 or 403) return "expired";
        if (refreshVenceMs is not long ms) return "ok";
        long t = ahora.ToUnixTimeMilliseconds();
        if (ms <= t) return "expired";
        return ms <= t + HorasPorVencer * 3600_000L ? "expiring" : "ok";
    }

    public static string Motivo(string estado) => estado switch
    {
        "no_credentials" => "no hay cuenta logueada en el CLI de Claude",
        "expired" => "el login de Claude expiró — re-loguéate",
        _ => "no se pudo contactar el endpoint OAuth (red); mostrando la última lectura real",
    };
}
