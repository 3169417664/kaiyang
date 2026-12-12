#!/bin/bash
# Peatio 公开 webhook 钱包存在性枚举 + 写路径判定
T=${1:-https://exchange.ex5.com}
B="$T/api/v2/peatio/public/webhooks"
for a in bitcoind geth parity gnosis ow_hdwallet opendax opendax_cloud bitgo electrum tron litecoin dash bitcoincash ripple solana bitcoin ethereum; do
  out=$(curl -s --noproxy '*' -o /tmp/gw.$$ -w '%{http_code} %{size_download}' -X POST "$B/$a/deposit")
  echo "$a -> $out $(head -c 80 /tmp/gw.$$ | tr -d '\n')"
  sleep 1
done
rm -f /tmp/gw.$$
# 关键源码（openware-peatio 36895e2）：
# app/api/v2/webhooks_helpers.rb#process_deposit_event
#   Wallet.where(status: :active, kind: :deposit, gateway: request.params[:adapter]).each
#   next unless service.adapter.respond_to?(:trigger_webhook_event)
# lib/peatio/opendax_cloud/wallet.rb:72  唯一 trigger_webhook_event，ES256 验签
# config/initializers/wallet_api.rb      registry 仅 bitcoind/geth/parity/gnosis/ow_hdwallet/opendax/opendax_cloud
