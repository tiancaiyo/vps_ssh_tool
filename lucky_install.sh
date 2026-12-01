#!/usr/bin/env bash
# =============================================================================
# lucky_install.sh — Lucky 一键安装 / 运行状态 / 开机自启 / 完整卸载
#
# 特点：
#   - 安装时按 http/curl → http/wget → https/curl → https/wget 顺序
#     依次做连通性检测，自动选择当前环境下可用的最优源，失败自动回退；
#   - 下载 /tmp/install.sh 并执行，执行后校验文件与安装结果，避免把 HTML 错误页当脚本跑；
#   - 提供 status（运行状态）、autostart（开机自启状态）、uninstall（完整卸载）子命令；
#   - 卸载会停止并禁用服务，删除服务单元、可执行文件、安装目录、配置与日志，并做残留校验；
#   - 安装后自动注册全局快捷命令 lucky，终端任意目录输入 lucky 即可打开本脚本菜单。
#
# 目标平台: Debian/Ubuntu/CentOS/RHEL/Rocky/Alma/Fedora/Alpine（systemd 或 OpenRC）
#
# 用法:
#   sudo bash lucky_install.sh                # 安装（默认命令）
#   sudo bash lucky_install.sh install        # 安装 / 重装（-f 跳过已安装询问）
#   bash lucky_install.sh status              # 查看运行状态
#   bash lucky_install.sh autostart           # 查看开机自启状态
#   sudo bash lucky_install.sh uninstall      # 卸载（-y 免确认）
#   sudo bash lucky_install.sh shortcut       # 注册 / 修复全局快捷命令 lucky
#   lucky                                     # 快捷命令：直接打开交互菜单
#   bash lucky_install.sh help                # 帮助
# =============================================================================
set -Eeuo pipefail

SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"

# ---------------------------------------------------------------------------
# 常量
# ---------------------------------------------------------------------------
SOURCE_HTTP="http://release.66666.host"
SOURCE_HTTPS="https://release.66666.host"
INSTALL_SCRIPT="/tmp/install.sh"
PANEL_DEFAULT_PORT=16601
LUCKY_SERVICE="lucky"

# 尝试顺序：http/curl → http/wget → https/curl → https/wget
CANDIDATES=("http:curl" "http:wget" "https:curl" "https:wget")

SERVICE_FILE_CANDIDATES=(
  /etc/systemd/system/lucky.service
  /lib/systemd/system/lucky.service
  /usr/lib/systemd/system/lucky.service
  /etc/init.d/lucky
)
BIN_CANDIDATES=(
  /usr/local/bin/lucky
  /usr/bin/lucky
  /opt/lucky/lucky
  /opt/lucky/bin/lucky
  /usr/local/lucky/lucky
  /usr/local/lucky/bin/lucky
)
DIR_CANDIDATES=(
  /opt/lucky
  /usr/local/lucky
  /etc/lucky
  /var/lib/lucky
  /usr/local/etc/lucky
)

# ---------------------------------------------------------------------------
# 颜色 / 日志
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_BLU=$'\033[34m'; C_BLD=$'\033[1m';  C_RST=$'\033[0m'
else
  C_RED=; C_GRN=; C_YEL=; C_BLU=; C_BLD=; C_RST=
fi

QUIET=false
log()  { if [[ "$QUIET" != "true" ]]; then printf '%s[INFO]%s %s\n' "$C_BLU" "$C_RST" "$*"; fi; }
ok()   { if [[ "$QUIET" != "true" ]]; then printf '%s[ OK ]%s %s\n' "$C_GRN" "$C_RST" "$*"; fi; }
warn() { printf '%s[WARN]%s %s\n' "$C_YEL" "$C_RST" "$*" >&2; }
die()  { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_RST" "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# 运行期变量
# ---------------------------------------------------------------------------
ASSUME_YES=false
FORCE=false
PURGE_USER=false
PROBE_ERR=""
DL_ERR=""
INSTALLER_URL=""      # 最近一次成功下载 install.sh 所使用的发布站地址

# ===========================================================================
# 帮助
# ===========================================================================
usage() {
  cat <<EOF
${C_BLD}${SCRIPT_NAME} — Lucky 安装 / 状态 / 自启 / 卸载${C_RST}

用法:
  sudo bash ${SCRIPT_NAME}            # 不带参数：显示功能菜单，等待输入选择
  sudo bash ${SCRIPT_NAME} [命令] [选项]

命令:
  menu         显示功能菜单（默认行为，不带任何命令时即进入菜单）
  install      下载并安装 Lucky
               尝试顺序: http/curl → http/wget → https/curl → https/wget
               依次做连通性检测，自动选用可用的最优源，失败自动回退
  status       查看 Lucky 运行状态（服务/PID/监听端口/面板地址）
  autostart    查看 Lucky 是否已设置开机自启
  uninstall    卸载 Lucky：① 停止服务并取消自启 ② 调用上游卸载逻辑
               ③ 删除程序、配置文件、日志与数据（上游默认保留配置，本脚本会删除）
  shortcut     注册 / 修复全局快捷命令 lucky（装好后终端输入 lucky 即可打开菜单）
  shortcut-status   查看全局快捷命令注册状态
  shortcut-remove   移除全局快捷命令 lucky（保留 Lucky 程序本身）
  help         显示本帮助

选项:
  -y, --yes         免交互确认（用于 uninstall）
  -f, --force       已安装时直接重装（install）
      --purge-user  卸载时一并删除 lucky 系统用户（默认保留）
      --no-shortcut 安装后不自动注册全局快捷命令 lucky
      --keep-shortcut 卸载时保留全局快捷命令 lucky
  -q, --quiet       安静模式
  -h, --help        显示本帮助

全局快捷命令:
  install 成功后会自动在 /usr/local/bin/lucky 注册包装命令，
  并写入 /etc/profile.d/lucky-shortcut.sh 兜底（bash/zsh/sh/dash/ash/fish 均可用）。
  之后在任意终端目录输入 lucky 即可打开本脚本菜单；sudo lucky 同样可用。

示例:
  sudo bash ${SCRIPT_NAME}            # 打开交互菜单
  sudo bash ${SCRIPT_NAME} install    # 直接安装（不需要菜单）
  bash ${SCRIPT_NAME} status
  bash ${SCRIPT_NAME} autostart
  sudo bash ${SCRIPT_NAME} uninstall -y
  sudo bash ${SCRIPT_NAME} shortcut   # 单独注册 / 修复快捷键 lucky
EOF
}

# ===========================================================================
# 通用工具
# ===========================================================================
need_root() { # 非 root 时提示并返回 1（菜单模式下可继续返回菜单）
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    warn "请以 root 身份运行该功能: sudo bash ${SCRIPT_NAME} ${1:-install}"
    return 1
  fi
  return 0
}

detect_service_manager() {
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    printf 'systemd'
  elif command -v rc-service >/dev/null 2>&1; then
    printf 'openrc'
  else
    printf 'none'
  fi
}

url_for() { # $1=http|https
  case "$1" in
    http)  printf '%s' "$SOURCE_HTTP" ;;
    https) printf '%s' "$SOURCE_HTTPS" ;;
    *)     return 1 ;;
  esac
}

tool_name() { # $1=proto $2=tool 的统一展示名
  printf '%s/%s' "$1" "$2"
}

server_ip() {
  local ip=""
  ip="$(curl -fsS -m 3 https://api.ipify.org 2>/dev/null || true)"
  if [[ -z "$ip" ]]; then ip="$(curl -fsS -m 3 http://ipv4.ip.sb 2>/dev/null || true)"; fi
  if [[ -z "$ip" ]]; then ip="<服务器公网IP>"; fi
  printf '%s' "$ip"
}

# ===========================================================================
# 安装位置探测
# ===========================================================================
lucky_service_file() {
  local f
  for f in "${SERVICE_FILE_CANDIDATES[@]}"; do
    if [[ -e "$f" ]]; then printf '%s' "$f"; return 0; fi
  done
  return 1
}

lucky_bin() {
  local p unit found=""
  # 注意：Path 中的 lucky 可能是本脚本注册的快捷命令（函数或包装脚本），不能当成程序本体
  if command -v lucky >/dev/null 2>&1; then
    found="$(command -v lucky)"
    case "$found" in
      /*)
        if ! shortcut_is_ours "$found"; then
          printf '%s' "$found"
          return 0
        fi
        ;;
    esac
  fi
  for p in "${BIN_CANDIDATES[@]}"; do
    if [[ -x "$p" ]] && ! shortcut_is_ours "$p"; then printf '%s' "$p"; return 0; fi
  done
  unit="$(lucky_service_file 2>/dev/null || true)"
  if [[ -n "$unit" && -f "$unit" ]]; then
    p="$(sed -n -E 's/^[[:space:]]*ExecStart=[[:space:]]*([^[:space:]]+).*/\1/p' "$unit" 2>/dev/null | head -n1)"
    if [[ -n "$p" && -x "$p" ]]; then printf '%s' "$p"; return 0; fi
  fi
  return 1
}

