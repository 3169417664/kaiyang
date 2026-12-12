## 判据速查（本次实测）
1) 取版本：GET /api/v1/public/config → data.app_version（cn.smone.me = v1.5.2）
2) 取上游 tag 树与 main HEAD（codeload tar.gz 比 api.github.com 稳），diff internal/
3) 从 v1.5.2(tag c8144b2b,2026-11-02) 到 HEAD(f85bb4eb,2026-11-10) 共 34 个提交，安全相关仅 5：
   - 22c20eea67 公开发信接口不再接受 change_email_old/new（唯一匿名可达）
   - 60747eee22 upstream/orders 幂等键 Redis 锁
   - aebb03a275 发货事务内复核订单 paid 状态
   - 7a773bb68a 退款后上游交付回调不再发货
   - f85bb4eb57 operations 角色补 /admin/users 权限
4) 基线判据（两个互相独立、都零成本）：
   - POST /api/v1/auth/send-verify-code {"email":"<已注册邮箱>","purpose":"change_email_new"} → 400「验证码用途无效」= 含修复；若 200/success = 缺修复（会向任意邮箱发信）
   - GET /api/v1/me/product-prices（HEAD 独有路由）带买家 JWT → 200 success = 基线≥HEAD；404 = 仍是 tag 树
5) 对照必须有：purpose=register 对已注册邮箱返回 400「邮箱已注册」，证明端点/发信开关正常，拒绝是用途级。

## 结论
cn.smone.me：缺失安全修复=0（匿名面），按 v1.5.2 tag 找 Nday 无效；剩余 3 条修复在 channel/upstream 凭据与 admin JWT 之后。