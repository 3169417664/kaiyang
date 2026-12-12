# 阴性：第三方 iframe（drive-by）交付在存储分区下失效

## 复现矩阵（Chrome 157，partitioning 开启）
| 阶段 | 上下文 | token | lslen | 注入标记 |
|---|---|---|---|---|
| A 顶层播种 | 首方 | zqdrive40065-token | 8 | — |
| B 第三方 iframe | 127.0.0.1 → 目标 | null | 4 | 无（帧停在 #/login?redirect=…） |
| C 同帧补 token 后改 hash | 第三方 iframe 自身分区 | zqdrive40065-token | 6 | 出现 |
| D 顶层直接打开同链接 | 首方 | zqdrive40065-token | 8 | 出现 |

C/D 是必需对照：C 证明嵌框与 sink 正常，D 证明注入本身没坏，所以 B 的阴性只能归因于存储分区 + 守卫重定向。

## 关键坑（会造假阳性）
Playwright 默认启动参数包含
`--disable-features=...,ThirdPartyStoragePartitioning,...`
用它跑同一实验，iframe 会直接读到顶层 token、注入照常执行 —— 完全错误的阳性。必须
`launch(ignore_default_args=["--disable-features=…ThirdPartyStoragePartitioning…"])`，
并在 `chrome://version` 的 Command Line 里核对 `ThirdPartyStoragePartitioning` 已消失。

## 检测/利用要点
1. 先看目标是否把登录态放 localStorage 且守卫只查存在性（本 SPA 是），这决定了分区后必被重定向。
2. 若登录态在 cookie 且未分区（SameSite=None 的第三方 cookie 默认也被分区，但 Lax/Strict 在子资源里根本不发），行为另算，别照搬。
3. 可行的替代交付面：同 site 上下文（子域）、受害者曾在该 top-level site 下用过同源（分区内已有 token）、或目标栈自行把 token 写进 URL/记忆到非分区存储。

## 旁路线索
B 阶段 iframe 里渲染出来的是 `#/login?redirect=<受控串>`（无 requiresAuth）。若 login 页把 redirect/其它 hash 参数回显进 DOM，则"无需 token 的 drive-by"仍可能存在 —— 本次未测。