lucky_dirs() { # 输出所有实际存在的安装/数据目录，每行一个（已去重）
  local d bin unit wd
  {
    for d in "${DIR_CANDIDATES[@]}"; do
      [[ -d "$d" ]] && printf '%s\n' "$d"
    done
    bin="$(lucky_bin 2>/dev/null || true)"
    if [[ -n "$bin" ]]; then
      d="$(dirname "$bin")"
      case "$d" in
        /bin|/sbin|/usr/bin|/usr/sbin|/usr/local/bin|/usr/local/sbin) ;;
        *) printf '%s\n' "$d" ;;
      esac
    fi
    unit="$(lucky_service_file 2>/dev/null || true)"
    if [[ -n "$unit" && -f "$unit" ]]; then
      wd="$(sed -n -E 's/^[[:space:]]*WorkingDirectory=[[:space:]]*(.*)/\1/p' "$unit" 2>/dev/null | head -n1)"
      if [[ -n "$wd" && -d "$wd" ]]; then printf '%s\n' "$wd"; fi
    fi
  } | awk 'NF && !seen[$0]++'
}

lucky_conf_files() { # 输出配置/数据文件的候选路径，每行一个（仅存在的）
  local f d
  {
    for f in /etc/lucky.conf /etc/lucky/lucky.conf /opt/lucky/lucky.conf \
             /usr/local/lucky/lucky.conf /usr/local/etc/lucky/lucky.conf; do
      [[ -f "$f" ]] && printf '%s\n' "$f"
    done
    while IFS= read -r d; do
      [[ -n "$d" && -d "$d" ]] || continue
      find "$d" -maxdepth 2 -type f \( -name '*.conf' -o -name '*.json' -o -name '*.yaml' -o -name '*.db' \) 2>/dev/null || true
    done < <(lucky_dirs)
  } | awk 'NF && !seen[$0]++'
}

lucky_installed() {
  lucky_bin >/dev/null 2>&1 && return 0
  lucky_service_file >/dev/null 2>&1 && return 0
  [[ -n "$(lucky_dirs)" ]] && return 0
  return 1
}

lucky_pid() {
  local bin pid=""
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    pid="$(systemctl show -p MainPID --value "$LUCKY_SERVICE" 2>/dev/null || true)"
    if [[ -n "$pid" && "$pid" != "0" ]]; then printf '%s' "$pid"; return 0; fi
  fi
  if command -v pgrep >/dev/null 2>&1; then
    bin="$(lucky_bin 2>/dev/null || true)"
    if [[ -n "$bin" ]]; then
      pid="$(pgrep -f "$bin" 2>/dev/null | head -n1 || true)"
    fi
    if [[ -z "$pid" ]]; then
      pid="$(pgrep -x lucky 2>/dev/null | head -n1 || true)"
    fi
    if [[ -n "$pid" ]]; then printf '%s' "$pid"; return 0; fi
  fi
  if command -v pidof >/dev/null 2>&1; then
    pid="$(pidof lucky 2>/dev/null | awk '{print $1}' || true)"
    if [[ -n "$pid" ]]; then printf '%s' "$pid"; return 0; fi
  fi
  return 1
}

service_running() {
  local mgr pid
  mgr="$(detect_service_manager)"
  case "$mgr" in
    systemd)
      if lucky_service_file >/dev/null 2>&1; then
        systemctl is-active --quiet "$LUCKY_SERVICE" 2>/dev/null && return 0
      fi
      ;;
    openrc)
      if [[ -f "/etc/init.d/${LUCKY_SERVICE}" ]]; then
        rc-service "$LUCKY_SERVICE" status >/dev/null 2>&1 && return 0
      fi
      ;;
  esac
  pid="$(lucky_pid 2>/dev/null || true)"
  [[ -n "$pid" ]]
}

autostart_state() { # 输出 enabled|disabled|static|masked|unknown|unsupported|not-installed
  local mgr
  mgr="$(detect_service_manager)"
  case "$mgr" in
    systemd)
      if lucky_service_file >/dev/null 2>&1; then
        local st
        st="$(systemctl is-enabled "$LUCKY_SERVICE" 2>/dev/null || true)"
        case "$st" in
          enabled|enabled-runtime) printf 'enabled' ;;
          disabled)                printf 'disabled' ;;
          static)                  printf 'static' ;;
          masked|masked-runtime)   printf 'masked' ;;
          "")                      printf 'unknown' ;;
          *)                       printf '%s' "$st" ;;
        esac
      else
        printf 'not-installed'
      fi
      ;;
    openrc)
      if [[ -f "/etc/init.d/${LUCKY_SERVICE}" ]]; then
        if rc-update show default 2>/dev/null | grep -qw "$LUCKY_SERVICE"; then
          printf 'enabled'
        else
          printf 'disabled'
        fi
      else
        printf 'not-installed'
      fi
      ;;
    *)
      printf 'unsupported'
      ;;
  esac
}

autostart_plain() { # $1=state；纯文本描述（用于对齐输出）
  case "$1" in
    enabled)       printf '已开启（enabled）' ;;
    disabled)      printf '未开启（disabled）' ;;
    static)        printf '静态单元（static，由其他单元拉起）' ;;
    masked)        printf '已屏蔽（masked）' ;;
    not-installed) printf '未安装（无服务单元文件）' ;;
    unsupported)   printf '当前环境不支持（无 systemd / OpenRC）' ;;
    *)             printf '未知（%s）' "$1" ;;
  esac
}

autostart_text() { # $1=state；带颜色描述（单行场景）
  case "$1" in
    enabled)         printf '%s%s%s' "$C_GRN" "$(autostart_plain "$1")" "$C_RST" ;;
    disabled|masked) printf '%s%s%s' "$C_RED" "$(autostart_plain "$1")" "$C_RST" ;;
    *)               printf '%s%s%s' "$C_YEL" "$(autostart_plain "$1")" "$C_RST" ;;
  esac
}

lucky_listen_ports() { # $1=pid；输出监听端口，每行一个
  local pid="$1"
  [[ -n "$pid" ]] || return 0
  if command -v ss >/dev/null 2>&1; then
    ss -tulpn 2>/dev/null | awk -v p="pid=${pid}," 'index($0, p) {print $5}' \
      | sed -E 's/.*[:.]([0-9]+)$/\1/' | awk 'NF' | sort -un
  elif command -v netstat >/dev/null 2>&1; then
    netstat -tulpn 2>/dev/null | awk -v p="${pid}/" 'index($0, p) {print $4}' \
      | sed -E 's/.*[:.]([0-9]+)$/\1/' | awk 'NF' | sort -un
  fi
}

# ===========================================================================
# 下载 / 连通性检测
# ===========================================================================
probe_source() { # $1=proto $2=tool；返回 0 表示该源可用
  local proto="$1" tool="$2" url
  url="$(url_for "$proto")/install.sh"
  PROBE_ERR=""
  case "$tool" in
    curl)
      if ! command -v curl >/dev/null 2>&1; then PROBE_ERR="系统未安装 curl"; return 1; fi
      if curl -fsS -I --connect-timeout 4 --max-time 8 "$url" >/dev/null 2>&1; then return 0; fi
      # 部分源不支持 HEAD，退回小范围 GET 探测
      if curl -fsS --range 0-0 --connect-timeout 4 --max-time 8 -o /dev/null "$url" >/dev/null 2>&1; then return 0; fi
      PROBE_ERR="curl 无法访问 $url"
      return 1
      ;;
    wget)
      if ! command -v wget >/dev/null 2>&1; then PROBE_ERR="系统未安装 wget"; return 1; fi
      # 使用 -T（GNU wget 与 busybox wget 均支持），避免 busybox 不支持 --timeout/--tries
      if wget -q --spider -T 6 "$url" >/dev/null 2>&1; then return 0; fi
      if wget -q -O /dev/null -T 6 "$url" >/dev/null 2>&1; then return 0; fi
      PROBE_ERR="wget 无法访问 $url"
      return 1
      ;;
    *)
      PROBE_ERR="未知下载工具: $tool"
      return 1
      ;;
  esac
}

validate_install_script() {
  if [[ ! -s "$INSTALL_SCRIPT" ]]; then
    DL_ERR="下载文件为空或不存在"
    return 1
  fi
  if head -c 300 "$INSTALL_SCRIPT" 2>/dev/null | grep -qi '<html'; then
    DL_ERR="源返回了 HTML 错误页（不是安装脚本）"
    rm -f "$INSTALL_SCRIPT"
    return 1
  fi
  return 0
}

