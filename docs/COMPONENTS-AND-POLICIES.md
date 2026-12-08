# 组件来源、许可与使用政策

本文说明这个仓库解决什么问题、部署时会从哪里取得软件、请求经过哪些服务，以及使用者需要自行遵守的政策。云厂商价格、功能阶段、免费额度和许可条款会变化；实际部署前应打开下列官方页面复核。本文不是法律或计费保证。

## 这个项目是做什么的

这是一个本地运行的 Bash 菜单和模块集合，帮助操作者在**自己的** GCP 项目和 Cloudflare Zone 里准备低成本 IPv6 主机、IPv4 可访问的 Tunnel 入口、可选的 Xray 服务，以及 Astro 静态网站。操作者需要提供自己的云账号、域名、权限和凭据；仓库不会托管这些内容。

它的目标网络路径如下：

```text
IPv4-only 浏览器 ──HTTPS──> Cloudflare 代理 ──出站 Tunnel──> GCP VM 上的本地 HTTP 服务
IPv6 浏览器 ──HTTPS/AAAA 直连──> GCP VM 的外部 IPv6
操作者终端 ──gcloud/IAP──> GCP VM 管理连接
```

Cloudflare 路径和原站直连路径是两种不同入口。Tunnel 会把公开主机名的请求交给配置的本地源站；它不会让 GCP VM 获得公网 IPv4，也不是通用的服务器出站代理。Xray 模块是可选网络代理部署功能，操作者必须确保用途和流量符合 GCP、Cloudflare、域名注册商、客户端软件所在地区的法律及合同要求。

本仓库**不含**操作者个人网站内容、私钥、Cloudflare Token、GCP 凭据、项目 ID、域名、客户端 UUID 或 Reality 密钥。Fuwari 模块只部署上游空白博客模板，不会迁移个人站点内容或数据库。

## 部署组件、来源和许可证

