#!/usr/bin/env bash
# 端到端测试：本机起服务器 + 被控端 + 开发用主控端，验证登录、连接（直连 / UDP 中转 / TCP 中转）、
# 命令执行、能力列表（无虚拟屏）、终端断线继承、远端声音（测试音）、文件传输、复制粘贴文件、远程开机。
# Linux / macOS：有免密 sudo 时再以 root 运行被控端，验证切换系统用户与降权文件操作。
# Windows（Git Bash）：有管理员权限时再装成 SYSTEM 服务，验证命令与文件以指定账号身份执行。
#   scripts/e2e.sh <二进制目录>
set -euo pipefail
WIN=0
case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) WIN=1 ;; esac
BIN="$(cd "${1:-target/debug}" && pwd)"
WORK="$(mktemp -d)"
PORT=$((20000 + RANDOM % 20000))
PIDS=()
cleanup() {
  for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || sudo -n kill "$p" 2>/dev/null || true; done
  # Windows 上进程还没退干净时数据库文件被占着删不掉（Device or resource busy）：等进程退出、重试几次，删不掉也不算测试失败
  for p in "${PIDS[@]:-}"; do for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$p" 2>/dev/null || break; sleep 0.5; done; done
  for _ in 1 2 3; do { sudo -n rm -rf "$WORK" 2>/dev/null || rm -rf "$WORK" 2>/dev/null; } && break; sleep 1; done
  return 0
}
trap cleanup EXIT
SPID=""
fail() {
  echo "失败：$*" >&2
  if [ -n "$SPID" ]; then kill -0 "$SPID" 2>/dev/null && echo "服务器进程还在" || echo "服务器进程已经退出"; fi
  for f in "$WORK"/*.log; do echo "== $f"; tail -40 "$f"; done
  exit 1
}
step() { echo; echo "==== $*"; }

step "启动服务器（端口 ${PORT}）"
"$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" user create alice init-pass-123 --display-name Alice
"$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" >"$WORK/server.log" 2>&1 &
SPID=$!
PIDS+=($SPID)
for i in $(seq 1 50); do grep -q "客户端填写的服务器地址" "$WORK/server.log" 2>/dev/null && break; sleep 0.2; done
ADDR="$(grep -o '客户端填写的服务器地址：.*' "$WORK/server.log" | sed 's/.*：//' | sed 's/\x1b\[[0-9;]*m//g' | tr -d '\r')"
[ -n "$ADDR" ] || fail "服务器没有启动"
echo "地址 $ADDR"

# 服务器给已断开的客户端写数据时不能被 SIGPIPE 带崩（以前前台运行也恢复了默认处理，一个客户端中途掐断连接整个服务器就没了）
if [ "$WIN" = 0 ] && command -v python3 >/dev/null; then
  step "客户端中途掐断连接，服务器照常运行"
  python3 -I "$(dirname "$0")/abort-clients.py" 127.0.0.1 "$PORT" 30 || fail "中途断开测试没跑完"
  sleep 0.5
  kill -0 "$SPID" 2>/dev/null || fail "客户端中途断开后服务器退出了"
  echo "服务器还在运行"
fi

step "主控端首次登录（改密码、生成账号密钥）"
"$BIN/galaxy-dev" --data "$WORK/ctl" login "$ADDR" alice init-pass-123 alice-new-pass-456 | tail -1

# 被控端登录：CI 上偶发连接级错误（请求没发出去），重试几次，仍失败时 fail 会带上各日志
#   worker_login <数据目录> [系统账号] [sudo]
worker_login() {
  local dir="$1" sysuser="${2:-$(id -un)}" i
  local cmd=(env LEMON_GALAXY_PASSWORD=alice-new-pass-456 "$BIN/lemon-galaxy-worker" --data-dir "$dir" login --server "$ADDR" --user alice --system-user "$sysuser")
  [ "${3:-}" = sudo ] && cmd=(sudo -n "${cmd[@]}")
  for i in 1 2 3; do
    if "${cmd[@]}" >"$WORK/worker-login.log" 2>&1; then
      tail -2 "$WORK/worker-login.log"
      return 0
    fi
    cat "$WORK/worker-login.log"
    sleep 1
  done
  fail "被控端登录失败（$dir）"
}

step "被控端登录并运行"
worker_login "$WORK/worker"
# 测试平台：一路测试音；收到剪贴板文件清单时立刻「粘贴」进 $WORK/pasted（见 galaxy-host clipoffer::test_paste）
LEMON_GALAXY_TEST_TONE=1 LEMON_GALAXY_TEST_CLIP_DIR="$WORK/pasted" "$BIN/lemon-galaxy-worker" --data-dir "$WORK/worker" run >"$WORK/worker.log" 2>&1 &
WPID=$!
PIDS+=($WPID)
sleep 2
"$BIN/lemon-galaxy-worker" --data-dir "$WORK/worker" status >"$WORK/status.txt"
head -6 "$WORK/status.txt"

check() { # 期望输出里包含某段文字
  local want="$1"; shift
  local out
  out="$("$@" 2>&1 | grep -v -E 'INFO|DEBUG' || true)"
  echo "$out" | tail -6
  echo "$out" | grep -q -- "$want" || fail "没有看到「${want}」：$*"
}

step "远程执行（自动选路）"
if [ "$WIN" = 1 ]; then
  check "hello-e2e" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "" "echo hello-e2e; whoami; [Environment]::OSVersion.VersionString"
else
  check "hello-e2e" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "" "echo hello-e2e && uname -sm && id -un"
fi

step "能力列表（Linux / macOS 被控端、没装虚拟屏驱动的 Windows 被控端都没有虚拟屏）"
CAPS="$(timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" caps "" 2>&1 | grep -v -E 'INFO|DEBUG' || true)"
echo "$CAPS" | grep -E "能力|虚拟屏" || fail "没有拿到能力列表：$CAPS"
echo "$CAPS" | grep "^能力：" | grep -q "virtual_display" && fail "不该有虚拟屏能力：$CAPS"
echo "$CAPS" | grep -q "^虚拟屏上限：0" || fail "虚拟屏上限应为 0：$CAPS"

step "断开后马上重连（同一进程连做 5 轮，新连接不能被旧连接的延迟清理拆掉）"
OUT="$(timeout 600 "$BIN/galaxy-dev" --data "$WORK/ctl" reconnect-test "" 5 2>&1 | grep -v -E 'INFO|DEBUG' || true)"
echo "$OUT"
[ "$(echo "$OUT" | grep -c 'reconnect-ok')" -ge 5 ] || fail "断开后马上重连失败"
# 本机上对方都在线、马上回应：一次都不该因为「对方没有应答」换连接重试
OUT2="$(timeout 600 "$BIN/galaxy-dev" --data "$WORK/ctl" reconnect-test "" 3 2>&1 || true)"
echo "$OUT2" | grep -q "对方没有应答" && { echo "$OUT2" | tail -20; fail "对方在线却被当成没有应答"; }

step "终端断线继承"
check "接续后环境变量还在（断线继承）：true" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" term-test ""

step "把文件和文件夹拖进终端（传到终端当前目录）"
check "拖进终端的文件到了当前目录：true" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" term-test ""

step "远端声音（被控端以测试音代替系统声音，440 Hz）"
AUD="$(timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" audio-test "" 3 2>&1 | grep -v -E 'INFO|DEBUG' || true)"
echo "$AUD" | tail -2
echo "$AUD" | grep "声音：" | sed -E 's/.*声音：([0-9.]+) 秒，均方根 ([0-9.]+)，估算频率 ([0-9]+) Hz.*/\1 \2 \3/' |
  awk '{ ok = ($1 >= 2.0 && $2 >= 0.25 && $2 <= 0.45 && $3 >= 400 && $3 <= 480); exit ok ? 0 : 1 }' || fail "远端声音不对：$AUD"

step "文件上传下载（8MB）"
head -c 8000000 /dev/urandom >"$WORK/big.bin"
timeout 120 "$BIN/galaxy-dev" --data "$WORK/ctl" put "" "$WORK/big.bin" "$WORK/up.bin" >"$WORK/put.log" 2>&1 || fail "上传失败"
cmp "$WORK/big.bin" "$WORK/up.bin" || fail "上传内容不一致"
timeout 120 "$BIN/galaxy-dev" --data "$WORK/ctl" get "" "$WORK/up.bin" "$WORK/down.bin" >"$WORK/get.log" 2>&1 || fail "下载失败"
cmp "$WORK/big.bin" "$WORK/down.bin" || fail "下载内容不一致"
echo "上传下载内容一致"

step "复制粘贴文件（文件夹传到被控端暂存区，再取回比对）"
mkdir -p "$WORK/clip/目录 A/子目录" && echo "一" >"$WORK/clip/目录 A/1.txt" && head -c 300000 /dev/urandom >"$WORK/clip/目录 A/子目录/2.bin" && echo "顶层" >"$WORK/clip/顶层.txt"
PUSH="$(timeout 120 "$BIN/galaxy-dev" --data "$WORK/ctl" clip-push "" "$WORK/clip/目录 A" "$WORK/clip/顶层.txt" 2>&1 | grep -v -E 'INFO|DEBUG' || true)"
echo "$PUSH" | tail -2
REMOTES=()
while IFS= read -r line; do REMOTES+=("$line"); done < <(echo "$PUSH" | sed -n 's/^远端：//p')
[ "${#REMOTES[@]}" = 2 ] || fail "没有拿到远端暂存路径：$PUSH"
timeout 120 "$BIN/galaxy-dev" --data "$WORK/ctl" clip-pull "" "$WORK/clipback" "${REMOTES[@]}" 2>&1 | grep -v -E 'INFO|DEBUG' | tail -1
diff -r "$WORK/clip" "$WORK/clipback" || fail "取回的内容与原文件不一致"
echo "复制粘贴文件往返一致"

step "复制粘贴文件（粘贴时才传：主控端只发清单，被控端粘贴时经反向流来读，含从中间续读）"
timeout 120 "$BIN/galaxy-dev" --data "$WORK/ctl" clip-offer "" 8 "$WORK/clip/目录 A" "$WORK/clip/顶层.txt" 2>&1 | grep -v -E 'INFO|DEBUG' | tail -1
for i in $(seq 1 60); do [ -f "$WORK/pasted/.lg-clip-result" ] && break; sleep 0.5; done
RES="$(cat "$WORK/pasted/.lg-clip-result" 2>/dev/null || echo 没有结果)"
echo "被控端粘贴结果：$RES"
echo "$RES" | grep -q '^ok 2$' || fail "被控端粘贴失败：$RES"
diff -r -x .lg-clip-result "$WORK/clip" "$WORK/pasted" || fail "被控端粘贴出的内容与原文件不一致"
echo "粘贴时才传：内容一致"
# 被控端就是本机当前用户：清掉写进家目录的暂存
STAGE="${REMOTES[0]%/*}"
[ "$WIN" = 1 ] && STAGE="$(cygpath -u "${STAGE#/}")"
rm -rf "$STAGE"

for mode in udp tcp; do
  step "强制 $mode 中转"
  kill "$WPID" 2>/dev/null || true
  sleep 0.5
  LEMON_GALAXY_FORCE_RELAY=$mode "$BIN/lemon-galaxy-worker" --data-dir "$WORK/worker" run >"$WORK/worker-$mode.log" 2>&1 &
  WPID=$!
  PIDS+=($WPID)
  sleep 2
  out="$(LEMON_GALAXY_FORCE_RELAY=$mode timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "" "echo via-$mode" 2>&1 || true)"
  echo "$out" | grep -E "路径|via-" | tail -3
  echo "$out" | grep -q "via-$mode" || fail "$mode 中转不通"
  case $mode in
    udp) echo "$out" | grep -q "RelayUdp" || fail "没有走 UDP 中转" ;;
    tcp) echo "$out" | grep -q "RelayTcp" || fail "没有走 TCP 中转" ;;
  esac
