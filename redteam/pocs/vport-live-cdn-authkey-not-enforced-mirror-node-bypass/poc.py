#!/usr/bin/env python3
# VSport 匿名接口 -> 直接生成可播放的 m3u8 播放列表（不携带 auth_key，不鉴权）
# 用法: 改 API 为可达入口（镜像或主站）后 python3 rip_playlist.py
# 产出 playlist_noauth.json: [{"fbId":..., "m3u8_noauth":"https://<CDN>/sport/xxx.m3u8"}, ...]
import json, urllib.request, re, sys

API = "http://<MIRROR_HOST>/api/live/video/videoList"   # 原入口 https://<W9_HOST>/api/live/video/videoList
req = urllib.request.Request(API, headers={"User-Agent": "Mozilla/5.0"})
data = json.load(urllib.request.urlopen(req, timeout=20))["data"]   # 本案 100 条

out = []
for x in data:
    u = x.get("liveM3u8")
    if not u:
        continue
    # https://<cdn>/sport/202_5764027_1.m3u8?auth_key=<expire>-0-0-<md5>  -> 剥掉 ?auth_key=
    host, path = re.match(r"https://([^/]+)(/.*)\?auth_key=", u).groups()
    out.append((x["fbId"], f"https://{host}{path}"))

print(f"# {len(out)} streams, no auth_key", file=sys.stderr)
json.dump([{"fbId": a, "m3u8_noauth": b} for a, b in out],
          open("playlist_noauth.json", "w"), indent=1)
for a, b in out:
    print(a, b)

# --- 实战回显摘录（2026-11-03，镜像直连，无代理） ---
# videoList: 200 / 33,336B / code=200 / data=100 / 唯一 fbId 100（201_×48, 202_×52）
# 示例源: {"fbId":5857830,"liveM3u8":"https://ub.esportlive.vip/sport/202_5764027_1.m3u8?auth_key=<REDACTED>"}
# 去 key m3u8: 200 / 402B / application/x-mpegurl / Server: Bytedance NSS / Access-Control-Allow-Origin: *
#   #EXTM3U
#   #EXTINF:5.000,
#   202_5764027_1-ss-3143523804-1793711225-20261103T133315.ts?volcDst=MTAuMTMuOC4xMg
# 首分片: 200 / 1,416,768B / video/MP2T / file=MPEG transport stream data (md5 3a0fbf585806184523f2064a8a7f47e7)
# 量化: 14 路 × 3 轮 -> m3u8 no-key 41/42(97.6%), TS 42/42=200, 合计 70,450,180B
#       100 路单遍全链 -> 15/100 命中, 25,041,224B（如 fbId 5857840 1,838,076B / 5332040 1,943,920B）
# 阴性对照: /api/live/video/detail?fbId=5857830 无 token -> 200/39B {"msg":"令牌不能为空","code":401}
# 同批: /api/live/sensitive/word/list -> 200/498,231B, data 15,261 条
# 登录/注册: {"code":500,"msg":"图形验证码二次校验失败"}（极验，未取得会话）

# --- 本轮实测命中且可直接播放的免 key 源（采样自 noauth_ok.json，均为公开匿名地址） ---
# 5857840 https://ub.esportlive.vip/sport/202_5701398_1.m3u8  1,838,076B
# 5857833 https://ub.esportlive.vip/sport/202_5839242_1.m3u8    748,052B
# 5857830 https://ub.esportlive.vip/sport/202_5764027_1.m3u8  1,280,468B
# 5857795 https://ub.esportlive.vip/sport/202_5627071_1.m3u8    967,824B
# 5332040 https://ub.esportlive.vip/sport/202_5710483_1.m3u8  1,943,920B
# 5332035 https://ub.esportlive.vip/sport/202_5703031_1.m3u8  1,805,740B
# 5668682 https://ub.esportlive.vip/sport/201_5883216_1.m3u8  2,086,988B
# 5668674 https://ub.esportlive.vip/sport/201_5883210_1.m3u8  2,163,316B
# 5907679 https://ub.esportlive.vip/sport/201_5948385_1.m3u8    608,556B