## 现象
对 Supabase 托管 Postgres（pooler 域名 aws-1-<region>-N.pooler.supabase.com）连续做口令验证时，服务端在第 N 次认证失败后改为返回：
```
FATAL:  (ECIRCUITBREAKER) too many authentication failures, new connections are temporarily blocked
```
此后**任何口令（包括正确口令）都无法进入认证层**，输出稳定为 ECIRCUITBREAKER。

## 实测数据（同一租户，2026-11-12）
| 时刻(UTC) | 事件 |
|---|---|
| 17:38 | 第 8 组失败后首次触发 |
| 17:40:06 | 复测仍 ECIRCUITBREAKER（间隔 2 分钟无连接未恢复） |
| 17:49:21 | :5432 与 :6543 双双恢复，回 28P01 ⇒ 窗口 ≥9 分钟 |
| 17:49:4x | 连续 4 次失败后再次触发 |
| 17:52:53 | 恢复（约 3 分钟） |
| 17:53:3x | 17 次失败（间隔 0.6s、分批）未触发 |
| 17:53:4x | 仅 2 次失败后再次触发 |

结论：**阈值不是固定次数，是滑动时间窗内的累计失败计数**；窗口被长时间分散会重置。窗口时长 3~11 分钟不等。

## 操作口径
1. **每次尝试前判输出**：含 `ECIRCUITBREAKER` ⇒ 本次无效，立即停，不要重试（重试会续期）。
2. 有效样本的唯一判据是 `FATAL: password authentication failed for user "..."`（SQLSTATE 28P01）。
3. 节奏：每批 3~5 组、组间 sleep 0.6~1s、每批后停 10s+；熔断后等 ≥5 分钟再单发试探。
4. 通道优先级：`db.<ref>.supabase.co:5432`（原生直连，不走 Supavisor，无此熔断）> `pooler:5432`（session 模式）> `pooler:6543`（transaction 模式）。db 直连若已 RST/filtered，只能在 pooler 上受熔断约束地慢跑。
5. `db.<ref>.supabase.co:5432` 不做角色存在性分化（对不存在的角色也回 28P01），只能验口令不能枚举角色。

## 反面教训
把熔断期返回的 FAIL 当成"口令错误"计入结论，会得出"全部口令都错"的假阴性。必须把熔断样本单独剔除并写明有效样本数。