# EngageLab WebPush masterSecret 有效性验证与受众清点

## 背景
EngageLab（极光 JPush 国际版）WebPush 的凭据对是 `webKey`（AppKey，24 位 hex）+ `webMasterSecret`（主密钥，24 位 hex）。
资金盘/灰产 AgentPC 代理台常把这对凭据明文内联进 SSR 的 `/agent/` HTML，匿名可读。
拿到后无需登录 EngageLab 控制台，直接走 REST API 即可验证并读取受众规模。

## 认证
```
Authorization: Basic base64(webKey + ":" + webMasterSecret)
```

## 数据中心（必须选对）
- sgp:   https://webpushapi-sgp.engagelab.com
- hk:    https://webpushapi-hk.engagelab.com
- defra: https://webpushapi-defra.engagelab.com
- usva:  https://webpushapi-usva.engagelab.com

错误码判读：
- 401 code 27001 → 本数据中心不存在该 AppKey
- 401 code 21004 → 本数据中心存在该 AppKey，但密钥错误（basic auth failed）
- 400 code 23009 → 认证通过，但来源 IP 不在应用推送 IP 白名单
- 400 code 21011 → 认证通过，目标（alias/tag/regid）不存在
- 400 code 21008 → AppKey 不是 24 位

## 验证 + 清点受众（只读，不投递）
```bash
K=WEBKEY; S=MASTERSECRET; DC=sgp
# 1) 全量目标校验：官方 validate 接口，不向用户发消息
curl -sk --noproxy '*' -X POST https://webpushapi-$DC.engagelab.com/v4/push/validate \
  -u "$K:$S" -H 'Content-Type: application/json' \
  -d '{"from":"push","to":"all","body":{"platform":"web","notification":{"alert":"probe","web":{"alert":"probe","title":"probe","url":"https://example.invalid"}}},"request_id":"probe"}'
# 有效: 200 {"sendno":"0","msg_id":"999","all_num":484989}

# 2) 错误密钥差分对照
curl -sk --noproxy '*' -X POST https://webpushapi-$DC.engagelab.com/v4/push/validate \
  -u "$K:000000000000000000000000" -H 'Content-Type: application/json' -d '{...}'
# 401 {"code":21004,"message":"basic auth failed"}

# 3) 定向阶段确认（不存在的 regid）
# /v4/push 同一 body，to 改 {"registration_id":["probe-nonreal"]} → 400 code 21011

# 4) 受众曲线（只读）
curl -sk --noproxy '*' -u "$K:$S" \
  'https://webpushapi-'$DC'.engagelab.com/v4/status/users?time_unit=DAY&start=2026-09-10&duration=60'
# items[].web = {new, online, active}

# 5) 标签/别名
curl -sk --noproxy '*' -u "$K:$S" https://webpushapi-$DC.engagelab.com/v4/tags/
```

## 利用边界
- `all_num` 是广播可达设备数；200 只证明“该请求会被接受”，真发请用 tag/alias 圈测试设备，不要 `to:"all"`。
- 官方不提供按 AppKey 枚举 registration_id 的接口，拿不到订阅者清单/PII。
- 有了白名单限制（23009）时，只读统计仍可用，可作为“凭据有效”的铁证。

## 实测样例（task#5）
- site658（daili.m9bet9.com）：validate to=all → 200，all_num=484989；60 天日活 5116–7145、新增 69906。
- site187（ag.gullycric.live）：validate → 400 23009（IP 白名单）；错误密钥 → 401 21004；60 天日活 5806–12402、新增 94412。