done

step "中转节点（从服务器）：加入主服务器，给被控端指定它，UDP 与 TCP 中转都经它（docs/protocol.md 6.2）"
NPORT=$((PORT + 1))
CODE="$("$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" node invite e2e-node | grep -o 'LGN-[A-Z0-9-]*' | head -1)"
[ -n "$CODE" ] || fail "没有生成加入码"
"$BIN/lemon-galaxy-server" --data-dir "$WORK/node" --port "$NPORT" --public-host 127.0.0.1 join "$ADDR" "$CODE" || fail "节点加入失败"
"$BIN/lemon-galaxy-server" --data-dir "$WORK/node" --port "$NPORT" --public-host 127.0.0.1 >"$WORK/node.log" 2>&1 &
NPID=$!
PIDS+=($NPID)
for i in $(seq 1 50); do grep -q "已作为中转节点" "$WORK/node.log" 2>/dev/null && break; sleep 0.2; done
grep -q "已作为中转节点" "$WORK/node.log" || fail "节点没有连上主服务器"
"$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" node list
WID="$(od -An -tx1 "$WORK/worker/keys/device_id" | tr -d ' \n')"
"$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" node pin "$WID" 1 || fail "指定节点失败"
for mode in udp tcp; do
  kill "$WPID" 2>/dev/null || true
  sleep 0.5
  LEMON_GALAXY_FORCE_RELAY=$mode "$BIN/lemon-galaxy-worker" --data-dir "$WORK/worker" run >"$WORK/worker-node-$mode.log" 2>&1 &
  WPID=$!
  PIDS+=($WPID)
  sleep 2
  out="$(LEMON_GALAXY_FORCE_RELAY=$mode timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "" "echo via-node-$mode" 2>&1 || true)"
  echo "$out" | grep -E "路径|via-|中转节点" | tail -3
  echo "$out" | grep -q "经中转节点" || { echo "$out" | tail -20; fail "$mode 没有经中转节点"; }
  echo "$out" | grep -q "via-node-$mode" || { echo "$out" | tail -20; fail "经中转节点 $mode 中转不通"; }
