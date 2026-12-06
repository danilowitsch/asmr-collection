#!/usr/bin/env bash
#
# deploy.sh - install the latest asmr-collection release on this machine.
#
# Designed to run from cron on the Raspberry Pi (see crontab.example).
# It compares the installed VERSION with the one on GitHub master and only
# acts when they differ: download the latest release zip, unpack it over the
# app directory (the local asmr_data.json and server.log are preserved) and
# restart the server. When versions match it exits without doing anything.
#
# Configuration via environment variables:
#   APP_DIR             install directory       (default: /opt/asmr-collection)
#   REPO                GitHub repo             (default: danilowitsch/asmr-collection)
#   REMOTE_VERSION_URL  raw VERSION file URL    (default: raw.githubusercontent.com/<REPO>/master/VERSION)
#   LATEST_ZIP_URL      release asset URL       (default: github.com/<REPO>/releases/latest/download/asmr-collection.zip)
#   SERVICE_NAME        systemd unit to restart (default: asmr-collection; falls back to pkill + nohup)

set -euo pipefail

APP_DIR="${APP_DIR:-/opt/asmr-collection}"
REPO="${REPO:-danilowitsch/asmr-collection}"
REMOTE_VERSION_URL="${REMOTE_VERSION_URL:-https://raw.githubusercontent.com/${REPO}/master/VERSION}"
LATEST_ZIP_URL="${LATEST_ZIP_URL:-https://github.com/${REPO}/releases/latest/download/asmr-collection.zip}"
SERVICE_NAME="${SERVICE_NAME:-asmr-collection}"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

# fetch URL to stdout - curl if present, python3 as fallback (no apt needed)
fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$1"
    else
        python3 -c 'import sys, urllib.request; sys.stdout.write(urllib.request.urlopen(sys.argv[1]).read().decode())' "$1"
    fi
}

# download URL to file
download() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$1" -o "$2"
    else
        python3 -c 'import sys, urllib.request; urllib.request.urlretrieve(sys.argv[1], sys.argv[2])' "$1" "$2"
    fi
}

# extract zip - unzip if present, python3 zipfile as fallback
unpack() {
    if command -v unzip >/dev/null 2>&1; then
        unzip -q -o "$1" -d "$2"
    else
        python3 -m zipfile -e "$1" "$2/"
    fi
}

if [ ! -f "$APP_DIR/VERSION" ]; then
    log "ERROR: $APP_DIR/VERSION not found - install the app first (see deploy/README.md)"
    exit 1
fi

LOCAL_VERSION="$(tr -d '[:space:]' < "$APP_DIR/VERSION")"
REMOTE_VERSION="$(fetch "$REMOTE_VERSION_URL" | tr -d '[:space:]')"
log "installed version: ${LOCAL_VERSION:-<none>}, remote version: $REMOTE_VERSION"

if [ "$LOCAL_VERSION" = "$REMOTE_VERSION" ]; then
    log "already up to date - nothing to do"
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

log "downloading $LATEST_ZIP_URL"
download "$LATEST_ZIP_URL" "$TMP_DIR/asmr-collection.zip"
unpack "$TMP_DIR/asmr-collection.zip" "$TMP_DIR/extracted"

log "installing into $APP_DIR (preserving asmr_data.json and server.log)"
if command -v rsync >/dev/null 2>&1; then
    # --checksum compares content, not size+mtime (a VERSION bump like 1.0.0 ->
    # 1.0.1 has the same size and could otherwise be skipped)
    # --exclude also protects these from --delete on the receiving side:
    # local data, logs and the venv (not part of the zip) must survive deploys
    rsync -a --checksum --delete \
        --exclude 'asmr_data.json' --exclude 'server.log' --exclude 'venv/' --exclude '.venv/' \
        "$TMP_DIR/extracted/asmr-collection/" "$APP_DIR/"
else
    # fallback: plain copy, never deletes anything; the zip does not contain
    # asmr_data.json or server.log, so local files survive either way
    cp -r "$TMP_DIR/extracted/asmr-collection/." "$APP_DIR/"
fi

log "installed version $(tr -d '[:space:]' < "$APP_DIR/VERSION")"

if command -v systemctl >/dev/null 2>&1 && systemctl cat "$SERVICE_NAME" >/dev/null 2>&1; then
    log "restarting systemd service $SERVICE_NAME"
    systemctl restart "$SERVICE_NAME"
else
    log "no systemd unit '$SERVICE_NAME' found - restarting the server process directly"
    pkill -f 'waitress-serve.*server:app' 2>/dev/null || true
    pkill -f 'python3 server.py' 2>/dev/null || true
    sleep 1
    cd "$APP_DIR"
    if [ -x "$APP_DIR/venv/bin/waitress-serve" ]; then
        nohup "$APP_DIR/venv/bin/waitress-serve" --listen=0.0.0.0:8000 --threads=4 server:app >> server.log 2>&1 &
    else
        nohup python3 server.py >> server.log 2>&1 &
    fi
    log "server started (pid $!)"
fi

log "deploy finished"
