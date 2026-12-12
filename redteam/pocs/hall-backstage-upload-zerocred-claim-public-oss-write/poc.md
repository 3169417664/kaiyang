# 同族博彩站群 /hall/api/backstage/upload 零凭据上传 → 站点自有阿里云 OSS（claim 分支）

## 适用条件
- 目标为同族博彩站群主站及其 api_domain（本站 siteCode=1565）。api_domain / bucket 从主站 `/cocos/config_data.json` 解密后取 `api_domain[0]` 与 `web_bucket_url[0]`。
- 无需账号：**token 头可完全删除**（认证 fail-open）；带 guest token 或不带结果相同。
- 必须带完整设备头族：`siteCode` / `domain` / `x-data-mode` / `platformtype` 等（缺项会退化）。
- 必须带 `Upload-Business-Id`（白名单枚举；`claim` 可用）。
- 上传内容必须是合法图片（服务端做**真实图片解析**，非图片→416）。

## 复现请求
```
POST /hall/api/backstage/upload HTTP/1.1
Host: <api_domain>
Upload-Business-Id: claim
Image-Validation-Mode: loose
Content-Type: multipart/form-data; boundary=----X

------X
Content-Disposition: form-data; name="uploadfile"; filename="probe.png"
Content-Type: image/png

<70 字节 1x1 合法 PNG 原始字节 + 换行 + 唯一标记串>
------X--
```

## 成功判据
```
HTTP/1.1 200
X-Env-Go-Biz-Backstage: 0
{"code":1,"msg":"返回成功","time":...,"data":{"url":"https://<bucket>-<siteCode>-ppp.oss-accelerate.aliyuncs.com/claim/upload/<useridx>_<ts>.png"}}
```
- 回读该 URL：`GET <url>` → 200 / `Content-Type: image/png`，证明对象真实落盘于**站点自有 OSS bucket** 且公网匿名可读。URL 中 `<useridx>` 即当前 guest 试玩账号 id。

## 档位对照（排除网关统一伪造 200）
| 请求 | 响应 | 判读 |
|---|---|---|
| body 空 / 明文 JSON / 好密文 `{}` | 200 / 70B `{"errorCode":4112402,"code":402,"msg":"操作失败，请联系客服"}` | handler 不消费 JSON body；402=缺 multipart 文件 |
| 同命名空间其它 action（userList/info/随机名） | 404 / 9B `Not Found` | 模块未挂载；upload 是该命名空间唯一真实挂载 action |
| 无扩展名 + 纯文本内容 | 200 `{"errorCode":4112416,"code":416,"msg":"您上传的文件格式或者文件大小不符合"}` | 416 由内容 sniff 驱动 |
| filename=xxx.php / 双扩展名 | 502 Bad Gateway（nginx 400B 错误页） | 与 402/404/416 分档，扩展名被真实分支处理 |

## 内容控制力边界（为什么不是任意文件写）
- **带扩展名**（.png 等）：服务端做**确定性图片重编码**（同一输入两次上传回读 md5 一致），但尾部署加的内容被丢弃 → 不能挂脚本、不能控制 Content-Type。
- **无扩展名 + 合法图片**：**唯一 1:1 正例**，原始字节原样落盘（`Content-Type: binary/octet-stream`，回读 md5 == 输入 md5）。
- 文件名穿越 / 绝对路径被规范化，不影响 OSS key（key = `claim/upload/<useridx>_<ts><ext>`）。

## business-id 白名单
- `claim` 可受理；`publicityPlaza` 亦可受理且**回显未渲染配置模板变量 `{$WG_BUCKET_SITE$}`**（配置渲染缺陷 / 低危信息泄露，指示 CDN 与 bucket 映射）。
- 未知值 / 空值 → 402「操作失败，请联系客服」。

## 阴性（别再试）
- 任意文件读：返回的是自己刚写的对象。
- 目录穿越落盘：被规范化。
- bucket 列举：`GET /?list-type=2` 被拒。

## 失败常见原因
1. 用 JSON body → 恒 402（必须 multipart）。
2. 缺 `Upload-Business-Id` 或值不在白名单 → 402。
3. 内容非合法图片 → 416。
4. 缺设备头族 → 退化（可能 402/2006）。
5. 把 404 当路径写错 → 是命名空间未挂载，应换 action（参考同族判死集 kb#531）。

## 影响
生产静态资源面（站点自有 OSS bucket）可被零凭据写入非预期内容，属「认证缺失 + 受限任意文件写」；因写内容被强约束为合法图片，**不能**落可执行脚本驻留。除面板 / SSH 外的第三条后端写入面。同 handler 的 guest 会话 + KYC_HIP 私有目录分支见同族条目。