download_source() { # $1=proto $2=tool；成功返回 0，落盘到 $INSTALL_SCRIPT
  local proto="$1" tool="$2" url rc=0
  url="$(url_for "$proto")"
  DL_ERR=""
  rm -f "$INSTALL_SCRIPT"
  case "$tool" in
    curl)
      curl -fsSL --retry 1 --retry-delay 2 --connect-timeout 6 --max-time 60 \
        -o "$INSTALL_SCRIPT" "$url/install.sh" || rc=$?
      ;;
    wget)
      wget -q -O "$INSTALL_SCRIPT" -T 20 "$url/install.sh" || rc=$?
      ;;
    *)
      rc=1
      ;;
  esac
  if (( rc != 0 )); then
    DL_ERR="下载失败（返回码 $rc）"
    return 1
  fi
  validate_install_script
}

ensure_downloader() {
  if command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1; then
    return 0
  fi
  warn "未检测到 curl / wget，尝试自动安装 curl ..."
  if command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl >/dev/null 2>&1 || true
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q curl >/dev/null 2>&1 || true
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q curl >/dev/null 2>&1 || true
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache curl >/dev/null 2>&1 || true
  fi
  if command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1; then
    ok "下载工具已就绪"
    return 0
  fi
  warn "自动安装失败，请手动安装 curl 或 wget 后重试："
  printf '  Ubuntu/Debian: apt-get install -y curl wget\n'
  printf '  CentOS/Rocky : yum install -y curl wget\n'
  printf '  Alpine       : apk add curl wget\n'
  return 1
}

# ===========================================================================
# 安装
# ===========================================================================
attempt_install() { # $1=proto $2=tool
  # 0=成功  2=该源不可用/下载失败（可继续下一个）  3=安装脚本自身失败（可继续下一个）
  local proto="$1" tool="$2" url rc=0
  url="$(url_for "$proto")"

  log "尝试 $(tool_name "$proto" "$tool") ..."
  if ! probe_source "$proto" "$tool"; then
    warn "连通性检测失败：${PROBE_ERR}"
    return 2
  fi
  ok "连通性正常：${url}/install.sh"

  if ! download_source "$proto" "$tool"; then
    warn "下载失败：${DL_ERR}"
    return 2
  fi
  ok "安装脚本已下载：${INSTALL_SCRIPT}（$(wc -c < "$INSTALL_SCRIPT" | tr -d ' ') 字节）"

  log "执行安装：sh ${INSTALL_SCRIPT} \"${url}\""
  sh "$INSTALL_SCRIPT" "$url" || rc=$?
  if (( rc == 0 )); then
    ok "安装脚本执行成功（$(tool_name "$proto" "$tool")）"
    return 0
  fi
  warn "安装脚本执行失败（返回码 $rc）"
  return 3
}

print_install_result() { # $1=成功来源（空表示全部失败）
  local success="$1"
  printf '\n%s================================================%s\n' "$C_BLD" "$C_RST"
  printf '  安装源尝试结果（顺序: http/curl → http/wget → https/curl → https/wget）\n'
  printf '%s------------------------------------------------%s\n' "$C_BLD" "$C_RST"
  local i=1 entry proto tool
  for entry in "${CANDIDATES[@]}"; do
    proto="${entry%%:*}"; tool="${entry##*:}"
    if [[ "$success" == "$(tool_name "$proto" "$tool")" ]]; then
      printf '  %d) %-12s : %s成功%s\n' "$i" "$(tool_name "$proto" "$tool")" "$C_GRN" "$C_RST"
    elif [[ "$success" == "" ]]; then
      printf '  %d) %-12s : %s失败%s\n' "$i" "$(tool_name "$proto" "$tool")" "$C_RED" "$C_RST"
    else
      printf '  %d) %-12s : 未使用\n' "$i" "$(tool_name "$proto" "$tool")"
    fi
    i=$((i + 1))
  done
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"
}

cmd_install() {
  need_root install || return 1
  ensure_downloader || { warn "缺少 curl / wget，无法继续安装"; return 1; }

  if lucky_installed; then
    printf '\n%s检测到 Lucky 已安装：%s\n' "$C_YEL" "$C_RST"
    show_status_brief
    if [[ "$FORCE" != "true" ]]; then
      if [[ "$ASSUME_YES" == "true" ]]; then
        log "--yes 已指定，继续重装"
      else
        local ans=""
        printf '是否重新安装 / 覆盖现有安装？[y/N]: '
        IFS= read -r ans || true
        case "${ans:-}" in
          y|Y|yes|YES) ;;
          *) printf '已取消。可执行 %s status / autostart / uninstall 管理现有安装。\n' "$SCRIPT_NAME"; return 0 ;;
        esac
      fi
    fi
  fi

  printf '\n%s开始安装 Lucky%s（自动选择可用安装源，失败自动回退）\n' "$C_BLD" "$C_RST"
  printf '%s------------------------------------------------%s\n' "$C_BLD" "$C_RST"

  local entry proto tool rc success=""
  for entry in "${CANDIDATES[@]}"; do
    proto="${entry%%:*}"; tool="${entry##*:}"
    rc=0
    attempt_install "$proto" "$tool" || rc=$?
    if (( rc == 0 )); then
      success="$(tool_name "$proto" "$tool")"
      break
    fi
    printf '\n'
  done

  print_install_result "$success"

  if [[ -z "$success" ]]; then
    warn "四种方式全部失败，Lucky 未安装。可手动重试以下任一命令："
    printf '  URL="%s"; curl -o /tmp/install.sh "$URL/install.sh" && sh /tmp/install.sh "$URL"\n' "$SOURCE_HTTP"
    printf '  URL="%s"; wget -O /tmp/install.sh "$URL/install.sh" && sh /tmp/install.sh "$URL"\n' "$SOURCE_HTTP"
    printf '  URL="%s"; curl -o /tmp/install.sh "$URL/install.sh" && sh /tmp/install.sh "$URL"\n' "$SOURCE_HTTPS"
    printf '  URL="%s"; wget -O /tmp/install.sh "$URL/install.sh" && sh /tmp/install.sh "$URL"\n' "$SOURCE_HTTPS"
    printf '提示：若为网络限制，可配置代理后重试，例如 export https_proxy=http://127.0.0.1:7890\n'
    return 1
  fi

  rm -f "$INSTALL_SCRIPT" 2>/dev/null || true

  if lucky_installed; then
    ok "已检测到 Lucky 安装文件"
  else
    warn "安装脚本返回成功，但未在常见路径检测到 Lucky 程序/服务"
    warn "请查看上方安装输出，或用 'bash ${SCRIPT_NAME} status' 复核"
  fi

  printf '\n'
  show_status_brief

  # 注册全局快捷命令 lucky（--no-shortcut 可跳过；失败不影响已完成的安装）
  if [[ "$NO_SHORTCUT" == "true" ]]; then
    log "已指定 --no-shortcut，跳过全局快捷命令注册"
  else
    printf '\n%s【全局快捷命令】%s\n' "$C_BLU" "$C_RST"
    shortcut_install || warn "快捷命令注册失败，可稍后执行：sudo bash ${SCRIPT_NAME} shortcut"
  fi

  printf '\n可用命令:\n'
  if [[ "$NO_SHORTCUT" != "true" ]] && shortcut_is_ours "$SHORTCUT_BIN"; then
    printf '  lucky                             打开管理菜单（全局快捷命令）\n'
    printf '  sudo lucky                        以 root 身份打开管理菜单\n'
  fi
  printf '  bash %s status      查看运行状态\n' "$SCRIPT_NAME"
  printf '  bash %s autostart   查看开机自启状态\n' "$SCRIPT_NAME"
  printf '  sudo bash %s uninstall  卸载\n' "$SCRIPT_NAME"
}

# ===========================================================================
# 状态 / 开机自启
# ===========================================================================
show_status_brief() {
  local mgr bin dirs conf pid state
  mgr="$(detect_service_manager)"
  bin="$(lucky_bin 2>/dev/null || true)"
  dirs="$(lucky_dirs | tr '\n' ' ' || true)"
  conf="$(lucky_conf_files | head -n1 || true)"
  pid="$(lucky_pid 2>/dev/null || true)"
  state="$(autostart_state)"

  printf '  %-14s: %s\n' "服务管理" "$mgr"
  printf '  %-14s: %s\n' "可执行文件" "${bin:-未找到}"
  printf '  %-14s: %s\n' "安装目录" "${dirs:-未找到}"
  printf '  %-14s: %s\n' "配置文件" "${conf:-未找到}"
  printf '  %-14s: %s\n' "开机自启" "$(autostart_text "$state")"
  if service_running; then
    printf '  %-14s: %s运行中%s%s\n' "运行状态" "$C_GRN" "$C_RST" "${pid:+（PID $pid）}"
  else
    printf '  %-14s: %s未运行%s\n' "运行状态" "$C_RED" "$C_RST"
  fi
}

