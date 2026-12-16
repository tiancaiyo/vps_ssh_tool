#!/bin/sh
# ============================================================================
# OpenList 一键安装脚本 (Linux) - 需求/功能说明
# ============================================================================
# 功能：启动后提供交互式管理菜单，先检查当前服务器配置，再根据检查结果自动下载
#       对应 Release 包，完成校验、安装、系统服务注册与管理员初始化；安装最后
#       检测当前配置的 OpenList 端口并在 UFW 中放行；初始化阶段创建默认安装目录
#       与数据目录（/opt/openlist/data），并询问是否授予 openlist root 权限以支持
#       挂载本地文件（默认直接回车为 no，仅手动输入 yes 才启用，且明确提示风险）。
#       当不授予 root 权限（默认 no）时，额外询问是否创建本地文件夹；默认位置为
#       安装目录内 <安装目录>/local_files，支持自定义文件夹名称，属主设为 openlist
#       并赋予完整权限（rwx）。
#       下载策略：优先复用本地缓存文件（<安装目录>/cache），仅当服务器版本号高于
#       本地缓存版本、缓存缺失/损坏或资产不匹配时才重新下载并替换本地文件；
#       下载时显示进度条/进度与下载速度。
#       版本信息查看与可选更新：读取本地已安装版本号并查询云端最新可用版本号；
#       若版本不一致，展示当前版本、最新版本与更新内容摘要，并提供“立即更新”与
#       “稍后提醒/跳过”选项。更新完全由用户手动选择，不自动执行；选择跳过后保留
#       当前版本并返回主菜单，不重复弹窗。选择立即更新时先备份二进制与配置，
#       仅替换二进制并重启服务，失败自动回滚。
#       菜单支持：1. 安装 OpenList；2. 卸载 OpenList；3. 查看当前运行状态；
#                 4. 查看版本信息；0. 退出。
#       查看运行状态会检查服务/端口状态、防火墙是否放行配置端口，并显示安装时
#       保存的登录账户与密码。每个选项执行完毕后返回主菜单，支持循环操作。
#
# 用法：
#   sudo bash install-openlist.sh
#   OPENLIST_VERSION=v4.2.10 sudo -E bash install-openlist.sh   # 指定版本
#   OPENLIST_GH_PROXY= sudo -E bash install-openlist.sh   # 置空可关闭代理直连 GitHub
#   OPENLIST_DOWNLOAD_MIRROR=https://mirror.example.com/openlist sudo -E bash install-openlist.sh
#
# 支持发行版：Ubuntu / Debian / CentOS / RHEL / Rocky / AlmaLinux / Fedora /
#             Arch / Alpine / openSUSE 等常见 Linux 发行版
#
# 一、前置检查项
#   服务器配置检查中仅“操作系统”和“CPU 架构”为强制校验项，不满足时输出 [FAIL]
#   原因与处理建议后中止；内存和磁盘为非强制项，资源不足时仅输出 [WARN] 并继续安装。
#   1. 运行环境：Linux 系统、root 权限（非 root 自动尝试 sudo）、bash。
#   2. 操作系统（强制）：读取 /etc/os-release 获取发行版名称/ID/版本，结合 uname -r
#      记录内核；非 Linux 直接 [FAIL]，不在已验证发行版列表时给出 [WARN] 并继续。
#   3. CPU 架构与 libc（强制）：uname -m 识别架构，通过 /etc/alpine-release、ldd、
#      ld-musl 识别 musl/glibc，映射为对应的官方 Release 资产名；不支持的架构或
#      架构/libc 组合直接 [FAIL] 并打印全部支持的平台映射表。
#   4. 内存（非强制）：读取 /proc/meminfo（回退 free -m），总内存低于 256MB 或
#      推荐值 512MB 时输出 [WARN]，但不阻断安装流程。
#   5. 磁盘空间（非强制）：目标安装目录可用空间低于 300MB（推荐 500MB）时输出
#      [WARN] 并提示可更换目录，但不阻断安装流程、不限制用户输入。
#   6. 依赖命令：curl 或 wget 至少一个，以及 tar、gzip、sed、awk、grep、find、
#      cp、chmod、mktemp、uname；缺失时 [FAIL] 并给出对应包管理器安装命令。
#   7. 网络与端口：解析版本时检测 GitHub 可达性；端口校验 1-65535 及占用情况。
#
# 二、下载来源与 GitHub 代理
#   - 版本解析 API（直连，不走文件代理）：
#       https://api.github.com/repos/OpenListTeam/OpenList/releases/latest
#       https://api.github.com/repos/OpenListTeam/OpenList/releases/tags/<TAG>
#   - 默认下载代理前缀：https://gh-proxy.com/
#   - 拼接规则：代理地址 + 原始 GitHub URL（保留原始 URL 的 https://）
#       原始 release URL：https://github.com/OpenListTeam/OpenList/releases/download/<TAG>/<ASSET>
#       实际下载 URL  ：https://gh-proxy.com/https://github.com/OpenListTeam/OpenList/releases/download/<TAG>/<ASSET>
#       raw 文件示例  ：https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/install-openlist.sh
#   - 适用场景：公开仓库的 raw 文件（脚本/配置）、GitHub Release 安装包与校验文件等文件下载。
#   - 不适用场景：GitHub API（api.github.com）、私有仓库资源、git clone/push、Issue/PR 网页。
#   - 校验文件：同目录 md5.txt（musl 系统优先 md5-linux-musl.txt），与安装包走同一代理前缀，
#     下载后强制比对 MD5，不一致立即中止；校验文件不可用时 [WARN] 后继续。
#   - 覆盖方式：OPENLIST_GH_PROXY=<代理前缀> 可替换默认代理；OPENLIST_GH_PROXY= 置空则直连；
#     设置 OPENLIST_DOWNLOAD_MIRROR 时优先使用自定义镜像 <镜像前缀>/<TAG>/<ASSET>。
#   - 注意事项：代理仅适用于公开资源；其可用性、速度与稳定性依赖第三方服务，可能失效或限流，
#     请勿通过代理传输私密/敏感内容；如代理不可用可关闭或更换代理，脚本仍会强制校验 MD5。
#
# 三、版本匹配规则
#   - 未指定 OPENLIST_VERSION 时取最新稳定版（releases/latest）；API 不可用时回退
#     解析 https://github.com/OpenListTeam/OpenList/releases/latest 的重定向地址。
#   - 指定版本接受 vX.Y.Z 或 X.Y.Z（自动补齐前缀 v），版本号仅允许字母/数字/._-。
#   - 资产匹配：ASSET = f(CPU 架构, libc)，例如 x86_64 + glibc ->
#     openlist-linux-amd64.tar.gz；aarch64 + musl -> openlist-linux-musl-arm64.tar.gz。
#   - 若可从 API 获得 Release 资产清单，会校验目标 ASSET 是否存在；不存在时列出
#     该版本可用的 Linux 资产并提示更换版本或平台。
#
# 四、错误处理与失败提示
#   - 所有失败均输出 [FAIL] 前缀的中文原因、当前检测值与处理建议。
#   - 下载失败会提示 URL、版本、资产名、下载工具，并给出检查网络/代理、
#     设置 OPENLIST_GH_PROXY / OPENLIST_DOWNLOAD_MIRROR、指定 OPENLIST_VERSION 等建议。
#   - 未预期命令失败由 ERR trap 捕获并报告行号与退出码；临时文件由 EXIT trap 清理。
#   - 服务启动/健康检查失败时输出服务状态与最近日志的排查命令。
#
# ============================================================================

if [ -z "${BASH_VERSION:-}" ]; then
  if command -v bash >/dev/null 2>&1; then
    exec bash "$0" "$@"
  fi
  echo "错误：本脚本需要 bash，请先安装 bash 后重试（例如 Alpine: apk add bash）。" >&2
  exit 1
fi

set -Eeuo pipefail

SCRIPT_VERSION="1.7.1"
REPO="OpenListTeam/OpenList"
SERVICE_NAME="openlist"
DEFAULT_USER="admin"
DEFAULT_PORT="5244"
DEFAULT_INSTALL_DIR="/opt/openlist"
DEFAULT_GH_PROXY="https://gh-proxy.com/"

# 服务器配置要求
MIN_MEM_MB=256
RECOMMENDED_MEM_MB=512
MIN_DISK_MB=300
RECOMMENDED_DISK_MB=500

# 运行期变量
USERNAME=""
PASSWORD=""
PORT=""
INSTALL_DIR=""
DATA_DIR=""
TAG=""
ASSET=""
RELEASE_BASE=""
HTTP_CLIENT=""
INIT_SYSTEM=""
SERVICE_USER="root"
TMP_DIR=""
CACHE_DIR=""
API_BODY=""
HTTP_CODE=""
ADMIN_RESULT=""
GRANT_ROOT_PERMISSION="no"
LOCAL_FOLDER_NAME=""
LOCAL_FOLDER_PATH=""
API_BASE_PATH=""
OS_NAME=""
OS_ID="unknown"
OS_VERSION_ID="unknown"
KERNEL=""
ARCH=""
LIBC=""

# ---------- 输出与错误处理 ----------
if [ -t 1 ]; then
  C_RED=$'\033[0;31m'; C_GREEN=$'\033[0;32m'; C_YELLOW=$'\033[0;33m'
  C_BLUE=$'\033[0;34m'; C_BOLD=$'\033[1m'; C_RESET=$'\033[0m'
else
  C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_BOLD=""; C_RESET=""
fi

info()  { printf '%s[INFO]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
ok()    { printf '%s[ OK ]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()   { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
step()  { printf '\n%s==> %s%s\n' "$C_BOLD" "$C_RESET" "$*"; }
die()   { err "$*"; exit 1; }

on_error() {
  local code=$? line=$1
  err "第 ${line} 行执行失败（退出码 ${code}），安装已中止。"
  exit "$code"
}
trap 'on_error $LINENO' ERR

cleanup() {
  if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

usage() {
  cat <<EOF
OpenList 一键安装脚本 v${SCRIPT_VERSION}

用法：
  sudo bash $0
  OPENLIST_VERSION=v4.2.10 sudo -E bash $0
  OPENLIST_DOWNLOAD_MIRROR=https://mirror.example.com/openlist sudo -E bash $0

主菜单：
  启动后循环显示菜单，直至选择 0 退出；每个选项执行完毕后返回主菜单：
    1) 安装 OpenList（环境检查、下载、配置、注册服务、初始化管理员、UFW 放行端口；
       可选授予 openlist root 权限以挂载本地文件，默认回车为 No，仅输入 yes 才启用；
       未授予 root 时还会询问是否在安装目录内创建本地文件夹并授权给 openlist）
    2) 卸载 OpenList（停止并移除服务与安装目录，含 data 数据，需二次确认）
    3) 查看当前运行状态（服务/端口状态、防火墙端口放行检查、当前账号密码）
    4) 查看版本信息（显示本地已安装版本与云端最新可用版本；若版本不一致则展示
       当前版本、最新版本与更新内容摘要，并提供“立即更新”或“稍后提醒/跳过”选项，
       仅在用户手动选择立即更新时才执行更新；选择跳过则保留当前版本）
    0) 退出
  无效输入会给出提示并要求重新选择。

运行要求与前置检查（服务器配置仅操作系统与 CPU 架构为强制校验项）：
  1. 运行环境：Linux 系统、root 权限、bash；
  2. 操作系统（强制）：读取 /etc/os-release 识别发行版与内核版本；
  3. CPU 架构与 libc（强制）：uname -m + musl/glibc 识别，映射对应官方 Release 资产；
  4. 内存（非强制）：建议最低 ${MIN_MEM_MB}MB（推荐 ${RECOMMENDED_MEM_MB}MB），不足时仅警告不阻断；
  5. 磁盘（非强制）：建议目标目录可用空间 ${MIN_DISK_MB}MB（推荐 ${RECOMMENDED_DISK_MB}MB），不足时仅警告不阻断；
  6. 依赖命令：curl 或 wget，以及 tar、gzip、sed、awk、grep、find、cp、chmod 等；
  7. 配置参数：登录账户、登录密码、默认端口（1-65535 且未占用）、安装目录
     （默认 /opt/openlist，数据保存在 /opt/openlist/data；可手动输入其他绝对路径覆盖）。

下载来源、GitHub 代理与缓存：
  - 版本解析 API（直连）：https://api.github.com/repos/OpenListTeam/OpenList/releases/latest
  - 默认 GitHub 代理前缀：https://gh-proxy.com/
  - 拼接规则：代理前缀 + 原始 GitHub URL
      release 示例：https://gh-proxy.com/https://github.com/OpenListTeam/OpenList/releases/download/<TAG>/<ASSET>
      raw 文件示例：https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/install-openlist.sh
  - 适用：公开仓库 raw 文件、Release 安装包/校验文件等；不适用于 GitHub API、私有仓库、git 操作。
  - 覆盖方式：OPENLIST_GH_PROXY=<代理前缀>（置空则直连 GitHub）；
    OPENLIST_DOWNLOAD_MIRROR=<镜像前缀>（地址为 <镜像前缀>/<TAG>/<ASSET>）
  - 注意：代理稳定性/速度依赖第三方服务，仅用于公开资源；下载后仍强制进行 MD5 校验。
  - 本地缓存目录：<安装目录>/cache（可由 OPENLIST_CACHE_DIR 覆盖），缓存文件为
      <cache>/<ASSET>，版本/校验信息记录在 <cache>/cache.info
  - 缓存策略：本地文件存在且版本与目标一致（并通过已记录 MD5 校验）时直接复用，
    不再从原仓库重复下载；仅当服务器版本号高于本地缓存版本，或本地缓存缺失、
    校验失败、资产不匹配时，才重新下载到临时文件并在校验通过后替换本地缓存。
  - 下载进度：交互终端下 wget 使用 --progress=bar:force 显示进度条与速度；
    curl 使用默认进度表实时显示进度与下载速度。
  - 资产命名：按 (CPU 架构, libc) 自动匹配，例如 x86_64/glibc 对应
      openlist-linux-amd64.tar.gz，aarch64/musl 对应 openlist-linux-musl-arm64.tar.gz
  - 若可获取 Release 资产清单，会校验目标资产是否存在于该版本；不存在则列出
    可用资产并中止。

