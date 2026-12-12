# 复现/复核方法（阴性口径）

## 绕过内网校验的两种路径
- 直填 http://100.100.100.200/latest/meta-data/ 或 http://169.254.169.254/... → 400 {"detail":"验真接口地址不能使用本机、内网或保留地址"}
- 域名 A 记录指向内网（如 100-100-100-200.sslip.io）→ 400 {"detail":"验真接口地址解析到本机、内网或保留地址，已拒绝"}（解析后二次判 IP）
- 302 跳转 harness（任意外部主机 /x/<b64url(URL)> → 302 Location=URL）不被复查 → 请求确实到达连接阶段：
  - 4 个 metadata 目标：100.100.100.200/、100.100.100.200/.../ram/security-credentials/、169.254.169.254/、metadata.tencentyun.com/ → 33~34s 后 504（前两个 IP 类）或快速 400「连接失败或在返回途中断开」（十亿网 169.254.0.23）
  - 对照关闭端口 :1/ → 快速 400「连接失败或在返回途中断开」
  - 对照公网 example.com → 400「本次未获取到可用的模型列表」（=2xx 非模型类，证明跳转与出站正常）

## job 阶段 oracle（比文案更可靠）
POST /api/mzz/verification-jobs {"verification_mode":"quick","endpoint_url":...,"api_key":"sk-...","selected_model_codes":["gpt-4o"]}
→ 取 status_token；POST /api/mzz/verification-jobs/status {"job_ids":[<id>],"status_token":<tok>}
- 元数据目标：model_list_visibility=failed，文案「等太久没回应 / 接口未在本次等待时间内返回结果」
- 关闭端口对照：failed，文案「连接中途断了 / 这次连接失败或在返回途中断开」
- 两者都只回阶段与固定中文文案，不回显上游响应正文。

## 判定
元数据 IP 表现为 SYN 被丢弃（超时），非拒绝；出口 58.19.100.1 不在云元数据网段。想继续挖 SSRF 时应转向内网业务服务/回环，而不是云元数据。

## 侧线（未验证）
同出口 58.19.100.1 有 UA "Mozilla/5.0 (compatible; PriceFetcher/1.0)" 的独立抓取器会主动抓取提交的 endpoint_url（跟随 302、追加 /api/status、/、favicon），疑似第二条服务端抓取通道，校验/超时策略未测。