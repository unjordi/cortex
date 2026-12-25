namespace Cortex;

/// Cuándo volver a consultar la cuota. Espeja tocaConsultar/cambioDeCuenta de QuotaModel.swift.
public static class Ritmo
{
    /// Cuándo se pidió volver a iniciar sesión con el botón del widget (null = no se ha pedido).
    public static DateTimeOffset? ReloginPedido { get; set; }

    /// El piso de 5.5 min corre desde el último INTENTO (fetched_at), no desde la última lectura buena: una
    /// lectura que falla conserva su updated_at, y contar desde ahí consultaba en cada tick mientras durara la
    /// falla. Recién pedido el re-login se reintenta cada 30 s durante 10 min.
    public static bool TocaConsultar(Snapshot? s, DateTimeOffset ahora)
    {
        if (Rel.Parse(s?.FetchedAt ?? s?.UpdatedAt) is not { } intento) return false;
        double edad = (ahora - intento).TotalSeconds;
        if (edad > 330) return true;
        if (s!.Stale == true) return ReloginPedido is { } r && edad > 30 && (ahora - r).TotalSeconds < 600;
        return edad > 60 && (Rel.IsPast(s.FiveHour?.ResetsAt) || Rel.IsPast(s.Weekly?.ResetsAt));
    }

    /// ¿La cuenta activa es otra que la del último intento? Con la lectura de la cuenta nueva fallando, los
    /// números siguen siendo de la anterior y no hay que insistir en cada tick.
    public static bool CambioDeCuenta(Snapshot? s, string? activa) =>
        !string.IsNullOrEmpty(activa) && activa != (s?.Auth?.AccountUuid ?? s?.AccountUuid);
}
