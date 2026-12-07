#!/bin/sh
# wasm32 后端对拍：std/**/*.c6 里的 `test "…" { }` 块，native 与 wasm32 各跑一遍。
#
# 口径（和 c6c 自己的 -test 一致）：
#   * 每块一行 PASS/FAIL，收尾一行 `<n> test(s), <m> failure(s)`；
#   * 进程退出码 = 失败块数；
#   * 所以"两边对拍"= 报告的 stdout+stderr 逐字节一致 **且** 退出码一致。
#   * 两边都在编译期就失败（跑不出报告）→ SKIP：前端/平台共同的锅，不是后端差异；
#   * 只有一边失败 → FAIL：这是最能暴露后端的信号；
#   * 已知的 wasm 平台缺口（async/线程/socket/文件系统/终端/epoll…）和 native 侧
#     自己的既有问题按模块名白名单记 SKIP，不计入 FAIL
#     （c6c/tests/wasm/std-parity-skip.txt）；后端算错的**不许**进白名单。
#
#   bash c6c/tests/wasm/std-parity.sh                     # 全量
#   STD_PARITY_FILTER=encoding/ bash …/std-parity.sh      # 只跑路径含该子串的模块
#   STD_PARITY_LIMIT=20 bash …/std-parity.sh              # 只跑前 20 个模块
#   STD_PARITY_PRESET=smoke bash …/std-parity.sh          # 预设子集（CI 用，目标 ≤90s）
#   C6C=./c6c/build/c6c bash …/std-parity.sh              # 指定被测编译器
#   STD_PARITY_KEEP=1 …                                   # 留下 $WORK（失败模块的 .c6wasm/日志）
#
# 预设（STD_PARITY_PRESET）是为了给 CI 一个"快、但跑的仍是真实 std 代码"的信号：
#   smoke —— 把 std/container、std/text、std/encoding、std/data 四类目录**整目录**
#            跑一遍（≈220 个模块），只排除两个单跑就 60s+ 的模块（见下面的
#            SMOKE_EXCLUDE），总预算 ≲90s；这四类目录全跑本身约 2.5min，进不了 CI。
#   预设只换"选哪些模块"，判定与汇总口径一个字不动；与 STD_PARITY_FILTER 同时给
#   时**预设优先**（开头打一行说明）；STD_PARITY_LIMIT 照旧在选中集合上生效。
#   不给该变量时行为与以前完全一样（全量）。
#
# 汇总行：`std-parity: PASS n, FAIL m, SKIP k`；FAIL>0 时退出码非 0。
set -u

here=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$here/../../.." && pwd)
RUNNER="$here/run-c6wasm.mjs"
SKIPFILE="$here/std-parity-skip.txt"
cd "$ROOT" || exit 2

# --- 被测编译器：$C6C 优先；否则按构建目录从新到旧找 ---
if [ -z "${C6C:-}" ]; then
    for c in build-std/c6c build/c6c c6c/build/c6c; do
        if [ -x "$c" ]; then
            C6C=$c
            break
        fi
    done
fi
if [ -z "${C6C:-}" ] || [ ! -x "$C6C" ]; then
    echo "std-parity: 找不到 c6c（先 cmake --build build-std --target c6c，或用 C6C=… 指定）"
    exit 2
fi
case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

for t in node timeout grep diff; do
    if ! command -v "$t" >/dev/null 2>&1; then
        echo "std-parity: 跳过（没有 $t）"
        exit 0
    fi
done
if [ ! -x "$RUNNER" ] && [ ! -f "$RUNNER" ]; then
    echo "std-parity: 跳过（没有 $RUNNER）"
    exit 0
fi

# 自带运行时与头文件：和 cmake 跑 c6c 的口径一致。头文件跟着运行时所在的那棵树走
# （C6C_RT=<x>/lib/rt.c6 → 头文件 <x>/include），这样换一份快照编译器也能整套隔离。
RUNTIME=${C6C_RT:-}
if [ -z "$RUNTIME" ] && [ -f "$ROOT/c6c/lib/rt.c6" ]; then
    RUNTIME="$ROOT/c6c/lib/rt.c6"
