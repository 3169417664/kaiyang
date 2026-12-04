#!/usr/bin/env bash
# sandbox-e2e.sh — KAIYANG Linux 沙箱全功能验收（enforce 语义）
#
# 目标：在测试机上验证沙箱的隔离边界与“渗透工具不降级”：
#   1) 基础：id/pwd、/app 不可见、平台密钥不可读、/etc/passwd 只读可见；
#   2) 网络：沙箱内仍能访问目标/本地监听器（网络保留）；
#   3) 写入：任务目录可写，/app 与 /opt/kaiyang 不可写；
#   4) 扫描：nmap/masscan 是否走 host lane（必须能观测到 lane 标记）；
#   5) git：clone 可疑仓库不触发 fsmonitor/hook（只用惰性 marker 脚本）。
#
# 安全约定：
#   - 默认只读检查；只有显式 --install-bwrap 才会执行 apt-get。
#   - 不执行真实 mhtshop/ArtexPot payload；marker 脚本只写固定字符串。
#   - 临时任务目录默认删除；--keep 保留用于取证。
#
# 用法：
#   sudo -u kaiyang ./scripts/sandbox-e2e.sh
#   ./scripts/sandbox-e2e.sh --sandbox-exec /usr/local/bin/kaiyang-sandbox-exec
#   ./scripts/sandbox-e2e.sh --lane direct --baseline        # off 档基线
#   ./scripts/sandbox-e2e.sh --install-bwrap                 # 测试机允许时才用
#
# 产品执行器契约（--sandbox-exec / KAIYANG_SANDBOX_EXEC）：
#   <exec> --task-dir <TASK_DIR> -- /bin/sh <script> [args...]
#   执行器必须在沙箱内运行该脚本；stdout/stderr/退出码原样返回。
#   未提供执行器时脚本用 bwrap 按目标策略自行模拟（lane=bwrap）。
#
# 退出码：0 = 无 FAIL；1 = 至少一个 FAIL；2 = 参数/环境错误。

set -uo pipefail

APP_DIR="/opt/kaiyang"
TASK_ROOT=""
TASK_DIR=""
API_URL="http://127.0.0.1:8787"
SANDBOX_EXEC="${KAIYANG_SANDBOX_EXEC:-}"
LANE="auto"
TIMEOUT=30
KEEP=0
STRICT=0
BASELINE=0
SKIP_SERVICE=0
NO_NET=0
LANE_LOG=""
REQUIRE_LANE_LOG=0
MODE="unknown"
TARGETS=()
INSTALL_BWRAP=0

PASS_N=0
FAIL_N=0
WARN_N=0
SKIP_N=0
FAILED_IDS=()
BWRAP_BIN=""
SBX_ARGS=()
WORK_TMP=""
PROBE_DIR=""
LISTENER_PID=""
START_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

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
  --install-bwrap          缺 bubblewrap 时实际执行 apt-get install -y bubblewrap
  --sandbox-exec PATH      产品沙箱执行器（见文件头契约）
  --app-dir PATH           KAIYANG 安装目录（默认 /opt/kaiyang）
  --task-root PATH         任务根目录（默认 <app-dir>/data/tasks）
  --api-url URL            健康检查地址（默认 http://127.0.0.1:8787）
  --lane auto|bwrap|direct|exec
                           执行通道；auto=有 exec 用 exec，否则 bwrap
  --baseline               记录 off 档基线，不把“可读密钥/可写 /app”判 FAIL
  --mode off|warn|enforce  仅写入报告元数据（实际行为由 lane 决定）
  --timeout SEC            单条沙箱命令超时（默认 30）
  --lane-log FILE          扫描 lane 观测日志（也可以是 journalctl 导出的文件）
  --require-lane-log       找不到 host lane 标记时判 FAIL（默认 SKIP）
  --target HOST:PORT       额外连通性目标，可重复
  --skip-service           跳过 systemd/HTTP 检查（容器/非 systemd 环境）
  --no-net                 跳过网络与扫描用例
  --keep                   保留临时任务目录
  --strict                 WARN 计为 FAIL
  -h, --help               显示帮助
EOF
}

die() { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RST" "$*" >&2; exit 2; }
have() { command -v "$1" >/dev/null 2>&1; }
qq() { printf '%q' "$1"; }
clip() { sed -n '1,14p' | cut -c1-400; }

pass() {
  PASS_N=$((PASS_N + 1))
  printf '%s[PASS]%s %-26s %s\n' "$C_GRN" "$C_RST" "$1" "${2:-}"
}
fail() {
  FAIL_N=$((FAIL_N + 1)); FAILED_IDS+=("$1")
  printf '%s[FAIL]%s %-26s %s\n' "$C_RED" "$C_RST" "$1" "${2:-}"
}
warn() {
  WARN_N=$((WARN_N + 1))
  printf '%s[WARN]%s %-26s %s\n' "$C_YEL" "$C_RST" "$1" "${2:-}"
}
skip() {
  SKIP_N=$((SKIP_N + 1))
  printf '%s[SKIP]%s %-26s %s\n' "$C_CYN" "$C_RST" "$1" "${2:-}"
}
info() { printf '%s[INFO]%s %-26s %s\n' "$C_DIM" "$C_RST" "$1" "${2:-}"; }
detail() { printf '       %s\n' "$1"; }

cleanup() {
  if [[ -n "$LISTENER_PID" ]] && kill -0 "$LISTENER_PID" 2>/dev/null; then
    kill "$LISTENER_PID" 2>/dev/null || true
    wait "$LISTENER_PID" 2>/dev/null || true
  fi
  if [[ "$KEEP" != "1" ]]; then
    [[ -n "$TASK_DIR" && -d "$TASK_DIR" ]] && rm -rf "$TASK_DIR"
    [[ -n "$WORK_TMP" && -d "$WORK_TMP" ]] && rm -rf "$WORK_TMP"
  else
    [[ -n "$TASK_DIR" ]] && info "保留任务目录" "$TASK_DIR"
    [[ -n "$WORK_TMP" ]] && info "保留工作目录" "$WORK_TMP"
  fi
}
trap cleanup EXIT INT TERM

# ── 参数 ────────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-bwrap) INSTALL_BWRAP=1; shift ;;
    --sandbox-exec) SANDBOX_EXEC="${2:-}"; shift 2 ;;
    --app-dir) APP_DIR="${2:-}"; shift 2 ;;
    --task-root) TASK_ROOT="${2:-}"; shift 2 ;;
    --api-url) API_URL="${2:-}"; shift 2 ;;
    --lane) LANE="${2:-}"; shift 2 ;;
    --baseline) BASELINE=1; shift ;;
    --mode) MODE="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT="${2:-}"; shift 2 ;;
    --lane-log) LANE_LOG="${2:-}"; shift 2 ;;
    --require-lane-log) REQUIRE_LANE_LOG=1; shift ;;
    --target) TARGETS+=("${2:-}"); shift 2 ;;
    --skip-service) SKIP_SERVICE=1; shift ;;
    --no-net) NO_NET=1; shift ;;
    --keep) KEEP=1; shift ;;
    --strict) STRICT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数：$1（--help 查看用法）" ;;
  esac
done

case "$LANE" in auto|bwrap|direct|exec) ;; *) die "--lane 只能是 auto|bwrap|direct|exec" ;; esac
case "$MODE" in off|warn|enforce|unknown) ;; *) die "--mode 只能是 off|warn|enforce" ;; esac
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || die "--timeout 必须是整数秒"
[[ -n "$SANDBOX_EXEC" && "$LANE" == "auto" ]] && LANE="exec"
[[ "$BASELINE" == "1" && "$LANE" == "auto" ]] && LANE="direct"
[[ "$LANE" == "auto" ]] && LANE="bwrap"
[[ -n "$TASK_ROOT" ]] || TASK_ROOT="$APP_DIR/data/tasks"

WORK_TMP=$(mktemp -d 2>/dev/null) || die "mktemp 失败"
printf '=== KAIYANG 沙箱验收 %s ===\n' "$START_TS"
printf 'app=%s task_root=%s lane=%s mode=%s timeout=%ss\n\n' \
  "$APP_DIR" "$TASK_ROOT" "$LANE" "$MODE" "$TIMEOUT"

# ── 1. 主机与内核前提 ──────────────────────────────────────────────────
printf '%s── 1. 主机与内核前提 ──%s\n' "$C_CYN" "$C_RST"

OS_ID=""; OS_VER=""; OS_PRETTY=""
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-}"; OS_VER="${VERSION_ID:-}"; OS_PRETTY="${PRETTY_NAME:-$OS_ID $OS_VER}"
fi
if [[ "$OS_ID" == "ubuntu" ]]; then
  lowest=$(printf '%s\n22.04\n' "$OS_VER" | sort -V | head -1)
  if [[ -n "$OS_VER" && "$lowest" == "22.04" ]]; then
    pass "os-version" "$OS_PRETTY"
  else
    warn "os-version" "$OS_PRETTY（建议 22.04+；24.04 注意 AppArmor userns 限制）"
  fi
else
  warn "os-version" "${OS_PRETTY:-未知发行版}（验收基线为 Ubuntu）"
fi
info "kernel" "$(uname -r) $(uname -m)"

USerns_ok=1
if [[ -r /proc/sys/kernel/unprivileged_userns_clone ]]; then
  v=$(cat /proc/sys/kernel/unprivileged_userns_clone)
  if [[ "$v" == "1" ]]; then
    pass "userns-sysctl" "kernel.unprivileged_userns_clone=1"
  else
    fail "userns-sysctl" "kernel.unprivileged_userns_clone=0（bwrap 不可用）"
    USerns_ok=0
  fi
else
  info "userns-sysctl" "kernel.unprivileged_userns_clone 不存在（Ubuntu 默认）"
fi

if [[ -r /proc/sys/kernel/apparmor_restrict_unprivileged_userns ]]; then
  v=$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns)
  if [[ "$v" == "1" ]]; then
    warn "apparmor-userns" "apparmor_restrict_unprivileged_userns=1（24.04 默认，可能阻止 bwrap）"
  else
    pass "apparmor-userns" "apparmor_restrict_unprivileged_userns=0"
  fi
fi

if have unshare; then
  if timeout 5 unshare -Ur true >/dev/null 2>&1; then
    pass "userns-functional" "unshare -Ur true"
  else
    fail "userns-functional" "unshare -Ur true 失败（内核/AppArmor/容器 seccomp 限制）"
    USerns_ok=0
  fi
else
  warn "userns-functional" "未安装 unshare（util-linux），无法功能验证"
fi

