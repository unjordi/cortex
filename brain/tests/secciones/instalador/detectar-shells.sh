# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (ds) detectar-shells.sh: filtrado por SOMBRA (no lista fija), escape, artefacto, fail-safe =="
# La lib es sourceable → se prueba con fixtures deterministas (dump inyectado + verificador-de-sombra
# FALSO), sin depender del PATH ni de un tty. Cubre: alias que sombrea un binario SE detecta; alias que
# NO sombrea se ignora (hueco 'lista fija'); fish space-format; escape `command <cmd>` y NUNCA `/bin/`;
# fail-safe con dump vacío; y el upsert de bloques posix/powershell que coexisten sin pisarse.
DSLIB="$SCRIPT_DIR/lib/detectar-shells.sh"
if [ -f "$DSLIB" ]; then
  # verificador de sombra FALSO: sólo ls/grep/cat/curl "son binarios reales"
  # OJO bash-3.2 (macOS): un `)` de un patrón `case` DENTRO de `$(...)` rompe el matcher de paréntesis
  # ingenuo del parser viejo → el verificador fixture usa grep (sin paréntesis), no `case`.
  ds_out="$(
    . "$DSLIB"
    fake_shadow() { printf ' %s ' ' ls grep cat curl ' | grep -q " $1 "; }
    dump="$(printf '%s\n' "alias ll='ls -la'" "grep='grep --color'" "gs='git status'" "ls='ls -G'")"
    echo "POSIX_BITE_START"
    ds_biting posix fake_shadow "$dump"
    echo "POSIX_BITE_END"
    fdump="$(printf '%s\n' "alias ll ls -la" "alias cat bat" "alias gs git status")"
    echo "FISH_BITE_START"
    ds_biting fish fake_shadow "$fdump"
    echo "FISH_BITE_END"
    echo "EMPTY_START"
    ds_biting posix fake_shadow ""
    echo "EMPTY_END"
  )"
  # posix: ls y grep muerden (sombrean); ll y gs NO (no hay binario homónimo en el fixture)
  posix_bite="$(printf '%s\n' "$ds_out" | sed -n '/POSIX_BITE_START/,/POSIX_BITE_END/p')"
  printf '%s' "$posix_bite" | grep -q '^ls	' && printf '%s' "$posix_bite" | grep -q '^grep	' \
    && ok "ds: alias que SOMBREA un binario real se detecta (ls, grep)" \
    || bad "ds: no detectó el alias que sombrea un binario (ls/grep)"
  printf '%s' "$posix_bite" | grep -q '^gs	' \
    && bad "ds: alias que NO sombrea (gs) se coló (hueco 'lista fija' reabierto)" \
    || ok "ds: alias que NO sombrea un binario se IGNORA (gs, ll) — filtrado por sombra, no lista fija"
  # fish: sólo cat muerde (space-format parseado)
  fish_bite="$(printf '%s\n' "$ds_out" | sed -n '/FISH_BITE_START/,/FISH_BITE_END/p')"
  printf '%s' "$fish_bite" | grep -q '^cat	bat' \
    && ok "ds: fish space-format 'alias cat bat' parseado y filtrado (cat muerde)" \
    || bad "ds: no parseó/filtró el formato fish (esperaba cat→bat)"
  printf '%s' "$fish_bite" | grep -q '^gs	' \
    && bad "ds: fish alias que no sombrea (gs) se coló" \
    || ok "ds: fish alias que no sombrea se ignora"
  # fail-safe: dump vacío ⇒ 0 líneas entre los marcadores
  empty_bite="$(printf '%s\n' "$ds_out" | sed -n '/EMPTY_START/,/EMPTY_END/p' | sed '1d;$d')"
  [ -z "$(printf '%s' "$empty_bite" | tr -d '[:space:]')" ] \
    && ok "ds: fail-safe — dump vacío (shell sin rc/tty) ⇒ 0 aliases (no truena)" \
    || bad "ds: dump vacío produjo salida (esperaba nada); got: $empty_bite"
  # artefacto: header + upsert de posix y powershell coexisten sin pisarse, idempotente
  DSART="$(mktemp)"
  (
    . "$DSLIB"
    ds_ensure_artifact_header "$DSART"
    printf 'posix A\nposix B\n' | ds_upsert_block "$DSART" posix
    printf 'PS uno\n' | ds_upsert_block "$DSART" powershell
    printf 'posix A2\n' | ds_upsert_block "$DSART" posix   # re-upsert posix
    ds_ensure_artifact_header "$DSART"                       # header idempotente
  )
  npos="$(grep -c 'shells:posix:INICIO' "$DSART" 2>/dev/null || echo 0)"
  nps="$(grep -c 'shells:powershell:INICIO' "$DSART" 2>/dev/null || echo 0)"
  nhdr="$(grep -c 'GENERADO por install-brain' "$DSART" 2>/dev/null || echo 0)"
  { [ "$npos" = 1 ] && [ "$nps" = 1 ] && [ "$nhdr" = 1 ]; } \
    && ok "ds: artefacto — header(1) + bloque posix(1) + powershell(1) coexisten, upsert idempotente" \
    || bad "ds: artefacto con conteos inesperados (header=$nhdr posix=$npos ps=$nps; esperaba 1/1/1)"
  grep -q '^posix A2$' "$DSART" && ! grep -q '^posix B$' "$DSART" \
    && ok "ds: re-upsert REEMPLAZA el interior del bloque posix (no acumula)" \
    || bad "ds: el re-upsert no reemplazó el bloque posix"
  grep -q '^PS uno$' "$DSART" \
    && ok "ds: el re-upsert de posix PRESERVA el bloque powershell (no se pisan)" \
    || bad "ds: el bloque powershell se perdió al re-escribir posix"
  rm -f "$DSART"
else
  bad "ds: no encuentro la lib $DSLIB"
fi
