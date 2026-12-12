# GFR 系 GraphQL 隐藏 Input 结构 oracle（哨兵字段法，validation 期零执行）

## 判据
- 伪字段批量法：往目标 Input 对象里塞 N 个 `__zzProbe*` 伪字段，服务端一条请求回显全部
  `Field "<name>" is not defined by type "<InputName>"` 错误（每条请求可回显 10+ 条错误）。
- 同时会把「缺必填」错误一并吐出：`Field <Input>.<field> of required type <T>! was not provided.`
  → 一条请求同时拿到：必填字段名+类型。
- 候选字段名合法性与必失败保险同时达成：每个候选字段都配一个必然不存在的哨兵字段
  `__zzSentinel<N>`，保证整条 mutation 永远通不过 validation → resolver 零执行、零副作用。
  （若 Input 全字段可选，空对象/纯合法对象会进 resolver 产生真实资源——哨兵字段是安全阀。）
- 类型回显：标量字段塞非数值串 → `Float cannot represent non numeric value: "zz"`；
  对象字段塞字符串 → `Expected type "<InnerInput>" to be an object`（内层 Input 类型名直接拿到）。
- 错误体还会带 `Did you mean "<近名字段>"?` 建议，可用来发现拼写相近的真实字段。

## 实测（926verdecasino15.com /graphql，2026-11-08）
mutation WithdrawLink($payoutLink: PayoutLinkInput!){generatePayoutLink(payoutLink:$payoutLink){url type}}
- PayoutLinkInput 必填 = withdrawMethodId:String! + amount:Float!；可选 redirectUrls:RedirectUrlsInput
- RedirectUrlsInput = {redirectBackUrl, redirectSuccessUrl, redirectFailUrl, redirectProgressUrl}
- 与充值侧 DepositLinkInput.amount:Decimal(字符串) 不同，提现侧 amount 是 Float!
- cancelPayout(transactionID:String!) 伪 ID → 400 E_GFR_SYSTEM_ERROR
  source.data={type:transaction,kind:local,local:<id>,brand:8}（进 resolver 业务层，无操作级 401）

## 请求预算
每形态 ≤2 条、总 ≤8 条即可闭合一个 Input 的全量字段/类型/必填集；错误体为
{"errors":[{message,locations,extensions.category:"graphql"}]} 数组，逐条 parse 即可。