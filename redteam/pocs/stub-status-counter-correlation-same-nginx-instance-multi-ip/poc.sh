#!/usr/bin/env bash
# 判定多个 IP/入口是否由同一个 nginx 进程服务
# 原理：stub_status 的 accepts/handled/requests/Active 是进程级全局计数，
#       同一进程下不同 IP 的取值几乎同步；独立实例则各自线性增长、互不相关。
#
# 前置：每个 IP 都能用 Host: 127.0.0.1 命中 /nginx_status（手法见 kb#794 / kb#486）
#       本机若挂 HTTP 代理必须 --noproxy '*'，否则代理按 Host 分流会造成伪同步
# 用法：bash stub_status_same_instance.sh <IP_A> <IP_B> [<IP_C> ...]
set -u

PATH_STUB="/nginx_status"
COMMON="--noproxy * -sS -m 8 --connect-timeout 5"

if [ $# -lt 2 ]; then
  echo "usage: $0 <IP_A> <IP_B> [<IP_C> ...]" >&2
  exit 2
fi
IPS=("$@")

sample() { # sample <ip>
  curl ${COMMON} -D - -H 'Host: 127.0.0.1' "http://$1${PATH_STUB}" 2>&1 | sed -n '1,12p'
}

echo "===== [0] 阴性对照：不存在 Host（应为 404，不含指标）====="
for ip in "${IPS[@]}"; do
  echo "--- ${ip} Host: zzz.invalid"
  curl ${COMMON} -o /dev/null -w '    -> %{http_code} %{size_download}B\n' \
       -H 'Host: zzz.invalid' "http://${ip}${PATH_STUB}" 2>/dev/null
done

echo
echo "===== [1] 第一轮：背靠背采样（中间不要插其他请求）====="
declare -A R1
for ip in "${IPS[@]}"; do
  echo "--- ${ip}"
  out=$(sample "$ip"); echo "$out"
  R1[$ip]=$(echo "$out" | grep -A1 'accepts handled' | tail -1)
  echo
done

echo "===== [2] 等待 5s 后第二轮（验证计数在增长，排除静态快照）====="
sleep 5
declare -A R2
for ip in "${IPS[@]}"; do
  echo "--- ${ip} (round2)"
  out=$(sample "$ip"); echo "$out"
  R2[$ip]=$(echo "$out" | grep -A1 'accepts handled' | tail -1)
  echo
done

echo "===== [3] 对比表（accepts handled requests）====="
for ip in "${IPS[@]}"; do
  printf '%-18s R1:%-26s R2:%s\n' "$ip" "${R1[$ip]:-N/A}" "${R2[$ip]:-N/A}"
done

# ---- 判定要点 ----
# 1) 两 IP 的 accepts/handled/requests 相差个位数甚至相同，且 Active/Reading/Writing/Waiting
#    基本一致、同步起伏  => 同一个 nginx 进程，可合并为同一资产实体；
# 2) 两组计数各自单调增长、量级长期不重合、Active 毫不相关 => 独立实例，不要合并；
# 3) 若某 IP 在第一轮就返回 404/548B => 该 IP 没有这个内部 vhost，不能参与比较，
#    别把「都没命中」误读成「都不同实例」；
# 4) 采样间隔内自己还在扫路径会污染计数器，先停手再采，差值应以「远小于两轮采样增量」为准。

exit 0