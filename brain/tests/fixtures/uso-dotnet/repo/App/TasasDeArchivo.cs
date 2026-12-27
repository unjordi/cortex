using System.IO;
using System.Text.Json;

namespace App;

public class TasasDeArchivo : ITasas
{
    public int Iva() => JsonDocument.Parse(File.ReadAllText(Path.Combine(System.AppContext.BaseDirectory, "tasas.json"))).RootElement.GetProperty("iva").GetInt32();
}
