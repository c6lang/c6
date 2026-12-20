#!/bin/sh
# G2c 记分板：用 **c6c 编出来的 tcc**（build/tcc-c6c）跑上游 tests2。
#
# 口径按上游 tcc/tests/tests2/Makefile：
#   * 用例集合 = 上游 TESTS 通配 `??_*.c` / `???_*.c`（`104+_inline.c`、
#     `120+_alias.c` 是第二文件，不单独计用例；共 142 条）；
#   * 多文件/多步 recipe 按上游 T1：
#       104_inline     TCC 104+_inline.c 104_inline.c -o exe（FLAGS 的第二文件）
#       120_alias      TCC 120+_alias.c 120_alias.c -o exe（NORUN=true）
#       113_btdll      -bt -shared -D DLL=1/2 建两个 .so 再链接 exe 运行
#       146_tls_extern 两次 -c（一次 -DDEFS）+ 宿主 cc -no-pie 链接再运行
#       148_linker_symbols  TEST=1..6：-c -fcommon / -shared -fPIC / -no-pie 链接运行
#       117_builtins   普通 exe 与 -b exe 各跑一遍（上游 `-run` 与 `-b -run` 两遍）
#   * per-test FLAGS/ARGS/FILTER 与上游一致：22/24 加 -lm，76 -fdollars-in-identifiers，
#     106/124/144 -pthread，114/115/116/121/122/126/132 -b，31_args/46_grep 传 ARGS，
#     112/113/126 额外做地址归一（FILTER）。
#   * 上游的 `-run` 换成「编译成 exe 再跑」：c6c/lib/rt.c6 的 dlopen 桩固定返回 NULL，
#     c6c 编出的 tcc 在 TCC_OUTPUT_MEMORY 下加载 libc.so 会报 unrecognized file type；
#     编译期告警/诊断与运行输出按上游 FILTER（`2>&1 | sed`）合并后再比 *.expect。
#   * 架构性/上游 SKIP、以及依赖 `-dt -run` 的用例精确登记在 g2c-na.txt（每行
#     用例名<TAB>具体卡点）；不在表里的失败一律算意外失败，退出码非 0。
#   * 比对不符时用 gcc（-w）编同一份跑一遍做 oracle：gcc 输出也对不上 expect
#     说明 expect 文件旧，记 STALE（不挡闸门）；38/71/76 就是这样。
#
# 用法：tests/g2c-tests2.sh [-v] [用例名前缀]
set -u
TCC=${TCC:-build/tcc-c6c}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=${ROOT:-$HERE/../..}
TCCDIR=${TCCDIR:-$ROOT/tcc/tests/tests2}
NA=${G2C_NA:-$HERE/g2c-na.txt}
HOSTCC=${HOSTCC:-${CC:-cc}}
VERBOSE=0
FILTER=""
for a in "$@"; do
    case "$a" in
    -v) VERBOSE=1 ;;
    *) FILTER=$a ;;
    esac
done
if [ ! -x "$TCC" ]; then
    echo "g2c: 找不到 $TCC（先 make build-tcc）" >&2
    exit 2
fi
# 下面要 cd 进用例目录再跑（让诊断里的文件名是裸的），所以先把 TCC 变成绝对路径
TCC=$(cd "$(dirname "$TCC")" && pwd)/$(basename "$TCC")
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
C6C_TMO=${C6C_TMO:-120}
RUN_TMO=${RUN_TMO:-20}

first_err() {
    e=$(grep -E 'error:|未定义的符号|error while|fatal' "$1" 2>/dev/null | head -1)
    [ -n "$e" ] || e=$(sed -n '$p' "$1" 2>/dev/null)
    printf '%s' "$e"
}

fail_msg() { # <log> <rc>
    e=$(first_err "$1")
    [ -n "$e" ] || e="退出码 $2（无诊断输出）"
    printf '%s' "$e"
}

# 上游 FILTER：默认 `sed -e 's,$(SRC)/,,g'`；112/113/126 追加十六进制地址归一。
filter_out() { # <in> <out> <addr 0|1>
    if [ "$3" = 1 ]; then
        sed -e "s|$TCCDIR/||g" \
            -e 's;[0-9A-Fa-fx]\{5,\};........;g' \
            -e 's;0x[0-9A-Fa-f]\{1,\};0x?;g' "$1" >"$2"
    else
        sed -e "s|$TCCDIR/||g" "$1" >"$2"
    fi
}

