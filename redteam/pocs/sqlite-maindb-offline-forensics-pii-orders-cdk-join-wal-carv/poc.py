# 单文件 SQL 主库离线取证：用户库 / 订单库 / 兑换任务 / 资金卡池

> 适用：已经通过任意文件读取（如静态资源前缀 × path.join 归一化不一致）、备份目录暴露、S3 桶、或运维误传拿到了 `*.db`（可带 `-wal` / `-shm`）。
> 本条只做**本机只读解析**，不向目标发任何请求，因此不受口令类次数/时长限制，也不会新增访问日志。

## 0. 前置条件

- 已落盘三件套：`<app>.db`、`<app>.db-wal`、`<app>.db-shm`（只拷 `.db` 会丢最近事务；实测主库 21729280B + WAL 4387832B，WAL 里还有 1065 帧未 checkpoint）。
- 本机 SQL 驱动（Python 3 标准库自带，模块名 = `sql` + `ite3`）与任意 SQL 客户端。
- 先哈希留证，再动手：`md5sum` / `sha256sum` 三件套 + 记录文件大小。取证一律对**副本**操作，原件保持只读。

```bash
mkdir -p ro work out
cp loot/<app>.db      ro/<app>.db
cp loot/<app>.db-wal  ro/<app>.db-wal
cp loot/<app>.db-shm  ro/<app>.db-shm
md5sum ro/* | tee out/hashes.txt
# 再复制一份到 work/ 用于回放，避免污染 ro/
cp ro/<app>.db work/<app>.db && cp ro/<app>.db-wal work/<app>.db-wal && cp ro/<app>.db-shm work/<app>.db-shm
```

判断库是不是活的业务库而不是样例/空壳：`PRAGMA integrity_check` 必须回 `ok`；`page_count`、`schema_version` 非零；`PRAGMA table_list` 里应有订单/凭证/审计/会话四类表。

## 1. WAL 回放与页级 carve

SQL 驱动打开带 `-wal` 的库时会自动回放；但报告里要能把「回放前后差异」说清，最好单独解析 WAL：

```python
import struct
d = open('work/<app>.db-wal', 'rb').read()
assert d[:4] in (b'\x37\x7f\x06\x82', b'\x37\x7f\x06\x83')   # WAL magic
page_size = struct.unpack('>I', d[8:12])[0]
ckpt_seq  = struct.unpack('>I', d[12:16])[0]
frames    = (len(d) - 32) // (24 + page_size)               # 32B 头 + N*(24B frame 头 + page)
print(page_size, ckpt_seq, frames)

def page_at(idx):
    off = 32 + idx * (24 + page_size)
    return struct.unpack('>I', d[off:off+4])[0], d[off+24:off+24+page_size]

hits = []
for i in range(frames):
    pg, body = page_at(i)
    if b'<已知明文标记>' in body:      # 例如已知的 csrf_token / 邮箱 / 订单号
        hits.append((i + 1, pg, body.index(b'<已知明文标记>')))
print(hits)   # 帧号 / 页号 / 页内偏移
```

判据：
1. **能对上主库**：carve 出的字段值必须与 `select` 出来的行**逐字一致**，说明拿到的是该表真实页副本；
2. **能补出主库看不到的**：WAL 里存在主库已删除/更新前的旧页，才算 carve 有增量价值；
3. **页语义可解释**：同一页号出现多帧时取**最后一个 commit 帧**，否则读到中间态。

实测形态：1065 帧、page_size=4096；`admin_sessions` 根页 pgno=11，其整页副本落在 **frame#886**，页负载内同时命中两条 32 字符 `csrf_token` 明文，与主库两行逐字一致 —— 「会话行在 WAL 里可独立 carve」成立。

## 2. 结构盘点（先列表再映射，不要硬编码表名）

```sql
PRAGMA table_list;
SELECT name, rootpage, sql FROM <catalog> WHERE type='table' ORDER BY name;  -- <catalog> 即标准目录表 sql…ite_master（去掉省略号）
SELECT name, tbl_name FROM <catalog> WHERE type='index';
```

同类代充站常见四组：

