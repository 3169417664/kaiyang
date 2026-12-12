# ThinkPHP 3.1.3 调试模式 → 未授权异常页泄版本 / 绝对路径 / 行号

## 前置条件
- 目标为 ThinkPHP **3.1.3**，且 `APP_DEBUG` 开启（调试模式）。
- Web 服务器开启 PATH_INFO（URL 段被当作 `模块/控制器/方法` 解析）。
- 站内存在后台模板静态文件这类路径，常见形态：
  - `/<模块>/Tpl/Admin/Public_left.html`
  - `/Admin/Tpl/Admin/*.html`
- 无需任何账号、Cookie、Token。

## 1) 一击触发（核心）

```bash
curl -sk --noproxy '*' --resolve <TARGET>:443:<IP> \
  -D - "https://<TARGET>/Admin/Tpl/Admin/Public_left.html"
```

实测响应：

```
HTTP/1.1 200 OK
Content-Length: 1606

<h1>无法加载模块:Tpl</h1>
...
FILE: /home/<随机目录>/wwwroot/ThinkPHP/Common/functions.php
LINE: 112
...
ThinkPHP 3.1.3
```

机理：路径第一段 `Admin` 被当作模块，第二段 `Tpl` 被当作控制器名；`TplController` 不存在 → 抛「无法加载模块」异常。因为开着 debug，异常页把**框架文件绝对路径 + 行号 + 版本号**全量回显。

## 2) 对照实验（必须做，用于排除 WAF/网关通用错误页）

```bash
curl -sk --noproxy '*' --resolve <TARGET>:443:<IP> \
  -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://<TARGET>/Tpl/Admin/Public_left.html"
# 预期：302 0   （Location: /）
```

判据：**只有带 `/Admin/` 前缀**的路径才会让 `Tpl` 落入控制器位并触发异常；去掉前缀就退回统一跳转。通用 WAF/error_page 不会产生这种「前缀敏感」的分叉 —— 这一步是在确认异常来自应用路由，而不是墙。

## 3) 拿到什么
| 产出 | 用途 |
| --- | --- |
| 精确版本 ThinkPHP 3.1.3 | 对应 Nday 面（3.x 模板渲染/缓存 RCE、`exp`/数组 where 注入、多语言 `l=`/`s=` 解析缺陷） |
| docroot 绝对路径（如 `/home/<随机目录>/wwwroot/`） | 日志投毒、文件包含 payload 构造、模板编译缓存路径推算 |
| `FILE:` + `LINE:` | 证明 debug 全开：后续任何 SQL/模板/include 异常都会回显完整语句与代码行，可直接当注入/LFI 的 oracle |

注意：docroot 不一定在宝塔标准路径 `/www/wwwroot/` 下（本次实测为 `/home/<随机目录>/wwwroot/`），下一步按实际回显取路径，不要套模板。

## 4) 失败时的常见原因
- **Host / SNI 不对**：站群/多 vhost，Host 错会 301/404；用 `--resolve <域名>:443:<源站IP>` 钉住。
- **前置 CDN/WAF**：会先给挑战页或自研错误页（假 200）。必须 `--noproxy '*'` 并直连源站再判。
- **未开 debug**：只返回统一 404/空白，无 `FILE:`/`LINE:`。
- **协议/端口**：https 失败先试 `http://` 或非标端口；证书不匹配加 `-k`。
- **限速**：单线程、间隔 ≥1s，避免被 WAF 封掉（并发枚举会把后续验证一起打没）。

## 5) 与已有知识的关系
本条与 `thinkphp-精确版本与绝对路径识别-异常页法`（id=1）是同一数据面（异常页 → 版本 + 绝对路径），差异在于**触发面**：id=1 需要请求不存在的控制器/模板（如 `/User`、`?g=&m=&a=`），本条直接拿站内已存在的后台模板静态路径撞 PATH_INFO 路由，零猜测，并附带 `/Tpl/...` → 302 的对照判据。