#!/bin/sh
# HTTP 层异步基准：五个服务端串行打流，口径见
# docs/design/async-http-benchmark-design.md 第 5 节（两行 c6、64 条空闲连接
# 和新列是主线后续澄清的部分）。
#
#   c6    —— tcc 参考后端（**设计口径**：状态机 + 单线程协作式 + epoll 动态
#            数组；见 tcc/lib/libtcc1.c 的帧驻留任务块 / __c6_co_suspend 恢复
#            标签）。产物由另一个 worker 构建，编译器按 $BENCH_HTTP_C6_TCC →
#            ./tcc/c6 的顺序找；找不到或编不过只 SKIP 这一行，不影响退出码。
#   c6c   —— 当前默认后端（**现状口径**：一任务一 OS 线程 + futex 令牌交接 +
#            poll(2) 64-fd 窗口，c6c/lib/rt.c6）。它是当前默认被测对象，编不
#            出来直接 exit 1。poll 窗口只有 64 个 fd，所以 c=256 口径**不测**：
#            表格写 SKIP(64-fd)、CSV 写 SKIP，免得把「接不下来」误读成性能数字。
#   go    —— net/http，GOMAXPROCS=1（对齐单线程事件循环）。
#   rust  —— tokio current_thread。
#   python—— asyncio。
#
#   ./bench/http/run.sh                       # 单独跑，结果写仓库根 build/
#   C6_CASE_OUT=<dir> ./bench/http/run.sh     # CTest 注入独立输出目录
#   BENCH_HTTP_REPEAT=1 ./bench/http/run.sh   # 快速过一遍（默认 3 次取中位数）
#   BENCH_HTTP_SKIP_RSS=1 ./...               # 跳过空闲连接 RSS/线程段
#   BENCH_HTTP_IDLE_CONNS=64 ./...            # 空闲连接条数（默认 64）
#   BENCH_HTTP_IDLE_SECS=6 ./...              # 空闲连接保持秒数（默认 6）
#   BENCH_HTTP_C6_TCC=/path/to/c6 ./...       # 指定 tcc 参考后端的编译器
#   C6_CC=./c6c/build/c6c ./...               # 指定 c6c 编译器（默认值即此）
#
# 每个语言**串行**（打流端和服务端同机，串行才不会互相抢 CPU）：
#   编译 → 起服务 → curl 探活（≤10 s）→ 预热 → c=1/c=64(/c=256) 各跑 N 次取
#   中位数 → 重启干净进程，量 64 条空闲连接前后的 VmRSS/Threads → 立刻把
#   lang,metric,value 追加进 CSV。全部跑完把 markdown 表打到 stdout 并写
#   $out/bench-http.md。
#
# 两个实现上的坑（都靠「如实标注 + 不伪造数字」处理）：
#   * 本机 wrk 4.1.0-3 的 -c1 会把首条连接的非阻塞 connect（EINPROGRESS）记成
#     connect 错误并丢弃该 socket，导致 `wrk -t1 -c1` 恒 0 请求。契约命令照跑，
#     失败时按 `wrk -t1 -c2`（必须「有请求完成 + connect 错误恰好 1」，否则不认）
#     → `ab -t2 -c1 -k`（真单连接 keep-alive）三级兜底；兜底来源在表里标
#     `(wrk -c2)` / `(ab)`，CSV 里另有 rps_c1_src 一行，绝不冒充 wrk 数字。
#   * 线程数（threads_idle64）是 c6c「线程模拟」与其它「单线程事件循环」最直观
#     的对比项：64 条空闲连接下 c6c 会多出几十个 OS 线程，其余语言基本不变。
#
# SKIP 语义：c6c 是被测对象，编不出/起不来 exit 1；c6(tcc) 是参考后端，缺编译
# 器或编译失败只 SKIP 该行；go/rust/python 缺工具链、缺源码或构建失败同样只
# 跳过该行。缺 wrk 或 python3（找端口、开空闲连接都要它）时整体 SKIP、exit 0。
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"

# CTest 用 C6_CASE_OUT 注入按用例隔离的输出目录，避免和别处的 build/ 抢；
# 统一转绝对路径，后面在子目录里起服务也能用同一个 $out。
out=${C6_CASE_OUT:-build}
mkdir -p "$out"
out=$(CDPATH= cd -- "$out" && pwd)
mkdir -p "$out/logs" "$out/wrk"
csv=$out/bench-http.csv
md=$out/bench-http.md
: > "$csv"

# ---- 前置工具 -------------------------------------------------------------
if ! command -v python3 >/dev/null 2>&1; then
    echo "  ! SKIP bench-http: 没有 python3（找空闲端口、开空闲连接都要它）" >&2
    exit 0