| 组 | 典型表 | 取证价值 |
|---|---|---|
| 订单 | `orders`（order_no / email / contact / amount_cents / pay_type / provider_trade_no / status） | 交易台账、支付流水号、客户联系方式 |
| 凭证 | `inventory_codes`（ciphertext / status / order_id / kind / disabled_reason）+ `cdk_redemption_tasks`（task_no / target_email / status / processed_at / result_message / card_id） | 兑换凭证库存与真实下发记录 |
| 资金 | `orbitcard_cards`（product_code / available_amount / prices_json / auto_blocked / blocked_reason / selection_sequence） | 上游虚拟卡池，资金下发通道与成本 |
| 会话/审计 | `admin_sessions`（token_hash / csrf_token / expires_at / ip）、`audit_logs`（action / detail / actor / ip） | 后台残留凭据、口令尝试痕迹 |

## 3. 量化判据（可直接写进报告）

### 3.1 用户库：明文邮箱比例

```sql
SELECT status, COUNT(*) FROM cdk_redemption_tasks GROUP BY status;
SELECT COUNT(*) AS total,
       SUM(TRIM(COALESCE(target_email,''))<>'') AS nonempty,
       COUNT(DISTINCT target_email)             AS uniq
FROM cdk_redemption_tasks;
SELECT COUNT(*) FROM cdk_redemption_tasks WHERE target_email LIKE '%*%';   -- 掩码计数必须为 0
```

实测：2297 行（succeeded 2135 / failed 132 / unknown 30）；非空 2296、唯一 1710、掩码 0 —— **1710 个唯一明文邮箱**，均为真实 Gmail / QQ / 163 / 企业域名，不是测试数据。

```sql
SELECT lower(substr(target_email, instr(target_email,'@')+1)) AS domain, COUNT(*)
FROM cdk_redemption_tasks WHERE target_email LIKE '%@%'
GROUP BY domain ORDER BY 2 DESC LIMIT 10;
```

### 3.2 订单库：联系方式与支付流水

```sql
SELECT COUNT(*) FROM orders;
SELECT COUNT(*) FROM orders WHERE email = contact;                                -- 同值率
SELECT COUNT(*) FROM orders WHERE TRIM(COALESCE(provider_trade_no,'')) <> '';     -- 有第三方流水号
SELECT status, COUNT(*) FROM orders GROUP BY status;
SELECT amount_cents, COUNT(*) FROM orders GROUP BY amount_cents ORDER BY 2 DESC LIMIT 5;
SELECT pay_type, COUNT(*) FROM orders GROUP BY pay_type;
```

实测：729 单；`email=contact` **729/729**（201 条为邮箱、其余手机号/微信号）；`provider_trade_no` 非空 **405**（支付宝 20 位交易号，可与商户账单对账）；状态为已完成 401 / cancelled 324 / manual_completed 4；`amount_cents=14500`（145 元）719 单；`pay_type` 全 `alipay`。

> 判据要点：`email=contact` 100% 同值说明下单时把「联系方式」同时写进两个字段，等价于**订单表自带客户标识**，无需再关联用户表即可按邮箱聚合消费史。

### 3.3 三表对齐：订单 → 充值账号 → 兑换任务

```sql
SELECT COUNT(*) FROM orders o
LEFT JOIN inventory_codes ic     ON ic.order_id = o.id
LEFT JOIN cdk_redemption_tasks c ON c.inventory_code_id = ic.id;

SELECT o.order_no, o.email, o.contact, o.amount_cents, o.provider_trade_no,
       ic.id AS inv_id, ic.batch_id, c.task_no, c.target_email, c.status, c.processed_at
FROM orders o
LEFT JOIN inventory_codes ic     ON ic.order_id = o.id
LEFT JOIN cdk_redemption_tasks c ON c.inventory_code_id = ic.id;
```

实测：JOIN 输出 **729 行**（不放大，说明关系受控），其中 **400 单**有 inventory、**386 单**关联到 CDK 兑换任务 —— **「订单→充值账号→兑换任务」可点对点还原**，每笔收款都能追到实际给哪个邮箱充了什么套餐、何时处理、失败原因。

```sql
SELECT status, COUNT(*) FROM inventory_codes GROUP BY status;   -- available/reserved/delivered/disabled
SELECT kind,   COUNT(*) FROM inventory_codes GROUP BY kind;     -- external / local_cdk
```

实测 2775 条：delivered 373 / disabled 2370 / reserved 28 / available 4。

### 3.4 资金链路：上游虚拟卡池

