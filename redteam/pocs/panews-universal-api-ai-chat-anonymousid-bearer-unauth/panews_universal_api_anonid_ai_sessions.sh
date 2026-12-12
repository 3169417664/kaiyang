#!/usr/bin/env bash
# PANews universal-api：anonymousId 即唯一鉴权凭据 → 无会话读取/续写匿名 AI 会话
# 用法: bash panews_universal_api_anonid_ai_sessions.sh [ANON_ID]
# 不改动他人数据；所有 UUID 请自建。直连优先（有系统代理时 --noproxy '*'）
set -u
API="https://universal-api.panewslab.com"
ANON="${1:-aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee}"
CURL="curl -sS --noproxy * -H Accept:application/json"

echo "== 1) 读该 anonymousId 名下全部会话（无 Cookie / 无 PA-User-Session 头）=="
$CURL -w '\n[http %{http_code} len=%{size_download}]\n' \
  "$API/ai/chat/conversations?anonymousId=$ANON"

echo "== 2) 自选 anonymousId 建会话/续写（SSE）=="
curl -sS --noproxy '*' -D - -o /tmp/sse.out \
  -H 'Content-Type: application/json' -H 'Accept: text/event-stream' \
  -X POST "$API/ai/chat" \
  --data "{\"message\":\"记住一个暗号：ORANGE-7Q。只回复好的。\",\"anonymousId\":\"$ANON\"}"
echo "--- SSE 前几行 ---"; head -5 /tmp/sse.out
echo "--- 看响应头 pa-ai-chat-conversation-id 取会话 id ---"

echo "== 3) 硬判据：换另一个 anon 读同一会话应 403 Invalid anonymous ID =="
CONV="<上一步响应头里的 conversation-id>"
$CURL -w '\n[http %{http_code}]\n' \
  "$API/ai/chat/conversations/$CONV/messages?anonymousId=bbbbbbbb-cccc-4ddd-8eee-ffffffffffff"

# ---- 前端侧取证（Playwright，全新 profile，别复用已登录态）----
# page.goto("https://www.panewslab.com/zh/search")
# document.cookie -> panews-language=zh; panews-ai-anon=<uuid>
# context.cookies() -> {domain:"www.panewslab.com", httpOnly:False, secure:False,
#                       sameSite:"Lax", expires:-1}
# 静态核对（www v2 chunk，仅一处）：
#   D47lotOt.js: ye=le('panews-ai-anon',{default:()=>crypto.randomUUID()}); n.anonymousId=ye.value

# ---- 原始请求样本 ----
# GET /ai/chat/conversations?anonymousId=11111111-2222-4333-8444-555555555555 HTTP/1.1
# Host: universal-api.panewslab.com
# Accept: application/json
#
# POST /ai/chat HTTP/1.1
# Host: universal-api.panewslab.com
# Content-Type: application/json
# Accept: text/event-stream
#
# {"message":"...","anonymousId":"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"}
# resp: 200, pa-ai-chat-conversation-id: <uuid>
#       data: {"type":"text-delta","delta":"好的"}
