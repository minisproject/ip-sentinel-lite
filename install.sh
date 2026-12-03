#!/bin/sh
# ==========================================================
# IP-Sentinel Lite 一键安装脚本
# 用法(在解压目录内):
#   sh install.sh [--country SG] [--proxy socks5h://..] [--interval 20]
#                 [--pip-index URL] [--no-service]
# 逻辑: 装依赖 -> 建venv -> 装curl_cffi -> 部署文件 -> 装配置 -> 注册服务/定时
# 支持 Debian/Ubuntu/RHEL/CentOS/Alpine/Arch
# ==========================================================
set -e

APP_HOME=/opt/ip-sentinel-lite
CONF_DIR=/etc/ip-sentinel-lite
CONF=$CONF_DIR/ipa.conf
VAR_DIR=/var/lib/ip-sentinel-lite
LOG_DIR=/var/log/ip-sentinel-lite
SRC_DIR=$(cd "$(dirname "$0")" && pwd)

COUNTRY=""
PROXY_OVERRIDE=""
INTERVAL=""
PIP_INDEX_ARG=""
NO_SERVICE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --country) COUNTRY="$2"; shift 2 ;;
        --proxy) PROXY_OVERRIDE="$2"; shift 2 ;;
        --interval) INTERVAL="$2"; shift 2 ;;
        --pip-index) PIP_INDEX_ARG="$2"; shift 2 ;;
        --no-service) NO_SERVICE=1; shift ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "未知参数: $1"; exit 1 ;;
    esac
done

c_red()  { printf '\033[31m%s\033[0m\n' "$*"; }
c_grn()  { printf '\033[32m%s\033[0m\n' "$*"; }
c_ylw()  { printf '\033[33m%s\033[0m\n' "$*"; }
say()    { printf '\033[36m[*]\033[0m %s\n' "$*"; }
ok()     { printf '\033[32m[✓]\033[0m %s\n' "$*"; }
die()    { c_red "[✗] $*"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "需要 root 权限，请用 sudo 或 su - 后运行"

# ---------- 1. 识别发行版 / 包管理器 ----------
say "识别系统..."
PKG=""
if command -v apt-get >/dev/null 2>&1; then PKG=apt
elif command -v dnf >/dev/null 2>&1; then PKG=dnf
elif command -v yum >/dev/null 2>&1; then PKG=yum
elif command -v apk >/dev/null 2>&1; then PKG=apk
elif command -v pacman >/dev/null 2>&1; then PKG=pacman
fi
ok "包管理器: ${PKG:-未知(将跳过系统依赖安装)}"

pkg_install() {
    case "$PKG" in
        apt) apt-get update -y >/dev/null 2>&1 || true; DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" >/dev/null 2>&1 ;;
        dnf) dnf install -y "$@" >/dev/null 2>&1 ;;
        yum) yum install -y "$@" >/dev/null 2>&1 ;;
        apk) apk add --no-cache "$@" >/dev/null 2>&1 ;;
        pacman) pacman -Sy --noconfirm "$@" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}
# 失败可见版: 失败时打印提示而非静默(所有调用点都走这个)
pkg_install_or_warn() {
    if ! pkg_install "$@"; then
        c_ylw "  软件包安装可能失败: $* (继续尝试, 若后续步骤报错请手动安装)"
        return 1
    fi
    return 0
}

# ---------- 2. 确保 python3 ----------
if ! command -v python3 >/dev/null 2>&1; then
    say "安装 python3..."
    case "$PKG" in
        apt) pkg_install_or_warn python3 ;;
        dnf|yum) pkg_install_or_warn python3 ;;
        apk) pkg_install_or_warn python3 ;;
        pacman) pkg_install_or_warn python ;;
        *) die "未找到 python3，请先安装 Python3.8+" ;;
    esac
fi
command -v python3 >/dev/null 2>&1 || die "python3 安装失败"
ok "python3: $(python3 --version 2>&1)"

# ---------- 3. 确保 venv 可用 ----------
say "检查 venv 支持..."
if ! python3 -m venv --help >/dev/null 2>&1; then
    say "安装 python3-venv..."
    case "$PKG" in
        apt) pkg_install_or_warn python3-venv python3-pip ;;
        dnf|yum) pkg_install_or_warn python3-pip ;;
        apk) pkg_install_or_warn python3 py3-pip ;;
        pacman) pkg_install_or_warn python-pip ;;
    esac
