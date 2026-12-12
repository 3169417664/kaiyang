# 结论（已实测证否）
- 未鉴权页面：`/getFound.php`（PUBLIC_ACCESS，返回已破解 hash + "\tFF"）、`/getHashlist.php`（返回未破解 hash；有 Assignment/Task 查询与 binary/WPA 分支）。
- 唯一闸门：`new QueryFilter(Agent::TOKEN, @$_GET['token'], "=")`，未命中 → `die("No access!")`（10 字节）。
- `QueryFilter::getQueryString()` 返回 `col = ?`；`ContainFilter::getQueryString()` 返回 `col IN (?,?…)`；`AbstractModelFactory::filter()` 用 `prepare()` + `execute($vals)` 绑定 —— 无拼接点，注入不成立。
- hashlists 参数：`explode(",", $_GET['hashlists'])` 后进 ContainFilter，同样参数化；且 token 校验在其之前，无 token 根本到不了该语句。
- token 生成：`src/inc/agentapi/model/RegisterAgentAction.php:66  $token = Util::randomString(10)`，字符集 62（a-zA-Z0-9）→ 62^10≈8.4e17，在线穷举不可行。
- migrations/install 的 SQL 只有 `INSERT INTO agentbinary`，没有预置 agent 行 → 无默认 token 可试。

# 线上行为指纹（可用于判断版本/机制）
- 无 token 或 token=（空）→ 200 / 10B `No access!`（前者走 `IS NULL` 分支，说明无 NULL token agent）。
- `token[]=a&token[]=b` → 500 / 0B 空体（PDO HY093 参数个数不匹配，display_errors 关闭）。
- `getFile.php` 无参/0/不存在 ID → `ERR1 - no file set` / `ERR2 - no file provided` / `ERR5 - file not found`，与该 tag 源码逐字一致；其 file 参数经 `intval()`，apiKey(30 位)/token 分支同参数化。

# 剩余可行路线（非注入）
1. 拿到任意 agent token（DB 读取、后台 agents 列表、日志/流量泄露）→ 直接 `getFound.php?token=<t>&hashlists=<id,...>` 拉全量 hash。
2. 有任意 Bearer/token 后再看 v2 通用过滤面：`src/inc/apiv2/common/AbstractBaseAPI.php:1335 new QueryFilter($remappedKey,...)`、`AbstractModelAPI.php:787/1665` 是动态列名/操作符处，属拿到凭证后的审计点。