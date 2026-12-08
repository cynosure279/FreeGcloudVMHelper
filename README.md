# GCP + Cloudflare modular deployer

这是一个**由操作者在自己的电脑上运行**的 Bash 菜单工具，用来把可选的基础设施模块部署到操作者自己的 Google Cloud 与 Cloudflare 账户。它不是托管平台，不会替你提供账号、域名、免费额度或服务保证。

## 它用一组免费额度/免费服务做什么

目标是让一台没有公网 IPv4 的 GCP VM 同时承载小型网站和可选网络服务：IPv4 用户通过 Cloudflare Tunnel 进入 VM 上的本地网站或 WebSocket 服务；有 IPv6 的用户可以 DNS-only 直连 VM 的 IPv6；管理员使用 IAP 管理 VM。VM 之外无需另买 IPv4 地址或 NAT VPS，但这不代表所有组件在所有账户和用量下都免费。

它把几种机制组合起来：

1. **Compute Engine Free Tier**：在符合条件的美国区域使用 `e2-micro`，并把标准持久磁盘控制在免费额度范围内。当前官方免费层对 `us-west1`、`us-central1`、`us-east1` 的 e2-micro 提供按账单账户共享的每月等效运行时数，并包含 30 GB-month 标准磁盘额度。不是每个项目各送一台，也不是超额后自动停机。见[Compute Engine 免费层](https://docs.cloud.google.com/free/docs/free-cloud-features)。
2. **GCP Standard Tier 出站额度**：官方当前列出每月每区域、每 SKU 200 GB Standard Tier 免费流量，按账单账户内所有项目合并计算；不是每台 VM 各有 200 GB。VM 上的 TX 字节计数器只是本机估算，无法读取其他项目或同账单账户已用额度，所以不能保证云账单一定为零。见[Standard Tier 免费额度说明](https://docs.cloud.google.com/network-tiers/docs/overview#free_tier)。
3. **外部 IPv6 Standard Tier**：VM 直接获得 IPv6，IPv6 客户端可直连。它目前是 GCP Preview，需要项目资格和支持 IPv6 的双栈子网；Preview 可能变化或停止，且没有 SLA 保证。
4. **Cloudflare Tunnel**：`cloudflared` 从 VM 主动连接 Cloudflare，Cloudflare 将访问者的请求经隧道转发到本机服务。因为 VM 不需要公网 IPv4，IPv4 用户仍可访问经 Cloudflare 发布的主机名。它是反向入口，不会提供 VM 的通用 IPv4 出站能力。
5. **可选服务模块**：Xray/Reality 可提供 IPv6 直连入口，WebSocket/TLS Tunnel 可作为 IPv4 可达的备用入口；Mihomo 订阅输出连接配置；Fuwari 模块只部署官方 Astro 空白博客主题。网站内容不会从个人站迁移进来。

大致流量路径：

```text
IPv4 浏览器 -> Cloudflare HTTPS 代理 -> Tunnel -> VM 上的 127.0.0.1 网站/WebSocket 服务
IPv6 客户端 -> DNS-only AAAA -> VM IPv6 上的 Reality/TCP 服务
管理员电脑 -> Google IAP TCP 转发 -> VM SSH
VM 出站 -> GCP Standard Tier / 可选 WARP（本工具不会自动配置 WARP 分流）
```

因此，“免费方案”的本质是**把符合免费层的 VM、有限的 Standard Tier 出站额度和 Cloudflare 免费 Tunnel 入口组合使用**，不是无限流量、免费公网 IPv4，或无条件永久免费主机。不同组件受不同条款和额度约束，实际费用以账单页面为准。细节见[组件来源与使用政策](docs/COMPONENTS-AND-POLICIES.md)。

An independent starter kit for deploying a dual-entry VLESS service to a Debian 12 GCE VM:

- `v6.<domain>`: DNS-only AAAA record to the VM's external IPv6, VLESS + Reality over TCP/443.
- `wsp.<domain>`: proxied Cloudflare Tunnel hostname to a loopback WebSocket listener.
- `sub.<domain>`: proxied Cloudflare Tunnel hostname serving a Mihomo-compatible subscription.
- The VM is created without an external IPv4 address. SSH is intended to use `gcloud compute ssh` through IAP.

This is a deployer for the network/proxy pattern and the official Fuwari starter, not a personal website migration tool. It creates new, dedicated resources and refuses to overwrite existing DNS records or firewall rules. It never contains another operator's Cloudflare token, project ID, domain, client UUID, or keys.

组件来源、开源许可、云厂商条款、数据如何流动，以及当前脚本的供应链注意事项，见[组件来源与使用政策](docs/COMPONENTS-AND-POLICIES.md)。

本仓库脚本和文档依照仓库根目录的 [MIT License](LICENSE) 发布；上游组件仍各自适用其原有许可证和服务条款。

## Status and boundaries

The package now has an interactive menu with separate VM, Tunnel, and website actions, plus a combined proxy bootstrap shortcut. It is still an early release: WARP split routing is documented but intentionally not automated, and the scripts have not been exercised in a disposable project/zone.

The current GCP network must already have a **dual-stack subnet** with external IPv6 enabled and the desired IPv6 network tier available. The VM module does not alter a VPC or subnet. External IPv6 on Standard Tier is a GCP **Preview** feature; project Preview access is required. The stable `gcloud compute instances create` command has the needed tier flag in supported SDKs. If a local SDK instead requires Beta/Preview components, this package will not install them; the operator must install the required component manually. A default VPC with IPv4-only subnets is not enough.

IPv4-only WARP egress policy routing is not enabled. The full proxy shortcut includes a metadata-based direct AAAA updater and an egress guard: it samples `ens4` TX bytes every 30 seconds, assumes 10 GiB for unknown usage at first install, uses a 190 GiB meter limit, and stops Xray after the limit is reached; the subscription reports the same meter. With a 10 GiB starting reserve, it allows about 180 GiB (193.3 decimal GB) of new measured traffic before tripping if the counter has no other history. GCP's 200 GB Standard Tier allowance is shared across projects in the account and per region/SKU, so this local estimate cannot guarantee a zero bill. It also stops only Xray; Cloudflare Tunnel and website traffic can continue. See `docs/ROADMAP.md`.

## Menu modules

Run `./deploy.sh` or `./menu.sh` and choose a module:

1. Create a low-cost dual-stack VM without public IPv4. The module checks IAM permissions and CLI support before presenting a plan.
2. Add a dedicated Cloudflare Tunnel and proxied DNS hostname for a loopback HTTP origin. This requires a domain in Cloudflare and Tunnel Edit + DNS Edit permissions.
3. Show the WARP outbound design and its validation boundary. IPv4-only WARP with native IPv6 is not automatically applied.
4. Run the combined Xray/Reality + WebSocket/Tunnel + subscription + AAAA updater + egress guard shortcut.
5. Build the upstream [saicaca/fuwari](https://github.com/saicaca/fuwari) Astro theme locally and publish its static output with Nginx at `127.0.0.1:8080`. Use module 2 to publish it through Cloudflare. This uses the official template source, not any personal website content.

See [module design](docs/MODULES.md) for inputs and boundaries.

## Requirements

On the operator's workstation:

- `gcloud`, authenticated to a project with Compute Engine enabled and billing configured.
- `curl`, `jq`, `openssl`, `rg` (ripgrep), `ssh`, and `scp`.
- A Cloudflare API token scoped to the target account and zone. Required permissions: **Account / Cloudflare Tunnel / Edit** and **Zone / DNS / Edit**.
- A second, separate Cloudflare API token with only **Zone / DNS / Edit** for the VM's direct-AAAA updater. It is stored in a root-readable systemd environment file on the VM.
- A Cloudflare-managed zone with the chosen hostnames unused.
- A dual-stack GCP subnet and IAP TCP forwarding enabled for the project.
- GCP IAM access to create VMs/firewall rules and use IAP/OS Login (including the required IAP tunnel and OS Login roles).
- For the website module only: `git`, Python 3, Node.js 20+, and `corepack`/pnpm.

Each module asks only for its own inputs and requires `CREATE` before creating cloud resources. The proxy bootstrap reads API credentials silently; tokens are staged in temporary `0600` files. The DNS-only updater token remains in a root-readable systemd environment file on the VM. Client profiles and subscription URLs are local `0600` files.

## Run

```sh
chmod +x deploy.sh
./deploy.sh
```

Menu option 4 writes a client profile and subscription URL under `output/` (mode `0600`). Keep both private. Resource-creating modules refuse to replace existing names/records where implemented. The combined shortcut is intended for a new, disposable setup rather than an existing production VM.

## Important operational notes

- The Cloudflare Tunnel path is a WebSocket/TLS fallback. The direct IPv6 Reality hostname is DNS-only and is not proxied by Cloudflare.
- The egress guard is a conservative per-VM estimate based on `ens4` TX bytes sampled every 30 seconds. It auto-resets at the next UTC month; it does not include website traffic from another VM or account.
- A timer reads the GCE interface IPv6 metadata every 10 minutes and patches only the new direct AAAA record ID. Its separate DNS-only token is never given Tunnel permissions.
- This bootstrap creates one Cloudflare Tunnel with remote-managed ingress rules. Tunnel token material is passed to the VM through a temporary file and removed after installation.
- GCP firewall opens TCP/443 to IPv6 and IAP TCP/22 to Google's IAP source range. No public IPv4 SSH ingress is created.
- The WARP menu item does not accept terms, install the client, or change routes. Cloudflare currently lists 3 vCPU/1 GB RAM as the Linux client minimum; e2-micro does not meet the published CPU minimum. See [WARP docs](https://developers.cloudflare.com/warp-client/get-started/).
- This project does not guarantee GCP free-tier eligibility, monthly egress allowance, or pricing. Check the target region, machine type, IPv6 tier, disk, and current billing terms.
- If a cloud API or remote install fails after the `CREATE` confirmation, this bootstrap does not automatically roll back resources. Inspect the VM, firewall rules, Tunnel, and DNS records before retrying or deleting them.
- Do not expose the subscription URL or `output/client.yaml`; both contain access credentials.

## Files

- `deploy.sh` / `menu.sh` — interactive module menu.
- `modules/` — VM creation, Tunnel, official Fuwari website, and combined proxy bootstrap.
- `remote/install.sh` — Debian 12 proxy services, invoked over IAP SSH.
- `docs/MODULES.md` — module map and design boundaries.
- `docs/ROADMAP.md` — remaining automation and validation work.

## References

- [Google Cloud: create an IPv6 instance](https://docs.cloud.google.com/compute/docs/instances/create-ipv6-instance)
- [gcloud compute instances create](https://docs.cloud.google.com/sdk/gcloud/reference/compute/instances/create)
- [Cloudflare: create a Tunnel with the API](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/get-started/create-remote-tunnel-api/)
- [Cloudflare: update Tunnel ingress configuration](https://developers.cloudflare.com/api/resources/zero_trust/subresources/tunnels/subresources/cloudflared/subresources/configurations/methods/update/)
- [Cloudflare WARP Linux requirements and setup](https://developers.cloudflare.com/warp-client/get-started/)
- [组件来源、许可与政策说明](docs/COMPONENTS-AND-POLICIES.md)
- [免费机制与网络路径](#它用一组免费额度免费服务做什么)
