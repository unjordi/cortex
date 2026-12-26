BINRM="$SCRIPT_DIR/../bin"                           

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (r2) maquinaria de sesiones: timestamp de PRIMER NIVEL, rutas de Windows y orden del desempate en la doc =="
R2LIB="$BINRM/session-lib.js"
R2SK="$SCRIPT_DIR/skills/reubicar-master/SKILL.md"      # PROSA (lo que el skill AFIRMA)
R2FIX="$(mktemp -d "${TMPDIR:-/tmp}/brain-r2.XXXXXX")"
R2HOME="$R2FIX/home"
R2PROJ="$R2HOME/.claude/projects"
mkdir -p "$R2PROJ/-slug-muerto" "$R2PROJ/-slug-vivo"

# ── r2-1: el `timestamp` se lee por CAMPO de primer nivel, no por regex sobre el texto crudo. Un
#          `toolUseResult` que embebe la respuesta de una API trae SU propio timestamp (de servidor):
#          contarlo como actividad de la sesión hacía que la copia MUERTA le ganara a la VIVA en el
#          desempate de findSession — y contaminaba igual el freshness gate de session-import.
R2ANID='{"type":"user","toolUseResult":{"timestamp":"2099-12-31T23:59:59.000Z"},"timestamp":"2026-01-01T00:00:01.000Z"}'
R2TLS() { node -e 'process.stdout.write(String(require(process.argv[1]).topLevelString(process.argv[2],"timestamp")))' "$R2LIB" "$1"; }
[ "$(R2TLS "$R2ANID")" = "2026-01-01T00:00:01.000Z" ] \
  && ok "r2-1 timestamp: topLevelString lee el campo de PRIMER NIVEL, no el anidado del toolUseResult" \
  || bad "r2-1 timestamp: el timestamp anidado contamina la lectura de primer nivel"
[ "$(R2TLS '{"a":{"timestamp":"2099-01-01T00:00:00.000Z"}}')" = "null" ] \
  && ok "r2-1 timestamp: sin timestamp de primer nivel devuelve null (no hereda el del sub-objeto)" \
  || bad "r2-1 timestamp: devolvió un timestamp que no era de primer nivel"