fi
if ! command -v wrk >/dev/null 2>&1; then
    echo "  ! SKIP bench-http: 没有 wrk（打流工具）" >&2
    exit 0
fi

# c=256 打流 + 64 条空闲连接都要额外的 fd。提不上只告警，不中断（wrk 自己会
# 报错，对应口径自然变成 SKIP）。
ulimit -n 8192 2>/dev/null ||
    echo "  ! ulimit -n 8192 失败（wrk c=256 / 空闲连接段可能受影响）" >&2

repeat=${BENCH_HTTP_REPEAT:-3}
case $repeat in
'' | *[!0-9]*)
    echo "  ! BENCH_HTTP_REPEAT='$repeat' 不是正整数，退回 3" >&2
    repeat=3
    ;;
esac
[ "$repeat" -ge 1 ] || repeat=1

skip_rss=${BENCH_HTTP_SKIP_RSS:-0}

# 64 条空闲连接：足够把「每连接内存 / 每连接线程」的差异拉开，也是 c6c 现状
# （poll(2) 64-fd 窗口）能稳定接下的规模。
idle_conns=${BENCH_HTTP_IDLE_CONNS:-64}
case $idle_conns in
'' | *[!0-9]*)
    echo "  ! BENCH_HTTP_IDLE_CONNS='$idle_conns' 不是正整数，退回 64" >&2
    idle_conns=64
    ;;
esac
[ "$idle_conns" -ge 1 ] || idle_conns=64
idle_secs=${BENCH_HTTP_IDLE_SECS:-6}

# 只在第一次撞上 wrk 的 -c1 缺陷 / 第一次用 ab 兜底时各告警一次
wrk_c1_note=0
wrk_ab_note=0

# ---- 进程登记与清理 -------------------------------------------------------
# 所有起过的服务端和 idle_hold 都记进 server_pids，EXIT/INT/TERM 统一杀掉，
# 免得 CTest 收尾后源码树里还挂着 bench_http_*。
server_pids=""
SRV_PID=""
cleanup() {
    for p in $server_pids; do
        kill "$p" 2>/dev/null || true
    done
    # 等它们真的退出（最多 2 s），再补一刀 SIGKILL
    for p in $server_pids; do
        i=0
        while kill -0 "$p" 2>/dev/null && [ "$i" -lt 20 ]; do
            i=$((i + 1))
            sleep 0.1
        done
        kill -9 "$p" 2>/dev/null || true
    done
    server_pids=""
}
trap 'cleanup' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---- 小工具 ---------------------------------------------------------------

# 进程是否真的还活着（ps 能看到非 Z 状态）。kill -0 对已退出但还没被回收的
# 子进程也会成功，判断「服务端在空闲连接下挂了没」不能只靠它。
proc_alive() {
    [ -n "${1:-}" ] || return 1
    st=$(ps -o stat= -p "$1" 2>/dev/null | tr -d '[:space:]') || true
    [ -n "$st" ] || return 1
    case $st in
    Z*) return 1 ;;
    esac
    return 0
}

# read_rss <pid>：VmRSS，单位 kB（读不到输出空串）
read_rss() {
    awk '/^VmRSS:/ { print $2; exit }' "/proc/$1/status" 2>/dev/null || true
}

# read_threads <pid>：Threads 绝对值（读不到输出空串）
read_threads() {
    awk '/^Threads:/ { print $2; exit }' "/proc/$1/status" 2>/dev/null || true
}

# port_free <port>：现在能不能连上（连不上 = 端口已释放）
port_free() {
    python3 - "$1" <<'PY'
import socket
import sys

s = socket.socket()
s.settimeout(0.3)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    raise SystemExit(0)
finally:
    s.close()
raise SystemExit(1)
PY
}

# start_server <lang> <port> <cmd...>：后台起服务并探活，最多 10 s（墙钟）。
# 探活期间进程死掉或超时 → 打日志尾巴并 return 1（c6c 由调用方升级成 exit 1）。
start_server() {
    s_lang=$1
    s_port=$2
    shift 2
    "$@" >"$out/logs/$s_lang.log" 2>&1 &
    SRV_PID=$!
    server_pids="$server_pids $SRV_PID"
    # 按墙钟卡 10 s，而不是「固定 40 次」：半成品服务端可能 accept 了却永远
    # 不回包，curl 每次都要拖满 --max-time，固定次数会远超 10 s。
    s_deadline=$(($(date +%s) + 10))
    while [ "$(date +%s)" -lt "$s_deadline" ]; do
        if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$s_port/hello"; then
            echo "  $s_lang 就绪（pid $SRV_PID, port $s_port）"
            return 0
        fi
        if ! kill -0 "$SRV_PID" 2>/dev/null; then
            echo "  ! $s_lang 进程启动后立即退出，日志 $out/logs/$s_lang.log：" >&2
            tail -20 "$out/logs/$s_lang.log" >&2 || true
            return 1
        fi
        sleep 0.25
    done
    echo "  ! $s_lang 10 s 内没通过探活，日志 $out/logs/$s_lang.log：" >&2
    tail -20 "$out/logs/$s_lang.log" >&2 || true
    return 1
}

