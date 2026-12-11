import Foundation

/// Fuehrt ein Shell-Kommando aus und liefert die Ausgabe zeilenweise zurueck.
///
/// Warum eigenes Kommando statt Process direkt im View: Die Vega-CLI braucht
/// Sekunden bis Minuten (Build, Installation) - die Oberflaeche darf dabei nicht
/// blockieren. Darum laeuft alles asynchron und meldet jede Zeile einzeln.
final class ShellTask {
    private let process = Process()
    private let pipe = Pipe()
    private var onLine: ((String) -> Void)?
    private var onExit: ((Int32) -> Void)?
    private var rest = Data()

    /// Startet `bash -c <kommando>` im Projektverzeichnis.
    @discardableResult
    static func run(_ command: String,
                    cwd: URL,
                    onLine: @escaping (String) -> Void,
                    onExit: @escaping (Int32) -> Void) -> ShellTask {
        let task = ShellTask()
        task.onLine = onLine
        task.onExit = onExit
        task.start(command: command, cwd: cwd)
        return task
    }

    private func start(command: String, cwd: URL) {
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = cwd
        process.standardOutput = pipe
        process.standardError = pipe
        // stdin schliessen: kein Kommando darf auf Eingaben warten (die GUI hat
        // keine Konsole). Genau daran haengt sonst `vega devmode enable-device`.
        process.standardInput = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty { return }
            self.rest.append(data)
            while let idx = self.rest.firstIndex(of: 0x0A) {
                let lineData = self.rest[self.rest.startIndex..<idx]
                self.rest = self.rest[self.rest.index(after: idx)...]
                if let text = String(data: lineData, encoding: .utf8) {
                    self.emit(text)
                }
            }
        }

        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.pipe.fileHandleForReading.readabilityHandler = nil
            if !self.rest.isEmpty, let text = String(data: self.rest, encoding: .utf8) {
                self.emit(text)
                self.rest = Data()
            }
            let code = proc.terminationStatus
            DispatchQueue.main.async { self.onExit?(code) }
        }

        do {
            try process.run()
        } catch {
            DispatchQueue.main.async {
                self.onLine?("[!] Start fehlgeschlagen: \(error.localizedDescription)")
                self.onExit?(127)
            }
        }
    }

    private func emit(_ line: String) {
        DispatchQueue.main.async { self.onLine?(line) }
    }

    func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }
}
