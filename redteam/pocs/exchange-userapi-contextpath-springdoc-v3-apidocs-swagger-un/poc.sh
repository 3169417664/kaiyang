# 交易所用户侧 API：context path 下的 springdoc 匿名暴露

## 结论
`/spot/api/v3/api-docs`（531 paths / 148 schemas）与 `/customer/api/v3/api-docs`（164 paths / 48 schemas）
匿名可读，`/spot/api/swagger-ui/index.html` 亦匿名可读；`api.*` 与 `web-api.*` 两台主机同源同内容。

## 枚举脚本
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
HOSTS="${HOSTS:-api.example.com web-api.example.com}"
PREFIXES="${PREFIXES:-/spot/api /customer/api /partners/api /futures/api /spot/open /futures/open}"

for H in $HOSTS; do
  for P in $PREFIXES; do
    out=$(echo "$H$P" | tr '/' '_').json
    printf '== %-42s ' "https://$H$P/v3/api-docs"
    curl -sk --noproxy '*' -A "$UA" -o "$out" \
      -w 'http=%{http_code} size=%{size_download} ct=%{content_type}\n' \
      "https://$H$P/v3/api-docs"
    python3 - "$out" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    print("   openapi=%s paths=%d schemas=%d servers=%s" % (
        d.get("openapi"),
        len(d.get("paths",{})),
        len(d.get("components",{}).get("schemas",{})),
        [s.get("url") for s in d.get("servers",[])]))
except Exception:
    print("   not-openapi:", open(sys.argv[1],'rb').read(90))
PY
    # 可交互文档页
    printf '   swagger-ui: '
    curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B %{content_type}\n' \
      "https://$H$P/swagger-ui/index.html"
    sleep 2
  done
done
```

## 判据三态（务必区分，防误报）
| 响应 | 含义 |
|---|---|
| 200 + `application/json` + body 以 `{"openapi":"3` 开头 | 真命中 |
| 200 + ~118B `{"code":"10001","msg":"An abnormal system, please contact the administrator."}` | 该业务前缀的应用 catch-all，**不是**文档 |
| 404 + nginx ~548B | 路径不存在 |

对照基线：`GET /<prefix>/zzrandom3824` → 200/118B（catch-all），`GET /zzrandom3824` → 404 nginx；
说明规范路由是真实独立端点，不是统一兜底。

## 活路由抽验（证明清单可用）
```bash
curl -sk --noproxy '*' "https://$H/spot/api/common/siteConfig"   # → {"code":"0","msg":"Succeed","data":{"basic":{"siteName":...}}}
curl -sk --noproxy '*' "https://$H/spot/api/common/testMsg"      # → code=0
curl -sk --noproxy '*' -X POST -H 'Content-Type: application/json' \
     -d '{}' "https://$H/spot/api/wasabi/callBack"                # → {"success":false,"code":-1,"msg":" param is empty"}
```

## 规范里值得立刻拿去做后续测试的路径（示例）
```
/wasabi/openCard            /wasabi/user/cardRecharge      /wasabi/callBack
/finance/do_withdraw_v2     /inner_transfer/do_withdraw
/kyc/Api/notify_url         /sumsub/webhook_info
/user/create_google_key     /agentV2/agent_data_export     /order/export
/rpc/common/user_info/list
```

## 敏感面核对（写报告前先看，避免夸大）
- `securitySchemes: null`、`example`/`default` 字段 0 个 → 文档本身不泄露凭据。
- 正文 URL 仅 servers 里的公网域名，无内网主机名/IP/默认口令。
- 价值在「完整接口清单 + DTO 参数模型 + 回调/内部链路命名」，可直接驱动 IDOR/越权/签名/回调伪造测试。

## 失败常见原因
1. 只打 `/v3/api-docs` → 落到 SPA/nginx 兜底，误判为不存在。**必须带 context path。**
2. 走系统代理/MITM → TLS EOF 或代理错误页，出现假 200 假 JSON。
3. 把 118B 的 `code:10001` catch-all 当成敏感泄露。
4. 只测主域不测同族主机：`api.*` 与 `web-api.*` 往往同源，两台都要记录。