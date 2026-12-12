# clave-doble-factor × messages OTP = 不接受（末环阴性）

## 目标
POST /canales-individuos/mobile-individuos/v1.0/mensajes/verificar/mail
POST /canales-individuos/mobile-individuos/v1.0/mensajes/verificar/otp
PUT  /canales-individuos/mobile-individuos/v1.0/individuo/clave-doble-factor

## 前置
- X-IBM-Client-Id（App 内硬编码，无需 secret）+ x-canal: MOBI + x-usuario + app-version
- authorization: Bearer null、sessionid 空（该写面没有用户 JWT 门）
- 自控邮箱（mail.tm 等）
- DTO：{id_persona, nueva_contrasenna, doble_factor:{medio:EMAIL|SMS|BIO|CLAVE_CANALES|SOFT_TOKEN|SOFT_TOKEN_V2, tokenOtp}}

## 实测（授权真实账号，11 次请求，间隔≥3.6s）
1) verificar/mail {"correo_electronico":"<自控箱>","id_persona":<真实persona>} → 201 PENDIENTE_ENVIO，自控箱实收 6 位银行品牌验证码。
2) verificar/otp {"token_otp":"<收到码>","id_persona":<同persona>,"medio":"EMAIL"} → 201 {"estado_validacion":"UTILIZADO"}。
3) PUT clave-doble-factor 带该码 → HTTP 500 / errores[0]={codigo:500, origen:UnprocessableEntity, detalle:"422 Error"}。
4) 重新发码取全新未消费码再 PUT → 仍 500/422，响应体与步骤 3 逐字节相同（sha256 一致）。
5) 同请求改 tokenOtp=000000（随机）→ 仍逐字节相同 500/422。
6) 事后 GET /obi/usuarios/api/usuarios/perfilV2?id_persona=<persona> → fecha_ultimo_cambio_clave 仍为 null，改密未落库。
7) 其它介质分支（同一真实 persona）：
   - medio=CLAVE_CANALES → 422 HBI_NXC「No se encontró clave de canales」
   - medio=BIO → 422 API_BIOMETRIA_NOT_VALID_FACEPHI_STATUS_CODE
   - medio=SOFT_TOKEN → 422 DOUBLE_FACTOR_NOT_AVAILED

## 判据
- 若有效码与随机码响应有任何差异，说明 messages OTP 进入了该校验；实测无差异 → 不接受。
- 该 EMAIL 分支只回通用 500/422，不具备 OTP 有效性 oracle，别拿它当码力判别器。

## 复开条件
- 能改该 persona 的登记邮箱（PATCH /individuo/datos-contacto 需用户 JWT，匿名 401），改走 envia_doble_factor 的双因子挑战；
- 或拿到用户 JWT / 破解移动加密信封（autenticar/clave-canales、PATCH clave-canales 同族信封）；
- 或写入渠道密钥后再走 medio=CLAVE_CANALES。