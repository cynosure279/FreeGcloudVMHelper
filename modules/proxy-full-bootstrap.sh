#!/usr/bin/env bash
set -euo pipefail
umask 077
PACKAGE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
for c in gcloud curl jq openssl; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 1; }; done
ask(){ local v; read -r -p "$1 [$2]: " v; REPLY=${v:-$2}; }
ask 'GCP project' "$(gcloud config get-value project 2>/dev/null | sed '/^(unset)$/d')"; PROJECT=$REPLY
ask 'GCP zone' 'us-west1-b'; ZONE=$REPLY
REGION=${ZONE%-*}
ask 'VPC network' ''; NETWORK=$REPLY
ask 'Existing dual-stack external-IPv6 subnet' ''; SUBNET=$REPLY
ask 'New VM name' 'vless-edge'; VM=$REPLY
ask 'Machine type' 'e2-micro'; MACHINE=$REPLY
ask 'Cloudflare zone apex domain' 'example.com'; DOMAIN=$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]')
ask 'Cloudflare account ID' ''; ACCOUNT=$REPLY
ask 'Cloudflare zone ID' ''; ZONE_ID=$REPLY
read -r -s -p 'Cloudflare API token (Tunnel Edit + zone DNS Edit): ' CF_TOKEN; printf '\n' >&2
read -r -s -p 'Separate Cloudflare API token (DNS Edit for this zone only): ' DNS_TOKEN; printf '\n' >&2
[[ -n "$PROJECT$ZONE$NETWORK$SUBNET$VM$DOMAIN$ACCOUNT$ZONE_ID$CF_TOKEN$DNS_TOKEN" ]] || { echo 'Missing required input' >&2; exit 2; }
V6=v6.$DOMAIN; WS=wsp.$DOMAIN; SUB=sub.$DOMAIN; FW6=${VM}-v6-https; FWIAP=${VM}-iap-ssh; TNAME=${VM}-tunnel
if ! gcloud compute instances create --help 2>/dev/null | rg -q -- '--ipv6-network-tier'; then
  echo 'This gcloud installation lacks --ipv6-network-tier. Install/update the required component yourself; this tool will not download components.' >&2; exit 1
