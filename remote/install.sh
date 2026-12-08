#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $EUID -ne 0 ]]; then echo 'Run as root.' >&2; exit 1; fi
if [[ ${1:-} != --config ]]; then echo 'Usage: install.sh --config /root/deploy.json' >&2; exit 2; fi
CFG=$2
command -v jq >/dev/null
DOMAIN=$(jq -r .domain "$CFG")
V6_HOST=$(jq -r .v6_host "$CFG")
WS_HOST=$(jq -r .ws_host "$CFG")
SUB_HOST=$(jq -r .sub_host "$CFG")
WS_PATH=$(jq -r .ws_path "$CFG")
SUB_PATH=$(jq -r .sub_path "$CFG")
TUNNEL_TOKEN=$(jq -r .tunnel_token "$CFG")
ZONE_ID=$(jq -r .zone_id "$CFG")
AAAA_RECORD_ID=$(jq -r .aaaa_record_id "$CFG")
DNS_TOKEN=$(jq -r .dns_token "$CFG")

if [[ -z "$TUNNEL_TOKEN" || "$TUNNEL_TOKEN" == null ]]; then echo 'Missing tunnel token.' >&2; exit 1; fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl gnupg jq python3 python3-cryptography

# Install cloudflared from Cloudflare's signed package repository.
install -d -m 0755 /usr/share/keyrings
curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg | gpg --dearmor --yes -o /usr/share/keyrings/cloudflare-main.gpg
printf '%s\n' 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared bookworm main' >/etc/apt/sources.list.d/cloudflared.list
apt-get update
apt-get install -y cloudflared

# Install Xray from its upstream maintained installer.
bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install

KEYS=$(python3 - <<'PY'
import base64, json, secrets, uuid
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, NoEncryption, PrivateFormat, PublicFormat
def b64(data): return base64.urlsafe_b64encode(data).decode().rstrip('=')
k = X25519PrivateKey.generate()
print(json.dumps({
  'uuid': str(uuid.uuid4()),
  'private_key': b64(k.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())),
  'public_key': b64(k.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)),
  'short_id': secrets.token_hex(8),
}))
PY
)
UUID=$(jq -r .uuid <<<"$KEYS")
PRIVATE_KEY=$(jq -r .private_key <<<"$KEYS")
PUBLIC_KEY=$(jq -r .public_key <<<"$KEYS")
SHORT_ID=$(jq -r .short_id <<<"$KEYS")

install -d -m 0700 /etc/cloudflared
printf '%s' "$TUNNEL_TOKEN" >/etc/cloudflared/tunnel-token
chmod 0600 /etc/cloudflared/tunnel-token
cloudflared service install "$TUNNEL_TOKEN"
printf 'CF_ZONE_ID=%s\nCF_RECORD_ID=%s\nCF_HOSTNAME=%s\nCF_API_TOKEN=%s\n' \
  "$ZONE_ID" "$AAAA_RECORD_ID" "$V6_HOST" "$DNS_TOKEN" >/etc/proxy-dns-updater.env
chmod 0600 /etc/proxy-dns-updater.env
rm -f /etc/cloudflared/tunnel-token "$CFG"

cat >/usr/local/sbin/update-proxy-ipv6-dns.py <<'PY'
#!/usr/bin/env python3
import ipaddress, json, os, urllib.error, urllib.request

meta = 'http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/ipv6s'
req = urllib.request.Request(meta, headers={'Metadata-Flavor': 'Google'})
with urllib.request.urlopen(req, timeout=5) as r:
    values = [line.strip().split('/')[0] for line in r.read().decode().splitlines() if line.strip()]
if not values:
    raise SystemExit('No IPv6 address found in GCE metadata')
address = str(ipaddress.IPv6Address(values[0]))
zone, record, hostname, token = (os.environ[k] for k in ('CF_ZONE_ID','CF_RECORD_ID','CF_HOSTNAME','CF_API_TOKEN'))
url = f'https://api.cloudflare.com/client/v4/zones/{zone}/dns_records/{record}'
data = json.dumps({'type':'AAAA','name':hostname,'content':address,'ttl':1,'proxied':False}).encode()
req = urllib.request.Request(url, data=data, method='PATCH', headers={'Authorization':f'Bearer {token}','Content-Type':'application/json'})
try:
    with urllib.request.urlopen(req, timeout=15) as r:
        result = json.loads(r.read())
except urllib.error.HTTPError as e:
    raise SystemExit(f'Cloudflare DNS update failed: HTTP {e.code}')
if not result.get('success'):
    raise SystemExit('Cloudflare DNS update failed')
