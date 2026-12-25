import AppKit
import SwiftUI

/// Autoactualización del widget, estilo winturbo: la app trae embebido el SHA/fecha del commit
/// con que se buildeó (version.json, escrito por make-app.sh). Al abrir la pestaña Cerebro consulta
/// `commits/main` de GitHub; si el repo avanzó, ofrece un botón que hace `git ff origin/main` +
/// `install.sh` COMPLETO (widget + cerebro, igual que Linux → sin asimetría) y relanza. El botón "🩹
/// Curar cerebro global" queda como el self-heal SIN git pull (reinstala el cerebro empaquetado en el
/// app). El clon a actualizar se RESUELVE localmente (ver resolveClonePath): la ruta embebida es la
/// del build —en un .app precompilado en CI, la del runner, que no existe en la Mac—, así que se
/// prefiere el clon de instalación local (~/.cortex). FAIL-OPEN: sin red / sin version.json /
/// sin clon local → no molesta (el botón invita a actualizar a mano).
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    @Published var updateAvailable = false
    @Published var updating = false
    @Published var localShort = "?"
    @Published var remoteShort = "?"
    @Published var message: String? = nil
    /// true si podemos auto-actualizar (hay clon en disco); si no, el botón invita a hacerlo a mano.
    @Published var canSelfUpdate = false
    /// Versión LEGIBLE que auto-incrementa ("<PREFIJO>.<count>", campo `version` de version.json).
    /// nil en builds viejos sin el campo — no rompe la detección de update (esa va por `sha`).
    @Published var localVersion: String? = nil
    /// Fecha del build (prefijo YYYY-MM-DD del campo `date`); nil si falta.
    @Published var builtAt: String? = nil

    /// El escape REAL para una máquina que no puede auto-actualizar (build vieja sin fallback #322,
    /// clon corrupto, etc.): migra `~/.claude-brain`→`~/.cortex`, alinea a origin/main y reinstala.
    /// Ni `install.sh` ni `install-brain.sh` a secas migran el clon — SOLO bootstrap.sh lo hace.
    static let bootstrapOneLiner =
        "curl -fsSL https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.sh | bash"

    /// Ruta del clon que SÍ encontramos en disco (para mostrarla en el mensaje "a mano"), aunque no
    /// sirva para auto-actualizar (p.ej. le falta macos/install.sh). Preferimos el nombre VIEJO
    /// (~/.claude-brain) porque es la señal de que el usuario no migró el renombre; si no
    /// existe, mostramos ~/.cortex. "" si no hay ningún clon visible.
    @Published var discoveredClonePath = ""

    /// Mensaje "actualiza a mano" HONESTO: el one-liner real de bootstrap (no `git pull && ./install.sh`,
    /// que no migra el clon) + la ruta descubierta cuando la hay, para que el usuario sepa DÓNDE está
    /// parado antes de correrlo.
    var manualUpdateHint: String {
        let where_ = discoveredClonePath.isEmpty ? "" : " (tu clon: \(discoveredClonePath))"
        return "No puedo auto-actualizar\(where_). Corre en tu terminal:\n\(Self.bootstrapOneLiner)"
    }

    private var repoPath = ""
    private var localDate: Date? = nil
    private var lastCheck: Date? = nil
    private static let slug = "unjordi/cortex"

    private func loadLocal() {
        guard repoPath.isEmpty,
              let url = Bundle.main.resourceURL?.appendingPathComponent("version.json"),
              let data = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        localShort = o["sha"] ?? "?"
        localDate = o["date"].flatMap { ISO8601DateFormatter().date(from: $0) }
        // Fail-open: campos nuevos ausentes en builds viejos → nil (no rompe la detección por sha).
        localVersion = (o["version"]?.isEmpty == false) ? o["version"] : nil
        builtAt = (o["date"]?.isEmpty == false) ? o["date"].map { String($0.prefix(10)) } : nil
        // La ruta EMBEBIDA (o["repo"]) es la del BUILD; en un .app precompilado en CI es la del runner
        // (/Users/runner/work/...) que NO existe en la Mac del usuario → antes canSelfUpdate quedaba
        // false y el botón caía a "actualiza a mano". Resolvemos el clon de instalación LOCAL.
        repoPath = Self.resolveClonePath(embedded: o["repo"] ?? "")
        canSelfUpdate = !repoPath.isEmpty
        discoveredClonePath = Self.discoverClonePathForDisplay()
    }

    /// Para el mensaje "a mano": ¿hay ALGÚN clon visible en disco, aunque no sirva para auto-actualizar?
    /// Nombre viejo primero (es la señal de "te quedaste en el rename"), luego el canónico.
    private static func discoverClonePathForDisplay() -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        if let env = ProcessInfo.processInfo.environment["CLAUDE_BRAIN_DIR"], !env.isEmpty,
           fm.fileExists(atPath: env) { return env }
        let old = home + "/.claude-brain"
        if fm.fileExists(atPath: old) { return old }
        let new = home + "/.cortex"
        if fm.fileExists(atPath: new) { return new }
        return ""
    }

    /// Clon local para auto-actualizar. Prefiere el embebido si EXISTE aquí (build local), luego
    /// $CLAUDE_BRAIN_DIR, luego ~/.cortex (el clon oculto que siembra el bootstrap), y como FALLBACK
    /// el nombre viejo ~/.claude-brain (pre-rename): mid-migración claude-brain→cortex el clon aún
    /// puede estar bajo el nombre viejo, y sin este fallback el widget no lo hallaba → canSelfUpdate
    /// quedaba false → "actualiza a mano", justo cuando el update es el que MIGRA el clon a ~/.cortex
    /// (círculo vicioso). Con el fallback: el ⬆ funciona sobre ~/.claude-brain y el install.sh migra.
    /// Devuelve "" si ninguno tiene macos/install.sh → sin auto-update (el botón invita a hacerlo a mano).
    private static func resolveClonePath(embedded: String) -> String {
        let fm = FileManager.default
        var candidates: [String] = []
        if !embedded.isEmpty { candidates.append(embedded) }
        if let env = ProcessInfo.processInfo.environment["CLAUDE_BRAIN_DIR"], !env.isEmpty { candidates.append(env) }
        candidates.append(fm.homeDirectoryForCurrentUser.path + "/.cortex")
        candidates.append(fm.homeDirectoryForCurrentUser.path + "/.claude-brain")   // fallback pre-rename
        for c in candidates where fm.fileExists(atPath: c + "/macos/install.sh") { return c }
        return ""
    }

    /// Publica el `~/.claude/masters.json` LOCAL + los respaldos de sesiones al folder de sync configurado,
    /// invocando el script COMPARTIDO `brain/sesiones-master/publicar-roster.sh` del clon (una sola
    /// implementación; los 3 widgets la llaman — Opción A, 2026-10-14). Se dispara en el ciclo de chequeo de
    /// versión ("que en los ciclos de actualización del widget … copie el masters.json Y los respaldos … al
    /// folder configurado" — Jordi). Fire-and-forget detached, FAIL-OPEN: sin clon/script → no hace nada.
    /// Resuelve su propio clon (NO reusa `resolveClonePath`, que exige `macos/install.sh`): aquí basta el
    /// script.
    static func publishRoster(clone: String) {
        let fm = FileManager.default
        let rel = "/brain/sesiones-master/publicar-roster.sh"
        var dir = clone
        if dir.isEmpty || !fm.fileExists(atPath: dir + rel) {
            let home = fm.homeDirectoryForCurrentUser.path
            let cands = [ProcessInfo.processInfo.environment["CLAUDE_BRAIN_DIR"] ?? "",
                         home + "/.cortex", home + "/.claude-brain"]
            dir = cands.first { !$0.isEmpty && fm.fileExists(atPath: $0 + rel) } ?? ""
        }
        guard !dir.isEmpty else { return }
        let script = dir + rel
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        // single-quote la ruta (los clones no traen comillas); nohup → sobrevive a que la vista termine.
        p.arguments = ["-lc", "nohup bash '\(script)' >/dev/null 2>&1 &"]
        try? p.run()
    }

    /// Chequea GitHub como mucho 1×/15 min (evita el rate-limit anónimo). Fire-and-forget desde la vista.
    func checkIfStale() async {
        loadLocal()
        if let lc = lastCheck, Date().timeIntervalSince(lc) < 900 { return }   // < 15 min → no re-consulta
        lastCheck = Date()
        Self.publishRoster(clone: repoPath)   // en el MISMO ciclo de chequeo de versión (Opción A / Jordi)
        await check()
    }

    /// Chequeo FORZADO por acción explícita del usuario (botón ↻): SALTA el throttle de 15 min. El
    /// throttle protege a los chequeos automáticos (tab/timer) del rate-limit anónimo; un clic
    /// deliberado sí puede consultar. Paridad: KDE forceRefresh y Windows OnRefresh hacen lo mismo.
    func forceCheck() async {
        loadLocal()
        lastCheck = Date()
        await check()
    }

    private func check() async {
        guard localShort != "?" else { return }   // sin version.json (build viejo) → no molesta
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.slug)/commits/main")!)
        req.timeoutInterval = 6
        req.setValue("cortex", forHTTPHeaderField: "User-Agent")   // GitHub lo exige
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fullSha = root["sha"] as? String else { return }   // fail-open
        let remoteDate = ((root["commit"] as? [String: Any])?["committer"] as? [String: Any])?["date"] as? String
        let rDate = remoteDate.flatMap { ISO8601DateFormatter().date(from: $0) }
        // Novedad = commit distinto Y (si tenemos fechas) más reciente que el buildeado.
        let differs = !fullSha.hasPrefix(localShort)
        let newer = (localDate == nil || rDate == nil) ? true : (rDate! > localDate!.addingTimeInterval(2))
        remoteShort = String(fullSha.prefix(7))
        updateAvailable = differs && newer
    }

    /// Lo que corre el botón ⬆, desprendido (nohup: sobrevive a que la app se cierre). `checkout -B main
    /// origin/main` alinea el clon aunque esté en otra rama o con commits locales; lo que haya sin commitear
    /// queda en un stash. Si el fetch o el checkout fallan no se mata nada: la app sigue viva.
    /// - Candado con PID, fuera de ~/.cortex: crearlo ahí adentro hacía existir ~/.cortex y el clon viejo ya no migraba.
    /// - Solo el clon con el nombre viejo (~/.claude-brain) se muda a ~/.cortex; un clon propio se queda en su sitio.
    /// - Mata al widget por `pgrep … | grep -vx $$`: un `pkill -f` se encontraría a sí mismo en su línea de comandos.
    /// La prueba src/pruebas/boton-actualizar.test.sh corre este comando contra un origen local.
    nonisolated static func comandoActualizar(clon: String) -> String {
        let script = """
        sleep 1
        LK="$HOME/Library/Caches/cortex/.updating"; mkdir -p "${LK%/*}"
        if ! mkdir "$LK" 2>/dev/null; then
          if kill -0 "$(cat "$LK/pid" 2>/dev/null)" 2>/dev/null; then echo "update ya en curso — abortando el 2o"; exit 0; fi
          rm -rf "$LK"; mkdir "$LK" || { echo "no pude tomar el lock"; exit 0; }
        fi
        echo $$ > "$LK/pid"; trap 'rm -rf "$LK"' EXIT
        DIR=\(comillas(clon)); CANON="$HOME/.cortex"
        [ "$DIR" = "$HOME/.claude-brain" ] && [ ! -e "$CANON" ] && mv "$DIR" "$CANON"
        [ -d "$CANON/.git" ] && DIR="$CANON"
        cd "$DIR" && git fetch origin --quiet || exit 1
        git stash push -u -m pre-widget-update >/dev/null 2>&1 || true
        git checkout -B main origin/main || exit 1
        pgrep -f "Cortex Widget.app/Contents/MacOS/Cortex" 2>/dev/null | grep -vx $$ | xargs kill 2>/dev/null
        bash "$DIR/macos/install.sh"
        """
        return "nohup bash -lc \(comillas(script)) >/tmp/cortex-update.log 2>&1 &"
    }
    private nonisolated static func comillas(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Jala lo último y reinstala TODO (widget + cerebro), luego relanza — `install.sh` COMPLETO, igual
    /// que el botón de Linux (SIN `--no-brain`): un botón = un one-stop, sin asimetría entre OS. Detacha
    /// el proceso (nohup) para que sobreviva a que la app se cierre, y sale para que install.sh abra la nueva.
    func runUpdate() {
        guard canSelfUpdate, !repoPath.isEmpty else {
            message = manualUpdateHint
            return
        }
        updating = true; message = nil
        let cmd = Self.comandoActualizar(clon: repoPath)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-lc", cmd]
        do { try p.run() } catch { updating = false; message = "no pude lanzar el update"; return }
        // Éxito → el script mata esta app y abre la nueva (nunca llega el fallback). Fracaso → a los
        // 60 s reseteamos el estado y avisamos (el árbol quedó intacto).
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, self.updating else { return }
            self.updating = false
            self.message = "el update no completó (revisa /tmp/cortex-update.log)"
        }
    }
}
