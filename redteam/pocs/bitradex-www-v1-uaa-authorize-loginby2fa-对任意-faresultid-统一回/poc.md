## 实测矩阵（2026-11-11，单会话、间隔 18s、零凭据）

| # | 请求 | 回包 |
|---|---|---|
| 0 | GET /v1/app/public/ip/check | 200 / 67B `{"code":0,"msg":"success","msgInfo":[],"data":1,"ts":...}` |
| 1 | GET /v1/uaa/authorize/loginBy2Fa/b909f85ed7889e909005dbd392751546 | 200 / 199B `{"code":1302,"msg":"当前操作已超时请重新开始您的流程","msgInfo":{"template":"...","args":null,"code":null},"data":null}` |
| 2 | GET /v1/uaa/authorize/loginBy2Fa/44b18a2141a97f8f9732a15a7fa9da6f | 同上逐字节同构 |
| 3 | GET /v1/uaa/authorize/loginBy2Fa/1 | 同上逐字节同构 |
| 4 | GET /v1/uaa/authorize/token/revoke | 200 / 92B `{"code":401,"msg":"Token expire.",...}` |
| 5 | POST /v1/uaa/authorize/token/revoke `{}` | 200 / 92B 同上 |

## 判读
- loginBy2Fa 与 revoke 的鉴权分层不同：revoke 是 token 前置（401），loginBy2Fa 先解析 faResultId 记录、失败才回 1302。说明 faResultId 本身即凭证，且服务端对其做了记录/TTL 校验。
- 三发（32hex/另一 32hex/短值）回包完全同构 → 无「存在/不存在/格式」差异，不能当枚举 oracle。
- 无 data、无 accessToken、无用户标识 → 该面不能匿名铸造会话。
- 前端语义：loginBy2Fa 成功后 `d.SessionStorage.set("token", l.accessToken)` 并 `Axios.setHeader({token, Authorization:"Bearer "+accessToken})`，即它是登录链的 token 发放点，价值高但需真实 faResultId。

## 产物
/opt/artex/data/tasks/266/i35711/20261111-1503*_*.txt、20261111-1506*_*.txt、run35711.py、run35711b.py