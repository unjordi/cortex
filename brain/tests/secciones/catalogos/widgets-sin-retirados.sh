ROOT="$SCRIPT_DIR/.."

# ─────────────────────────────────────────────────────────────────────────────
echo "== (e3c) el roster de CADA widget no muestra ningún RETIRADO del MANIFEST (fantasma) =="
# Un widget que hardcodeara su roster sacaría skills RETIRADOS como rojo "incompleto (N)" (bug user-facing).
# e3/e3b ya exigen que cada VIVO tenga tile y se clasifique por la
# fuente viva; ESTE cierra la dirección inversa que faltaba: NINGÚN nombre RETIRADO del MANIFEST puede
# aparecer en el roster del widget (ni como tile ni en el clasificador) → estructuralmente no puede salir
# como fantasma. Un retirado se detecta por su nombre ENTRECOMILLADO exacto ("$r") → NO matchea una mención
# en prosa dentro de un detalle (p. ej. "…consolida a los antiguos merge-squash-guard…" no lleva comillas
# propias alrededor del nombre). PRUEBA: va ROJO contra el código viejo (con los 5 skills fantasma) y VERDE
# tras el fix (roster == VIVOS del MANIFEST).
SKMF="$SCRIPT_DIR/skills/MANIFEST"; MFHK="$SCRIPT_DIR/hooks/MANIFEST"
if [ ! -f "$SKMF" ] || [ ! -f "$MFHK" ]; then
  bad "parity-roster: falta el SKILLS-MANIFEST o el HOOKS-MANIFEST"
else
  # RETIRADOS que el widget NUNCA debe mostrar: skills tier=retirado ∪ hooks tier=retirado (superset
  # inofensivo: incluye scripts/libs retirados, que el widget no lista jamás → no dan falso positivo).
  sk_ret=$( awk '$1!~/^#/ && $2=="retirado"{print $1}' "$SKMF" | sort -u)
  hk_ret=$( awk '$1!~/^#/ && $2=="retirado"{print $1}' "$MFHK" | sort -u)
  ret_all=$( printf '%s\n%s\n' "$sk_ret"  "$hk_ret"  | grep -v '^$' | sort -u)
  parity_roster() {  # label  file1  file2
    pghost=0
    for r in $ret_all; do
      grep -qhF "\"$r\"" "$2" "$3" 2>/dev/null && { bad "parity-roster[$1]: el RETIRADO '$r' aparece en el roster del widget (fantasma: saldría rojo/incompleto)"; pghost=1; }
    done
    [ "$pghost" = 0 ] && ok "parity-roster[$1]: NINGÚN skill/hook RETIRADO del MANIFEST aparece en el roster (sin fantasmas)"
  }
  parity_roster mac "$ROOT/macos/Sources/Cortex/PopoverView.swift" "$ROOT/macos/Sources/Cortex/BrainInspector.swift"
  parity_roster win "$ROOT/windows/src/Cortex/PopupForm.cs"        "$ROOT/windows/src/Cortex/BrainInspector.cs"
  parity_roster qml "$ROOT/src/plasmoid/contents/ui/main.qml"      /dev/null
fi
