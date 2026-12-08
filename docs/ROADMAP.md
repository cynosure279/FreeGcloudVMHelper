# Roadmap and validation gates

## Included in this bootstrap

- Create a Debian 12 VM on an existing dual-stack subnet without public IPv4.
- Use IAP for SSH and allow public IPv6 TCP/443 only.
- Configure a DNS-only direct IPv6 Reality hostname and two Cloudflare-proxied Tunnel hostnames.
- Install Xray, generate per-deployment VLESS/Reality credentials, configure loopback WebSocket ingress, and publish a Mihomo YAML profile through a random path.
- Sample `ens4` TX every 30 seconds, reserve 10 GiB for unknown usage at first install, stop Xray at 190 GiB, and report the counter in subscription user-info.
- Patch only the provisioned direct AAAA record from GCE IPv6 metadata every 10 minutes, using a separate DNS-only API token.

## Not yet included

1. **IPv4 WARP / native IPv6 egress split.** WARP Linux setup requires registration and user consent, and Cloudflare currently lists 3 vCPU / 1 GB RAM as its minimum Linux requirement. An e2-micro is below that published CPU requirement. Before automating policy routing, validate WARP interface/routes on supported VM types and ensure IPv6 remains on the native route after reboot/reconnect.
2. **Egress circuit breaker hardening.** Validate interface name and counter behavior across VM stop/start, counter reset, and month rollover before relying on it for billing protection.
3. **Dynamic IPv6 DNS updater hardening.** Verify metadata returns the intended external address (and only that address) across supported GCP subnet tiers; add structured audit logs and token rotation instructions.
4. **Repeatable upgrades and rollback.** Add version pinning, backups, idempotent resource adoption, and a dry-run mode before calling this generally safe for repeated use.
5. **Automated integration validation.** Test on a disposable GCP project and Cloudflare zone: direct IPv6 handshake, Tunnel WebSocket handshake, subscription import in Mihomo/FlClash, restart behavior, DNS conflicts, and teardown.

## Manual acceptance criteria for a general release

- No external IPv4 address exists on the GCE VM.
- `v6` resolves only to the VM's current IPv6 and is DNS-only.
- `wsp` and `sub` are proxied CNAME records to the new tunnel.
- Reality works from a real IPv6-capable client; local IPv4-only testing is not sufficient.
- The Tunnel fallback and subscription URL work from an IPv4-only client.
- Subscription contains the current direct and fallback endpoints and no unrelated credentials.
- WARP route selection is verified for both address families, including reconnect and reboot.
- The quota guard stops only the intended services and resumes only at the next accounting window (or explicit operator action).
