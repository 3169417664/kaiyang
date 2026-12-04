#!/usr/bin/env bash
# sandbox-bench.sh — KAIYANG 沙箱启动/短命令开销对比
#
# 对比 off（宿主直跑）与 enforce（沙箱执行）下同一组 10 个短命令的平均耗时。
# 只做本地计算/文件操作，不访问网络，避免目标/代理抖动污染结果。
#
# 用法：
#   ./scripts/sandbox-bench.sh
#   ./scripts/sandbox-bench.sh --sandbox-exec /usr/local/bin/kaiyang-sandbox-exec
#   ./scripts/sandbox-bench.sh --mode off --runs 20
#   ./scripts/sandbox-bench.sh --max-overhead-pct 30 --max-startup-ms 800
#
# 判定口径：
#   - 先做 --warmup 次预热（默认 2），再对每个命令采样 --runs 次（默认 10）。
#   - “平均耗时”= 100 个样本（10 命令 × runs）的算术平均（微秒精度）。
#   - “启动延迟”= 单独测量一次 `true` 的耗时（含执行器/bwrap 启动）。
#   - 退出码：0 完成；2 环境不支持；3 enforce 通道不可用；4 超出阈值。
#
# 注意：enforce 未提供执行器时用 bwrap 按 e2e 相同策略模拟，仅用于容量评估；
#       正式数字应在接入产品执行器、关闭并发任务后采集。

set -uo pipefail

APP_DIR="/opt/kaiyang"
TASK_ROOT=""
TASK_DIR=""
SANDBOX_EXEC="${KAIYANG_SANDBOX_EXEC:-}"
LANE="auto"
MODE="both"
RUNS=10
WARMUP=2
TIMEOUT=15
KEEP=0
MAX_OVERHEAD_PCT=""
MAX_STARTUP_MS=""
WORK_TMP=""
BWRAP_BIN=""
SBX_ARGS=()

if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_CYN=$'\033[36m'; C_DIM=$'\033[2m'; C_RST=$'\033[0m'
else
  C_RED=""; C_GRN=""; C_YEL=""; C_CYN=""; C_DIM=""; C_RST=""
fi

usage() {
  awk 'NR==1{next} /^set -uo/{exit} {sub(/^# ?/,""); print}' "$0"
  cat <<'EOF'

Options:
  --sandbox-exec PATH      产品沙箱执行器（契约同 sandbox-e2e.sh）
  --app-dir PATH           KAIYANG 安装目录（默认 /opt/kaiyang）
  --task-root PATH         任务根目录（默认 <app-dir>/data/tasks）
  --lane auto|bwrap|exec   单位置通道（--mode both 时用于 enforce）
  --mode off|enforce|both  默认 both
  --runs N                 每个命令采样次数（默认 10）
  --warmup N               预热次数（默认 2）
  --timeout SEC            单条命令超时（默认 15）
  --max-overhead-pct N     平均开销百分比阈值，超出退出 4
  --max-startup-ms N       启动延迟阈值（毫秒），超出退出 4
  --keep                   保留临时目录
  -h, --help               显示帮助
EOF
}

die() { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RST" "$*" >&2; exit 2; }
have() { command -v "$1" >/dev/null 2>&1; }
qq() { printf '%q' "$1"; }

cleanup() {
  if [[ "$KEEP" != "1" ]]; then
    [[ -n "$TASK_DIR" && -d "$TASK_DIR" ]] && rm -rf "$TASK_DIR"
    [[ -n "$WORK_TMP" && -d "$WORK_TMP" ]] && rm -rf "$WORK_TMP"
  else
    [[ -n "$TASK_DIR" ]] && printf '保留任务目录：%s\n' "$TASK_DIR"
    [[ -n "$WORK_TMP" ]] && printf '保留工作目录：%s\n' "$WORK_TMP"
  fi
}
trap cleanup EXIT INT TERM

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sandbox-exec) SANDBOX_EXEC="${2:-}"; shift 2 ;;
    --app-dir) APP_DIR="${2:-}"; shift 2 ;;
    --task-root) TASK_ROOT="${2:-}"; shift 2 ;;
    --lane) LANE="${2:-}"; shift 2 ;;
    --mode) MODE="${2:-}"; shift 2 ;;
    --runs) RUNS="${2:-}"; shift 2 ;;
    --warmup) WARMUP="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT="${2:-}"; shift 2 ;;
    --max-overhead-pct) MAX_OVERHEAD_PCT="${2:-}"; shift 2 ;;
    --max-startup-ms) MAX_STARTUP_MS="${2:-}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数：$1（--help 查看用法）" ;;
  esac