可选环境变量：
  OPENLIST_VERSION=vX.Y.Z        指定要安装的 OpenList 版本（默认自动获取最新稳定版）
  OPENLIST_GH_PROXY=<URL>        覆盖 GitHub 代理前缀（默认 https://gh-proxy.com/；设为空字符串则直连）
  OPENLIST_DOWNLOAD_MIRROR=<URL> 指定与 GitHub Release 目录结构一致的下载镜像前缀（优先于代理）
  OPENLIST_CACHE_DIR=<DIR>       覆盖默认本地缓存目录（默认 <安装目录>/cache）

失败处理：
  任一硬性检查不满足时输出 [FAIL] 原因、检测值与建议并终止；下载失败、MD5 不匹配、
  配置校验失败、服务启动或管理员初始化失败均会给出明确错误提示和排查命令。

安装流程：
  1. 环境检查（系统/架构/libc/内存/磁盘/依赖/初始化系统）
  2. 解析版本、校验 Release 资产匹配并确定下载源
  3. 交互式配置参数并校验
  4. 优先使用本地缓存安装包，仅在服务器版本更新或缓存异常时重新下载（显示进度与速度）、校验 MD5、解压安装二进制
  5. 写入端口配置、注册并启动系统服务、健康检查
  6. 创建管理员账户（或保留已有数据）并输出访问信息

版本信息查看与可选更新（菜单 4）：
  1. 读取本地已安装二进制版本号并查询云端最新可用版本号
  2. 版本一致：仅显示两个版本信息并返回主菜单
  3. 版本不一致：显示当前版本、最新版本与更新内容摘要，提供选项
       1) 立即更新（用户手动确认后执行：备份二进制与配置 -> 替换二进制 -> 重启与健康检查 -> 失败自动回滚）
       2) 稍后提醒/跳过（默认，保留当前版本，不执行任何更新，返回主菜单且不重复弹窗）
  4. 不提供自动更新，所有更新操作均由用户明确选择触发
EOF
}

# ---------- 参数解析 ----------
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    *) die "未知参数：$arg（使用 --help 查看帮助）" ;;
  esac
done

# ---------- root 权限检查 ----------
if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    info "当前非 root 用户，尝试通过 sudo 重新执行脚本..."
    SCRIPT_PATH="$0"
    if command -v readlink >/dev/null 2>&1; then
      SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
    fi
    exec sudo -E bash "$SCRIPT_PATH" "$@"
  fi
  die "请使用 root 用户运行本脚本（例如：sudo bash $0）。"
fi

# ---------- 环境检测 ----------
detect_os() {
  local sys
  sys="$(uname -s 2>/dev/null || echo unknown)"
  if [ "$sys" != "Linux" ]; then
    die "操作系统不满足要求：本脚本仅支持 Linux，当前系统为 '${sys}'。请在 Linux 服务器上运行，或使用官方 Docker 镜像部署。"
  fi
  KERNEL="$(uname -r 2>/dev/null || echo unknown)"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_NAME="${PRETTY_NAME:-${NAME:-Unknown Linux}}"
    OS_ID="${ID:-unknown}"
    OS_VERSION_ID="${VERSION_ID:-unknown}"
  else
    OS_NAME="Unknown Linux"
    OS_ID="unknown"
    OS_VERSION_ID="unknown"
    warn "无法读取 /etc/os-release，无法识别发行版信息，将按通用 Linux 尝试安装。"
  fi
  case "$OS_ID" in
    ubuntu|debian|linuxmint|kali|armbian|centos|rhel|rocky|almalinux|fedora|arch|manjaro|alpine|opensuse*|sles|anolis|opencloudos|uos|deepin|euleros)
      ok "操作系统检查通过：${OS_NAME}（ID=${OS_ID}，版本=${OS_VERSION_ID}，内核=${KERNEL}）"
      ;;
    *)
      warn "发行版标识 '${OS_ID}'（${OS_NAME}）不在已验证列表中，将尝试继续安装；若安装失败，请改用受支持的发行版或 Docker 部署。"
      ;;
  esac
}

detect_platform() {
  ARCH="$(uname -m 2>/dev/null || echo unknown)"
  if [ -z "$ARCH" ] || [ "$ARCH" = "unknown" ]; then
    die "无法识别 CPU 架构（uname -m 执行失败），无法匹配 OpenList Release 安装包。"
  fi

  LIBC=""
  if [ -f /etc/alpine-release ]; then
    LIBC="musl"
  elif command -v ldd >/dev/null 2>&1; then
    if ldd --version 2>&1 | grep -i musl >/dev/null 2>&1; then
      LIBC="musl"
    elif ldd /bin/sh 2>/dev/null | grep -i musl >/dev/null 2>&1; then
      LIBC="musl"
    elif ldd --version 2>&1 | grep -iE 'glibc|GNU libc' >/dev/null 2>&1; then
      LIBC="glibc"
    fi
  fi
  if [ -z "$LIBC" ] && ls /lib/ld-musl-* >/dev/null 2>&1; then
    LIBC="musl"
  fi
  if [ -z "$LIBC" ]; then
    LIBC="glibc"
    warn "无法明确识别系统 libc 类型，将按常见 glibc 处理；如为 musl 系统请确认。"
  fi
  ok "平台检查通过：CPU 架构=${ARCH}，libc=${LIBC}"
}

print_supported_platforms() {
  cat >&2 <<'EOF'
支持的平台映射（CPU 架构 / libc -> Release 资产）：
  x86_64|amd64    glibc: openlist-linux-amd64.tar.gz          musl: openlist-linux-musl-amd64.tar.gz
  aarch64|arm64   glibc: openlist-linux-arm64.tar.gz          musl: openlist-linux-musl-arm64.tar.gz
  armv7l|armv7    glibc: openlist-linux-arm-7.tar.gz          musl: openlist-linux-musleabihf-armv7l.tar.gz
  armv6l|armv6    glibc: openlist-linux-arm-6.tar.gz          musl: openlist-linux-musleabihf-armv6l.tar.gz
  i386|i686       glibc: openlist-linux-386.tar.gz            musl: 无官方包
  riscv64         glibc: openlist-linux-riscv64.tar.gz        musl: 无官方包
  loongarch64     glibc: openlist-linux-loong64.tar.gz        musl: openlist-linux-musl-loong64.tar.gz
  ppc64le         glibc: openlist-linux-ppc64le.tar.gz        musl: openlist-linux-musl-ppc64le.tar.gz
  s390x           glibc: openlist-linux-s390x.tar.gz          musl: openlist-linux-musl-s390x.tar.gz
EOF
}

detect_asset() {
  local name=""
  if [ -z "${ARCH:-}" ]; then ARCH="$(uname -m 2>/dev/null || echo unknown)"; fi
  if [ -z "${LIBC:-}" ]; then LIBC="glibc"; fi
  case "$ARCH" in
    x86_64|amd64)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musl-amd64.tar.gz"
      else name="openlist-linux-amd64.tar.gz"; fi ;;
    aarch64|arm64)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musl-arm64.tar.gz"
      else name="openlist-linux-arm64.tar.gz"; fi ;;
    armv7l|armv7)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musleabihf-armv7l.tar.gz"
      else name="openlist-linux-arm-7.tar.gz"; fi ;;
    armv6l|armv6)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musleabihf-armv6l.tar.gz"
      else name="openlist-linux-arm-6.tar.gz"; fi ;;
    i386|i686)
      if [ "$LIBC" = "musl" ]; then
        print_supported_platforms
        die "平台不满足要求：架构=${ARCH}，libc=${LIBC}，该组合暂无官方二进制包。请使用 glibc 发行版、Docker 多架构镜像或源码构建。"
      else name="openlist-linux-386.tar.gz"; fi ;;
    riscv64)
      if [ "$LIBC" = "musl" ]; then
        print_supported_platforms
        die "平台不满足要求：架构=${ARCH}，libc=${LIBC}，该组合暂无官方二进制包。请使用 glibc 发行版、Docker 多架构镜像或源码构建。"
      else name="openlist-linux-riscv64.tar.gz"; fi ;;
    loongarch64|loong64)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musl-loong64.tar.gz"
      else name="openlist-linux-loong64.tar.gz"; fi ;;
    ppc64le)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musl-ppc64le.tar.gz"
      else name="openlist-linux-ppc64le.tar.gz"; fi ;;
    s390x)
      if [ "$LIBC" = "musl" ]; then name="openlist-linux-musl-s390x.tar.gz"
      else name="openlist-linux-s390x.tar.gz"; fi ;;
    *)
      print_supported_platforms
      die "平台不满足要求：不支持的 CPU 架构 '${ARCH}'（libc=${LIBC}），暂无对应官方 Release 安装包。可使用 Docker 多架构镜像或在受支持平台上部署。"
      ;;
  esac
  printf '%s' "$name"
}

pkg_hint() {
  if command -v apt-get >/dev/null 2>&1; then
    printf 'apt-get update && apt-get install -y curl tar gzip coreutils'
  elif command -v dnf >/dev/null 2>&1; then
    printf 'dnf install -y curl tar gzip coreutils'
  elif command -v yum >/dev/null 2>&1; then
    printf 'yum install -y curl tar gzip coreutils'
  elif command -v apk >/dev/null 2>&1; then
    printf 'apk add --no-cache curl tar gzip coreutils bash'
  elif command -v pacman >/dev/null 2>&1; then
    printf 'pacman -Sy --noconfirm curl tar gzip coreutils'
  elif command -v zypper >/dev/null 2>&1; then
    printf 'zypper install -y curl tar gzip coreutils'
  else
    printf '请使用系统包管理器安装缺失的命令'
  fi
}

detect_init_system() {
  if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    INIT_SYSTEM="systemd"
  elif command -v rc-service >/dev/null 2>&1 && [ -d /etc/runlevels ]; then
    INIT_SYSTEM="openrc"
  else
    INIT_SYSTEM="sysv"
  fi
}

check_dependencies() {
  local missing=()
  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    missing+=("curl 或 wget")
  fi
  local c
  for c in tar gzip sed awk grep find cp chmod mktemp uname; do
    if ! command -v "$c" >/dev/null 2>&1; then
      missing+=("$c")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    err "缺少必要命令：${missing[*]}"
    err "请先安装依赖后重试，例如：$(pkg_hint)"
    exit 1
  fi
  if command -v curl >/dev/null 2>&1; then
    HTTP_CLIENT="curl"
  else
    HTTP_CLIENT="wget"
  fi
  ok "必要命令检查通过（下载工具：${HTTP_CLIENT}）"

  # 检测 init 系统
  detect_init_system
  info "检测到服务管理方式：${INIT_SYSTEM}"
}

check_memory() {
  local total_kb="" avail_kb="" total_mb="" avail_mb="" extra=""
  if [ -r /proc/meminfo ]; then
    total_kb="$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null || true)"
    avail_kb="$(awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo 2>/dev/null || true)"
    if [ -n "$total_kb" ]; then total_mb=$((total_kb / 1024)); fi
    if [ -n "$avail_kb" ]; then avail_mb=$((avail_kb / 1024)); fi
  fi
  if [ -z "$total_mb" ] && command -v free >/dev/null 2>&1; then
    total_mb="$(free -m 2>/dev/null | awk '/^Mem:/ {print $2; exit}' || true)"
    avail_mb="$(free -m 2>/dev/null | awk '/^Mem:/ {print $7; exit}' || true)"
  fi
  if [ -z "$total_mb" ] || ! [[ "$total_mb" =~ ^[0-9]+$ ]]; then
    warn "无法读取内存信息（/proc/meminfo 与 free 均不可用），跳过内存检查。"
    return 0
  fi
  local mem_warn=0
  if [ "$total_mb" -lt "$MIN_MEM_MB" ]; then
    warn "内存偏低（非强制检查）：检测到总内存 ${total_mb}MB，低于建议最低 ${MIN_MEM_MB}MB（推荐 ${RECOMMENDED_MEM_MB}MB）。安装将继续，但运行可能不稳定或失败。"
    mem_warn=1
  elif [ "$total_mb" -lt "$RECOMMENDED_MEM_MB" ]; then
    warn "内存偏低（非强制检查）：检测到总内存 ${total_mb}MB（推荐至少 ${RECOMMENDED_MEM_MB}MB），安装可继续，但大目录/媒体库/传输任务场景可能不稳定。"
    mem_warn=1
  fi
  if [ -n "$avail_mb" ] && [[ "$avail_mb" =~ ^[0-9]+$ ]]; then
    if [ "$avail_mb" -lt 64 ]; then
      warn "当前可用内存仅 ${avail_mb}MB，安装/启动过程可能因内存紧张失败，建议先释放内存。"
      mem_warn=1
    fi
    extra="，当前可用约 ${avail_mb}MB"
  fi
  if [ "$mem_warn" -eq 0 ]; then
    ok "内存检查通过：总内存 ${total_mb}MB${extra}"
  else
    warn "内存检查结果：总内存 ${total_mb}MB${extra}（非强制检查，不阻断安装流程）"
  fi
  return 0
}

