namespace App.Tests.Base;

public abstract class ConPrecio { protected static Precio Precio() => new(new TasasDeArchivo()); }