done

case "$MODE" in off|enforce|both) ;; *) die "--mode 只能是 off|enforce|both" ;; esac
case "$LANE" in auto|bwrap|exec) ;; *) die "--lane 只能是 auto|bwrap|exec" ;; esac
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || die "--runs 必须是正整数"
[[ "$WARMUP" =~ ^[0-9]+$ ]] || die "--warmup 必须是非负整数"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || die "--timeout 必须是整数秒"
[[ -n "$TASK_ROOT" ]] || TASK_ROOT="$APP_DIR/data/tasks"
[[ -n "$SANDBOX_EXEC" && "$LANE" == "auto" ]] && LANE="exec"
[[ "$LANE" == "auto" ]] && LANE="bwrap"

# GNU date 纳秒时间戳是测量前提。
NOW_NS=$(date +%s%N 2>/dev/null || true)
if [[ ! "$NOW_NS" =~ ^[0-9]+$ ]]; then
  die "当前 date 不支持 %N，无法做微秒级测量（需要 GNU coreutils）"
fi

if [[ "$MODE" == "off" || "$MODE" == "both" ]]; then
  :
fi
if [[ "$MODE" == "enforce" || "$MODE" == "both" ]]; then
  if [[ "$LANE" == "exec" ]]; then
    [[ -x "$SANDBOX_EXEC" ]] || die "enforce 执行器不可执行：$SANDBOX_EXEC"
  else
    have bwrap || die "enforce 需要 bwrap 或 --sandbox-exec"
    BWRAP_BIN="$(command -v bwrap)"
  fi
fi

WORK_TMP=$(mktemp -d 2>/dev/null) || die "mktemp 失败"
if [[ -d "$TASK_ROOT" ]] && [[ -w "$TASK_ROOT" ]]; then
  TASK_DIR=$(mktemp -d "$TASK_ROOT/.sandbox-bench.XXXXXX" 2>/dev/null || true)
fi
if [[ -z "$TASK_DIR" ]]; then
  TASK_DIR=$(mktemp -d /tmp/kaiyang-sandbox-bench.XXXXXX 2>/dev/null) || die "无法创建任务目录"
  printf '%s[WARN]%s 任务根不可写，回退 /tmp：%s\n' "$C_YEL" "$C_RST" "$TASK_DIR"
fi
chmod 700 "$TASK_DIR" 2>/dev/null || true
mkdir -p "$TASK_DIR/home" 2>/dev/null || true

build_bwrap_args() {
  SBX_ARGS=(
    "$BWRAP_BIN" --die-with-parent --new-session
    --unshare-user --unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try
    --ro-bind / /
    --dev /dev --proc /proc
    --tmpfs /tmp --tmpfs /home
  )
  [[ -e /root ]] && SBX_ARGS+=(--tmpfs /root)
  if [[ -e /app ]]; then
    SBX_ARGS+=(--tmpfs /app --remount-ro /app)
  fi
  if [[ -d "$APP_DIR" ]]; then
    SBX_ARGS+=(--tmpfs "$APP_DIR" --dir "$TASK_ROOT" --dir "$TASK_DIR" --remount-ro "$APP_DIR")
  else
    SBX_ARGS+=(--dir "$TASK_DIR")
  fi
  SBX_ARGS+=(
    --bind "$TASK_DIR" "$TASK_DIR"
    --chdir "$TASK_DIR"
    --clearenv
    --setenv PATH "$PATH"
    --setenv HOME /home
    --setenv TMPDIR /tmp
    --setenv LANG C.UTF-8
    --cap-drop ALL
  )
  [[ -e /run/kaiyang ]] && SBX_ARGS+=(--tmpfs /run/kaiyang)
}
[[ "$LANE" == "bwrap" ]] && build_bwrap_args

