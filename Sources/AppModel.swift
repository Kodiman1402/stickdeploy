import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Ein Eintrag der Paketauswahl (aus `hw-deploy.sh builds`).
struct VPKG: Identifiable, Hashable {
    let path: String
    let arch: String
    let bytes: Int
    let mtime: Date

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    var sizeText: String {
        bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : "-"
    }

    var dateText: String {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f.string(from: mtime)
    }

    /// Zeile im Picker: "vegaiptv_armv7.vpkg · armv7 · 287 KB · 10.12.2026 18:13"
    var menuText: String {
        "\(name)   ·   \(arch)   ·   \(sizeText)   ·   \(dateText)"
    }
}

/// Zustand der Oberflaeche: Geraet, Pakete, Log und die Aktionen, die die
/// Skripte in `scripts/` aufrufen.
///
/// Alle Kommandos laufen ueber `bash scripts/…`, damit App und Kommandozeile
/// exakt dasselbe tun.
@MainActor
final class AppModel: ObservableObject {
    /// Verzeichnis des Werkzeugs - hier liegen `Sources/`, `scripts/` und
    /// `README.md`. In beiden Einbauformen gleich: `StickDeploy.app` liegt
    /// direkt darin (Projekt-Submodul `tools/StickDeploy/` oder eigenes Repo).
    let toolDir: URL = Bundle.main.bundleURL.deletingLastPathComponent()

    /// Wurzel des Projekts, in dem gebaut, installiert und geloggt wird.
    ///
    /// Gesucht wird der naechste Vorfahr des Werkzeugs mit `apps/vegaiptv`:
    /// im Projekt liegt das Werkzeug unter `tools/StickDeploy`, als eigenes
    /// Repo irgendwo daneben. Ohne Treffer (reiner Werkzeug-Checkout) gilt
    /// das Werkzeugverzeichnis als Projektwurzel. `STICKDEPLOY_PROJECT`
    /// ueberschreibt die Suche.
    let root: URL = AppModel.projectRoot()

