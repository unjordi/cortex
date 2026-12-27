# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (c) idempotencia: install-brain.sh 2× contra el \$HOME falso =="
FAKEHOME2="$(mktemp -d "${TMPDIR:-/tmp}/brain-inst.XXXXXX")"
HOME="$FAKEHOME2" bash "$INSTALLER" >/dev/null 2>&1
HOME="$FAKEHOME2" bash "$INSTALLER" >/dev/null 2>&1
GSET2="$FAKEHOME2/.claude/settings.json"
GCLAUDE2="$FAKEHOME2/.claude/CLAUDE.md"

for pat in proteger-arbol rehidratar-hilo aviso-contexto delegacion-gate delegacion-registrar; do
  n="$(jq --arg p "$pat" '[.hooks[]?[]? | select(([.hooks[]?.command]|join(" "))|test($p))] | length' "$GSET2" 2>/dev/null)"
  if [ "$n" = "1" ]; then ok "settings.json: $pat cableado 1× (idempotente)"; else bad "settings.json: $pat aparece ${n:-?}× (esperaba 1)"; fi
done
b="$(grep -c 'BEGIN cortex' "$GCLAUDE2" 2>/dev/null || echo 0)"
e="$(grep -c 'END cortex'   "$GCLAUDE2" 2>/dev/null || echo 0)"
{ [ "$b" = "1" ] && [ "$e" = "1" ]; } && ok "CLAUDE.md: 1 solo bloque de normas (BEGIN/END)" || bad "CLAUDE.md: BEGIN=$b END=$e (esperaba 1/1)"
# RETIRO de una instalación anterior: un HOME con aliases-activos.md + su @import + contenido propio →
# el instalador borra el archivo y quita SOLO su bloque @import, dejando el resto del CLAUDE.md intacto.
FAKEHOME_AL="$(mktemp -d "${TMPDIR:-/tmp}/brain-al.XXXXXX")"; mkdir -p "$FAKEHOME_AL/.claude"
printf '# mi CLAUDE personal\n\nmi linea 1\n\n<!-- brain:import-aliases — VISTA per-máquina de aliases que muerden; GENERADA, NO viaja por git -->\n@aliases-activos.md\n\nmi linea 2\n' > "$FAKEHOME_AL/.claude/CLAUDE.md"
printf '<!-- GENERADO por install-brain -->\n# viejo\n' > "$FAKEHOME_AL/.claude/aliases-activos.md"
HOME="$FAKEHOME_AL" bash "$INSTALLER" >/dev/null 2>&1
{ [ ! -f "$FAKEHOME_AL/.claude/aliases-activos.md" ] \
  && [ "$(grep -c '^@aliases-activos.md' "$FAKEHOME_AL/.claude/CLAUDE.md" 2>/dev/null || true)" = "0" ] \
  && [ "$(grep -c 'brain:import-aliases' "$FAKEHOME_AL/.claude/CLAUDE.md" 2>/dev/null || true)" = "0" ] \
  && grep -q '^mi linea 1$' "$FAKEHOME_AL/.claude/CLAUDE.md" \
  && grep -q '^mi linea 2$' "$FAKEHOME_AL/.claude/CLAUDE.md"; } \
  && ok "fila9 RETIRO: el instalador borra aliases-activos.md + su @import y deja intacto el resto del CLAUDE.md" \
  || bad "fila9 RETIRO: no retiró el artefacto/@import o tocó el resto; got: $(grep -nE 'aliases|mi linea' "$FAKEHOME_AL/.claude/CLAUDE.md" 2>/dev/null | tr '\n' '|')"
rm -rf "$FAKEHOME_AL"
# entorno de máquina = ~/.claude/entorno-maquina.md + su @import 1×
ENT2="$FAKEHOME2/.claude/entorno-maquina.md"
grep -qF "$(uname -srm)" "$ENT2" 2>/dev/null \
  && ok "entorno-maquina.md sembrado con el sistema de ESTA máquina" || bad "entorno-maquina.md ausente o sin el sistema detectado"
