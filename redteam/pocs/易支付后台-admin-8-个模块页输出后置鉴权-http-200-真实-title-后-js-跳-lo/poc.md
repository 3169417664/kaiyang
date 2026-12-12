# 易支付后台 /admin/ 输出后置鉴权（200 + 真实 title，但零业务数据）

## 1. 前置

- 目标为彩虹易支付（epay）系 PHP 面板，`/admin/` 路径存在。
- **零** Cookie / 零账号 / 零 Authorization。
- `curl -k --noproxy '*'` 直连；串行 ≥2s。
- 已标定该站自定义 404 基线（本族常见形态：未部署路径返回 200 + 固定小页面，不要用状态码判"不存在"）。

## 2. 请求

```bash
H='https://<epay-host>'; UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/131.0.0.0'
C=(--noproxy '*' -k -sS -m 20 -A "$UA")

# 8 个真实后台模块页
for p in "" order/list.php order/settle.php channel/list.php money/list.php loginlog/list.php user/group.php user/groupbuy.php; do
  curl "${C[@]}" "$H/admin/$p" -o "adm_$(echo $p | tr '/' '_').html" \
       -w "$p -> %{http_code} %{size_download}B\n"; sleep 2
done

# 关键对照：模板路由是否存在
curl "${C[@]}" "$H/admin/ajax.php" -w '\n%{http_code} %{size_download}B\n'
for p in index.php login.php main.php welcome.php home.php system.php config.php pay.php order.php user.php agent.php merchant.php settle.php money.php log.php admin.php test.php api.php ajax.php; do
  curl "${C[@]}" -o /dev/null -w "$p %{http_code} %{size_download}B\n" "$H/admin/$p"; sleep 1.2
done
```

## 3. 判据

1. 8 个模块页全部 **HTTP 200**，且 body 中含真实 `<title>`：
   - `/admin/` → 支付管理中心（约 2261B）
   - 订单列表 / 批量结算 / 支付通道 / 资金明细 / 登录日志 → 各约 2255B
   - 用户组购买设置 → 约 2264B
2. 页面内联脚本含 `window.location.href='./login.php'` → **鉴权在响应输出之后**，不是 302/401 的前置拦截。
3. **零业务数据判据（最重要）**：剥离 `<title>` 与 Cloudflare 注入脚本后，8 页 body 的 `sha256[:16]` **恒为 `5176c9c9221b1a53`**；
   `grep -c -E '<table|<form|<input|<tr|<td|datagrid|tbody'` = **0**。
   → 8 个页面只是同一张空白壳，模块名差异仅体现在 title，没有任何列表/表单/记录。
4. `/admin/ajax.php` → 200 / 1188B，仅跳转页。
5. 19 个通用 epay 页名（`index.php`/`main.php`/`welcome.php`/`home.php`/...）→ **404 / 23B「Template file not found」**，说明不是 catch-all 兜底，而是模板路由确实未部署。
6. 若拿到的 200 页面里出现表格/表单/记录字段 → 该实例是真暴露，应按"后台未授权访问"升级，不适用本条。

## 4. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| body 哈希每次不同 | Cloudflare 注入的脚本/时间戳变化；先剥 `<title>` 与已知注入块再算 |
| 页面 302 到 login.php | 该实例是前置鉴权重定向，不是本条形态 |
| 200 但 body 很大且含表格 | 真的未授权后台，立即按高危处理 |
| 8 页字节数差异大 | 皮肤/版本不同；判据用"无 table/form 且 body 同构"，不是死数字节 |
| 全部 404/23B | `/admin/` 未部署或路径改名；从登录页/前端 bundle 反推真实后台前缀 |
| 走代理页面被改写 | `--noproxy '*'` 直连复测 |

## 5. 影响

- 泄露后台模块清单（支付管理/订单/结算/通道/资金/日志/用户组）与产品指纹，可辅助后续针对性口令/验证码测试。
- **不泄露任何业务数据、无表单、无 CSRF token、无可提交端点**，不构成后台未授权访问。
- 定 low（info-expose）。

## 6. 边界

- 未尝试登录、未提交任何后台表单。
- 结论必须写成"输出后置鉴权 + 零业务数据"，不得写成"后台可访问"。