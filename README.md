# LinuxAutoInstall

Debian / Ubuntu 服务器的无人值守安装与初始化脚本。仓库包含两部分：

| 文件 | 作用 |
| --- | --- |
| `auto.preseed` | Debian Installer 的 preseed 应答文件（**仅适用于 Debian**），实现全自动装机（分区、时区、镜像源、root 账户等），装完后自动拉取并执行 `init.sh` |
| `init.sh` | 系统初始化脚本，可在已安装好的 Debian 10/11/12/13、Ubuntu 22.04/24.04/26.04 上单独运行 |

## init.sh 做了什么

按顺序执行以下步骤（第一步先识别系统版本，不支持的系统会在改动任何东西之前直接退出）：

1. **配置 SSH 公钥**：写入 `/root/.ssh/authorized_keys`（**会覆盖原有内容**）
2. **写入全局 bashrc**：覆盖 `/etc/bash.bashrc`，包括彩色提示符（显示当前目录文件总大小）、`ls`/`grep` 配色、常用 alias，以及 `big_file`、`get_ip`、`nat_type`、`swap` 等小工具函数
3. **让 root 登录时加载 bashrc**：在 `/root/.profile` 中追加 `source /etc/bash.bashrc`
4. **安装根证书**：若系统没有 `ca-certificates`，先用原有的源安装，保证后续 https 镜像源、`curl`/`wget` 能正常校验证书
5. **更换 APT 源**：根据 `/etc/os-release` 识别系统版本，原文件备份为 `.bak`（只备份第一次）：
   - Debian（buster / bullseye / bookworm / trixie）：重写 `/etc/apt/sources.list`
   - Ubuntu 22.04（jammy）：重写 `/etc/apt/sources.list`，启用 `main restricted universe multiverse`
   - Ubuntu 24.04 / 26.04（noble / resolute）：重写 deb822 格式的 `/etc/apt/sources.list.d/ubuntu.sources`；`sources.list` 里如有残留的源会被清空，避免重复
   - Ubuntu 的 arm64 等非 x86 架构自动使用 `ubuntu-ports` 路径

   默认使用内网镜像缓存 `https://mirrors.late.moe`，先用 apt 自带的下载器探测（超时 5 秒），不可达（不在内网）时自动回退到 `https://mirrors.ustc.edu.cn`
6. **安装常用软件**：非交互模式下 `apt upgrade`（保留已有配置文件），并安装 `git curl wget vim screen htop python3 jq vnstat iftop nload net-tools prometheus-node-exporter neofetch network-manager` 等；`neofetch` 已从 Debian 13 / Ubuntu 26.04 的源中移除，这些系统上自动改装 `fastfetch`
7. **配置每日自动更新**：安装 `unattended-upgrades`，**所有 APT 仓库**（含 Docker 等第三方源）每天自动升级，需要时自动重启，详见下文
8. **启用 Node Exporter**：使用软件包默认配置（监听 `9100`，无认证），设为开机自启
9. **配置 fail2ban**：SSH（4747）**3 次失败永久封禁**（统计窗口 1 年），本机与 `172.16.0.0/12` 内网不封禁；使用 systemd 后端读 journal、nftables 执行封禁，配置文件 `/etc/fail2ban/jail.local`
10. **加固 SSH**：端口改为 **4747**，root 仅允许密钥登录，禁用密码登录，关闭 X11 转发；除主配置外还会写入 `/etc/ssh/sshd_config.d/00-hardening.conf`，防止云厂商镜像自带的配置覆盖；重启前先用 `sshd -t` 校验，校验失败则不重启。若 `ufw` 已启用，会先放行 4747。Ubuntu 24.04 起 SSH 默认由 `ssh.socket` 监听（socket 激活），脚本会执行 `daemon-reload` 并重启 `ssh.socket` 让新端口立即生效（已建立的会话不会断开）；重启后会检查 4747 是否在监听
11. **清空 `/etc/motd`**

> [!TIP]
> fail2ban 封禁是永久的。若误封了自己的 IP：`fail2ban-client set sshd unbanip <IP>`；查看封禁列表：`fail2ban-client status sshd`。

### 每日自动更新

| 项目 | 设置 |
| --- | --- |
| 更新范围 | 所有 APT 仓库（`Origins-Pattern` 为 `origin=*`），写在 `/etc/apt/apt.conf.d/52unattended-upgrades-local`，不改动软件包自带的 `50unattended-upgrades` |
| 执行时间 | 每天 03:30 左右刷新软件包列表，04:00 执行升级（`apt-daily*.timer` 的 override） |
| 自动重启 | 仅当升级产生 `/var/run/reboot-required`（内核、libc 等）时，在 **04:30** 重启 |
| 其他 | 配置文件冲突时保留本地修改；自动删除不再使用的旧内核和依赖 |

