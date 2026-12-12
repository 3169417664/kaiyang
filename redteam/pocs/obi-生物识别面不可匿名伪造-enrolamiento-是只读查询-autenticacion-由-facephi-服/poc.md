## 判定要点（2026-11-09）
- 信封可伪造：`settings.json` 匿名下发 aesKey/publicKey（fact 8769），`{"data": base64(RSA-OAEP-SHA256(id_persona 明文整数))}` 被服务端解密并进入控制器。
- `POST /obi/usuarios/api/biometria/enrolamiento`：body 仅 `data`；返回 404 `{"origen":"BiometriaController","detalle":"Enrolamiento para el PersonId <id> no encontrado"}`。附 `datos_biometricos` 被忽略（响应密文前缀逐字节相同）→ 查询，不是创建。
- `POST /obi/usuarios/api/biometria/autenticacion`：body `{data, datos_biometricos{mejor_imagen_facial,plantilla_facial_extendida}}`；缺 datos_biometricos → 400 `NotNull / biometricData`；带随机 base64 → 400 `CLIENT_ENROLLMENT_NOT_FOUND / EnrollmentException / "El cliente no se encuentra enrolado."`（先查登记，未进入模板比对）。
- 全局开关：`GET /obi/usuarios/api/configuraciones/DigitalCredentials/EnableBioAutogestion?converter=number` → `{"value":0,"description":"Habilita biometría en autogestión: [0 => Apagado, 1 => Solo empleados, 2 => Todos]"}`。
- 前端语义：`validarEnrolamientoAsync(id, cb)` 用于注册/自管前判断是否已登记；`biometriaAlta` 是 QR 到 App（"Descargá y abrí la App Supervielle"），OBI 侧无创建接口；`processBiometriaAuth` 读服务端 `status_liveness_pasivo / status_obtenido_mejor_imagen_facial / status_obtenido_plantilla_facial_extendida == "POSITIVE"`。
- 结论：匿名无法自建模板、无法把生物识别用作账号接管入口。即使通过，改密仍被 CCDH 403 全局闸门（finding 380 / fact 10109）。
- 保留 oracle：`biometria/enrolamiento` 可对任意 id_persona 判「未登记」（成功分支未观察到）；用于找已登记客户需触碰真实客户，未被本意图执行。