fi
if [ -n "$RUNTIME" ]; then
    [ -n "${C6C_RT:-}" ] || export C6C_RT="$RUNTIME"
    INCTREE=$(cd "$(dirname "$RUNTIME")/.." 2>/dev/null && pwd)
else
    INCTREE="$ROOT/c6c"
fi
INC="-I $ROOT"
[ -n "$INCTREE" ] && [ -d "$INCTREE/include" ] && INC="$INC -I $INCTREE/include"

FILTER=${STD_PARITY_FILTER:-}
LIMIT=${STD_PARITY_LIMIT:-}
case "$LIMIT" in
'' | *[!0-9]*)
    LIMIT=''
    ;;
esac
TIMEOUT=${STD_PARITY_TIMEOUT:-60}
GAP_TIMEOUT=${STD_PARITY_GAP_TIMEOUT:-15}

# --- 预设子集：只换"选哪些模块"的匹配模式集合，判定/汇总完全复用下面的逻辑 ---
# smoke：把 std/{container,text,encoding,data} 四类目录整目录跑一遍（≈220 个模块，
# 本机 ~50s），再排除两个单跑就 60s+ 的模块，才压得进 CI 的 ≲90s 预算：
#   std/container/chan.c6  跨线程通道，native 侧一直等到 gap 超时
#   std/data/stl.c6        STL 用例本身慢，native/wasm 各 40s+
# 模式还是 STD_PARITY_FILTER 那套"路径子串，任一命中即选"。
SMOKE_FILTERS='std/container/ std/text/ std/encoding/ std/data/'
SMOKE_EXCLUDE='std/container/chan.c6 std/data/stl.c6'
PRESET=${STD_PARITY_PRESET:-}
# 过滤模式集合：默认就是 $FILTER 一个；任一模式命中即选中，空集合 = 全选。
FILTERS=$FILTER
EXCLUDE=''
case "$PRESET" in
'') ;;
smoke)
    FILTERS=$SMOKE_FILTERS
    EXCLUDE=$SMOKE_EXCLUDE
    if [ -n "$FILTER" ]; then
        echo "std-parity: 预设 smoke 优先，忽略 STD_PARITY_FILTER='$FILTER'"
    fi
    echo "std-parity: 预设 smoke：std/{container,text,encoding,data} 四类（排除 chan/stl 两个慢模块）"
    ;;
*)
    echo "std-parity: 未知 STD_PARITY_PRESET='$PRESET'（可选：smoke）"
    exit 2
    ;;
esac

# 路径子串匹配：命中任一过滤模式就选、再排除 $EXCLUDE 里的；没有模式时全选
# （= 原来的 FILTER='' 语义）。
selected() {
    for pat in $EXCLUDE; do
        case "$1" in
        *"$pat"*) return 1 ;;
        esac
    done
    [ -n "$FILTERS" ] || return 0
    for pat in $FILTERS; do
        case "$1" in
        *"$pat"*) return 0 ;;
        esac
    done
    return 1
}

WORK=$(mktemp -d)
if [ -n "${STD_PARITY_KEEP:-}" ]; then
    echo "std-parity: 工作目录 $WORK"
else
    trap 'rm -rf "$WORK"' EXIT
fi
mkdir -p "$WORK/tmp"
TMPDIR="$WORK/tmp"
export TMPDIR

# --- 已知平台缺口白名单：每行 `<模块路径子串>|<原因>`，# 开头是注释 ---
GAPS=''
if [ -f "$SKIPFILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
        '' | '#'*) continue ;;
        esac
        GAPS="$GAPS$line
"
    done <"$SKIPFILE"
fi

# 按路径子串查白名单；命中就打印原因（用 here-doc 的 while，别用管道——
# 管子会把 return 关进子 shell）。
gap_reason() {
    [ -n "$GAPS" ] || return 1
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        pat=${line%%|*}
        reason=${line#*|}
        case "$1" in
        *"$pat"*)
            printf '%s' "$reason"
            return 0
            ;;
        esac
    done <<EOF
$GAPS
EOF
    return 1
}

