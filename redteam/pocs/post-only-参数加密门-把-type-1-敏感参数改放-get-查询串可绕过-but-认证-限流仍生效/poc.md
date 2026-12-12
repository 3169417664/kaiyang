# /web/login 参数加密门只校验 POST body：同参数改放 GET 查询串即明文直达登录业务层

## 结论
`https://account.eudemons.com/web/login` 的前端强加密门（`EncryptionType=1` 参数必须 RSA 密文 + 携带 `EncryptionVersion`）**只在 POST body 上生效**。
把同一组 `Action=login&Business=common` 参数改放到 **GET 查询串**，请求完全跳过加密门，进入登录业务层并得到凭据判定 `Code 20103`。
GET 形态**连 `EncryptionVersion` 都不要求**，响应也不要求图形码/滑块。
`account.eudemons.com`、`cuenta.eudemons.com`、`7esab.eudemons.com` 三套本地化部署同构。

**定级 low 的理由**：只绕过传输加密控制，认证本身仍生效（账号/口令错误一律 20103，无差分），且有 IP 失败限流与边缘反爬；未取得任何会话/账号数据。

## 前置条件
- 匿名，无需 Cookie、无需登录。
- 任意 HTTP 客户端（curl / python requests）。
- 测试账号：不存在账号即可（如 `zzqx9x9x9`），口令用明显错误串，**不要使用真实账号**。
- 可选 `Referer: https://account.eudemons.com/v3/GetPasswordDirectlyV2.htm`，与前端一致可减少分支。
- `EncryptionVersion` 当前为 `1742801402`，可现取：

```http
GET /V3/HandlerEncrypt/Default.ashx?business=Encrypt&action=RequestVersionConfig HTTP/1.1
Host: account.eudemons.com
```
```
HTTP/1.1 200 OK
Content-Length: 8521
{"Version":"1742801402","ParamsInfo":[{"ParamName":"password","EncryptionType":1}, ...]}
```
该协商体同时给出 type-1 字段清单（password、question、answer、mail、email、tel、accountId 等 40+ 个），与前端 `Common.js` 的 `GetPostDataEncrypt` 一致。

## 控制变量四连

### 1) POST body 放明文 type-1 参数 → 加密门拒收
```http
POST /web/login HTTP/1.1
Host: account.eudemons.com
Content-Type: application/x-www-form-urlencoded

Action=login&Business=common&username=zzqx9x9x9&password=WrongPass123&Rnd=0.5511&EncryptionVersion=1742801402
```
```
HTTP/1.1 200 OK
Content-Length: 4641
{"EncryptVersionData":"[{\"ParamName\":\"question\",\"EncryptionType\":1,...}, ...]"}
```

### 2) 同一组参数改放 GET 查询串 → 门不介入，进业务层
```http
GET /web/login?Action=login&Business=common&username=zzqx9x9x9&password=WrongPass123&Rnd=0.5512&EncryptionVersion=1742801402 HTTP/1.1
Host: account.eudemons.com
```
```
HTTP/1.1 200 OK
Content-Length: 242
{"Code":20103,"Message":"Invalid account or password.","CooperatorID":0,"IsLogin":false,"IsShowCheckCode":false,"Token":null}
```
响应头：`Server: openresty`、`X-Nd-Go: 1`。

### 3) GET 形态去掉 EncryptionVersion → 与上一步逐字节相同
```http
GET /web/login?Action=login&Business=common&username=zzqx9x9x9&password=WrongPass123&Rnd=0.5519 HTTP/1.1
Host: account.eudemons.com
```
```
HTTP/1.1 200 OK
Content-Length: 242
md5(a9700abda49039b5) 与步骤 2 完全一致
```
→ 证明门不在查询串处理链上，不是"GET 也要带 EV 才能过门"。