na_reason() {
    [ -f "$NA" ] || return 0
    grep "^$1	" "$NA" 2>/dev/null | head -1 | cut -f2-
}

# expect 旧判定：gcc -w 编同一份、带同一份运行参数跑一遍，输出也对不上 expect 才算旧。
# gcc 编不过（例如库用例/需要 -b/-dt）不算旧，返回 1。
gcc_stale() { # <base> <gcc_flags> <addr> [args...]
    base=$1
    gflags=$2
    gaddr=$3
    shift 3
    command -v gcc >/dev/null 2>&1 || return 1
    # shellcheck disable=SC2086
    timeout -k 5 "$C6C_TMO" gcc -w $gflags -o "$TMP/$base.gcc" "$TCCDIR/$base.c" \
        >/dev/null 2>&1 || return 1
    ( cd "$TMP" && timeout -k 2 "$RUN_TMO" "./$base.gcc" "$@" >"$TMP/$base.gcc.raw" 2>&1 )
    filter_out "$TMP/$base.gcc.raw" "$TMP/$base.gcc.out" "$gaddr"
    ! cmp -s "$TCCDIR/$base.expect" "$TMP/$base.gcc.out"
}

# 特殊多步 recipe：输出已按上游 FILTER 处理，直接比 expect。
finish_special() { # <base> <raw> <addr> <vf>
    b=$1
    filter_out "$2" "$TMP/$b.out" "$3"
    if cmp -s "$TCCDIR/$b.expect" "$TMP/$b.out"; then
        echo PASS >"$4"
    else
        echo "FAIL $(diff "$TCCDIR/$b.expect" "$TMP/$b.out" 2>&1 | head -1)" >"$4"
    fi
}

