#!/usr/bin/env bash
# Corre el BrainInspector REAL del widget de macOS contra un ~/.claude armado aquí: el catálogo instalado manda, sus textos llevan la
# configuración vigente y lo que falta se cuenta.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/../Sources/Cortex" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; C="$T/casa/.claude"; mkdir -p "$C/hooks" "$C/skills/una" "$T/paquete/brain"; touch "$C/hooks/freno.sh" "$C/skills/una/SKILL.md"
cat_de() { printf '{"niveles":[{"tipo":"hook","emoji":"🔒","title":"Hooks","color":"#cf5a49","subtitle":"s","items":[{"emoji":"a","name":"%s","desc":"al {AVISO:80}%% y {OTRO:90}%%","event":"Stop","detail":"d"}]},{"tipo":"skill","emoji":"b","title":"Skills","color":"#3aa76d","subtitle":"s","items":[{"emoji":"a","name":"una","desc":"x","event":"e","detail":"d"},{"emoji":"a","name":"retirada","desc":"x","event":"e","detail":"d"}]},{"tipo":"agente","emoji":"b","title":"Agentes","color":"#9d7bd8","subtitle":"s","items":[]}]}' "$1"; }
cat_de freno > "$C/catalogo-cerebro.json"; cat_de del-paquete > "$T/paquete/brain/catalogo.json"
echo '{"env":{"AVISO":"70"},"hooks":{"Stop":[{"hooks":[{"command":"bash ~/.claude/hooks/freno.sh"},{"command":"bash ~/.claude/hooks/mio.sh"}]}]}}' > "$C/settings.json"
cat > "$T/main.swift" <<'SW'
import Foundation
let t = URL(fileURLWithPath: CommandLine.arguments[1]), c = t.appendingPathComponent("casa/.claude"), fm = FileManager.default
var pass = 0, fail = 0
func es(_ que: String, _ got: String, _ want: String) { if got == want { pass += 1 } else { fail += 1; print("  ✗ \(que): [\(got)] (esperaba [\(want)])") } }
func lee() -> BrainState { BrainInspector.inspect(home: t.appendingPathComponent("casa"), paquete: t.appendingPathComponent("paquete")) }
func ve() -> String {
    let b = lee()
    return b.tiers.flatMap { n in b.live(n).map { "\($0.name):\(b.status($0.name, n.tipo))" } }.joined(separator: " ") + " faltan=\(b.globalMissing) otros=\(b.extras.joined(separator: ","))"
}
es("lo instalado sale activo; la skill retirada no se muestra; el hook ajeno va aparte", ve(), "freno:installed una:installed faltan=0 otros=mio")
es("el texto lleva el valor configurado, y el de fábrica si no hay", lee().tiers[0].items[0].desc, "al 70% y 90%")
let ajustes = c.appendingPathComponent("settings.json"), eran = try! Data(contentsOf: ajustes)
try! #"{"env":{"AVISO":"70"}}"#.write(to: ajustes, atomically: true, encoding: .utf8); es("un hook que está pero nadie llama no sale activo, y cuenta como faltante", ve(), "freno:presentNotWired una:installed faltan=1 otros=")
try! eran.write(to: ajustes); try! fm.removeItem(at: c.appendingPathComponent("hooks/freno.sh")); es("un hook esperado que no está cuenta como faltante", ve(), "freno:absent una:installed faltan=1 otros=mio")
try! "{".write(to: c.appendingPathComponent("catalogo-cerebro.json"), atomically: true, encoding: .utf8); es("con el catálogo ilegible usa el que trae el app", ve(), "del-paquete:absent una:installed faltan=1 otros=freno,mio")
try! fm.removeItem(at: c.appendingPathComponent("catalogo-cerebro.json")); try! fm.removeItem(at: t.appendingPathComponent("paquete/brain/catalogo.json")); es("sin catálogo dice que falta, no que está completo", ve(), " faltan=1 otros=freno,mio")
print("PASS=\(pass) FAIL=\(fail)"); exit(fail == 0 ? 0 : 1)
SW
swiftc -o "$T/p" "$SRC/QuotaModel.swift" "$SRC/BrainInspector.swift" "$T/main.swift" 2> "$T/err" || { echo "no compiló:"; grep -m 5 error "$T/err"; exit 2; }
"$T/p" "$T"
