echo ""
echo "== (cat) pestaña Cerebro: los widgets muestran las piezas de ESTE cerebro, con su estado real y los valores configurados =="
CW="$(mktemp -d "${TMPDIR:-/tmp}/brain-cat.XXXXXX")"; mkdir -p "$CW/casa/.claude"; CWR="$SCRIPT_DIR/.."; CWC="$CW/casa/.claude/catalogo-cerebro.json"
cw_instala() { env -u CLAUDE_CONFIG_DIR HOME="$CW/casa" bash "$1/install-brain.sh" >/dev/null 2>&1; }
cw_lee() { HOME="$CW/casa" bash "$CWR/src/plasmoid/contents/brain-scan.sh" scan > "$CW/scan.json"; }

# Lo que ve la persona: "completo" o cuántas faltan, según GNOME (su módulo) y KDE (las expresiones de su main.qml, que son JavaScript).
cat > "$CW/ve.mjs" <<'JS'
import fs from 'fs';
const [raiz, scan, pieza] = process.argv.slice(2), st = JSON.parse(fs.readFileSync(scan, 'utf8'));
const G = await import('data:text/javascript,' + encodeURIComponent(fs.readFileSync(`${raiz}/src/gnome-extension/lib/catalogo-cerebro.js`, 'utf8')));
const cat = G.catalogo(st), q = fs.readFileSync(`${raiz}/src/plasmoid/contents/ui/main.qml`, 'utf8').split('\n');
const trozo = ini => { const i = q.findIndex(l => l.startsWith(ini)); return q.slice(i, q.findIndex((l, n) => n >= i && (l === '    }' || (n === i && l.endsWith('}')))) + 1).join('\n'); };
const src = `with (root) { ${trozo('    function brainStatus(name)')}\n${trozo('    function isBrainLive(name)')}\n return { nombres: brainAllNames, estado: brainStatus, vivo: isBrainLive, niveles: brainTiers }; }`;
const r = { brainState: st }; for (const n of ['brainTiers', 'brainTipo', 'brainAllNames']) Object.defineProperty(r, n, { get: new Function('root', `with (root) ${trozo(`    readonly property var ${n}: {`).replace(/^[^{]*/, '')}`).bind(null, r) });
Object.defineProperty(r, 'root', { value: r }); r.inArr = (a, x) => !!a && a.indexOf(x) !== -1;
const K = new Function('root', src)(r);
if (pieza) { const [k, g] = [K.niveles, cat.tiers].map(n => (n.flatMap(t => t.items).find(i => i.name === pieza) || { desc: 'no sale' }).desc); console.log(k === g ? k : `KDE: ${k} · GNOME: ${g}`); process.exit(); }
const kde = K.nombres.filter(K.vivo).map(n => `${n}:${K.estado(n)}`), gn = cat.tiers.flatMap(t => t.items).filter(i => G.isLive(cat, st, i.name)).map(i => `${i.name}:${G.status(cat, st, i.name)}`);
const mal = kde.filter(x => !/:(installed|builtin)$/.test(x)), h = G.health(cat, st);
console.log(`${kde.join() === gn.join() ? 'iguales' : 'KDE y GNOME difieren'} · faltan ${h.missing}${mal.length ? ' ' + mal.join(' ') : ''} · otros ${G.extras(cat, st).join(',') || 'ninguno'}`);
JS
cw_ve() { cw_lee; node "$CW/ve.mjs" "$CWR" "$CW/scan.json" "$@" 2>&1 | tail -1; }

if ! command -v node >/dev/null; then echo "  SKIP: cat: sin node no se pueden correr las pestañas de KDE y GNOME"; else
cw_instala "$SCRIPT_DIR"; r="$(cw_ve)"
[ "$r" = "iguales · faltan 0 · otros ninguno" ] && [ "$(jq '[.niveles[].items[]] | length' "$CWC")" -gt 40 ] \
  && ok "cat: con el cerebro recién instalado, la pestaña dice que está completo y no deja ningún hook suyo en OTROS" || bad "cat: recién instalado, la pestaña marca faltantes o desconoce un hook del cerebro: $r"

rm "$CW/casa/.claude/hooks/proteger-arbol.sh" "$CW/casa/.claude/CLAUDE.md"; rm -r "$CW/casa/.claude/skills/checkpoint"
jq '(.hooks.Stop[].hooks[] | select(.command | contains("forzar-revision")) | .command) = "bash ~/.claude/hooks/uno-mio.sh"' "$CW/casa/.claude/settings.json" > "$CW/x" && jq 'del(.hooks.UserPromptSubmit)' "$CW/x" > "$CW/casa/.claude/settings.json"; r="$(cw_ve)"
[ "$r" = "iguales · faltan 6 forzar-revision:presentNotWired proteger-arbol:absent Definition of Done:absent Doc <= realidad:absent Flujo de git:absent Costo de delegación:absent · otros uno-mio" ] \
  && ok "cat: un hook borrado, uno sin conectar y las normas ausentes salen como faltantes; la skill que no está no se muestra; el hook ajeno va en OTROS" || bad "cat: la pestaña no refleja lo que falta en ~/.claude: $r"

# Un cambio local al MANIFEST y un hook que nadie describió: sin recompilar ningún widget.
cp -R "$SCRIPT_DIR" "$CW/brain"; sed -i.o 's/^proteger-arbol .*/proteger-arbol retirado hook 2026-01-01 ya no/' "$CW/brain/hooks/MANIFEST"
jq '.niveles |= map(.items |= map(select(.name != "barrer-ramas")))' "$SCRIPT_DIR/catalogo.json" > "$CW/brain/catalogo.json"; cw_instala "$CW/brain"; r="$(cw_ve) | $(cw_ve proteger-arbol) | $(cw_ve barrer-ramas)"
[ "$r" = "iguales · faltan 0 · otros uno-mio | no sale | sin descripción en el catálogo" ] \
  && ok "cat: un hook retirado en el MANIFEST de la máquina deja de esperarse, y uno sin describir sale con su nombre" || bad "cat: el widget sigue esperando un hook retirado, o esconde uno que no tiene descripción: $r"

cw_instala "$SCRIPT_DIR"; a="$(cw_ve forzar-checkpoint)"; jq '.env.AVISO_CONTEXTO_HIGH_PCT = "70" | .env.MI_CLAVE = "secreta"' "$CW/casa/.claude/settings.json" > "$CW/x" && cat "$CW/x" > "$CW/casa/.claude/settings.json"; b="$(cw_ve forzar-checkpoint)"
case "$a / $b" in "al 80% y 90% de contexto"*" / al 70% y 90% de contexto"*) ! grep -q secreta "$CW/scan.json";; *) false;; esac \
  && ok "cat: los textos citan el umbral configurado, y el de fábrica si no hay; el resto de la configuración no sale" || bad "cat: el texto no sigue a la configuración, o el escáner publicó otra variable: $a / $b"