PY
chmod 0750 /usr/local/sbin/update-proxy-ipv6-dns.py
cat >/etc/systemd/system/update-proxy-ipv6-dns.service <<'UNIT'
[Unit]
Description=Keep direct IPv6 AAAA in sync with GCE metadata
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
EnvironmentFile=/etc/proxy-dns-updater.env
ExecStart=/usr/local/sbin/update-proxy-ipv6-dns.py
UNIT
cat >/etc/systemd/system/update-proxy-ipv6-dns.timer <<'UNIT'
[Unit]
Description=Check direct IPv6 DNS every 10 minutes
[Timer]
OnBootSec=60s
OnUnitActiveSec=10min
Unit=update-proxy-ipv6-dns.service
[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now update-proxy-ipv6-dns.timer

install -d -m 0750 /usr/local/etc/xray
jq -n \
  --arg uuid "$UUID" --arg privateKey "$PRIVATE_KEY" --arg shortId "$SHORT_ID" \
  --arg wsPath "/$WS_PATH" \
  '{log:{loglevel:"warning"},inbounds:[
    {listen:"::",port:443,protocol:"vless",settings:{clients:[{id:$uuid,flow:"xtls-rprx-vision"}],decryption:"none"},streamSettings:{network:"raw",security:"reality",realitySettings:{show:false,dest:"www.microsoft.com:443",xver:0,serverNames:["www.microsoft.com"],privateKey:$privateKey,shortIds:[$shortId]}}},
    {listen:"127.0.0.1",port:18080,protocol:"vless",settings:{clients:[{id:$uuid}],decryption:"none"},streamSettings:{network:"ws",security:"none",wsSettings:{path:$wsPath}}}
  ],outbounds:[{protocol:"freedom"},{protocol:"blackhole","tag":"blocked"}]}' \
  >/usr/local/etc/xray/config.json
chmod 0640 /usr/local/etc/xray/config.json
systemctl enable --now xray

# Subscription endpoint is loopback-only; Cloudflare Tunnel is its only public path.
groupadd --system proxy-meter 2>/dev/null || true
install -d -m 0750 -o root -g proxy-meter /var/lib/proxy-meter
install -d -m 0750 -o nobody -g nogroup /opt/proxy-subscription
jq -n \
  --arg domain "$DOMAIN" --arg v6host "$V6_HOST" --arg wshost "$WS_HOST" \
  --arg uuid "$UUID" --arg publicKey "$PUBLIC_KEY" --arg shortId "$SHORT_ID" \
  --arg wsPath "/$WS_PATH" --arg subPath "$SUB_PATH" \
  '{domain:$domain,v6_host:$v6host,ws_host:$wshost,uuid:$uuid,public_key:$publicKey,short_id:$shortId,ws_path:$wsPath,sub_path:$subPath}' \
  >/opt/proxy-subscription/config.json
chmod 0640 /opt/proxy-subscription/config.json
chown nobody:nogroup /opt/proxy-subscription/config.json
cat >/opt/proxy-subscription/server.py <<'PY'
#!/usr/bin/env python3
import base64, json
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

with open('/opt/proxy-subscription/config.json', encoding='utf-8') as f:
    c = json.load(f)

profile = f'''mixed-port: 7890
allow-lan: false
mode: rule
ipv6: true
proxies:
  - name: V6-Reality
    type: vless
    server: {c['v6_host']}
    port: 443
    uuid: {c['uuid']}
    network: tcp
    tls: true
    servername: www.microsoft.com
    client-fingerprint: chrome
    flow: xtls-rprx-vision
    reality-opts:
      public-key: {c['public_key']}
      short-id: {c['short_id']}
    support-x25519mlkem768: true
  - name: WS-CF-Backup
    type: vless
    server: {c['ws_host']}
    port: 443
    uuid: {c['uuid']}
    network: ws
    tls: true
    servername: {c['ws_host']}
    ws-opts:
      path: {c['ws_path']}
      headers:
        Host: {c['ws_host']}
proxy-groups:
  - name: PROXY
    type: select
    proxies: [AUTO, V6-Reality, WS-CF-Backup]
  - name: AUTO
    type: url-test
    proxies: [V6-Reality, WS-CF-Backup]
    url: https://www.gstatic.com/generate_204
    interval: 300
rules:
  - MATCH,PROXY
'''
encoded = base64.b64encode(profile.encode()).decode()
STATE = Path('/var/lib/proxy-meter/state.json')
LIMIT = 190 * 1024**3

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != '/' + c['sub_path']:
            self.send_error(404); return
        body = encoded.encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/plain; charset=utf-8')
        try:
            state = json.loads(STATE.read_text())
            used = int(state['used_bytes'])
        except (OSError, ValueError, KeyError):
            used = 10 * 1024**3
        self.send_header('Subscription-Userinfo', f'upload=0; download={used}; total={LIMIT}; expire=0')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def log_message(self, *_):
        pass

