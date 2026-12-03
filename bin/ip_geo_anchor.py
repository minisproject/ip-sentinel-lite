#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
ip_geo_anchor.py —— 多国家“区域信号锚定”脚本 (Python + curl_cffi)

参考 IP-Sentinel 思路，用 curl_cffi 模拟真实浏览器的 TLS/JA3 指纹，
周期性以“目标国家本地用户”的行为访问 Google 本地搜索/新闻/地图 + 本地站点，
逐步提升 Google 对该出口 IP 的本地归属置信度。

用法:
    python3 ip_geo_anchor.py --country SG
    python3 ip_geo_anchor.py --country JP --rounds 3 --dry-run
    python3 ip_geo_anchor.py --check-ip          # 只看当前出口 IP 归属

说明: 这是“辅助纠偏/养信号”，不改注册库，不能 100% 改变定位。
"""

import argparse
import datetime as _dt
import json
import os
import random
import sys
import time
from urllib.parse import quote

try:
    from curl_cffi import requests as cffi
except ImportError:
    cffi = None  # 允许 --dry-run / --check-plan 在无依赖时运行


def _need_cffi():
    if cffi is None:
        sys.stderr.write("缺少依赖 curl_cffi，请先安装:\n    pip install curl_cffi\n")
        sys.exit(2)

# =========================================================
# 国家参数表：新增国家照抄一段改字段即可
#   lang     : Google 语言/地区参数
#   lat/lon  : 目标城市中心坐标
#   keywords : 本地高频搜索词
#   locals   : 本地知名站点（作“本地站漫游”）
# =========================================================
COUNTRIES = {
    "SG": dict(cc="SG", lang="hl=en-SG&gl=SG", lat=1.3521, lon=103.8198,
               accept_language="en-SG,en;q=0.9", tz="Asia/Singapore",
               keywords=["grab food delivery", "singapore weather today",
                         "mrt service status", "dbs internet banking",
                         "fairprice promotion", "singpass login",
                         "best hawker centre singapore", "nus application"],
               locals=["https://www.gov.sg/", "https://www.singpass.gov.sg/",
                       "https://www.dbs.com.sg/", "https://www.fairprice.com.sg/"]),
    "JP": dict(cc="JP", lang="hl=ja&gl=JP", lat=35.6762, lon=139.6503,
               accept_language="ja-JP,ja;q=0.9,en;q=0.8", tz="Asia/Tokyo",
               keywords=["東京 天気", "ヤフー ニュース", "楽天 市場",
                         "suica 残高 確認", "amazon japan", "nhk ニュース",
                         "東京 ランチ", "新幹線 時刻表"],
               locals=["https://www.yahoo.co.jp/", "https://www.rakuten.co.jp/",
                       "https://www.nhk.or.jp/", "https://www.amazon.co.jp/"]),
    "US": dict(cc="US", lang="hl=en&gl=US", lat=40.7128, lon=-74.0060,
               accept_language="en-US,en;q=0.9", tz="America/New_York",
               keywords=["weather today", "cnn news", "amazon deals",
                         "nyc subway status", "chase online banking", "usa gov",
                         "best pizza near me", "usps tracking"],
               locals=["https://www.cnn.com/", "https://www.nytimes.com/",
                       "https://www.amazon.com/", "https://www.usa.gov/"]),
    "HK": dict(cc="HK", lang="hl=zh-HK&gl=HK", lat=22.3193, lon=114.1694,
               accept_language="zh-HK,zh;q=0.9,en;q=0.8", tz="Asia/Hong_Kong",
               keywords=["香港 天氣", "hk01 新聞", "八達通 餘額",
                         "mtr 路線", "openrice 餐廳", "香港 樓價",
                         "hangseng bank", "香港 巴士"],
               locals=["https://www.hk01.com/", "https://www.octopus.com.hk/",
                       "https://www.mtr.com.hk/", "https://www.openrice.com/"]),
    "TW": dict(cc="TW", lang="hl=zh-TW&gl=TW", lat=25.0330, lon=121.5654,
               accept_language="zh-TW,zh;q=0.9,en;q=0.8", tz="Asia/Taipei",
               keywords=["台北 天氣", "udn 新聞", "悠遊卡 餘額",
                         "台鐵 時刻表", "pchome", "台灣 房價",
                         "momo 購物", "台北 美食"],
               locals=["https://udn.com/", "https://www.easycard.com.tw/",
                       "https://www.railway.gov.tw/", "https://www.pchome.com.tw/"]),
    "GB": dict(cc="GB", lang="hl=en-GB&gl=UK", lat=51.5074, lon=-0.1278,
               accept_language="en-GB,en;q=0.9", tz="Europe/London",
               keywords=["weather london", "bbc news", "tfl status",
                         "barclays online banking", "amazon uk",
                         "best pub london", "royal mail tracking"],
               locals=["https://www.bbc.co.uk/", "https://tfl.gov.uk/",
                       "https://www.barclays.co.uk/", "https://www.amazon.co.uk/"]),
    "AU": dict(cc="AU", lang="hl=en-AU&gl=AU", lat=-33.8688, lon=151.2093,
               accept_language="en-AU,en;q=0.9", tz="Australia/Sydney",
               keywords=["weather sydney", "abc news au", "woolworths catalogue",
                         "commonwealth bank", "amazon australia",
                         "best coffee sydney", "auspost tracking"],
               locals=["https://www.abc.net.au/", "https://www.woolworths.com.au/",
                       "https://www.commbank.com.au/", "https://www.amazon.com.au/"]),
}

# curl_cffi 浏览器指纹池：桌面 + 移动端，覆盖不同内核/版本
# 注意：UA 与 TLS 由 curl_cffi 依据 impersonate 目标自动保持一致，
#       切勿手动改 User-Agent，否则 UA↔TLS 不匹配反而是破绽。
IMPERSONATE_POOL = [
    # 桌面 Chrome
    "chrome", "chrome124", "chrome131", "chrome136", "chrome152",
    # 桌面 Edge / Safari / Firefox
    "edge101", "edge99",
    "safari", "safari17_0", "safari18_0",
    "firefox133", "firefox135",
    # 移动端 Android / iOS
    "chrome131_android", "chrome_android",
    "safari18_0_ios", "safari_ios",
]


def get_geo_info(proxy=None, timeout=10):
    """尽力探测出口 IP 及其归属国家/地区（用于状态文件与校验）；返回 dict"""
    if cffi is None:
        return {}
    try:
        s = _sess("chrome", proxy)
        for url in ("https://api.ip.sb/geoip",
                    "http://ip-api.com/json/?fields=status,country,countryCode,regionName,city,isp,query",
                    "https://ipinfo.io/json"):
            try:
                r = s.get(url, timeout=timeout)
                t = r.text.strip()
                if not t.startswith("{"):
                    continue
                d = json.loads(t)
                if d.get("status") == "fail":
                    continue
                ip = d.get("ip") or d.get("query") or ""
                cc = d.get("country_code") or d.get("countryCode") or ""
                if ip:
                    s.close()
                    return {"ip": ip,
                            "country": d.get("country", ""),
                            "country_code": cc,
                            "region": d.get("region") or d.get("regionName", ""),
                            "city": d.get("city", ""),
                            "isp": d.get("isp") or d.get("org", "")}
            except Exception:
                continue
        s.close()
    except Exception:
        pass
    return {}


def write_state(state_path, **kw):
    """原子写入 JSON 状态文件（供多节点巡检/面板展示）"""
    if not state_path:
        return
    try:
        d = os.path.dirname(os.path.abspath(state_path))
        os.makedirs(d, exist_ok=True)
        tmp = state_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(kw, f, ensure_ascii=False, indent=2)
            f.flush()
            try:
                os.fsync(f.fileno())
            except OSError:
                pass
        os.replace(tmp, state_path)
    except OSError as e:
        sys.stderr.write("写状态文件失败 %s: %s\n" % (state_path, e))


def get_egress_ip(proxy=None, timeout=10):
    """尽力探测当前出口公网 IP（用于锁定稳定指纹）；失败返回 None"""
    if cffi is None:
        return None
    try:
        s = _sess("chrome", proxy)
        for url in ("https://api.ip.sb/geoip", "https://ifconfig.me/ip",
                    "https://ipinfo.io/ip"):
            try:
                r = s.get(url, timeout=timeout)
                t = r.text.strip()
                if t.startswith("{"):
                    import json as _j
                    ip = _j.loads(t).get("ip", "")
                else:
                    ip = t.splitlines()[0].strip()
                if ip and ":" not in ip[:4] and len(ip) <= 15:
                    s.close()
                    return ip
            except Exception:
                continue
        s.close()
    except Exception:
        pass
    return None


def device_family(imp):
    """根据 impersonate 目标判断设备族：mobile / desktop"""
    i = (imp or "").lower()
    if "android" in i or "ios" in i or "mobile" in i:
        return "mobile"
    return "desktop"


def tz_offset(tz):
    """返回目标时区相对 UTC 的偏移字符串，如 '+08:00'（用于统一时间感）"""
    try:
        from zoneinfo import ZoneInfo
        off = _dt.datetime.now(ZoneInfo(tz)).utcoffset()
        total = int(off.total_seconds())
        sign = "+" if total >= 0 else "-"
        total = abs(total)
        return "%s%02d:%02d" % (sign, total // 3600, (total % 3600) // 60)
    except Exception:
        return None


def sec_ch_ua(imp):
    """根据 Chrome 版本给出配套的 Sec-CH-UA 头；非 Chromium 返回 None"""
    i = (imp or "").lower()
    if not (i.startswith("chrome") or i.startswith("edge")):
        return None
    import re
    m = re.search(r"(\d{2,3})", i)
    major = m.group(1) if m else "131"
    brand = "Microsoft Edge" if i.startswith("edge") else "Google Chrome"
    plat = '"Android"' if "android" in i else ('"macOS"' if "macos" in i else '"Windows"')
    return {
        "sec-ch-ua": '"%s";v="%s", "Chromium";v="%s", "Not.A/Brand";v="24"' % (brand, major, major),
        "sec-ch-ua-mobile": "?1" if "android" in i else "?0",
        "sec-ch-ua-platform": plat,
    }


def choose_impersonate(force=None, rotate=False, node_key=None, rotate_days=14):
    """选择浏览器指纹。
    - force       : 显式指定某目标，优先级最高
    - rotate      : 每轮随机（不推荐，真实用户不会频繁换指纹）
    - rotate_days : 默认按 (node_key, 第几天/rotate_days) 分桶轮换 —— 同一节点在 rotate_days
                    天内指纹稳定，之后像“换了新设备”一样自然换一次；设 0 则永久锁定。
    """
    if force:
        return force
    if rotate or not node_key:
        return random.choice(IMPERSONATE_POOL)
    import zlib
    seed = str(node_key).encode("utf-8")
    if rotate_days and rotate_days > 0:
        bucket = int(time.time() // (86400 * rotate_days))
        idx = zlib.crc32(seed + b"|" + str(bucket).encode()) % len(IMPERSONATE_POOL)
    else:
        idx = zlib.crc32(seed) % len(IMPERSONATE_POOL)
    return IMPERSONATE_POOL[idx]


def log(path, msg):
    line = "[%s] %s" % (_dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S"), msg)
    print(line)
    if path:
        try:
            with open(path, "a", encoding="utf-8") as f:
                f.write(line + "\n")
        except OSError:
            pass


def print_status(state_path, as_json=False):
    """读取并展示状态文件"""
    try:
        with open(state_path, "r", encoding="utf-8") as f:
            d = json.load(f)
    except FileNotFoundError:
        sys.stderr.write("状态文件不存在: %s\n" % state_path)
        return 2
    except Exception as e:  # noqa
        sys.stderr.write("读取状态文件失败: %s\n" % e)
        return 2
    if as_json:
        print(json.dumps(d, ensure_ascii=False, indent=2))
        return 0
    print("=" * 60)
    print("节点状态  %s" % state_path)
    print("-" * 60)
    print("更新时间    : %s" % d.get("updated_at", "-"))
    print("目标国家    : %s (%s)" % (d.get("country", "-"), d.get("country_code", "-")))
    print("出口IP归属  : %s  %s %s %s" % (d.get("ip") or "-", d.get("geo_country", ""),
                                        d.get("geo_region", ""), d.get("geo_city", "")))
    print("出口ISP     : %s" % (d.get("isp") or "-"))
    if d.get("geo_mismatch"):
        print("⚠ 归属不一致 : 出口归属 %s 与目标 %s 不同（用家宽本地IP才一致）"
              % (d.get("geo_country_code", "?"), d.get("country_code", "?")))
    print("指纹(UA)    : %s  [%s]" % (d.get("impersonate", "-"), d.get("device_family", "-")))
    print("指纹轮换    : 每 %s 天" % d.get("rotate_days", "-"))
    print("时区对齐    : %s (%s)" % (d.get("tz", "-"), d.get("tz_offset", "-")))
    print("累计执行    : %s 轮, 成功 %s / 失败 %s" % (
        d.get("rounds_total", 0), d.get("ok_total", 0), d.get("fail_total", 0)))
    last = d.get("last_round") or {}
    if last:
        print("上一轮      : %s  动作 %s, ok=%s fail=%s status429=%s" % (
            last.get("time", "-"), last.get("actions", "-"),
            last.get("ok", "-"), last.get("fail", "-"), last.get("status_429", "-")))
    print("=" * 60)
    return 0


def jitter(base, span):
    """在 base ± span/10000 度范围内抖动"""
    off = random.randint(-span, span)
    return round(base + off / 10000.0, 5)


def build_plan(cfg, n_actions, family="desktop"):
    """生成一轮动作 URL 列表：[{kind,url}, ...]
    设备族联动：手机更偏本地站/新闻/地图，桌面更偏搜索/新闻。"""
    lat = jitter(cfg["lat"], 270)
    lon = jitter(cfg["lon"], 270)
    kw = random.choice(cfg["keywords"])
    ekw = quote(kw)
    # 动作概率分布（search, news, maps, local）
    if family == "mobile":
        weights = [(30, "search"), (60, "news"), (88, "maps"), (100, "local")]
    else:
        weights = [(45, "search"), (78, "news"), (90, "maps"), (100, "local")]
    plan = []
    for _ in range(n_actions):
        dice = random.randint(1, 100)
        kind = next(k for bound, k in weights if dice <= bound)
        if kind == "search":
            url = "https://www.google.com/search?q=%s&%s" % (ekw, cfg["lang"])
        elif kind == "news":
            url = "https://news.google.com/home?%s" % cfg["lang"]
        elif kind == "maps":
            a_lat = jitter(lat, 1)
            a_lon = jitter(lon, 1)
            url = ("https://www.google.com/maps/search/%s/@%s,%s,17z?%s"
                   % (ekw, a_lat, a_lon, cfg["lang"]))
        else:
            url = random.choice(cfg["locals"])
        plan.append({"kind": kind, "url": url})
    return plan, kw, (lat, lon)


def _sess(imp, proxy=None):
    """创建 curl_cffi Session，可选 socks5/http 代理"""
    if proxy:
        return cffi.Session(impersonate=imp, proxies={"http": proxy, "https": proxy})
    return cffi.Session(impersonate=imp)


def run_round(cfg, country, log_path, min_actions, max_actions,
              min_delay, max_delay, dry_run=False, timeout=20, proxy=None,
              node_key=None, rotate=False, force_ua=None, rotate_days=14):
    n = random.randint(min_actions, max_actions)
    imp = choose_impersonate(force=force_ua, rotate=rotate, node_key=node_key,
                             rotate_days=rotate_days)
    family = device_family(imp)
    plan, kw, (lat, lon) = build_plan(cfg, n, family)
    tzoff = tz_offset(cfg.get("tz", "UTC"))
    log(log_path, "===== round start country=%s impersonate=%s device=%s tz=%s node=%s "
        "kw=%s coord=%s,%s actions=%d ====="
        % (country, imp, family, cfg.get("tz", "UTC"), node_key or "-", kw, lat, lon, n))

    if dry_run:
        for a in plan:
            log(log_path, "  DRY %-6s %s" % (a["kind"], a["url"]))
        log(log_path, "===== round done (dry-run) =====")
        return {"ok": 0, "fail": 0, "plan": plan, "actions": len(plan),
                "status_429": 0, "impersonate": imp, "device": family,
                "tz": cfg.get("tz", "UTC"), "tz_offset": tzoff}

    session = _sess(imp, proxy)
    # 地理一致性请求头：语言 / 时区对齐目标国家，Chromium 另补 Sec-CH-UA
    base_headers = {
        "Accept-Language": cfg["accept_language"],
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,"
                  "image/webp,*/*;q=0.8",
        "Upgrade-Insecure-Requests": "1",
    }
    ch = sec_ch_ua(imp)
    if ch:
        base_headers.update(ch)
    ok = fail = status429 = 0
    last_url = None
    try:
        # 会话预热：先访问 Google 首页种下 cookie（consent/NID 等），
        # 让后续搜索/新闻更接近真实会话；失败不影响主流程
        if any("/google." in a["url"] or "google.com" in a["url"] for a in plan):
            try:
                rw = session.get("https://www.google.com/?%s" % cfg["lang"],
                                 headers=base_headers, timeout=timeout, allow_redirects=True)
                log(log_path, "warmup google home -> HTTP %s, cookies=%d"
                    % (rw.status_code, len(session.cookies)))
            except Exception as e:  # noqa
                log(log_path, "warmup skipped: %s" % str(e)[:80])
        for a in plan:
            headers = dict(base_headers)
            if last_url:
                headers["Referer"] = last_url
            done = False
            for attempt in range(1, 3):  # 最多2次(1次重试)，应对代理瞬时抖动
                try:
                    r = session.get(a["url"], headers=headers, timeout=timeout,
                                    allow_redirects=True)
                    note = ""
                    if attempt > 1:
                        note = " [retry]"
                    if r.status_code == 429:
                        status429 += 1
                        note += " [429被限流-该出口IP搜索被节流,非脚本错误]"
                    log(log_path, "hit %-6s %s -> HTTP %s (%s B)%s" %
                        (a["kind"], a["url"], r.status_code, len(r.content), note))
                    ok += 1
                    last_url = a["url"]
                    done = True
                    break
                except Exception as e:  # noqa
                    if attempt == 2:
                        log(log_path, "ERR %-6s %s -> %s" % (a["kind"], a["url"], str(e)[:120]))
                        fail += 1
                    else:
                        time.sleep(random.randint(2, 4))
            if a is not plan[-1]:
                time.sleep(random.randint(min_delay, max_delay))  # 人类点击间隔
    finally:
        try:
            session.close()
        except Exception:
            pass
    log(log_path, "===== round done ok=%d fail=%d 429=%d =====" % (ok, fail, status429))
    return {"ok": ok, "fail": fail, "plan": plan, "actions": len(plan),
            "status_429": status429, "impersonate": imp, "device": family,
            "tz": cfg.get("tz", "UTC"), "tz_offset": tzoff}


def check_ip(timeout=10, proxy=None):
    """打印当前出口 IP 及归属（多接口 best-effort，按顺序取第一个成功的）"""
    _need_cffi()
    session = _sess("chrome", proxy)
    eps = [
        ("ip-api", "http://ip-api.com/json/?fields=status,country,regionName,city,isp,query"),
        ("ip.sb", "https://api.ip.sb/geoip"),
        ("cf-trace", "https://www.cloudflare.com/cdn-cgi/trace"),
        ("ipinfo", "https://ipinfo.io/json"),
        ("ipify", "https://api.ipify.org?format=json"),
    ]
    got = False
    try:
        for name, url in eps:
            if got and name == "ipify":
                continue
            try:
                r = session.get(url, timeout=timeout)
                txt = r.text.strip()
                print("[%-9s] %s" % (name, txt[:300]))
                if r.status_code == 200 and '"status":"fail"' not in txt and '"status": "fail"' not in txt:
                    got = True
            except Exception as e:  # noqa
                print("[%-9s] ERR %s" % (name, e))
    finally:
        session.close()


def main():
    ap = argparse.ArgumentParser(description="多国家区域信号锚定（curl_cffi 版）")
    ap.add_argument("--country", "-c", default=os.environ.get("COUNTRY", "SG"),
                    help="目标国家: %s" % "/".join(COUNTRIES))
    ap.add_argument("--rounds", "-r", type=int, default=1, help="执行轮数，默认1")
    ap.add_argument("--min-actions", type=int, default=5)
    ap.add_argument("--max-actions", type=int, default=8)
    ap.add_argument("--min-delay", type=int, default=8, help="动作间隔最小秒，默认8")
    ap.add_argument("--max-delay", type=int, default=25, help="动作间隔最大秒，默认25")
    ap.add_argument("--log", default=os.environ.get("LOG", "/tmp/ip_geo_anchor.log"))
    ap.add_argument("--timeout", type=int, default=20)
    ap.add_argument("--proxy", default=os.environ.get("PROXY") or os.environ.get("ALL_PROXY"),
                    help="代理, 例: socks5h://1.2.3.4:1080 或 http://1.2.3.4:8080")
    ap.add_argument("--dry-run", action="store_true", help="只打印计划，不发请求")
    ap.add_argument("--check-ip", action="store_true", help="只检测出口 IP 归属")
    ap.add_argument("--ua", default=os.environ.get("IMPERSONATE"),
                    help="强制指定指纹目标(如 chrome131_android)；默认按出口IP锁定")
    ap.add_argument("--rotate-ua", action="store_true",
                    help="每轮随机换指纹(不推荐，真实用户指纹稳定)")
    ap.add_argument("--node-key", default=os.environ.get("NODE_KEY"),
                    help="锁定指纹用的节点键，缺省=自动探测出口IP，失败则用主机名")
    ap.add_argument("--rotate-days", type=int, default=int(os.environ.get("ROTATE_DAYS", "14")),
                    help="指纹轮换周期(天)，默认14天换一次像换设备；0=永久锁定")
    ap.add_argument("--state", default=os.environ.get("STATE_FILE",
                                                     "/tmp/ip_geo_anchor.state.json"),
                    help="状态文件(JSON)路径，供多节点巡检/面板展示")
    ap.add_argument("--status", action="store_true", help="读取并打印状态文件后退出")
    ap.add_argument("--status-json", action="store_true", help="以 JSON 原始格式打印状态文件")
    args = ap.parse_args()

    if args.status or args.status_json:
        return print_status(args.state, as_json=args.status_json)

    if args.check_ip:
        check_ip(args.timeout, args.proxy)
        return 0

    country = args.country.upper()
    if country not in COUNTRIES:
        sys.stderr.write("未知国家: %s (支持 %s)\n" %
                         (args.country, "/".join(COUNTRIES)))
        return 2
    cfg = COUNTRIES[country]

    if args.max_actions < args.min_actions:
        args.max_actions = args.min_actions

    # 计算稳定节点键：优先 --node-key > 出口IP > 主机名
    node_key = args.node_key
    geo = {}
    if not node_key:
        geo = get_geo_info(args.proxy, timeout=min(args.timeout, 10))
        node_key = geo.get("ip")
    else:
        # 已手动指定节点键，仍可探一次归属用于状态展示
        geo = get_geo_info(args.proxy, timeout=min(args.timeout, 8))
    if not node_key:
        import socket
        node_key = socket.gethostname()
    locked_imp = choose_impersonate(force=args.ua, rotate=args.rotate_ua,
                                    node_key=node_key, rotate_days=args.rotate_days)
    log(args.log, "node_key=%s -> 锁定指纹=%s (rotate_days=%d)"
        % (node_key, locked_imp, args.rotate_days))

    # 读取旧状态以累计统计
    prev = {}
    try:
        if args.state and os.path.exists(args.state):
            with open(args.state, "r", encoding="utf-8") as f:
                prev = json.load(f)
    except Exception:
        prev = {}

    def _base_state(res=None, done=False):
        st = {
            "updated_at": _dt.datetime.now().astimezone().isoformat(timespec="seconds"),
            "country": country,
            "country_code": cfg.get("cc", country),
            "node_key": node_key,
            "ip": geo.get("ip", ""),
            "geo_country": geo.get("country", ""),
            "geo_country_code": geo.get("country_code", ""),
            "geo_region": geo.get("region", ""),
            "geo_city": geo.get("city", ""),
            "isp": geo.get("isp", ""),
            "impersonate": locked_imp,
            "device_family": device_family(locked_imp),
            "rotate_days": args.rotate_days,
            "tz": cfg.get("tz", "UTC"),
            "tz_offset": tz_offset(cfg.get("tz", "UTC")),
            "proxy": args.proxy or "",
            "rounds_total": prev.get("rounds_total", 0),
            "ok_total": prev.get("ok_total", 0),
            "fail_total": prev.get("fail_total", 0),
            "last_round": prev.get("last_round", {}),
            "last_error": prev.get("last_error", ""),
        }
        # 归属国家与目标不一致则提示（对比目标国家 cfg cc）
        tgt_cc = str(cfg.get("cc", country)).upper()
        real_cc = str(geo.get("country_code", "")).upper()
        st["geo_mismatch"] = bool(real_cc and tgt_cc and real_cc != tgt_cc)
        return st

    write_state(args.state, **_base_state())  # 先写一次（运行前快照）

    total = {"ok": 0, "fail": 0}
    for i in range(args.rounds):
        log(args.log, ">>> round %d/%d" % (i + 1, args.rounds))
        res = run_round(cfg, country, args.log, args.min_actions, args.max_actions,
                        args.min_delay, args.max_delay, args.dry_run, args.timeout,
                        args.proxy, node_key=node_key, rotate=args.rotate_ua,
                        force_ua=args.ua, rotate_days=args.rotate_days)
        total["ok"] += res["ok"]
        total["fail"] += res["fail"]
        # 更新累计统计并落盘
        st = _base_state()
        st["rounds_total"] = prev.get("rounds_total", 0) + (i + 1)
        st["ok_total"] = prev.get("ok_total", 0) + total["ok"]
        st["fail_total"] = prev.get("fail_total", 0) + total["fail"]
        st["last_round"] = {
            "time": _dt.datetime.now().astimezone().isoformat(timespec="seconds"),
            "actions": res.get("actions"),
            "ok": res.get("ok"),
            "fail": res.get("fail"),
            "status_429": res.get("status_429", 0),
            "impersonate": res.get("impersonate"),
            "device": res.get("device"),
            "tz": res.get("tz"),
        }
        write_state(args.state, **st)
        if i < args.rounds - 1:
            gap = random.randint(60, 180)
            log(args.log, "round 间休眠 %d 秒" % gap)
            time.sleep(gap)

    log(args.log, "ALL DONE ok=%d fail=%d (state=%s)" % (total["ok"], total["fail"], args.state))
    return 0


if __name__ == "__main__":
    sys.exit(main())