> [!NOTE]
> - Docker（`docker-ce`、`containerd.io`）升级会重启 dockerd，所有容器会在 04:00 左右短暂中断。若不希望自动升级 Docker，在 `52unattended-upgrades-local` 中加入 `Unattended-Upgrade::Package-Blacklist { "docker-ce"; "containerd.io"; };`
> - 物理机若新内核无法启动需要现场处理；不希望自动重启时把 `Automatic-Reboot` 改为 `"false"`
> - 查看执行情况：`unattended-upgrade --dry-run -d`、`/var/log/unattended-upgrades/`

> [!WARNING]
> 脚本会**覆盖 `authorized_keys`、关闭密码登录并把 SSH 端口改为 4747**。如果你不是仓库作者，请先 fork 本仓库，把 `configure_ssh_keys` 中的公钥换成你自己的，否则执行后你将无法再通过 SSH 登录这台机器。
>
> 在云服务器上执行前，请确认安全组 / 防火墙已放行 **TCP 4747**。

## 快速使用：一条命令拉取并执行

以 root 身份执行，支持 Debian 10 / 11 / 12 / 13 和 Ubuntu 22.04 / 24.04 / 26.04。`--mirrors` 用来指定 APT 镜像，可以只写主机名（默认走 https），也可以带上 `http://` 或 `https://`，不传时默认用 `https://mirrors.late.moe`（内网镜像缓存，不可达时自动回退到 `https://mirrors.ustc.edu.cn`）。显式传了 `--mirrors` 就不做探测，也不回退：

```bash
bash <(curl -fsSL https://gh-proxy.com/raw.githubusercontent.com/Latezly/LinuxAutoInstall/main/init.sh) --mirrors http://mirrors.tencentyun.com
```

## 全自动装机：auto.preseed

`auto.preseed` 用于 Debian 安装镜像（netinst）的全自动安装。Ubuntu Server 20.04 起改用 autoinstall（subiquity），不支持 preseed，Ubuntu 请先正常装好系统再执行 `init.sh`。主要配置如下：

- **语言/键盘**：`en_US.UTF-8`，美式键盘
- **网络**：自动选择网卡、DHCP，主机名 `debian`
- **镜像源**：`mirrors.late.moe`（内网镜像缓存，走 http，含 security 源）。**只有局域网内可用**，在外网装机前要把 `mirror/http/hostname` 和 `apt-setup/security_host` 改成公网镜像（如 `mirrors.ustc.edu.cn`）
- **账户**：不创建普通用户，仅启用 root（密码以哈希形式写在文件中）
- **时区**：`Asia/Shanghai`，启用 NTP
- **分区**：UEFI + GPT，自动选择 `/dev/sda`，不存在则用 `/dev/nvme0n1`；1 GB ESP（`/boot/efi`）+ 剩余空间全部给 `/`（ext4），**不创建 swap**，并自动清除已有的 LVM / RAID
- **软件**：标准系统 + `openssh-server`
- **安装完成后**：通过 `late_command` 从 gh-proxy 下载 `init.sh` 并在新系统中执行，然后自动重启

> [!CAUTION]
> preseed 会**无确认地清空目标磁盘**。请确认机器上没有需要保留的数据。使用前请把 `passwd/root-password-crypted` 换成你自己的密码哈希（可用 `mkpasswd -m sha-512` 生成）。

### 使用方法

1. 用 Debian netinst ISO 启动机器（UEFI 模式）
2. 在启动菜单选中 **Install**（或 Advanced options → Automated install），按 `e` 编辑启动项
3. 在 `linux` 那一行末尾追加：

   ```
   auto=true priority=critical url=https://gh-proxy.com/raw.githubusercontent.com/Latezly/LinuxAutoInstall/main/auto.preseed
   ```

4. 按 `Ctrl+X` 或 `F10` 启动，等待安装完成并自动重启

> 安装器需要先联网才能下载 preseed 文件，所以网络必须能通过 DHCP 自动获取地址。如需静态 IP，可取消 `auto.preseed` 中 `netcfg` 相关注释，并在启动参数中一并传入。

## 执行后如何登录

```bash
ssh -p 4747 root@<服务器IP>
```

Node Exporter 使用默认配置，监听 `9100` 端口，**没有认证**，能访问到这个端口的人都可以读取指标。公网机器请用安全组或防火墙限制 9100 的来源。

## 自定义

- **SSH 公钥**：修改 `init.sh` 中 `configure_ssh_keys` 的 heredoc
- **SSH 端口**：修改 `init.sh` 开头的 `SSH_PORT=4747`（sshd、fail2ban、ufw 会一起使用）
- **软件包**：修改 `install_packages` 中的 `apt -y install` 列表
- **自用 fork**：fork 后记得把 README 中的 URL 和 `auto.preseed` 里 `late_command` 的地址改成你自己的仓库
