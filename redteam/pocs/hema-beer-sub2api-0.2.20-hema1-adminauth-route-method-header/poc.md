# 判据
- 403 54B {"code":"FORBIDDEN","message":"Admin access required"} = adminAuth 中间件执行并拦截（认证通过、RBAC 拒绝）
- 404 18B "404 page not found" = gin 路由不存在（gin 大小写敏感、不归一化空段/点段）
- 404 548B nginx HTML = 未到 gin（边缘/前置层）
- 命中判据：任一形态返回非 403 的进入 handler 证据（200/405/415/400 multipart 校验）即 RBAC 绕过——实测无一命中

# 实测矩阵（user JWT user_id=1146，Bearer，curl --path-as-is，2026-11-10）
## 路由混淆（GET /api/v1/admin/channels 基线 403）
- 尾部斜杠 → gin 301（GET）/307（POST）重定向到规范路径，curl -L 跟随后最终仍 403
- 段级大小写 /API/V1/、/Api/V1/Admin/ → nginx 404 548B（未到 gin）；/api/v1/ADMIN/ → gin 404 18B
- 段内混合 /api/v1/admin/Channels、/api/v1/Admin/plugins/upload → gin 404 18B
- %20（/api/v1/admin/channels%20）→ gin 404 18B
- 双斜杠 //（api//v1、v1//admin、admin//channels 三位置）→ gin 404 18B
- gin 路径参数形态：/api/v1/admin/channels/xxx → 403（:id 型路由存在、adminAuth 照挂）；/api/v1/admin/plugins/upload/xxx → gin 404（upload 无参数形态路由）
- v1/api 段缺省（/v1/admin/channels、/admin/channels）→ gin 404 18B / nginx 404
- 点段 /api/v1/admin/channels/. → 403（curl --path-as-is 保留原始路径，gin 匹配后 adminAuth 拦截）；/api/v1/./admin/channels → gin 404
- %2f 编码（/api/v1%2fadmin%2fchannels、admin%2fchannels、大写 %2F）→ 源站直连与经 CF 均 403（解码后进正常路由、adminAuth 拦截）——注意与 ../ 穿越 %2f 被 CF 502 拦不同，段间 %2f 可达应用层但不构成绕过

## 方法覆盖（POST /api/v1/admin/plugins/upload 基线 403）
- OPTIONS 两端点 → 403 0B（中间件先拦，无 CORS 放行）
- GET /plugins/upload → 403；DELETE → 403；PUT/PATCH → gin 404（路由仅注册部分方法）
- POST + X-HTTP-Method-Override: GET / X-Method-Override: GET → 403 无效果

## 头篡改（GET channels 基线 403）
- X-Admin: true / X-Role: admin / X-Forwarded-User: admin / X-Forwarded-For: 127.0.0.1 / X-Forwarded-For: 127.0.0.1, 10.0.0.1 / X-Real-IP: 127.0.0.1 / True-Client-IP: 127.0.0.1 / X-Forwarded-Host / X-Original-URL / X-Rewrite-URL → 全 403
- CF-Connecting-IP: 127.0.0.1 → CF 边缘 403 17B "error code: 1000"（CF 拦截该头）
- 三头组合（X-Admin+X-Role+X-Forwarded-User）POST upload → 403

## 换入口
- --resolve 直连源站 104.21.47.231:443（绕 CF）：基线 GET channels 与 POST upload 均 403，与经 CF 一致，无边缘差异绕过

# 结论
fork 的 adminAuth（Bearer JWT → DB role 校验）在路由混淆/方法覆盖/头注入/源站直连四个维度共 40+ 变体全部 403/404，无任何进入 handler 的证据。payload 投放线（plugins/upload 等全部 admin 级上传面）经 RBAC 绕过不可达。若要打通需：取管理员凭据 / 取 jwt_secret 自签 role=admin / 未撤销 scoped admin key（adm_sc_）/ 或找用户级非预期写入面。