cmd_status() {
  printf '\n%s================ Lucky 运行状态 ================%s\n' "$C_BLD" "$C_RST"
  if ! lucky_installed; then
    printf '  %sLucky 未安装%s（未找到程序、服务单元或安装目录）\n' "$C_YEL" "$C_RST"
    printf '%s================================================%s\n' "$C_BLD" "$C_RST"
    printf '  安装: sudo bash %s install\n' "$SCRIPT_NAME"
    return 1
  fi

  local mgr bin dirs conf pid ports version
  mgr="$(detect_service_manager)"
  bin="$(lucky_bin 2>/dev/null || true)"
  dirs="$(lucky_dirs | tr '\n' ' ' || true)"
  conf="$(lucky_conf_files | head -n1 || true)"
  pid="$(lucky_pid 2>/dev/null || true)"

  version=""
  if [[ -n "$bin" ]]; then
    version="$("$bin" -v 2>/dev/null | head -n1 || true)"
    if [[ -z "$version" ]]; then version="$("$bin" --version 2>/dev/null | head -n1 || true)"; fi
  fi

  printf '%s【基本信息】%s\n' "$C_BLU" "$C_RST"
  printf '  %-14s: %s\n' "服务管理" "$mgr"
  printf '  %-14s: %s\n' "可执行文件" "${bin:-未找到}"
  printf '  %-14s: %s\n' "版本" "${version:-未知}"
  printf '  %-14s: %s\n' "安装目录" "${dirs:-未找到}"
  printf '  %-14s: %s\n' "配置文件" "${conf:-未找到}"

  printf '%s【运行状态】%s\n' "$C_BLU" "$C_RST"
  if service_running; then
    printf '  %-14s: %s运行中（running）%s%s\n' "服务状态" "$C_GRN" "$C_RST" "${pid:+  PID: $pid}"
  else
    printf '  %-14s: %s未运行（stopped）%s\n' "服务状态" "$C_RED" "$C_RST"
  fi

  ports="$(lucky_listen_ports "$pid" | tr '\n' ' ' || true)"
  if [[ -n "$ports" ]]; then
    printf '  %-14s: %s\n' "监听端口" "$ports"
  else
    printf '  %-14s: %s\n' "监听端口" "未检测到（可能需要 root 才能读取进程端口）"
  fi

  local ip
  ip="$(server_ip)"
  printf '  %-14s: %s\n' "面板地址" "http://${ip}:${PANEL_DEFAULT_PORT}（默认端口，实际以配置为准）"

  printf '%s【开机自启】%s\n' "$C_BLU" "$C_RST"
  printf '  %-14s: %s\n' "当前状态" "$(autostart_text "$(autostart_state)")"
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"
}

cmd_autostart() {
  printf '\n%s============= Lucky 开机自启状态 =============%s\n' "$C_BLD" "$C_RST"
  local mgr state unit
  mgr="$(detect_service_manager)"
  state="$(autostart_state)"
  unit="$(lucky_service_file 2>/dev/null || true)"

  printf '  %-14s: %s\n' "服务管理" "$mgr"
  printf '  %-14s: %s\n' "服务单元" "${unit:-未找到}"
  printf '  %-14s: %s\n' "开机自启" "$(autostart_text "$state")"

  case "$state" in
    enabled)
      printf '\n  %s✓ 已设置开机自启，重启后 Lucky 会自动拉起%s\n' "$C_GRN" "$C_RST"
      ;;
    disabled)
      printf '\n  %s! 未设置开机自启%s，如需开启：\n' "$C_YEL" "$C_RST"
      printf '      systemctl enable %s        # systemd\n' "$LUCKY_SERVICE"
      printf '      rc-update add %s default  # OpenRC\n' "$LUCKY_SERVICE"
      return 1
      ;;
    not-installed)
      printf '\n  %s未检测到 Lucky 服务单元，可能尚未安装或为手动方式运行%s\n' "$C_YEL" "$C_RST"
      printf '  安装: sudo bash %s install\n' "$SCRIPT_NAME"
      return 1
      ;;
    unsupported)
      printf '\n  %s当前环境无 systemd / OpenRC，无法设置开机自启%s\n' "$C_YEL" "$C_RST"
      return 1
      ;;
    masked)
      printf '\n  %s服务已被 mask，需先 systemctl unmask %s%s\n' "$C_RED" "$LUCKY_SERVICE" "$C_RST"
      return 1
      ;;
  esac
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"
}

# ===========================================================================
# 全局快捷命令（lucky）
#   目标：在终端任意目录输入 lucky 即可打开本脚本的安装/状态/自启/卸载菜单。
#   方式：
#     ① 在 /usr/local/bin 写入带标记的包装脚本 lucky —— 该目录默认在 PATH 中，
#        bash / zsh / sh(dash) / ash / fish 等交互式 shell 可直接命中；
#     ② 写入 /etc/profile.d/lucky-shortcut.sh —— 补齐 PATH，并在 lucky 名称已被
#        Lucky 程序占用时改用 shell 函数兜底（登录 shell 生效）；
#     ③ 系统存在 fish 时额外写入 /etc/fish/conf.d 的同名 drop-in。
#   安全：绝不覆盖真实程序；只删除带标记的文件，卸载不影响已有安装。
# ===========================================================================
SHORTCUT_NAME="lucky"
SHORTCUT_BIN="/usr/local/bin/lucky"
SHORTCUT_SCRIPT="/usr/local/bin/lucky_install.sh"
SHORTCUT_MARK="lucky-shortcut: managed by lucky_install.sh"
SHORTCUT_PROFILE="/etc/profile.d/lucky-shortcut.sh"
SHORTCUT_FISH="/etc/fish/conf.d/lucky-shortcut.fish"
NO_SHORTCUT=false     # --no-shortcut：安装后不自动注册快捷命令
KEEP_SHORTCUT=false   # --keep-shortcut：卸载时保留快捷命令

