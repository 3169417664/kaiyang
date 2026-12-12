# 判据：三步跃迁即可自证信道与契约

端点示例：POST /hall/api/member/nowallet/createQrcode （baseURL=/hall，前端 chunk NoWalletAuthorizeIndex 无 token.type / 无 crypto 覆盖）

| 发次 | token 头 | 信道 / body | 响应 |
|---|---|---|---|
| A态 | 删除 | plain JSON `{"deviceId":"<uuid>","authType":2}` | 74B `{"errorCode":41002006,"code":2006,"msg":"参数异常"}` |
| A态 | 删除 | json_cipher `{"encryptString":"<b64>"}` | 74B 同上逐字同形 |
| C态 | 静态游客 token | plain JSON（同上） | **91B `{"errorCode":41000,"code":0,"msg":"illegal base64 data at input byte 0"}`** |
| C态 | 静态游客 token | chipher：`content-type: text/plain` + `x-data-mode: chipher` + body=`base64(AES-128-CBC(K1,'5421698523412578')(JSON))` | **101B 业务码（本例 41001247/CONFIG_CHANGE_ERR_1）** |

K1 = md5(staticToken + md5(staticToken)).slice(2,18)。siteCode 3723 的静态游客 token = `b2e3d672-9d88-47a7-81b4-9d7ffc62054f` ⇒ K1 = `46233ef7d5e864a0`。

# 复用口径
1. 凡历史上用「A 态(严格无 token) + plain/json_cipher」得到 41002006『参数异常』或『xx为必填字段』的 member/* 端点结论，**一律视为假阴性**，必须用 C 态静态 token + chipher 复测后才能对该端点的 DTO/契约/门态下结论。
2. 复测时先做「C 态 + plain」一发：若回 `illegal base64 data at input byte 0` ⇒ 该端点确实消费密文体，此时 chipher 才是唯一有效信道；若回别的码 ⇒ 该端点无条件消费明文，反而是新的信息。
3. 本条与 KB#550（缺 `Content-Type: application/json` 产生『必填字段/参数异常』假阴性）是**同族不同机理**的两条假阴性来源，同时排除后才算信道干净：本例已用同 body 仅改 Content-Type:text/plain→application/json 对照，仍 101B 1247 逐字同形，排除 KB#550 解释。
4. 1247（CONFIG_CHANGE_ERR_1『安全配置有更新，请再次操作』）在本站族内疑为**全局错误码**（i802 chunk-closure-startup 错误码表 CONFIG_CHANGE_ERR_1:1247，且前端有 mS('CONFIG_CHANGE_ERR').emit 统一二次验证弹窗），补 `secondVerify:{type:0}` 不退门（实测同形），故它不是 #22757 那种「二级验证信封缺失」回退码，而是账号级安全配置判定。