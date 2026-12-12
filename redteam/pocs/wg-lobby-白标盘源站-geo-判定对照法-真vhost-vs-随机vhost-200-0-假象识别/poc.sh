## geo 判据（kb 7209 活体验证版）
- 真实 vhost + US 出口 → `403 / 11566B「访问地区受限」` = geo 封但 vhost 业务在线
- 随机不存在 vhost → `200 / 0B`（nginx default server 兜底）
- **真 vhost 与随机 vhost 响应完全一致（200/0/text-plain+HSTS，任意路径）→ 该 vhost 已迁移/删除，不能当 geo 放行证据**

## 对照命令
```bash
# 真 vhost（当前 DNS 所指源站）
curl -sk --noproxy '*' --max-time 12 --resolve 80663048-ruj.mm555.co:443:103.73.67.194 \
  -o /dev/null -w "code=%{http_code} size=%{size_download}\n" https://80663048-ruj.mm555.co/
# 随机 vhost 对照（区分 geo 页 vs default server）
curl -sk --noproxy '*' --max-time 12 --resolve 1111222233-zz9.mm555.co:443:103.73.67.194 \
  -o /dev/null -w "code=%{http_code} size=%{size_download}\n" https://1111222233-zz9.mm555.co/
```

## 源站迁移识别
- FOFA 的 vhost→IP 记录含历史快照：mm555.co 的 80663048-ruj/2681514059-ruj 在 FOFA 同时挂
  103.73.67.194(现役 nginx/1.24.0) 与 43.129.180.233(历史 nginx/1.18.0)，dnsx 实测现役=.194。
- 判现役：dnsx -a 解析；判历史：FOFA domain="<vhost>" 全列。
- 集群批次标识：共享默认证书 serial 55099066181606418151457785822…（老池 .169/.171 + 新 .233/.77）与
  47326956237710019520395029356…（老池 .21 + 新 .26）；FOFA cert= 不能直搜 serial，
  用 domain="cdn-solutions.co" 反查节点族（cNN-ot/cNN-hh 命名）。
- 该运营方部署批次横跨 mm555.co 及姊妹 zone（yy777/cc555/fc166/166sport/1580q/355090 等）。

## 2026-11-14 实测结果（US 出口）
- 8/8 台源站对 US 出口均无 geo 放行的直连业务面；此前记录的「1 台未封」(194.29.187.202/7615844955-xx)
  为 vhost 迁移后 default-server 200/0 假象（该 vhost DNS 已死 + 全路径真/随机 vhost 响应一致）。