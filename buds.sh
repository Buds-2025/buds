#!/usr/bin/env bash
# ==============================================================================
#  buds - Official Multi-Protocol Proxy Deployment & Management Script
#  Supports: Ubuntu / Debian / CentOS / Rocky / AlmaLinux / Fedora (amd64/arm64)
#  Protocols (100% Official Upstream Binaries):
#    1) Hysteria 2 (apernet/hysteria) + Port Hopping + BBR/fq/16MB Buffers
#    2) Xray-core VLESS + XTLS-Vision + Reality (XTLS/Xray-core)
#    3) Xray-core VLESS + WS/XHTTP + TLS + Cloudflare CDN + Preferred IP Guide
# ==============================================================================

set -u
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

BUDS_VERSION="1.0.1"
BUDS_DIR="/etc/buds"
BUDS_NODES_FILE="${BUDS_DIR}/nodes.json"
BUDS_CLASH_FILE="${BUDS_DIR}/clash-verge.yaml"
BUDS_BIN="/usr/local/bin/buds"
BUDS_RAW_URL="https://raw.githubusercontent.com/Buds-2025/buds/main/buds.sh"

XRAY_BIN="/usr/local/bin/xray"
XRAY_ASSET_DIR="/usr/local/share/xray"
XRAY_CONF_DIR="/etc/xray"
XRAY_CONF="${XRAY_CONF_DIR}/config.json"

HY2_BIN="/usr/local/bin/hysteria"
HY2_CONF_DIR="/etc/hysteria"
HY2_CONF="${HY2_CONF_DIR}/config.yaml"

# ------------------------------ Colors & UI -----------------------------------
if [[ -t 1 ]]; then
  C_RESET='\033[0m'
  C_BOLD='\033[1m'
  C_DIM='\033[2m'
  C_RED='\033[38;5;203m'
  C_GREEN='\033[38;5;84m'
  C_YELLOW='\033[38;5;221m'
  C_BLUE='\033[38;5;75m'
  C_CYAN='\033[38;5;87m'
  C_MAGENTA='\033[38;5;177m'
  C_WHITE='\033[38;5;255m'
else
  C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_CYAN='' C_MAGENTA='' C_WHITE=''
fi

info()    { printf "${C_CYAN}[INFO]${C_RESET} %s\n" "$*"; }
ok()      { printf "${C_GREEN}[ OK ]${C_RESET} %s\n" "$*"; }
warn()    { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*"; }
err()     { printf "${C_RED}[ERR ]${C_RESET} %s\n" "$*" >&2; }
hr()      { printf "${C_DIM}──────────────────────────────────────────────────────────────────────${C_RESET}\n"; }
title()   {
  printf "\n${C_CYAN}${C_BOLD}▸ %s${C_RESET}\n" "$*"
  hr
}
pause()   {
  printf "\n${C_DIM}按回车键继续...${C_RESET}"
  read -r _
}

# ------------------------------ System Detection ------------------------------
OS_ID="unknown"
OS_PRETTY="Unknown Linux"
PKG_MGR=""
ARCH_STD=""
DEFAULT_IFACE="eth0"
SERVER_IPV4=""
SERVER_IPV6=""
SSH_PORT="22"

require_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    err "请使用 root 权限运行本脚本（例如: sudo bash buds.sh 或 sudo buds）。"
    exit 1
  fi
}

self_install() {
  mkdir -p "$BUDS_DIR"
  chmod 700 "$BUDS_DIR"
  if [[ ! -f "$BUDS_NODES_FILE" ]]; then
    printf '{}' > "$BUDS_NODES_FILE"
    chmod 600 "$BUDS_NODES_FILE"
  fi
  local src
  src="$(readlink -f "$0" 2>/dev/null || echo "$0")"
  if [[ -f "$src" && "$src" != "$BUDS_BIN" ]]; then
    install -m 755 "$src" "$BUDS_BIN" 2>/dev/null || { cp -f "$src" "$BUDS_BIN" && chmod 755 "$BUDS_BIN"; }
  elif [[ ! -x "$BUDS_BIN" ]]; then
    curl -fsSL "$BUDS_RAW_URL" -o "$BUDS_BIN" 2>/dev/null && chmod 755 "$BUDS_BIN" || true
  fi
}

detect_system() {
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  fi

  if command -v apt-get >/dev/null 2>&1; then
    PKG_MGR="apt"
  elif command -v dnf >/dev/null 2>&1; then
    PKG_MGR="dnf"
  elif command -v yum >/dev/null 2>&1; then
    PKG_MGR="yum"
  else
    PKG_MGR="unknown"
  fi

  case "$(uname -m)" in
    x86_64|amd64)   ARCH_STD="amd64" ;;
    aarch64|arm64)  ARCH_STD="arm64" ;;
    *)
      err "暂不支持的 CPU 架构: $(uname -m)（仅支持 x86_64/amd64 与 aarch64/arm64）。"
      exit 1
      ;;
  esac

  DEFAULT_IFACE="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')"
  [[ -z "$DEFAULT_IFACE" ]] && DEFAULT_IFACE="$(ip -o link show up 2>/dev/null | awk -F': ' '$2!="lo"{print $2; exit}')"
  [[ -z "$DEFAULT_IFACE" ]] && DEFAULT_IFACE="eth0"

  SSH_PORT="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
  if [[ -z "$SSH_PORT" ]]; then
    SSH_PORT="$(ss -tlnp 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]; exit}')"
  fi
  [[ -z "$SSH_PORT" ]] && SSH_PORT="22"
}

detect_public_ips() {
  if [[ -z "$SERVER_IPV4" ]]; then
    SERVER_IPV4="$(curl -4 -fsSL --max-time 4 https://api.ipify.org 2>/dev/null || curl -4 -fsSL --max-time 4 https://ifconfig.me 2>/dev/null || curl -4 -fsSL --max-time 4 https://icanhazip.com 2>/dev/null || true)"
    SERVER_IPV4="$(printf '%s' "$SERVER_IPV4" | tr -d '[:space:]')"
    if [[ -z "$SERVER_IPV4" ]]; then
      SERVER_IPV4="$(ip -4 addr show dev "$DEFAULT_IFACE" scope global 2>/dev/null | awk '/inet /{split($2,a,"/"); print a[1]; exit}')"
    fi
  fi
  if [[ -z "$SERVER_IPV6" ]]; then
    local v6
    v6="$(ip -6 addr show dev "$DEFAULT_IFACE" scope global 2>/dev/null | awk '/inet6 /{split($2,a,"/"); print a[1]; exit}')"
    [[ -n "$v6" ]] && SERVER_IPV6="$v6"
  fi
}

ensure_dependencies() {
  local need=()
  command -v curl >/dev/null 2>&1 || need+=(curl)
  command -v openssl >/dev/null 2>&1 || need+=(openssl)
  command -v python3 >/dev/null 2>&1 || need+=(python3)
  command -v ss >/dev/null 2>&1 || need+=(iproute2)
  command -v tc >/dev/null 2>&1 || need+=(iproute2)
  command -v nft >/dev/null 2>&1 || need+=(nftables)

  if [[ "${#need[@]}" -eq 0 ]]; then
    return 0
  fi

  info "正在安装必要基础依赖: ${need[*]} ..."
  case "$PKG_MGR" in
    apt)
      export DEBIAN_FRONTEND=noninteractive
      apt-get update -qq
      apt-get install -y -qq curl openssl python3 ca-certificates iproute2 nftables >/dev/null
      ;;
    dnf)
      dnf install -y -q curl openssl python3 ca-certificates iproute nftables >/dev/null
      ;;
    yum)
      yum install -y -q curl openssl python3 ca-certificates iproute nftables >/dev/null 2>&1 || \
      yum install -y -q curl openssl python3 ca-certificates iproute iptables-services >/dev/null
      ;;
    *)
      warn "未识别包管理器，请手动确保已安装 curl、openssl、python3、iproute2、nftables。"
      ;;
  esac
  ok "基础依赖检查完成。"
}

