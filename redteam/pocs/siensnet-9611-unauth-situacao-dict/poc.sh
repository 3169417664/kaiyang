判据/流程：
1) 取成对会话
   curl -sk --noproxy '*' -c ck.txt https://<host>/index.php
   → 200，Set-Cookie: <32hex>=<32hex>，正文 var sessao = "<32hex>"（同名同值）
   cookie 值 = grep 该 sid 行的第 7 列。

2) 读记录（txt_processo=02）
   POST /programas/9611.php
   body: idPopup=1&sessao=<sid>&popup=S&mostraTitulo=N&txt_codemp=01&txt_acesso=00000001&txt_processo=02&txt_situacao=<NNN>
   → 表单含 txt_situacao_descr 与 40+ 个 txt_15_* 字段（含 radio S/N，选中态看 checked）
   不存在 → 页面里出现 "Código da Situação (<NNN>) não cadastrado." 或 msg: "Descrição não informada!"

3) 枚举：001→119 串行，1.5-2s/请求，同会话；并发会掉成 window.location 壳（会话失效）。

4) 写（txt_processo=03）：必须把表单全套字段回带（缺 descr 会报 "Descrição não informada!"），
   回显 "Situação (NNN) gravada com sucesso."，再做 p=02 回读校验。前端 salvar 按钮指向 programas/.php（403），9611.php 自身就是写入口。

5) 删（txt_processo=04）：body 只需 idPopup/sessao/popup/mostraTitulo/txt_codemp/txt_acesso/txt_processo/txt_situacao，回显 "Situação (NNN) excluída com sucesso."。危险操作，先用 p=02 确认该行真有数据再动，否则拆壳。

6) 响应 iso-8859-1，需 iconv -f iso-8859-1 -t utf-8；Cookie 与 sessao 必须成对，只给 sessao 不给 Cookie 会返回 "window.location = \"h..." 壳。

7) 同入口账号 oracle：POST /programas/0000.php body sessao&txt_codemp=01&txt_usuario=<7位>&txt_acesso=00000001&txt_var=desbloqSenha&txt_cpfcnpj=00000000000&txt_nome=TESTE&txt_email=t@t.com&form=form
   五态：'CNPJ/CPF (...) Incorreto.'=在职有效；'Usuário (N) suspenso.'=停用；'Usuário (N) não cadastrado.'=不存在；vendedor/cobrador 两类各自报错。首位数字=账号类型(0 员工/1 售货员/2 收款员)。

坑：不同实例（portal vs siensnet）是不同数据面，员工号不通用（某实例字典里的操作员号在另一实例查无此人）；只读枚举无风险，写/删前务必先读。