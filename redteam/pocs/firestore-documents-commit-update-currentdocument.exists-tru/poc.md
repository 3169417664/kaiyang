# 错误预言机
匿名（无 Authorization 头）请求：
POST https://firestore.googleapis.com/v1/projects/<PID>/databases/(default)/documents:commit?key=<KEY>
{"writes":[{"update":{"name":"projects/<PID>/databases/(default)/documents/<coll>/<nonexistent-id>","fields":{...}},"updateMask":{"fieldPaths":[...]},"currentDocument":{"exists":true}}]}
→ 403 PERMISSION_DENIED  **不能**推出「该集合禁止匿名 create」。

# 反例（同目标同集合同字段集）
POST .../documents/system_errors?documentId=<id>  （无 Authorization）
→ 200 {"name":".../system_errors/<id>"} 并落库。

# 正确做法
1) 用真实 create（POST /documents/<coll>?documentId=<marker>）逐集合实测，字段必须取自 bundle 原文的写入调用（有集合带字段白名单，随便塞一个 probe 字段会 403 造成假阴性）。
2) 需要「预检」时用 commit + currentDocument.exists=false（create 语义），但注意 batchWrite 的创建不适用（本目标匿名 batchWrite create=403，commit exists=false=200）。
3) 只读判定仍用「不存在 docId 的 GET 404 vs 403」差分。
4) 注意：commit update+exists=true 对**已存在**文档是 update 语义，可用来测改权限，但不能测建权限。

# 本目标附带结论
匿名写矩阵（15 集合）仅 system_errors 可 create（200）；其余 login_history/trades/deposits/withdrawals/verifications/balance_history/users/settings/contacts/transfers/earnSubscriptions/messages/banned/system_notifications 全部 403（匿名与普通 token 同形）；匿名对 system_errors 已有文档 PATCH/DELETE/commit-update/batchWrite-update 全 403；settings 匿名 no-op PATCH 403。