# stop_server：停掉当前服务端并等它退出（先 SIGTERM，5 s 后 SIGKILL）
stop_server() {
    [ -n "${SRV_PID:-}" ] || return 0
    kill "$SRV_PID" 2>/dev/null || true
    s_i=0
    while kill -0 "$SRV_PID" 2>/dev/null && [ "$s_i" -lt 50 ]; do
        s_i=$((s_i + 1))
        sleep 0.1
    done
    kill -9 "$SRV_PID" 2>/dev/null || true
    SRV_PID=""
}

# parse_wrk <file>：输出 4 个空格分隔字段 rps avg p50 p99（缺的值是 "-"）。
# wrk 的 "Latency Distribution" 那行 $1 也叫 Latency，所以只取第一次命中。
parse_wrk() {
    awk '
        $1 == "Requests/sec:" && rps == "" { rps = $2 }
        $1 == "Latency" && avg == "" && $2 ~ /[0-9]/ { avg = $2 }
        $1 == "50%" && p50 == "" { p50 = $2 }
        $1 == "99%" && p99 == "" { p99 = $2 }
        END {
            if (rps == "") rps = "-"
            if (avg == "") avg = "-"
            if (p50 == "") p50 = "-"
            if (p99 == "") p99 = "-"
            printf "%s %s %s %s\n", rps, avg, p50, p99
        }' "$1"
}

# wrk_c1_broken <file>：本机 Debian wrk 4.1.0-3 的已知缺陷 —— 启动时第一条
# 连接的非阻塞 connect 返回 EINPROGRESS 却被记成 connect 错误且不再重连。
# -c1 只有这一条连接，于是恒 0 请求；-c2 时恰好还剩 1 条可用连接。
# 判定：既没完成任何请求，又有 connect 错误。
wrk_c1_broken() {
    awk '
        /^  0 requests in/ { zero = 1 }
        /Socket errors: connect [1-9]/ { cerr = 1 }
        END { exit !(zero && cerr) }' "$1"
}

# wrk_c2_single <file>：-c2 退化是否等价于「单连接」——必须有请求完成，且
# connect 错误正好是 1（wrk 修好这个缺陷后会是 0，那时 -c2 就是两连接口径，
# 不能拿来冒充 c=1）。
wrk_c2_single() {
    awk '
        /^  [1-9][0-9]* requests in/ { done_ = 1 }
        /Socket errors: connect 1,/ { one = 1 }
        END { exit !(done_ && one) }' "$1"
}

# ab_rps <file>：从 ab 输出里取 "Requests per second" 的数值（取不到输出空串）
ab_rps() {
    awk '/^Requests per second:/ { print $4; exit }' "$1"
}

# to_ms <wrk 时间值>：us/ms/s 后缀统一换算成毫秒，保留 3 位小数。
# 解析不了就输出空串（调用方当 SKIP 处理）。
to_ms() {
    python3 - "$1" <<'PY'
import sys

raw = sys.argv[1].strip()
if not raw or raw == "-":
    print("")
    raise SystemExit(0)
mult = {"s": 1000.0, "ms": 1.0, "us": 0.001}
for unit in ("ms", "us", "s"):
    if raw.endswith(unit):
        num = raw[: -len(unit)]
        break
else:
    unit = ""
    num = raw
try:
    print("%.3f" % (float(num) * mult.get(unit, 1.0)))
except ValueError:
    print("")
PY
}

# median <printf 格式> <数值...>：中位数；没有数值就输出空串
median() {
    m_fmt=$1
    shift
    if [ "$#" -le 0 ]; then
        printf '\n'
        return 0
    fi
    printf '%s\n' "$@" | sort -n | awk -v fmt="$m_fmt" '
        { a[NR] = $1 + 0 }
        END {
            if (NR == 0) { print ""; exit }
            m = (NR % 2) ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2
            printf fmt "\n", m
        }'
}