check_disk_space() {
  local dir="$1"
  local ancestor="$dir"
  local avail=""
  while [ ! -d "$ancestor" ]; do
    ancestor="$(dirname "$ancestor")"
  done
  avail="$(df -Pm "$ancestor" 2>/dev/null | awk 'NR==2 {print $4}' || true)"
  if [ -z "$avail" ] || ! [[ "$avail" =~ ^[0-9]+$ ]]; then
    warn "无法检测 ${ancestor} 所在磁盘剩余空间，跳过默认位置检查。"
    return 0
  fi
  if [ "$avail" -lt "$MIN_DISK_MB" ]; then
    warn "磁盘空间偏低（非强制检查）：${ancestor} 可用 ${avail}MB，低于建议最低 ${MIN_DISK_MB}MB（推荐 ${RECOMMENDED_DISK_MB}MB）。安装将继续，但可能因空间不足导致下载/解压/运行失败；可在配置步骤更换到空间充足的安装目录。"
    return 0
  fi
  if [ "$avail" -lt "$RECOMMENDED_DISK_MB" ]; then
    warn "磁盘空间偏低（非强制检查）：${ancestor} 可用 ${avail}MB（推荐 ${RECOMMENDED_DISK_MB}MB），安装可继续。"
  else
    ok "磁盘空间检查通过：${ancestor} 可用约 ${avail}MB"
  fi
}

# ---------- 网络与版本解析 ----------
fetch_text() {
  local url="$1"
  if [ "$HTTP_CLIENT" = "curl" ]; then
    curl -fsSL --max-time 30 --retry 2 --retry-delay 2 "$url"
  else
    wget -qO- --timeout=30 --tries=2 "$url"
  fi
}

fetch_file() {
  local url="$1" out="$2"
  if [ "$HTTP_CLIENT" = "curl" ]; then
    if [ -t 1 ]; then
      # curl 默认进度表实时显示进度百分比与下载速度
      curl -fL --retry 3 --retry-delay 2 -o "$out" "$url"
    else
      curl -fsSL --retry 3 --retry-delay 2 -o "$out" "$url"
    fi
  else
    if [ -t 1 ] && wget --help 2>&1 | grep -- '--progress' >/dev/null 2>&1; then
      # GNU wget 进度条同时显示百分比、进度条与下载速度
      wget --progress=bar:force --tries=3 --timeout=30 -O "$out" "$url"
    else
      wget -q --tries=3 --timeout=30 -O "$out" "$url"
    fi
  fi
}

verify_file_md5() {
  local file="$1" expected="$2" actual=""
  if [ -z "$expected" ] || ! command -v md5sum >/dev/null 2>&1; then
    return 0
  fi
  actual="$(md5sum "$file" 2>/dev/null | awk '{print $1}' || true)"
  [ -n "$actual" ] && [ "$actual" = "$expected" ]
}

get_cache_field() {
  local file="$1" key="$2"
  sed -n "s/^${key}=//p" "$file" 2>/dev/null | head -n 1 || true
}

version_gt() {
  # 返回 0 表示 $1 的语义版本号大于 $2；否则返回 1
  local va="${1#v}" vb="${2#v}" i ai bi n
  va="${va%%-*}"
  vb="${vb%%-*}"
  local -a a b
  IFS='.' read -r -a a <<< "$va" || true
  IFS='.' read -r -a b <<< "$vb" || true
  n=${#a[@]}
  if [ "${#b[@]}" -gt "$n" ]; then n="${#b[@]}"; fi
  for ((i = 0; i < n; i++)); do
    ai="${a[i]:-0}"
    bi="${b[i]:-0}"
    ai="${ai//[^0-9]/}"
    bi="${bi//[^0-9]/}"
    ai="${ai:-0}"
    bi="${bi:-0}"
    if [ "$((10#$ai))" -gt "$((10#$bi))" ]; then
      return 0
    fi
    if [ "$((10#$ai))" -lt "$((10#$bi))" ]; then
      return 1
    fi
  done
  return 1
}

build_release_base() {
  local tag="$1" mirror="${OPENLIST_DOWNLOAD_MIRROR:-}" proxy="${OPENLIST_GH_PROXY-$DEFAULT_GH_PROXY}"
  if [ -n "$mirror" ]; then
    printf '%s/%s' "${mirror%/}" "$tag"
  elif [ -n "$proxy" ]; then
    printf '%shttps://github.com/%s/releases/download/%s' "${proxy%/}/" "$REPO" "$tag"
  else
    printf 'https://github.com/%s/releases/download/%s' "$REPO" "$tag"
  fi
}

resolve_release() {
  step "检查网络并解析 OpenList 版本与安装包"
  local json="" tag="" api_url="" ver_input=""
  if [ -n "${OPENLIST_VERSION:-}" ]; then
    ver_input="${OPENLIST_VERSION#v}"
    ver_input="${ver_input#V}"
    if ! [[ "$ver_input" =~ ^[0-9A-Za-z][0-9A-Za-z._-]*$ ]]; then
      die "版本号格式无效：'${OPENLIST_VERSION}'。合法示例：v4.2.10 或 4.2.10。"
    fi
    TAG="v${ver_input}"
    api_url="https://api.github.com/repos/${REPO}/releases/tags/${TAG}"
    json="$(fetch_text "$api_url" 2>/dev/null || true)"
    if [ -z "$json" ]; then
      warn "无法访问 ${api_url} 获取 ${TAG} 的发布信息（网络受限或版本不存在），将跳过资产预校验并尝试从下载源直接获取。"
    fi
  else
    api_url="https://api.github.com/repos/${REPO}/releases/latest"
    json="$(fetch_text "$api_url" 2>/dev/null || true)"
    if [ -n "$json" ]; then
      tag="$(printf '%s\n' "$json" | awk -F'"' '/"tag_name"/ && tag == "" { tag = $4 } END { if (tag != "") print tag }' || true)"
    fi
    if [ -z "$tag" ]; then
      info "GitHub API 不可用或受限，尝试通过 releases/latest 重定向解析版本..."
      if [ "$HTTP_CLIENT" = "curl" ]; then
        tag="$(curl -fsSLI --max-time 20 -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest" 2>/dev/null | sed -n 's#.*/tag/##p' || true)"
      else
        tag="$(wget -qO- --timeout=20 --max-redirect=0 "https://github.com/${REPO}/releases/latest" 2>&1 | sed -n 's#.*Location: .*releases/tag/##p' | tr -d '\r\n' || true)"
      fi
    fi
    if [ -z "$tag" ]; then
      die "无法获取 OpenList 最新版本信息：访问 ${api_url} 失败且重定向解析失败。可能原因：服务器无法访问 GitHub、DNS 解析失败、代理配置异常或 GitHub API 触发限流。处理建议：检查网络/DNS/代理后重试；或直接指定版本：OPENLIST_VERSION=v4.2.10 sudo -E bash $0；或使用镜像源/Docker 部署。"
    fi
    if ! [[ "$tag" =~ ^v[0-9A-Za-z._-]+$ ]]; then
      die "解析到的最新版本标签格式异常：'${tag}'，已中止安装。请手动指定版本 OPENLIST_VERSION=vX.Y.Z 后重试。"
    fi
    TAG="$tag"
    if [ -z "$json" ]; then
      json="$(fetch_text "https://api.github.com/repos/${REPO}/releases/tags/${TAG}" 2>/dev/null || true)"
    fi
  fi

  if ! ASSET="$(detect_asset)"; then
    exit 1
  fi
  RELEASE_BASE="$(build_release_base "$TAG")"
  if [ -n "${OPENLIST_DOWNLOAD_MIRROR:-}" ]; then
    info "使用自定义下载镜像：${RELEASE_BASE}"
  elif [ -n "${OPENLIST_GH_PROXY-$DEFAULT_GH_PROXY}" ]; then
    info "使用 GitHub 代理下载：${RELEASE_BASE}"
  else
    info "直连 GitHub 下载：${RELEASE_BASE}"
  fi

  # 若获得 Release JSON，校验当前平台资产是否存在于该版本
  if [ -n "$json" ]; then
    if printf '%s\n' "$json" | grep "\"name\"[[:space:]]*:[[:space:]]*\"${ASSET}\"" >/dev/null 2>&1; then
      ok "版本匹配通过：${TAG} 包含适配当前平台（${ARCH}/${LIBC}）的资产 ${ASSET}"
    else
      err "版本/资产不匹配：Release ${TAG} 中不存在适配当前平台（架构=${ARCH}，libc=${LIBC}）的资产 ${ASSET}。"
      local avail_linux=""
      avail_linux="$(printf '%s\n' "$json" | grep '"name"' | grep -oE 'openlist-linux[^"]+\.tar\.gz' | sort -u | tr '\n' ' ' || true)"
      if [ -n "$avail_linux" ]; then
        err "该版本可用的 Linux 资产：${avail_linux}"
      else
        err "未能从发布信息中解析出任何 Linux 资产，版本 ${TAG} 可能不存在或发布信息异常。"
      fi
      die "请确认版本号正确，或更换版本/受支持平台后重试（也可使用官方 Docker 多架构镜像部署）。"
    fi
  else
    warn "未获取到 Release 资产清单，跳过资产存在性预校验；将在下载阶段验证 ${ASSET}（下载源：${RELEASE_BASE}）。"
  fi
  ok "目标版本：${TAG}；安装包：${ASSET}；下载源：${RELEASE_BASE}"
}

# ---------- 交互式配置 ----------
gen_password() {
  local p
  while true; do
    p="$(dd if=/dev/urandom bs=256 count=1 2>/dev/null | LC_ALL=C tr -dc 'A-Za-z0-9@#%_+=' | cut -c1-16)"
    if [ "${#p}" -ge 12 ]; then
      printf '%s' "$p"
      return 0
    fi
  done
}

port_in_use() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    if ss -ltn 2>/dev/null | awk 'NR>1 {print $4}' | grep -E "[:.]${port}$" >/dev/null 2>&1; then
      return 0
    fi
    return 1
  elif command -v netstat >/dev/null 2>&1; then
    if netstat -ltn 2>/dev/null | awk 'NR>2 {print $4}' | grep -E "[:.]${port}$" >/dev/null 2>&1; then
      return 0
    fi
    return 1
  else
    if (exec 3<>"/dev/tcp/127.0.0.1/${port}") 2>/dev/null; then
      return 0
    fi
    return 1
  fi
}

port_owned_by_openlist() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -ltnp 2>/dev/null | awk -v p=":${port}" '$4 ~ (p "$") && /"openlist"/ {found=1} END {exit !found}'
    return $?
  elif command -v netstat >/dev/null 2>&1; then
    netstat -ltnp 2>/dev/null | awk -v p=":${port}" '$4 ~ (p "$") && /"openlist"/ {found=1} END {exit !found}'
    return $?
  fi
  return 1
}

service_active() {
  if [ "$INIT_SYSTEM" = "systemd" ]; then
    systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null && return 0
  fi
  if [ -x "/etc/init.d/${SERVICE_NAME}" ] && "/etc/init.d/${SERVICE_NAME}" status >/dev/null 2>&1; then
    return 0
  fi
  if [ -f "/var/run/${SERVICE_NAME}.pid" ] && kill -0 "$(cat "/var/run/${SERVICE_NAME}.pid" 2>/dev/null)" 2>/dev/null; then
    return 0
  fi
  return 1
}

validate_username() {
  local v="$1"
  local LC_ALL=C
  if ! [[ "$v" =~ ^[A-Za-z0-9._-]{2,32}$ ]]; then
    err "账户名需为 2-32 位字母、数字、点(.)、下划线(_)或连字符(-)。"
    return 1
  fi
  case "$v" in
    guest|GUEST|Guest)
      err "账户名不能为 guest（系统保留账户）。"
      return 1 ;;
  esac
  return 0
}

validate_password() {
  local v="$1"
  local LC_ALL=C
  if [ -z "$v" ]; then
    err "密码不能为空。"
    return 1
  fi
  if ! [[ "$v" =~ ^[[:graph:]]+$ ]]; then
    err "密码只能包含可见 ASCII 字符（不含空格、中文或控制字符），长度不限。"
    return 1
  fi
  return 0
}

