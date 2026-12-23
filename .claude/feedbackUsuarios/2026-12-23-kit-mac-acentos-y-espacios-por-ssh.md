# Por SSH, el kit de la Mac pierde espacios y acentos al teclear y al copiar

De: axon-master · 2026-12-23 · skill `control-gui-remota-por-ssh` · sigue a #527

**Qué pasa** (macOS 26.7.3, teclado Latin American, por SSH desde otra máquina): al teclear "año y mañana{ENTER}segunda línea" en TextEdit llega "añoymañana / segundalanea", y al leer el portapapeles los acentos salen rotos.

**Causas:**
- Una sesión de ssh trae `PATH=/usr/bin:/bin:/usr/sbin:/sbin`: no encuentra `cliclick` (vive en /opt/homebrew/bin), así que no hace el clic y teclea con `osascript`, que tira los espacios.
- Tampoco trae UTF-8 (`LANG` vacío): `pbpaste` y `pbcopy` rompen los acentos.
- Con `cliclick` ya vuelven los espacios y la ñ, pero se salta las vocales acentuadas, que en ese teclado piden tecla muerta.

**Arreglo:** `lib-mac-ssh-env.sh` completa el PATH y pone `LC_CTYPE=UTF-8`; `mac-ssh-send-keys.sh` manda el texto con algo fuera de ASCII como eventos que llevan la letra (JXA, sin instalar nada).

**Medido:** recorrido completo en la Mac real, 6 de 6: abre TextEdit, teclea con acentos y dos líneas, guarda, captura, copia y cierra. Esa corrida llevaba el PATH y UTF-8 desde axon; ya en la lib se comprobó solo el portapapeles.

**Parche** sobre develop con #527; axon ya lo trae en su copia del kit, y su prueba de igualdad queda en rojo hasta que entre aquí:

```diff
diff -ru a/brain/skills/control-gui-remota-por-ssh/mac/lib-mac-ssh-env.sh b/brain/skills/control-gui-remota-por-ssh/mac/lib-mac-ssh-env.sh
--- a/brain/skills/control-gui-remota-por-ssh/mac/lib-mac-ssh-env.sh	2026-12-23 10:10:40.764842175 -0600
+++ b/brain/skills/control-gui-remota-por-ssh/mac/lib-mac-ssh-env.sh	2026-12-23 10:10:40.764891266 -0600
@@ -26,6 +26,9 @@
 # (no existen en macOS) -- el equivalente es simplemente "logueado en consola o no" + el permiso TCC
 # (ver GOTCHA de Accesibilidad/Grabacion de pantalla en mac-ssh-screenshot.sh).
 
+# Una sesion de ssh no trae Homebrew en el PATH (ahi vive cliclick) ni UTF-8: el texto perderia espacios y acentos.
+export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" LC_CTYPE=UTF-8
+
 mac_console_user() {
     stat -f%Su /dev/console 2>/dev/null
 }
diff -ru a/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh b/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh
--- a/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh	2026-12-23 10:10:40.765613134 -0600
+++ b/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh	2026-12-23 10:10:40.765640185 -0600
@@ -72,9 +72,30 @@
     echo "${out%, }"
 }
 
+# Texto con algo fuera de ASCII: cliclick busca cada letra en la distribucion del teclado y se salta las que piden
+# tecla muerta (las vocales acentuadas). El evento lleva la letra misma, sin pasar por la distribucion.
+send_unicode() {
+    mac_dispatch osascript -l JavaScript - "$1" <<'JXA'
+ObjC.import('AppKit'); ObjC.import('CoreGraphics');
+ObjC.bindFunction('CGEventKeyboardSetUnicodeString', ['void', ['void *', 'unsigned long', 'void *']]);
+function run(argv) {
+  for (const c of argv[0]) {
+    const d = $.NSString.alloc.initWithUTF8String(c).dataUsingEncoding($.NSUTF16LittleEndianStringEncoding);
+    for (const abajo of [true, false]) {
+      const e = $.CGEventCreateKeyboardEvent($(), 0, abajo);
+      $.CGEventSetFlags(e, 0);
+      $.CGEventKeyboardSetUnicodeString(e, d.length / 2, d.bytes);
+      $.CGEventPost(0, e);
+    }
+    delay(0.01);
+  }
+}
+JXA
+}
 send_literal() {
     local text="$1"
     [ -z "$text" ] && return
+    if printf '%s' "$text" | LC_ALL=C grep -q '[^ -~]'; then send_unicode "$text"; return; fi
     # cliclick t: PRIMERO: en macOS 26 `System Events keystroke "con espacios"` DESCARTA los espacios
     # (verificado, aislado: "a b c" -> "abc"). cliclick los teclea bien. Solo si no hay
     # cliclick se cae al keystroke de osascript (que sirve para texto sin espacios).
```