# label_of <lang>：markdown 表里的行标签
label_of() {
    case $1 in
    c6) printf '%s' 'c6 (tcc 参考后端：状态机 + epoll)' ;;
    c6c) printf '%s' 'c6c (当前默认后端：线程模拟)' ;;
    go) printf '%s' 'Go (net/http, GOMAXPROCS=1)' ;;
    rust) printf '%s' 'Rust (tokio current_thread)' ;;
    python) printf '%s' 'Python (asyncio)' ;;
    *) printf '%s' "$1" ;;
    esac
}

# or_skip <value>：空值显示成 SKIP
or_skip() {
    if [ -n "${1:-}" ]; then
        printf '%s' "$1"
    else
        printf '%s' 'SKIP'
    fi
}

# launch <lang> <port>：按语言拼出启动命令（Go 要 GOMAXPROCS=1 对齐单线程口径）
launch() {
    case $1 in
    c6) start_server c6 "$2" "$c6_bin" "$2" ;;
    c6c) start_server c6c "$2" "$c6c_bin" "$2" ;;
    go) start_server go "$2" env GOMAXPROCS=1 "$go_bin" "$2" ;;
    rust) start_server rust "$2" "$rust_bin" "$2" ;;
    python) start_server python "$2" python3 bench/http/bench_py.py "$2" ;;
    esac
}

# ---- 找 5 个空闲端口 ------------------------------------------------------
# 一次 bind 5 个 :0 且同时持有，保证拿到的端口互不相同（分 5 次调用可能撞）。
ports=$(python3 - <<'PY'
import socket

socks = []
try:
    for _ in range(5):
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        socks.append(s)
    print(" ".join(str(s.getsockname()[1]) for s in socks))
finally:
    for s in socks:
        s.close()
PY
)
port_c6=$(printf '%s\n' "$ports" | awk '{ print $1 }')
port_c6c=$(printf '%s\n' "$ports" | awk '{ print $2 }')
port_go=$(printf '%s\n' "$ports" | awk '{ print $3 }')
port_rust=$(printf '%s\n' "$ports" | awk '{ print $4 }')
port_py=$(printf '%s\n' "$ports" | awk '{ print $5 }')

# ---- 编译 -----------------------------------------------------------------
# 两个 c6 行共用同一份服务端源码；另外三个语言各自独立构建。
echo "== 编译 =="

c6_bin=$out/bench_http_c6 # tcc 参考后端产物（设计口径）
c6c_bin=$out/bench_http_c6c # 当前默认后端产物（现状口径）
go_bin=$out/bench_http_go
rust_bin=$out/cargo-target/release/bench_tokio_http

if [ ! -f bench/http/bench_c6.c6 ]; then
    echo "  ! 缺 bench/http/bench_c6.c6（c6 服务端源码），无法测 c6/c6c" >&2
    exit 1
fi

# ---- c6c：当前默认后端，被测对象，编不出来 = 硬失败 ----------------------
C6_CC=${C6_CC:-./c6c/build/c6c}
if [ ! -e "$C6_CC" ]; then
    echo "  ! C6_CC 指向的编译器不存在: $C6_CC" >&2
    echo "  ! 先构建 c6c（cmake --build build --target c6c），或用 C6_CC=<路径> 指定" >&2
    exit 1
fi
if [ ! -x "$C6_CC" ]; then
    echo "  ! C6_CC 不可执行: $C6_CC" >&2
    exit 1
fi
# -O2 不是所有版本都有：--help 里出现才加上
c6c_opt=""
if "$C6_CC" --help 2>&1 | grep -q -- '-O2'; then
    c6c_opt=-O2
fi
echo "  c6c: $C6_CC -I . $c6c_opt -o $c6c_bin bench/http/bench_c6.c6"
# shellcheck disable=SC2086  # $c6c_opt 只可能是空或单个 -O2
if ! "$C6_CC" -I . $c6c_opt -o "$c6c_bin" bench/http/bench_c6.c6; then
    echo "  ! c6c 服务端编译失败（bench/http/bench_c6.c6 + $C6_CC）" >&2
    exit 1
fi

# ---- c6(tcc)：设计口径参考后端，另一个 worker 在构建，缺了就只 SKIP 这行 ----
have_c6=0
c6_tcc_cc=""
if [ -n "${BENCH_HTTP_C6_TCC:-}" ]; then
    if [ -x "$BENCH_HTTP_C6_TCC" ]; then
        c6_tcc_cc=$BENCH_HTTP_C6_TCC
    else
        echo "  ! SKIP c6(tcc): BENCH_HTTP_C6_TCC=$BENCH_HTTP_C6_TCC 不存在或不可执行" >&2
    fi
elif [ -x ./tcc/c6 ]; then
    c6_tcc_cc=./tcc/c6
