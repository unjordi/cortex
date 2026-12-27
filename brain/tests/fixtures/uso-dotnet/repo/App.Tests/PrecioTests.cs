using Xunit;

namespace App.Tests;

public class PrecioTests : Base.ConPrecio
{
    [Fact] public void Suma_el_iva() => Assert.Equal(116m, Precio().ConIva(100m));
}
