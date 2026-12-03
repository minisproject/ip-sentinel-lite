#!/bin/sh
# IP-Sentinel Lite 卸载脚本
set -e
APP_HOME=/opt/ip-sentinel-lite
CONF_DIR=/etc/ip-sentinel-lite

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

echo "[*] 保留配置与数据(如需彻底清除请手动删除):"
echo "    $CONF_DIR"
echo "    /var/lib/ip-sentinel-lite"
echo "    /var/log/ip-sentinel-lite"
echo "[✓] 卸载完成"