done
# 节点停掉：主服务器把它标成离线，下一次连接自动改用主服务器中转
kill "$NPID" 2>/dev/null || true
sleep 1.5
out="$(LEMON_GALAXY_FORCE_RELAY=udp timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "" "echo via-fallback" 2>&1 || true)"
echo "$out" | grep -E "路径|via-|中转节点" | tail -3
echo "$out" | grep -q "经中转节点" && fail "节点已停，不该再经它中转"
echo "$out" | grep -q "via-fallback" || { echo "$out" | tail -20; fail "节点停了以后没有改用主服务器中转"; }
"$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" node pin "$WID" auto

step "UDP 中转丢包 25%：自动另开 TCP 中转（docs/protocol.md 6 的 3.1）"
kill "$WPID" 2>/dev/null || true
sleep 0.5
LEMON_GALAXY_FORCE_RELAY=udp "$BIN/lemon-galaxy-worker" --data-dir "$WORK/worker" run >"$WORK/worker-lossy.log" 2>&1 &
WPID=$!
PIDS+=($WPID)
sleep 2
# 主控端这一侧与服务器之间的 UDP 中转按 25% 丢包；命令跑 6 秒，够丢包统计攒满再切到 TCP 中转
SLOW="sleep 6; echo via-lossy"
# Windows 上远程执行默认用 PowerShell（galaxy-host win::default_shell），要写 PowerShell 语法
[ "$WIN" = 1 ] && SLOW="Start-Sleep -Seconds 6; echo via-lossy"
out="$(LEMON_GALAXY_FORCE_RELAY=udp LEMON_GALAXY_TEST_UDP_LOSS=25 timeout 90 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "" "$SLOW" 2>&1 || true)"
echo "$out" | grep -E "路径|via-|中转" | tail -4
# 没过时把主控端的完整输出打出来（只看过滤后的几行查不出原因）
echo "$out" | grep -q "另开 TCP 中转" && echo "$out" | grep -q "via-lossy" || echo "$out" | tail -30
echo "$out" | grep -q "另开 TCP 中转" || fail "UDP 中转丢包时没有另开 TCP 中转"
echo "$out" | grep -q "via-lossy" || fail "UDP 中转丢包时命令没跑完"
kill "$WPID" 2>/dev/null || true

