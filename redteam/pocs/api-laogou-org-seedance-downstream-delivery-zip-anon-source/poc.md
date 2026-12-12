# seedance 下游交付包匿名下载 → 源码切片泄露

## 结论
GET https://api.laogou.org/downloads/seedance-downstream-delivery.zip 无任何鉴权返回
200 application/zip（69,927B），解包得 17 个文件的 Sub2API 后端源码切片：
- sub2api v0.2.4 企业定制树（内部提交 0c71control channel620、Go 1.27.0）
- seedance 边缘端点全集：/v1/videos、/v1/videos/{id}/file、/v1/files、/v1/balance、/signed_url、/v1/catalog
- Bearer 鉴权写法（provider_seedance.go:473-474 req.Header.Set("Authorization","Bearer "+apiKey)）与错误码族
- 两阶段计费与 fail-closed 定价逻辑（billing.go）
- 下游用户面 /v1/media/* 路由清单
- 默认上游 base_url 常量 https://api.laogou.org/seedance

相当于把该网关的协议规范与内部实现细节完整交出，可直接用于构造合法请求、判定响应语义并定向审计。

## 原始证据
- curl → code=200 size=69927 ct=application/zip（无 Authorization / 无 Cookie）
- unzip 后 17 个文件：README.md、移植指南.md、接线点补丁说明.md、
  src/backend/internal/custom/business/media/{handler.go,provider_seedance.go,service.go,store.go,billing.go,sweeper.go,wire.go,seedance_capability.go,aliases.go,*_test.go}、
  src/backend/internal/service/media_bridge.go、src/backend/internal/handler/media_bridge.go
- provider_seedance.go:28-32 定义端点全集；473-474 写死 Bearer 鉴权
- README：官方 sub2api v0.2.4 / 抽取自企业提交 0c71control channel620 / Go 1.27.0
- 接线点说明：DefaultSeedanceBaseURL="https://api.laogou.org/seedance"

## 复用价值
拿到该包后可直接：
1. 用公开端点契约构造合法请求（含 Bearer 头格式、错误码语义）。
2. 审计 billing.go 的两阶段计费/fail-closed 定价，找越权或计费绕过面。
3. 用 base_url 常量定位上游，做横向审计。
4. 对同类 Sub2API 定制分支，试探 /downloads/*-delivery.zip 命名规律。