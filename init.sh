#!/bin/bash
set -e

# 默认用内网镜像缓存；探测不可达时（不在内网）自动回退到 FALLBACK_MIRROR
# 用 --mirrors 显式指定时不探测、不回退
MIRROR_HOST="mirrors.late.moe"
FALLBACK_MIRROR="https://mirrors.ustc.edu.cn"
MIRROR_EXPLICIT=0
SSH_PORT=4747

# Ubuntu 22.04 的 needrestart 会在 apt 升级后弹出交互式的服务重启提示，设为自动重启以免卡住
export NEEDRESTART_MODE=a

while [ $# -gt 0 ]; do
    case "$1" in
        --mirrors)
            MIRROR_HOST="$2"
            MIRROR_EXPLICIT=1
            shift 2
            ;;
        --mirrors=*)
            MIRROR_HOST="${1#*=}"
            MIRROR_EXPLICIT=1
            shift
            ;;
        *)
            echo "未知参数: $1"
            exit 1
            ;;
    esac
done

detect_os() {
    # 在改动系统之前识别发行版，不支持的系统直接退出，避免留下改了一半的状态
    if [ ! -f /etc/os-release ]; then
        echo "无法检测系统版本：缺少 /etc/os-release"
        exit 1
    fi
    . /etc/os-release
    OS_ID="$ID"
    OS_VERSION="$VERSION_ID"

    case "$OS_ID" in
        debian)
            case "$OS_VERSION" in
                10) CODENAME="buster" ;;
                11) CODENAME="bullseye" ;;
                12) CODENAME="bookworm" ;;
                13) CODENAME="trixie" ;;
                *)
                    echo "未支持的 Debian 版本: ${OS_VERSION:-未知}"
                    exit 1
                    ;;
            esac
            ;;
        ubuntu)
            case "$OS_VERSION" in
                22.04|24.04|26.04) CODENAME="${VERSION_CODENAME:-$UBUNTU_CODENAME}" ;;
                *)
                    echo "未支持的 Ubuntu 版本: ${OS_VERSION:-未知}"
                    exit 1
                    ;;
            esac
            ;;
        *)
            echo "未支持的系统: ${PRETTY_NAME:-$OS_ID}（仅支持 Debian 10/11/12/13、Ubuntu 22.04/24.04/26.04）"
            exit 1
            ;;
    esac

    if [ -z "$CODENAME" ]; then
        echo "无法从 /etc/os-release 获取版本代号"
        exit 1
    fi
    echo "检测到系统: ${PRETTY_NAME:-$OS_ID $OS_VERSION}（${CODENAME}）"
}

backup_file() {
    # 只保留第一次的备份（即系统原始文件），重复执行脚本不会覆盖它；.bak 后缀会被 apt 静默忽略
    if [ -f "$1" ] && [ ! -e "$1.bak" ]; then
        cp -a "$1" "$1.bak"
    fi
}

