using System.IO.Compression;

namespace Cortex;

/// Lo que el exe lleva adentro (Paquete.targets): el cerebro, los ayudantes de node, jq, el desinstalador y la
/// versión. Se desempaca junto al exe; el botón 🩹 y los hooks usan esa copia, sin ningún clon.
public static class Paquete
{
    private const string Recurso = "cortex-paquete.zip";
    private const string Marca = "paquete.json";   // la versión desempacada; se escribe al final, cuando ya está todo

    /// null en un build de desarrollo, que sale sin paquete.
    public static Stream? Abrir() => typeof(Paquete).Assembly.GetManifestResourceStream(Recurso);

    public static string Version(Stream zip)
    {
        using var z = new ZipArchive(zip, ZipArchiveMode.Read, leaveOpen: true);
        using var r = new StreamReader(z.GetEntry("version.json")!.Open());
        string v = r.ReadToEnd().Trim(); zip.Position = 0; return v;
    }

    /// ¿Lo desempacado en `dir` es lo que trae este exe? No basta mirar version.json: el actualizador de los
    /// widgets anteriores ya lo escribía con la versión nueva sin haber cambiado el cerebro.
    public static bool AlDia(string dir, Stream zip)
    {
        string marca = Path.Combine(dir, Marca);
        return Directory.Exists(Path.Combine(dir, "brain")) && File.Exists(marca) && File.ReadAllText(marca).Trim() == Version(zip);
    }

    /// Cada carpeta del paquete REEMPLAZA a la instalada: copiar encima dejaría vivas las piezas ya retiradas.
    public static void Desempacar(Stream zip, string dir)
    {
        string nuevo = Path.Combine(dir, ".paquete-nuevo"), version = Version(zip);
        if (Directory.Exists(nuevo)) Directory.Delete(nuevo, true);
        using (var z = new ZipArchive(zip, ZipArchiveMode.Read, leaveOpen: true)) z.ExtractToDirectory(nuevo);
        File.Delete(Path.Combine(dir, Marca));
        foreach (string d in Directory.GetDirectories(nuevo))
        {
            string destino = Path.Combine(dir, Path.GetFileName(d));
            if (Directory.Exists(destino)) Directory.Delete(destino, true);
            Directory.Move(d, destino);
        }
        foreach (string f in Directory.GetFiles(nuevo)) File.Move(f, Path.Combine(dir, Path.GetFileName(f)), true);
        Directory.Delete(nuevo, true);
        File.WriteAllText(Path.Combine(dir, Marca), version);
    }
}