fi
if ! python3 -m venv --help >/dev/null 2>&1; then
    die "python3 venv 不可用，请手动安装 python3-venv (apt install python3-venv)"
fi
ok "venv 可用"

# ---------- 4. 建 venv ----------
say "创建虚拟环境 $APP_HOME/venv ..."
mkdir -p "$APP_HOME/bin" "$VAR_DIR" "$LOG_DIR" "$VAR_DIR/cookies"
[ -d "$APP_HOME/venv" ] || python3 -m venv "$APP_HOME/venv" || die "创建 venv 失败"
ok "venv 就绪"

# ---------- 5. 安装 curl_cffi ----------
say "安装 curl_cffi ..."
PIP="$APP_HOME/venv/bin/pip"
# 镜像优先级: 命令行 --pip-index > 配置 PIP_INDEX_URL > 空(官方)
# 注意: 不直接 source 配置(值含空格会中断解析并吞掉后续键), 仅安全提取单键
get_conf_val() {  # $1=key
    [ -f "$CONF" ] || return 0
    awk -F= -v k="$1" '$1==k {sub(/^[^=]*=/,""); print; exit}' "$CONF"
}
PIP_INDEX_URL=$(get_conf_val PIP_INDEX_URL)
MIRROR="${PIP_INDEX_ARG:-${PIP_INDEX_URL:-}}"
PIPMIRROR=""
if [ -n "$MIRROR" ]; then
    HOST=$(echo "$MIRROR" | awk -F/ '{print $3}')
    PIPMIRROR="--index-url $MIRROR --trusted-host $HOST"
fi

install_curl_cffi() {
    # 优先: 本地 wheels 目录里匹配当前平台的 wheel（纯离线可用）
    WHEEL=$(ls "$SRC_DIR"/wheels/curl_cffi-*.whl 2>/dev/null | grep -Ei "abi3|cp3" | head -n1)
    $PIP install -q $PIPMIRROR --upgrade pip >/dev/null 2>&1 || true
    if [ -n "$WHEEL" ]; then
        say "  发现本地 wheel: $(basename "$WHEEL") (离线安装)"
        # 离线: 仅从 wheel 目录取依赖，若缺依赖则回退镜像
        $PIP install -q --no-index --find-links "$SRC_DIR/wheels" "$WHEEL" 2>/dev/null && return 0
        say "  离线依赖不全, 改用镜像补装..."
        $PIP install -q $PIPMIRROR "$WHEEL" && return 0
        say "  wheel 安装失败, 回退在线安装..."
    fi
    say "  在线安装 curl_cffi (可能需要编译/下载, 请耐心)..."
    $PIP install -q $PIPMIRROR --upgrade curl_cffi && return 0
    return 1
}

if install_curl_cffi && $PIP show curl_cffi >/dev/null 2>&1; then
    ok "curl_cffi: $($APP_HOME/venv/bin/python -c 'import curl_cffi;print(curl_cffi.__version__)' 2>/dev/null)"
else
    die "curl_cffi 安装失败。请在有网环境重试, 或把对应平台的 curl_cffi-*.whl 放入 wheels/ 目录后重跑。"
fi

# ---------- 6. 部署程序文件 ----------
say "部署程序文件到 $APP_HOME ..."
cp "$SRC_DIR/bin/ip_geo_anchor.py"  "$APP_HOME/bin/ip_geo_anchor.py"
cp "$SRC_DIR/bin/ipa-daemon.sh"     "$APP_HOME/bin/ipa-daemon.sh"
cp "$SRC_DIR/bin/ipa-run.sh"        "$APP_HOME/bin/ipa-run.sh"
chmod +x "$APP_HOME/bin/"*.sh
ok "程序文件就绪"

# ---------- 7. 配置 ----------
say "部署配置 $CONF ..."
mkdir -p "$CONF_DIR"
if [ -f "$CONF" ]; then
    ok "检测到已有配置, 保留不覆盖 (如需重置请先备份删除)"
else
    cp "$SRC_DIR/conf/ipa.conf" "$CONF"
    ok "已生成默认配置"
