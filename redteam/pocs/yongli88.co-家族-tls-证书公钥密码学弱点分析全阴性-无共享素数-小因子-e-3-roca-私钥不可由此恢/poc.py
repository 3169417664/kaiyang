## 方法（可复用）
1) 采集：`openssl s_client -connect host:port -servername host -showcerts </dev/null > x.pem`（本机有系统代理时对目标直连务必 `--noproxy '*'`；openssl 不走 http_proxy，但 curl 会）
2) 取叶证书：`awk '/BEGIN CERT/{n++} n==1{print} /END CERT/{if(n==1)exit}' x.pem > leaf.pem`
3) 取公钥模数/指数：`openssl x509 -in leaf.pem -noout -pubkey | openssl rsa -pubin -modulus -noout` / `-text -noout | grep Exponent`
4) 历史样本：`curl -s "https://crt.sh/?q=<domain>&output=json"`（小域名只有几条），逐条 `curl -s "https://crt.sh/?d=<id>"` 下 PEM；同 serial 去重
5) 批量分析 Python：两两 `math.gcd(N_i,N_j)`；`N % p` 试除 primes<1e6；`isqrt(N)**2==N` 完全幂；Fermat 200k 迭代；ROCA 指纹（对 small primes 检查 N mod r 是否落在 {65537^k mod r}，全 34/34 才是 ROCA）
6) 判据：任一对 1<gcd<min(N) 即共享素数 → 直接重建私钥（p=gcd, q=N/p, d=e^-1 mod lcm(p-1,q-1)），并用该证书公钥验签自证；同模数（gcd==N）只说明同一张证书被多端口/多次登记复用，不是漏洞。

## 本次结论（yongli88.co 家族，10 样本）
- 全 2048 bit / e=65537；gcd 矩阵全 1；无 <1e6 因子；非完全幂；Fermat 无分解；ROCA 随机基线
- kefu:443 与 kefu:9090 同一张 CN=kefu.yl8.io 证书（serial 056302EB…）
- www/slot 的 443 返回 CN=09.yl8.io / ft-c.cn-api-shorebird.click（SNI 回落默认证书，SAN 不含 yongli88.co）
- 结论：『证书密钥生成缺陷 → 私钥可恢复』路径对它关闭，别再重复