| 组件 | 用途 | 取得方式/来源 | 许可或政策边界 |
|---|---|---|---|
| Bash 菜单与本仓库脚本 | 收集输入、检查前置条件并调用云 API/SSH | 本仓库 | **本仓库当前没有声明开源许可证**。公开可见不等于授权复制、修改或再发布；在仓库所有者明确选定许可证前，请勿假定本仓库脚本可自由再许可。 |
| Google Cloud CLI (`gcloud`) | 由操作者本机创建 VM、查询权限，通过 IAP SSH/SCP | 操作者自行安装的 Google Cloud SDK | 受 Google Cloud 使用条款、项目 IAM、组织政策、账单和配额约束；本项目不会自动安装 SDK。 |
| Compute Engine / VPC / IAP | VM、网络、IPv6、IAP 管理通道 | 操作者自己的 GCP 项目 | 外部 IPv6 Standard Tier 当前为 **Preview**。Pre-GA 条款说明该功能按现状提供、可更改/暂停/停止、不受 SLA 或 indemnity 覆盖，通常也不受支持服务覆盖；不要将其当成稳定 SLA 能力或用于有合规要求的数据处理。 |
| Debian 12、Nginx、Python、系统库 | VM 操作系统、网站静态文件服务、守护脚本 | Debian 官方镜像及 Debian APT 仓库 | 各软件按各自开源许可证提供；Debian 包仓库有签名校验。GCP 镜像和软件仍受 Google、Debian 各自条款约束。 |
| `cloudflared` | VM 主动连接 Cloudflare，将 Tunnel 主机名转发到本地 HTTP 服务 | 安装 Cloudflare 官方 APT 仓库的签名密钥及 `cloudflared` Debian 包 | `cloudflared` 源码为 Apache-2.0；Tunnel 使用另受 Cloudflare 主服务协议、Zero Trust/网络服务条款和计划限制约束。公开主机名会经 Cloudflare 网络代理。免费/Pro/Business 计划通过 Tunnel 提供视频及其他大型文件有指定付费产品要求。 |
| Cloudflare API | 创建独立 Tunnel、Tunnel 路由和 DNS 记录 | Cloudflare 官方 API | 需要由操作者创建最小权限 Token；入口模块需要 Tunnel Edit + Zone DNS Edit，动态 AAAA 更新器只需目标 Zone DNS Edit。Token 属于高敏感凭据，应轮换并限制范围。 |
| Xray-core | 可选 VLESS/Reality 与 WebSocket 服务端 | VM 安装脚本执行 XTLS 官方 `Xray-install` 仓库的 `main` 分支安装脚本，再由该脚本取得 Xray 发布版本 | Xray-core 使用 MPL-2.0。网络协议软件的许可证不代表运营用途自动获得服务商许可；使用者需自行检查所在地法律、GCP AUP 和相关网络服务条款。当前 `main` 分支未固定提交哈希，安装脚本未来可能变化。 |
| Mihomo 配置 | 生成客户端可导入的 YAML 订阅配置 | 本地部署脚本生成配置文本；仓库不下载或分发 Mihomo 可执行文件 | Mihomo 上游核心的发布许可应以具体发布版本/分支附带的许可为准；当前本项目仅生成配置，不捆绑其二进制。客户端需要自行从可信来源取得兼容客户端并遵循其许可证和平台规则。订阅 URL 含访问凭据，应按密码保管。 |
| Fuwari / Astro / pnpm 依赖 | 可选的静态博客模板构建 | `git clone` 上游 [`saicaca/fuwari`](https://github.com/saicaca/fuwari)；按上游 `pnpm-lock.yaml` 使用 `pnpm install --frozen-lockfile` 安装依赖 | Fuwari 仓库声明 MIT；构建输出包含其 LICENSE。Astro、pnpm 和锁文件内各依赖有各自许可证。当前脚本拉取 `main` 最新内容，而不是固定 tag/commit；部署前应检查上游变化和依赖许可证。 |
| WARP | 当前只显示人工评估说明，不安装、不注册、不接受条款、不改路由 | Cloudflare 官方 WARP Linux 文档 | 使用前须阅读当时的 WARP 条款并由操作者自行同意。当前 GCP 免费 e2-micro 低于 Cloudflare 文档列出的 Linux 客户端最低 CPU 规格；本工具不承诺其在 e2-micro 上受支持。 |

## 云厂商免费额度与 Preview 说明

- **Standard Tier 外部 IPv6 是 Preview**，且需要预先准备支持外部 IPv6 的双栈子网和项目访问资格。本工具不会创建/转换网络子网，也不会自动安装 Beta/Preview CLI 组件。若特定 SDK 需要额外组件，由操作者自行安装和判断来源。
- Google Cloud 的 Pre-GA 条款可能允许 Google 随时更改、暂停或终止功能，且相关 Preview 本身不受 SLA、赔偿承诺或通常的技术支持保障。即使底层 Compute Engine 有其他服务承诺，也不能据此推断 Preview IPv6 功能具备 SLA。
- Google Cloud 免费层的 e2-micro、磁盘、网络流量是不同 SKU/区域/账单周期下的条件额度，不等于“每个项目一台永久免费 VM”。Standard Tier 网络流量额度也是独立项目，且有区域/SKU 口径和账单账户共享因素。地区资格、当前价格、已有用量、磁盘、快照、日志和其他 API 都可能产生费用。
- 每次运行前应查看官方[免费层说明](https://cloud.google.com/free)、[Compute Engine IPv6 文档](https://docs.cloud.google.com/compute/docs/instances/create-ipv6-instance)、[网络服务等级说明](https://cloud.google.com/network-tiers/docs/overview)、[Google Cloud 服务条款](https://cloud.google.com/terms/service-terms)和项目计费页面。不要把本仓库中的预设区域、机器类型或 190 GiB 应用层熔断值当成云厂商费用上限。

## Cloudflare 使用边界与流量可见性

- Tunnel 使用 VM 上的 `cloudflared` 主动连到 Cloudflare，外部访问者访问 Cloudflare 公布的主机名，Cloudflare 再通过 Tunnel 到本地源站；这条路径是 HTTP(S) 反向代理入口，不提供 VM 的普通公网 IPv4 地址，也不负责任意服务器出站连接。
- 对 HTTP 请求，Cloudflare 会处理并转发请求元数据；源站可使用 `CF-Connecting-IP` 获取客户端 IP。Tunnel 文档说明非 HTTP 的 SSH/RDP/TCP 服务在源站侧不能获得原始客户端源 IP。流量经第三方网络时，应按实际数据敏感度评估隐私、日志和服务条款。
- Free、Pro、Business 计划经公开主机名提供视频或大型文件有特定限制，参见[Cloudflare Tunnel FAQ](https://developers.cloudflare.com/cloudflare-one/faq/cloudflare-tunnels-faq/)和[网络服务专用条款](https://www.cloudflare.com/service-specific-terms-network-services/)。不要把 Tunnel 当作绕过计划限制的通用大流量文件分发/CDN或无限流量服务。
- 每个操作者必须拥有所配置的域名或已获授权使用该域名，并遵守 Cloudflare [适用的订阅/服务条款](https://www.cloudflare.com/service-specific-terms-network-services/)、[滥用处理政策说明](https://www.cloudflare.com/trust-hub/abuse-approach/)及适用的本地法律。是否允许某一具体用途，应该根据 Cloudflare 当期条款、账户计划和服务内容确认；此项目不替 Cloudflare 作承诺。

## 凭据与供应链注意事项

- GCP 操作使用本机当前 `gcloud` 登录身份。不要把 ADC 文件、Cloudflare Token 或服务账号密钥提交到仓库。
- Cloudflare Token 由操作者交互输入；部署时会短暂写入本地权限受限的临时文件，远端 DNS 更新 Token 会以 root 可读权限保存为 systemd 环境文件。服务器 root 权限因此能读取它。应在 Cloudflare 控制台限制 Token 权限，且在不再需要时撤销。
- Xray 安装器目前通过 `curl` 直接执行上游 `main` 分支脚本；Fuwari 部署目前 clone 上游最新 `main`。二者没有在这个仓库固定到不可变版本。执行前可审阅脚本和上游发布；需要可复现部署时，应把上游 commit/tag 与下载校验和固定在配置中。
- 客户端 YAML、订阅 URL、Tunnel Token、Reality 私钥和 UUID 均是访问凭据。不要上传 issue、截图或日志；仓库 `.gitignore` 忽略 `output/`，但操作者仍须检查工作树和备份。
- 当前项目没有自动化集成测试，也未在一次性 GCP 项目和 Cloudflare Zone 完整验收。`Implemented` 表示脚本路径已经写出，不代表生产验证、幂等性、故障回滚或账单上限已获保证。先用可销毁的测试资源并检查创建计划。

## 官方来源

- Google Cloud：[IPv6 VM 和 Standard Tier Preview](https://docs.cloud.google.com/compute/docs/instances/create-ipv6-instance)、[Pre-GA 服务条款](https://cloud.google.com/terms/service-terms)、[免费层](https://cloud.google.com/free)、[Network Service Tiers](https://cloud.google.com/network-tiers/docs/overview)、[Compute VM 创建](https://docs.cloud.google.com/sdk/gcloud/reference/compute/instances/create)
- Cloudflare：[Tunnel 工作方式与入门](https://developers.cloudflare.com/tunnel/get-started/)、[Tunnel 路由](https://developers.cloudflare.com/tunnel/concepts/routing/)、[Tunnel FAQ 和大文件限制](https://developers.cloudflare.com/cloudflare-one/faq/cloudflare-tunnels-faq/)、[Network 服务专用条款](https://www.cloudflare.com/service-specific-terms-network-services/)、[滥用处理政策说明](https://www.cloudflare.com/trust-hub/abuse-approach/)、[`cloudflared` 源码及 Apache-2.0 许可](https://github.com/cloudflare/cloudflared)
- Xray：[Xray-core 源码及 MPL-2.0](https://github.com/XTLS/Xray-core)、[官方安装器](https://github.com/XTLS/Xray-install)
- Mihomo：[MetaCubeX 上游仓库](https://github.com/MetaCubeX/mihomo)；核心版本/分支的许可信息应从对应发布源核对。本仓库只输出配置文件，不随附核心程序。
- Fuwari：[上游模板、构建说明和 MIT 许可](https://github.com/saicaca/fuwari)