# ------------------------------ JSON State Store ------------------------------
node_set() {
  # Usage: node_set <key> <json_string>
  local key="$1" json_val="$2"
  python3 - "$BUDS_NODES_FILE" "$key" "$json_val" <<'PY'
import json, os, sys
path, key, val = sys.argv[1], sys.argv[2], sys.argv[3]
data = {}
if os.path.exists(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
    except Exception:
        data = {}
data[key] = json.loads(val)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

node_delete() {
  local key="$1"
  python3 - "$BUDS_NODES_FILE" "$key" <<'PY'
import json, os, sys
path, key = sys.argv[1], sys.argv[2]
if not os.path.exists(path):
    sys.exit(0)
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    data = {}
data.pop(key, None)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

node_get() {
  local key="$1" field="$2"
  python3 - "$BUDS_NODES_FILE" "$key" "$field" <<'PY'
import json, os, sys
path, key, field = sys.argv[1], sys.argv[2], sys.argv[3]
if not os.path.exists(path):
    sys.exit(0)
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    v = data.get(key, {}).get(field, "")
    print("" if v is None else v)
except Exception:
    pass
PY
}

urlencode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

gen_rand_pass() {
  # 32-char alphanumeric safe password (no URL/YAML edge cases)
  openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 28
}

# ------------------------------ Network & BBR ---------------------------------
setup_bbr_and_buffers() {
  info "正在配置内核 BBR + fq 队列调度 + 16MB TCP/UDP 缓冲区..."
  modprobe tcp_bbr 2>/dev/null || true

  cat > /etc/sysctl.d/99-buds-network.conf <<'EOF'
# Managed by buds - High-BDP TCP/UDP tuning for BBR + Xray + Hysteria 2
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
EOF

  sysctl --system >/dev/null 2>&1 || sysctl -p /etc/sysctl.d/99-buds-network.conf >/dev/null 2>&1 || true
  if command -v tc >/dev/null 2>&1; then
    tc qdisc replace dev "$DEFAULT_IFACE" root fq 2>/dev/null || true
  fi

  local cc qdisc rmem
  cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo unknown)"
  qdisc="$(tc qdisc show dev "$DEFAULT_IFACE" 2>/dev/null | awk 'NR==1{print $2}')"
  rmem="$(sysctl -n net.core.rmem_max 2>/dev/null || echo unknown)"
  ok "内核网络优化已生效: CC=${cc}, ${DEFAULT_IFACE} qdisc=${qdisc:-unknown}, rmem_max=${rmem}"
}

# ------------------------------ Port & Firewall -------------------------------
validate_port() {
  local p="$1"
  [[ "$p" =~ ^[0-9]+$ ]] && (( p >= 1 && p <= 65535 ))
}

check_port_occupancy() {
  # Usage: check_port_occupancy <tcp|udp> <port>
  local proto="$1" port="$2" out
  if [[ "$proto" == "tcp" ]]; then
    out="$(ss -tlnp 2>/dev/null | awk -v p=":${port}" '$4 ~ (p"$") {print $0}')"
  else
    out="$(ss -ulnp 2>/dev/null | awk -v p=":${port}" '$4 ~ (p"$") {print $0}')"
  fi
  if [[ -n "$out" ]]; then
    warn "检测到 ${proto^^} 端口 ${port} 当前已被监听:"
    printf "  ${C_DIM}%s${C_RESET}\n" "$out"
    return 0
  fi
  return 1
}

detect_firewall_backend() {
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
    echo "ufw"
  elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
    echo "firewalld"
  else
    echo "none"
  fi
}

check_port_firewall() {
  # Usage: check_port_firewall <tcp|udp> <port_or_range e.g. 443 or 24300:24400>
  local proto="$1" prange="$2" fw
  fw="$(detect_firewall_backend)"
  if [[ "$fw" == "none" ]]; then
    printf "${C_GREEN}系统防火墙未拦截（未启用 UFW/firewalld；请同时确保云服务商安全组已放行 %s/%s）${C_RESET}\n" "$prange" "$proto"
    return 0
  elif [[ "$fw" == "ufw" ]]; then
    if ufw status 2>/dev/null | grep -qE "^${prange}/${proto}[[:space:]]+ALLOW"; then
      printf "${C_GREEN}UFW 已放行 %s/%s${C_RESET}\n" "$prange" "$proto"
      return 0
    else
      printf "${C_YELLOW}UFW 尚未明确放行 %s/%s${C_RESET}\n" "$prange" "$proto"
      return 1
    fi
  elif [[ "$fw" == "firewalld" ]]; then
    local fspec="${prange/:/-}/${proto}"
    if firewall-cmd --list-ports 2>/dev/null | tr ' ' '\n' | grep -qx "$fspec"; then
      printf "${C_GREEN}firewalld 已放行 %s${C_RESET}\n" "$fspec"
      return 0
    else
      printf "${C_YELLOW}firewalld 尚未明确放行 %s${C_RESET}\n" "$fspec"
      return 1
    fi
  fi
}

open_firewall_ports() {
  # Args: list of "<port_or_range>/<proto>" e.g. "443/tcp" "24300:24400/udp"
  local rules=("$@")
  local fw
  fw="$(detect_firewall_backend)"

  echo ""
  title "端口放行与防火墙引导"
  info "正在检测本次所需端口的防火墙放行状态..."
  for r in "${rules[@]}"; do
    local p="${r%/*}" proto="${r#*/}"
    printf "  • %-16s -> " "$r"
    check_port_firewall "$proto" "$p" || true
  done
  echo ""

  if [[ "$fw" == "ufw" ]]; then
    printf "检测到系统正在运行 ${C_BOLD}UFW${C_RESET}。是否自动放行上述端口（并保留 SSH %s/tcp）？\n" "$SSH_PORT"
    printf "  ${C_CYAN}1)${C_RESET} 立即自动放行 [推荐]\n"
    printf "  ${C_CYAN}2)${C_RESET} 暂不修改\n"
    read -r -p "请选择 [默认 1]: " ans
    ans="${ans:-1}"
    if [[ "$ans" == "1" ]]; then
      ufw allow "${SSH_PORT}/tcp" >/dev/null 2>&1 || true
      for r in "${rules[@]}"; do
        ufw allow "$r" >/dev/null 2>&1 && ok "UFW 已放行: $r"
      done
    fi
  elif [[ "$fw" == "firewalld" ]]; then
    printf "检测到系统正在运行 ${C_BOLD}firewalld${C_RESET}。是否自动放行上述端口（并保留 SSH %s/tcp）？\n" "$SSH_PORT"
    printf "  ${C_CYAN}1)${C_RESET} 立即自动放行 [推荐]\n"
    printf "  ${C_CYAN}2)${C_RESET} 暂不修改\n"
    read -r -p "请选择 [默认 1]: " ans
    ans="${ans:-1}"
    if [[ "$ans" == "1" ]]; then
      firewall-cmd --permanent --add-port="${SSH_PORT}/tcp" >/dev/null 2>&1 || true
      for r in "${rules[@]}"; do
        local fspec="${r/:/-}"
        firewall-cmd --permanent --add-port="$fspec" >/dev/null 2>&1 && ok "firewalld 已放行: $fspec"
      done
      firewall-cmd --reload >/dev/null 2>&1 || true
    fi
  else
    printf "当前系统未启用 UFW / firewalld（默认全放行）。是否顺手开启防火墙并仅放行 SSH(%s) + 代理端口？\n" "$SSH_PORT"
    printf "  ${C_CYAN}1)${C_RESET} 开启系统防火墙并自动放行 SSH(%s/tcp) + 所需代理端口 [推荐安全加固]\n" "$SSH_PORT"
    printf "  ${C_CYAN}2)${C_RESET} 保持当前状态（暂不开防火墙）\n"
    read -r -p "请选择 [默认 2]: " ans
    ans="${ans:-2}"
    if [[ "$ans" == "1" ]]; then
      enable_system_firewall "${rules[@]}"
    fi
  fi
  warn "提示：如果你用的是阿里云/腾讯云/AWS/Oracle/GCP 等带「云端安全组」的 VPS，请务必也在云厂商网页后台放行对应端口！"
}

enable_system_firewall() {
  local extra_rules=("$@")
  # Also collect all ports from existing buds nodes so we never cut off already deployed nodes
  local existing_rules=()
  if [[ -f "$BUDS_NODES_FILE" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] && existing_rules+=("$line")
    done < <(python3 - "$BUDS_NODES_FILE" <<'PY'
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        d = json.load(f)
except Exception:
    sys.exit(0)
if "hy2" in d:
    p = d["hy2"].get("port")
    if p: print(f"{p}/udp")
    if d["hy2"].get("tls_mode") == "acme": print("80/tcp")
    pr = d["hy2"].get("hop_range")
    if pr: print(f"{pr.replace('-', ':')}/udp")
if "reality" in d:
    p = d["reality"].get("port")
    if p: print(f"{p}/tcp")
if "cf_cdn" in d:
    p = d["cf_cdn"].get("port")
    if p: print(f"{p}/tcp")
PY
    )
  fi

  local all_rules=("${SSH_PORT}/tcp" "${existing_rules[@]}" "${extra_rules[@]}")

  if [[ "$PKG_MGR" == "apt" ]]; then
    if ! command -v ufw >/dev/null 2>&1; then
      info "正在安装 UFW..."
      DEBIAN_FRONTEND=noninteractive apt-get update -qq && apt-get install -y -qq ufw >/dev/null
    fi
    ufw default deny incoming >/dev/null 2>&1
    ufw default allow outgoing >/dev/null 2>&1
    for r in "${all_rules[@]}"; do
      ufw allow "$r" >/dev/null 2>&1 || true
    done
    ufw --force enable >/dev/null 2>&1
    ok "UFW 已启用，并放行 SSH(${SSH_PORT}/tcp) 及全部已配置的代理端口。"
  else
    if ! command -v firewall-cmd >/dev/null 2>&1; then
      info "正在安装 firewalld..."
      "$PKG_MGR" install -y -q firewalld >/dev/null 2>&1 || true
    fi
    if command -v firewall-cmd >/dev/null 2>&1; then
      systemctl enable --now firewalld >/dev/null 2>&1
      for r in "${all_rules[@]}"; do
        firewall-cmd --permanent --add-port="${r/:/-}" >/dev/null 2>&1 || true
      done
      firewall-cmd --reload >/dev/null 2>&1 || true
      ok "firewalld 已启用，并放行 SSH(${SSH_PORT}/tcp) 及全部已配置的代理端口。"
    else
      warn "未能安装 firewalld，请手动配置防火墙。"
    fi
  fi
}

# ------------------------------ Port Hopping (HY2) ----------------------------
setup_hy2_porthopping() {
  local start_p="$1" end_p="$2" dst_p="$3"
  local nft_file="${BUDS_DIR}/hy2-porthopping.nft"
  local svc_file="/etc/systemd/system/buds-hy2-porthopping.service"

  if command -v nft >/dev/null 2>&1; then
    cat > "$nft_file" <<EOF
table inet buds_hy2_porthopping {
}
flush table inet buds_hy2_porthopping
table inet buds_hy2_porthopping {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "${DEFAULT_IFACE}" udp dport ${start_p}-${end_p} counter redirect to :${dst_p}
    }
}
EOF
    nft -f "$nft_file"

    cat > "$svc_file" <<EOF
[Unit]
Description=Buds Hysteria 2 UDP Port Hopping (nftables)
After=network-online.target nftables.service ufw.service firewalld.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f ${nft_file}
ExecStop=/usr/sbin/nft delete table inet buds_hy2_porthopping

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now buds-hy2-porthopping.service >/dev/null 2>&1
    ok "UDP 端口跳跃已通过 nftables 生效并持久化: ${DEFAULT_IFACE} UDP ${start_p}-${end_p} -> :${dst_p}"
  elif command -v iptables >/dev/null 2>&1; then
    iptables -t nat -A PREROUTING -i "$DEFAULT_IFACE" -p udp --dport "${start_p}:${end_p}" -j REDIRECT --to-ports "$dst_p"
    cat > "$svc_file" <<EOF
[Unit]
Description=Buds Hysteria 2 UDP Port Hopping (iptables)
After=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/sbin/iptables -t nat -A PREROUTING -i ${DEFAULT_IFACE} -p udp --dport ${start_p}:${end_p} -j REDIRECT --to-ports ${dst_p}
ExecStop=/sbin/iptables -t nat -D PREROUTING -i ${DEFAULT_IFACE} -p udp --dport ${start_p}:${end_p} -j REDIRECT --to-ports ${dst_p}

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable buds-hy2-porthopping.service >/dev/null 2>&1
    ok "UDP 端口跳跃已通过 iptables 生效并持久化: ${DEFAULT_IFACE} UDP ${start_p}-${end_p} -> :${dst_p}"
  else
    err "系统缺少 nftables 与 iptables，无法配置端口跳跃。"
    return 1
  fi
}

clear_hy2_porthopping() {
  systemctl disable --now buds-hy2-porthopping.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/buds-hy2-porthopping.service "${BUDS_DIR}/hy2-porthopping.nft"
  nft delete table inet buds_hy2_porthopping >/dev/null 2>&1 || true
  systemctl daemon-reload >/dev/null 2>&1 || true
}

# ------------------------------ Official Installers ---------------------------
install_official_hysteria_bin() {
  info "正在获取官方 apernet/hysteria 最新版本..."
  local tag url tmp
  tag="$(curl -fsSL https://api.github.com/repos/apernet/hysteria/releases/latest | python3 -c 'import sys,json; print(json.load(sys.stdin)["tag_name"])' 2>/dev/null || true)"
  if [[ -z "$tag" ]]; then
    err "获取 Hysteria 最新版本失败，请检查 VPS 访问 GitHub 网络。"
    return 1
  fi
  url="https://github.com/apernet/hysteria/releases/download/${tag}/hysteria-linux-${ARCH_STD}"
  tmp="$(mktemp -d)"
  info "正在下载官方二进制: ${tag} (linux-${ARCH_STD})..."
  if ! curl -fsSL -o "${tmp}/hysteria" "$url"; then
    rm -rf "$tmp"
    err "下载 Hysteria 失败: ${url}"
    return 1
  fi
  install -m 755 "${tmp}/hysteria" "$HY2_BIN"
  rm -rf "$tmp"

  id -u hysteria >/dev/null 2>&1 || useradd --system --home-dir /var/lib/hysteria --create-home --shell /usr/sbin/nologin hysteria
  mkdir -p "$HY2_CONF_DIR" /var/lib/hysteria
  chown hysteria:hysteria /var/lib/hysteria
  chmod 750 /var/lib/hysteria

  cat > /etc/systemd/system/hysteria-server.service <<EOF
[Unit]
Description=Hysteria Server Service (Official apernet/hysteria)
Documentation=https://v2.hysteria.network/
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=hysteria
Group=hysteria
WorkingDirectory=/var/lib/hysteria
Environment=HYSTERIA_LOG_LEVEL=info
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
NoNewPrivileges=true
ExecStart=${HY2_BIN} server --config ${HY2_CONF}
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  ok "官方 Hysteria 2 安装完成: $("${HY2_BIN}" version 2>/dev/null | awk '/Version:/{print $2; exit}')"
}

install_official_xray_bin() {
  local force="${1:-0}"
  if [[ "$force" != "1" && -x "$XRAY_BIN" ]]; then
    local cur
    cur="$("$XRAY_BIN" version 2>/dev/null | head -n 1)"
    ok "检测到已安装官方 Xray-core: ${cur}"
    return 0
  fi

  info "正在获取官方 XTLS/Xray-core 最新版本..."
  local zip_name tag url dgst_url tmp expected actual
  if [[ "$ARCH_STD" == "amd64" ]]; then
    zip_name="Xray-linux-64.zip"
  else
    zip_name="Xray-linux-arm64-v8a.zip"
  fi
  tag="$(curl -fsSL https://api.github.com/repos/XTLS/Xray-core/releases/latest | python3 -c 'import sys,json; print(json.load(sys.stdin)["tag_name"])' 2>/dev/null || true)"
  if [[ -z "$tag" ]]; then
    err "获取 Xray-core 最新版本失败，请检查 VPS 访问 GitHub 网络。"
    return 1
  fi

  url="https://github.com/XTLS/Xray-core/releases/download/${tag}/${zip_name}"
  dgst_url="${url}.dgst"
  tmp="$(mktemp -d)"

  info "正在下载官方发行包 ${tag} (${zip_name}) 并进行 SHA-256 校验..."
  if ! curl -fsSL -o "${tmp}/${zip_name}" "$url" || ! curl -fsSL -o "${tmp}/${zip_name}.dgst" "$dgst_url"; then
    rm -rf "$tmp"
    err "下载 Xray-core 或校验文件失败。"
    return 1
  fi

  expected="$(awk -F'= ' '/SHA2-256|SHA256/{print $2; exit}' "${tmp}/${zip_name}.dgst" | tr -d '[:space:]')"
  actual="$(sha256sum "${tmp}/${zip_name}" | awk '{print $1}')"
  if [[ -z "$expected" || "$expected" != "$actual" ]]; then
    rm -rf "$tmp"
    err "SHA-256 校验失败！(期望: ${expected}, 实际: ${actual})"
    return 1
  fi
  ok "SHA-256 校验通过: ${actual:0:16}..."

  python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "${tmp}/${zip_name}" "${tmp}/ext"
  install -m 755 "${tmp}/ext/xray" "$XRAY_BIN"
  mkdir -p "$XRAY_ASSET_DIR"
  [[ -f "${tmp}/ext/geoip.dat" ]] && install -m 644 "${tmp}/ext/geoip.dat" "${XRAY_ASSET_DIR}/geoip.dat"
  [[ -f "${tmp}/ext/geosite.dat" ]] && install -m 644 "${tmp}/ext/geosite.dat" "${XRAY_ASSET_DIR}/geosite.dat"
  rm -rf "$tmp"

  id -u xray >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin xray
  mkdir -p "$XRAY_CONF_DIR"
  chown xray:xray "$XRAY_CONF_DIR"
  chmod 750 "$XRAY_CONF_DIR"

  cat > /etc/systemd/system/xray.service <<EOF
[Unit]
Description=Xray Service (Official XTLS/Xray-core)
Documentation=https://github.com/XTLS/Xray-core
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=xray
Group=xray
Environment=XRAY_LOCATION_ASSET=${XRAY_ASSET_DIR}
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ProtectSystem=strict
PrivateTmp=true
ReadOnlyPaths=${XRAY_CONF_DIR} ${XRAY_ASSET_DIR}
LimitNOFILE=1048576
ExecStart=${XRAY_BIN} run -config ${XRAY_CONF}
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  ok "官方 Xray-core 安装完成: $("$XRAY_BIN" version 2>/dev/null | head -n 1)"
}

ensure_xray_base_config() {
  local ds="UseIPv4"
  [[ -n "$SERVER_IPV6" ]] && ds="AsIs"
  if [[ ! -f "$XRAY_CONF" ]]; then
    cat > "$XRAY_CONF" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "streamSettings": {
        "sockopt": {
          "domainStrategy": "${ds}"
        }
      }
    },
    {
      "tag": "block",
      "protocol": "blackhole"
    }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      {
        "type": "field",
        "ip": [
          "geoip:private"
        ],
        "outboundTag": "block"
      }
    ]
  }
}
EOF
    chown xray:xray "$XRAY_CONF"
    chmod 600 "$XRAY_CONF"
  fi
}

