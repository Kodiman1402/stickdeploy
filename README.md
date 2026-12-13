# Kodiman's StickDeploy

Ein Fenster für alles, was man am Fire TV mit Vega OS braucht: Gerät im WLAN
finden, Entwicklermodus koppeln, VPKG installieren, starten, Live-Log
mitschreiben.

Dies ist das **eigene Repository des Werkzeugs** (SwiftUI, `swiftc` ohne
`.xcodeproj`). Im Projekt
[Kodiman's Vega IPTV Player](https://github.com/Kodiman1402/vegaiptv) liegt es
als Git-Submodul unter `tools/StickDeploy/`; dort kommen die Pakete aus
`apps/vegaiptv/build/` und `builds/`.

## Aufbau

| Pfad | Inhalt |
|---|---|
| `Sources/StickDeployApp.swift` | `@main`, Fenster 900×800 |
| `Sources/ContentView.swift` | Karten 1–3, Log, Fußzeile |
| `Sources/AppModel.swift` | Gerät, Pakete, Koppeln, Installation, Log |
| `Sources/ShellTask.swift` | `bash -c` mit Streaming, stdin zu |
| `scripts/hw-device.sh` | `list`, `discover`, `connect`, `disconnect`, `pair`, `login`, `info`, `connected`, `status` |
| `scripts/hw-deploy.sh` | `builds`, `build [--if-newer]`, `manifest`, `install`, `launch`, `log`, `state` |
| `Resources/Emblem.png` | Logo im Kopf der App und als App-Icon |

Die App ist eine dünne Hülle um die beiden Skripte: Alles, was die Oberfläche
tut, lässt sich auf der Kommandozeile nachvollziehen – der Log zeigt jeweils
den vollständigen Aufruf (`== Titel ==`, `$ bash …`, Ausgabe, `(Exit N)`).

## Voraussetzungen

- macOS 13+, Xcode Command Line Tools (`swiftc`, `sips`, `iconutil`, `lipo`)
- Vega SDK unter `~/vega` – `~/vega/env` wird von den Skripten gesourct
  (`vega`, `vda`; `vpt` nur für den App-Build im Projekt)
- Fire TV mit Vega OS im selben WLAN, Entwicklermodus aktiv

## Bauen und starten

```bash
bash build.sh            # Universal (arm64 + x86_64)
bash build.sh --arm64    # nur Apple Silicon, schneller
open StickDeploy.app
```

Es gibt kein `.xcodeproj`: `build.sh` ruft `swiftc` direkt auf und baut
`StickDeploy.app` mit `Info.plist`, Emblem und App-Icon (ad-hoc signiert).

## Projektwurzel

Gebaut, installiert und geloggt wird immer in einem Projekt (Standard:
`apps/vegaiptv`). Die Wurzel wird gefunden, indem vom Werkzeugverzeichnis
aufwärts der nächste Ordner mit `apps/vegaiptv` gesucht wird – im Projekt also
die Projektwurzel, egal ob das Werkzeug unter `tools/StickDeploy/` oder als
eigenes Repo daneben liegt. Ohne Treffer gilt das Werkzeugverzeichnis.

| Variable | Vorgabe | Bedeutung |
|---|---|---|
| `STICKDEPLOY_PROJECT` | Aufwärtssuche | Projektwurzel |
| `STICKDEPLOY_APP_DIR` | `$PROJEKT/apps/vegaiptv` | App-Quellen für `build` |
| `STICKDEPLOY_BUILDS` | `$PROJEKT/builds` | Archiv der VPKGs |
| `STICKDEPLOY_LOGDIR` | `$PROJEKT/logs/raw/hw` | Ziel der Live-Logs |
| `STICKDEPLOY_APP_ID` | `com.kodiman.vegaiptv.main` | Start-ID |
| `STICKDEPLOY_PKG_ID` | `com.kodiman.vegaiptv` | Paket-ID für die Prüfung nach der Installation |

Beispiel ohne Projekt:

```bash
STICKDEPLOY_PROJECT=/pfad/zum/projekt bash scripts/hw-deploy.sh builds
```

## Bedienung

1. **Gerät** – „Im WLAN suchen“ prüft das lokale `/24`-Netz auf offenen Port
   5555 und verbindet per `vda connect`. „Aktualisieren“ fragt
   `vega device list` erneut. „Verbinden“ nutzt die zuletzt bekannte Adresse,
   „Trennen“ löst `vda disconnect` für diese Adresse aus (bzw. für alle).
   Ist die Adresse bekannt, lässt sie sich auch **von Hand** eintragen
   (Zeile „Oder direkt verbinden“: IP und Port, leer = 5555); die Werte
   bleiben für den nächsten Start gespeichert.
2. **Koppeln (nur einmal nötig)** – am TV: Einstellungen → My Fire TV →
   Developer Options → Entwicklermodus. Der TV zeigt einen Code
   (`ABC-123`), gültig für 5 Minuten. Ohne `--vendor` fragt die Vega-CLI
   interaktiv nach dem Vendor; die App schließt stdin, damit nichts hängt –
   bei mehreren Vendors die Vendor-ID (`MABC…`) eintragen.
   „Developer-Login“ startet den Amazon-Login (`vega devmode login`): URL und
   Code erscheinen im Log, die Freigabe passiert im Browser. „Konto einrichten“
   (links daneben) öffnet die Vega-Seite von Amazon
   (`https://developer.amazon.com/vega`) – dort lässt sich das Developer-Konto
   anlegen, falls noch keins existiert.
3. **App installieren** – Paket aus `builds/` bzw. `apps/vegaiptv/build/`
   wählen (armv7 wird bevorzugt) oder „Andere Datei …“. Optionen:
   *Vorher bauen, wenn Quellen neuer sind* (`build --if-newer`),
   *Nach der Installation starten* (`launch-app`),
   *Live-Log mitschreiben* (20 s nach `logs/raw/hw/`).
4. **Log** – jede Aktion als Block: `== Titel ==`, `$ bash …`, Ausgabe,
   `(Exit N)`.

## Skripte direkt nutzen

```bash
bash scripts/hw-device.sh list
bash scripts/hw-device.sh discover
bash scripts/hw-device.sh connect 192.168.178.124
bash scripts/hw-device.sh connect 192.168.178.124 5556
bash scripts/hw-device.sh connect 192.168.178.124:5556
bash scripts/hw-device.sh disconnect
bash scripts/hw-device.sh disconnect 192.168.178.124 5556
bash scripts/hw-device.sh pair --code ABC-123 --vendor MABC1234567
bash scripts/hw-deploy.sh builds
bash scripts/hw-deploy.sh build --if-newer
bash scripts/hw-deploy.sh install --vpkg builds/vegaiptv_armv7.vpkg --launch
bash scripts/hw-deploy.sh log --seconds 20
bash scripts/hw-deploy.sh state
```

Exitcodes: `0` ok, `1` Fehler, `2` Aufruffehler, `3` kein Gerät.

## Hinweise

- **macOS fragt beim ersten Start** nach „Zugriff auf Dateien auf einem
  Wechselmedium“, wenn das Projekt auf einem externen Volume liegt
  (`/Volumes/…`). Einmal „Erlauben“ genügt; ohne Freigabe warten die
  Skript-Aufrufe und das Log bleibt leer.
- Nach jedem Neubau (`build.sh`) kann die Nachfrage erneut kommen, weil die
  App ad-hoc signiert ist.
- Der Logstream wird immer über `vega device stop-log-stream` beendet – ein
  hart abgebrochener Stream blockiert den Debug-Dienst (Lehre aus D-036 im
  Projekt).
- Die Paket-ID des Projekts steht in der App nicht fest: `install` liest die
  ID aus dem VPKG, der Start nutzt `STICKDEPLOY_APP_ID`.

## Herkunft

Das Werkzeug gab es schon einmal (SwiftUI, gleiche Bundle-ID und Optik). Es
lag im Projekt in `tools/` – und `tools/` war in `.gitignore` ausgeschlossen.
Mit dem defekten USB-Stick war der Quellcode weg: kein Rest in `~/.Trash`,
`/Applications`, Xcode-DerivedData oder Time Machine, Cline-Checkpoint leer,
`agent-host.db` 0 Bytes, VS-Code-Local-History ohne Treffer. Erhalten waren nur
die Dateiliste und die alten Preferences (`com.kodiman.stickdeploy.plist`,
Fenster 900×800).

Diese Fassung ist ein Nachbau nach dem Screenshot des alten Fensters, mit
denselben Dateinamen und derselben Aufteilung. Damit das nicht noch einmal
passiert, liegt der Quellcode jetzt in **diesem eigenen Repository** und wird
im Projekt als Submodul eingebunden.