else
    echo "  ! SKIP c6(tcc): tcc 参考后端不可用（没找到 ./tcc/c6，可用 BENCH_HTTP_C6_TCC 指定编译器）" >&2
fi
if [ -n "$c6_tcc_cc" ]; then
    # 契约要求带 -O2，但 tcc 的 --help 里只写 "-On（n>0 等价 -D__OPTIMIZE__）"，
    # 没有字面 "-O2"，不能靠 help 判断。直接试带 -O2，编不过再去掉重试一次，
    # 保证参考后端和 c6c 一样带优化（否则可比性会被人质疑）。
    echo "  c6(tcc): $c6_tcc_cc -B tcc -I . -O2 -o $c6_bin bench/http/bench_c6.c6"
    if "$c6_tcc_cc" -B tcc -I . -O2 -o "$c6_bin" bench/http/bench_c6.c6; then
        have_c6=1
    elif "$c6_tcc_cc" -B tcc -I . -o "$c6_bin" bench/http/bench_c6.c6; then
        echo "  ! tcc 驱动不接受 -O2，已改为不带优化编译（结果可比性略降）" >&2
        have_c6=1
    else
        echo "  ! SKIP c6(tcc): tcc 参考后端编译失败（$c6_tcc_cc -B tcc ... bench/http/bench_c6.c6）" >&2
    fi
fi

# Go / Rust / Python 缺工具链或构建失败只跳过这一栏，其余语言照跑。
have_go=0
if ! command -v go >/dev/null 2>&1; then
    echo "  ! SKIP go: 没有 go 工具链" >&2
elif [ ! -f bench/http/bench_go.go ]; then
    echo "  ! SKIP go: 缺 bench/http/bench_go.go" >&2
elif (cd bench/http && go build -o "$go_bin" bench_go.go); then
    have_go=1
else
    echo "  ! SKIP go: go build 失败（bench/http/bench_go.go）" >&2
fi

have_rust=0
if ! command -v cargo >/dev/null 2>&1; then
    echo "  ! SKIP rust: 没有 cargo" >&2
elif [ ! -f bench/http/tokio_http/Cargo.toml ]; then
    echo "  ! SKIP rust: 缺 bench/http/tokio_http/Cargo.toml" >&2
else
    # 先离线（本机 registry 里可能已经有 tokio），不成就联网再试一次；
    # 联网重试继承环境里的 HTTPS_PROXY（本机 hiddify: http://localhost:2334）。
    if CARGO_TARGET_DIR="$out/cargo-target" cargo build --release --offline \
        --manifest-path bench/http/tokio_http/Cargo.toml >/dev/null 2>&1; then
        have_rust=1
    elif CARGO_TARGET_DIR="$out/cargo-target" cargo build --release \
        --manifest-path bench/http/tokio_http/Cargo.toml >/dev/null 2>&1; then
        have_rust=1
    else
        echo "  ! SKIP rust: tokio 构建失败（离线、联网两次都没成功）" >&2
    fi
fi
if [ "$have_rust" = 1 ] && [ ! -x "$rust_bin" ]; then
    echo "  ! SKIP rust: 构建成功但找不到 $rust_bin" >&2
    have_rust=0
fi

have_py=0
if [ ! -f bench/http/bench_py.py ]; then
    echo "  ! SKIP python: 缺 bench/http/bench_py.py" >&2
else
    have_py=1
fi

