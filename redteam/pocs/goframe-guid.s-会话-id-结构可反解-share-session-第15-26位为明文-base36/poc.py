# GoFrame guid.S() 会话 ID 结构可反解（share-session，有效熵 15.51bit）

> 本条目已用两轮独立实测校正（原投喂材料中有两处失真，见第六节），下述判据以本轮 12/12 同响应配对样本为准。

## 一、结论

GoFrame 的 `guid.S(data ...)` 生成的 32 字符 ID 是**分段拼接**，不是单一随机串：

| 0-based 下标 | 内容 | 长度 | 性质 |
|---|---|---|---|
| `b[0:7]`   | 第一段 SDBM hash | 7 | 由传入 data 决定；同一账号连续请求间也变化 |
| `b[7:14]`  | 第二段 SDBM hash | 7 | 同上；实测同一窗口内常为同一常量（如 `y9d3pn`） |
| `b[14:26]` | **base36(time.Now().UnixNano())** | 12 | **明文签发时刻，纳秒精度（本轮核心实证）** |
| `b[26:29]` | 进程内序号 | 3 | 单调不减；步长随后台并发流量变化，非固定 |
| `b[29:32]` | crypto/rand（grand_buffer.go 取 crypto/rand） | 3 | 唯一不可推导段 |

- 名义空间：`36^32 = 2^165.44` bit
- 可推导：29 字符
- 真实随机：`36^3 = 46656 = 2^15.51` bit
- 虚高：**149.9 bit**

两类后果：
1. **时序/隐私泄露**：任何人拿到一个会话 ID，即可解出该会话的精确签发时刻（纳秒）。跨会话、跨历史样本全部成立。
2. **可预测性收敛**：一旦另有旁路确定签发时刻（访问日志、SMTP 收信时间、同批次下发、邮件时间戳），候选空间从 2^165 坍缩到 `2^15.5 × 时间不确定度`。

## 二、为什么是"信息泄露"而不是"认证绕过"

服务端对会话 ID 做**精确字符串匹配**。把时间戳段改成另一个"合理时刻"、或篡改任意一位，都认证失败（实测 47B `{"code":-1,"msg":"认证失败，重新登陆"}`）。因此：
- 不可写成"会话伪造 / 账号接管"；
- 只能写成"ID 有效熵远低于名义值 + 签发时刻明文可解"。

## 三、复现步骤

### 前置

- 目标 `Server: GoFrame HTTP Server`，会话 ID 为 32 位 `[0-9a-z]`（本例 Cookie 名 `share-session`，`:38300` 的 `/frontend-api/*`，明文 HTTP）
- 一个**自建**可用账号（不要用他人账号）
- `curl` + `python3`；必须 `--noproxy '*'` 直连
- 串行间隔 ≥3s

### 1) 一次请求内同时取 SID 与签发时刻

```bash
curl -sS --noproxy '*' -D hdrs.txt -o body.txt \
  -X POST "http://<TARGET>:<PORT>/frontend-api/login" \
  -H 'Content-Type: application/json' \
  -H "Origin: http://<TARGET>:<PORT>" \
  --data-binary '{"userToken":"<自建账号>","password":"<REDACTED>","token":""}'
grep -iE '^(date:|set-cookie: *share-session=)' hdrs.txt
```

实测回显（本条目样本，已脱敏）：

```
HTTP/1.1 200 OK
Server: GoFrame HTTP Server
Set-Cookie: share-session=1m0ruuw1ht0gcrdmtn3nmbv07iuu02vh; Path=/; Expires=Sat, 14 Nov 2026 00:00:46 GMT; HttpOnly
Date: Fri, 13 Nov 2026 00:00:46 GMT
{"code":1,"msg":"登陆成功"}
```

### 2) 结构解码（核心判据）

```bash
python3 goframe_guid_s_session_entropy.py decode 1m0ruuw1ht0gcrdmtn3nmbv07iuu02vh
```

```
unix_nano          1794528046410778062
issue_time_utc     2026-11-13T00:00:46.410778+00:00     <-- 与 Date: 00:00:46 GMT 同秒
seq                39960
rand3              2vh
```

