import requests, time, json, sys, concurrent.futures as cf

B = "https://mis.btuserlog.com"
H = {
 "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
 "sec-ch-ua": '"Chromium";v="131", "Not_A Brand";v="24"',
 "sec-ch-ua-mobile": "?0", "sec-ch-ua-platform": '"Windows"',
 "sec-fetch-site": "none", "sec-fetch-mode": "navigate", "sec-fetch-dest": "document",
 "accept-language": "en-US,en;q=0.9",
}

def fetch(i):
    for _ in range(3):
        try:
            r = requests.get(f"{B}/public/msgPush/msgDetailInfo/{i}", headers=H, timeout=20)
            if r.status_code == 200:
                j = r.json()
                if j.get("code") == "0" and j.get("data"):
                    d = j["data"]
                    return {"id": i, "title": d.get("title"), "content": d.get("content"),
                            "updateDate": d.get("updateDate")}
                return {"id": i, "miss": j.get("msg")}
            time.sleep(4)
        except Exception:
            time.sleep(2)
    return {"id": i, "err": True}

if __name__ == "__main__":
    start, count, th = 153877000, 200, 5
    if "--start" in sys.argv: start = int(sys.argv[sys.argv.index("--start")+1])
    if "--count" in sys.argv: count = int(sys.argv[sys.argv.index("--count")+1])
    if "--threads" in sys.argv: th = int(sys.argv[sys.argv.index("--threads")+1])
    ids = list(range(start, start+count))
    out = []
    with cf.ThreadPoolExecutor(max_workers=th) as ex:
        for r in ex.map(fetch, ids):
            out.append(r); print(json.dumps(r, ensure_ascii=False)); time.sleep(0.85)