# vps一键脚本工具

集成 VPS 常用运维工具的一站式脚本：本机信息、系统更新与清理、BBR、Docker、WARP、LDNMP 建站、面板工具、节点搭建、NAT 小鸡等，并额外集成 **frp 内网穿透** 与 **Lucky 反向代理** 两个可选组件。

> 基于上游 [eooce/ssh_tool](https://github.com/eooce/ssh_tool)（v8.8.8）二次开发：新增 frp 与 Lucky 的安装、管理、卸载能力，二者与原有功能互不影响，可单独安装、单独卸载。

## 功能特性

- **单一入口**：`ssh_tool.sh` 一个脚本覆盖 18 个功能模块，无需记忆多个脚本地址；
- **免落地运行**：`bash <(curl -fsSL ...)` 直接拉取执行，无需先下载到本地；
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

## 快速开始

### 一键运行

```bash
# 本仓库版本（含 frp / Lucky 集成，推荐）
bash <(curl -fsSL https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/ssh_tool.sh)

# 上游原版（不含 frp / Lucky 集成）
bash <(curl -fsSL ssh_tool.eooce.com)

# 单独安装 frp（frps 服务端，独立安装/管理）
bash <(curl -fsSL https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/frp.sh)

# 单独安装 Lucky（安装 / 状态 / 自启 / 卸载）
bash <(curl -fsSL https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/lucky_install.sh)
```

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
- 安装走交互式向导（端口、账户、token、传输层、TLS 等，直接回车即采用推荐默认值）；
- 提供参数化安装，适合脚本化批量部署；
- 安装完成后生成快捷命令 `frp`，任意位置输入即可呼出操作面板；
- 卸载仅影响 frp 自身：停止并删除 frps 服务、安装目录、配置文件与 `frp` 快捷命令。

### 默认参数

| 项目 | 默认值 | 说明 |
| --- | --- | --- |
| 安装目录 | `/opt/frps` | 含 `conf/`、`logs/`、`bin/` |
| frpc 连接端口 | `7000` | `bindPort` |
| Dashboard 端口 | `7500` | 访问 `http://服务器IP:7500` |
| Dashboard 账户 | `admin` | 密码默认自动生成强密码 |
| 鉴权 token | 自动生成 32 位 | 交互安装亦可手动填写 |
| 运行用户 | `frp` | 可改为 `root` |
| 日志保留 | `7` 天 | 可在面板中调整 |
| frp 版本 | `latest` | 可指定版本号，如 `v0.61.0` |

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
