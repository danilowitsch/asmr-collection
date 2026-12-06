# Deployment (Raspberry Pi, no database, LAN-only notify)

The app is a Flask server + static frontend with one local JSON data file
(`asmr_data.json`, untracked). Releases are zip packages built by GitHub
Actions (`.github/workflows/release.yml`) on every version tag.

Update flow (no inbound traffic from the internet - the Pi is NOT reachable
from GitHub):

```
dev machine: git tag v1.0.1 && git push origin master v1.0.1
     |  post-push hook -> deploy/notify-pi.sh --(LAN)--> Pi:9000/notify
     |                                                        |
     v                                                 notify_receiver.py
GitHub Actions: build zip + release                          |
                                                           v
                                              systemctl start asmr-deploy.service
                                              -> deploy.sh: backup, install, restart
fallback: cron on the Pi checks VERSION every 15 min (crontab.example)
rollback: deploy.sh --rollback [backup.tar.gz]
```

## Releasing a new version (dev machine)

```bash
echo "1.0.1" > VERSION
git add VERSION && git commit -m "Bump version to 1.0.1"
git tag v1.0.1 && git push origin master v1.0.1
# the post-push hook automatically notifies the Pi (see below);
# manual alternative: deploy/notify-pi.sh v1.0.1
```

If the notify fails, the Pi's cron job deploys the release within 15 min anyway.

## Dev-machine setup (once)

```bash
# 1. hook that notifies the Pi after every pushed tag
cp deploy/git-hooks/post-push .git/hooks/post-push && chmod +x .git/hooks/post-push

# 2. LAN config (NOT in the repo):
cat > ~/.asmr-pi-notify.env <<'EOF'
PI_NOTIFY_URL=http://MonitorPi.local:9000/notify
PI_NOTIFY_TOKEN=<shared secret>
EOF
chmod 600 ~/.asmr-pi-notify.env
```

## One-time setup on the Raspberry Pi

```bash
# 1. System packages - optional! deploy.sh falls back to python3 (urllib/zipfile)
#    and cp when curl/unzip/rsync are missing. If apt works, install them anyway:
sudo apt update && sudo apt install -y python3-pip python3-venv unzip rsync curl

# 2. Install the app into /opt/asmr-collection (initial install = latest zip)
sudo mkdir -p /opt/asmr-collection
curl -fsSL -o /tmp/asmr-collection.zip \
  https://github.com/danilowitsch/asmr-collection/releases/latest/download/asmr-collection.zip
sudo unzip -q -o /tmp/asmr-collection.zip -d /tmp/asmr-initial
sudo cp -r /tmp/asmr-initial/asmr-collection/. /opt/asmr-collection/

# 3. Python dependencies (venv). Do NOT install requirements-optional.txt
#    (playwright) on a 32-bit Pi - no armhf wheels; server falls back to requests.
cd /opt/asmr-collection
python3 -m venv venv
venv/bin/pip install -r requirements.txt

# 4. Services: app (waitress), notify receiver, deploy oneshot
sudo cp deploy/asmr-collection.service /etc/systemd/system/
sudo cp deploy/asmr-collection-notify.service /etc/systemd/system/
sudo cp deploy/asmr-deploy.service /etc/systemd/system/
# shared secret for the notify receiver (must match ~/.asmr-pi-notify.env on the dev machine):
sudo cp deploy/notify.env.example deploy/notify.env
sudo sed -i "s/NOTIFY_TOKEN=change-me/NOTIFY_TOKEN=<shared secret>/" deploy/notify.env
sudo chmod 600 deploy/notify.env
sudo systemctl daemon-reload
sudo systemctl enable --now asmr-collection asmr-collection-notify
sudo systemctl status asmr-collection asmr-collection-notify   # both active, http://<pi-ip>:8000

# 5. Fallback scheduler: check VERSION every 15 minutes
crontab -e   # paste the line from deploy/crontab.example
```

## Day-to-day operations on the Pi

```bash
# manual deploy (same as what the notify/cron triggers)
sudo systemctl start asmr-deploy.service        # or: sudo deploy/deploy.sh

# rollback to the newest backup (or a specific one)
sudo /opt/asmr-collection/deploy/deploy.sh --rollback
sudo /opt/asmr-collection/deploy/deploy.sh --rollback /opt/asmr-collection/backups/backup-1.0.0-20261206-221500.tar.gz

# inspect
ls -t /opt/asmr-collection/backups/              # available backups (last 3 kept)
sudo systemctl status asmr-collection
journalctl -u asmr-collection -f                 # app log
journalctl -u asmr-collection-notify -f          # notify receiver log
```

Notes:

- Every deploy first saves a backup of the current install to
  `/opt/asmr-collection/backups/` (only the newest 3 are kept). venv,
  `asmr_data.json`, `server.log` and `backups/` are never touched by
  deploys or rollbacks.
- `deploy/deploy.sh` needs only python3 + coreutils (curl/unzip/rsync optional).
- Deploy log (cron path): `~/asmr-deploy.log`.