# 10 个短命令：不触网、不依赖外部服务，覆盖 shell/文件/进程/解释器启动。
CMDS=(
  "true"
  "id >/dev/null"
  "pwd >/dev/null"
  "printf ok >/dev/null"
  "ls -A /tmp >/dev/null"
  "head -1 /etc/passwd >/dev/null"
  "uname -r >/dev/null"
  "date +%s >/dev/null"
  "python3 -c 'pass'"
  "sh -c 'printf x > $(qq "$TASK_DIR/bench-write")'"
)

run_one() { # mode cmd -> 微秒（stdout）
  local mode="$1" cmd="$2"
  local t0 t1 rc
  t0=$(date +%s%N)
  if [[ "$mode" == "off" ]]; then
    ( cd "$TASK_DIR" && timeout "$TIMEOUT" /bin/sh -c "$cmd" ) >/dev/null 2>&1
    rc=$?
  elif [[ "$LANE" == "exec" ]]; then
    timeout "$TIMEOUT" "$SANDBOX_EXEC" --task-dir "$TASK_DIR" -- /bin/sh -c "$cmd" >/dev/null 2>&1
    rc=$?
  else
    timeout "$TIMEOUT" "${SBX_ARGS[@]}" /bin/sh -c "$cmd" >/dev/null 2>&1
    rc=$?
  fi
  t1=$(date +%s%N)
  if [[ "$rc" -eq 124 ]]; then
    printf 'timeout\n' >&2
    return 1
  fi
  if [[ "$rc" -ne 0 ]]; then
    printf 'rc=%s\n' "$rc" >&2
    return 1
  fi
  echo $(( (t1 - t0) / 1000 ))
}

bench_mode() { # mode -> 输出总微秒、样本数、失败数
  local mode="$1" warm i cmd us
  local total=0 count=0 failed=0
  for ((warm=0; warm<WARMUP; warm++)); do
    for cmd in "${CMDS[@]}"; do
      run_one "$mode" "$cmd" >/dev/null 2>&1 || true
    done
  done
  for ((i=0; i<RUNS; i++)); do
    for cmd in "${CMDS[@]}"; do
      if us=$(run_one "$mode" "$cmd" 2>/dev/null); then
        total=$((total + us)); count=$((count + 1))
      else
        failed=$((failed + 1))
      fi
    done
  done
  printf '%s %s %s\n' "$total" "$count" "$failed"
}

fmt_us() { # 微秒 -> x.xxx ms
  local us="$1"
  printf '%d.%03d ms' $((us / 1000)) $((us % 1000))
}

startup_one() { # mode -> 微秒
  run_one "$1" "true"
}

printf '=== KAIYANG 沙箱性能对比 ===\n'
printf 'lane=%s mode=%s runs=%s warmup=%s task=%s\n' "$LANE" "$MODE" "$RUNS" "$WARMUP" "$TASK_DIR"

OFF_TOTAL=0; OFF_COUNT=0; OFF_FAILED=0
ENF_TOTAL=0; ENF_COUNT=0; ENF_FAILED=0
OFF_START=0; ENF_START=0

