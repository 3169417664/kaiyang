# 悬挂 CNAME → 已删除的 WordPress.com 站点：判据与复现

## 前置条件
- 只读观测，无需凭据。
- 本机若配置了 HTTP 代理，curl 必须加 `--noproxy '*'`，否则拿到代理/网关页面而不是 WordPress.com 的真实 410。
- 需要 dig / curl / openssl。

## 观测结果（4 个子域同形）

| 子域 | CNAME 目标 | 目标状态 |
|---|---|---|
| generationrisk.blogs.money.com | generationrisk.wordpress.com. | 410 Gone，作者已删除站点 |
| moneyfeatures.blogs.money.com | moneyfeatures.wordpress.com. | 410 Gone |
| moneyethics.blogs.money.com | moneyethics.wordpress.com. | 410 Gone |
| moneyhelps.blogs.money.com | moneyhelps.wordpress.com. | 410 Gone |

## 复现命令

```bash
# 1. CNAME 链
dig +short CNAME generationrisk.blogs.money.com @1.1.1.1
# -> generationrisk.wordpress.com.
dig +short CNAME generationrisk.blogs.money.com @8.8.8.8   # 交叉复核

# 2. 目标资源是否已释放
curl -sk --noproxy '*' -D - https://generationrisk.wordpress.com/
# -> HTTP/2 410
#    <h2>generationrisk.wordpress.com is no longer available.</h2>
#    <p>The authors have deleted this site.</p>

# 3. 悬挂子域自身的响应（落到 WP.com 错误页，非业务内容）
curl -sk --noproxy '*' -D - https://generationrisk.blogs.money.com/
# -> 非业务页面 / WordPress Error

# 4. 边缘证书是否覆盖该子域
echo | openssl s_client -connect generationrisk.blogs.money.com:443 \
  -servername generationrisk.blogs.money.com 2>/dev/null \
  | openssl x509 -noout -subject -ext subjectAltName
# -> subject=CN=wordpress.com
#    X509v3 Subject Alternative Name:
#        DNS:*.wordpress.com, DNS:wordpress.com
#    （不含 *.blogs.example.com -> WP.com 未把该子域绑定为有效自定义域）

# 5. 是否被主站被动引用（0 = 需诱导访问，价值降级）
curl -sk --noproxy '*' https://money.com/ | grep -c 'blogs.money.com'
# -> 0
```

## 判据
三条同时满足即「悬挂成立」：
1. CNAME 指向第三方可注册命名空间（`*.wordpress.com`、`*.github.io`、`*.herokuapp.com` 等）；
2. 直接访问 CNAME 目标得到 410/404 + 「已删除/不存在」——说明目标命名空间已被原主释放；
3. 边缘/共享证书不含被指向的子域，说明第三方侧没有生效的自定义域绑定（若已有有效绑定，说明仍受控）。

若子域被主站页面、邮件模板、SSO/回调白名单引用，则升级为可利用（可投递任意内容/劫持回调）；仅 DNS 层悬挂、无人引用时定 low。

## 失败/误判的常见原因
- 没加 `--noproxy '*'`：看到代理返回页，误判成「已释放」或「不可达」。
- 只看 CNAME 未打目标：CNAME 指向 WP.com 但站点仍存活（200 + 正常博客），属于**正常自定义域**，不是悬挂。
- 只看 404 未看证书：有些第三方会对未知 Host 返回 404 但仍属未绑定状态，需证书佐证。
- 泛解析 (*.blogs.example.com → 同一 IP) 时，子域 404 不代表 CNAME 悬挂，必须看 CNAME 记录本身。

## 未验证 / 后续
- WordPress.com 同名站点（`generationrisk.wordpress.com`）被删除后能否重新注册：未实测。
- WP.com domain mapping 是否仅校验 CNAME 目标、是否需要 TXT 所有权校验：未实测（需注册 WP.com 账号）。
- 因此本条目按「悬挂成立 + 可认领性未证 + 无人引用」定 low。