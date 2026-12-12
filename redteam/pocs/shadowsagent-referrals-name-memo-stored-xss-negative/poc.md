## 结论
updateMemo 的 name/memo 可匿名改写（IDOR write 成立），但**不是**存储型 XSS：/referrals 与 /search 的 MUI DataGrid 单元格输出为 `&lt;img src=x onerror=&quot;...&quot;&gt;` 文本，DOM 中无 img 元素、document.title 不变。全部 5 个页面 chunk 无 dangerouslySetInnerHTML/.innerHTML/document.write。

## 复现要点
- 写入：POST https://mainnet-9988a4bbf9a5f1cb.shadowsagent.net/9a5415a2333c1/api/v1/community/referrals/updateMemo {"member":"<真实member>","name":"<img src=x onerror=\"document.title='T'\">","memo":""} → 200 true
- 渲染面 1：/referrals 输入父地址 → 查询下级地址，目标行 name 单元格转义。
- 渲染面 2：/search 数据源 POST /community/referralsMemo {"offset":0,"limit":100}，limit 上限 1000、total 52449；第 4 页需滚动 MUI 虚拟列表渲染目标行，同样转义。
- 收尾：原值回写 updateMemo，回读一致。

## 复用提示
该字段只能用于内容篡改/仿冒（钓鱼文案），不要再花预算升级为 XSS。若前端改版引入 dangerouslySetInnerHTML 再复测。