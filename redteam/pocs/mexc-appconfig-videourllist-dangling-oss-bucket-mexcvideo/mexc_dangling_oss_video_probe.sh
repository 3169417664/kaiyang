# MEXC App 视频源桶 mexcvideo（cn-hongkong）悬空引用 —— 只读判定与"可抢注性"边界

## 结论
- 引用真实存在：App 公开配置 `appUrlConfigure.json` 的 `videoUrlList` 把
  `https://mexcvideo.oss-cn-hongkong.aliyuncs.com/` 作为保证金/教程视频源。
- 桶确实不存在：该主机 GET `/` 返回 `404 NoSuchBucket`（不是私有 403）。
- 阿里云 OSS 桶名删除后不做保留 ⇒ 任何阿里云账号可在 cn-hongkong 重建同名桶
  并上传同名 key，从而替换官方 App 内视频位内容。
- 本轮按 RoE 只读：未注册、未创建、未写入任何桶；**接管可行性为推断**，
  "App 真的播放被替换内容"需动态验证（安装官方 App、进对应视频页、抓播放请求）。

## 复现步骤（零凭据，只读）

### 0) 环境
```bash
# 有系统代理 / mitm / TUN 时必须直连，否则拿到的是代理伪造页
alias c='curl -sS --noproxy "*"'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
```

### 1) 取引用：App 配置里的对象存储主机
```bash
c -A "$UA" -D - "https://appconfig.mocortech.com/app/appUrlConfigure.json" -o appUrlConfigure.json
# HTTP/2 200, content-type: application/json, ~72967B（server: AmazonS3 / CloudFront）
python3 - <<'EOF'
import re
d = open('appUrlConfigure.json', encoding='utf-8', errors='replace').read()
hosts = sorted(set(re.findall(
    r'https?://([a-z0-9.\-]+(?:aliyuncs\.com|amazonaws\.com|myqcloud\.com|blob\.core\.windows\.net))', d, re.I)))
for h in hosts:
    print(h)
print('--- 上下文定位 ---')
for m in re.finditer(r'videoUrlList', d):
    print(d[max(0, m.start()-80):m.start()+300].replace('\n', ' ')[:400])
EOF
```
命中：`mexcvideo.oss-cn-hongkong.aliyuncs.com`（`videoUrlList` 中反复出现）。

### 2) 一发定桶状态（核心判据：读错误体 Code，不看状态码）
```bash
c -A "$UA" -D - "https://mexcvideo.oss-cn-hongkong.aliyuncs.com/"
```
实测：
```
HTTP 404
<?xml version="1.0" encoding="UTF-8"?>
<Error>
  <Code>NoSuchBucket</Code>
  <Message>The specified bucket does not exist.</Message>
  <RequestId>...</RequestId>
  <HostId>mexcvideo.oss-cn-hongkong.aliyuncs.com</HostId>
</Error>
```
判据表：

| 回显 | 含义 | 后续 |
|---|---|---|
| 404 + `NoSuchBucket` | 桶不存在，同地域同名桶可被第三方重建 | 风险成立，去 3) 排除伪造 |
| 403 + `AccessDenied` / `does not have READ permission` | 桶存在且私有（ListBucket 关闭） | 风险不成立，收手 |
| 200 + `<ListBucketResult>` | 桶公开可列 | 另一类问题（信息泄露） |
| 其他 region 回 403、本 region 回 404 | 桶在别处 | 按实际 region 重判，别急着下结论 |

关键区别：**NoSuchBucket ≠ 权限隐藏**。阿里云对不存在的桶返回 404 + NoSuchBucket，
对存在但无权限的桶返回 403 + AccessDenied。这两个语义不能混。

### 3) 必做阴性对照（证明 404 不是统一拦截层/CDN 兜底）
```bash
for h in \
  mexc-rainbown-activityimages.s3.ap-northeast-1.amazonaws.com \
  learn.mocortech.com \
  mexcvideo.oss-cn-hongkong.aliyuncs.com ; do
  echo "== $h"
  c -A "$UA" -o /dev/null -w '  code=%{http_code} size=%{size_download}\n' "https://$h/"
done
```
实测对照：`mexc-rainbown-activityimages` 桶根 `403 AccessDenied`（桶存在且私有；
说明该 edge 并不会把所有桶根请求改成 404），`learn.mocortech.com` 正常
CloudFront TLS 握手 —— 因此 `mexcvideo` 的 `404 NoSuchBucket` 是真实桶状态。

## 抢注可行性与影响边界（推断，未执行）
- 阿里云 OSS 桶名在删除后不保留，注册即得；只要同名同地域即可命中。
- 上传与配置引用完全一致的 key（需从 videoUrlList 里抄出具体对象路径）
  即可在官方 App 原视频位投放任意内容：钓鱼引导、虚假充值地址/客服号、误导性公告视频。
- 影响上限：**内容劫持**，不构成代码执行、不触达用户资金/凭据（除非视频本身诱导）。
- 证伪条件（任一成立则判断不成立）：
  1) MEXC 仍持有该桶名（桶存在于其他 region，或用别名/重定向保留）；
  2) App 实际不消费 `videoUrlList`（不加载该 URL，视频走别的源）；
  3) 该主机其实是走 CloudFront/自定义域回源，并非直连 OSS 桶。

## 坑
- 裸 curl 默认 UA 在 CloudFront/WAF 前置下常先吃 403/挑战，必须带浏览器 UA。
- 有系统代理时一定 `--noproxy '*'`，否则 OSS 错误体来自中间层，结论失真。
- 一次只打一个桶、串行 ≥1s，原始响应落盘（本用例落盘
  `/opt/artex/data/tasks/33/i12024/r_video.txt`）便于复核。

## 关联
- 同一配置主机的匿名可读性（域名地图、JPush、riskVerifyWhiteList 等）：
  知识库 `mexc-appconfig-mocortech-anon-json-domain-map`（info-leak，id 30771）。
  本条与其**利用点不同**：那条是"配置内容泄露"，本条是"配置引用的桶已悬空、可被第三方重建"。