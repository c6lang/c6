#!/bin/sh
# c99-c6.sh —— tests/ 全语料走 public C99 单文件后端（c6c --emit-c --single-c）门禁。
#
# 覆盖（与 tests/run-tests.sh 的 C99 分支同口径，被测编译器换成本仓库 public c6c）：
#   1) tests/*.c6 51 份：-test + 同名 tests/tu/<name>.c6（存在才带）→ emit rc0
#      → 严格 cc → 跑 → 末行必须是 `, 0 failure(s)$`；
#   2) tests/c6ext/*.c6 3 份：后缀自测（.c6 自己开启扩展，不加语言旗子）；run-tests
#      的 build_test_exe 同样走 -test（test 块靠它跑出 PASS/计数），带同名 tu
#      （c6mod 有；basic/pick 没有）与 -I tests -I .；
#   3) tests/exit/*.c6 4 份：按 // EXIT n 比退出码；go_join 另钉 stderr 的
#      `defer ran` / `worker ran` 两行；
#   4) tests/abi/*.c6 7 份：c6 侧生成 C + 同名 _plain.c 各自严格编译成 .o 后链接，
#      比对 // EXIT n；
#   5) tests/c99/*.c6 6 份：emit rc0 且 stderr 为空（同 run-tests：合法源码不许带
#      诊断噪声）、严格 cc、比 // EXIT（默认 0）与 // OUTPUT 子串；generic.c6 的
#      `// OUTPUT 14` 是已知陈旧测试注释（C99 与 native 实测都是 7），门禁显式
#      记账：按 native 实测核对整段 stdout 与末行 7，不改 tests 源码；
#   6) tests/errors/*.c6 40 份：正常路径（无 -D，带同名 tu 与 // FLAGS）emit rc0
#      且 stderr 为空、严格 cc、跑 rc0；3 个 EXPECT-C99 片段（共 4 行：
#      foreach:test_vla、slice:test_vla_source、module_import:test_unknown_member_call）
#      按 -D<frag> 发射/编译并核对诊断文本（emit 失败或 cc 失败都算“报错”）。
#   7) tests/errors/*.c6 普通 `// EXPECT`（未覆写部分）阻塞逐条复核：普通 EXPECT
#      共 321 行/40 文件，其中 4 行/3 片段被 EXPECT-C99 覆写，未覆写 317 行/316
#      片段；其中 `gc_cycle_cross_tu:cycle_cross` 是 NATIVE-ONLY 1 行/1 片段
#      （显式记 skip），其余 316 行/315 片段逐片段 -D<frag> 发射，要求 rc!=0、
#      无产物、该片段全部 EXPECT 英文诊断全文命中。
#   8) examples/freestanding_{fstr,go,noos}.c6 3 份：无 main 但定义 `_start` 的
#      宿主运行适配。public `--emit-c --single-c` 把用户 `_start` 改名
#      `c6_freestanding_start` 并合成 `int32_t main(void)` 包装，严格 cc 正常
#      走宿主 crt/libc 启动：fstr 精确比对 4 行 stdout 且 rc0；go 依赖宿主
#      pthread 真并发，三条输出齐全且 rc0；noos 全部断言通过走 ud2 的 SIGILL
#      （rc132，stdout 空；若 rc139=SIGSEGV 表示断言失败，直接红；信号终止时
#      shell/timeout 可能把 SIGILL 提示写进 stderr，故只钉 stdout 空）。
#
# 口径：
#   * 严格 cc：-std=c99 -pedantic -Wall -Wextra -Werror -pthread（与 run-tests
#     的 C99FLAGS 一致；-Werror 下编过即零告警）；
#   * 发射/严格编译单条上限 TMO=120s，运行上限 RUN_TMO=60s，一律 timeout -k 5；
#   * 语料集合计数写死（51/3/4/7/6/40，freestanding 示例 3，EXPECT-C99 3 片段/4 行，
#     普通 EXPECT 321 行/40 文件 = 覆写 4 行/3 片段 + 未覆写 317 行/316 片段，其中
#     NATIVE-ONLY 1 行/1 片段），缩账直接红；
#   * 不静默跳过：每份语料 + 每个 EXPECT-C99 片段 + 每个普通未覆写片段 + 每份
#     freestanding 示例各有一个 ok/FAIL 条目（NATIVE-ONLY 1 片段显式记 skip，不伪装 PASS）；
#   * 退出码：0 = 全绿；1 = 有红；2 = 环境/语料集合不对。
#
# 跑法（工作目录随意；CMake target c99c6 注入 C6C/CC）：
#   C6C=$PWD/c6c/build/c6c CC=gcc sh c6c/tests/c99-c6.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=${ROOT:-$HERE/../..}
C6C=${C6C:-$ROOT/c6c/build/c6c}
CC=${CC:-cc}
TMO=${TMO:-120}
RUN_TMO=${RUN_TMO:-60}
SCC="-std=c99 -pedantic -Wall -Wextra -Werror -pthread"

