#!/usr/bin/env bash
set -euo pipefail
for c in gcloud jq curl; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 1; }; done
ask(){ local v; read -r -p "$1 [$2]: " v; REPLY=${v:-$2}; }
ask 'Project ID' "$(gcloud config get-value project 2>/dev/null | sed '/^(unset)$/d')"; PROJECT=$REPLY
ask 'Zone' 'us-west1-b'; ZONE=$REPLY
REGION=${ZONE%-*}
FREE_REGION=0
case "$REGION" in us-west1|us-central1|us-east1) FREE_REGION=1 ;; esac
ask 'Network' ''; NETWORK=$REPLY
ask 'Existing dual-stack external-IPv6 subnet' ''; SUBNET=$REPLY
ask 'New VM name' 'free-v6-node'; VM=$REPLY
ask 'Machine type (e2-micro is the low-cost default)' 'e2-micro'; MACHINE=$REPLY
[[ -n "$PROJECT$ZONE$NETWORK$SUBNET$VM" ]] || { echo 'Project/zone/network/subnet/VM are required.' >&2; exit 2; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
gcloud compute networks subnets describe "$SUBNET" --project "$PROJECT" --region "$REGION" --format=json >"$TMP/subnet.json"
STACK=$(jq -r .stackType "$TMP/subnet.json")
ACCESS=$(jq -r .ipv6AccessType "$TMP/subnet.json")
TIER=$(jq -r '.ipv6NetworkTier // "INHERITED"' "$TMP/subnet.json")
COMPUTE_API=$(gcloud services list --enabled --project "$PROJECT" --format='value(config.name)' --filter='config.name=compute.googleapis.com' 2>/dev/null || true)
NEED_ENABLE=0
if [[ -z "$COMPUTE_API" ]]; then NEED_ENABLE=1; fi
[[ "$STACK" == IPV4_IPV6 && "$ACCESS" == EXTERNAL ]] || { echo "Subnet must be IPV4_IPV6 with EXTERNAL IPv6 (found $STACK / $ACCESS)." >&2; exit 1; }
if ! gcloud compute instances create --help 2>/dev/null | rg -q -- '--ipv6-network-tier'; then
  echo 'This gcloud installation lacks --ipv6-network-tier. Install/update the required gcloud component yourself; this tool will not download components.' >&2; exit 1
fi
ACCESS_TOKEN=$(gcloud auth print-access-token)
PROJECT_CHECK=$(jq -n '{permissions:["compute.instances.create","compute.firewalls.create","compute.instances.get","compute.instances.setTags","iap.tunnelInstances.accessViaIAP","compute.instances.osLogin"]}' | \
  curl -fsS -H "Authorization: Bearer $ACCESS_TOKEN" -H 'Content-Type: application/json' \
  -d @- "https://cloudresourcemanager.googleapis.com/v1/projects/$PROJECT:testIamPermissions")
unset ACCESS_TOKEN
PERMS=$(echo "$PROJECT_CHECK" | jq -r '.permissions[]?')
missing=()
for p in compute.instances.create compute.firewalls.create compute.instances.get compute.instances.setTags iap.tunnelInstances.accessViaIAP compute.instances.osLogin; do
  echo "$PERMS" | rg -qx "$p" || missing+=("$p")
done
if ((NEED_ENABLE)); then
  ENABLE_CHECK=$(jq -n '{permissions:["serviceusage.services.enable"]}' | \
    curl -fsS -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' \
    -d @- "https://cloudresourcemanager.googleapis.com/v1/projects/$PROJECT:testIamPermissions")
  echo "$ENABLE_CHECK" | jq -e '.permissions | index("serviceusage.services.enable")' >/dev/null || missing+=("serviceusage.services.enable")
fi
if ((${#missing[@]})); then printf 'Missing project permissions: %s\n' "${missing[*]}" >&2; exit 1; fi
SUBNET_CHECK=$(jq -n '{permissions:["compute.subnetworks.use","compute.subnetworks.useExternalIp"]}' | \
  curl -fsS -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' \
  -d @- "https://compute.googleapis.com/compute/v1/projects/$PROJECT/regions/$REGION/subnetworks/$SUBNET:testIamPermissions")
SUBNET_PERMS=$(echo "$SUBNET_CHECK" | jq -r '.permissions[]?')
for p in compute.subnetworks.use compute.subnetworks.useExternalIp; do
  echo "$SUBNET_PERMS" | rg -qx "$p" || { echo "Missing subnet permission: $p" >&2; exit 1; }
done
if gcloud compute instances describe "$VM" --project "$PROJECT" --zone "$ZONE" >/dev/null 2>&1; then echo "VM already exists: $VM" >&2; exit 1; fi
cat <<PLAN
Plan:
  $PROJECT / $ZONE: $VM ($MACHINE)
  Network/subnet: $NETWORK / $SUBNET ($STACK, IPv6 access $ACCESS, tier $TIER)
  Public IPv4: none
  External IPv6: Standard Tier (Preview; access must be enabled for this project)
  Disk: 20 GB pd-standard
  Compute Free Tier: only non-preemptible e2-micro in us-west1/us-central1/us-east1; one month-equivalent of hours per billing account, combined across those regions.
  Standard Tier egress: 200 GB/month/region/SKU; usage is shared across projects. The proxy bootstrap guard is set to 190 GiB.
  Required: project has Preview feature access, gcloud supports --ipv6-network-tier, and your account can create VM/firewall resources.
No Beta/Preview gcloud component will be installed by this menu.
Type CREATE to proceed:
PLAN
if [[ "$MACHINE" != e2-micro || $FREE_REGION -ne 1 ]]; then echo 'WARNING: machine/region is outside the published Compute Free Tier.' >&2; fi
if [[ "$MACHINE" == e2-micro && $FREE_REGION -eq 1 ]]; then echo 'WARNING: another active e2-micro under this billing account can consume the same monthly free hours.' >&2; fi
read -r CONFIRM; [[ "$CONFIRM" == CREATE ]] || exit 0
if ((NEED_ENABLE)); then gcloud services enable compute.googleapis.com --project "$PROJECT"; fi
gcloud compute firewall-rules create "${VM}-iap-ssh" --project "$PROJECT" --network "$NETWORK" \
 --direction INGRESS --action ALLOW --rules tcp:22 --source-ranges 35.235.240.0/20 --target-tags "$VM"
gcloud compute firewall-rules create "${VM}-v6-https" --project "$PROJECT" --network "$NETWORK" \
 --direction INGRESS --action ALLOW --rules tcp:443 --source-ranges ::/0 --target-tags "$VM"
gcloud compute instances create "$VM" --project "$PROJECT" --zone "$ZONE" --machine-type "$MACHINE" \
 --subnet "$SUBNET" --stack-type IPV4_IPV6 --ipv6-network-tier STANDARD --no-address \
 --image-family debian-12 --image-project debian-cloud --boot-disk-size 20GB --boot-disk-type pd-standard \
 --tags "$VM" --metadata enable-oslogin=TRUE
gcloud compute instances describe "$VM" --project "$PROJECT" --zone "$ZONE" \
 --format='table(name,status,networkInterfaces[0].networkIP,networkInterfaces[0].ipv6AccessConfigs[0].externalIpv6)'