HTTPServer(('127.0.0.1', 18081), Handler).serve_forever()
PY
chmod 0750 /opt/proxy-subscription/server.py
chown nobody:nogroup /opt/proxy-subscription/server.py
cat >/etc/systemd/system/proxy-subscription.service <<'UNIT'
[Unit]
Description=Mihomo subscription endpoint
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=nobody
Group=proxy-meter
ExecStart=/usr/bin/python3 /opt/proxy-subscription/server.py
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadOnlyPaths=/opt/proxy-subscription /var/lib/proxy-meter
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now proxy-subscription

# Track aggregate VM egress and stop only Xray at the configured monthly cap.
usermod -a -G proxy-meter nobody
cat >/usr/local/sbin/proxy-egress-guard.py <<'PY'
#!/usr/bin/env python3
import datetime, json, os, pathlib, subprocess, tempfile

LIMIT = 190 * 1024**3
UNKNOWN_RESERVE = 10 * 1024**3
STATE = pathlib.Path('/var/lib/proxy-meter/state.json')
IFACE = os.environ.get('PROXY_EGRESS_INTERFACE', 'ens4')
COUNTER = pathlib.Path(f'/sys/class/net/{IFACE}/statistics/tx_bytes')
now = datetime.datetime.now(datetime.timezone.utc)
month = now.strftime('%Y-%m')
counter = int(COUNTER.read_text().strip())
try:
    state = json.loads(STATE.read_text())
except (OSError, ValueError):
    state = {'month': month, 'used_bytes': UNKNOWN_RESERVE, 'last_tx_bytes': counter, 'tripped': False, 'unknown_history_reserve': UNKNOWN_RESERVE}

old_month = state.get('month')
if old_month != month:
    state = {'month': month, 'used_bytes': 0, 'last_tx_bytes': counter, 'tripped': False, 'unknown_history_reserve': 0}
    subprocess.run(['systemctl', 'start', 'xray'], check=False)
else:
    previous = int(state.get('last_tx_bytes', counter))
    if counter >= previous:
        state['used_bytes'] = int(state.get('used_bytes', UNKNOWN_RESERVE)) + counter - previous
    state['last_tx_bytes'] = counter

state['updated_at'] = now.isoformat()
state['limit_bytes'] = LIMIT
state['tripped'] = bool(state.get('tripped')) or int(state['used_bytes']) >= LIMIT
STATE.parent.mkdir(mode=0o750, parents=True, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=STATE.parent, prefix='.state-')
with os.fdopen(fd, 'w') as f:
    json.dump(state, f)
    f.flush(); os.fsync(f.fileno())
os.chmod(tmp, 0o640); os.chown(tmp, 0, __import__('grp').getgrnam('proxy-meter').gr_gid)
os.replace(tmp, STATE)
if state['tripped']:
    subprocess.run(['systemctl', 'stop', 'xray'], check=False)
PY
chmod 0750 /usr/local/sbin/proxy-egress-guard.py
cat >/etc/systemd/system/proxy-egress-guard.service <<'UNIT'
[Unit]
Description=Monthly VM egress safety guard
After=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/proxy-egress-guard.py
UNIT
cat >/etc/systemd/system/proxy-egress-guard.timer <<'UNIT'
[Unit]
Description=Sample VM egress every 30 seconds
[Timer]
OnBootSec=30s
OnUnitActiveSec=30s
Unit=proxy-egress-guard.service
[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
/usr/local/sbin/proxy-egress-guard.py
systemctl enable --now proxy-egress-guard.timer

python3 - <<'PY'
import json
c = json.load(open('/opt/proxy-subscription/config.json', encoding='utf-8'))
text = f'''mixed-port: 7890
allow-lan: false
mode: rule
ipv6: true
proxies:
  - name: V6-Reality
    type: vless
    server: {c['v6_host']}
    port: 443
    uuid: {c['uuid']}
    network: tcp
    tls: true
    servername: www.microsoft.com
    client-fingerprint: chrome
    flow: xtls-rprx-vision
    reality-opts:
      public-key: {c['public_key']}
      short-id: {c['short_id']}
    support-x25519mlkem768: true
  - name: WS-CF-Backup
    type: vless
    server: {c['ws_host']}
    port: 443
    uuid: {c['uuid']}
    network: ws
    tls: true
    servername: {c['ws_host']}
    ws-opts:
      path: {c['ws_path']}
      headers:
        Host: {c['ws_host']}
proxy-groups:
  - name: PROXY
    type: select
    proxies: [AUTO, V6-Reality, WS-CF-Backup]
  - name: AUTO
    type: url-test
    proxies: [V6-Reality, WS-CF-Backup]
    url: https://www.gstatic.com/generate_204
    interval: 300
rules:
  - MATCH,PROXY
'''
open('/root/client.yaml', 'w', encoding='utf-8').write(text)
PY
chmod 0600 /root/client.yaml
printf '%s\n' "$SUB_PATH" >/root/subscription-path
chmod 0600 /root/subscription-path

rm -f "$CFG"
echo 'Core services installed. WARP split routing and quota guard are not configured by this release.'
