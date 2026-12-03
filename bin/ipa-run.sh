#!/bin/sh
# ipa 启停脚本 (SysV 兼容, 供无 systemd 的系统或手动调用)
# 由 install.sh 安装到 /usr/local/bin/ip-sentinel-lite/ipa-run.sh

CONF=/etc/ip-sentinel-lite/ipa.conf
VENV=/opt/ip-sentinel-lite/venv
APP=/opt/ip-sentinel-lite/bin/ip_geo_anchor.py
PIDF=/run/ipa.pid

[ -f "$CONF" ] && . "$CONF"

_log() { echo "[$(date '+%F %T')] $*"; }
_mkdirs() { mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$STATE_FILE")" 2>/dev/null; }

run_once() {
    _mkdirs
    "$VENV/bin/python" "$APP" -c "$COUNTRY" \
        ${PROXY:+--proxy "$PROXY"} \
        ${NODE_KEY:+--node-key "$NODE_KEY"} \
        --rotate-days "$ROTATE_DAYS" --rounds 1 \
        --min-actions "$MIN_ACTIONS" --max-actions "$MAX_ACTIONS" \
        --min-delay "$MIN_DELAY" --max-delay "$MAX_DELAY" \
        --timeout "$TIMEOUT" \
        --state "$STATE_FILE" --log "$LOG_FILE"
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

case "$1" in
    start) start ;;
    stop) stop ;;
    restart) stop; sleep 1; start ;;
    once) run_once ;;
    status) status ;;
    *) echo "用法: $0 {start|stop|restart|once|status}"; exit 1 ;;
esac
