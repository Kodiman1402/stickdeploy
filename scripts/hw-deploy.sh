#!/usr/bin/env bash
# Kodiman's StickDeploy - Bauen, installieren, starten und mitschreiben.
#
#   bash scripts/hw-deploy.sh builds
#       vorhandene VPKGs als TSV: pfad <TAB> arch <TAB> bytes <TAB> mtime
#       (Quellen: builds/ und apps/vegaiptv/build/*-release/, neueste zuerst)
#
#   bash scripts/hw-deploy.sh build [--no-archive] [--if-newer]
#       Release aller Architekturen bauen und nach builds/ archivieren
#
#   bash scripts/hw-deploy.sh manifest --vpkg DATEI
#       Paket-ID, Version und Architektur aus dem VPKG lesen
#
#   bash scripts/hw-deploy.sh install --vpkg DATEI [--launch] [--app ID]
#   bash scripts/hw-deploy.sh launch [--app ID]
#   bash scripts/hw-deploy.sh log [--seconds N] [--app ID]
#       Logstream mitschreiben nach logs/raw/hw/<zeitstempel>.log
#   bash scripts/hw-deploy.sh state [--app ID]
#       installiert / laeuft (Exit 0 = installiert)
#
# Projekt: naechster Vorfahr dieses Repos mit apps/vegaiptv - im Projekt also
# die Projektwurzel. STICKDEPLOY_PROJECT, STICKDEPLOY_APP_DIR,
# STICKDEPLOY_BUILDS, STICKDEPLOY_LOGDIR, STICKDEPLOY_APP_ID und
# STICKDEPLOY_PKG_ID ueberschreiben die Vorgaben.
#
# Exitcodes: 0 ok, 1 Fehler, 2 Aufruffehler, 3 kein Geraet.

set -uo pipefail

HIER="$(cd "$(dirname "$0")/.." && pwd)"     # Werkzeugwurzel: Eltern von scripts/

# Projekt finden: Das Werkzeug liegt im Projekt unter tools/StickDeploy
# (Submodul) oder als eigenes Repo daneben. Gesucht wird der naechste Vorfahr
# mit apps/vegaiptv; STICKDEPLOY_PROJECT hat Vorrang.
projekt_finden() {
  local d="$HIER" i
  for i in 1 2 3 4; do
    if [ -f "$d/apps/vegaiptv/manifest.toml" ]; then
      echo "$d"
      return 0
    fi
    d="$(dirname "$d")"
  done
  echo "$HIER"
}

BASE="${STICKDEPLOY_PROJECT:-$(projekt_finden)}"
APP_DIR="${STICKDEPLOY_APP_DIR:-$BASE/apps/vegaiptv}"
BUILDS="${STICKDEPLOY_BUILDS:-$BASE/builds}"
LOGDIR="${STICKDEPLOY_LOGDIR:-$BASE/logs/raw/hw}"
APP_ID="${STICKDEPLOY_APP_ID:-com.kodiman.vegaiptv.main}"
PKG_ID="${STICKDEPLOY_PKG_ID:-com.kodiman.vegaiptv}"

if [ -f "$HOME/vega/env" ]; then . "$HOME/vega/env" >/dev/null 2>&1; fi

geraet_da() {
  vega device is-connected >/dev/null 2>&1
}

ohne_geraet() {
  echo "[!] kein Geraet verbunden - erst koppeln/verbinden (hw-device.sh)" >&2
  exit 3
}

