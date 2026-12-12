## 背景

在 FastAPI/Starlette 应用里，形如

```python
@router.get("/api/orders/{order_no}/{sub}")
async def order_sub(order_no: str, sub: str, ...):
    if sub not in ("pay", "stream"):
        raise HTTPException(404, "接口不存在")
```

的写法会让**任意** `/api/orders/{no}/{任意串}` 都返回同一个 404 文案。此时把「28 字节」当成"路由未注册"的判据会系统性漏判：真正的独立路由（例如另注册的 `POST /api/orders/{order_no}/mock-pay`）在 GET 侧也会落进这个通配 handler，回同样的 28B。

## 判据

| 观测 | 读法 |
|---|---|
| `OPTIONS /a/b/{任意串}` → `405 Allow: GET`（与阴性对照相同） | 该路径被 GET 通配路由接住，GET 侧长度/文案不可作为存在性判据 |
| `OPTIONS /a/b/{name}` → `405 Allow: POST`（Allow 集合与阴性对照不同） | 该子路径注册了独立方法处理器，**真实挂载** |

## 最小验证序列（实测）

```
# 阴性对照（随机不可存在名）
OPTIONS /api/orders/ZZZZZZZZZZ/zzz-not-a-route-9x7q
  -> 405  Allow: GET   {"detail":"Method Not Allowed"}

# 已知真实挂载的基线
OPTIONS /api/orders/ZZZZZZZZZZ/pay
  -> 405  Allow: POST  {"detail":"Method Not Allowed"}

# 待判目标
OPTIONS /api/orders/ZZZZZZZZZZ/mock-pay
  -> 405  Allow: POST  {"detail":"Method Not Allowed"}   # 与基线一致 -> 真实挂载
OPTIONS /api/orders/ZZZZZZZZZZ/status
  -> 405  Allow: GET   {"detail":"Method Not Allowed"}   # 与阴性对照一致 -> 通配内
```

## 交叉校验

- 尾斜杠形态必须另测：`OPTIONS /api/orders/{no}/mock-pay/` 返回 404/28B，说明 Starlette 未对该尾斜杠形态的 POST 路由做 redirect 匹配 —— 两段路径上的 `/path` 与 `/path/` 可能落到完全不同的路由。
- 发现 `Allow: POST` 只说明处理器存在，不说明它缺少鉴权；验证鉴权缺陷仍需一次真实 POST（受只读约束时只能记 inferred 并交接）。
- OPTIONS 是安全只读方法，不改变服务端状态，适合"仅只读"约束。

## 踩坑

- 别把 OPTIONS 的 405 当作"路由不存在"：不存在路径也会 405（被通配路由接住后框架回 Allow）。
- 别把 GET 的 28B/52B 长度差当存在性 oracle —— 当 28B 也用于业务层"主题不存在"/"商品不存在"等语义时，长度更加不可靠，一律以 `detail` 文案为准。