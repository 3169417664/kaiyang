# 自研客服 H5 访客端图片验证码 OCR 自动化 —— 匿名批量建会话 PoC
# 依赖：pip install requests ddddocr websocket-client
# 注意：必须直连。平台/系统代理对这类站点常 CONNECT 502 或 TLS EOF，造成假阴性。

import base64, json, time, uuid
import requests
import ddddocr
import websocket

requests.packages.urllib3.disable_warnings()

BASE = "https://talk.chat888.link"   # 换目标只改这里
S = requests.Session()
S.trust_env = False                  # 忽略 HTTP(S)_PROXY，等价 curl --noproxy '*'
S.verify = False
S.headers.update({"User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 Mobile Safari/604.1"})

ocr = ddddocr.DdddOcr(show_ad=False)


def create_visitor_session():
    """取图 → OCR → 提交建会话。返回 (ans, status, json_or_text)"""
    r = S.get(f"{BASE}/cs-api/v1/visitor/challenge", timeout=15)
    j = r.json()
    b64 = j["image"].split(",", 1)[1]
    ans = ocr.classification(base64.b64decode(b64))

    body = {
        "ticket": "",
        "deviceId": str(uuid.uuid4()),
        "source": "H5",
        "orderNo": "",
        "pageFrom": "",
        "intent": "consult",
        "challengeId": j["challengeId"],
        "challengeAnswer": ans,
        "challengeToken": "",
    }
    r2 = S.post(f"{BASE}/cs-api/v1/visitor/session", json=body, timeout=15)
    try:
        return ans, r2.status_code, r2.json()
    except Exception:
        return ans, r2.status_code, r2.text


def negative_control():
    """同一 challenge 提交错码，证明校验确实生效（排除'校验被跳过'的假结论）"""
    j = S.get(f"{BASE}/cs-api/v1/visitor/challenge", timeout=15).json()
    body = {
        "ticket": "", "deviceId": str(uuid.uuid4()), "source": "H5",
        "orderNo": "", "pageFrom": "", "intent": "consult",
        "challengeId": j["challengeId"], "challengeAnswer": "AAAAA", "challengeToken": "",
    }
    r = S.post(f"{BASE}/cs-api/v1/visitor/session", json=body, timeout=15)
    return r.status_code, r.text          # 期望 400 验证码错误或已失效


def talk_to_agent(session_id, visitor_token, text="你好，咨询一下"):
    """拿一次性 ws 短线 → wss auth → 发一条消息。真实坐席会接入。"""
    r = S.post(f"{BASE}/cs-api/v1/visitor/ws",
               json={"sessionId": session_id},
               headers={"Authorization": f"Bearer {visitor_token}"}, timeout=15)
    ws_ticket = r.json().get("wsToken") or r.json().get("ticket") or r.json().get("data", {}).get("wsToken")
    host = BASE.split("//", 1)[1]
    ws = websocket.create_connection(
        f"wss://{host}/cs-ws", timeout=20,
        header=[f"Authorization: Bearer {visitor_token}"],
    )
    print("ws:", ws.recv())                       # {"type":"ready"} 即进客服面
    ws.send(json.dumps({"type": "auth", "token": ws_ticket}))
    print("auth:", ws.recv())
    ws.send(json.dumps({"type": "message", "sessionId": session_id, "content": text, "contentType": "text"}))
    for _ in range(3):
        print("recv:", ws.recv())                 # 可能收到 AGENT 消息 = 真实坐席接入
    ws.close()


if __name__ == "__main__":
    print("neg control:", negative_control())      # ('AAAAA' → 400 验证码错误或已失效)
    ans, code, data = create_visitor_session()
    print("ocr=", ans, "http=", code)
    print(json.dumps(data, ensure_ascii=False)[:600] if isinstance(data, dict) else data)
    # 期望 200 {"hasSession":true,"authenticated":false,"sessionId":N,"visitorToken":"...","wsToken":"..."}
    if isinstance(data, dict) and data.get("hasSession"):
        talk_to_agent(data["sessionId"], data["visitorToken"])
    time.sleep(2)   # 串行 ≥2s；连续十几次后会 429 → 200+hasSession:false 诱饵 → TLS EOF（IP 封）