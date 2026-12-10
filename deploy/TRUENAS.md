# TrueNAS SCALE: ASMR Collection als Docker-App

TrueNAS SCALE runs the app as a custom Docker app. The image is built by
`.github/workflows/docker.yml` on every `vX.Y.Z` tag and pushed to
`ghcr.io/danilowitsch/asmr-collection:<tag>` (+ `:latest`).

## 1. Make the ghcr package public (once)

After the first tag push, GitHub Packages are private by default. Make them
public so TrueNAS can pull without a token:

- https://github.com/danilowitsch/asmr-collection/packages → package
  `asmr-collection` → Package settings → Change visibility → Public

(or pull with a PAT configured in TrueNAS: Apps → Settings → Registries.)

## 2. Create the app (once)

TrueNAS SCALE: **Apps → Discover Apps → ⋮ (top right) → Install via custom YAML**:

```yaml
services:
  asmr-collection:
    image: ghcr.io/danilowitsch/asmr-collection:latest
    ports:
      - "8000:8000"        # host port 8000 -> container 8000
    storage:
      data:
        type: hostPath
        # create the file beforehand on the NAS:
        #   mkdir -p /mnt/<pool>/docker/asmr && echo '{"videos": []}' > /mnt/<pool>/docker/asmr/asmr_data.json
        hostPath: /mnt/<pool>/docker/asmr/asmr_data.json
        mountPath: /app/asmr_data.json   # single-file mount: the data file
    restart: unless-stopped
```

Then open `http://<truenas-ip>:8000`.

Notes:

- The container runs **waitress** (production WSGI), not the Werkzeug dev server.
- The image includes Playwright/Firefox (x86_64), so Patreon scraping works
  fully, including Cloudflare-protected posts.
- `asmr_data.json` lives on the NAS host path — it survives container
  recreation and is your backup. Copy it away to back it up; copy a saved
  file back and restart the app to restore (no rebuild needed).

## 3. Update to a new version

TrueNAS does not auto-pull. To update: **Apps → asmr-collection → Edit**,
change the image to `ghcr.io/danilowitsch/asmr-collection:v1.0.3` (or re-pull
`:latest`), Save → the container is recreated with the new image. The data
file is untouched.

**Rollback:** edit the app again and set the previous tag (e.g. `v1.0.2`).
That's the whole fallback — images are immutable, the data file is a volume.

## 4. LAN only (recommended)

Bind the app to the NAS LAN interface or restrict with the TrueNAS firewall /
router so ports 8000 are not exposed to the internet.

## Local test of the image

```bash
docker compose up --build     # http://localhost:8000, data in ./asmr_data.json
```
