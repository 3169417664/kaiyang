必带头：X-Fiid:0903, X-Channel-Id:HB3DE, X-App-Version:1.0.18, X-Device-Fingerprint, X-Request-Id, X-Timestamp(ms), X-Client-Ip。

alias:    POST /api/usuarios/migracion/{uid}/alias  {"cuit":"...","fiid":"0903"}
login:    POST /api/usuarios/autenticacion/login   {"nombreUsuario":"...","clave":"x","token":"","recaptchaAction":""}
migrar:   POST /api/usuarios/migracion/{uid}/migrar {"cuit":"...","nuevoUsuario":"...","nuevaClave":"...","nuevoEmail":"..."}

错误码：USR_ACT014_ERROR_DE_CREDENCIALES=存在；USR_ACT016_ERROR_ALIAS=不存在；USR_MIG003_ERROR_CRED_BB24=在册未迁移；USR_ACT013_ERROR_CUIIT_YA_EXISTE=已激活；USR_REG001_ERROR_NOMBRE_DE_USUARIO_EN_USO=名占用；USR_PASS002_ERROR_USUARIO_SECUENCIA=用户名数字序列非法。
坑：住宅代理必须显式指定并关 trust_env；uuid hex 昵称会撞 PASS002，需无递增/递减序列。