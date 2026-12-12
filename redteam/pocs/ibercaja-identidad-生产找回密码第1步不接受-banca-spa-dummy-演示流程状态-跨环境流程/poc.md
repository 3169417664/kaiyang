# 结论（负面情报）
- 端点：POST https://identidad.ibercaja.es/soporte/plataforma/identidad/api/v1/Account%5CForgottenPassword?ReturnUrl=%2F
- banca SPA 演示页状态来源：
  https://banca.ibercaja.es/setting/dummyforgottenpin2（Data 265 字符，5 段）
  https://banca.ibercaja.es/setting/dummychangepin2（Data 135 字符，3 段）
  https://banca.ibercaja.es/setting/dummychangepassword（Data 135 字符，3 段）
- 结果：以上 dummy Guid+Data（含配空 Guid、配 dummy Guid、配合成 DNI 11111111H、button=aceptar）全部返回
  HTTP 200 + <title>Olvidé mi clave de Acceso: Error en operación</title>
  + h1「Validación de la clave enviada por SMS」+ alert「Datos incorrectos / Error en proceso de Cambio de Clave de Acceso」，
  唯一可见输入 OneTimePassword；第1步 DNI+PIN 不出现、第2步「设置新密钥/Pin2/ConfirmPin2」永不渲染、无 OTP 触发。
- 阴性成立（非被墙）：同一会话用真实 Guid+Data（从未改动的 GET 页）POST → 200/14044B，正常渲染「DNI y pin de tarjeta」步（Username + Pin 输入）；真实 Data+Username=11111111+Pin=0000 也只重渲染第1步。
- 端点以 Data（而非 Guid）为权威状态：dummy Guid + 真实 Data → 正常第1步；真实 Guid + dummy Data → 错误页。
- 仅 /Account%5CForgottenPassword 有匿名第1步；ForgottenPin2/ChangePin2/ChangePassword 需已认证会话（302→/Account/Login）。

# 方法学陷阱
GET 页 hidden value 含 HTML 实体（`&#x2B;` = `+`），POST 前必须 html.unescape，否则连真实 Guid+Data 也会落「Datos incorrectos」，造成假阳性/假阴性误判。

# 残留线索（inferred）
服务端会逐段处理 Data：三个 dummy Data 的第 2 段被唯一丢弃并追加新 token（该段挪到别的槽位仍被丢弃；同形状全随机 5 段则全保留+追加），说明 identidad 能识别/消费 banca dummy 中那一被保护段（疑为从真实 identidad 页面静态拷贝的快照，或部分密钥/用途共享）。但流程不推进、无会话/身份收益。