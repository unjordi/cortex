import SwiftUI

/// Estado de instalación de una pieza del cerebro, leído de la realidad (`~/.claude`).
enum BrainStatus {
    case installed        // global: script presente + cableado, o norma/skill presente
    case presentNotWired  // global: el script existe pero NO está cableado en settings.json
    case absent           // global: se esperaba y no está

    // El detalle al tocar distingue los 3 casos por `label`; el color y el símbolo son binarios: verde = bien,
    // rojo = falta algo (sin cablear y ausente se ven igual: se cura).
    var symbol: String {
        switch self {
        case .installed:       return "checkmark.circle.fill"
        case .presentNotWired: return "exclamationmark.circle.fill"
        case .absent:          return "exclamationmark.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .installed:       return Color(hex: "#3aa76d")
        case .presentNotWired: return Color(hex: "#dc3545")
        case .absent:          return Color(hex: "#dc3545")
        }
    }
    /// Texto de ayuda al expandir la pieza.
    var label: String {
        switch self {
        case .installed:       return "instalado + cableado en tu ~/.claude"
        case .presentNotWired: return "el script existe pero NO está cableado en settings.json"
        case .absent:          return "no instalado en tu ~/.claude"
        }
    }
}

/// Una pieza del árbol del cerebro.
struct BrainItem {
    let emoji: String
    let name: String
    let desc: String
    let event: String   // evento que lo dispara (chip al expandir)
    let detail: String
}

/// Un nivel del árbol con sus piezas. `tipo` dice cómo se sabe si están: "hook", "norma" o "skill".
struct BrainTier {
    let tipo: String
    let emoji: String
    let title: String
    let color: Color
    let subtitle: String
    let items: [BrainItem]
}

/// Qué piezas hay y sus textos: el catálogo que install-brain dejó en esta máquina o, si no hay, el del cerebro
/// empaquetado en el app. Los {CLAVE:valor} de los textos se cambian por la configuración vigente (env de settings.json).
enum BrainCatalog {
    static func load(claude: URL, paquete: URL?, env: [String: Any]) -> [BrainTier] {
        let rutas = [claude.appendingPathComponent("catalogo-cerebro.json"),
                     paquete?.appendingPathComponent("brain/catalogo.json")]
        for u in rutas.compactMap({ $0 }) {
            guard let txt = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let tiers = parse(txt, env: env)
            if !tiers.isEmpty { return tiers }
        }
        return []
    }

    static func parse(_ txt: String, env: [String: Any]) -> [BrainTier] {
        guard let data = txt.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let niveles = root["niveles"] as? [[String: Any]] else { return [] }
        return niveles.compactMap { n in
            let s = { (k: String) in fill(n[k] as? String ?? "", env) }
            let tipo = s("tipo")
            guard tipo != "agente" else { return nil }   // los agentes integrados solo se muestran en Linux
            let items = (n["items"] as? [[String: Any]] ?? []).map { i -> BrainItem in
                let f = { (k: String) in fill(i[k] as? String ?? "", env) }
                return BrainItem(emoji: f("emoji"), name: f("name"), desc: f("desc"), event: f("event"), detail: f("detail"))
            }
            return BrainTier(tipo: tipo, emoji: s("emoji"), title: s("title"), color: Color(hex: s("color")),
                             subtitle: s("subtitle"), items: items)
        }
    }

    private static let rx = try! NSRegularExpression(pattern: #"\{([A-Z0-9_]+):([^{}]*)\}"#)

    static func fill(_ txt: String, _ env: [String: Any]) -> String {
        var out = txt
        for m in rx.matches(in: txt, range: NSRange(txt.startIndex..., in: txt)).reversed() {
            guard let todo = Range(m.range, in: out), let k = Range(m.range(at: 1), in: txt), let d = Range(m.range(at: 2), in: txt) else { continue }
            let v = env[String(txt[k])].map { "\($0)" } ?? ""
            out.replaceSubrange(todo, with: v.isEmpty ? String(txt[d]) : v)
        }
        return out
    }
}

/// Evidencia real leída de `~/.claude` en un instante dado. Puro I/O de lectura, tolerante a fallos.
struct BrainState {
    var presentHooks: Set<String> = []   // basenames sin .sh en ~/.claude/hooks
    var wiredHooks: Set<String> = []      // basenames referenciados en settings.json
    var hasNorms: Bool = false            // ~/.claude/CLAUDE.md trae el marcador BEGIN cortex
    var skills: Set<String> = []          // subcarpetas de ~/.claude/skills con SKILL.md
    var extras: [String] = []             // hooks cableados que no están en el catálogo conocido
    var version: String? = nil            // sello de ~/.claude/.brain-version línea 1 (install-brain.sh); nil si no está
    var versionDate: String? = nil        // fecha de instalación (línea 2 del sello); nil en sellos viejos de 1 línea
    var scannedAt: Date = Date()

    var tiers: [BrainTier] = []           // el catálogo, con los textos ya rellenados

