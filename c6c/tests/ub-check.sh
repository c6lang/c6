#!/bin/sh
# `c6c --ub` / `-fub` 的回归：命令行到 stdub 这条路的行为。
#
# 口径：
#   * `--ub -W 文件` 退出码照抄 stdub（干净文件 0、越界 1、读不了 2）；
#   * `-fub` 与 `--ub` 同义；
#   * 没有源文件时 c6c 自己报错并退出 2，不去调 stdub；
#   * `C6_STDUB` 指错时 c6c 报错退出 2，消息点名 C6_STDUB；
#   * `--ub` 只分析、不编译：临时 cwd 里不能落 `.o`。
set -u

C6C=${C6C:-./build/c6c}
if [ ! -x "$C6C" ] && [ -x ./c6c/build/c6c ]; then
    C6C=./c6c/build/c6c
fi
# 默认用随 c6c 构建的 stdub（c6c/build/stdub），退回到回归产物 out/tests/std-ub；
# 不再写死某台开发机的绝对路径。CMake 的 ubcli target 会显式传 STDUB。
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -z "${STDUB:-}" ]; then
    STDUB="$HERE/../build/stdub"
    if [ ! -x "$STDUB" ]; then
        STDUB="$HERE/../../out/tests/std-ub/stdub"
    fi
fi
if [ ! -x "$STDUB" ]; then
    echo "需要 std-ub（或 STDUB=/path/to/stdub）：$STDUB 不可执行" >&2
    exit 1
fi
# 相对路径（如 STDUB=./build/stdub）要绝对化：测试会在临时 cwd 子 shell 里调 c6c。
case "$STDUB" in
/*) ;;
*) STDUB="$(cd "$(dirname "$STDUB")" && pwd)/$(basename "$STDUB")" ;;
esac
export C6_STDUB="$STDUB"

case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

printf 'int safe(int a,int b){return a+b;}\n' >"$W/safe.c6"
printf 'int oob(void){int a[4]={0}; return a[5];}\n' >"$W/oob.c6"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

# 1. 干净文件：stdub 0 条发现 → 退出码 0
"$C6C" --ub -W "$W/safe.c6" >"$W/out1" 2>&1
rc=$?
if [ "$rc" = 0 ]; then
    ok "--ub -W 干净文件退出码 0"
else
    bad "--ub -W 干净文件退出码 0" "rc=$rc"
fi

# 2. 越界：退出码 1，且回显 UB-OOB
"$C6C" --ub -W "$W/oob.c6" >"$W/out2" 2>&1
rc=$?
if [ "$rc" = 1 ] && grep -q 'UB-OOB' "$W/out2"; then
    ok "--ub -W 越界退出码 1 且报 UB-OOB"
else
    bad "--ub -W 越界退出码 1 且报 UB-OOB" "rc=$rc"
fi

# 3. -fub 与 --ub 同义
"$C6C" -fub -W "$W/safe.c6" >"$W/out3" 2>&1
rc=$?
if [ "$rc" = 0 ]; then
    ok "-fub -W 干净文件退出码 0"
else
    bad "-fub -W 干净文件退出码 0" "rc=$rc"
fi

# 4. 没有源文件：c6c 自己报错，退出码 2
"$C6C" --ub -W >"$W/out4" 2>"$W/err4"
rc=$?
if [ "$rc" = 2 ] && grep -q '需要至少一个源文件' "$W/err4"; then
    ok "--ub 无文件退出码 2 且提示需要源文件"
else
    bad "--ub 无文件退出码 2 且提示需要源文件" "rc=$rc"
fi

# 5. 文件不存在：交给 stdub 判定，退出码 2
"$C6C" --ub -W /no/such.c6 >"$W/out5" 2>&1
rc=$?
if [ "$rc" = 2 ]; then
    ok "--ub 不存在的文件退出码 2"
else
    bad "--ub 不存在的文件退出码 2" "rc=$rc"
fi

# 6. 只分析不编译：临时 cwd 里不留 .o
(
    cd "$W" || exit 1
    "$C6C" --ub -W "$W/safe.c6" >"$W/out6" 2>&1
)
rc=$?
left=$(find "$W" -name '*.o' -print 2>/dev/null)
if [ "$rc" = 0 ] && [ -z "$left" ]; then
    ok "--ub 不落 .o"
else
    bad "--ub 不落 .o" "rc=$rc${left:+，留下 $left}"
fi

# 7. 退出码与直接跑 stdub 一致
"$STDUB" -W "$W/oob.c6" >"$W/out7" 2>&1
drc=$?
"$C6C" --ub -W "$W/oob.c6" >"$W/out7b" 2>&1
crc=$?
if [ "$drc" = "$crc" ]; then
    ok "--ub 退出码与 stdub 一致（$drc）"
else
    bad "--ub 退出码与 stdub 一致" "stdub=$drc，c6c=$crc"
fi

# 8. C6_STDUB 指错：c6c 报错，退出码 2
C6_STDUB=/nonexistent "$C6C" --ub -W "$W/safe.c6" >"$W/out8" 2>"$W/err8"
rc=$?
if [ "$rc" = 2 ] && grep -q 'C6_STDUB' "$W/err8"; then
    ok "C6_STDUB 指错退出码 2 且点名 C6_STDUB"
else
    bad "C6_STDUB 指错退出码 2 且点名 C6_STDUB" "rc=$rc"
fi

echo "c6c --ub 回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
