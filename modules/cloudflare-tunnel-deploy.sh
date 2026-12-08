#!/usr/bin/env bash
set -euo pipefail
for c in gcloud curl jq openssl; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 1; }; done
read -r -p 'GCP project ID: ' PROJECT
read -r -p 'GCE VM name: ' VM
read -r -p 'GCE zone: ' ZONE
read -r -p 'Cloudflare account ID: ' ACCOUNT
read -r -p 'Cloudflare zone ID: ' ZONE_ID
read -r -p 'Cloudflare zone apex (example.com): ' DOMAIN
read -r -p 'New hostname (e.g. app.example.com): ' HOST
read -r -p 'Local origin URL on this VM (e.g. http://127.0.0.1:8080): ' ORIGIN
read -r -s -p 'Cloudflare API token (Tunnel Edit + zone DNS Edit): ' TOKEN; printf '\n' >&2
[[ -n "$PROJECT$VM$ZONE$ACCOUNT$ZONE_ID$DOMAIN$HOST$ORIGIN$TOKEN" ]] || { echo 'Missing required input.' >&2; exit 2; }
[[ "$HOST" == *."$DOMAIN" ]] || { echo 'Hostname must be under the selected Cloudflare zone.' >&2; exit 2; }
[[ "$HOST" =~ ^[A-Za-z0-9.-]+$ && "$HOST" != *..* ]] || { echo 'Invalid hostname.' >&2; exit 2; }
[[ "$DOMAIN" =~ ^[A-Za-z0-9.-]+$ && "$DOMAIN" != *..* ]] || { echo 'Invalid zone domain.' >&2; exit 2; }
[[ "$ORIGIN" =~ ^http://(127\.0\.0\.1|localhost):[0-9]{1,5}(/.*)?$ ]] || { echo 'Origin must be loopback HTTP, such as http://127.0.0.1:8080.' >&2; exit 2; }
gcloud compute instances describe "$VM" --project "$PROJECT" --zone "$ZONE" >/dev/null
gcloud compute ssh "$VM" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet --command=true >/dev/null
TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT
CFG="$TMP/curl.conf"
printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "$TOKEN" >"$CFG"; chmod 600 "$CFG"; unset TOKEN
api(){ curl -fsS --config "$CFG" "$@"; }
check(){ jq -e '.success == true' >/dev/null || { echo 'Cloudflare API request failed.' >&2; exit 1; }; }
r=$(api "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records?name=$HOST"); echo "$r" | check
[[ $(echo "$r" | jq '.result|length') == 0 ]] || { echo "DNS record already exists: $HOST" >&2; exit 1; }
NAME="edge-$(openssl rand -hex 4)"
r=$(api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel?name=$NAME"); echo "$r" | check
[[ $(echo "$r" | jq '.result|length') == 0 ]] || { echo 'Random tunnel name collision; retry.' >&2; exit 1; }
cat <<PLAN
Will add Tunnel $NAME:
  $HOST -> $ORIGIN
  DNS: proxied CNAME (IPv4/IPv6 Cloudflare edge)
  VM: $PROJECT/$ZONE/$VM, connector uses outbound connectivity
Existing Tunnel/DNS names are not replaced.
Type CREATE to proceed:
PLAN
read -r CONFIRM; [[ "$CONFIRM" == CREATE ]] || exit 0
r=$(jq -n --arg n "$NAME" '{name:$n,config_src:"cloudflare"}' | api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel" -X POST --data-binary @-); echo "$r" | check
TID=$(echo "$r" | jq -r .result.id)
r=$(api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel/$TID/token"); echo "$r" | check; TT=$(echo "$r" | jq -r .result)
jq -n --arg host "$HOST" --arg origin "$ORIGIN" '{config:{ingress:[{hostname:$host,service:$origin},{service:"http_status:404"}]}}' >"$TMP/config.json"
api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel/$TID/configurations" -X PUT --data-binary @"$TMP/config.json" | check
jq -n --arg h "$HOST" --arg target "$TID.cfargotunnel.com" '{type:"CNAME",name:$h,content:$target,ttl:1,proxied:true}' | api "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records" -X POST --data-binary @- | check
printf '%s' "$TT" >"$TMP/token"; chmod 600 "$TMP/token"; unset TT
UNIT="cloudflared-${TID:0:8}"
cat >"$TMP/install-tunnel.sh" <<REMOTE
#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl gnupg
install -d -m 0755 /usr/share/keyrings
curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg | gpg --dearmor --yes -o /usr/share/keyrings/cloudflare-main.gpg
echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared bookworm main' >/etc/apt/sources.list.d/cloudflared.list
apt-get update
apt-get install -y cloudflared
install -d -m 0750 /etc/cloudflared
printf 'TUNNEL_TOKEN=%s\\n' "\$(cat /tmp/cf-tunnel-${TID}.token)" >/etc/cloudflared/${UNIT}.env
chmod 0600 /etc/cloudflared/${UNIT}.env
rm -f /tmp/cf-tunnel-${TID}.token
cat >/etc/systemd/system/${UNIT}.service <<'UNITFILE'
[Unit]
Description=Cloudflare Tunnel ${HOST}
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
EnvironmentFile=/etc/cloudflared/${UNIT}.env
ExecStart=/usr/bin/cloudflared tunnel run --token \${TUNNEL_TOKEN}
Restart=on-failure
RestartSec=5s
NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
[Install]
WantedBy=multi-user.target
UNITFILE
systemctl daemon-reload
systemctl enable --now ${UNIT}.service
REMOTE
chmod 700 "$TMP/install-tunnel.sh"
gcloud compute scp "$TMP/token" "$VM:/tmp/cf-tunnel-$TID.token" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet
gcloud compute scp "$TMP/install-tunnel.sh" "$VM:/tmp/install-cf-tunnel.sh" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet
gcloud compute ssh "$VM" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet --command='sudo bash /tmp/install-cf-tunnel.sh'
echo "Tunnel and DNS created for $HOST. Connector installation was requested through IAP."
