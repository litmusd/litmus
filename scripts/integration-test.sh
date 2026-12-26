#!/usr/bin/env bash
# Optional workspace checks only. Never fetch, publish, start a server or mutate bots.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."

check_snapshot() {
  local owner=$1 consumer=$2 schema=$3
  if ! cmp "$owner/proto/$schema" "$consumer/proto/$schema"; then
    echo "Snapshot differs: review $consumer/proto/README.md before updating" >&2
    exit 1
  fi
  echo "Identical: $schema ($owner -> $consumer)"
}

check_snapshot litmus-server litmus-engine litmus/server/v1/server.proto
check_snapshot litmus-engine litmus-controller litmus/engine/v1/engine.proto

case ${1:-} in
  '') exit 0 ;;
  --live) ;;
  *) echo "Usage: $0 [--live]" >&2; exit 2 ;;
esac

python3 - <<'PY'
import http.client
import json
import os

port = int(os.environ.get('LITMUS_TEST_PORT', '8080'))
token = os.environ.get('LITMUS_API_TOKEN')
if not token:
    raise SystemExit('Set LITMUS_API_TOKEN for the running local controller')


def get(path, status=200, authenticated=True):
    headers = {'Authorization': f'Bearer {token}'} if authenticated else {}
    conn = http.client.HTTPConnection('127.0.0.1', port, timeout=5)
    try:
        conn.request('GET', path, headers=headers)
        response = conn.getresponse()
        if response.status != status:
            raise SystemExit(f'{path}: expected {status}, got {response.status}')
        return json.load(response)
    finally:
        conn.close()


if get('/healthz', authenticated=False).get('status') != 'ok':
    raise SystemExit('Controller health check failed')
get('/api/v1/engine', 401, authenticated=False)
info = get('/api/v1/engine')
bots = get('/api/v1/bots')['bots']
if not info['version'] or not isinstance(bots, list):
    raise SystemExit('Invalid engine response')
print('Engine', info['version'], 'attached bots:', len(bots))
PY