validate_port() {
  local v="$1"
  if ! [[ "$v" =~ ^[0-9]+$ ]] || [ "$v" -lt 1 ] || [ "$v" -gt 65535 ]; then
    err "端口号需为 1-65535 之间的整数。"
    return 1
  fi
  if port_in_use "$v"; then
    if port_owned_by_openlist "$v"; then
      warn "检测到端口 ${v} 正被现有 OpenList 进程占用，安装时将停止并重启服务。"
    elif service_active; then
      warn "检测到端口 ${v} 已被占用，且存在运行中的 OpenList 服务，安装时将重启服务。"
    else
      err "端口 ${v} 已被其他进程占用，请更换端口。"
      return 1
    fi
  fi
  if [ "$v" -lt 1024 ]; then
    warn "端口 ${v} 为特权端口，请确保防火墙/权限配置正确。"
  fi
  return 0
}

validate_install_dir() {
  local v="$1" ancestor avail
  local LC_ALL=C
  if ! [[ "$v" =~ ^/[A-Za-z0-9._/@+-]+$ ]]; then
    err "安装目录必须是绝对路径，且仅包含字母、数字及 . _ - / @ + 等字符（不含空格）。"
    return 1
  fi
  if [ "$v" = "/" ] || [[ "$v" == *".."* ]]; then
    err "安装目录不能为根目录或包含 '..'。"
    return 1
  fi
  if [ -e "$v" ] && [ ! -d "$v" ]; then
    err "${v} 已存在但不是目录。"
    return 1
  fi
  ancestor="$v"
  while [ ! -d "$ancestor" ]; do
    ancestor="$(dirname "$ancestor")"
  done
  avail="$(df -Pm "$ancestor" 2>/dev/null | awk 'NR==2 {print $4}' || true)"
  if [ -n "$avail" ] && [[ "$avail" =~ ^[0-9]+$ ]]; then
    if [ "$avail" -lt "$MIN_DISK_MB" ]; then
      warn "磁盘空间偏低（非强制检查）：目录 ${v} 所在分区可用 ${avail}MB，低于建议最低 ${MIN_DISK_MB}MB（推荐 ${RECOMMENDED_DISK_MB}MB）。不阻断安装，但可能因空间不足导致下载/解压/运行失败，建议清理磁盘或更换目录。"
      return 0
    fi
    if [ "$avail" -lt "$RECOMMENDED_DISK_MB" ]; then
      warn "目录 ${v} 所在分区可用 ${avail}MB（推荐 ${RECOMMENDED_DISK_MB}MB），安装可继续。"
    fi
  else
    warn "无法检测目录 ${v} 所在分区剩余空间，跳过磁盘空间校验。"
  fi
  return 0
}

trim() {
  printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

prompt_value() {
  local label="$1" default="$2" validator="$3" hint="$4" input
  while true; do
    printf '%s\n' "$hint"
    read -r -p "${label} [${default}]: " input || true
    input="$(trim "${input:-$default}")"
    if $validator "$input"; then
      PROMPT_RESULT="$input"
      return 0
    fi
    warn "输入无效，请重新输入。"
  done
}

prompt_password() {
  local input
  echo "登录密码：可见 ASCII 字符（不含空格），长度不限；输入内容明文显示，直接回车将自动生成随机密码。"
  while true; do
    printf '%s' "登录密码 [直接回车自动生成随机密码]: "
    read -r input || true
    if [ -z "$input" ]; then
      input="$(gen_password)"
      info "未输入密码，已自动生成随机密码：${input}"
    fi
    if validate_password "$input"; then
      PROMPT_RESULT="$input"
      return 0
    fi
    warn "输入无效，请重新输入。"
  done
}

prompt_root_permission() {
  local input=""
  echo "是否为 OpenList 授予 root 权限（用于挂载/访问服务器本地任意目录）？"
  echo "  风险提示：授予 root 权限后，OpenList 服务进程将以 root 身份运行，可读写服务器任意文件；"
  echo "            一旦 OpenList 存在漏洞、弱口令或被未授权访问，攻击者可能完全控制整台服务器，风险极高。"
  echo "  默认行为：直接回车 = no（不授予），服务以低权限系统用户 openlist 运行；"
  echo "            不授予时挂载本地目录需自行确保 openlist 用户具备对应目录权限。"
  echo "  启用条件：仅当手动输入 yes（小写）时才授予 root 权限；输入其他任何内容均视为 no。"
  printf '%s' "是否授予 root 权限？[yes/No，默认 No]: "
  read -r input || true
  input="$(trim "$input")"
  if [ "$input" = "yes" ]; then
    GRANT_ROOT_PERMISSION="yes"
    warn "已选择授予 root 权限：OpenList 服务将以 root 用户运行，请自行承担相应安全风险。"
  else
    GRANT_ROOT_PERMISSION="no"
    if [ -n "$input" ]; then
      info "输入 '${input}' 不是 yes，按默认 no 处理：不授予 root 权限。"
    else
      info "直接回车，按默认 no 处理：不授予 root 权限。"
    fi
  fi
}

validate_local_folder_name() {
  local v="$1"
  local LC_ALL=C
  if [ "$v" = "." ] || [ "$v" = ".." ]; then
    err "文件夹名称不能为 . 或 ..。"
    return 1
  fi
  if [ "$v" = "data" ]; then
    err "文件夹名称不能为 data（与 OpenList 数据目录冲突）。"
    return 1
  fi
  if ! [[ "$v" =~ ^[A-Za-z0-9._-]{1,64}$ ]]; then
    err "文件夹名称只能包含 1-64 位字母、数字、点(.)、下划线(_)或连字符(-)，且不能包含 / 或空格。"
    return 1
  fi
  if [ -e "${INSTALL_DIR}/${v}" ] && [ ! -d "${INSTALL_DIR}/${v}" ]; then
    err "路径 ${INSTALL_DIR}/${v} 已存在但不是目录。"
    return 1
  fi
  return 0
}

prompt_create_local_folder() {
  local answer="" name=""
  echo "是否需要创建本地文件夹（用于存放/挂载本地文件）？"
  echo "  说明：当前未授予 OpenList root 权限，可在 OpenList 安装目录内创建专用本地文件夹，"
  echo "        创建后会将属主设置为 openlist 并赋予完整读写执行权限，便于 OpenList 访问。"
  echo "  默认位置：${INSTALL_DIR}/local_files（名称可自定义）"
  printf '%s' "是否创建本地文件夹？[y/N，默认 No]: "
  read -r answer || true
  answer="$(trim "$answer")"
  case "$answer" in
    y|Y|yes|YES) ;;
    *)
      LOCAL_FOLDER_NAME=""
      LOCAL_FOLDER_PATH=""
      info "不创建本地文件夹。"
      return 0 ;;
  esac
  while true; do
    printf '%s' "请输入本地文件夹名称 [local_files]: "
    read -r name || true
    name="$(trim "$name")"
    if [ -z "$name" ]; then
      name="local_files"
    fi
    if validate_local_folder_name "$name"; then
      LOCAL_FOLDER_NAME="$name"
      LOCAL_FOLDER_PATH="${INSTALL_DIR}/${name}"
      return 0
    fi
    warn "输入无效，请重新输入文件夹名称（不能包含 /、空格或 ..，且不能为 data）。"
  done
}

collect_config() {
  step "交互式配置安装参数"
  echo "可直接回车使用默认值，输入后回车即可自定义修改。"

  prompt_value "登录账户" "$DEFAULT_USER" validate_username \
    "登录账户：管理员用户名（2-32 位字母/数字/._-，默认 admin）"
  USERNAME="$PROMPT_RESULT"

  prompt_password
  PASSWORD="$PROMPT_RESULT"

  prompt_value "默认端口号" "$DEFAULT_PORT" validate_port \
    "默认端口号：OpenList Web/API 监听端口（1-65535，默认 5244）"
  PORT="$PROMPT_RESULT"

  prompt_value "默认安装目录" "$DEFAULT_INSTALL_DIR" validate_install_dir \
    "默认安装目录：绝对路径（默认 /opt/openlist，数据保存在其下 data/；可直接回车使用默认值或输入自定义路径）"
  INSTALL_DIR="${PROMPT_RESULT%/}"
  DATA_DIR="${INSTALL_DIR}/data"

  prompt_root_permission
  if [ "${GRANT_ROOT_PERMISSION:-no}" = "yes" ]; then
    LOCAL_FOLDER_NAME=""
    LOCAL_FOLDER_PATH=""
  else
    prompt_create_local_folder
  fi
}

confirm_config() {
  local answer note=""
  while true; do
    collect_config
    if [ -d "$INSTALL_DIR" ] && [ -n "$(ls -A "$INSTALL_DIR" 2>/dev/null || true)" ]; then
      note="（目录非空：将保留已有 data/ 数据，覆盖 openlist 二进制并更新端口配置）"
    else
      note=""
    fi
    step "请确认安装配置"
    printf '  %-12s %s\n' "登录账户：" "$USERNAME"
    printf '  %-12s %s\n' "登录密码：" "$PASSWORD"
    printf '  %-12s %s\n' "默认端口号：" "$PORT"
    printf '  %-12s %s\n' "安装目录：" "$INSTALL_DIR"
    printf '  %-12s %s\n' "数据目录：" "$DATA_DIR"
    if [ "${GRANT_ROOT_PERMISSION:-no}" = "yes" ]; then
      printf '  %-12s %s\n' "root 权限：" "yes（服务将以 root 运行，可访问任意本地目录，存在高风险）"
    else
      printf '  %-12s %s\n' "root 权限：" "no（默认，服务以低权限用户 openlist 运行）"
      if [ -n "${LOCAL_FOLDER_PATH:-}" ]; then
        printf '  %-12s %s\n' "本地文件夹：" "${LOCAL_FOLDER_PATH}（将创建并设置属主 openlist，权限 755）"
      else
        printf '  %-12s %s\n' "本地文件夹：" "不创建"
      fi
    fi
    if [ -n "$note" ]; then warn "注意：${note}"; fi
    read -r -p "确认以上配置并开始安装？[Y/n] " answer || true
    case "$(trim "${answer:-Y}")" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) info "重新配置参数..." ;;
      *) warn "请输入 y（确认）或 n（重新配置）。" ;;
    esac
  done
}

# ---------- 安装步骤 ----------
stop_existing_service() {
  if ! service_active; then
    return 0
  fi
  info "停止现有 ${SERVICE_NAME} 服务..."
  case "$INIT_SYSTEM" in
    systemd) systemctl stop "$SERVICE_NAME" >/dev/null 2>&1 || true ;;
    openrc)  rc-service "$SERVICE_NAME" stop >/dev/null 2>&1 || true ;;
    sysv)    [ -x "/etc/init.d/${SERVICE_NAME}" ] && "/etc/init.d/${SERVICE_NAME}" stop >/dev/null 2>&1 || true ;;
  esac
  sleep 1
}

