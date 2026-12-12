# ASP.NET Core Blazor WASM 静态根未授权暴露 appsettings*.json 与 blazor.boot.json 程序集清单（锦鲤UID商户门户，:8443）

## 前置条件
- 目标为 ASP.NET Core 应用 + Blazor WebAssembly 前端（BootstrapBlazor 模板），静态文件中间件把内容根（含 appsettings*.json）与 _framework/ 目录直接映射到 Web 根，可匿名 GET。
- 目标端口对公网可达且为明文 HTTP（本例 :8443）。业务域名可能经 CDN/反代分流到其它实例，直连源 IP 并把 Host 设为 IP:port 可避开分流（本例 Host: 43.130.248.81:8443）。
- 无需任何凭据。

## 复现步骤（curl 或 python 原生 socket 均可）
1) 主配置
   GET /appsettings.json HTTP/1.1
   Host: TARGET_IP:8443
   判据：200 + Content-Type: application/json，内容含 Logging/LogLevel 与 BootstrapBlazorOptions（ToastDelay/DefaultCultureInfo:zh-CN 等）。本例 674B。

2) 开发配置
   GET /appsettings.Development.json HTTP/1.1
   判据：200 且含 "DetailedErrors": true —— 若 Development 环境生效，未处理异常页会回显堆栈与服务器路径。本例 698B。

3) 程序集清单与版本指纹
   GET /_framework/blazor.boot.json HTTP/1.1
   判据：200，mainAssemblyName=EC.BootstrapBlazorApp.Client；resources.assembly 列出全部 .wasm（内容哈希文件名），本例 77 个程序集；BootstrapBlazor.m2zdtsgh4i.wasm 对应 BootstrapBlazor 9.12.1.0；appsettings 字段 ["../appsettings.Development.json","../appsettings.json"] 同时证明应用从内容根读取上述配置。本例 17895B。

4) 下载客户端主 wasm 离线分析
   GET /_framework/EC.BootstrapBlazorApp.Client.6t7p3wl6gc.wasm HTTP/1.1
   判据：200 + Content-Type: application/wasm（本例 78613B）。用 ilspycmd/ILSpy 反编译可提取路由表、页面组件、API 端点线索。

curl 示例：
curl -s --noproxy '*' -i http://TARGET_IP:8443/appsettings.json
curl -s --noproxy '*' -i http://TARGET_IP:8443/appsettings.Development.json
curl -s --noproxy '*' http://TARGET_IP:8443/_framework/blazor.boot.json | head -c 2000
curl -s --noproxy '*' -o client.wasm http://TARGET_IP:8443/_framework/<mainAssemblyName>.<hash>.wasm

## 阴性对照（判"部署问题"而非"产品默认"）
同模板同端口的另两台同族门户 GET /appsettings.json → 404 且响应体零长度。说明该暴露是逐台部署差异：只有把配置文件放进 Web 根内容目录的部署才命中。打同族白标站族时逐台测，不要假设整站族都漏。

## 失败时的常见原因
- 经业务域名访问 404/被分流：CDN 边缘与源站是不同实例，改直连源 IP 并置 Host: IP:port。
- 端口是 TLS 不是明文：换 https（curl -k）再测。
- 404 零长度：该台部署未把配置文件放进内容根（同族其它台仍可能命中），或运维已移走配置。
- 只命中 /appsettings.json 而无 /appsettings.Development.json：缺 DetailedErrors 证据，定级降为 low~medium。

## 情报价值
- 精确指纹：mainAssemblyName + 程序集清单 + BootstrapBlazor 精确版本 → N-day 匹配、同族白标站测绘。
- DetailedErrors:true → 配合任意报错入口可挖堆栈与服务器路径泄露。
- 客户端 wasm 全量可匿名下载 → 离线前端审计（路由、API 基址、硬编码密钥）。