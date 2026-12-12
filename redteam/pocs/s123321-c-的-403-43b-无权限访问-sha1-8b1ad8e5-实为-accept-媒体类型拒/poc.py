## 现象
POST /c/ul（UploadLog）在历史台账里被记为「403/43B SHA1 8B1AD8E5 = 无权限访问 = policy-layer 身份门槛」。

## 实测更正（2026-11-06，15 发，并发 1、间隔 5s）
同一请求体、同一信封，只改 Accept 头：
- Accept: */*（无论 UA 是 Chrome 还是客户端 Venus UA、无论有无 Authorization、无论 +plain 还是 +stateless）→ **403 / 43B / CT application/json / body {"success":false,"error":"无权限访问"} / SHA1 8B1AD8E551042F74CD3D0F6589B37328E187C8BA**
- Accept: application/x-protobuf+plain 或 application/x-protobuf+stateless → **500 / 0B / 无 CT / SHA1 DA39A3EE（空体）**，请求穿过该层

⇒ 403 是「媒体类型/Accept 协商层」的固定拒绝，与身份、Cookie、Authorization、UA、信封均无关。

## 推论（对历史结论的影响）
fact 44060 记载「带 Bearer 回投 /c/s 也是 403/43B/同一 SHA1」——该页是全站 /c/* 的通用 Accept 拒绝页，历史所有把这类 403 读成「身份门槛」的结论都应按 Accept 维复核。

## 复现要点
```python
# 403 形态
curl -sk --noproxy '*' --http1.1 -X POST https://s123321.com/c/ul \
  -H 'Accept: */*' -H 'Content-Type: application/x-protobuf+plain' --data-binary ''
# 穿过形态（进业务层，恒 500/0B）
curl -sk --noproxy '*' --http1.1 -X POST https://s123321.com/c/ul \
  -H 'Accept: application/x-protobuf+stateless' \
  -H 'Content-Type: application/x-protobuf+stateless' \
  --data-binary @aes_ecb_body.bin   # key=pqQ4zEafHEGIQLXom8ZhCsZxbXjZU0ge
```

## /c/ul 业务层现状
穿过 Accept 层后，空体 / f1 / f8(64B) / f9(64B) / f1..f8 / f1..f9 / body-f1=sessionId / Authorization: Bearer 全部 500/0B，零回显 —— 本刻无可用上传面；f2-only、f6-only 未测。

## 字段模型（离线自 protobuf schema）
UploadLogRequestModel: f1 SessionId(str) f2 UserName f3 MachineCode f4 MachineName f5 MachineIP f6 ProductName f7 ProductVersion f8 Data(bytes) f9 ScreenShots(bytes repeated)
NotifyUploadLogRequestModel: f8 UploadUserName f9 UploadLog f10 UploadDate