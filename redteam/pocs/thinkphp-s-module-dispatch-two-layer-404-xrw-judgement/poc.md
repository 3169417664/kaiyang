## 判据矩阵（全部 GET、零 Cookie、带 X-Requested-With: XMLHttpRequest + 同域 Referer/Origin）

| 请求 | 实测形态 | 读法 |
|---|---|---|
| `GET /index.php?s=/index/index/index` | 200 / 13975B / HTML 首页 | 正控：s= 分发通道可用 |
| `GET /index.php?s=/zzz_noctrl/noact/noact` | 200 / 35B `{"code":404,"msg":"page not found"}` | 未命中基线（**模块不存在**） |
| `GET /index.php?s=/admin/<任意>` | 200 / 35B 同上、**md5 逐字节相同** | admin 模块未挂载 |
| `GET /index.php?s=/index/zzzctrlzz/index` | 200 / 2020B HTML「404 - 页面不存在」 | **模块存在、控制器/动作不存在**（第三种形态，别与上两行混） |
| `GET /index.php?s=/api/index/index` | 200 / 28B `{"code":-4,"msg":"No Route"}` | 模块挂载且有自有错误壳，但该控制器/动作未被接受 |
| `GET /index.php?s=/user/alipaycert/index` | 200 / 1818B「站点提示信息／参数错误」 | 控制器真实、入参校验前置 |
| `GET /index.php?s[]=/index/index/index` | **500 / 6486B「系统发生错误」** | 数组型 s 触发未捕获异常；但见下「调试页可用性」 |
| `GET /index.php?s=admin`（**不带 XRW**） | 200 / 2020B 外层兜底 | ⚠️ 会把存在的模块也判成不存在 → **全站假阴性源** |

## 三条踩坑结论

1. **静态路径面 2020B 永远不能作为「模块不存在」的证据**。该站 404 有两层：外层 HTML 兜底按「有没有 XRW + 同域 Referer/Origin」切换，应用层 JSON 拒绝才是真实路由判据。任何 worker 判 s= 模块存在性，必须带 XRW，否则得到的是全站 2020B 的假阴性（历史意图 111412 就是这样在 /admin/ 上得到 2020B 的，虽结论巧合正确但判据不成立）。
2. **app_debug=true ≠ 能读到源码/配置**。本实例的 500 页是精简 exception 模板：只回 `Illegal offset type in unset` 一行 message，无 Source Code / Call Stack / Environment / Constants / Database Config 任一区块，四类 grep（绝对路径、.php+行号、`think\`/`app\` 命名空间、Database/Config/username/password/hostname/prefix）全 0 命中。与 KB28188/KB27348 里那种 6642B 精简页、和会回吐明文库口令的完整页要分开看——别把「app_debug 未关」直接等同「能读 database.php」。
3. **s= 形态与静态重写形态不等价**。同一控制器 `/user/auth/login` 在静态路径 `/user/auth/login` 下回 401/35B「login required」，但在 `index.php?s=/user/auth/login` 形态下回 35B `page not found`（未命中基线）——不是「绕过鉴权」，而是该路由在 TP 模块分发下根本不可达。判「同控制器不同分发形态是否鉴权等价」时，先确认两边都真实挂载，否则会把「未挂载」误读成「鉴权等价/被绕过」。

## 复用手法（脚本骨架）

```bash
B=https://<target>
H=(-H 'X-Requested-With: XMLHttpRequest' -H "Referer: $B/" -H "Origin: $B")
probe(){ curl -sk -g --noproxy '*' -A "$ARTEX_UA" "${H[@]}" -o "r_$1.html" \
  -w "[$1] %{http_code}|%{size_download} " --max-time 25 "$2"; md5sum "r_$1.html" | cut -c1-32; }
probe base_pos "$B/index.php?s=/index/index/index"; sleep 3
probe base_neg "$B/index.php?s=/zzz_noctrl/noact/noact"; sleep 3
probe adm      "$B/index.php?s=/admin/auth/login"        # 与 base_neg 同 md5 ⇒ 未挂载
probe api      "$B/index.php?s=/api/index/index"          # 与两者都不同 ⇒ 模块挂载
```

注意 `-g` 关掉 curl 的 glob，否则 `s[]=`/`[]` 会被 curl 当 URL glob 吃掉。

## fe.i6ls.com 该面的最终结论（阴性收口）

admin 模块未挂载、mapi 未挂载、api 模块挂载但 s= 下无可用动作、user 模块仅 alipaycert 真实且需入参、/user/auth/login 在 s= 形态不可达；s[] 能打 500 但调试页零泄露。故「模块/控制器/动作直派」在该实例不构成新入口，无需再派同类意图。残差线索：api 模块存在独立于 api.php 的模块级路由与错误壳，若枚举到正确控制器名可能打开新的 JSON 面。