download_release() {
  step "准备 OpenList ${TAG} 安装包（优先使用本地缓存）"
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/openlist-install.XXXXXX")"
  CACHE_DIR="${OPENLIST_CACHE_DIR:-${INSTALL_DIR}/cache}"
  if ! mkdir -p "$CACHE_DIR"; then
    die "无法创建本地缓存目录：${CACHE_DIR}"
  fi

  local md5_name="md5.txt"
  if [ "$LIBC" = "musl" ]; then md5_name="md5-linux-musl.txt"; fi
  local archive="${CACHE_DIR}/${ASSET}"
  local cache_info="${CACHE_DIR}/cache.info"
  local cached_tag="" cached_asset="" cached_md5=""
  if [ -f "$cache_info" ]; then
    cached_tag="$(get_cache_field "$cache_info" version)"
    cached_asset="$(get_cache_field "$cache_info" asset)"
    cached_md5="$(get_cache_field "$cache_info" md5)"
  fi

  local need_download=1 reason=""
  if [ ! -f "$archive" ] || [ -z "$cached_tag" ] || [ -z "$cached_asset" ]; then
    need_download=1
    reason="未找到可用的本地缓存文件，需要从下载源获取"
  elif [ "$cached_asset" != "$ASSET" ]; then
    need_download=1
    reason="本地缓存资产 ${cached_asset} 与当前平台资产 ${ASSET} 不匹配，需要重新下载"
  elif [ "$cached_tag" = "$TAG" ]; then
    if [ -n "$cached_md5" ] && command -v md5sum >/dev/null 2>&1; then
      if verify_file_md5 "$archive" "$cached_md5"; then
        need_download=0
        reason="本地缓存版本 ${cached_tag} 与目标版本一致且 MD5 校验通过，跳过下载"
      else
        need_download=1
        reason="本地缓存文件 ${archive} MD5 校验失败，需要重新下载"
      fi
    else
      need_download=0
      reason="本地缓存版本 ${cached_tag} 与目标版本一致，跳过下载"
    fi
  elif version_gt "$TAG" "$cached_tag"; then
    need_download=1
    reason="服务器版本 ${TAG} 高于本地缓存版本 ${cached_tag}，将重新下载并替换本地文件"
  elif version_gt "$cached_tag" "$TAG"; then
    if [ -n "$cached_md5" ] && command -v md5sum >/dev/null 2>&1; then
      if verify_file_md5 "$archive" "$cached_md5"; then
        need_download=0
        reason="本地缓存版本 ${cached_tag} 高于服务器版本 ${TAG}，按规则不重新下载，使用本地缓存"
        TAG="$cached_tag"
      else
        need_download=1
        reason="本地缓存文件 MD5 校验失败，需要重新下载服务器版本 ${TAG}"
      fi
    else
      need_download=0
      reason="本地缓存版本 ${cached_tag} 高于服务器版本 ${TAG}，按规则不重新下载，使用本地缓存"
      TAG="$cached_tag"
    fi
  else
    need_download=1
    reason="无法比较本地缓存版本 ${cached_tag} 与服务器版本 ${TAG}，重新下载"
  fi

  if [ "$need_download" -eq 1 ]; then
    info "$reason"
    local url="${RELEASE_BASE}/${ASSET}"
    local archive_new="${archive}.downloading"
    rm -f "$archive_new" 2>/dev/null || true
    info "下载地址：${url}"
    if ! fetch_file "$url" "$archive_new"; then
      rm -f "$archive_new" 2>/dev/null || true
      err "安装包下载失败：${url}"
      err "目标版本：${TAG}；匹配资产：${ASSET}；下载工具：${HTTP_CLIENT}"
      err "可能原因：服务器无法访问 GitHub、DNS 解析失败、代理配置异常、下载超时，或该版本不存在资产 ${ASSET}。"
      err "处理建议：检查网络/DNS；更换 GitHub 代理前缀（OPENLIST_GH_PROXY=<前缀>，置空可直连）或设置镜像源（OPENLIST_DOWNLOAD_MIRROR=<镜像前缀>）；或指定其他版本 OPENLIST_VERSION=vX.Y.Z。"
      exit 1
    fi

    local md5_file="${TMP_DIR}/${md5_name}" expected="" actual="" saved_md5=""
    if fetch_text "${RELEASE_BASE}/${md5_name}" > "$md5_file" 2>/dev/null; then
      expected="$(grep -E "(^|[[:space:]])\./?${ASSET}$" "$md5_file" 2>/dev/null | awk '{print $1}' | head -n 1 || true)"
      if command -v md5sum >/dev/null 2>&1; then
        actual="$(md5sum "$archive_new" | awk '{print $1}')"
        saved_md5="$actual"
      fi
      if [ -n "$expected" ]; then
        if [ -z "$actual" ]; then
          warn "系统缺少 md5sum，跳过 MD5 校验。"
        elif [ "$actual" = "$expected" ]; then
          ok "MD5 校验通过：${actual}"
        else
          rm -f "$archive_new" 2>/dev/null || true
          die "MD5 校验失败：${ASSET}（期望 ${expected}，实际 ${actual}）。可能原因：下载不完整或下载源文件被篡改，已中止安装。请检查网络后重试或更换下载源。"
        fi
      else
        warn "未在 ${md5_name} 中找到 ${ASSET} 的校验值，跳过 MD5 校验。"
      fi
    else
      warn "下载校验文件 ${RELEASE_BASE}/${md5_name} 失败，跳过 MD5 校验。"
      if command -v md5sum >/dev/null 2>&1; then
        saved_md5="$(md5sum "$archive_new" | awk '{print $1}')"
      fi
    fi

    if ! mv -f "$archive_new" "$archive"; then
      rm -f "$archive_new" 2>/dev/null || true
      die "替换本地缓存文件失败：${archive}"
    fi
    if [ -n "$cached_asset" ] && [ "$cached_asset" != "$ASSET" ]; then
      rm -f "${CACHE_DIR}/${cached_asset}" 2>/dev/null || true
    fi
    local info_tmp="${cache_info}.tmp"
    {
      echo "version=${TAG}"
      echo "asset=${ASSET}"
      echo "md5=${saved_md5}"
      echo "downloaded_at=$(date '+%Y-%m-%d %H:%M:%S %z')"
    } > "$info_tmp"
    mv -f "$info_tmp" "$cache_info"
    ok "安装包下载完成，已保存到本地缓存：${archive}"
  else
    ok "$reason"
    info "使用本地缓存文件：${archive}（版本 ${TAG}）"
  fi

  mkdir -p "${TMP_DIR}/extract"
  if ! tar -xzf "$archive" -C "${TMP_DIR}/extract"; then
    die "安装包解压失败：${archive} 可能已损坏。请重试下载或更换版本/下载源。"
  fi
  local bin_src
  bin_src="$(find "${TMP_DIR}/extract" -type f -name openlist | head -n 1 || true)"
  if [ -z "$bin_src" ]; then
    die "安装包内容异常：未在 ${archive} 中找到 openlist 可执行文件，请更换版本/下载源重试。"
  fi
  BINARY_SRC="$bin_src"
}

write_config() {
  step "写入数据目录与端口配置"
  mkdir -p "$DATA_DIR" "${DATA_DIR}/log"
  ok "已创建默认数据目录：${DATA_DIR}（openlist 数据文件存放位置）"
  local cfg="${DATA_DIR}/config.json"
  if [ ! -f "$cfg" ]; then
    cat > "$cfg" <<EOF
{
  "scheme": {
    "address": "0.0.0.0",
    "http_port": ${PORT},
    "https_port": -1,
    "force_https": false
  }
}
EOF
    ok "已生成初始配置文件：${cfg}"
  else
    local backup="${cfg}.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$cfg" "$backup"
    info "检测到已有配置文件，已备份为：${backup}"
    if grep -q '"http_port"' "$cfg"; then
      sed -E "s/(\"http_port\"[[:space:]]*:[[:space:]]*)-?[0-9]+/\1${PORT}/" "$cfg" > "${cfg}.tmp"
      mv "${cfg}.tmp" "$cfg"
      ok "已将配置文件中的 http_port 更新为 ${PORT}"
    else
      warn "配置文件中未找到 http_port 字段，请手动确认端口配置（目标端口 ${PORT}）。"
    fi
  fi
  chmod 600 "$cfg" 2>/dev/null || true
  detect_api_base_path
}

