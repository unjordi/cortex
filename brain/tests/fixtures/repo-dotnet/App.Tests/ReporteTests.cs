using System;
using Xunit;

namespace App.Tests;

#region reporte
[Collection("base")]
public class ReporteTests : IDisposable
{
    private readonly DateTime _hoy = new(2026, 1, 15);
    private static string Json(int n) => $"{{\"dias\": {n}, \"nota\": \"} [Fact] public void Falsa() {{\"}}";

    public ReporteTests() { _ = Json(1); }

    // [Fact] public void Comentada() { }
    [Fact]
    public void Filtra_por_año()
    {
        var c = '}'; /* el
           esperado
        */
        Assert.Equal(3, Json(_hoy.Day).Length > 0 ? 3 : c);
    }

    [Theory(DisplayName = "acepta }")]
    [InlineData("2026-01-31", 1)]
    [InlineData(@"C:\datos\", 2)]
    public async System.Threading.Tasks.Task Acepta_fechas(string f, int n = 1)
    {
        var crudo = """
            { "a": "}" }
            """;
        await System.Threading.Tasks.Task.Yield();
        Assert.NotNull(f + n + crudo);
    }

    [Fact] public void Repetida(int n) => Assert.True(n >= 0);
    [Fact] public void Repetida(string s) => Assert.NotNull(s);

    private void Auxiliar() { }
    public void Dispose() { }
}
#endregion
