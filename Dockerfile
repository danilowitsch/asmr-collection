# syntax=docker/dockerfile:1
# ASMR Video Collection - production image (waitress WSGI, no dev server)
#
# Build (TrueNAS x86_64 / any linux/amd64,arm64):
#   docker build -t ghcr.io/danilowitsch/asmr-collection:latest .
# Lean variant without playwright (cloudscraper fallback only):
#   docker build --build-arg INSTALL_PLAYWRIGHT=false -t asmr-collection:lean .

FROM python:3.12-slim-bookworm

ARG INSTALL_PLAYWRIGHT=true

WORKDIR /app

COPY requirements.txt requirements-optional.txt ./
RUN pip install --no-cache-dir -r requirements.txt

# Real browser for Cloudflare-protected scraping (Patreon). Only possible on
# x86_64/arm64 - skip with --build-arg INSTALL_PLAYWRIGHT=false on 32-bit ARM.
# libatomic1 must be installed first: the playwright driver (node) needs it
# even to start, before "install --with-deps" can pull the rest.
RUN if [ "$INSTALL_PLAYWRIGHT" = "true" ]; then \
        apt-get update \
        && apt-get install -y --no-install-recommends libatomic1 \
        && pip install --no-cache-dir playwright \
        && playwright install --with-deps firefox \
        && rm -rf /var/lib/apt/lists/*; \
    fi

COPY server.py index.html VERSION ./
COPY scripts/ scripts/
COPY styles/ styles/

# Data file is mounted as a volume in production; placeholder for local runs
RUN echo '{"videos": []}' > /app/asmr_data.json

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/api/ping')" || exit 1

# waitress instead of the Werkzeug dev server (no "development server" warning)
CMD ["waitress-serve", "--listen=0.0.0.0:8000", "--threads=4", "server:app"]
