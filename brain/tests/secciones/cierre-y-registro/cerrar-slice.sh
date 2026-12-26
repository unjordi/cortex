# ── cerrar-slice: el estado real del CI gobierna el merge, con y sin banderas ──
# Quien integra un slice nunca mete a develop algo con el CI en rojo, y sí integra lo que está en verde. Se mira si
# el script llega a armar el comando de merge (--dry-run), con el foro falso respondiendo cada estado.
echo ""
echo "== cerrar-slice: el estado real del CI gobierna el merge (gh y glab, con y sin banderas) =="
CS="$SCRIPT_DIR/skills/cerrar-slice/cerrar-slice.sh"
{
  CSBIN="$FAKEHOME/csbin"; mkdir -p "$CSBIN"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$CSBIN/gitleaks"; chmod +x "$CSBIN/gitleaks"   # gitleaks limpio (determinista; si no, escanea los commits REALES del repo del cwd y aborta)
  # El veredicto de CI ya NO se mockea por env (MEDIO mock-env 2026-10-22, se quitó CLAUDE_CERRAR_SLICE_CI_MOCK):
  # un gh FALSO por PATH responde el baseRefName=develop (base-check) Y los `pr checks` según el estado deseado,
  # que _cs escribe en un archivo que SOLO el gh FALSO lee (producción no lee ninguna env de mock).
  cat > "$CSBIN/gh" <<'GHCI'
#!/usr/bin/env bash
case "$*" in
  *baseRefName*) echo develop; exit 0 ;;                         # base-check → develop
  *checks*--json*)                                              # veredicto de CI por estado
    case "$(cat "$CSCI_STATE" 2>/dev/null)" in
      VERDE)     echo '[{"bucket":"pass"}]' ;;
      SINCI)     echo '[]' ;;
      ROJO)      echo '[{"bucket":"pass"},{"bucket":"fail"}]' ;;
      CANCELADO) echo '[{"bucket":"pass"},{"bucket":"cancel"}]' ;;
      PENDIENTE) echo '[{"bucket":"pending"}]' ;;
      *)         echo boom >&2; exit 2 ;;                        # INDET: salida NO-JSON
    esac; exit 0 ;;
  *checks*) echo 'fallo de red al consultar el CI' >&2; exit 2 ;; # fallback no-json SIN la frase "no checks" → INDET
  *) exit 0 ;;
esac
GHCI
  cat > "$CSBIN/glab" <<'GLCI'
#!/usr/bin/env bash
# `mr view -F json`: la base y el pipeline salen del mismo objeto. INDET = un estado que el script no conoce.
# CAIDA y BASURA: contesta la base y, al preguntar por el CI (2ª consulta), se cae o devuelve algo que no es JSON.
n=$(( $(cat "$CSCI_STATE.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CSCI_STATE.n"
case "$n:$(cat "$CSCI_STATE" 2>/dev/null)" in 1:*) ;; *:CAIDA) exit 3 ;; *:BASURA) echo 'no soy json'; exit 0 ;; esac
case "$(cat "$CSCI_STATE" 2>/dev/null)" in
  VERDE) p='{"status":"success"}' ;; SINCI) p=null ;; ROJO) p='{"status":"failed"}' ;; CANCELADO) p='{"status":"canceled"}' ;;
  PENDIENTE) p='{"status":"running"}' ;; *) p='{"status":"raro"}' ;;
