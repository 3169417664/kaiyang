## 一、StripPrefix 剥前缀 oracle（免费、零凭据）

当前置是 Spring Cloud Gateway 且对某前缀配置了 StripPrefix 时，后端 Spring Boot 服务的错误体会回显**剥前缀后**的 path：

```
GET https://api.example.com/datacenter/zzz-probe      → 404 {"path":"/zzz-probe"}      ← 前缀被剥
GET https://api.example.com/datacenter/               → 404 {"path":"/"}              ← 剥成空
GET https://api.example.com/datacenter                 → 404 {"path":"/datacenter"}     ← 根不剥（无尾斜杠时不过滤）
GET https://api.example.com/zzz-nonexistent            → 200 {"code":500,"message":"404 NOT_FOUND \"No static resource zzz-nonexistent.\""}  ← 落回主服务，无独立错误体
```

判据：**出现框架原生 {timestamp,status,error,path} 体 = 独立服务且已 StripPrefix；出现平台的 {code,message}-包装 = 落回 platform 主服务**。path 字段直接告诉你后端真实 context-path，可用来推断候选路径要不要再拼 context-path。

## 二、★核心坑：响应体长度 / 语言差异 ≠ 穿透了拦截器★

极常见的误判：同一路径 POST 返回 94B 英文、别的路径返回 82B 中文，就断言"前者已穿过拦截器抵达业务服务层"。

**实测证否**：在带通用登录拦截器的平台上，该差异**完全由 `l`（locale）请求头决定**，与是否穿透无关：

```
POST /api/platform/data-center/request/2   + Header "l: en"  → 200 / 94B {"code":4001,"message":"You are not logged in, please log in first"}
POST /api/platform/<任意不存在路径>         + Header "l: en"  → 200 / 94B 【逐字节相同】
POST /api/platform/data-center/request/2   不加 l 头          → 200 / 82B {"code":4001,"message":"您尚未登錄，請先登入"}
POST /api/platform/<任意不存在路径>         不加 l 头          → 200 / 82B 【逐字节相同】
```

**结论**：只要"命中路径"与"随机不存在路径"在**同一请求头集合**下响应逐字节相同（比长度更重要的是比 body/sha256），就说明两者都在同一拦截层被挡下，请求**从未抵达路由分派**。必须做这个阴性对照，否则会把"本地化差异"误读成"鉴权域差异"，进而推出错误机理（例如"会话校验先于签名校验"这种结论，前提本身就不成立）。

## 三、存在性 oracle 在本类服务上可能失效

- `405 = 方法不符 = 路由存在` 这个 oracle 只对**有控制器映射**的 Spring 服务成立。
- 若某微服务**控制器映射面为空**（仅内部 RPC / 消息消费 / 未完成部署），它对**任意方法任意路径**都回 404（本案例 41 条路径、含根路径 POST/OPTIONS，零 405）。
- 若该服务还带自定义 ErrorController（如回 `status:999`），则 `/error` 对 GET/POST/PUT 全部同响应，不能用方法差分判断。
- ⇒ **"负结果"必须用零 405 这一点来确认**，否则无法区分"路径不存在"与"整个服务没有 HTTP 面"。

## 四、附带发现：按 Content-Type 生效的 WAF 规则

```
POST /datacenter/ 或 /datacenter/request/2  + Content-Type: application/grpc  → 403 / 151B cloudflare 原生页
```

与常见的 4545B CF 拦截页不是同一条规则 ⇒ 存在**按 Content-Type 键控的细粒度 WAF 规则集**。可作候选机理：若某端点用非 JSON Content-Type 能跳过平台拦截器的 body 解析而直接进路由，即构成鉴权断层（值得作为独立轴验证）。