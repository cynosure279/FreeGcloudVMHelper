#!/usr/bin/env bash
set -euo pipefail
for c in git node corepack gcloud python3; do command -v "$c" >/dev/null || { echo "Missing $c; see README prerequisites." >&2; exit 1; }; done
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
read -r -p 'GCP project ID: ' PROJECT
read -r -p 'GCE VM name: ' VM
read -r -p 'GCE zone: ' ZONE
read -r -p 'Website domain (for Astro canonical URLs): ' DOMAIN
[[ -n "$PROJECT$VM$ZONE$DOMAIN" ]] || { echo 'All fields are required.' >&2; exit 2; }
[[ "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]] || { echo 'Enter a valid hostname such as blog.example.com.' >&2; exit 2; }
NODE_MAJOR=$(node -p 'Number(process.versions.node.split(".")[0])')
[[ "$NODE_MAJOR" -ge 20 ]] || { echo 'Fuwari needs Node.js 20 or newer.' >&2; exit 1; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
git clone --depth 1 https://github.com/saicaca/fuwari.git "$TMP/fuwari"
python3 - "$TMP/fuwari/astro.config.mjs" "$DOMAIN" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text()
s, n = re.subn(r'site:\s*"[^"]+"', f'site: "https://{sys.argv[2]}/"', s, count=1)
if n != 1:
    raise SystemExit('Could not identify the official Fuwari site setting; no build performed.')
p.write_text(s)
PY
cd "$TMP/fuwari"
corepack pnpm install --frozen-lockfile
corepack pnpm build
[[ -d dist ]] || { echo 'Astro build did not create dist/.' >&2; exit 1; }
cp LICENSE dist/LICENSE
tar -C dist -czf "$TMP/fuwari-dist.tar.gz" .
gcloud compute scp "$TMP/fuwari-dist.tar.gz" "$VM:~/fuwari-dist.tar.gz" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet
gcloud compute ssh "$VM" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet --command='sudo DEBIAN_FRONTEND=noninteractive apt-get update && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y nginx && sudo install -d -m 0755 /var/www/fuwari && sudo tar -xzf ~/fuwari-dist.tar.gz -C /var/www/fuwari && printf "%s\n" "server {" "  listen 127.0.0.1:8080;" "  server_name _;" "  root /var/www/fuwari;" "  index index.html;" "  location / { try_files \$uri \$uri/ =404; }" "  location ~* \.(?:css|js|jpg|jpeg|gif|png|ico|svg|webp|woff2?)\$ { expires 30d; add_header Cache-Control \"public, immutable\"; }" "}" | sudo tee /etc/nginx/sites-available/fuwari >/dev/null && sudo ln -sfn /etc/nginx/sites-available/fuwari /etc/nginx/sites-enabled/fuwari && sudo nginx -t && sudo systemctl enable --now nginx && sudo systemctl reload nginx && rm -f ~/fuwari-dist.tar.gz'
echo 'Official Fuwari static site deployed at 127.0.0.1:8080.'
echo 'Use the Cloudflare Tunnel menu module with this origin to publish it over IPv4/HTTPS.'