shortcut_self() { # 输出本脚本的稳定绝对路径（优先使用已安装副本）
  local self
  if [[ -f "$SHORTCUT_SCRIPT" ]]; then printf '%s' "$SHORTCUT_SCRIPT"; return 0; fi
  self="${BASH_SOURCE[0]}"
  if command -v readlink >/dev/null 2>&1; then
    self="$(readlink -f "$self" 2>/dev/null || printf '%s' "$self")"
  fi
  case "$self" in
    /*) printf '%s' "$self" ;;
    *)  printf '%s/%s' "${PWD:-/}" "$self" ;;
  esac
}

shortcut_is_ours() { # $1=路径：是否为本脚本写入（含标记）的文件
  local f="$1"
  [[ -n "$f" && -f "$f" ]] || return 1
  grep -qF -m1 "$SHORTCUT_MARK" "$f" 2>/dev/null
}

shortcut_is_program() { # $1=路径：真实程序（ELF 等，非脚本）返回 0
  local magic=""
  [[ -n "$1" && -e "$1" ]] || return 1
  magic="$(head -c 2 "$1" 2>/dev/null || true)"
  [[ "$magic" != "#!" ]]
}

shortcut_wrapper_body() { # $1=安装时的脚本绝对路径
  cat <<EOF
#!/bin/sh
# $SHORTCUT_MARK
# 在终端任意目录输入 lucky 即可打开 Lucky 管理菜单
# 移除：sudo bash $SHORTCUT_SCRIPT shortcut-remove
SCRIPT="$SHORTCUT_SCRIPT"
[ -f "\$SCRIPT" ] || SCRIPT="$1"
if [ ! -f "\$SCRIPT" ]; then
    printf '未找到 lucky 管理脚本，请重新执行一键脚本安装。\n' >&2
    exit 1
fi
exec bash "\$SCRIPT" "\$@"
EOF
}

shortcut_write_wrapper() { # 写入 /usr/local/bin/lucky
  local tmp="${SHORTCUT_BIN}.tmp.$$"
  mkdir -p "$(dirname "$SHORTCUT_BIN")" 2>/dev/null || return 1
  if ! shortcut_wrapper_body "$(shortcut_self)" > "$tmp" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null || true
    return 1
  fi
  chmod 755 "$tmp" 2>/dev/null || true
  if ! mv -f "$tmp" "$SHORTCUT_BIN" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null || true
    return 1
  fi
  shortcut_is_ours "$SHORTCUT_BIN"
}

shortcut_write_profile() { # $1=path|func；登录 shell（bash/zsh/sh/dash/ksh）兜底
  local mode="${1:-path}"
  mkdir -p "$(dirname "$SHORTCUT_PROFILE")" 2>/dev/null || return 1
  {
    printf '# %s\n' "$SHORTCUT_MARK"
    printf '# 1) 确保 /usr/local/bin 在 PATH 中，使 lucky 快捷命令在登录 shell 可用\n'
    printf 'case ":$PATH:" in\n'
    printf '    *":/usr/local/bin:"*) ;;\n'
    printf '    *) PATH="/usr/local/bin:$PATH"; export PATH ;;\n'
    printf 'esac\n'
    if [[ "$mode" == "func" ]]; then
      printf '# 2) lucky 名称已被其他程序占用，改用 shell 函数调用管理脚本\n'
      printf 'lucky() { bash "%s" "$@"; }\n' "$SHORTCUT_SCRIPT"
    fi
  } > "$SHORTCUT_PROFILE" 2>/dev/null || return 1
  chmod 644 "$SHORTCUT_PROFILE" 2>/dev/null || true
  return 0
}

shortcut_write_fish() { # fish 兜底配置
  mkdir -p "$(dirname "$SHORTCUT_FISH")" 2>/dev/null || return 1
  {
    printf '# %s\n' "$SHORTCUT_MARK"
    printf 'if not contains /usr/local/bin $PATH\n'
    printf '    set -gx PATH /usr/local/bin $PATH\n'
    printf 'end\n'
    printf 'function lucky\n'
    printf '    bash "%s" $argv\n' "$SHORTCUT_SCRIPT"
    printf 'end\n'
  } > "$SHORTCUT_FISH" 2>/dev/null || return 1
  return 0
}

shortcut_install() { # 注册 / 修复全局快捷命令 lucky
  need_root shortcut || return 1
  local src mode="path" backup found=""

  src="$(shortcut_self)"
  if [[ "$src" != "$SHORTCUT_SCRIPT" ]]; then
    if cp -f "$src" "$SHORTCUT_SCRIPT" 2>/dev/null; then
      chmod 755 "$SHORTCUT_SCRIPT" 2>/dev/null || true
      log "已安装管理脚本副本：${SHORTCUT_SCRIPT}"
    else
      warn "未能写入 ${SHORTCUT_SCRIPT}，快捷命令将直接调用：${src}"
    fi
  fi

  if [[ -e "$SHORTCUT_BIN" || -L "$SHORTCUT_BIN" ]]; then
    if shortcut_is_ours "$SHORTCUT_BIN"; then
      log "快捷命令已存在，将覆盖更新：${SHORTCUT_BIN}"
    elif shortcut_is_program "$SHORTCUT_BIN"; then
      warn "检测到 ${SHORTCUT_BIN} 是 Lucky 程序本体，不覆盖该文件"
      warn "改为在 shell 启动配置中注册 lucky 函数（重开登录终端后生效）"
      mode="func"
    else
      backup="${SHORTCUT_BIN}.bak.$(date +%Y%m%d%H%M%S)"
      if cp -f "$SHORTCUT_BIN" "$backup" 2>/dev/null; then
        log "已备份同名文件：${backup}"
      fi
    fi
  fi

  if [[ "$mode" == "path" ]]; then
    if shortcut_write_wrapper; then
      ok "已注册全局快捷命令：${SHORTCUT_BIN}"
    else
      warn "写入 ${SHORTCUT_BIN} 失败，改用 shell 函数兜底"
      mode="func"
    fi
  fi

  shortcut_write_profile "$mode" || warn "写入 ${SHORTCUT_PROFILE} 失败（不影响 PATH 中的快捷命令）"
  if [[ "$mode" == "func" ]]; then
    if [[ -d /etc/fish || -d /usr/share/fish ]]; then
      shortcut_write_fish || warn "写入 ${SHORTCUT_FISH} 失败"
    fi
  fi

  found="$(command -v "$SHORTCUT_NAME" 2>/dev/null || true)"
  printf '\n%s--------------- 快捷命令状态 ---------------%s\n' "$C_BLD" "$C_RST"
  printf '  %-14s: %s\n' "命令名称" "$SHORTCUT_NAME"
  if [[ "$mode" == "func" ]]; then
    printf '  %-14s: %s\n' "命令载体" "shell 函数（${SHORTCUT_PROFILE}）"
  else
    printf '  %-14s: %s\n' "命令路径" "$SHORTCUT_BIN"
  fi
  if [[ -f "$SHORTCUT_SCRIPT" ]]; then
    printf '  %-14s: %s\n' "管理脚本" "$SHORTCUT_SCRIPT"
  else
    printf '  %-14s: %s\n' "管理脚本" "未安装（直接调用 $src）"
  fi
  printf '  %-14s: %s\n' "PATH 解析" "${found:-未找到（重开终端后重试）}"
  if [[ "$mode" == "func" ]]; then
    printf '  %-14s: %s\n' "生效方式" "重开登录终端（或 source ~/.bashrc）后输入 lucky"
  else
    printf '  %-14s: %s\n' "生效方式" "重开终端（或直接）输入 lucky"
  fi
  printf '%s--------------------------------------------%s\n' "$C_BLD" "$C_RST"
  printf '支持 bash / zsh / sh(dash) / ash / fish 交互式终端，sudo lucky 同样可用。\n'
  return 0
}

shortcut_status() { # 查看快捷命令注册情况
  local found=""
  found="$(command -v "$SHORTCUT_NAME" 2>/dev/null || true)"
  printf '\n%s============ Lucky 快捷命令状态 ============%s\n' "$C_BLD" "$C_RST"
  if shortcut_is_ours "$SHORTCUT_BIN"; then
    printf '  %-14s: %s已注册%s（%s）\n' "快捷命令" "$C_GRN" "$C_RST" "$SHORTCUT_BIN"
  elif [[ -e "$SHORTCUT_BIN" ]]; then
    printf '  %-14s: %s被其他程序占用%s（%s）\n' "快捷命令" "$C_YEL" "$C_RST" "$SHORTCUT_BIN"
  else
    printf '  %-14s: %s未注册%s\n' "快捷命令" "$C_YEL" "$C_RST"
  fi
  printf '  %-14s: %s\n' "PATH 解析" "${found:-未找到}"
  if shortcut_is_ours "$SHORTCUT_PROFILE"; then
    printf '  %-14s: %s\n' "登录 shell 配置" "已写入 ${SHORTCUT_PROFILE}"
  else
    printf '  %-14s: %s\n' "登录 shell 配置" "未写入"
  fi
  if shortcut_is_ours "$SHORTCUT_FISH"; then
    printf '  %-14s: %s\n' "fish 配置" "已写入 ${SHORTCUT_FISH}"
  else
    printf '  %-14s: %s\n' "fish 配置" "未写入"
  fi
  if [[ -f "$SHORTCUT_SCRIPT" ]]; then
    printf '  %-14s: %s\n' "管理脚本" "$SHORTCUT_SCRIPT"
  else
    printf '  %-14s: %s\n' "管理脚本" "未安装"
  fi
  printf '%s============================================%s\n' "$C_BLD" "$C_RST"
  if shortcut_is_ours "$SHORTCUT_BIN"; then return 0; fi
  shortcut_is_ours "$SHORTCUT_PROFILE"
}

shortcut_remove() { # 移除本脚本写入的快捷命令与配置（不动真实程序）
  need_root shortcut-remove || return 1
  local rc=0 f
  if shortcut_is_ours "$SHORTCUT_BIN"; then
    if rm -f -- "$SHORTCUT_BIN" 2>/dev/null; then
      ok "已删除快捷命令：${SHORTCUT_BIN}"
    else
      warn "删除失败：${SHORTCUT_BIN}"
      rc=1
    fi
  elif [[ -e "$SHORTCUT_BIN" || -L "$SHORTCUT_BIN" ]]; then
    log "保留 ${SHORTCUT_BIN}（不是本脚本写入的文件）"
  else
    log "未发现快捷命令 ${SHORTCUT_BIN}"
  fi
  for f in "$SHORTCUT_PROFILE" "$SHORTCUT_FISH"; do
    if shortcut_is_ours "$f"; then
      if rm -f -- "$f" 2>/dev/null; then
        log "已删除：$f"
      else
        warn "删除失败：$f"
        rc=1
      fi
    fi
  done
  if [[ -f "$SHORTCUT_SCRIPT" ]]; then
    log "保留管理脚本副本：${SHORTCUT_SCRIPT}（如需删除：rm -f ${SHORTCUT_SCRIPT}）"
  fi
  if (( rc == 0 )); then
    ok "全局快捷命令 lucky 已移除"
  fi
  return $rc
}

# ===========================================================================
# 卸载
# ===========================================================================
confirm_uninstall() {
  local ans=""
  printf '\n%s将依次执行以下 3 步，并删除以下内容：%s\n' "$C_RED" "$C_RST"
  printf '  第 1 步：停止正在运行的 lucky 服务并取消开机自启\n'
  printf '  第 2 步：调用上游卸载逻辑，移除服务单元与程序\n'
  printf '  第 3 步：删除安装目录、配置文件、日志与残留\n'
  printf '%s------------------------------------------------%s\n' "$C_BLD" "$C_RST"
  printf '  - 服务单元文件  : %s\n' "$(lucky_service_file 2>/dev/null || echo '（无）')"
  printf '  - 可执行文件    : %s\n' "$(lucky_bin 2>/dev/null || echo '（无）')"
  printf '  - 安装/数据目录 : %s\n' "$(lucky_dirs | tr '\n' ' ' || true)"
  printf '  - 配置文件      : %s\n' "$(lucky_conf_files | tr '\n' ' ' || true)"
  printf '  - 日志/临时文件 : /var/log/lucky*、/tmp/install.sh、/tmp/lucky-install-v3.*、/tmp/lucky-uninstall.*.log\n'
  printf '  - crontab       : 含 lucky 的自启/保活条目\n'
  printf '  - 快捷命令      : %s（本脚本注册，--keep-shortcut 可保留）\n' "$SHORTCUT_BIN"
  printf '%s注意：本脚本会同时删除配置文件与业务数据（上游卸载默认保留），删除后无法恢复。%s\n' \
    "$C_YEL" "$C_RST"
  printf '确认卸载 Lucky 吗？[y/N]: '
  IFS= read -r ans || true
  case "${ans:-}" in
    y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

safe_rm() { # 安全删除：只允许与 lucky 相关的路径，拒绝系统关键路径与异常路径
  local p="$1" base
  [[ -n "$p" ]] || return 0

  case "$p" in
    /|/bin|/boot|/data|/dev|/etc|/etc/storage|/home|/jffs|/lib|/lib32|/lib64|/media|/mnt|\
    /opt|/proc|/root|/run|/sbin|/srv|/sys|/tmp|/usr|/usr/local|/var|/var/lib|/var/log)
      warn "拒绝删除系统关键路径：$p"
      return 1
      ;;
  esac
  case "$p" in
    /*) ;;
    *)  warn "非绝对路径，拒绝删除：$p"; return 1 ;;
  esac
  case "$p" in
    *..*|*/./*|*/.|*//*|*[[:space:]]*)
      warn "路径异常，拒绝删除：$p"; return 1 ;;
  esac

  base="${p##*/}"
  case "$base" in
    *lucky*) ;;
    install.sh)
      if [[ "$p" != "$INSTALL_SCRIPT" ]]; then
        warn "非本脚本下载的 install.sh，拒绝删除：$p"; return 1
      fi
      ;;
    *) warn "目标与 lucky 无关，拒绝删除：$p"; return 1 ;;
  esac

  if [[ -e "$p" || -L "$p" ]]; then
    if rm -rf -- "$p" 2>/dev/null && [[ ! -e "$p" && ! -L "$p" ]]; then
      log "已删除：$p"
      return 0
    fi
    warn "删除失败（权限不足或文件被占用）：$p"
    return 1
  fi
  return 0
}