detect_api_base_path() {
  local cfg="${DATA_DIR}/config.json" site="" path=""
  API_BASE_PATH=""
  [ -f "$cfg" ] || return 0
  site="$(grep -m1 '"site_url"' "$cfg" 2>/dev/null | sed -E 's/.*"site_url"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/' || true)"
  [ -n "$site" ] || return 0
  case "$site" in
    http://*|https://*)
      local rest="${site#*://}"
      case "$rest" in
        */*) path="/${rest#*/}" ;;
        *) path="" ;;
      esac ;;
    /*) path="${site%%\?*}" ;;
    *) path="/${site%%\?*}" ;;
  esac
  path="${path%%\?*}"
  while [ "$path" != "/" ] && [ "${path%/}" != "$path" ]; do path="${path%/}"; done
  [ "$path" = "/" ] && path=""
  API_BASE_PATH="$path"
}

setup_service_user() {
  step "准备运行用户与目录权限"
  if [ "${GRANT_ROOT_PERMISSION:-no}" = "yes" ]; then
    SERVICE_USER="root"
    chown root:root "$INSTALL_DIR" "$DATA_DIR" "$INSTALL_DIR/openlist" 2>/dev/null || true
    ok "已按用户选择授予 OpenList root 权限：服务运行用户为 root"
    warn "安全风险提示：以 root 运行的 OpenList 可读写服务器任意文件，如被入侵或未授权访问可能导致整台服务器失陷，请务必设置强密码并做好访问控制。"
    return 0
  fi
  if ! command -v useradd >/dev/null 2>&1 && ! command -v adduser >/dev/null 2>&1; then
    warn "系统缺少 useradd/adduser，将使用 root 运行服务。"
    SERVICE_USER="root"
    chown root:root "$INSTALL_DIR" "$DATA_DIR" "$INSTALL_DIR/openlist" 2>/dev/null || true
    return 0
  fi

  if ! getent group openlist >/dev/null 2>&1; then
    if command -v groupadd >/dev/null 2>&1; then
      groupadd --system openlist >/dev/null 2>&1 || true
    elif command -v addgroup >/dev/null 2>&1; then
      addgroup -S openlist >/dev/null 2>&1 || true
    fi
  fi
  if ! id -u openlist >/dev/null 2>&1; then
    local nologin="/usr/sbin/nologin"
    if [ -x /sbin/nologin ]; then nologin="/sbin/nologin"; fi
    if [ -x /usr/sbin/nologin ]; then nologin="/usr/sbin/nologin"; fi
    if command -v useradd >/dev/null 2>&1; then
      useradd --system -g openlist -d "$INSTALL_DIR" -s "$nologin" openlist >/dev/null 2>&1 \
        || useradd -r -g openlist -d "$INSTALL_DIR" -s "$nologin" openlist >/dev/null 2>&1 || true
    elif command -v adduser >/dev/null 2>&1; then
      adduser -S -D -H -G openlist -s "$nologin" openlist >/dev/null 2>&1 || true
    fi
  fi

  if id -u openlist >/dev/null 2>&1; then
    chown -R openlist:openlist "$INSTALL_DIR" "$DATA_DIR" 2>/dev/null || true
    if command -v runuser >/dev/null 2>&1; then
      if runuser -u openlist -- test -x "${INSTALL_DIR}/openlist" 2>/dev/null \
        && runuser -u openlist -- test -w "$DATA_DIR" 2>/dev/null; then
        SERVICE_USER="openlist"
      fi
    elif command -v su >/dev/null 2>&1; then
      if su -s /bin/sh openlist -c "test -x '${INSTALL_DIR}/openlist' && test -w '${DATA_DIR}'" >/dev/null 2>&1; then
        SERVICE_USER="openlist"
      fi
    fi
  fi

  if [ "$SERVICE_USER" = "root" ]; then
    warn "openlist 用户无法访问安装目录（可能父目录权限受限），服务将以 root 运行。"
  else
    ok "服务运行用户：openlist"
  fi
}

prepare_local_folder() {
  if [ -z "${LOCAL_FOLDER_PATH:-}" ]; then
    return 0
  fi
  step "创建本地文件夹"
  if [ ! -d "$LOCAL_FOLDER_PATH" ]; then
    if ! mkdir -p -- "$LOCAL_FOLDER_PATH"; then
      err "创建本地文件夹失败：${LOCAL_FOLDER_PATH}"
      return 1
    fi
  fi
  chmod 0755 "$LOCAL_FOLDER_PATH" 2>/dev/null || true
  if id -u openlist >/dev/null 2>&1; then
    chown -R openlist:openlist "$LOCAL_FOLDER_PATH" 2>/dev/null || true
  fi
  if [ "${SERVICE_USER:-root}" = "openlist" ] && command -v runuser >/dev/null 2>&1; then
    if runuser -u openlist -- test -r "$LOCAL_FOLDER_PATH" -a -w "$LOCAL_FOLDER_PATH" -a -x "$LOCAL_FOLDER_PATH" 2>/dev/null; then
      ok "已创建本地文件夹：${LOCAL_FOLDER_PATH}（属主 openlist:openlist，权限 755，openlist 拥有完整读写执行权限）"
    else
      warn "本地文件夹已创建：${LOCAL_FOLDER_PATH}，但未能确认 openlist 用户权限，请检查：ls -ld ${LOCAL_FOLDER_PATH}"
    fi
  else
    ok "已创建本地文件夹：${LOCAL_FOLDER_PATH}（属主 openlist:openlist，权限 755；服务运行用户 ${SERVICE_USER} 拥有完整权限）"
  fi
  return 0
}

install_binary() {
  step "安装 openlist 二进制到 ${INSTALL_DIR}"
  if [ ! -d "$INSTALL_DIR" ]; then
    mkdir -p "$INSTALL_DIR"
    ok "已创建默认安装目录：${INSTALL_DIR}（data 数据文件保存在 ${INSTALL_DIR}/data）"
  fi
  cp -f "$BINARY_SRC" "${INSTALL_DIR}/openlist"
  chmod 0755 "${INSTALL_DIR}/openlist"
  if "${INSTALL_DIR}/openlist" version >/dev/null 2>&1; then
    local ver
    ver="$("${INSTALL_DIR}/openlist" version 2>/dev/null | head -n 1 || true)"
    ok "二进制校验通过：${ver:-${TAG}}"
  else
    warn "二进制已安装，但执行 version 校验未成功（可能在当前环境不可执行，请确认架构匹配）。"
  fi
}

install_service() {
  step "注册并启动系统服务（${INIT_SYSTEM}）"
  local svc_group="root"
  [ "$SERVICE_USER" = "openlist" ] && svc_group="openlist"

  case "$INIT_SYSTEM" in
    systemd)
      cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=OpenList - Multi-storage file list service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${svc_group}
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/openlist server --data ${DATA_DIR}
Restart=on-failure
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
      systemctl daemon-reload
      systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || warn "设置开机自启失败，请稍后手动执行 systemctl enable ${SERVICE_NAME}。"
      if ! systemctl restart "$SERVICE_NAME"; then
        show_failure_logs
        exit 1
      fi
      ok "systemd 服务已启动：${SERVICE_NAME}"
      ;;
    openrc)
      touch "${DATA_DIR}/log/service.log" 2>/dev/null || true
      if [ "$SERVICE_USER" = "openlist" ]; then
        chown openlist:openlist "${DATA_DIR}/log/service.log" 2>/dev/null || true
      fi
      cat > "/etc/init.d/${SERVICE_NAME}" <<EOF
#!/sbin/openrc-run
name="${SERVICE_NAME}"
description="OpenList - Multi-storage file list service"
command="${INSTALL_DIR}/openlist"
command_args="server --data ${DATA_DIR}"
command_background="yes"
pidfile="/run/${SERVICE_NAME}.pid"
output_log="${DATA_DIR}/log/service.log"
error_log="${DATA_DIR}/log/service.log"
command_user="${SERVICE_USER}"

depend() {
  need net
  after firewall
}
EOF
      chmod 0755 "/etc/init.d/${SERVICE_NAME}"
      rc-update add "$SERVICE_NAME" default >/dev/null 2>&1 || warn "OpenRC 开机自启注册失败，请手动执行 rc-update add ${SERVICE_NAME} default。"
      rc-service "$SERVICE_NAME" restart >/dev/null 2>&1 || rc-service "$SERVICE_NAME" start
      ok "OpenRC 服务已启动：${SERVICE_NAME}"
      ;;
    sysv)
      touch "${DATA_DIR}/log/service.log" 2>/dev/null || true
      if [ "$SERVICE_USER" = "openlist" ]; then
        chown openlist:openlist "${DATA_DIR}/log/service.log" 2>/dev/null || true
      fi
      cat > "/etc/init.d/${SERVICE_NAME}" <<EOF
#!/bin/sh
### BEGIN INIT INFO
# Provides:          ${SERVICE_NAME}
# Required-Start:    \$network \$local_fs \$remote_fs
# Required-Stop:     \$network \$local_fs \$remote_fs
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 2 3 4 5 6
# Short-Description: OpenList file list service
### END INIT INFO

NAME=${SERVICE_NAME}
DAEMON=${INSTALL_DIR}/openlist
DATA_DIR=${DATA_DIR}
PIDFILE=/var/run/${SERVICE_NAME}.pid
LOGFILE=${DATA_DIR}/log/service.log
RUN_USER=${SERVICE_USER}

is_running() {
  [ -f "\$PIDFILE" ] && kill -0 "\$(cat "\$PIDFILE" 2>/dev/null)" 2>/dev/null
}

start() {
  if is_running; then echo "\$NAME already running"; return 0; fi
  if command -v start-stop-daemon >/dev/null 2>&1; then
    start-stop-daemon --start --quiet --background --make-pidfile --pidfile "\$PIDFILE" \\
      --chuid "\$RUN_USER" --exec "\$DAEMON" -- server --data "\$DATA_DIR" >> "\$LOGFILE" 2>&1
  else
    if [ "\$RUN_USER" != "root" ]; then
      nohup su -s /bin/sh "\$RUN_USER" -c "exec '\$DAEMON' server --data '\$DATA_DIR'" >> "\$LOGFILE" 2>&1 &
    else
      nohup "\$DAEMON" server --data "\$DATA_DIR" >> "\$LOGFILE" 2>&1 &
    fi
    echo \$! > "\$PIDFILE"
  fi
}

stop() {
  if is_running; then
    kill "\$(cat "\$PIDFILE")" 2>/dev/null || true
    sleep 1
    is_running && kill -9 "\$(cat "\$PIDFILE")" 2>/dev/null || true
  fi
  rm -f "\$PIDFILE"
}

status() {
  if is_running; then echo "\$NAME is running (pid \$(cat "\$PIDFILE"))"; exit 0
  else echo "\$NAME is not running"; exit 3; fi
}

case "\$1" in
  start) start ;;
  stop) stop ;;
  restart) stop; start ;;
  status) status ;;
  *) echo "Usage: \$0 {start|stop|restart|status}"; exit 1 ;;
esac
EOF
      chmod 0755 "/etc/init.d/${SERVICE_NAME}"
      if command -v update-rc.d >/dev/null 2>&1; then
        update-rc.d "$SERVICE_NAME" defaults >/dev/null 2>&1 || true
      elif command -v chkconfig >/dev/null 2>&1; then
        chkconfig --add "$SERVICE_NAME" >/dev/null 2>&1 || true
      fi
      "/etc/init.d/${SERVICE_NAME}" restart
      ok "SysV 服务已启动：${SERVICE_NAME}"
      ;;
  esac
}

wait_for_server() {
  local i=0 resp url="http://127.0.0.1:${PORT}${API_BASE_PATH}/ping"
  info "等待服务就绪（${url}）..."
  while [ "$i" -lt 60 ]; do
    if [ "$HTTP_CLIENT" = "curl" ]; then
      resp="$(curl -fsS --max-time 2 "$url" 2>/dev/null || true)"
    else
      resp="$(wget -qO- --timeout=2 "$url" 2>/dev/null || true)"
    fi
    if [ "$resp" = "pong" ]; then
      ok "服务健康检查通过（/ping -> pong）"
      return 0
    fi
    i=$((i + 1))
    sleep 1
  done
  return 1
}

show_failure_logs() {
  err "服务启动或健康检查失败。"
  case "$INIT_SYSTEM" in
    systemd)
      warn "查看服务状态：systemctl status ${SERVICE_NAME} --no-pager -l"
      warn "查看服务日志：journalctl -u ${SERVICE_NAME} -n 50 --no-pager" ;;
    openrc)
      warn "查看服务状态：rc-service ${SERVICE_NAME} status" ;;
    sysv)
      warn "查看服务状态：/etc/init.d/${SERVICE_NAME} status" ;;
  esac
  if [ -f "${DATA_DIR}/log/service.log" ]; then
    warn "最近的服务日志："
    tail -n 20 "${DATA_DIR}/log/service.log" >&2 || true
  fi
  if [ -f "${DATA_DIR}/log/log.log" ]; then
    warn "最近的应用日志："
    tail -n 20 "${DATA_DIR}/log/log.log" >&2 || true
  fi
}

json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

http_get() {
  local path="$1" out="$2"
  if [ "$HTTP_CLIENT" = "curl" ]; then
    curl -fsS --max-time 10 "http://127.0.0.1:${PORT}${API_BASE_PATH}${path}" -o "$out"
  else
    wget -qO "$out" --timeout=10 "http://127.0.0.1:${PORT}${API_BASE_PATH}${path}"
  fi
}

http_post_json() {
  local path="$1" body="$2" out="$3"
  if [ "$HTTP_CLIENT" = "curl" ]; then
    HTTP_CODE="$(curl -sS --max-time 15 -o "$out" -w '%{http_code}' \
      -H 'Content-Type: application/json' -X POST \
      --data-binary "$body" "http://127.0.0.1:${PORT}${API_BASE_PATH}${path}" 2>/dev/null || true)"
    [ -n "$HTTP_CODE" ] || HTTP_CODE="000"
  else
    HTTP_CODE="000"
    wget -qO "$out" --timeout=15 --header='Content-Type: application/json' \
      --post-data="$body" "http://127.0.0.1:${PORT}${API_BASE_PATH}${path}" >/dev/null 2>&1 || true
  fi
}

save_credentials() {
  local cred_file="${DATA_DIR}/install_credentials.conf"
  (
    umask 077
    cat > "$cred_file" <<EOF
username=${USERNAME}
password=${PASSWORD}
EOF
  )
  chmod 600 "$cred_file" 2>/dev/null || true
  info "登录账户与密码已保存到：${cred_file}（权限 600，仅 root 可读）"
}

get_cred_field() {
  local file="$1" key="$2"
  sed -n "s/^${key}=//p" "$file" 2>/dev/null | head -n 1 || true
}

init_admin() {
  step "初始化管理员账户"
  local status_file="${TMP_DIR}/init_status.json"
  local initialized=0
  if http_get "/api/public/init_status" "$status_file" 2>/dev/null; then
    if grep -q '"initialized"[[:space:]]*:[[:space:]]*true' "$status_file"; then
      initialized=1
    fi
  fi

  if [ "$initialized" -eq 1 ]; then
    warn "检测到系统已初始化（已存在管理员账户），保留原有账户与密码。"
    warn "如需重置管理员密码，可执行：${INSTALL_DIR}/openlist --data ${DATA_DIR} admin set '新密码'"
    ADMIN_RESULT="existing"
    return 0
  fi

  local euser epass body resp_file="${TMP_DIR}/init_resp.json"
  euser="$(json_escape "$USERNAME")"
  epass="$(json_escape "$PASSWORD")"
  body="$(printf '{"username":"%s","password":"%s","site_title":"OpenList"}' "$euser" "$epass")"

  http_post_json "/api/public/init/setup" "$body" "$resp_file"
  local resp=""
  [ -f "$resp_file" ] && resp="$(cat "$resp_file" 2>/dev/null || true)"
  if grep -q '"code"[[:space:]]*:[[:space:]]*200' <<<"$resp" 2>/dev/null; then
    ok "管理员账户创建成功"
    ADMIN_RESULT="created"
    save_credentials
    return 0
  fi

  # 兼容已初始化并发/重复调用场景
  if http_get "/api/public/init_status" "$status_file" 2>/dev/null \
    && grep -q '"initialized"[[:space:]]*:[[:space:]]*true' "$status_file"; then
    warn "系统已初始化，保留原有管理员账户。"
    ADMIN_RESULT="existing"
    return 0
  fi

  err "创建管理员账户失败（HTTP ${HTTP_CODE}），响应：${resp}"
  err "可访问 Web 页面完成初始化向导，或手动执行："
  err "  curl -X POST 'http://127.0.0.1:${PORT}/api/public/init/setup' -H 'Content-Type: application/json' -d '{\"username\":\"${USERNAME}\",\"password\":\"<密码>\"}'"
  ADMIN_RESULT="failed"
  return 1
}

show_result() {
  local ip=""
  if command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  [ -n "$ip" ] || ip="<服务器IP>"

  step "安装结果"
  ok "OpenList ${TAG} 安装完成"
  printf '  %-14s %s\n' "访问地址：" "http://${ip}:${PORT}"
  printf '  %-14s %s\n' "本机地址：" "http://127.0.0.1:${PORT}"
  if [ "${ADMIN_RESULT:-failed}" = "created" ]; then
    printf '  %-14s %s\n' "登录账户：" "$USERNAME"
    printf '  %-14s %s\n' "登录密码：" "$PASSWORD"
  elif [ "${ADMIN_RESULT:-failed}" = "existing" ]; then
    printf '  %-14s %s\n' "管理员：" "沿用已有数据目录中的管理员账户"
  else
    printf '  %-14s %s\n' "管理员：" "初始化失败，请访问 Web 页面完成初始化向导"
  fi
  printf '  %-14s %s\n' "安装目录：" "$INSTALL_DIR"
  printf '  %-14s %s\n' "数据目录：" "$DATA_DIR"
  printf '  %-14s %s\n' "配置文件：" "${DATA_DIR}/config.json"
  if [ -n "${LOCAL_FOLDER_PATH:-}" ]; then
    printf '  %-14s %s\n' "本地文件夹：" "${LOCAL_FOLDER_PATH}（属主 openlist，权限 755，openlist 拥有完整权限）"
  fi
  if [ "$SERVICE_USER" = "root" ] && [ "${GRANT_ROOT_PERMISSION:-no}" = "yes" ]; then
    printf '  %-14s %s\n' "运行用户：" "root（已授予 root 权限，可挂载本地目录；请注意安全风险）"
  else
    printf '  %-14s %s\n' "运行用户：" "$SERVICE_USER"
  fi
  printf '  %-14s %s\n' "服务管理：" "$(service_hint)"

  echo
  info "安全建议：首次登录后请在管理后台修改默认密码；对外暴露时建议配置 HTTPS 与防火墙，仅放行必要端口。"
  if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    if firewall-cmd --query-port="${PORT}/tcp" >/dev/null 2>&1; then
      ok "firewalld 已放行端口 ${PORT}/tcp。"
    else
      info "检测到 firewalld 已启用，如需外部访问请执行：firewall-cmd --permanent --add-port=${PORT}/tcp && firewall-cmd --reload"
    fi
  fi
  if [ "${ADMIN_RESULT:-failed}" = "existing" ]; then
    info "升级/重装提示：原数据目录已保留；如需修改管理员密码可使用上述 admin set 命令。"
  fi
}

service_hint() {
  case "$INIT_SYSTEM" in
    systemd) printf 'systemctl start|stop|restart|status %s' "$SERVICE_NAME" ;;
    openrc)  printf 'rc-service %s start|stop|restart|status' "$SERVICE_NAME" ;;
    sysv)    printf '/etc/init.d/%s start|stop|restart|status' "$SERVICE_NAME" ;;
  esac
}

# ---------- 服务与状态检查辅助函数 ----------
get_service_file() {
  case "${INIT_SYSTEM:-systemd}" in
    systemd) printf '/etc/systemd/system/%s.service' "$SERVICE_NAME" ;;
    *) printf '/etc/init.d/%s' "$SERVICE_NAME" ;;
  esac
}

get_installed_dir() {
  local sf="" line="" dir=""
  sf="$(get_service_file)"
  if [ -f "$sf" ]; then
    if [ "${INIT_SYSTEM:-systemd}" = "systemd" ]; then
      line="$(grep -m1 '^ExecStart=' "$sf" 2>/dev/null || true)"
      line="${line#ExecStart=}"
    else
      line="$(grep -m1 '^DAEMON=' "$sf" 2>/dev/null || true)"
      if [ -n "$line" ]; then
        line="${line#DAEMON=}"
      else
        line="$(grep -m1 '^command=' "$sf" 2>/dev/null || true)"
        line="${line#command=}"
      fi
    fi
    line="${line%% *}"
    dir="$line"
    dir="${dir%\"}"; dir="${dir#\"}"; dir="${dir%\'}"; dir="${dir#\'}"
    dir="${dir%/openlist}"
  fi
  if [ -z "$dir" ] || [ "$dir" = "/" ] || [ ! -d "$dir" ]; then
    if [ -d "$DEFAULT_INSTALL_DIR" ]; then
      dir="$DEFAULT_INSTALL_DIR"
    else
      dir=""
    fi
  fi
  printf '%s' "$dir"
}

get_configured_port() {
  local dir="$1" cfg="$1/data/config.json" p=""
  if [ -f "$cfg" ]; then
    p="$(grep -m1 '"http_port"' "$cfg" 2>/dev/null | sed -nE 's/.*"http_port"[[:space:]]*:[[:space:]]*(-?[0-9]+).*/\1/p' || true)"
    if ! [[ "$p" =~ ^[0-9]+$ ]] || [ "$p" -lt 1 ] || [ "$p" -gt 65535 ]; then
      p="$(grep -m1 '"https_port"' "$cfg" 2>/dev/null | sed -nE 's/.*"https_port"[[:space:]]*:[[:space:]]*(-?[0-9]+).*/\1/p' || true)"
    fi
  fi
  if [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -ge 1 ] && [ "$p" -le 65535 ]; then
    printf '%s' "$p"
  else
    printf '%s' "$DEFAULT_PORT"
  fi
}

