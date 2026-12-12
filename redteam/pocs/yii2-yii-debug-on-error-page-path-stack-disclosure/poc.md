# Yii2 YII_DEBUG 误开：异常页回显绝对路径 / 控制器-视图 / 栈

实例：https://9-bill.com（由同生态 youtogame.com 的 CSP 头里的 host 线索发现）
来源：task#244 / finding_id=3291（confirmed，medium）

## 1. 前置
- 零账号 / 零 Cookie；`curl -sk --noproxy '*'`；桌面 UA，串行 ≥2s。
- 目标是 Yii2：`/_debug`、`/site/login`、`/api/*` 任一异常响应出现 `yii\base\...Exception` 或 `#0 /path/to/vendor/yiisoft/yii2/...` 即确认。

## 2. 判活 + 取路径（两步）
```bash
# ① 触发一次异常（错方法 / 缺参数 / 不存在动作）
curl -sk --noproxy '*' -D- "https://9-bill.com/api/site/not-exist-<rand>" -o api_err.html
curl -sk --noproxy '*' -D- "https://9-bill.com/site/login" -o login.html

# ② 从错误页里捞信息
grep -oE '/var/www/[A-Za-z0-9_./-]+' api_err.html login.html | sort -u
grep -oE 'yii\\\\[a-z\\\\]+|InvalidParamException|UnknownPropertyException|yii\\\\base\\\\[A-Za-z]+' api_err.html
grep -oE 'app\\\\[a-z]+\\\\[a-z]+\\\\[A-Za-z]+(Controller|Action)' api_err.html | sort -u
```
实测命中：
- `/var/www/html/9-bill/`（站点根绝对路径）
- `app\controllers\...` / `app\views\...` 视图与控制器类名
- Yii2 完整调用栈（`#0 /var/www/html/9-bill/vendor/yiisoft/yii2/...`）
- 异常类名（InvalidParamException / UnknownPropertyException 等）

## 3. 判据
1. HTTP 5xx **且** body 是 Yii2 资源管理器错误页（含 `yii\` 命名空间、`#0` 栈帧），不是 nginx 502/404 页。
2. 页面出现**服务端绝对路径**（`/var/www/html/9-bill/`）→ 确认 `YII_DEBUG=true` 且 `YII_ENV=dev`（生产 `YII_DEBUG=false` 只回 "An internal server error occurred."）。
3. 出现控制器/视图全限定名 → 可反推代码结构与后续 LFI/模板/反序列化审计入口。
4. 阴性对照：请求一个确实存在的正常页 → 200 且无调试页；`/_debug` 若 404 说明 debug 模块未挂载但 `YII_DEBUG` 仍可能为 true（以错误页为准）。

## 4. 失败排查
| 现象 | 内容 |
|---|---|
| 只有 "An internal server error occurred." | `YII_DEBUG=false`，本条不成立 |
| 502/504 + nginx 页 | 打到了前置代理，换入口（/api、/site/login）或换 Host |
| 200 + 正常页 | 该路由没抛异常，换不存在 action / 非法参数再试 |
| 有栈但无绝对路径 | 框架版本高且开了路径脱敏，仍有类名/栈价值 |

## 5. 影响与边界（如实）
- 成立：未认证可读站点绝对路径、Yii2 版本线索、控制器/视图类名、完整异常栈 —— 为后续本地文件包含、模板/视图注入、反序列化点定位、`runtime/` 日志路径猜测提供直接输入。
- 不成立：本条**不含**代码执行或文件读取，仅信息泄露；是否可进一步升级取决于后续审计（本次未做）。
- 通用性：任何 Yii2 站先打一发 `/site/login` + 一个不存在 action，5 秒内即可判定 `YII_DEBUG` 是否误开；同类框架（Laravel Ignition、ThinkPHP debug、Django DEBUG=True）判据同理。