download_installer() { # 依次尝试四种方式下载 install.sh（仅下载不执行），成功时设置 INSTALLER_URL
  local entry proto tool
  for entry in "${CANDIDATES[@]}"; do
    proto="${entry%%:*}"; tool="${entry##*:}"
    log "尝试用 $(tool_name "$proto" "$tool") 获取 install.sh ..."
    if ! probe_source "$proto" "$tool"; then
      warn "连通性检测失败：${PROBE_ERR}"
      continue
    fi
    if ! download_source "$proto" "$tool"; then
      warn "下载失败：${DL_ERR}"
      continue
    fi
    INSTALLER_URL="$(url_for "$proto")"
    ok "已获取 install.sh（来源 $(tool_name "$proto" "$tool")）：${INSTALL_SCRIPT}"
    return 0
  done
  return 1
}

clean_crontab() { # 清理 crontab 中与 lucky 相关的自启/保活条目；失败返回 1
  command -v crontab >/dev/null 2>&1 || return 0
  local cur new
  cur="$(crontab -l 2>/dev/null)" || cur=""
  [[ -n "$cur" ]] || return 0
  new="$(printf '%s\n' "$cur" | grep -v -i 'lucky' || true)"
  if [[ "$new" == "$cur" ]]; then
    return 0
  fi
  if printf '%s\n' "$new" | crontab - 2>/dev/null; then
    log "已清理 crontab 中的 lucky 相关条目"
    return 0
  fi
  warn "crontab 清理失败（可能无权限），请手动执行 crontab -e 移除 lucky 相关行"
  return 1
}

# ---------------------------------------------------------------------------
# 卸载第 1 步：检测并停止正在运行的服务
# 返回：0=已停止或原本未运行；1=停止失败（调用方应中止后续删除）
# ---------------------------------------------------------------------------
uninstall_step1_stop() {
  printf '\n%s[1/3] 检测并停止正在运行的 Lucky 服务%s\n' "$C_BLD" "$C_RST"
  local mgr pid bin i

  if ! lucky_installed; then
    warn "未检测到 Lucky 安装（无程序/服务/目录），无需停止"
    return 0
  fi

  mgr="$(detect_service_manager)"
  printf '  %-14s: %s\n' "服务管理" "$mgr"

  # 情况 A：未运行 —— 给出明确提示，但仍清理开机自启项
  if ! service_running; then
    warn "Lucky 当前未运行（无活动进程），跳过停止操作"
    case "$mgr" in
      systemd)
        if lucky_service_file >/dev/null 2>&1; then
          if systemctl disable "$LUCKY_SERVICE" >/dev/null 2>&1; then
            log "已取消开机自启（systemctl disable ${LUCKY_SERVICE}）"
          else
            warn "取消开机自启失败（systemctl disable ${LUCKY_SERVICE}），将继续后续步骤"
          fi
        fi
        ;;
      openrc)
        if [[ -f "/etc/init.d/${LUCKY_SERVICE}" ]]; then
          if rc-update del "$LUCKY_SERVICE" default >/dev/null 2>&1; then
            log "已取消开机自启（rc-update del ${LUCKY_SERVICE} default）"
          else
            warn "取消开机自启失败（rc-update del ${LUCKY_SERVICE}），将继续后续步骤"
          fi
        fi
        ;;
    esac
    return 0
  fi

  # 情况 B：正在运行 —— 服务管理器优先，进程信号兜底
  pid="$(lucky_pid 2>/dev/null || true)"
  printf '  %-14s: %s\n' "运行状态" "运行中${pid:+（PID ${pid}）}"

  case "$mgr" in
    systemd)
      if lucky_service_file >/dev/null 2>&1; then
        log "执行：systemctl stop ${LUCKY_SERVICE}"
        if systemctl stop "$LUCKY_SERVICE" >/dev/null 2>&1; then
          log "systemctl stop 返回成功"
        else
          warn "systemctl stop 执行失败，将尝试直接结束进程"
        fi
      else
        warn "未找到 systemd 单元文件，将直接结束进程"
      fi
      ;;
    openrc)
      if [[ -f "/etc/init.d/${LUCKY_SERVICE}" ]]; then
        log "执行：rc-service ${LUCKY_SERVICE} stop"
        if rc-service "$LUCKY_SERVICE" stop >/dev/null 2>&1; then
          log "rc-service stop 返回成功"
        else
          warn "rc-service stop 执行失败，将尝试直接结束进程"
        fi
      else
        warn "未找到 OpenRC 服务脚本，将直接结束进程"
      fi
      ;;
    *)
      log "无 systemd / OpenRC，直接使用信号结束进程"
      ;;
  esac

  # 进程级兜底：SIGTERM → 最多等待 10 秒 → SIGKILL
  if [[ -n "$pid" ]] && kill -0 "$pid" >/dev/null 2>&1; then
    log "向 PID ${pid} 发送 SIGTERM"
    kill "$pid" >/dev/null 2>&1 || warn "发送 SIGTERM 失败（PID ${pid}）"
    i=0
    while (( i < 10 )); do
      kill -0 "$pid" >/dev/null 2>&1 || break
      sleep 1
      i=$((i + 1))
    done
    if kill -0 "$pid" >/dev/null 2>&1; then
      warn "PID ${pid} 未在 10 秒内响应 SIGTERM，发送 SIGKILL"
      kill -9 "$pid" >/dev/null 2>&1 || warn "发送 SIGKILL 失败（PID ${pid}）"
      sleep 1
    fi
  fi

  bin="$(lucky_bin 2>/dev/null || true)"
  if [[ -n "$bin" ]] && command -v pkill >/dev/null 2>&1; then
    pkill -f -- "$bin" >/dev/null 2>&1 && log "已按可执行文件路径清理同名进程：$bin" || true
  fi

  # 停止结果校验：仍在运行则中止，避免删除正在被使用的文件
  if service_running; then
    pid="$(lucky_pid 2>/dev/null || true)"
    warn "Lucky 仍在运行${pid:+（PID ${pid}）}，停止失败"
    warn "为避免删除正在使用的文件，已中止卸载流程，未删除任何程序或配置"
    printf '  请手动排查后重试：\n'
    printf '      systemctl status %s\n' "$LUCKY_SERVICE"
    printf '      journalctl -u %s -n 50 --no-pager\n' "$LUCKY_SERVICE"
    printf '      ps aux | grep -i lucky\n'
    return 1
  fi

  case "$mgr" in
    systemd)
      if systemctl disable "$LUCKY_SERVICE" >/dev/null 2>&1; then
        log "已禁用开机自启（systemctl disable ${LUCKY_SERVICE}）"
      else
        warn "禁用开机自启失败（systemctl disable ${LUCKY_SERVICE}），将继续后续步骤"
      fi
      ;;
    openrc)
      if rc-update del "$LUCKY_SERVICE" default >/dev/null 2>&1; then
        log "已移除开机自启（rc-update del ${LUCKY_SERVICE} default）"
      else
        warn "移除开机自启失败，将继续后续步骤"
      fi
      ;;
  esac

  ok "Lucky 服务已停止"
  return 0
}

