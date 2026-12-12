# /hall/api/active/returnGold/giftRecv1：领取写面无认证前置门 + 领取态/奖励参数回吐

## 一句话

`returnGold`（返水）族领取动作 `giftRecv1` 在 handler 前没有会话/身份门：零凭据（或仅游客态）即可直达业务层，并且回包按"已领取/未满足条件/参数缺失"分叉，泄漏领取状态与奖励参数结构。**注意：本条是"面可达 + 状态可观测"，不构成本金/余额增量**——判定必须用写后回读资金接口做闭合（见第 5 步）。

## 前置条件

1. 目标为同族站群真网关：`/hall/api/*`，响应带 `X-Env-Go-Biz-Active-Server-V2: 0`。**不要打主站前端域**（会回 SPA 404/310B 假阴性）。
2. 密文通道（member 档）：`k2 = md5(session_key + uid)[:16]`，`AES-128-CBC / ZeroPadding`，`IV = "5421698523412578"`，裸 base64；头 `x-data-mode: chipher`、`token: <session_key>`、`siteCode: <n>`；`Content-Type: text/plain`。
3. 匿名档：从 `POST /hall/api/gohal/getSysInfo` 取静态 guest token（仅用于派生密钥，不是身份），`key = md5(token + md5(token))[2:18]`。
4. **必须直连**：`curl --noproxy '*'` / `requests(trust_env=False)`；走平台代理会 TLS EOF。

## 复现步骤

### 0) 加密辅助

```python
import hashlib, base64, json
from Crypto.Cipher import AES
IV = b'5421698523412578'
def k1(tok):  return hashlib.md5((tok + hashlib.md5(tok.encode()).hexdigest()).encode()).hexdigest()[2:18].encode()
def k2(sk, uid): return hashlib.md5((sk + str(uid)).encode()).hexdigest()[:16].encode()
def enc(obj, key):
    d = json.dumps(obj, separators=(',', ':')).encode()
    d += b'\x00' * (16 - len(d) % 16)
    return base64.b64encode(AES.new(key, AES.MODE_CBC, IV).encrypt(d)).decode()
```

### 1) 取静态 guest token（匿名档）

```bash
curl -sk --noproxy '*' -X POST "https://<api_domain>/hall/api/gohal/getSysInfo" \
  -H 'x-data-mode: plain' -H 'siteCode: 1565' -H 'currency: CNY' -H 'language: zh' -H 'platformType: web' \
  -H 'Content-Type: application/json' --data-binary '{}' -o sysinfo.txt
# → data.token
```

### 2) 空体打领取动作

```bash
POST /hall/api/active/returnGold/giftRecv1
# body = enc({}, key)
```

判据分档：
- `200` + `X-Env-Go-Biz-Active-Server-V2: 0` + 业务文案（如"该奖励已领取"／"参数错误"／字段级提示）→ **进入 handler**，认证前置门缺失成立；
- `404 / 9B "Not Found"` 且**无** X-Env 头 → 该 action 未挂载（负控，不是拦截）。

### 3) 身份档位移对照

同一动作换成正式会员会话（`accountType=2`、`token=session_key`、`k2` 派生）再打一次：
- 若从"试玩账号不能领取"（guest 档 41040）变为业务层文案 → 门是业务层身份判断，不是网关统一拦截。

### 4) 领取状态 oracle

用两档输入校准：
- 从未领取的账号 → 正常领取态；
- 已领取账号 → "已领取"分支。

判据：两态文案/错误码稳定可分 → 该接口是"某账号是否已领该奖励"的判定器（可批量判定，但不要真领）。

### 5) 资金闭合（决定定级，必做）

```bash
POST /hall/api/finance/user/accountTotal   body = enc({}, key)
```

写前写后各打一次，比对 16 项字段：
- **全部不变** → 本条定 low（面可达 + DTO/状态泄露）；
- **任一非零增量** → 立即停手，按上分/发钱链路 critical 重开。

## 常见失败原因

1. 打了主站前端域 → SPA 404，误判"接口不存在"。
2. `token` 头填随机假值 → 网关 410099 拦，且无 X-Env 头；该族部分站点要求**整字段删除**。
3. guest 档全部 41040 → 误判"无漏洞"；应换正式会员档看门位位移。
4. 没做写后回读就宣称"可领钱"——发放与否只能由 accountTotal 增量判定。

## 影响边界

坐实：handler 前无认证门、领取态与奖励参数可零凭据观测、guest/会员两档门位位移。不坐实：真实奖励入账、余额增加。与 kb#27560（active 写族总览）为同族条目，本条只补 `returnGold/giftRecv1` 这一叶。