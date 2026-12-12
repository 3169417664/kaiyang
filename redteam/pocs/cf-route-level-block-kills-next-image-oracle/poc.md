# /_next/image 相对路径 oracle 被 CF 路由级封堵（负面情报）

## 背景
曾用 `GET /_next/image?url=<相对路径>&w=64&q=75` 做源站路径存在性侧信道，映射表：
- 400/43 「The requested resource isn't a valid image.」= 上游 2xx 非图片（路径存在）
- 400/54 「"url" parameter is valid but image type is not allowed」= 上游 2xx 非图片
- 404/57 = 上游 404（不存在）
- 500/57 = 上游 3xx/5xx（路由存在）
- 405/57 = 上游 405

## 2026-11-13 复测：全灭
| 变体 | 结果 |
|---|---|
| `/_next/image`（无参数） | 403 / 4548B / server:cloudflare |
| `?url=%2Frobots.txt&w=64&q=75` | 403 / 4548B |
| `?url=%2Ffavicon.ico&w=64&q=75`（当年 200/13125B 真实 ICO） | 403 / 4548B |
| `?url=%2Fapi%2Fzzz-nonexistent`（当年 404/57） | 403 / 4548B |
| `?url=%2Frobots.txt`（无 w/q） | 403 / 4548B |
| `?url=%252Frobots.txt&w=64&q=75`（双编码） | 403 / 4548B |

## 判据要点
1. **不带任何参数的 /_next/image 也 403** ⇒ 拦截点在该路由本身（CF 按 URI 匹配的自定义规则/WAF），不在 url 参数内容上。参数层变形（换编码/加减参数/大小写）全部无效。
2. 各发 body 恒 4548B，md5 因内嵌 ray id 而不同 —— 长度差为 0，**不能当信号**。
3. 存在档与不存在档零交叉 ⇒ 判别力归零。

## 替代信道
- `/_next/data/<buildId>/*`（需先取 buildId）
- CF 侧软 404 与业务页的字节数差分（本例软 404 为 86975–86980B HTML，窗口窄）
- 转同机其它应用端口侧翼

## 检测/验证命令
```
curl -k --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://24sub.com/_next/image"
# 403 4548 → 该 oracle 已死
```