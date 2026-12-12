# 同 bundle 双解密通道（务必分清，别混用）

## 通道 A：RSA 私钥 sT —— 只解「人机校验挑战密文」
模块 0xd4e：
  h = 1024bit 公钥 (MIGfMA0GCSq…)
  j = 2048bit 私钥 (-----BEGIN RSA PRIVATE KEY----- MIIEowIBAAKCAQEAu8m0…)
  sT -> k(q, s=j){ new JSEncrypt().setPrivateKey(j).decrypt(q) }
调用方：if (0x4e23 === code /* =20003 */) { captchaId = await sT(data) }
实测：POST /api/auth/v2/signup {} -> {"code":20003,"data":"RS4YvjmBeV0BHoKu…"}
     -> PKCS1v15 解密 -> b'3eb3e8b44eb91c0cac53dc2ba89f6bce' (Geetest captchaId)

## 通道 B：AES 硬编码密钥 pe —— 解「业务数据响应」
同一模块导出 pe -> p(q)：
  B = g.tq ? 'HEKxgrCjzqXNxyaJ' : '78bYrWzHD2dwspdq'   # g.tq = 是否移动端 UA
  IV = '1234567890123456'
  AES-128-CBC/ZeroPadding，输入 q 为 base64
调用方：ConfigService.getDomainList() -> JSON.parse(await ab.pe(data))

实测（本靶标已抓到的 domainList 响应 body）：
  landing_page_domain = https://333894.cc
  api_domain = ergf.119967.xyz / fdsd.119979.xyz / uimh.229917.xyz / qwef.229942.xyz
               / ogbol.119956.xyz / spjk.229930.xyz / yy.y35027.com / yy.y35033.com
  chat_api_domain = http://172.9.217.57:9291     # 内网 IP，值得单独评估
  log_domain = https://ba9f50a.com

## 判别口诀
- 响应的 data 解出来是 32 位 hex → 走通道 A（RSA 私钥，人机校验 captchaId）
- 响应的 data 解出来是 JSON → 走通道 B（AES 硬编码）
- 报 PaddingError 时先怀疑通道用错