# ---------------------------------------------------------------------------
# 卸载第 2 步：调用上游卸载逻辑（移除服务单元、启动项与程序，保留配置）
# 返回：0=成功；1=失败（第 3 步仍会兜底清理）
# ---------------------------------------------------------------------------
uninstall_step2_upstream() {
  printf '\n%s[2/3] 调用上游卸载逻辑（移除服务单元与程序）%s\n' "$C_BLD" "$C_RST"
  local dir logf rc=0

  if ! ensure_downloader; then
    warn "缺少 curl / wget，无法获取上游卸载脚本，跳过该步骤"
    return 1
  fi
  if ! download_installer; then
    warn "四种下载方式均失败，跳过上游卸载，改由第 3 步直接清理文件"
    return 1
  fi

  dir="$(lucky_dirs | head -n1 || true)"
  logf="/tmp/lucky-uninstall.$$.log"
  if [[ -n "$dir" ]]; then
    log "执行：sh ${INSTALL_SCRIPT} \"${INSTALLER_URL}\" --uninstall --yes --dir \"${dir}\""
    sh "$INSTALL_SCRIPT" "$INSTALLER_URL" --uninstall --yes --dir "$dir" >"$logf" 2>&1 || rc=$?
  else
    log "执行：sh ${INSTALL_SCRIPT} \"${INSTALLER_URL}\" --uninstall --yes"
    sh "$INSTALL_SCRIPT" "$INSTALLER_URL" --uninstall --yes >"$logf" 2>&1 || rc=$?
  fi

  if (( rc == 0 )); then
    ok "上游卸载脚本执行成功（服务单元与程序已由上游逻辑移除）"
    rm -f "$logf" 2>/dev/null || true
    rm -f "$INSTALL_SCRIPT" 2>/dev/null || true
    return 0
  fi

  warn "上游卸载脚本返回失败（退出码 ${rc}），输出末尾如下："
  if [[ -f "$logf" ]]; then
    tail -n 20 "$logf" 2>/dev/null | sed 's/^/      /' >&2 || true
    warn "完整日志位于 ${logf}（第 3 步清理临时文件时会一并删除，如需留存请先复制）"
  fi
  warn "将继续执行第 3 步，直接清理文件与配置"
  return 1
}

# ---------------------------------------------------------------------------
# 卸载第 3 步：删除安装目录、配置文件、日志与残留（不删除无关文件）
# 返回：0=全部删除成功；1=存在删除失败项
# ---------------------------------------------------------------------------
uninstall_step3_purge() {
  printf '\n%s[3/3] 删除安装文件、配置文件与残留%s\n' "$C_BLD" "$C_RST"
  local bin unit d f p ans do_purge total=0 failed=0
  local -a targets=() uniq=()

  # 3.1 可执行文件（含 PATH 中的 lucky 与常见安装位置）
  bin="$(lucky_bin 2>/dev/null || true)"
  if [[ -n "$bin" ]]; then targets+=("$bin"); fi
  targets+=(/usr/local/bin/lucky /usr/bin/lucky /sbin/lucky /usr/sbin/lucky
            /opt/bin/lucky /opt/sbin/lucky)

  # 3.2 服务单元与启动项
  unit="$(lucky_service_file 2>/dev/null || true)"
  if [[ -n "$unit" ]]; then targets+=("$unit"); fi
  targets+=(/etc/systemd/system/lucky.service /etc/systemd/system/lucky.service.d
            /lib/systemd/system/lucky.service /usr/lib/systemd/system/lucky.service
            /etc/init.d/lucky /etc/rc.d/lucky
            /run/lucky.pid /var/run/lucky.pid)

  # 3.3 安装 / 数据 / 配置目录
  while IFS= read -r d; do
    if [[ -n "$d" ]]; then targets+=("$d"); fi
  done < <(lucky_dirs)
  targets+=(/opt/lucky /usr/local/lucky /etc/lucky /usr/local/etc/lucky /var/lib/lucky
            /etc/lucky.daji /usr/local/etc/lucky.daji /data/lucky.daji
            /jffs/lucky.daji /etc/storage/lucky.daji)

  # 3.4 配置文件（显式列出，避免配置目录之外散落的 config 被遗漏）
  while IFS= read -r f; do
    if [[ -n "$f" ]]; then targets+=("$f"); fi
  done < <(lucky_conf_files)
  targets+=(/etc/lucky.conf /etc/lucky/lucky.conf)

  # 3.5 日志、临时文件与安装记录（/tmp 只匹配本脚本与安装器产生的明确文件名，避免误删）
  for f in /var/log/lucky* /tmp/lucky.pid /tmp/install.sh /tmp/lucky-install-v3.* \
           /tmp/lucky-uninstall.*.log \
           /etc/lucky-install-v3 /etc/lucky-install-v3-apk /etc/lucky-install-v3-ipk; do
    if [[ -e "$f" || -L "$f" ]]; then targets+=("$f"); fi
  done

  # 去重后逐个安全删除
  while IFS= read -r p; do
    if [[ -n "$p" ]]; then uniq+=("$p"); fi
  done < <(printf '%s\n' "${targets[@]}" | awk 'NF && !seen[$0]++')

  for p in "${uniq[@]}"; do
    total=$((total + 1))
    safe_rm "$p" || failed=$((failed + 1))
  done

  # 3.6 让 systemd 重新加载单元（第 2 步失败时也能清掉已删除单元的缓存）
  if [[ "$(detect_service_manager)" == "systemd" ]] && command -v systemctl >/dev/null 2>&1; then
    if systemctl daemon-reload >/dev/null 2>&1; then
      log "已执行 systemctl daemon-reload"
    else
      warn "systemctl daemon-reload 失败，建议手动执行后复查服务列表"
    fi
    systemctl reset-failed "$LUCKY_SERVICE" >/dev/null 2>&1 || true
  fi

  # 3.7 crontab 残留
  if ! clean_crontab; then failed=$((failed + 1)); fi

  # 3.8 可选：系统用户 lucky
  if id -u lucky >/dev/null 2>&1; then
    do_purge="$PURGE_USER"
    if [[ "$do_purge" != "true" && "$ASSUME_YES" != "true" ]]; then
      ans=""
      printf '是否一并删除系统用户 lucky？[y/N]: '
      IFS= read -r ans || true
      case "${ans:-}" in y|Y|yes|YES) do_purge=true ;; esac
    fi
    if [[ "$do_purge" == "true" ]]; then
      if command -v userdel >/dev/null 2>&1; then
        userdel lucky >/dev/null 2>&1 || userdel -r lucky >/dev/null 2>&1 || true
        groupdel lucky >/dev/null 2>&1 || true
        if id -u lucky >/dev/null 2>&1; then
          warn "系统用户 lucky 删除失败（可能仍有进程占用）"
          failed=$((failed + 1))
        else
          log "已删除系统用户：lucky"
        fi
      else
        warn "系统缺少 userdel，跳过删除用户 lucky"
        failed=$((failed + 1))
      fi
    else
      log "保留系统用户 lucky（如需删除: userdel lucky）"
    fi
  fi

  if (( failed == 0 )); then
    ok "已处理 ${total} 个目标（程序、服务单元、配置、日志、临时文件），无失败项"
    return 0
  fi
  warn "共处理 ${total} 个目标，其中 ${failed} 项失败，请按上方提示手动清理"
  return 1
}

