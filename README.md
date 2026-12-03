# IP-Sentinel Lite

轻量级「区域信号锚定 / IP 归属养护」一键部署包。用 `curl_cffi` 模拟真实浏览器
（TLS/JA3 指纹 + UA + Sec-CH-UA 自洽），以目标国家本地用户的行为周期性访问
Google 本地搜索 / 新闻 / 地图 + 本地站点，用于辅助提升出口 IP 的本地归属信号。

> 参考 [hotyue/IP-Sentinel](https://github.com/hotyue/IP-Sentinel) 思路，裁剪为可在
> 服务器 / 软路由上跑的单机版。**辅助纠偏，不改注册库，不保证 100% 改变定位。**

## 一键安装

```sh
tar xzf ip-sentinel-lite.tar.gz
cd ip-sentinel-lite
sudo sh install.sh --country SG
# 若需代理出口:
sudo sh install.sh --country SG --proxy socks5h://1.2.3.4:10805
# 网络受限时用国内 pip 镜像:
sudo sh install.sh --country SG --pip-index https://mirrors.aliyun.com/pypi/simple/
```

参数：`--country` 目标国 / `--proxy` 出口代理 / `--interval` 分钟 / `--pip-index` pip镜像 /
`--no-service` 只装不注册服务。

安装完成即自动常驻（systemd 或 cron）。改配置后重启：`systemctl restart ipa`。

## 配置

编辑 `/etc/ip-sentinel-lite/ipa.conf`：

| 键 | 说明 |
|---|---|
| `COUNTRY` | 目标国家 SG/JP/US/HK/TW/GB/AU |
| `PROXY` | 出口代理，真实本地家宽可留空 |
| `ROTATE_DAYS` | 指纹轮换周期(天)，14=两周像换设备；0=永久锁 |
| `INTERVAL` | 每轮间隔(分钟)，默认 20 |
| `MIN/MAX_ACTIONS` | 每轮动作数范围 |
| `MIN/MAX_DELAY` | 动作间隔秒(人类点击节奏) |
| `STATE_FILE` / `LOG_FILE` | 状态与日志路径 |

## 常用命令

```sh
/opt/ip-sentinel-lite/bin/ipa-run.sh once     # 手动跑一轮
/opt/ip-sentinel-lite/bin/ipa-run.sh status   # 查看节点状态
systemctl status ipa                          # 服务状态
journalctl -u ipa -f                          # 实时日志
```

多节点巡检（每台机器状态文件 JSON 统一汇总）：

```sh
jq -s '[.[]|{node:.node_key,cc:.country,ip:.ip,geo:.geo_country_code,mismatch:.geo_mismatch,ok:.ok_total,fail:.fail_total}]' /var/lib/ip-sentinel-lite/*.json
```

## 离线安装（网络受限）

把对应平台/架构的 `curl_cffi-*.whl` 放入 `wheels/` 目录，install.sh 会优先用本地 wheel。
也可在 `ipa.conf` 里设置 `PIP_INDEX_URL` 指向国内镜像。

## 卸载

```sh
sudo sh uninstall.sh
```

## 目录结构

```
ip-sentinel-lite/
├── install.sh            一键安装
├── uninstall.sh          卸载
├── bin/
│   ├── ip_geo_anchor.py  主程序
│   ├── ipa-daemon.sh     systemd 前台守护
│   └── ipa-run.sh        SysV/手动 启停
├── conf/ipa.conf         配置模板
├── service/ipa.service   systemd 单元
└── wheels/               离线 wheel 目录(可选)
```

## 免责声明

仅供网络原理研究与个人 VPS/路由维护学习。请遵守当地法律法规与目标服务 TOS，
勿用于恶意高频请求或非法用途。使用者自行承担因不当使用导致的 IP 封禁等风险。

## 关于

本仓库为 IP-Sentinel Lite 的源码与一键部署包。发布版见 Releases 中的 `ip-sentinel-lite.tar.gz`。