# ---- 单个语言：吞吐矩阵 + 64 条空闲连接的 RSS/线程 ------------------------
md_body=""
run_one() {
    r_lang=$1
    r_port=$2
    r_label=$(label_of "$r_lang")
    rss_b_idle64=""
    threads_idle64=""
    rps_c1_src=""
    echo
    echo "== $r_label (port $r_port) =="

    if ! launch "$r_lang" "$r_port"; then
        if [ "$r_lang" = c6c ]; then
            echo "  ! c6c 服务端起不来（当前默认被测对象），终止" >&2
            exit 1
        fi
        echo "  ! SKIP $r_lang: 服务端起不来" >&2
        skip_row "$r_lang"
        return 0
    fi
    r_url="http://127.0.0.1:$r_port/hello"

    # 预热：让页表/连接池/JIT 先热起来，结果不进统计
    echo "  预热: wrk -t2 -c64 -d1s"
    wrk -t2 -c64 -d1s "$r_url" >/dev/null 2>&1 || true

    r1=""
    r64=""
    r256=""
    r_p50=""
    r_p99=""
    r_avg=""
    r_c1_kinds=""
    for r_conc in 1 64 256; do
        case $r_conc in
        1)
            r_t=1
            r_d=2
            ;;
        64)
            r_t=2
            r_d=3
            ;;
        256)
            r_t=2
            r_d=4
            ;;
        esac
        # c6c 的 c=256 是设计上不测（c6c/lib/rt.c6 的 poll(2) 只有 64-fd 窗口），
        # 不是「没测出来」：直接跳过采样，表和 CSV 里写 SKIP(64-fd)/SKIP。
        if [ "$r_lang" = c6c ] && [ "$r_conc" = 256 ]; then
            echo "  c=256: 跳过（c6c 的 poll 窗口只有 64 fd，c=256 口径不适用）"
            continue
        fi
        echo "  c=$r_conc: wrk -t$r_t -c$r_conc -d${r_d}s --latency x$repeat"
        r_i=1
        while [ "$r_i" -le "$repeat" ]; do
            r_f="$out/wrk/$r_lang-c$r_conc-$r_i.txt"
            wrk -t"$r_t" -c"$r_conc" -d"${r_d}s" --latency "$r_url" >"$r_f" 2>&1 || true
            # r_kind：这一轮 c=1 数字的来源（wrk / wrk-c2 / ab），最后汇总标注
            r_kind=wrk
            # c=1 口径：契约命令是 wrk -t1 -c1。本机 wrk 4.1.0-3 时不时把
            # 首条连接的非阻塞 connect（EINPROGRESS）直接记成 connect 错误并
            # 丢弃该 socket；-c1 只有这一条 → 恒 0 请求。此时退化到 -c2：
            # wrk 丢掉的恰好是 1 条，剩 1 条可用连接，口径仍是「单连接」。
            # 只有「完成请求数 > 0 且 connect 错误恰好 1」才认退化结果
            # （wrk 修好后 -c2 会是 0 错误的两连接口径，不能冒充 c=1）。
            r_src=$r_f
            r_rps=""
            r_av=""
            r_p50v=""
            r_p99v=""
            if [ "$r_conc" = 1 ] && wrk_c1_broken "$r_f"; then
                if [ "$wrk_c1_note" = 0 ]; then
                    echo "  ! wrk 在本机 -c1 恒 0 请求（把首条连接的 EINPROGRESS 记成" >&2
                    echo "    connect 错误并丢弃 socket）；c=1 口径先退化为 -c2" >&2
                    echo "    （其中 1 条必然失败，实际仍是单连接），再不行用 ab -c1 兜底" >&2
                    wrk_c1_note=1
                fi
                r_src=""
                r_kind=""
                r_attempt=1
                while [ "$r_attempt" -le 2 ]; do
                    wrk -t1 -c2 -d"${r_d}s" --latency "$r_url" >"$r_f.c2" 2>&1 || true
                    if wrk_c2_single "$r_f.c2"; then
                        r_src=$r_f.c2
                        r_kind=wrk-c2
                        break
                    fi
                    r_attempt=$((r_attempt + 1))
                done
                # 兜底：ab 的 -c1 -k 是真正的单连接 keep-alive，本机稳定可用
                # （wrk 的 -c1 缺陷是 wrk 独有的，同一服务端 ab 0 失败）。
                if [ -z "$r_src" ] && command -v ab >/dev/null 2>&1; then
                    ab -q -t "$r_d" -c 1 -k "$r_url" >"$r_f.ab" 2>&1 || true
                    r_rps=$(ab_rps "$r_f.ab")
                    if [ -n "$r_rps" ]; then
                        r_kind=ab
                        if [ "$wrk_ab_note" = 0 ]; then
                            echo "  ! c=1 口径用 ab -t$r_d -c1 -k 兜底（输出留在 $out/wrk/*.ab）" >&2
                            wrk_ab_note=1
                        fi
                    else
                        echo "  ! ab 兜底也没拿到 Requests per second，c=1 记为 SKIP" >&2
                    fi
                elif [ -z "$r_src" ]; then
                    echo "  ! -c2 退化 2 次都没测出单连接吞吐，且没有 ab 可兜底，c=1 记 SKIP" >&2
                fi
            fi
            if [ -n "$r_src" ]; then
                # parse_wrk 固定 4 个空格分隔字段（缺的值是 "-"），set -- 取出
                set -- $(parse_wrk "$r_src")
                if [ "$#" -eq 4 ]; then
                    [ "$1" = "-" ] || r_rps=$1
                    [ "$2" = "-" ] || r_av=$(to_ms "$2")
                    [ "$3" = "-" ] || r_p50v=$(to_ms "$3")
                    [ "$4" = "-" ] || r_p99v=$(to_ms "$4")
                else
                    echo "  ! $r_src 解析失败（wrk 没跑起来？）" >&2
                fi
            fi
            # 逐口径累加（c=1 只要 rps；延迟只取 c=64）
            case $r_conc in
            1)
                if [ -n "$r_rps" ]; then
                    r1="$r1 $r_rps"
                    r_c1_kinds="$r_c1_kinds $r_kind"
                fi
                ;;
            64)
                [ -z "$r_rps" ] || r64="$r64 $r_rps"
                [ -z "$r_av" ] || r_avg="$r_avg $r_av"
                [ -z "$r_p50v" ] || r_p50="$r_p50 $r_p50v"
                [ -z "$r_p99v" ] || r_p99="$r_p99 $r_p99v"
                ;;
            256)
                [ -z "$r_rps" ] || r256="$r256 $r_rps"
                ;;
            esac
            r_i=$((r_i + 1))
        done
    done

    # 各口径分别取中位数；口径之间不能混
    rps_c1=$(median "%.1f" $r1)
    rps_c64=$(median "%.1f" $r64)
    rps_c256=$(median "%.1f" $r256)
    p50_ms_c64=$(median "%.3f" $r_p50)
    p99_ms_c64=$(median "%.3f" $r_p99)
    avg_ms_c64=$(median "%.3f" $r_avg)
    # c=1 的来源：只要有一轮用了兜底就如实标注（最保守的那个）
    if [ -n "$r_c1_kinds" ]; then
        case " $r_c1_kinds " in
        *" ab "*) rps_c1_src=ab ;;
        *" wrk-c2 "*) rps_c1_src=wrk-c2 ;;
        *) rps_c1_src=wrk ;;
        esac
    fi
    r_c1_tag=""
    case $rps_c1_src in
    ab) r_c1_tag=" (ab)" ;;
    wrk-c2) r_c1_tag=" (wrk -c2)" ;;
    esac
    if [ "$r_lang" = c6c ]; then
        echo "  rps 中位数:    c=1 $(or_skip "$rps_c1")$r_c1_tag   c=64 $(or_skip "$rps_c64")   c=256 SKIP(64-fd)"
    else
        echo "  rps 中位数:    c=1 $(or_skip "$rps_c1")$r_c1_tag   c=64 $(or_skip "$rps_c64")   c=256 $(or_skip "$rps_c256")"
    fi
    echo "  c=64 延迟中位: avg $(or_skip "$avg_ms_c64") ms   p50 $(or_skip "$p50_ms_c64") ms   p99 $(or_skip "$p99_ms_c64") ms"
    if [ -z "$rps_c1$rps_c64$rps_c256" ]; then
        echo "  ! $r_lang: wrk 没解析出 Requests/sec，明细见 $out/wrk/" >&2
    fi

    # ---- RSS / 线程数：换一个干净进程，量 64 条空闲连接前后的增量 ----
    if [ "$skip_rss" = 1 ]; then
        echo "  RSS/线程: BENCH_HTTP_SKIP_RSS=1，跳过（rss_b_idle64 / threads_idle64）"
    else
        echo "  RSS/线程: 重启干净进程，量 $idle_conns 条空闲连接"
        stop_server
        r_i=0
        while ! port_free "$r_port" && [ "$r_i" -lt 50 ]; do
            r_i=$((r_i + 1))
            sleep 0.1
        done
        if ! launch "$r_lang" "$r_port"; then
            echo "  ! $r_lang: RSS 段重启失败，rss_b_idle64/threads_idle64 记 SKIP" >&2
            tail -5 "$out/logs/$r_lang.log" >&2 || true
        else
            sleep 0.5
            before=$(read_rss "$SRV_PID")
            if [ -z "$before" ]; then
                echo "  ! 读不到 /proc/$SRV_PID/status 的 VmRSS，rss_b_idle64/threads_idle64 记 SKIP" >&2
            else
                python3 bench/http/idle_hold.py "$r_port" "$idle_conns" "$idle_secs" \
                    >"$out/logs/idle_hold-$r_lang.log" 2>&1 &
                r_hold=$!
                server_pids="$server_pids $r_hold"
                sleep 2
                r_hold_alive=0
                proc_alive "$r_hold" && r_hold_alive=1
                if ! proc_alive "$SRV_PID"; then
                    echo "  ! $r_lang 服务端在 $idle_conns 条空闲连接下挂了，rss_b_idle64/threads_idle64 记 SKIP，日志 $out/logs/$r_lang.log：" >&2
                    tail -20 "$out/logs/$r_lang.log" >&2 || true
                elif [ "$r_hold_alive" != 1 ]; then
                    echo "  ! $r_lang: idle_hold 没能建立 $idle_conns 条连接，rss_b_idle64/threads_idle64 记 SKIP" >&2
                    tail -5 "$out/logs/idle_hold-$r_lang.log" >&2 || true
                else
                    after=$(read_rss "$SRV_PID")
                    threads_idle64=$(read_threads "$SRV_PID")
                    if [ -z "$after" ]; then
                        echo "  ! 第二次读不到 VmRSS，rss_b_idle64 记 SKIP" >&2
                    else
                        rss_b_idle64=$(awk -v a="$after" -v b="$before" -v n="$idle_conns" \
                            'BEGIN { printf "%.1f", (a - b) * 1024 / n }')
                    fi
                    if [ -n "$threads_idle64" ]; then
                        echo "  RSS/线程: ${before}kB -> ${after}kB，$(or_skip "$rss_b_idle64") B/连接；线程 ${threads_idle64}（$idle_conns 空闲连接）"
                    else
                        echo "  ! 读不到 Threads，threads_idle64 记 SKIP" >&2
                        echo "  RSS: ${before}kB -> ${after}kB，$(or_skip "$rss_b_idle64") B/连接（$idle_conns 空闲连接）"
                    fi
                fi
                kill "$r_hold" 2>/dev/null || true
            fi
        fi
        stop_server
    fi

    # ---- 立刻落 CSV：lang,metric,value（缺失的指标不写）----
    for r_pair in \
        "rps_c1:$rps_c1" \
        "rps_c1_src:$rps_c1_src" \
        "rps_c64:$rps_c64" \
        "rps_c256:$rps_c256" \
        "p50_ms_c64:$p50_ms_c64" \
        "p99_ms_c64:$p99_ms_c64" \
        "rss_b_idle64:$rss_b_idle64" \
        "threads_idle64:$threads_idle64"; do
        r_metric=${r_pair%%:*}
        r_value=${r_pair#*:}
        if [ -z "$r_value" ]; then
            # c6c 的 c=256 是设计上不测：显式写 SKIP，方便文档直接引用
            if [ "$r_metric" = rps_c256 ] && [ "$r_lang" = c6c ]; then
                r_value=SKIP
            else
                continue
            fi
        fi
        printf '%s,%s,%s\n' "$r_lang" "$r_metric" "$r_value" >>"$csv"
    done

    # 表行也按语言顺序当场攒好，最后统一打（缺格显示 SKIP）
    if [ "$r_lang" = c6c ]; then
        r_c256_cell='SKIP(64-fd)'
    else
        r_c256_cell=$(or_skip "$rps_c256")
    fi
    if [ -n "$rps_c1" ]; then
        r_c1_cell="$rps_c1$r_c1_tag"
    else
        r_c1_cell=SKIP
    fi
    r_row=$(printf '| %s | %s | %s | %s | %s | %s | %s | %s |' \
        "$r_label" "$r_c1_cell" "$(or_skip "$rps_c64")" "$r_c256_cell" \
        "$(or_skip "$p50_ms_c64")" "$(or_skip "$p99_ms_c64")" \
        "$(or_skip "$rss_b_idle64")" "$(or_skip "$threads_idle64")")
    md_body="$md_body$r_row
"
}