step "远程开机（第一台被控端离线，由同一网络里的第二台代发唤醒包）"
W1="$(od -An -tx1 "$WORK/worker/keys/device_id" | tr -d ' \n')"
sleep 1
"$BIN/galaxy-dev" --data "$WORK/ctl" devices >"$WORK/devices.txt" 2>&1 || true
cat "$WORK/devices.txt"
if grep "^$W1" "$WORK/devices.txt" | grep -qE "([0-9A-F]{2}:){5}[0-9A-F]{2}"; then
  worker_login "$WORK/worker2"
  "$BIN/lemon-galaxy-worker" --data-dir "$WORK/worker2" run >"$WORK/worker2.log" 2>&1 &
  W2PID=$!
  PIDS+=($W2PID)
  sleep 2
  check "已发送唤醒包" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" wake "${W1:0:8}"
  kill "$W2PID" 2>/dev/null || true
else
  echo "这台机器的网卡没有可用于唤醒的地址（随机化 MAC 或只有虚拟网卡），跳过"
fi

if [ "$WIN" = 0 ] && sudo -n true 2>/dev/null; then
  step "以 root 运行被控端，终端与文件以普通用户身份执行"
  ME="$(id -un)"
  worker_login "$WORK/rootworker" "$ME" sudo
  sudo -n "$BIN/lemon-galaxy-worker" --data-dir "$WORK/rootworker" run >"$WORK/rootworker.log" 2>&1 &
  PIDS+=($!)
  sleep 2
  # 设备列表里会有两台被控端，取 root 那台（最后登录的）
  RID="$(sudo -n cat "$WORK/rootworker/keys/device_id" | od -An -tx1 | tr -d ' \n')"
  check "$ME" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "${RID:0:8}" "id -un"
  echo "root-helper-test" >"$WORK/rt.txt"
  timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" put "${RID:0:8}" "$WORK/rt.txt" "/tmp/lg-e2e-$$.txt" >/dev/null 2>&1 || fail "root 被控端上传失败"
  OWNER="$(stat -c %U "/tmp/lg-e2e-$$.txt")"
  [ "$OWNER" = "$ME" ] || fail "文件属主应为 ${ME}，实际 ${OWNER}（降权没生效）"
  echo "降权文件操作正确：属主 $OWNER"
  rm -f "/tmp/lg-e2e-$$.txt"