nent="$(grep -c '^@entorno-maquina.md' "$GCLAUDE2" 2>/dev/null || echo 0)"
[ "$nent" = "1" ] && ok "CLAUDE.md: @entorno-maquina.md cableado 1× (idempotente)" || bad "CLAUDE.md: @entorno-maquina.md aparece ${nent}× (esperaba 1)"
# un @import cableado a mano (sin marcador) se respeta: no se duplica; y un entorno CURADO (sin bloque) no se toca
FAKEHOME5="$(mktemp -d "${TMPDIR:-/tmp}/brain-inst.XXXXXX")"; mkdir -p "$FAKEHOME5/.claude"
printf '# mío\n@entorno-maquina.md\n' > "$FAKEHOME5/.claude/CLAUDE.md"
printf '# Entorno curado\n- dato a mano\n' > "$FAKEHOME5/.claude/entorno-maquina.md"
HOME="$FAKEHOME5" bash "$INSTALLER" >/dev/null 2>&1
[ "$(grep -c '^@entorno-maquina.md' "$FAKEHOME5/.claude/CLAUDE.md")" = "1" ] \
  && ok "@entorno-maquina.md cableado a mano → no se duplica" || bad "@entorno-maquina.md duplicado sobre uno cableado a mano"
[ "$(cat "$FAKEHOME5/.claude/entorno-maquina.md")" = "$(printf '# Entorno curado\n- dato a mano')" ] \
  && ok "entorno-maquina.md curado a mano (sin bloque) queda intacto" || bad "install-brain tocó un entorno-maquina.md curado a mano"
rm -rf "$FAKEHOME5"
# como-trabajar-con-<usuario>.md sembrado en la memoria GLOBAL per-máquina (esqueleto de TRATO, NO viaja por git)
CT2="$(find "$FAKEHOME2/.claude/projects" -name "como-trabajar-con-$(id -un).md" -type f 2>/dev/null | head -1)"
{ [ -n "$CT2" ] && grep -q 'Cómo trabajar con' "$CT2"; } \
  && ok "como-trabajar-con-<usuario>.md sembrado en la memoria GLOBAL (esqueleto de TRATO)" \
  || bad "falta como-trabajar-con-<usuario>.md sembrado (o sin encabezado esperado)"
# Skills: el set instalado es el {global} del SKILLS-MANIFEST y cada una llega con su árbol completo.
_skw="$(awk '$1!~/^#/ && $2=="global"{print $1}' "$SCRIPT_DIR/skills/MANIFEST" | sort)"
_skg="$(ls "$FAKEHOME2/.claude/skills" 2>/dev/null | sort)"
_skd=""; for _k in $_skw; do diff -rq "$SCRIPT_DIR/skills/$_k" "$FAKEHOME2/.claude/skills/$_k" >/dev/null 2>&1 || _skd="$_skd $_k"; done
{ [ -n "$_skw" ] && [ "$_skw" = "$_skg" ] && [ -z "$_skd" ]; } \
  && ok "skills: instaladas EXACTAMENTE las {global} del SKILLS-MANIFEST, con su árbol completo" \
  || bad "skills: el set instalado no casa el SKILLS-MANIFEST ($(comm -3 <(printf '%s\n' "$_skw") <(printf '%s\n' "$_skg") | tr -d '\t' | tr '\n' ' ')) o difieren de la fuente:$_skd"
# sello de VERSIÓN del brain instalado en ~/.claude/.brain-version (lo lee el tab Cerebro del widget)
# Contrato de 2 líneas: L1 = "<brain/VERSION>.<commits del repo>" · L2 = fecha de instalación.
_stamp="$(cat "$FAKEHOME2/.claude/.brain-version" 2>/dev/null)"
_stampw="$(cat "$SCRIPT_DIR/VERSION").$(git -C "$SCRIPT_DIR" rev-list --count HEAD)
$(date +%Y-%m-%d)"
[ "$_stamp" = "$_stampw" ] \
  && ok "sello .brain-version = versión.commits + fecha de hoy" \
  || bad "sello .brain-version equivocado (quedó '$_stamp', esperaba '$_stampw')"

