#!/bin/sh
# ipa 启停脚本 (SysV 兼容, 供无 systemd 的系统或手动调用)
# 安装位置: /opt/ip-sentinel-lite/bin/ipa-run.sh
#
# 配置解析说明: 不用 ". $CONF" 直接 source(值含空格会被截断/注入),
# 改为逐行 KEY=VALUE 解析, 值中的空格安全保留。

CONF=/etc/ip-sentinel-lite/ipa.conf
VENV=/opt/ip-sentinel-lite/venv
APP=/opt/ip-sentinel-lite/bin/ip_geo_anchor.py
PIDF=/run/ipa.pid

# ---- 安全加载配置: 仅接受 KEY=VALUE 行 ----
# conf 里值未加引号时, source 会按空白分词导致截断/注入。
# 此处重解析: 值套单引号(内嵌单引号转义)后 source, 任意值安全。
load_conf() {
    [ -f "$CONF" ] || return 0
    grep -v '^[[:space:]]*#' "$CONF" | grep -v '^[[:space:]]*$' | \
    while IFS= read -r line; do
        key=${line%%=*}
        val=${line#*=}
        key=$(echo "$key" | tr -d '[:space:]')
        case "$key" in
            COUNTRY|PROXY|ROTATE_DAYS|NODE_KEY|INTERVAL|MIN_ACTIONS|MAX_ACTIONS|MIN_DELAY|MAX_DELAY|TIMEOUT|STATE_FILE|LOG_FILE|PIP_INDEX_URL|COOKIE_DIR|LOCK_FILE|LOG_MAX_BYTES|LOG_BACKUPS)
                q=$(printf '%s' "$val" | sed "s/'/'\\\\''/g")
                printf '%s=%s%s%s\n' "$key" "'" "$q" "'" ;;
        esac
    done > /tmp/.ipa_conf.$$
    . /tmp/.ipa_conf.$$
    rm -f /tmp/.ipa_conf.$$
}
load_conf

# ---- 默认值兜底(旧配置缺键也能跑) ----
COUNTRY=${COUNTRY:-SG}
ROTATE_DAYS=${ROTATE_DAYS:-14}
INTERVAL=${INTERVAL:-20}
MIN_ACTIONS=${MIN_ACTIONS:-5}
MAX_ACTIONS=${MAX_ACTIONS:-8}
MIN_DELAY=${MIN_DELAY:-8}
MAX_DELAY=${MAX_DELAY:-25}
TIMEOUT=${TIMEOUT:-20}
STATE_FILE=${STATE_FILE:-/var/lib/ip-sentinel-lite/state.json}
COOKIE_DIR=${COOKIE_DIR:-/var/lib/ip-sentinel-lite/cookies}
LOCK_FILE=${LOCK_FILE:-/run/ip-sentinel-lite.lock}
export LOG_MAX_BYTES LOG_BACKUPS
LOG_FILE=${LOG_FILE:-/var/log/ip-sentinel-lite/ipa.log}

_log() { echo "[$(date '+%F %T')] $*"; }
_mkdirs() { mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$STATE_FILE")" 2>/dev/null; }

run_once() {
    _mkdirs
    # 逐参数构造, 值含空格安全(不经 shell 二次展开)
    set -- --country "$COUNTRY" --rotate-days "$ROTATE_DAYS" --rounds 1 \
           --min-actions "$MIN_ACTIONS" --max-actions "$MAX_ACTIONS" \
           --min-delay "$MIN_DELAY" --max-delay "$MAX_DELAY" \
           --timeout "$TIMEOUT" --state "$STATE_FILE" --log "$LOG_FILE" \
           --cookie-dir "$COOKIE_DIR" --lock-file "$LOCK_FILE"
    [ -n "$PROXY" ] && set -- "$@" --proxy "$PROXY"
    [ -n "$NODE_KEY" ] && set -- "$@" --node-key "$NODE_KEY"
    "$VENV/bin/python" "$APP" "$@"
}

start() {
    if [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF")" 2>/dev/null; then
        _log "ipa 已在运行 (pid $(cat "$PIDF"))"; return 0
    fi
    _log "启动 ipa 守护循环 (每 ${INTERVAL} 分钟一轮)"
    (
        while true; do
            run_once >/dev/null 2>&1
            sleep $((INTERVAL * 60))
        done
    ) &
    echo $! > "$PIDF"
    _log "已启动 (pid $(cat "$PIDF"))"
}

stop() {
    if [ -f "$PIDF" ]; then
        kill "$(cat "$PIDF")" 2>/dev/null
        pkill -P "$(cat "$PIDF")" 2>/dev/null
        rm -f "$PIDF"
        _log "已停止"
    else
        _log "未在运行"
    fi
}

status() {
    if [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF")" 2>/dev/null; then
        _log "运行中 (pid $(cat "$PIDF"))"
    else
        _log "未运行"
    fi
    [ -f "$STATE_FILE" ] && "$VENV/bin/python" "$APP" --state "$STATE_FILE" --status
}

verify() {
    _mkdirs
    set -- --verify --country "$COUNTRY" --timeout "$TIMEOUT" \
           --state "$STATE_FILE" --log "$LOG_FILE"
    [ -n "$PROXY" ] && set -- "$@" --proxy "$PROXY"
    "$VENV/bin/python" "$APP" "$@"
}

case "$1" in
    start) start ;;
    stop) stop ;;
    restart) stop; sleep 1; start ;;
    once) run_once ;;
    status) status ;;
    verify) verify ;;
    *) echo "用法: $0 {start|stop|restart|once|status|verify}"; exit 1 ;;
esac