# 后端自己报的"这条构造我不做"（编译期）：算已知平台缺口，不是算错。
# 只认**明确说"不支持"**的那几条；`未定义的符号` 之类是链接期缺陷，要算 FAIL。
gap_signature() {
    [ -f "$1" ] || return 1
    grep -qE 'wasm32 后端不支持 op|wasm32: async|不支持 async 任务体|该后端未实现|wasm32: 间接调用|超过上限' "$1"
}

# native 是否真跑出了报告（编译期就挂掉时没有收尾行）
ran_report() {
    [ -f "$1" ] && grep -qE '^[0-9]+ test\(s\), [0-9]+ failure\(s\)$' "$1"
}

# 报告里的失败块数（没跑出报告时返回 0，只用于统计 native 既有失败）
fail_count() {
    sed -nE 's/^[0-9]+ test\(s\), ([0-9]+) failure\(s\)$/\1/p' "$1" 2>/dev/null | tail -1
}

pass=0
fail=0
skip=0
native_failing=''
failed=''
skipped=''
n=0

mods=$(grep -rl '^test "' std --include='*.c6' | sort)
if [ -z "$mods" ]; then
    echo "std-parity: 跳过（std/ 里没有 test 块）"
    exit 0
fi

# 预设的目录是写死的：目录改名/搬走后不能悄悄少跑，直接报错让人来改预设。
if [ -n "$PRESET" ]; then
    missing=''
    for pat in $FILTERS; do
        case "$mods" in
        *"$pat"*) ;;
        *) missing="$missing $pat" ;;
        esac
    done
    if [ -n "$missing" ]; then
        echo "std-parity: 预设 $PRESET 里这些模式在 std/ 下一个模块都没选中（目录改名了？改 SMOKE_FILTERS）：$missing"
        exit 2
    fi
fi

