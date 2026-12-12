复用骨架（python3 原生 ssl，直连不走代理，清 *_proxy 环境变量）：

def fetch(host, raw, alpn=("http/1.1",), timeout=8):
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
    ctx.set_alpn_protocols(list(alpn))
    s=ctx.wrap_socket(socket.create_connection((host,443),timeout=timeout),server_hostname=host)
    s.settimeout(timeout); s.sendall(raw); buf=b""
    while True:
        try: c=s.recv(65536)
        except socket.timeout: break
        if not c: break
        buf+=c
    return s.selected_alpn_protocol(), buf

关键变体（canary=/zz-smug-<rand>，body 内嵌 GET canary 请求）：
1) CL.TE: POST / + "Content-Length: <len(body)>" + "Transfer-Encoding: chunked"，body="0\r\n\r\n"+canary_req
2) TE.CL: "Content-Length: 4"+"Transfer-Encoding: chunked"，body="<hex>\r\n"+canary_req+"\r\n0\r\n\r\n"
3) dupCL: 两个不同 Content-Length
4) TE 混淆: "Transfer-Encoding : chunked" / "CHUNKED" / "xchunked" / "chunked, identity" / 两个 TE 头
5) h2c: "Connection: Upgrade, HTTP2-Settings"+"Upgrade: h2c"+"HTTP2-Settings: ..."
6) HTTP/1.0 + TE: chunked
7) h2 降级（h2 4.4.1，H2Configuration(validate_outbound_headers=False, normalize_outbound_headers=False)）：
   a. content-length 与实际 DATA 长度冲突
   b. :authority 与 host 冲突 + te: chunked
判据：单响应 + canary 零回显 = 阴性；出现第二个响应 / canary 被当独立请求处理 = 走私成立。

bands.com 实测（2026-11-12，14 连接，每连接≤2 请求，间隔 3s）：
- baseline GET / (www) → 301，Server: nginx，X-hacker: ...join.a8c.com/viphacker（Automattic VIP 签名）
- CL.TE www / CL.TE bands.com / TE.CL www / TE.CL bands.com / dupCL / TE-space / HTTP1.0+TE → 400（552B nginx 400 页，Connection: close）
- TE-xchunked / TE-identity → 501
- h2c Upgrade → 301（无 101，h2c 不支持）
- ALPN: www.bands.com 协商 h2；h2-CL-conflict → 400；h2 :authority/host 冲突 + te:chunked → 400
结论：前/后端请求边界无可观测不一致，协议层 desync 轴在该边缘关闭；转路径归一化差异、应用层或其它暴露面。
脚本落盘：/opt/artex/data/tasks/9/i21837/desync_probe.py、h2_probe.py