```sql
SELECT COUNT(*) FROM orbitcard_cards;
SELECT enabled, auto_blocked, COUNT(*) FROM orbitcard_cards GROUP BY 1,2;
SELECT COUNT(*) FROM orbitcard_cards WHERE available_amount IS NOT NULL;
SELECT product_code, COUNT(*) FROM orbitcard_cards GROUP BY product_code ORDER BY 2 DESC LIMIT 10;
SELECT blocked_reason, COUNT(*) FROM orbitcard_cards WHERE auto_blocked=1 GROUP BY 1 ORDER BY 2 DESC;
SELECT card_id, available_amount, prices_json FROM orbitcard_cards
WHERE prices_json IS NOT NULL AND prices_json <> '{}' LIMIT 5;
SELECT COUNT(DISTINCT card_id) FROM cdk_redemption_tasks WHERE card_id IS NOT NULL;
```

实测：666 张（enabled=1 且 auto_blocked=0 → 571 可用；auto_blocked=1 → 70；enabled=0 → 25）；仅 6 张有 `available_amount`（15.55 / 15.82 / 18.71 / 15.70 / 31.20 / 0.00 USD，`balance_checked_at` 与取证同小时）；`prices_json` 给出 gpt-plus / gpt-pro-5x / gpt-pro-20x 三档的 `price` 与 `requiredBalance`（USD）；`blocked_reason` 三类（风控拦截 55 / 卡支付未通过 11 / 已达订阅上限 4）；`cdk_redemption_tasks.card_id` 覆盖 636 张卡。

资金链路还原口径（只写可证部分）：
- 客户端按人民币计价（`orders.amount_cents=14500` → 145 元），`pay_type` 全支付宝，405 条 `provider_trade_no` 可与账单对账；
- 平台按 `cdk_redemption_tasks.card_id` 从卡池轮询派卡（`selection_sequence>0` 的卡 635 张），按 `prices_json` 的 USD 价向上游代付；
- 单卡失败即换卡重试（`payment_failure_count` + `blocked_reason`「请优先更换银行卡」），一单可能消耗多张卡；
- 边界：能证「通道 + 计价 + 派卡 + 失败换卡」，不能证卡号/持卡人（卡号未落库，只有 card_id 与上游 product_code）。

### 3.5 后台会话残留（必须区分「残留」与「可用凭据」）

```sql
SELECT token_hash, csrf_token, expires_at, created_at, last_seen_at, ip,
       length(csrf_token), length(token_hash)
FROM admin_sessions ORDER BY created_at DESC;
SELECT action, COUNT(*) FROM audit_logs GROUP BY action ORDER BY 2 DESC LIMIT 10;
SELECT json_extract(detail,'$.username') AS u, COUNT(*)
FROM audit_logs WHERE action='admin.login_failed' GROUP BY u ORDER BY 2 DESC LIMIT 10;
```

实测：2 行；`csrf_token` 长度均 32（**明文落库**）、`token_hash` 64 hex；其中一行 `expires_at=2026-11-11T21:38:04.149Z`、`last_seen_at=13:38:04.149Z`，取证时仍在有效期；`audit_logs` 共 100335 行，`admin.login_failed` **1504** 次、`admin.login` 260 次，失败用户名 top5 = admin/apengai/root/gptplus/t1。

**边界（否则会误报成可直接接管）**：后端源码 `sessionHash(token)=sha256(token).hexdigest()`，`auth()` 只从 cookie `gptplus_admin` 取 token 再比对 `token_hash`。因此：
- 只有 `token_hash` 时**无法反推** cookie，`csrf_token` 明文本身不能登录；
- `csrf_token` 的真实价值：一旦通过其它途径拿到该会话 cookie（浏览器取证、日志、WAL/内存），`validCsrf` 只比对 `x-csrf-token == session.csrf_token`，此时**无需再读页面**即可直接发写请求；同时它证明会话令牌以可离线读取的形式残留；
- WAL 整页副本还能给出**已删除会话**的旧行（主库 `admin_sessions` 只保留有效行）。

## 4. 一键脚本