for mod in $mods; do
    selected "$mod" || continue
    if [ -n "$LIMIT" ] && [ "$n" -ge "$LIMIT" ]; then
        break
    fi
    n=$((n + 1))

    nat="$WORK/nat.txt"
    wbuild="$WORK/wbuild.txt"
    wout="$WORK/wasm.txt"
    wasm="$WORK/app.c6wasm"
    rm -f "$nat" "$wbuild" "$wout" "$wasm"

    # 白名单里的模块（已知平台缺口）跑短超时：它们常常是"等 futex/等 socket"
    # 那种真挂死，没必要每次都烧满 60 秒；真修好了照样能跑出报告。
    known_gap=''
    if gap_reason "$mod" >/dev/null; then
        known_gap=1
        wt=$GAP_TIMEOUT
    else
        wt=$TIMEOUT
    fi

    # --- 1. native：-test 编完就地跑，报告和退出码一起收 ---
    timeout "$wt" "$C6C" $INC -test "$mod" >"$nat" 2>&1
    nrc=$?
    nat_ran=0
    ran_report "$nat" && nat_ran=1
    # 编过了但没跑到收尾行 = 跑到一半挂/超时（和"根本没编出来"不是一回事）
    nat_started=0
    grep -qE '^(PASS|FAIL): ' "$nat" && nat_started=1
    if [ "$nat_ran" = 1 ]; then
        nf=$(fail_count "$nat")
        [ "${nf:-0}" != 0 ] && native_failing="$native_failing $mod($nf)"
    fi

    # --- 2. wasm32：只写模块不执行，报告由 node 跑出来 ---
    timeout "$wt" "$C6C" $INC --target=wasm32 -test -o "$wasm" "$mod" >"$wbuild" 2>&1
    wrc=$?
    w_ok=0
    if [ "$wrc" = 0 ] && [ -s "$wasm" ]; then
        timeout "$wt" node "$RUNNER" "$wasm" >"$wout" 2>&1
        wrc=$?
        w_ok=1
    fi
    wasm_ran=0
    ran_report "$wout" && wasm_ran=1

    # --- 3. 判定 ---
    if [ "$nat_ran" = 0 ] && [ "$w_ok" = 0 ] && [ "$nat_started" = 0 ]; then
        skip=$((skip + 1))
        skipped="$skipped $mod"
        echo "SKIP $mod：两边都没跑出报告（编译期失败或超时）"
        continue
    fi

    if [ "$nat_ran" != "$wasm_ran" ] || ! cmp -s "$nat" "$wout" || [ "$nrc" != "$wrc" ]; then
        reason=''
        if [ "$nat_ran" = 1 ] && [ "$w_ok" = 0 ]; then
            reason="native 正常跑完，wasm 这条编不过（rc=$wrc）"
        elif [ "$nat_started" = 1 ] && [ "$w_ok" = 0 ]; then
            reason="native 编过了、跑到一半挂了（rc=$nrc），wasm 这条编不过（rc=$wrc）"
        elif [ "$nrc" = 124 ]; then
            reason="native 超时（${wt}s）"
        elif [ "$wrc" = 124 ]; then
            reason="wasm 挂死（超时 ${wt}s）"
        elif [ "$nat_ran" = 0 ] && [ "$wasm_ran" = 1 ]; then
            reason="native 自己挂了（rc=$nrc）而 wasm 跑完了 —— native 侧既有问题，别追"
        elif [ "$nat_ran" = 0 ] && [ "$w_ok" = 1 ] && [ "$wasm_ran" = 0 ]; then
            reason="两边都没送完报告（native rc=$nrc / wasm rc=$wrc）"
        elif [ "$w_ok" = 0 ]; then
            reason="wasm 编译期失败（rc=$wrc）"
        elif [ "$wasm_ran" = 0 ]; then
            reason="wasm 没跑出报告（rc=$wrc，trap/结构错误）"
        else
            reason="文本或退出码不一致（native rc=$nrc / wasm rc=$wrc）"
        fi
        # 已知平台缺口：不算后端缺陷
        if [ -n "$known_gap" ]; then
            skip=$((skip + 1))
            skipped="$skipped $mod"
            echo "SKIP $mod：$(gap_reason "$mod")（$reason）"
            continue
        fi
        if [ "$w_ok" = 0 ] && gap_signature "$wbuild"; then
            skip=$((skip + 1))
            skipped="$skipped $mod"
            echo "SKIP $mod：后端明说不支持的构造（$reason）"
            continue
        fi
        fail=$((fail + 1))
        failed="$failed $mod"
        echo "FAIL $mod：$reason"
        if [ "$nat_ran" = 1 ] && [ "$wasm_ran" = 1 ]; then
            diff -u "$nat" "$wout" | sed -n '3,14p' | sed 's/^/     /'
        else
            # 一边给不出报告：把它的尾巴摊开（分叉/崩的地方都在最后）
            src=$nat
            [ "$w_ok" = 0 ] && src=$wbuild
            [ "$wasm_ran" = 0 ] && [ "$w_ok" = 1 ] && src=$wout
            tail -6 "$src" | sed 's/^/     /'
            # native 已经跑起来又挂掉的那种，两边的尾巴都值得看
            if [ "$nat_started" = 1 ] && [ "$w_ok" = 0 ]; then
                echo "     [native 最后两行]"
                tail -2 "$nat" | sed 's/^/     /'
            fi
        fi
        continue
    fi

    pass=$((pass + 1))
    echo "ok   $mod"
done

echo "std-parity: PASS $pass, FAIL $fail, SKIP $skip"
if [ "$n" = 0 ]; then
    if [ -n "$PRESET" ]; then
        echo "std-parity: 一个模块都没选中（STD_PARITY_PRESET='$PRESET'）"
    else
        echo "std-parity: 一个模块都没选中（STD_PARITY_FILTER='${FILTER}'？）"
    fi
fi
[ -n "$failed" ] && echo "std-parity: FAILED$failed"
[ -n "$skipped" ] && echo "std-parity: SKIPPED$skipped"
[ -n "$native_failing" ] && echo "std-parity: native 自己就有失败块（对拍仍算过）$native_failing"
[ "$fail" -eq 0 ]