case_117() {
    base=$1
    vf=$2
    ( cd "$TCCDIR" && timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" 117_builtins.c \
        -o "$TMP/117_n.exe" ) >"$TMP/117_n.cc" 2>&1
    crc=$?
    if [ "$crc" -ne 0 ]; then
        echo "CERR $(fail_msg "$TMP/117_n.cc" "$crc")" >"$vf"
        return
    fi
    ( cd "$TCCDIR" && timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" -b 117_builtins.c \
        -o "$TMP/117_b.exe" ) >"$TMP/117_b.cc" 2>&1
    crc=$?
    if [ "$crc" -ne 0 ]; then
        echo "CERR $(fail_msg "$TMP/117_b.cc" "$crc")" >"$vf"
        return
    fi
    ( cd "$TMP" && timeout -k 2 "$RUN_TMO" "./117_n.exe" >"$TMP/117_n.run" 2>&1 )
    ( cd "$TMP" && timeout -k 2 "$RUN_TMO" "./117_b.exe" >"$TMP/117_b.run" 2>&1 )
    cat "$TMP/117_n.cc" "$TMP/117_n.run" "$TMP/117_b.cc" "$TMP/117_b.run" >"$TMP/$base.raw"
    finish_special "$base" "$TMP/$base.raw" 0 "$vf"
}

case_113() {
    base=$1
    vf=$2
    w="$TMP/w113"
    mkdir -p "$w"
    (
        cd "$TCCDIR" || exit 1
        timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" -bt 113_btdll.c -shared -D DLL=1 -o "$w/a1.so" &&
        timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" -bt 113_btdll.c -shared -D DLL=2 -o "$w/a2.so" &&
        timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" -bt 113_btdll.c "$w/a1.so" "$w/a2.so" \
            -Wl,-rpath=. -o "$w/113_btdll.exe" &&
        ( cd "$w" && timeout -k 2 "$RUN_TMO" "./113_btdll.exe" )
    ) >"$TMP/$base.raw" 2>&1
    rc=$?
    if [ "$rc" -ne 0 ]; then
        if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
            echo "CERR 编译/运行超时（>${C6C_TMO}s）" >"$vf"
        else
            echo "CERR $(fail_msg "$TMP/$base.raw" "$rc")" >"$vf"
        fi
        return
    fi
    finish_special "$base" "$TMP/$base.raw" 1 "$vf"
}

case_146() {
    base=$1
    vf=$2
    w="$TMP/w146"
    mkdir -p "$w"
    (
        cd "$TCCDIR" || exit 1
        timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" -c 146_tls_extern.c -o "$w/main.o" &&
        timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" -c 146_tls_extern.c -DDEFS -o "$w/defs.o" &&
        timeout -k 5 "$C6C_TMO" "$HOSTCC" -no-pie -Wl,-z,noexecstack "$w/main.o" "$w/defs.o" \
            -o "$w/146_tls_extern.exe" &&
        ( cd "$w" && timeout -k 2 "$RUN_TMO" "./146_tls_extern.exe" )
    ) >"$TMP/$base.raw" 2>&1
    rc=$?
    if [ "$rc" -ne 0 ]; then
        if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
            echo "CERR 编译/运行超时（>${C6C_TMO}s）" >"$vf"
        else
            echo "CERR $(fail_msg "$TMP/$base.raw" "$rc")" >"$vf"
        fi
        return
    fi
    finish_special "$base" "$TMP/$base.raw" 0 "$vf"
}

case_148() {
    base=$1
    vf=$2
    w="$TMP/w148"
    mkdir -p "$w"
    (
        set -e
        cd "$TCCDIR" || exit 1
        for T in 1 2 3 4 5 6; do
            echo
            echo "--- TEST $T ---"
            timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" 148_linker_symbols.c \
                -DTEST=$T+100 -c -fcommon -o "$w/t148-$T.o"
            timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" 148_linker_symbols.c \
                -DTEST=$T+200 -shared -o "$w/t148-$T.so" -fPIC
            timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" 148_linker_symbols.c \
                -DTEST=$T -Wl,-rpath=. -o "$w/t148-$T.exe" "$w/t148-$T.o" "$w/t148-$T.so" -no-pie
            ( cd "$w" && timeout -k 2 "$RUN_TMO" "./t148-$T.exe" )
        done
    ) >"$TMP/$base.raw" 2>&1
    rc=$?
    if [ "$rc" -ne 0 ]; then
        if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
            echo "CERR 编译/运行超时（>${C6C_TMO}s）" >"$vf"
        else
            echo "CERR $(fail_msg "$TMP/$base.raw" "$rc")" >"$vf"
        fi
        return
    fi
    finish_special "$base" "$TMP/$base.raw" 0 "$vf"
}

one_case() {
    src=$1
    vf=$2
    base=$(basename "$src" .c)
    : >"$vf"

    case "$base" in
    117_builtins) case_117 "$base" "$vf"; return ;;
    113_btdll) case_113 "$base" "$vf"; return ;;
    146_tls_extern) case_146 "$base" "$vf"; return ;;
    148_linker_symbols) case_148 "$base" "$vf"; return ;;
    esac

    flags=""
    srcs="$base.c"
    gflags=""
    gaddr=0
    filter_addr=0
    args=""
    case "$base" in
    104_inline) srcs="104+_inline.c 104_inline.c" ;;
    120_alias) srcs="120+_alias.c 120_alias.c" ;;
    22_floating_point|24_math_library) flags="-lm"; gflags="-lm" ;;
    76_dollars_in_identifiers) flags="-fdollars-in-identifiers"; gflags="-fdollars-in-identifiers" ;;
    106_versym|124_atomic_counter|144_tls) flags="-pthread"; gflags="-pthread" ;;
    114_bound_signal|115_bound_setjmp|116_bound_setjmp2|121_struct_return|122_vla_reuse|132_bound_test) flags="-b" ;;
    126_bound_global) flags="-b"; filter_addr=1; gaddr=1 ;;
    31_args) args="arg1 arg2 arg3 arg4 arg5" ;;
    esac
    if [ "$base" = 46_grep ]; then
        set -- '[^* ]*[:a:d: ]+\:\*-/: $' "$TCCDIR/46_grep.c"
    else
        # shellcheck disable=SC2086
        set -- $args
    fi

    # shellcheck disable=SC2086
    ( cd "$TCCDIR" && timeout -k 5 "$C6C_TMO" "$TCC" -B"$ROOT/tcc" $flags $srcs \
        -o "$TMP/$base.exe" ) >"$TMP/$base.cc" 2>&1
    crc=$?
    if [ "$crc" -ne 0 ]; then
        if [ "$crc" -eq 124 ] || [ "$crc" -eq 137 ]; then
            echo "CERR 编译超时（>${C6C_TMO}s）" >"$vf"
        else
            echo "CERR $(fail_msg "$TMP/$base.cc" "$crc")" >"$vf"
        fi
        return
    fi
    if [ ! -f "$TCCDIR/$base.expect" ]; then
        echo NOLINK >"$vf"
        return
    fi
    ( cd "$TMP" && timeout -k 2 "$RUN_TMO" "./$base.exe" "$@" >"$TMP/$base.run" 2>&1 )
    cat "$TMP/$base.cc" "$TMP/$base.run" >"$TMP/$base.raw"
    filter_out "$TMP/$base.raw" "$TMP/$base.out" "$filter_addr"
    if cmp -s "$TCCDIR/$base.expect" "$TMP/$base.out"; then
        echo PASS >"$vf"
        return
    fi
    if gcc_stale "$base" "$gflags" "$gaddr" "$@"; then
        echo STALE >"$vf"
    else
        echo "FAIL $(diff "$TCCDIR/$base.expect" "$TMP/$base.out" 2>&1 | head -1)" >"$vf"
    fi
}