# ------------------------------ Module 1: Hysteria 2 --------------------------
deploy_hysteria2() {
  title "部署方案 1：官方原版 Hysteria 2（自动开启 BBR + fq + 16MB 缓冲）"
  ensure_dependencies
  setup_bbr_and_buffers
  install_official_hysteria_bin || { pause; return 1; }

  # 1. Main UDP port
  echo ""
  printf "${C_BOLD}【步骤 1/5】设置 Hysteria 2 主监听 UDP 端口${C_RESET}\n"
  printf "  ${C_DIM}说明：可输入 1–65535 之间任意未占用的 UDP 端口。\n"
  printf "       • 推荐 443（可与 Xray Reality 的 TCP 443 共存，互不冲突）或高位端口（如 24300）。\n"
  printf "       • 避开 1–1023 中除 443 外的常见系统端口。${C_RESET}\n"
  local port
  while true; do
    read -r -p "请输入主 UDP 端口 [默认 443]: " port
    port="${port:-443}"
    if ! validate_port "$port"; then
      err "端口无效，请输入 1–65535 之间的数字。"
      continue
    fi
    if check_port_occupancy udp "$port"; then
      read -r -p "该端口已被占用（若是旧 Hysteria 覆盖可继续），是否继续使用 ${port}? [y/N]: " c
      [[ "${c,,}" == "y" ]] && break
    else
      ok "UDP ${port} 当前空闲。"
      break
    fi
  done

  # 2. Port hopping
  echo ""
  printf "${C_BOLD}【步骤 2/5】是否启用 UDP 端口跳跃（Port Hopping）${C_RESET}\n"
  printf "  ${C_DIM}说明：端口跳跃可定期变换 UDP 目标端口，有效缓解运营商对单一 UDP 端口（如 UDP 443）的 QoS 限速。\n"
  printf "       • 合法范围最大到 65535，推荐在 20000–60000 内选小段（如 24300-24400）或大段（如 20000-50000）。\n"
  printf "       • 注意不要覆盖其他已监听的 UDP 服务端口。${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} 启用端口跳跃（推荐）\n"
  printf "  ${C_CYAN}2)${C_RESET} 不启用（仅单端口 %s）\n" "$port"
  local hop_choice hop_range="" hop_start="" hop_end=""
  read -r -p "请选择 [默认 1]: " hop_choice
  hop_choice="${hop_choice:-1}"
  if [[ "$hop_choice" == "1" ]]; then
    while true; do
      read -r -p "请输入端口跳跃范围（格式 起始-结束）[默认 24300-24400]: " hop_range
      hop_range="${hop_range:-24300-24400}"
      if [[ "$hop_range" =~ ^([0-9]+)-([0-9]+)$ ]]; then
        hop_start="${BASH_REMATCH[1]}"
        hop_end="${BASH_REMATCH[2]}"
        if validate_port "$hop_start" && validate_port "$hop_end" && (( hop_start < hop_end )); then
          ok "已设置 UDP 端口跳跃范围: ${hop_start}-${hop_end} -> :${port}"
          break
        fi
      fi
      err "格式错误，请输入如 24300-24400（起始端口小于结束端口，且在 1–65535 之间）。"
    done
  fi

  # 3. Domain & TLS
  echo ""
  printf "${C_BOLD}【步骤 3/5】配置域名与 TLS 证书${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} 使用自己的域名 + ACME 自动申请 Let's Encrypt 正规证书 [推荐]\n"
  printf "  ${C_CYAN}2)${C_RESET} 无域名，自动生成 10 年自签证书（客户端需开启跳过证书验证）\n"
  local tls_choice tls_mode="acme" domain="" email="" sni=""
  read -r -p "请选择 [默认 1]: " tls_choice
  tls_choice="${tls_choice:-1}"

  if [[ "$tls_choice" == "1" ]]; then
    tls_mode="acme"
    echo ""
    printf "  ${C_YELLOW}▶ Cloudflare / DNS 解析引导：${C_RESET}\n"
    printf "    1. 登录你的 DNS 服务商（如 Cloudflare 控制台 -> DNS -> 记录）；\n"
    printf "    2. 添加一条 ${C_BOLD}A 记录${C_RESET}，将域名指向本机公网 IP：${C_GREEN}${SERVER_IPV4}${C_RESET}；\n"
    printf "    3. ${C_RED}${C_BOLD}务必关闭 Cloudflare 橙色小云朵（选“仅 DNS / 灰云”）${C_RESET}，因为 Hysteria 2 走直连 UDP！\n"
    printf "    4. 确保本机 TCP 80 端口未被占用（ACME HTTP-01 验证需要临时使用 TCP 80）。\n\n"
    while true; do
      read -r -p "请输入已解析到本机的域名（如 hy2.example.com）: " domain
      domain="$(printf '%s' "$domain" | tr -d '[:space:]')"
      [[ -n "$domain" && "$domain" == *.* ]] && break
      err "请输入有效的域名。"
    done
    local resolved
    resolved="$(python3 -c 'import socket,sys
try:
  print(socket.gethostbyname(sys.argv[1]))
except Exception:
  pass' "$domain")"
    if [[ "$resolved" == "$SERVER_IPV4" ]]; then
      ok "域名 ${domain} 已正确解析到本机 IP (${SERVER_IPV4})！"
    else
      warn "当前探测 ${domain} -> ${resolved:-未解析}（本机 IP 为 ${SERVER_IPV4}）。请确认已关掉 CF 小云朵或等待 DNS 生效。"
      read -r -p "仍要继续申请 ACME 证书吗？[Y/n]: " cont
      [[ "${cont,,}" == "n" ]] && return 0
    fi
    if check_port_occupancy tcp 80; then
      warn "TCP 80 被占用可能导致 ACME HTTP-01 申请证书失败。"
    fi
    read -r -p "请输入用于 ACME 证书通知的邮箱 [默认 admin@${domain}]: " email
    email="${email:-admin@${domain}}"
    sni="$domain"
  else
    tls_mode="selfsigned"
    read -r -p "请输入自签证书伪装 SNI [默认 www.bing.com]: " sni
    sni="${sni:-www.bing.com}"
    domain="${SERVER_IPV4}"
    openssl ecparam -name prime256v1 -genkey -noout -out "${HY2_CONF_DIR}/server.key"
    openssl req -new -x509 -sha256 -days 3650 \
      -key "${HY2_CONF_DIR}/server.key" \
      -out "${HY2_CONF_DIR}/server.crt" \
      -subj "/CN=${sni}" \
      -addext "subjectAltName=DNS:${sni}"
    chown hysteria:hysteria "${HY2_CONF_DIR}/server.key" "${HY2_CONF_DIR}/server.crt"
    chmod 600 "${HY2_CONF_DIR}/server.key"
    chmod 644 "${HY2_CONF_DIR}/server.crt"
    ok "已生成 10 年期自签证书 (${HY2_CONF_DIR}/server.crt)。"
  fi

  # 4. Password & Obfs
  echo ""
  printf "${C_BOLD}【步骤 4/5】设置认证密码与 Salamander 混淆${C_RESET}\n"
  local default_pw pw obfs_choice obfs_pw="" masq_url
  default_pw="$(gen_rand_pass)"
  read -r -p "请输入连接认证密码 [直接回车使用随机密码]: " pw
  pw="${pw:-$default_pw}"

  printf "  是否启用 ${C_BOLD}Salamander${C_RESET} UDP 混淆（防止被直接识别为 QUIC/Hysteria 特征）？\n"
  printf "  ${C_CYAN}1)${C_RESET} 启用 Salamander 混淆 [推荐]\n"
  printf "  ${C_CYAN}2)${C_RESET} 不启用混淆\n"
  read -r -p "请选择 [默认 1]: " obfs_choice
  obfs_choice="${obfs_choice:-1}"
  if [[ "$obfs_choice" == "1" ]]; then
    local def_obfs
    def_obfs="$(gen_rand_pass)"
    read -r -p "请输入 Salamander 混淆密码 [直接回车使用随机密码]: " obfs_pw
    obfs_pw="${obfs_pw:-$def_obfs}"
  fi

  read -r -p "请输入伪装反代目标网站 [默认 https://www.microsoft.com/]: " masq_url
  masq_url="${masq_url:-https://www.microsoft.com/}"

  # 5. Write config & start
  echo ""
  printf "${C_BOLD}【步骤 5/5】写入配置并启动 Hysteria 2${C_RESET}\n"
  {
    echo "listen: \":${port}\""
    echo ""
    if [[ "$tls_mode" == "acme" ]]; then
      echo "acme:"
      echo "  domains:"
      echo "    - ${domain}"
      echo "  email: ${email}"
      echo "  type: http"
    else
      echo "tls:"
      echo "  cert: ${HY2_CONF_DIR}/server.crt"
      echo "  key: ${HY2_CONF_DIR}/server.key"
    fi
    echo ""
    echo "auth:"
    echo "  type: password"
    echo "  password: \"${pw}\""
    if [[ -n "$obfs_pw" ]]; then
      echo ""
      echo "obfs:"
      echo "  type: salamander"
      echo "  salamander:"
      echo "    password: \"${obfs_pw}\""
    fi
    echo ""
    echo "masquerade:"
    echo "  type: proxy"
    echo "  proxy:"
    echo "    url: \"${masq_url}\""
    echo "    rewriteHost: true"
  } > "$HY2_CONF"

  chown hysteria:hysteria "$HY2_CONF"
  chmod 600 "$HY2_CONF"

  # Firewall rules before ACME so TCP 80 is reachable if firewall is active
  local fw_rules=("${port}/udp")
  [[ "$tls_mode" == "acme" ]] && fw_rules+=("80/tcp")
  [[ -n "$hop_range" ]] && fw_rules+=("${hop_start}:${hop_end}/udp")
  open_firewall_ports "${fw_rules[@]}"

  if [[ -n "$hop_range" ]]; then
    setup_hy2_porthopping "$hop_start" "$hop_end" "$port"
  else
    clear_hy2_porthopping
  fi

  systemctl enable --now hysteria-server.service >/dev/null 2>&1 || true
  systemctl restart hysteria-server.service
  sleep 2

  if systemctl is-active --quiet hysteria-server.service; then
    ok "Hysteria 2 服务已启动运行！"
  else
    err "Hysteria 2 启动异常，最近日志如下："
    journalctl -u hysteria-server.service -n 20 --no-pager
    pause
    return 1
  fi

  local insecure="false"
  [[ "$tls_mode" == "selfsigned" ]] && insecure="true"

  local json_payload
  json_payload="$(python3 - "$domain" "$port" "$hop_range" "$pw" "$obfs_pw" "$sni" "$tls_mode" "$insecure" <<'PY'
import json, sys
print(json.dumps({
  "server": sys.argv[1],
  "port": int(sys.argv[2]),
  "hop_range": sys.argv[3],
  "password": sys.argv[4],
  "obfs_password": sys.argv[5],
  "sni": sys.argv[6],
  "tls_mode": sys.argv[7],
  "insecure": (sys.argv[8] == "true")
}))
PY
  )"
  node_set "hy2" "$json_payload"

  echo ""
  print_hy2_client_info
  prompt_optional_clash
  pause
}

