using System.IO.Enumeration;

namespace Cortex;

/// <summary>
/// Los .jsonl de un proyecto, con sus subcarpetas. No entra a carpetas ENLAZADAS (un `memory` puede apuntar a una
/// unidad de red caída) y salta las que el sistema niega: ninguna de ellas puede tumbar la lectura completa.
/// </summary>
internal static class Transcripts
{
    public static IEnumerable<string> De(string proyecto) =>
        new FileSystemEnumerable<string>(proyecto, (ref FileSystemEntry e) => e.ToFullPath(),
            new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, AttributesToSkip = 0 })
        {
            ShouldIncludePredicate = (ref FileSystemEntry e) => !e.IsDirectory && e.FileName.EndsWith(".jsonl", StringComparison.OrdinalIgnoreCase),
            ShouldRecursePredicate = (ref FileSystemEntry e) => (e.Attributes & FileAttributes.ReparsePoint) == 0,
        };
}
