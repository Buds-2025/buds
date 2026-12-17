#!/usr/bin/env bash
# ==============================================================================
#  buds - Official Multi-Protocol Proxy Deployment & Management Script
#  Supports: Ubuntu / Debian / CentOS / Rocky / AlmaLinux / Fedora (amd64/arm64)
#  Protocols & Accelerators (100% Official Upstream):
#    1) Hysteria 2 (apernet/hysteria) + Pure HTTP/3 / ECH / Obfs + Port Hopping
#    2) Xray-core VLESS + XTLS-Vision + Reality (XTLS/Xray-core, SHA-256)
#    3) Xray-core VLESS + WS/XHTTP + TLS + Cloudflare CDN + Preferred IP Guide
#    4) TCP Brutal v2 (HyNetworks/tcp-brutal) for TCP Nodes + One-Click Revert
# ==============================================================================

set -u
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

BUDS_VERSION="1.3.0"
BUDS_DIR="/etc/buds"
BUDS_NODES_FILE="${BUDS_DIR}/nodes.json"
BUDS_BRUTAL_FILE="${BUDS_DIR}/brutal-rules.json"
BUDS_CLASH_FILE="${BUDS_DIR}/clash-verge.yaml"
BUDS_BIN="/usr/local/bin/buds"
BUDS_REPO="Buds-2025/buds"
BUDS_API_RAW_URL="https://api.github.com/repos/Buds-2025/buds/contents/buds.sh?ref=main"
BUDS_RAW_URL="https://raw.githubusercontent.com/Buds-2025/buds/main/buds.sh"
BUDS_REMOTE_VER=""
BUDS_UPDATE_STATUS="unknown" # latest | available | offline | unknown
TCP_BRUTAL_URL="https://tcp.hy2.sh/"
BRUTALCTL_BIN="/usr/local/bin/brutalctl"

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
HAS_IPV4=0
HAS_IPV6=0
IP_STACK_MODE="ipv4"      # ipv4 | ipv6 | dual
HY2_DIRECT_MODE="4"       # 4 | 6 | 46
XRAY_DOMAIN_STRATEGY="UseIPv4" # UseIPv4 | UseIPv6 | AsIs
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
  if [[ ! -f "$BUDS_BRUTAL_FILE" ]]; then
    printf '{}' > "$BUDS_BRUTAL_FILE"
    chmod 600 "$BUDS_BRUTAL_FILE"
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
  [[ -z "$DEFAULT_IFACE" ]] && DEFAULT_IFACE="$(ip -6 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')"
  [[ -z "$DEFAULT_IFACE" ]] && DEFAULT_IFACE="$(ip -o link show up 2>/dev/null | awk -F': ' '$2!="lo"{print $2; exit}')"
  [[ -z "$DEFAULT_IFACE" ]] && DEFAULT_IFACE="eth0"

  SSH_PORT="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
  if [[ -z "$SSH_PORT" ]]; then
    SSH_PORT="$(ss -tlnp 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]; exit}')"
  fi
  [[ -z "$SSH_PORT" ]] && SSH_PORT="22"
}

probe_ip_stack() {
  local verbose="${1:-0}"
  [[ "$verbose" == "1" ]] && info "正在实时探测本机公网 IPv4 / IPv6 连通性..."

  # Active outbound IPv4 probe
  SERVER_IPV4="$(curl -4 -fsSL --connect-timeout 3 --max-time 4 https://api.ipify.org 2>/dev/null \
    || curl -4 -fsSL --connect-timeout 3 --max-time 4 https://ipv4.icanhazip.com 2>/dev/null \
    || curl -4 -fsSL --connect-timeout 3 --max-time 4 https://ifconfig.me 2>/dev/null || true)"
  SERVER_IPV4="$(printf '%s' "$SERVER_IPV4" | tr -d '[:space:]')"
  if [[ "$SERVER_IPV4" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    HAS_IPV4=1
  else
    # Fallback to global interface IPv4 if external probe blocked
    local iface_v4
    iface_v4="$(ip -4 addr show dev "$DEFAULT_IFACE" scope global 2>/dev/null | awk '/inet /{split($2,a,"/"); print a[1]; exit}')"
    if [[ -n "$iface_v4" ]]; then
      SERVER_IPV4="$iface_v4"
      HAS_IPV4=1
    else
      SERVER_IPV4=""
      HAS_IPV4=0
    fi
  fi

  # Active outbound IPv6 probe (must actually reach public IPv6 internet, not just fe80::)
  SERVER_IPV6="$(curl -6 -fsSL --connect-timeout 3 --max-time 4 https://api6.ipify.org 2>/dev/null \
    || curl -6 -fsSL --connect-timeout 3 --max-time 4 https://ipv6.icanhazip.com 2>/dev/null || true)"
  SERVER_IPV6="$(printf '%s' "$SERVER_IPV6" | tr -d '[:space:]')"
  if [[ -n "$SERVER_IPV6" && "$SERVER_IPV6" == *:* ]]; then
    HAS_IPV6=1
  else
    SERVER_IPV6=""
    HAS_IPV6=0
  fi

  if (( HAS_IPV4 == 1 && HAS_IPV6 == 1 )); then
    IP_STACK_MODE="dual"
    HY2_DIRECT_MODE="46"
    XRAY_DOMAIN_STRATEGY="AsIs"
  elif (( HAS_IPV4 == 1 && HAS_IPV6 == 0 )); then
    IP_STACK_MODE="ipv4"
    HY2_DIRECT_MODE="4"
    XRAY_DOMAIN_STRATEGY="UseIPv4"
  elif (( HAS_IPV4 == 0 && HAS_IPV6 == 1 )); then
    IP_STACK_MODE="ipv6"
    HY2_DIRECT_MODE="6"
    XRAY_DOMAIN_STRATEGY="UseIPv6"
  else
    IP_STACK_MODE="ipv4"
    HY2_DIRECT_MODE="4"
    XRAY_DOMAIN_STRATEGY="UseIPv4"
  fi

  if [[ "$verbose" == "1" ]]; then
    print_ip_stack_report
  fi
}

print_ip_stack_report() {
  local label
  case "$IP_STACK_MODE" in
    dual) label="IPv4 + IPv6 双栈" ;;
    ipv4) label="仅 IPv4（无公网 IPv6）" ;;
    ipv6) label="仅 IPv6（无公网 IPv4）" ;;
    *)    label="未知（默认按 IPv4 处理）" ;;
  esac
  printf "  ${C_BOLD}[网络栈探测结果]${C_RESET}\n"
  printf "    • IPv4 公网出站 : %b\n" "$( (( HAS_IPV4 == 1 )) && printf "${C_GREEN}支持 (%s)${C_RESET}" "$SERVER_IPV4" || printf "${C_YELLOW}不支持${C_RESET}" )"
  printf "    • IPv6 公网出站 : %b\n" "$( (( HAS_IPV6 == 1 )) && printf "${C_GREEN}支持 (%s)${C_RESET}" "$SERVER_IPV6" || printf "${C_YELLOW}不支持${C_RESET}" )"
  printf "    • 判定模式      : ${C_CYAN}%s${C_RESET} -> 自动适配出站策略 (HY2 mode=${HY2_DIRECT_MODE} / Xray ${XRAY_DOMAIN_STRATEGY})\n" "$label"
  if (( HAS_IPV6 == 0 )); then
    printf "    ${C_DIM}  (已自动屏蔽无效 IPv6 出站拨号，避免日志刷屏 network is unreachable 与连接拖慢)${C_RESET}\n"
  fi
}

server_primary_ip() {
  if [[ -n "$SERVER_IPV4" ]]; then
    echo "$SERVER_IPV4"
  elif [[ -n "$SERVER_IPV6" ]]; then
    echo "$SERVER_IPV6"
  else
    echo ""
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
  openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 28
}

# ------------------------------ Network & BBR ---------------------------------
setup_bbr_and_buffers() {
  info "正在配置内核 BBR + fq 队列调度 + 16MB TCP/UDP 缓冲区..."
  modprobe tcp_bbr 2>/dev/null || true

  cat > /etc/sysctl.d/99-buds-network.conf <<'EOF'
# Managed by buds - High-BDP TCP/UDP tuning for BBR + Xray + Hysteria 2
# Note: Always keep system default congestion control as bbr (never brutal)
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

guard_nftables_conflict_with_fw() {
  # Avoid default nftables.service (/etc/nftables.conf with flush ruleset) wiping UFW/firewalld on reboot
  if systemctl is-enabled --quiet nftables.service 2>/dev/null && grep -q "flush ruleset" /etc/nftables.conf 2>/dev/null; then
    warn "检测到 nftables.service 开机自启且 /etc/nftables.conf 含 flush ruleset，已自动停用以防重启清空系统防火墙（buds 端口跳跃由独立服务维护）。"
    systemctl disable --now nftables.service >/dev/null 2>&1 || true
    [[ -f "${BUDS_DIR}/hy2-porthopping.nft" ]] && nft -f "${BUDS_DIR}/hy2-porthopping.nft" 2>/dev/null || true
  fi
}

open_firewall_ports() {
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
      guard_nftables_conflict_with_fw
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
      guard_nftables_conflict_with_fw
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
  warn "提示：若使用阿里云/腾讯云/AWS/Oracle/GCP 等带「云端安全组」的 VPS，请务必也在云厂商后台放行对应端口！"
}

enable_system_firewall() {
  local extra_rules=("$@")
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
    guard_nftables_conflict_with_fw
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
      guard_nftables_conflict_with_fw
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

close_firewall_rule_optional() {
  local rule="$1"
  [[ -z "$rule" ]] && return 0
  [[ "$rule" == "${SSH_PORT}/tcp" ]] && return 0

  local fw
  fw="$(detect_firewall_backend)"
  [[ "$fw" == "none" ]] && return 0

  # Skip if still used by any node in nodes.json
  if [[ -f "$BUDS_NODES_FILE" ]]; then
    if python3 - "$BUDS_NODES_FILE" "$rule" <<'PY'
import json, sys
path, target = sys.argv[1], sys.argv[2]
try:
    with open(path, "r", encoding="utf-8") as f:
        d = json.load(f)
except Exception:
    sys.exit(1)
used = set()
if "hy2" in d:
    p = d["hy2"].get("port")
    if p: used.add(f"{p}/udp")
    if d["hy2"].get("tls_mode") == "acme": used.add("80/tcp")
    pr = d["hy2"].get("hop_range")
    if pr: used.add(f"{pr.replace('-', ':')}/udp")
if "reality" in d:
    p = d["reality"].get("port")
    if p: used.add(f"{p}/tcp")
if "cf_cdn" in d:
    p = d["cf_cdn"].get("port")
    if p: used.add(f"{p}/tcp")
sys.exit(0 if target in used else 1)
PY
    then
      return 0
    fi
  fi

  local ans
  read -r -p "是否同时在防火墙 (${fw}) 中关闭旧端口规则 ${rule}？[y/N]: " ans
  if [[ "${ans,,}" == "y" ]]; then
    if [[ "$fw" == "ufw" ]]; then
      ufw delete allow "$rule" >/dev/null 2>&1 && ok "UFW 已移除旧规则: ${rule}" || warn "UFW 移除旧规则 ${rule} 未匹配或已不存在。"
    elif [[ "$fw" == "firewalld" ]]; then
      local fspec="${rule/:/-}"
      firewall-cmd --permanent --remove-port="$fspec" >/dev/null 2>&1 && firewall-cmd --reload >/dev/null 2>&1 \
        && ok "firewalld 已移除旧规则: ${fspec}" || warn "firewalld 移除旧规则 ${fspec} 未匹配或已不存在。"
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
    ok "UDP 端口跳跃已通过独立 nftables 表生效并持久化: ${DEFAULT_IFACE} UDP ${start_p}-${end_p} -> :${dst_p}"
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
ProtectSystem=strict
PrivateTmp=true
ReadWritePaths=/var/lib/hysteria
ReadOnlyPaths=${HY2_CONF_DIR}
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
          "domainStrategy": "${XRAY_DOMAIN_STRATEGY}"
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
  else
    # Keep direct outbound domainStrategy aligned with current probed IP stack
    python3 - "$XRAY_CONF" "$XRAY_DOMAIN_STRATEGY" <<'PY'
import json, sys
path, ds = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as f:
    cfg = json.load(f)
for ob in cfg.get("outbounds", []):
    if ob.get("tag") == "direct":
        ob.pop("settings", None)
        ob.setdefault("streamSettings", {}).setdefault("sockopt", {})["domainStrategy"] = ds
with open(path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
PY
    chown xray:xray "$XRAY_CONF"
    chmod 600 "$XRAY_CONF"
  fi
}

# ------------------------------ Module 1: Hysteria 2 --------------------------
deploy_hysteria2() {
  title "部署方案 1：官方原版 Hysteria 2（自动网络栈探测 + BBR/fq/16MB 缓冲）"
  ensure_dependencies
  probe_ip_stack 1
  echo ""
  setup_bbr_and_buffers
  install_official_hysteria_bin || { pause; return 1; }

  # 1. Main UDP port
  echo ""
  printf "${C_BOLD}【步骤 1/6】设置 Hysteria 2 主监听 UDP 端口${C_RESET}\n"
  printf "  ${C_DIM}说明：可输入 1–65535 之间任意未占用的 UDP 端口。\n"
  printf "       • 推荐 443（标准 HTTP/3 端口，且可与 Xray Reality 的 TCP 443 共存不冲突）或高位端口（如 24300）。\n"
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
  printf "${C_BOLD}【步骤 2/6】是否启用 UDP 端口跳跃（Port Hopping）${C_RESET}\n"
  printf "  ${C_DIM}说明：端口跳跃可定期变换 UDP 目标端口，缓解运营商对单一 UDP 端口（如 UDP 443）的 QoS 限速。\n"
  printf "       • 合法范围最大到 65535，推荐在 20000–60000 内选小段（如 24300-24400）或大段（如 20000-50000）。\n"
  printf "       • 注意不要覆盖其他已监听的 UDP 服务端口。${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} 启用端口跳跃 [推荐]\n"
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
  printf "${C_BOLD}【步骤 3/6】配置域名与 TLS 证书${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} 使用自己的域名 + ACME 自动申请 Let's Encrypt 正规证书 [推荐]\n"
  printf "  ${C_CYAN}2)${C_RESET} 无域名，自动生成 10 年 ECDSA 自签证书（客户端需开启跳过证书验证）\n"
  local tls_choice tls_mode="acme" domain="" email="" sni=""
  local primary_ip
  primary_ip="$(server_primary_ip)"
  read -r -p "请选择 [默认 1]: " tls_choice
  tls_choice="${tls_choice:-1}"

  if [[ "$tls_choice" == "1" ]]; then
    tls_mode="acme"
    echo ""
    printf "  ${C_YELLOW}▶ Cloudflare / DNS 解析引导：${C_RESET}\n"
    printf "    1. 登录你的 DNS 服务商（如 Cloudflare 控制台 -> DNS -> 记录）；\n"
    if (( HAS_IPV4 == 1 )); then
      printf "    2. 添加一条 ${C_BOLD}A 记录${C_RESET}，指向本机 IPv4：${C_GREEN}${SERVER_IPV4}${C_RESET}；\n"
    else
      printf "    2. 添加一条 ${C_BOLD}AAAA 记录${C_RESET}，指向本机 IPv6：${C_GREEN}${SERVER_IPV6}${C_RESET}；\n"
    fi
    printf "    3. ${C_RED}${C_BOLD}务必关闭 Cloudflare 橙色小云朵（选“仅 DNS / 灰云”）${C_RESET}，Hysteria 2 不支持套 CDN！\n"
    printf "    4. 确保本机 TCP 80 端口未被占用（ACME HTTP-01 验证需临时使用 TCP 80）。\n\n"
    while true; do
      read -r -p "请输入已解析到本机的域名（如 hy2.example.com）: " domain
      domain="$(printf '%s' "$domain" | tr -d '[:space:]')"
      [[ -n "$domain" && "$domain" == *.* ]] && break
      err "请输入有效的域名。"
    done
    local resolved
    resolved="$(python3 -c 'import socket,sys
try:
  addrs = {r[4][0] for r in socket.getaddrinfo(sys.argv[1], None)}
  print(",".join(sorted(addrs)))
except Exception:
  pass' "$domain")"
    if [[ -n "$primary_ip" && ",${resolved}," == *",${primary_ip},"* ]]; then
      ok "域名 ${domain} 已正确解析到本机 IP (${primary_ip})！"
    else
      warn "当前探测 ${domain} -> ${resolved:-未解析}（本机 IP 为 ${primary_ip:-未知}）。请确认已关掉 CF 小云朵或等待 DNS 生效。"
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
    domain="${primary_ip}"
    openssl ecparam -name prime256v1 -genkey -noout -out "${HY2_CONF_DIR}/server.key"
    openssl req -new -x509 -sha256 -days 3650 \
      -key "${HY2_CONF_DIR}/server.key" \
      -out "${HY2_CONF_DIR}/server.crt" \
      -subj "/CN=${sni}" \
      -addext "subjectAltName=DNS:${sni}"
    chown hysteria:hysteria "${HY2_CONF_DIR}/server.key" "${HY2_CONF_DIR}/server.crt"
    chmod 600 "${HY2_CONF_DIR}/server.key"
    chmod 644 "${HY2_CONF_DIR}/server.crt"
    ok "已生成 10 年期 ECDSA 自签证书 (${HY2_CONF_DIR}/server.crt，兼容 Chrome 指纹模仿)。"
  fi

  # 4. Auth password, 3-way Obfs / Pure HTTP/3 + optional ECH
  echo ""
  printf "${C_BOLD}【步骤 4/6】设置认证密码与协议伪装 / 混淆模式（3 选 1）${C_RESET}\n"
  local default_pw pw obfs_choice obfs_type="none" obfs_pw="" ech_enabled="false" ech_public_name="" ech_config_list=""
  default_pw="$(gen_rand_pass)"
  read -r -p "请输入连接认证密码 [直接回车使用随机密码]: " pw
  pw="${pw:-$default_pw}"

  echo ""
  printf "  ${C_DIM}官方说明：开启混淆会失去 HTTP/3 伪装能力，变成全随机 UDP 包，反而可能被部分家宽反 PCDN 策略误杀。\n"
  printf "  不开启混淆时，配合官方最新客户端 Chrome QUIC 指纹模仿，流量特征与浏览器访问 HTTP/3 网站一致。${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} ${C_GREEN}纯 HTTP/3 伪装（无混淆，配合官方 Chrome QUIC 指纹模仿 + 可选 ECH 加密 SNI）[默认推荐]${C_RESET}\n"
  printf "  ${C_CYAN}2)${C_RESET} Salamander 混淆（全随机字节，仅适合明确只封 QUIC/HTTP3 但放行普通 UDP 的网络）\n"
  printf "  ${C_CYAN}3)${C_RESET} Gecko 混淆（实验性，在 Salamander 基础上增加握手随机分片，仅官方原版客户端支持）\n"
  read -r -p "请选择 [默认 1]: " obfs_choice
  obfs_choice="${obfs_choice:-1}"

  case "$obfs_choice" in
    2)
      obfs_type="salamander"
      local def_obfs
      def_obfs="$(gen_rand_pass)"
      read -r -p "请输入 Salamander 混淆密码 [直接回车使用随机密码]: " obfs_pw
      obfs_pw="${obfs_pw:-$def_obfs}"
      ;;
    3)
      obfs_type="gecko"
      local def_obfs
      def_obfs="$(gen_rand_pass)"
      read -r -p "请输入 Gecko 混淆密码 [直接回车使用随机密码]: " obfs_pw
      obfs_pw="${obfs_pw:-$def_obfs}"
      ;;
    *)
      obfs_type="none"
      ok "已选择纯 HTTP/3 伪装模式（保留标准 HTTP/3 伪装与 Chrome 指纹模仿）。"
      echo ""
      printf "  是否同时开启 ${C_BOLD}ECH（Encrypted Client Hello 加密 SNI）${C_RESET}？\n"
      printf "  ${C_DIM}说明：ECH 向后兼容——开启后老客户端仍可正常连接，支持 ECH 的新客户端可将真实域名隐藏在加密负载中。${C_RESET}\n"
      read -r -p "是否开启 ECH？[y/N]: " ech_ans
      if [[ "${ech_ans,,}" == "y" ]]; then
        read -r -p "请输入 ECH 明文外层伪装域名（public-name）[默认 cloudflare-ech.com]: " ech_public_name
        ech_public_name="${ech_public_name:-cloudflare-ech.com}"
        if "$HY2_BIN" ech --public-name "$ech_public_name" -o "${HY2_CONF_DIR}/ech.pem" --overwrite >/dev/null 2>&1; then
          chown hysteria:hysteria "${HY2_CONF_DIR}/ech.pem"
          chmod 600 "${HY2_CONF_DIR}/ech.pem"
          ech_config_list="$(python3 - "${HY2_CONF_DIR}/ech.pem" <<'PY'
import re, sys
txt = open(sys.argv[1], "r", encoding="utf-8").read()
m = re.search(r"-----BEGIN ECH CONFIGS-----\s*(.*?)\s*-----END ECH CONFIGS-----", txt, re.S)
if m:
    print("".join(m.group(1).split()))
PY
          )"
          if [[ -n "$ech_config_list" ]]; then
            ech_enabled="true"
            ok "ECH 密钥已生成 (${HY2_CONF_DIR}/ech.pem)，外层伪装域名: ${ech_public_name}"
          else
            warn "未能从 ech.pem 解析出 ECH CONFIGS，已跳过 ECH。"
          fi
        else
          warn "当前 Hysteria 版本执行 ech 子命令失败，已跳过 ECH。"
        fi
      fi
      ;;
  esac

  # 5. Congestion & Masquerade
  echo ""
  printf "${C_BOLD}【步骤 5/6】服务端拥塞保护与伪装网站设置${C_RESET}\n"
  printf "  ${C_CYAN}1)${C_RESET} 服务端温和模式（ignoreClientBandwidth: true + BBR，防客户端误填高 Brutal 触发家宽 QoS）[推荐]\n"
  printf "  ${C_CYAN}2)${C_RESET} 允许客户端自由协商 Brutal / BBR（客户端留空带宽则自动走 BBR）\n"
  local bw_choice ignore_cbw="true"
  read -r -p "请选择 [默认 1]: " bw_choice
  bw_choice="${bw_choice:-1}"
  [[ "$bw_choice" == "2" ]] && ignore_cbw="false"

  local masq_url
  read -r -p "请输入 HTTP/3 伪装反代目标网站 [默认 https://www.microsoft.com/]: " masq_url
  masq_url="${masq_url:-https://www.microsoft.com/}"

  # 6. Write config & start
  echo ""
  printf "${C_BOLD}【步骤 6/6】写入配置并启动 Hysteria 2${C_RESET}\n"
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
    if [[ "$ech_enabled" == "true" ]]; then
      echo ""
      echo "ech:"
      echo "  keyPath: ${HY2_CONF_DIR}/ech.pem"
    fi
    echo ""
    echo "auth:"
    echo "  type: password"
    echo "  password: \"${pw}\""
    if [[ "$obfs_type" == "salamander" ]]; then
      echo ""
      echo "obfs:"
      echo "  type: salamander"
      echo "  salamander:"
      echo "    password: \"${obfs_pw}\""
    elif [[ "$obfs_type" == "gecko" ]]; then
      echo ""
      echo "obfs:"
      echo "  type: gecko"
      echo "  gecko:"
      echo "    password: \"${obfs_pw}\""
    fi
    echo ""
    echo "ignoreClientBandwidth: ${ignore_cbw}"
    echo "congestion:"
    echo "  type: bbr"
    echo "  bbrProfile: standard"
    echo ""
    echo "outbounds:"
    echo "  - name: direct"
    echo "    type: direct"
    echo "    direct:"
    echo "      mode: ${HY2_DIRECT_MODE}"
    echo ""
    echo "masquerade:"
    echo "  type: proxy"
    echo "  proxy:"
    echo "    url: \"${masq_url}\""
    echo "    rewriteHost: true"
  } > "$HY2_CONF"

  chown hysteria:hysteria "$HY2_CONF"
  chmod 600 "$HY2_CONF"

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
    ok "Hysteria 2 服务已启动运行！（出站模式: mode=${HY2_DIRECT_MODE}，伪装/混淆: ${obfs_type}）"
  else
    err "Hysteria 2 启动异常，最近日志如下："
    journalctl -u hysteria-server.service -n 20 --no-pager
    pause
    return 1
  fi

  local insecure="false"
  [[ "$tls_mode" == "selfsigned" ]] && insecure="true"

  local json_payload
  json_payload="$(python3 - "$domain" "$port" "$hop_range" "$pw" "$obfs_type" "$obfs_pw" "$sni" "$tls_mode" "$insecure" "$ech_config_list" <<'PY'
import json, sys
print(json.dumps({
  "server": sys.argv[1],
  "port": int(sys.argv[2]),
  "hop_range": sys.argv[3],
  "password": sys.argv[4],
  "obfs_type": sys.argv[5],
  "obfs_password": sys.argv[6],
  "sni": sys.argv[7],
  "tls_mode": sys.argv[8],
  "insecure": (sys.argv[9] == "true"),
  "ech": sys.argv[10]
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
  probe_ip_stack 1
  echo ""
  setup_bbr_and_buffers
  install_official_xray_bin 0 || { pause; return 1; }
  ensure_xray_base_config

  # 1. TCP port
  echo ""
  printf "${C_BOLD}【步骤 1/4】设置 VLESS + Reality 监听 TCP 端口${C_RESET}\n"
  printf "  ${C_DIM}说明：可输入 1–65535 之间任意未占用的 TCP 端口。\n"
  printf "       • 强烈推荐 443（伪装成标准 HTTPS 流量最隐蔽，且与 Hysteria 2 的 UDP 443 零冲突）。\n"
  printf "       • 若 TCP 443 已被 Nginx/Caddy 占用，可改用 8443、2053、2083、4433 等高位端口。${C_RESET}\n"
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

  local listen_addr="0.0.0.0"
  (( HAS_IPV6 == 1 )) && listen_addr="::"

  python3 - "$XRAY_CONF" "$listen_addr" "$port" "$uuid" "$sni" "$priv_key" "$sid" <<'PY'
import json, sys
path, listen_addr, port, uuid, sni, priv, sid = (
    sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6], sys.argv[7]
)
with open(path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

cfg["inbounds"] = [ib for ib in cfg.get("inbounds", []) if ib.get("tag") != "vless-reality-in"]
cfg["inbounds"].append({
    "tag": "vless-reality-in",
    "listen": listen_addr,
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
    ok "官方 Xray-core（VLESS + Reality）已启动运行！（出站策略: ${XRAY_DOMAIN_STRATEGY}）"
  else
    err "Xray 启动失败，最近日志："
    journalctl -u xray.service -n 20 --no-pager
    pause
    return 1
  fi

  local primary_ip
  primary_ip="$(server_primary_ip)"
  local json_payload
  json_payload="$(python3 - "$primary_ip" "$port" "$uuid" "$sni" "$pub_key" "$sid" <<'PY'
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
  printf "\n${C_DIM}提示：若晚高峰电信 163 下行偏慢，可在主菜单选 9) 开启官方 TCP Brutal v2 为本节点提速（随时可一键退回原版 BBR）。${C_RESET}\n"
  prompt_optional_clash
  pause
}

# ------------------------------ Module 3: VLESS + CF CDN ----------------------
deploy_vless_cf() {
  title "部署方案 3：官方 Xray VLESS + WS/XHTTP + TLS + Cloudflare CDN 优选 IP"
  ensure_dependencies
  probe_ip_stack 1
  echo ""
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
  local primary_ip
  primary_ip="$(server_primary_ip)"
  printf "  ${C_YELLOW}▶ 请按以下步骤在 Cloudflare 完成解析（已完成可直接输入域名）：${C_RESET}\n"
  printf "    1. 登录 Cloudflare（https://dash.cloudflare.com）将你的一级域名托管到 CF；\n"
  if (( HAS_IPV4 == 1 )); then
    printf "    2. 进入 ${C_BOLD}DNS -> 记录${C_RESET}，添加一条 ${C_BOLD}A 记录${C_RESET}（如名称填 cdn）指向本机 IPv4：${C_GREEN}${SERVER_IPV4}${C_RESET}；\n"
  else
    printf "    2. 进入 ${C_BOLD}DNS -> 记录${C_RESET}，添加一条 ${C_BOLD}AAAA 记录${C_RESET}（如名称填 cdn）指向本机 IPv6：${C_GREEN}${SERVER_IPV6}${C_RESET}；\n"
  fi
  printf "    3. ${C_YELLOW}${C_BOLD}务必开启橙色小云朵（Proxied / 已代理）${C_RESET}；\n"
  printf "    4. 进入 ${C_BOLD}SSL/TLS -> 概述${C_RESET}，加密模式设为 ${C_BOLD}完全（Full）${C_RESET}（若下文粘贴 CF 源站证书则可选“完全严格”）；\n"
  printf "    5. 进入 ${C_BOLD}网络（Network）${C_RESET}，确认 ${C_BOLD}WebSockets${C_RESET} 已开启。\n\n"
  local domain
  while true; do
    read -r -p "请输入已接入 Cloudflare 的完整域名（如 cdn.example.xyz）: " domain
    domain="$(printf '%s' "$domain" | tr -d '[:space:]')"
    [[ -n "$domain" && "$domain" == *.* ]] && break
    err "请输入有效的域名。"
  done

  local resolved
  resolved="$(python3 -c 'import socket,sys
try:
  addrs = {r[4][0] for r in socket.getaddrinfo(sys.argv[1], None)}
  print(",".join(sorted(addrs)))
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

  local listen_addr="0.0.0.0"
  (( HAS_IPV6 == 1 )) && listen_addr="::"

  python3 - "$XRAY_CONF" "$listen_addr" "$port" "$uuid" "$transport" "$path" "$domain" "$cert_file" "$key_file" <<'PY'
import json, sys
path_cfg, listen_addr, port, uuid, transport, uri_path, domain, cert_f, key_f = (
    sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6], sys.argv[7], sys.argv[8], sys.argv[9]
)
with open(path_cfg, "r", encoding="utf-8") as f:
    cfg = json.load(f)

cfg["inbounds"] = [ib for ib in cfg.get("inbounds", []) if ib.get("tag") not in ("vless-cf-in", "vless-cf-ws-in")]

if transport == "xhttp":
    stream = {
        "network": "xhttp",
        "security": "tls",
        "tlsSettings": {
            "minVersion": "1.2",
            "alpn": ["h2", "http/1.1"],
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
    "listen": listen_addr,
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

# ------------------------------ Module 4: TCP Brutal v2 -----------------------
kernel_ge_510() {
  python3 - "$(uname -r)" <<'PY'
import re, sys
m = re.match(r'^(\d+)\.(\d+)', sys.argv[1])
if not m:
    sys.exit(1)
maj, minor = int(m.group(1)), int(m.group(2))
sys.exit(0 if (maj > 5 or (maj == 5 and minor >= 10)) else 1)
PY
}

brutal_is_loaded() {
  lsmod 2>/dev/null | grep -qw "brutal" && [[ -x "$BRUTALCTL_BIN" ]]
}

brutal_rule_count() {
  if [[ ! -f "$BUDS_BRUTAL_FILE" ]]; then
    echo 0
    return
  fi
  python3 - "$BUDS_BRUTAL_FILE" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1], "r", encoding="utf-8"))
    print(len(d) if isinstance(d, dict) else 0)
except Exception:
    print(0)
PY
}

brutal_add_rule_runtime() {
  local prefix="$1" rate="$2"
  if [[ "$prefix" == "0.0.0.0/0" ]]; then
    "$BRUTALCTL_BIN" add 0.0.0.0/0 "$rate" noroute || return 1
    local gw dev
    gw="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
    dev="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')"
    [[ -z "$dev" ]] && dev="$DEFAULT_IFACE"
    if [[ -n "$gw" ]]; then
      ip route replace 0.0.0.0/1 via "$gw" dev "$dev" congctl lock brutal proto 233 || return 1
      ip route replace 128.0.0.0/1 via "$gw" dev "$dev" congctl lock brutal proto 233 || return 1
    else
      ip route replace 0.0.0.0/1 dev "$dev" congctl lock brutal proto 233 || return 1
      ip route replace 128.0.0.0/1 dev "$dev" congctl lock brutal proto 233 || return 1
    fi
  else
    "$BRUTALCTL_BIN" add "$prefix" "$rate" || return 1
  fi
}

brutal_del_rule_runtime() {
  local prefix="$1"
  [[ -x "$BRUTALCTL_BIN" ]] && "$BRUTALCTL_BIN" del "$prefix" 2>/dev/null || true
  if [[ "$prefix" == "0.0.0.0/0" ]]; then
    ip route del 0.0.0.0/1 proto 233 2>/dev/null || true
    ip route del 128.0.0.0/1 proto 233 2>/dev/null || true
  fi
}

brutal_flush_all_runtime() {
  [[ -x "$BRUTALCTL_BIN" ]] && "$BRUTALCTL_BIN" flush 2>/dev/null || true
  ip route flush proto 233 2>/dev/null || true
  ip -6 route flush proto 233 2>/dev/null || true
}

apply_saved_brutal_rules() {
  # Used both interactively and by buds-tcp-brutal.service on boot
  modprobe brutal 2>/dev/null || true
  if [[ ! -x "$BRUTALCTL_BIN" || ! -f "$BUDS_BRUTAL_FILE" ]]; then
    return 0
  fi
  # Always guarantee system default stays bbr (official safety requirement!)
  local cur_cc
  cur_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo bbr)"
  if [[ "$cur_cc" == "brutal" ]]; then
    sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
  fi

  while IFS=$'\t' read -r prefix rate; do
    [[ -n "$prefix" && -n "$rate" ]] && brutal_add_rule_runtime "$prefix" "$rate" >/dev/null 2>&1 || true
  done < <(python3 - "$BUDS_BRUTAL_FILE" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1], "r", encoding="utf-8"))
    for k, v in d.items():
        print(f"{k}\t{v}")
except Exception:
    pass
PY
  )
}

setup_brutal_persistence_service() {
  cat > /etc/systemd/system/buds-tcp-brutal.service <<EOF
[Unit]
Description=Buds Official TCP Brutal v2 Rules Loader
Documentation=https://github.com/HyNetworks/tcp-brutal
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${BUDS_BIN} --apply-brutal-rules
ExecStop=${BUDS_BIN} --flush-brutal-rules

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable buds-tcp-brutal.service >/dev/null 2>&1
}

install_official_tcp_brutal() {
  if ! kernel_ge_510; then
    err "当前内核版本为 $(uname -r)，官方 TCP Brutal v2 需要 Linux 5.10 或更高版本！"
    return 1
  fi
  if [[ ! -d "/lib/modules/$(uname -r)/build" ]]; then
    warn "暂未检测到当前内核 $(uname -r) 的 build 目录，官方脚本将尝试自动安装 linux-headers（若系统刚升级过内核未重启可能失败）。"
  fi
  info "正在调用官方脚本安装 HyNetworks/tcp-brutal v2（DKMS 内核模块 + brutalctl）..."
  if ! bash <(curl -fsSL "$TCP_BRUTAL_URL"); then
    err "TCP Brutal v2 安装失败，请检查内核头文件是否匹配当前运行内核 $(uname -r)。"
    return 1
  fi
  modprobe brutal 2>/dev/null || true
  # Enforce official rule: system default CC must stay bbr!
  sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
  if brutal_is_loaded; then
    ok "官方 TCP Brutal v2 已安装并加载就绪！（系统默认拥塞控制保持 bbr 不变）"
    return 0
  else
    err "模块未成功加载（brutal 不在 lsmod 中或缺少 brutalctl）。"
    return 1
  fi
}

brutal_save_rule() {
  local prefix="$1" rate="$2"
  python3 - "$BUDS_BRUTAL_FILE" "$prefix" "$rate" <<'PY'
import json, os, sys
path, prefix, rate = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = {}
if os.path.exists(path):
    try:
        d = json.load(open(path, "r", encoding="utf-8"))
    except Exception:
        d = {}
d[prefix] = rate
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(d, f, indent=2)
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

brutal_remove_rule() {
  local prefix="$1"
  python3 - "$BUDS_BRUTAL_FILE" "$prefix" <<'PY'
import json, os, sys
path, prefix = sys.argv[1], sys.argv[2]
if not os.path.exists(path):
    sys.exit(0)
try:
    d = json.load(open(path, "r", encoding="utf-8"))
except Exception:
    d = {}
d.pop(prefix, None)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(d, f, indent=2)
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

manage_tcp_brutal_menu() {
  while true; do
    title "官方 TCP Brutal v2 加速管理（HyNetworks/tcp-brutal）"
    printf "  ${C_DIM}说明：TCP Brutal v2 作用于服务器所有 TCP 出站（如 VLESS + Reality TCP 443），无需客户端改任何配置！\n"
    printf "       • 对 Hysteria 2（UDP）无副作用；系统默认拥塞控制永远保持 bbr，随时可一键无损退回原版。\n"
    printf "       • 规则仅对「新建 TCP 连接」生效；修改同一前缀速率则会实时生效于已有连接。${C_RESET}\n\n"
    if brutal_is_loaded; then
      printf "  模块状态 : ${C_GREEN}● 已加载${C_RESET} | 持久化规则数: ${C_CYAN}%s${C_RESET} | 系统默认 CC: ${C_GREEN}%s${C_RESET}\n" \
        "$(brutal_rule_count)" "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo unknown)"
    else
      printf "  模块状态 : ${C_DIM}○ 未安装 / 未加载${C_RESET} | 内核: ${C_CYAN}%s${C_RESET}\n" "$(uname -r)"
    fi
    hr
    printf "  ${C_CYAN}1)${C_RESET} 安装 / 启用 TCP Brutal v2 并添加（或修改）加速规则\n"
    printf "  ${C_CYAN}2)${C_RESET} 查看当前生效规则与实时连接数（brutalctl list）\n"
    printf "  ${C_CYAN}3)${C_RESET} 删除单条加速规则\n"
    printf "  ${C_CYAN}4)${C_RESET} ${C_YELLOW}一键退回原版纯 BBR（清空全部 Brutal 规则，保留模块随时可再开）${C_RESET}\n"
    printf "  ${C_CYAN}5)${C_RESET} ${C_RED}彻底卸载 TCP Brutal v2（清空规则 + 官方卸载 DKMS 模块与 brutalctl）${C_RESET}\n"
    printf "  ${C_CYAN}0)${C_RESET} 返回主菜单\n"
    hr
    read -r -p "请选择 [0-5]: " bc
    case "$bc" in
      1)
        if ! brutal_is_loaded; then
          install_official_tcp_brutal || { pause; continue; }
        fi
        echo ""
        printf "${C_BOLD}请选择加速目标前缀：${C_RESET}\n"
        printf "  ${C_CYAN}1)${C_RESET} 指定家宽 IP 或 /16 网段（如 27.17.0.0/16 或 27.17.148.16/32，独享速率且不干扰其他 IP）[推荐]\n"
        printf "  ${C_CYAN}2)${C_RESET} 全网 IPv4（0.0.0.0/0 — 个人单人自用省心，不怕家宽重拨换 IP）\n"
        read -r -p "请选择 [默认 1]: " p_mode
        p_mode="${p_mode:-1}"
        local prefix="" rate=""
        if [[ "$p_mode" == "2" ]]; then
          prefix="0.0.0.0/0"
        else
          read -r -p "请输入目标 IP 或 CIDR（单 IP 自动补 /32，网段如 27.17.0.0/16）: " prefix
          prefix="$(printf '%s' "$prefix" | tr -d '[:space:]')"
          if [[ -z "$prefix" ]]; then
            warn "已取消。"
            continue
          fi
          if [[ "$prefix" != */* ]]; then
            if [[ "$prefix" == *:* ]]; then prefix="${prefix}/128"; else prefix="${prefix}/32"; fi
          fi
        fi

        echo ""
        printf "  ${C_YELLOW}▶ 速率填写防坑提醒（官方建议）：${C_RESET}\n"
        printf "    • 填写你家宽带实测可达的下载带宽（Mbps），切忌虚高（设过高只会制造额外丢包拖慢自己）。\n"
        printf "    • 电信 163 晚高峰建议从 ${C_BOLD}60 ~ 100${C_RESET} Mbps 起步测试，实测稳定后再微调。\n"
        read -r -p "请输入目标下行速率（Mbps，整数）[默认 80]: " rate
        rate="${rate:-80}"
        if ! [[ "$rate" =~ ^[0-9]+$ ]] || (( rate < 5 || rate > 10000 )); then
          err "速率无效，请输入 5–10000 之间的整数。"
          pause
          continue
        fi

        if brutal_add_rule_runtime "$prefix" "$rate"; then
          brutal_save_rule "$prefix" "$rate"
          setup_brutal_persistence_service
          ok "已启用 TCP Brutal 规则: ${prefix} -> ${rate} Mbps（已持久化开机自动生效）"
          echo ""
          "$BRUTALCTL_BIN" list 2>/dev/null || true
          ip route show proto 233 2>/dev/null || true
          warn "提示：新规则仅对「新建 TCP 连接」生效；请在客户端关闭旧连接或重启一下代理核心后再测速！"
        else
          err "brutalctl add 执行失败，请检查前缀格式或默认路由。"
        fi
        pause
        ;;
      2)
        if brutal_is_loaded; then
          echo ""
          "$BRUTALCTL_BIN" list || true
          echo ""
          printf "${C_DIM}生效的 proto 233 路由：${C_RESET}\n"
          ip route show proto 233 2>/dev/null || true
          echo ""
          printf "${C_DIM}已持久化的规则文件 (%s)：${C_RESET}\n" "$BUDS_BRUTAL_FILE"
          cat "$BUDS_BRUTAL_FILE" 2>/dev/null || true
          echo ""
        else
          warn "TCP Brutal v2 尚未安装或未加载。"
        fi
        pause
        ;;
      3)
        if ! brutal_is_loaded; then
          warn "TCP Brutal v2 尚未安装。"
          pause
          continue
        fi
        "$BRUTALCTL_BIN" list || true
        read -r -p "请输入要删除的前缀（如 27.17.0.0/16 或 0.0.0.0/0）: " del_p
        del_p="$(printf '%s' "$del_p" | tr -d '[:space:]')"
        if [[ -n "$del_p" ]]; then
          brutal_del_rule_runtime "$del_p"
          brutal_remove_rule "$del_p"
          ok "已删除规则 ${del_p}（新连接将自动回退原版 BBR）。"
        fi
        pause
        ;;
      4)
        read -r -p "确认清空全部 TCP Brutal 规则并一键退回原版纯 BBR？[y/N]: " c
        if [[ "${c,,}" == "y" ]]; then
          brutal_flush_all_runtime
          printf '{}' > "$BUDS_BRUTAL_FILE"
          chmod 600 "$BUDS_BRUTAL_FILE"
          systemctl disable --now buds-tcp-brutal.service >/dev/null 2>&1 || true
          sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
          ok "已清空全部 TCP Brutal 规则，系统已 100% 退回原版纯 BBR！（模块已保留，随时可选 1 重新启用）"
        fi
        pause
        ;;
      5)
        read -r -p "确认彻底卸载官方 TCP Brutal v2 内核模块与 brutalctl？[y/N]: " c
        if [[ "${c,,}" == "y" ]]; then
          brutal_flush_all_runtime
          printf '{}' > "$BUDS_BRUTAL_FILE"
          chmod 600 "$BUDS_BRUTAL_FILE"
          systemctl disable --now buds-tcp-brutal.service >/dev/null 2>&1 || true
          rm -f /etc/systemd/system/buds-tcp-brutal.service
          systemctl daemon-reload
          bash <(curl -fsSL "$TCP_BRUTAL_URL") uninstall || true
          sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
          ok "TCP Brutal v2 已彻底卸载并恢复原版纯 BBR。"
        fi
        pause
        ;;
      0) return 0 ;;
      *) warn "无效选项。"; sleep 1 ;;
    esac
  done
}

# ------------------------------ Module 5: Node Maintenance --------------------
hy2_read_live_json() {
  local live_hop=""
  live_hop="$(nft list table inet buds_hy2_porthopping 2>/dev/null | sed -nE 's/.*udp dport ([0-9]+-[0-9]+).*/\1/p' | head -n 1 || true)"
  python3 - "$HY2_CONF" "$BUDS_NODES_FILE" "$HY2_CONF_DIR" "$HY2_DIRECT_MODE" "$live_hop" <<'PY'
import json, os, re, sys

conf_path, nodes_path, conf_dir, def_mode, live_hop = sys.argv[1:6]
nodes = {}
if os.path.exists(nodes_path):
    try:
        with open(nodes_path, "r", encoding="utf-8") as f:
            nodes = json.load(f).get("hy2", {}) or {}
    except Exception:
        nodes = {}

cfg_txt = ""
if os.path.exists(conf_path):
    with open(conf_path, "r", encoding="utf-8") as f:
        cfg_txt = f.read()

def get_block(txt, key):
    m = re.search(rf'(?m)^{re.escape(key)}:\s*\n((?:[ \t]+.*\n|[ \t]*\n)*)', txt)
    return m.group(1) if m else ""

def strip_q(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in ('"', "'"):
        return s[1:-1]
    return s

port = int(nodes.get("port") or 443)
m = re.search(r'(?m)^listen:\s*["\']?(?:[^"\'\s]*:)?(\d+)["\']?', cfg_txt)
if m:
    port = int(m.group(1))

acme_blk = get_block(cfg_txt, "acme")
tls_blk = get_block(cfg_txt, "tls")
if acme_blk:
    tls_mode = "acme"
    dm = re.search(r'(?m)^\s*-\s*([^\s#]+)', acme_blk)
    em = re.search(r'(?m)^\s*email:\s*([^\s#]+)', acme_blk)
    domain = strip_q(dm.group(1)) if dm else str(nodes.get("server") or "")
    email = strip_q(em.group(1)) if em else (f"admin@{domain}" if domain else "admin@example.com")
    sni = domain or str(nodes.get("sni") or "")
    cert = ""
    key = ""
    insecure = False
else:
    tls_mode = "selfsigned"
    cm = re.search(r'(?m)^\s*cert:\s*([^\n#]+)', tls_blk)
    km = re.search(r'(?m)^\s*key:\s*([^\n#]+)', tls_blk)
    cert = strip_q(cm.group(1)) if cm else f"{conf_dir}/server.crt"
    key = strip_q(km.group(1)) if km else f"{conf_dir}/server.key"
    domain = str(nodes.get("server") or "")
    email = ""
    sni = str(nodes.get("sni") or "www.bing.com")
    insecure = bool(nodes.get("insecure", True))

auth_blk = get_block(cfg_txt, "auth")
pm = re.search(r'(?m)^\s*password:\s*(.+?)\s*$', auth_blk)
password = strip_q(pm.group(1)) if pm else str(nodes.get("password") or "")

obfs_blk = get_block(cfg_txt, "obfs")
obfs_type = "none"
obfs_password = ""
if obfs_blk:
    tm = re.search(r'(?m)^\s*type:\s*["\']?(salamander|gecko)["\']?', obfs_blk)
    opm = re.search(r'(?m)^\s*password:\s*(.+?)\s*$', obfs_blk)
    if tm:
        obfs_type = tm.group(1)
    if opm:
        obfs_password = strip_q(opm.group(1))

ech_blk = get_block(cfg_txt, "ech")
ech_key_path = f"{conf_dir}/ech.pem"
ech_val = ""
if ech_blk:
    ekm = re.search(r'(?m)^\s*keyPath:\s*([^\n#]+)', ech_blk)
    if ekm:
        ech_key_path = strip_q(ekm.group(1))
    if os.path.exists(ech_key_path):
        try:
            et = open(ech_key_path, "r", encoding="utf-8").read()
            em2 = re.search(r"-----BEGIN ECH CONFIGS-----\s*(.*?)\s*-----END ECH CONFIGS-----", et, re.S)
            if em2:
                ech_val = "".join(em2.group(1).split())
        except Exception:
            pass
    if not ech_val:
        ech_val = str(nodes.get("ech") or "")

icm = re.search(r'(?m)^ignoreClientBandwidth:\s*(true|false)', cfg_txt)
ignore_cbw = (icm.group(1) == "true") if icm else True

out_blk = get_block(cfg_txt, "outbounds")
mm = re.search(r'(?m)^\s*mode:\s*(46|64|4|6)\b', out_blk)
direct_mode = mm.group(1) if mm else def_mode

masq_blk = get_block(cfg_txt, "masquerade")
um = re.search(r'(?m)^\s*url:\s*(.+?)\s*$', masq_blk)
masq_url = strip_q(um.group(1)) if um else "https://www.microsoft.com/"

hop_range = live_hop if live_hop else str(nodes.get("hop_range") or "")

print(json.dumps({
    "server": domain,
    "port": port,
    "hop_range": hop_range,
    "tls_mode": tls_mode,
    "email": email,
    "cert": cert,
    "key": key,
    "sni": sni,
    "insecure": insecure,
    "password": password,
    "obfs_type": obfs_type,
    "obfs_password": obfs_password,
    "ech": ech_val,
    "ech_key_path": ech_key_path,
    "ignore_cbw": ignore_cbw,
    "direct_mode": direct_mode,
    "masq_url": masq_url
}, ensure_ascii=False))
PY
}

hy2_apply_state_json() {
  local state_json="$1"
  local bak="${HY2_CONF}.bak.$(date +%Y%m%d%H%M%S)"
  cp -a "$HY2_CONF" "$bak" 2>/dev/null || true

  if ! python3 - "$HY2_CONF" "$state_json" <<'PY'
import json, sys

conf_path = sys.argv[1]
s = json.loads(sys.argv[2])

lines = [f'listen: ":{int(s["port"])}"', ""]
if s.get("tls_mode") == "acme":
    lines += [
        "acme:",
        "  domains:",
        f'    - {s["server"]}',
        f'  email: {s.get("email") or ("admin@" + s["server"])}',
        "  type: http",
    ]
else:
    lines += [
        "tls:",
        f'  cert: {s.get("cert") or "/etc/hysteria/server.crt"}',
        f'  key: {s.get("key") or "/etc/hysteria/server.key"}',
    ]

if s.get("ech") and s.get("obfs_type", "none") == "none":
    lines += [
        "",
        "ech:",
        f'  keyPath: {s.get("ech_key_path") or "/etc/hysteria/ech.pem"}',
    ]

lines += [
    "",
    "auth:",
    "  type: password",
    f'  password: {json.dumps(s["password"], ensure_ascii=False)}',
]

obfs_t = s.get("obfs_type", "none")
if obfs_t in ("salamander", "gecko") and s.get("obfs_password"):
    lines += [
        "",
        "obfs:",
        f"  type: {obfs_t}",
        f"  {obfs_t}:",
        f'    password: {json.dumps(s["obfs_password"], ensure_ascii=False)}',
    ]

icbw = "true" if s.get("ignore_cbw", True) else "false"
lines += [
    "",
    f"ignoreClientBandwidth: {icbw}",
    "congestion:",
    "  type: bbr",
    "  bbrProfile: standard",
    "",
    "outbounds:",
    "  - name: direct",
    "    type: direct",
    "    direct:",
    f'      mode: {s.get("direct_mode") or "4"}',
    "",
    "masquerade:",
    "  type: proxy",
    "  proxy:",
    f'    url: {json.dumps(s.get("masq_url") or "https://www.microsoft.com/", ensure_ascii=False)}',
    "    rewriteHost: true",
]

with open(conf_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
PY
  then
    err "写入 Hysteria 2 配置失败，已自动回滚原配置。"
    [[ -f "$bak" ]] && cp -a "$bak" "$HY2_CONF"
    return 1
  fi

  chown hysteria:hysteria "$HY2_CONF"
  chmod 600 "$HY2_CONF"

  info "正在重启 Hysteria 2 并校验服务状态..."
  systemctl restart hysteria-server.service
  sleep 2
  if ! systemctl is-active --quiet hysteria-server.service; then
    err "Hysteria 2 启动失败，最近日志如下（正在自动回滚原配置）："
    journalctl -u hysteria-server.service -n 15 --no-pager
    if [[ -f "$bak" ]]; then
      cp -a "$bak" "$HY2_CONF"
      chown hysteria:hysteria "$HY2_CONF"
      chmod 600 "$HY2_CONF"
      systemctl restart hysteria-server.service >/dev/null 2>&1 || true
      warn "已回滚并恢复旧的 Hysteria 2 配置。"
    fi
    return 1
  fi

  local node_payload
  node_payload="$(python3 - "$state_json" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
print(json.dumps({
    "server": s["server"],
    "port": int(s["port"]),
    "hop_range": s.get("hop_range", ""),
    "password": s["password"],
    "obfs_type": s.get("obfs_type", "none"),
    "obfs_password": s.get("obfs_password", "") if s.get("obfs_type", "none") != "none" else "",
    "sni": s["sni"],
    "tls_mode": s.get("tls_mode", "acme"),
    "insecure": bool(s.get("insecure", False)),
    "ech": s.get("ech", "") if s.get("obfs_type", "none") == "none" else ""
}, ensure_ascii=False))
PY
  )"
  node_set "hy2" "$node_payload"
  ok "Hysteria 2 配置已更新并生效！"
  return 0
}

maintain_hysteria2_menu() {
  if [[ ! -f "$HY2_CONF" ]]; then
    warn "未检测到 Hysteria 2 配置文件 (${HY2_CONF})，请先在主菜单选 1) 完成首次部署。"
    pause
    return 0
  fi

  while true; do
    local st_json
    st_json="$(hy2_read_live_json)"
    local srv port hop pw obfs_t obfs_p ech_v icbw masq dmode tls_m
    read -r srv port hop obfs_t icbw dmode tls_m < <(python3 - "$st_json" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
print(
    s.get("server") or "-",
    s.get("port") or "-",
    s.get("hop_range") or "NONE",
    s.get("obfs_type") or "none",
    "true" if s.get("ignore_cbw", True) else "false",
    s.get("direct_mode") or "4",
    s.get("tls_mode") or "acme"
)
PY
    )
    pw="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("password",""))' "$st_json")"
    obfs_p="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("obfs_password",""))' "$st_json")"
    ech_v="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("ech",""))' "$st_json")"
    masq="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("masq_url",""))' "$st_json")"

    local hop_disp obfs_disp icbw_disp
    if [[ "$hop" == "NONE" || -z "$hop" ]]; then
      hop=""
      hop_disp="${C_YELLOW}未启用（单端口，建议开启防 QoS）${C_RESET}"
    else
      hop_disp="${C_GREEN}${hop} -> :${port}${C_RESET}"
    fi
    case "$obfs_t" in
      salamander) obfs_disp="${C_YELLOW}Salamander 混淆${C_RESET}" ;;
      gecko)      obfs_disp="${C_YELLOW}Gecko 实验性混淆${C_RESET}" ;;
      *)          obfs_disp="${C_GREEN}纯 HTTP/3 伪装${C_RESET} | ECH: $( [[ -n "$ech_v" ]] && printf "${C_GREEN}已开启${C_RESET}" || printf "${C_DIM}未开启${C_RESET}" )" ;;
    esac
    if [[ "$icbw" == "true" ]]; then
      icbw_disp="${C_GREEN}温和防 QoS (ignoreClientBandwidth=true + BBR)${C_RESET}"
    else
      icbw_disp="${C_YELLOW}允许客户端 Brutal (ignoreClientBandwidth=false)${C_RESET}"
    fi

    clear 2>/dev/null || true
    title "Hysteria 2 手动维护与参数修改"
    printf "  运行状态 : %b  |  域名/地址: ${C_GREEN}%s${C_RESET} (%s)\n" "$(status_badge hysteria-server.service)" "$srv" "$tls_m"
    printf "  监听端口 : ${C_CYAN}UDP %s${C_RESET}  |  端口跳跃: %b\n" "$port" "$hop_disp"
    printf "  认证密码 : ${C_YELLOW}%s${C_RESET}\n" "$pw"
    printf "  伪装模式 : %b\n" "$obfs_disp"
    printf "  拥塞保护 : %b\n" "$icbw_disp"
    printf "  伪装反代 : ${C_DIM}%s${C_RESET}  |  出站栈: mode=%s\n" "$masq" "$dmode"
    hr
    printf "  ${C_CYAN}1)${C_RESET} 修改主监听 UDP 端口（自动检测占用、放行防火墙并同步端口跳跃转发）\n"
    printf "  ${C_CYAN}2)${C_RESET} 设置 / 修改 / 关闭 UDP 端口跳跃（推荐 24300-24400 缓解单端口 QoS）\n"
    printf "  ${C_CYAN}3)${C_RESET} 修改认证密码（手动输入或一键随机生成）\n"
    printf "  ${C_CYAN}4)${C_RESET} 切换伪装 / 混淆模式（纯 HTTP/3 / Salamander / Gecko）与 ECH 开关\n"
    printf "  ${C_CYAN}5)${C_RESET} 切换服务端拥塞保护模式（温和 BBR 防 QoS ↔ 允许客户端 Brutal）\n"
    printf "  ${C_CYAN}6)${C_RESET} 修改伪装反代目标网址（masquerade）\n"
    printf "  ${C_CYAN}7)${C_RESET} 重启 Hysteria 2 服务并查看最新分享链接 / 导出 Clash\n"
    printf "  ${C_CYAN}0)${C_RESET} 返回上一级\n"
    hr
    local mc
    read -r -p "请选择 [0-7]: " mc
    case "$mc" in
      1)
        echo ""
        printf "${C_BOLD}【修改 Hysteria 2 主监听 UDP 端口】${C_RESET}\n"
        printf "  ${C_DIM}当前端口: UDP %s | 合法范围: 1–65535（推荐 443 或高位端口如 24300 / 25635）。${C_RESET}\n" "$port"
        local new_port
        while true; do
          read -r -p "请输入新的主 UDP 端口（输入 0 取消）: " new_port
          [[ -z "$new_port" || "$new_port" == "0" ]] && { new_port=""; break; }
          if ! validate_port "$new_port"; then
            err "端口无效，请输入 1–65535 之间的数字。"
            continue
          fi
          if [[ "$new_port" == "$port" ]]; then
            warn "新端口与当前端口 (${port}) 相同，无需修改。"
            new_port=""
            break
          fi
          if check_port_occupancy udp "$new_port"; then
            read -r -p "UDP ${new_port} 已被占用，确认仍要切换？[y/N]: " c
            [[ "${c,,}" == "y" ]] && break
          else
            ok "UDP ${new_port} 当前空闲。"
            break
          fi
        done
        if [[ -n "$new_port" ]]; then
          local upd_json
          upd_json="$(python3 - "$st_json" "$new_port" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
s["port"] = int(sys.argv[2])
print(json.dumps(s, ensure_ascii=False))
PY
          )"
          open_firewall_ports "${new_port}/udp"
          if hy2_apply_state_json "$upd_json"; then
            if [[ -n "$hop" && "$hop" =~ ^([0-9]+)-([0-9]+)$ ]]; then
              setup_hy2_porthopping "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$new_port"
            fi
            close_firewall_rule_optional "${port}/udp"
            echo ""
            print_hy2_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      2)
        echo ""
        printf "${C_BOLD}【设置 / 修改 / 关闭 UDP 端口跳跃（Port Hopping）】${C_RESET}\n"
        printf "  ${C_DIM}当前状态: %s | 主监听端口: UDP %s\n" "${hop:-未启用}" "$port"
        printf "  说明：端口跳跃可让客户端定期切换目标 UDP 端口，有效缓解单端口 UDP 限速/QoS。\n"
        printf "       推荐小段（如 24300-24400），合法上限 65535，避开其他已监听的 UDP 服务。${C_RESET}\n"
        printf "  ${C_CYAN}1)${C_RESET} 开启或修改端口跳跃范围 [推荐]\n"
        printf "  ${C_CYAN}2)${C_RESET} 关闭端口跳跃（仅保留单端口 UDP %s）\n" "$port"
        printf "  ${C_CYAN}0)${C_RESET} 取消返回\n"
        local hc
        read -r -p "请选择 [0-2]: " hc
        if [[ "$hc" == "1" ]]; then
          local new_hop h_start h_end def_hop="${hop:-24300-24400}"
          while true; do
            read -r -p "请输入端口跳跃范围（格式 起始-结束，输入 0 取消）[默认 ${def_hop}]: " new_hop
            [[ "$new_hop" == "0" ]] && { new_hop=""; break; }
            new_hop="${new_hop:-$def_hop}"
            if [[ "$new_hop" =~ ^([0-9]+)-([0-9]+)$ ]]; then
              h_start="${BASH_REMATCH[1]}"
              h_end="${BASH_REMATCH[2]}"
              if validate_port "$h_start" && validate_port "$h_end" && (( h_start < h_end )); then
                break
              fi
            fi
            err "格式错误，请输入如 24300-24400（1–65535 且起始端口小于结束端口）。"
          done
          if [[ -n "$new_hop" ]]; then
            open_firewall_ports "${h_start}:${h_end}/udp"
            if setup_hy2_porthopping "$h_start" "$h_end" "$port"; then
              local node_payload
              node_payload="$(python3 - "$st_json" "$new_hop" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
print(json.dumps({
    "server": s["server"],
    "port": int(s["port"]),
    "hop_range": sys.argv[2],
    "password": s["password"],
    "obfs_type": s.get("obfs_type", "none"),
    "obfs_password": s.get("obfs_password", "") if s.get("obfs_type", "none") != "none" else "",
    "sni": s["sni"],
    "tls_mode": s.get("tls_mode", "acme"),
    "insecure": bool(s.get("insecure", False)),
    "ech": s.get("ech", "") if s.get("obfs_type", "none") == "none" else ""
}, ensure_ascii=False))
PY
              )"
              node_set "hy2" "$node_payload"
              if [[ -n "$hop" && "$hop" != "$new_hop" ]]; then
                close_firewall_rule_optional "${hop/-/:}/udp"
              fi
              echo ""
              print_hy2_client_info
              prompt_optional_clash
            fi
          fi
        elif [[ "$hc" == "2" ]]; then
          clear_hy2_porthopping
          local node_payload
          node_payload="$(python3 - "$st_json" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
print(json.dumps({
    "server": s["server"],
    "port": int(s["port"]),
    "hop_range": "",
    "password": s["password"],
    "obfs_type": s.get("obfs_type", "none"),
    "obfs_password": s.get("obfs_password", "") if s.get("obfs_type", "none") != "none" else "",
    "sni": s["sni"],
    "tls_mode": s.get("tls_mode", "acme"),
    "insecure": bool(s.get("insecure", False)),
    "ech": s.get("ech", "") if s.get("obfs_type", "none") == "none" else ""
}, ensure_ascii=False))
PY
          )"
          node_set "hy2" "$node_payload"
          ok "已关闭 UDP 端口跳跃，当前仅使用主端口 UDP ${port}。"
          [[ -n "$hop" ]] && close_firewall_rule_optional "${hop/-/:}/udp"
          echo ""
          print_hy2_client_info
          prompt_optional_clash
        fi
        pause
        ;;
      3)
        echo ""
        printf "${C_BOLD}【修改 Hysteria 2 认证密码】${C_RESET}\n"
        printf "  ${C_DIM}当前密码: %s${C_RESET}\n" "$pw"
        local def_pw new_pw
        def_pw="$(gen_rand_pass)"
        read -r -p "请输入新密码 [回车使用随机 ${def_pw}，输入 0 取消]: " new_pw
        if [[ "$new_pw" != "0" ]]; then
          new_pw="${new_pw:-$def_pw}"
          local upd_json
          upd_json="$(python3 - "$st_json" "$new_pw" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
s["password"] = sys.argv[2]
print(json.dumps(s, ensure_ascii=False))
PY
          )"
          if hy2_apply_state_json "$upd_json"; then
            echo ""
            print_hy2_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      4)
        echo ""
        printf "${C_BOLD}【切换伪装 / 混淆模式与 ECH 开关】${C_RESET}\n"
        printf "  ${C_CYAN}1)${C_RESET} 纯 HTTP/3 伪装（无混淆，推荐，保留官方 Chrome 指纹模仿 + 可选 ECH）\n"
        printf "  ${C_CYAN}2)${C_RESET} Salamander 混淆（全随机字节，仅适合只封 QUIC 但放行普通 UDP 的网络）\n"
        printf "  ${C_CYAN}3)${C_RESET} Gecko 混淆（实验性，仅官方原版客户端支持，Clash 暂不支持）\n"
        printf "  ${C_CYAN}0)${C_RESET} 取消返回\n"
        local oc new_obfs_t="" new_obfs_p="" new_ech="$ech_v"
        read -r -p "请选择 [0-3]: " oc
        case "$oc" in
          1)
            new_obfs_t="none"
            new_obfs_p=""
            echo ""
            printf "  ${C_BOLD}ECH（Encrypted Client Hello 加密 SNI）设置：${C_RESET}\n"
            printf "    ${C_CYAN}1)${C_RESET} 开启 / 重新生成 ECH 密钥（默认外层伪装域名 cloudflare-ech.com）\n"
            printf "    ${C_CYAN}2)${C_RESET} 关闭 ECH（兼容性最高，排查第三方客户端 ECH 解析异常时可选）\n"
            if [[ -n "$ech_v" ]]; then
              printf "    ${C_CYAN}3)${C_RESET} 保持当前已开启的 ECH 密钥不变\n"
            fi
            local ec
            read -r -p "  请选择 [默认 2]: " ec
            ec="${ec:-2}"
            if [[ "$ec" == "1" ]]; then
              local ech_pub
              read -r -p "  请输入 ECH 外层伪装域名 [默认 cloudflare-ech.com]: " ech_pub
              ech_pub="${ech_pub:-cloudflare-ech.com}"
              if "$HY2_BIN" ech --public-name "$ech_pub" -o "${HY2_CONF_DIR}/ech.pem" --overwrite >/dev/null 2>&1; then
                chown hysteria:hysteria "${HY2_CONF_DIR}/ech.pem"
                chmod 600 "${HY2_CONF_DIR}/ech.pem"
                new_ech="$(python3 - "${HY2_CONF_DIR}/ech.pem" <<'PY'
import re, sys
txt = open(sys.argv[1], "r", encoding="utf-8").read()
m = re.search(r"-----BEGIN ECH CONFIGS-----\s*(.*?)\s*-----END ECH CONFIGS-----", txt, re.S)
if m: print("".join(m.group(1).split()))
PY
                )"
                ok "已生成新 ECH 密钥 (${HY2_CONF_DIR}/ech.pem)，外层伪装域名: ${ech_pub}"
              else
                err "生成 ECH 密钥失败，已取消更改。"
                new_obfs_t=""
              fi
            elif [[ "$ec" == "2" ]]; then
              new_ech=""
            elif [[ "$ec" == "3" && -n "$ech_v" ]]; then
              new_ech="$ech_v"
            else
              new_ech=""
            fi
            ;;
          2|3)
            [[ "$oc" == "2" ]] && new_obfs_t="salamander" || new_obfs_t="gecko"
            local def_op
            def_op="$(gen_rand_pass)"
            read -r -p "请输入 ${new_obfs_t} 混淆密码 [回车使用随机 ${def_op}]: " new_obfs_p
            new_obfs_p="${new_obfs_p:-$def_op}"
            new_ech=""
            ;;
          *) new_obfs_t="" ;;
        esac
        if [[ -n "$new_obfs_t" ]]; then
          local upd_json
          upd_json="$(python3 - "$st_json" "$new_obfs_t" "$new_obfs_p" "$new_ech" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
s["obfs_type"] = sys.argv[2]
s["obfs_password"] = sys.argv[3]
s["ech"] = sys.argv[4]
print(json.dumps(s, ensure_ascii=False))
PY
          )"
          if hy2_apply_state_json "$upd_json"; then
            echo ""
            print_hy2_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      5)
        echo ""
        printf "${C_BOLD}【切换服务端拥塞保护模式】${C_RESET}\n"
        printf "  ${C_CYAN}1)${C_RESET} 服务端温和防 QoS 模式（ignoreClientBandwidth: true + BBR，忽略客户端高 Brutal 申报）[推荐]\n"
        printf "  ${C_CYAN}2)${C_RESET} 允许客户端自由协商 Brutal / BBR（ignoreClientBandwidth: false）\n"
        printf "  ${C_CYAN}0)${C_RESET} 取消返回\n"
        local bc new_icbw=""
        read -r -p "请选择 [0-2]: " bc
        [[ "$bc" == "1" ]] && new_icbw="true"
        [[ "$bc" == "2" ]] && new_icbw="false"
        if [[ -n "$new_icbw" ]]; then
          local upd_json
          upd_json="$(python3 - "$st_json" "$new_icbw" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
s["ignore_cbw"] = (sys.argv[2] == "true")
print(json.dumps(s, ensure_ascii=False))
PY
          )"
          if hy2_apply_state_json "$upd_json"; then
            ok "服务端拥塞保护模式已切换为 ignoreClientBandwidth=${new_icbw}（客户端链接无需更换）。"
          fi
        fi
        pause
        ;;
      6)
        echo ""
        printf "${C_BOLD}【修改 HTTP/3 伪装反代目标网址】${C_RESET}\n"
        printf "  ${C_DIM}当前反代地址: %s${C_RESET}\n" "$masq"
        local new_masq
        read -r -p "请输入新的伪装反代网址（如 https://www.bing.com/，输入 0 取消）: " new_masq
        new_masq="$(printf '%s' "$new_masq" | tr -d '[:space:]')"
        if [[ -n "$new_masq" && "$new_masq" != "0" ]]; then
          if [[ "$new_masq" != http://* && "$new_masq" != https://* ]]; then
            err "网址必须以 http:// 或 https:// 开头。"
          else
            local upd_json
            upd_json="$(python3 - "$st_json" "$new_masq" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
s["masq_url"] = sys.argv[2]
print(json.dumps(s, ensure_ascii=False))
PY
            )"
            hy2_apply_state_json "$upd_json" || true
          fi
        fi
        pause
        ;;
      7)
        systemctl restart hysteria-server.service
        sleep 1
        if systemctl is-active --quiet hysteria-server.service; then
          ok "Hysteria 2 已重启运行。"
        else
          err "Hysteria 2 启动异常，请检查日志。"
        fi
        echo ""
        print_hy2_client_info
        prompt_optional_clash
        pause
        ;;
      0) return 0 ;;
      *) warn "无效选项。"; sleep 1 ;;
    esac
  done
}

xray_apply_and_restart() {
  local bak="$1"
  chown xray:xray "$XRAY_CONF"
  chmod 600 "$XRAY_CONF"
  if ! "$XRAY_BIN" run -test -config "$XRAY_CONF" >/dev/null 2>&1; then
    err "Xray 配置校验失败，正在自动回滚原配置："
    "$XRAY_BIN" run -test -config "$XRAY_CONF" || true
    [[ -f "$bak" ]] && cp -a "$bak" "$XRAY_CONF" && chown xray:xray "$XRAY_CONF" && chmod 600 "$XRAY_CONF"
    return 1
  fi
  systemctl restart xray.service
  sleep 1
  if ! systemctl is-active --quiet xray.service; then
    err "Xray 启动失败，正在自动回滚原配置："
    journalctl -u xray.service -n 15 --no-pager
    if [[ -f "$bak" ]]; then
      cp -a "$bak" "$XRAY_CONF"
      chown xray:xray "$XRAY_CONF"
      chmod 600 "$XRAY_CONF"
      systemctl restart xray.service >/dev/null 2>&1 || true
      warn "已回滚并恢复旧的 Xray 配置。"
    fi
    return 1
  fi
  ok "Xray 配置校验通过并已重启生效！"
  return 0
}

xray_read_reality_json() {
  local primary_ip
  primary_ip="$(server_primary_ip)"
  python3 - "$XRAY_CONF" "$BUDS_NODES_FILE" "$primary_ip" <<'PY'
import json, os, sys
xconf, nfile, pip = sys.argv[1:4]
if not os.path.exists(xconf):
    sys.exit(1)
with open(xconf, "r", encoding="utf-8") as f:
    cfg = json.load(f)
ib = next((i for i in cfg.get("inbounds", []) if i.get("tag") == "vless-reality-in"), None)
if not ib:
    sys.exit(1)
nodes = {}
if os.path.exists(nfile):
    try:
        with open(nfile, "r", encoding="utf-8") as f:
            nodes = json.load(f).get("reality", {}) or {}
    except Exception:
        nodes = {}
rs = ib.get("streamSettings", {}).get("realitySettings", {})
clients = ib.get("settings", {}).get("clients", [])
uuid = clients[0].get("id", "") if clients else str(nodes.get("uuid") or "")
sni = (rs.get("serverNames") or [nodes.get("sni") or "www.oracle.com"])[0]
sid = (rs.get("shortIds") or [nodes.get("short_id") or ""])[0]
print(json.dumps({
    "server": str(nodes.get("server") or pip),
    "port": int(ib.get("port") or 443),
    "uuid": uuid,
    "sni": sni,
    "private_key": rs.get("privateKey", ""),
    "public_key": str(nodes.get("public_key") or ""),
    "short_id": sid,
    "fp": str(nodes.get("fp") or "chrome")
}, ensure_ascii=False))
PY
}

maintain_reality_menu() {
  if [[ ! -f "$XRAY_CONF" ]] || ! xray_read_reality_json >/dev/null 2>&1; then
    warn "未检测到已部署的 VLESS + Reality 节点，请先在主菜单选 2) 完成首次部署。"
    pause
    return 0
  fi

  while true; do
    local rjson
    rjson="$(xray_read_reality_json)" || return 0
    local srv port uuid sni priv pub sid fp
    read -r srv port uuid sni sid fp < <(python3 - "$rjson" <<'PY'
import json, sys
r = json.loads(sys.argv[1])
print(r["server"] or "-", r["port"], r["uuid"], r["sni"], r["short_id"], r["fp"])
PY
    )
    priv="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("private_key",""))' "$rjson")"
    pub="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("public_key",""))' "$rjson")"
    if [[ -z "$pub" && -n "$priv" && -x "$XRAY_BIN" ]]; then
      pub="$("$XRAY_BIN" x25519 -i "$priv" 2>/dev/null | awk -F': *' '/Public|Password/{print $2; exit}' || true)"
    fi

    clear 2>/dev/null || true
    title "VLESS + Reality (TCP) 手动维护与参数修改"
    printf "  运行状态 : %b  |  服务器 IP: ${C_GREEN}%s${C_RESET}\n" "$(status_badge xray.service)" "$srv"
    printf "  监听端口 : ${C_CYAN}TCP %s${C_RESET}\n" "$port"
    printf "  UUID     : ${C_YELLOW}%s${C_RESET}\n" "$uuid"
    printf "  伪装 SNI : ${C_GREEN}%s${C_RESET} (target: %s:443)\n" "$sni" "$sni"
    printf "  ShortId  : ${C_YELLOW}%s${C_RESET}  |  PublicKey: ${C_DIM}%s${C_RESET}\n" "$sid" "${pub:-未知}"
    hr
    printf "  ${C_CYAN}1)${C_RESET} 修改监听 TCP 端口（自动检测占用与放行防火墙）\n"
    printf "  ${C_CYAN}2)${C_RESET} 修改 UUID（手动输入或一键随机生成）\n"
    printf "  ${C_CYAN}3)${C_RESET} 更换 Reality 伪装目标站点（SNI，支持自动测速选优）\n"
    printf "  ${C_CYAN}4)${C_RESET} 重置 ShortId 或重新生成 X25519 密钥对（PrivateKey / PublicKey）\n"
    printf "  ${C_CYAN}5)${C_RESET} 重启 Xray 服务并查看最新分享链接 / 导出 Clash\n"
    printf "  ${C_CYAN}0)${C_RESET} 返回上一级\n"
    hr
    local rc
    read -r -p "请选择 [0-5]: " rc
    case "$rc" in
      1)
        echo ""
        printf "${C_BOLD}【修改 VLESS + Reality 监听 TCP 端口】${C_RESET}\n"
        printf "  ${C_DIM}当前端口: TCP %s | 推荐 443（最隐蔽），或 8443 / 2053 / 2083 / 4433 等。${C_RESET}\n" "$port"
        local new_p=""
        while true; do
          read -r -p "请输入新 TCP 端口（输入 0 取消）: " new_p
          [[ -z "$new_p" || "$new_p" == "0" ]] && { new_p=""; break; }
          if ! validate_port "$new_p"; then
            err "端口无效，请输入 1–65535 之间的数字。"
            continue
          fi
          [[ "$new_p" == "$port" ]] && { warn "新端口与当前端口相同。"; new_p=""; break; }
          if check_port_occupancy tcp "$new_p"; then
            read -r -p "TCP ${new_p} 已被占用，确认仍要切换？[y/N]: " c
            [[ "${c,,}" == "y" ]] && break
          else
            ok "TCP ${new_p} 当前空闲。"
            break
          fi
        done
        if [[ -n "$new_p" ]]; then
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_p" <<'PY'
import json, sys
p, np = sys.argv[1], int(sys.argv[2])
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") == "vless-reality-in":
        ib["port"] = np
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          open_firewall_ports "${new_p}/tcp"
          if xray_apply_and_restart "$bak"; then
            node_set "reality" "$(python3 - "$srv" "$new_p" "$uuid" "$sni" "$pub" "$sid" "$fp" <<'PY'
import json, sys
print(json.dumps({"server": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "sni": sys.argv[4], "public_key": sys.argv[5], "short_id": sys.argv[6], "fp": sys.argv[7]}))
PY
            )"
            close_firewall_rule_optional "${port}/tcp"
            echo ""
            print_reality_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      2)
        echo ""
        printf "${C_BOLD}【修改 VLESS + Reality UUID】${C_RESET}\n"
        printf "  ${C_DIM}当前 UUID: %s${C_RESET}\n" "$uuid"
        local def_u new_u
        def_u="$("$XRAY_BIN" uuid)"
        read -r -p "请输入新 UUID [回车使用随机 ${def_u}，输入 0 取消]: " new_u
        if [[ "$new_u" != "0" ]]; then
          new_u="${new_u:-$def_u}"
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_u" <<'PY'
import json, sys
p, nu = sys.argv[1], sys.argv[2]
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") == "vless-reality-in":
        ib["settings"]["clients"] = [{"id": nu, "flow": "xtls-rprx-vision"}]
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          if xray_apply_and_restart "$bak"; then
            node_set "reality" "$(python3 - "$srv" "$port" "$new_u" "$sni" "$pub" "$sid" "$fp" <<'PY'
import json, sys
print(json.dumps({"server": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "sni": sys.argv[4], "public_key": sys.argv[5], "short_id": sys.argv[6], "fp": sys.argv[7]}))
PY
            )"
            echo ""
            print_reality_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      3)
        echo ""
        printf "${C_BOLD}【更换 Reality 伪装目标站点（SNI）】${C_RESET}\n"
        printf "  ${C_DIM}当前 SNI: %s${C_RESET}\n" "$sni"
        printf "  ${C_CYAN}1)${C_RESET} www.oracle.com\n"
        printf "  ${C_CYAN}2)${C_RESET} www.cisco.com\n"
        printf "  ${C_CYAN}3)${C_RESET} www.dell.com\n"
        printf "  ${C_CYAN}4)${C_RESET} addons.mozilla.org\n"
        printf "  ${C_CYAN}5)${C_RESET} www.redhat.com\n"
        printf "  ${C_CYAN}6)${C_RESET} 自动实测上述 5 个站点延迟并选最快\n"
        printf "  ${C_CYAN}7)${C_RESET} 手动输入自定义目标域名\n"
        printf "  ${C_CYAN}0)${C_RESET} 取消返回\n"
        local sc new_sni=""
        read -r -p "请选择 [0-7]: " sc
        case "$sc" in
          1) new_sni="www.oracle.com" ;;
          2) new_sni="www.cisco.com" ;;
          3) new_sni="www.dell.com" ;;
          4) new_sni="addons.mozilla.org" ;;
          5) new_sni="www.redhat.com" ;;
          6)
            local best_h="www.oracle.com" best_r="999"
            for h in www.oracle.com www.cisco.com www.dell.com addons.mozilla.org www.redhat.com; do
              local rtt
              rtt="$(curl -o /dev/null -s -w "%{time_connect}" --connect-timeout 3 "https://${h}" 2>/dev/null || echo "999")"
              probe_reality_target "$h"
              if python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) < float(sys.argv[2]) else 1)" "$rtt" "$best_r" 2>/dev/null; then
                best_r="$rtt"; best_h="$h"
              fi
            done
            new_sni="$best_h"
            ok "自动选定最快目标站: ${new_sni} (${best_r}s)"
            ;;
          7)
            read -r -p "请输入自定义目标域名（不带 https://）: " new_sni
            new_sni="$(printf '%s' "$new_sni" | tr -d '[:space:]')"
            [[ -n "$new_sni" ]] && probe_reality_target "$new_sni"
            ;;
        esac
        if [[ -n "$new_sni" ]]; then
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_sni" <<'PY'
import json, sys
p, ns = sys.argv[1], sys.argv[2]
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") == "vless-reality-in":
        rs = ib["streamSettings"]["realitySettings"]
        rs["target"] = f"{ns}:443"
        rs["serverNames"] = [ns]
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          if xray_apply_and_restart "$bak"; then
            node_set "reality" "$(python3 - "$srv" "$port" "$uuid" "$new_sni" "$pub" "$sid" "$fp" <<'PY'
import json, sys
print(json.dumps({"server": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "sni": sys.argv[4], "public_key": sys.argv[5], "short_id": sys.argv[6], "fp": sys.argv[7]}))
PY
            )"
            echo ""
            print_reality_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      4)
        echo ""
        printf "${C_BOLD}【重置 ShortId / 重新生成 X25519 密钥对】${C_RESET}\n"
        printf "  ${C_CYAN}1)${C_RESET} 仅修改 / 随机重置 ShortId（保持原有密钥对不变）\n"
        printf "  ${C_CYAN}2)${C_RESET} 重新生成全新 X25519 密钥对（PrivateKey + PublicKey）并同步重置 ShortId\n"
        printf "  ${C_CYAN}0)${C_RESET} 取消返回\n"
        local kc new_priv="$priv" new_pub="$pub" new_sid=""
        read -r -p "请选择 [0-2]: " kc
        if [[ "$kc" == "1" ]]; then
          local def_s
          def_s="$(openssl rand -hex 8)"
          read -r -p "请输入新 ShortId（1–16位十六进制）[回车使用随机 ${def_s}]: " new_sid
          new_sid="${new_sid:-$def_s}"
        elif [[ "$kc" == "2" ]]; then
          local xo
          xo="$("$XRAY_BIN" x25519)"
          new_priv="$(printf '%s\n' "$xo" | awk -F': *' '/Private/{print $2; exit}')"
          new_pub="$(printf '%s\n' "$xo" | awk -F': *' '/Public|Password/{print $2; exit}')"
          new_sid="$(openssl rand -hex 8)"
          ok "已生成全新 X25519 密钥对与 ShortId (${new_sid})。"
        fi
        if [[ -n "$new_sid" ]]; then
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_priv" "$new_sid" <<'PY'
import json, sys
p, pk, sid = sys.argv[1], sys.argv[2], sys.argv[3]
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") == "vless-reality-in":
        rs = ib["streamSettings"]["realitySettings"]
        rs["privateKey"] = pk
        rs["shortIds"] = [sid]
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          if xray_apply_and_restart "$bak"; then
            node_set "reality" "$(python3 - "$srv" "$port" "$uuid" "$sni" "$new_pub" "$new_sid" "$fp" <<'PY'
import json, sys
print(json.dumps({"server": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "sni": sys.argv[4], "public_key": sys.argv[5], "short_id": sys.argv[6], "fp": sys.argv[7]}))
PY
            )"
            echo ""
            print_reality_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      5)
        systemctl restart xray.service
        sleep 1
        systemctl is-active --quiet xray.service && ok "Xray 服务已重启运行。" || err "Xray 启动异常，请检查日志。"
        echo ""
        print_reality_client_info
        prompt_optional_clash
        pause
        ;;
      0) return 0 ;;
      *) warn "无效选项。"; sleep 1 ;;
    esac
  done
}

xray_read_cf_json() {
  python3 - "$XRAY_CONF" "$BUDS_NODES_FILE" <<'PY'
import json, os, sys
xconf, nfile = sys.argv[1:3]
if not os.path.exists(xconf):
    sys.exit(1)
with open(xconf, "r", encoding="utf-8") as f:
    cfg = json.load(f)
ib = next((i for i in cfg.get("inbounds", []) if i.get("tag") in ("vless-cf-in", "vless-cf-ws-in")), None)
if not ib:
    sys.exit(1)
nodes = {}
if os.path.exists(nfile):
    try:
        with open(nfile, "r", encoding="utf-8") as f:
            nodes = json.load(f).get("cf_cdn", {}) or {}
    except Exception:
        nodes = {}
ss = ib.get("streamSettings", {})
tr = ss.get("network", str(nodes.get("transport") or "ws"))
if tr == "xhttp":
    sub = ss.get("xhttpSettings", {})
else:
    sub = ss.get("wsSettings", {})
clients = ib.get("settings", {}).get("clients", [])
uuid = clients[0].get("id", "") if clients else str(nodes.get("uuid") or "")
print(json.dumps({
    "domain": str(sub.get("host") or nodes.get("domain") or ""),
    "port": int(ib.get("port") or 8443),
    "uuid": uuid,
    "transport": tr,
    "path": str(sub.get("path") or nodes.get("path") or "/ws"),
    "fp": str(nodes.get("fp") or "chrome")
}, ensure_ascii=False))
PY
}

maintain_cf_menu() {
  if [[ ! -f "$XRAY_CONF" ]] || ! xray_read_cf_json >/dev/null 2>&1; then
    warn "未检测到已部署的 VLESS + Cloudflare CDN 节点，请先在主菜单选 3) 完成首次部署。"
    pause
    return 0
  fi

  while true; do
    local cjson
    cjson="$(xray_read_cf_json)" || return 0
    local dom port uuid tr path fp
    read -r dom port uuid tr path fp < <(python3 - "$cjson" <<'PY'
import json, sys
c = json.loads(sys.argv[1])
print(c["domain"] or "-", c["port"], c["uuid"], c["transport"], c["path"], c["fp"])
PY
    )

    clear 2>/dev/null || true
    title "VLESS + Cloudflare CDN 手动维护与参数修改"
    printf "  运行状态 : %b  |  绑定域名: ${C_GREEN}%s${C_RESET}\n" "$(status_badge xray.service)" "$dom"
    printf "  监听端口 : ${C_CYAN}TCP %s${C_RESET}（CF 支持 HTTPS 端口: 443 / 2053 / 2083 / 2087 / 2096 / 8443）\n" "$port"
    printf "  传输协议 : ${C_GREEN}%s${C_RESET}  |  传输路径: ${C_YELLOW}%s${C_RESET}\n" "${tr^^}" "$path"
    printf "  UUID     : ${C_YELLOW}%s${C_RESET}\n" "$uuid"
    hr
    printf "  ${C_CYAN}1)${C_RESET} 修改监听 TCP 端口（自动校验 CF 合法 HTTPS 端口与防火墙）\n"
    printf "  ${C_CYAN}2)${C_RESET} 修改 UUID（手动输入或一键随机生成）\n"
    printf "  ${C_CYAN}3)${C_RESET} 修改传输路径 Path（如 /ws-xxxx）\n"
    printf "  ${C_CYAN}4)${C_RESET} 切换传输协议（WebSocket ↔ XHTTP）\n"
    printf "  ${C_CYAN}5)${C_RESET} 重启 Xray 服务并查看最新分享链接 / 导出 Clash\n"
    printf "  ${C_CYAN}0)${C_RESET} 返回上一级\n"
    hr
    local cc
    read -r -p "请选择 [0-5]: " cc
    case "$cc" in
      1)
        echo ""
        printf "${C_BOLD}【修改 Cloudflare CDN 监听 TCP 端口】${C_RESET}\n"
        printf "  ${C_DIM}当前端口: %s | CF 免费版橙云仅支持: 443 / 2053 / 2083 / 2087 / 2096 / 8443${C_RESET}\n" "$port"
        local new_p=""
        while true; do
          read -r -p "请输入新端口（输入 0 取消）: " new_p
          [[ -z "$new_p" || "$new_p" == "0" ]] && { new_p=""; break; }
          [[ "$new_p" == "$port" ]] && { warn "新端口与当前端口相同。"; new_p=""; break; }
          case "$new_p" in
            443|2053|2083|2087|2096|8443)
              if check_port_occupancy tcp "$new_p"; then
                read -r -p "TCP ${new_p} 已被占用，确认仍要切换？[y/N]: " c
                [[ "${c,,}" == "y" ]] && break
              else
                ok "TCP ${new_p} 当前空闲。"
                break
              fi
              ;;
            *) err "端口 ${new_p} 不在 CF 支持列表中（443 / 2053 / 2083 / 2087 / 2096 / 8443）。" ;;
          esac
        done
        if [[ -n "$new_p" ]]; then
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_p" <<'PY'
import json, sys
p, np = sys.argv[1], int(sys.argv[2])
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") in ("vless-cf-in", "vless-cf-ws-in"):
        ib["port"] = np
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          open_firewall_ports "${new_p}/tcp"
          if xray_apply_and_restart "$bak"; then
            node_set "cf_cdn" "$(python3 - "$dom" "$new_p" "$uuid" "$tr" "$path" "$fp" <<'PY'
import json, sys
print(json.dumps({"domain": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "transport": sys.argv[4], "path": sys.argv[5], "fp": sys.argv[6]}))
PY
            )"
            close_firewall_rule_optional "${port}/tcp"
            echo ""
            print_cf_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      2)
        echo ""
        printf "${C_BOLD}【修改 Cloudflare CDN UUID】${C_RESET}\n"
        printf "  ${C_DIM}当前 UUID: %s${C_RESET}\n" "$uuid"
        local def_u new_u
        def_u="$("$XRAY_BIN" uuid)"
        read -r -p "请输入新 UUID [回车使用随机 ${def_u}，输入 0 取消]: " new_u
        if [[ "$new_u" != "0" ]]; then
          new_u="${new_u:-$def_u}"
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_u" <<'PY'
import json, sys
p, nu = sys.argv[1], sys.argv[2]
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") in ("vless-cf-in", "vless-cf-ws-in"):
        ib["settings"]["clients"] = [{"id": nu}]
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          if xray_apply_and_restart "$bak"; then
            node_set "cf_cdn" "$(python3 - "$dom" "$port" "$new_u" "$tr" "$path" "$fp" <<'PY'