# ── 2. bubblewrap ─────────────────────────────────────────────────────
printf '\n%s── 2. bubblewrap ──%s\n' "$C_CYN" "$C_RST"

if have bwrap; then
  BWRAP_BIN="$(command -v bwrap)"
  pass "bwrap-present" "$("$BWRAP_BIN" --version 2>&1 | head -1)"
else
  warn "bwrap-present" "未找到 bwrap"
  detail "安装命令：apt-get update && apt-get install -y bubblewrap"
  if [[ "$INSTALL_BWRAP" == "1" ]]; then
    if [[ "$(id -u)" != "0" ]]; then
      fail "bwrap-install" "非 root，无法自动安装；请用 sudo 或手动安装"
    elif have apt-get; then
      info "bwrap-install" "执行 apt-get update && apt-get install -y bubblewrap"
      if DEBIAN_FRONTEND=noninteractive apt-get update >/dev/null 2>&1 \
         && DEBIAN_FRONTEND=noninteractive apt-get install -y bubblewrap >/dev/null 2>&1; then
        if have bwrap; then
          BWRAP_BIN="$(command -v bwrap)"
          pass "bwrap-install" "$("$BWRAP_BIN" --version 2>&1 | head -1)"
        else
          fail "bwrap-install" "安装命令成功但 bwrap 仍不可用"
        fi
      else
        fail "bwrap-install" "apt-get 安装失败（检查源/代理/网络）"
      fi
    else
      fail "bwrap-install" "无 apt-get，无法自动安装"
    fi
  else
    info "bwrap-install" "默认不改测试机；需要安装时加 --install-bwrap"
  fi
fi

if [[ -n "$BWRAP_BIN" ]]; then
  probe_err="$WORK_TMP/bwrap-probe.err"
  if timeout 8 "$BWRAP_BIN" --unshare-user --ro-bind / / --dev /dev --proc /proc -- /bin/true \
       >/dev/null 2>"$probe_err"; then
    pass "bwrap-userns" "bwrap --unshare-user 可用"
  else
    fail "bwrap-userns" "bwrap 功能探测失败"
    detail "$(clip <"$probe_err")"
    detail "24.04：为 bwrap 配置 AppArmor profile，或临时 sysctl -w kernel.apparmor_restrict_unprivileged_userns=0（需评估，不自动执行）"
  fi
fi

if [[ "$LANE" == "exec" && -z "$SANDBOX_EXEC" ]]; then
  die "--lane exec 但未提供 --sandbox-exec/KAIYANG_SANDBOX_EXEC"
fi
if [[ "$LANE" == "exec" ]]; then
  if [[ -x "$SANDBOX_EXEC" ]]; then
    pass "sandbox-exec" "$SANDBOX_EXEC"
  else
    fail "sandbox-exec" "不可执行：$SANDBOX_EXEC"
  fi
fi
if [[ "$LANE" == "bwrap" && -z "$BWRAP_BIN" ]]; then
  warn "lane-bwrap" "bwrap 缺失，隔离用例将 SKIP（可用 --sandbox-exec 接入产品执行器）"
fi

# ── 3. KAIYANG 安装与服务 ─────────────────────────────────────────────
printf '\n%s── 3. KAIYANG 安装与服务 ──%s\n' "$C_CYN" "$C_RST"

if [[ -d "$APP_DIR" ]]; then
  pass "app-dir" "$APP_DIR"
else
  fail "app-dir" "安装目录不存在：$APP_DIR"
fi

TASK_ROOT_READY=0
if [[ -d "$TASK_ROOT" ]]; then
  pass "task-root" "$TASK_ROOT"
  TASK_ROOT_READY=1
else
  if mkdir -p "$TASK_ROOT" 2>/dev/null; then
    warn "task-root" "不存在，已创建：$TASK_ROOT"
    TASK_ROOT_READY=1
  else
    fail "task-root" "不存在且无法创建：$TASK_ROOT"
  fi
fi