# (c2) EL SET de .sh en ~/.claude/hooks == EXACTAMENTE {global} del MANIFEST (todos los kinds: hooks +
# libs + scripts se copian ahí). Sin extras, sin repo-tier filtrado, con TODOS los esperados. Antes NO se
# verificaba el CONJUNTO (e7 solo mira el CABLEADO, no los .sh físicos) → un repo-tier huérfano INERTE
# (dod-verificar) o un extra pasaba invisible. Este es el hueco calibrador del audit de tests.
_want="$(awk '$1!~/^#/ && NF>=3 && $2=="global"{print $1".sh"}' "$SCRIPT_DIR/hooks/MANIFEST" | sort)"
_got="$(ls "$FAKEHOME2/.claude/hooks"/*.sh 2>/dev/null | xargs -n1 basename 2>/dev/null | sort)"
if [ "$_want" = "$_got" ]; then
  ok "set exacto: ~/.claude/hooks == {global} del MANIFEST ($(printf '%s\n' "$_want" | grep -c .) archivos, sin extras ni repo-tier)"
else
  bad "set de ~/.claude/hooks NO casa el MANIFEST (< falta en disco / > sobra en disco):
$(diff <(printf '%s\n' "$_want") <(printf '%s\n' "$_got") | grep -E '^[<>]')"
fi

# Reinstalar NO pisa lo del usuario: dashboard, manual de trato, lo escrito fuera del bloque detectado del
# entorno y un porcentaje de autocompact elegido a mano. El bloque detectado sí se refresca.
DASH2="$(find "$FAKEHOME2/.claude/projects" -name dashboard_cerebro.md 2>/dev/null | head -1)"
printf 'mi cabo suelto\n' >> "${DASH2:-/dev/null}"; printf 'mi trato\n' >> "${CT2:-/dev/null}"
sed 's/^- \*\*OS \/ arch:.*/- **OS \/ arch:** `SISTEMA VIEJO`/' "$ENT2" > "$FAKEHOME2/e.tmp" && mv "$FAKEHOME2/e.tmp" "$ENT2"; printf 'mi dato de la máquina\n' >> "$ENT2"
_pct0="$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$GSET2")"
jq '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE="95"' "$GSET2" > "$FAKEHOME2/s.tmp" && mv "$FAKEHOME2/s.tmp" "$GSET2"
_viejo="$(grep -c 'SISTEMA VIEJO' "$ENT2")"
HOME="$FAKEHOME2" bash "$INSTALLER" >/dev/null 2>&1
{ grep -qx 'mi cabo suelto' "$DASH2" && grep -qx 'mi trato' "$CT2"; } 2>/dev/null \
  && ok "reinstalar conserva el dashboard y el manual de trato ya escritos" || bad "reinstalar pisó el dashboard o el manual de trato del usuario"
{ [ "$_viejo" = 1 ] && ! grep -q 'SISTEMA VIEJO' "$ENT2" && grep -qF "$(uname -srm)" "$ENT2" && grep -qx 'mi dato de la máquina' "$ENT2"; } \
  && ok "reinstalar refresca el bloque detectado del entorno y conserva lo escrito fuera de él" || bad "reinstalar no refrescó el bloque detectado o perdió lo escrito fuera de él"
_pct1="$(jq -r '.env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE' "$GSET2")"
{ [ "$_pct0" = 70 ] && [ "$_pct1" = 95 ]; } \
  && ok "autocompact: una máquina nueva recibe 70 y un 95 puesto a mano se respeta al reinstalar" || bad "autocompact: nueva=$_pct0 (esperaba 70), tras reinstalar sobre 95=$_pct1"

# C2: persist_env_active captura el VALOR ACTIVO de una env del brain en settings.json .env (no un
# default). Un HOME fresco con CLAUDE_SESSIONS_DRIVE exportada al correr install-brain queda con ese
# valor en .env; SIN la var activa, la clave NO se inventa. (Antídoto a setearla ad-hoc por sesión.)
FAKEHOME3="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2.XXXXXX")"
HOME="$FAKEHOME3" CLAUDE_SESSIONS_DRIVE="/tmp/mi-drive-de-sesiones" bash "$INSTALLER" >/dev/null 2>&1
[ "$(jq -r '.env.CLAUDE_SESSIONS_DRIVE // empty' "$FAKEHOME3/.claude/settings.json" 2>/dev/null)" = "/tmp/mi-drive-de-sesiones" ] \
  && ok "C2: install-brain persiste CLAUDE_SESSIONS_DRIVE ACTIVA en settings.json (.env)" \
  || bad "C2: no persistió el valor activo de CLAUDE_SESSIONS_DRIVE"