### 4) 三套本地化部署同构
```http
GET https://cuenta.eudemons.com/web/login?Action=login&Business=common&username=zzqx9x9x9&password=WrongPass123&Rnd=0.5525&EncryptionVersion=1742801402
→ 200 / 254B：{"Code":20103,"Message":"La cuenta o contraseña está inválida.", ...}

GET https://7esab.eudemons.com/web/login?Action=login&Business=common&username=zzqx9x9x9&password=WrongPass123&Rnd=0.5526&EncryptionVersion=1742801402
→ 200 / 274B：{"Code":20103,"Message":"الحساب أو كلمة المرور غير صحيحية.", ...}
```

### 补充对照
- **POST body 传空 password** → 200 / 242B 业务 JSON（与步骤 3 相同）：门只拦「非空明文 type-1 值」，说明它按 body 参数值判定，前端空值不加密的行为与服务端一致。
- **GET username= 空** → 200 / 256B：`"Please enter your Account ID and password!"`（业务层参数校验，说明确实在业务层）。
- **同族分发器**：`/v3/Handler/Default.ashx`（注意大小写与路径不同）是另一种响应形态（GET 绕过回 169B / Code 20102），不要把两处判据混用。

## 判读速查
| 现象 | 含义 |
|---|---|
| 200 / ~4641B / 正文含 `EncryptVersionData` 数组 | 加密门拒收（body 里的 type-1 参数是明文） |
| 200 / ~242B / 正文 `{"Code":20103,...,"IsLogin":false}` | 已进登录业务层，加密门未介入 |
| 200 / ~256B / `Please enter your Account ID and password!` | 业务层参数校验（username 为空） |
| 200 / ~8.2KB / 含 `parm_0`、`parm_1`、`aliyungf_tc` | Tengine / 阿里云 JS 反爬挑战页，不是业务响应 |

## 实际利用边界（重要）
1. **鉴权仍然有效**：对已存在账号（如 `test`）与不存在账号连续提交错误口令，均返回逐字节一致的 `20103`；空口令亦然。GET 通道只绕过传输加密，没有绕过账号/口令校验，也不产生可用于判定的差分 → 不能据此区分"账号存在但口令错"和"账号不存在"。
2. **限流与边缘反爬生效**：同一出口 IP 约 6 次业务层登录尝试后，第 7 次返回
   `{"Code":10102,"Message":"Attempts too frequent, please try again later.",...}`，
   随后被 Tengine 阿里云 JS 反爬挑战页（`parm_0` / `parm_1`、`aliyungf_tc` Cookie）接管。GET 通道同样受 IP 级失败计数限制，**不能用于大字典在线凭据强度验证**。
3. **未取得**：任何会话 / Cookie 登录态 / 账号数据 / 命令执行面。
4. 账号存在性 oracle（`Action=check&Business=usernamecheck&checkstatus=0`）是另一条独立问题，与本条加密门绕过无关，不要混写。

## 影响
客户端强制的参数传输加密被任意非浏览器客户端以 GET 明文绕过；明文口令进入 URL，可能落入访问日志、代理日志、浏览器历史与 Referer 链路，前端"加密传输"的安全预期失效。由于服务端认证、失败限流与边缘反爬均正常，未发现访问控制验证、账号接管或数据读取能力，维持 low。

## 修复建议
1. 服务端对 `EncryptionType=1` 参数的校验统一作用于全部输入位置（query / body / header / cookie），不再只扫 POST body；或直接拒绝 GET 携带敏感字段。
2. 登录类接口强制 POST，敏感参数只允许放在 body。
3. 对登录失败计数同时按账号与 IP 维度限速，并保留现有边缘反爬策略。

## 来源
- finding_id=489，task#13 一键创建（我不确定·全流程），target `https://www.eudemons.com/cn/news/260729-pack.shtml`。
- 2026-11-10 02:33–02:38 UTC，执行机 work i22612，`/opt/artex/data/tasks/13/i22612`，curl 经平台代理直连 account/cuenta/7esab.eudemons.com 实测。
- RSA 密文 password 的同构对照因平台"凭据外发第三方"管控钩子拦截未执行（策略限制，非目标侧行为）。
