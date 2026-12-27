# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e6) MANIFEST bien formado: 3 campos · tier ∈ {global,retirado} · kind ∈ {hook,lib,script} =="
# El MANIFEST es la FUENTE ÚNICA; una línea mal formada (2 campos, tier/kind con typo) haría que las
# rutas que DERIVAN de él (install/sincronizar/drift-check) clasifiquen mal o salten un hook en silencio.
# EXCEPCIÓN a propósito: tier `retirado` (la LÁPIDA) SÍ tolera columnas EXTRA (fecha de retiro + motivo,
# ambas opcionales) — es el único tier con más de 3 campos por diseño (ver header del MANIFEST).
MF="$HOOKS/MANIFEST"
if [ ! -f "$MF" ]; then
  bad "e6: falta el MANIFEST ($MF)"
else
  mf_bad=0
  while read -r name tier kind extra; do
    [ -z "$name" ] && continue                       # línea en blanco
    case "$name" in \#*) continue;; esac             # comentario
    if [ -z "$kind" ]; then
      bad "e6: línea sin al menos 3 campos: '$name $tier $kind $extra'"; mf_bad=1; continue
    fi
    case "$tier" in
      global)
        if [ -n "$extra" ]; then bad "e6: línea sin EXACTAMENTE 3 campos: '$name $tier $kind $extra'"; mf_bad=1; continue; fi
        ;;
      retirado) : ;;   # tolera fecha+motivo en las columnas 4+ (la lápida)
      *) bad "e6: tier inválido '$tier' (entrada $name) — tras 'solo cerebro global' solo valen global/retirado" ; mf_bad=1; continue ;;
    esac
    case "$kind" in hook|lib|script) ;; *) bad "e6: kind inválido '$kind' (entrada $name)"; mf_bad=1;; esac
  done < "$MF"
  [ "$mf_bad" = 0 ] && ok "e6: toda línea del MANIFEST tiene tier ∈ {global,retirado} y kind ∈ {hook,lib,script} (retirado tolera columnas extra; los demás EXACTAMENTE 3 campos)"
fi
