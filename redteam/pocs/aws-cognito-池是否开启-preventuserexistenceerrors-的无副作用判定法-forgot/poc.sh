#!/usr/bin/env bash
# Cognito PreventUserExistenceErrors 模式判定（只对随机不存在标识发包，无副作用）
REGION="us-east-1"; CLIENT="<app_client_id>"; U="zzz-noexist-$(date +%s)-$RANDOM@example.invalid"
ep="https://cognito-idp.${REGION}.amazonaws.com/"
call() { # $1=Target $2=body
  curl.exe -s -k --noproxy '*' -X POST "$ep" \
    -H "Content-Type: application/x-amz-json-1.1" \
    -H "X-Amz-Target: AWSCognitoIdentityProviderService.$1" \
    --data-binary "$2" -w "  <- HTTP %{http_code} len=%{size_download}\n"
}
echo "[ForgotPassword]"; call ForgotPassword "{\"ClientId\":\"$CLIENT\",\"Username\":\"$U\"}"
echo "[ConfirmSignUp]";  call ConfirmSignUp  "{\"ClientId\":\"$CLIENT\",\"Username\":\"$U\",\"ConfirmationCode\":\"000000\"}"
echo "[ResendConfirmationCode]"; call ResendConfirmationCode "{\"ClientId\":\"$CLIENT\",\"Username\":\"$U\"}"
# 判定：
#  ForgotPassword 400 UserNotFoundException + ConfirmSignUp 400 UserNotFoundException  => LEGACY（ConfirmSignUp 假码可枚举：CONFIRMED 分支有独立文案）
#  ForgotPassword 200 伪造 CodeDeliveryDetails（Destination 回显输入首字符）+ ConfirmSignUp 统一 ExpiredCodeException/CodeMismatch => ENABLED（不要枚举）
#  有自控已确认号时补一发 ConfirmSignUp 正控：LEGACY 回 "User cannot be confirmed. Current status is CONFIRMED"(101B)。