    /// Estado de una pieza contra la evidencia leída.
    func status(_ name: String, _ tipo: String) -> BrainStatus {
        switch tipo {
        case "hook":
            let p = presentHooks.contains(name), w = wiredHooks.contains(name)
            return p && w ? .installed : (p ? .presentNotWired : .absent)
        case "norma": return hasNorms ? .installed : .absent
        default: return skills.contains(name) ? .installed : .absent
        }
    }

    /// Las piezas de un nivel que se muestran y cuentan: una skill, solo si está instalada (una retirada no lo está).
    func live(_ tier: BrainTier) -> [BrainItem] {
        tier.tipo == "skill" ? tier.items.filter { skills.contains($0.name) } : tier.items
    }

    /// Cuántas piezas hay y cuántas están activas. Lo usan el recuadro de salud, el 🩹 del riel y la barra.
    var health: (active: Int, total: Int) {
        let all = tiers.flatMap { t in live(t).map { status($0.name, t.tipo) } }
        return (all.filter { $0 == .installed }.count, all.count)
    }
    var globalMissing: Int { tiers.isEmpty ? 1 : health.total - health.active }
    var isComplete: Bool { globalMissing == 0 }
}

/// Lee `~/.claude` y arma un `BrainState`. Todo el I/O es de LECTURA y fail-safe (si algo falta,
/// esa pieza queda como ausente en vez de romper). Así la pestaña Cerebro refleja la realidad.
enum BrainInspector {
    static func inspect(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        paquete: URL? = Bundle.main.resourceURL) -> BrainState {
        var st = BrainState()
        let fm = FileManager.default
        let claude = home.appendingPathComponent(".claude")

        // (1) Hooks presentes: *.sh en ~/.claude/hooks
        let hooksDir = claude.appendingPathComponent("hooks")
        if let items = try? fm.contentsOfDirectory(atPath: hooksDir.path) {
            for f in items where f.hasSuffix(".sh") {
                st.presentHooks.insert(String(f.dropLast(3)))
            }
        }

        // (2) Hooks cableados: basenames referenciados en los comandos de settings.json
        let settings = claude.appendingPathComponent("settings.json")
        let root = (try? Data(contentsOf: settings)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if let hooks = root?["hooks"] as? [String: Any] {
            var commands: [String] = []
            for (_, entriesAny) in hooks {
                guard let entries = entriesAny as? [[String: Any]] else { continue }
                for entry in entries {
                    guard let hs = entry["hooks"] as? [[String: Any]] else { continue }
                    for h in hs { if let c = h["command"] as? String { commands.append(c) } }
                }
            }
            let rx = try? NSRegularExpression(pattern: #"/hooks/([A-Za-z0-9._-]+)\.sh"#)
            for c in commands {
                let range = NSRange(c.startIndex..., in: c)
                rx?.enumerateMatches(in: c, range: range) { m, _, _ in
                    if let m, let r = Range(m.range(at: 1), in: c) {
                        st.wiredHooks.insert(String(c[r]))
                    }
                }
            }
        }

        // (3) Normas: instaladas por el marcador de inyección, O presentes por contenido (escritas a
        //     mano). Ambas gobiernan de verdad → cuentan como activas (doc=realidad: reflejamos el
        //     efecto real, no solo si pasaron por install-brain.sh).
        let claudeMd = claude.appendingPathComponent("CLAUDE.md")
        if let txt = try? String(contentsOf: claudeMd, encoding: .utf8) {
            st.hasNorms = txt.contains("BEGIN cortex")
                || txt.contains("Definición de \"LISTO\"")
                || txt.contains("reflejo de la realidad")
        }

        // (4) Skills: subcarpetas de ~/.claude/skills con un SKILL.md
        let skillsDir = claude.appendingPathComponent("skills")
        if let dirs = try? fm.contentsOfDirectory(atPath: skillsDir.path) {
            for d in dirs {
                let skillFile = skillsDir.appendingPathComponent(d).appendingPathComponent("SKILL.md")
                if fm.fileExists(atPath: skillFile.path) { st.skills.insert(d) }
            }
        }

        // (5) Versión instalada: sello ~/.claude/.brain-version (lo estampa install-brain.sh). Contrato
        //     de 2 líneas: L1 = versión "<PREFIJO>.<count>", L2 = fecha "YYYY-MM-DD". Back-compat de
        //     LECTURA: si el sello trae 1 sola línea (formato viejo) → versión = L1, fecha = nil.
        //     Fail-safe: ausente/vacío → nil y la UI simplemente no muestra versión.
        let versionFile = claude.appendingPathComponent(".brain-version")
        if let raw = try? String(contentsOf: versionFile, encoding: .utf8) {
            let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if let v = lines.first, !v.isEmpty { st.version = v }
            if lines.count >= 2, !lines[1].isEmpty { st.versionDate = lines[1] }
        }

        // (6) Catálogo, y los hooks cableados que no están en él
        st.tiers = BrainCatalog.load(claude: claude, paquete: paquete, env: root?["env"] as? [String: Any] ?? [:])
        let known = Set(st.tiers.filter { $0.tipo == "hook" }.flatMap { $0.items.map(\.name) })
        st.extras = st.wiredHooks.subtracting(known).sorted()

        st.scannedAt = Date()
        return st
    }
}