ensure_ufw_allow_port() {
  local port="$1" ufw_out=""
  if ! [[ "$port" =~ ^[0-9]+$ ]] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    warn "待放行端口无效：'${port}'，跳过 UFW 放行。"
    return 0
  fi
  if ! command -v ufw >/dev/null 2>&1; then
    warn "未检测到 ufw 命令，跳过 UFW 放行端口 ${port}/tcp；如使用 firewalld/安全组请手动放行。"
    return 0
  fi
  ufw_out="$(LC_ALL=C ufw status 2>&1 || true)"
  if printf '%s\n' "$ufw_out" | grep -iE '^Status:[[:space:]]*inactive' >/dev/null 2>&1; then
    info "UFW 当前未启用，将写入端口 ${port}/tcp 放行规则（启用 UFW 后生效）。"
  fi
  if printf '%s\n' "$ufw_out" | grep -E "(^|[^0-9])${port}(/tcp)?([[:space:]]*\(v6\))?[[:space:]]+(ALLOW|LIMIT)" >/dev/null 2>&1; then
    ok "UFW 已存在放行端口 ${port}/tcp 的规则，无需重复添加。"
    return 0
  fi
  info "正在 UFW 中放行 OpenList 端口 ${port}/tcp..."
  if ! LC_ALL=C ufw allow "${port}/tcp" >/dev/null 2>&1; then
    warn "UFW 放行端口 ${port}/tcp 失败，请手动执行：ufw allow ${port}/tcp"
    return 0
  fi
  ufw_out="$(LC_ALL=C ufw status 2>&1 || true)"
  if printf '%s\n' "$ufw_out" | grep -E "(^|[^0-9])${port}(/tcp)?([[:space:]]*\(v6\))?[[:space:]]+(ALLOW|LIMIT)" >/dev/null 2>&1; then
    ok "已在 UFW 中放行端口 ${port}/tcp，并确认规则存在。"
  else
    warn "已执行 ufw allow ${port}/tcp，但未能在 ufw status 中确认规则，请手动执行 ufw status 检查。"
  fi
  return 0
}

check_firewall_status() {
  local port="$1" checked=0 ufw_out=""
  info "防火墙端口放行检查（目标端口 ${port}/tcp）："
  if command -v ufw >/dev/null 2>&1; then
    checked=1
    ufw_out="$(LC_ALL=C ufw status 2>&1 || true)"
    if printf '%s\n' "$ufw_out" | grep -iE '^Status:[[:space:]]*active' >/dev/null 2>&1; then
      if printf '%s\n' "$ufw_out" | grep -E "(^|[^0-9])${port}(/tcp)?([[:space:]]*\(v6\))?[[:space:]]+(ALLOW|LIMIT)" >/dev/null 2>&1; then
        ok "UFW 已启用，并已放行端口 ${port}/tcp"
      else
        warn "UFW 已启用，但未发现放行 ${port}/tcp 的规则；如需外部访问请执行：ufw allow ${port}/tcp"
      fi
    elif printf '%s\n' "$ufw_out" | grep -iE '^Status:[[:space:]]*inactive' >/dev/null 2>&1; then
      ok "UFW 未启用（未启用时不拦截；若使用其他防火墙/安全组请另行确认）"
    else
      local ufw_first="${ufw_out%%$'\n'*}"
      warn "无法识别 UFW 状态输出：'${ufw_first:-（空）}'，请手动执行 LC_ALL=C ufw status 确认端口 ${port}/tcp 是否放行。"
    fi
  fi
  if command -v firewall-cmd >/dev/null 2>&1; then
    if firewall-cmd --state >/dev/null 2>&1; then
      checked=1
      if firewall-cmd --query-port="${port}/tcp" >/dev/null 2>&1; then
        ok "firewalld 已启用，并已放行端口 ${port}/tcp"
      elif firewall-cmd --permanent --query-port="${port}/tcp" >/dev/null 2>&1; then
        warn "firewalld 永久规则已放行 ${port}/tcp，但当前未生效，请执行：firewall-cmd --reload"
      else
        warn "firewalld 已启用，但未放行 ${port}/tcp；如需外部访问请执行：firewall-cmd --permanent --add-port=${port}/tcp && firewall-cmd --reload"
      fi
    fi
  fi
  if [ "$checked" -eq 0 ]; then
    warn "未检测到已启用的 UFW/firewalld；若使用 iptables/nftables 或云安全组，请手动确认已放行端口 ${port}/tcp。"
  fi
}

# ---------- 卸载与运行状态 ----------
uninstall_flow() {
  step "卸载 OpenList"
  if [ -z "${INIT_SYSTEM:-}" ]; then detect_init_system; fi
  local sf="" install_dir="" data_dir="" answer="" has_service=0 has_dir=0
  sf="$(get_service_file)"
  install_dir="$(get_installed_dir)"
  if [ -n "$install_dir" ]; then data_dir="${install_dir}/data"; fi
  if [ -f "$sf" ]; then has_service=1; fi
  if [ -n "$install_dir" ] && [ -d "$install_dir" ]; then has_dir=1; fi

  if [ "$has_service" -eq 0 ] && [ "$has_dir" -eq 0 ]; then
    warn "未检测到 OpenList 服务或安装目录，无需卸载。"
    return 0
  fi

  if [ "$has_dir" -eq 1 ]; then
    local LC_ALL=C
    if ! [[ "$install_dir" =~ ^/[A-Za-z0-9._/@+-]+$ ]] || [ "$install_dir" = "/" ] || [[ "$install_dir" == *".."* ]]; then
      err "检测到的安装目录路径异常：'${install_dir}'，为安全起见已中止卸载。"
      return 1
    fi
  fi

  warn "即将卸载 OpenList，以下内容将被移除："
  if [ "$has_service" -eq 1 ]; then
    printf '  %-12s %s\n' "服务文件：" "$sf"
  fi
  if [ "$has_dir" -eq 1 ]; then
    printf '  %-12s %s（包含 data 数据、配置、数据库、日志）\n' "安装目录：" "$install_dir"
  fi
  read -r -p "确认卸载并删除以上内容？[y/N] " answer || true
  case "$(trim "${answer:-N}")" in
    y|Y|yes|YES) ;;
    *)
      info "已取消卸载，返回主菜单。"
      return 0 ;;
  esac

  info "停止并移除 OpenList 服务..."
  case "${INIT_SYSTEM:-systemd}" in
    systemd)
      systemctl stop "$SERVICE_NAME" >/dev/null 2>&1 || true
      systemctl disable "$SERVICE_NAME" >/dev/null 2>&1 || true
      rm -f "$sf"
      systemctl daemon-reload >/dev/null 2>&1 || true
      systemctl reset-failed "$SERVICE_NAME" >/dev/null 2>&1 || true
      ;;
    openrc)
      rc-service "$SERVICE_NAME" stop >/dev/null 2>&1 || true
      rc-update del "$SERVICE_NAME" default >/dev/null 2>&1 || true
      rm -f "$sf"
      ;;
    sysv)
      if [ -x "$sf" ]; then
        "$sf" stop >/dev/null 2>&1 || true
      fi
      update-rc.d -f "$SERVICE_NAME" remove >/dev/null 2>&1 || true
      chkconfig --del "$SERVICE_NAME" >/dev/null 2>&1 || true
      rm -f "$sf"
      ;;
  esac
  rm -f "/var/run/${SERVICE_NAME}.pid" "/run/${SERVICE_NAME}.pid" 2>/dev/null || true

  if [ "$has_dir" -eq 1 ]; then
    info "删除安装目录：${install_dir}"
    if ! rm -rf -- "$install_dir"; then
      err "删除安装目录失败：${install_dir}，请手动检查目录权限后重试。"
      return 1
    fi
  fi

  if id -u openlist >/dev/null 2>&1; then
    if command -v userdel >/dev/null 2>&1; then
      if ! userdel openlist >/dev/null 2>&1; then
        warn "系统用户 openlist 删除失败，可手动执行：userdel openlist"
      fi
    elif command -v deluser >/dev/null 2>&1; then
      deluser openlist >/dev/null 2>&1 || warn "系统用户 openlist 删除失败，可手动执行：deluser openlist"
    fi
  fi
  ok "OpenList 卸载完成。"
  info "提示：防火墙中已放行的端口规则未自动删除，如不再需要请手动清理。"
  return 0
}

status_flow() {
  step "OpenList 运行状态"
  if [ -z "${INIT_SYSTEM:-}" ]; then detect_init_system; fi
  local sf="" install_dir="" data_dir="" cfg="" port="" cred_file=""
  sf="$(get_service_file)"
  install_dir="$(get_installed_dir)"
  if [ -n "$install_dir" ]; then data_dir="${install_dir}/data"; fi

  info "服务管理方式：${INIT_SYSTEM}"
  if [ -f "$sf" ]; then
    ok "服务文件：${sf}"
  else
    warn "未检测到服务文件：${sf}"
  fi
  if [ -n "$install_dir" ]; then
    if [ -x "${install_dir}/openlist" ]; then
      ok "安装目录：${install_dir}（openlist 可执行文件存在）"
    else
      warn "安装目录：${install_dir}（未找到 openlist 可执行文件）"
    fi
  else
    warn "未检测到安装目录（默认路径 ${DEFAULT_INSTALL_DIR} 不存在）。"
  fi
  if service_active; then
    ok "服务状态：运行中"
  else
    warn "服务状态：未运行或未注册服务"
  fi

  port="$DEFAULT_PORT"
  if [ -n "$data_dir" ]; then cfg="${data_dir}/config.json"; fi
  if [ -n "$cfg" ] && [ -f "$cfg" ]; then
    port="$(get_configured_port "$install_dir")"
    ok "配置端口：${port}（来源：${cfg}）"
  else
    warn "未找到配置文件 ${cfg:-${DEFAULT_INSTALL_DIR}/data/config.json}，按默认端口 ${port} 检查。"
  fi

  if port_in_use "$port"; then
    if port_owned_by_openlist "$port"; then
      ok "端口监听：${port}/tcp 正在被 OpenList 进程监听"
    else
      warn "端口监听：${port}/tcp 已被其他进程占用"
    fi
  else
    warn "端口监听：${port}/tcp 当前未被监听"
  fi

  check_firewall_status "$port"

  if [ -n "$data_dir" ]; then cred_file="${data_dir}/install_credentials.conf"; fi
  if [ -n "$cred_file" ] && [ -f "$cred_file" ]; then
    ok "当前账号与密码信息（安装脚本记录）："
    printf '  %-12s %s\n' "登录账户：" "$(get_cred_field "$cred_file" username)"
    printf '  %-12s %s\n' "登录密码：" "$(get_cred_field "$cred_file" password)"
    info "提示：若已在 Web 后台修改过密码，此处显示的是安装时记录的密码。"
  else
    warn "未找到安装脚本保存的账号密码记录：${cred_file:-${DEFAULT_INSTALL_DIR}/data/install_credentials.conf}"
    info "若为已有数据目录升级安装，请使用原有管理员账号密码；可执行以下命令查看管理员账户名："
    info "  ${install_dir:-${DEFAULT_INSTALL_DIR}}/openlist --data ${data_dir:-${DEFAULT_INSTALL_DIR}/data} admin"
  fi
  return 0
}

summarize_release_body() {
  local json="$1" body=""
  if [ -z "$json" ]; then return 0; fi
  body="$(printf '%s\n' "$json" | awk '/^[[:space:]]*"body":/ { sub(/^[[:space:]]*"body":[[:space:]]*"/,""); sub(/",?[[:space:]]*$/,""); print; exit }' || true)"
  if [ -z "$body" ]; then return 0; fi
  body="$(printf '%s' "$body" | sed -e 's/\\r\\n/\n/g' -e 's/\\n/\n/g' -e 's/\\r//g' -e 's/\\"/"/g')"
  printf '%s\n' "$body" | sed -E \
    -e 's/<[^>]*>//g' \
    -e 's/&nbsp;/ /g' \
    -e 's/&amp;/\&/g' \
    -e 's/\*\*//g' \
    -e 's/^[[:space:]]*#+[[:space:]]*//' \
    -e 's/^[[:space:]]*[-*][[:space:]]*/  - /' \
    -e 's/^[[:space:]]+//' \
    -e 's/[[:space:]]+$//' \
    | awk 'NF>0 && c<8 { if (length($0)>120) $0=substr($0,1,117) "..."; print; c++ }'
}