fi
chmod 600 "$CONF"  # 配置可能含代理凭据, 仅 root 可读
# 用命令行参数覆盖配置
# 说明: KEY=VALUE 均为单行 KEY=VALUE 格式; VALUE 不含换行。
#       用 awk 重写避免 sed 对 &/\ 等特殊字符的展开破坏。
set_conf() {  # $1=key $2=value
    [ -z "$1" ] && return 0
    [ -z "$2" ] && return 0
    TMPF="$CONF.tmp.$$"
    awk -v k="$1" -v v="$2" '
        BEGIN { done=0 }
        $0 ~ "^" k "=" { print k "=" v; done=1; next }
        { print }
        END { if (!done) print k "=" v }
    ' "$CONF" > "$TMPF" && mv "$TMPF" "$CONF"
    chmod 600 "$CONF" 2>/dev/null || true
}
[ -n "$COUNTRY" ] && set_conf COUNTRY "$(echo "$COUNTRY" | tr 'a-z' 'A-Z')"
[ -n "$PROXY_OVERRIDE" ] && set_conf PROXY "$PROXY_OVERRIDE"
[ -n "$INTERVAL" ] && set_conf INTERVAL "$INTERVAL"
[ -n "$PIP_INDEX_ARG" ] && set_conf PIP_INDEX_URL "$PIP_INDEX_ARG"
ok "配置: 国家=$(grep '^COUNTRY=' "$CONF" | cut -d= -f2) 间隔=$(grep '^INTERVAL=' "$CONF" | cut -d= -f2)min"

# ---------- 8. 注册服务 ----------
if [ "$NO_SERVICE" -eq 1 ]; then
    c_ylw "已跳过服务注册(--no-service)。可手动: $APP_HOME/bin/ipa-run.sh once"
else
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        say "注册 systemd 服务 ipa ..."
        cp "$SRC_DIR/service/ipa.service" /etc/systemd/system/ipa.service
        systemctl daemon-reload
        systemctl enable ipa >/dev/null 2>&1 || true
        systemctl restart ipa
        sleep 1
        systemctl is-active --quiet ipa && ok "systemd 服务已启动: ipa" || c_ylw "服务状态异常, 请 systemctl status ipa 查看"
    else
        say "无 systemd, 使用 cron 兜底 (每 ${INTERVAL} 分钟) ..."
        # INTERVAL 校验: 1-59
        case "$INTERVAL" in
            ''|*[!0-9]*) INTERVAL=20 ;;
            *) [ "$INTERVAL" -lt 1 ] && INTERVAL=1; [ "$INTERVAL" -gt 59 ] && INTERVAL=59 ;;
        esac
        # 随机偏移防惊群: cron 由 /bin/sh(dash/busybox) 执行, 无 $RANDOM;
        # 且 crontab 中 % 需转义。改用 awk 取随机数(无 RANDOM、无 %)。
        JITTER='sleep $(awk '"'"'BEGIN{srand();print int(rand()*120)}'"'"')'
        CRON_LINE="*/${INTERVAL} * * * * ${JITTER}; $APP_HOME/bin/ipa-run.sh once >/dev/null 2>&1"
        ( crontab -l 2>/dev/null | grep -v 'ipa-run.sh once'; echo "$CRON_LINE" ) | crontab -
        # 立即跑一次
        $APP_HOME/bin/ipa-run.sh once >/dev/null 2>&1 || true
        ok "cron 已注册 (*/$INTERVAL + 随机偏移)"
    fi
fi

echo ""
c_grn "============================================================"
c_grn "  IP-Sentinel Lite 安装完成"
c_grn "============================================================"
echo "  配置文件 : $CONF"
echo "  状态文件 : $VAR_DIR/state.json"
echo "  日志文件 : $LOG_DIR/ipa.log"
echo "  程序目录 : $APP_HOME"
echo ""
echo "  常用命令:"
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    echo "    systemctl status ipa      # 查看状态"
    echo "    systemctl restart ipa     # 改配置后重启"
    echo "    journalctl -u ipa -f      # 看日志"
fi
echo "    $APP_HOME/bin/ipa-run.sh once     # 手动跑一轮"
echo "    $APP_HOME/bin/ipa-run.sh status   # 查看节点状态"
echo "    $APP_HOME/bin/ipa-run.sh verify   # 效果验证(出口归属是否吻合目标国)"
echo "    $APP_HOME/bin/ipa-run.sh stop     # 停止(仅SysV模式)"
echo ""
c_ylw "提醒: 请确保 CONF 中 PROXY/网络能出网到目标国; 真实本地家宽直连可留空 PROXY。"
