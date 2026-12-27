# install-brain

**Sinopsis:** `bash brain/install-brain.sh [--limpiar-repo [<ruta>] [--apply] | --help]`

## Qué hace
Instala el cerebro global de cortex en `~/.claude`: hooks y skills (los de `brain/hooks/MANIFEST` y `brain/skills/MANIFEST`), su cableado en `settings.json`, el dashboard y los archivos base de la memoria global, y las normas en `~/.claude/CLAUDE.md`. Correrlo otra vez es seguro.

## Opciones
| opción | qué hace |
|---|---|
| *(ninguna)* | instala o actualiza |
| `--limpiar-repo [<ruta>]` | dice qué copias del cerebro quitaría del `.claude/` de un repo (por default, el actual) |
| `--limpiar-repo [<ruta>] --apply` | las quita y deja un respaldo en la carpeta temporal |
| `-h`, `--help` | la ayuda, sin tocar nada |

Una opción desconocida sale con 2 sin instalar.

## Permisos de esta máquina
Si existe `~/.claude/permisos-locales.json`, sus permisos se suman a `settings.json` en cada instalación o actualización. Lo escribe quien usa la máquina y no viaja por git. Sin él no se toca ningún permiso.

```json
{
  "permissions": { "allow": ["Bash(ssh *mi-servidor *)"] },
  "autoMode": {
    "environment": ["mi-servidor es mi máquina de desarrollo, no producción"],
    "allow": ["Reiniciar servicios en mi-servidor es rutina"]
  }
}
```

- Las reglas sueltas que ya cubre una del archivo (`Bash(ssh -n mi-servidor *)`) se quitan; las demás se quedan.
- Lo que borras del archivo se quita de `settings.json` en la siguiente instalación. Lo que te diste aparte, no.
- En `autoMode`, tus textos se suman a los de fábrica (`"$defaults"`).
- Quien ya escribe sus permisos con otra herramienta no necesita este archivo.

## Notas
- Requiere `jq`: sin él copia los archivos pero no puede cablear `settings.json`, y lo avisa.
- No toca el repo actual, salvo con `--limpiar-repo --apply`.
- En Windows corre con Git Bash; `brain/install-brain.ps1` lo encuentra y le delega.
