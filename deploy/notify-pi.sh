#!/usr/bin/env bash
#
# notify-pi.sh - notify the Raspberry Pi (over LAN) that a new release was
# pushed to GitHub. Runs on the dev machine, NOT on GitHub: the Pi must not
# be reachable from the internet.
#
# Usage:
#   deploy/notify-pi.sh v1.0.1          manual, explicit version
#   as git post-push hook               reads pushed refs from stdin
#   (install: cp deploy/git-hooks/post-push .git/hooks/post-push && chmod +x .git/hooks/post-push)
#
# Config: ~/.asmr-pi-notify.env  (never committed), containing:
#   PI_NOTIFY_URL=http://MonitorPi.local:9000/notify
#   PI_NOTIFY_TOKEN=<same token as deploy/notify.env on the Pi>
#
# If the notify fails, nothing breaks: the Pi's cron job (crontab.example)
# picks up the release within 15 minutes anyway.

set -euo pipefail

ENV_FILE="${NOTIFY_ENV_FILE:-$HOME/.asmr-pi-notify.env}"
if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    . "$ENV_FILE"
fi

version="${1:-}"
if [ -z "$version" ] && [ ! -t 0 ]; then
    # post-push hook mode: stdin has lines like "<sha> refs/tags/v1.0.1"
    version="$(grep -oE 'refs/tags/v[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's|refs/tags/||' || true)"
fi
if [ -z "$version" ]; then
    echo "notify-pi: no vX.Y.Z tag pushed - nothing to do"
    exit 0
fi

if [ -z "${PI_NOTIFY_URL:-}" ] || [ -z "${PI_NOTIFY_TOKEN:-}" ]; then
    echo "notify-pi: PI_NOTIFY_URL/PI_NOTIFY_TOKEN missing (expected in $ENV_FILE) - skipping, cron fallback will deploy"
    exit 0
fi

echo "notify-pi: telling $PI_NOTIFY_URL that release $version is published"
if curl -fsS -X POST "$PI_NOTIFY_URL" \
        -H 'Content-Type: application/json' \
        -H "X-Notify-Token: $PI_NOTIFY_TOKEN" \
        -d "{\"event\":\"release_published\",\"version\":\"$version\"}"; then
    echo "notify-pi: ok, deploy scheduled on the Pi"
else
    echo "notify-pi: notify failed - the Pi's cron fallback will deploy within 15 min"
fi
