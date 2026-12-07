#!/bin/sh
# wasm32 后端的体积 / 实例化 / 运行时间基准：c6c 直出 wasm vs clang 编出来的 wasm。
#
# 要回答的问题：同一个 node 宿主里，c6c 的 wasm32 产物和 clang 的 wasm 比，
# 体积差多少、跑起来快慢差多少。**诚实的前提**是 c6c 现在把整份运行库
# （lib/rt.c6，≈500 个函数 / ≈370 KB）链进产物，而 clang 的纯计算模块不链
# 运行库；所以每个 fixture 生成 4 个产物，把两件事分开量：
#
#   a) c6c 默认（--target=wasm32，含整份运行库）          ← 用户实际拿到的产物
#   b) c6c --target=wasm32 -nostdlib（不链运行库）        ← 纯代码生成
#   c) clang -O2 -nostdlib（不链运行库）                  ← 纯代码生成（对照）
#   d) clang -Os -nostdlib（同上，-Os）
#
#   体积：a) − b) 是"运行库开销"，b) vs c) 才是"代码生成质量"。
#   时间：a) 与 b) 只差运行库对内存布局的影响（热循环是同一份代码生成）；
#         b) vs c) 是同一个算法在 V8 里的真实快慢差。
#
# 公平性的唯一保证：**4 个产物必须返回同一个校验和**（fixture 的 main 返回
# 值就是校验和）。任何一个不一致立刻 FAIL 并退出 1 —— 数字再好看也不能比。
#
# 用法（POSIX sh）：
#   bash c6c/tests/wasm/bench-vs-clang.sh
#   C6C=$PWD/build-bench/c6c/c6c bash c6c/tests/wasm/bench-vs-clang.sh  # 指定被测编译器
#   NODE=node CLANG=/usr/lib/llvm-19/bin/clang BENCH_RUNS=15 bash …      # 加大采样
#   BENCH_REQUIRED=1 bash …      # 缺 clang/node/wasm-ld 时硬失败（默认 SKIP 退 0）
#   BENCH_KEEP=1 bash …          # 留下工作目录（模块、JSON、日志）
#
# 环境变量：
#   C6C             被测 c6c（默认 c6c/build/c6c）
#   NODE            跑 wasm 的 node（默认 node）
#   CLANG           clang（默认 clang；只在"没显式指定"时才回退找
#                   /usr/lib/llvm-19/bin/clang 等本机路径。显式指了个不存在的
#                   编译器就按"缺工具"处理，绝不悄悄换一个来跑）
#   BENCH_RUNS      每组测量次数（默认 9，warmup 2 次不计）
#   BENCH_REQUIRED  =1：缺工具时硬失败而不是 SKIP
#   BENCH_KEEP      =1：保留工作目录
#
# 判定：校验和 4 个产物必须一致；不一致 → FAIL + 退 1。缺工具 → SKIP + 退 0
# （BENCH_REQUIRED=1 时退 1）。c6c 本身跑不起来是脚本/构建问题 → 退 2。
set -u

here=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$here/../../.." && pwd)
RUNNER="$here/bench-run.mjs"
BENCHDIR="$here/bench"
FIXTURES=${BENCH_FIXTURES:-"fib sieve matmul scan"}
cd "$ROOT" || exit 2

C6C=${C6C:-c6c/build/c6c}
NODE=${NODE:-node}
RUNS=${BENCH_RUNS:-9}
REQUIRED=${BENCH_REQUIRED:-}

skip_or_fail() {
    if [ "$REQUIRED" = 1 ]; then
        echo "bench-vs-clang: FAIL（$1）" >&2
        exit 1
    fi
    echo "bench-vs-clang: SKIP（$1）"
    exit 0
}

case "$RUNS" in
'' | *[!0-9]*)
    echo "bench-vs-clang: BENCH_RUNS 需要正整数，收到 '$RUNS'"
    exit 2
    ;;
esac
if [ "$RUNS" -lt 3 ]; then
    echo "bench-vs-clang: BENCH_RUNS 至少 3（否则中位数没意义），收到 $RUNS"
    exit 2
fi

# --- 被测编译器：c6c ---
case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac
if [ ! -x "$C6C" ]; then
    echo "bench-vs-clang: 找不到 c6c（$C6C）"
    echo "  先 cmake --build build-bench --target c6c，或用 C6C=… 指定"
    exit 2
fi
if [ ! -f "$RUNNER" ]; then
    echo "bench-vs-clang: 找不到测量器 $RUNNER"
    exit 2
fi