if [[ "$MODE" == "off" || "$MODE" == "both" ]]; then
  printf '\n%s[off]%s 宿主直跑\n' "$C_CYN" "$C_RST"
  read -r OFF_TOTAL OFF_COUNT OFF_FAILED <<<"$(bench_mode off)"
  OFF_START=$(startup_one off 2>/dev/null || echo 0)
  if [[ "$OFF_COUNT" -gt 0 ]]; then
    printf '  样本=%d 失败=%d 平均=%s 启动=%s\n' \
      "$OFF_COUNT" "$OFF_FAILED" "$(fmt_us $((OFF_TOTAL / OFF_COUNT)))" "$(fmt_us "$OFF_START")"
  else
    printf '%s  无有效样本%s\n' "$C_RED" "$C_RST"
  fi
fi

if [[ "$MODE" == "enforce" || "$MODE" == "both" ]]; then
  printf '\n%s[enforce]%s 沙箱执行（%s）\n' "$C_CYN" "$C_RST" "$LANE"
  read -r ENF_TOTAL ENF_COUNT ENF_FAILED <<<"$(bench_mode enforce)"
  ENF_START=$(startup_one enforce 2>/dev/null || echo 0)
  if [[ "$ENF_COUNT" -gt 0 ]]; then
    printf '  样本=%d 失败=%d 平均=%s 启动=%s\n' \
      "$ENF_COUNT" "$ENF_FAILED" "$(fmt_us $((ENF_TOTAL / ENF_COUNT)))" "$(fmt_us "$ENF_START")"
  else
    printf '%s  无有效样本（执行器/bwrap 不可用或命令全部失败）%s\n' "$C_RED" "$C_RST"
    exit 3
  fi
fi

if [[ "$MODE" == "both" && "$OFF_COUNT" -gt 0 && "$ENF_COUNT" -gt 0 ]]; then
  OFF_AVG=$((OFF_TOTAL / OFF_COUNT))
  ENF_AVG=$((ENF_TOTAL / ENF_COUNT))
  overhead=$(awk -v o="$OFF_AVG" -v e="$ENF_AVG" 'BEGIN{ if(o<=0){print "n/a"} else {printf "%.1f", (e-o)*100.0/o} }')
  printf '\n%s── 对比 ──%s\n' "$C_CYN" "$C_RST"
  printf '  平均耗时：off=%s enforce=%s 开销=%s%%\n' \
    "$(fmt_us "$OFF_AVG")" "$(fmt_us "$ENF_AVG")" "$overhead"
  printf '  启动延迟：off=%s enforce=%s 增量=%s\n' \
    "$(fmt_us "$OFF_START")" "$(fmt_us "$ENF_START")" "$(fmt_us $((ENF_START - OFF_START)))"

  rc=0
  if [[ -n "$MAX_OVERHEAD_PCT" && "$overhead" != "n/a" ]] \
     && awk -v v="$overhead" -v m="$MAX_OVERHEAD_PCT" 'BEGIN{exit !(v>m)}'; then
    printf '%s[FAIL]%s 平均开销 %s%% > 阈值 %s%%\n' "$C_RED" "$C_RST" "$overhead" "$MAX_OVERHEAD_PCT"
    rc=4
  fi
  if [[ -n "$MAX_STARTUP_MS" ]] \
     && awk -v v="$((ENF_START / 1000))" -v m="$MAX_STARTUP_MS" 'BEGIN{exit !(v>m)}'; then
    printf '%s[FAIL]%s 启动延迟 %dms > 阈值 %sms\n' "$C_RED" "$C_RST" "$((ENF_START / 1000))" "$MAX_STARTUP_MS"
    rc=4
  fi
  [[ "$rc" -ne 0 ]] && exit "$rc"
fi

if [[ "$ENF_FAILED" -gt 0 ]]; then
  printf '%s[WARN]%s enforce 有 %d 个样本失败（超时/非零退出），平均值仅含成功样本\n' "$C_YEL" "$C_RST" "$ENF_FAILED"
fi
exit 0
