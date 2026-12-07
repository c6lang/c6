#!/bin/sh
# rt-free.sh -- 运行期分配器（lib/rt.c6）的行为 + 复用测试，用例在 tests/rt-free.c。
#
#   C6C=build/c6c sh tests/rt-free.sh
#
# C6C_RT 指到打补丁之前的 lib/rt.c6 就是"改之前"的口径：churn 那组会看到
# brk 按 100k × 尺寸线性涨，双释放那两组看不到 stderr 提示（DUP=0）。
set -u
C6C=${C6C:-build/c6c}
DIR=$(dirname "$0")
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if ! "$C6C" -o "$TMP/rt-free" "$DIR/rt-free.c" >"$TMP/build.log" 2>&1; then
    echo "FAIL: tests/rt-free.c 编译失败"
    sed -n '1,6p' "$TMP/build.log"
    exit 1
fi

"$TMP/rt-free" 2>"$TMP/err"
RC=$?
if [ -s "$TMP/err" ]; then
    echo "stderr from the test program:"
    sed -n '1,10p' "$TMP/err"
fi
DUP=$(grep -c '重复释放' "$TMP/err" 2>/dev/null || true)
[ -z "$DUP" ] && DUP=0
echo "rt-free: double-free diagnostics = $DUP (expect 2: same block twice, and realloc old block)"
if [ "$DUP" -ne 2 ]; then
    echo "FAIL: 双释放没有被拦下（应 2 行：同一块 free 两次 / realloc 的旧块再 free）"
    exit 1
fi
if [ "$RC" -ne 0 ]; then
    echo "FAIL: rt-free 退出码 $RC（失败条数）"
    exit 1
fi
echo "PASS: rt-free"