# --- node / gzip / timeout / objdump：缺了降级或 SKIP，不硬装依赖 ---
if ! command -v "$NODE" >/dev/null 2>&1; then
    skip_or_fail "没有 node（NODE='$NODE'；wasm 只能在宿主里跑）"
fi
TIMEOUT_BIN=$(command -v timeout 2>/dev/null || true)
GZIP_BIN=$(command -v gzip 2>/dev/null || true)
OBJDUMP_BIN=''
for c in llvm-objdump-19 llvm-objdump wasm-objdump; do
    if command -v "$c" >/dev/null 2>&1; then
        OBJDUMP_BIN=$c
        break
    fi
done

run_to() {
    _t=$1
    shift
    if [ -n "$TIMEOUT_BIN" ]; then
        "$TIMEOUT_BIN" "$_t" "$@"
    else
        "$@"
    fi
}

# --- clang：默认值才回退找本机路径；显式指定的不存在就 SKIP/硬失败 ---
CLANG_IS_DEFAULT=0
if [ -z "${CLANG:-}" ]; then
    CLANG=clang
    CLANG_IS_DEFAULT=1
fi
case "$CLANG" in
clang) CLANG_IS_DEFAULT=1 ;;
esac
CLANG_PATH=$(command -v "$CLANG" 2>/dev/null || true)
if [ -z "$CLANG_PATH" ] && [ "$CLANG_IS_DEFAULT" = 1 ]; then
    for c in /usr/lib/llvm-19/bin/clang /usr/bin/clang-19 /usr/lib/llvm-*/bin/clang; do
        if [ -x "$c" ]; then
            CLANG_PATH=$c
            break
        fi
    done
fi
if [ -z "$CLANG_PATH" ]; then
    skip_or_fail "找不到 clang（CLANG='${CLANG}'；本机常见路径 /usr/lib/llvm-19/bin/clang）"
fi
CLANG=$CLANG_PATH

WORK=$(mktemp -d) || exit 2
if [ -n "${BENCH_KEEP:-}" ]; then
    echo "bench-vs-clang: 工作目录 $WORK"
else
    trap 'rm -rf "$WORK"' EXIT
fi
ROWS="$WORK/rows.txt"
: >"$ROWS"

echo "bench-vs-clang: c6c=$C6C"
echo "bench-vs-clang: clang=$CLANG"
echo "bench-vs-clang: node=$($NODE --version 2>/dev/null || echo '?')  每组 warmup 2 + 测量 $RUNS 次（每次新建实例，只包住入口调用）"
[ -n "$OBJDUMP_BIN" ] || echo "bench-vs-clang: 没有 llvm-objdump/wasm-objdump → 函数数一列记 n/a"
[ -n "$GZIP_BIN" ] || echo "bench-vs-clang: 没有 gzip → gzip 一列记 n/a"

# --- 工具链可用性探测：先在临时目录里编一个 3 行程序，别让"缺 wasm-ld"
#     伪装成"fixture 编不过" ---
cat >"$WORK/probe.c" <<'EOF'
int main(void)
{
    return 7;
}
EOF

probe_clang() {
    run_to 120 "$CLANG" $CLANG_LDFLAGS --target=wasm32 -O2 -nostdlib \
        -Wl,--no-entry -Wl,--export=main -Wl,--strip-all \
        -o "$WORK/probe-clang.wasm" "$WORK/probe.c" >"$WORK/probe-clang.log" 2>&1
}
CLANG_LDFLAGS=''
if ! probe_clang; then
    # 本机 wasm-ld 的名字是 wasm-ld-19（PATH 里不一定有 `wasm-ld` 这个名字），
    # clang 驱动找不到就再用 -fuse-ld= 直接指过去重试一次。
    LD=''
    for c in $(command -v wasm-ld 2>/dev/null) /usr/bin/wasm-ld-19 \
        /usr/lib/llvm-19/bin/wasm-ld /usr/lib/llvm-*/bin/wasm-ld; do
        [ -n "$c" ] || continue
        if [ -x "$c" ]; then
            LD=$c
            break
        fi
    done
    if [ -n "$LD" ]; then
        CLANG_LDFLAGS="-fuse-ld=$LD"
        if ! probe_clang; then
            skip_or_fail "clang 编不出 wasm32 模块（wasm-ld=$LD 也不行；日志 $WORK/probe-clang.log，可加 BENCH_KEEP=1 保留）"
        fi
        echo "bench-vs-clang: 注意：clang 驱动自己找不到 wasm-ld，已显式加 $CLANG_LDFLAGS"
    else
        skip_or_fail "找不到 wasm-ld（clang 链接 wasm32 需要它；日志 $WORK/probe-clang.log，可加 BENCH_KEEP=1 保留）"
    fi
