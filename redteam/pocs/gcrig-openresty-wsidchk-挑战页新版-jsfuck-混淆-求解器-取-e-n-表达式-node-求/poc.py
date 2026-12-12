挑战页已换代：不再有明文 ts 数字与旧 id 拼接，改用 JSFuck 片段计算 E 与 n，但结构可解析。

关键点（与旧 solve.py 的差异）：
- ts 仍以 D[...]('ts','1793853824') 形式出现，可取 ['ts','(\d+)']；
- T= 与 C= 仍在脚本尾部明文；
- E 与 n 是 `E=+((+!+[]+...)` 形式的 JSFuck，取 'E=+' 后到 ',l=window' 之前、'n=+' 后到 ",A='wsidchk'" 之前，用 node eval 相加即为 wsidchk；
- 回打 T+'?id=7fa3b767c460b54a2be4d49030b349c7&ts=<ts>&wsidchk=<E+n>&pdata=<C>&cttl=0' 得 302，下发 wsidchk cookie，之后同 jar 免挑战。

见 workdir /opt/artex/data/tasks/5/i11358/solve2.py（参数：host ip path）。注意挑战是间歇触发，可能首请求直接 500/200 无挑战，此时无需解。