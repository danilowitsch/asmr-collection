# Deployment (Raspberry Pi, no database)

The app is a Flask server + static frontend with one local JSON data file
(`asmr_data.json`, untracked). Deployment is package-based: a GitHub Actions
workflow (`.github/workflows/release.yml`) builds a zip on every version tag
and attaches it to a GitHub release. A cron job on the Pi checks the remote
`VERSION` and, only when it changed, downloads the latest zip and restarts the
server.

## Releasing a new version

```bash
echo "1.0.1" > VERSION
git add VERSION && git commit -m "Bump version to 1.0.1"
git tag v1.0.1 && git push origin master v1.0.1
```

The `Release` workflow then publishes `asmr-collection.zip` under
`https://github.com/danilowitsch/asmr-collection/releases/latest/download/asmr-collection.zip`.
Within one cron interval the Pi picks it up automatically.

## One-time setup on the Raspberry Pi

```bash
# 1. System packages - optional! deploy.sh falls back to python3 (urllib/zipfile)
#    and cp when curl/unzip/rsync are missing, so on a minimal/broken-apt Pi
#    you can skip this step entirely. If apt works, install them anyway:
sudo apt update && sudo apt install -y python3-pip python3-venv unzip rsync curl

# 2. Install the app into /opt/asmr-collection (initial install = download the latest zip)
sudo mkdir -p /opt/asmr-collection
cd /tmp
curl -fsSL -o asmr-collection.zip \
  https://github.com/danilowitsch/asmr-collection/releases/latest/download/asmr-collection.zip
sudo unzip -q -o asmr-collection.zip -d /tmp/asmr-initial
sudo cp -r /tmp/asmr-initial/asmr-collection/. /opt/asmr-collection/

# 3. Python dependencies (venv)
cd /opt/asmr-collection
python3 -m venv venv
venv/bin/pip install -r requirements.txt
# NOTE: do NOT install requirements-optional.txt (playwright) on a 32-bit Pi -
# it has no armhf wheels. The server runs fine without it.

# 4. Run the server as a systemd service (waitress WSGI server, no dev-server warning)
sudo cp deploy/asmr-collection.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now asmr-collection
sudo systemctl status asmr-collection   # should be active (running), http://<pi-ip>:8000
# local development on a desktop still works with: python3 server.py

# 5. Scheduler: check for updates every 15 minutes
crontab -e   # paste the line from deploy/crontab.example
```

Notes:

- `deploy/deploy.sh` preserves the Pi's local `asmr_data.json` and `server.log`
  (the release zip never contains them - see `.gitattributes`).
- If the systemd unit is absent, the script falls back to `pkill -f 'python3 server.py'`
  + `nohup` restart.
- Override locations via env vars: `APP_DIR`, `REPO`, `REMOTE_VERSION_URL`,
  `LATEST_ZIP_URL`, `SERVICE_NAME`.
- Deploy log: `~/asmr-deploy.log`.