# --- builds -----------------------------------------------------------------
cmd_builds() {
  {
    if [ -d "$BUILDS" ]; then
      find "$BUILDS" -maxdepth 1 -name '*.vpkg' -type f 2>/dev/null
    fi
    if [ -d "$APP_DIR/build" ]; then
      find "$APP_DIR/build" -maxdepth 2 -name '*.vpkg' -type f 2>/dev/null
    fi
  } | while IFS= read -r f; do
    [ -f "$f" ] || continue
    arch="$(basename "$f" | sed -E -n 's/.*_(armv7|x86_64|aarch64)\.vpkg$/\1/p')"
    [ -n "$arch" ] || arch="?"
    bytes="$(stat -f%z "$f")"
    mtime="$(stat -f%Sm -t '%Y-%m-%dT%H:%M:%S' "$f")"
    printf '%s\t%s\t%s\t%s\n' "$f" "$arch" "$bytes" "$mtime"
  done | sort -t"$(printf '\t')" -k4,4 -r
}

cmd_build() {
  local archive=1 if_newer=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-archive) archive=0 ;;
      --if-newer) if_newer=1 ;;
      *) echo "unbekannte Option: $1" >&2; exit 2 ;;
    esac
    shift
  done
  [ -d "$APP_DIR" ] || {
    echo "[!] $APP_DIR fehlt" >&2
    echo "    Projektwurzel per STICKDEPLOY_PROJECT setzen, z. B." >&2
    echo "    STICKDEPLOY_PROJECT=/pfad/zum/projekt bash scripts/hw-deploy.sh build" >&2
    exit 1
  }

  # Bauen ist teuer (Minuten): nur wenn eine Quelle neuer ist als das Paket.
  if [ "$if_newer" -eq 1 ]; then
    local paket quelle
    paket="$(find "$APP_DIR/build" -maxdepth 2 -name '*.vpkg' -type f -exec stat -f%m {} \; 2>/dev/null | sort -n | tail -1)"
    if [ -z "$paket" ]; then
      echo "[i] noch kein Paket vorhanden - baue"
    else
      quelle="$(
        { find "$APP_DIR/src" "$APP_DIR/app" -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.js' -o -name '*.json' -o -name '*.toml' -o -name '*.png' \) 2>/dev/null
          find "$APP_DIR" -maxdepth 1 -type f \( -name 'package.json' -o -name 'manifest.toml' -o -name 'tsconfig*.json' \) 2>/dev/null
        } | while IFS= read -r f; do stat -f%m "$f" 2>/dev/null; echo; done | sort -n | tail -1
      )"
      if [ -n "$quelle" ] && [ "$quelle" -le "$paket" ]; then
        echo "[i] Quellen sind nicht neuer als das Paket - Build uebersprungen"
        return 0
      fi
      echo "[i] Quellen sind neuer als das Paket - baue"
    fi
  fi

  echo "== Release bauen =="
  ( cd "$APP_DIR" && npm run build:release ) || { echo "[!] Build fehlgeschlagen" >&2; exit 1; }
  if [ "$archive" -eq 1 ]; then
    mkdir -p "$BUILDS"
    local n=0 f
    for f in "$APP_DIR"/build/*-release/*.vpkg; do
      [ -f "$f" ] || continue
      cp -f "$f" "$BUILDS/"
      n=$((n + 1))
    done
    echo "[i] $n VPKG nach builds/ kopiert"
  fi
}

# --- Manifest ---------------------------------------------------------------
cmd_manifest() {
  local vpkg=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --vpkg) shift; vpkg="${1:-}" ;;
      *) vpkg="$1" ;;
    esac
    shift
  done
  [ -f "$vpkg" ] || { echo "[!] VPKG fehlt: --vpkg DATEI" >&2; exit 2; }
  # VPKG ist ein zstd-komprimiertes tar mit manifest.toml an der Wurzel.
  zstd -dc "$vpkg" 2>/dev/null | tar -xOf - manifest.toml 2>/dev/null |
    awk '
      /^\[package\]/ { inpkg=1; next }
      /^\[/ { inpkg=0 }
      inpkg && /^(id|version|build-number|architecture)/ { gsub(/[",]/, "", $3); print tolower($1) "=" $3 }
    '
}


# --- Installation -----------------------------------------------------------
cmd_install() {
  local vpkg="" launch=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --vpkg) shift; vpkg="${1:-}" ;;
      --launch) launch=1 ;;
      --app) shift; APP_ID="${1:-$APP_ID}" ;;
      *) vpkg="$1" ;;
    esac
    shift
  done
  [ -f "$vpkg" ] || { echo "[!] VPKG fehlt: --vpkg DATEI" >&2; exit 2; }
  geraet_da || ohne_geraet

  echo "== Installieren =="
  echo "  Paket: $(basename "$vpkg") ($(du -h "$vpkg" | cut -f1))"
  vega device install-app --packagePath "$vpkg" || { echo "[!] Installation fehlgeschlagen" >&2; exit 1; }
  vega device installed-packages 2>/dev/null | grep -F "$PKG_ID" || true

  if [ "$launch" -eq 1 ]; then
    cmd_launch
  fi
}

cmd_launch() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --app) shift; APP_ID="${1:-$APP_ID}" ;;
    esac
    shift
  done
  geraet_da || ohne_geraet
  echo "== Starten =="
  echo "  App: $APP_ID"
  vega device launch-app --appName "$APP_ID"
}

# Logstream: Lehre aus D-036 - nie hart abbrechen, immer stop-log-stream.
cmd_log() {
  local seconds=20
  while [ $# -gt 0 ]; do
    case "$1" in
      --seconds) shift; seconds="${1:-20}" ;;
      --app) shift; APP_ID="${1:-$APP_ID}" ;;
    esac
    shift
  done
  geraet_da || ohne_geraet
  mkdir -p "$LOGDIR"
  local ziel="$LOGDIR/$(date +%Y%m%d-%H%M%S).log"
  echo "== Live-Log =="
  echo "  Ziel: $ziel"

  aufraeumen() { vega device stop-log-stream >/dev/null 2>&1; }
  trap aufraeumen EXIT INT TERM

  vega device start-log-stream > "$ziel" 2>&1 &
  local pid=$!
  echo "  Stream laeuft (max. ${seconds}s)"
  vega device launch-app --appName "$APP_ID" >/dev/null 2>&1 || true

  # Taktgeber ist der Geraeteaufruf selbst (keine sleep-Schleife).
  local i=0
  while [ "$i" -lt "$seconds" ]; do
    i=$((i + 1))
    geraet_da || { echo "[!] Geraet antwortet nicht mehr" >&2; break; }
  done
  aufraeumen
  kill "$pid" >/dev/null 2>&1 || true
  wait "$pid" 2>/dev/null || true

  echo "  $(wc -l < "$ziel" | tr -d ' ') Zeilen, $(grep -c 'VEGAIPTV' "$ziel" 2>/dev/null || echo 0) VEGAIPTV-Zeilen"
  grep 'VEGAIPTV' "$ziel" 2>/dev/null | tail -15 || tail -10 "$ziel"
}

cmd_state() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --app) shift; APP_ID="${1:-$APP_ID}" ;;
    esac
    shift
  done
  geraet_da || ohne_geraet
  local instal="nein" laeuft="nein"
  vega device is-app-installed --appName "$APP_ID" >/dev/null 2>&1 && instal="ja"
  vega device is-app-running --appName "$APP_ID" >/dev/null 2>&1 && laeuft="ja"
  echo "installiert=$instal laeuft=$laeuft app=$APP_ID"
  [ "$instal" = "ja" ]
}

case "${1:-}" in
  builds) shift; cmd_builds ;;
  build) shift; cmd_build "$@" ;;
  manifest) shift; cmd_manifest "$@" ;;
  install) shift; cmd_install "$@" ;;
  launch) shift; cmd_launch "$@" ;;
  log) shift; cmd_log "$@" ;;
  state) shift; cmd_state "$@" ;;
  ""|-h|--help)
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *)
    echo "unbekannter Befehl: $1" >&2
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac
