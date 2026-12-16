#!/usr/bin/env bash
# =============================================================================
# frp.sh — frps 一体化管理脚本（安装 / 交互安装 / 操作面板 / 卸载）
#
# 合并来源（执行顺序即原依赖顺序）:
#   1) install-frps.sh            —— 参数化一键安装、服务托管、卸载（骨架）
#   2) install-frps-interactive.sh —— 交互式逐项确认安装（采集/校验逻辑）
#
# 合并后：
#   - 消除重复：颜色/日志、随机生成、端口/账户/密码/token 校验只保留一份；
#   - 统一入口：install / interactive / menu / uninstall / status / help；
#   - 新增 frp 快捷命令：安装后输入 frp 即可呼出操作面板；
#   - 面板支持手动设置各项配置，并提供卸载选项。
#
# 目标平台: Debian/Ubuntu/CentOS/RHEL/Rocky/Alma/Fedora/OpenCloudOS/Alpine
# 架构: x86_64(amd64)/aarch64(arm64)/armv7/armv6/i386(386)
#
# 用法:
#   sudo bash frp.sh                  # 打开操作面板
#   sudo bash frp.sh install [选项]   # 参数化安装
#   sudo bash frp.sh interactive      # 交互式安装
#   sudo bash frp.sh uninstall        # 卸载
#   sudo bash frp.sh status           # 查看状态
#   sudo bash frp.sh help             # 帮助
# =============================================================================
set -Eeuo pipefail

# ---------------------------------------------------------------------------
# 常量与默认值
# ---------------------------------------------------------------------------
SCRIPT_PATH="${BASH_SOURCE[0]}"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd)"
SELF_PATH="$SCRIPT_DIR/$(basename "$SCRIPT_PATH")"
SCRIPT_NAME="$(basename "$SCRIPT_PATH")"

FRPS_SERVICE="frps"
FRP_COMMAND="/usr/local/bin/frp"
STATE_FILE="/etc/frp-manager.conf"

DEFAULT_ROOT_DIR="/opt/frps"
DEFAULT_VERSION="latest"
DEFAULT_BIND_PORT=7000
DEFAULT_WEB_PORT=7500
DEFAULT_WEB_ADDR="127.0.0.1"   # Dashboard 默认仅本机访问；公网访问请走反向代理或手动改 0.0.0.0
DEFAULT_ADMIN_USER="admin"
DEFAULT_RUN_USER="frp"
DEFAULT_LOG_MAX_DAYS=7

# token（auth.token）自动生成参数：交互安装时可选长度，直接回车取 DEFAULT_TOKEN_LEN
TOKEN_MIN_LEN=8             # 最小长度（与 check_token 的下限保持一致）
TOKEN_MAX_LEN=128           # 最大长度（openssl rand -hex 可满足）
DEFAULT_TOKEN_LEN=32        # 直接回车时的默认长度
TOKEN_LEN_CHOICES=(8 16 32 64 128)   # 长度菜单选项

# 传输层参数默认值（交互安装时直接回车即采用这些值）
DEFAULT_TCP_MUX="true"
DEFAULT_MAX_POOL_COUNT=5
DEFAULT_TCP_MUX_KEEPALIVE_INTERVAL=60
DEFAULT_TCP_KEEPALIVE=7200
DEFAULT_HEARTBEAT_TIMEOUT=90
# Release 安装包默认经 gh-proxy 代理下载（拼接规则：代理前缀 + 原始 GitHub URL）；可用 --download-base 覆盖
DEFAULT_DOWNLOAD_BASE="https://gh-proxy.com/https://github.com/fatedier/frp/releases/download"
GITHUB_API_LATEST="https://api.github.com/repos/fatedier/frp/releases/latest"

SERVICE_UNIT="/etc/systemd/system/${FRPS_SERVICE}.service"
OPENRC_SCRIPT="/etc/init.d/${FRPS_SERVICE}"

# ---------------------------------------------------------------------------
# 颜色 / 日志
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_BLU=$'\033[34m'; C_BLD=$'\033[1m';  C_RST=$'\033[0m'
else
  C_RED=; C_GRN=; C_YEL=; C_BLU=; C_BLD=; C_RST=
fi

log()  { if [[ "${QUIET:-false}" != "true" ]]; then printf '%s[INFO]%s %s\n' "$C_BLU" "$C_RST" "$*"; fi; }
ok()   { if [[ "${QUIET:-false}" != "true" ]]; then printf '%s[ OK ]%s %s\n' "$C_GRN" "$C_RST" "$*"; fi; }
warn() { printf '%s[WARN]%s %s\n' "$C_YEL" "$C_RST" "$*" >&2; }
die()  { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_RST" "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# 运行期变量（先声明，避免 set -u 报错）
# ---------------------------------------------------------------------------
ROOT_DIR=""
FRP_VERSION=""
BIND_PORT=""
WEB_PORT=""
WEB_ADDR=""
# 可选接入端口（空 = 不启用）
VHOST_HTTP_PORT=""
VHOST_HTTPS_PORT=""
KCP_PORT=""
QUIC_PORT=""
# 泛域名解析后缀（subdomainHost，空 = 不启用；frpc 配 subdomain 时生效）
SUBDOMAIN_HOST=""
ADMIN_USER=""
ADMIN_PASSWORD=""
AUTH_TOKEN=""
LOG_MAX_DAYS=""
RUN_USER=""
DOWNLOAD_BASE=""
CHECKSUM=""
FORCE=false
UNINSTALL=false
QUIET=false

# 传输层参数（交互安装时回车即采用这些默认值）
TCP_MUX="$DEFAULT_TCP_MUX"                                # transport.tcpMux
MAX_POOL_COUNT="$DEFAULT_MAX_POOL_COUNT"                  # transport.maxPoolCount
TCP_MUX_KEEPALIVE_INTERVAL="$DEFAULT_TCP_MUX_KEEPALIVE_INTERVAL"  # transport.tcpMuxKeepaliveInterval（秒）
TCP_KEEPALIVE="$DEFAULT_TCP_KEEPALIVE"                    # transport.tcpKeepalive（秒）
HEARTBEAT_TIMEOUT="$DEFAULT_HEARTBEAT_TIMEOUT"            # transport.heartbeatTimeout（秒）

# 传输层 TLS 开关：true → 写入 transport.tls.force = true（frps 仅接受 TLS 连接）
TLS_FORCE=false

ADMIN_USER_GIVEN=false
ADMIN_PASSWORD_GIVEN=false
AUTH_TOKEN_GIVEN=false
TLS_FORCE_GIVEN=false
ALLOW_WEAK_PASSWORD=false

# 派生路径
CONF_DIR=""
LOG_DIR=""
BIN_DIR=""
CONF_FILE=""
BIN_FILE=""
LOG_FILE=""
TMP_DIR=""

SERVICE_MANAGER="none"
ARCH=""
RESOLVED_VERSION=""
UPDATE_TARGET=""

# 交互/校验辅助
FIELD_VALUE=""
CHECK_ERR=""
GEN_TOKEN=""        # gen_token_checked 的生成结果

# ---------------------------------------------------------------------------
# 帮助
# ---------------------------------------------------------------------------
usage() {
  cat <<EOF
${C_BLD}frp.sh — frps 一体化管理脚本${C_RST}

用法:
  sudo bash $SCRIPT_NAME [命令] [选项]

命令:
  (无参数) / menu      打开操作面板（输入 frp 亦可，安装后生效）
  install [选项]       参数化安装 frps
  interactive          交互式安装 frps（逐项确认）
  uninstall [选项]     卸载 frps
  status               查看运行状态
  help                 显示本帮助

install / uninstall 选项:
  -r, --root-dir <dir>       安装根目录（含 conf/ logs/ bin/）   默认: $DEFAULT_ROOT_DIR
  -v, --version <ver>        frp 版本（如 v0.61.0 或 latest）    默认: latest
  -p, --bind-port <port>     frps 主服务端口（frpc 连接用）      默认: $DEFAULT_BIND_PORT
  -w, --web-port <port>      管理后台 Dashboard 端口             默认: $DEFAULT_WEB_PORT
      --web-addr <ip>        Dashboard 监听地址                  默认: $DEFAULT_WEB_ADDR
  -u, --admin-user <name>    Dashboard 登录账户                  默认: $DEFAULT_ADMIN_USER
  -P, --admin-password <pwd> Dashboard 登录密码                  默认: 自动生成强密码
  -t, --token <token>        frpc 连接服务端使用的 auth token（手动指定，至少 $TOKEN_MIN_LEN 位）
                            交互安装时可选择「自动生成（默认）/ 手动填写」，
                            自动生成可选 ${TOKEN_LEN_CHOICES[*]} 位，直接回车 = $DEFAULT_TOKEN_LEN 位
      --run-user <user>      服务运行用户（root 表示用 root 运行）默认: $DEFAULT_RUN_USER
      --log-max-days <n>     日志保留天数                        默认: $DEFAULT_LOG_MAX_DAYS
      --download-base <url>  安装包下载前缀（可指向镜像/代理）    默认: GitHub Releases
      --checksum <sha256>    校验安装包 SHA256（可选）
      --tls-force            开启强制 TLS（transport.tls.force = true） 默认: 关闭
      --no-tls-force         关闭强制 TLS（transport.tls.force = false）
      --allow-weak-password  允许使用弱密码（跳过强度校验）
  -f, --force                强制重新下载并覆盖配置（仍会备份旧配置）
  -q, --quiet                安静模式
  -h, --help                 显示本帮助

安装说明:
  - 交互安装会逐项说明每个参数的作用（安装根目录、端口、账户、token、传输层参数、
    subdomainHost 泛域名后缀等），直接回车即采用方括号中的默认值；
  - 若系统已安装 ufw，安装 / 修改配置后会自动执行 ufw allow <bindPort>/tcp，
    放行端口始终与当前 bindPort 一致（修改过默认端口后会自动同步）；
  - 未安装 ufw 时跳过该步骤，请用云安全组或 firewalld 放行相同端口；
  - 状态展示会检查该 ufw 规则是否已放行，避免"服务正常但 frpc 连不上"；
  - Dashboard 默认只监听 127.0.0.1（仅本机访问）；如需公网访问，可通过反向代理端口映射，
    或手动把 webServer.addr 改为 0.0.0.0 并用安全组限制来源 IP。

示例:
  sudo bash $SCRIPT_NAME install -p 7000 -u admin -P 'Str0ng!Pass#2024'
  sudo bash $SCRIPT_NAME              # 打开操作面板
  frp                                 # 安装后，任何位置呼出操作面板
EOF
}

# ---------------------------------------------------------------------------
# 校验核心（统一一份，返回 0/1，失败原因写入 CHECK_ERR）
# ---------------------------------------------------------------------------
check_port() {
  local v="$1"
  CHECK_ERR=""
  if [[ ! "$v" =~ ^[0-9]+$ ]]; then CHECK_ERR="端口必须为整数"; return 1; fi
  if [[ "$v" =~ ^0 ]]; then CHECK_ERR="端口不能以 0 开头"; return 1; fi
  if (( 10#$v < 1 || 10#$v > 65535 )); then CHECK_ERR="端口范围 1-65535"; return 1; fi
  return 0
}

check_webport() {
  if ! check_port "$1"; then return 1; fi
  if [[ "$1" == "$BIND_PORT" ]]; then CHECK_ERR="web-port 不能与 frpc 连接端口相同"; return 1; fi
  return 0
}

check_optional_port() { # 可选端口：空值表示不启用
  CHECK_ERR=""
  if [[ -z "$1" ]]; then return 0; fi
  check_port "$1"
}

check_subdomain_host() { # 泛域名后缀（subdomainHost）：空值表示不启用
  local host="$1" label
  CHECK_ERR=""
  if [[ -z "$host" ]]; then return 0; fi
  if (( ${#host} > 253 )); then CHECK_ERR="域名过长（最多 253 个字符）"; return 1; fi
  case "$host" in
    *..*|.*|*.|*-) CHECK_ERR="域名格式不合法（不能有连续的点，不能以点或连字符开头/结尾）"; return 1 ;;
  esac
  # 逐段校验：每段仅允许字母/数字/连字符，且首尾不能是连字符
  local old_ifs="$IFS"
  IFS='.'
  for label in $host; do
    if [[ ! "$label" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]; then
      IFS="$old_ifs"
      CHECK_ERR="域名分段不合法（仅允许字母/数字/连字符，不能以连字符开头或结尾）"
      return 1
    fi
  done
  IFS="$old_ifs"
  return 0
}

check_username() {
  local u="$1"
  CHECK_ERR=""
  if [[ ! "$u" =~ ^[a-zA-Z][a-zA-Z0-9_]{2,31}$ ]]; then
    CHECK_ERR="账户需字母开头，仅含字母/数字/下划线，长度 3-32"; return 1
  fi
  return 0
}

check_password() {
  local p="$1" classes=0
  CHECK_ERR=""
  if [[ -z "$p" ]]; then CHECK_ERR="密码不能为空"; return 1; fi
  if [[ "$p" == *'"'* || "$p" == *'\'* ]]; then CHECK_ERR="密码不能包含双引号或反斜杠"; return 1; fi
  if [[ "$ALLOW_WEAK_PASSWORD" == "true" ]]; then return 0; fi
  if (( ${#p} < 8 )); then CHECK_ERR="密码长度至少 8 位（当前 ${#p} 位）"; return 1; fi
  if [[ "$p" =~ [A-Z] ]]; then classes=$((classes+1)); fi
  if [[ "$p" =~ [a-z] ]]; then classes=$((classes+1)); fi
  if [[ "$p" =~ [0-9] ]]; then classes=$((classes+1)); fi
  if [[ "$p" =~ [^A-Za-z0-9] ]]; then classes=$((classes+1)); fi
  if (( classes < 3 )); then CHECK_ERR="密码需包含大写/小写/数字/特殊字符中至少 3 类（当前 ${classes} 类）"; return 1; fi
  return 0
}

check_token() {
  local t="$1"
  CHECK_ERR=""
  if (( ${#t} < TOKEN_MIN_LEN )); then
    CHECK_ERR="token 长度至少 ${TOKEN_MIN_LEN} 位（当前 ${#t} 位）"; return 1
  fi
  if (( ${#t} > TOKEN_MAX_LEN )); then
    CHECK_ERR="token 长度不能超过 ${TOKEN_MAX_LEN} 位（当前 ${#t} 位）"; return 1
  fi
  if [[ "$t" == *'"'* || "$t" == *'\'* ]]; then CHECK_ERR="token 不能包含双引号或反斜杠"; return 1; fi
  return 0
}

check_token_length() { # 自动生成 token 时的长度数字，范围 $TOKEN_MIN_LEN-$TOKEN_MAX_LEN
  local n="$1"
  CHECK_ERR=""
  if [[ ! "$n" =~ ^[0-9]+$ ]]; then
    CHECK_ERR="token 长度必须为 ${TOKEN_MIN_LEN}-${TOKEN_MAX_LEN} 的整数"; return 1
  fi
  if [[ "$n" =~ ^0 ]]; then
    CHECK_ERR="token 长度必须为 ${TOKEN_MIN_LEN}-${TOKEN_MAX_LEN} 的整数"; return 1
  fi
  if (( 10#$n < TOKEN_MIN_LEN || 10#$n > TOKEN_MAX_LEN )); then
    CHECK_ERR="token 长度范围 ${TOKEN_MIN_LEN}-${TOKEN_MAX_LEN}（当前 $n）"; return 1
  fi
  return 0
}

check_path() {
  CHECK_ERR=""
  if [[ "$1" != /* ]]; then CHECK_ERR="请使用绝对路径（以 / 开头）"; return 1; fi
  if [[ "$1" == "/" ]]; then CHECK_ERR="不能使用根目录 /"; return 1; fi
  return 0
}

check_version() {
  CHECK_ERR=""
  if [[ "$1" == "latest" ]]; then return 0; fi
  if [[ ! "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    CHECK_ERR="版本格式应为 latest 或 vX.Y.Z（如 v0.64.0）"; return 1
  fi
  return 0
}

check_addr() {
  CHECK_ERR=""
  local a="${1:-}"
  if [[ -z "$a" ]]; then CHECK_ERR="地址不能为空"; return 1; fi
  # IPv4：0.0.0.0 / 127.0.0.1 / 内网/公网 IP
  if [[ "$a" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    local old_ifs="$IFS" part
    IFS='.'
    for part in $a; do
      if (( 10#$part > 255 )); then
        IFS="$old_ifs"
        CHECK_ERR="IPv4 地址段超出 0-255：$a"
        return 1
      fi
    done
    IFS="$old_ifs"
    return 0
  fi
  # IPv6（含 :: 压缩写法）
  if [[ "$a" == *:* && "$a" =~ ^[0-9A-Fa-f:]+$ ]]; then return 0; fi
  # 主机名（需带点，frp 绑定时解析）
  if [[ "$a" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]]; then return 0; fi
  CHECK_ERR="地址格式不合法（应为 IPv4 / IPv6 / 主机名）"
  return 1
}

check_runuser() {
  CHECK_ERR=""
  if [[ ! "$1" =~ ^[a-zA-Z_][a-zA-Z0-9_-]{0,31}$ ]]; then
    CHECK_ERR="用户名格式不合法（字母/下划线开头，仅含字母/数字/下划线/连字符）"; return 1
  fi
  return 0
}

check_logdays() {
  CHECK_ERR=""
  if [[ ! "$1" =~ ^[0-9]+$ ]]; then CHECK_ERR="日志保留天数必须为非负整数"; return 1; fi
  return 0
}

check_uint() { # 非负整数（传输层参数计数/间隔类）
  CHECK_ERR=""
  if [[ ! "$1" =~ ^[0-9]+$ ]]; then CHECK_ERR="必须为非负整数"; return 1; fi
  return 0
}

check_seconds() { # 秒数：-1 表示禁用，其余必须为非负整数
  CHECK_ERR=""
  if [[ "$1" == "-1" ]]; then return 0; fi
  if [[ ! "$1" =~ ^[0-9]+$ ]]; then CHECK_ERR="必须为非负整数（秒），-1 表示禁用"; return 1; fi
  return 0
}

_require() { # $1=check_fn $2=value $3=field
  if ! "$1" "$2"; then die "$3: $CHECK_ERR"; fi
}

validate_values() {
  _require check_port "$BIND_PORT" "bind-port"
  _require check_port "$WEB_PORT" "web-port"
  if [[ "$BIND_PORT" == "$WEB_PORT" ]]; then
    die "bind-port 与 web-port 不能相同（均为 $BIND_PORT），否则端口冲突"
  fi
  _require check_username "$ADMIN_USER" "admin-user"
  _require check_password "$ADMIN_PASSWORD" "admin-password"
  _require check_token "$AUTH_TOKEN" "token"
  _require check_logdays "$LOG_MAX_DAYS" "log-max-days"
  _require check_addr "$WEB_ADDR" "web-addr"
  _require check_runuser "$RUN_USER" "run-user"
  _require check_optional_port "$VHOST_HTTP_PORT" "vhost-http-port"
  _require check_optional_port "$VHOST_HTTPS_PORT" "vhost-https-port"
  _require check_optional_port "$KCP_PORT" "kcp-port"
  _require check_optional_port "$QUIC_PORT" "quic-port"
  _require check_subdomain_host "$SUBDOMAIN_HOST" "subdomain-host"
  if [[ -n "$SUBDOMAIN_HOST" && -z "$VHOST_HTTP_PORT" && -z "$VHOST_HTTPS_PORT" ]]; then
    warn "已设置 subdomainHost=${SUBDOMAIN_HOST}，但未启用 vhostHTTPPort / vhostHTTPSPort；subdomain 方式需要虚拟主机端口才能被访问"
  fi
  if [[ -n "$VHOST_HTTP_PORT" && "$VHOST_HTTP_PORT" == "$VHOST_HTTPS_PORT" ]]; then
    die "vhost-http-port 与 vhost-https-port 不能相同（均为 $VHOST_HTTP_PORT）"
  fi
  if [[ -n "$KCP_PORT" && "$KCP_PORT" == "$QUIC_PORT" ]]; then
    die "kcp-port 与 quic-port 不能相同（均为 $KCP_PORT）"
  fi
  case "$TCP_MUX" in
    true|false) ;;
    *) die "transport.tcpMux 只能为 true 或 false（当前: ${TCP_MUX}）" ;;
  esac
  _require check_uint "$MAX_POOL_COUNT" "transport.maxPoolCount"
  _require check_uint "$TCP_MUX_KEEPALIVE_INTERVAL" "transport.tcpMuxKeepaliveInterval"
  _require check_seconds "$TCP_KEEPALIVE" "transport.tcpKeepalive"
  _require check_seconds "$HEARTBEAT_TIMEOUT" "transport.heartbeatTimeout"
  LOG_MAX_DAYS=$((10#$LOG_MAX_DAYS))
}

# ---------------------------------------------------------------------------
# 系统探测
# ---------------------------------------------------------------------------
detect_arch() {
  local m
  m="$(uname -m)"
  case "$m" in
    x86_64|amd64)            ARCH="amd64" ;;
    aarch64|arm64)           ARCH="arm64" ;;
    armv7l|armv7|armv6l|armv6) ARCH="arm" ;;
    i386|i686)               ARCH="386" ;;
    *) die "不支持的 CPU 架构: $m" ;;
  esac
}

detect_service_manager() {
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    SERVICE_MANAGER="systemd"
  elif command -v rc-service >/dev/null 2>&1; then
    SERVICE_MANAGER="openrc"
  else
    SERVICE_MANAGER="none"
  fi
}

detect_os() {
  local id="unknown" ver=""
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    id="${ID:-unknown}"
    ver="${VERSION_ID:-}"
  fi
  printf '%s %s' "$id" "$ver"
}

# ---------------------------------------------------------------------------
# 随机生成
# ---------------------------------------------------------------------------
rand_chars() { # $1=字符集 $2=长度
  local set="$1" n="$2"
  LC_ALL=C tr -dc "$set" < /dev/urandom 2>/dev/null | head -c "$n" || true
}

gen_password() { # 16 位强密码
  local s=""
  while [[ ${#s} -lt 12 ]]; do
    s="$(rand_chars 'A-Z' 4)$(rand_chars 'a-z' 4)$(rand_chars '0-9' 4)$(rand_chars '_+=!@#%' 4)"
  done
  printf '%s' "$s"
}

gen_token() { # $1=长度($TOKEN_MIN_LEN-$TOKEN_MAX_LEN)，缺省/非法时按 $DEFAULT_TOKEN_LEN 处理
  local n="${1:-$DEFAULT_TOKEN_LEN}" t="" bytes
  if [[ ! "$n" =~ ^[0-9]+$ ]]; then n="$DEFAULT_TOKEN_LEN"; fi
  n=$((10#$n))
  if (( n < TOKEN_MIN_LEN || n > TOKEN_MAX_LEN )); then n="$DEFAULT_TOKEN_LEN"; fi
  if command -v openssl >/dev/null 2>&1; then
    # openssl rand -hex <bytes> 输出 bytes*2 个十六进制字符，按需截取即可得到任意长度
    bytes=$(( (n + 1) / 2 ))
    t="$(openssl rand -hex "$bytes")"
    printf '%s' "${t:0:n}"
  else
    while [[ ${#t} -lt $n ]]; do
      t="${t}$(rand_chars 'A-Za-z0-9' "$n")"
    done
    printf '%s' "${t:0:n}"
  fi
}

gen_token_checked() { # $1=期望长度；生成并校验长度完全一致，结果写入 GEN_TOKEN（最多重试 3 次）
  local want="${1:-}" want_n=0 got="" tries=0
  GEN_TOKEN=""
  if [[ ! "$want" =~ ^[0-9]+$ ]]; then
    CHECK_ERR="token 长度必须为整数（收到: ${want:-空}）"; return 1
  fi
  want_n=$((10#$want))
  while (( tries < 3 )); do
    got="$(gen_token "$want_n")"
    if (( ${#got} == want_n )); then
      GEN_TOKEN="$got"
      return 0
    fi
    tries=$((tries + 1))
  done
  CHECK_ERR="生成结果长度为 ${#got} 位，与所选 ${want_n} 位不一致"
  return 1
}

# ---------------------------------------------------------------------------
# 通用工具
# ---------------------------------------------------------------------------
download() { # $1=url $2=dest
  local url="$1" dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 -o "$dest" "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$dest" --tries=3 --timeout=15 "$url"
  else
    die "需要 curl 或 wget 才能下载 frp"
  fi
}

fetch_stdout() { # $1=url
  local url="$1"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 2 --connect-timeout 15 "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO- --tries=2 --timeout=15 "$url"
  else
    return 1
  fi
}

extract_toml_raw() { # $1=file $2=key，返回去引号后的值
  local file="$1" key="$2" key_esc val
  key_esc="${key//./\\.}"
  val="$(sed -n -E "s/^[[:space:]]*${key_esc}[[:space:]]*=[[:space:]]*(.*)[[:space:]]*$/\1/p" "$file" 2>/dev/null | head -n1)" || true
  val="${val#\"}"; val="${val%\"}"
  printf '%s' "$val"
}

install_pkg() {
  local pkg="$1"
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$pkg" >/dev/null 2>&1
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q "$pkg" >/dev/null 2>&1
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q "$pkg" >/dev/null 2>&1
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache "$pkg" >/dev/null 2>&1
  elif command -v zypper >/dev/null 2>&1; then
    zypper -q install -y "$pkg" >/dev/null 2>&1
  else
    return 1
  fi
}

ensure_dependencies() {
  local need=() c
  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    need+=("curl")
  fi
  for c in tar gzip; do
    command -v "$c" >/dev/null 2>&1 || need+=("$c")
  done
  if (( ${#need[@]} > 0 )); then
    log "安装缺失依赖: ${need[*]}"
    for c in "${need[@]}"; do
      install_pkg "$c" || die "无法自动安装依赖 '$c'，请手动安装后重试"
    done
  fi
}

resolve_version() {
  if [[ "$FRP_VERSION" != "latest" ]]; then
    RESOLVED_VERSION="$FRP_VERSION"
    return 0
  fi
  local tag=""
  tag="$(fetch_stdout "$GITHUB_API_LATEST" 2>/dev/null \
        | grep -o '"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"' \
        | head -n1 | sed -E 's/.*"([^"]+)"$/\1/')" || true
  if [[ -z "$tag" ]]; then
    die "无法自动获取 frp 最新版本（GitHub API 不可达），请用 --version v0.xx.x 指定版本"
  fi
  RESOLVED_VERSION="$tag"
}

cleanup() {
  if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR" || true
  fi
}
trap cleanup EXIT

set_if_nonempty() { # $1=value $2=variable name
  if [[ -n "$1" ]]; then printf -v "$2" '%s' "$1"; fi
}

# ---------------------------------------------------------------------------
# 防火墙（ufw）
#   frps 监听 bindPort 供 frpc 连接；若服务器启用 ufw，必须放行该端口：
#   - 安装 / 修改配置后自动执行 ufw allow <bindPort>/tcp；
#   - 放行端口始终取自实际生效的 BIND_PORT，改过默认端口后自动同步；
#   - 状态展示会检查规则是否存在，避免"服务正常但 frpc 连不上"。
# ---------------------------------------------------------------------------
ufw_present() { command -v ufw >/dev/null 2>&1; }

ufw_is_active() { # ufw 已安装且处于 active 时返回 0
  ufw_present || return 1
  ufw status 2>/dev/null | head -n1 | grep -qi '^Status:[[:space:]]*active'
}

ufw_rule_state() { # $1=端口 $2=协议(tcp/udp)；输出 allowed|denied|missing|inactive|unavailable
  local port="${1:-}" proto="${2:-tcp}" out="" verdict=""
  if ! ufw_present; then printf 'unavailable'; return 0; fi
  if [[ -z "$port" ]]; then printf 'missing'; return 0; fi
  out="$(ufw status 2>/dev/null || true)"
  if [[ -z "$out" || "$out" == *ERROR* ]]; then printf 'unavailable'; return 0; fi
  if ! printf '%s\n' "$out" | grep -qi '^Status:[[:space:]]*active'; then
    printf 'inactive'; return 0
  fi
  # 规则行示例: 7000/tcp   ALLOW   Anywhere / 7000/tcp (v6)  ALLOW  Anywhere (v6)
  verdict="$(printf '%s\n' "$out" | awk -v p="$port" -v pr="$proto" '
    $1 == p "/" pr || $1 == p {
      if ($0 ~ /ALLOW/) { allow = 1 } else if ($0 ~ /DENY|REJECT/) { deny = 1 }
    }
    END { if (allow) print "allowed"; else if (deny) print "denied" }')"
  if [[ -n "$verdict" ]]; then printf '%s' "$verdict"; else printf 'missing'; fi
}

ufw_allow_port() { # $1=端口 $2=协议；自动放行 frps 监听端口
  local port="${1:-}" proto="${2:-tcp}" state="" active=false
  if [[ -z "$port" ]]; then warn "未取到 bindPort，跳过 ufw 放行"; return 1; fi
  if ! ufw_present; then
    log "未检测到 ufw，跳过防火墙放行（请用云安全组或 firewalld 放行 ${port}/${proto}）"
    return 0
  fi
  if ufw_is_active; then active=true; fi
  state="$(ufw_rule_state "$port" "$proto")"
  if [[ "$state" == "allowed" ]]; then
    ok "ufw 已放行 ${port}/${proto}（与 bindPort 一致），无需重复添加"
    if [[ "$active" != "true" ]]; then warn "提示：ufw 当前未启用，规则将在启用 ufw 后生效"; fi
    return 0
  fi
  if ufw allow "${port}/${proto}" >/dev/null 2>&1; then
    ok "已自动放行防火墙端口: ufw allow ${port}/${proto}"
    if [[ "$active" != "true" ]]; then warn "提示：ufw 规则已添加，但 ufw 当前未启用，启用后才会生效"; fi
    return 0
  fi
  warn "自动放行失败，请手动执行: ufw allow ${port}/${proto}"
  return 1
}

sync_firewall_bindport() { # $1=变更前的 bindPort（可空）；放行当前端口并提示旧端口
  local old="${1:-}"
  ufw_allow_port "$BIND_PORT" tcp || true
  if [[ -n "$old" && "$old" != "$BIND_PORT" ]]; then
    warn "bindPort 已变更: ${old} → ${BIND_PORT}；旧端口 ${old}/tcp 的 ufw 规则如需清理请手动删除"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# 用户 / 目录 / 配置
# ---------------------------------------------------------------------------
ensure_run_user() {
  if [[ "$RUN_USER" == "root" ]]; then return 0; fi
  if id -u "$RUN_USER" >/dev/null 2>&1; then return 0; fi
  log "创建系统运行用户: $RUN_USER"
  if command -v useradd >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin "$RUN_USER" 2>/dev/null \
      || useradd -r -M -s /sbin/nologin "$RUN_USER" 2>/dev/null \
      || die "创建用户失败: $RUN_USER（可用 --run-user root）"
  elif command -v adduser >/dev/null 2>&1; then
    adduser -S -H -D -s /sbin/nologin "$RUN_USER" 2>/dev/null \
      || die "创建用户失败: $RUN_USER（可用 --run-user root）"
  else
    die "系统缺少 useradd/adduser，无法创建运行用户（可用 --run-user root）"
  fi
}

setup_paths() {
  CONF_DIR="$ROOT_DIR/conf"
  LOG_DIR="$ROOT_DIR/logs"
  BIN_DIR="$ROOT_DIR/bin"
  CONF_FILE="$CONF_DIR/frps.toml"
  BIN_FILE="$BIN_DIR/frps"
  LOG_FILE="$LOG_DIR/frps.log"
}

setup_layout() {
  setup_paths
  mkdir -p "$CONF_DIR" "$LOG_DIR" "$BIN_DIR"
  chmod 750 "$ROOT_DIR" "$CONF_DIR" "$LOG_DIR" 2>/dev/null || true
  ok "安装根目录: $ROOT_DIR （conf/ logs/ bin/ 已就绪）"
}

prepare_secrets() {
  # 幂等：优先复用已有配置中的值（仅在用户未显式指定且非 --force 时）
  if [[ -f "$CONF_FILE" && "$FORCE" != "true" ]]; then
    if [[ "$ADMIN_USER_GIVEN" != "true" && -z "$ADMIN_USER" ]]; then
      local old_u; old_u="$(extract_toml_raw "$CONF_FILE" "webServer.user")"
      if [[ -n "$old_u" ]]; then ADMIN_USER="$old_u"; fi
    fi
    if [[ "$ADMIN_PASSWORD_GIVEN" != "true" && -z "$ADMIN_PASSWORD" ]]; then
      local old_p; old_p="$(extract_toml_raw "$CONF_FILE" "webServer.password")"
      if [[ -n "$old_p" ]]; then ADMIN_PASSWORD="$old_p"; fi
    fi
    if [[ "$AUTH_TOKEN_GIVEN" != "true" && -z "$AUTH_TOKEN" ]]; then
      local old_t; old_t="$(extract_toml_raw "$CONF_FILE" "auth.token")"
      if [[ -n "$old_t" ]]; then AUTH_TOKEN="$old_t"; fi
    fi
    # 可选端口未通过交互/参数指定时，沿用原配置，避免重装丢失
    if [[ -z "$VHOST_HTTP_PORT" ]];  then VHOST_HTTP_PORT="$(extract_toml_raw "$CONF_FILE" vhostHTTPPort)"; fi
    if [[ -z "$VHOST_HTTPS_PORT" ]]; then VHOST_HTTPS_PORT="$(extract_toml_raw "$CONF_FILE" vhostHTTPSPort)"; fi
    if [[ -z "$KCP_PORT" ]];  then KCP_PORT="$(extract_toml_raw "$CONF_FILE" kcpBindPort)"; fi
    if [[ -z "$QUIC_PORT" ]]; then QUIC_PORT="$(extract_toml_raw "$CONF_FILE" quicBindPort)"; fi
    if [[ -z "$SUBDOMAIN_HOST" ]]; then SUBDOMAIN_HOST="$(extract_toml_raw "$CONF_FILE" subdomainHost)"; fi
    # TLS 开关未显式指定时沿用原配置
    if [[ "$TLS_FORCE_GIVEN" != "true" ]]; then
      if [[ "$(extract_toml_raw "$CONF_FILE" transport.tls.force)" == "true" ]]; then
        TLS_FORCE=true
      else
        TLS_FORCE=false
      fi
    fi
  fi

  ADMIN_USER="${ADMIN_USER:-$DEFAULT_ADMIN_USER}"

  if [[ -z "$ADMIN_PASSWORD" ]]; then
    ADMIN_PASSWORD="$(gen_password)"
  fi
  if [[ -z "$AUTH_TOKEN" ]]; then
    AUTH_TOKEN="$(gen_token)"
  fi
}

write_config() {
  local opts=""
  if [[ -n "$VHOST_HTTP_PORT" ]];  then opts+="vhostHTTPPort = ${VHOST_HTTP_PORT}"$'\n'; fi
  if [[ -n "$VHOST_HTTPS_PORT" ]]; then opts+="vhostHTTPSPort = ${VHOST_HTTPS_PORT}"$'\n'; fi
  if [[ -n "$KCP_PORT" ]];        then opts+="kcpBindPort = ${KCP_PORT}"$'\n'; fi
  if [[ -n "$QUIC_PORT" ]];       then opts+="quicBindPort = ${QUIC_PORT}"$'\n'; fi
  if [[ -n "$SUBDOMAIN_HOST" ]];  then opts+="subdomainHost = \"${SUBDOMAIN_HOST}\""$'\n'; fi
  if [[ -n "$opts" ]]; then
    opts=$'\n# 可选接入端口与泛域名（vhost / KCP / QUIC / subdomainHost）\n'"${opts%$'\n'}"
  fi

  mkdir -p "$CONF_DIR"
  if [[ -f "$CONF_FILE" && "$FORCE" != "true" ]]; then
    local bak="${CONF_FILE}.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$CONF_FILE" "$bak" 2>/dev/null || true
    log "已备份原配置到: $bak"
  fi

  cat > "$CONF_FILE" <<EOF
# ---------------------------------------------------------------------------
# frps 配置，由 frp.sh 生成于 $(date '+%Y-%m-%d %H:%M:%S')
# 官方文档: https://gofrp.org
# ---------------------------------------------------------------------------

# 服务端监听（frpc 连接此端口）
bindAddr = "0.0.0.0"
bindPort = ${BIND_PORT}

# 管理后台 Dashboard
# addr 默认 127.0.0.1 → 仅允许本机访问（推荐，配合 SSH 隧道或反向代理使用）；
#   如需公网访问，可通过反向代理端口映射实现，或手动改为 0.0.0.0（须用安全组限制来源 IP）。
webServer.addr = "${WEB_ADDR}"
webServer.port = ${WEB_PORT}
webServer.user = "${ADMIN_USER}"
webServer.password = "${ADMIN_PASSWORD}"

# 客户端连接鉴权（frpc 端需配置相同 token）
auth.method = "token"
auth.token = "${AUTH_TOKEN}"

# 日志
log.to = "${LOG_FILE}"
log.level = "info"
log.maxDays = ${LOG_MAX_DAYS}
log.disablePrintColor = true

# 传输层（tcpMux 多路复用 / 连接池 / 保活 / 心跳）
transport.tcpMux = ${TCP_MUX}
transport.maxPoolCount = ${MAX_POOL_COUNT}
transport.tcpMuxKeepaliveInterval = ${TCP_MUX_KEEPALIVE_INTERVAL}
transport.tcpKeepalive = ${TCP_KEEPALIVE}
transport.heartbeatTimeout = ${HEARTBEAT_TIMEOUT}

# 传输层 TLS（true = frps 仅接受 TLS 加密连接，frpc 必须 transport.tls.enable = true）
transport.tls.force = ${TLS_FORCE}
EOF

  if [[ -n "$opts" ]]; then
    printf '%s\n' "$opts" >> "$CONF_FILE"
  fi

  chmod 640 "$CONF_FILE" 2>/dev/null || true
  ok "写入配置文件: $CONF_FILE"
}

fix_permissions() {
  if [[ "$RUN_USER" != "root" ]]; then
    chown -R "$RUN_USER":"$RUN_USER" "$ROOT_DIR" 2>/dev/null || true
  fi
  chmod 755 "$BIN_FILE" 2>/dev/null || true
  chmod 640 "$CONF_FILE" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# 二进制安装
# ---------------------------------------------------------------------------
install_binary() {
  local ver_no_v tarball url
  resolve_version
  ver_no_v="${RESOLVED_VERSION#v}"

  if [[ -x "$BIN_FILE" && "$FORCE" != "true" ]]; then
    local cur=""
    cur="$("$BIN_FILE" --version 2>/dev/null | head -n1)" || true
    if [[ -n "$cur" && "$cur" == *"$ver_no_v"* ]]; then
      ok "已安装同版本 frps ($cur)，跳过下载"
      return 0
    fi
    log "检测到已有 frps ($cur)，将更新到 $RESOLVED_VERSION"
  fi

  tarball="frp_${ver_no_v}_linux_${ARCH}.tar.gz"
  url="${DOWNLOAD_BASE}/${RESOLVED_VERSION}/${tarball}"

  TMP_DIR="$(mktemp -d)"
  log "下载 frp ${RESOLVED_VERSION} (${ARCH}): $url"
  if ! download "$url" "$TMP_DIR/$tarball"; then
    die "下载失败: $url
  可尝试: install --download-base 指向镜像（如 https://<mirror>/fatedier/frp/releases/download）"
  fi

  if [[ -n "$CHECKSUM" ]]; then
    if command -v sha256sum >/dev/null 2>&1; then
      local actual
      actual="$(sha256sum "$TMP_DIR/$tarball" | awk '{print $1}')"
      [[ "$actual" == "$CHECKSUM" ]] || die "SHA256 校验失败（期望 $CHECKSUM，实际 $actual）"
      ok "SHA256 校验通过"
    else
      warn "系统缺少 sha256sum，跳过 --checksum 校验"
    fi
  fi

  tar -xzf "$TMP_DIR/$tarball" -C "$TMP_DIR" || die "解压失败: $tarball"
  local src
  src="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -name 'frp_*' | head -n1)"
  [[ -n "$src" && -f "$src/frps" ]] || die "安装包中未找到 frps 二进制"
  install -m 0755 "$src/frps" "$BIN_FILE"
  ok "安装完成: $BIN_FILE ($("$BIN_FILE" --version 2>/dev/null || echo "$RESOLVED_VERSION"))"
}

# ---------------------------------------------------------------------------
# 版本检查与在线更新（只替换二进制，绝不改写现有配置）
# ---------------------------------------------------------------------------
installed_version() { # 输出当前 frps 版本号（无 v 前缀）；未安装/无法解析时输出空
  local out="" v=""
  if [[ -x "$BIN_FILE" ]]; then
    out="$("$BIN_FILE" --version 2>/dev/null | head -n1)" || true
  fi
  if [[ "$out" =~ ([0-9]+\.[0-9]+\.[0-9]+) ]]; then v="${BASH_REMATCH[1]}"; fi
  printf '%s' "$v"
}

latest_version() { # 输出 GitHub 最新 release tag（如 v0.72.0）；失败输出空
  local tag=""
  tag="$(fetch_stdout "$GITHUB_API_LATEST" 2>/dev/null \
        | grep -o '"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"' \
        | head -n1 | sed -E 's/.*"([^"]+)"$/\1/')" || true
  printf '%s' "$tag"
}

version_gt() { # $1 是否大于 $2（忽略 v 前缀，按 x.y.z 逐段比较）
  local a="${1#v}" b="${2#v}" i x y
  local -a A B
  IFS='.' read -r -a A <<< "$a"
  IFS='.' read -r -a B <<< "$b"
  for i in 0 1 2; do
    x="${A[i]:-0}"; y="${B[i]:-0}"
    if [[ ! "$x" =~ ^[0-9]+$ ]]; then x=0; fi
    if [[ ! "$y" =~ ^[0-9]+$ ]]; then y=0; fi
    if (( 10#$x > 10#$y )); then return 0; fi
    if (( 10#$x < 10#$y )); then return 1; fi
  done
  return 1
}

check_update() { # 返回 0=有新版本(结果在 UPDATE_TARGET) 1=已是最新 2=检查失败
  UPDATE_TARGET=""
  local cur latest
  cur="$(installed_version)"
  printf '  %s当前版本%s: %s\n' "$C_BLD" "$C_RST" "${cur:-未知（未安装或无法解析）}"
  latest="$(latest_version)"
  if [[ -z "$latest" ]]; then
    warn "检查失败：无法获取上游最新版本（GitHub API 不可达或返回异常）"
    return 2
  fi
  printf '  %s上游最新%s: %s\n' "$C_BLD" "$C_RST" "$latest"
  if [[ -z "$cur" ]]; then
    UPDATE_TARGET="$latest"
    warn "未检测到可用的已安装版本，当前上游版本为 ${latest}，可通过更新重新安装二进制"
    return 0
  fi
  if version_gt "$latest" "$cur"; then
    UPDATE_TARGET="$latest"
    return 0
  fi
  if version_gt "$cur" "$latest"; then
    warn "当前版本 ${cur} 高于上游最新 ${latest}（可能为自定义构建），不执行降级"
    return 1
  fi
  ok "已是最新版本（当前 ${cur}，上游 ${latest}）"
  return 1
}

rollback_binary() { # $1=备份二进制路径；恢复失败返回 1
  local bak="$1"
  if [[ -n "$bak" && -f "$bak" ]]; then
    if install -m 0755 "$bak" "$BIN_FILE" 2>/dev/null; then
      ok "已恢复原二进制: $BIN_FILE"
      return 0
    fi
  fi
  warn "回滚失败：未找到可用备份，建议重新安装（现有配置文件仍保留）"
  return 1
}

do_update() { # $1=目标版本（如 v0.72.0）；只换二进制 + 重启，失败自动回滚，配置不动
  local target="$1" ver_no_v tarball url src newbin bin_bak cfg_bak=""
  local old_ver new_ver

  ver_no_v="${target#v}"
  if [[ -z "$ARCH" ]]; then detect_arch; fi
  if ! command -v tar >/dev/null 2>&1; then
    warn "缺少 tar，无法解压更新包，更新中止"
    return 1
  fi
  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    warn "缺少 curl/wget，无法下载更新包，更新中止"
    return 1
  fi

  tarball="frp_${ver_no_v}_linux_${ARCH}.tar.gz"
  url="${DOWNLOAD_BASE}/${target}/${tarball}"
  TMP_DIR="$(mktemp -d)" || { warn "无法创建临时目录，更新中止"; return 1; }

  log "下载 frp ${target} (${ARCH}): $url"
  if ! download "$url" "$TMP_DIR/$tarball"; then
    warn "下载失败: $url"
    warn "更新中止，现有版本与配置保持不变"
    return 1
  fi

  if [[ -n "$CHECKSUM" ]]; then
    if command -v sha256sum >/dev/null 2>&1; then
      local actual
      actual="$(sha256sum "$TMP_DIR/$tarball" | awk '{print $1}')"
      if [[ "$actual" != "$CHECKSUM" ]]; then
        warn "SHA256 校验失败（期望 $CHECKSUM，实际 $actual），更新中止"
        return 1
      fi
      ok "SHA256 校验通过"
    else
      warn "系统缺少 sha256sum，跳过 --checksum 校验"
    fi
  fi

  if ! tar -xzf "$TMP_DIR/$tarball" -C "$TMP_DIR"; then
    warn "解压失败: $tarball，更新中止"
    return 1
  fi
  src="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -name 'frp_*' | head -n1)"
  if [[ -z "$src" || ! -f "$src/frps" ]]; then
    warn "安装包中未找到 frps 二进制，更新中止"
    return 1
  fi

  old_ver="$(installed_version)"
  # 仅记录配置指纹用于事后校验，绝不写回配置
  if [[ -f "$CONF_FILE" ]]; then
    cfg_bak="$TMP_DIR/frps.toml.before"
    cp -p "$CONF_FILE" "$cfg_bak" 2>/dev/null || cfg_bak=""
  fi

  bin_bak="${BIN_FILE}.bak.$(date +%Y%m%d%H%M%S)"
  if [[ -f "$BIN_FILE" ]]; then
    if ! cp -p "$BIN_FILE" "$bin_bak" 2>/dev/null; then
      warn "备份当前二进制失败，为保证可回滚，更新中止"
      return 1
    fi
  fi

  # 先写入同目录临时文件，再原子替换，避免出现半个二进制
  newbin="$BIN_DIR/.frps.new.$$"
  if ! install -m 0755 "$src/frps" "$newbin" 2>/dev/null; then
    warn "写入新二进制失败，更新中止（配置未改动）"
    rm -f "$newbin" 2>/dev/null || true
    return 1
  fi
  if ! mv -f "$newbin" "$BIN_FILE"; then
    warn "替换二进制失败，更新中止（配置未改动）"
    rm -f "$newbin" 2>/dev/null || true
    return 1
  fi
  chmod 755 "$BIN_FILE" 2>/dev/null || true
  if [[ "$RUN_USER" != "root" ]]; then
    chown "$RUN_USER":"$RUN_USER" "$BIN_FILE" 2>/dev/null || true
  fi

  new_ver="$(installed_version)"
  if [[ -z "$new_ver" ]]; then
    warn "新版本二进制无法执行，正在回滚…"
    rollback_binary "$bin_bak" || true
    return 1
  fi
  ok "二进制已更新: ${old_ver:-未知} → ${new_ver}"

  restart_service
  if ! service_is_running; then
    warn "新版本启动失败，正在回滚到原版本…"
    rollback_binary "$bin_bak" || true
    restart_service || true
    warn "已回滚，服务按原版本继续运行；请检查日志: $LOG_FILE"
    return 1
  fi

  if [[ -n "$cfg_bak" ]]; then
    if cmp -s "$CONF_FILE" "$cfg_bak"; then
      ok "配置未被修改（更新前后逐字节一致）: $CONF_FILE"
    else
      warn "检测到配置文件内容发生变化，请人工确认: $CONF_FILE"
    fi
  fi
  ok "更新完成，服务已重启（新版本 ${new_ver}；原二进制备份: $bin_bak）"
  return 0
}

# ---------------------------------------------------------------------------
# 服务托管
# ---------------------------------------------------------------------------
write_systemd_unit() {
  cat > "$SERVICE_UNIT" <<EOF
[Unit]
Description=frp server (frps)
Documentation=https://gofrp.org
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${RUN_USER}
ExecStart=${BIN_FILE} -c ${CONF_FILE}
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ReadWritePaths=${ROOT_DIR}

[Install]
WantedBy=multi-user.target
EOF
  chmod 644 "$SERVICE_UNIT" 2>/dev/null || true
}

write_openrc_script() {
  cat > "$OPENRC_SCRIPT" <<EOF
#!/sbin/openrc-run
name="frps"
description="frp server (frps)"
command="${BIN_FILE}"
command_args="-c ${CONF_FILE}"
command_user="${RUN_USER}"
command_background=true
pidfile="/run/frps.pid"
output_log="${LOG_DIR}/frps.stdout.log"
error_log="${LOG_DIR}/frps.stderr.log"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0

depend() {
    need net
}
EOF
  chmod 755 "$OPENRC_SCRIPT" 2>/dev/null || true
}

start_service() {
  case "$SERVICE_MANAGER" in
    systemd)
      write_systemd_unit
      systemctl daemon-reload || true
      systemctl restart "$FRPS_SERVICE" || true
      sleep 2
      if ! systemctl is-active --quiet "$FRPS_SERVICE"; then
        warn "frps 启动失败，最近日志如下:"
        journalctl -u "$FRPS_SERVICE" -n 30 --no-pager 2>/dev/null || true
        die "服务未运行，请根据上方日志排查"
      fi
      ok "systemd 服务已启动: $FRPS_SERVICE"
      ;;
    openrc)
      write_openrc_script
      rc-service "$FRPS_SERVICE" restart || true
      sleep 2
      if ! rc-service "$FRPS_SERVICE" status >/dev/null 2>&1; then
        warn "frps 启动失败，日志: $LOG_DIR/frps.stderr.log"
        die "服务未运行，请检查日志"
      fi
      ok "OpenRC 服务已启动: $FRPS_SERVICE"
      ;;
    none)
      warn "未检测到 systemd/OpenRC，使用 nohup 后台启动"
      nohup "$BIN_FILE" -c "$CONF_FILE" >> "$LOG_FILE" 2>&1 &
      echo $! > "$ROOT_DIR/frps.pid"
      sleep 2
      if ! kill -0 "$(cat "$ROOT_DIR/frps.pid")" 2>/dev/null; then
        die "frps 启动失败，请查看日志: $LOG_FILE"
      fi
      ok "frps 已以 nohup 方式启动 (PID $(cat "$ROOT_DIR/frps.pid"))"
      warn "该方式无开机自启；建议使用 systemd/OpenRC 环境"
      ;;
  esac
}

stop_service() {
  case "$SERVICE_MANAGER" in
    systemd)
      if [[ -f "$SERVICE_UNIT" ]]; then
        # 仅停止运行，保留开机自启设置（自启由 enable_autostart/disable_autostart 独立控制）
        systemctl stop "$FRPS_SERVICE" >/dev/null 2>&1 || true
      fi
      ;;
    openrc)
      if [[ -f "$OPENRC_SCRIPT" ]]; then
        rc-service "$FRPS_SERVICE" stop >/dev/null 2>&1 || true
      fi
      ;;
    none)
      if [[ -f "$ROOT_DIR/frps.pid" ]]; then
        kill "$(cat "$ROOT_DIR/frps.pid")" >/dev/null 2>&1 || true
      fi
      ;;
  esac
}

restart_service() {
  case "$SERVICE_MANAGER" in
    systemd)
      systemctl daemon-reload || true
      systemctl restart "$FRPS_SERVICE" || true
      ;;
    openrc)
      rc-service "$FRPS_SERVICE" restart || true
      ;;
    none)
      stop_service
      start_service
      return 0
      ;;
  esac
  sleep 1
  if service_is_running; then
    ok "服务已重启 ($SERVICE_MANAGER)"
  else
    warn "服务重启后未处于运行状态，请查看日志"
  fi
}

service_is_running() {
  case "$SERVICE_MANAGER" in
    systemd) systemctl is-active --quiet "$FRPS_SERVICE" 2>/dev/null ;;
    openrc) rc-service "$FRPS_SERVICE" status >/dev/null 2>&1 ;;
    none)
      if [[ -f "$ROOT_DIR/frps.pid" ]] && kill -0 "$(cat "$ROOT_DIR/frps.pid")" 2>/dev/null; then
        return 0
      fi
      return 1
      ;;
    *) return 1 ;;
  esac
}

service_state_text() {
  if service_is_running; then printf 'running'; else printf 'stopped'; fi
}

# ---------------------------------------------------------------------------
# 开机自启
# ---------------------------------------------------------------------------
autostart_is_enabled() { # 返回 0=已开启，1=未开启或当前环境不支持
  case "$SERVICE_MANAGER" in
    systemd)
      command -v systemctl >/dev/null 2>&1 || return 1
      local st=""
      st="$(systemctl is-enabled "$FRPS_SERVICE" 2>/dev/null || true)"
      case "$st" in
        enabled|enabled-runtime|static|indirect|alias) return 0 ;;
      esac
      # 兜底：检查 wants/requires 目录下的启用符号链接
      local d
      for d in /etc/systemd/system/*.wants /etc/systemd/system/*.requires; do
        if [[ -L "$d/$FRPS_SERVICE.service" ]]; then return 0; fi
      done
      return 1
      ;;
    openrc)
      local f
      for f in /etc/runlevels/*/"$FRPS_SERVICE"; do
        if [[ -e "$f" ]]; then return 0; fi
      done
      return 1
      ;;
    *) return 1 ;;
  esac
}

autostart_state_text() {
  case "$SERVICE_MANAGER" in
    systemd|openrc)
      if autostart_is_enabled; then
        printf '已开启（随系统启动自动运行）'
      else
        printf '已关闭（系统启动时不会自动运行）'
      fi
      ;;
    *)
      printf '不支持（当前为 nohup 模式，无服务管理器）'
      ;;
  esac
}

enable_autostart() {
  case "$SERVICE_MANAGER" in
    systemd)
      if [[ ! -f "$SERVICE_UNIT" ]]; then
        warn "systemd 服务定义不存在: $SERVICE_UNIT（请先安装 frps）"
        return 1
      fi
      systemctl daemon-reload >/dev/null 2>&1 || true
      systemctl enable "$FRPS_SERVICE" >/dev/null 2>&1 || true
      if autostart_is_enabled; then
        ok "已开启开机自启 (systemd)"
        return 0
      fi
      warn "开启开机自启失败，请手动执行: systemctl enable $FRPS_SERVICE"
      return 1
      ;;
    openrc)
      if [[ ! -f "$OPENRC_SCRIPT" ]]; then
        warn "OpenRC 服务脚本不存在: $OPENRC_SCRIPT（请先安装 frps）"
        return 1
      fi
      rc-update add "$FRPS_SERVICE" default >/dev/null 2>&1 || true
      if autostart_is_enabled; then
        ok "已开启开机自启 (OpenRC)"
        return 0
      fi
      warn "开启开机自启失败，请手动执行: rc-update add $FRPS_SERVICE default"
      return 1
      ;;
    *)
      warn "当前环境无 systemd/OpenRC，无法配置开机自启"
      return 1
      ;;
  esac
}

disable_autostart() {
  case "$SERVICE_MANAGER" in
    systemd)
      systemctl disable "$FRPS_SERVICE" >/dev/null 2>&1 || true
      if autostart_is_enabled; then
        warn "关闭开机自启失败，请手动执行: systemctl disable $FRPS_SERVICE"
        return 1
      fi
      ok "已关闭开机自启 (systemd)"
      return 0
      ;;
    openrc)
      rc-update del "$FRPS_SERVICE" default >/dev/null 2>&1 || true
      if autostart_is_enabled; then
        warn "关闭开机自启失败，请手动执行: rc-update del $FRPS_SERVICE default"
        return 1
      fi
      ok "已关闭开机自启 (OpenRC)"
      return 0
      ;;
    *)
      warn "当前环境无 systemd/OpenRC，无法配置开机自启"
      return 1
      ;;
  esac
}

toggle_autostart() { # 在面板中切换自启状态
  if autostart_is_enabled; then
    disable_autostart
  else
    enable_autostart
  fi
}

# ---------------------------------------------------------------------------
# 卸载
# ---------------------------------------------------------------------------
do_uninstall() {
  log "开始卸载 frps ..."
  stop_service
  disable_autostart >/dev/null 2>&1 || true
  rm -f "$SERVICE_UNIT" "$OPENRC_SCRIPT"
  if [[ "$SERVICE_MANAGER" == "systemd" ]]; then
    systemctl daemon-reload 2>/dev/null || true
  fi
  rm -rf "$ROOT_DIR"
  rm -f "$STATE_FILE"
  if [[ "$RUN_USER" != "root" ]] && id -u "$RUN_USER" >/dev/null 2>&1; then
    log "运行用户 $RUN_USER 保留未删除（如需删除: userdel $RUN_USER）"
  fi
  ok "卸载完成（快捷命令 $FRP_COMMAND 保留，可再次使用 frp 重装）"
}

# ---------------------------------------------------------------------------
# 状态 / 结果展示
# ---------------------------------------------------------------------------
show_status() {
  printf '\n%s==================== frps 状态 ====================%s\n' "$C_BLD" "$C_RST"
  if [[ ! -f "$CONF_FILE" ]]; then
    printf '  尚未安装（配置文件不存在: %s）\n' "$CONF_FILE"
    printf '%s====================================================%s\n' "$C_BLD" "$C_RST"
    return 0
  fi
  printf '  %-16s: %s\n' "安装目录" "$ROOT_DIR"
  printf '  %-16s: %s\n' "服务状态" "$(service_state_text)"
  printf '  %-16s: %s\n' "开机自启" "$(autostart_state_text)"
  local sub_host
  sub_host="$(extract_toml_raw "$CONF_FILE" subdomainHost || true)"
  printf '  %-16s: %s\n' "frpc 端口" "$BIND_PORT"
  printf '  %-16s: %s\n' "泛域名后缀" "${sub_host:-未启用}"
  case "$WEB_ADDR" in
    127.0.0.1|localhost|::1) printf '  %-16s: http://%s:%s（仅本机）\n' "管理后台" "$WEB_ADDR" "$WEB_PORT" ;;
    *)                       printf '  %-16s: http://%s:%s\n' "管理后台" "$WEB_ADDR" "$WEB_PORT" ;;
  esac
  printf '  %-16s: %s\n' "管理账户" "$ADMIN_USER"
  printf '  %-16s: %s\n' "运行用户" "$RUN_USER"

  # 防火墙放行检查：端口取自 bindPort，与安装时的自动放行保持一致
  local fw_state fw_text
  fw_state="$(ufw_rule_state "$BIND_PORT" tcp)"
  case "$fw_state" in
    allowed)  fw_text="已放行（ufw allow ${BIND_PORT}/tcp）" ;;
    denied)   fw_text="已被拒绝（存在 deny/reject 规则，需调整）" ;;
    missing)  fw_text="未放行（建议 ufw allow ${BIND_PORT}/tcp）" ;;
    inactive) fw_text="ufw 未启用（规则启用后生效）" ;;
    *)        fw_text="无法读取 ufw 状态（未安装或需 root），请用云安全组放行 ${BIND_PORT}/tcp" ;;
  esac
  printf '  %-16s: %s\n' "ufw 端口放行" "$fw_text"
  if [[ "$(extract_toml_raw "$CONF_FILE" transport.tls.force)" == "true" ]]; then
    printf '  %-16s: %s\n' "强制 TLS" "已开启（仅接受 TLS 连接）"
  else
    printf '  %-16s: %s\n' "强制 TLS" "已关闭"
  fi
  printf '  %-16s: %s\n' "配置文件" "$CONF_FILE"
  printf '  %-16s: %s\n' "日志文件" "$LOG_FILE"
  printf '  %-16s: %s\n' "服务管理" "$SERVICE_MANAGER"
  printf '%s====================================================%s\n' "$C_BLD" "$C_RST"
}

print_result() {
  local pub_ip=""
  pub_ip="$(fetch_stdout "https://api.ipify.org" 2>/dev/null || true)"
  if [[ -z "$pub_ip" ]]; then pub_ip="<服务器公网IP>"; fi

  local port_extra="" fw_extra=""
  if [[ -n "$VHOST_HTTP_PORT" ]];  then port_extra+="【HTTP 虚拟主机】vhostHTTPPort: $VHOST_HTTP_PORT"$'\n'; fi
  if [[ -n "$VHOST_HTTPS_PORT" ]]; then port_extra+="【HTTPS 虚拟主机】vhostHTTPSPort: $VHOST_HTTPS_PORT"$'\n'; fi
  if [[ -n "$KCP_PORT" ]];  then port_extra+="【KCP 接入】kcpBindPort: $KCP_PORT (UDP)"$'\n'; fw_extra+=" $KCP_PORT/udp"; fi
  if [[ -n "$QUIC_PORT" ]]; then port_extra+="【QUIC 接入】quicBindPort: $QUIC_PORT (UDP)"$'\n'; fw_extra+=" $QUIC_PORT/udp"; fi
  if [[ -n "$SUBDOMAIN_HOST" ]]; then port_extra+="【泛域名后缀】subdomainHost: $SUBDOMAIN_HOST"$'\n'; fi
  local fw_line=""
  if [[ -n "$fw_extra" ]]; then fw_line="（另需放行:$fw_extra）"; fi

  # Dashboard 访问地址：addr 为回环时提示仅本机可达，全地址时展示公网 IP
  local dash_url="" dash_hint=""
  case "$WEB_ADDR" in
    127.0.0.1|localhost|::1)
      dash_url="http://${WEB_ADDR}:${WEB_PORT}"
      dash_hint="（默认仅本机可访问：可用 SSH 隧道 ssh -L ${WEB_PORT}:127.0.0.1:${WEB_PORT} root@服务器，或经反向代理端口访问）"
      ;;
    0.0.0.0|"")
      dash_url="http://${pub_ip}:${WEB_PORT}"
      ;;
    *)
      dash_url="http://${WEB_ADDR}:${WEB_PORT}"
      ;;
  esac

  echo
  printf '%s============================================================%s\n' "$C_BLD" "$C_RST"
  printf '%s frps 安装完成 %s\n' "$C_BLD" "$C_RST"
  printf '%s============================================================%s\n' "$C_BLD" "$C_RST"
  cat <<EOF
安装根目录 : $ROOT_DIR
配置文件   : $CONF_FILE
日志文件   : $LOG_FILE
二进制     : $BIN_FILE
服务名     : $FRPS_SERVICE ($SERVICE_MANAGER)
运行用户   : $RUN_USER

【服务端口】frpc 连接端口: $BIND_PORT
${port_extra}【管理后台】${dash_url}${dash_hint}
   登录账户 : $ADMIN_USER
   登录密码 : $ADMIN_PASSWORD
【连接 token】frpc 端 auth.token 必须一致:
   $AUTH_TOKEN

【frpc 客户端配置示例】
   serverAddr = "${pub_ip}"
   serverPort = ${BIND_PORT}
   auth.method = "token"
   auth.token = "${AUTH_TOKEN}"
   transport.tls.enable = true

【服务管理】
EOF
  case "$SERVICE_MANAGER" in
    systemd)
      printf '   systemctl status|restart|stop %s\n' "$FRPS_SERVICE"
      printf '   journalctl -u %s -f\n' "$FRPS_SERVICE"
      ;;
    openrc)
      printf '   rc-service %s status|restart|stop\n' "$FRPS_SERVICE"
      ;;
    *)
      printf '   kill $(cat %s/frps.pid)  # 停止\n' "$ROOT_DIR"
      ;;
  esac
  printf '   开机自启: %s\n' "$(autostart_state_text)"
  cat <<EOF
   查看日志: tail -f $LOG_FILE
   操作面板: 输入 frp 即可呼出（或 sudo bash $SCRIPT_NAME）

【安全提示】
   1. 请立即妥善保存上面的密码与 token，重复安装时如需保留请使用相同参数。
   2. 云厂商安全组 / 防火墙需放行端口: $BIND_PORT/tcp${fw_line}
       （Dashboard 端口 $WEB_PORT 建议仅对可信 IP 开放，不要对公网全开）。
   3. Dashboard 默认仅监听 127.0.0.1（仅本机）。如需公网访问，请通过反向代理端口映射，
     或手动把 webServer.addr 改为 0.0.0.0 并用安全组限制来源 IP。
   4. 生产环境建议设置 --checksum 校验安装包，并定期升级 frp 版本。
EOF

  if ufw_present; then
    case "$(ufw_rule_state "$BIND_PORT" tcp)" in
      allowed)  printf '   ufw 放行状态: 已放行 %s/tcp（与 bindPort 一致）\n' "$BIND_PORT" ;;
      denied)   printf '   ufw 放行状态: 存在拒绝规则，请手动调整 %s/tcp\n' "$BIND_PORT" ;;
      inactive) printf '   ufw 放行状态: ufw 当前未启用，规则将在启用后生效\n' ;;
      unavailable) printf '   ufw 放行状态: 无法读取（需 root 权限）\n' ;;
      *)        printf '   ufw 放行状态: 未放行，请执行 ufw allow %s/tcp\n' "$BIND_PORT" ;;
    esac
  fi

  if [[ "$TLS_FORCE" == "true" ]]; then
    cat <<EOF

【TLS 强制已开启】transport.tls.force = true
   - frps 仅接受 TLS 加密的 frpc 连接，明文连接会被立即拒绝；
   - frpc 需 transport.tls.enable = true（v0.50.0 起默认开启）；
   - 自签证书场景 frpc 默认不校验证书；若 frps 配置了 transport.tls.trustedCaFile，
     frpc 必须提供由该 CA 签发的 certificate，否则握手失败；
   - 该开关只影响 frpc↔frps 的控制/数据连接，不影响 vhost 代理业务流量与 Dashboard。
EOF
  fi
}

# ---------------------------------------------------------------------------
# 状态文件 / 现有配置读取
# ---------------------------------------------------------------------------
save_state() {
  mkdir -p "$(dirname "$STATE_FILE")"
  cat > "$STATE_FILE" <<EOF
ROOT_DIR="${ROOT_DIR}"
RUN_USER="${RUN_USER}"
SERVICE_MANAGER="${SERVICE_MANAGER}"
EOF
  chmod 600 "$STATE_FILE" 2>/dev/null || true
}

load_state() {
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    . "$STATE_FILE" 2>/dev/null || true
  fi
}

load_current_config() {
  load_state
  ROOT_DIR="${ROOT_DIR:-$DEFAULT_ROOT_DIR}"
  RUN_USER="${RUN_USER:-$DEFAULT_RUN_USER}"
  setup_paths
  if [[ -f "$CONF_FILE" ]]; then
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" bindPort)"              BIND_PORT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" webServer.port)"        WEB_PORT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" webServer.addr)"        WEB_ADDR
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" webServer.user)"        ADMIN_USER
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" webServer.password)"    ADMIN_PASSWORD
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" auth.token)"            AUTH_TOKEN
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" log.maxDays)"           LOG_MAX_DAYS
    local tls_v; tls_v="$(extract_toml_raw "$CONF_FILE" transport.tls.force)"
    if [[ "$tls_v" == "true" ]]; then TLS_FORCE=true; else TLS_FORCE=false; fi
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" vhostHTTPPort)"         VHOST_HTTP_PORT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" vhostHTTPSPort)"        VHOST_HTTPS_PORT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" kcpBindPort)"           KCP_PORT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" quicBindPort)"          QUIC_PORT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" subdomainHost)"         SUBDOMAIN_HOST
    local mux_v; mux_v="$(extract_toml_raw "$CONF_FILE" transport.tcpMux)"
    case "$mux_v" in true|false) TCP_MUX="$mux_v" ;; esac
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" transport.maxPoolCount)"                MAX_POOL_COUNT
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" transport.tcpMuxKeepaliveInterval)"     TCP_MUX_KEEPALIVE_INTERVAL
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" transport.tcpKeepalive)"                TCP_KEEPALIVE
    set_if_nonempty "$(extract_toml_raw "$CONF_FILE" transport.heartbeatTimeout)"            HEARTBEAT_TIMEOUT
  fi
  apply_defaults
}

# ---------------------------------------------------------------------------
# 默认值 / 安装执行
# ---------------------------------------------------------------------------
apply_defaults() {
  ROOT_DIR="${ROOT_DIR:-$DEFAULT_ROOT_DIR}"
  FRP_VERSION="${FRP_VERSION:-$DEFAULT_VERSION}"
  BIND_PORT="${BIND_PORT:-$DEFAULT_BIND_PORT}"
  WEB_PORT="${WEB_PORT:-$DEFAULT_WEB_PORT}"
  WEB_ADDR="${WEB_ADDR:-$DEFAULT_WEB_ADDR}"
  ADMIN_USER="${ADMIN_USER:-$DEFAULT_ADMIN_USER}"
  LOG_MAX_DAYS="${LOG_MAX_DAYS:-$DEFAULT_LOG_MAX_DAYS}"
  TCP_MUX="${TCP_MUX:-$DEFAULT_TCP_MUX}"
  MAX_POOL_COUNT="${MAX_POOL_COUNT:-$DEFAULT_MAX_POOL_COUNT}"
  TCP_MUX_KEEPALIVE_INTERVAL="${TCP_MUX_KEEPALIVE_INTERVAL:-$DEFAULT_TCP_MUX_KEEPALIVE_INTERVAL}"
  TCP_KEEPALIVE="${TCP_KEEPALIVE:-$DEFAULT_TCP_KEEPALIVE}"
  HEARTBEAT_TIMEOUT="${HEARTBEAT_TIMEOUT:-$DEFAULT_HEARTBEAT_TIMEOUT}"
  RUN_USER="${RUN_USER:-$DEFAULT_RUN_USER}"
  DOWNLOAD_BASE="${DOWNLOAD_BASE:-$DEFAULT_DOWNLOAD_BASE}"
  DOWNLOAD_BASE="${DOWNLOAD_BASE%/}"
}

apply_install() {
  detect_arch
  detect_service_manager
  apply_defaults
  setup_layout
  log "系统: $(detect_os) | 架构: $ARCH | 服务管理: $SERVICE_MANAGER"

  ensure_dependencies
  ensure_run_user
  prepare_secrets
  validate_values

  # 记录变更前的 bindPort，用于提示旧防火墙规则
  local old_bind=""
  if [[ -f "$CONF_FILE" ]]; then old_bind="$(extract_toml_raw "$CONF_FILE" bindPort)"; fi

  install_binary
  write_config
  fix_permissions
  sync_firewall_bindport "$old_bind"
  start_service
  if [[ "$SERVICE_MANAGER" == "none" ]]; then
    warn "当前环境无 systemd/OpenRC，无法配置开机自启（nohup 模式）"
  elif ! enable_autostart; then
    warn "开机自启未配置成功；安装完成后可在面板【3) 查看配置与运行状态】中查看状态并重新开启"
  fi
  save_state
  install_frp_command
  print_result
}

# ---------------------------------------------------------------------------
# 交互采集
# ---------------------------------------------------------------------------
ask_note() { # 打印参数备注（说明该项的作用与含义）
  local note="${1:-}"
  [[ -n "$note" ]] || return 0
  printf '    %s备注%s: %s\n' "$C_BLU" "$C_RST" "$note" >&2
}

ask_field() { # $1=label $2=default $3=check_fn $4=note
  local label="$1" def="$2" checkfn="${3:-}" note="${4:-}" val
  ask_note "$note"
  while true; do
    if [[ -n "$def" ]]; then
      printf '%s%s%s [默认: %s%s%s]: ' \
        "$C_BLD" "$label" "$C_RST" "$C_GRN" "$def" "$C_RST" >&2
    else
      printf '%s%s%s: ' "$C_BLD" "$label" "$C_RST" >&2
    fi
    IFS= read -r val || true
    if [[ -z "$val" ]]; then val="$def"; fi
    if [[ -z "$val" ]]; then
      printf '%s✗ 不能为空%s\n' "$C_RED" "$C_RST" >&2
      continue
    fi
    if [[ -n "$checkfn" ]]; then
      if "$checkfn" "$val"; then
        :
      else
        printf '%s✗ %s%s\n' "$C_RED" "$CHECK_ERR" "$C_RST" >&2
        continue
      fi
    fi
    FIELD_VALUE="$val"
    return 0
  done
}

ask_optional_port() { # $1=label $2=当前值 $3=note；回车=保持/不启用，输入 0 关闭
  local label="$1" cur="$2" note="${3:-}" val
  ask_note "$note"
  while true; do
    if [[ -n "$cur" ]]; then
      printf '%s%s%s [当前: %s%s%s，回车保持 / 输入 0 关闭]: ' \
        "$C_BLD" "$label" "$C_RST" "$C_GRN" "$cur" "$C_RST" >&2
    else
      printf '%s%s%s [回车=不启用]: ' "$C_BLD" "$label" "$C_RST" >&2
    fi
    IFS= read -r val || true
    if [[ -z "$val" ]]; then FIELD_VALUE="$cur"; return 0; fi
    if [[ "$val" == "0" ]]; then FIELD_VALUE=""; return 0; fi
    if check_port "$val"; then FIELD_VALUE="$val"; return 0; fi
    printf '%s✗ %s%s\n' "$C_RED" "$CHECK_ERR" "$C_RST" >&2
  done
}

ask_optional_text() { # $1=label $2=当前值 $3=check_fn $4=note；回车=保持/留空，输入 - 清空
  local label="$1" cur="${2:-}" checkfn="${3:-}" note="${4:-}" val
  ask_note "$note"
  while true; do
    if [[ -n "$cur" ]]; then
      printf '%s%s%s [当前: %s%s%s，回车保持 / 输入 - 清空]: ' \
        "$C_BLD" "$label" "$C_RST" "$C_GRN" "$cur" "$C_RST" >&2
    else
      printf '%s%s%s [回车=留空，不启用]: ' "$C_BLD" "$label" "$C_RST" >&2
    fi
    IFS= read -r val || true
    if [[ -z "$val" ]]; then FIELD_VALUE="$cur"; return 0; fi
    if [[ "$val" == "-" ]]; then FIELD_VALUE=""; return 0; fi
    if [[ -z "$checkfn" ]] || "$checkfn" "$val"; then FIELD_VALUE="$val"; return 0; fi
    printf '%s✗ %s%s\n' "$C_RED" "$CHECK_ERR" "$C_RST" >&2
    printf '请重新输入: ' >&2
  done
}

ask_bool() { # $1=label $2=当前值(true/false) $3=note；回车保持默认
  local label="$1" cur="${2:-false}" note="${3:-}" def ans
  ask_note "$note"
  if [[ "$cur" == "true" ]]; then def="Y"; else def="N"; fi
  while true; do
    printf '%s%s%s [y/n，回车=%s]: ' "$C_BLD" "$label" "$C_RST" "$def" >&2
    IFS= read -r ans || true
    if [[ -z "$ans" ]]; then ans="$def"; fi
    case "$ans" in
      y|Y|yes|YES) FIELD_VALUE="true";  return 0 ;;
      n|N|no|NO)   FIELD_VALUE="false"; return 0 ;;
      *) printf '%s✗ 请输入 y 或 n%s\n' "$C_RED" "$C_RST" >&2 ;;
    esac
  done
}

ask_token() { # $1=当前 token $2=note
  # 两种模式：1) 自动生成（默认） 2) 手动填写；已有 token 时额外提供 3) 保留当前值
  local cur="${1:-}" note="${2:-}" val mode="" len n i default_mode="auto" mark_keep=""
  ask_note "$note"

  if [[ -n "$cur" ]]; then
    default_mode="keep"   # 已存在 token 时默认保留，避免误换掉正在使用的 token
    mark_keep="（默认）"
  fi

  printf '\n%s【frpc 连接 token（auth.token）设置】%s\n' "$C_BLD" "$C_RST" >&2
  if [[ -n "$cur" ]]; then
    printf '  当前 token    : %s\n' "$(mask_secret "$cur")" >&2
  else
    printf '  当前 token    : 无（将自动生成或手动填写）\n' >&2
  fi

  # ---------------- 1) 选择模式 ----------------
  if [[ -n "$cur" ]]; then
    printf '  1) 自动生成随机 token\n' >&2
    printf '  2) 手动填写 token\n' >&2
    printf '  3) 保留当前 token%s\n' "$mark_keep" >&2
    printf '  请选择模式 [1/2/3，回车=3 保留当前值]: ' >&2
  else
    printf '  1) 自动生成随机 token（默认）\n' >&2
    printf '  2) 手动填写 token\n' >&2
    printf '  请选择模式 [1/2，回车=1 自动生成]: ' >&2
  fi
  while true; do
    IFS= read -r val || true
    if [[ -z "$val" ]]; then
      if [[ "$default_mode" == "keep" ]]; then val=3; else val=1; fi
    fi
    case "$val" in
      1) mode="auto"; break ;;
      2) mode="manual"; break ;;
      3)
        if [[ -n "$cur" ]]; then
          AUTH_TOKEN="$cur"
          printf '  %s✓ 已保留当前 token（长度 %d）%s\n' "$C_GRN" "${#AUTH_TOKEN}" "$C_RST" >&2
          return 0
        fi
        printf '  %s✗ 当前没有可保留的 token，请输入 1 或 2%s\n' "$C_RED" "$C_RST" >&2
        ;;
      *)
        printf '  %s✗ 无效选择，请输入 1、2%s\n' "$C_RED" "$C_RST" >&2
        ;;
    esac
    printf '  请重新选择: ' >&2
  done

  # ---------------- 2) 手动填写 ----------------
  if [[ "$mode" == "manual" ]]; then
    while true; do
      if [[ -n "$cur" ]]; then
        printf '  请输入 token（%d-%d 位，不能含双引号或反斜杠；回车=保留当前值）: ' \
          "$TOKEN_MIN_LEN" "$TOKEN_MAX_LEN" >&2
      else
        printf '  请输入 token（%d-%d 位，不能含双引号或反斜杠）: ' \
          "$TOKEN_MIN_LEN" "$TOKEN_MAX_LEN" >&2
      fi
      IFS= read -r val || true
      if [[ -z "$val" ]]; then
        if [[ -n "$cur" ]]; then
          AUTH_TOKEN="$cur"
          printf '  %s✓ 已保留当前 token（长度 %d）%s\n' "$C_GRN" "${#AUTH_TOKEN}" "$C_RST" >&2
          return 0
        fi
        printf '  %s✗ token 不能为空%s\n' "$C_RED" "$C_RST" >&2
        continue
      fi
      if check_token "$val"; then
        AUTH_TOKEN="$val"
        printf '  %s✓ 已采用手动填写的 token（长度 %d）%s\n' "$C_GRN" "${#AUTH_TOKEN}" "$C_RST" >&2
        return 0
      fi
      printf '  %s✗ %s%s\n' "$C_RED" "$CHECK_ERR" "$C_RST" >&2
    done
  fi

  # ---------------- 3) 自动生成：选择长度 ----------------
  printf '\n  自动生成模式：请选择 token 长度\n' >&2
  for i in "${!TOKEN_LEN_CHOICES[@]}"; do
    len="${TOKEN_LEN_CHOICES[$i]}"
    if (( len == DEFAULT_TOKEN_LEN )); then
      printf '    %d) %d 位（默认）\n' "$((i + 1))" "$len" >&2
    else
      printf '    %d) %d 位\n' "$((i + 1))" "$len" >&2
    fi
  done
  printf '    也可直接输入 %d-%d 之间的长度值（如 48）\n' "$TOKEN_MIN_LEN" "$TOKEN_MAX_LEN" >&2
  if ! command -v openssl >/dev/null 2>&1; then
    printf '  %s提示：未检测到 openssl，将改用 /dev/urandom 生成等长随机串%s\n' "$C_YEL" "$C_RST" >&2
  fi

  while true; do
    printf '  请选择长度 [回车=%d 位]: ' "$DEFAULT_TOKEN_LEN" >&2
    IFS= read -r val || true
    if [[ -z "$val" ]]; then
      len="$DEFAULT_TOKEN_LEN"
      break
    fi
    if [[ "$val" =~ ^[0-9]+$ ]]; then
      n=$((10#$val))
      # 先按菜单序号解析（1 -> 8 位 ... 5 -> 128 位）
      if (( n >= 1 && n <= ${#TOKEN_LEN_CHOICES[@]} )); then
        len="${TOKEN_LEN_CHOICES[$((n - 1))]}"
        break
      fi
      # 再按直接输入的长度值解析
      if check_token_length "$val"; then
        len="$n"
        break
      fi
    else
      CHECK_ERR="请输入序号 1-${#TOKEN_LEN_CHOICES[@]}，或 ${TOKEN_MIN_LEN}-${TOKEN_MAX_LEN} 之间的长度数字"
    fi
    printf '  %s✗ %s%s\n' "$C_RED" "$CHECK_ERR" "$C_RST" >&2
  done

  # ---------------- 4) 生成并校验长度 ----------------
  if ! gen_token_checked "$len"; then
    printf '  %s✗ %s，改用默认 %d 位重试%s\n' "$C_RED" "$CHECK_ERR" "$DEFAULT_TOKEN_LEN" "$C_RST" >&2
    len="$DEFAULT_TOKEN_LEN"
    gen_token_checked "$len" || die "token 生成失败：$CHECK_ERR"
  fi
  AUTH_TOKEN="$GEN_TOKEN"

  if (( ${#AUTH_TOKEN} != len )); then
    die "token 长度校验失败：期望 ${len} 位，实际 ${#AUTH_TOKEN} 位"
  fi
  if ! check_token "$AUTH_TOKEN"; then
    die "token 校验失败：$CHECK_ERR"
  fi

  printf '  %s✓ 已自动生成 token：长度 %d 位（已校验与所选长度一致），掩码 %s****%s%s\n' \
    "$C_GRN" "${#AUTH_TOKEN}" "${AUTH_TOKEN:0:2}" "${AUTH_TOKEN: -2}" "$C_RST" >&2
}

# 传输层参数展示：$1..$5 为要展示的取值
print_transport_items() {
  local mux="${1:-未配置}" pool="${2:-未配置}" mka="${3:-未配置}" ka="${4:-未配置}" hb="${5:-未配置}"
  printf '  %s%s%s = %s%s%s\n' "$C_BLD" "transport.tcpMux" "$C_RST" "$C_GRN" "$mux" "$C_RST"
  printf '      含义: TCP 多路复用，多个代理的数据流复用同一条 TCP 连接；true 省连接数，false 每个代理独立建连\n'
  printf '  %s%s%s = %s%s%s\n' "$C_BLD" "transport.maxPoolCount" "$C_RST" "$C_GRN" "$pool" "$C_RST"
  printf '      含义: 每个代理在服务端预建的连接池上限，用于减少频繁建连开销（≥0）\n'
  printf '  %s%s%s = %s%s%s\n' "$C_BLD" "transport.tcpMuxKeepaliveInterval" "$C_RST" "$C_GRN" "$mka" "$C_RST"
  printf '      含义: 多路复用连接的保活探测间隔（秒），0 表示不探测\n'
  printf '  %s%s%s = %s%s%s\n' "$C_BLD" "transport.tcpKeepalive" "$C_RST" "$C_GRN" "$ka" "$C_RST"
  printf '      含义: frpc↔frps 连接的 TCP keepalive 间隔（秒），-1 表示禁用\n'
  printf '  %s%s%s = %s%s%s\n' "$C_BLD" "transport.heartbeatTimeout" "$C_RST" "$C_GRN" "$hb" "$C_RST"
  printf '      含义: 心跳超时（秒），超过该时长未收到心跳即断开连接，-1 表示禁用\n'
}

show_transport_defaults() { # 安装流程：展示标准默认值，并提示现有配置差异
  printf '\n%s【传输层参数设置】直接回车 = 采用下列默认值%s\n' "$C_BLD" "$C_RST"
  print_transport_items "$DEFAULT_TCP_MUX" "$DEFAULT_MAX_POOL_COUNT" \
    "$DEFAULT_TCP_MUX_KEEPALIVE_INTERVAL" "$DEFAULT_TCP_KEEPALIVE" "$DEFAULT_HEARTBEAT_TIMEOUT"
  local diff=""
  if [[ "$TCP_MUX" != "$DEFAULT_TCP_MUX" ]]; then diff+=" tcpMux=$TCP_MUX"; fi
  if [[ "$MAX_POOL_COUNT" != "$DEFAULT_MAX_POOL_COUNT" ]]; then diff+=" maxPoolCount=$MAX_POOL_COUNT"; fi
  if [[ "$TCP_MUX_KEEPALIVE_INTERVAL" != "$DEFAULT_TCP_MUX_KEEPALIVE_INTERVAL" ]]; then
    diff+=" tcpMuxKeepaliveInterval=$TCP_MUX_KEEPALIVE_INTERVAL"
  fi
  if [[ "$TCP_KEEPALIVE" != "$DEFAULT_TCP_KEEPALIVE" ]]; then diff+=" tcpKeepalive=$TCP_KEEPALIVE"; fi
  if [[ "$HEARTBEAT_TIMEOUT" != "$DEFAULT_HEARTBEAT_TIMEOUT" ]]; then diff+=" heartbeatTimeout=$HEARTBEAT_TIMEOUT"; fi
  if [[ -n "$diff" ]]; then
    printf '\n%s提示：检测到现有配置为%s；回车将恢复为标准默认值，如需保留请手动输入对应数值。%s\n' \
      "$C_YEL" "$diff" "$C_RST" >&2
  fi
}

show_transport_current() { # 面板：展示当前生效值
  printf '\n%s【传输层参数】当前值（回车保持）%s\n' "$C_BLD" "$C_RST"
  print_transport_items "$TCP_MUX" "$MAX_POOL_COUNT" \
    "$TCP_MUX_KEEPALIVE_INTERVAL" "$TCP_KEEPALIVE" "$HEARTBEAT_TIMEOUT"
}

ask_transport_params() { # 安装流程：回车 = 标准默认值
  show_transport_defaults
  printf '\n'
  ask_bool "transport.tcpMux（TCP 多路复用）" "$DEFAULT_TCP_MUX"; TCP_MUX="$FIELD_VALUE"
  ask_field "transport.maxPoolCount（每代理连接池上限）" "$DEFAULT_MAX_POOL_COUNT" check_uint
  MAX_POOL_COUNT="$FIELD_VALUE"
  ask_field "transport.tcpMuxKeepaliveInterval（秒）" "$DEFAULT_TCP_MUX_KEEPALIVE_INTERVAL" check_uint
  TCP_MUX_KEEPALIVE_INTERVAL="$FIELD_VALUE"
  ask_field "transport.tcpKeepalive（秒，-1 禁用）" "$DEFAULT_TCP_KEEPALIVE" check_seconds
  TCP_KEEPALIVE="$FIELD_VALUE"
  ask_field "transport.heartbeatTimeout（秒，-1 禁用）" "$DEFAULT_HEARTBEAT_TIMEOUT" check_seconds
  HEARTBEAT_TIMEOUT="$FIELD_VALUE"
}

ask_transport_params_current() { # 面板：回车保持当前值
  show_transport_current
  printf '\n'
  ask_bool "transport.tcpMux（TCP 多路复用）" "$TCP_MUX"; TCP_MUX="$FIELD_VALUE"
  ask_field "transport.maxPoolCount（每代理连接池上限）" "$MAX_POOL_COUNT" check_uint
  MAX_POOL_COUNT="$FIELD_VALUE"
  ask_field "transport.tcpMuxKeepaliveInterval（秒）" "$TCP_MUX_KEEPALIVE_INTERVAL" check_uint
  TCP_MUX_KEEPALIVE_INTERVAL="$FIELD_VALUE"
  ask_field "transport.tcpKeepalive（秒，-1 禁用）" "$TCP_KEEPALIVE" check_seconds
  TCP_KEEPALIVE="$FIELD_VALUE"
  ask_field "transport.heartbeatTimeout（秒，-1 禁用）" "$HEARTBEAT_TIMEOUT" check_seconds
  HEARTBEAT_TIMEOUT="$FIELD_VALUE"
}

collect_config() {
  local def_pass
  def_pass="${ADMIN_PASSWORD:-$(gen_password)}"

  ask_field "安装根目录" "$ROOT_DIR" check_path \
    "frps 的程序、配置与日志都放在该目录下（含 conf/ logs/ bin/），非必要不建议修改"
  ROOT_DIR="$FIELD_VALUE"
  ask_field "frp 版本 (latest 或 vX.Y.Z)" "$FRP_VERSION" check_version \
    "要安装的 frp 版本，latest = 上游最新稳定版；填 vX.Y.Z 可固定版本，便于复现与回滚"
  FRP_VERSION="$FIELD_VALUE"
  ask_field "frpc 连接端口 (bindPort)" "$BIND_PORT" check_port \
    "frps 的主服务端口，frpc 客户端通过它登录并建立隧道，必须对 frpc 可达；修改后自动同步 ufw 放行规则"
  BIND_PORT="$FIELD_VALUE"
  ask_field "管理后台端口 (webServer.port)" "$WEB_PORT" check_webport \
    "Dashboard 与 API 的监听端口，建议只对可信 IP 开放；不能与 bindPort 相同，否则端口冲突"
  WEB_PORT="$FIELD_VALUE"
  ask_field "管理后台监听地址" "$WEB_ADDR" check_addr \
    "Dashboard 绑定地址，默认 127.0.0.1 仅本机可访问（推荐，配合 SSH 隧道或反向代理）；如需公网访问可通过反向代理端口映射实现，或改为 0.0.0.0（须用安全组限制来源 IP）"
  WEB_ADDR="$FIELD_VALUE"
  ask_field "管理后台登录账户" "$ADMIN_USER" check_username \
    "Dashboard 登录用户名，字母或下划线开头，3-32 位，仅允许字母/数字/下划线/连字符"
  ADMIN_USER="$FIELD_VALUE"
  ask_field "管理后台登录密码（回车使用自动生成的强密码，最低 8 位）" "$def_pass" check_password \
    "Dashboard 登录密码，至少 8 位且包含大写/小写/数字/特殊字符中 3 类；直接回车由脚本随机生成"
  ADMIN_PASSWORD="$FIELD_VALUE"
  ask_field "服务运行用户（root 表示用 root 运行）" "$RUN_USER" check_runuser \
    "frps 进程的运行身份，非 root 用户可缩小服务被攻破后的影响范围；填 root 表示以 root 运行"
  RUN_USER="$FIELD_VALUE"
  ask_optional_port "HTTP 虚拟主机端口 (vhostHTTPPort)" "$VHOST_HTTP_PORT" \
    "HTTP 类型代理的入口端口，按请求 Host 路由到不同 frpc；不启用则留空；不能与 HTTPS 虚拟主机端口相同"
  VHOST_HTTP_PORT="$FIELD_VALUE"
  ask_optional_port "HTTPS 虚拟主机端口 (vhostHTTPSPort)" "$VHOST_HTTPS_PORT" \
    "HTTPS 类型代理的入口端口，按 TLS SNI 路由；frps 不解密，证书在 frpc 后端；不启用则留空"
  VHOST_HTTPS_PORT="$FIELD_VALUE"
  ask_optional_port "KCP 接入端口 (kcpBindPort)" "$KCP_PORT" \
    "KCP 协议接入端口（UDP），frpc 用 transport.protocol=kcp 时使用；不启用则留空"
  KCP_PORT="$FIELD_VALUE"
  ask_optional_port "QUIC 接入端口 (quicBindPort)" "$QUIC_PORT" \
    "QUIC 协议接入端口（UDP，自带 TLS 1.3 加密），frpc 用 transport.protocol=quic 时使用；不启用则留空"
  QUIC_PORT="$FIELD_VALUE"
  ask_optional_text "泛域名后缀 (subdomainHost)" "$SUBDOMAIN_HOST" check_subdomain_host \
    "泛域名解析后缀，仅在 frpc 使用 subdomain 时生效：例如填 example.com，frpc 配 subdomain=a 即可通过 a.example.com 访问；需要 vhostHTTPPort/vhostHTTPSPort 已启用，不使用泛域名请直接回车留空"
  SUBDOMAIN_HOST="$FIELD_VALUE"
  ask_transport_params
  ask_token "$AUTH_TOKEN" \
    "frpc 与服务端共用的连接密钥（auth.token），所有客户端一致；泄露等于 frps 可被随意接入，建议 32 位以上随机串"
  ask_bool "是否强制 frpc 使用 TLS (transport.tls.force)" "$TLS_FORCE" \
    "开启后 frps 仅接受 TLS 加密连接，明文或降级连接会被拒绝（要求 frpc 侧 transport.tls.enable = true）"
  TLS_FORCE="$FIELD_VALUE"
  TLS_FORCE_GIVEN=true
}

show_summary() {
  printf '\n%s==================== 安装配置确认 ====================%s\n' "$C_BLD" "$C_RST"
  printf '  %-18s: %s\n' "安装根目录"   "$ROOT_DIR"
  printf '  %-18s: %s\n' "frp 版本"     "$FRP_VERSION"
  printf '  %-18s: %s\n' "frpc 连接端口" "$BIND_PORT"
  printf '  %-18s: %s\n' "管理后台端口" "$WEB_PORT"
  case "$WEB_ADDR" in
    127.0.0.1|localhost|::1) printf '  %-18s: %s（仅本机可访问）\n' "管理后台地址" "$WEB_ADDR" ;;
    *)                       printf '  %-18s: %s\n' "管理后台地址" "$WEB_ADDR" ;;
  esac
  printf '  %-18s: %s\n' "管理后台账户" "$ADMIN_USER"
  printf '  %-18s: %s\n' "管理后台密码" "$ADMIN_PASSWORD"
  printf '  %-18s: %s\n' "frpc token"   "$AUTH_TOKEN"
  printf '  %-18s: %s\n' "服务运行用户" "$RUN_USER"
  printf '  %-18s: %s\n' "vhostHTTPPort" "${VHOST_HTTP_PORT:-未启用}"
  printf '  %-18s: %s\n' "vhostHTTPSPort" "${VHOST_HTTPS_PORT:-未启用}"
  printf '  %-18s: %s\n' "kcpBindPort"  "${KCP_PORT:-未启用}"
  printf '  %-18s: %s\n' "quicBindPort" "${QUIC_PORT:-未启用}"
  printf '  %-18s: %s\n' "subdomainHost" "${SUBDOMAIN_HOST:-未启用}"
  printf '  %-18s: %s\n' "防火墙放行" "ufw allow ${BIND_PORT}/tcp（检测到 ufw 时自动执行）"
  printf '  %-18s: %s\n' "tcpMux" "$TCP_MUX"
  printf '  %-18s: %s\n' "maxPoolCount" "$MAX_POOL_COUNT"
  printf '  %-18s: %s\n' "tcpMuxKeepaliveInterval" "$TCP_MUX_KEEPALIVE_INTERVAL"
  printf '  %-18s: %s\n' "tcpKeepalive" "$TCP_KEEPALIVE"
  printf '  %-18s: %s\n' "heartbeatTimeout" "$HEARTBEAT_TIMEOUT"
  if [[ "$TLS_FORCE" == "true" ]]; then
    printf '  %-18s: %s\n' "强制 TLS" "已开启（transport.tls.force = true）"
  else
    printf '  %-18s: %s\n' "强制 TLS" "已关闭（transport.tls.force = false）"
  fi
  printf '%s======================================================%s\n' "$C_BLD" "$C_RST"
  printf '%s注意：密码与 token 会显示在终端，请留意当前环境安全。%s\n' "$C_YEL" "$C_RST"
}

confirm_install() { # 返回 0=安装 1=取消 2=重新配置
  local ans
  while true; do
    printf '%s确认以上配置并开始安装？[y=安装 / n=取消 / r=重新配置]: %s' "$C_BLD" "$C_RST" >&2
    IFS= read -r ans || true
    case "${ans:-}" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO)   return 1 ;;
      r|R)         return 2 ;;
      *) printf '请输入 y、n 或 r\n' >&2 ;;
    esac
  done
}

welcome() {
  printf '\n%s======== frps 交互式安装向导 ========%s\n' "$C_BLD" "$C_RST"
  printf '提示：每一步直接回车 = 采用方括号中的默认值；输入内容 = 采用你的自定义值。\n'
  printf '     所有配置采集完成后会汇总确认，确认后才会开始安装。\n\n'
}

run_interactive_flow() { # 返回 0=确认安装 1=取消
  local rc
  while true; do
    collect_config
    show_summary
    rc=0
    set +e
    confirm_install
    rc=$?
    set -e
    case "$rc" in
      0) return 0 ;;
      1) return 1 ;;
      2) printf '重新配置...\n\n' ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# 参数解析
# ---------------------------------------------------------------------------
need_value() {
  [[ $# -ge 2 && -n "${2:-}" ]] || die "选项 $1 需要一个非空值"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -r|--root-dir)        need_value "$1" "$@"; ROOT_DIR="$2"; shift 2 ;;
      -v|--version)         need_value "$1" "$@"; FRP_VERSION="$2"; shift 2 ;;
      -p|--bind-port)       need_value "$1" "$@"; BIND_PORT="$2"; shift 2 ;;
      -w|--web-port)        need_value "$1" "$@"; WEB_PORT="$2"; shift 2 ;;
         --web-addr)        need_value "$1" "$@"; WEB_ADDR="$2"; shift 2 ;;
      -u|--admin-user)      need_value "$1" "$@"; ADMIN_USER="$2"; ADMIN_USER_GIVEN=true; shift 2 ;;
      -P|--admin-password)  need_value "$1" "$@"; ADMIN_PASSWORD="$2"; ADMIN_PASSWORD_GIVEN=true; shift 2 ;;
      -t|--token)           need_value "$1" "$@"; AUTH_TOKEN="$2"; AUTH_TOKEN_GIVEN=true; shift 2 ;;
         --run-user)        need_value "$1" "$@"; RUN_USER="$2"; shift 2 ;;
         --log-max-days)    need_value "$1" "$@"; LOG_MAX_DAYS="$2"; shift 2 ;;
         --download-base)   need_value "$1" "$@"; DOWNLOAD_BASE="$2"; shift 2 ;;
         --checksum)        need_value "$1" "$@"; CHECKSUM="$2"; shift 2 ;;
         --tls-force)       TLS_FORCE=true; TLS_FORCE_GIVEN=true; shift ;;
         --no-tls-force)    TLS_FORCE=false; TLS_FORCE_GIVEN=true; shift ;;
         --allow-weak-password) ALLOW_WEAK_PASSWORD=true; shift ;;
      -f|--force)           FORCE=true; shift ;;
         --uninstall)       UNINSTALL=true; shift ;;
      -q|--quiet)           QUIET=true; shift ;;
      -h|--help)            usage; exit 0 ;;
      *)                    die "未知参数: $1（使用 help 查看帮助）" ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# 权限 / 快捷命令
# ---------------------------------------------------------------------------
require_root() {
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    die "请以 root 身份运行: sudo bash $SCRIPT_NAME ${1:-install} ..."
  fi
}

require_tty() {
  if [[ ! -t 0 ]]; then die "本脚本需要交互式终端运行，请在终端中直接执行"; fi
}

install_frp_command() {
  if [[ ! -f "$SELF_PATH" ]]; then
    warn "当前脚本非常规文件，跳过安装 frp 快捷命令（可手动复制到 $FRP_COMMAND）"
    return 0
  fi
  local resolved=""
  resolved="$(readlink -f "$SELF_PATH" 2>/dev/null || printf '%s' "$SELF_PATH")"
  if [[ "$resolved" == "$FRP_COMMAND" ]]; then
    ok "frp 快捷命令已就绪: $FRP_COMMAND"
    return 0
  fi
  install -m 0755 "$SELF_PATH" "$FRP_COMMAND" 2>/dev/null \
    || { cp "$SELF_PATH" "$FRP_COMMAND" && chmod 0755 "$FRP_COMMAND"; } \
    || { warn "安装 frp 快捷命令失败，可手动: cp $SELF_PATH $FRP_COMMAND"; return 0; }
  ok "已安装快捷命令: 输入 frp 即可呼出操作面板"
}

# ---------------------------------------------------------------------------
# 操作面板
# ---------------------------------------------------------------------------
mask_secret() { # $1=敏感值，返回掩码（前2后2+长度）
  local s="$1" n
  if [[ -z "$s" ]]; then printf '(未设置)'; return 0; fi
  n=${#s}
  if (( n <= 4 )); then
    printf '****（长度 %d）' "$n"
  else
    printf '%s****%s（长度 %d）' "${s:0:2}" "${s: -2}" "$n"
  fi
}

print_details() { # $1=masked|plain；每次调用实时检测运行状态
  local reveal="${1:-masked}"
  local ver="未安装"
  if [[ -x "$BIN_FILE" ]]; then
    ver="$("$BIN_FILE" --version 2>/dev/null | head -n1)" || true
    if [[ -z "$ver" ]]; then ver="未知"; fi
  fi
  local running=false
  if service_is_running; then running=true; fi

  printf '\n%s============== frp 配置与运行信息 ================%s\n' "$C_BLD" "$C_RST"
  printf '%s--------------------------------------------------%s\n' "$C_BLD" "$C_RST"
  if [[ "$running" == "true" ]]; then
    printf '  %s● 运行状态：正在运行%s\n' "${C_GRN}${C_BLD}" "$C_RST"
  else
    printf '  %s○ 运行状态：未运行%s\n' "${C_RED}${C_BLD}" "$C_RST"
  fi
  printf '%s--------------------------------------------------%s\n' "$C_BLD" "$C_RST"
  if [[ ! -f "$CONF_FILE" ]]; then
    printf '  尚未安装：未找到配置文件 %s\n' "$CONF_FILE"
    printf '  请先执行【1) 安装 / 重新安装】或【2) 手动修改配置】。\n'
    printf '%s====================================================%s\n' "$C_BLD" "$C_RST"
    return 0
  fi

  local vhost_http vhost_https kcp quic subdomain_host tls_force tls_text
  vhost_http="$(extract_toml_raw "$CONF_FILE" vhostHTTPPort)"
  vhost_https="$(extract_toml_raw "$CONF_FILE" vhostHTTPSPort)"
  kcp="$(extract_toml_raw "$CONF_FILE" kcpBindPort)"
  quic="$(extract_toml_raw "$CONF_FILE" quicBindPort)"
  subdomain_host="$(extract_toml_raw "$CONF_FILE" subdomainHost)"
  tls_force="$(extract_toml_raw "$CONF_FILE" transport.tls.force)"
  if [[ "$tls_force" == "true" ]]; then
    tls_text="已开启（仅接受 TLS 连接）"
  else
    tls_text="已关闭（TLS 可选）"
  fi

  printf '%s【基本信息】%s\n' "$C_BLU" "$C_RST"
  printf '  %-26s: %s\n' "安装目录" "$ROOT_DIR"
  printf '  %-26s: %s\n' "配置文件" "$CONF_FILE"
  printf '  %-26s: %s\n' "日志文件" "$LOG_FILE"
  printf '  %-26s: %s\n' "二进制" "$BIN_FILE"

  printf '%s【端口配置】%s\n' "$C_BLU" "$C_RST"
  printf '  %-26s: %-9s %s\n' "frpc 连接端口 (bindPort)" "${BIND_PORT:-未配置}" "frpc 客户端连接服务端"
  printf '  %-26s: %-9s %s\n' "管理后台端口 (webServer.port)" "${WEB_PORT:-未配置}" "Dashboard / 管理 API"
  local web_addr_hint="Dashboard 绑定地址"
  case "${WEB_ADDR:-}" in
    127.0.0.1|localhost|::1) web_addr_hint="仅本机可访问（公网访问走反向代理或改 0.0.0.0）" ;;
  esac
  printf '  %-26s: %-9s %s\n' "管理后台地址 (webServer.addr)" "${WEB_ADDR:-未配置}" "$web_addr_hint"
  printf '  %-26s: %-9s %s\n' "HTTP 虚拟主机 (vhostHTTPPort)" "${vhost_http:-未配置}" "HTTP 类型代理入口"
  printf '  %-26s: %-9s %s\n' "HTTPS 虚拟主机 (vhostHTTPSPort)" "${vhost_https:-未配置}" "HTTPS 类型代理入口"
  printf '  %-26s: %-9s %s\n' "KCP 端口 (kcpBindPort)" "${kcp:-未配置}" "KCP 协议接入"
  printf '  %-26s: %-9s %s\n' "QUIC 端口 (quicBindPort)" "${quic:-未配置}" "QUIC 协议接入"
  printf '  %-26s: %-9s %s\n' "泛域名后缀 (subdomainHost)" "${subdomain_host:-未启用}" "frpc 使用 subdomain 时的域名后缀"

  # 防火墙：检查 bindPort 是否已放行（放行端口须与 bindPort 一致）
  local fw_port fw_state fw_text
  fw_port="${BIND_PORT:-$(extract_toml_raw "$CONF_FILE" bindPort)}"
  fw_state="$(ufw_rule_state "$fw_port" tcp)"
  case "$fw_state" in
    allowed)     fw_text="${C_GRN}已放行${C_RST}（ufw allow ${fw_port}/tcp）" ;;
    denied)      fw_text="${C_RED}已被拒绝${C_RST}（存在 deny/reject 规则，需调整）" ;;
    missing)     fw_text="${C_YEL}未放行${C_RST}（建议 ufw allow ${fw_port}/tcp）" ;;
    inactive)    fw_text="${C_YEL}ufw 未启用${C_RST}（规则需在启用 ufw 后生效）" ;;
    *)           fw_text="${C_YEL}无法读取${C_RST}（未安装 ufw 或需 root），请用云安全组放行" ;;
  esac
  printf '%s【防火墙】%s\n' "$C_BLU" "$C_RST"
  printf '  %-26s: %s\n' "frpc 端口放行 (ufw)" "$fw_text"
  printf '  %-26s: %s\n' "说明" "放行端口必须与 bindPort 一致（当前 ${fw_port}/tcp），改端口后需同步调整"

  printf '%s【传输层参数】%s\n' "$C_BLU" "$C_RST"
  print_transport_items \
    "$(extract_toml_raw "$CONF_FILE" transport.tcpMux)" \
    "$(extract_toml_raw "$CONF_FILE" transport.maxPoolCount)" \
    "$(extract_toml_raw "$CONF_FILE" transport.tcpMuxKeepaliveInterval)" \
    "$(extract_toml_raw "$CONF_FILE" transport.tcpKeepalive)" \
    "$(extract_toml_raw "$CONF_FILE" transport.heartbeatTimeout)"

  printf '%s【账户与凭据】%s\n' "$C_BLU" "$C_RST"
  printf '  %-26s: %s\n' "管理后台账户 (user)" "${ADMIN_USER:-未配置}"
  if [[ "$reveal" == "plain" ]]; then
    printf '  %-26s: %s\n' "管理后台密码 (password)" "${ADMIN_PASSWORD:-未设置}"
  else
    printf '  %-26s: %s\n' "管理后台密码 (password)" "$(mask_secret "$ADMIN_PASSWORD")"
  fi

  printf '%s【连接鉴权】%s\n' "$C_BLU" "$C_RST"
  if [[ "$reveal" == "plain" ]]; then
    printf '  %-26s: %s\n' "frpc token (auth.token)" "${AUTH_TOKEN:-未设置}"
  else
    printf '  %-26s: %s\n' "frpc token (auth.token)" "$(mask_secret "$AUTH_TOKEN")"
  fi
  printf '  %-26s: %s\n' "说明" "frpc 端 auth.token 需与此一致"
  printf '  %-26s: %s\n' "强制 TLS (transport.tls.force)" "$tls_text"
  if [[ "$tls_force" == "true" ]]; then
    printf '  %-26s: %s\n' "说明" "frpc 必须 transport.tls.enable = true，否则连接被拒绝"
  fi

  printf '%s【运行信息】%s\n' "$C_BLU" "$C_RST"
  printf '  %-26s: %s\n' "frp 版本" "$ver"
  printf '  %-26s: %s\n' "服务状态" "$(service_state_text)"
  printf '  %-26s: %s\n' "开机自启" "$(autostart_state_text)"
  printf '  %-26s: %s\n' "服务管理" "$SERVICE_MANAGER"
  printf '  %-26s: %s\n' "运行用户" "${RUN_USER:-未配置}"
  printf '%s====================================================%s\n' "$C_BLD" "$C_RST"
}

print_panel() {
  printf '\n%s================= frp 操作面板 =================%s\n' "$C_BLD" "$C_RST"
  printf '  安装目录: %s\n' "${ROOT_DIR:-$DEFAULT_ROOT_DIR}"
  printf '  服务状态: %s\n' "$(service_state_text)"
  printf '%s------------------------------------------------%s\n' "$C_BLU" "$C_RST"
  printf '  1) 安装 / 重新安装 frps（逐项设置）\n'
  printf '  2) 手动修改配置（端口/账户/密码/token 等）\n'
  printf '  3) 查看配置与运行状态（含开机自启）\n'
  printf '  4) 启动服务\n'
  printf '  5) 停止服务\n'
  printf '  6) 重启服务\n'
  printf '  7) 查看日志\n'
  printf '  8) 卸载 frps\n'
  printf '  9) 安装 / 修复 frp 快捷命令\n'
  printf '  10) 检查并更新 frps（保留现有配置）\n'
  printf '  0) 退出\n'
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"
  printf '请选择: '
}

panel_install() {
  require_tty
  detect_arch
  detect_service_manager
  load_current_config
  welcome
  if ! run_interactive_flow; then
    printf '已取消安装。\n'
    return 0
  fi
  apply_install
}

panel_config() {
  require_tty
  detect_service_manager
  load_current_config
  if [[ ! -f "$CONF_FILE" ]]; then
    warn "尚未安装 frps，请先执行【1) 安装 / 重新安装】"
    return 0
  fi
  printf '\n%s手动修改配置（回车保持当前值）%s\n' "$C_BLD" "$C_RST"
  local old_bind="$BIND_PORT"
  ask_field "frpc 连接端口 (bindPort)" "$BIND_PORT" check_port \
    "frps 主服务端口，frpc 通过它登录建立隧道；修改后会自动同步 ufw 放行规则"
  BIND_PORT="$FIELD_VALUE"
  ask_field "管理后台端口 (webServer.port)" "$WEB_PORT" check_webport \
    "Dashboard / API 监听端口，建议只对可信 IP 开放；不能与 bindPort 相同"
  WEB_PORT="$FIELD_VALUE"
  ask_field "管理后台监听地址" "$WEB_ADDR" check_addr \
    "127.0.0.1 = 仅本机（默认，推荐）；0.0.0.0 = 所有网卡（公网可访问，须配合安全组/反代）"
  WEB_ADDR="$FIELD_VALUE"
  ask_field "管理后台登录账户" "$ADMIN_USER" check_username \
    "Dashboard 登录用户名，字母或下划线开头，3-32 位"
  ADMIN_USER="$FIELD_VALUE"
  ask_field "管理后台登录密码（最低 8 位）" "$ADMIN_PASSWORD" check_password \
    "Dashboard 登录密码，至少 8 位且含 3 类字符；修改后需重新登录面板"
  ADMIN_PASSWORD="$FIELD_VALUE"
  ask_optional_port "HTTP 虚拟主机端口 (vhostHTTPPort)" "$VHOST_HTTP_PORT" \
    "HTTP 类型代理入口，按 Host 路由；留空 = 不启用"
  VHOST_HTTP_PORT="$FIELD_VALUE"
  ask_optional_port "HTTPS 虚拟主机端口 (vhostHTTPSPort)" "$VHOST_HTTPS_PORT" \
    "HTTPS 类型代理入口，按 TLS SNI 路由，证书在后端；留空 = 不启用"
  VHOST_HTTPS_PORT="$FIELD_VALUE"
  ask_optional_port "KCP 接入端口 (kcpBindPort)" "$KCP_PORT" \
    "KCP 协议接入端口（UDP）；留空 = 不启用"
  KCP_PORT="$FIELD_VALUE"
  ask_optional_port "QUIC 接入端口 (quicBindPort)" "$QUIC_PORT" \
    "QUIC 协议接入端口（UDP，自带 TLS 1.3）；留空 = 不启用"
  QUIC_PORT="$FIELD_VALUE"
  ask_optional_text "泛域名后缀 (subdomainHost)" "$SUBDOMAIN_HOST" check_subdomain_host \
    "frpc 使用 subdomain 时的域名后缀（如 example.com，subdomain=a → a.example.com）；留空 = 不启用，输入 - 清空"
  SUBDOMAIN_HOST="$FIELD_VALUE"
  ask_transport_params_current
  ask_field "日志保留天数" "$LOG_MAX_DAYS" check_logdays \
    "frps 日志保留天数，超出后自动清理旧日志"
  LOG_MAX_DAYS="$FIELD_VALUE"
  ask_token "$AUTH_TOKEN" \
    "frpc 共用的连接密钥；修改后所有 frpc 必须同步更新，否则无法接入"
  ask_bool "是否强制 frpc 使用 TLS (transport.tls.force)" "$TLS_FORCE" \
    "开启后仅接受 TLS 连接（frpc 需 transport.tls.enable = true）"
  TLS_FORCE="$FIELD_VALUE"
  TLS_FORCE_GIVEN=true

  show_summary
  local rc=0
  set +e
  confirm_install
  rc=$?
  set -e
  case "$rc" in
    0) ;;
    1) printf '已取消配置修改。\n'; return 0 ;;
    2) printf '已取消配置修改。\n'; return 0 ;;
  esac

  validate_values
  write_config
  fix_permissions
  sync_firewall_bindport "$old_bind"
  save_state
  restart_service
  print_result
}

panel_status() {
  detect_service_manager
  load_current_config
  local ans
  while true; do
    print_details masked
    printf '\n操作：[%ss%s] 显示敏感信息明文  [%sa%s] 切换开机自启  [%sr%s] 刷新运行状态  [其他] 返回面板: ' \
      "$C_YEL" "$C_RST" "$C_YEL" "$C_RST" "$C_YEL" "$C_RST"
    IFS= read -r ans || true
    case "${ans:-}" in
      s|S)
        printf '\n%s注意：以下为敏感信息明文，请留意当前终端环境安全。%s\n' "$C_YEL" "$C_RST"
        print_details plain
        printf '\n按回车继续（将重新实时刷新状态）: '
        IFS= read -r ans || true
        ;;
      a|A)
        printf '\n'
        toggle_autostart || true
        printf '当前开机自启状态: %s\n' "$(autostart_state_text)"
        printf '\n按回车继续（将重新实时刷新状态）: '
        IFS= read -r ans || true
        ;;
      r|R) continue ;;
      *) break ;;
    esac
  done
}

panel_start() {
  detect_service_manager
  load_current_config
  start_service
}

panel_stop() {
  detect_service_manager
  load_current_config
  stop_service
  ok "已停止 frps 服务 ($SERVICE_MANAGER)"
}

panel_restart() {
  detect_service_manager
  load_current_config
  restart_service
}

panel_logs() {
  load_current_config
  if [[ -f "$LOG_FILE" ]]; then
    printf '最近 50 行日志 (%s):\n' "$LOG_FILE"
    tail -n 50 "$LOG_FILE" || true
  else
    warn "日志文件不存在: $LOG_FILE"
  fi
}

panel_uninstall() {
  load_current_config
  local ans=""
  printf '%s确认卸载 frps 并删除安装目录 %s ？[y/N]: %s' "$C_YEL" "$ROOT_DIR" "$C_RST" >&2
  IFS= read -r ans || true
  case "${ans:-}" in
    y|Y|yes|YES) do_uninstall ;;
    *) printf '已取消卸载。\n' ;;
  esac
}

panel_install_command() {
  install_frp_command
}

panel_update() {
  detect_service_manager
  detect_arch
  load_current_config
  if [[ ! -x "$BIN_FILE" ]]; then
    warn "尚未安装 frps（$BIN_FILE 不存在或不可执行），请先执行【1) 安装 / 重新安装】"
    return 0
  fi

  printf '\n%s检查上游更新…%s\n' "$C_BLD" "$C_RST"
  local rc=0 cur ans=""
  set +e
  check_update
  rc=$?
  set -e
  case "$rc" in
    0) ;;
    1)
      printf '\n%s当前已是最新版本，无需更新。%s\n' "$C_GRN" "$C_RST"
      return 0
      ;;
    *)
      printf '\n%s更新检查失败%s：现有配置与程序均未受影响，可稍后重试。\n' "$C_YEL" "$C_RST"
      return 0
      ;;
  esac

  cur="$(installed_version)"
  printf '\n%s发现新版本%s：%s%s%s（当前 %s）\n' \
    "$C_BLD" "$C_RST" "$C_GRN" "$UPDATE_TARGET" "$C_RST" "${cur:-未知}"
  printf '更新只替换 %s 并重启服务，%s不会修改任何现有配置%s。\n' "$BIN_FILE" "$C_BLD" "$C_RST"
  printf '是否立即更新到 %s ？[y/N]: ' "$UPDATE_TARGET"
  IFS= read -r ans || true
  case "${ans:-}" in
    y|Y|yes|YES) ;;
    *)
      printf '已取消更新，程序与配置保持原状。\n'
      return 0
      ;;
  esac

  if do_update "$UPDATE_TARGET"; then
    printf '\n%s更新成功%s：当前版本 %s，服务已自动重启。\n' \
      "$C_GRN$C_BLD" "$C_RST" "$(installed_version)"
  else
    printf '\n%s更新失败%s：已自动回滚，现有配置与程序不受影响，服务按原版本继续运行。\n' \
      "$C_RED$C_BLD" "$C_RST"
    printf '如需排查请查看日志（面板【7) 查看日志】）或手动执行 install -v %s。\n' "$UPDATE_TARGET"
  fi
}

panel_loop() {
  local choice
  while true; do
    print_panel
    IFS= read -r choice || true
    case "${choice:-}" in
      1) panel_install ;;
      2) panel_config ;;
      3) panel_status ;;
      4) panel_start ;;
      5) panel_stop ;;
      6) panel_restart ;;
      7) panel_logs ;;
      8) panel_uninstall ;;
      9) panel_install_command ;;
      10) panel_update ;;
      0|q|Q) break ;;
      "") warn "请输入选项编号" ;;
      *) warn "无效选项: ${choice:-}" ;;
    esac
    printf '\n'
  done
  printf '已退出操作面板。\n'
}

run_panel() {
  require_tty
  if [[ "${EUID:-$(id -u)}" -ne 0 ]] && command -v sudo >/dev/null 2>&1; then
    exec sudo -E bash "$SELF_PATH" menu
  fi
  detect_service_manager
  load_state
  ROOT_DIR="${ROOT_DIR:-$DEFAULT_ROOT_DIR}"
  RUN_USER="${RUN_USER:-$DEFAULT_RUN_USER}"
  setup_paths
  panel_loop
}

# ---------------------------------------------------------------------------
# 子命令
# ---------------------------------------------------------------------------
cmd_install() {
  parse_args "$@"
  require_root install
  detect_arch
  detect_service_manager
  apply_defaults
  if [[ "$UNINSTALL" == "true" ]]; then
    do_uninstall
    return 0
  fi
  apply_install
}

cmd_interactive() {
  require_root interactive
  require_tty
  detect_arch
  detect_service_manager
  apply_defaults
  welcome
  if ! run_interactive_flow; then
    printf '已取消安装。\n'
    return 0
  fi
  apply_install
}

cmd_uninstall() {
  parse_args "$@"
  require_root uninstall
  detect_service_manager
  apply_defaults
  do_uninstall
}

cmd_status() {
  detect_service_manager
  load_current_config
  show_status
}

# ---------------------------------------------------------------------------
# 入口分发
# ---------------------------------------------------------------------------
main() {
  local cmd="${1:-menu}"
  case "$cmd" in
    help|-h|--help) usage ;;
    menu|panel)     shift || true; run_panel ;;
    install)        shift || true; cmd_install "$@" ;;
    interactive)    shift || true; cmd_interactive ;;
    uninstall)      shift || true; cmd_uninstall "$@" ;;
    status)         shift || true; cmd_status ;;
    -*)             cmd_install "$@" ;;
    "")             run_panel ;;
    *)              die "未知命令: $cmd（使用 help 查看帮助）" ;;
  esac
}

main "$@"
