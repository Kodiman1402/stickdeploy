#!/usr/bin/env bash
# Kodiman's StickDeploy - Geraetehilfe fuer Vega OS (Fire TV).
#
# Wird von StickDeploy.app aufgerufen, laesst sich aber auch direkt nutzen.
# Aufruf im Werkzeug-Repo (dort liegt scripts/ an der Wurzel):
#
#   bash scripts/hw-device.sh list                 # verbundene Geraete (vega device list)
#   bash scripts/hw-device.sh discover             # WLAN nach offenem Port 5555 absuchen
#   bash scripts/hw-device.sh connect 192.168.178.124        # Port 5555
#   bash scripts/hw-device.sh connect 192.168.178.124 5556   # anderer Port
#   bash scripts/hw-device.sh disconnect                     # alle Verbindungen trennen
#   bash scripts/hw-device.sh disconnect 192.168.178.124 [PORT]
#   bash scripts/hw-device.sh pair --code ABC-123 [--vendor MABC1234567]
#   bash scripts/hw-device.sh login                # Developer-Login (LWA)
#   bash scripts/hw-device.sh info                 # Geraeteinfo
#   bash scripts/hw-device.sh connected            # Exit 0 = verbunden
#
# Exitcodes: 0 ok, 1 Fehler, 2 Aufruffehler, 3 kein Geraet verbunden.
#
# Hintergrund: Vega OS spricht nicht Android-ADB, sondern den Vega Device
# Adapter (vda) und die Vega-CLI. `vega` kommt aus ~/vega/env, `vda` holt das
# Skript ueber `vega which vda` - so bleibt es unabhaengig von der SDK-Version.

set -uo pipefail

PORT=5555

if [ -f "$HOME/vega/env" ]; then . "$HOME/vega/env" >/dev/null 2>&1; fi

if ! command -v vega >/dev/null 2>&1; then
  echo "[!] vega nicht im PATH - fehlt ~/vega/env oder das Vega SDK?" >&2
  exit 1
fi

VDA=""
if command -v vda >/dev/null 2>&1; then
  VDA="$(command -v vda)"
else
  VDA="$(vega which vda 2>/dev/null | tail -1)"
fi

# "IP [PORT]" oder "IP:PORT" -> "IP:PORT"; ohne IP leer. Ungueltiger Port:
# Meldung auf stderr und Exit 2. Gemeinsam fuer connect und disconnect.
ziel_mit_port() {
  local ip="${1:-}" port="${2:-}" ziel pruefport
  [ -n "$ip" ] || return 0
  case "$ip" in
    *:*) ziel="$ip" ;;                       # Port steht schon dabei
    *) ziel="$ip:${port:-$PORT}" ;;
  esac
  pruefport="${ziel##*:}"
  case "$pruefport" in
    ""|*[!0-9]*) echo "[!] Port ungueltig: '$pruefport' (erlaubt 1-65535)" >&2; return 2 ;;
  esac
  if [ $((10#$pruefport)) -lt 1 ] || [ $((10#$pruefport)) -gt 65535 ]; then
    echo "[!] Port ungueltig: $pruefport (erlaubt 1-65535)" >&2
    return 2
  fi
  echo "$ziel"
}

# Verbindet per vda (TCP/IP). Ziel ist "IP" oder "IP:PORT"; ohne Port gilt
# $PORT. Ohne vda bleibt nur `vega device list`, das bei bereits bekannter
# Verbindung ebenfalls funktioniert.
connect_ip() {
  local ziel="$1"
  [ -n "$VDA" ] || return 1
  case "$ziel" in
    *:*) ;;                                  # Port steht schon dabei
    *) ziel="$ziel:$PORT" ;;
  esac
  "$VDA" connect "$ziel" >/dev/null 2>&1
}

geraete() {
  vega device list 2>&1
}

cmd_list() {
  local aus
  aus="$(geraete)"
  case "$aus" in
    ""|*"No devices found"*)
      # Wie im Vorbild nur die deutsche Zeile - "No devices found" von vega
      # waere eine Doppelung.
      echo "  keine Geräte verbunden (vega device list)" >&2
      return 3
      ;;
  esac
  echo "$aus"
  return 0
}

cmd_connected() {
  vega device is-connected >/dev/null 2>&1
}

cmd_status() {
  if cmd_connected; then
    echo "verbunden"
    return 0
  fi
  echo "kein Geraet"
  return 3
}

cmd_info() {
  if ! cmd_connected; then
    echo "kein Geraet verbunden" >&2
    return 3
  fi
  vega device info 2>&1
}

# Eigene LAN-Adresse des Macs (WLAN zuerst, dann Ethernet).
eigene_ip() {
  local iface ip
  for iface in en0 en1 en2; do
    ip="$(ipconfig getifaddr "$iface" 2>/dev/null)"
    if [ -n "$ip" ]; then
      echo "$ip"
      return 0
    fi
  done
  return 1
}