fi

if [ "$WIN" = 1 ] && net session >/dev/null 2>&1; then
  step "装成 Windows 服务（SYSTEM），命令与文件以当前账号身份执行"
  ME="${USERNAME:-$(id -un)}"
  SVC="$WORK/svc"
  worker_login "$SVC" "$ME"
  "$BIN/lemon-galaxy-worker" --data-dir "$SVC" install-service || fail "安装服务失败"
  cleanup_svc() { "$BIN/lemon-galaxy-worker" uninstall-service >/dev/null 2>&1 || true; }
  trap 'cleanup_svc; cleanup' EXIT
  for i in $(seq 1 30); do "$BIN/lemon-galaxy-worker" --data-dir "$SVC" status 2>/dev/null | grep -q "已连上服务器\|connected" && break; sleep 1; done
  "$BIN/lemon-galaxy-worker" --data-dir "$SVC" status >"$WORK/svc-status.txt" 2>&1 || true
  head -8 "$WORK/svc-status.txt"
  SID_HEX="$(od -An -tx1 "$SVC/keys/device_id" | tr -d ' \n')"
  check "$ME" timeout 90 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "${SID_HEX:0:8}" "whoami"
  echo "svc-helper-test" >"$WORK/st.txt"
  # 「~」应解析到该账号自己的用户目录（不是 SYSTEM 的）
  timeout 90 "$BIN/galaxy-dev" --data "$WORK/ctl" put "${SID_HEX:0:8}" "$WORK/st.txt" "~/lg-e2e-$$.txt" >/dev/null 2>&1 || fail "服务被控端上传失败"
  DEST="$(cygpath -u "$USERPROFILE")/lg-e2e-$$.txt"
  [ -f "$DEST" ] || fail "文件没有落在 ${USERPROFILE}（以指定账号写文件没生效）"
  OWNER="$(powershell -NoProfile -Command "(Get-Acl '$(cygpath -w "$DEST")').Owner")"
  echo "文件已写到 ${USERPROFILE}，属主：$OWNER"
  echo "$OWNER" | grep -qi "NT AUTHORITY" && fail "文件属主是系统账号（以指定账号写文件没生效）"
  rm -f "$DEST"
  check "first-42" timeout 90 "$BIN/galaxy-dev" --data "$WORK/ctl" term-test "${SID_HEX:0:8}"
  cleanup_svc
