#!/bin/sh
# ipa-daemon.sh —— systemd Type=simple 前台守护循环
# 安装位置: /opt/ip-sentinel-lite/bin/ipa-daemon.sh
# 配置解析同 ipa-run.sh: 逐行 KEY=VALUE, 不直接 source(防空格截断/注入)。

CONF=/etc/ip-sentinel-lite/ipa.conf
VENV=/opt/ip-sentinel-lite/venv
APP=/opt/ip-sentinel-lite/bin/ip_geo_anchor.py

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

# 默认值兜底(旧配置缺键也能跑)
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
mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$STATE_FILE")" 2>/dev/null

echo "[$(date '+%F %T')] ipa-daemon 启动, 国家=$COUNTRY 间隔=${INTERVAL}min"
while true; do
    # 逐参数构造, 值含空格安全
    set -- --country "$COUNTRY" --rotate-days "$ROTATE_DAYS" --rounds 1 \
           --min-actions "$MIN_ACTIONS" --max-actions "$MAX_ACTIONS" \
           --min-delay "$MIN_DELAY" --max-delay "$MAX_DELAY" \
           --timeout "$TIMEOUT" --state "$STATE_FILE" --log "$LOG_FILE" \
           --cookie-dir "$COOKIE_DIR" --lock-file "$LOCK_FILE"
    [ -n "$PROXY" ] && set -- "$@" --proxy "$PROXY"
    [ -n "$NODE_KEY" ] && set -- "$@" --node-key "$NODE_KEY"
    "$VENV/bin/python" "$APP" "$@"
    # 防惊群: 基础间隔 + 0-120s 随机抖动(用 awk 取随机, 兼容 dash/busybox 无 $RANDOM)
    JIT=$(awk 'BEGIN{srand();print int(rand()*120)}')
    sleep $((INTERVAL * 60 + JIT))
done
