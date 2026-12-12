## 复现（只读）

```bash
# 1) 网关层：只有 org/catalog 前缀可达（prod 对其它首段 RST）
curl -sS -k --noproxy '*' --path-as-is -A "$ARTEX_UA" \
  https://api.supervielle.com.ar/supervielle/public-general/oauth2/token
# -> 404 96B {"httpCode":"404","httpMessage":"Not Found","moreInformation":"API not found for requested URI"}

# 2) 对照：真实存在的 API 基址（97B，另一句文案）
curl -sS -k --noproxy '*' \
  https://apitst.supervielle.com.ar/supervielletest/public-general/public/canales-individuos/mobile-individuos/v1.0/
# -> 404 97B {"moreInformation":"No resources match requested URI"}

# 3) 门户子域全 NXDOMAIN
for n in devportal developers developer apic portal apimanager api-portal apim; do
  curl -sS "https://dns.google/resolve?name=$n.supervielle.com.ar&type=A"; done
# -> Status=3 (NXDOMAIN)
```

## 附带结论
- apitst 的边缘 mTLS 豁免是前缀锚定 `^/supervielletest/public-general/`（中间含 public-general 的路径仍 403）。
- 点段迂回 `.../public-general/../devportal` 可过边缘，但落在 F5 ASM「Solicitud Rechazada」(prod 200/9819B, tst 200/14076B)。
- apidev 的 `^/supervielledev/public-general/` 全路径回 200/14079B 同一拦截页，属软 200 墙，禁止用状态码/长度判存在。