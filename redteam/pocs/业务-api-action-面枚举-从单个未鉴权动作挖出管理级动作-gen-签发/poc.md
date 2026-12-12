## 判据
对已知存在鉴权缺失的业务接口（如 /api/license、/api/user 这类 action 分发型接口），枚举 action 候选名，按回显分类：
- 「未知动作」= 无效名
- 参数错误/业务回显 = **有效名**（逐个跟进其参数面）

## 候选词表（实测有效命中率）
test, list, status, gen, generate, deactivate, unbind, bind, check, info, remote_activate, local_deactivate, revoke, cards

## 实测案例（jnd28.online）
POST /api/license {"action":"test"} -> {"ok":false,"error":"未知动作"}（无效）
POST /api/license {"action":"gen"}  -> {"ok":true,"codes":["TGFT-..."]}（管理级动作，未鉴权）

## 坑
- 批量参数名要逐个试：count/n/num/size 中可能只有一个生效（本例 n 生效，count/num 被静默忽略仍返回 1 张）。
- 枚举动作名本身无副作用，但对有效动作发请求可能改变全局状态，跟进参数面前先记 state 快照，测完恢复。
