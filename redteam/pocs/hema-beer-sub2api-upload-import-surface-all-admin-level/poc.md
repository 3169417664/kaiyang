# sub2api fork 上传/导入面静态清点（file-upload 视角）

## 前置条件
- 目标为 sub2api 系（hema.beer 为 0.2.20-hema.1 fork），SPA chunk 已下载（index-*.js + ~54 chunks）
- 一个普通用户 JWT（用于验证 RBAC 拦截）
- 注意：该站限速极紧，login 连续 12+ 次（间隔 8-10s 至 60s/120s）全 429 rate_limit_exceeded，取 token 需耐心或错峰

## 静态清点方法（复现命令）
```bash
# 在 SPA chunk 目录下找全部上传/导入端点
grep -oE 'new FormData|"/admin/[^"]*"' index-*.js
```
命中关键函数（插件上传）：
```js
// $m 函数
const t = new FormData;
t.append("plugin", e);
n.post("/admin/plugins/upload", t, {headers:{"Content-Type":"multipart/form-data"}, timeout:12e4})
```

## 清点结果：全部上传/导入端点均为 admin 级
| 端点 | 说明 |
|---|---|
| POST /api/v1/admin/plugins/upload | multipart 字段 `plugin`，插件 zip，最接近 RCE 原语 |
| POST /api/v1/admin/accounts/data | 账号批量导入 |
| POST /api/v1/admin/accounts/import/codex-session | codex-session 导入 |
| POST /api/v1/admin/proxies/data | 代理导入 |
| /api/v1/admin/backups* | 备份系列（restore/download-url/s3-config/image-storage） |
| /api/v1/admin/data-management/* | 数据管理系列 |
| site_logo 图片上传组件（Pa） | 仅在 SettingsView admin 界面使用 |

用户级路由（/api/v1/user/*、/api/v1/keys、/api/v1/auth/*）不含任何上传/导入端点，仅 suggested_avatar_url 回显字段（非上传功能）。

## RBAC 验证请求（拿到 user JWT 后判据）
```bash
# 1) 插件上传口
curl -sk -X POST 'https://TARGET/api/v1/admin/plugins/upload' \
  -H 'Authorization: Bearer <user JWT>' \
  -F 'plugin=@evil.zip'
# 预期 403 Admin access required（若 200 = RBAC 绕过 + 文件上传命中，本结论作废）

# 2) 账号导入口
curl -sk -X POST 'https://TARGET/api/v1/admin/accounts/data' \
  -H 'Authorization: Bearer <user JWT>' -H 'Content-Type: application/json' \
  -d '{"data":[...],"skip_default_group_bind":true}'
# 同上判 RBAC
```

## 判据
- user JWT 打 /admin/* 上传/导入端点 → 403 Admin access required = 结论成立（无用户可达上传面，payload 投放线需先有 RBAC 绕过）
- 返回非 403 且接受 multipart = 结论作废，立即转入 RBAC 绕过 + 上传利用

## 失败时的常见原因
1. 429 rate_limit_exceeded：限速极紧，login 拿 JWT 就可能卡住——拉长间隔（60s/120s+）或错峰
2. curl 全 000/超时：出口代理中断（本机需 unset 代理直连）
3. 相关负面链：JWT 伪造四件套全阴（见 hema-beer-sub2api-jwt-forgery-quad-negative）、插件签名硬门禁（见 sub2api-0.2.x 插件机制条目，未签名 .s2plugin 一律 400）——即使绕过 RBAC，上传线还有签名门槛

## 证伪条件
拿到 user JWT 后 /admin/plugins/upload 返回非 403 且接受 multipart。