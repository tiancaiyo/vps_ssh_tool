# vps一键脚本工具
集成各种vps常用工具，去掉繁琐操作，加入常用节点搭建脚本合集，一键母鸡开nat小鸡，一建脚本搞定所有

### vps一键脚本工具 的支持列表：
>Debian
>Ubuntu
>CentOS
>Alpine
>Fedora
>Rocky-linux
>Amazom-linux
>Oracle-linux
***
### 一键脚本
```bash
# 本仓库版本（含 frp 内网穿透集成，推荐）
bash <(curl -fsSL https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/ssh_tool.sh)

# 上游原版（不含 frp 集成）
bash <(curl -fsSL ssh_tool.eooce.com)

# 一键安装 frp（frp.sh，独立安装/管理 frps）
bash <(curl -fsSL https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/frp.sh)

# 一键安装 lucky_install.sh（Lucky 安装 / 状态 / 自启 / 卸载）
bash <(curl -fsSL https://raw.githubusercontent.com/tiancaiyo/vps_ssh_tool/main/lucky_install.sh)
```

* 若提示没有curl或wget，先安装即可
* Ubuntu/Debian：apt-get install -y curl wget
* Alpine：apk add curl wget
* Fedora：dnf install -y curl wget
* CentOS/Rocky/Almalinux/Oracle-linux/Amazon-linux：yum install -y curl wget


### frp 内网穿透（可选组件）
本仓库已集成 frp 一键安装/管理脚本（`frp.sh`），与原有工具互不影响，可单独安装、单独卸载。

* 首次运行脚本时会询问「是否一并安装 frp」（仅询问一次，默认不安装）；
* 主菜单新增 `17. frp内网穿透 ▶`，可随时安装/重装、打开 frp 操作面板、查看状态、卸载；
* 安装走交互式向导（端口、账户、token、传输层、TLS 等，直接回车用默认值），完成后生成 `frp` 管理命令；
* 卸载仅影响 frp 自身：停止并删除 frps 服务、安装目录、配置文件与 `frp` 快捷命令，工具包其他功能不受影响。

### 鸣谢
kejilion