# la última línea TRUNCADA de una sesión viva sí conserva su timestamp de primer nivel
[ "$(R2TLS '{"type":"user","timestamp":"2026-03-03T00:00:00.000Z","message":{"role":"assist')" = "2026-03-03T00:00:00.000Z" ] \
  && ok "r2-1 timestamp: la última línea TRUNCADA conserva su timestamp de primer nivel" \
  || bad "r2-1 timestamp: una línea truncada pierde su timestamp"
# y el efecto de punta a punta: findSession elige la copia VIVA, no la muerta con el anidado de 2099
R2ID="dd440000-0000-0000-0000-000000000001"
# (el ajeno, antes y después del propio en el renglón)
printf '{"type":"user","timestamp":"2026-01-01T00:00:00.000Z","cwd":"/x","toolUseResult":{"timestamp":"2099-12-31T23:59:59.000Z"}}\n%s\n' "$R2ANID" \
  > "$R2PROJ/-slug-muerto/$R2ID.jsonl"
printf '{"type":"user","timestamp":"2026-09-09T14:05:00.000Z","cwd":"/y"}\n' > "$R2PROJ/-slug-vivo/$R2ID.jsonl"
[ "$(HOME="$R2HOME" node -e 'process.stdout.write(require(process.argv[1]).findSession(process.argv[2]).slug)' "$R2LIB" "$R2ID")" = "-slug-vivo" ] \
  && ok "r2-1 findSession: elige la copia VIVA aunque la muerta traiga un timestamp anidado de 2099" \
  || bad "r2-1 findSession: eligió la copia MUERTA (un timestamp ajeno le ganó a la actividad real)"

# ── r2-2: Windows. La traducción win32 (/c/, /cygdrive/c/, /mnt/c/ → C:\..) es PURA (win32DriveTranslate,
#          sin fs ni platform) → se EJERCITA con entrada real→salida esperada en el host POSIX, cubriendo
#          las tres formas Y que una ruta POSIX legítima se deja intacta (2ª dirección). Un regex que
#          pierda /mnt/ (el fix WSL) o /cygdrive/ rompe su fila; antes solo se grepeaba el texto del regex.
R2W2() { node -e 'process.stdout.write(require(process.argv[1]).win32DriveTranslate(process.argv[2]))' "$R2LIB" "$1"; }
[ "$(R2W2 '/c/Users/x')" = 'C:\Users\x' ]   && ok "r2-2 win: /c/Users/x → C:\\Users\\x"            || bad "r2-2 win: /c/ no traduce a la forma nativa"
[ "$(R2W2 '/cygdrive/c/x')" = 'C:\x' ]      && ok "r2-2 win: /cygdrive/c/x → C:\\x"                || bad "r2-2 win: /cygdrive/ no traduce"
[ "$(R2W2 '/mnt/c/x')" = 'C:\x' ]           && ok "r2-2 win: /mnt/c/x → C:\\x (interop WSL)"       || bad "r2-2 win: /mnt/ (WSL) no traduce — el fix se perdió"
[ "$(R2W2 '/home/u/p')" = '/home/u/p' ]     && ok "r2-2 win: una ruta POSIX legítima queda intacta" || bad "r2-2 win: mangeó una ruta POSIX que no debía tocar"
# (los impl-greps Windows-Git-Bash de _real()/_slug() —cd+pwd -P vs node, forma nativa vs POSIX— se
#  RETIRARON: su fallo solo se manifiesta en Git Bash/Windows, no ejecutable en el host CI → Checklist QA.)

# ── r3-1: ANCLA POR SÍMBOLO (no por frase) — el tie-break de findSession ya driftó DOS veces (vuelta 2
#          y vuelta 3) porque cada anchor anterior ataba UNA frase concreta a mano. Este extrae el orden
#          REAL de campos de `matches.sort()` en session-lib.js (introspección del cuerpo de la función,
#          no una copia pegada) y lo compara contra TODAS las menciones del tie-break en el SKILL — cierra
#          la CLASE (cualquier reordenamiento futuro de matches.sort revienta esto sin que nadie tenga que
#          acordarse de actualizar una lista de frases).
R3OUT="$(node -e '
const fs = require("fs");
const libPath = process.argv[1], skillPath = process.argv[2];
const src = fs.readFileSync(libPath, "utf8");
const m = src.match(/matches\.sort\(\(a,\s*b\)\s*=>\s*([\s\S]*?)\);/);
if (!m) { console.log("FAIL:no-sort-found"); process.exit(0); }
const body = m[1];
const canon = { ts: "ts", bytes: "bytes", mtimeMs: "mtime", slug: "slug" };
const fre = /\b[ab]\.(ts|bytes|mtimeMs|slug)\b/g;
const real = []; let mm;
while ((mm = fre.exec(body))) { const f = canon[mm[1]]; if (real[real.length-1] !== f) real.push(f); }
const realOrder = real.join(",");
const txt = fs.readFileSync(skillPath, "utf8");
const cre = /(?:\bts\b|timestamp[^→\n]{0,40})\s*→\s*bytes\s*→\s*mtime\w*(?:\s*→\s*slug)?/g;
const claims = []; let cm;
while ((cm = cre.exec(txt))) claims.push(cm[0]);
if (claims.length < 4) { console.log("FAIL:pocas-menciones:" + claims.length); process.exit(0); }
let bad = 0; const details = [];
for (const claim of claims) {
  const seq = [];
  const tre = /\b(ts|timestamp|bytes|mtime\w*|slug)\b/g;
  let tm;
  while ((tm = tre.exec(claim))) {
    let f = tm[1];
    if (f === "timestamp") f = "ts";
    if (/^mtime/.test(f)) f = "mtime";
    if (seq[seq.length-1] !== f) seq.push(f);
  }
  const claimOrder = seq.join(",");
  if (!realOrder.startsWith(claimOrder)) { bad++; details.push(claimOrder + " vs " + realOrder); }
}
if (bad > 0) { console.log("FAIL:" + bad + ":" + details.join(";")); process.exit(0); }
console.log("OK:" + realOrder + ":" + claims.length);
' "$BINRM/session-lib.js" "$R2SK")"
case "$R3OUT" in
  OK:*)
    r3order="$(printf '%s' "$R3OUT" | cut -d: -f2)"; r3n="$(printf '%s' "$R3OUT" | cut -d: -f3)"
    ok "r3-1 ancla-símbolo: las $r3n menciones del tie-break en el SKILL coinciden con el orden REAL ($r3order) extraído de matches.sort()"
    ;;
  *) bad "r3-1 ancla-símbolo: el SKILL diverge del orden real de matches.sort() ($R3OUT)" ;;
esac

rm -rf "$R2FIX"