fi

# --- c6c 侧探测：默认产物必须能出；-nostdlib 不支持就整列记 n/a ---
NOSTDLIB=1
if ! run_to 120 "$C6C" --target=wasm32 -o "$WORK/probe-c6c.wasm" "$WORK/probe.c" >"$WORK/probe-c6c.log" 2>&1 \
    || [ ! -s "$WORK/probe-c6c.wasm" ]; then
    echo "bench-vs-clang: c6c 出不了 wasm32 模块（$C6C --target=wasm32）"
    tail -5 "$WORK/probe-c6c.log" | sed 's/^/  /'
    exit 2
fi
if ! run_to 120 "$C6C" --target=wasm32 -nostdlib -o "$WORK/probe-c6c-ns.wasm" "$WORK/probe.c" >"$WORK/probe-c6c-ns.log" 2>&1 \
    || [ ! -s "$WORK/probe-c6c-ns.wasm" ]; then
    NOSTDLIB=0
    echo "bench-vs-clang: 注意：c6c 不支持 '--target=wasm32 -nostdlib'，b) 行整列记 n/a（a) 与 c) 仍然可比）"
fi

count_funcs() {
    case "$OBJDUMP_BIN" in
    '')
        printf 'n/a'
        ;;
    *llvm-objdump*)
        _n=$("$OBJDUMP_BIN" -d "$1" 2>/dev/null \
            | grep -oE '# [0-9]+ functions? in section' | head -1 | grep -oE '[0-9]+')
        if [ -n "${_n:-}" ]; then printf '%s' "$_n"; else printf 'n/a'; fi
        ;;
    *wasm-objdump*)
        _n=$("$OBJDUMP_BIN" -d "$1" 2>/dev/null | grep -cE 'func\[')
        if [ "${_n:-0}" -gt 0 ]; then printf '%s' "$_n"; else printf 'n/a'; fi
        ;;
    *)
        printf 'n/a'
        ;;
    esac
}

# 测一个模块：把 JSON 里的校验和 / 实例化 / 运行时间取出来，追加一行到 $ROWS。
#   measure <fixture> <key> <display> <wasm 路径> <入口名>
measure() {
    _fx=$1
    _key=$2
    _disp=$3
    _wasm=$4
    _entry=$5
    _json="$WORK/$_fx.$_key.json"
    _err="$WORK/$_fx.$_key.err"

    if ! run_to 600 "$NODE" "$RUNNER" --module "$_wasm" --entry "$_entry" --runs "$RUNS" \
        >"$_json" 2>"$_err"; then
        echo "FAIL $_fx/$_key：测量失败"
        tail -5 "$_err" | sed 's/^/     /'
        exit 1
    fi
    _vals=$("$NODE" -e '
        const fs = require("fs");
        const o = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
        const r = (x) => (Math.round(x * 1000) / 1000).toFixed(3);
        console.log([o.checksum, r(o.instantiateMs), r(o.runMs.median), r(o.runMs.min), r(o.runMs.max)].join(" "));
    ' "$_json") || {
        echo "FAIL $_fx/$_key：读不懂测量器的 JSON（$_json）"
        exit 1
    }
    # shellcheck disable=SC2086
    set -- $_vals
    _ck=$1
    _inst=$2
    _run=$3
    _runmin=$4
    _runmax=$5

    _bytes=$(wc -c <"$_wasm" | tr -d ' ')
    if [ -n "$GZIP_BIN" ]; then
        # -n：不带文件名/时间戳，同一份模块每次压出来的字节数完全一样（可复现）。
        _gz=$("$GZIP_BIN" -9 -n -c "$_wasm" | wc -c | tr -d ' ')
    else
        _gz='n/a'
    fi
    _funcs=$(count_funcs "$_wasm")

    printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
        "$_fx" "$_key" "$_disp" "$_bytes" "$_gz" "$_funcs" "$_inst" "$_run" "$_ck" >>"$ROWS"
    printf '%-8s %-14s %9s %9s %7s %9s %9s %10s\n' \
        "$_fx" "$_disp" "$_bytes" "$_gz" "$_funcs" "$_inst" "$_run" "$_ck"
}

