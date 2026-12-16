# vps一键脚本工具

集成 VPS 常用运维工具的一站式脚本：本机信息、系统更新与清理、BBR、Docker、WARP、LDNMP 建站、面板工具、节点搭建、NAT 小鸡等，并额外集成 **frp 内网穿透** 与 **Lucky 反向代理** 两个可选组件。

> 基于上游 [eooce/ssh_tool](https://github.com/eooce/ssh_tool)（v8.8.8）二次开发：新增 frp 与 Lucky 的安装、管理、卸载能力，二者与原有功能互不影响，可单独安装、单独卸载。

## 功能特性

- **单一入口**：`ssh_tool.sh` 一个脚本覆盖 18 个功能模块，无需记忆多个脚本地址；
- **下载代理**：涉及 GitHub 文件下载时统一使用 `https://gh-proxy.com/` 代理前缀（详细说明见下文“GitHub 下载代理说明”）；
- **可选组件化**：frp、Lucky 均为独立组件，不安装不影响其他功能，安装后可随时查看状态或卸载；
- **快捷命令**：主菜单快捷键 `k`、frp 管理命令 `frp`、Lucky 管理命令 `lucky`；
- **多系统适配**：Debian、Ubuntu、CentOS、Rocky、Alma、Fedora、Amazon、Oracle、Alpine；
- **卸载可逆**：只清理自身写入的服务、配置与文件，拒绝删除系统关键路径。

## 支持的系统与环境

**支持的系统**：Debian、Ubuntu、CentOS、Rocky Linux、AlmaLinux、Fedora、Amazon Linux、Oracle Linux、Alpine。

**运行要求**：

- 需要 `bash`（Alpine 等精简系统先 `apk add bash`）；
- 需要 `curl` 或 `wget` 之一；
- 建议以 `root` 身份运行，多数功能需要 root 权限；
- frp、Lucky 组件依赖 `systemd` 或 `OpenRC` 托管服务。

**架构支持（frp 组件）**：x86_64(amd64)、aarch64(arm64)、armv7、armv6、i386(386)。

**frp 配置格式**：使用 TOML（`frps.toml`，frp v0.52.0 起），脚本生成的配置包含 `bindAddr`、`bindPort`、`webServer.addr`、`subdomainHost` 等字段，可在操作面板 `2)` 直接修改。

## 快速开始

### 一键运行

```bash
# 本仓库版本（含 frp / Lucky 集成，推荐）
bash <(curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/ssh_tool.sh)
```
```bash
# 上游原版（不含 frp / Lucky 集成）
bash <(curl -fsSL ssh_tool.eooce.com)
```
```bash
# 单独安装 frp（frps 服务端，独立安装/管理）
curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/frp.sh -o frp.sh && sudo bash frp.sh
```
```bash
# 单独安装 Lucky（安装 / 状态 / 自启 / 卸载）
curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/lucky_install.sh -o lucky_install.sh && sudo bash lucky_install.sh
```
```bash
# openwrt路由器安装
URL="http://release.66666.host"; curl -o /tmp/install.sh "$URL/install.sh" && sh /tmp/install.sh "$URL"
```
```bash
# 安装openlist
curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/install-openlist.sh -o install-openlist.sh && sudo bash install-openlist.sh
```

### GitHub 下载代理说明

本仓库涉及 GitHub 文件下载的安装命令与自维护脚本统一使用代理前缀：

```text
代理前缀：https://gh-proxy.com/
拼接规则：代理前缀 + 原始 GitHub URL（保留原始 URL 中的 https://）
```

**适用场景**

- raw 文件：仓库中的脚本、配置、说明文档等，例如 `https://raw.githubusercontent.com/...`；
- Release 资源：GitHub Releases 中的安装包、二进制压缩包、校验文件（如 `md5.txt`）等；
- 其他公开文件下载：公开仓库的归档包 / 直接文件下载地址（是否可用取决于代理服务本身的支持范围）。

**不适用场景**

- GitHub API（`https://api.github.com/...`）：脚本查询最新版本、Release 元数据仍直连 API；
- 私有仓库或需要登录/Token 的资源；
- `git clone` / `git push` 等 Git 协议操作；
- Issue、PR、Actions 页面等非文件下载地址。

**使用示例**

```bash
# raw 文件：下载本仓库脚本
curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/install-openlist.sh -o install-openlist.sh

# release 资源：下载 OpenList 安装包（<TAG> 如 v4.2.10）
curl -fL -o openlist-linux-amd64.tar.gz \
  "https://gh-proxy.com/https://github.com/OpenListTeam/OpenList/releases/download/<TAG>/openlist-linux-amd64.tar.gz"

# release 校验文件
curl -fsSL -o md5.txt \
  "https://gh-proxy.com/https://github.com/OpenListTeam/OpenList/releases/download/<TAG>/md5.txt"
```

**脚本中的代理支持**

- `install-openlist.sh`：OpenList Release 安装包与 `md5.txt` 默认通过 `https://gh-proxy.com/` 下载；
  - `OPENLIST_GH_PROXY=<代理前缀>`：替换默认代理；
  - `OPENLIST_GH_PROXY=`（置空）：关闭代理，直连 GitHub；
  - `OPENLIST_DOWNLOAD_MIRROR=<镜像前缀>`：使用自定义镜像（地址为 `<镜像前缀>/<TAG>/<ASSET>`，优先于代理）；
  - 下载后仍会强制进行 MD5 校验，校验不通过会中止安装。
- `frp.sh`：Release 安装包默认下载前缀为 `https://gh-proxy.com/https://github.com/fatedier/frp/releases/download`，
  也可通过 `--download-base <镜像前缀>` 覆盖。

**注意事项**

- 仅适用于公开资源，请勿通过第三方代理传输私密代码、账号、Token 或敏感文件；
- 代理的可用性、下载速度和稳定性依赖第三方服务，可能出现限流、超时、失效或返回错误内容，本仓库无法保证其持续可用；
- 若代理不可用，可更换其他代理前缀、使用自建代理/镜像，或关闭代理直连 GitHub；
- 通过代理下载安装包后，请保留并校验官方发布的 MD5/哈希值，不要跳过完整性校验；
- 第三方代理可能会记录访问日志或缓存文件，请自行评估信任风险。

### 安装依赖

提示没有 `curl` 或 `wget` 时，按系统选择一条执行：

```bash
# Ubuntu / Debian
apt-get install -y curl wget

# CentOS / Rocky / Alma / Oracle / Amazon
yum install -y curl wget

# Fedora
dnf install -y curl wget

# Alpine（同时安装 bash）
apk add curl wget bash
```

### 启动与快捷键

脚本启动后**直接显示主菜单**并等待输入，不会弹出任何安装询问。输入编号回车即可执行对应功能。

设置快捷键后，下次运行只需输入 `k`：

```text
主菜单 → 10. 系统工具 ▶ → 1. 设置脚本启动快捷键
```

## 主菜单功能一览

| 编号 | 功能 | 编号 | 功能 |
| --- | --- | --- | --- |
| 1 | 本机信息 | 5 | BBR 管理 |
| 2 | 系统更新 | 6 | Docker 管理 ▶ |
| 3 | 系统清理 | 7 | WARP 管理 ▶（解锁 ChatGPT / Netflix） |
| 4 | 组件管理 ▶ | 8 | LDNMP 建站 ▶ |
| 9 | 面板工具 ▶ | 13 | 测试脚本合集 ▶ |
| 10 | 系统工具 ▶ | 14 | 甲骨文云合集 ▶ |
| 11 | 我的工作区 ▶ | 15 | 常用环境管理 ▶ |
| 12 | 节点搭建合集 ▶ | 16 | 开设 NAT 小鸡 ▶ |
| 17 | frp 内网穿透 ▶ | 18 | Lucky 一键安装 ▶ |

| 编号 | 功能 |
| --- | --- |
| `00` | 脚本更新 |
| `88` | 退出脚本 |

## frp 内网穿透（可选组件）

本仓库集成了 frp 服务端（frps）一体化管理脚本 `frp.sh`，用于把内网服务（TCP / UDP / HTTP / HTTPS）通过 VPS 暴露到公网。

- 主菜单新增 `17. frp内网穿透 ▶`，可安装 / 重装、打开操作面板、查看状态、卸载；
- 安装走交互式向导，**每个参数都带备注**说明作用与含义（端口、账户、token、传输层、泛域名等），直接回车即采用推荐默认值；
- 提供参数化安装，适合脚本化批量部署；
- 检测到 `ufw` 时**安装 / 改端口后自动放行** `<bindPort>/tcp`，端口始终与 `bindPort` 一致，状态展示会检查是否已放行；
- 支持 `subdomainHost` 泛域名后缀（交互中直接回车即为空，不启用）；
- **Dashboard 默认监听 `127.0.0.1`**，即默认只允许本机访问；需公网访问时走反向代理端口，或改为 `0.0.0.0` 并配合安全组限制来源 IP；
- 安装完成后生成快捷命令 `frp`，任意位置输入即可呼出操作面板；
- 卸载仅影响 frp 自身：停止并删除 frps 服务、安装目录、配置文件与 `frp` 快捷命令。

### 默认参数

| 项目 | 默认值 | 说明 |
| --- | --- | --- |
| 安装目录 | `/opt/frps` | 含 `conf/`、`logs/`、`bin/` |
| frpc 连接端口 | `7000` | `bindPort` |
| 服务监听地址 | `0.0.0.0` | `bindAddr`，需接受公网 frpc 接入；仅内网/反代场景可收敛为内网 IP 或 `127.0.0.1` |
| 可选接入端口 | 未启用（空） | `vhostHTTPPort` / `vhostHTTPSPort` / `kcpBindPort` / `quicBindPort`，按需填写 |
| Dashboard 端口 | `7500` | 地址默认 `127.0.0.1`，即 `http://127.0.0.1:7500`（仅本机） |
| Dashboard 地址 | `127.0.0.1` | 默认仅本机可访问；公网访问请走反向代理端口，或改为 `0.0.0.0` 并用安全组限制来源 IP |
| Dashboard 账户 | `admin` | 密码默认自动生成强密码 |
| 鉴权 token | 自动生成 32 位 | 交互安装亦可手动填写 |
| 运行用户 | `frp` | 可改为 `root` |
| 日志保留 | `7` 天 | 可在面板中调整 |
| frp 版本 | `latest` | 可指定版本号，如 `v0.61.0` |
| 泛域名后缀 | 未启用（空） | `subdomainHost`，frpc 使用 `subdomain` 时生效，交互安装中可直接回车留空 |
| 防火墙放行 | 自动 | 安装或改端口后执行 `ufw allow <bindPort>/tcp`，端口始终与 `bindPort` 一致，状态页可检查是否已放行 |

### 常用命令

```bash
sudo bash frp.sh                  # 打开操作面板
sudo bash frp.sh install          # 参数化安装
sudo bash frp.sh interactive      # 交互式安装
sudo bash frp.sh status           # 查看运行状态与配置
sudo bash frp.sh uninstall        # 卸载
frp                               # 安装后：任意位置呼出操作面板
```

参数化安装示例（各参数含义见 `bash frp.sh help`）：

```bash
sudo bash frp.sh install -p 7000 -w 7500 -u admin -P 'Str0ng!Pass#2024'
```

> **客户端注意**：frpc 需配置与 frps 相同的 `auth.token`；frps 开启 `--tls-force` 时，frpc 必须 `transport.tls.enable = true`（v0.50.0 起默认开启）。

### 操作面板

`frp` 或 `sudo bash frp.sh` 打开面板：

| 编号 | 功能 | 编号 | 功能 |
| --- | --- | --- | --- |
| `1` | 安装 / 重新安装 frps（逐项设置） | `6` | 重启服务 |
| `2` | 手动修改配置（端口 / 账户 / 密码 / token 等） | `7` | 查看日志 |
| `3` | 查看配置与运行状态（含开机自启、ufw 放行） | `8` | 卸载 frps |
| `4` | 启动服务 | `9` | 安装 / 修复 `frp` 快捷命令 |
| `5` | 停止服务 | `10` | 检查并更新 frps（保留现有配置） |

### 参数化安装选项

| 选项 | 说明 | 默认值 |
| --- | --- | --- |
| `-r, --root-dir <dir>` | 安装根目录（含 `conf/` `logs/` `bin/`） | `/opt/frps` |
| `-v, --version <ver>` | frp 版本，可固定为 `vX.Y.Z` | `latest` |
| `-p, --bind-port <port>` | frps 主服务端口（frpc 连接用） | `7000` |
| `-w, --web-port <port>` | Dashboard 端口 | `7500` |
| `--web-addr <ip>` | Dashboard 监听地址 | `127.0.0.1` |
| `-u, --admin-user <name>` | Dashboard 登录账户 | `admin` |
| `-P, --admin-password <pwd>` | Dashboard 登录密码 | 自动生成强密码 |
| `-t, --token <token>` | frpc 连接使用的 `auth.token` | 自动生成 32 位 |
| `--run-user <user>` | 服务运行用户（`root` 表示以 root 运行） | `frp` |
| `--log-max-days <n>` | 日志保留天数 | `7` |
| `--tls-force` / `--no-tls-force` | 强制 TLS / 关闭强制 TLS | 关闭 |
| `--checksum <sha256>` | 校验安装包 SHA256 | 不校验 |
| `--download-base <url>` | 安装包下载前缀（镜像 / 代理） | GitHub Releases |
| `-f, --force` | 强制重装并覆盖配置（旧配置会备份） | — |

### 安全基线（建议全部满足）

- **强 token**：`auth.token` 使用 32 位以上随机串，所有 frpc 保持一致并定期轮换；
- **强制 TLS**：开启 `transport.tls.force`，frpc 侧配置 `trustedCaFile` 固定 CA，避免"只加密不认证"；
- **Dashboard 收敛**：保持默认 `127.0.0.1`，经 SSH 隧道或反向代理访问，不直接把 `7500` 暴露到公网；
- **入口最小化**：安全组只放行 `bindPort` 与真实业务端口，尽量限制来源 IP；
- **监听收敛**：纯内网或前置反代场景，把 `bindAddr`（及 `proxyBindAddr`）改为内网 IP 或 `127.0.0.1`；
- **运行身份**：以非 root 用户（默认 `frp`）运行，缩小被攻破后的影响范围。

## Lucky 反向代理 / 内网穿透（可选组件）

本仓库同时集成 Lucky 一键安装 / 管理脚本 `lucky_install.sh`，提供反向代理、端口转发、内网穿透、动态域名与自动 HTTPS 证书能力。

- 主菜单新增 `18. Lucky一键安装 ▶`，进入后由 `lucky_install.sh` 提供统一菜单：安装 Lucky、查看运行状态、查看开机自启状态、卸载；
- 安装时按 `http/curl → http/wget → https/curl → https/wget` 顺序自动做连通性检测并选用可用源，失败自动回退，无需手动指定；
- 安装完成后以系统服务（`lucky`，支持 systemd / OpenRC）方式运行，默认面板端口 `16601`；
- **安装后请先在面板中开启「允许外网访问」并设置安全入口**，否则面板默认仅允许本机访问；
- 卸载仅影响 Lucky 自身：停止服务并取消开机自启，删除程序、配置文件、日志与数据目录。

### 全局快捷命令 `lucky`

安装成功后会自动注册全局快捷命令，之后在**任意目录**输入 `lucky` 即可打开管理菜单，`sudo lucky` 同样可用：

| 写入位置 | 作用 |
| --- | --- |
| `/usr/local/bin/lucky` | 带标记的包装脚本，默认 PATH 目录，bash / zsh / sh(dash) / ash / fish 均可直接命中 |
| `/etc/profile.d/lucky-shortcut.sh` | 登录 shell 兜底：补齐 PATH，名称被占用时改用 `lucky()` 函数 |
| `/etc/fish/conf.d/lucky-shortcut.fish` | fish 环境下的函数与 PATH 兜底 |
| `/usr/local/bin/lucky_install.sh` | 管理脚本副本，保证快捷命令始终指向有效脚本 |

若 `/usr/local/bin/lucky` 已被 Lucky 程序本体占用，脚本**不会覆盖**该文件，而是降级为 shell 函数方式注册。

### 常用命令

```bash
bash lucky_install.sh                # 交互菜单（等同主菜单 18 项）
bash lucky_install.sh install        # 直接下载并安装
bash lucky_install.sh status         # 查看运行状态（服务 / PID / 监听端口 / 面板地址）
bash lucky_install.sh autostart      # 查看开机自启状态
bash lucky_install.sh uninstall -y   # 卸载（免交互确认）
lucky                                # 全局快捷命令：安装后直接打开管理菜单
sudo bash lucky_install.sh shortcut       # 单独注册 / 修复全局快捷命令
sudo bash lucky_install.sh shortcut-status # 查看快捷命令注册状态
sudo bash lucky_install.sh shortcut-remove # 移除快捷命令（保留 Lucky 程序）
```

常用选项：`-y/--yes` 免确认、`-f/--force` 直接重装、`--purge-user` 一并删除 lucky 系统用户、`--no-shortcut` 不注册快捷命令、`--keep-shortcut` 卸载时保留快捷命令、`-q/--quiet` 安静模式。

## 目录结构

| 文件 | 说明 |
| --- | --- |
| `ssh_tool.sh` | 主脚本：18 项功能主菜单、frp 与 Lucky 入口 |
| `frp.sh` | frps 一体化管理：参数化 / 交互安装、操作面板、在线更新、卸载 |
| `lucky_install.sh` | Lucky 安装 / 状态 / 自启 / 卸载，含全局快捷命令注册 |
| `ldnmp.sh` | LNMP 建站相关（Docker 方式） |
| `beifen.sh` | 目录打包备份 |
| `auto_cert_renewal.sh` | 证书到期自动续签 |
| `check*.sh` | 系统 / CPU / 内存 / 流量等检测脚本 |
| `nginx.local`、`sshd.local`、`www.conf`、`www-1.conf` | Nginx / SSH 相关配置模板 |
| `custom_mysql_config*.cnf` | MySQL 配置模板 |
| `client_config`、`index.js`、`PandoraNext/` | PandoraNext 相关示例配置 |

## 常见问题

**Q1：运行脚本提示没有 `curl` 或 `wget`？**

按「安装依赖」一节选择对应系统的命令安装即可，Alpine 请同时安装 `bash`。

**Q2：输入 `lucky` 或 `frp` 提示 command not found？**

先重开一个终端（登录 shell 才会加载 `/etc/profile.d` 配置）。仍然无效时执行修复：

```bash
sudo bash /usr/local/bin/lucky_install.sh shortcut   # 修复 lucky 快捷命令
sudo bash frp.sh                                     # 打开 frp 面板，选择 9) 修复快捷命令
```

**Q3：脚本运行时会自动安装 frp 吗？**

不会。启动流程为「加载脚本 → 显示主菜单 → 等待选择」，frp 安装只会在主菜单 `17` 项中主动选择安装后触发确认。

**Q4：frpc 连接不上 frps？**

依次检查：云厂商安全组与防火墙是否放行 `bindPort`（默认 7000）；frpc 与 frps 的 `auth.token` 是否一致；frps 开启强制 TLS 时 frpc 是否 `transport.tls.enable = true`。

**Q5：Lucky 面板打不开？**

确认服务在运行（`bash lucky_install.sh status`）、安全组放行默认端口 `16601`，并在面板中开启「允许外网访问」、设置安全入口。

**Q6：卸载会删除我的业务数据吗？**

- frp：只清理 frp 自身的服务、程序与配置；
- Lucky：会删除配置、日志与数据目录（上游默认保留配置，本脚本会删除），需要保留时请先自行备份；`--keep-shortcut` 可保留 `lucky` 快捷命令。

**Q7：Alpine 上运行报错？**

多数脚本以 bash 编写，先 `apk add bash curl wget`；Alpine 使用 OpenRC 而非 systemd，frp / Lucky 会自动适配。

**Q8：如何更新脚本本身？**

在主菜单选择 `00. 脚本更新`；frp 组件可在操作面板 `10) 检查并更新 frps`（保留现有配置）。

**Q9：Dashboard 打不开 / 浏览器提示连接被拒绝？**

默认只监听 `127.0.0.1`。先在服务器本机验证 `curl -I http://127.0.0.1:7500`；远程访问用 SSH 隧道 `ssh -L 7500:127.0.0.1:7500 root@服务器`，再访问 `http://127.0.0.1:7500`；确需公网直连时，在面板 `2) 手动修改配置` 把地址改为 `0.0.0.0`，并用安全组只放行可信 IP。

**Q10：`ufw` 里已放行，frpc 还是连不上？**

`frp status` 会检查放行端口是否等于当前 `bindPort`。若改过端口，旧规则不会自动删除，需在面板 `2)` 保存一次配置以同步新端口；同时确认云厂商安全组也放行了同一端口，且来源 IP 包含 frpc 的出口地址。

**Q11：frps 启动失败，日志报 `cannot assign requested address`？**

`bindAddr` 填了本机不存在的地址（云上公网 IP 多为 NAT 映射，网卡上只有私网 IP）。改为 `0.0.0.0` 或实际存在的网卡 IP，重启服务即可。

**Q12：frpc 配了 `subdomain` 但访问不到？**

需要同时满足：frps 配置了 `subdomainHost`（如 `example.com`）、已启用 `vhostHTTPPort` 或 `vhostHTTPSPort`、并且域名的泛解析 `*.example.com` 已指向 frps。三者缺一都会失败。

## 贡献指南

欢迎提交 Issue 与 Pull Request：

1. Fork 本仓库并从 `main` 拉出功能分支，例如 `feat/xxx`、`fix/xxx`；
2. 保持与现有代码风格一致：`bash` + `set -Eeuo pipefail`，统一使用脚本内置的颜色变量与日志函数（`log` / `ok` / `warn` / `die`）；
3. 涉及服务的改动请在 Debian/Ubuntu（systemd）与 Alpine（OpenRC）各验证一次，并在 PR 描述中写明复现步骤与验证结果；
4. 提交信息使用约定式前缀：`feat:`、`fix:`、`docs:`、`refactor:`；
5. **不要提交任何真实凭据**（token、私钥、面板密码、`PandoraNext/tokens.json` 等示例文件中的真实内容）；
6. 新增功能请同步更新 `README.md` 对应章节与 `help` 帮助信息。

## 许可证

本仓库**未附带 `LICENSE` 文件**。脚本主体来自 [eooce/ssh_tool](https://github.com/eooce/ssh_tool) 与 kejilion 的开源脚本，frp 组件基于 [fatedier/frp](https://github.com/fatedier/frp)，Lucky 安装流程调用官方安装器（`release.66666.host`）。

因此：使用、修改与再分发前，请先确认各上游项目的授权条款；如需明确本仓库的授权方式，建议补充 `LICENSE`（如 MIT）并在本节说明。

## 鸣谢与联系方式

- 上游脚本：[eooce/ssh_tool](https://github.com/eooce/ssh_tool)
- 脚本与工具集：[kejilion](https://github.com/kejilion)
- frp：[fatedier/frp](https://github.com/fatedier/frp)
- Lucky：官方发布站 `release.66666.host`

**问题反馈**：请在本仓库提交 Issue —— <https://github.com/tiancaiyo/vps_ssh_tool/issues>

**仓库地址**：<https://github.com/tiancaiyo/vps_ssh_tool>
