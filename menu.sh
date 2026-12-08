#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "$0")" && pwd)
while true; do
  cat <<'MENU'

GCP + Cloudflare modular deployer
  1) Create a low-cost GCE dual-stack VM (no public IPv4)
  2) Add Cloudflare IPv4 ingress to an existing local service
  3) Review IPv4 egress with WARP (guided; no automatic connect)
  4) Full proxy bootstrap shortcut (creates VM + Tunnel + Xray)
  5) Deploy the official Astro/Fuwari static website
  0) Exit
MENU
  read -r -p 'Select: ' choice || exit 0
  case "$choice" in
    1) "$ROOT/modules/create-vm.sh" ;;
    2) "$ROOT/modules/cloudflare-tunnel-deploy.sh" ;;
    3) "$ROOT/modules/warp-egress.sh" ;;
    4) "$ROOT/modules/xray-deploy.sh" ;;
    5) "$ROOT/modules/fuwari-deploy.sh" ;;
    0) exit 0 ;;
    *) echo 'Enter 0-5.' ;;
  esac
done
