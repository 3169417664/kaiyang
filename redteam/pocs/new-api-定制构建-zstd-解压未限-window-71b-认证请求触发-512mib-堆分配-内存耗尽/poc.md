## 原理
middleware/gzip.go: `reader, err := zstd.NewReader(origBody)`（无 WithDecoderMaxWindow）。
klauspost/compress v1.18.3 zstd/framedec.go:43 `MaxWindowSize = 1<<29`；framedec.go:257-267 按帧头 windowSize 设 allocFrameBuffer=windowSize+0.5MiB（lowMem）；decoder.go:726-736 / history.go:97-99 `make([]byte,0,~513.5MiB)`。解压后 32MB 的 MaxBytesReader 只限制“输出”，不限制窗口分配。

## 实测（2026-11-10, api.ntapi.org rc.41-canvas 定制构建）
- 本地同版本：wl=24/27/29 默认 NewReader 均可解；WithDecoderMaxWindow(8<<20) 全部 "window size exceeded"；wl=30(1GiB) 默认拒绝。
- 热堆（3 次解码+GC）后单发 wl=29：HeapAlloc 517MB、RSS 534548kB、54ms；热堆后并发 2 发：RSS 1,060,152kB、HeapAlloc 1030MB、301ms；并发 4 发：HeapAlloc 2056MB。
- 线上：GET /v1/models 200（令牌有效）；wl=24 帧 → 503 model_not_found（request id …l2ub8FEt）；wl=29 帧 → 503 逐字相同（request id …qJDno2k0），无解压错误；/api/status 200 存活。

## 坑
- 需有效 sk- 令牌（/v1 先过 TokenAuth；匿名 NoRoute 链虽挂解压中间件但下游无人读体，不触发）。
- /api 路由注册早于 relay group 的 router.Use(DecompressRequestMiddleware)，/api/user/login 等不挂解压。
- 目标可能限流（CriticalRateLimit），请求间隔 ≥6s；512MiB 声明已是库上限，再大默认解码器直接拒绝。
- 仅做 1 次线上 512MiB 声明验证，未并发压测（避免打崩生产）。