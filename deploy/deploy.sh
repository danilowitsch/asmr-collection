#!/usr/bin/env bash
#
# deploy.sh - install the latest asmr-collection release on this machine.
#
# Modes:
#   deploy.sh                 normal update: compare installed VERSION with the
#                             one on GitHub master; on mismatch download the
#                             latest release zip, BACK UP the current install,
#                             install (preserving asmr_data.json, server.log,
#                             venv/ and backups/) and restart the server.
#                             No-op when versions match.
#   deploy.sh --rollback [file]
#                             restore a previous backup (default: newest in
#                             $APP_DIR/backups) and restart the server.
#
# Triggered by: cron (fallback, see crontab.example) or by the notify
# receiver (notify_receiver.py) via `systemctl start asmr-deploy.service`.
#
# Configuration via environment variables:
#   APP_DIR             install directory       (default: /opt/asmr-collection)
#   REPO                GitHub repo             (default: danilowitsch/asmr-collection)
#   REMOTE_VERSION_URL  raw VERSION file URL    (default: raw.githubusercontent.com/<REPO>/master/VERSION)
#   LATEST_ZIP_URL      release asset URL       (default: github.com/<REPO>/releases/latest/download/asmr-collection.zip)
#   SERVICE_NAME        systemd unit to restart (default: asmr-collection; falls back to pkill + nohup)
#   KEEP_BACKUPS        number of backups to keep (default: 3)

set -euo pipefail

APP_DIR="${APP_DIR:-/opt/asmr-collection}"
REPO="${REPO:-danilowitsch/asmr-collection}"
REMOTE_VERSION_URL="${REMOTE_VERSION_URL:-https://raw.githubusercontent.com/${REPO}/master/VERSION}"
LATEST_ZIP_URL="${LATEST_ZIP_URL:-https://github.com/${REPO}/releases/latest/download/asmr-collection.zip}"
SERVICE_NAME="${SERVICE_NAME:-asmr-collection}"
KEEP_BACKUPS="${KEEP_BACKUPS:-3}"
BACKUP_DIR="$APP_DIR/backups"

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

# install a directory (containing the app at its root) over $APP_DIR,
# preserving local data, logs, venv and backups
install_over() {
    local src="$1"
    if command -v rsync >/dev/null 2>&1; then
        # --checksum compares content, not size+mtime (a VERSION bump like
        # 1.0.0 -> 1.0.1 has the same size and could otherwise be skipped)
        rsync -a --checksum --delete \
            --exclude 'asmr_data.json' --exclude 'server.log' \
            --exclude 'venv/' --exclude '.venv/' --exclude 'backups/' \
            "$src" "$APP_DIR/"
    else
        # fallback: plain copy, never deletes anything; the source does not
        # contain asmr_data.json / server.log / venv / backups
        cp -r "$src". "$APP_DIR/"
    fi
}

restart_server() {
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
}

backup_current() {
    local version="$1"
    mkdir -p "$BACKUP_DIR"
    local f="$BACKUP_DIR/backup-${version}-$(date +%Y%m%d-%H%M%S).tar.gz"
    tar -czf "$f" -C "$APP_DIR" \
        --exclude='./venv' --exclude='./.venv' --exclude='./asmr_data.json' \
        --exclude='./server.log' --exclude='./backups' .
    log "backup of version $version saved: $f"
    # keep only the newest KEEP_BACKUPS backups
    ls -1t "$BACKUP_DIR"/backup-*.tar.gz 2>/dev/null | tail -n +"$((KEEP_BACKUPS + 1))" | xargs -r rm -f
}

do_rollback() {
    local backup="${1:-}"
    if [ -z "$backup" ]; then
        backup="$(ls -1t "$BACKUP_DIR"/backup-*.tar.gz 2>/dev/null | head -1 || true)"
    fi
    if [ -z "$backup" ] || [ ! -f "$backup" ]; then
        log "ERROR: no backup found (looked in $BACKUP_DIR)"
        exit 1
    fi
    log "rolling back to $backup"
    ROLLBACK_TMP="$(mktemp -d)"
    trap 'rm -rf "$ROLLBACK_TMP"' EXIT
    tar -xzf "$backup" -C "$ROLLBACK_TMP"
    install_over "$ROLLBACK_TMP/"
    restart_server
    log "rollback finished - installed version is now $(tr -d '[:space:]' < "$APP_DIR/VERSION")"
}

# ---------- main ----------

if [ "${1:-}" = "--rollback" ]; then
    do_rollback "${2:-}"
    exit 0
fi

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

backup_current "$LOCAL_VERSION"

log "installing into $APP_DIR (preserving asmr_data.json, server.log, venv/, backups/)"
install_over "$TMP_DIR/extracted/asmr-collection/"

log "installed version $(tr -d '[:space:]' < "$APP_DIR/VERSION")"
restart_server
log "deploy finished"
