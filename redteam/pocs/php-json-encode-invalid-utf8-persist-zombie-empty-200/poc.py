# 非法 UTF-8 入库 → 永久 200 空响应

## 机理
`json_encode()` 遇非法 UTF-8 字节序列时返回 `false`（不抛异常）。
若代码是 `echo json_encode($row);`，于是：

1. 写入阶段：非法字节被 MySQL 宽松模式或 TEXT 列接受，记录落库；
2. 读取阶段：`json_encode($row)` 恒为 `false` → `echo false` → **0 字节 body**，
   HTTP 状态码仍是 200。

结果是一条「僵尸记录」：接口永远 200 + 空体，前端 `JSON.parse("")` 抛
`Unexpected end of JSON input`，且**只要记录不被删，任何查询都会命中它**。

## 复现
```bash
# ① 写入：name 里塞 0xC3 0x28（非法 UTF-8 双字节序列）
curl -sk --noproxy '*' -X POST 'https://hw.huabanqb.com/api/xxx/save' \
  -H 'Content-Type: application/json' \
  --data-binary $'{"name":"\xc3\x28","phone":"13000000001"}'
# → 200 {"code":0,...}  写入成功

# ② 回读：列表接口永久空体
curl -sk --noproxy '*' -D - 'https://hw.huabanqb.com/api/xxx/list'
# → HTTP 200, Content-Length: 0
```

## 判据
- 同一接口在注入前后 body 从正常 JSON 变为 **0 字节**；
- `curl -w '%{size_download}'` 得 0，但状态码 200；
- 删除该记录后接口立刻恢复 ⇒ 证明确由这条记录触发。

## 为什么单独记
- 不是 XSS/SQLi，而是**数据持久化的拒绝服务**：一条脏数据把整个列表接口打死，
  且几乎无报错日志（PHP 只发 warning）；
- 扫描器只看状态码，见 200 就放过，容易漏。

## 失败常见原因
- 列是 `utf8mb4` strict 模式 → 写入阶段就 1366 报错，打不出僵尸态；
- 用了 `json_encode($x, JSON_INVALID_UTF8_SUBSTITUTE)` → 替换成 U+FFFD，不成立；
- 用框架 `response()->json()` → 通常 500 而不是 200 空体。