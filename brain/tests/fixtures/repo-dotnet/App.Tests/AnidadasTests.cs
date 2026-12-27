using Xunit;

namespace App.Tests.Pantallas
{
    public class ListaTests
    {
        public class Vacia
        {
            [SkippableFact]
            public void Avisa() { }
        }

        public record Caso(int A);

        [Xunit.FactAttribute]
        public void Pinta() { }

        [FactoresDeRiesgo]
        public void No_es_prueba() { }
    }
}
