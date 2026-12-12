# Streamlit 交互面：先重建 widget 树，再决定打不打（本环境实测负例）

## 为什么先重建树
Streamlit 的业务能力只在「提交 widget 状态后重跑脚本」时触发，但**能被注入的只有那些真正承载自由文本的控件**。
盲目构造 widgetStates 去打 `ffmpeg` 参数注入，等于在赌树里有 `text_input`。先花 1 个 rerun 拿到完整树，看元素类型分布，
就能一次性把整类假设否掉——比逐个控件试错省几个数量级。

## 元素类型判定（proto 字段号 → Streamlit 组件）
| Delta.new_element 字段 | 组件 | 是否可承载路径/URL/文件名 |
|---|---|---|
| f19 | button | 否（只能 triggerValue=true 触发） |
| f20 | checkbox | 否（bool） |
| f23 | radio | 否（枚举 options） |
| f25 | selectbox | 否（枚举 options） |
| f29 | markdown | 否（服务端输出） |
| f30 | alert | 否（服务端输出，format 1=error 2=info 3=warning 4=success） |
| f31 | file_uploader | **是**（但需真实文件内容，属上传面） |
| f44 | spinner | 否 |
| f47 | heading | 否 |
| f26 / f27 / f28 / f40 | text_input / text_area / number_input / chat_input | **是（首选注入面）** |

字段号会随 Streamlit 版本漂移（1.53.x 实测如上），务必与 `label` / `options` / `value` 的存在形态交叉验证，
不要单凭字段号下结论。

## queryString 通道的正确验法（正负对照，不能只看有没有报错）
1. 正样本 `project=/etc/hostname`，负样本 `project=/no_such_path_zzz9`，各发 1 个 rerunScript。
2. 两份 raw 帧先做「抹掉 uuid/32hex 后逐字节 diff」。
3. 再 `grep -c -a` 探针串与关键字（`Traceback` / `ffmpeg` / `ffprobe` / `/etc/`）。
4. **判据**：如果 diff 只差 session_id 与若干 delta hash、探针串计数为 0，就说明 app.py 根本没读 `st.query_params`/`st.experimental_get_query_params`，
   该通道对业务逻辑零影响。若 diff 里出现了探针值被回显进 label/options/markdown，那才是有消费点，值得继续。

## 本轮实测结论（video.newelegant.com.hk，Streamlit 1.53.1）
- 树内元素：button×3（刷新项目列表 / 自动生成文案 / 生成配音）、radio×1（选择生成模式，4 项）、checkbox×2（默认 True）、selectbox×1（文案风格，4 项）、heading×3、markdown×2、alert×2（「未找到项目」info、「👈 请从左侧选择一个项目开始」warning）、spinner×1、divider×3、caption×2。
- **无 text_input / text_area / number_input / chat_input / file_uploader** ⇒ 「用户输入的路径喂 ffmpeg」这一整类假设不成立。
- queryString 正负样本 24 帧除 session id 外逐字节一致，探针串出现 0 次 ⇒ 该信道不消费。
- 全树无 `Element.exception`（无 traceback）⇒ 也没有「异常回显绝对路径」的次生泄露。
- 遗留可打的唯一非枚举动作：`button(刷新项目列表)` 的 triggerValue 会再走一次目录枚举；若后端把 NAS 目录名渲染进后续 radio/selectbox 的 options，
  则升级为「目录名枚举 → 项目名路径穿越 → ffmpeg 参数注入」链。**前提是树里出现 options 长度变化**——没有变化就说明服务账号无读权或 NAS 未挂载，此路彻底放弃。

## 证伪条件（写下来再报结论）
- 若触发 `刷新项目列表` 后 options 中出现任何文件系统条目 → 上面的「空转」结论被推翻。
- 若后续版本树里出现 f26/f27/f28/f40 元素 → 「无自由文本字段」结论失效，需重测。

## 顺带收获：f18 是脚本运行 trace
`ForwardMsg` 的 `f18`（NewSession 之外的 debug/trace 消息）会把 app.py 本次运行的**完整调用序列**下发：
`schema_name` + 每个参数的类型（str/bool/list/function/NoneType）+ 长度（`len:N` / `val:True` / 元素个数）。
零凭据即可拿到脚本骨架（哪些 widget 在什么顺序被调用、options 有几个、help 文案多长），
本环境同帧还带 `server.port` / `server.address` / `uvloop` / `linux` / `('UTC','UTC')` / `tornado` 运行时配置键。
这是审计该应用逻辑最省力的一手材料，比猜 widgetStates 强得多。