# 结论
kb 12318/12276 的「静态后缀 .js/.css/.html 免 Token 直达控制器」与「末段裸分号 ; 绕过全局过滤器」在 **Spring Boot 3 / PathPatternParser** 目标上不成立：
- 过滤器确实会被 .html/.js 后缀放行（且**与 HTTP 方法无关**，PUT/POST/PATCH/DELETE 同样放行，返回 MVC 层 500 而不是 401）；
- 但 PathPatternParser 取消了后缀模式匹配，固定路径写接口（/system/config 等）一律落到 `/**` 静态资源处理器 → 非 GET 方法 405 "Request method 'X' is not supported"、不存在的文件 404/500 "No static resource xxx."；
- 末段 `;` / `;.js` / `%3B` 被 Servlet 容器先剥除，Security 看到的是无后缀路径 → 仍返回统一 401。

# 判据
1. 加后缀后 body 不是统一 401，而是 `No static resource <path>.` → 后端是 Spring Boot 3，后缀无法映射到控制器。
2. 找带路径变量的路由验证是否真进控制器：`DELETE /system/config/999999.html` → `Failed to convert value of type 'java.lang.String' to required type 'java.lang.Long[]'; For input string: "999999.html"` → 过滤器已绕过、处理器已执行到参数绑定；但后缀污染变量，Long/枚举型变量不可利用。
3. 只有「末段为 String 路径变量」的写路由才可能被真正利用（如 unlock/clear 类）；读取类路由即便进入也只是把后缀拼进键，返回空/查无。

# 适用
- 目标指纹判断：响应含 `No static resource` 或 `Request method 'X' is not supported` 的 JSON 包装 = Boot 3。
- Boot 2.x（suffix pattern matching 默认开启）或自研过滤器（如 Sa-Token 路径匹配）才可能复现 kb 12276 的匿名写。