if [ ! -x "$C6C" ]; then
    echo "c99-c6: 找不到可执行的 c6c：$C6C" >&2
    exit 2
fi
if ! command -v "$CC" >/dev/null 2>&1; then
    echo "c99-c6: 找不到系统 C 编译器 $CC" >&2
    exit 2
fi
if [ ! -d "$ROOT/tests" ] || [ ! -d "$ROOT/tests/c6ext" ] || [ ! -d "$ROOT/tests/errors" ]; then
    echo "c99-c6: 语料目录不齐（ROOT=$ROOT）" >&2
    exit 2
fi
if ! "$C6C" --help 2>&1 | grep -q -- '--emit-c'; then
    echo "c99-c6: $C6C 不支持 --emit-c（先重建 c6c）" >&2
    exit 2
fi

# 语料集合计数写死，避免通配缩账后「全绿」变假。
count_bad=0
check_glob() {
    cg_label=$1
    cg_want=$2
    shift 2
    cg_n=$#
    if [ "$cg_n" -eq 1 ] && [ ! -e "$1" ]; then
        cg_n=0
    fi
    if [ "$cg_n" -ne "$cg_want" ]; then
        echo "c99-c6: $cg_label 应为 $cg_want 份，实际 $cg_n 份" >&2
        count_bad=$((count_bad + 1))
    fi
}
check_glob "tests/*.c6" 51 "$ROOT"/tests/*.c6
check_glob "tests/c6ext/*.c6" 3 "$ROOT"/tests/c6ext/*.c6
check_glob "tests/exit/*.c6" 4 "$ROOT"/tests/exit/*.c6
check_glob "tests/abi/*.c6" 7 "$ROOT"/tests/abi/*.c6
check_glob "tests/c99/*.c6" 6 "$ROOT"/tests/c99/*.c6
check_glob "tests/errors/*.c6" 40 "$ROOT"/tests/errors/*.c6
check_glob "examples/freestanding_*.c6" 3 "$ROOT"/examples/freestanding_*.c6
if [ "$count_bad" -ne 0 ]; then
    echo "c99-c6: 语料集合计数不对（$count_bad 项），退出 2" >&2
    exit 2
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-c99c6.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT INT TERM
start=$(date +%s)

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

# ---- 1. tests/*.c6：-test 跑 test 块（同名 tu 一并编译）----
top_ok=0
top_bad=0
for src in "$ROOT"/tests/*.c6; do
    name=$(basename "$src" .c6)
    set -- "$src"
    tu="$ROOT/tests/tu/$name.c6"
    [ -e "$tu" ] && set -- "$src" "$tu"
    c="$W/top-$name.c"
    elog="$W/top-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c -test \
        -I "$ROOT/tests" -I "$ROOT" -o "$c" "$@" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="发射诊断非空：$(head -1 "$elog")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -o "$W/top-$name.bin" "$c" >"$W/top-$name.cc" 2>&1; then
        detail="严格 cc 编不过：$(head -1 "$W/top-$name.cc")"
    else
        timeout -k 5 "$RUN_TMO" "$W/top-$name.bin" \
            >"$W/top-$name.out" 2>"$W/top-$name.err"
        rrc=$?
        tail=$(tail -n 1 "$W/top-$name.out")
        if [ "$rrc" -ne 0 ]; then
            detail="运行 rc=$rrc；$(head -1 "$W/top-$name.err")"
        elif ! printf '%s\n' "$tail" | grep -q ', 0 failure(s)$'; then
            detail="末行不是 ', 0 failure(s)$'：[$tail]"
        fi
    fi
    if [ -z "$detail" ]; then
        top_ok=$((top_ok + 1))
        ok "tests/$name: $tail"
    else
        top_bad=$((top_bad + 1))
        bad "tests/$name" "$detail"
    fi
done

# ---- 2. tests/c6ext/*.c6：后缀自测（-test 同 run-tests 的 build_test_exe）----
ext_ok=0
ext_bad=0
for src in "$ROOT"/tests/c6ext/*.c6; do
    name=$(basename "$src" .c6)
    set -- "$src"
    tu="$ROOT/tests/tu/$name.c6"
    [ -e "$tu" ] && set -- "$src" "$tu"
    c="$W/ext-$name.c"
    elog="$W/ext-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c -test \
        -I "$ROOT/tests" -I "$ROOT" -o "$c" "$@" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="发射诊断非空：$(head -1 "$elog")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -o "$W/ext-$name.bin" "$c" >"$W/ext-$name.cc" 2>&1; then
        detail="严格 cc 编不过：$(head -1 "$W/ext-$name.cc")"
    else
        timeout -k 5 "$RUN_TMO" "$W/ext-$name.bin" \
            >"$W/ext-$name.out" 2>"$W/ext-$name.err"
        rrc=$?
        tail=$(tail -n 1 "$W/ext-$name.out")
        if [ "$rrc" -ne 0 ]; then
            detail="运行 rc=$rrc；$(head -1 "$W/ext-$name.err")"
        elif ! printf '%s\n' "$tail" | grep -q ', 0 failure(s)$'; then
            detail="末行不是 ', 0 failure(s)$'：[$tail]"
        fi
    fi
    if [ -z "$detail" ]; then
        ext_ok=$((ext_ok + 1))
        ok "c6ext/$name: $tail"
    else
        ext_bad=$((ext_bad + 1))
        bad "c6ext/$name" "$detail"
    fi
done

# ---- 3. tests/exit/*.c6：退出码 ----
exit_ok=0
exit_bad=0
for src in "$ROOT"/tests/exit/*.c6; do
    name=$(basename "$src" .c6)
    want=$(sed -n 's,^// *EXIT *\([0-9][0-9]*\)$,\1,p' "$src" | head -n 1)
    if [ -z "$want" ]; then
        exit_bad=$((exit_bad + 1))
        bad "exit/$name" "缺少 '// EXIT <n>' 注释"
        continue
    fi
    c="$W/exit-$name.c"
    elog="$W/exit-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
        -I "$ROOT/tests" -I "$ROOT" -o "$c" "$src" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="发射诊断非空：$(head -1 "$elog")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -o "$W/exit-$name.bin" "$c" >"$W/exit-$name.cc" 2>&1; then
        detail="严格 cc 编不过：$(head -1 "$W/exit-$name.cc")"
    else
        timeout -k 5 "$RUN_TMO" "$W/exit-$name.bin" \
            >"$W/exit-$name.out" 2>"$W/exit-$name.err"
        got=$?
        if [ "$got" != "$want" ]; then
            detail="退出码 $got，期望 $want"
        elif [ "$name" = go_join ]; then
            if ! grep -qF 'defer ran' "$W/exit-$name.err" \
                || ! grep -qF 'worker ran' "$W/exit-$name.err"; then
                detail="go_join stderr 缺 defer ran / worker ran：$(head -2 "$W/exit-$name.err" | tr '\n' '|')"
            fi
        fi
    fi
    if [ -z "$detail" ]; then
        exit_ok=$((exit_ok + 1))
        if [ "$name" = go_join ]; then
            ok "exit/$name: 退出码 $got + stderr defer ran/worker ran"
        else
            ok "exit/$name: 退出码 $got"
        fi
    else
        exit_bad=$((exit_bad + 1))
        bad "exit/$name" "$detail"
    fi
done

# ---- 4. tests/abi/*.c6：c6 侧 + _plain.c 分别严格编译再链接 ----
abi_ok=0
abi_bad=0
for src in "$ROOT"/tests/abi/*.c6; do
    name=$(basename "$src" .c6)
    plain="${src%.c6}_plain.c"
    if [ ! -f "$plain" ]; then
        abi_bad=$((abi_bad + 1))
        bad "abi/$name" "缺少纯 C 对侧 $(basename "$plain")"
        continue
    fi
    want=$(sed -n 's,^// *EXIT *\([0-9][0-9]*\)$,\1,p' "$src" | head -n 1)
    if [ -z "$want" ]; then
        abi_bad=$((abi_bad + 1))
        bad "abi/$name" "缺少 '// EXIT <n>' 注释"
        continue
    fi
    c="$W/abi-$name.c"
    elog="$W/abi-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
        -I "$ROOT/tests" -I "$ROOT" -o "$c" "$src" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="发射诊断非空：$(head -1 "$elog")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -c -o "$W/abi-$name.o" "$c" >"$W/abi-$name.cc" 2>&1; then
        detail="c6 侧严格 cc 编不过：$(head -1 "$W/abi-$name.cc")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC \
            -c -o "$W/abi-$name-plain.o" "$plain" >"$W/abi-$name.pcc" 2>&1; then
        detail="纯 C 侧严格 cc 编不过：$(head -1 "$W/abi-$name.pcc")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC \
            -o "$W/abi-$name.bin" "$W/abi-$name.o" "$W/abi-$name-plain.o" \
            >"$W/abi-$name.link" 2>&1; then
        detail="链接失败：$(head -1 "$W/abi-$name.link")"
    else
        timeout -k 5 "$RUN_TMO" "$W/abi-$name.bin" \
            >"$W/abi-$name.out" 2>"$W/abi-$name.err"
        got=$?
        if [ "$got" != "$want" ]; then
            detail="退出码 $got，期望 $want"
        fi
    fi
    if [ -z "$detail" ]; then
        abi_ok=$((abi_ok + 1))
        ok "abi/$name: 退出码 $got（c6 C + _plain.c 各自严格编译后链接）"
    else
        abi_bad=$((abi_bad + 1))
        bad "abi/$name" "$detail"
    fi
done

# ---- 5. tests/c99/*.c6：EXIT + OUTPUT（generic 陈旧注释显式记账）----
c99_ok=0
c99_bad=0
c99_known_drift=0
for src in "$ROOT"/tests/c99/*.c6; do
    name=$(basename "$src" .c6)
    want=$(sed -n 's,^// *EXIT *\([0-9][0-9]*\)$,\1,p' "$src" | head -n 1)
    [ -n "$want" ] || want=0
    c="$W/c99-$name.c"
    elog="$W/c99-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
        -I "$ROOT/tests" -I "$ROOT" -o "$c" "$src" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="生成 C 时有诊断输出：$(head -1 "$elog")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -o "$W/c99-$name.bin" "$c" >"$W/c99-$name.cc" 2>&1; then
        detail="严格 cc 编不过：$(head -1 "$W/c99-$name.cc")"
    else
        timeout -k 5 "$RUN_TMO" "$W/c99-$name.bin" \
            >"$W/c99-$name.out" 2>"$W/c99-$name.err"
        got=$?
        miss=""
        if [ "$got" != "$want" ]; then
            miss="rc=$got want=$want"
        fi
        grep '^// *OUTPUT' "$src" >"$W/c99-$name.outl"
        while IFS= read -r line; do
            [ -z "$line" ] && continue
            val=$(printf '%s\n' "$line" | sed 's,^// *OUTPUT *,,')
            [ -z "$val" ] && continue
            if [ "$name" = generic ] && [ "$val" = 14 ]; then
                # 已知陈旧注释：tests/c99/generic.c6 写 OUTPUT 14，实际与 native
                # 都是末行 7；不改 tests 源码，按实测 7 + native 整段 stdout 对齐核对。
                c99_known_drift=$((c99_known_drift + 1))
                if ! printf '%s\n' "$(cat "$W/c99-$name.out")" \
                        | grep -qxF '7'; then
                    miss="$miss 已知 OUTPUT 14 的实测末行 7 缺失"
                fi
                continue
            fi
            if ! printf '%s\n' "$(cat "$W/c99-$name.out")" \
                    | grep -qF -- "$val"; then
                miss="$miss 缺输出[$val]"
            fi
        done <"$W/c99-$name.outl"
        if [ "$name" = generic ]; then
            if timeout -k 5 "$TMO" "$C6C" -I "$ROOT/tests" -I "$ROOT" \
                    -o "$W/c99-$name.nat" "$src" >"$W/c99-$name.nlog" 2>&1 \
                && timeout -k 5 "$RUN_TMO" "$W/c99-$name.nat" \
                    >"$W/c99-$name.natout" 2>"$W/c99-$name.naterr"; then
                nrc=$?
                if [ "$nrc" != "$got" ]; then
                    miss="$miss native rc=$nrc != C99 rc=$got"
                elif ! cmp -s "$W/c99-$name.out" "$W/c99-$name.natout"; then
                    miss="$miss native stdout 与 C99 不一致"
                fi
            else
                miss="$miss native 对照编不过/跑不了"
            fi
        fi
        if [ -n "$miss" ]; then
            detail="$miss；stdout=[$(cat "$W/c99-$name.out" | tr '\n' '|')]"
        fi
    fi
    if [ -z "$detail" ]; then
        c99_ok=$((c99_ok + 1))
        if [ "$name" = generic ]; then
            ok "tests/c99/$name: 退出码 $got（已知注释 OUTPUT 14 陈旧，实测 7 与 native 逐字一致）"
        else
            ok "tests/c99/$name: 退出码 $got + OUTPUT 全部命中"
        fi
    else
        c99_bad=$((c99_bad + 1))
        bad "tests/c99/$name" "$detail"
    fi
done

# ---- 6. tests/errors/*.c6 正常路径 + EXPECT-C99 片段 ----
err_ok=0
err_bad=0
for src in "$ROOT"/tests/errors/*.c6; do
    name=$(basename "$src" .c6)
    eflags=$(sed -n 's,^// *FLAGS *\(.*\)$,\1,p' "$src")
    set -- "$src"
    tu="$ROOT/tests/tu/$name.c6"
    [ -e "$tu" ] && set -- "$src" "$tu"
    c="$W/err-$name.c"
    elog="$W/err-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
        -I "$ROOT/tests" -I "$ROOT" $eflags -o "$c" "$@" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="正常路径发射诊断非空：$(head -1 "$elog")"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -o "$W/err-$name.bin" "$c" >"$W/err-$name.cc" 2>&1; then
        detail="正常路径严格 cc 编不过：$(head -1 "$W/err-$name.cc")"
    else
        timeout -k 5 "$RUN_TMO" "$W/err-$name.bin" \
            >"$W/err-$name.out" 2>"$W/err-$name.err"
        rrc=$?
        if [ "$rrc" -ne 0 ]; then
            detail="正常路径运行 rc=$rrc；$(head -1 "$W/err-$name.err")"
        fi
    fi
    if [ -z "$detail" ]; then
        err_ok=$((err_ok + 1))
        ok "errors/$name: 正常路径 emit+严格cc+运行 rc=0"
    else
        err_bad=$((err_bad + 1))
        bad "errors/$name" "$detail"
    fi
done

# EXPECT-C99 片段计数先钉死：3 片段 / 4 行。
expc99_lines=0
for src in "$ROOT"/tests/errors/*.c6; do
    nl=$(grep -c '^// *EXPECT-C99 ' "$src" || true)
    expc99_lines=$((expc99_lines + nl))
done
if [ "$expc99_lines" -ne 4 ]; then
    echo "c99-c6: EXPECT-C99 行数应为 4，实际 $expc99_lines，退出 2" >&2
    exit 2
fi

exp_ok=0
exp_bad=0
exp_frags=0
for src in "$ROOT"/tests/errors/*.c6; do
    name=$(basename "$src" .c6)
    grep -q '^// *EXPECT-C99 ' "$src" || continue
    sed -n 's,^// *EXPECT-C99 *\([A-Za-z0-9_]*\): *\(.*\)$,\1\t\2,p' "$src" \
        >"$W/c99exp-$name.tsv"
    cut -f1 "$W/c99exp-$name.tsv" | awk '!seen[$0]++' \
        >"$W/c99exp-$name.frags"
    eflags=$(sed -n 's,^// *FLAGS *\(.*\)$,\1,p' "$src")
    set -- "$src"
    tu="$ROOT/tests/tu/$name.c6"
    [ -e "$tu" ] && set -- "$src" "$tu"
    while IFS= read -r frag; do
        [ -z "$frag" ] && continue
        exp_frags=$((exp_frags + 1))
        c="$W/diag-$name-$frag.c"
        log="$W/diag-$name-$frag.log"
        rm -f "$c" "$log"
        timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
            -I "$ROOT/tests" -I "$ROOT" $eflags -D"$frag" \
            -o "$c" "$@" >"$log" 2>&1
        erc=$?
        detail=""
        if [ "$erc" -eq 0 ]; then
            if [ -s "$c" ]; then
                timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
                    -o "$W/diag-$name-$frag.bin" "$c" >>"$log" 2>&1
                crc=$?
                if [ "$crc" -eq 0 ]; then
                    detail="-D$frag：emit rc=0 且 cc rc=0（没有报错）"
                fi
            else
                detail="-D$frag：emit rc=0 但未落产物"
            fi
        fi
        if [ -z "$detail" ]; then
            awk -F'\t' -v f="$frag" \
                '$1 == f { print substr($0, length($1) + 2) }' \
                "$W/c99exp-$name.tsv" >"$W/diag-$name-$frag.exp"
            : >"$W/diag-$name-$frag.missing"
            while IFS= read -r wantline; do
                [ -z "$wantline" ] && continue
                if ! grep -qF -- "$wantline" "$log"; then
                    printf '缺诊断: %s\n' "$wantline" \
                        >>"$W/diag-$name-$frag.missing"
                fi
            done <"$W/diag-$name-$frag.exp"
            if [ -s "$W/diag-$name-$frag.missing" ]; then
                detail="$(cat "$W/diag-$name-$frag.missing" | tr '\n' ';') 日志=[$(head -4 "$log" | tr '\n' '|')]"
            fi
        fi
        if [ -z "$detail" ]; then
            exp_ok=$((exp_ok + 1))
            ok "errors/$name:$frag: EXPECT-C99 报错且诊断全文命中"
        else
            exp_bad=$((exp_bad + 1))
            bad "errors/$name:$frag" "$detail"
        fi
    done <"$W/c99exp-$name.frags"
done
if [ "$exp_frags" -ne 3 ]; then
    echo "c99-c6: EXPECT-C99 片段数应为 3，实际 $exp_frags，退出 2" >&2
    exit 2
fi

# 普通 EXPECT 逐条复核（阻塞）：321 行普通 EXPECT 中，4 行/3 片段被
# EXPECT-C99 覆写（上面已核对）；剩余 317 行/316 片段中 1 行/1 片段是
# NATIVE-ONLY（C99 不链接，显式记 skip），其余 316 行/315 片段逐条核对。
# 先把最终事实钉死，任何缩账/漂移直接 exit 2。
ord_total=0
ord_files=0
over_lines=0
over_frags=0
ord_unover_lines=0
ord_unover_frags=0
nat_lines=0
nat_frags=0
for src in "$ROOT"/tests/errors/*.c6; do
    name=$(basename "$src" .c6)
    sed -n 's,^// *EXPECT-C99 *\([A-Za-z0-9_]*\):.*$,\1,p' "$src" \
        >"$W/expc99-frags-$name"
    sed -n 's,^// *NATIVE-ONLY *\([A-Za-z0-9_]*\).*$,\1,p' "$src" \
        >"$W/nativeonly-$name"
    sed -n 's,^// *EXPECT *\([A-Za-z0-9_]*\): *\(.*\)$,\1\t\2,p' "$src" \
        >"$W/expall-$name.tsv"
    counts=$(awk -F'\t' -v tf="$W/expc99-frags-$name" -v nf="$W/nativeonly-$name" '
        BEGIN {
            while ((getline l < tf) > 0) if (l != "") c99[l] = 1
            while ((getline l < nf) > 0) if (l != "") nat[l] = 1
        }
        {
            total++
            f = $1
            if (f in c99) { ov++; ovf[f] = 1 }
            else {
                un++; unf[f] = 1
                if (f in nat) { nl++; natf[f] = 1 }
            }
        }
        END {
            for (f in ovf) no++
            for (f in unf) nu++
            for (f in natf) nn++
            printf "%d %d %d %d %d %d %d\n", total + 0, ov + 0, no + 0,
                   un + 0, nu + 0, nl + 0, nn + 0
        }
    ' "$W/expall-$name.tsv")
    set -- $counts
    [ "$1" -gt 0 ] && ord_files=$((ord_files + 1))
    ord_total=$((ord_total + $1))
    over_lines=$((over_lines + $2))
    over_frags=$((over_frags + $3))
    ord_unover_lines=$((ord_unover_lines + $4))
    ord_unover_frags=$((ord_unover_frags + $5))
    nat_lines=$((nat_lines + $6))
    nat_frags=$((nat_frags + $7))
done
if [ "$ord_total" -ne 321 ] || [ "$ord_files" -ne 40 ] \
    || [ "$over_lines" -ne 4 ] || [ "$over_frags" -ne 3 ] \
    || [ "$ord_unover_lines" -ne 317 ] || [ "$ord_unover_frags" -ne 316 ] \
    || [ "$nat_lines" -ne 1 ] || [ "$nat_frags" -ne 1 ]; then
    echo "c99-c6: 普通 EXPECT 账与钉死事实不符（total=$ord_total files=$ord_files over=$over_lines/$over_frags un=$ord_unover_lines/$ord_unover_frags nat=$nat_lines/$nat_frags），退出 2" >&2
    exit 2
fi

ord_ok=0
ord_bad=0
ord_skip=0
for src in "$ROOT"/tests/errors/*.c6; do
    name=$(basename "$src" .c6)
    awk -F'\t' -v tf="$W/expc99-frags-$name" '
        BEGIN { while ((getline l < tf) > 0) if (l != "") c99[l] = 1 }
        !($1 in c99) { print }
    ' "$W/expall-$name.tsv" >"$W/ordexp-$name.tsv"
    cut -f1 "$W/ordexp-$name.tsv" | awk '!seen[$0]++' >"$W/ordexp-$name.frags"
    eflags=$(sed -n 's,^// *FLAGS *\(.*\)$,\1,p' "$src")
    set -- "$src"
    tu="$ROOT/tests/tu/$name.c6"
    [ -e "$tu" ] && set -- "$src" "$tu"
    while IFS= read -r frag; do
        [ -z "$frag" ] && continue
        if grep -qxF -- "$frag" "$W/nativeonly-$name"; then
            ord_skip=$((ord_skip + 1))
            echo "skip errors/$name:$frag: NATIVE-ONLY（C99 不链接，显式记账跳过）"
            continue
        fi
        c="$W/ord-$name-$frag.c"
        log="$W/ord-$name-$frag.log"
        rm -f "$c" "$log"
        timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
            -I "$ROOT/tests" -I "$ROOT" $eflags -D"$frag" \
            -o "$c" "$@" >"$log" 2>&1
        erc=$?
        detail=""
        if [ "$erc" -eq 0 ]; then
            detail="-D$frag：emit rc=0（期望普通 EXPECT 诊断失败非零退出）"
        elif [ -e "$c" ]; then
            detail="-D$frag：emit rc=$erc 但仍落产物（期望无产物）"
        else
            awk -F'\t' -v f="$frag" \
                '$1 == f { print substr($0, length($1) + 2) }' \
                "$W/ordexp-$name.tsv" >"$W/ord-$name-$frag.exp"
            : >"$W/ord-$name-$frag.missing"
            while IFS= read -r wantline; do
                [ -z "$wantline" ] && continue
                if ! grep -qF -- "$wantline" "$log"; then
                    printf '缺诊断: %s\n' "$wantline" \
                        >>"$W/ord-$name-$frag.missing"
                fi
            done <"$W/ord-$name-$frag.exp"
            if [ -s "$W/ord-$name-$frag.missing" ]; then
                detail="$(cat "$W/ord-$name-$frag.missing" | tr '\n' ';') 日志=[$(head -4 "$log" | tr '\n' '|')]"
            fi
        fi
        if [ -z "$detail" ]; then
            ord_ok=$((ord_ok + 1))
            ok "errors/$name:$frag: 普通 EXPECT 报错+无产物+诊断全文命中"
        else
            ord_bad=$((ord_bad + 1))
            bad "errors/$name:$frag" "$detail"
        fi
    done <"$W/ordexp-$name.frags"
done
ord_ran=$((ord_ok + ord_bad))
ord_want_ran=$((ord_unover_frags - nat_frags))
ord_want_skip=$nat_frags
if [ "$ord_ran" -ne "$ord_want_ran" ] || [ "$ord_skip" -ne "$ord_want_skip" ]; then
    echo "c99-c6: 普通 EXPECT 已核对片段数不符（ran=$ord_ran/$ord_want_ran skip=$ord_skip/$ord_want_skip），退出 2" >&2
    exit 2
fi

# ---- 7. examples/freestanding_*.c6：无 main + _start 的宿主运行适配 ----
free_ok=0
free_bad=0
for name in fstr go noos; do
    src="$ROOT/examples/freestanding_$name.c6"
    if [ ! -f "$src" ]; then
        free_bad=$((free_bad + 1))
        bad "freestanding/$name" "缺少示例源码 examples/freestanding_$name.c6"
        continue
    fi
    c="$W/free-$name.c"
    elog="$W/free-$name.elog"
    rm -f "$c" "$elog"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
        -I "$ROOT/tests" -I "$ROOT" -o "$c" "$src" >"$elog" 2>&1
    erc=$?
    detail=""
    if [ "$erc" -ne 0 ] || [ ! -s "$c" ]; then
        detail="emit rc=$erc artifact=$([ -s "$c" ] && echo yes || echo no) $(head -1 "$elog")"
    elif [ -s "$elog" ]; then
        detail="发射诊断非空：$(head -1 "$elog")"
    elif ! grep -qF 'void c6_freestanding_start(void)' "$c" \
        || ! grep -qF 'int32_t main(void)' "$c"; then
        detail="生成 C 缺无 main + _start 宿主入口适配（c6_freestanding_start / int32_t main(void)）"
    elif ! timeout -k 5 "$TMO" "$CC" $SCC -I "$ROOT/tests" -I "$ROOT" \
            -o "$W/free-$name.bin" "$c" >"$W/free-$name.cc" 2>&1; then
        detail="严格 cc 编不过：$(head -1 "$W/free-$name.cc")"
    else
        timeout -k 5 "$RUN_TMO" "$W/free-$name.bin" \
            >"$W/free-$name.out" 2>"$W/free-$name.err"
        got=$?
        case "$name" in
        fstr)
            printf 'n=42 hex=0000002a pi=3.142\nslice / managed 42 / true\ndefer ran\nfreestanding: ok\n' \
                >"$W/free-fstr.want"
            if [ "$got" -ne 0 ]; then
                detail="运行 rc=$got，期望 0；$(head -1 "$W/free-$name.err")"
            elif ! cmp -s "$W/free-$name.out" "$W/free-fstr.want"; then
                detail="stdout 与预期 4 行不一致：[$(tr '\n' '|' <"$W/free-$name.out")]"
            elif [ -s "$W/free-$name.err" ]; then
                detail="stderr 非空：$(head -1 "$W/free-$name.err")"
            fi
            ;;
        go)
            if [ "$got" -ne 0 ]; then
                detail="运行 rc=$got，期望 0；$(head -1 "$W/free-$name.err")"
            elif ! grep -qxF 'spinner 1: waiting' "$W/free-$name.out" \
                || ! grep -qxF 'setter 2: done' "$W/free-$name.out"; then
                detail="缺 spinner/setter 输出：[$(tr '\n' '|' <"$W/free-$name.out")]"
            elif [ "$(tail -n 1 "$W/free-$name.out")" != "spawn: ok" ]; then
                detail="末行不是 spawn: ok：[$(tail -n 1 "$W/free-$name.out")]"
            elif [ "$(wc -l <"$W/free-$name.out" | tr -d ' ')" -ne 3 ]; then
                detail="stdout 行数不是 3：[$(tr '\n' '|' <"$W/free-$name.out")]"
            elif [ -s "$W/free-$name.err" ]; then
                detail="stderr 非空：$(head -1 "$W/free-$name.err")"
            fi
            ;;
        noos)
            if [ "$got" -eq 139 ]; then
                detail="运行 rc=139（SIGSEGV=失败写零地址，noos 断言未全部通过），期望 132（SIGILL=ud2 全通过）"
            elif [ "$got" -ne 132 ]; then
                detail="运行 rc=$got，期望 132（SIGILL=ud2 全断言通过；139 为失败）"
            elif [ -s "$W/free-$name.out" ]; then
                detail="stdout 非空：[$(tr '\n' '|' <"$W/free-$name.out")]"
            fi
            ;;
        esac
    fi
    if [ -z "$detail" ]; then
        free_ok=$((free_ok + 1))
        case "$name" in
        fstr) ok "freestanding/fstr: 严格 cc + 运行 rc=0，stdout 4 行全匹配（freestanding: ok）" ;;
        go) ok "freestanding/go: 严格 cc + 运行 rc=0，pthread 并发 spinner/setter/spawn: ok" ;;
        noos) ok "freestanding/noos: 严格 cc + 运行 rc=132（SIGILL=ud2 全断言通过，非 139）" ;;
        esac
    else
        free_bad=$((free_bad + 1))
        bad "freestanding/$name" "$detail"
    fi
done

total=$((pass + fail))
elapsed=$(( $(date +%s) - start ))
echo
echo "c99-c6: tests 全语料 111 份：tests $top_ok/$top_bad 失败 · c6ext $ext_ok/$ext_bad · exit $exit_ok/$exit_bad · abi $abi_ok/$abi_bad · c99 $c99_ok/$c99_bad（陈旧 OUTPUT 14 记账 $c99_known_drift 条）· errors 正常 $err_ok/$err_bad"
echo "c99-c6: EXPECT-C99 片段 $exp_ok/$exp_bad 失败：foreach:test_vla · slice:test_vla_source · module_import:test_unknown_member_call"
echo "c99-c6: 普通 EXPECT 逐条复核 $ord_ok/$ord_bad 失败（钉死账：普通 EXPECT $ord_total 行/$ord_files 文件 = EXPECT-C99 覆写 $over_lines 行/$over_frags 片段 + 未覆写 $ord_unover_lines 行/$ord_unover_frags 片段；其中 NATIVE-ONLY $nat_lines 行/$nat_frags 片段显式 skip $ord_skip 片段；本轮核对 $((ord_unover_lines - nat_lines)) 行/$ord_ran 片段）"
echo "c99-c6: freestanding 示例 $free_ok/$free_bad 失败：fstr（rc0/stdout 4 行）· go（rc0/pthread 并发）· noos（rc132/SIGILL=ud2 全通过，stdout 空）"
echo "c99-c6: 通过 $total / 失败 $fail（耗时 ${elapsed}s）"
[ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