configure_ssh_keys() {
    mkdir -p /root/.ssh
    chmod 700 /root/.ssh
    cat > /root/.ssh/authorized_keys << 'EOF'
ssh-rsa AAAAB3NzaC1yc2EAAAABIwAABAEAruM8Rku6KNEHReToq+QadcPh2PUkDLhbv07O/v48tcuJ3JO5AlZYaNmtMhOmDde394hyFEZM9kJxVG7kxhiLw7rXxJec0Zmm9hoivYGcFeyX3wXfq71HOZaeblhWGzKUc4zq2tUevabUZRkKK3sF4m2josPvr1agrJsJDavAvQNbi91O1gqpKF9OPSLPZnXv5Tk+uE/KjCTowZxph9S/eYyqaw+OGcnDPgN1RSBBxucbYP7VAEnZXkml437Q6ZVXXrSjY3YWsNCe+NnjI6GEcJZtFFiVzNooUnhyhKoX5sqB6rHYKQMWMaZ1e9OEsbHnLrw47ol2emgP/J2Sig/NbP0DajFLQZc99x+4V5dOgZZqKJGWnbTdagnHmNiFqLNSDInOf0cDK9YSMGbXoYbHxSH4UdgARHuM8AOq8PSrNftdMvvKuD2bTmmhLBq1rj4RM1k6wMLY+8x19x0BGPhVtyCHTkoNhztYmqwmoLaBl/SA048F8hTTuziI2yPzihfLhVGL/SBfkVFxiwgzUjzydb6oGSEMogmRfxb8mcFtrjXlwl8jfFJaZfEMrmgW1YT3Ox/53fTLQAQhaFzsI+FiuWcxjPwcrgLP2+7zzYDvJ18Kjuk+SVUl8KuQM1f6QxrrDQ5lcWM0Hm/HYr2nCb6Zi62nRzkj7VRDR5aJfq+BFn2cLifeaKDNB3tjDpzeGVyLdyNbSy5fzqJC+rp1tN+lbdAY36DyQgm90WD1DYpGgW098WKM/F7U7lxPkWxhjUIeBgDjJ1dHj2IoeHfk1WIOXzZCjjx++HEdVv7COheZa6IN3ySTIjbgsMgdgq+Qgwi2VkPfnV/gLziS9/CfgT74CwLfR4O9MaMFh4LdGsmlQYZrgUAj53GiVeUE3K5s5cp2WQWK1nCY5/s8fLiMxEcVEIerbyZFrKjCEokEqsQA4PBfVy0vqtGKKY0o4BpP3JYW4WpXelliJ5GdfxEXS6SqPW0mQRqVDV8wkB5up5qjq8NPpHTSskdONsUmmAePShUoGntIrFYQ0VLY73FxgKcU3tbqwDjyKdckDUq9AA67YFNcMJzDWb6QjYDg2fiyD6zs/d2/sfCHB8apBtZR2TOIgHElIq0/KRQIuW9UFPQJ6oPIEAmdn4i5meVnWLJCYkmT5cXOjRQENtRQexE5sVqdOeshqbCA8AB+3oitBe5ddyppi1aOayhKVBQG1ZQxkVw6F9MAIRycYLgRee4bSjEYuq2I+VGrNr7DpLM/vUm3Wy2vs5nYhU/Tcqa4oGG42fmNzn6ZZhofaajRnAdUPdJI3Aviv2P1UlOqM9TUXsiStGIKCzp0xkzHG8SGYksJ/WaOe/U2iYJKqxLRoJzxAVOSVw==
EOF
    chmod 600 /root/.ssh/authorized_keys
}