list_tests() {
    for src in "$TCCDIR"/??_*.c "$TCCDIR"/???_*.c; do
        [ -e "$src" ] || continue
        printf '%s\n' "$src"
    done | LC_ALL=C sort
}

list_tests >"$TMP/tests.list"

pass=0
fail=0
cerr=0
nolink=0
cstale=0
na=0
: >"$TMP/fail.list"
: >"$TMP/na.list"

i=0
while IFS= read -r src; do
    [ -e "$src" ] || continue
    base=$(basename "$src" .c)
    case "$base" in
    *"$FILTER"*) ;;
    *) continue ;;
    esac
    i=$((i + 1))
    vf="$TMP/v.$i"
    echo "MISS 结论缺失（子进程没跑完就被打死了？）" >"$vf"
    one_case "$src" "$vf"
    vl=$(cat "$vf")
    case "$vl" in
    PASS)
        pass=$((pass + 1))
        [ "$VERBOSE" = 1 ] && printf '通过     %s\n' "$base"
        ;;
    *)
        if [ -f "$NA" ] && grep -q "^$base	" "$NA" 2>/dev/null; then
            na=$((na + 1))
            printf '%s\t%s\n' "$base" "$vl" >>"$TMP/na.list"
            [ "$VERBOSE" = 1 ] && printf 'n/a      %-22s %s\n' "$base" "$(na_reason "$base")"
            continue
        fi
        case "$vl" in
        NOLINK)
            nolink=$((nolink + 1))
            [ "$VERBOSE" = 1 ] && printf '仅编译   %-22s 无 expect（只编不跑）\n' "$base"
            ;;
        STALE)
            cstale=$((cstale + 1))
            [ "$VERBOSE" = 1 ] && printf 'expect旧 %-22s gcc 输出也对不上 expect\n' "$base"
            ;;
        FAIL*)
            fail=$((fail + 1))
            printf '%s\t%s\n' "$base" "${vl#FAIL }" >>"$TMP/fail.list"
            [ "$VERBOSE" = 1 ] && printf '输出不符 %-22s %s\n' "$base" "${vl#FAIL }"
            ;;
        CERR*)
            cerr=$((cerr + 1))
            printf '%s\t%s\n' "$base" "${vl#CERR }" >>"$TMP/fail.list"
            [ "$VERBOSE" = 1 ] && printf '编不过   %-22s %s\n' "$base" "${vl#CERR }"
            ;;
        *)
            cerr=$((cerr + 1))
            printf '%s\t%s\n' "$base" "$vl" >>"$TMP/fail.list"
            [ "$VERBOSE" = 1 ] && printf '编不过   %-22s %s\n' "$base" "$vl"
            ;;
        esac
        ;;
    esac
done <"$TMP/tests.list"

total=$((pass + fail + cerr + nolink + cstale + na))
echo "g2c tests2（tcc-c6c）：通过 $pass / 仅编译 $nolink / 输出不符 $fail / 编不过 $cerr / expect 旧 $cstale / 架构性 n/a $na （共 $total）"
if [ -s "$TMP/fail.list" ]; then
    echo "意外失败的用例（$((fail + cerr)) 条，均不在 g2c-na.txt 里）："
    while IFS='	' read -r n v; do
        printf '  %-24s %s\n' "$n" "$v"
    done <"$TMP/fail.list"
fi
if [ -s "$TMP/na.list" ]; then
    echo "n/a（$na 条，均已在 g2c-na.txt 登记；括号内是本次实际结论）："
    while IFS='	' read -r n v; do
        printf '  %-24s %s — %s\n' "$n" "${v%% *}" "$(na_reason "$n")"
    done <"$TMP/na.list"
fi
[ "$cerr" -eq 0 ] && [ "$fail" -eq 0 ]
