# mac-ssh-send-keys.sh pierde el texto desde el primer `{`

De: axon-master · 2026-12-23 · skill `control-gui-remota-por-ssh`

**Qué pasa:** en macOS, `-Keys "año{ENTER}dos#s"` teclea solo "año" y termina con "OK" y código 0. Falla con cualquier token entre llaves (`{ENTER}`, `{TAB}`, `#{c}`).

**Causa:** la línea 119 usa `expr index`, que es de GNU. El `expr` de macOS responde "syntax error", `close` queda vacío y `$((close-2))` aborta el ciclo. El gemelo de Linux usa lo mismo y ahí sí existe.

**Medido** en la Mac (macOS 26.7.3, bash 3.2) con `mac_dispatch` sustituido por un eco, sin teclear nada: con el parche salen "año", la tecla 36, "dos" y Cmd+S; `#{c}` da Cmd+C; una `{` sin cerrar se teclea literal.

**Parche** (probado; axon ya lo trae en su copia del kit, y su prueba `c/116-kit-gui-igual-a-su-fuente` queda en rojo hasta que entre aquí):

```diff
diff --git a/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh b/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh
index 8a635ba7..8513f21e 100755
--- a/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh
+++ b/brain/skills/control-gui-remota-por-ssh/mac/mac-ssh-send-keys.sh
@@ -116,7 +116,9 @@ while [ $i -lt $len ]; do
         '#') flush_buf; mods="${mods}cmd "; i=$((i+1)) ;;
         '{')
             flush_buf
-            close=$(expr index "${Keys:$i}" '}')
+            # `expr index` es de GNU: el expr de macOS no lo tiene.
+            resto="${Keys:$i}"; antes="${resto%%\}*}"
+            if [ "$antes" = "$resto" ]; then close=0; else close=$(( ${#antes} + 1 )); fi
             if [ "$close" -eq 0 ]; then
                 buf="${buf}${c}"; i=$((i+1))
             else
```
