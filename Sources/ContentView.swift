import SwiftUI

/// Farben und Maße aus dem Vorbild-Fenster (dunkles Panel-Layout).
enum Theme {
    static let bg = Color(red: 0.129, green: 0.137, blue: 0.153)        // #212327
    static let card = Color(red: 0.169, green: 0.180, blue: 0.204)      // #2B2E34
    static let field = Color(red: 0.114, green: 0.122, blue: 0.137)     // #1D1F23
    static let stroke = Color.white.opacity(0.07)
    static let accent = Color(red: 0.184, green: 0.478, blue: 0.965)    // #2F7AF6
    static let text = Color(red: 0.925, green: 0.933, blue: 0.945)
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.38)
    static let ok = Color(red: 0.204, green: 0.780, blue: 0.349)        // #34C759
    static let radius: CGFloat = 12
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var fokus: Feld?

    enum Feld: Hashable { case code, vendor, ip, port }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            kopf

            GeraetPanel(fokus: $fokus)
            KoppelnPanel(fokus: $fokus)
            InstallPanel()
            LogPanel()
                .frame(maxHeight: .infinity)

            fusszeile
        }
        .padding(18)
        .frame(minWidth: 860, minHeight: 760)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .onAppear {
            if model.log.isEmpty { model.header() }
            model.start()
        }
    }

    private var kopf: some View {
        HStack(alignment: .center, spacing: 14) {
            emblem
            VStack(alignment: .leading, spacing: 2) {
                Text("Kodiman's StickDeploy")
                    .font(.system(size: 24, weight: .semibold))
                Text("Fire TV mit Vega OS finden, koppeln, installieren")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            Button("Anleitung") { model.openGuide() }
                .buttonStyle(.bordered)
            Button("builds/") { model.openBuildsFolder() }
                .buttonStyle(.bordered)
        }
    }

    /// Emblem aus dem Bundle; fehlt es (z. B. im Rohbau), zeigt die App ein
    /// System-Symbol statt einer Lücke.
    private var emblem: some View {
        Group {
            if let url = Bundle.main.url(forResource: "Emblem", withExtension: "png"),
               let bild = NSImage(contentsOf: url) {
                Image(nsImage: bild).resizable().scaledToFit()
            } else {
                Image(systemName: "app.connected.to.app.below.fill")
                    .resizable().scaledToFit().padding(8)
                    .foregroundStyle(Theme.accent)
            }
        }
        .frame(width: 52, height: 52)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
    }

    private var fusszeile: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.connected ? Theme.ok : Theme.faint)
                .frame(width: 9, height: 9)
            Text(model.deviceStatusText)
                .font(.system(size: 12))
                .foregroundStyle(model.connected ? Theme.text : Theme.dim)
            Spacer()
            Text(model.deviceFooterText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.faint)
        }
        .padding(.top, 2)
    }
}

/// Karte mit Nummer/Titel im Kopf.
struct PanelBox<Content: View, Trailing: View>: View {
    let titel: String
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(titel).font(.system(size: 14, weight: .semibold))
                Spacer()
                trailing
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.stroke))
    }
}

extension PanelBox where Trailing == EmptyView {
    init(titel: String, @ViewBuilder content: () -> Content) {
        self.init(titel: titel, content: content, trailing: { EmptyView() })
    }
}

/// Zweizeiliger Hinweis unter einem Abschnitt.
struct Hinweis: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.faint)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 1 · Gerät

struct GeraetPanel: View {
    @EnvironmentObject var model: AppModel
    var fokus: FocusState<ContentView.Feld?>.Binding