# ------------------------------ Module 2: VLESS + Reality ---------------------
probe_reality_target() {
  local h="$1"
  local rtt tls
  rtt="$(curl -o /dev/null -s -w "%{time_connect}" --connect-timeout 3 "https://${h}" 2>/dev/null || echo "fail")"
  tls="$(timeout 4 openssl s_client -connect "${h}:443" -servername "$h" -alpn h2 -tls1_3 </dev/null 2>/dev/null | grep -E "Server Temp Key|ALPN protocol" | tr '\n' ' ' || true)"
  printf "  • %-22s | RTT: %-8s | %s\n" "$h" "${rtt}s" "${tls:-握手检测失败}"
}

deploy_vless_reality() {
  title "部署方案 2：官方 Xray-core VLESS + XTLS-Vision + Reality（TCP 抗 UDP QoS）"
  ensure_dependencies
  setup_bbr_and_buffers
  install_official_xray_bin 0 || { pause; return 1; }
  ensure_xray_base_config

  # 1. TCP port
  echo ""
  printf "${C_BOLD}【步骤 1/4】设置 VLESS + Reality 监听 TCP 端口${C_RESET}\n"
  printf "  ${C_DIM}说明：可输入 1–65535 之间任意未占用的 TCP 端口。\n"
  printf "       • 强烈推荐 443（伪装成标准 HTTPS 流量最隐蔽，且与 Hysteria 2 的 UDP 443 零冲突）。\n"
  printf "       • 如果本机 443 已被 Nginx/Caddy 建站占用，可改用 8443、2053、2083、4433 等高位端口。${C_RESET}\n"
  local port
  while true; do
    read -r -p "请输入 TCP 端口 [默认 443]: " port
    port="${port:-443}"
    if ! validate_port "$port"; then
      err "端口无效，请输入 1–65535 之间的数字。"
      continue
    fi
    if check_port_occupancy tcp "$port"; then
      read -r -p "TCP ${port} 已被监听（若为现有 Xray 覆盖可继续），是否继续使用 ${port}? [y/N]: " c
      [[ "${c,,}" == "y" ]] && break
    else
      ok "TCP ${port} 当前空闲。"
      break
    fi
  done

  # 2. Target domain
  echo ""
  printf "${C_BOLD}【步骤 2/4】选择 Reality 伪装目标站点（无需自有域名/无需证书）${C_RESET}\n"
  printf "  ${C_DIM}说明：优先选支持 TLS 1.3 + H2 + X25519、未被滥用且离本 VPS 延迟低的海外大站。${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} www.oracle.com     [默认推荐，Xray 零告警]\n"
  printf "  ${C_CYAN}2)${C_RESET} www.cisco.com\n"
  printf "  ${C_CYAN}3)${C_RESET} www.dell.com\n"
  printf "  ${C_CYAN}4)${C_RESET} addons.mozilla.org\n"
  printf "  ${C_CYAN}5)${C_RESET} www.redhat.com\n"
  printf "  ${C_CYAN}6)${C_RESET} 自动实测上述 5 个站点延迟并选择最快\n"
  printf "  ${C_CYAN}7)${C_RESET} 手动输入自定义目标域名\n"
  local t_choice sni="www.oracle.com"
  read -r -p "请选择 [默认 1]: " t_choice
  t_choice="${t_choice:-1}"
  case "$t_choice" in
    1) sni="www.oracle.com" ;;
    2) sni="www.cisco.com" ;;
    3) sni="www.dell.com" ;;
    4) sni="addons.mozilla.org" ;;
    5) sni="www.redhat.com" ;;
    6)
      info "正在从本机实测各候选目标站延迟与 TLS 1.3 / X25519..."
      local best_host="www.oracle.com" best_rtt="999"
      for h in www.oracle.com www.cisco.com www.dell.com addons.mozilla.org www.redhat.com; do
        local rtt
        rtt="$(curl -o /dev/null -s -w "%{time_connect}" --connect-timeout 3 "https://${h}" 2>/dev/null || echo "999")"
        probe_reality_target "$h"
        if python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) < float(sys.argv[2]) else 1)" "$rtt" "$best_rtt" 2>/dev/null; then
          best_rtt="$rtt"
          best_host="$h"
        fi
      done
      sni="$best_host"
      ok "自动选定最快目标站: ${sni} (${best_rtt}s)"
      ;;
    7)
      read -r -p "请输入自定义目标域名（不带 https://，如 www.amd.com）: " sni
      sni="$(printf '%s' "$sni" | tr -d '[:space:]')"
      [[ -z "$sni" ]] && sni="www.oracle.com"
      probe_reality_target "$sni"
      ;;
    *) sni="www.oracle.com" ;;
  esac

  # 3. Credentials
  echo ""
  printf "${C_BOLD}【步骤 3/4】生成 Reality 凭证（默认全部随机生成）${C_RESET}\n"
  local def_uuid uuid x_out priv_key pub_key def_sid sid
  def_uuid="$("$XRAY_BIN" uuid)"
  read -r -p "请输入 UUID [回车使用随机 ${def_uuid}]: " uuid
  uuid="${uuid:-$def_uuid}"

  x_out="$("$XRAY_BIN" x25519)"
  priv_key="$(printf '%s\n' "$x_out" | awk -F': *' '/Private/{print $2; exit}')"
  pub_key="$(printf '%s\n' "$x_out" | awk -F': *' '/Public|Password/{print $2; exit}')"
  def_sid="$(openssl rand -hex 8)"
  read -r -p "请输入 ShortId（1–16位十六进制）[回车使用随机 ${def_sid}]: " sid
  sid="${sid:-$def_sid}"

  # 4. Merge into /etc/xray/config.json & start
  echo ""
  printf "${C_BOLD}【步骤 4/4】增量写入 Xray 配置并启动服务${C_RESET}\n"
  cp -a "$XRAY_CONF" "${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)" 2>/dev/null || true

  python3 - "$XRAY_CONF" "$port" "$uuid" "$sni" "$priv_key" "$sid" <<'PY'
