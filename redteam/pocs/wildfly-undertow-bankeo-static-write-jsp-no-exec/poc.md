# 静态目录可写 ≠ WebShell：WildFly/Undertow 静态根写入 JSP 不执行（已证否）

## 1. 测试背景

`/<webroot>/bankeo/legajos` 目录权限实测为 `drwxrwxrwx <appuser>:<appuser>`，应用进程身份可写；
Web 侧同一路径可匿名读。按常见思路尝试由"任意文件写"升级为 WebShell。

## 2. 测试步骤

```bash
# 在目标主机上以应用进程身份（实测 uid=998，应用用户）写入探针
cat > /<webroot>/bankeo/legajos/zz9182.jsp <<'EOF'
<% out.println("PROBE_9182"); %>
EOF
ls -l /<webroot>/bankeo/legajos/zz9182.jsp

# 匿名回读
curl -sS -i "http://127.0.0.1:8090/bankeo/legajos/zz9182.jsp"

# 清理
rm -f /<webroot>/bankeo/legajos/zz9182.jsp
```

## 3. 结果

```
HTTP/1.1 200 OK
Content-Type: application/octet-stream
Content-Length: <源文件长度>

<% out.println("PROBE_9182"); %>
```

返回的是**源码原文**，`Content-Type` 为 `application/octet-stream`，未出现 `PROBE_9182` 执行结果。

## 4. 结论（判据）

- `/bankeo` 由 Undertow 的静态文件处理器（DefaultServlet 等价物）提供，**不是 Web 应用部署目录**：
  只有 JSP/Servlet 容器里注册过的 web 应用上下文才会编译 `.jsp`；
- 因此"目录可写 + 可匿名读"只能得到任意静态文件托管（可放 HTML/JS 做同源内容、可放超大文件占盘），
  **不能直接落 WebShell**；
- 判据：写入唯一标记的 `.jsp` → 回读若返回 `application/octet-stream` 且正文等于源码 = 不执行；
  若返回 `text/html` 且含执行结果 = 才是可执行面。

## 5. 后续正确方向

- 找 WildFly 的 deployment 目录 / `jboss-deployment-structure.xml` 相关可写路径，或管理口（9990）凭据；
- 找同一容器里**真实部署**的 web 应用（有 context 的业务 WAR），在其可写上传点落 JSP 才有意义；
- 静态根可写仍可用于：投放同源 HTML 钓鱼/存储型 XSS、超大文件耗尽磁盘（DoS）——但需单独评估。

## 6. 同类环境注意

- 不要因为 `drwxrwxrwx` 就断言可 getshell，先在 Web 侧做一次唯一标记回读；
- 探针文件用完即删，避免污染生产目录与被防守方发现。