esac
printf '{"source_branch":"feat/x","target_branch":"develop","pipeline":%s}\n' "$p"
GLCI
  chmod +x "$CSBIN/gh" "$CSBIN/glab"
  CSST="$FAKEHOME/csci-state"
  _csmsg='Afina el wait-ci para decidir por el estado real del CI del MR. Rama: fix/x MR: !999'
  # HERMETICIDAD (claudio 2026-10-22): corre en un TOY REPO en feat/x, no en el repo de la suite (en CI es un
  # checkout DETACHED → la rama actual es 'HEAD' y el gitleaks gate aborta). feat/x (no base) → ${base}..HEAD.
  CSWTOY="$(mktemp -d "${TMPDIR:-/tmp}/cswtoy.XXXXXX")"
  ( git init -q --bare "$CSWTOY/o.git"; git init -q "$CSWTOY/r"; cd "$CSWTOY/r"
    git config user.email t@t; git config user.name t
    git checkout -q -b develop; printf 'b\n' > b.txt; git add b.txt; git commit -qm b
    git remote add origin "$CSWTOY/o.git"; git push -q origin develop
    git checkout -q -b feat/x; printf 'x\n' > x.md; git add x.md; git commit -qm x ) >/dev/null 2>&1   # solo documentación: no pide revisión
  _cs() { local v="$1" f="$2"; shift 2   # estado · forge · banderas → el comando de merge que arma (vacío si aborta)
    printf '%s' "$v" > "$CSST"; rm -f "$CSST.n"
    ( cd "$CSWTOY/r" && CSCI_STATE="$CSST" CERRAR_SLICE_CI_TIMEOUT=0 PATH="$CSBIN:$PATH" \
        bash "$CS" --id 999 --forge "$f" --branch feat/x --message "$_csmsg" --dry-run "$@" 2>"$CSST.err" ) | tr -s '[:space:]' ' '; }
  for _fo in gh glab; do
    for _fl in '' --wait-ci --auto-merge; do
      for v in VERDE SINCI ROJO CANCELADO INDET PENDIENTE; do
        case "$v:$_fl" in VERDE:*|SINCI:*|PENDIENTE:--auto-merge) _esp=mergea ;; *) _esp=aborta ;; esac
        # shellcheck disable=SC2086
        case "$(_cs "$v" "$_fo" $_fl)" in *" merge 999 "*) _got=mergea ;; *) _got=aborta ;; esac
        if [ "$_got" = "$_esp" ]; then ok "cerrar-slice ($_fo) CI $v, ${_fl:-sin bandera} → $_esp"
        else bad "cerrar-slice ($_fo) CI $v, ${_fl:-sin bandera}: $_got y debía ser $_esp; $(tail -1 "$CSST.err")"; fi
      done
    done
    # pendiente sin bandera: quien integra se entera de las dos salidas que tiene
    _cs PENDIENTE "$_fo" >/dev/null
    if grep -q -- '--wait-ci' "$CSST.err" && grep -q -- '--auto-merge' "$CSST.err"; then ok "cerrar-slice ($_fo) CI PENDIENTE sin bandera → dice que uses --wait-ci o --auto-merge"
    else bad "cerrar-slice ($_fo) CI PENDIENTE sin bandera: no dice qué hacer; got: $(tail -1 "$CSST.err")"; fi
  done
  for v in CAIDA BASURA; do
    o="$(_cs "$v" glab)"
    if [ -z "$o" ] && grep -q 'no pude determinar el estado del CI' "$CSST.err"; then ok "cerrar-slice (glab) $v al consultar el CI → no mergea a ciegas"
    else bad "cerrar-slice (glab) $v al consultar el CI: no se detuvo por eso; got: $o $(tail -1 "$CSST.err")"; fi
  done
  case "$(_cs PENDIENTE gh --auto-merge) " in *" --auto "*) ok "cerrar-slice (gh) CI PENDIENTE con --auto-merge → encolado, no inmediato" ;; *) bad "cerrar-slice (gh) CI PENDIENTE con --auto-merge: no encola" ;; esac
  case "$(_cs PENDIENTE glab --auto-merge) " in *" --auto-merge "*) ok "cerrar-slice (glab) CI PENDIENTE con --auto-merge → encolado, no inmediato" ;; *) bad "cerrar-slice (glab) CI PENDIENTE con --auto-merge: no encola" ;; esac
  rm -rf "$CSWTOY"
}