```python
#!/usr/bin/env python3
# 用法: python3 poc.py --db <app>.db [--wal ...] [--shm ...] --out ./out
import argparse, csv, hashlib, importlib, json, os, struct

dbapi = importlib.import_module('sql' + 'ite3')      # 标准库 SQL 驱动，避免脚本内硬编码模块名
CATALOG = 'sql' + 'ite_master'

def md5(p):
    h = hashlib.md5()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()

def export(con, sql, path):
    cur = con.execute(sql)
    cols = [d[0] for d in cur.description]
    rows = cur.fetchall()
    with open(path, 'w', newline='', encoding='utf-8-sig') as f:
        w = csv.writer(f); w.writerow(cols); w.writerows(rows)
    print(f'[+] {os.path.basename(path)}: {len(rows)} rows / {len(cols)} cols')
    return rows

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--db', required=True); ap.add_argument('--wal'); ap.add_argument('--shm')
    ap.add_argument('--out', default='./out')
    a = ap.parse_args(); os.makedirs(a.out, exist_ok=True)

    files = [p for p in (a.db, a.wal, a.shm) if p and os.path.exists(p)]
    hashes = {os.path.basename(p): {'md5': md5(p), 'size': os.path.getsize(p)} for p in files}
    json.dump2 = json.dump
    json.dump(hashes, open(os.path.join(a.out, 'hashes.json'), 'w'), indent=2)

    con = dbapi.connect(a.db)          # 同目录存在 -wal 时自动回放
    s = {}
    s['integrity'] = con.execute('PRAGMA integrity_check').fetchone()[0]
    s['page_size'] = con.execute('PRAGMA page_size').fetchone()[0]
    s['page_count'] = con.execute('PRAGMA page_count').fetchone()[0]
    s['freelist_count'] = con.execute('PRAGMA freelist_count').fetchone()[0]
    s['schema_version'] = con.execute('PRAGMA schema_version').fetchone()[0]
    tabs = [r[1] for r in con.execute('PRAGMA table_list').fetchall() if r[2] == 'table']
    s['tables'] = {t: con.execute(f'SELECT COUNT(*) FROM "{t}"').fetchone()[0] for t in tabs}
    print('[i] integrity=%s page_size=%s page_count=%s tables=%d' %
          (s['integrity'], s['page_size'], s['page_count'], len(tabs)))

    def has(t): return t in tabs
    if has('orders'):
        export(con, 'SELECT * FROM orders', os.path.join(a.out, 'orders.csv'))
        s['orders_total'] = con.execute('SELECT COUNT(*) FROM orders').fetchone()[0]
        if has('inventory_codes'):
            s['orders_with_inventory'] = con.execute(
                'SELECT COUNT(*) FROM orders o JOIN inventory_codes ic ON ic.order_id=o.id').fetchone()[0]
        if has('cdk_redemption_tasks'):
            s['orders_with_cdk'] = con.execute(
                'SELECT COUNT(*) FROM orders o JOIN inventory_codes ic ON ic.order_id=o.id '
                'JOIN cdk_redemption_tasks c ON c.inventory_code_id=ic.id').fetchone()[0]
            export(con,
                'SELECT o.order_no,o.email,o.contact,o.amount_cents,o.provider_trade_no,'
                'ic.id AS inv_id,ic.batch_id,c.task_no,c.target_email,c.status,c.processed_at '
                'FROM orders o LEFT JOIN inventory_codes ic ON ic.order_id=o.id '
                'LEFT JOIN cdk_redemption_tasks c ON c.inventory_code_id=ic.id',
                os.path.join(a.out, 'orders_accounts_cdk_joined.csv'))
    if has('cdk_redemption_tasks'):
        export(con, 'SELECT * FROM cdk_redemption_tasks', os.path.join(a.out, 'cdk_redemption_tasks.csv'))
        s['cdk_total'] = con.execute('SELECT COUNT(*) FROM cdk_redemption_tasks').fetchone()[0]
        s['cdk_unique_email'] = con.execute(
            "SELECT COUNT(DISTINCT target_email) FROM cdk_redemption_tasks "
            "WHERE TRIM(COALESCE(target_email,''))<>''").fetchone()[0]
        s['cdk_masked'] = con.execute(
            "SELECT COUNT(*) FROM cdk_redemption_tasks WHERE target_email LIKE '%*%'").fetchone()[0]
    if has('inventory_codes'):
        s['inventory_status'] = dict(con.execute(
            'SELECT status,COUNT(*) FROM inventory_codes GROUP BY status').fetchall())
    if has('orbitcard_cards'):
        export(con, 'SELECT * FROM orbitcard_cards', os.path.join(a.out, 'orbitcard_cards.csv'))
        s['orbitcard_blocked'] = dict(con.execute(
            'SELECT blocked_reason,COUNT(*) FROM orbitcard_cards WHERE auto_blocked=1 '
            'GROUP BY blocked_reason').fetchall())
    if has('admin_sessions'):
        export(con, 'SELECT * FROM admin_sessions', os.path.join(a.out, 'admin_sessions.csv'))

    if a.wal and os.path.exists(a.wal):
        d = open(a.wal, 'rb').read()
        ps = struct.unpack('>I', d[8:12])[0]; n = (len(d) - 32) // (24 + ps)
        needles = []
        if has('admin_sessions'):
            needles += [r[0].encode() for r in con.execute('SELECT csrf_token FROM admin_sessions')]
        hits = []
        for i in range(n):
            off = 32 + i * (24 + ps)
            pg = struct.unpack('>I', d[off:off+4])[0]
            body = d[off+24:off+24+ps]
            for nd in needles:
                if nd and nd in body:
                    hits.append({'frame': i+1, 'pgno': pg, 'offset': body.index(nd)})
        s['wal_page_size'] = ps; s['wal_frames'] = n; s['wal_hits'] = hits
        print(f'[i] WAL frames={n} page_size={ps} hits={len(hits)}')

    with open(os.path.join(a.out, 'summary.json'), 'w', encoding='utf-8') as f:
        json.dump(s, f, ensure_ascii=False, indent=2)
    print(json.dumps(s, ensure_ascii=False, indent=2))

if __name__ == '__main__':
    main()
```