echo ""
echo "列：bytes = 模块原始字节数；gzip = gzip -9 -n 后字节数；funcs = 模块内函数个数（${OBJDUMP_BIN:-n/a}）"
echo "    inst_ms / run_ms = 实例化 / 调用 guest 入口的耗时中位数（ms；新实例，warmup 2 次不计）"
echo "标签：c6c          = c6c --target=wasm32（默认：整份运行库 lib/rt.c6 链进产物）"
echo "      c6c-nostdlib = c6c --target=wasm32 -nostdlib（不链运行库）"
echo "      clang -O2/-Os= clang --target=wasm32 -nostdlib（不链运行库）"
echo "源码：每个 fixture 只有一份 .c，同一份直接喂 c6c 和 clang（实测 c6c 认 .c 扩展名，"
echo "      所以不存在「两份逐字相同的副本」这种退路——比较的确实是同一份源码）"
echo ""
printf '%-8s %-14s %9s %9s %7s %9s %9s %10s\n' \
    fixture compiler bytes gzip funcs inst_ms run_ms checksum

for fx in $FIXTURES; do
    src="$BENCHDIR/$fx.c"
    if [ ! -f "$src" ]; then
        echo "bench-vs-clang: 缺少 fixture $src"
        exit 2
    fi

    # a) c6c 默认（用户实际拿到的产物：含整份运行库）
    if ! run_to 180 "$C6C" --target=wasm32 -o "$WORK/app.c6c.wasm" "$src" >"$WORK/$fx.a.log" 2>&1 \
        || [ ! -s "$WORK/app.c6c.wasm" ]; then
        echo "FAIL $fx：c6c --target=wasm32 编不过"
        tail -5 "$WORK/$fx.a.log" | sed 's/^/     /'
        exit 1
    fi
    measure "$fx" c6c "c6c" "$WORK/app.c6c.wasm" _start

    # b) c6c 不链运行库（纯代码生成）
    if [ "$NOSTDLIB" = 1 ]; then
        if ! run_to 180 "$C6C" --target=wasm32 -nostdlib -o "$WORK/app.c6c-ns.wasm" "$src" >"$WORK/$fx.b.log" 2>&1 \
            || [ ! -s "$WORK/app.c6c-ns.wasm" ]; then
            echo "FAIL $fx：c6c --target=wasm32 -nostdlib 编不过"
            tail -5 "$WORK/$fx.b.log" | sed 's/^/     /'
            exit 1
        fi
        measure "$fx" c6c-nostdlib "c6c-nostdlib" "$WORK/app.c6c-ns.wasm" _start
    else
        printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
            "$fx" c6c-nostdlib "c6c-nostdlib" n/a n/a n/a n/a n/a n/a >>"$ROWS"
        printf '%-8s %-14s %9s %9s %7s %9s %9s %10s\n' \
            "$fx" "c6c-nostdlib" n/a n/a n/a n/a n/a n/a
    fi

    # c) / d) clang -O2 / -Os（不链运行库）
    for opt in O2 Os; do
        if ! run_to 180 "$CLANG" $CLANG_LDFLAGS --target=wasm32 "-$opt" -nostdlib \
            -Wl,--no-entry -Wl,--export=main -Wl,--strip-all \
            -o "$WORK/app.clang-$opt.wasm" "$src" >"$WORK/$fx.$opt.log" 2>&1 \
            || [ ! -s "$WORK/app.clang-$opt.wasm" ]; then
            echo "FAIL $fx：clang -$opt 编不过"
            tail -5 "$WORK/$fx.$opt.log" | sed 's/^/     /'
            exit 1
        fi
        measure "$fx" "clang-$opt" "clang -$opt" "$WORK/app.clang-$opt.wasm" main
    done

    # 公平性：4 个产物必须同校验和
    got=$(awk -F'|' -v f="$fx" '$1 == f && $9 != "n/a" { print $9 }' "$ROWS" | sort -u)
    n_ck=$(printf '%s\n' "$got" | grep -c . || true)
    if [ "$n_ck" != 1 ]; then
        echo ""
        echo "FAIL $fx：4 个产物的校验和不一致，数字不可比 ——"
        awk -F'|' -v f="$fx" '$1 == f { printf "     %-14s checksum=%s\n", $3, $9 }' "$ROWS"
        exit 1
    fi
    echo "ok   $fx 校验和一致（$(printf '%s' "$got")）"
done