fi

# 放在最后：扫码登录会给同一个账号多登记两台设备，前面按空前缀选设备的步骤会受影响
step "扫码登录：主控端与被控端命令行各扫一次（手机由已登录的开发用主控端代替）"
# qr_approve <日志>：等日志里出现二维码内容，用已登录的 ctl 确认
qr_approve() {
  local log="$1" txt="" i
  for i in $(seq 1 100); do
    txt="$(grep -o -E '(二维码：|QR: )lemongalaxy://login\?[^ ]*' "$log" 2>/dev/null | head -1 | sed -E 's/^(二维码：|QR: )//' | tr -d '\r' || true)"
    [ -n "$txt" ] && break
    sleep 0.1
  done
  [ -n "$txt" ] || fail "没有拿到二维码内容（$log）"
  "$BIN/galaxy-dev" --data "$WORK/ctl" qr-approve "$txt" | tail -1
}
timeout 60 "$BIN/galaxy-dev" --data "$WORK/qrctl" qr-login "$ADDR" >"$WORK/qrctl.log" 2>&1 &
QP=$!
qr_approve "$WORK/qrctl.log"
wait $QP || fail "主控端扫码登录失败"
grep "扫码登录成功" "$WORK/qrctl.log"
"$BIN/galaxy-dev" --data "$WORK/qrctl" devices >/dev/null || fail "扫码登录后的会话用不了"
timeout 60 "$BIN/lemon-galaxy-worker" --data-dir "$WORK/qrworker" login --qr --server "$ADDR" --system-user "$(id -un)" >"$WORK/qrworker.log" 2>&1 </dev/null &
QP=$!
qr_approve "$WORK/qrworker.log"
wait $QP || fail "被控端扫码登录失败"
grep -E "^(已登录 |Signed in as )" "$WORK/qrworker.log" | head -1
# 同一张二维码不能再用
LAST="$(grep -o -E '(二维码：|QR: )lemongalaxy://login\?[^ ]*' "$WORK/qrworker.log" | head -1 | sed -E 's/^(二维码：|QR: )//' | tr -d '\r' || true)"
"$BIN/galaxy-dev" --data "$WORK/ctl" qr-approve "$LAST" >/dev/null 2>&1 && fail "用过的二维码还能再确认"
echo "扫码登录通过"

step "被控端接管主控端的设备身份（Windows 主控端「本机被控」）：同一台设备一行、两条连接，被控端退出不把主控端带走"
hexfile() { od -An -tx1 "$1" | tr -d ' \n\r'; }
"$BIN/galaxy-dev" --data "$WORK/actl" login "$ADDR" alice alice-new-pass-456 | tail -1
AID="$(hexfile "$WORK/actl/keys/device_id")"
[ "${#AID}" = 32 ] || fail "读不到主控端的设备 ID"
printf '%s\n%s\n' "$AID" "$(hexfile "$WORK/actl/keys/device_key")" >"$WORK/adopt-id.txt"
BEFORE="$("$BIN/galaxy-dev" --data "$WORK/ctl" devices | wc -l | tr -d ' ')"
timeout 60 "$BIN/lemon-galaxy-worker" --data-dir "$WORK/aworker" login --server "$ADDR" --user alice --system-user "$(id -un)" \
  --qr-handoff "$WORK/adopt-qr.txt" --adopt-identity "$WORK/adopt-id.txt" >"$WORK/aworker-login.log" 2>&1 </dev/null &