    var body: some View {
        PanelBox(titel: "1 · Gerät") {
            HStack(spacing: 8) {
                Button {
                    model.discover()
                } label: {
                    Label("Im WLAN suchen", systemImage: "wifi")
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)

                Button {
                    model.refreshDevices()
                } label: {
                    Label("Aktualisieren", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)

                Button {
                    model.connect()
                } label: {
                    Label("Verbinden", systemImage: "link")
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)

                Button {
                    model.disconnect()
                } label: {
                    Label("Trennen", systemImage: "wifi.slash")
                }
                .buttonStyle(.bordered)
                .disabled(model.busy || !model.connected)

                Spacer()
            }

            HStack(spacing: 8) {
                Text("Oder direkt verbinden:")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                TextField("IP-Adresse, z. B. 192.168.178.124", text: $model.manualHost)
                    .textFieldStyle(.roundedBorder)
                    .focused(fokus, equals: .ip)
                    .frame(width: 230)
                    .onSubmit { if model.canConnectManual { model.connectManual() } }

                Text("Port")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)

                TextField("5555", text: $model.manualPort)
                    .textFieldStyle(.roundedBorder)
                    .focused(fokus, equals: .port)
                    .frame(width: 64)
                    .onChange(of: model.manualPort) { neu in
                        // Nur Ziffern, höchstens fünf Stellen.
                        let ziffern = String(neu.filter(\.isNumber).prefix(5))
                        if ziffern != neu { model.manualPort = ziffern }
                    }
                    .onSubmit { if model.canConnectManual { model.connectManual() } }

                Button {
                    model.connectManual()
                } label: {
                    Label("Direkt verbinden", systemImage: "bolt.horizontal.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(!model.canConnectManual)

                if !model.manualPortValid {
                    Text("Port 1–65535")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.faint)
                }

                Spacer()
            }

            Text(model.connected ? "Gerät verbunden: \(model.deviceSerial.isEmpty ? "ja" : model.deviceSerial)" : "Noch kein Gerät.")
                .font(.system(size: 12.5))
                .foregroundStyle(model.connected ? Theme.ok : Theme.dim)

            Hinweis(text: "„Im WLAN suchen“ prüft das lokale Netz auf Port 5555. Der Stick muss eingeschaltet und im selben WLAN sein. Alternativ IP und Port von Hand eintragen - die Werte bleiben für den nächsten Start gespeichert.")
        }
    }
}

// MARK: - 2 · Koppeln

struct KoppelnPanel: View {
    @EnvironmentObject var model: AppModel
    var fokus: FocusState<ContentView.Feld?>.Binding

    var body: some View {
        PanelBox(titel: "2 · Koppeln (nur einmal nötig)") {
            Hinweis(text: "Am Fire TV: Einstellungen → My Fire TV → Developer Options → Entwicklermodus. Der TV zeigt einen Code, gültig für 5 Minuten.")

            HStack(spacing: 8) {
                TextField("Code vom TV, z. B. ABC-123", text: $model.pairCode)
                    .textFieldStyle(.roundedBorder)
                    .focused(fokus, equals: .code)
                    .frame(width: 240)
                    .onSubmit { if model.canPair { model.pair() } }

                TextField("Vendor-ID (optional)", text: $model.vendorID)
                    .textFieldStyle(.roundedBorder)
                    .focused(fokus, equals: .vendor)
                    .frame(width: 190)
                    .onSubmit { if model.canPair { model.pair() } }

                Button("Koppeln") { model.pair() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(!model.canPair)

                Spacer()

                Button {
                    model.openDeveloperAccount()
                } label: {
                    Label("Konto einrichten", systemImage: "person.badge.key")
                }
                .buttonStyle(.bordered)
                .help("Amazon-Developer-Konto für Vega OS anlegen - öffnet developer.amazon.com im Browser")

                Button("Developer-Login") { model.developerLogin() }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }
        }
    }
}

// MARK: - 3 · App installieren

struct InstallPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        PanelBox(titel: "3 · App installieren") {
            HStack(spacing: 8) {
                Picker("", selection: $model.selectedPath) {
                    if model.vpkgs.isEmpty {
                        Text("kein Paket gefunden").tag("")
                    }
                    ForEach(model.vpkgs) { paket in
                        Text(paket.menuText).tag(paket.path)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(model.busy || model.vpkgs.isEmpty)

                Button("Andere Datei …") { model.chooseOtherFile() }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }

            VStack(alignment: .leading, spacing: 7) {
                Toggle("Vorher bauen, wenn Quellen neuer sind", isOn: $model.buildIfNewer)
                Toggle("Nach der Installation starten", isOn: $model.launchAfterInstall)
                Toggle("Live-Log mitschreiben (logs/raw/hw/)", isOn: $model.writeLiveLog)
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12.5))

            HStack(spacing: 10) {
                Button {
                    model.installAndLaunch()
                } label: {
                    Label("Installieren & starten", systemImage: "arrow.down.circle.fill")
                        .frame(minWidth: 150)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)
                .disabled(!model.canInstall)

                Text(hinweis)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)

                Spacer()
            }
        }
    }

    private var hinweis: String {
        if model.busy { return model.busyText.isEmpty ? "läuft …" : model.busyText }
        if model.vpkgs.isEmpty { return "Kein Paket gefunden - „builds/“ prüfen oder bauen." }
        if !model.connected { return "Zuerst ein Gerät auswählen." }
        return model.selectedVPKG?.menuText ?? ""
    }
}

// MARK: - Log

struct LogPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Log").font(.system(size: 14, weight: .semibold))
                Spacer()
                if model.busy {
                    Text(model.busyText.isEmpty ? "läuft …" : model.busyText)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                }
                Button("Leeren") { model.clearLog() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.log.isEmpty || model.busy)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(model.log.isEmpty ? " " : model.log)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.text.opacity(0.92))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    Color.clear.frame(height: 1).id("ende")
                }
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.field))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.stroke))
                .onChange(of: model.log) { _ in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("ende", anchor: .bottom)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.stroke))
    }
}

