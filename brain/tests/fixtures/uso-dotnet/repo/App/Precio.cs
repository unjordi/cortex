namespace App;

public class Precio(ITasas tasas)
{
    public decimal ConIva(decimal neto) => neto * (100 + tasas.Iva()) / 100;
}