QP=$!
for i in $(seq 1 100); do [ -s "$WORK/adopt-qr.txt" ] && break; sleep 0.1; done
[ -s "$WORK/adopt-qr.txt" ] || fail "被控端没有写出授权内容"
# 实际是主控端自己给自己的本机被控授权
"$BIN/galaxy-dev" --data "$WORK/actl" qr-approve "$(cat "$WORK/adopt-qr.txt")" | tail -1
wait $QP || fail "接管身份的被控端登录失败"
[ -e "$WORK/adopt-id.txt" ] && fail "交来的设备身份文件没有删掉"
[ "$(hexfile "$WORK/aworker/keys/device_id")" = "$AID" ] || fail "被控端没有换成主控端的设备 ID"
"$BIN/lemon-galaxy-worker" --data-dir "$WORK/aworker" run >"$WORK/aworker.log" 2>&1 &
PIDS+=($!)
sleep 2
DEVS="$("$BIN/galaxy-dev" --data "$WORK/ctl" devices)"
echo "$DEVS" | grep "^$AID"
[ "$(echo "$DEVS" | grep -c "^$AID")" = 1 ] || fail "主控端那台设备应只有一行"
echo "$DEVS" | grep "^$AID" | grep -q " control " || fail "接管后设备类型应仍是主控设备"
echo "$DEVS" | grep "^$AID" | grep -q "在线" || fail "接管后这台设备应能被连（被控连接在线）"
[ "$(echo "$DEVS" | wc -l | tr -d ' ')" = "$BEFORE" ] || fail "接管身份不该多出设备（之前 $BEFORE 行）"
check "adopt-e2e" timeout 60 "$BIN/galaxy-dev" --data "$WORK/ctl" exec "$AID" "echo adopt-e2e"
"$BIN/lemon-galaxy-worker" --data-dir "$WORK/aworker" login --server "$ADDR" --user alice </dev/null >"$WORK/aworker-relogin.log" 2>&1 && fail "接管了主控端身份的被控端不该再单独登录账号"
grep -E "主控端管理|managed by the LemonGalaxy app" "$WORK/aworker-relogin.log" >/dev/null || fail "单独登录被拒时没有说明原因"
"$BIN/lemon-galaxy-worker" --data-dir "$WORK/aworker" logout alice | tail -1
sleep 1
"$BIN/galaxy-dev" --data "$WORK/actl" devices >/dev/null || fail "被控端退出后主控端的会话也没了"
"$BIN/galaxy-dev" --data "$WORK/ctl" devices | grep -q "^$AID" || fail "被控端退出后主控端那台设备不该从账号里消失"
echo "接管身份通过"

# 放最后：会给 alice 开两步验证（测完删掉最后一个验证器即关闭），管理员是单独建的
step "两步验证：一个账号多个验证器（管理员与普通用户）"
if command -v python3 >/dev/null 2>&1 || command -v python >/dev/null 2>&1; then
  PY=python3; command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1 || PY=python
  "$BIN/lemon-galaxy-server" --data-dir "$WORK/srv" --port "$PORT" admin create totpadmin admin-pass-123 >/dev/null
  "$PY" -I "$(dirname "$0")/e2e-totp.py" admin "${ADDR%%#*}" totpadmin admin-pass-123 "$WORK" || fail "管理员多个验证器"
  "$PY" -I "$(dirname "$0")/e2e-totp.py" user "$ADDR" "$BIN/galaxy-dev" "$WORK/ctl" alice alice-new-pass-456 "$WORK" || fail "普通用户多个验证器"
else
  echo "没有 Python，跳过"
fi

echo
echo "端到端测试全部通过"
