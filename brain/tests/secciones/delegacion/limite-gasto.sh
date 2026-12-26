# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b1b) limite-gasto: FRENA solo con la AND (ventana agotada Y overage sin holgura) =="
write_state_lg() { cat > "$CACHE/state.json" <<EOF
{ "five_hour":{"percent":$1}, "extra_usage":{"utilization":$2,"enabled":$3} }
EOF
}
run_limite() { HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache" bash "$HOOKS/limite-gasto.sh" <<<"$1"; }
is_deny()    { printf '%s' "$1" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; }
TP="$(payload WL general-purpose '')"
write_state_lg 10  100 true;  is_silent "$(run_limite "$TP")" && ok "lg: ventana fresca + overage topado → NO frena (plan cubre)"      || bad "lg: frenó con ventana fresca"
write_state_lg 100 50  true;  is_silent "$(run_limite "$TP")" && ok "lg: ventana agotada + overage con saldo → NO frena (gate pregunta)" || bad "lg: frenó teniendo saldo de overage"
write_state_lg 100 100 true;  is_deny   "$(run_limite "$TP")" && ok "lg: ventana agotada + overage topado → FRENA (sin capacidad)"      || bad "lg: NO frenó con ambos agotados"
write_state_lg 100 0   false; is_deny   "$(run_limite "$TP")" && ok "lg: ventana agotada + overage deshabilitado → FRENA"               || bad "lg: NO frenó sin overage y sin ventana"
write_state 19   # restablece el state.json de ventana para lo que siga

# --- Frescura: cuenta updated_at (cuándo se leyó), no el mtime: el daemon reescribe el archivo aunque conserve una
# lectura vieja. ---
LG_OLD="$(date -u -v-40M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '40 min ago' +%Y-%m-%dT%H:%M:%SZ)"
LG_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
LG_RECENT="$(date -u -v-2M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '2 min ago' +%Y-%m-%dT%H:%M:%SZ)"
write_state_raw() { mkdir -p "$FAKEHOME/.cache/cortex"; printf '%s' "$1" > "$FAKEHOME/.cache/cortex/state.json"; }
# preservado VIEJO (mtime fresco, updated_at 40min, agotado total) → NO frena (updated_at manda sobre mtime)
write_state_raw "{\"updated_at\":\"$LG_OLD\",\"stale\":true,\"five_hour\":{\"percent\":100},\"extra_usage\":{\"enabled\":false}}"
is_silent "$(run_limite "$TP")" && ok "lg: preservado VIEJO (updated_at 40min, mtime fresco) → NO frena " || bad "lg: frenó con lectura preservada vieja (mtime engañó)"
# preservado RECIENTE (updated_at 2min, agotado total) → SÍ frena (una lectura real reciente aún vale; no sobre-fail-open por el flag stale)
write_state_raw "{\"updated_at\":\"$LG_RECENT\",\"stale\":true,\"five_hour\":{\"percent\":100},\"extra_usage\":{\"enabled\":false}}"
is_deny "$(run_limite "$TP")" && ok "lg: preservado RECIENTE (updated_at 2min, agotado) → FRENA (no sobre-fail-open por stale)" || bad "lg: NO frenó con lectura reciente agotada"
# no-data (five_hour null) → NO frena (no se puede medir)
write_state_raw "{\"updated_at\":\"$LG_NOW\",\"stale\":true,\"basis\":null,\"status\":\"error\",\"five_hour\":null,\"weekly\":null}"
is_silent "$(run_limite "$TP")" && ok "lg: no-data (five_hour null) → NO frena" || bad "lg: frenó con no-data"
# linea_cuota marca el motivo de auth cuando la lectura es preservada
LC_OUT="$( export XDG_CACHE_HOME="$FAKEHOME/.cache" HOME="$FAKEHOME"; write_state_raw "{\"updated_at\":\"$LG_OLD\",\"stale\":true,\"auth\":{\"state\":\"expired\"},\"five_hour\":{\"percent\":55}}"; . "$HOOKS/delegacion-comun.sh"; linea_cuota )"
printf '%s' "$LC_OUT" | grep -q 'login expirado' && ok "linea_cuota: lectura preservada con auth=expired → marca 'login expirado'" || bad "linea_cuota: no marcó el login expirado (got: $LC_OUT)"
# (dg-frescura) El gate no trata como cubierto por la ventana lo que mide un snapshot rancio o marcado stale.
(
  export HOME="$FAKEHOME" XDG_CACHE_HOME="$FAKEHOME/.cache"
  . "$HOOKS/delegacion-comun.sh"
  _DGP="$(payload S1 '' sonnet)"
  write_state_raw "{\"updated_at\":\"$LG_OLD\",\"five_hour\":{\"percent\":19}}"        # updated_at 40min, mtime recién escrito
  clasificar_delegacion "$_DGP"
  [ "$DG_NIVEL" = metered ] && ok "dg-frescura: updated_at VIEJO (mtime fresco) + pct 19 → metered (rancio), NO incluido" || bad "dg-frescura: snapshot rancio dio DG_NIVEL='$DG_NIVEL' (esperaba metered)"
  write_state_raw "{\"updated_at\":\"$LG_NOW\",\"stale\":true,\"five_hour\":{\"percent\":19}}"
  clasificar_delegacion "$_DGP"
  [ "$DG_NIVEL" = metered ] && ok "dg-frescura: stale:true (aunque updated_at fresco) → metered (conservador)" || bad "dg-frescura: stale:true dio '$DG_NIVEL'"
  write_state_raw "{\"updated_at\":\"$LG_NOW\",\"five_hour\":{\"percent\":19}}"
  clasificar_delegacion "$_DGP"
  [ "$DG_NIVEL" = incluido ] && ok "dg-frescura control: updated_at FRESCO + pct 19 < umbral → incluido" || bad "dg-frescura control: fresco dio '$DG_NIVEL' (esperaba incluido)"
)
write_state 19   # restablece de nuevo

# ── (b1d-lib) acg_target_dir: PRECEDENCIA del resolvedor (determinista, sin repos) ──
( . "$HOOKS/analizar-comando-git.sh"
  CLAUDE_PROJECT_DIR=/proj
  [ "$(acg_target_dir 'git push' '')" = /proj ]            && ok "target_dir: sin señal → CLAUDE_PROJECT_DIR (fallback retro-compat)" || bad "target_dir: no cayó a CLAUDE_PROJECT_DIR"
  [ "$(acg_target_dir 'git push' '/cwd')" = /cwd ]         && ok "target_dir: payload_cwd > CLAUDE_PROJECT_DIR" || bad "target_dir: cwd no ganó a PROJECT_DIR"
  [ "$(acg_target_dir 'git -C /dc push' '/cwd')" = /dc ]   && ok "target_dir: -C > payload_cwd" || bad "target_dir: -C no ganó a cwd"
  [ "$(acg_target_dir 'cd /cdt && git push' '/cwd')" = /cdt ] && ok "target_dir: cd > payload_cwd" || bad "target_dir: cd no ganó a cwd"
  [ "$(acg_target_dir 'cd /cdt && git -C /dc push' '')" = /dc ] && ok "target_dir: -C > cd (precedencia máxima)" || bad "target_dir: -C no ganó a cd"
  [ "$(acg_target_dir 'git -C "/a b/repo" push' '')" = '/a b/repo' ] && ok "target_dir: -C con ruta ENTRECOMILLADA con espacio (quote-aware)" || bad "target_dir: -C entrecomillado con espacio se cortó"
)

# ── (b1d-lib) acg_expande_home: el `~`/`$HOME` INICIAL se resuelve ──
# El shell expande `cd ~/code/axon` ANTES de que el binario lo vea, pero el guard lee el TEXTO del comando,
# donde el `~` sigue literal → `git -C '~/code/axon'` FALLA ⇒ target irresoluble ⇒ (a) slug vacío y la
# consulta de la base corriendo contra el repo del cwd del hook ("no pude CONFIRMAR el destino del MR 87")
# y (b) `--repo` que no casa con el slug local ⇒ INCIERTO ⇒ gateo de repos PERSONALES fuera de alcance.
( . "$HOOKS/analizar-comando-git.sh"
  HOME=/tmp/fakehome-acg
  CLAUDE_PROJECT_DIR=/proj
  [ "$(acg_target_dir 'cd ~/code/axon && gh pr merge 87 --squash --delete-branch' '/otro/cwd')" = /tmp/fakehome-acg/code/axon ] \
    && ok "target_dir: 'cd ~/code/axon && …' → \$HOME/code/axon (era el bug: '~/code/axon' literal)" \
    || bad "target_dir: el ~ de cd NO se expandió (FP 2026-09-08 vivo)"
  [ "$(acg_target_dir 'git -C ~/code/axon push' '')" = /tmp/fakehome-acg/code/axon ] \
    && ok "target_dir: '-C ~/code/axon' → \$HOME/code/axon" || bad "target_dir: el ~ de -C NO se expandió"
  [ "$(acg_target_dir 'cd $HOME/code/axon && gh pr merge 9' '')" = /tmp/fakehome-acg/code/axon ] \
    && ok "target_dir: 'cd \$HOME/code/axon' → \$HOME/code/axon (misma clase que el ~)" || bad "target_dir: '\$HOME/…' NO se expandió"
  [ "$(acg_target_dir 'cd ~ && gh pr merge 9' '')" = /tmp/fakehome-acg ] \
    && ok "target_dir: 'cd ~' pelón → \$HOME" || bad "target_dir: 'cd ~' pelón no dio \$HOME"
  # un `~otrousuario` no es resoluble de forma portable: se deja tal cual
  [ "$(acg_target_dir 'cd ~otro/x && git push' '')" = '~otro/x' ] \
    && ok "target_dir: '~otrousuario' NO se toca (no es resoluble portable)" || bad "target_dir: expandió un ~usuario que no debía"
)

# ── (b4-lib) acg_clon_local_de_slug: mapea un --repo <slug> a su CLON LOCAL (B4, FIX DE CLASE 2026-10) ──
# FP recurrente de merge-develop-guard (corpus 2026-09-21, ~10 rondas): el repo DESTINO de un `… merge --repo
# <slug>` es el del SLUG, no el del cwd de la sesión → resolver la marca repo-compartido Y el grant por el cwd
# leía el repo EQUIVOCADO (frenó un merge AUTORIZADO porque el grant vivía en el OTRO repo). El resolver mapea el
# slug a su clon local (dir-pista o un HERMANO). Ambas direcciones + FAIL-SAFE (slug no-local → vacío → gatea).
( . "$HOOKS/analizar-comando-git.sh"
  B4T=$(mktemp -d "${TMPDIR:-/tmp}/brain-b4.XXXXXX")
  mkdir -p "$B4T/cwdrepo" "$B4T/tgtrepo" "$B4T/nogit"
  git -C "$B4T/cwdrepo" init -q >/dev/null 2>&1; git -C "$B4T/cwdrepo" remote add origin https://github.com/org/cwdrepo.git
  git -C "$B4T/tgtrepo" init -q >/dev/null 2>&1; git -C "$B4T/tgtrepo" remote add origin git@gitlab.com:grp/sub/tgtrepo.git
  [ "$(acg_slug_de_dir "$B4T/cwdrepo")" = org/cwdrepo ]     && ok "b4: acg_slug_de_dir normaliza origin https → org/cwdrepo" || bad "b4: slug_de_dir https mal"
  [ "$(acg_slug_de_dir "$B4T/tgtrepo")" = grp/sub/tgtrepo ] && ok "b4: acg_slug_de_dir normaliza origin ssh con subgrupo → grp/sub/tgtrepo" || bad "b4: slug_de_dir ssh mal"
  [ "$(acg_clon_local_de_slug 'grp/sub/tgtrepo' "$B4T/cwdrepo")" = "$(git -C "$B4T/tgtrepo" rev-parse --show-toplevel)" ] \
    && ok "b4: --repo del HERMANO → su clon local (no el cwd) — cierra el FP recurrente" || bad "b4: no resolvió el --repo hermano a su clon"
  [ "$(acg_clon_local_de_slug 'org/cwdrepo' "$B4T/cwdrepo")" = "$(git -C "$B4T/cwdrepo" rev-parse --show-toplevel)" ] \
    && ok "b4: --repo == el propio cwd → se resuelve a sí mismo" || bad "b4: no resolvió el propio slug"
  [ -z "$(acg_clon_local_de_slug 'org/no-local' "$B4T/cwdrepo")" ] \
    && ok "b4: slug SIN clon local → vacío (FAIL-SAFE: el caller se queda con cwd y GATEA, como hoy)" || bad "b4: devolvió algo para un slug no-local"
  rm -rf "$B4T"
)
