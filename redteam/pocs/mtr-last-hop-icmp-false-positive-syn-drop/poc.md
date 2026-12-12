# 场景
复测一批疑似不可达主机（foxchange.ch Hetzner 备用/测试环境：verify 176.9.82.151 / web-test 176.9.82.148 / mail 176.9.82.183 / nc 51.34.104.172），要区分"本出口网络问题"还是"主机问题"。

# 判据（按顺序）
1) 先做阳性对照，证明通道本身健康，否则阴性无意义：
   - 直连已知公网：`curl --noproxy '*' -k -o /dev/null -w '%{http_code} %{time_connect}\n' https://1.1.1.1/` 期望 301
   - 直连范围内主站：`curl --noproxy '*' -o /dev/null -w '%{http_code} %{time_total}\n' https://foxchange.ch/` 期望 200
   - 经代理：同样两条再打一遍，期望 200/301（若代理打目标返回 502 且 body 0 字节 + remote_ip=127.0.0.1 → 是代理自返，不是目标）
2) 直连基线：`curl --noproxy '*' --connect-to H:443:IP:443 --connect-timeout 5 --max-time 8 -w '%{http_code}|%{time_connect}|%{time_total}|%{errormsg}' https://H/`，记录 exit code / time_connect / time_total
3) 换出口：`proxy_pool_control status` → `pin GW-01`（注意 rotate 可能返回同一节点，pin 后必须用 `curl https://api.ipify.org` 复核出口 IP 真的变了）→ 重打一遍
4) **决定性一步：tcpdump 抓包判 SYN 命运**
   ```
   (timeout 14 tcpdump -n -i any -l "host <IP> and tcp port 80" 2>/dev/null | head -20) &
   sleep 1; timeout 4 bash -c "exec 3<>/dev/tcp/<IP>/80"; wait
   ```
   读法：
   - 只见 `Flags [S]` 重传（1s/2s/3s 退避）、零 SYN-ACK 零 RST → **静默 DROP（有防火墙）**
   - 见到 `Flags [R.]` → 端口关闭但主机可达（无防火墙）
   - 见到 `Flags [S.]` → 端口真的开着

# 关键陷阱（本次实测踩到）
`mtr --tcp --port 80 -c 5 -r -n <IP>` 输出 `7.|-- 176.9.82.151  0.0%  5  11.4ms`，看起来"80 端口通、0% 丢包"。
但同一条抓包规则同时抓到了：
```
In IP 176.9.82.151 > 83.141.71.57: ICMP time exceeded in-transit, length 68
```
→ mtr 那 0% 的响应是 **ICMP TTL 耗尽回包**（mtr 用 TTL 递增探测，TTL 恰好到目标时目标回 exceeded），不是 SYN-ACK。
实际 TTL=8 真正打到 80 端口的探测全部无回应。
**结论：mtr 最后一跳 0% loss + curl 超时 = 端口 DROP，不是端口开放。必须抓包确认响应类型。**

# 本次结论（可复用的分层判定模板）
- 主机 IP 层在线：目标自身发 ICMP（`ICMP time exceeded` 源 IP = 目标 IP）⇒ 主机活着，回程路由通
- 80/443 静默 DROP：SYN 三连重传零响应
- 换 3 个不同出口 IP（83.141.71.57 直连 / 70.48.227.15 GW-38 / 200.124.252.129 GW-01）结果 100% 一致 ⇒ 排除单源 IP 拉黑，判定为目标侧策略
- 同 /24 网关 176.9.82.190 正常回包 11ms ⇒ 该网段路由本身通，不是整段被墙
- 一台（mail 176.9.82.183）连 ICMP 都不回，最后一跳停在 .190 ⇒ 比另两台更彻底的不可达

# 负面情报
该轴（4 主机 × 80/443 × 直连+多出口）已穷尽，同一轴继续换代理/加 timeout 为零梯度。推进需要非 80/443 新入口（DNS/邮件端口/其它子域）或目标侧状态变化。