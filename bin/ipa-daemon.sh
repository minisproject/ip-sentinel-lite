#!/bin/sh
# ipa-daemon.sh —— systemd Type=simple 前台守护循环
# 由 install.sh 安装到 /opt/ip-sentinel-lite/bin/ipa-daemon.sh
CONF=/etc/ip-sentinel-lite/ipa.conf
VENV=/opt/ip-sentinel-lite/venv
APP=/opt/ip-sentinel-lite/bin/ip_geo_anchor.py

[ -f "$CONF" ] && . "$CONF"
mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$STATE_FILE")" 2>/dev/null

echo "[$(date '+%F %T')] ipa-daemon 启动, 国家=$COUNTRY 间隔=${INTERVAL}min"
while true; do
    "$VENV/bin/python" "$APP" -c "$COUNTRY" \
        ${PROXY:+--proxy "$PROXY"} \
        ${NODE_KEY:+--node-key "$NODE_KEY"} \
        --rotate-days "$ROTATE_DAYS" --rounds 1 \
        --min-actions "$MIN_ACTIONS" --max-actions "$MAX_ACTIONS" \
        --min-delay "$MIN_DELAY" --max-delay "$MAX_DELAY" \
        --timeout "$TIMEOUT" \
        --state "$STATE_FILE" --log "$LOG_FILE"
    sleep $((INTERVAL * 60))
done
