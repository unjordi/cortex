namespace Cortex;

/// Lo que la persona configuró en el widget cuando tenía otro nombre y sigue valiendo. Gemelo de brain/lib/heredar-config.sh.
public static class ConfigHeredada
{
    // La carpeta de Windows guarda también cachés: de ella solo se hereda lo que no se puede volver a calcular.
    private static readonly string[] Archivos = ["machine-id", "sync-dir", "account"];

    /// Copia a la carpeta nueva lo que ahí falte. Entre las anteriores manda la primera. false = algo no se pudo copiar.
    public static bool Heredar(string nueva, params string[] anteriores)
    {
        bool todo = true;
        foreach (string vieja in anteriores)
            foreach (string n in Archivos)
            {
                string de = Path.Combine(vieja, n), a = Path.Combine(nueva, n);
                if (!File.Exists(de) || File.Exists(a)) continue;
                try { Directory.CreateDirectory(nueva); File.Copy(de, a); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { todo = false; }
            }
        return todo;
    }

    /// La carpeta compartida dentro del Drive: la que ya existe, aunque lleve un nombre anterior del widget.
    public static string CarpetaCompartida(string drive)
    {
        string[] nombres = ["cortex-sync", "claude-brain-sync", "claude-quota-sync"];
        return Path.Combine(drive, nombres.FirstOrDefault(n => Directory.Exists(Path.Combine(drive, n))) ?? nombres[0]);
    }
}