# skip_row <lang>：整栏跳过时表里也占一行
skip_row() {
    s_row=$(printf '| %s | SKIP | SKIP | SKIP | SKIP | SKIP | SKIP | SKIP |' "$(label_of "$1")")
    md_body="$md_body$s_row
"
}

# ---- 串行跑五个服务端 -----------------------------------------------------
echo
echo "== 端口 ==  c6:$port_c6  c6c:$port_c6c  go:$port_go  rust:$port_rust  python:$port_py"
echo "== 跑 ==  BENCH_HTTP_REPEAT=$repeat  idle_conns=$idle_conns"
if [ "$have_c6" = 1 ]; then run_one c6 "$port_c6"; else skip_row c6; fi
run_one c6c "$port_c6c"
if [ "$have_go" = 1 ]; then run_one go "$port_go"; else skip_row go; fi
if [ "$have_rust" = 1 ]; then run_one rust "$port_rust"; else skip_row rust; fi
if [ "$have_py" = 1 ]; then run_one python "$port_py"; else skip_row python; fi

# ---- 打表 -----------------------------------------------------------------
echo
echo "== 结果 =="
{
    printf '| 语言 | rps c=1 | rps c=64 | rps c=256 | p50 ms (c=64) | p99 ms (c=64) | RSS B/连接 (64 空闲) | 线程数 (64 空闲) |\n'
    printf '|---|---|---|---|---|---|---|---|\n'
    printf '%s' "$md_body"
} | tee "$md"
echo
echo "bench-http: 结果写入 $csv"
