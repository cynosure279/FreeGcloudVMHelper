# Module design

The menu is a thin dispatcher. Each action owns its inputs and creates only its own resources; existing production resources are not imported automatically.

| Menu action | Creates or changes | Inputs | State |
|---|---|---|---|
| Create low-cost VM | Dedicated IAP and IPv6/443 firewall rules, one GCE VM on a pre-existing dual-stack external-IPv6 subnet; no external IPv4 | Project, zone, network/subnet, VM name and type | Implemented; Standard IPv6 Preview access and IAM are preflighted where APIs permit |
| Cloudflare inbound | New remotely managed Tunnel, one ingress hostname and proxied CNAME; dedicated systemd unit on chosen VM | Cloudflare account/zone, hostname, loopback origin, API token | Implemented |
| IPv4 outbound | No route changes | None | Guided only; WARP split routing is withheld until IPv4-via-WARP / IPv6-native behavior is repeatably verified |
| Proxy stack shortcut | New VM, Reality TCP/443, loopback VLESS WebSocket, Tunnel fallback, Mihomo profile, IPv6 AAAA updater, egress guard | GCP, Cloudflare, domain, API tokens | Implemented as a combined path; not yet idempotent |
| Official Fuwari site | Clones upstream saicaca/fuwari, sets Astro site, builds static output locally, installs Nginx on 127.0.0.1:8080 | Project/VM/zone, hostname; local Node 20+ | Implemented; publish it separately with the Tunnel action |

## Network layout

IPv4-only client -> Cloudflare edge -> Tunnel connector on GCE -> local WebSocket or Nginx origin

IPv6 client -> DNS-only AAAA -> Xray Reality on TCP/443 -> VM egress

The Tunnel action creates a separate Tunnel and unit, so it does not overwrite an existing cloudflared.service. It only accepts loopback HTTP origins. For the proxy shortcut, use the wsp and sub hostnames. For the website module, use the Nginx origin http://127.0.0.1:8080.

## Preview and permissions

- External IPv6 on Standard Tier is a Google Cloud Preview feature. The operator's project must be enabled for it and the chosen subnet must already have external IPv6. The tool does not create or convert subnets.
- The VM action checks the stable gcloud command for --ipv6-network-tier, then calls IAM testIamPermissions for the project and subnet before creating resources. If the CLI component is absent, it exits and asks the operator to install the required component themselves.
- The IAM preflight checks VM/firewall creation, subnet use, IAP access, and OS Login permissions. Organization policies, billing status, quota, Preview enrollment, and region availability can still reject a create request.
- The Google Cloud Free Tier is not “one free VM per project”: one non-preemptible e2-micro month-equivalent is shared across the billing account in us-west1, us-central1, and us-east1; standard persistent disk is limited to 30 GB-months. Standard Tier egress has a separate 200 GB/month/region/SKU allowance. Existing usage can consume both allowances. Confirm current billing usage before creating a second VM.
- Standard IPv6 Preview availability is proven for the currently authenticated project by the existing VM using networkTier: STANDARD and its external-IPv6 subnet. That evidence is account-specific and must not be treated as proof for another project.
- Cloudflare inbound requires a domain in a Cloudflare zone and a Tunnel/DNS API token. IPv4 egress through WARP does not need a domain.

## Why WARP remains a separate guided step

The desired policy is specifically IPv4 through WARP with IPv6 using the native GCE route. A normal WARP full-tunnel connection can alter both address families. The client also requires explicit registration/terms acceptance, and its current published Linux minimum is above e2-micro. The menu therefore does not connect WARP or install routes. A production-ready module must pass a disposable-VM matrix covering both families, reconnects, reboot, DNS, and fallback before it is enabled.

## Release gates

Before distributing the tool as a general one-click installer, validate on a disposable GCP project and Cloudflare zone:

1. VM has no public IPv4 and has the expected external IPv6 Standard Tier.
2. IAP SSH works from an account with the expected roles.
3. Tunnel reaches the local HTTP/WebSocket origin from an IPv4-only client.
4. Direct Reality works from an IPv6-capable client.
5. Dynamic AAAA updater changes only its own record ID after IPv6 changes.
6. Egress counter survives reboot/month rollover conservatively and the guard stops only Xray.
7. Official Fuwari build and static serving work after VM restart.
8. Failure cleanup/rollback and repeat deployment are safe.
