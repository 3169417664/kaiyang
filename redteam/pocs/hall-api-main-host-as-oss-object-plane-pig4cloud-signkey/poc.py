#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
主站前端机自身以「OSS 对象命名空间」直返 /hall/api/** 静态配置
—— 零凭据探针 + ETag==md5 判据 + pig4cloud 默认密钥解密
=====================================================================

适用面
------
同族白标博彩站群（cocos Vite 前端 + /hall/api Go 微服务）。站点把动态接口的
响应体固化成静态对象、以 `<接口路径>/default.json` 为键挂在 OSS/CDN 加速面上。
前端 `oss:{enable:true}` 旁路 + 999 天缓存 = 动态接口的响应被永久公开。

两种入口形态（都要试，别只试一种）
----------------------------------
A. 独立桶域名：https://<random>-<siteCode>-ppp.oss-accelerate.aliyuncs.com
   -> Server: AliyunOSS（判据见 KB#795）
B. 主站前端机自身：https://<IP>:<port>/            <-- 本条
   同一个 IP:端口既是 SPA 静态站，又是 OSS 对象面；响应头仍带 x-oss-* 族，
   但 Server 可能是 CDN 厂商名（本条实测 Acceleratecdnk），**不是** AliyunOSS。
   别因为 Server 头不对就判否 —— 用 ETag==md5 判身份。

前置条件
--------
1) 零账号、零 Cookie、零 token、零签名 query —— 纯匿名 GET
2) python3 + pycryptodome
3) 网络出口：目标可能只对特定出口开放（本条直连超时，须经平台 http_proxy
   CONNECT）；requests 在该环境 verify=False 不生效（SSL CERTIFICATE_VERIFY_FAILED），
   改用 curl -sk 或显式关掉 trust_env
4) siteCode：可直接从 X-Site-Id 响应头读到（本条 2335 -> 业务 siteCode 1233）

判据（三档分离，缺一不可）
--------------------------
A. 命中档：HTTP 200
   + x-oss-object-type: Normal
   + x-oss-request-id 在场
   + Content-Type: application/json
   + ETag == md5(body)                 <-- 最强判据，排除 WAF 伪造 200 / SPA 回退
B. 阴性对照：同命名空间随机键 -> 404 / 400~420B / text/html
   + x-oss-meta-version（本条 v7.6.53）
   + 正文是 OSS error-page 壳：window.cdn_var_client_ip / cdn_var_node_ip
     + /.well-assets/error-page?status=404&page_key=...
   => 说明是**对象级差异化**，不是桶级通配放行
C. 桶列举（本条已证否）
   GET /?list-type=2&prefix=...  -> 200 + text/html + SPA 首页
   查询串被忽略，grep ListBucketResult / AccessDenied 各 0 命中
   => 泄露面只能靠精确对象键，别在列举上浪费时间

失败常见原因
------------
| 现象                           | 原因 / 处理                                                |
|--------------------------------|------------------------------------------------------------|
| 连接超时                       | 目标只对特定出口开放；走平台代理出口                        |
| SSL CERTIFICATE_VERIFY_FAILED  | requests verify=False 被环境变量覆盖 -> curl -sk / trust_env=False |
| Server 不是 AliyunOSS 就放弃   | 错。本形态 Server 是 CDN 厂商名，用 ETag==md5 判身份        |
| 404 / 400+B / text/html        | 键错或该接口未入桶；换精确键，别加尾斜杠、别改大小写        |
| 解密出乱码                     | key 错。静态件用 pig4cloud 默认 key b"thanks,pig4cloud"    |
|                                | （AES-128-ECB）；站点自签 sign key 是 AES-CBC，解不开       |
| 长度非 16 倍数                 | body 带引号/换行/URL-safe 字符：先 strip，再 -_ 换成 +/     |
| payListV5 的 list 为空         | 正常，匿名态 V5 渠道列表为空，真值从 V4 取                 |
| 期望 ?prefix= 列举             | 本形态不支持（已证否），只会返回 SPA 首页                   |
"""
import sys
import json
import base64
import hashlib

import requests
from Crypto.Cipher import AES

KEY = b"thanks,pig4cloud"   # pig4cloud 脚手架默认密钥（前端 window.cryptoDecrypt 同一把）
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36")

# 11 个精确对象键（本族实测全命中；键形态 = <接口路径>/default.json）
KEYS = [
    ("/hall/api/finance/payTypeV4/default.json",
     "sign_key + payKind.list（9 条真实充值渠道 payplatformid/charge_rate）"),
    ("/hall/api/finance/payListV4/default.json",
     "sign_key + 支付大类 + cardIDTypeMap"),
    ("/hall/api/finance/payListV5/default.json",
     "signKey（匿名态 list 为空，真值取 V4）"),
    ("/hall/api/finance/payCategoryChannelList/default.json",
     "signKey + onlineOrderEffectiveTime / realInfoRule"),
    ("/hall/api/finance/maxChargeRate/default.json",
     "费率拓扑"),
    ("/hall/api/backstage/system/status/currency/CNY/language/zh.json",
     "最大件 ~36KB：deviceIdSecurityVerify 七项 + clubSecurityVerify + financeSetting 41 键"),
    ("/hall/api/agent/promote/config/index/language/zh.json",
     "代理配置索引"),
    ("/hall/api/agent/promote/config/sensitiveData/currency/CNY/language/zh.json",
     "敏感数据展示开关（7 组 ~100 项）"),
    ("/hall/api/agent/promote/config/publicConfig/currency/CNY/language/zh.json",
     "公开配置"),
    ("/hall/api/agent/promote/config/agentMode/currency/CNY/language/zh.json",
     "代理模式"),
    ("/hall/api/agent/promote/config/defaultAgentMode/currency/CNY/language/zh.json",
     "默认代理模式"),
]

# 阴性对照：同族但**不在桶内**的键（必须 404 / OSS error-page 壳）
NEG_KEYS = [
    "/hall/api/finance/setting/default.json",
    "/hall/api/finance/certify/getUserWithdrawAccountRules/default.json",
    "/hall/api/finance/certify/withdrawSettingV3/default.json",
    "/hall/api/finance/pay/payTypeV4/default.json",
    "/hall/api/backstage/system/status/currency/USDT/language/zh.json",
    "/cocos/qaRndOssX9.json",
]

# 桶列举路径（本条已证否：只会返回 SPA 首页）
ENUM_PATHS = ["/?list-type=2&prefix=hall/api/finance/", "/?prefix=cocos/"]


def dec(raw: bytes) -> bytes:
    """base64 文本 -> AES-128-ECB/PKCS7；兼容已落盘的裸密文 .bin"""
    ct = raw.strip()
    b = ct.replace(b"-", b"+").replace(b"_", b"/")
    b += b"=" * (-len(b) % 4)
    try:
        d = base64.b64decode(b, validate=False)
        if d and len(d) % 16 == 0 and d != ct:
            ct = d
    except Exception:
        pass
    if not ct or len(ct) % 16:
        raise ValueError("密文长度 %d 非 16 倍数，可能不是 AES 密文" % len(ct))
    pt = AES.new(KEY, AES.MODE_ECB).decrypt(ct)
    p = pt[-1]
    if 1 <= p <= 16 and pt[-p:] == bytes([p]) * p:
        pt = pt[:-p]
    return pt


def etag_is_md5(r) -> bool:
    etag = (r.headers.get("ETag") or "").strip().strip('"').lower()
    return bool(etag) and etag == hashlib.md5(r.content).hexdigest()


def is_hit(r) -> bool:
    return (r.status_code == 200
            and (r.headers.get("x-oss-object-type") or "").lower() == "normal"
            and r.headers.get("x-oss-request-id")
            and "application/json" in (r.headers.get("Content-Type") or "")
            and etag_is_md5(r))


def show(r, path, why):
    print("\n=== %s  [%s %dB]  (%s)" % (path, r.status_code, len(r.content), why))
    print("    Server=%s | obj=%s | ver=%s | ctype=%s | etag==md5=%s | x-site-id=%s" % (
        r.headers.get("Server"), r.headers.get("x-oss-object-type"),
        r.headers.get("x-oss-meta-version"), r.headers.get("Content-Type"),
        etag_is_md5(r), r.headers.get("X-Site-Id")))


def dump_key_fields(j: dict, path: str) -> None:
    d = j.get("data") if isinstance(j.get("data"), dict) else {}
    sk = d.get("sign_key") or d.get("signKey") or j.get("signKey")
    if sk:
        # 不落原值（凭据脱敏）：只打长度 + 不可逆指纹，指纹可跨对象/跨站点比对是否同值
        fp = hashlib.sha256(sk.encode()).hexdigest()[:10]
        print("    sign_key(len=%d sha256[:10]=%s)" % (len(sk), fp))
    if isinstance(d.get("payKind"), dict) and isinstance(d["payKind"].get("list"), list):
        print("    payKind.payTypeCnt=%s" % d["payKind"].get("payTypeCnt"))
        for i, c in enumerate(d["payKind"]["list"], 1):
            print("      %2d %-12s payplatformid=%-8s charge_rate=%s weight=%s" % (
                i, c.get("payname"), c.get("payplatformid"),
                c.get("charge_rate"), c.get("weight")))
    if isinstance(d.get("deviceIdSecurityVerify"), dict):
        print("    deviceIdSecurityVerify=%s" % json.dumps(
            d["deviceIdSecurityVerify"], ensure_ascii=False))
    if isinstance(d.get("clubSecurityVerify"), dict):
        print("    clubSecurityVerify=%s" % json.dumps(
            d["clubSecurityVerify"], ensure_ascii=False))
    if isinstance(d.get("financeSetting"), dict):
        fs = d["financeSetting"]
        print("    financeSetting keys=%d  频次项=%s" % (
            len(fs), {k: v for k, v in fs.items() if k.startswith("queryDayLimit")}))
    if isinstance(d.get("agent_levels"), list):
        print("    agent_levels=%d 级  LV1=%s  LV%d=%s" % (
            len(d["agent_levels"]),
            d["agent_levels"][0] if d["agent_levels"] else None,
            len(d["agent_levels"]),
            d["agent_levels"][-1] if d["agent_levels"] else None))
    if path.endswith("config_data.json"):
        for k in ("api_domain", "oss_domain", "web_bucket_url", "pay_domain",
                  "pay_domain_switch_status", "siteCode"):
            if k in j:
                v = j[k]
                print("    %-24s %s" % (k + ":", ("len=%d" % len(v)) if isinstance(v, list) else v))


def main(base: str) -> None:
    s = requests.Session()
    s.trust_env = False      # 关键：绕开环境里把 200 变成 403/502 的 http(s)_proxy
    s.verify = False         # 目标多为自签/证书链不全
    headers = {"User-Agent": UA, "Referer": base + "/", "Origin": base}

    # ---- 步骤 0：双基线（先把「对象真实存在」和「不存在长什么样」分开）----
    print("---------- 双基线 ----------")
    for p, tag in (("/cocos/config_data.json", "阳性基线"),
                   ("/cocos/qaRndOssX9.json", "阴性基线")):
        r = s.get(base + p, headers=headers, timeout=20)
        print("[%s] GET %s -> %s %dB ctype=%s etag==md5=%s" % (
            tag, p, r.status_code, len(r.content),
            r.headers.get("Content-Type"), etag_is_md5(r)))
        if r.status_code != 200:
            print("     正文头 120B: %r" % r.content[:120])

    # ---- 步骤 1：精确键矩阵 ----
    print("\n---------- 精确键矩阵 ----------")
    hits = 0
    for p, why in KEYS:
        r = s.get(base + p, headers=headers, timeout=20)
        show(r, p, why)
        if not is_hit(r):
            print("    ! 未满足全部判据（200 + obj:Normal + x-oss-request-id + ctype:json + ETag==md5）")
            continue
        hits += 1
        try:
            dump_key_fields(json.loads(dec(r.content)), p)
        except Exception as e:
            print("    ! 解密/解析失败: %s" % e)
    print("\n命中 %d/%d" % (hits, len(KEYS)))

    # ---- 步骤 2：阴性对照（证明对象级差异化，不是桶级通配）----
    print("\n---------- 阴性对照 ----------")
    for p in NEG_KEYS:
        r = s.get(base + p, headers=headers, timeout=20)
        print("[neg] %-70s -> %s %dB ctype=%s" % (
            p, r.status_code, len(r.content), r.headers.get("Content-Type")))
    print("      判据：应 404 / 400~420B / text/html / x-oss-meta-version 在场 / ETag!=md5")

    # ---- 步骤 3：桶列举（本条已证否，验证它当初为什么不行）----
    print("\n---------- 桶列举（预期失败）----------")
    for p in ENUM_PATHS:
        r = s.get(base + p, headers=headers, timeout=20)
        body = r.content
        print("[enum] %-46s -> %s %dB ctype=%s ListBucketResult=%d AccessDenied=%d" % (
            p, r.status_code, len(body), r.headers.get("Content-Type"),
            body.count(b"ListBucketResult"), body.count(b"AccessDenied")))
    print("      判据：200/184557B/text/html + SPA 首页 = 查询串被忽略，列举不可用")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        print("用法: python3 hall_api_oss_static_namespace_probe.py https://<IP>:<port>")
        sys.exit(1)
    requests.packages.urllib3.disable_warnings()
    main(sys.argv[1].rstrip("/"))