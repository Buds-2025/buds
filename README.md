# buds

面向主流 Linux VPS（Ubuntu / Debian / CentOS / Rocky / AlmaLinux / Fedora，`amd64` / `arm64`）的**纯官方原版**多协议一键部署与管理脚本。

## 一键安装

```bash
curl -fsSL https://raw.githubusercontent.com/Buds-2025/buds/main/buds.sh -o /usr/local/bin/buds && chmod +x /usr/local/bin/buds && buds
```

安装完成后，随时在服务器输入 `buds` 即可打开交互式管理面板；每次启动会零缓存直连检测 GitHub 最新提交并在顶部提醒，面板内直接按 **`U`**（或命令行执行 `buds -U`）即可免确认自动抓取最新脚本并原地热重启。

## 核心功能（纯官方上游，可共存叠加）

- **自动探测 IPv4 / IPv6 网络栈**：启动与部署时自动实测公网 IPv4 / IPv6 出站连通性并展示结果，按需自动配置纯 IPv4（`mode: 4` / `UseIPv4`）、纯 IPv6 或双栈出站，根除纯 IPv4 机器的 `dial tcp6: network is unreachable` 报错。
- **1) Hysteria 2（官方 `apernet/hysteria`）**
  - 伪装/混淆 **3 选 1**，默认推荐 **纯 HTTP/3 伪装（无混淆，兼容官方 Chrome QUIC 指纹模仿 + 可选 ECH 加密 SNI）**，另可选 Salamander / 实验性 Gecko
  - 自动开启 **BBR + `fq` 队列热生效 + 16 MB 缓冲区**、支持 **UDP 端口跳跃**（独立 `nftables` 表持久化，不与 `ufw`/`firewalld` 冲突）与服务端温和 BBR 保护
- **2) VLESS + XTLS-Vision + Reality（官方 `XTLS/Xray-core`，SHA-256 校验）**
  - 纯 TCP `443` 伪装标准 HTTPS，绕开家宽 UDP QoS 断流；内置零告警优质目标站与自动测速选优
- **3) VLESS + WS / XHTTP + TLS + Cloudflare CDN + 优选 IP（官方 `XTLS/Xray-core`）**
  - 适配 Cloudflare 官方 6 个 HTTPS 代理端口（`443 / 2053 / 2083 / 2087 / 2096 / 8443`，默认 `8443`），自动生成 10 年 ECDSA 源站证书（或粘贴 CF Origin 证书）
- **4) 节点手动维护与参数修改（菜单 `4)`，无需推倒重装）**
  - **Hysteria 2 维护**：单独修改主监听 UDP 端口、开启/修改/关闭 UDP 端口跳跃、修改密码、切换伪装/混淆模式与 ECH 开关、切换服务端温和防 QoS 模式（`ignoreClientBandwidth`）、修改伪装反代网址、**原地切换 TLS 证书模式（ACME 自动域名证书 ↔ 10 年 ECDSA 自签证书）**
  - **VLESS + Reality / CF CDN 维护**：单独修改监听端口、UUID、Reality 目标站点（SNI）/ ShortId / X25519 密钥对、CF 传输路径（Path）与协议切换（WS ↔ XHTTP）
  - 每次修改均自动校验配置、失败自动回滚备份、输出云厂商安全组核对表，并即时输出最新分享链接
- **5) 服务日志中心、智能错误诊断与常见故障排查手册（菜单 `11)` / 快捷键 `l` / `buds --diagnose`）**
  - **穿透刷屏定位根因**：自动提取历史关键报错并给出**中文原因分析与分步解决引导**（覆盖云厂商网页安全组拦截 `TCP 80` / `UDP` 端口、Let's Encrypt `HTTP 429 rateLimited` 北京时间解封倒计时、未关 Cloudflare 小云朵 / 多余 `AAAA` 记录、端口占用进程定位、系统时间误差等）
  - **ACME 首败防限流保护**：首次申请证书超时自动暂停后台 5 秒循环重试，防止域名被连续失败打入 1 小时限流，并支持当场一键切 10 年自签证书立即启动
  - 内置《遇到问题的一般解决办法与常见故障排查手册》（五步通用排查法 + 运营商 UDP QoS 应对 + CF `521/522/525/526/403` 速查）
- **6) 官方 TCP Brutal v2 加速模块（`HyNetworks/tcp-brutal`，菜单 `9)`）**
  - 针对 `VLESS + Reality` 等所有 TCP 节点的晚高峰下行提速，**客户端零改动、服务器单边生效**
  - 严格保持系统默认拥塞控制为 `bbr`，支持按目标 IP/网段或全网设速、开机持久化、以及**一键退回原版纯 BBR / 彻底卸载**
- **客户端导出**：主菜单 `5)` 查看 v2rayN / 手机端通用分享链接；主菜单 `6)` 支持**按需一键转换为 Clash Verge (Mihomo) 完整配置文件**（默认不输出）。

## Cloudflare 优选 IP 快速避坑提醒

在本地电脑下载 [CloudflareSpeedTest](https://github.com/XIU2/CloudflareSpeedTest/releases) 解压后，先关闭本地代理，在目录内打开终端运行 **`cfst.exe`**（**不要点错 `cfst_hosts.bat` 或 `cfst_3proxy.bat`**）：

1. 备份并精简 `ip.txt`，**剔除会对免费域名报 `403 (error 1034)` 的企业段**（`104.16` / `172.64` / `198.41`），仅保留免费可用段：`104.17.0.0/16`、`104.18.0.0/16`、`104.21.0.0/16`、`104.24.0.0/14`、`162.159.0.0/16`、`172.67.0.0/16`、`188.114.96.0/22`。
2. 必须通过 `-url` 替换已 403 失效的默认测速源，并加 `-tl 180` 过滤绕欧洲节点：

```powershell
.\cfst.exe -tp 8443 -url "https://speed.cloudflare.com/__down?bytes=50000000" -tl 180 -sl 3 -dn 5
```

3. 将测出的最快 IP 填入节点**地址（`server`）**，**`SNI` 与 `Host` 保持原域名不变**。*(注：移动/联通宽带优选提速明显；中国电信晚高峰对 CF 免费段易绕路，更推荐直连 `VLESS + Reality` 搭配官方 `TCP Brutal v2`。)*