fi
SUBNET_JSON=$(gcloud compute networks subnets describe "$SUBNET" --region "$REGION" --project "$PROJECT" --format=json)
STACK=$(echo "$SUBNET_JSON" | jq -r .stackType)
ACCESS=$(echo "$SUBNET_JSON" | jq -r .ipv6AccessType)
[[ "$STACK" == IPV4_IPV6 && "$ACCESS" == EXTERNAL ]] || { echo "Subnet must be dual-stack with external IPv6 (found $STACK / $ACCESS)" >&2; exit 1; }
PROJECT_IAM=$(jq -n '{permissions:["compute.instances.create","compute.firewalls.create","compute.instances.get","compute.instances.setTags","iap.tunnelInstances.accessViaIAP","compute.instances.osLogin"]}' | curl -fsS -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' -d @- "https://cloudresourcemanager.googleapis.com/v1/projects/$PROJECT:testIamPermissions")
PROJECT_PERMS=$(echo "$PROJECT_IAM" | jq -r '.permissions[]?')
for p in compute.instances.create compute.firewalls.create compute.instances.get compute.instances.setTags iap.tunnelInstances.accessViaIAP compute.instances.osLogin; do
  echo "$PROJECT_PERMS" | rg -qx "$p" || { echo "Missing project permission: $p" >&2; exit 1; }
done
SUBNET_IAM=$(jq -n '{permissions:["compute.subnetworks.use","compute.subnetworks.useExternalIp"]}' | curl -fsS -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' -d @- "https://compute.googleapis.com/compute/v1/projects/$PROJECT/regions/$REGION/subnetworks/$SUBNET:testIamPermissions")
SUBNET_PERMS=$(echo "$SUBNET_IAM" | jq -r '.permissions[]?')
for p in compute.subnetworks.use compute.subnetworks.useExternalIp; do
  echo "$SUBNET_PERMS" | rg -qx "$p" || { echo "Missing subnet permission: $p" >&2; exit 1; }
done
gcloud compute instances describe "$VM" --zone "$ZONE" --project "$PROJECT" >/dev/null 2>&1 && { echo "VM exists: $VM" >&2; exit 1; }
for rule in "$FW6" "$FWIAP"; do gcloud compute firewall-rules describe "$rule" --project "$PROJECT" >/dev/null 2>&1 && { echo "Firewall rule exists: $rule" >&2; exit 1; }; done
TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT
CF_CFG="$TMP/curl.conf"
printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "$CF_TOKEN" >"$CF_CFG"; chmod 600 "$CF_CFG"; unset CF_TOKEN
api(){ curl -fsS --config "$CF_CFG" "$@"; }
ok(){ jq -e '.success == true' >/dev/null || { echo 'Cloudflare API error' >&2; jq -c '.errors' >&2; exit 1; }; }
for h in "$V6" "$WS" "$SUB"; do
  r=$(api "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records?name=$h"); echo "$r" | ok
  [[ $(echo "$r" | jq '.result|length') == 0 ]] || { echo "DNS exists: $h" >&2; exit 1; }
done
r=$(api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel?name=$TNAME"); echo "$r" | ok
[[ $(echo "$r" | jq '.result|length') == 0 ]] || { echo "Tunnel exists: $TNAME" >&2; exit 1; }
WP=$(openssl rand -hex 16); SP=$(openssl rand -hex 24)
cat <<PLAN
Will create VM $PROJECT/$ZONE/$VM ($MACHINE), no external IPv4, with a 20 GB standard persistent disk; open IPv6 TCP/443 and IAP TCP/22.
Standard Tier external IPv6 is a Preview feature; the project/subnet must already be enabled.
The published Compute Free Tier only covers e2-micro in us-west1/us-central1/us-east1, with one month-equivalent of hours shared per billing account.
DNS: $V6 (DNS-only AAAA), $WS and $SUB (Cloudflare proxy)
Type CREATE to proceed:
PLAN
FREE_REGION=0; case "$REGION" in us-west1|us-central1|us-east1) FREE_REGION=1 ;; esac
if [[ "$MACHINE" != e2-micro || $FREE_REGION -ne 1 ]]; then echo 'WARNING: this VM configuration is outside the published Compute Free Tier.' >&2; fi
if [[ "$MACHINE" == e2-micro && $FREE_REGION -eq 1 ]]; then echo 'WARNING: another active e2-micro under this billing account can consume the same monthly free hours.' >&2; fi
read -r CONFIRM; [[ "$CONFIRM" == CREATE ]] || exit 0
gcloud compute firewall-rules create "$FWIAP" --project "$PROJECT" --network "$NETWORK" --direction INGRESS --action ALLOW --rules tcp:22 --source-ranges 35.235.240.0/20 --target-tags "$VM"
gcloud compute firewall-rules create "$FW6" --project "$PROJECT" --network "$NETWORK" --direction INGRESS --action ALLOW --rules tcp:443 --source-ranges ::/0 --target-tags "$VM"
gcloud compute instances create "$VM" --project "$PROJECT" --zone "$ZONE" --machine-type "$MACHINE" --subnet "$SUBNET" --stack-type IPV4_IPV6 --ipv6-network-tier STANDARD --no-address --image-family debian-12 --image-project debian-cloud --boot-disk-size 20GB --boot-disk-type pd-standard --tags "$VM" --metadata enable-oslogin=TRUE
ADDR=$(gcloud compute instances describe "$VM" --project "$PROJECT" --zone "$ZONE" --format='get(networkInterfaces[0].ipv6AccessConfigs[0].externalIpv6)')
[[ -n "$ADDR" ]] || { echo 'No external IPv6 assigned' >&2; exit 1; }
r=$(jq -n --arg n "$TNAME" '{name:$n,config_src:"cloudflare"}' | api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel" -X POST --data-binary @-); echo "$r" | ok
TID=$(echo "$r" | jq -r .result.id)
r=$(api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel/$TID/token"); echo "$r" | ok; TOKEN=$(echo "$r" | jq -r .result)
jq -n --arg ws "$WS" --arg sub "$SUB" '{config:{ingress:[{hostname:$ws,service:"http://127.0.0.1:18080"},{hostname:$sub,service:"http://127.0.0.1:18081"},{service:"http_status:404"}]}}' >"$TMP/ingress.json"
api "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/cfd_tunnel/$TID/configurations" -X PUT --data-binary @"$TMP/ingress.json" | ok
AAAA=$(jq -n --arg n "$V6" --arg ip "$ADDR" '{type:"AAAA",name:$n,content:$ip,ttl:1,proxied:false}' | api "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records" -X POST --data-binary @-); echo "$AAAA" | ok
AAAA_ID=$(echo "$AAAA" | jq -r '.result.id')
for h in "$WS" "$SUB"; do jq -n --arg n "$h" --arg ip "$TID.cfargotunnel.com" '{type:"CNAME",name:$n,content:$ip,ttl:1,proxied:true}' | api "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records" -X POST --data-binary @- | ok; done
jq -n --arg domain "$DOMAIN" --arg v6 "$V6" --arg ws "$WS" --arg sub "$SUB" --arg wp "$WP" --arg sp "$SP" --arg token "$TOKEN" --arg zone "$ZONE_ID" --arg record "$AAAA_ID" --arg dns_token "$DNS_TOKEN" '{domain:$domain,v6_host:$v6,ws_host:$ws,sub_host:$sub,ws_path:$wp,sub_path:$sp,tunnel_token:$token,zone_id:$zone,aaaa_record_id:$record,dns_token:$dns_token}' >"$TMP/deploy.json"; chmod 600 "$TMP/deploy.json"
unset DNS_TOKEN TOKEN
for _ in $(seq 1 30); do gcloud compute ssh "$VM" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet --command=true >/dev/null 2>&1 && break; sleep 5; done
gcloud compute scp "$PACKAGE_DIR/remote/install.sh" "$TMP/deploy.json" "$VM:/tmp/" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet
gcloud compute ssh "$VM" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet --command='sudo bash /tmp/install.sh --config /tmp/deploy.json'
gcloud compute ssh "$VM" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet \
  --command='sudo install -m 600 -o "$(id -u)" -g "$(id -gn)" /root/client.yaml /tmp/client.yaml'
mkdir -p "$PACKAGE_DIR/output"; chmod 700 "$PACKAGE_DIR/output"
gcloud compute scp "$VM:/tmp/client.yaml" "$PACKAGE_DIR/output/client.yaml" --project "$PROJECT" --zone "$ZONE" --tunnel-through-iap --quiet; chmod 600 "$PACKAGE_DIR/output/client.yaml"
URL="https://$SUB/$SP"; printf '%s\n' "$URL" >"$PACKAGE_DIR/output/subscription-url.txt"; chmod 600 "$PACKAGE_DIR/output/subscription-url.txt"
echo "Done. Direct: $V6:443 | Tunnel: $WS:443 | Subscription: $URL"
echo 'WARP IPv4 split routing is not configured. The remote installer enables a 30-second egress guard that stops Xray at its configured meter limit; it does not stop Cloudflare Tunnel traffic.'