fi

if [ "$(uname)" = Darwin ] && command -v swiftc >/dev/null; then
  r="$(bash "$CWR/macos/pruebas/catalogo-cerebro.test.sh" 2>&1)" && ok "cat: el widget de macOS lee el mismo catálogo, lo rellena igual y cuenta lo que falta" || bad "cat: el widget de macOS no refleja el cerebro instalado: $(printf '%s' "$r" | tail -4)"
else echo "  SKIP: cat: el widget de macOS pide una Mac con swiftc"; fi

# Cada valor de fábrica que cita el catálogo es el que usa el hook.
r="$(jq -r '[.niveles[].items[] | .desc + .detail | scan("\\{([A-Z0-9_]+):([^{}]*)\\}") | join("\t")] | unique[]' "$SCRIPT_DIR/catalogo.json" | while IFS="$(printf '\t')" read -r k v; do
  grep -rqF -e "\${$k:-$v}" "$HOOKS" || echo "$k=$v"; done)"; n="$(jq '[.niveles[].items[] | .desc + .detail | scan("\\{[A-Z0-9_]+:")] | length' "$SCRIPT_DIR/catalogo.json")"
[ -z "$r" ] && [ "$n" -gt 10 ] && ok "cat: los valores de fábrica que muestra la pestaña son los que usan los hooks" || bad "cat: la pestaña anuncia un valor que el hook no usa ($n citados): $r"

r="$(comm -3 <({ awk '$1!~/^#/ && $2=="global" && $3=="hook"{print $1}' "$HOOKS/MANIFEST"; awk '$1!~/^#/ && $2=="global"{print $1}' "$SCRIPT_DIR/skills/MANIFEST"; } | LC_ALL=C sort -u) <(jq -r '.niveles[] | select(.tipo == "hook" or .tipo == "skill") | .items[].name' "$SCRIPT_DIR/catalogo.json" | LC_ALL=C sort) | tr -d '\t' | tr '\n' ' ')"
[ -z "$r" ] && ok "cat: cada hook y cada skill del cerebro tiene su descripción, y no sobra ninguna" || bad "cat: hooks o skills sin descripción en brain/catalogo.json, o descritos sin existir: $r"
rm -rf "$CW"
