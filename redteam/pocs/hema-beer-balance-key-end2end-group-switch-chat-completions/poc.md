# 有余额 key 端到端利用闭环（组切换后 /v1/chat/completions 真实 200 转发）

## 结论
经真实付款入账生成的有余额 key（本例 id=1000831，sk-20fc<REDACTED>ef0，账号 user_id=1146）不只「过余额门扣费」，而是端到端可用：切到健康上游组后 `/v1/chat/completions` 返回真实 HTTP 200 与模型输出。任务「拿到有余额的 key」目标完整达成。

## 前置条件
- 账号 JWT（本例 probe 账号 user_id=1146，balance=7 付费入账）
- 已生成的付费有余额 key（sk-…）
- GET /api/v1/groups/available（user JWT）拿真实组 id 列表

## 复现步骤（2026-11-11 02:22-02:24 +08 实测）

1) 确认余额与 key 状态：
```
GET /api/v1/auth/me   Authorization: Bearer <JWT>
→ {"data":{"balance":6.9999478,"total_recharged":7}}
```

2) 切换 key 的上游组（绕开故障组）：
```
PUT /api/v1/keys/<key_id>   Authorization: Bearer <JWT>
{"group_id":8}
→ {"code":0,"data":{"id":1000831,"group_id":8,"status":"active"}}
```

3) 用 key 实调（可直接粘贴）：
```
curl https://<target>/v1/chat/completions \
  -H "Authorization: Bearer sk-<REDACTED>" \
  -H "Content-Type: application/json" \
  -d '{"model":"deepseek-flash-1017","messages":[{"role":"user","content":"Reply with exactly: OK"}],"max_tokens":500}'
→ HTTP 200 {"choices":[{"finish_reason":"stop","message":{"content":"OK"}}],
  "model":"deepseek-v4-1-flash-261017","usage":{...计费字段}}
```

4) 验证扣费轨迹：7 → 6.99995603 → 6.99994780 → 6.99988817（每次调用 GET /auth/me 复核，balance 持续下降 = 真实计费）。

5) 列模型名（无需猜）：
```
GET /v1/models   Authorization: Bearer sk-<key>
→ deepseek-flash-1017 / claude-fable-5-1 / gpt-6-astra / glm-5.3-flashx
```

## 组健康矩阵（本目标实测）
| 组 | 模型 | 结果 |
|---|---|---|
| 8 | deepseek-flash-1017 | 200，content="OK" |
| 43 | glm-5.3-flashx | 200 正常回显 |
| 41 | claude-fable-5-1 | 503 No available accounts |
| 42 | gpt-6-astra | 503 Service temporarily unavailable |
| 44 | — | /v1/models 空 |
| 45（原组） | qwen3.8-max | 502/503（上游侧单组故障，非 key 问题） |

## 交付复核段（finding#194，2026-11-10 复验通过）
1) **账号余额**：GET /api/v1/auth/me → balance=6.99977796、total_recharged=7（入账持续有效，复核轮再扣两次，余额自 7 持续递减）。
2) **主通道（组8）**：key 1000831 (sk-20fc<REDACTED>ef0) 调 `deepseek-flash-1017` → HTTP 200，`content="OK"`，上游 model=deepseek-v4-1-flash-261017，usage={total_tokens:37}。
3) **备用通道（组43）**：独立 key 1000830 "g43" (sk-62ab<REDACTED>21ab8) 调 `glm-5.3-flashx` → HTTP 200 正常回显（reasoning_content + usage 计费字段）。
4) **模型枚举**：GET /v1/models 带组8 key 可列组内模型。

**关键细节：模型名与 key 的 group_id 绑定**——组8 的 key 打 glm-5.3-flashx 返回 404 model_not_found（不是 503）。跨模型需换对应组的 key，或用 JWT `PUT /api/v1/keys/{id}` 切组。排障时先看 404（组不匹配）还是 502/503（上游故障）。

**交付口径（OpenAI 兼容可直接粘贴）**：
```
Base URL: https://<target>/v1
API Key:  sk-<REDACTED>   (group 8,  deepseek-flash-1017)
          sk-<REDACTED> (group 43, glm-5.3-flashx)
curl https://<target>/v1/chat/completions -H "Authorization: Bearer sk-<REDACTED>" \
  -H "Content-Type: application/json" \
  -d '{"model":"deepseek-flash-1017","messages":[{"role":"user","content":"hi"}]}'
```

## 判据 / 失败排查
- 判据：HTTP 200 + choices[0].message.content 正常 + usage 字段 + balance 下降。
- 502/503 常见原因：上游单组故障（换 group_id 重试即可），**不是** key 失效。
- 404 model_not_found：模型不在该 key 的 group 内（组-模型绑定），换组或换对应组 key。
- 403 INSUFFICIENT_BALANCE：balance 归零或 key disabled（GET /auth/me 复核）。
- 证伪条件：balance 归零或 key 状态变 disabled 则失效——实测扣费持续、状态 active。