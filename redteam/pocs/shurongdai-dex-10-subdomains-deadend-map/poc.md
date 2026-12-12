# 10 个 APK dex 暴露子域探测定版（已证否路线）

## 前置条件
- APK v2.19.4 业务 dex 字符串池提取出 10 个子域：openapi / marketapi / checkapp / dymcheckapp / d1 / hunter / plugoutservice001 / stage-api / stage1 / victoria / bipublic（共 11 名义，实测 10 面排除法）
- 需经源站 103.41.0.227 `--resolve` 直连绕过创宇盾 WAF（WAF 入口 120.133.61.170 域名级 403）
- UA=Mozilla/5.0，curl -sk --noproxy '*'

## 探测命令模板
```
curl -sk --noproxy '*' --resolve <域名>:443:<源站IP> https://<域名>/ -A 'Mozilla/5.0'
```
每域测：根路径 + /api /v1 /api/v2 /h5/v1 /health /actuator，另测 WAF 入口对照。

## 判定结果（全部实测）
1. **唯一存活业务面** bipublic.shurongdai.cn（BrWeb）：
   - POST /public/dd/collection.gif + JSON 含 appId → 200 {"status":"ok"}（无鉴权无签名无频控，纯写入遥测）
   - 缺 appId（{"bogus":1}）→ 400 {"status":"error"}；GET → 405 Allow: POST, OPTIONS（Flask 型）
   - GET /go/dd/collection.gif → 401 + WWW-Authenticate: Basic realm="Authorization Required"；admin:admin/dd:dd 等 6 组弱凭据全 401
   - **纯写入型，无任何用户/放款数据读接口 → 无产出**
2. 其余 9 域：
   - openapi/marketapi/plugoutservice001/stage-api/stage1/checkapp/d1 @103.41.0.227 → 全部 4208B 默认「系统升级中」维护页，全 API 路径 404
   - hunter @103 → 根 403(BrWeb)；/health /collect /log → 502 上游死
   - victoria @103 → 根挂 12s 后 502；/api /v1 挂 47s（tarpit）；/health 快回 502
   - 103:8443 上全部 10 域 502 或挂起
3. DNS 揭示新基础设施 IP：
   - dymcheckapp/checkapp → 120.133.60.204（Tomcat，全路径 404 含 APK 内 /daily）
   - checkapp → 175.25.57.89（创宇盾 403）
   - stage-api → 120.133.61.169（nginx 默认页，全 API 路径维护 404）
   - d1/stage1 → 175.25.16.36 → 全路径创宇盾 403（大小写/双斜杠/尾分号变体均无效）
4. APK dex 中伴随这 10 域的完整 URL 仅 3 条（bipublic /go/dd、/public/dd/collection.gif、dymcheckapp /daily），全部实测。

## 常见失败原因
- 走 WAF 入口（120.133.61.170 / 175.25.16.36 / 175.25.57.89）会得创宇盾 m5 403，误判为"全死"——必须 --resolve 源站再测。
- victoria 是 tarpit，请求会挂 47s+，需要短超时 + 超时计数的 curl 才能区分"死"与"慢"。
- 维护页 4208B 是"默认占位"不是业务下线，别当成可利用面。

## 结论
市场获客相关域名（marketapi/d1/checkapp/victoria）均无免鉴权数据接口，**此路判定无产出**。bipublic 写入点详见条目 shurongdai-bipublic-dd-beacon-unauth-write。