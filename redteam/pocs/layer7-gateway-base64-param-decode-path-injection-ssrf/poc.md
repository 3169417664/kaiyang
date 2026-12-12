# Layer7 网关反代接口：base64 参数解码后未净化拼入内部 URL → 路径穿越 / 受限 SSRF

## 适用面
入口形如：

    GET /<App>/api/<业务模块>/<动作>?<param>=<base64>
    Host: <业务前置域名>

后端是 CA/Broadcom Layer7 API Gateway（响应 200，Content-Type 固定成业务类型如 application/pdf，
但正文其实是 `<soapenv:Fault>`）。服务端把 `<param>` 做 base64 解码后的**原始字节**直接拼进内部地址：

    https://<内部网关>:8443/<业务前缀>/<param解码结果>/<固定后缀>

不做 URL 编码 / 不做字符白名单 → 可注入 `../` 与任意路径段。

## 前置条件
- 匿名：零 Cookie / 零 Authorization / 零 token。
- 路径大小写敏感，`<App>` 段必须与真实大小写完全一致（错一位就是边缘 404）。
- 必须原生直连：`curl --noproxy '*'` 或 Python socket+ssl，且 `Host`/SNI 固定为目标前置域名。
  走 mitmproxy/系统代理会得到代理页或握手失败，造成假阴性。

## 判据（三态）
1. base64("../"×4) → 200，正文 SOAP Fault，`faultactor` 出现**内部主机名 + :8443 + 被归一化的路径**，
   `l7:policyResult status="Service Not Found..."`。内部地址形如 `https://<内部网关>:8443//<固定后缀>`
   （注意双斜杠：`..` 被路径归一化吃掉）。
2. base64("../../../../<任意内部前缀>") → `faultactor` 变为
   `https://<内部网关>:8443/<内部前缀>/<固定后缀>` ⇒ 外部可控的路径段确实被拼进内部请求。
3. 对照：合法值（base64("1")）→ 200，约 80B 的 `Internal Server Error` HTML，
   Content-Type 仍是 application/pdf；命中另一条内部路由策略时可能出现 200 + 0 字节空体
   （与报错体不同，说明路由分流受外部控制）。

## 复现步骤
    # 1) 构造穿越 base64（-n 关键，别带换行）
    echo -n '../../../../' | base64          # Li4vLi4vLi4vLi4v
    echo -n '../../../../<内部前缀>' | base64

    # 2) 打入口
    curl -sk --noproxy '*' --path-as-is \
      -H 'Host: <前置域名>' \
      'https://<前置域名>/<App>/api/<模块>/<动作>?<param>=Li4vLi4vLi4vLi4v' -D -

    # 3) 读 faultactor / l7:policyResult
    # 4) 换不同内部前缀重复，记录每次回显的内部主机/端口/策略名

## 影响与边界
- 可泄露：内部网关主机名与端口、内部服务路径前缀、Layer7 策略名（Service Not Found）、
  可探测内部路由是否存在（0 字节 / Fault / 80B 错误页三态）。
- 不能：改方法（固定 GET）、不能改固定后缀（如 /declaracao-quitacao/pdf 被硬编码）、
  通常读不到业务数据（映射到的内部路径多返回空体或 Policy Falsified）。
  因此按「信息泄露 + 受限 SSRF/路径注入」定级，不要当成任意 SSRF 或 RCE 报。

## 失败/假阳性常见原因
1. 用了代理或 mitmproxy → 假响应；必须 --noproxy '*' 且原生 TLS。
2. 忘记 `--path-as-is`，curl 自己把 `..` 归一化，打不到穿越效果。
3. `<App>` 大小写不对 → 边缘 404，误判接口不存在。
4. 把 200 当成功：本类成功的标志是「正文是 SOAP Fault 且 faultactor 里路径变了」。
5. base64 带了 `\n` 或没 URL 编码 → 解码失败，回显正常错误页。
6. 期待回显业务数据 → 本原语只能控制路径，控制不了 query/方法。