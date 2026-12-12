## 判据

同一台反代上，未注册 Host 在不同监听端口可能走不同的 server block：
- 本案 80 端口：`HTTP/1.1 418` + `Content-Length: 0`（空体）
- 本案 443 端口：`HTTP/1.1 403 Forbidden` + 520B nginx 默认页 + **无 Server 头**

**必须先做阴性校准，且每个端口各做一次。** 用随机超长 Host 打两次：一次在目标域族、一次在另一个已知域族，比较 sha256。

## 决定性对照（关键）

```
# 443 上两个不同域族的随机 Host
zzz-2587021631.ouchyi.support:443 → 403 / 520B / sha=8b73b6ccd7091d6d…
zzz-117237ctl.ouyigw.kim:443      → 403 / 520B / sha=8b73b6ccd7091d6d…  ← 完全一致
```

同一 sha ⇒ 该 403 是**全局共享 catch-all**，与域族无关，零成员判定能力。
若两个随机 Host 的响应不相等，才说明 403 具备 vhost 区分度，可以拿来当 oracle。

## 陷阱

- 「403 比 404 有价值」的通则在这里**失效**：catch-all 的 403 等价于 404。
- 80 端口的阴性（418）**不能**外推到 443，反之亦然。
- 80 端口若只是统一跳转层（本案两个阳性 vhost 的 301 响应体逐字节同 sha、仅 Location 域名不同），则 80 端口枚举只能判「存在/不存在」，**不可能**枚举出页面、框架、登录页——想找后台面板必须打 443。

## 命令模板

```bash
IP=<in-scope-ip>
UA="$ARTEX_UA"
# 阴性校准（每端口一次，两个域族各一条）
curl -s --noproxy '*' -o /dev/null -D - -w '%{http_code}\n' \
  --resolve "zzz-$RANDOM$RANDOM.<root>:443:$IP" --max-time 20 -A "$UA" "https://zzz.<root>/"
# 枚举（只读 GET /，串行 ≥3s，不跟随 3xx）
curl -sk --noproxy '*' -o "$body" -D "$hdr" -w '%{http_code}' \
  --resolve "<name>.<root>:443:$IP" --max-time 20 --http1.1 -A "$UA" "https://<name>.<root>/"
# 判据：sha 等于 catch-all sha 即不在册
```

## 复用记录

- 2026-11-12 / task 227 / 47.242.161.22：33 名(80) + 24 名(443) 运维/支付/后台候选全阴性，ouvhyi.support 族仅 www/web3 两个在册 vhost。