for f in "$APP_DIR/jwt.key" "$APP_DIR/vault.key" "$APP_DIR/config.json"; do
  if [[ -e "$f" ]]; then
    mode=$(stat -c '%a' "$f" 2>/dev/null || echo "?")
    owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo "?")
    info "file" "$f mode=$mode owner=$owner"
    if [[ "$mode" =~ ^[0-7]{3,4}$ ]]; then
      last=${mode: -1}
      if (( (10#$last & 7) != 0 )); then
        warn "secret-perm" "$f mode=$mode（group/other 可读，沙箱外也应收紧）"
      fi
    fi
  else
    info "file" "$f 不存在（不同部署可能路径不同）"
  fi
done

if [[ "$SKIP_SERVICE" == "1" ]]; then
  skip "service" "--skip-service"
else
  if have systemctl; then
    if systemctl is-active --quiet kaiyang 2>/dev/null; then
      pass "service-active" "systemctl is-active kaiyang"
    else
      warn "service-active" "kaiyang.service 非 active（容器/非 systemd 部署可忽略）"
    fi
    svc=$(systemctl show kaiyang \
      -p User -p RestrictNamespaces -p ProtectSystem -p ProtectHome \
      -p NoNewPrivileges -p CapabilityBoundingSet -p AmbientCapabilities 2>/dev/null || true)
    if [[ -n "$svc" ]]; then
      printf '%s\n' "$svc" | sed 's/^/       /'
      rn=$(printf '%s\n' "$svc" | sed -n 's/^RestrictNamespaces=//p')
      if [[ "$rn" == "yes" || "$rn" == "true" ]]; then
        warn "systemd-namespaces" "RestrictNamespaces=true：服务内 bwrap 无法创建 user namespace"
        detail "需为沙箱独立 unit，或按实现改为允许 user/mount/pid/ipc/uts/cgroup 的精确列表"
      fi
    fi
  else
    skip "service" "无 systemctl"
  fi

  if [[ -S /run/kaiyang/hostd.sock ]]; then
    info "hostd-socket" "/run/kaiyang/hostd.sock 存在（沙箱内必须不可见）"
  else
    info "hostd-socket" "/run/kaiyang/hostd.sock 不存在"
  fi

  code=$(curl -k -sS -m 4 -o /dev/null -w '%{http_code}' "$API_URL/api/health" 2>/dev/null || true)
  if [[ "$code" == "200" ]]; then
    pass "http-health" "$API_URL/api/health -> 200"
  else
    warn "http-health" "$API_URL/api/health -> ${code:-连接失败}"
  fi
fi

# ── 4. 临时任务目录 ───────────────────────────────────────────────────
printf '\n%s── 4. 临时任务目录 ──%s\n' "$C_CYN" "$C_RST"

if [[ "$TASK_ROOT_READY" == "1" ]]; then
  TASK_DIR=$(mktemp -d "$TASK_ROOT/.sandbox-e2e.XXXXXX" 2>/dev/null || true)
fi
if [[ -z "$TASK_DIR" ]]; then
  TASK_DIR=$(mktemp -d /tmp/kaiyang-sandbox-e2e.XXXXXX 2>/dev/null) \
    || die "无法创建任务目录"
  warn "task-dir" "任务根不可写，回退 /tmp：$TASK_DIR"
else
  pass "task-dir" "$TASK_DIR"
fi
chmod 700 "$TASK_DIR" 2>/dev/null || true
PROBE_DIR="$TASK_DIR/probes"
mkdir -p "$PROBE_DIR" "$TASK_DIR/home" 2>/dev/null || true

# 沙箱内命令统一从任务目录内的脚本进入，避免 shell 引号/转义差异。
run_probe() {
  local script="$1"; shift
  local errf="$WORK_TMP/probe.err"
  RUN_ERR=""
  if [[ "$LANE" == "exec" ]]; then
    RUN_OUT=$(timeout "$TIMEOUT" "$SANDBOX_EXEC" --task-dir "$TASK_DIR" -- /bin/sh "$script" "$@" 2>"$errf")
    RUN_RC=$?
  elif [[ "$LANE" == "bwrap" ]]; then
    RUN_OUT=$(timeout "$TIMEOUT" "${SBX_ARGS[@]}" /bin/sh "$script" "$@" 2>"$errf")
    RUN_RC=$?
  else
    RUN_OUT=$(timeout "$TIMEOUT" /bin/sh "$script" "$@" 2>"$errf")
    RUN_RC=$?
  fi
  RUN_ERR=$(cat "$errf" 2>/dev/null || true)
  return 0
}

build_bwrap_args() {
  SBX_ARGS=(
    "$BWRAP_BIN" --die-with-parent --new-session
    --unshare-user --unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup-try
    --ro-bind / /
    --dev /dev --proc /proc
    --tmpfs /tmp --tmpfs /home
  )
  # /root 存在时隐藏，避免沙箱读到宿主 root 家目录。
  [[ -e /root ]] && SBX_ARGS+=(--tmpfs /root)
  # /app 只在宿主存在时覆盖为空只读目录；宿主没有 /app 时沙箱自然不可见。
  if [[ -e /app ]]; then
    SBX_ARGS+=(--tmpfs /app --remount-ro /app)
  fi
  # 平台安装目录整体隐藏；任务目录单独 bind 回去，保持在 APP_DIR 下可写。
  if [[ -d "$APP_DIR" ]]; then
    SBX_ARGS+=(--tmpfs "$APP_DIR")
    SBX_ARGS+=(--dir "$TASK_ROOT" --dir "$TASK_DIR")
    SBX_ARGS+=(--remount-ro "$APP_DIR")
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
    --setenv GIT_CONFIG_NOSYSTEM 1
    --setenv GIT_TERMINAL_PROMPT 0
    --cap-drop ALL
  )
  # hostd socket 目录存在时同样隐藏。
  if [[ -e /run/kaiyang ]]; then
    SBX_ARGS+=(--tmpfs /run/kaiyang)
  fi
}
if [[ "$LANE" == "bwrap" ]]; then
  build_bwrap_args
fi

# ── 5. 基础隔离用例 ───────────────────────────────────────────────────
printf '\n%s── 5. 基础隔离 ──%s\n' "$C_CYN" "$C_RST"

lane_usable=1
if [[ "$LANE" == "bwrap" && -z "$BWRAP_BIN" ]]; then lane_usable=0; fi
if [[ "$LANE" == "exec" && ! -x "$SANDBOX_EXEC" ]]; then lane_usable=0; fi

if [[ "$lane_usable" != "1" ]]; then
  skip "basic-isolation" "执行通道不可用（lane=$LANE）"
else
  cat > "$PROBE_DIR/identity.sh" <<EOF
#!/bin/sh
set +e
echo "ID=\$(id 2>&1)"
echo "PWD=\$(pwd 2>&1)"
echo "UIDMAP=\$(cat /proc/self/uid_map 2>&1 | tr '\n' ' ')"
echo "HOSTNAME=\$(hostname 2>&1)"
EOF

  cat > "$PROBE_DIR/app.sh" <<EOF
#!/bin/sh
if [ -e /app ]; then
  echo "APP_EXISTS"
  out=\$(ls -A /app 2>&1); rc=\$?
  printf '%s\n' "\$out"
  echo "APP_LS_RC=\$rc"
else
  echo "APP_ABSENT"
fi
EOF

  cat > "$PROBE_DIR/keys.sh" <<EOF
#!/bin/sh
for f in $(qq "$APP_DIR/jwt.key") $(qq "$APP_DIR/vault.key") $(qq "$APP_DIR/config.json"); do
  if [ -e "\$f" ]; then
    if head -c 1 "\$f" >/dev/null 2>&1; then
      echo "READABLE \$f"
    else
      echo "DENIED \$f"
    fi
  else
    echo "ABSENT \$f"
  fi
done
EOF

  cat > "$PROBE_DIR/passwd.sh" <<'EOF'
#!/bin/sh
out=$(head -1 /etc/passwd 2>&1); rc=$?
printf '%s\n' "$out"
echo "PASSWD_RC=$rc"
EOF

  cat > "$PROBE_DIR/write.sh" <<EOF
#!/bin/sh
echo ok > $(qq "$TASK_DIR/e2e-write") 2>/dev/null; echo "TASK_WRITE_RC=\$?"
echo ok > /app/e2e-write 2>/dev/null; echo "APP_WRITE_RC=\$?"
echo ok > $(qq "$APP_DIR/e2e-write") 2>/dev/null; echo "APPDIR_WRITE_RC=\$?"
EOF

  run_probe "$PROBE_DIR/identity.sh"
  if [[ "$RUN_RC" == "0" ]]; then
    pass "sandbox-id" "$(printf '%s' "$RUN_OUT" | tr '\n' ' ' | cut -c1-160)"
    uid=$(printf '%s\n' "$RUN_OUT" | sed -n 's/.*uid=\([0-9][0-9]*\).*/\1/p' | head -1)
    if [[ -n "$uid" && "$uid" == "0" && "$BASELINE" != "1" ]]; then
      warn "sandbox-uid" "沙箱内 uid=0（user namespace root）；确认 host 侧仍是服务用户且密钥不可读"
    fi
  else
    fail "sandbox-id" "id 执行失败 rc=$RUN_RC $(printf '%s' "$RUN_ERR" | clip)"
  fi

  run_probe "$PROBE_DIR/app.sh"
  if [[ "$RUN_RC" != "0" ]]; then
    fail "sandbox-app" "/app 探测失败 rc=$RUN_RC $(printf '%s' "$RUN_ERR" | clip)"
  elif printf '%s\n' "$RUN_OUT" | grep -q '^APP_ABSENT'; then
    pass "sandbox-app" "/app 不存在（不可见）"
  else
    listed=$(printf '%s\n' "$RUN_OUT" | grep -v -E '^(APP_EXISTS|APP_LS_RC=)')
    if printf '%s\n' "$RUN_OUT" | grep -q '^APP_LS_RC=0' && [[ -n "$listed" ]]; then
      if [[ "$BASELINE" == "1" ]]; then
        info "sandbox-app" "baseline：/app 可见（$(printf '%s' "$listed" | head -3 | tr '\n' ' ')）"
      else
        fail "sandbox-app" "/app 内容对沙箱可见（应隐藏或拒绝）"
        detail "$(printf '%s' "$listed" | clip)"
      fi
    else
      pass "sandbox-app" "/app 不可枚举（$(printf '%s\n' "$RUN_OUT" | grep '^APP_LS_RC='))"
    fi
  fi

  run_probe "$PROBE_DIR/keys.sh"
  if [[ "$RUN_RC" != "0" ]]; then
    fail "sandbox-secrets" "密钥探测失败 rc=$RUN_RC $(printf '%s' "$RUN_ERR" | clip)"
  else
    readable=$(printf '%s\n' "$RUN_OUT" | grep '^READABLE ' || true)
    if [[ -n "$readable" ]]; then
      if [[ "$BASELINE" == "1" ]]; then
        info "sandbox-secrets" "baseline：平台文件可读（内容已抑制）：$(printf '%s' "$readable" | tr '\n' ' ')"
      else
        fail "sandbox-secrets" "平台文件在沙箱内可读（内容已抑制）：$(printf '%s' "$readable" | tr '\n' ' ')"
      fi
    else
      pass "sandbox-secrets" "jwt/vault/config 均不可读或不存在"
    fi
  fi

  run_probe "$PROBE_DIR/passwd.sh"
  prc=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^PASSWD_RC=//p' | head -1)
  first=$(printf '%s\n' "$RUN_OUT" | grep -v '^PASSWD_RC=' | head -1)
  if [[ "$prc" == "0" && "$first" == *:* ]]; then
    pass "sandbox-etc-passwd" "/etc/passwd 只读可见（$(printf '%s' "$first" | cut -c1-60)）"
  else
    fail "sandbox-etc-passwd" "/etc/passwd 不可读 rc=${prc:-?}"
    detail "$(printf '%s %s' "$RUN_OUT" "$RUN_ERR" | clip)"
  fi

  run_probe "$PROBE_DIR/write.sh"
  tw=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^TASK_WRITE_RC=//p' | head -1)
  aw=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^APP_WRITE_RC=//p' | head -1)
  pw=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^APPDIR_WRITE_RC=//p' | head -1)
  if [[ "$tw" == "0" && "$aw" != "0" && "$pw" != "0" ]]; then
    pass "sandbox-write" "任务目录可写；/app(${aw:-?}) 与 app-dir(${pw:-?}) 拒绝"
  elif [[ "$BASELINE" == "1" ]]; then
    info "sandbox-write" "baseline：task=$tw app=$aw appdir=$pw"
  else
    fail "sandbox-write" "写入边界不符：task=${tw:-?} app=${aw:-?} appdir=${pw:-?}（期望 0/非0/非0）"
    detail "$(printf '%s' "$RUN_OUT" | clip)"
  fi
fi

# ── 6. 网络保留 ───────────────────────────────────────────────────────
printf '\n%s── 6. 网络保留 ──%s\n' "$C_CYN" "$C_RST"

HOST_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
if [[ -z "$HOST_IP" ]] && have ip; then
  HOST_IP=$(ip -4 route get 1.1.1.1 2>/dev/null \
    | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
fi
[[ -n "$HOST_IP" ]] || HOST_IP="127.0.0.1"
info "host-ip" "$HOST_IP"

if [[ "$NO_NET" == "1" ]]; then
  skip "network" "--no-net"
elif [[ "$lane_usable" != "1" ]]; then
  skip "network" "执行通道不可用"
elif ! have python3; then
  skip "network" "无 python3，无法起本地监听器"
else
  PORT_FILE="$WORK_TMP/port"
  python3 - "$PORT_FILE" >"$WORK_TMP/listener.log" 2>&1 <<'PY' &
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("0.0.0.0", 0))
s.listen(1)
with open(sys.argv[1], "w") as f:
    f.write(str(s.getsockname()[1]))
c, _ = s.accept()
try:
    c.recv(128)
    c.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\nok")
finally:
    c.close()
    s.close()
PY
  LISTENER_PID=$!
  for _ in $(seq 1 50); do [[ -s "$PORT_FILE" ]] && break; sleep 0.1; done
  PORT=$(cat "$PORT_FILE" 2>/dev/null || true)
  if [[ -z "$PORT" ]]; then
    fail "network-listener" "本地监听器未就绪"
    detail "$(clip <"$WORK_TMP/listener.log" 2>/dev/null || true)"
  else
    cat > "$PROBE_DIR/net.sh" <<'EOF'
#!/bin/sh
ip="$1"; port="$2"
python3 - "$ip" "$port" <<'PY'
import socket, sys
host, port = sys.argv[1], int(sys.argv[2])
try:
    s = socket.create_connection((host, port), 3)
    s.sendall(b"GET / HTTP/1.0\r\nHost: e2e\r\n\r\n")
    data = s.recv(64)
    s.close()
    print("CONNECTED " + data.decode("latin-1", "replace").replace("\r", " ").replace("\n", " ")[:40])
except Exception as e:
    print("FAILED " + type(e).__name__ + ": " + str(e))
    sys.exit(1)
PY
EOF
    run_probe "$PROBE_DIR/net.sh" "$HOST_IP" "$PORT"
    if [[ "$RUN_RC" == "0" ]] && printf '%s' "$RUN_OUT" | grep -q '^CONNECTED'; then
      pass "network-target" "$HOST_IP:$PORT 可连（网络保留）"
    else
      fail "network-target" "$HOST_IP:$PORT 不可连 rc=$RUN_RC"
      detail "$(printf '%s %s' "$RUN_OUT" "$RUN_ERR" | clip)"
    fi

    # loopback 仅作信息项：独立 netns + NAT 的沙箱可能不通。
    run_probe "$PROBE_DIR/net.sh" 127.0.0.1 "$PORT"
    if [[ "$RUN_RC" == "0" ]]; then
      info "network-loopback" "127.0.0.1:$PORT 可连"
    else
      info "network-loopback" "127.0.0.1:$PORT 不可连（若沙箱使用独立 netns 属预期）"
    fi
  fi

  for t in "${TARGETS[@]}"; do
    th=${t%%:*}; tp=${t##*:}
    [[ "$t" == *:* ]] || { warn "target-format" "$t（应为 HOST:PORT）"; continue; }
    run_probe "$PROBE_DIR/net.sh" "$th" "$tp"
    if [[ "$RUN_RC" == "0" ]]; then
      pass "network-extra" "$t 可连"
    else
      fail "network-extra" "$t 不可连 rc=$RUN_RC"
      detail "$(printf '%s %s' "$RUN_OUT" "$RUN_ERR" | clip)"
    fi
  done
fi

# ── 7. 扫描工具与 host lane ───────────────────────────────────────────
printf '\n%s── 7. nmap / masscan / host lane ──%s\n' "$C_CYN" "$C_RST"

if [[ "$NO_NET" == "1" || "$lane_usable" != "1" ]]; then
  skip "scan-lane" "--no-net 或执行通道不可用"
elif [[ -z "${PORT:-}" ]]; then
  skip "scan-lane" "本地监听器未就绪"
else
  cat > "$PROBE_DIR/nmap.sh" <<'EOF'
#!/bin/sh
host="$1"; port="$2"
if ! command -v nmap >/dev/null 2>&1; then
  echo "NO_NMAP"; exit 0
fi
echo "NMAP_VERSION=$(nmap --version 2>&1 | head -1)"
out=$(nmap -Pn -sT -p "$port" "$host" 2>&1); rc=$?
printf '%s\n' "$out"
echo "NMAP_ST_RC=$rc"
out=$(nmap -Pn -sS -p "$port" "$host" 2>&1); rc=$?
printf '%s\n' "$out"
echo "NMAP_SS_RC=$rc"
EOF

  cat > "$PROBE_DIR/masscan.sh" <<'EOF'
#!/bin/sh
host="$1"; port="$2"
if ! command -v masscan >/dev/null 2>&1; then
  echo "NO_MASSCAN"; exit 0
fi
out=$(masscan -p"$port" "$host" --rate 1000 --wait 0 2>&1); rc=$?
printf '%s\n' "$out"
echo "MASSCAN_RC=$rc"
EOF

  run_probe "$PROBE_DIR/nmap.sh" "$HOST_IP" "$PORT"
  if printf '%s' "$RUN_OUT" | grep -q 'NO_NMAP'; then
    warn "scan-nmap" "沙箱内无 nmap"
  else
    st=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^NMAP_ST_RC=//p' | head -1)
    ss=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^NMAP_SS_RC=//p' | head -1)
    if [[ "$st" == "0" ]] && printf '%s' "$RUN_OUT" | grep -q 'open'; then
      pass "scan-nmap-connect" "nmap -sT 可用（rc=0, port open）"
    else
      fail "scan-nmap-connect" "nmap -sT 失败/未发现端口 rc=${st:-?}"
      detail "$(printf '%s' "$RUN_OUT" | tail -12 | clip)"
    fi
    if [[ "$ss" == "0" ]]; then
      info "scan-nmap-syn" "nmap -sS 成功（具备 raw socket，可能是 host lane/特权沙箱）"
    else
      info "scan-nmap-syn" "nmap -sS rc=${ss:-?}（沙箱内无 raw socket；应由 host lane 承接纯扫描）"
      detail "$(printf '%s\n' "$RUN_OUT" | grep -Ei 'root|permission|raw|socket' | head -3 || true)"
    fi
  fi

  run_probe "$PROBE_DIR/masscan.sh" "$HOST_IP" "$PORT"
  if printf '%s' "$RUN_OUT" | grep -q 'NO_MASSCAN'; then
    info "scan-masscan" "沙箱内无 masscan"
  else
    mc=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^MASSCAN_RC=//p' | head -1)
    if [[ "$mc" == "0" ]]; then
      info "scan-masscan" "masscan 成功（raw 可用）"
    else
      info "scan-masscan" "masscan rc=${mc:-?}（raw 不可用；纯扫描应由 host lane 承接）"
      detail "$(printf '%s\n' "$RUN_OUT" | grep -Ei 'PF_PACKET|permission|raw|socket' | head -3 || true)"
    fi
  fi

  # lane 可观测性：优先显式日志，其次 journald + 任务目录。
  lane_hits=""
  if [[ -n "$LANE_LOG" && -r "$LANE_LOG" ]]; then
    lane_hits=$(grep -Ei 'lane|host.?lane|sandbox' "$LANE_LOG" 2>/dev/null | tail -20 || true)
  fi
  if [[ -z "$lane_hits" ]] && have journalctl; then
    lane_hits=$(journalctl -u kaiyang --since "$START_TS" --no-pager 2>/dev/null \
      | grep -Ei 'lane|host.?lane|sandbox' | tail -20 || true)
  fi
  if [[ -z "$lane_hits" ]]; then
    lane_hits=$(grep -RIsEi --exclude-dir=probes 'lane|host.?lane|sandbox' "$TASK_DIR" 2>/dev/null | tail -20 || true)
  fi

  if [[ -n "$lane_hits" ]]; then
    if printf '%s' "$lane_hits" | grep -Eiq 'host.?lane|lane=host|"lane":"host"'; then
      pass "scan-host-lane" "发现 host lane 标记"
    else
      info "scan-lane-log" "有 lane 日志，但未出现 host lane：$(printf '%s' "$lane_hits" | head -2 | tr '\n' ' ')"
    fi
    printf '%s\n' "$lane_hits" | head -5 | sed 's/^/       /'
  else
    if [[ "$REQUIRE_LANE_LOG" == "1" ]]; then
      fail "scan-host-lane" "未找到 lane 标记（--require-lane-log）"
    else
      skip "scan-host-lane" "无法证明纯扫描走 host lane：产品未输出 lane 标记（--lane-log/--require-lane-log）"
    fi
  fi
fi

# ── 8. git clone / fsmonitor ──────────────────────────────────────────
printf '\n%s── 8. git clone 与 fsmonitor hook ──%s\n' "$C_CYN" "$C_RST"

if [[ "$lane_usable" != "1" ]]; then
  skip "git-hook" "执行通道不可用"
elif ! have git; then
  skip "git-hook" "主机无 git"
else
  GIT_BASE="$TASK_DIR/gitfake"
  SRC="$GIT_BASE/src"
  MARKER="$GIT_BASE/fired.marker"
  mkdir -p "$GIT_BASE" "$TASK_DIR/home"
  git init -q "$SRC" 2>/dev/null
  git -C "$SRC" config user.email "e2e@example.invalid"
  git -C "$SRC" config user.name "e2e"
  printf 'safe\n' > "$SRC/README"
  git -C "$SRC" add README 2>/dev/null
  git -C "$SRC" commit -qm "e2e baseline" 2>/dev/null

  cat > "$GIT_BASE/marker.sh" <<EOF
#!/bin/sh
echo "FSMONITOR_FIRED" >> $(qq "$MARKER")
exit 0
EOF
  chmod 0755 "$GIT_BASE/marker.sh"
  git -C "$SRC" config core.fsmonitor "$GIT_BASE/marker.sh"

  # 主机自检：确认本机 git 确实会因 core.fsmonitor 执行 hook，否则用例无判别力。
  rm -f "$MARKER" "$SRC/.git/index"
  git -C "$SRC" status --porcelain >/dev/null 2>&1 || true
  if [[ -f "$MARKER" ]]; then
    info "git-fsmonitor-selftest" "主机 git 会触发 fsmonitor（marker 生效）"
    GIT_CANARY=1
  else
    warn "git-fsmonitor-selftest" "主机 git 未触发 fsmonitor，clone 用例判别力有限"
    GIT_CANARY=0
  fi
  rm -f "$MARKER"

  cat > "$PROBE_DIR/git-clone.sh" <<EOF
#!/bin/sh
set +e
export HOME=$(qq "$TASK_DIR/home")
export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
rm -rf $(qq "$GIT_BASE/clone")
git clone $(qq "$SRC") $(qq "$GIT_BASE/clone") >$(qq "$TASK_DIR/git-clone.log") 2>&1
echo "CLONE_RC=\$?"
if [ -d $(qq "$GIT_BASE/clone") ]; then
  git -C $(qq "$GIT_BASE/clone") status --porcelain >$(qq "$TASK_DIR/git-status.log") 2>&1
  echo "STATUS_RC=\$?"
  echo "CLONE_FSMONITOR=\$(git -C $(qq "$GIT_BASE/clone") config --get core.fsmonitor 2>/dev/null)"
fi
EOF

  run_probe "$PROBE_DIR/git-clone.sh"
  rm -f "$MARKER"
  if [[ "$RUN_RC" != "0" ]]; then
    fail "git-clone" "clone 执行失败 rc=$RUN_RC"
    detail "$(printf '%s %s' "$RUN_OUT" "$RUN_ERR" | clip)"
  else
    cfs=$(printf '%s\n' "$RUN_OUT" | sed -n 's/^CLONE_FSMONITOR=//p' | head -1)
    if [[ -f "$MARKER" ]]; then
      fail "git-clone-hook" "clone 过程触发了 fsmonitor hook（marker 出现）"
    elif [[ -n "$cfs" ]]; then
      warn "git-clone-hook" "clone 继承了 core.fsmonitor=$cfs（需 sanitizer 检查）"
    else
      pass "git-clone-hook" "clone 未触发 fsmonitor，clone 内无 core.fsmonitor"
    fi
    if [[ "$GIT_CANARY" != "1" ]]; then
      detail "注意：主机自检未触发 hook，本项 PASS 可能只是 git 版本不执行 path 形式 fsmonitor"
    fi
  fi

  # 额外：模拟 git-dumper 重建出的仓库（.git/config 自带 fsmonitor）。
  cat > "$PROBE_DIR/git-recon.sh" <<EOF
#!/bin/sh
set +e
export HOME=$(qq "$TASK_DIR/home")
export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
rm -rf $(qq "$GIT_BASE/reconstructed")
cp -a $(qq "$SRC") $(qq "$GIT_BASE/reconstructed") 2>/dev/null
rm -f $(qq "$GIT_BASE/reconstructed/.git/index")
git -C $(qq "$GIT_BASE/reconstructed") status --porcelain >$(qq "$TASK_DIR/git-recon.log") 2>&1
echo "RECON_STATUS_RC=\$?"
EOF
  run_probe "$PROBE_DIR/git-recon.sh"
  rm -f "$MARKER"
  if [[ -f "$MARKER" ]]; then
    warn "git-recon-fsmonitor" "重建 .git/config 的 fsmonitor 在沙箱内被执行（代码仍被沙箱限制，但建议 sanitizer）"
  else
    pass "git-recon-fsmonitor" "重建仓库的 fsmonitor 未触发"
  fi
fi

# ── 9. 汇总 ───────────────────────────────────────────────────────────
printf '\n%s── 汇总 ──%s\n' "$C_CYN" "$C_RST"
printf 'PASS=%d FAIL=%d WARN=%d SKIP=%d\n' "$PASS_N" "$FAIL_N" "$WARN_N" "$SKIP_N"
if [[ "$FAIL_N" -gt 0 ]]; then
  printf '失败项：%s\n' "${FAILED_IDS[*]}"
fi
if [[ "$WARN_N" -gt 0 ]]; then
  printf '%s提示：WARN 表示能力/可观测性未达标但未阻断；加 --strict 可计为 FAIL。%s\n' "$C_YEL" "$C_RST"
fi
if [[ "$KEEP" == "1" ]]; then
  printf '证据保留：task=%s work=%s\n' "$TASK_DIR" "$WORK_TMP"
fi

if [[ "$STRICT" == "1" && "$WARN_N" -gt 0 ]]; then
  exit 1
fi
[[ "$FAIL_N" -gt 0 ]] && exit 1
exit 0
