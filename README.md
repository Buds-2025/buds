# buds

面向主流 Linux VPS（Ubuntu / Debian / CentOS / Rocky / AlmaLinux / Fedora，`amd64` / `arm64`）的**纯官方原版**多协议一键部署与管理脚本。

## 一键安装

```bash
curl -fsSL https://raw.githubusercontent.com/Buds-2025/buds/main/buds.sh -o /usr/local/bin/buds && chmod +x /usr/local/bin/buds && buds
```

安装完成后，随时在服务器输入 `buds` 即可再次打开交互式管理界面。

## 支持的三种官方方案（可共存叠加）

1. **Hysteria 2（官方 `apernet/hysteria`）**
   - 自动开启 **BBR + `fq` 队列热生效 + 16 MB TCP/UDP 缓冲区**
   - 支持 **UDP 端口跳跃**（`nftables` 独立表持久化，不冲突 `ufw`/`firewalld`）
   - 支持 ACME 自动签发 Let's Encrypt 证书（引导 CF 灰云解析）或 10 年自签证书、Salamander 混淆
2. **VLESS + XTLS-Vision + Reality（官方 `XTLS/Xray-core`，SHA-256 校验）**
   - 纯 TCP `443` 伪装标准 HTTPS，绕开家宽 UDP QoS 断流
   - 内置零告警优质目标站，支持自动测速选最快，无需自有域名与证书
3. **VLESS + WS / XHTTP + TLS + Cloudflare CDN + 优选 IP（官方 `XTLS/Xray-core`）**
   - 适配 Cloudflare 官方 6 个 HTTPS 代理端口（`443 / 2053 / 2083 / 2087 / 2096 / 8443`，默认 `8443` 与 Reality 共存）
   - 自动生成 10 年 ECDSA 源站证书（或粘贴 CF Origin 证书），内置 Cloudflare 解析与 **`cfst.exe` 优选 IP 测速避坑指南**

## 客户端配置与功能

- **默认输出**：兼容 v2rayN / 手机端（v2rayNG / Shadowrocket 等）的标准分享链接。
- **按需转 Clash Verge**：默认不输出，可在部署完成提示或主菜单选 `5)` 一键生成完整 Clash Verge (Mihomo) 配置文件（`/etc/buds/clash-verge.yaml`）。
- **运维工具**：端口占用与防火墙放行检测（自动保护 SSH 端口）、实时日志、官方内核与脚本自更新、按组件卸载清理。

## Cloudflare 优选 IP 快速提醒

在本地电脑下载 [CloudflareSpeedTest](https://github.com/XIU2/CloudflareSpeedTest/releases) 解压后，先关闭本地代理，在目录内打开终端运行主程序 `cfst.exe`（**不要点错 `cfst_hosts.bat` 或 `cfst_3proxy.bat`**）：

```powershell
.\cfst.exe -tp 8443 -tl 250 -sl 5 -dn 5
```

将测出的最快 IP 填入节点**地址（`server`）**，**`SNI` 与 `Host` 保持原域名不变**即可。