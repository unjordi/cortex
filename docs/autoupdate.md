# Autoupdate del widget

Cómo se actualiza el widget cuando nosotros subimos una versión y los demás la reciben.

## Mac y Linux — git + instalador

El widget embebe un `version.json` (SHA + fecha del commit con que se buildeó, ruta del clon,
rama) junto al binario. Al abrir la pestaña **Cerebro**, el widget consulta `commits/main` de
`github.com/unjordi/cortex` (throttle ~15 min, timeout ~6 s, **fail-open**: sin red / sin
`version.json` / sin clon → no molesta). Si `main` avanzó, dibuja el banner **⬆ Actualizar**.

Al aceptar, un script suelto hace `git fetch` + `git checkout -B main origin/main` (fuerza-alinea el clon, como `bootstrap.sh`; un `merge --ff-only` fallaba para siempre con el clon en otra rama) y —**solo si tuvo
éxito**— re-corre el instalador (`install.sh`), que reconstruye y relanza. Como el
proceso corre desprendido, sobrevive a que el instalador cierre la app.

> El instalador que re-corre el botón es el **completo** (**cerebro + widget**): un clic deja la máquina al día. El botón
> **"🩹 Curar cerebro global"** es el self-heal sin red: re-cablea el cerebro empaquetado en la app.

- macOS (`Updater.swift`), Linux/KDE (`main.qml` → `comandoActualizar`).
- Linux/GNOME (`src/gnome-extension/lib/cerebro.js`): mismo chequeo y mismo comando, pero re-corre
  `install.sh --gnome --no-reload-shell`; GNOME no recarga extensiones en caliente, así que la versión
  nueva carga al cerrar sesión y volver a entrar (el banner lo dice).
- **Requisito:** el **clon de git** en `~/.cortex`. En macOS se baja la app precompilada (Swift solo si falla).

## Windows — un exe que trae todo y se instala solo

- **El release** `windows-latest` lleva un solo asset, `Cortex.exe` (self-contained, sin runtime ni SDK). Adentro viaja el
  paquete: `brain/`, `bin/` (con un `jq` que Git Bash puede ejecutar), `uninstall.ps1` y `version.json`. Lo arma
  `windows/src/Cortex/Paquete.targets` al compilar en Release. Lo publica `release-windows.yml` en cada push a `main`, o a
  mano `windows/publicar-release.sh`. El `build-sha:` va en el cuerpo del release.
- **Detección:** el widget compara el `sha` de su `version.json` con el `build-sha` del release. El banner aparece cuando el
  exe ya está publicado.
- **Actualizar** (`GuionActualizar.cs`): baja el exe a `%TEMP%`, comprueba el tamaño, cierra este widget, cambia el exe y lo
  abre. Ante cualquier falla de la descarga no toca nada.
- **Al abrir** (`Instalador.cs` + `Paquete.cs`): si lo desempacado no es lo que trae el exe, reemplaza `brain/` y `bin/` y
  corre `install-brain.ps1` en segundo plano. Por eso también se pone al día un widget anterior a este diseño: su
  actualizador ya sabía cambiar el exe.
- **Sin clon.** `CLAUDE_BRAIN_DIR` apunta a la carpeta de la app; si apuntaba a un clon de un instalador anterior
  (`cortex-repo`, `claude-brain-repo`), se cambia. Ese clon no se borra.
- **Pruebas:** `windows/pruebas/logica` (paquete y guion de actualización, en cualquier sistema) y
  `windows/pruebas/recorrido.ps1` (en un Windows real: instalar, un hook, `jq` que bash no ejecuta, venir de un widget
  anterior y desinstalar, con un perfil falso). Correrlo antes de publicar un release que toque el instalador.