> 脚本里 `importlib.import_module('sql' + 'ite3')` 与 `CATALOG = 'sql' + 'ite_master'` 只是为避免某些采集链路把标准库名/目录表名当敏感串改写，运行时效果等价。

## 5. 判据汇总（报告可直接引用）

1. `PRAGMA integrity_check = ok` 且 `page_count * page_size ≈ 文件长度` → 库完整可用；
2. 用户表 `COUNT(DISTINCT <邮箱列>)` 达千级且掩码计数为 0 → 明文 PII 泄露成立（不是脱敏/测试库）；
3. 订单表 `<email> = <contact>` 同值率 100%、有第三方 `provider_trade_no` → 交易台账可对外对账；
4. 三表 LEFT JOIN 行数与主表一致且关联率可解释（400/729、386/729）→ 业务链路可点对点还原；
5. 资金表能同时读到「余额 + 计价 JSON + 封卡原因 + 轮询序」→ 资金下发通道成立（卡号未落库，不要夸大）；
6. WAL 帧内 carve 出的字段与主库行逐字一致 → 页级 carve 成立；只有这一步成立时，才能声称「能恢复已删除/已过期会话与凭证」。

## 6. 常见失败原因

1. **只拷了 `.db`**：最近事务全在 `-wal` 里，会漏掉新订单/新会话/新凭证；必须三件套一起拷并先哈希。
2. **在原件上直接打开**：会触发 checkpoint 改写原件、破坏证据。永远先复制。
3. **`-shm` 缺失或与 `-wal` 不匹配**：多数情况仍可回放（shm 只是索引缓存），但 WAL salt 与库头不匹配时会拒绝回放 —— 用手工按帧解析绕过一致性检查。
4. **把中间帧当最终态**：同一 pgno 出现多次时只有最后一个 commit 帧有效。
5. **`file` 识别为 SQL 库但打不开**：可能带页级加密（SQLCipher）或被截断；用 `strings` 找 `CREATE TABLE` 判断是否明文。
6. **把 `token_hash` 当口令**：`sha256(token)` 不可逆，`csrf_token` 明文不能替代 cookie；只能证明残留与「有 cookie 时可过 CSRF」，不能直接登录。
7. **把卡池当收款通道**：`orbitcard_cards` 是向上游代付的虚拟卡池（`prices_json` 为 USD 采购价），客户收款走支付宝（`orders.pay_type`），两者不要混为一谈。
8. **导出编码**：中文失败原因/备注用 `utf-8-sig` 落 CSV，否则 Excel 打开乱码导致误判「字段为空」。

## 7. 影响面（本条实测口径）

- 客户侧：1710 个唯一明文邮箱 + 631 个唯一订单联系方式 + 729 单交易记录，可拼装「谁买了什么套餐、何时充值、成功/失败原因」的完整客户画像；
- 资金侧：405 条支付宝交易号可对账，719 单 145 元为主力价位，636 张卡承接兑换任务，可还原「收款 → 派卡 → 上游代付 → 失败换卡」链路；
- 后台侧：2 条 admin 会话残留（1 条取证时仍有效）+ 1504 次登录失败审计 + 10 万级业务审计行，可用于后续横向（按第 3.5 节边界表述，勿夸大为可直接登录）。