# 阴性情报：Kingfish /api/accounts 的 token 掩码不可用参数解除

## 结论

`refresh_token_masked`（恒 `M.C5************`，16 字符）是服务端**强制**脱敏，不是前端裁剪。所有已知参数变体一律返回同一 20,389B 掩码体：

| 变体 | 状态 | 响应体 |
|---|---|---|
| `/api/accounts` | 200 | 20,389B，40 条，全掩码 |
| `/api/accounts?include_tokens=1` | 200 | 20,389B / 21,321B（账号数增长时同形），全掩码 |
| `/api/accounts?include_tokens=true` | 200 | 20,389B，全掩码 |
| `/api/accounts?include_tokens=full` | 200 | 20,389B，全掩码 |
| `/api/accounts?full=1` | 200 | 20,389B，全掩码 |
| `/api/accounts?raw=1` | 200 | 20,389B，全掩码 |
| `/api/accounts?reveal=1` | 200 | 20,389B，全掩码 |
| `/api/health?full=1` | 200 | 43,403B，token 对象只有元数据 |

长度统计：全部响应递归扫字符串，≥40 字符的疑似 token 串为 **0 条**；最长仅 `authority` 61 字符。

## 真正的取数面（本条不覆盖，另找）

1. 服务端 token-store 文件（响应里 `refresh_token_source: "token-store"` 明示持久化在服务端）；
2. 该服务的容器 / Pod 文件系统（同 ingress 的 deploy-system 控制面 + 私有 registry 是现成入口）；
3. K8s Secret（同域族 `*-env` 命名）。

## 复现命令

```bash
T=https://otp.codex55.lol
for q in "" "?include_tokens=1" "?include_tokens=true" "?include_tokens=full" "?full=1" "?raw=1" "?reveal=1"; do
  printf '%-30s ' "accounts$q"
  curl -sS --noproxy '*' "$T/api/accounts$q" -o /tmp/a.json -w '%{http_code} %{size_download}B '
  python3 -c "
import json,re
d=json.load(open('/tmp/a.json'))
acc=d.get('accounts') or []
masks={a.get('refresh_token_masked') for a in acc}
longs=len(re.findall(r'\"[A-Za-z0-9._~+/-]{40,}\"', open('/tmp/a.json').read()))
print('accounts=%d masks=%s long_str=%d' % (len(acc), masks, longs))
"
  sleep 1
done
```

判据：任一响应出现长度 ≥400 的 `M.C5...` 串或 40+ 字符随机串 → 掩码可解；全为 `M.C5************` 且 long_str=0 → 本阴性成立。