# --- 汇总 ---
awk -F'|' '
function ratio(a, b) {
    if (a !~ /^[0-9]+(\.[0-9]+)?$/ || b !~ /^[0-9]+(\.[0-9]+)?$/ || b + 0 <= 0) return -1;
    return a / b;
}
function fmt(x) { return x < 0 ? "n/a" : sprintf("%.1fx", x); }
function f3(x) { return x < 0 ? "n/a" : sprintf("%.2f", x); }
{
    if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 }
    if ($2 == "c6c") { b[$1] = $4; g[$1] = $5; i[$1] = $7; r[$1] = $8 }
    if ($2 == "c6c-nostdlib") { nb[$1] = $4; ng[$1] = $5; ni[$1] = $7; nr[$1] = $8 }
    if ($2 == "clang-O2") { cb[$1] = $4; cg[$1] = $5; ci[$1] = $7; cr[$1] = $8 }
}
END {
    print "";
    print "汇总 A：c6c 默认 / clang -O2（c6c 的产物含整份运行库；倍数 >1 = c6c 更大/更慢）";
    printf "  %-8s %10s %10s %10s %10s\n", "fixture", "raw", "gzip", "inst", "run";
    for (k = 1; k <= n; k++) {
        f = order[k];
        sr = ratio(b[f], cb[f]); sg = ratio(g[f], cg[f]);
        si = ratio(i[f], ci[f]); srt = ratio(r[f], cr[f]);
        printf "  %-8s %10s %10s %10s %10s\n", f, fmt(sr), fmt(sg), fmt(si), fmt(srt);
        if (sr >= 0) { tr += sr; m1++ }
        if (sg >= 0) { tg += sg }
        if (si >= 0) { ti += si }
        if (srt >= 0) { tt += srt; m2++ }
    }
    printf "  %-8s %10s %10s %10s %10s\n", "平均",
        (m1 > 0 ? sprintf("%.1fx", tr / m1) : "n/a"),
        (m1 > 0 ? sprintf("%.1fx", tg / m1) : "n/a"),
        (m1 > 0 ? sprintf("%.1fx", ti / m1) : "n/a"),
        (m2 > 0 ? sprintf("%.1fx", tt / m2) : "n/a");

    print "";
    print "汇总 B：c6c -nostdlib / clang -O2（两边都不链运行库 —— 这一组才是代码生成质量）";
    printf "  %-8s %10s %10s %10s %10s\n", "fixture", "raw", "gzip", "inst", "run";
    for (k = 1; k <= n; k++) {
        f = order[k];
        sr = ratio(nb[f], cb[f]); sg = ratio(ng[f], cg[f]);
        si = ratio(ni[f], ci[f]); srt = ratio(nr[f], cr[f]);
        printf "  %-8s %10s %10s %10s %10s\n", f, fmt(sr), fmt(sg), fmt(si), fmt(srt);
        if (sr >= 0) { tr2 += sr; m3++ }
        if (sg >= 0) { tg2 += sg }
        if (si >= 0) { ti2 += si }
        if (srt >= 0) { tt2 += srt; m4++ }
    }
    printf "  %-8s %10s %10s %10s %10s\n", "平均",
        (m3 > 0 ? sprintf("%.1fx", tr2 / m3) : "n/a"),
        (m3 > 0 ? sprintf("%.1fx", tg2 / m3) : "n/a"),
        (m3 > 0 ? sprintf("%.1fx", ti2 / m3) : "n/a"),
        (m4 > 0 ? sprintf("%.1fx", tt2 / m4) : "n/a");

    print "";
    print "汇总 C：运行库开销 = c6c 默认 - c6c -nostdlib（这块是整份 lib/rt.c6 链进产物的代价，";
    print "        与代码生成质量无关；它就是 a) 与 b) 的差）";
    printf "  %-8s %12s %12s %12s %10s\n", "fixture", "c6c默认", "-nostdlib", "多出字节", "倍数";
    for (k = 1; k <= n; k++) {
        f = order[k];
        if (b[f] ~ /^[0-9]+$/ && nb[f] ~ /^[0-9]+$/)
            printf "  %-8s %12d %12d %12d %10s\n", f, b[f], nb[f], b[f] - nb[f], f3(ratio(b[f], nb[f]));
        else
            printf "  %-8s %12s %12s %12s %10s\n", f, b[f], nb[f], "n/a", "n/a";
    }
}
' "$ROWS"

echo ""
echo "bench-vs-clang: 4 个产物校验和全部一致，上面的体积/时间数字可以横向比"
echo "bench-vs-clang: 注意：c6c 产物的实例化要付整份运行库（≈500 个函数）的编译开销，"
echo "                clang 产物只有几个函数 —— 这是「整份 rt 链进产物」的直接后果，不是代码生成快慢"
exit 0