判据：解出的 UTC 与 `Date` 头**同秒**，且亚秒部分是自然的纳秒值。若解出 1970 / 2100+ 之类荒谬年份，说明不是 guid.S 结构，立即停手。

### 3) 序号段单调（辅助约束，别当固定步长）

```bash
for i in 1 2 3; do
  curl -sS --noproxy '*' -D - -o /dev/null -X POST "http://<TARGET>:<PORT>/frontend-api/login" \
    -H 'Content-Type: application/json' \
    --data-binary '{"userToken":"<自建账号>","password":"<REDACTED>","token":""}' \
    | grep -io 'share-session=[0-9a-z]*'
  sleep 3
done
```

实测序号序列（同一实例、同一窗口）：

```
39960 -> 40032 -> 40104 -> 40176 ->(35s 间隔) 40284 -> 40356 -> 40428 -> 40500 -> 40572 -> 40644 -> 40716 -> 40788
步长：+72（3s 间隔）、+108（35s 间隔）       原投喂材料另一轮为 +2（3.3s 间隔）
```

结论：**单调不减成立，步长不固定**（进程级全局计数器，受后台并发调用影响）。另一个实测细节：12/12 样本的 `b[26:29]` 末位字符恒为 `0`（数值均为 36 的整数倍），即该段有效取值仅约 36^2=1296 种，比名义 46656 更窄。

### 4) 阴性对照（必做）

```bash
# 篡改一位
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  -H 'Cookie: share-session=1m0ruuw1ht0gcrdmtn3nmbv07iuu02vX' \
  "http://<TARGET>:<PORT>/frontend-api/getme"
#  → 200 47   （{"code":-1,"msg":"认证失败，重新登陆"}）

# 原样
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  -H 'Cookie: share-session=1m0ruuw1ht0gcrdmtn3nmbv07iuu02vh' \
  "http://<TARGET>:<PORT>/frontend-api/getme"
#  → 200 3170 （{"code":1,"data":{...}}）
```

字节数可分即证明 handler 真在查会话表并做精确匹配：**熵低 ≠ 能直接登入**。

## 四、熵核算

```
名义：36^32 = 2^165.44 bit
可推导：7 + 7 + 12 + 3 = 29 字符
唯一随机：b[29:32] = 36^3 = 46656 = 2^15.51 bit
虚高：165.44 - 15.51 = 149.9 bit
```

## 五、局限与定级（别夸大）

- 精确命中须知签发时刻到**纳秒**。只知秒级/毫秒级则候选量 10^6~10^9，不足以直接爆破 → 本条定级 **low**。
- 有价值的三类组合场景：
  1. 旁路给出精确签发时刻（应用/网关访问日志、SMTP 收信时间、密码重置邮件时间戳）；
  2. 服务端无登录失败频控（本例**未测**频控，不要默认成立）；
  3. `guid.S()` 被用于**非会话**场景（重置 token、邀请码、订单号、上传对象键）——那类场景通常没有会话表的二次强校验，价值更高，值得单独验证。
- 反向价值（阴性情报）：若目标 32 位 ID 解不出合理时间戳，就不要用"时间戳内嵌"思路收敛爆破面，尽早换路。

## 六、常见坑（按此顺序排查）

1. **把不同响应的 `Date` 与 `Set-Cookie` 配对** —— 最容易的误判来源。本条目投喂材料的示例 SID 解码为 `2026-11-12 23:50:23.409Z`，而其标注的 `Date` 是 `23:38:23 GMT`，差 720 秒，显然来自两次不同请求。复现时**必须**在同一个响应里抓 `Date` 与 `Set-Cookie`。
2. **走平台 mitm 代理** → 响应被改写或 TLS EOF，得到假阴性。必须 `curl --noproxy '*'` / `requests trust_env=False`。
3. **打错入口**：主站前端域（如 `https://code.<domain>/`）与同源后端 `:38300` 不是一回事；前端域直打 `/frontend-api/*` 多为 SPA 404。
4. **协议填错**：该族高位端口是**明文 HTTP**，用 `https://` 会握手失败。
5. **只数字符长度就下结论**：32 位 ≠ 165bit，必须实际解码 `[14:26]` 并与真实时间比对。
6. **跨进程/跨实例比较序号**：重启后计数器重置；负载不同步长也不同，会得出"不单调"的错误结论。
7. **拿别人的会话 ID 做样本**：只用自建账号。