    /// Nicht isoliert: laeuft schon beim Anlegen des Modells, bevor der
    /// MainActor greift (nur Dateisystem-Zugriffe, kein Zustand).
    nonisolated static func projectRoot() -> URL {
        if let env = ProcessInfo.processInfo.environment["STICKDEPLOY_PROJECT"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        let fm = FileManager.default
        var dir = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 1...5 {
            if fm.fileExists(atPath: dir.appendingPathComponent("apps/vegaiptv").path) {
                return dir
            }
            let up = dir.deletingLastPathComponent()
            if up.path == dir.path { break }
            dir = up
        }
        return Bundle.main.bundleURL.deletingLastPathComponent()
    }

    // MARK: Zustand

    @Published var log = ""
    @Published var deviceCount = 0
    @Published var deviceSerial = ""
    @Published var laufend = 0
    @Published var busyText = ""

    var busy: Bool { laufend > 0 }

    @Published var vpkgs: [VPKG] = []
    @Published var selectedPath = ""

    @Published var pairCode = ""
    @Published var vendorID = ""

    @Published var launchAfterInstall = true
    @Published var buildIfNewer = true
    @Published var writeLiveLog = false

    private var tasks: [ShellTask] = []

    var connected: Bool { deviceCount > 0 }
    var deviceStatusText: String { connected ? "Gerät verbunden: \(deviceSerial)" : "Kein Gerät verbunden." }
    var deviceFooterText: String { connected ? (deviceSerial.isEmpty ? "Gerät" : deviceSerial) : "kein Gerät" }

    var selectedVPKG: VPKG? { vpkgs.first { $0.path == selectedPath } ?? vpkgs.first }

    var canInstall: Bool { connected && selectedVPKG != nil && !busy }
    var canPair: Bool { !pairCode.trimmingCharacters(in: .whitespaces).isEmpty && !busy }
    var canConnect: Bool { !busy }

    // MARK: Log

    func appendLog(_ text: String) {
        log = log.isEmpty ? text : log + "\n" + text
        // Builds erzeugen viel Ausgabe - aeltere Zeilen kappen.
        let lines = log.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count > 3000 {
            log = lines.suffix(2000).joined(separator: "\n")
        }
    }

    func clearLog() {
        log = ""
    }

    func header() {
        appendLog("Kodiman's StickDeploy  ·  \(root.path)")
        appendLog("")
    }

    // MARK: Skripte

    /// Fuehrt ein Skript aus und schreibt Titel, Kommando, Ausgabe und Exitcode
    /// in den Log - in der Form aus dem Vorbild:
    ///
    ///     == Verbundene Geräte prüfen ==
    ///     $ bash scripts/hw-device.sh list
    ///       keine Geräte verbunden (vega device list)
    ///     (Exit 3)
    private func run(_ argumente: String,
                     titel: String,
                     busyText: String = "",
                     einruecken: Bool = true,
                     fertig: ((Int32) -> Void)? = nil) {
        let kommando = "bash \(argumente)"
        appendLog("== \(titel) ==")
        appendLog("$ \(kommando)")
        laufend += 1
        if !busyText.isEmpty { self.busyText = busyText }

        var handle: ShellTask?
        handle = ShellTask.run(kommando, cwd: root) { [weak self] line in
            guard let self else { return }
            self.appendLog(einruecken && !line.isEmpty ? "  \(line)" : line)
        } onExit: { [weak self] code in
            guard let self else { return }
            self.appendLog("(Exit \(code))")
            self.laufend = max(0, self.laufend - 1)
            if self.laufend == 0 { self.busyText = "" }
            if let handle { self.tasks.removeAll { $0 === handle } }
            fertig?(code)
        }
        if let handle { tasks.append(handle) }
    }

    /// Startreihenfolge beim Oeffnen: erst Geraet, dann Pakete. Nacheinander,
    /// weil beide dieselben Verzeichnisse lesen (und macOS beim ersten Start
    /// einmalig nach dem Zugriff auf das Projekt-Volume fragt).
    func start() {
        refreshDevices()
        if vpkgs.isEmpty { loadBuilds() }
    }

    // MARK: Geraet

    func refreshDevices() {
        run("scripts/hw-device.sh list", titel: "Verbundene Geräte prüfen") { code in
            self.deviceCount = code == 0 ? 1 : 0
            if code != 0 { self.deviceSerial = "" }
        }
    }

    func discover() {
        run("scripts/hw-device.sh discover",
            titel: "Im WLAN suchen (Port 5555)",
            busyText: "Suche Geräte im WLAN …") { code in
            self.deviceCount = code == 0 ? 1 : 0
        }
    }

    /// Verbindet mit der bekannten Adresse; ohne Eintrag wird zuerst gesucht.
    func connect() {
        let host = knownHost()
        if host.isEmpty {
            appendLog("== Verbinden ==")
            appendLog("  keine Adresse bekannt - erst „Im WLAN suchen“ ausführen.")
            appendLog("")
            discover()
            return
        }
        run("scripts/hw-device.sh connect \(host)",
            titel: "Verbinden mit \(host)",
            busyText: "Verbinde mit \(host) …") { code in
            self.deviceCount = code == 0 ? 1 : 0
            if code == 0 { self.deviceSerial = host }
        }
    }

    /// Adresse fuer „Verbinden“: zuletzt bekannte, sonst aus dem Log gelesen
    /// (`192.168.x.x:5555` in der Ausgabe von discover/list).
    private func knownHost() -> String {
        if !deviceSerial.isEmpty { return deviceSerial }
        let muster = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d{1,3}){3})(?::5555)?"#)
        let bereich = NSRange(log.startIndex..., in: log)
        guard let treffer = muster?.matches(in: log, range: bereich).last,
              let r = Range(treffer.range(at: 1), in: log) else { return "" }
        return String(log[r])
    }

    func pair() {
        let code = pairCode.trimmingCharacters(in: .whitespaces)
        let vendor = vendorID.trimmingCharacters(in: .whitespaces)
        var args = "scripts/hw-device.sh pair --code \(shellQuote(code))"
        if !vendor.isEmpty { args += " --vendor \(shellQuote(vendor))" }
        run(args, titel: "Koppeln (Entwicklermodus)", busyText: "Koppeln …") { _ in
            self.pairCode = ""
        }
    }

    func developerLogin() {
        run("scripts/hw-device.sh login", titel: "Developer-Login (Amazon)")
    }

    // MARK: Pakete

    func loadBuilds() {
        var zeilen: [String] = []
        laufend += 1
        var handle: ShellTask?
        handle = ShellTask.run("bash scripts/hw-deploy.sh builds", cwd: root) { line in
            zeilen.append(line)
        } onExit: { [weak self] _ in
            guard let self else { return }
            self.laufend = max(0, self.laufend - 1)
            if let handle { self.tasks.removeAll { $0 === handle } }
            let liste = Self.parseBuilds(zeilen)
            self.vpkgs = liste
            if self.selectedPath.isEmpty || !liste.contains(where: { $0.path == self.selectedPath }) {
                self.selectedPath = Self.preferred(liste)?.path ?? ""
            }
        }
        if let handle { tasks.append(handle) }
    }

    /// Bevorzugt armv7 - das ist die Architektur des Fire-TV-Sticks.
    static func preferred(_ liste: [VPKG]) -> VPKG? {
        liste.first { $0.arch == "armv7" } ?? liste.first
    }

    static func parseBuilds(_ zeilen: [String]) -> [VPKG] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return zeilen.compactMap { zeile -> VPKG? in
            let teile = zeile.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard teile.count >= 4, let bytes = Int(teile[2]) else { return nil }
            return VPKG(path: teile[0], arch: teile[1], bytes: bytes, mtime: f.date(from: teile[3]) ?? Date())
        }
    }

    /// „Andere Datei …“ - eine beliebige VPKG von der Platte waehlen.
    func chooseOtherFile() {
        let panel = NSOpenPanel()
        panel.title = "VPKG wählen"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = root.appendingPathComponent("builds")
        if let typ = UTType(filenameExtension: "vpkg") {
            panel.allowedContentTypes = [typ]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let eintrag = VPKG(path: url.path, arch: "-", bytes: 0, mtime: Date())
        if !vpkgs.contains(where: { $0.path == eintrag.path }) {
            vpkgs.insert(eintrag, at: 0)
        }
        selectedPath = eintrag.path
    }

    // MARK: Installieren

    func installAndLaunch() {
        guard selectedVPKG != nil else { return }
        if buildIfNewer {
            // Das Skript baut nur, wenn eine Quelldatei neuer ist als das Paket.
            run("scripts/hw-deploy.sh build --if-newer",
                titel: "Quellen prüfen und ggf. bauen",
                busyText: "Prüfe Quellen …") { code in
                guard code == 0 else {
                    self.appendLog("[!] Build fehlgeschlagen - Installation abgebrochen")
                    return
                }
                self.loadBuilds()
                self.installNow()
            }
        } else {
            installNow()
        }
    }

    private func installNow() {
        guard let vpkg = selectedVPKG else { return }
        var args = "scripts/hw-deploy.sh install --vpkg \(shellQuote(vpkg.path))"
        if launchAfterInstall { args += " --launch" }
        run(args, titel: "Installieren", busyText: "Installiere \(vpkg.name) …") { code in
            guard code == 0, self.writeLiveLog else { return }
            self.streamLog()
        }
    }

    func streamLog() {
        run("scripts/hw-deploy.sh log --seconds 20", titel: "Live-Log (20 s)", busyText: "Log läuft …")
    }

    func buildNow() {
        run("scripts/hw-deploy.sh build", titel: "Release bauen", busyText: "Baue Release …") { code in
            if code == 0 { self.loadBuilds() }
        }
    }

    // MARK: Dateien

    func openBuildsFolder() {
        let ordner = root.appendingPathComponent("builds")
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        NSWorkspace.shared.open(ordner)
    }

    func openGuide() {
        NSWorkspace.shared.open(toolDir.appendingPathComponent("README.md"))
    }

    private func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

