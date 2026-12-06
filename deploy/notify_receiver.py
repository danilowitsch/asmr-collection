#!/usr/bin/env python3
"""
Release-notify receiver for the Raspberry Pi (stdlib only, no apt packages).

GitHub's release workflow POSTs here after publishing a release:

    POST /notify
    X-Notify-Token: <NOTIFY_TOKEN>
    {"event": "release_published", "version": "1.0.1", ...}

On a valid token the receiver triggers `systemctl start asmr-deploy.service`
(a oneshot unit running deploy/deploy.sh). Invalid/missing token -> 403.

Run via deploy/asmr-collection-notify.service (reads NOTIFY_TOKEN from
deploy/notify.env). Without reachable GitHub->Pi connection the cron job
(deploy/crontab.example) remains as fallback and picks up releases anyway.
"""

import json
import os
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(os.environ.get('NOTIFY_PORT', '9000'))
TOKEN = os.environ.get('NOTIFY_TOKEN', '')
DEPLOY_UNIT = os.environ.get('DEPLOY_UNIT', 'asmr-deploy.service')


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != '/notify':
            return self._send(404, {'error': 'not found'})
        if not TOKEN or self.headers.get('X-Notify-Token') != TOKEN:
            return self._send(403, {'error': 'invalid or missing token'})
        length = int(self.headers.get('Content-Length') or 0)
        raw = self.rfile.read(length) if length else b'{}'
        try:
            data = json.loads(raw or b'{}')
        except json.JSONDecodeError:
            return self._send(400, {'error': 'invalid json'})
        try:
            subprocess.run(['systemctl', 'start', DEPLOY_UNIT], check=True)
        except Exception as e:
            return self._send(500, {'error': f'failed to trigger {DEPLOY_UNIT}: {e}'})
        print(f'notify accepted: {data}', flush=True)
        self._send(200, {'status': 'deploy scheduled', 'release': data.get('version')})

    def log_message(self, *args):  # keep the journal clean
        pass


if __name__ == '__main__':
    if not TOKEN:
        sys.exit('NOTIFY_TOKEN environment variable is required (see deploy/notify.env)')
    print(f'notify receiver listening on 0.0.0.0:{PORT}/notify', flush=True)
    HTTPServer(('0.0.0.0', PORT), Handler).serve_forever()