## 七、解码脚本

```python
#!/usr/bin/env python3
# goframe_guid_s_session_entropy.py
# 用法: python3 goframe_guid_s_session_entropy.py decode <32位SID>
#       python3 goframe_guid_s_session_entropy.py entropy

D = '0123456789abcdefghijklmnopqrstuvwxyz'

def b36(s: str) -> int:
    n = 0
    for c in s:
        n = n * 36 + D.index(c)
    return n

def decode(sid: str) -> dict:
    sid = sid.strip().lower()
    assert len(sid) == 32, f'长度不是 32: {len(sid)}'
    nano = b36(sid[14:26])
    seq = b36(sid[26:29])
    import datetime
    ts = datetime.datetime.fromtimestamp(nano / 1e9, datetime.timezone.utc)
    return {
        'hash1': sid[0:7],
        'hash2': sid[7:14],
        'unix_nano': nano,
        'issue_time_utc': ts.isoformat(timespec='microseconds'),
        'seq': seq,
        'seq_mod36': seq % 36,          # 实测样本恒为 0
        'rand3': sid[29:32],
        'rand_entropy_bits': 3 * 5.169925,
    }

if __name__ == '__main__':
    import sys, math
    if len(sys.argv) >= 3 and sys.argv[1] == 'decode':
        d = decode(sys.argv[2])
        for k, v in d.items():
            print(f'{k:18s} {v}')
        print('\n判据: issue_time_utc 应与同一响应 Date 头同秒')
    elif len(sys.argv) >= 2 and sys.argv[1] == 'entropy':
        print('名义 36^32 = 2^%.2f bit' % (32 * math.log2(36)))
        print('真实 36^3  = 2^%.2f bit' % (3 * math.log2(36)))
    else:
        print(__doc__)
```

## 八、实测记录（脱敏）

**第一轮（原 finding 3450）**：2026-11-12 23:24–23:46 UTC，自建账号，`--noproxy '*'` 直连。17 个新签发 + 5 个跨 2 天历史 ID 共 22/22 解码命中真实签发时刻。

**第二轮（本条校正轮）**：2026-11-13 00:00–00:03 UTC，同实例，12 发串行，**12/12 同响应配对命中**：

```
1m0ruuw1ht0gcrdmtn3nmbv07iuu02vh  decode=00:00:46.410778  Date=00:00:46  seq=39960
1sczj7n1y9d3pndmtn3v1qgvluuw01oz  decode=00:01:02.579782  Date=00:01:02  seq=40032
1sd0xtw1y9d3pndmtn3wg3ej0zuy0v8u  decode=00:01:05.624816  Date=00:01:05  seq=40104
1sd3r221y9d3pndmtn3xug54btv00fnq  decode=00:01:08.669521  Date=00:01:08  seq=40176
bmwfw801y9d3pndmtn4dphnv81v30odn  decode=00:01:43.198262  Date=00:01:43  seq=40284
5k698a01y9d3pndmtn4ghm2hbtv503jh  decode=00:01:49.252280  Date=00:01:49  seq=40356
brw5fg01y9d3pndmtn57g1qi2zv70if7  decode=00:02:47.930785  Date=00:02:47  seq=40428
1lxyi641y9d3pndmtn58uge42ov90239  decode=00:02:50.978710  Date=00:02:50  seq=40500
1xm2w011y9d3pndmtn5a94ijbvvb0lfk  decode=00:02:54.042536  Date=00:02:54  seq=40572
1xm5p8b1y9d3pndmtn5bnn8aouvd0wip  decode=00:02:57.097280  Date=00:02:57  seq=40644
1xw42be1y9d3pndmtn5d28wh0ovf023d  decode=00:03:00.156989  Date=00:03:00  seq=40716
1xw5gxr1y9d3pndmtn5egw5yr5vh0aiu  decode=00:03:03.219372  Date=00:03:03  seq=40788
```

对照：原 ID → 200/3170B 完整用户对象；篡改一位 → 200/47B 认证失败。响应头 `Server: GoFrame HTTP Server`；同响应还下发 `share-device=<32位hex>`（md5 形态，另议）。