import json, sys
path, port, uuid, sni, priv, sid = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6]
with open(path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

cfg["inbounds"] = [ib for ib in cfg.get("inbounds", []) if ib.get("tag") != "vless-reality-in"]
cfg["inbounds"].append({
    "tag": "vless-reality-in",
    "listen": "0.0.0.0",
    "port": port,
    "protocol": "vless",
    "settings": {
        "clients": [{"id": uuid, "flow": "xtls-rprx-vision"}],
        "decryption": "none"
    },
    "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
            "show": False,
            "target": f"{sni}:443",
            "xver": 0,
            "serverNames": [sni],
            "privateKey": priv,
            "shortIds": [sid]
        }
    },
    "sniffing": {
        "enabled": True,
        "destOverride": ["http", "tls", "quic"],
        "routeOnly": True
    }
})

with open(path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
PY

  chown xray:xray "$XRAY_CONF"
  chmod 600 "$XRAY_CONF"

  if ! "$XRAY_BIN" run -test -config "$XRAY_CONF"; then
    err "Xray 配置校验失败，请检查上述输出。"
    pause
    return 1
  fi

  open_firewall_ports "${port}/tcp"

  systemctl enable --now xray.service >/dev/null 2>&1 || true
  systemctl restart xray.service
  sleep 1

  if systemctl is-active --quiet xray.service; then
    ok "官方 Xray-core（VLESS + Reality）已启动运行！"
  else
    err "Xray 启动失败，最近日志："
    journalctl -u xray.service -n 20 --no-pager
    pause
    return 1
  fi

  local json_payload
  json_payload="$(python3 - "$SERVER_IPV4" "$port" "$uuid" "$sni" "$pub_key" "$sid" <<'PY'
import json, sys
print(json.dumps({
  "server": sys.argv[1],
  "port": int(sys.argv[2]),
  "uuid": sys.argv[3],
  "sni": sys.argv[4],
  "public_key": sys.argv[5],
  "short_id": sys.argv[6],
  "fp": "chrome"
}))
PY
  )"
  node_set "reality" "$json_payload"

  echo ""
  print_reality_client_info
  prompt_optional_clash
  pause
}

# ------------------------------ Module 3: VLESS + CF CDN ----------------------
deploy_vless_cf() {
  title "部署方案 3：官方 Xray VLESS + WS/XHTTP + TLS + Cloudflare CDN 优选 IP"
  ensure_dependencies
  setup_bbr_and_buffers
  install_official_xray_bin 0 || { pause; return 1; }
  ensure_xray_base_config

  # 1. Transport
  echo ""
  printf "${C_BOLD}【步骤 1/5】选择 Cloudflare CDN 传输协议${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} WebSocket (WS)  — Clash Verge / v2rayN / Shadowrocket 100%% 通用兼容 [推荐]\n"
  printf "  ${C_CYAN}2)${C_RESET} XHTTP           — Xray 新一代传输（支持 H2/H3，v2rayN/Xray 最新版推荐）\n"
  local tr_choice transport="ws"
  read -r -p "请选择 [默认 1]: " tr_choice
  tr_choice="${tr_choice:-1}"
  [[ "$tr_choice" == "2" ]] && transport="xhttp"

  # 2. Port (CF supported HTTPS ports)
  echo ""
  printf "${C_BOLD}【步骤 2/5】选择监听 TCP 端口（必须为 Cloudflare 支持的 HTTPS 代理端口）${C_RESET}\n"
  printf "  ${C_DIM}说明：Cloudflare 免费版橙色小云朵（Proxied）仅支持以下 6 个 HTTPS 端口：\n"
  printf "       ${C_GREEN}443  |  2053  |  2083  |  2087  |  2096  |  8443${C_RESET}\n"
  printf "  ${C_DIM}     • 如果 TCP 443 已给 VLESS + Reality 使用，推荐选 ${C_BOLD}8443${C_RESET}${C_DIM} 或 ${C_BOLD}2096${C_RESET}${C_DIM}（共存不冲突）。${C_RESET}\n"
  local def_port="8443"
  if ! ss -tlnp 2>/dev/null | grep -qE ':443[[:space:]]'; then
    def_port="443"
  fi
  local port
  while true; do
    read -r -p "请输入 Cloudflare HTTPS 端口 [默认 ${def_port}]: " port
    port="${port:-$def_port}"
    case "$port" in
      443|2053|2083|2087|2096|8443)
        if check_port_occupancy tcp "$port"; then
          read -r -p "TCP ${port} 已被监听（若为现有 Xray CF 入站覆盖可继续），是否继续使用 ${port}? [y/N]: " c
          [[ "${c,,}" == "y" ]] && break
        else
          ok "TCP ${port} 当前空闲，符合 Cloudflare 官方 HTTPS 代理端口要求。"
          break
        fi
        ;;
      *)
        err "端口 ${port} 不在 Cloudflare 支持的 HTTPS 代理端口列表中，请从 443 / 2053 / 2083 / 2087 / 2096 / 8443 中选择。"
        ;;
    esac
  done

  # 3. Domain & Cloudflare guidance
  echo ""
  printf "${C_BOLD}【步骤 3/5】配置域名（引导接入 Cloudflare）${C_RESET}\n"
  printf "  ${C_YELLOW}▶ 请按以下步骤在 Cloudflare 完成解析（已完成可直接回车输入域名）：${C_RESET}\n"
  printf "    1. 登录 Cloudflare（https://dash.cloudflare.com）将你的一级域名托管到 CF；\n"
  printf "    2. 进入 ${C_BOLD}DNS -> 记录${C_RESET}，添加一条 ${C_BOLD}A 记录${C_RESET}（例如名称填 cdn）指向本机 IP：${C_GREEN}${SERVER_IPV4}${C_RESET}；\n"
  printf "    3. ${C_YELLOW}${C_BOLD}务必开启橙色小云朵（Proxied / 已代理）${C_RESET}；\n"
  printf "    4. 进入 ${C_BOLD}SSL/TLS -> 概述${C_RESET}，加密模式设为 ${C_BOLD}完全（Full）${C_RESET}（若下文粘贴 CF 源站证书则可选“完全严格”）；\n"
  printf "    5. 进入 ${C_BOLD}网络（Network）${C_RESET}，确认 ${C_BOLD}WebSockets${C_RESET} 已开启。\n\n"
  local domain
  while true; do
    read -r -p "请输入已接入 Cloudflare 的完整域名（如 cdn.707528.xyz）: " domain
    domain="$(printf '%s' "$domain" | tr -d '[:space:]')"
    [[ -n "$domain" && "$domain" == *.* ]] && break
    err "请输入有效的域名。"
  done

  local resolved
  resolved="$(python3 -c 'import socket,sys
try:
  print(socket.gethostbyname(sys.argv[1]))
