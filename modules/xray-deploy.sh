#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
echo 'This shortcut provisions a new VM and configures the Xray + Tunnel stack together.'
echo 'For existing VMs, use the independent service modules and follow the README.'
exec "$ROOT/modules/proxy-full-bootstrap.sh"
