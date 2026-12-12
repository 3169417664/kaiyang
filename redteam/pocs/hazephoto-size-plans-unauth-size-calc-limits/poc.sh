# ── 原始请求 / 响应（2026-11-13 04:2x UTC，curl 8.x，-k --noproxy '*' --http1.1，串行 8s） ──

## 1) 方法契约 —— 证明路由真实存在且只接受 POST
GET /api/size-plans HTTP/1.1
Host: hazephoto.hazewang.cn
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Origin: https://hazephoto.hazewang.cn
Accept: application/json

HTTP/1.1 405 Method Not Allowed
Content-Length: 31
allow: POST
{"detail":"Method Not Allowed"}


## 2) 鉴权缺位的中间证据 —— 空 body 直进 pydantic 校验，未触发 401
POST /api/size-plans HTTP/1.1
Host: hazephoto.hazewang.cn
User-Agent: <Chrome 131>
Origin: https://hazephoto.hazewang.cn
Content-Type: application/json

{}

HTTP/1.1 422 Unprocessable Entity
{"detail":[{"type":"missing","loc":["body","width"],"msg":"Field required"},{"type":"missing","loc":["body","height"],"msg":"Field required"}]}


## 3) 决定性证据（1 发自证）—— 零 Cookie、零 Authorization
POST /api/size-plans HTTP/1.1
Host: hazephoto.hazewang.cn
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Origin: https://hazephoto.hazewang.cn
Content-Type: application/json

{"width":1024,"height":1024,"source_width":1024,"source_height":1024}

HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: 690
{"width_px":1024,"height_px":1024,"ratio":1.0,
 "source":{"ratio":"1:1","width":2880,"height":2880,"quality":"4K"},
 "crop":{"x":0,"y":0,"width":2880,"height":2880},
 "content_crop":{"x":0,"y":0,"width":2880,"height":2880},
 "mode":"crop","upscale_factor":0.3556,
 "physical_width_mm":173.39733333333334,"physical_height_mm":173.39733333333334,
 "trim_box":{"x":0.0,"y":0.0,"width":1024.0,"height":1024.0},
 "warnings":["原生尺寸使用需求文档参考表；实际 AI 可用尺寸以后台配置为准"],
 "formats":["png","jpeg","tiff","pdf"],
 "estimated_credits":0,
 "limits":{"max_side":50000,"max_pixels":500000000,"max_file_bytes":2147483648},
 "effective_ppi":150.0,"allowed":true,"limit_error":null}

# 数值自洽校验：upscale_factor 0.3556 = 1024/2880，crop 与 source 尺寸一致 —— 是真算出来的，不是静态桩。


## 4) 同批阴性对照 —— 证明非全局放行 / 非 WAF 伪造 200
POST /api/prompt-optimizations HTTP/1.1
Host: hazephoto.hazewang.cn
Origin: https://hazephoto.hazewang.cn
Content-Type: application/json

{}
→ HTTP/1.1 401 Unauthorized, Content-Length: 25, {"detail":"请先登录"}

GET /api/prompt-optimizations/options            → 401 / 25B 同形
POST /api/services/<真实 service_id>/credit-quote → 401 / 25B 同形
（service_id 取自服务端 /models 真实响应 parameters.service_id，非伪造）

同主机同轮响应码 405 / 422 / 401 / 200 四态可区分 → 排除统一拦截层与静态兜底。


# ── 影响 ──
# 1) 匿名测算「能绕过套餐/尺寸限制的最大可行尺寸」：直接读 limits.max_side/max_pixels/max_file_bytes，按 allowed/limit_error 二分即可。
# 2) 枚举后端容量与交付规格（formats 白名单、effective_ppi、物理尺寸换算系数、crop 策略 mode）。
# 3) 把服务端当免费计算资源反复调用（每次返回完整几何计算）。
# 未返回任何用户数据/凭据 → 定 medium。


# ── 证伪条件（任一出现则本条不成立） ──
# a) 零凭据 POST 返回 401/403；
# b) 返回 HTML/SPA 兜底而非 JSON；
# c) 任意入参均返回同一份常量（只是静态桩）。
# 实测三条均未出现。


# ── 服务端「是否有鉴权」的三态判读法（本类目标通用） ──
# 405(allow: POST)  → 路由存在，且框架层先做方法校验 → 可继续
# 422/400 字段校验   → 说明请求已越过鉴权层进入业务校验 → 鉴权大概率缺位（关键中间证据）
# 401/403           → 鉴权在位 → 本条不成立
# 200 + 数值自洽     → 定案