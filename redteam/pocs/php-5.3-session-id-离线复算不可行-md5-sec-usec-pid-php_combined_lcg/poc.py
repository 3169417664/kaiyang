# 结构判据（observed）
# 9/9 样本: len=26, chars in "0123456789abcdefghijklmnopqrstuv", sid[-1] in "01234567"
#
# 派生式（php-src 5.3 ext/session/session.c）
# buf = "%lu%lu%u%u" % (tv_sec, tv_usec, getpid(), (unsigned)(php_combined_lcg()*10000000))
# sid = expand5(md5(buf), 26)
#
# 关键：php_combined_lcg() 的 s1/s2 在进程 MINIT 时由 libc rand(GENERATE_SEED=time*pid*usec) 播种，
#       FPM worker 跨请求复用 -> 外部不可观测；session.entropy_file=/dev/urandom 时再混 32B 真随机。
#
# 实测吞吐：Python hashlib 0.31M md5/s/core；C+8 核上限约 1.6e8/s -> 6.55e17 / 1.6e8 ≈ 130 年/样本