cmd_uninstall() {
  # 先判断是否存在安装，避免"本来就没装"也被 root 校验拦下
  if ! lucky_installed && [[ -z "$(lucky_service_file 2>/dev/null || true)" ]]; then
    printf '\n%s未检测到 Lucky 安装（程序/服务/安装目录均不存在），无需卸载%s\n' "$C_YEL" "$C_RST"
    return 0
  fi

  need_root uninstall || return 1

  if [[ "$ASSUME_YES" != "true" ]]; then
    confirm_uninstall || { printf '已取消卸载。\n'; return 0; }
  fi

  # 先移除本脚本注册的全局快捷命令（只删带标记的文件，不影响 Lucky 程序本身）
  if [[ "$KEEP_SHORTCUT" == "true" ]]; then
    log "已指定 --keep-shortcut，保留全局快捷命令 lucky"
  else
    printf '\n%s[0/3] 移除全局快捷命令 lucky%s\n' "$C_BLD" "$C_RST"
    shortcut_remove || warn "快捷命令移除不完整，可稍后执行：sudo bash ${SCRIPT_NAME} shortcut-remove"
  fi

  printf '\n%s开始卸载 Lucky：停止服务 → 上游卸载 → 清理文件与配置%s\n' "$C_BLD" "$C_RST"

  local rc_stop=0 rc_up=0 rc_purge=0 left=0 p remain_pid
  local -a report=()

  # ---- 第 1 步：停止服务（失败则中止，避免删除正在使用的文件）----
  rc_stop=0
  uninstall_step1_stop || rc_stop=$?
  if (( rc_stop != 0 )); then
    report+=("第 1 步 停止服务     : 失败（已中止，未删除任何文件）")
    printf '\n%s%s%s\n' "$C_RED" "${report[0]}" "$C_RST" >&2
    printf '%s[结果] 卸载未执行完成，退出码 1%s\n' "$C_RED" "$C_RST" >&2
    return 1
  fi
  report+=("第 1 步 停止服务     : 成功")

  # ---- 第 2 步：上游卸载（失败不中断，第 3 步兜底）----
  rc_up=0
  uninstall_step2_upstream || rc_up=$?
  if (( rc_up == 0 )); then
    report+=("第 2 步 上游卸载     : 成功")
  else
    report+=("第 2 步 上游卸载     : 失败（已由第 3 步兜底清理）")
  fi

  # ---- 第 3 步：删除程序、配置与残留 ----
  rc_purge=0
  uninstall_step3_purge || rc_purge=$?
  if (( rc_purge == 0 )); then
    report+=("第 3 步 清理文件配置 : 成功")
  else
    report+=("第 3 步 清理文件配置 : 部分失败（见上方提示）")
  fi

  # ---- 残留复核 ----
  printf '\n%s残留检查%s\n' "$C_BLU" "$C_RST"
  for p in "$(lucky_service_file 2>/dev/null || true)" "$(lucky_bin 2>/dev/null || true)"; do
    if [[ -n "$p" && ( -e "$p" || -L "$p" ) ]]; then
      warn "仍存在：$p"
      left=1
    fi
  done
  while IFS= read -r p; do
    if [[ -n "$p" && -d "$p" ]]; then
      warn "仍存在目录：$p"
      left=1
    fi
  done < <(lucky_dirs)
  while IFS= read -r p; do
    if [[ -n "$p" && ( -e "$p" || -L "$p" ) ]]; then
      warn "仍存在配置文件：$p"
      left=1
    fi
  done < <(lucky_conf_files)
  remain_pid="$(lucky_pid 2>/dev/null || true)"
  if [[ -n "$remain_pid" ]]; then
    warn "仍有 lucky 进程在运行（PID ${remain_pid}）"
    left=1
  fi
  if (( left == 0 )); then
    ok "未检测到残留项"
  fi

  # ---- 汇总 ----
  printf '\n%s================= 卸载结果汇总 =================%s\n' "$C_BLD" "$C_RST"
  printf '%s\n' "${report[@]}"
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"

  if (( rc_up == 0 && rc_purge == 0 && left == 0 )); then
    ok "Lucky 已完整卸载（服务、程序、配置文件、日志、数据目录均已清理）"
    return 0
  fi
  warn "卸载未完全成功，请根据上方提示处理后重试；退出码 1"
  return 1
}

# ===========================================================================
# 交互菜单
# ===========================================================================
menu_state_line() { # 菜单顶部的一行当前状态提示
  if lucky_installed; then
    local state
    state="$(autostart_state)"
    printf '  当前状态: %s已安装%s  运行: %s  开机自启: %s\n' \
      "$C_GRN" "$C_RST" \
      "$(if service_running; then printf '运行中'; else printf '未运行'; fi)" \
      "$(autostart_plain "$state")"
  else
    printf '  当前状态: %s未安装%s\n' "$C_YEL" "$C_RST"
  fi
}

show_menu() {
  printf '\n%s================================================%s\n' "$C_BLD" "$C_RST"
  printf '%s        Lucky 管理菜单（release.66666.host）%s\n' "$C_BLD" "$C_RST"
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"
  menu_state_line
  printf '%s------------------------------------------------%s\n' "$C_BLD" "$C_RST"
  printf '  1) 下载安装 Lucky\n'
  printf '  2) 查看运行状态\n'
  printf '  3) 查看开机自启状态\n'
  printf '  4) 卸载 Lucky\n'
  printf '  5) 注册 / 修复全局快捷命令 lucky\n'
  printf '  6) 移除全局快捷命令 lucky\n'
  printf '  0) 退出\n'
  printf '%s================================================%s\n' "$C_BLD" "$C_RST"
}

menu_pause() {
  printf '\n按回车返回菜单...'
  IFS= read -r _ || true
}

menu_loop() {
  local choice
  while true; do
    show_menu
    printf '%s请输入选项%s [0-6]: ' "$C_BLD" "$C_RST"
    # 读不到输入（如管道结束 / Ctrl-D）时直接退出，避免死循环
    if ! IFS= read -r choice; then
      printf '\n'
      return 0
    fi
    case "${choice:-}" in
      1)
        printf '\n'
        cmd_install || true
        menu_pause
        ;;
      2)
        printf '\n'
        cmd_status || true
        menu_pause
        ;;
      3)
        printf '\n'
        cmd_autostart || true
        menu_pause
        ;;
      4)
        printf '\n'
        cmd_uninstall || true
        menu_pause
        ;;
      5)
        printf '\n'
        shortcut_install || true
        menu_pause
        ;;
      6)
        printf '\n'
        shortcut_remove || true
        menu_pause
        ;;
      0|q|Q|quit|exit)
        printf '已退出。\n'
        return 0
        ;;
      "")
        printf '%s✗ 输入不能为空，请输入 0-6 之间的数字%s\n' "$C_RED" "$C_RST"
        ;;
      *)
        printf '%s✗ 无效选项 "%s"，请输入 0-6 之间的数字%s\n' "$C_RED" "$choice" "$C_RST"
        ;;
    esac
  done
}

# ===========================================================================
# 入口分发
# ===========================================================================
main() {
  # 先解析选项，再取命令
  local args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes)      ASSUME_YES=true ;;
      -f|--force)    FORCE=true ;;
      --purge-user)  PURGE_USER=true ;;
      --no-shortcut)   NO_SHORTCUT=true ;;
      --keep-shortcut) KEEP_SHORTCUT=true ;;
      -q|--quiet)    QUIET=true ;;
      -h|--help)     usage; return 0 ;;
      --)            shift; while [[ $# -gt 0 ]]; do args+=("$1"); shift; done; break ;;
      -*)            die "未知选项: $1（使用 help 查看帮助）" ;;
      *)             args+=("$1") ;;
    esac
    shift
  done

  local cmd="${args[0]:-}"
  case "$cmd" in
    ""|menu|m)      menu_loop ;;          # 不带命令：先显示菜单，等待用户选择
    install|i)      cmd_install ;;
    status|s)       cmd_status ;;
    autostart|auto|enable-status) cmd_autostart ;;
    uninstall|remove|rm) cmd_uninstall ;;
    shortcut|short|install-shortcut) shortcut_install ;;
    shortcut-status|short-status) shortcut_status ;;
    shortcut-remove|remove-shortcut|uninstall-shortcut) shortcut_remove ;;
    help|-h|--help) usage ;;
    *) die "未知命令: $cmd（使用 help 查看帮助）" ;;
  esac
}

main "$@"
