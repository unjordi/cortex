ROOT="$SCRIPT_DIR/.."

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (vj) install.sh SIEMPRE deja contents/version.json en el paquete YA instalado =="
# Reproduce el bug REAL (evidencia: cachy, plasmoid en 0.2.352 sin version.json → el botón de
# auto-update nunca aparece): `kpackagetool6 -u` es un NO-OP si `KPlugin.Version` (metadata.json) no
# cambió -- y nada la bumpea en cada release (gotcha ya documentado en cortex.md#39, nunca antes
# probado). Un plasmoid instalado/actualizado alguna vez con un kpackagetool6 real que no recopia se
# queda SIN version.json PARA SIEMPRE: install.sh lo escribe en el árbol FUENTE y lo borra ahí mismo
# tras "empaquetar" (es temporal, no se versiona) -- si kpackagetool6 no lo copió al DESTINO, no
# queda en ningún lado. Este probe stubea kpackagetool6 como ese NO-OP (registra la llamada, no toca
# el destino) y comprueba que el instalador, aun así, garantiza version.json en el paquete instalado.
# install.sh usa `install -D` (GNU); el BSD install de macOS no lo soporta y el instalador tronaría antes
# del paso de version.json. Resuelve un dir con un `install` que acepte -D para el PATH del probe: ninguno
# si el del sistema ya sirve (Linux/CI), o un shim a `ginstall` (homebrew-coreutils). Sin ninguno → SKIP
# (el gate real corre en CI/Linux, donde /usr/bin/install es GNU); nunca un FAIL por falta de herramienta.
VJ_GNU_DIR="__none__"; _vjp="$(mktemp -d "${TMPDIR:-/tmp}/brain-vjp.XXXXXX")"
if install -D -m 0644 /dev/null "$_vjp/sys/x" 2>/dev/null; then VJ_GNU_DIR=""
elif command -v ginstall >/dev/null 2>&1; then
  mkdir -p "$_vjp/bin"; ln -sf "$(command -v ginstall)" "$_vjp/bin/install"; VJ_GNU_DIR="$_vjp/bin"
fi
if [ "$VJ_GNU_DIR" = "__none__" ]; then
  echo "  SKIP vj: sin 'install -D' (GNU coreutils); el gate real corre en CI/Linux"; rm -rf "$_vjp"
else
  VJROOT="$(mktemp -d "${TMPDIR:-/tmp}/brain-vj.XXXXXX")"
  VJHOME="$VJROOT/home"; VJSTUBS="$VJROOT/stubs"; mkdir -p "$VJHOME" "$VJSTUBS"
  VJPLASMOID_ID="$(grep -m1 '^PLASMOID_ID=' "$ROOT/install.sh" | sed -E 's/^PLASMOID_ID="([^"]+)".*/\1/')"
  VJCALLS="$VJROOT/kpt-calls.log"; : > "$VJCALLS"

  # Pre-siembra un install "viejo" (como el de cachy): el paquete YA vive en destino, con TODO el
  # contenido actual EXCEPTO version.json -- justo lo que deja un kpackagetool6 -u que nunca copió
  # ese archivo a esa máquina.
  VJDEST="$VJHOME/.local/share/plasma/plasmoids/$VJPLASMOID_ID/contents"
  mkdir -p "$VJDEST"
  cp -R "$ROOT/src/plasmoid/contents/." "$VJDEST/"
  rm -f "$VJDEST/version.json"

  # Stub de kpackagetool6: `-l` responde "ya está instalado" (fuerza la rama `-u`); CUALQUIER llamada
  # solo se registra y sale 0, SIN tocar el destino -- exactamente lo que hace el kpackagetool6 REAL
  # cuando KPlugin.Version no cambió. Si install.sh depende de que kpackagetool6 haga la copia, este
  # probe lo demuestra sin Plasma/red real (mismo patrón que src/term-broker/probe-instalador.sh).
  cat > "$VJSTUBS/kpackagetool6" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$VJCALLS"
case " \$* " in *" -l "*) echo "$VJPLASMOID_ID" ;; esac
exit 0
EOF
  for s in systemctl ccusage npm kquitapp6 kstart plasmashell claude; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$VJSTUBS/$s"
  done
  chmod +x "$VJSTUBS"/*

  ( export HOME="$VJHOME"; export PATH="$VJSTUBS${VJ_GNU_DIR:+:$VJ_GNU_DIR}:/usr/bin:/bin"
    cd "$ROOT" && bash ./install.sh --no-brain --no-claude-code --no-reload-shell ) \
    > "$VJROOT/out.txt" 2>&1
  VJ_RC=$?

  if [ "$VJ_RC" -eq 0 ] && grep -q -- ' -u ' "$VJCALLS" && jq -e '(.sha|length > 0) and (.date|length > 0)' "$VJDEST/version.json" >/dev/null 2>&1; then
    ok "vj: actualizar un plasmoid cuyo kpackagetool6 -u no copia nada deja igual su version.json"
  else
    bad "vj: version.json SIGUE ausente del paquete instalado tras -u (rc=$VJ_RC, $(tail -1 "$VJROOT/out.txt")) -- sin él no hay auto-update"
  fi
  rm -rf "$VJROOT" "$_vjp"
fi
