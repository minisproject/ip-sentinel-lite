#!/bin/sh
# IP-Sentinel Lite 卸载脚本
# 用法: sh uninstall.sh [--purge]
#   --purge  连同配置与数据/日志一起删除(默认保留配置与数据)
set -e
APP_HOME=/opt/ip-sentinel-lite
CONF_DIR=/etc/ip-sentinel-lite
VAR_DIR=/var/lib/ip-sentinel-lite
LOG_DIR=/var/log/ip-sentinel-lite

PURGE=0
for a in "$@"; do
    case "$a" in
        --purge) PURGE=1 ;;
        -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
    esac
done

[ "$(id -u)" -eq 0 ] || { echo "需要 root"; exit 1; }

echo "[*] 停止服务..."
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    systemctl stop ipa 2>/dev/null || true
    systemctl disable ipa 2>/dev/null || true
    rm -f /etc/systemd/system/ipa.service
    systemctl daemon-reload 2>/dev/null || true
fi
# 清理 cron
crontab -l 2>/dev/null | grep -v 'ipa-run.sh once' | crontab - 2>/dev/null || true
# 清理 SysV pid
[ -f /run/ipa.pid ] && kill "$(cat /run/ipa.pid)" 2>/dev/null || true
rm -f /run/ipa.pid

echo "[*] 删除程序与虚拟环境..."
rm -rf "$APP_HOME"

if [ "$PURGE" -eq 1 ]; then
    echo "[*] --purge: 删除配置、数据与日志..."
    rm -rf "$CONF_DIR" "$VAR_DIR" "$LOG_DIR"
    echo "[✓] 已彻底清除"
else
    echo "[*] 保留配置与数据(如需彻底清除: sh uninstall.sh --purge):"
    echo "    $CONF_DIR"
    echo "    $VAR_DIR"
    echo "    $LOG_DIR"
fi
echo "[✓] 卸载完成"
