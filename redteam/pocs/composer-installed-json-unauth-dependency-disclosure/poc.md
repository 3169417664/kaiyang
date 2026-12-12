# /vendor/composer/installed.json 匿名可读 → 完整 Composer 依赖树泄露

## 1. 前置
- 零凭据；目标为 PHP + Composer 部署，且 web 层未 `deny vendor`。
- `curl -sk --noproxy '*'` 直连。

## 2. 请求
```bash
H='https://<host>'
curl -sk --noproxy '*' -D hdr.txt "$H/vendor/composer/installed.json" -o installed.json
wc -c installed.json; head -c 300 installed.json

# 旁证：vendor 目录索引是否也开着
curl -sk --noproxy '*' -o /dev/null -w 'vendor_dir=%{http_code}/%{size_download}\n' "$H/vendor/"
```

## 3. 判据
- 200 + `Content-Type: application/json`（也可能是 text/plain）+ 体积数万字节（实例 28015B）；
- JSON 顶层为 `packages` 数组，每项含 `name` / `version` / `require` / `dist` ⇒ **依赖名与精确版本全泄露**；
- 若 `/vendor/` 回 200 目录索引（autoindex 未关），可继续按目录枚举 `composer.lock`、`autoload_*.php`、第三方包自带的 test/demo/example 文件。

## 4. 影响
- 依赖精确版本（含 fork 名）→ 逐条对已知 CVE 做可达性判断，比盲目指纹准确得多；
- 目录索引与清单叠加，可定位 vendor 内"第三方包遗留的调试入口/示例上传页"这类非常规攻击面；
- 本身不直接提权，属 recon/信息面，定级 medium。

## 5. 常见失败原因
| 现象 | 原因 |
|---|---|
| 403 / 404 | nginx/apache 已 deny vendor，或站点非 Composer 部署（本条不成立） |
| 返回整页 HTML / SPA 兜底 | 静态文件不存在，被前端路由回退（不是被拦） |
| 200 但体积很小（几百字节） | 只有 autoload 文件，installed.json 被裁掉或路径不同（试 vendor/composer/composer/installed.json） |
| 拿到清单但版本是 dev-master | 分支依赖，须从前端 asset 或 composer.lock 二次确认实际提交 |

## 6. 后续动作
1. 抽出 name+version 列表 → 对 CVE 库做批量匹配；
2. 对候选包检查 vendor/<vendor>/<pkg>/ 下 README、test、example 是否可读（常带硬编码凭据或上传路由）；
3. 与同站其他暴露面（目录索引、debug 页）交叉，定位可直接触发的入口。