import json, sys
print(json.dumps({"domain": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "transport": sys.argv[4], "path": sys.argv[5], "fp": sys.argv[6]}))
PY
            )"
            echo ""
            print_cf_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      3)
        echo ""
        printf "${C_BOLD}【修改传输路径 Path】${C_RESET}\n"
        printf "  ${C_DIM}当前路径: %s${C_RESET}\n" "$path"
        local def_path new_path
        def_path="/${tr}-$(openssl rand -hex 6)"
        read -r -p "请输入新路径 [回车使用随机 ${def_path}，输入 0 取消]: " new_path
        if [[ "$new_path" != "0" ]]; then
          new_path="${new_path:-$def_path}"
          [[ "$new_path" != /* ]] && new_path="/${new_path}"
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_path" <<'PY'
import json, sys
p, np = sys.argv[1], sys.argv[2]
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") in ("vless-cf-in", "vless-cf-ws-in"):
        ss = ib["streamSettings"]
        if ss.get("network") == "xhttp":
            ss.setdefault("xhttpSettings", {})["path"] = np
        else:
            ss.setdefault("wsSettings", {})["path"] = np
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          if xray_apply_and_restart "$bak"; then
            node_set "cf_cdn" "$(python3 - "$dom" "$port" "$uuid" "$tr" "$new_path" "$fp" <<'PY'
import json, sys
print(json.dumps({"domain": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "transport": sys.argv[4], "path": sys.argv[5], "fp": sys.argv[6]}))
PY
            )"
            echo ""
            print_cf_client_info
            prompt_optional_clash
          fi
        fi
        pause
        ;;
      4)
        echo ""
        printf "${C_BOLD}【切换 Cloudflare CDN 传输协议】${C_RESET}\n"
        printf "  ${C_DIM}当前协议: %s${C_RESET}\n" "${tr^^}"
        printf "  ${C_CYAN}1)${C_RESET} WebSocket (WS)  — Clash Verge / v2rayN / Shadowrocket 通用兼容 [推荐]\n"
        printf "  ${C_CYAN}2)${C_RESET} XHTTP           — Xray 新一代传输（v2rayN/Xray 最新版推荐）\n"
        printf "  ${C_CYAN}0)${C_RESET} 取消返回\n"
        local tc new_tr=""
        read -r -p "请选择 [0-2]: " tc
        [[ "$tc" == "1" ]] && new_tr="ws"
        [[ "$tc" == "2" ]] && new_tr="xhttp"
        if [[ -n "$new_tr" && "$new_tr" != "$tr" ]]; then
          local bak="${XRAY_CONF}.bak.$(date +%Y%m%d%H%M%S)"
          cp -a "$XRAY_CONF" "$bak"
          python3 - "$XRAY_CONF" "$new_tr" "$path" "$dom" <<'PY'
import json, sys
p, ntr, upath, dom = sys.argv[1:5]
cfg = json.load(open(p, "r", encoding="utf-8"))
for ib in cfg.get("inbounds", []):
    if ib.get("tag") in ("vless-cf-in", "vless-cf-ws-in"):
        ss = ib["streamSettings"]
        ss["network"] = ntr
        ss.pop("wsSettings", None)
        ss.pop("xhttpSettings", None)
        if ntr == "xhttp":
            ss.setdefault("tlsSettings", {})["alpn"] = ["h2", "http/1.1"]
            ss["xhttpSettings"] = {"path": upath, "host": dom, "mode": "auto"}
        else:
            ss.setdefault("tlsSettings", {})["alpn"] = ["http/1.1"]
            ss["wsSettings"] = {"path": upath, "host": dom}
json.dump(cfg, open(p, "w", encoding="utf-8"), indent=2)
PY
          if xray_apply_and_restart "$bak"; then
            node_set "cf_cdn" "$(python3 - "$dom" "$port" "$uuid" "$new_tr" "$path" "$fp" <<'PY'
import json, sys
print(json.dumps({"domain": sys.argv[1], "port": int(sys.argv[2]), "uuid": sys.argv[3], "transport": sys.argv[4], "path": sys.argv[5], "fp": sys.argv[6]}))
PY
            )"
            echo ""
            print_cf_client_info
            prompt_optional_clash
          fi
        elif [[ "$new_tr" == "$tr" ]]; then
          warn "当前已是 ${tr^^}，无需切换。"
        fi
        pause
        ;;
      5)
        systemctl restart xray.service
        sleep 1
        systemctl is-active --quiet xray.service && ok "Xray 服务已重启运行。" || err "Xray 启动异常，请检查日志。"
        echo ""
        print_cf_client_info
        prompt_optional_clash
        pause
        ;;
      0) return 0 ;;
      *) warn "无效选项。"; sleep 1 ;;
    esac
  done
}

maintain_nodes_menu() {
  ensure_dependencies
  while true; do
    local hy2_tag="${C_DIM}[尚未部署]${C_RESET}"
    local r_tag="${C_DIM}[尚未部署]${C_RESET}"
    local cf_tag="${C_DIM}[尚未部署]${C_RESET}"

    if [[ -f "$HY2_CONF" ]]; then
      local hj hp hh
      hj="$(hy2_read_live_json)"
      read -r hp hh < <(python3 -c 'import json,sys; s=json.loads(sys.argv[1]); print(s.get("port","-"), s.get("hop_range") or "无跳跃")' "$hj")
      hy2_tag="${C_GREEN}[UDP:${hp} | 跳跃:${hh}]${C_RESET}"
    fi
    if xray_read_reality_json >/dev/null 2>&1; then
      local rj rp rsni
      rj="$(xray_read_reality_json)"
      read -r rp rsni < <(python3 -c 'import json,sys; s=json.loads(sys.argv[1]); print(s.get("port","-"), s.get("sni","-"))' "$rj")
      r_tag="${C_GREEN}[TCP:${rp} | ${rsni}]${C_RESET}"
    fi
    if xray_read_cf_json >/dev/null 2>&1; then
      local cj cp ctr cdom
      cj="$(xray_read_cf_json)"
      read -r cp ctr cdom < <(python3 -c 'import json,sys; s=json.loads(sys.argv[1]); print(s.get("port","-"), s.get("transport","ws").upper(), s.get("domain","-"))' "$cj")
      cf_tag="${C_GREEN}[TCP:${cp} | ${ctr} | ${cdom}]${C_RESET}"
    fi

    clear 2>/dev/null || true
    title "节点手动维护与参数修改（原地修改，无需推倒重装）"
    printf "  ${C_DIM}说明：可单独修改已部署节点的端口、端口跳跃、密码、UUID、伪装/ECH、防 QoS 等。\n"
    printf "       每次修改均带自动配置校验、失败回滚保护、防火墙引导与最新分享链接输出。${C_RESET}\n"
    hr
    printf "  ${C_CYAN}1)${C_RESET} 维护 Hysteria 2 节点         %b\n" "$hy2_tag"
    printf "  ${C_CYAN}2)${C_RESET} 维护 VLESS + Reality 节点    %b\n" "$r_tag"
    printf "  ${C_CYAN}3)${C_RESET} 维护 VLESS + CF CDN 节点     %b\n" "$cf_tag"
    printf "  ${C_CYAN}4)${C_RESET} 重新同步并导出 Clash Verge (Mihomo) 订阅配置\n"
    printf "  ${C_CYAN}0)${C_RESET} 返回主菜单\n"
    hr
    local choice
    read -r -p "请选择 [0-4]: " choice
    case "$choice" in
      1) maintain_hysteria2_menu ;;
      2) maintain_reality_menu ;;
      3) maintain_cf_menu ;;
      4) generate_clash_verge_yaml 1 ;;
      0) return 0 ;;
      *) warn "无效选项，请输入 0–4。"; sleep 1 ;;
    esac
  done
}

# ------------------------------ Client Info Printers --------------------------
print_hy2_client_info() {
  local server port hop pw obfs_type obfs sni insecure ech
  server="$(node_get hy2 server)"
  [[ -z "$server" ]] && return 0
  port="$(node_get hy2 port)"
  hop="$(node_get hy2 hop_range)"
  pw="$(node_get hy2 password)"
  obfs_type="$(node_get hy2 obfs_type)"
  obfs="$(node_get hy2 obfs_password)"
  sni="$(node_get hy2 sni)"
  insecure="$(node_get hy2 insecure)"
  ech="$(node_get hy2 ech)"

  # Backward compatibility with older nodes.json lacking obfs_type
  if [[ -z "$obfs_type" ]]; then
    if [[ -n "$obfs" ]]; then obfs_type="salamander"; else obfs_type="none"; fi
  fi

  local link_port="$port"
  [[ -n "$hop" ]] && link_port="${hop%%-*}"
  local host_fmt="$server"
  [[ "$server" == *:* ]] && host_fmt="[${server}]"

  local qs="sni=$(urlencode "$sni")"
  [[ -n "$hop" ]] && qs="${qs}&mport=${hop}"
  if [[ "$obfs_type" == "salamander" && -n "$obfs" ]]; then
    qs="${qs}&obfs=salamander&obfs-password=$(urlencode "$obfs")"
  elif [[ "$obfs_type" == "gecko" && -n "$obfs" ]]; then
    qs="${qs}&obfs=gecko&obfs-password=$(urlencode "$obfs")"
  fi
  [[ -n "$ech" ]] && qs="${qs}&ech=$(urlencode "$ech")"
  [[ "$insecure" == "True" || "$insecure" == "true" ]] && qs="${qs}&insecure=1"

  local uri="hysteria2://$(urlencode "$pw")@${host_fmt}:${link_port}/?${qs}#Buds-HY2"

  title "Hysteria 2 客户端配置（v2rayN / 官方核心 / 手机端通用）"
  printf "  服务器地址 : ${C_GREEN}%s${C_RESET}\n" "$server"
  printf "  连接端口   : ${C_GREEN}%s${C_RESET}%s\n" "$link_port" "${hop:+ (端口跳跃: ${hop})}"
  printf "  SNI        : ${C_GREEN}%s${C_RESET}\n" "$sni"
  printf "  认证密码   : ${C_YELLOW}%s${C_RESET}\n" "$pw"
  if [[ "$obfs_type" == "none" ]]; then
    printf "  伪装模式   : ${C_GREEN}纯 HTTP/3 伪装（无混淆，推荐在 v2rayN 切官方 hysteria2 核心启用 Chrome 指纹模仿）${C_RESET}\n"
  else
    printf "  混淆模式   : %s | 混淆密码: ${C_YELLOW}%s${C_RESET}\n" "$obfs_type" "$obfs"
  fi
  [[ -n "$ech" ]] && printf "  ECH 配置   : ${C_GREEN}已启用${C_RESET}（已自动带入分享链接 &ech=...）\n"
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

  local host_fmt="$server"
  [[ "$server" == *:* ]] && host_fmt="[${server}]"
  local uri="vless://${uuid}@${host_fmt}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=${fp}&pbk=${pbk}&sid=${sid}&type=tcp#Buds-Reality-TCP"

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

  title "Cloudflare 国内优选 IP 测速与避坑实战指南"
  cat <<EOF
【原理与运营商适配提醒】
  你家电脑 --(CF优选IP)--> Cloudflare 边缘 --(CF回源)--> 你的 VPS --> 目标网站
  • 落地出口依然是你自己 VPS 的 IP，不会因为用优选 IP 额外触发 Gemini/ChatGPT/YouTube 风控。
  • 实测经验：移动 / 联通宽带套 CF 优选 IP 提速非常明显；中国电信晚高峰对 CF 免费段容易绕欧洲
    (AMS/FRA)，如果电信实测提速有限，推荐改用方案 2 (VLESS + Reality) + 选项 9 (官方 TCP Brutal v2)！

【第 1 步：在本地电脑下载官方开源测速工具 CloudflareST (cfst)】
  项目地址：https://github.com/XIU2/CloudflareSpeedTest/releases

  • Windows PowerShell 一键下载解压：
    mkdir C:\CFST -Force; cd C:\CFST
    curl.exe -L -o cfst.zip https://github.com/XIU2/CloudflareSpeedTest/releases/latest/download/cfst_windows_amd64.zip
    Expand-Archive -Path cfst.zip -DestinationPath . -Force

  • Linux / macOS 下载示例（amd64）：
    mkdir -p ~/cfst && cd ~/cfst
    curl -fSL -o cfst.tar.gz https://github.com/XIU2/CloudflareSpeedTest/releases/latest/download/cfst_linux_amd64.tar.gz
    tar -xzf cfst.tar.gz

【第 2 步：三大必看避坑点（防止卡 0/5 或测出 IP 全变 -1！）】
  1) 解压后有 3 个程序，别点错：
     • cfst.exe        — 纯测速主程序【用这个！】只测速写 result.csv，不改系统文件。
     • cfst_hosts.bat  — 自动改 Windows hosts 的脚本（首次会让把 hosts 统一改成占位 IP 如 1.1.1.1；
                         Clash Fake-IP 通常不走 hosts，代理节点别点它）。
     • cfst_3proxy.bat — 给 3proxy 本地转发工具用的脚本，v2rayN / Clash Verge 无需使用。

  2) 必须加 -url 替换已 403 失效的默认测速源：
     cfst 内置的 cf.xiu2.xyz 目前返回 HTTP 403，不加 -url 下载速度会永远卡在 0/5！
     请指定 Cloudflare 官方测速流：-url "https://speed.cloudflare.com/__down?bytes=50000000"

  3) 必须过滤会报 403 (error code: 1034) 的 CF 企业段：
     默认 ip.txt 里的 104.16.x.x / 172.64.x.x / 198.41.x.x 等企业段测速最快，但对免费版域名会直接
     返回 403 导致客户端变 -1！请先备份 ip.txt，将其内容替换为以下免费版可用段：
       104.17.0.0/16
       104.18.0.0/16
       104.21.0.0/16
       104.24.0.0/14
       162.159.0.0/16
       172.67.0.0/16
       188.114.96.0/22

【第 3 步：针对端口 (${port}) 实测优选 IP（务必先关闭本地代理！）】
  • Windows PowerShell（在文件夹空白处 Shift+右键 -> 在终端打开）：
    .\cfst.exe -tp ${port} -url "https://speed.cloudflare.com/__down?bytes=50000000" -tl 180 -sl 3 -dn 5

  • Linux / macOS：
    ./cfst -tp ${port} -url "https://speed.cloudflare.com/__down?bytes=50000000" -tl 180 -sl 3 -dn 5

  参数说明：-tp ${port} 对齐节点端口 | -tl 180 筛掉绕欧洲 200ms+ 节点 | -sl 3 下载下限 3MB/s | -dn 5 找 5 个即停

【第 4 步：把优选 IP 填进客户端（只改地址，绝不改 SNI 和 Host！）】
  • v2rayN：把「地址 (Address)」改为 result.csv 第 1 名 IP；保持 Host=${domain}、SNI=${domain}、端口=${port}
  • Clash Verge：把 server: ${domain} 改为 server: <优选IP>；保持 servername 与 ws-opts.headers.Host 不变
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

  local clash_ipv6="false"
  [[ "$IP_STACK_MODE" == "ipv6" ]] && clash_ipv6="true"

  python3 - "$BUDS_NODES_FILE" "$BUDS_CLASH_FILE" "$SERVER_IPV4" "$SERVER_IPV6" "$clash_ipv6" <<'PY'
import json, os, sys

nodes_file, out_file, vps_v4, vps_v6, clash_ipv6 = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
with open(nodes_file, "r", encoding="utf-8") as f:
    nodes = json.load(f)

proxies_yaml = []
proxy_names = []
direct_domains = []
warnings = []

# 1. VLESS + Reality TCP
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

# 2. Hysteria 2
if "hy2" in nodes:
    h = nodes["hy2"]
    obfs_type = h.get("obfs_type", "salamander" if h.get("obfs_password") else "none")
    if obfs_type == "gecko":
        warnings.append("检测到 Hysteria 2 使用了实验性 Gecko 混淆：Clash Verge (Mihomo) 暂不支持 Gecko，建议用官方原版 hysteria 核心连接该节点。")
    else:
        name = "Buds-HY2"
        proxy_names.append(name)
        srv = h["server"]
        if not all(ch.isdigit() or ch in ".:" for ch in srv):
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
        if obfs_type == "salamander" and h.get("obfs_password"):
            lines.append("    obfs: salamander")
            lines.append(f'    obfs-password: "{h["obfs_password"]}"')
        lines.append(f"    sni: {h['sni']}")
        lines.append(f"    skip-cert-verify: {'true' if h.get('insecure') else 'false'}")
        proxies_yaml.append("\n".join(lines))

# 3. CF CDN node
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

for w in warnings:
    print(f"[WARN] {w}", file=sys.stderr)

if not proxy_names:
    print("[ERR] 没有可转换为 Clash Verge 的兼容节点。", file=sys.stderr)
    sys.exit(1)

group_items = "\n".join(f"      - {n}" for n in proxy_names)
direct_rules = []
for d in sorted(set(direct_domains)):
    direct_rules.append(f"  - DOMAIN,{d},DIRECT")
if vps_v4:
    direct_rules.append(f"  - IP-CIDR,{vps_v4}/32,DIRECT,no-resolve")
if vps_v6:
    direct_rules.append(f"  - IP-CIDR6,{vps_v6}/128,DIRECT,no-resolve")

yaml_text = f"""mixed-port: 7897
allow-lan: false
mode: rule
log-level: info
ipv6: {clash_ipv6}
unified-delay: true
tcp-concurrent: true

dns:
  enable: true
  ipv6: {clash_ipv6}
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
    printf "     ${C_CYAN}scp -P %s root@%s:%s ./buds-clash.yaml${C_RESET}\n" "$SSH_PORT" "$(server_primary_ip)" "$BUDS_CLASH_FILE"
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
    if d["hy2"].get("tls_mode") == "acme":
        print("80/tcp")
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

# ------------------------------ Self Update Checker ---------------------------
semver_gt() {
  # Returns 0 if $1 > $2 (e.g. 1.2.1 > 1.2.0)
  python3 - "$1" "$2" <<'PY'
import re, sys
def parse(v):
    nums = [int(x) for x in re.findall(r'\d+', v)]
    return tuple(nums + [0] * (3 - len(nums)))
sys.exit(0 if parse(sys.argv[1]) > parse(sys.argv[2]) else 1)
PY
}

fetch_remote_buds_to() {
  local out_file="$1" max_t="${2:-15}"
  # Prefer GitHub Contents API raw (zero CDN cache delay), fallback to raw.githubusercontent.com
  curl -fsSL --connect-timeout 3 --max-time "$max_t" \
    -H "Accept: application/vnd.github.raw+json" \
    "$BUDS_API_RAW_URL" -o "$out_file" 2>/dev/null && return 0
  curl -fsSL --connect-timeout 3 --max-time "$max_t" \
    "$BUDS_RAW_URL" -o "$out_file" 2>/dev/null && return 0
  return 1
}

check_buds_update() {
  # Fast non-blocking check (<=3s timeout) with zero-delay API primary + raw fallback
  local tmp line ver
  tmp="$(mktemp)"
  if ! fetch_remote_buds_to "$tmp" 3; then
    rm -f "$tmp"
    BUDS_REMOTE_VER=""
    BUDS_UPDATE_STATUS="offline"
    return 1
  fi
  line="$(grep -m1 '^BUDS_VERSION=' "$tmp" || true)"
  rm -f "$tmp"
  ver="$(printf '%s' "$line" | sed -E 's/^BUDS_VERSION="?([^"]+)"?/\1/' | tr -d '[:space:]')"
  if [[ -z "$ver" ]]; then
    BUDS_REMOTE_VER=""
    BUDS_UPDATE_STATUS="offline"
    return 1
  fi
  BUDS_REMOTE_VER="$ver"
  if semver_gt "$ver" "$BUDS_VERSION"; then
    BUDS_UPDATE_STATUS="available"
  else
    BUDS_UPDATE_STATUS="latest"
  fi
  return 0
}

update_buds_self() {
  local interactive="${1:-1}"
  if [[ "$interactive" == "1" ]]; then
    title "检测并更新 buds 脚本（GitHub: ${BUDS_REPO}）"
    info "正在向 GitHub 检测最新版本..."
  fi
  check_buds_update || true

  if [[ "$BUDS_UPDATE_STATUS" == "offline" ]]; then
    err "连接 GitHub 失败，请检查 VPS 网络后重试。"
    [[ "$interactive" == "1" ]] && pause
    return 1
  fi

  local commit_msg=""
  commit_msg="$(curl -fsSL --connect-timeout 2 --max-time 3 "https://api.github.com/repos/${BUDS_REPO}/commits/main" 2>/dev/null \
    | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("sha","")[:7] + " - " + d.get("commit",{}).get("message","").splitlines()[0])' 2>/dev/null || true)"

  printf "  当前版本 : ${C_CYAN}v%s${C_RESET}\n" "$BUDS_VERSION"
  printf "  远端版本 : ${C_GREEN}v%s${C_RESET}%s\n" "$BUDS_REMOTE_VER" "${commit_msg:+ (${commit_msg})}"

  if [[ "$BUDS_UPDATE_STATUS" == "latest" && "$interactive" == "1" ]]; then
    ok "当前已是最新版本！"
    read -r -p "是否仍要强制从 GitHub 重新拉取覆盖最新 main？[y/N]: " f_ans
    [[ "${f_ans,,}" != "y" ]] && { pause; return 0; }
  elif [[ "$interactive" == "1" ]]; then
    printf "  ${C_YELLOW}发现新版本 v%s！${C_RESET}\n" "$BUDS_REMOTE_VER"
    read -r -p "立即下载更新并热重启 buds？[Y/n]: " u_ans
    [[ "${u_ans,,}" == "n" ]] && return 0
  fi

  info "正在从 GitHub 下载 buds.sh 并进行 bash -n 语法校验..."
  if fetch_remote_buds_to "${BUDS_BIN}.tmp" 20 && bash -n "${BUDS_BIN}.tmp"; then
    mv -f "${BUDS_BIN}.tmp" "$BUDS_BIN"
    chmod 755 "$BUDS_BIN"
    ok "buds 已更新至 v${BUDS_REMOTE_VER}！"
    if [[ "$interactive" == "1" ]]; then
      info "正在自动热重启进入新版 buds 面板..."
      sleep 1
      exec "$BUDS_BIN"
    fi
    return 0
  else
    rm -f "${BUDS_BIN}.tmp"
    err "下载或语法校验失败，已保留原脚本未改动。"
    [[ "$interactive" == "1" ]] && pause
    return 1
  fi
}

upgrade_official_cores() {
  title "升级官方内核与 buds 脚本"
  printf "  ${C_CYAN}1)${C_RESET} 检测并一键更新 buds 脚本自身（从 GitHub 热重启）\n"
  printf "  ${C_CYAN}2)${C_RESET} 升级官方 Hysteria 2\n"
  printf "  ${C_CYAN}3)${C_RESET} 升级官方 Xray-core（带 SHA-256 校验）\n"
  printf "  ${C_CYAN}4)${C_RESET} 升级官方 TCP Brutal v2 内核模块\n"
  printf "  ${C_CYAN}5)${C_RESET} 全部升级（内核 + buds 脚本）\n"
  printf "  ${C_CYAN}0)${C_RESET} 返回\n"
  read -r -p "请选择: " uc
  case "$uc" in
    1) update_buds_self 1 ;;
    2)
      install_official_hysteria_bin && systemctl restart hysteria-server.service 2>/dev/null || true
      pause
      ;;
    3)
      install_official_xray_bin 1 && systemctl restart xray.service 2>/dev/null || true
      pause
      ;;
    4)
      install_official_tcp_brutal && apply_saved_brutal_rules
      pause
      ;;
    5)
      install_official_hysteria_bin && systemctl restart hysteria-server.service 2>/dev/null || true
      install_official_xray_bin 1 && systemctl restart xray.service 2>/dev/null || true
      if brutal_is_loaded; then
        bash <(curl -fsSL "$TCP_BRUTAL_URL") --force || true
        apply_saved_brutal_rules
      fi
      update_buds_self 0 && { info "正在热重启进入新版 buds..."; sleep 1; exec "$BUDS_BIN"; }
      pause
      ;;
    *) return 0 ;;
  esac
}

uninstall_menu() {
  title "卸载与清理"
  printf "  ${C_CYAN}1)${C_RESET} 仅卸载 Hysteria 2（及端口跳跃规则）\n"
  printf "  ${C_CYAN}2)${C_RESET} 仅卸载 Xray-core（含 Reality + CF CDN）\n"
  printf "  ${C_CYAN}3)${C_RESET} 仅卸载 TCP Brutal v2（恢复原版纯 BBR）\n"
  printf "  ${C_CYAN}4)${C_RESET} 全部卸载（含 buds 脚本自身）\n"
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
      read -r -p "确认彻底卸载 TCP Brutal v2? [y/N]: " c
      [[ "${c,,}" != "y" ]] && return 0
      brutal_flush_all_runtime
      printf '{}' > "$BUDS_BRUTAL_FILE"
      systemctl disable --now buds-tcp-brutal.service >/dev/null 2>&1 || true
      rm -f /etc/systemd/system/buds-tcp-brutal.service
      systemctl daemon-reload
      bash <(curl -fsSL "$TCP_BRUTAL_URL") uninstall || true
      sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
      ok "TCP Brutal v2 已彻底卸载。"
      pause
      ;;
    4)
      read -r -p "确认彻底卸载 Hysteria 2、Xray-core、TCP Brutal 及 buds? [y/N]: " c
      [[ "${c,,}" != "y" ]] && return 0
      systemctl disable --now hysteria-server.service xray.service buds-tcp-brutal.service >/dev/null 2>&1 || true
      clear_hy2_porthopping
      if brutal_is_loaded; then
        brutal_flush_all_runtime
        bash <(curl -fsSL "$TCP_BRUTAL_URL") uninstall >/dev/null 2>&1 || true
      fi
      rm -f /etc/systemd/system/hysteria-server.service /etc/systemd/system/xray.service /etc/systemd/system/buds-tcp-brutal.service \
        "$HY2_BIN" "$XRAY_BIN" "$BUDS_BIN" /etc/sysctl.d/99-buds-network.conf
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

brutal_badge() {
  if brutal_is_loaded; then
    printf "${C_GREEN}● 已加载 (%s条规则)${C_RESET}" "$(brutal_rule_count)"
  else
    printf "${C_DIM}○ 未启用${C_RESET}"
  fi
}

render_dashboard() {
  clear 2>/dev/null || true
  local cc qdisc fw hy2_p hy2_h r_p cf_p stack_txt
  cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo -)"
  qdisc="$(tc qdisc show dev "$DEFAULT_IFACE" 2>/dev/null | awk 'NR==1{print $2}')"
  fw="$(detect_firewall_backend)"
  hy2_p="$(node_get hy2 port)"
  hy2_h="$(node_get hy2 hop_range)"
  r_p="$(node_get reality port)"
  cf_p="$(node_get cf_cdn port)"
  case "$IP_STACK_MODE" in
    dual) stack_txt="双栈(v4+v6)" ;;
    ipv4) stack_txt="仅 IPv4" ;;
    ipv6) stack_txt="仅 IPv6" ;;
    *)    stack_txt="IPv4" ;;
  esac

  printf "${C_CYAN}${C_BOLD}"
  cat <<BANNER
╔══════════════════════════════════════════════════════════════════════╗
║        ____            __          官方原版多协议一键部署管理 v${BUDS_VERSION}  ║
║       / __ )__  ______/ /____      Hysteria2 / Xray / TCP Brutal v2  ║
║      / __  / / / / __  / ___/      Ubuntu / Debian / CentOS / Rocky  ║
║     / /_/ / /_/ / /_/ (__  )                                         ║
║    /_____/\__,_/\__,_/____/        随时输入 buds 唤出本管理面板      ║
╚══════════════════════════════════════════════════════════════════════╝
BANNER
  printf "${C_RESET}"

  printf "  ${C_BOLD}系统信息${C_RESET} : %s (%s / %s)\n" "$OS_PRETTY" "$(uname -r)" "$ARCH_STD"
  printf "  ${C_BOLD}网络探测${C_RESET} : ${C_CYAN}%s${C_RESET} | IPv4 ${C_GREEN}%s${C_RESET} | IPv6 ${C_DIM}%s${C_RESET} | 网卡 %s\n" \
    "$stack_txt" "${SERVER_IPV4:-无}" "${SERVER_IPV6:-无}" "$DEFAULT_IFACE"
  printf "  ${C_BOLD}网络优化${C_RESET} : 拥塞控制 ${C_GREEN}%s${C_RESET} | 队列 ${C_GREEN}%s${C_RESET} | TCP Brutal %b | 防火墙 ${C_YELLOW}%s${C_RESET}\n" \
    "$cc" "${qdisc:-unknown}" "$(brutal_badge)" "$fw"
  printf "  ${C_BOLD}服务状态${C_RESET} : Hysteria2 %b %s  |  Xray-core %b %s\n" \
    "$(status_badge hysteria-server.service)" \
    "${hy2_p:+[UDP:${hy2_p}${hy2_h:+ Hop:${hy2_h}}]}" \
    "$(status_badge xray.service)" \
    "${r_p:+[Reality:${r_p}]}${cf_p:+[CF:${cf_p}]}"
  if [[ "$BUDS_UPDATE_STATUS" == "available" ]]; then
    printf "  ${C_YELLOW}${C_BOLD}★ 更新提醒 : 发现 GitHub 新版本 v%s（当前 v%s），输入 u 立即一键更新！${C_RESET}\n" "$BUDS_REMOTE_VER" "$BUDS_VERSION"
  elif [[ "$BUDS_UPDATE_STATUS" == "latest" ]]; then
    printf "  ${C_BOLD}脚本更新${C_RESET} : ${C_GREEN}v%s（已是 GitHub 最新版）${C_RESET} ${C_DIM}| 输入 u 可随时检测/强制拉取更新${C_RESET}\n" "$BUDS_VERSION"
  else
    printf "  ${C_BOLD}脚本更新${C_RESET} : v%s ${C_DIM}（暂未连上 GitHub 检测，输入 u 可手动检测更新）${C_RESET}\n" "$BUDS_VERSION"
  fi
  hr

  printf "${C_BOLD}  请选择要部署的官方协议方案（支持三路共存、按需叠加）：${C_RESET}\n"
  printf "    ${C_CYAN}${C_BOLD}1)${C_RESET} 部署 ${C_GREEN}Hysteria 2${C_RESET}（默认纯 HTTP/3 + Chrome 指纹/可选 ECH + 端口跳跃 + BBR）\n"
  printf "    ${C_CYAN}${C_BOLD}2)${C_RESET} 部署 ${C_GREEN}VLESS + XTLS-Vision + Reality${C_RESET}（官方 Xray TCP 443，抗家宽 UDP QoS）\n"
  printf "    ${C_CYAN}${C_BOLD}3)${C_RESET} 部署 ${C_GREEN}VLESS + WS/XHTTP + TLS + Cloudflare CDN${C_RESET}（官方 Xray + 优选 IP 提速）\n"
  hr
  printf "${C_BOLD}  节点配置、维护、加速与运维管理：${C_RESET}\n"
  printf "    ${C_CYAN}${C_BOLD}4)${C_RESET} ${C_GREEN}节点手动维护与参数修改${C_RESET}（重设端口/端口跳跃、密码、UUID、伪装/ECH、防 QoS）\n"
  printf "    ${C_CYAN}5)${C_RESET} 查看已部署节点信息与 v2rayN 分享链接\n"
  printf "    ${C_CYAN}6)${C_RESET} ${C_MAGENTA}一键转换为 Clash Verge (Mihomo) 订阅配置文件${C_RESET}\n"
  printf "    ${C_CYAN}7)${C_RESET} 查看 Cloudflare 国内优选 IP 测速与避坑指南\n"
  printf "    ${C_CYAN}8)${C_RESET} 端口放行检测与防火墙管理\n"
  printf "    ${C_CYAN}9)${C_RESET} ${C_YELLOW}官方 TCP Brutal v2 加速管理（加速 TCP 节点 / 一键退回原版 BBR）${C_RESET}\n"
  printf "   ${C_CYAN}10)${C_RESET} 一键开启 BBR + fq + 16MB TCP/UDP 缓冲区优化\n"
  printf "   ${C_CYAN}11)${C_RESET} 查看服务实时日志\n"
  printf "   ${C_CYAN}12)${C_RESET} 升级官方内核与 buds 脚本\n"
  printf "   ${C_CYAN}13)${C_RESET} 卸载清理\n"
  printf "    ${C_YELLOW}u)${C_RESET} ${C_YELLOW}检测并一键更新 buds 脚本（从 GitHub 自动热重启）${C_RESET}\n"
  printf "    ${C_CYAN}0)${C_RESET} 退出\n"
  hr
}

main() {
  require_root
  detect_system

  # Non-interactive boot/stop hooks for buds-tcp-brutal.service
  if [[ "${1:-}" == "--apply-brutal-rules" ]]; then
    apply_saved_brutal_rules
    exit 0
  elif [[ "${1:-}" == "--flush-brutal-rules" ]]; then
    brutal_flush_all_runtime
    exit 0
  fi

  self_install
  probe_ip_stack 0
  check_buds_update || true

  while true; do
    render_dashboard
    read -r -p "请输入选项 [0-13 / u]: " choice
    case "${choice,,}" in
      1)  deploy_hysteria2 ;;
      2)  deploy_vless_reality ;;
      3)  deploy_vless_cf ;;
      4)  maintain_nodes_menu ;;
      5)  show_all_nodes ;;
      6)  generate_clash_verge_yaml 1 ;;
      7)  show_cf_preferred_ip_guide; pause ;;
      8)  check_firewall_and_ports_menu ;;
      9)  ensure_dependencies; manage_tcp_brutal_menu ;;
      10) ensure_dependencies; setup_bbr_and_buffers; pause ;;
      11) view_logs_menu ;;
      12) ensure_dependencies; upgrade_official_cores ;;
      13) uninstall_menu ;;
      u)  update_buds_self 1 ;;
      0)  printf "${C_GREEN}再见！随时输入 buds 即可再次打开管理界面。${C_RESET}\n"; exit 0 ;;
      *)  warn "无效选项，请输入 0–13 或 u。"; sleep 1 ;;
    esac
  done
}

main "$@"