write_bashrc() {
    cat > /etc/bash.bashrc << 'EOF'
BASHRCVERSION="23.1"
EDITOR=nano; export EDITOR=nano
USER=`whoami`
TMPDIR=$HOME/.tmp/
HOSTNAME=`hostname -s`
IDUSER=`id -u`
PROMPT_COMMAND='echo -ne "\033]0;${USER}(${IDUSER})@${HOSTNAME}: ${PWD}\007"'
export LS_COLORS='rs=0:di=01;33:ln=00;36:mh=00:pi=40;33:so=00;35:do=00;35:bd=40;33;01:cd=40;33;01:or=40;31;01:mi=01;05;37;41:su=37;41:sg=30;43:ca=30;41:tw=30;42:ow=34;42:st=37;44:ex=01;32:*.log=02;36:*.torrent=02;37:*.conf=02;36:*.sh=00;32:*.tar=00;31:*.tgz=00;31:*.arj=00;31:*.taz=00;31:*.lzh=00;31:*.lzma=00;31:*.tlz=00;31:*.txz=00;31:*.zip=00;31:*.z=00;31:*.Z=00;31:*.dz=00;31:*.gz=00;31:*.lz=00;31:*.xz=00;31:*.bz2=00;31:*.tbz=00;31:*.tbz2=00;31:*.bz=00;31:*.tz=00;31:*.tcl=00;31:*.deb=00;31:*.rpm=00;31:*.jar=00;31:*.rar=00;31:*.ace=00;31:*.zoo=00;31:*.cpio=00;31:*.7z=00;31:*.rz=00;31:*.jpg=00;35:*.jpeg=00;35:*.gif=00;35:*.bmp=00;35:*.pbm=00;35:*.pgm=00;35:*.ppm=00;35:*.tga=00;35:*.xbm=00;35:*.xpm=00;35:*.tif=00;35:*.tiff=00;35:*.png=00;35:*.svg=00;35:*.svgz=00;35:*.mng=00;35:*.pcx=00;35:*.mov=00;35:*.mpg=00;35:*.mpeg=00;35:*.m2v=00;35:*.mkv=00;35:*.ogm=00;35:*.mp4=00;35:*.m4v=00;35:*.mp4v=00;35:*.vob=00;35:*.qt=00;35:*.nuv=00;35:*.wmv=00;35:*.asf=00;35:*.rm=00;35:*.rmvb=00;35:*.flc=00;35:*.avi=00;35:*.fli=00;35:*.flv=00;35:*.gl=00;35:*.dl=00;35:*.xcf=00;35:*.xwd=00;35:*.yuv=00;35:*.cgm=00;35:*.emf=00;35:*.axv=00;35:*.anx=00;35:*.ogv=00;35:*.ogx=00;35:*.aac=00;36:*.au=00;36:*.flac=00;36:*.mid=00;36:*.midi=00;36:*.mka=00;36:*.mp3=00;36:*.mpc=00;36:*.ogg=00;36:*.ra=00;36:*.wav=00;36:*.axa=00;36:*.oga=00;36:*.spx=00;36:'
export TERM=xterm;TERM=xterm
export GPG_TTY=$(tty)

COLDBLUE="\e[0;38;5;33m"
SCOLDBLUE="\[\e[0;38;5;33m\]"
DFSCRIPT="${HOME}/.du.sh"
if [ ! -e $DFSCRIPT ]; then
cat >"$DFSCRIPT"<< '__EOF__'
#!/bin/bash
let TotalBytes=0
for Bytes in $(ls -l | grep "^-" | awk '{ print $5 }')
do
    let TotalBytes=$TotalBytes+$Bytes
done
if [ $TotalBytes -lt 1024 ]; then
           TotalSize=$(echo -e "scale=1 \n$TotalBytes \nquit$(tput sgr0)" | bc)
           suffix="b"
    elif [ $TotalBytes -lt 1048576 ]; then
           TotalSize=$(echo -e "scale=1 \n$TotalBytes/1024 \nquit$(tput sgr0)" | bc)
           suffix="kb"
        elif [ $TotalBytes -lt 1073741824 ]; then
           TotalSize=$(echo -e "scale=1 \n$TotalBytes/1048576 \nquit$(tput sgr0)" | bc)
           suffix="Mb"
else
           TotalSize=$(echo -e "scale=1 \n$TotalBytes/1073741824 \nquit$(tput sgr0)" | bc)
           suffix="Gb"
fi
echo -en "${TotalSize}${suffix}"
__EOF__

chmod u+x $DFSCRIPT
fi

alias ls='ls --color=auto'
alias dir='ls --color=auto'
alias vdir='ls --color=auto'
alias grep='grep --color=auto'
alias fgrep='fgrep --color=auto'
alias egrep='egrep --color=auto'
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'

function normal() {
Red="$(tput bold ; tput setaf 1)"
Green="$(tput bold ; tput setaf 2)"
Blue_1="$(tput bold ; tput setaf 6)"
Blue_2="$(tput bold ; tput setaf 4)"
Yellow="$(tput bold ; tput setaf 3)"
Purple="$(tput bold ; tput setaf 5)"
White="$(tput bold ; tput setaf 7)"
Reset="$(tput sgr0)"
if [ $(id -u) == 0 ] ; then
    export PS1='\[$Reset\][\[$Red\]\u\[$Yellow\]@\[$Blue_1\]\h\[$Reset\]]:(\[$Blue_2\]$($DFSCRIPT)\[$Reset\]) \[$Yellow\]\w \[$Purple\]\$ \[$Reset\]'
else
    export PS1='\[$Reset\][\[$Green\]\u\[$Yellow\]@\[$Blue_1\]\h\[$Reset\]]:(\[$Blue_2\]$($DFSCRIPT)\[$Reset\]) \[$Yellow\]\w \[$Purple\]\$ \[$Reset\]'
fi
}

case $TERM in
    rxvt*|screen*|cygwin)
        export PS1='\u\@\h\w'
    ;;
    xterm*|linux*|*vt100*|cons25)
        normal
    ;;
    *)
        normal
        ;;
esac