stop_service_component() {
  case "${INIT_SYSTEM:-systemd}" in
    systemd) systemctl stop "$SERVICE_NAME" >/dev/null 2>&1 || true ;;
    openrc)  rc-service "$SERVICE_NAME" stop >/dev/null 2>&1 || true ;;
    sysv)
      if [ -x "/etc/init.d/${SERVICE_NAME}" ]; then
        "/etc/init.d/${SERVICE_NAME}" stop >/dev/null 2>&1 || true
      fi
      ;;
  esac
}

restart_existing_service() {
  case "${INIT_SYSTEM:-systemd}" in
    systemd) systemctl restart "$SERVICE_NAME" ;;
    openrc)
      if [ -x "/etc/init.d/${SERVICE_NAME}" ]; then
        rc-service "$SERVICE_NAME" restart
      else
        return 1
      fi
      ;;
    sysv)
      if [ -x "/etc/init.d/${SERVICE_NAME}" ]; then
        "/etc/init.d/${SERVICE_NAME}" restart
      else
        return 1
      fi
      ;;
    *) return 1 ;;
  esac
}

perform_update() {
  local local_version="$1" cloud_version="$2"
  local install_dir="" sf="" old_owner="" cfg="" new_version=""
  detect_platform
  detect_init_system
  install_dir="$(get_installed_dir)"
  if [ -z "$install_dir" ] || [ ! -x "${install_dir}/openlist" ]; then
    err "未检测到已安装的 OpenList，无法执行更新。"
    return 1
  fi
  sf="$(get_service_file)"
  if [ ! -f "$sf" ]; then
    err "未检测到 OpenList 服务文件（${sf}），无法执行安全更新。"
    return 1
  fi
  old_owner="$(stat -c '%u:%g' "${install_dir}/openlist" 2>/dev/null || true)"
  TAG="$cloud_version"
  if ! ASSET="$(detect_asset)"; then
    return 1
  fi
  RELEASE_BASE="$(build_release_base "$TAG")"
  INSTALL_DIR="$install_dir"
  DATA_DIR="${install_dir}/data"
  PORT="$(get_configured_port "$install_dir")"
  API_BASE_PATH=""
  detect_api_base_path
  cfg="${DATA_DIR}/config.json"

  download_release
  chmod 0755 "$BINARY_SRC" 2>/dev/null || true
  new_version="$("$BINARY_SRC" version 2>/dev/null | sed -n 's/^Version:[[:space:]]*//p' | head -n 1 || true)"
  new_version="$(printf '%s' "$new_version" | tr -d '\r\n')"
  if [ -z "$new_version" ]; then
    die "新版本二进制校验失败：无法执行新包获取版本号，已中止更新（当前服务未改动）。"
  fi
  ok "新版本二进制校验通过：${new_version}"

  step "备份并替换二进制（保留当前配置）"
  local rollback_bin="${install_dir}/.openlist.rollback.$$"
  local backup_cfg=""
  if ! cp -p "${install_dir}/openlist" "$rollback_bin"; then
    die "备份旧版本二进制失败，已中止更新（当前服务未改动）。"
  fi
  if [ -f "$cfg" ]; then
    backup_cfg="${cfg}.pre-update.$(date +%Y%m%d%H%M%S)"
    if ! cp -p "$cfg" "$backup_cfg"; then
      rm -f "$rollback_bin" 2>/dev/null || true
      die "备份当前配置文件失败，已中止更新（当前服务未改动）。"
    fi
    chmod 600 "$backup_cfg" 2>/dev/null || true
    ok "已备份当前配置：${backup_cfg}"
  else
    warn "未找到 ${cfg}，跳过配置文件备份。"
  fi

  stop_existing_service
  local bin_new="${install_dir}/.openlist.new.$$"
  if ! cp -f "$BINARY_SRC" "$bin_new"; then
    rm -f "$bin_new" "$rollback_bin" 2>/dev/null || true
    restart_existing_service >/dev/null 2>&1 || true
    die "复制新版本二进制失败，已尝试恢复原服务。"
  fi
  chmod 0755 "$bin_new" 2>/dev/null || true
  if [ -n "$old_owner" ]; then
    chown "$old_owner" "$bin_new" 2>/dev/null || true
  fi
  if ! mv -f "$bin_new" "${install_dir}/openlist"; then
    rm -f "$bin_new" "$rollback_bin" 2>/dev/null || true
    restart_existing_service >/dev/null 2>&1 || true
    die "替换 OpenList 二进制失败，已尝试恢复原服务。"
  fi

  local update_ok=0
  if restart_existing_service >/dev/null 2>&1; then
    if wait_for_server; then
      update_ok=1
    fi
  fi

  if [ "$update_ok" -ne 1 ]; then
    err "新版本（${new_version}）启动或健康检查失败，开始自动回滚到原版本 ${local_version}..."
    stop_service_component
    if [ -f "$rollback_bin" ]; then
      if mv -f "$rollback_bin" "${install_dir}/openlist"; then
        ok "已恢复旧版本二进制：${local_version}"
      else
        err "恢复旧版本二进制失败，备份文件保留在：${rollback_bin}"
      fi
    fi
    if [ -n "$backup_cfg" ] && [ -f "$backup_cfg" ]; then
      cp -p "$backup_cfg" "$cfg" 2>/dev/null || true
      chmod 600 "$cfg" 2>/dev/null || true
      ok "已恢复更新前的配置文件：${cfg}"
    fi
    if restart_existing_service >/dev/null 2>&1 && wait_for_server; then
      err "更新失败，已自动回滚到 ${local_version} 并恢复服务运行。"
    else
      err "更新失败且回滚后服务仍未通过健康检查，请手动排查："
      show_failure_logs
    fi
    rm -f "$bin_new" 2>/dev/null || true
    return 1
  fi

  rm -f "$rollback_bin" 2>/dev/null || true
  ok "OpenList 更新成功：${local_version} -> ${new_version}"
  info "当前配置与数据均已保留：数据目录 ${DATA_DIR} 未改动，服务单元未改写。"
  if [ -n "$backup_cfg" ]; then
    info "更新前配置备份保留在：${backup_cfg}（确认正常后可自行删除）"
  fi
  info "新版本已重启服务并通过健康检查。"
  return 0
}

version_check_flow() {
  if [ -z "${HTTP_CLIENT:-}" ]; then
    if command -v curl >/dev/null 2>&1; then
      HTTP_CLIENT="curl"
    elif command -v wget >/dev/null 2>&1; then
      HTTP_CLIENT="wget"
    else
      err "缺少 curl 或 wget，无法查询云端最新可用版本。"
      return 1
    fi
  fi

  local install_dir="" local_version="" cloud_version="" json="" tag="" api_url="" summary="" choice=""
  install_dir="$(get_installed_dir)"
  if [ -z "$install_dir" ] || [ ! -x "${install_dir}/openlist" ]; then
    warn "未检测到已安装的 OpenList。"
    return 0
  fi
  local_version="$("${install_dir}/openlist" version 2>/dev/null | sed -n 's/^Version:[[:space:]]*//p' | head -n 1 || true)"
  local_version="$(printf '%s' "$local_version" | tr -d '\r\n')"
  if [ -z "$local_version" ]; then
    err "无法读取本地已安装版本（${install_dir}/openlist version 执行失败或输出异常）。"
    return 1
  fi

  api_url="https://api.github.com/repos/${REPO}/releases/latest"
  json="$(fetch_text "$api_url" 2>/dev/null || true)"
  if [ -n "$json" ]; then
    tag="$(printf '%s\n' "$json" | awk -F'"' '/"tag_name"/ && tag == "" { tag = $4 } END { if (tag != "") print tag }' || true)"
  fi
  if [ -z "$tag" ]; then
    if [ "$HTTP_CLIENT" = "curl" ]; then
      tag="$(curl -fsSLI --max-time 20 -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest" 2>/dev/null | sed -n 's#.*/tag/##p' || true)"
    else
      tag="$(wget -qO- --timeout=20 --max-redirect=0 "https://github.com/${REPO}/releases/latest" 2>&1 | sed -n 's#.*Location: .*releases/tag/##p' | tr -d '\r\n' || true)"
    fi
  fi
  cloud_version="$(printf '%s' "$tag" | tr -d '\r\n')"
  if [ -z "$cloud_version" ]; then
    err "无法获取云端最新可用版本（GitHub API 与 releases/latest 均访问失败），请检查网络后重试。"
    return 1
  fi
  if [ -z "$json" ]; then
    json="$(fetch_text "https://api.github.com/repos/${REPO}/releases/tags/${cloud_version}" 2>/dev/null || true)"
  fi

  printf '本地已安装版本：%s\n' "$local_version"
  printf '最新可用版本：%s\n' "$cloud_version"
  if [ "$local_version" = "$cloud_version" ]; then
    return 0
  fi

  echo "更新内容摘要："
  summary="$(summarize_release_body "$json")"
  if [ -n "$summary" ]; then
    printf '%s\n' "$summary"
  else
    echo "  （未能获取更新说明摘要）"
  fi
  echo
  echo "检测到当前版本与最新版本不一致，请选择是否更新："
  echo "  1) 立即更新（更新到 ${cloud_version}，保留当前配置）"
  echo "  2) 稍后提醒/跳过（保留当前版本 ${local_version}，不执行更新）"
  printf '%s' "请输入选项 [1/2，默认 2]: "
  read -r choice || true
  choice="$(trim "$choice")"
  case "$choice" in
    1)
      info "已选择立即更新：${local_version} -> ${cloud_version}"
      perform_update "$local_version" "$cloud_version" || return 1
      ;;
    2|"")
      info "已选择稍后提醒/跳过：保留当前版本 ${local_version}，不执行更新。"
      return 0
      ;;
    *)
      info "输入 '${choice}' 不是立即更新选项，按稍后提醒/跳过处理：保留当前版本 ${local_version}。"
      return 0
      ;;
  esac
}

# ---------- 安装流程 / 菜单 / 主流程 ----------
install_flow() {
  step "服务器配置与环境检查"
  detect_os
  detect_platform
  check_dependencies
  check_memory
  check_disk_space "$DEFAULT_INSTALL_DIR"

  if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
    warn "检测到已有 ${SERVICE_NAME} 服务正在运行，本次安装将停止并重启该服务。"
  fi

  resolve_release
  confirm_config

  stop_existing_service
  download_release
  install_binary
  write_config
  setup_service_user
  prepare_local_folder
  install_service

  if ! wait_for_server; then
    show_failure_logs
    exit 1
  fi

  local rc=0
  init_admin || rc=1

  # 安装最后：读取当前实际配置的端口，并在 UFW 中放行
  local configured_port=""
  configured_port="$(get_configured_port "$INSTALL_DIR")"
  if [ -n "$configured_port" ]; then
    PORT="$configured_port"
  fi
  info "检测到当前设定的 OpenList 端口：${PORT}"
  ensure_ufw_allow_port "$PORT"

  show_result
  if [ "$rc" -ne 0 ]; then
    exit 1
  fi
  ok "全部完成！"
}

run_option() {
  local fn="$1" rc=0
  set +e
  trap - ERR
  ( set -Eeuo pipefail; trap 'on_error $LINENO' ERR; trap cleanup EXIT; "$fn" )
  rc=$?
  set -e
  trap 'on_error $LINENO' ERR
  if [ "$rc" -ne 0 ]; then
    warn "该操作未成功完成（退出码 ${rc}），已返回主菜单。"
  fi
  return 0
}

main_menu() {
  local choice=""
  while true; do
    printf '\n%s================ OpenList 管理菜单 ================%s\n' "$C_BOLD" "$C_RESET"
    printf '  1) 安装 OpenList\n'
    printf '  2) 卸载 OpenList\n'
    printf '  3) 查看当前运行状态\n'
    printf '  4) 查看版本信息\n'
    printf '  0) 退出\n'
    printf '%s==================================================%s\n' "$C_BOLD" "$C_RESET"
    if ! read -r -p "请选择操作 [0-4]: " choice; then
      printf '\n'
      info "输入结束，退出脚本。"
      break
    fi
    case "$(trim "$choice")" in
      1)
        info "开始执行安装流程..."
        run_option install_flow
        ;;
      2)
        info "开始执行卸载流程..."
        run_option uninstall_flow
        ;;
      3)
        run_option status_flow
        ;;
      4)
        run_option version_check_flow
        ;;
      0|q|Q|exit|quit|退出)
        info "退出脚本。"
        break
        ;;
      *)
        warn "无效输入：'${choice}'。请输入 1、2、3、4 或 0。"
        ;;
    esac
  done
}

main() {
  echo "${C_BOLD}OpenList 一键安装脚本 v${SCRIPT_VERSION}${C_RESET}"
  detect_init_system
  main_menu
}

main
