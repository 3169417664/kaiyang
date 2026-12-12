## 结论（negative，可直接跳过）
gw275.wujiatai.net.cn 的 Actuator 暴露仅为「只读指标信息泄露」，不存在可利用升级面：
1) 敏感端点全关：env / configprops / beans / mappings / loggers / threaddump / heapdump / gateway/routes / gateway/globalfilters / gateway/routefilters / refresh / shutdown / auditevents / scheduledtasks / caches / prometheus / httptrace / sessions / startup / logfile / jolokia / quartz —— 22 条全部 HTTP 200 但 body 为明文 `{"code":404,"msg":"404 NOT_FOUND \"No static resource actuator/<x>.\""}`（被静态资源处理器吞掉）。仅 health(49B)/health/liveness/health/readiness/info({})/metrics(50 条指标名) 真实开启。
2) 无写面/无执行面：无 heapdump 下载、无 jvm 调试、无文件读写、无命令执行；/actuator/metrics 各指标仅 tag+计数，`http.client.requests` 结构性不带 uri 维度（`?tag=uri:/rns-manage/**` → 404 空体），拿不到任何具体业务 handler 路径。
3) XFF 伪造不成立：隐藏 IP 回显端点 `/9ded6a5c806611eeadf5424903615b2a/foxvplpjyxhimjsrwgjmumyldjdzhpvo` 基线回 `{"body":"83.141.71.57"}`；注入 `X-Forwarded-For`、`X-Real-IP`、`Forwarded` 三组均逐字节同形不变 ⇒ 前置层清洗重建代理头（与 gw.gwpg.cc 生产实例相反，与 wsgw.gwpg.cc 同类）。
4) bootstrap 换票不可消费：`GET /meta/ver?installationPublicKeyThumbprint=TYaCB28jfY00JRJKxqruHl2b2U1aRs7F9WMiyZikyOA&partnerUserId=<rand>` → 200/192B；`AES-128-ECB(key=64xiq4pD8WQPKlG0)` 解出 `{"bootstrap_token":"bt_...","expires_at":"...","expires_in":300}`。但该真实 bt_ 投 `/rns-client/member/memberInfo` 仍 code5004、投 `/rns-manage/login` 仍 404/0B，与无 token 基线完全同形 ⇒ 不是可消费身份。

## 复现命令（判负用）
```bash
GW=https://gw275.wujiatai.net.cn
curl -sS --noproxy '*' $GW/actuator/metrics/http.client.requests          # 200，routeUri=lb://rns-*
for p in env configprops beans mappings loggers threaddump heapdump gateway/routes prometheus; do
  curl -sS --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" $GW/actuator/$p; done
curl -sS --noproxy '*' -H 'X-Forwarded-For: 1.2.3.4' $GW/9ded6a5c806611eeadf5424903615b2a/foxvplpjyxhimjsrwgjmumyldjdzhpvo
```

## 复用提醒
同族 rns-gateway 各实例差异极大，别把 gw.gwpg.cc 的结论照搬到边缘实例：XFF 信任只在生产 gw.gwpg.cc 成立；bt_ 换票在所有实例都能签发，但消费端是否认它需单独实测。