except Exception:
  pass' "$domain")"
  if [[ -n "$resolved" ]]; then
    ok "DNS 探测到 ${domain} -> ${resolved}（若为 104.x / 172.67.x 等说明 CF 小云朵已生效）。"
  else
    warn "暂未探测到 ${domain} 的公网解析（若刚改完 NS 仍在传播中属正常现象，可先完成服务端配置）。"
  fi

  # 4. TLS cert for origin
  echo ""
  printf "${C_BOLD}【步骤 4/5】配置源站 TLS 证书（Cloudflare <-> 本机加密）${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} 自动生成 10 年期 ECDSA 自签证书（配合 CF SSL=完全/Full，零依赖免续期）[推荐]\n"
  printf "  ${C_CYAN}2)${C_RESET} 手动粘贴 Cloudflare 15 年 Origin Certificate（配合 CF SSL=完全严格/Full strict）\n"
  local cert_choice cert_file key_file
  cert_file="${XRAY_CONF_DIR}/${domain}.crt"
  key_file="${XRAY_CONF_DIR}/${domain}.key"
  read -r -p "请选择 [默认 1]: " cert_choice
  cert_choice="${cert_choice:-1}"

  if [[ "$cert_choice" == "2" ]]; then
    echo "请粘贴 Cloudflare Origin Certificate（以 -----END CERTIFICATE----- 结束，完成后按 Ctrl+D）："
    cat > "$cert_file"
    echo "请粘贴对应的 Private Key（以 -----END PRIVATE KEY----- 结束，完成后按 Ctrl+D）："
    cat > "$key_file"
  else
    local root_domain
    root_domain="$(printf '%s' "$domain" | awk -F'.' '{if(NF>=2) print $(NF-1)"."$NF; else print $0}')"
    openssl ecparam -name prime256v1 -genkey -noout -out "$key_file"
    openssl req -new -x509 -sha256 -days 3650 \
      -key "$key_file" \
      -out "$cert_file" \
      -subj "/CN=${domain}" \
      -addext "subjectAltName=DNS:${domain},DNS:*.${root_domain},DNS:${root_domain}"
    ok "已自动生成 10 年期 ECDSA 源站证书: ${cert_file}"
  fi
  chown xray:xray "$cert_file" "$key_file"
  chmod 644 "$cert_file"
  chmod 600 "$key_file"

  # 5. UUID & Path
  echo ""
  printf "${C_BOLD}【步骤 5/5】生成 UUID 与传输路径（默认随机）${C_RESET}\n"
  local def_uuid uuid def_path path
  def_uuid="$("$XRAY_BIN" uuid)"
  read -r -p "请输入 UUID [回车使用随机 ${def_uuid}]: " uuid
  uuid="${uuid:-$def_uuid}"

  def_path="/${transport}-$(openssl rand -hex 6)"
  read -r -p "请输入传输路径 [回车使用随机 ${def_path}]: " path
  path="${path:-$def_path}"
  [[ "$path" != /* ]] && path="/${path}"

  cp -a "$XRAY_CONF" "${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)" 2>/dev/null || true

  python3 - "$XRAY_CONF" "$port" "$uuid" "$transport" "$path" "$domain" "$cert_file" "$key_file" <<'PY'
import json, sys
path_cfg, port, uuid, transport, uri_path, domain, cert_f, key_f = (
    sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6], sys.argv[7], sys.argv[8]
)
with open(path_cfg, "r", encoding="utf-8") as f:
    cfg = json.load(f)

cfg["inbounds"] = [ib for ib in cfg.get("inbounds", []) if ib.get("tag") != "vless-cf-in"]

if transport == "xhttp":
    alpn = ["h2", "http/1.1"]
    stream = {
        "network": "xhttp",
        "security": "tls",
        "tlsSettings": {
            "minVersion": "1.2",
            "alpn": alpn,
            "certificates": [{"certificateFile": cert_f, "keyFile": key_f}]
        },
        "xhttpSettings": {
            "path": uri_path,
            "host": domain,
            "mode": "auto"
        }
    }
else:
    stream = {
        "network": "ws",
        "security": "tls",
        "tlsSettings": {
            "minVersion": "1.2",
            "alpn": ["http/1.1"],
            "certificates": [{"certificateFile": cert_f, "keyFile": key_f}]
        },
        "wsSettings": {
            "path": uri_path,
            "host": domain
        }
    }

cfg["inbounds"].append({
    "tag": "vless-cf-in",
    "listen": "0.0.0.0",
    "port": port,
    "protocol": "vless",
    "settings": {
        "clients": [{"id": uuid}],
        "decryption": "none"
    },
    "streamSettings": stream,
    "sniffing": {
        "enabled": True,
        "destOverride": ["http", "tls", "quic"],
        "routeOnly": True
    }
})

with open(path_cfg, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
PY

  chown xray:xray "$XRAY_CONF"
  chmod 600 "$XRAY_CONF"

  if ! "$XRAY_BIN" run -test -config "$XRAY_CONF"; then
    err "Xray 配置校验失败，请检查上述输出。"
    pause
    return 1
  fi

  open_firewall_ports "${port}/tcp"

  systemctl enable --now xray.service >/dev/null 2>&1 || true
  systemctl restart xray.service
  sleep 1

  if systemctl is-active --quiet xray.service; then
    ok "官方 Xray-core（VLESS + ${transport^^} + TLS + CF CDN）已启动运行！"
  else
    err "Xray 启动失败，最近日志："
    journalctl -u xray.service -n 20 --no-pager
    pause
    return 1
  fi

  local json_payload
  json_payload="$(python3 - "$domain" "$port" "$uuid" "$transport" "$path" <<'PY'
import json, sys
print(json.dumps({
  "domain": sys.argv[1],
  "port": int(sys.argv[2]),
  "uuid": sys.argv[3],
  "transport": sys.argv[4],
  "path": sys.argv[5],
  "fp": "chrome"
}))
PY
  )"
  node_set "cf_cdn" "$json_payload"

  echo ""
  print_cf_client_info
  show_cf_preferred_ip_guide "$port" "$domain"
  prompt_optional_clash
  pause
}

# ------------------------------ Client Info Printers --------------------------
print_hy2_client_info() {
  local server port hop pw obfs sni insecure
  server="$(node_get hy2 server)"
  [[ -z "$server" ]] && return 0
  port="$(node_get hy2 port)"
  hop="$(node_get hy2 hop_range)"
  pw="$(node_get hy2 password)"
  obfs="$(node_get hy2 obfs_password)"
  sni="$(node_get hy2 sni)"
  insecure="$(node_get hy2 insecure)"

  local link_port="$port"
  [[ -n "$hop" ]] && link_port="${hop%%-*}"
  local qs="sni=$(urlencode "$sni")"
  [[ -n "$hop" ]] && qs="${qs}&mport=${hop}"
  [[ -n "$obfs" ]] && qs="${qs}&obfs=salamander&obfs-password=$(urlencode "$obfs")"
  [[ "$insecure" == "True" || "$insecure" == "true" ]] && qs="${qs}&insecure=1"

  local uri="hysteria2://$(urlencode "$pw")@${server}:${link_port}/?${qs}#Buds-HY2"

  title "Hysteria 2 客户端配置（v2rayN / 手机端通用）"
  printf "  服务器地址 : ${C_GREEN}%s${C_RESET}\n" "$server"
  printf "  连接端口   : ${C_GREEN}%s${C_RESET}%s\n" "$link_port" "${hop:+ (端口跳跃: ${hop})}"
  printf "  SNI        : ${C_GREEN}%s${C_RESET}\n" "$sni"
  printf "  认证密码   : ${C_YELLOW}%s${C_RESET}\n" "$pw"
  [[ -n "$obfs" ]] && printf "  混淆类型   : salamander | 混淆密码: ${C_YELLOW}%s${C_RESET}\n" "$obfs"
  printf "  建议设置   : 上下行带宽留空/填 0（自动 BBR，降低家宽 UDP QoS 断流风险）\n"
  echo ""
  printf "${C_BOLD}v2rayN / 通用分享链接：${C_RESET}\n"
  printf "${C_CYAN}%s${C_RESET}\n" "$uri"
}

print_reality_client_info() {
  local server port uuid sni pbk sid fp
  server="$(node_get reality server)"
  [[ -z "$server" ]] && return 0
  port="$(node_get reality port)"
  uuid="$(node_get reality uuid)"
  sni="$(node_get reality sni)"
  pbk="$(node_get reality public_key)"
  sid="$(node_get reality short_id)"
  fp="$(node_get reality fp)"

  local uri="vless://${uuid}@${server}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=${fp}&pbk=${pbk}&sid=${sid}&type=tcp#Buds-Reality-TCP"

  title "VLESS + Vision + Reality 客户端配置（v2rayN / 手机端通用）"
  printf "  服务器 IP  : ${C_GREEN}%s${C_RESET} | 端口: ${C_GREEN}%s (TCP)${C_RESET}\n" "$server" "$port"
  printf "  UUID       : ${C_YELLOW}%s${C_RESET}\n" "$uuid"
  printf "  Flow       : xtls-rprx-vision | SNI: ${C_GREEN}%s${C_RESET}\n" "$sni"
  printf "  PublicKey  : ${C_YELLOW}%s${C_RESET}\n" "$pbk"
  printf "  ShortId    : ${C_YELLOW}%s${C_RESET} | Fingerprint: ${fp}\n" "$sid"
  echo ""
  printf "${C_BOLD}v2rayN / 通用分享链接：${C_RESET}\n"
  printf "${C_CYAN}%s${C_RESET}\n" "$uri"
}

print_cf_client_info() {
  local domain port uuid tr path fp
  domain="$(node_get cf_cdn domain)"
  [[ -z "$domain" ]] && return 0
  port="$(node_get cf_cdn port)"
  uuid="$(node_get cf_cdn uuid)"
  tr="$(node_get cf_cdn transport)"
  path="$(node_get cf_cdn path)"
  fp="$(node_get cf_cdn fp)"

  local enc_path
  enc_path="$(urlencode "$path")"
  local extra=""
  [[ "$tr" == "xhttp" ]] && extra="&mode=auto"
  local uri="vless://${uuid}@${domain}:${port}?encryption=none&security=tls&sni=${domain}&fp=${fp}&type=${tr}&host=${domain}&path=${enc_path}${extra}#Buds-CF-${tr^^}"

  title "VLESS + ${tr^^} + TLS + Cloudflare CDN 客户端配置"
  printf "  默认地址   : ${C_GREEN}%s${C_RESET}（优选 IP 时把这里换成测出的优选 IP！）\n" "$domain"
  printf "  端口       : ${C_GREEN}%s (TCP)${C_RESET}\n" "$port"
  printf "  UUID       : ${C_YELLOW}%s${C_RESET}\n" "$uuid"
  printf "  传输协议   : ${C_GREEN}%s${C_RESET} | 路径: ${C_YELLOW}%s${C_RESET}\n" "$tr" "$path"
  printf "  SNI / Host : ${C_GREEN}%s${C_RESET}（换优选 IP 时这两项必须保持不变！）\n" "$domain"
  echo ""
  printf "${C_BOLD}v2rayN / 通用分享链接：${C_RESET}\n"
  printf "${C_CYAN}%s${C_RESET}\n" "$uri"
}

show_all_nodes() {
  title "当前已部署节点与分享链接（v2rayN / 通用格式）"
  local has=0
  if [[ -n "$(node_get hy2 server)" ]]; then print_hy2_client_info; has=1; fi
  if [[ -n "$(node_get reality server)" ]]; then print_reality_client_info; has=1; fi
  if [[ -n "$(node_get cf_cdn domain)" ]]; then print_cf_client_info; has=1; fi
  if [[ "$has" -eq 0 ]]; then
    warn "当前尚未通过 buds 部署任何节点，请先在主菜单选择 1 / 2 / 3 进行部署。"
  else
    prompt_optional_clash
  fi
  pause
}

# ------------------------------ Cloudflare Preferred IP Guide -----------------
show_cf_preferred_ip_guide() {
  local port="${1:-$(node_get cf_cdn port)}"
  local domain="${2:-$(node_get cf_cdn domain)}"
  [[ -z "$port" ]] && port="8443"
  [[ -z "$domain" ]] && domain="cdn.你的域名.xyz"

  title "Cloudflare 国内优选 IP 测速与提速实战指南"
  cat <<EOF
【原理】
  你家电脑 --(走最快的 CF 优选 IP)--> Cloudflare 边缘 --(CF 骨干回源)--> 你的 VPS --> 目标网站
  ※ 目标网站（Gemini/ChatGPT/YouTube）看到的出口 IP 依然是你 VPS 自己的 IP，不会触发 CF IP 风控！

【第 1 步：在家里/本地电脑下载官方开源测速工具 CloudflareST】
  项目地址：https://github.com/XIU2/CloudflareSpeedTest/releases

  • Windows PowerShell 一键下载解压（直接复制运行）：
    mkdir C:\CFST -Force; cd C:\CFST
    curl.exe -L -o cfst.zip https://github.com/XIU2/CloudflareSpeedTest/releases/latest/download/cfst_windows_amd64.zip
    Expand-Archive -Path cfst.zip -DestinationPath . -Force

  • Linux / macOS 终端下载示例（amd64）：
    mkdir -p ~/cfst && cd ~/cfst
    curl -fSL -o cfst.tar.gz https://github.com/XIU2/CloudflareSpeedTest/releases/latest/download/cfst_linux_amd64.tar.gz
    tar -xzf cfst.tar.gz

【第 2 步：针对本节点端口 (${port}) 实测优选 IP（务必先关闭本地代理再测！）】
  ※ 避坑提醒（解压后目录里有 3 个可执行文件，别点错！）：
    • cfst.exe        — 纯测速主程序【用这个！】只测速写 result.csv，不改系统文件。
    • cfst_hosts.bat  — 自动改 Windows hosts 的脚本（首次运行会让你把 hosts 里 CF 域名统一改成占位 IP 如 1.1.1.1；Clash Fake-IP 通常不走 hosts，用代理节点别点它）。
    • cfst_3proxy.bat — 给 3proxy 本地转发工具用的脚本，v2rayN / Clash Verge 无需使用。

  • Windows PowerShell（在解压目录空白处 Shift+右键 -> 在终端打开，然后运行）：
    .\cfst.exe -tp ${port} -tl 250 -sl 5 -dn 5

  • Linux / macOS 运行：
    ./cfst -tp ${port} -tl 250 -sl 5 -dn 5

  参数含义：
    -tp ${port}  指定测试端口（必须与你的 CF 节点端口一致，支持 443/2053/2083/2087/2096/8443）
    -tl 250   只保留平均延迟 <= 250ms 的 IP
    -sl 5     只保留实测下载速度 >= 5 MB/s（40 Mbps）的 IP（网络好可改 -sl 10）
    -dn 5     测出 5 个达标 IP 即停止（更快出结果）

  测完后看窗口第 1 行或同目录 result.csv，挑选「下载速度最快、丢包率为 0」的 IP！

【第 3 步：把优选 IP 填进客户端（最关键：只改地址，不改 SNI 和 Host！）】
  • v2rayN：
      编辑该节点 -> 「地址 (Address)」改为测出的优选 IP（例如 104.16.x.x）
      保持「伪装域名 (Host)」= ${domain}
      保持「SNI」            = ${domain}
      保持「端口」           = ${port}
  • Clash Verge (YAML)：
      把该节点的 server: ${domain} 改为 server: <测出的优选IP>
      保持 servername: ${domain} 和 ws-opts.headers.Host: ${domain} 不变！
EOF
}

# ------------------------------ Clash Verge YAML Generator --------------------
prompt_optional_clash() {
  echo ""
  read -r -p "是否一键转换为 Clash Verge (Mihomo) 完整配置文件？[y/N]: " c_ans
  if [[ "${c_ans,,}" == "y" ]]; then
    generate_clash_verge_yaml 0
  fi
}

generate_clash_verge_yaml() {
  local do_pause="${1:-1}"
  title "一键生成 Clash Verge (Mihomo) 完整订阅配置文件"

  if [[ ! -f "$BUDS_NODES_FILE" ]] || [[ "$(cat "$BUDS_NODES_FILE" 2>/dev/null)" == "{}" ]]; then
    warn "当前尚未检测到任何已部署节点，请先部署至少一个节点后再转换。"
    [[ "$do_pause" == "1" ]] && pause
    return 1
  fi

  python3 - "$BUDS_NODES_FILE" "$BUDS_CLASH_FILE" "$SERVER_IPV4" <<'PY'
import json, os, sys

nodes_file, out_file, vps_ip = sys.argv[1], sys.argv[2], sys.argv[3]
with open(nodes_file, "r", encoding="utf-8") as f:
    nodes = json.load(f)

proxies_yaml = []
proxy_names = []
direct_domains = []
warnings = []

# 1. CF CDN node first (best for peak-hour anti-QoS)
if "cf_cdn" in nodes:
    c = nodes["cf_cdn"]
    tr = c.get("transport", "ws")
    dom = c["domain"]
    direct_domains.append(dom)
    if tr == "ws":
        name = "Buds-CF-WS"
        proxy_names.append(name)
        proxies_yaml.append(f"""  - name: "{name}"
    type: vless
    server: {dom}   # 优选IP时把这里改成测出的CF优选IP，下面servername与Host保持不变
    port: {c['port']}
    uuid: {c['uuid']}
    network: ws
    tls: true
    udp: true
    servername: {dom}
    client-fingerprint: {c.get('fp', 'chrome')}
    ws-opts:
      path: {c['path']}
      headers:
        Host: {dom}""")
    else:
        warnings.append("检测到 CF 节点使用了 XHTTP 传输：Clash Verge (Mihomo) 仅部分最新 Alpha 内核支持 XHTTP，建议若需 Clash 完美兼容，可在方案 3 选用 WebSocket (WS)。")

# 2. VLESS + Reality TCP
if "reality" in nodes:
    r = nodes["reality"]
    name = "Buds-Reality-TCP"
    proxy_names.append(name)
    proxies_yaml.append(f"""  - name: "{name}"
    type: vless
    server: {r['server']}
    port: {r['port']}
    uuid: {r['uuid']}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: {r['sni']}
    reality-opts:
      public-key: {r['public_key']}
      short-id: {r['short_id']}
    client-fingerprint: {r.get('fp', 'chrome')}""")

# 3. Hysteria 2
if "hy2" in nodes:
    h = nodes["hy2"]
    name = "Buds-HY2"
    proxy_names.append(name)
    srv = h["server"]
    if not all(ch.isdigit() or ch == "." for ch in srv):
        direct_domains.append(srv)
    hop = h.get("hop_range", "")
    port = int(hop.split("-")[0]) if hop else int(h["port"])
    lines = [
        f'  - name: "{name}"',
        "    type: hysteria2",
        f"    server: {srv}",
        f"    port: {port}",
    ]
    if hop:
        lines.append(f'    ports: "{hop}"')
        lines.append("    hop-interval: 30")
    lines.append(f'    password: "{h["password"]}"')
    if h.get("obfs_password"):
        lines.append("    obfs: salamander")
        lines.append(f'    obfs-password: "{h["obfs_password"]}"')
    lines.append(f"    sni: {h['sni']}")
    lines.append(f"    skip-cert-verify: {'true' if h.get('insecure') else 'false'}")
    proxies_yaml.append("\n".join(lines))

for w in warnings:
    print(f"[WARN] {w}", file=sys.stderr)

if not proxy_names:
    print("[ERR] 没有可转换为 Clash Verge 的兼容节点。", file=sys.stderr)
    sys.exit(1)

group_items = "\n".join(f"      - {n}" for n in proxy_names)
direct_rules = []
for d in sorted(set(direct_domains)):
    direct_rules.append(f"  - DOMAIN,{d},DIRECT")
if vps_ip:
    direct_rules.append(f"  - IP-CIDR,{vps_ip}/32,DIRECT,no-resolve")

yaml_text = f"""mixed-port: 7897
allow-lan: false
mode: rule
log-level: info
ipv6: false
unified-delay: true
tcp-concurrent: true

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - "*.lan"
    - "*.local"
    - "+.msftconnecttest.com"
    - "+.msftncsi.com"
    - "localhost.ptlogin2.qq.com"
    - "time.*.com"
    - "ntp.*.com"
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  nameserver:
    - https://dns.alidns.com/dns-query
    - https://doh.pub/dns-query

proxies:
{chr(10).join(proxies_yaml)}

proxy-groups:
  - name: "🚀 节点选择"
    type: select
    proxies:
{group_items}
      - DIRECT

  - name: "🐟 漏网之鱼"
    type: select
    proxies:
      - 🚀 节点选择
      - DIRECT

rules:
{chr(10).join(direct_rules)}
  - DOMAIN-SUFFIX,local,DIRECT
  - DOMAIN-SUFFIX,lan,DIRECT
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,🐟 漏网之鱼
"""

with open(out_file, "w", encoding="utf-8") as f:
    f.write(yaml_text)
os.chmod(out_file, 0o600)
PY

  if [[ -f "$BUDS_CLASH_FILE" ]]; then
    ok "Clash Verge (Mihomo) 配置文件已生成并保存至: ${BUDS_CLASH_FILE}"
    echo ""
    printf "${C_YELLOW}▶ 使用方式：${C_RESET}\n"
    printf "  1. 在本地电脑执行下载（或直接复制下方完整 YAML 保存为 buds-clash.yaml）：\n"
    printf "     ${C_CYAN}scp -P %s root@%s:%s ./buds-clash.yaml${C_RESET}\n" "$SSH_PORT" "$SERVER_IPV4" "$BUDS_CLASH_FILE"
    printf "  2. 打开 Clash Verge -> 订阅（Profiles）-> 直接把 .yaml 文件拖进窗口启用即可。\n"
    echo ""
    hr
    cat "$BUDS_CLASH_FILE"
    hr
  fi
  [[ "$do_pause" == "1" ]] && pause
}

# ------------------------------ Ops & Diagnostics -----------------------------
check_firewall_and_ports_menu() {
  title "端口监听与防火墙放行检测"
  printf "${C_BOLD}1) 当前代理端口监听状态：${C_RESET}\n"
  ss -tulnp 2>/dev/null | grep -E 'hysteria|xray' || echo "  (当前未检测到 hysteria / xray 监听)"

  echo ""
  printf "${C_BOLD}2) UDP 端口跳跃规则（nftables）：${C_RESET}\n"
  nft list table inet buds_hy2_porthopping 2>/dev/null || echo "  (未配置 buds 端口跳跃规则)"

  echo ""
  printf "${C_BOLD}3) 防火墙状态与已部署节点端口放行检查：${C_RESET}\n"
  printf "  当前防火墙后端: ${C_CYAN}%s${C_RESET} | SSH 端口: ${C_CYAN}%s/tcp${C_RESET}\n" "$(detect_firewall_backend)" "$SSH_PORT"
  local rules=()
  if [[ -f "$BUDS_NODES_FILE" ]]; then
    while IFS= read -r r; do
      [[ -n "$r" ]] && rules+=("$r")
    done < <(python3 - "$BUDS_NODES_FILE" <<'PY'
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        d = json.load(f)
except Exception:
    sys.exit(0)
if "hy2" in d:
    print(f"{d['hy2']['port']}/udp")
    if d["hy2"].get("hop_range"):
        print(f"{d['hy2']['hop_range'].replace('-', ':')}/udp")
if "reality" in d:
    print(f"{d['reality']['port']}/tcp")
if "cf_cdn" in d:
    print(f"{d['cf_cdn']['port']}/tcp")
PY
    )
  fi
  if [[ "${#rules[@]}" -gt 0 ]]; then
    for r in "${rules[@]}"; do
      printf "  • %-16s -> " "$r"
      check_port_firewall "${r#*/}" "${r%/*}" || true
    done
    echo ""
    read -r -p "是否一键放行上述所有节点端口（或开启防火墙）？[y/N]: " a
    [[ "${a,,}" == "y" ]] && open_firewall_ports "${rules[@]}"
  else
    echo "  (尚无 buds 管理的节点记录)"
  fi
  pause
}

view_logs_menu() {
  title "查看服务运行日志"
  printf "  ${C_CYAN}1)${C_RESET} 查看 Hysteria 2 最近 40 条日志\n"
  printf "  ${C_CYAN}2)${C_RESET} 查看 Xray-core 最近 40 条日志\n"
  printf "  ${C_CYAN}3)${C_RESET} 实时跟踪 Hysteria 2 日志（Ctrl+C 退出）\n"
  printf "  ${C_CYAN}4)${C_RESET} 实时跟踪 Xray-core 日志（Ctrl+C 退出）\n"
  printf "  ${C_CYAN}0)${C_RESET} 返回主菜单\n"
  read -r -p "请选择: " lc
  case "$lc" in
    1) journalctl -u hysteria-server.service -n 40 --no-pager; pause ;;
    2) journalctl -u xray.service -n 40 --no-pager; pause ;;
    3) journalctl -u hysteria-server.service -f ;;
    4) journalctl -u xray.service -f ;;
    *) return 0 ;;
  esac
}

upgrade_official_cores() {
  title "升级官方内核与 buds 脚本"
  printf "  ${C_CYAN}1)${C_RESET} 升级官方 Hysteria 2\n"
  printf "  ${C_CYAN}2)${C_RESET} 升级官方 Xray-core（带 SHA-256 校验）\n"
  printf "  ${C_CYAN}3)${C_RESET} 更新 buds 脚本自身（从 GitHub）\n"
  printf "  ${C_CYAN}4)${C_RESET} 全部升级\n"
  printf "  ${C_CYAN}0)${C_RESET} 返回\n"
  read -r -p "请选择: " uc
  case "$uc" in
    1)
      install_official_hysteria_bin && systemctl restart hysteria-server.service 2>/dev/null || true
      pause
      ;;
    2)
      install_official_xray_bin 1 && systemctl restart xray.service 2>/dev/null || true
      pause
      ;;
    3)
      info "正在从 GitHub 更新 buds 脚本..."
      if curl -fsSL "$BUDS_RAW_URL" -o "${BUDS_BIN}.tmp" && bash -n "${BUDS_BIN}.tmp"; then
        mv -f "${BUDS_BIN}.tmp" "$BUDS_BIN"
        chmod 755 "$BUDS_BIN"
        ok "buds 脚本已更新，下次运行生效。"
      else
        rm -f "${BUDS_BIN}.tmp"
        err "更新失败，请检查网络连接。"
      fi
      pause
      ;;
    4)
      install_official_hysteria_bin && systemctl restart hysteria-server.service 2>/dev/null || true
      install_official_xray_bin 1 && systemctl restart xray.service 2>/dev/null || true
      curl -fsSL "$BUDS_RAW_URL" -o "${BUDS_BIN}.tmp" && bash -n "${BUDS_BIN}.tmp" && mv -f "${BUDS_BIN}.tmp" "$BUDS_BIN" && chmod 755 "$BUDS_BIN" && ok "buds 脚本已更新。" || rm -f "${BUDS_BIN}.tmp"
      pause
      ;;
    *) return 0 ;;
  esac
}

uninstall_menu() {
  title "卸载与清理"
  printf "  ${C_CYAN}1)${C_RESET} 仅卸载 Hysteria 2（及端口跳跃规则）\n"
  printf "  ${C_CYAN}2)${C_RESET} 仅卸载 Xray-core（含 Reality + CF CDN）\n"
  printf "  ${C_CYAN}3)${C_RESET} 全部卸载（含 buds 脚本自身）\n"
  printf "  ${C_CYAN}0)${C_RESET} 返回\n"
  read -r -p "请选择: " dc
  case "$dc" in
    1)
      read -r -p "确认卸载 Hysteria 2? [y/N]: " c
      [[ "${c,,}" != "y" ]] && return 0
      systemctl disable --now hysteria-server.service >/dev/null 2>&1 || true
      rm -f /etc/systemd/system/hysteria-server.service "$HY2_BIN"
      rm -rf "$HY2_CONF_DIR"
      clear_hy2_porthopping
      node_delete "hy2"
      systemctl daemon-reload
      ok "Hysteria 2 已卸载。"
      pause
      ;;
    2)
      read -r -p "确认卸载 Xray-core? [y/N]: " c
      [[ "${c,,}" != "y" ]] && return 0
      systemctl disable --now xray.service >/dev/null 2>&1 || true
      rm -f /etc/systemd/system/xray.service "$XRAY_BIN"
      rm -rf "$XRAY_CONF_DIR" "$XRAY_ASSET_DIR"
      node_delete "reality"
      node_delete "cf_cdn"
      systemctl daemon-reload
      ok "Xray-core 已卸载。"
      pause
      ;;
    3)
      read -r -p "确认彻底卸载 Hysteria 2、Xray-core 及 buds? [y/N]: " c
      [[ "${c,,}" != "y" ]] && return 0
      systemctl disable --now hysteria-server.service xray.service >/dev/null 2>&1 || true
      clear_hy2_porthopping
      rm -f /etc/systemd/system/hysteria-server.service /etc/systemd/system/xray.service "$HY2_BIN" "$XRAY_BIN" "$BUDS_BIN" /etc/sysctl.d/99-buds-network.conf
      rm -rf "$HY2_CONF_DIR" "$XRAY_CONF_DIR" "$XRAY_ASSET_DIR" "$BUDS_DIR"
      systemctl daemon-reload
      ok "全部组件与 buds 已卸载清理完毕。"
      exit 0
      ;;
    *) return 0 ;;
  esac
}

# ------------------------------ Dashboard & Menu ------------------------------
status_badge() {
  local svc="$1"
  if systemctl is-active --quiet "$svc" 2>/dev/null; then
    printf "${C_GREEN}● 运行中${C_RESET}"
  elif [[ -f "/etc/systemd/system/${svc}" ]]; then
    printf "${C_RED}● 已停止${C_RESET}"
  else
    printf "${C_DIM}○ 未安装${C_RESET}"
  fi
}

render_dashboard() {
  clear 2>/dev/null || true
  local cc qdisc fw hy2_p hy2_h r_p cf_p
  cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo -)"
  qdisc="$(tc qdisc show dev "$DEFAULT_IFACE" 2>/dev/null | awk 'NR==1{print $2}')"
  fw="$(detect_firewall_backend)"
  hy2_p="$(node_get hy2 port)"
  hy2_h="$(node_get hy2 hop_range)"
  r_p="$(node_get reality port)"
  cf_p="$(node_get cf_cdn port)"

  printf "${C_CYAN}${C_BOLD}"
  cat <<'BANNER'
╔══════════════════════════════════════════════════════════════════════╗
║        ____            __          官方原版多协议一键部署管理        ║
║       / __ )__  ______/ /____      Official Hysteria2 & Xray-core    ║
║      / __  / / / / __  / ___/      Ubuntu / Debian / CentOS / Rocky  ║
║     / /_/ / /_/ / /_/ (__  )                                         ║
║    /_____/\__,_/\__,_/____/        随时输入 buds 唤出本管理面板      ║
╚══════════════════════════════════════════════════════════════════════╝
BANNER
  printf "${C_RESET}"

  printf "  ${C_BOLD}系统信息${C_RESET} : %s (%s / %s)\n" "$OS_PRETTY" "$(uname -r)" "$ARCH_STD"
  printf "  ${C_BOLD}公网地址${C_RESET} : IPv4 ${C_GREEN}%s${C_RESET} | IPv6 ${C_DIM}%s${C_RESET} | 网卡 ${C_CYAN}%s${C_RESET}\n" \
    "${SERVER_IPV4:-未知}" "${SERVER_IPV6:-无}" "$DEFAULT_IFACE"
  printf "  ${C_BOLD}网络优化${C_RESET} : 拥塞控制 ${C_GREEN}%s${C_RESET} | 队列 ${C_GREEN}%s${C_RESET} | 防火墙 ${C_YELLOW}%s${C_RESET}\n" \
    "$cc" "${qdisc:-unknown}" "$fw"
  printf "  ${C_BOLD}服务状态${C_RESET} : Hysteria2 %b %s  |  Xray-core %b %s\n" \
    "$(status_badge hysteria-server.service)" \
    "${hy2_p:+[UDP:${hy2_p}${hy2_h:+ Hop:${hy2_h}}]}" \
    "$(status_badge xray.service)" \
    "${r_p:+[Reality:${r_p}]}${cf_p:+[CF:${cf_p}]}"
  hr

  printf "${C_BOLD}  请选择要部署的官方协议方案（支持三路共存、按需叠加）：${C_RESET}\n"
  printf "    ${C_CYAN}${C_BOLD}1)${C_RESET} 部署 ${C_GREEN}Hysteria 2${C_RESET}（官方原版 + UDP 端口跳跃 + 自动开启 BBR/fq/16MB缓冲）\n"
  printf "    ${C_CYAN}${C_BOLD}2)${C_RESET} 部署 ${C_GREEN}VLESS + XTLS-Vision + Reality${C_RESET}（官方 Xray TCP 443，抗家宽 UDP QoS）\n"
  printf "    ${C_CYAN}${C_BOLD}3)${C_RESET} 部署 ${C_GREEN}VLESS + WS/XHTTP + TLS + Cloudflare CDN${C_RESET}（官方 Xray + 优选 IP 提速）\n"
  hr
  printf "${C_BOLD}  节点配置、转换与运维管理：${C_RESET}\n"
  printf "    ${C_CYAN}4)${C_RESET} 查看已部署节点信息与 v2rayN 分享链接\n"
  printf "    ${C_CYAN}5)${C_RESET} ${C_MAGENTA}一键转换为 Clash Verge (Mihomo) 订阅配置文件${C_RESET}\n"
  printf "    ${C_CYAN}6)${C_RESET} 查看 Cloudflare 国内优选 IP 测速与使用指南\n"
  printf "    ${C_CYAN}7)${C_RESET} 端口放行检测与防火墙管理\n"
  printf "    ${C_CYAN}8)${C_RESET} 一键开启 BBR + fq + 16MB TCP/UDP 缓冲区优化\n"
  printf "    ${C_CYAN}9)${C_RESET} 查看服务实时日志\n"
  printf "   ${C_CYAN}10)${C_RESET} 升级官方 Hysteria 2 / Xray-core 内核\n"
  printf "   ${C_CYAN}11)${C_RESET} 卸载清理\n"
  printf "    ${C_CYAN}0)${C_RESET} 退出\n"
  hr
}

main() {
  require_root
  self_install
  detect_system
  detect_public_ips

  while true; do
    render_dashboard
    read -r -p "请输入数字选项 [0-11]: " choice
    case "$choice" in
      1)  deploy_hysteria2 ;;
      2)  deploy_vless_reality ;;
      3)  deploy_vless_cf ;;
      4)  show_all_nodes ;;
      5)  generate_clash_verge_yaml 1 ;;
      6)  show_cf_preferred_ip_guide; pause ;;
      7)  check_firewall_and_ports_menu ;;
      8)  ensure_dependencies; setup_bbr_and_buffers; pause ;;
      9)  view_logs_menu ;;
      10) ensure_dependencies; upgrade_official_cores ;;
      11) uninstall_menu ;;
      0)  printf "${C_GREEN}再见！随时输入 buds 即可再次打开管理界面。${C_RESET}\n"; exit 0 ;;
      *)  warn "无效选项，请输入 0–11 之间的数字。"; sleep 1 ;;
    esac
  done
}

main "$@"