function download() { /usr/local/bin/webBenchmark_linux_x64 -c 16 -s "https://dlied4.myapp.com/myapp/1104466820/cos.release-40109/10040714_com.tencent.tmgp.sgame_a2365718_3.81.1.8_XgeR1j.apk" ;}
function download_stop() { /usr/bin/kill `ps -ef | grep webBenchmark_linux_x64 | grep -v grep | awk '{print $2}'` ; }
function big_file() { du -h ./ --max-depth=1 | sort -hr | head -n 10 ; }
function nat_type() { pystun -H stun.qq.com ; }
function get_ip()   { curl -sS "https://api.myip.la/cn?json" | jq ; }
function get_dns()  { curl -sS https://only-147889-117-153-99-19.nstool.yqkk.link/ | iconv -f gbk -t utf8 | sed 's/<br>/\n/g' ; echo; }

function swap() {
local TMPFILE=tmp.$$
    [ $# -ne 2 ] && echo "swap: 2 arguments needed" && return 1
    [ ! -e $1 ] && echo "swap: $1 does not exist" && return 1
    [ ! -e $2 ] && echo "swap: $2 does not exist" && return 1
    mv "$1" $TMPFILE; mv "$2" "$1"; mv $TMPFILE "$2"
}

if [ -e /etc/bash_completion ] && ! shopt -oq posix; then source /etc/bash_completion; fi
if [ -e ~/.custom ]; then source ~/.custom; fi
EOF
}

update_profile() {
    if ! grep -q 'source /etc/bash.bashrc' /root/.profile; then
        echo 'source /etc/bash.bashrc' >> /root/.profile
    fi
}

ensure_ca_certificates() {
    # 换成 https 镜像源之前，先用系统原有的源装好根证书，否则 apt / curl / wget 无法校验 https
    if [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update && apt-get -y install ca-certificates
    fi
}

mirror_reachable() {
    # 用 apt 自带的下载器探测 InRelease：不依赖 curl/wget，且带 apt 的 User-Agent，5 秒超时
    # $1 为仓库地址（如 https://mirrors.example.com/debian），$2 为版本代号
    local tmp rc=0
    tmp=$(mktemp)
    /usr/lib/apt/apt-helper -o APT::Sandbox::User=root \
        -o Acquire::http::Timeout=5 -o Acquire::https::Timeout=5 -o Acquire::Retries=0 \
        download-file "$1/dists/$2/InRelease" "$tmp" >/dev/null 2>&1 || rc=1
    rm -f "$tmp"
    return $rc
}

repo_path() {
    # Ubuntu 只有 amd64/i386 在 /ubuntu，arm64 等其他架构在 /ubuntu-ports
    if [ "$OS_ID" = "ubuntu" ]; then
        case "$(dpkg --print-architecture)" in
            amd64|i386) echo "ubuntu" ;;
            *) echo "ubuntu-ports" ;;
        esac
    else
        echo "debian"
    fi
}

write_debian_sources() {
    backup_file /etc/apt/sources.list
    cat > /etc/apt/sources.list << EOF
deb $MIRROR_URL/debian/ $CODENAME main contrib non-free non-free-firmware
deb $MIRROR_URL/debian/ $CODENAME-updates main contrib non-free non-free-firmware
deb $MIRROR_URL/debian/ $CODENAME-backports main contrib non-free non-free-firmware
deb $MIRROR_URL/debian-security $CODENAME-security main contrib non-free non-free-firmware
EOF
}

write_ubuntu_sources() {
    local repo="$MIRROR_URL/$(repo_path)/"
    local components="main restricted universe multiverse"

    if [ "$OS_VERSION" = "22.04" ]; then
        backup_file /etc/apt/sources.list
        cat > /etc/apt/sources.list << EOF
deb $repo $CODENAME $components
deb $repo $CODENAME-updates $components
deb $repo $CODENAME-backports $components
deb $repo $CODENAME-security $components
EOF
        return
    fi

    # 24.04 起官方源改为 deb822 格式的 ubuntu.sources；若再写一份 sources.list 会重复生效，所以只改这一个文件
    backup_file /etc/apt/sources.list.d/ubuntu.sources
    cat > /etc/apt/sources.list.d/ubuntu.sources << EOF
# 由 LinuxAutoInstall/init.sh 生成，原文件备份为 ubuntu.sources.bak
Types: deb
URIs: $repo
Suites: $CODENAME $CODENAME-updates $CODENAME-backports $CODENAME-security
Components: $components
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

    # 从旧版本升级上来的机器 sources.list 里可能还有源，清空以免与 ubuntu.sources 重复
    if grep -qE '^\s*deb' /etc/apt/sources.list 2>/dev/null; then
        backup_file /etc/apt/sources.list
        echo "# Ubuntu 的源已移至 /etc/apt/sources.list.d/ubuntu.sources" > /etc/apt/sources.list
    fi
}

