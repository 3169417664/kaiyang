## 判据

同一 URL 两种 Content-Type 对照：

```bash
T=https://<target>
# A 假阳性面：得到 500 consumes 报错
curl -s -X POST "$T/system/oss/upload" -H 'Content-Type: application/json' -d '{}'
# {"code":500,"msg":"Content type 'application/json' not supported"}

# B 真面：得到 401
curl -s -X POST "$T/system/oss/upload" -F 'file=@1x1.png;type=image/png'
# {"code":401,"msg":"认证失败，无法访问系统资源"}

# C 对照：普通受保护端点 JSON 直接 401
curl -s -X POST "$T/system/user" -H 'Content-Type: application/json' -d '{}'
# {"code":401,"msg":"认证失败，无法访问系统资源"}
```

A 出现 500 而 B 出现 401 → 该端点受 Sa-Token 拦截器保护，A 是映射阶段异常。
A 出现 500 且 B 出现业务 JSON → 才是真正的匿名可达。

## 适用面

- RuoYi / RuoYi-Vue-Plus 的 `/system/oss/upload`、`/common/upload`、`/resource/oss/upload` 等 `consumes=multipart/form-data` 的写端点
- 任何 `@PostMapping(consumes=...)` 的控制器
- 同理：`Accept` 不匹配导致的 406 也会早于拦截器，别当成「过鉴权」

## 附带收获

`/system/oss/upload` 在 RuoYi-Vue-Plus 1.1.8 prod 上确属 401 保护，上传链只能从已登录主体切入。