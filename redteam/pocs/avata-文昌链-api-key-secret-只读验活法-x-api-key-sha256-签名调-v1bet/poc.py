# AVATA（文昌链）API Key/Secret 只读验活

## 适用
从目标泄露出 AVATA 商户 `API_KEY` / `API_SECRET`（常见于 ThinkPHP Debug 环境变量页、前端 bundle、配置接口），
需要在不产生链上写操作的前提下判定「这对凭据是不是真能签名调用上游生产网关」。

## 前置条件
- 拿到 API_KEY、API_SECRET，以及商户自有链账户地址（常同页泄露为 `PHP_AVATA_ADMIN_COIN_ADDRESS`）
- 出网可达 `apis.avata.bianjie.ai`（生产）/ `stage.apis.avata.bianjie.ai`（测试）
- 全程只读：只打 `/v1beta1/accounts`，不做创建/转账/发行

## 签名规则
```
sig = sha256_hex( compact_json({...}) + timestamp_ms + api_secret )
compact_json = json.dumps(params, separators=(',', ':'), sort_keys=True, ensure_ascii=False)
params = {
  "path_url": "/v1beta1/accounts",     # 纯路径，不含域名与 query
  "query_account": "<链账户地址>",      # 每个 query 参数加 query_ 前缀
  "query_limit": "10",                 # 值一律字符串
}
headers = {
  "Content-Type": "application/json",
  "X-Api-Key": API_KEY,
  "X-Timestamp": timestamp_ms,
  "X-Signature": sig,
}
```

## 脚本（python3，仅标准库）
```python
#!/usr/bin/env python3
"""AVATA（文昌链）API Key/Secret 只读验活。确认真实凭据即止，勿调用写接口。"""
import hashlib, json, time, urllib.parse, urllib.request

API_KEY     = "<REDACTED>"          # 例：PHP_AVATA_API_KEY
API_SECRET  = "<REDACTED>"          # 例：PHP_AVATA_API_SECRET
BASE        = "https://apis.avata.bianjie.ai"   # 测试环境：https://stage.apis.avata.bianjie.ai
CHAIN_ACCT  = "iaa..."              # 例：PHP_AVATA_ADMIN_COIN_ADDRESS

def sign(params: dict, secret: str, ts: str) -> str:
    raw = json.dumps(params, separators=(",", ":"), sort_keys=True, ensure_ascii=False) + ts + secret
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()

def api_get(path: str, query: dict):
    ts = str(int(time.time() * 1000))
    params = {"path_url": path}
    for k, v in query.items():
        params["query_" + k] = str(v)
    req = urllib.request.Request(
        BASE + path + "?" + urllib.parse.urlencode(query),
        headers={
            "Content-Type": "application/json",
            "X-Api-Key": API_KEY,
            "X-Timestamp": ts,
            "X-Signature": sign(params, API_SECRET, ts),
        },
        method="GET",
    )
    with urllib.request.urlopen(req, timeout=15) as r:
        return r.status, r.read().decode("utf-8", "replace")

if __name__ == "__main__":
    print(api_get("/v1beta1/accounts", {"account": CHAIN_ACCT, "limit": "10"}))
```

## 判据
- **200 + data.accounts[] 非空** → 凭据真实可用（实锤）。核对返回的 `name` 是否与目标品牌/项目一致，避免撞到别家商户。
- 401 / 403 / `signature` 相关错误 → secret 错误或签名串拼错；先用**无 query** 的 `/v1beta1/accounts` 做基线对照，再逐步加参数。
- 连接层失败 → 检查出网/代理；生产与测试域名别混。

## 失败排查清单
1. 时间戳：必须是**毫秒**；与网关偏差过大直接签名失效。
2. `path_url`：只写 `/v1beta1/accounts`，不要带 query、不要带域名。
3. query 键：必须加 `query_` 前缀（`query_account`、`query_limit`），值转字符串。
4. JSON：紧凑（无空格）、键排序、UTF-8 不转义（`ensure_ascii=False`）。
5. 拼接：`json + timestamp + secret` 三段裸拼，中间无分隔符。
6. 头名：`X-Api-Key` / `X-Timestamp` / `X-Signature`（大小写不敏感，但别写成 `Authorization`）。

## 影响说明
能签名调用 `/v1beta1/accounts` 即意味着同一对凭据可签名该商户在 AVATA 的其它服务（链账户、资产类别、MT 资产等）。
评估时只做只读验证；写接口（创建链账户、转账、发行/销毁 MT）会产生真实链上资产变动，需在授权范围内且另行确认。