change_apt_source() {
    # 支持 "mirrors.example.com" 或 "http(s)://mirrors.example.com/"，未写协议时默认 https
    MIRROR_URL="${MIRROR_HOST%/}"
    case "$MIRROR_URL" in
        http://*|https://*) ;;
        *://*)
            echo "不支持的镜像协议: $MIRROR_HOST"
            exit 1
            ;;
        *) MIRROR_URL="https://$MIRROR_URL" ;;
    esac

    if [ "$MIRROR_EXPLICIT" = 0 ] && ! mirror_reachable "$MIRROR_URL/$(repo_path)" "$CODENAME"; then
        echo "默认镜像 $MIRROR_URL 不可达（可能不在内网），改用 $FALLBACK_MIRROR"
        MIRROR_URL="$FALLBACK_MIRROR"
    fi
    echo "APT 镜像: $MIRROR_URL/$(repo_path)"

    if [ "$OS_ID" = "ubuntu" ]; then
        write_ubuntu_sources
    else
        write_debian_sources
    fi
}

pkg_available() {
    # 软件源里没有该包时，输出为空或 "Candidate: (none)"；固定 C 语言环境避免输出被翻译
    LC_ALL=C apt-cache policy "$1" 2>/dev/null | grep -qE '^\s*Candidate: [^(]'
}

install_packages() {
    export DEBIAN_FRONTEND=noninteractive
    export UCF_FORCE_CONFFOLD=1
    apt update && apt -y -o Dpkg::Options::="--force-confold" -o Dpkg::Options::="--force-confdef" upgrade

    # neofetch 已停止维护，Debian 13 / Ubuntu 26.04 的源里已移除，改装 fastfetch
    local fetch_pkg="neofetch"
    if ! pkg_available neofetch; then
        fetch_pkg="fastfetch"
    fi

    apt -y install ca-certificates git curl wget vim screen htop python3 python3-pip bc jq lrzsz vnstat sysstat nload iftop net-tools bash-completion prometheus-node-exporter unzip lm-sensors "$fetch_pkg" network-manager
}

configure_unattended_upgrades() {
    export DEBIAN_FRONTEND=noninteractive
    apt -y install unattended-upgrades

    # 每天刷新软件包列表并执行自动升级，每 7 天清理一次下载缓存
    cat > /etc/apt/apt.conf.d/20auto-upgrades << 'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

    # 单独的配置文件，不改动软件包自带的 50unattended-upgrades，避免升级时产生配置冲突
    cat > /etc/apt/apt.conf.d/52unattended-upgrades-local << 'EOF'
// 由 LinuxAutoInstall/init.sh 生成：所有 APT 仓库每日自动升级，需要时自动重启

// 清空 50unattended-upgrades 中默认的来源列表（默认只有 Debian 官方源），改为匹配所有仓库
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
        "origin=*";
};

// 配置文件冲突时保留本地修改，避免卡在交互提示
Dpkg::Options {
        "--force-confdef";
        "--force-confold";
};

Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";

// 仅当升级产生 /var/run/reboot-required（内核、libc 等）时，在 04:30 自动重启
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:30";
EOF

    # 固定执行时间：03:30 左右刷新列表，04:00 执行升级，避开白天使用时段
    mkdir -p /etc/systemd/system/apt-daily.timer.d /etc/systemd/system/apt-daily-upgrade.timer.d
    cat > /etc/systemd/system/apt-daily.timer.d/override.conf << 'EOF'
[Timer]
OnCalendar=
OnCalendar=*-*-* 03:30
RandomizedDelaySec=15m
EOF
    cat > /etc/systemd/system/apt-daily-upgrade.timer.d/override.conf << 'EOF'
[Timer]
OnCalendar=
OnCalendar=*-*-* 04:00
RandomizedDelaySec=0
EOF
    # 在 preseed 的 chroot 环境中 systemctl 会忽略该请求，重启后自动生效
    systemctl daemon-reload || true
}

