# bitbaby /operations/api 与 /funding/api：独立上游零凭证 springdoc OpenAPI 暴露

## 结论
同一对主机（`web-api.bitbaby.com`、`api.bitbaby.com`）上，除 `/spot/api`、`/customer/api` 外，
还存在两个**独立 upstream** 的 springdoc 文档，均零凭证可读：

| 路径 | 状态 | 大小 | openapi | paths | schemas |
|---|---|---|---|---|---|
| `/operations/api/v3/api-docs` | 200 | 39,734B | 3.1.0 | 94 | 40 |
| `/funding/api/v3/api-docs` | 200 | 26,882B | 3.1.0 | 27 | 50 |

- `/operations/api/swagger-ui/index.html` → 200（≈892B，可交互 UI，规范可被在线浏览/调用）。
- `/funding/api` 的 `servers.url = http://172.23.137.81` → **泄露内部服务地址**。
- 两台主机内容一致（funding md5 `56ab4bf577cf…`），仅 servers 不同。
- 上述三个 context path 是**并列的不同暴露面**，只测其中一个会漏。

## 前置条件
- 目标 443 可达（Cloudflare → 阿里云 WAF → nginx → Spring Boot）。
- 零账号、零 Cookie、零 token、零 Authorization。
- 执行机有 mitm/系统代理时**必须** `curl --noproxy '*'`；证书异常补 `-k`；串行 ≥2s。

## 枚举脚本（含三态判据）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
HOSTS="${HOSTS:-web-api.bitbaby.com api.bitbaby.com}"
PREFIXES="${PREFIXES:-/operations/api /funding/api}"

for H in $HOSTS; do
  for P in $PREFIXES; do
    out=$(echo "$H$P" | tr '/' '_').json
    printf '== %-55s ' "https://$H$P/v3/api-docs"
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
    print("   not-openapi:", open(sys.argv[1],'rb').read(120))
PY
    sleep 2
  done
done

# 可交互文档页
curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B\n' \
  "https://web-api.bitbaby.com/operations/api/swagger-ui/index.html"
```

## 判据（三态，必须区分，防误报）
| 响应 | 含义 |
|---|---|
| 200 + `application/json` + body 以 `{"openapi":"3.1.0"` 开头 | 真命中，继续统计 paths/schemas |
| 200 + ~118B `{"code":"10001","msg":"An abnormal system, please contact the administrator."}` | 该前缀的应用 catch-all，**不是**文档 |
| 404 + nginx ~706B | 该路径不存在（也可能被边缘 deny） |

必须跑的基线对照（证明不是兜底）：
```bash
# 少一层 context path → 404 nginx
curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}\n' \
  https://web-api.bitbaby.com/operations/v3/api-docs          # 404 / 706B

# 随机动作 → 应用 catch-all（短 JSON，说明业务前缀是活的）
curl -sk --noproxy '*' -A "$UA" -X POST -o - \
  https://web-api.bitbaby.com/operations/api/cms/zzrandq7    # 200 / 118B {"code":"10001",...}

# funding 随机路径 → Spring 默认 404 JSON（含 path 字段）
curl -sk --noproxy '*' -A "$UA" -X POST -o - \
  https://api.bitbaby.com/funding/api/zzrand5712
# → {"timestamp":...,"status":404,"error":"Not Found","path":"/funding/api/zzrand5712"}
```

## 规范里暴露的关键面（可直接当后续测试图纸）
`/operations/api`（94 路径，内部运营面）：
```
cms-act                         4 条读端点（文章读写模型）
app-language-file-act           save / download（语言包分发源，写端点）
public-act                      upload_img / upload_qrcode / upload_language_pack
user-message-act                全部动作（用户消息）
question-act                    工单
SrvVersion* 等 schema
```

`/funding/api`（27 路径，资金/卡类，servers.url=http://172.23.137.81）：
```
/wasabi/openCard                /wasabi/user/cardRecharge
/wasabi/user/cardDetail         /wasabi/user/deleteCard
/wasabi/user/freezeThaw         /wasabi/user/cardList
对账 / 授权交易 / 回调类端点
/otc/alchemyPay/order/placeOrder  /otc/alchemyPay 回调
```

## 价值与边界
- 价值在「完整接口清单 + DTO 参数模型 + 内部链路命名 + 内网主机地址」，
  可精确驱动：卡类 IDOR、越权开卡/充值、OTC 回调伪造、语言包/上传写面验证。
- 规范本身 `securitySchemes` 若为空，**不等于**接口无鉴权；也不要据文档直接对真实资金写接口发请求。
  先用只读端点、非法参数、不存在 id 做无副作用证明。

## 失败/误判常见原因
1. 只打 `/v3/api-docs`（根路径）→ 落到 nginx/SPA 兜底，误判不存在。**必须带 context path**。
2. 把 `/operations/api` 的 118B `code:10001` catch-all 当成泄露。
3. 走系统代理/MITM → TLS EOF 或代理页，造出假 200/假 JSON。
4. 只测一个 context path（如只测 /spot/api）就收工 —— 本目标是多 upstream 并列暴露。
5. 只看 web-api 不看 api（或反之）：两台同源，记录时写清 servers.url 差异。

## 与同族条目的分工
- 本条目：`/operations/api`（运营面）+ `/funding/api`（wasabi/OTC 资金面）。
- `/spot/api` 531 路径与 `/customer/api` 164 路径属另一条 KB（用户侧 API context path 暴露），
  标题/统计不同，勿混记。