# Scannt das /24-Netz der eigenen Adresse auf offene Port 5555. Bewusst ohne
# sleep: nc liefert die Antwort selbst, xargs -P haelt den Lauf kurz (~2 s).
cmd_discover() {
  local ip net i treffer=""
  ip="$(eigene_ip)" || { echo "[!] keine LAN-Adresse gefunden" >&2; return 1; }
  net="$(echo "$ip" | cut -d. -f1-3)"
  echo "Suche im Netz $net.0/24 auf Port $PORT ..."

  treffer="$(
    for i in $(seq 1 254); do echo "$net.$i"; done |
      xargs -n1 -P 64 -I{} sh -c 'nc -z -G 1 {} '"$PORT"' >/dev/null 2>&1 && echo {}' |
      sort -t. -k4 -n
  )"

  if [ -z "$treffer" ]; then
    echo "  kein Geraet mit offenem Port $PORT gefunden"
    return 3
  fi

  # Kandidaten mit offenem Port sind noch keine Vega-Geraete: erst verbinden,
  # dann gegen `vega device list` pruefen.
  local gefunden=0
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    echo "  Port $PORT offen: $host"
    if connect_ip "$host"; then
      if cmd_connected; then
        echo "  Vega-Geraet verbunden: $host"
        gefunden=1
      else
        echo "  vda connect ok, Geraet antwortet nicht (fremdes Geraet oder Debugging aus)"
      fi
    else
      echo "  vda connect $host:$PORT fehlgeschlagen (kein Vega-Geraet?)"
    fi
  done <<< "$treffer"

  echo "--- vega device list"
  geraete
  [ "$gefunden" -eq 1 ] || return 3
  return 0
}

# Verbindet mit einer Adresse aus der Hand: connect <IP> [PORT] oder
# <IP:PORT>. Ohne Port gilt 5555 wie bei discover.
cmd_connect() {
  local ip="${1:-}" ziel rc
  [ -n "$ip" ] || { echo "[!] IP fehlt: hw-device.sh connect <IP> [PORT]" >&2; return 2; }
  ziel="$(ziel_mit_port "$@")"
  rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  if ! connect_ip "$ziel"; then
    echo "[!] vda connect $ziel fehlgeschlagen" >&2
    return 3
  fi
  echo "vda connect $ziel ok"
  # vda meldet auch dann Erfolg, wenn das Geraet schlaeft - darum nachfassen.
  if ! cmd_connected; then
    echo "[i] Geraet antwortet noch nicht."
    echo "    Stick eingeschaltet, im selben WLAN und Debugging aktiv?"
    echo "    Am TV einmal die Frage 'Debugging zulassen?' bestaetigen."
    return 3
  fi
  cmd_list
}

# Trennt die Verbindung: disconnect [IP [PORT]] oder [IP:PORT]. Ohne Adresse
# werden alle TCP/IP-Verbindungen getrennt (vda disconnect ohne Ziel).
cmd_disconnect() {
  local ziel="" rc=0
  if [ -n "${1:-}" ]; then
    ziel="$(ziel_mit_port "$@")"
    rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
  fi
  if [ -z "$VDA" ]; then
    echo "[!] vda nicht gefunden - ~/vega/env pruefen" >&2
    return 1
  fi

  if [ -n "$ziel" ]; then
    "$VDA" disconnect "$ziel" 2>&1
  else
    "$VDA" disconnect 2>&1
  fi
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "[!] vda disconnect ${ziel:-alle} fehlgeschlagen" >&2
    return 1
  fi
  echo "vda disconnect ${ziel:-alle} ok"
  # vda meldet Erfolg auch bei laengst getrennter Verbindung - Zustand pruefen.
  if cmd_connected; then
    echo "[!] Geraet ist weiterhin verbunden." >&2
    geraete >&2
    return 1
  fi
  echo "keine Geraete mehr verbunden"
  return 0
}

# Koppeln im Entwicklermodus. Ohne --vendor fragt die Vega-CLI interaktiv nach
# dem Vendor - in einer GUI gibt es keine Eingabe, darum stdin auf /dev/null:
# der Aufruf endet dann sauber mit Fehler statt zu haengen.
cmd_pair() {
  local code="" vendor=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --code) shift; code="${1:-}" ;;
      --vendor) shift; vendor="${1:-}" ;;
      -*) echo "unbekannte Option: $1" >&2; return 2 ;;
      *) code="$1" ;;
    esac
    shift
  done
  [ -n "$code" ] || { echo "[!] Code fehlt: hw-device.sh pair --code ABC-123" >&2; return 2; }

  echo "Koppeln mit Code $code${vendor:+ (Vendor $vendor)}"
  if [ -n "$vendor" ]; then
    vega devmode enable-device --code "$code" --vendor "$vendor" --json < /dev/null 2>&1
  else
    vega devmode enable-device --code "$code" --json < /dev/null 2>&1
  fi
  local rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$vendor" ]; then
    echo
    echo "[i] Mehrere Vendors registriert? Dann Vendor-ID eintragen"
    echo "    (Amazon Developer Console, Form MABC...)."
  fi
  return "$rc"
}

cmd_login() {
  vega devmode login < /dev/null 2>&1
}

# Kopfkommentar als Hilfe ausgeben - von Zeile 2 bis zur ersten Leerzeile.
hilfe() {
  sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
  list) shift; cmd_list ;;
  connected) cmd_connected ;;
  status) cmd_status ;;
  info) shift; cmd_info ;;
  discover) shift; cmd_discover ;;
  connect) shift; cmd_connect "$@" ;;
  disconnect) shift; cmd_disconnect "$@" ;;
  pair) shift; cmd_pair "$@" ;;
  login|devmode-login) shift; cmd_login ;;
  ""|-h|--help)
    hilfe
    ;;
  *)
    echo "unbekannter Befehl: $1" >&2
    hilfe >&2
    exit 2
    ;;
esac