FAKEHOME4="$(mktemp -d "${TMPDIR:-/tmp}/brain-c2b.XXXXXX")"
( unset CLAUDE_SESSIONS_DRIVE; HOME="$FAKEHOME4" bash "$INSTALLER" >/dev/null 2>&1 )
[ -z "$(jq -r '.env.CLAUDE_SESSIONS_DRIVE // empty' "$FAKEHOME4/.claude/settings.json" 2>/dev/null)" ] \
  && ok "C2: sin CLAUDE_SESSIONS_DRIVE activa → NO inventa la clave (solo captura lo real)" \
  || bad "C2: inventó CLAUDE_SESSIONS_DRIVE sin estar activa"
rm -rf "$FAKEHOME3" "$FAKEHOME4" 2>/dev/null

# Bonus: el desinstalador deja settings.json sin las entradas del cerebro y sin el bloque de normas
if [ -f "$SCRIPT_DIR/uninstall-brain.sh" ]; then
  # A2 (auditoría 2026-10-22): parseo de args. --help/--dry-run/opción-desconocida NO deben desinstalar.
  # FALLAN contra 6ce9913 (sin parseo: --help ejecutaba la desinstalación REAL). Corren ANTES del uninstall real.
  # Lo del usuario que debe sobrevivir, y los aliases que dejó una versión anterior del instalador.
  mkdir -p "$FAKEHOME2/.claude/skills/mi-skill"; echo mia > "$FAKEHOME2/.claude/skills/mi-skill/SKILL.md"
  echo 'exit 0' > "$FAKEHOME2/.claude/hooks/mi-hook-local.sh"; echo 'lapida' > "$FAKEHOME2/.claude/hooks/dod-verificar.sh"
  jq '.hooks.Stop += [{hooks:[{type:"command",command:"bash \"$HOME/.claude/hooks/mi-hook-local.sh\""}]}]' "$GSET2" > "$FAKEHOME2/s.tmp" && mv "$FAKEHOME2/s.tmp" "$GSET2"
  printf '\nmi norma personal\n\n<!-- brain:import-aliases -->\n@aliases-activos.md\n' >> "$GCLAUDE2"; echo viejo > "$FAKEHOME2/.claude/aliases-activos.md"
  _u_help_rc=0; HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" --help >/dev/null 2>&1 || _u_help_rc=$?
  { [ "$_u_help_rc" = 0 ] && [ -f "$FAKEHOME2/.claude/hooks/proteger-arbol.sh" ]; } \
    && ok "A2: uninstall-brain --help → ayuda (rc 0) y NO desinstala (antes --help ejecutaba la real)" \
    || bad "A2: uninstall-brain --help desinstaló o falló (rc=$_u_help_rc)"
  _u_bad_rc=0; HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" --foo >/dev/null 2>&1 || _u_bad_rc=$?
  { [ "$_u_bad_rc" = 2 ] && [ -f "$FAKEHOME2/.claude/hooks/proteger-arbol.sh" ]; } \
    && ok "A2: opción desconocida → rc=2 y NO desinstala" || bad "A2: opción desconocida no dio rc=2 o mutó (rc=$_u_bad_rc)"
  # --dry-run: ningún archivo de ~/.claude cambia, aparece ni desaparece (cksum: portable).
  _u_foto() { (cd "$FAKEHOME2/.claude" && find . -type f -exec cksum {} + | sort -k3); }
  _u_f1="$(_u_foto)"
  HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" --dry-run >/dev/null 2>&1
  { [ -n "$_u_f1" ] && [ "$_u_f1" = "$(_u_foto)" ]; } \
    && ok "A2: --dry-run no cambia NINGÚN archivo de ~/.claude" || bad "A2: --dry-run modificó la instalación: $(diff <(printf '%s\n' "$_u_f1") <(_u_foto) | grep '^[<>]' | awk '{print $1,$4}' | head -5 | tr '\n' ' ')"
  HOME="$FAKEHOME2" bash "$SCRIPT_DIR/uninstall-brain.sh" >/dev/null 2>&1
  # SET COMPLETO {global} kind=hook derivado del MANIFEST (NO un subconjunto hardcodeado): así el test
  # SÍ caza un BRAIN_PAT drifteado que haría que uninstall omitiera hooks y dejara cableados ZOMBIE. Un check
  # que solo mirara los hooks dentro del BRAIN_PAT viejo nunca detectaría el faltante.
  # Match por LISTA EXACTA de basenames (no regex): mismo criterio que _settings_wires del instalador (de
  # cada command se extrae el basename .sh y se compara con el set del MANIFEST). Un regex `nombre\.sh` contaría
  # un hook AJENO lookalike (mi-merge-develop-guard.sh) como "zombie" y fallaría en falso.
  _unames=(); while IFS= read -r _uh; do [ -n "$_uh" ] && _unames+=("$_uh.sh"); done \
    < <(awk '$1!~/^#/ && NF>=3 && $2=="global" && $3=="hook"{print $1}' "$SCRIPT_DIR/hooks/MANIFEST")
  if [ "${#_unames[@]}" -gt 0 ]; then
    left="$(jq '[.hooks[]?[]?.hooks[]? | select([(.command // "")|scan("[^/\"\\s]+\\.sh")] | any(. as $n | $ARGS.positional | index($n)))] | length' "$GSET2" --args "${_unames[@]}" 2>/dev/null)"
  else left="?"; fi
  [ "${left:-x}" = "0" ] && ok "uninstall: 0 cableados del cerebro en settings.json (set COMPLETO {global} kind=hook por nombre EXACTO — cazaría un BRAIN_PAT drifteado)" || bad "uninstall: quedan ${left:-?} cableados ZOMBIE (BRAIN_PAT no cubre todo el set del MANIFEST)"
  grep -q 'BEGIN cortex' "$GCLAUDE2" && bad "uninstall: quedó el bloque de normas" || ok "uninstall: bloque de normas removido"
  [ "$(ls "$FAKEHOME2/.claude/hooks")" = mi-hook-local.sh ] && ok "uninstall: quita todos los .sh del cerebro (vivos y retirados) y deja el hook propio" || bad "uninstall: en hooks/ quedó [$(ls "$FAKEHOME2/.claude/hooks" | tr '\n' ' ')] (esperaba solo mi-hook-local.sh)"
  { [ "$(jq -r '[.hooks[][].hooks[].command]|join(" ")' "$GSET2")" = 'bash "$HOME/.claude/hooks/mi-hook-local.sh"' ] && [ -f "$FAKEHOME2/.claude/skills/mi-skill/SKILL.md" ] && grep -qx 'mi norma personal' "$GCLAUDE2" && [ -f "$DASH2" ]; } \
    && ok "uninstall: conserva lo del usuario (cableado, skill, texto del CLAUDE.md y dashboard)" || bad "uninstall: se llevó algo del usuario (cableado, skill propia, texto del CLAUDE.md o dashboard)"
  [ -f "$FAKEHOME2/.claude/aliases-activos.md" ] && bad "uninstall: quedó el artefacto aliases-activos.md" || ok "uninstall: artefacto aliases-activos.md eliminado"
  grep -qE 'brain:import-aliases|^@aliases-activos' "$GCLAUDE2" 2>/dev/null && bad "uninstall: quedó el @import de aliases en CLAUDE.md" || ok "uninstall: @import de aliases removido de CLAUDE.md"
  grep -qE 'brain:import-entorno|^@entorno-maquina' "$GCLAUDE2" 2>/dev/null && bad "uninstall: quedó el @import del entorno en CLAUDE.md" || ok "uninstall: @import del entorno removido de CLAUDE.md"
  [ -f "$FAKEHOME2/.claude/entorno-maquina.md" ] && ok "uninstall: entorno-maquina.md (dato curado) se conserva" || bad "uninstall: borró entorno-maquina.md"
  # A2 MEDIO: TODAS las skills del brain se quitan (derivadas del glob brain/skills/*), no solo 8 hardcodeadas.
  _sk_left=0
  for _skd in "$SCRIPT_DIR/skills"/*/; do [ -d "$_skd" ] || continue; [ -d "$FAKEHOME2/.claude/skills/$(basename "$_skd")" ] && _sk_left=$((_sk_left+1)); done
  [ "$_sk_left" = 0 ] \
    && ok "A2: uninstall quita TODAS las skills del brain (del glob, no 8 hardcodeadas → antes dejaba ~17)" \
    || bad "A2: quedaron $_sk_left skills del brain tras el uninstall (lista hardcodeada drifteada)"
fi
rm -rf "$FAKEHOME2"