configure_fail2ban() {
    export DEBIAN_FRONTEND=noninteractive
    # Debian 12 起默认不装 rsyslog，没有 /var/log/auth.log，必须用 systemd 后端读 journal
    # 新装系统不一定有 iptables 命令，封禁动作统一用 nftables（与 Docker 的 iptables-nft 规则可共存）
    apt -y install fail2ban python3-systemd nftables

    cat > /etc/fail2ban/jail.local << EOF
# 由 LinuxAutoInstall/init.sh 生成
[DEFAULT]
banaction = nftables-multiport
banaction_allports = nftables-allports
# 3 次失败即永久封禁（统计窗口 1 年）
bantime  = -1
findtime = 1y
maxretry = 3
# 本机与内网不封禁（172.16.0.0/12 已包含 172.30.x.x）
ignoreip = 127.0.0.1/8 ::1 172.16.0.0/12
backend  = systemd

[sshd]
enabled  = true
port     = $SSH_PORT
filter   = sshd
# Debian / Ubuntu 的服务名都是 ssh.service；OpenSSH 9.8+（Debian 13、Ubuntu 26.04）的登录失败日志由 sshd-session 进程写出
journalmatch = _SYSTEMD_UNIT=ssh.service + _SYSTEMD_UNIT=sshd.service + _COMM=sshd + _COMM=sshd-session
EOF

    systemctl enable fail2ban
    systemctl restart fail2ban || true
}

modify_ssh_config() {
    # 主配置文件：端口不是"取第一个值"而是累加的，必须直接改主文件，避免同时监听 22 和 4747
    sed -i "s/^#\?Port .*/Port $SSH_PORT/" /etc/ssh/sshd_config
    sed -i 's/^#\?PermitRootLogin .*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
    sed -i 's/^#\?PasswordAuthentication .*/PasswordAuthentication no/' /etc/ssh/sshd_config
    sed -i 's/^#\?X11Forwarding .*/X11Forwarding no/' /etc/ssh/sshd_config

    # Debian 11+ 的 sshd_config 会先 Include sshd_config.d/*.conf，而 sshd 对同一选项取第一次出现的值，
    # 云厂商镜像常在该目录放 PasswordAuthentication yes 之类的配置覆盖主文件，因此再写一个最先被读取的文件
    if grep -qE '^\s*Include\s+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
        mkdir -p /etc/ssh/sshd_config.d
        cat > /etc/ssh/sshd_config.d/00-hardening.conf << 'EOF'
# 由 LinuxAutoInstall/init.sh 生成，文件名以 00 开头以便最先被读取
PermitRootLogin prohibit-password
PasswordAuthentication no
X11Forwarding no
EOF
    fi

    # 重启前先校验配置，避免写错配置导致 sshd 起不来、远程失联
    mkdir -p /run/sshd
    if ! /usr/sbin/sshd -t; then
        echo "错误: sshd 配置校验失败，未重启 ssh 服务，请手动检查 /etc/ssh/sshd_config"
        exit 1
    fi

    # Ubuntu 若启用了 ufw，先放行新端口，否则切换端口后会失联
    if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep -q '^Status: active'; then
        ufw allow "$SSH_PORT/tcp" comment 'SSH (LinuxAutoInstall)'
    fi

    local restarted=1
    if systemctl is-enabled --quiet ssh.socket 2>/dev/null || systemctl is-active --quiet ssh.socket 2>/dev/null; then
        # Ubuntu 24.04 起默认由 ssh.socket 监听端口（socket 激活），只重启 ssh.service 不会换端口。
        # sshd-socket-generator 在 daemon-reload 时根据 sshd_config 的 Port 生成监听地址；
        # ssh.service 依赖 ssh.socket，会随之重启，KillMode=process 保证已建立的会话不断开
        systemctl daemon-reload
        systemctl restart ssh.socket
    elif systemctl is-active --quiet ssh; then
        systemctl restart ssh
    elif systemctl is-active --quiet sshd; then
        systemctl restart sshd
    else
        restarted=0
        echo "警告: 未找到 ssh 服务，请手动检查"
    fi

    if [ "$restarted" = 1 ] && command -v ss >/dev/null 2>&1 && ! ss -ltn "sport = :$SSH_PORT" | grep -q ":$SSH_PORT"; then
        echo "警告: 未检测到 SSH 在 $SSH_PORT 端口监听，断开当前会话前请手动检查"
    fi
}

others(){
    > /etc/motd
}



main() {
    detect_os
    configure_ssh_keys
    write_bashrc
    update_profile
    ensure_ca_certificates
    change_apt_source
    install_packages
    configure_unattended_upgrades
    configure_fail2ban
    modify_ssh_config
    others
}

main
