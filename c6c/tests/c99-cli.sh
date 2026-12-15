#!/bin/sh
# c6c99（c6 -> AST -> 可读 C99）新后端 CLI 回归。
#
# 口径（docs/design/c6-ast-c99-design.md §6）：
#   * 默认逐文件输出：有 module a.b -> <dir>/a/b.c；无 module 保留输入相对路径
#     foo/bar.c6 -> <dir>/foo/bar.c；绝对路径/越出 cwd -> <dir>/<basename>.c；
#     缺失子目录自动创建，-o 根目录不存在时按 mkdir -p 创建；
#   * 单文件模式 --single-c：-o out.c 写 out.c，不给 -o 写 a.c；与 -o <dir>/ 互斥；
#   * 多输入 + -o out.c 且无 --single-c -> rc2；两个输入映射同一输出 -> rc2 并报出两者；
#   * 纯 C 子集 bench 单文件/逐文件产物都能被
#     `cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror` 严格编译，运行退出码与 native 一致；
#   * --dump-ast / --check / --line-markers / -I 预处理 / -h；未知选项与缺参数 rc2；
#   * c6c --emit-c99 转交等价于直接跑 c6c99（C6_C99 覆盖、找不到 rc2）；
#   * 不产生 .o / 临时文件残留。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C99=${C6C99:-$HERE/../build/c6c99}
C6C=${C6C:-$HERE/../build/c6c}
CC=${CC:-cc}
BENCH="$ROOT/c6c/bench/c99"

if [ ! -x "$C6C99" ]; then
    echo "c99-cli: 找不到可执行的 c6c99：$C6C99" >&2
    exit 1
fi
if [ ! -x "$C6C" ]; then
    echo "c99-cli: 找不到可执行的 c6c：$C6C" >&2
    exit 1
fi
# 相对路径要绝对化：测试会在临时 cwd 子 shell 里调 c6c99 / c6c。
case "$C6C99" in
/*) ;;
*) C6C99="$(cd "$(dirname "$C6C99")" && pwd)/$(basename "$C6C99")" ;;
esac
case "$C6C" in
/*) ;;
*) C6C="$(cd "$(dirname "$C6C")" && pwd)/$(basename "$C6C")" ;;
esac

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/noobj" "$W/src" "$W/proj/foo" "$W/inc" "$W/other"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

strict_cc() {
    # $1 = 输出路径，$2... = cc 参数（.c 文件等）
    out=$1
    shift
    "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -o "$out" "$@" \
        >"$W/cc.out" 2>"$W/cc.err"
}

# ---- 1. -h / 未知选项 / 无输入 ----
"$C6C99" -h >"$W/help.out" 2>"$W/help.err"
rc=$?
if [ "$rc" = 0 ] && grep -q '用法' "$W/help.out"; then
    ok "-h 退出 0 且打印用法"
else
    bad "-h" "rc=$rc $(head -1 "$W/help.err")"
fi
"$C6C99" --no-such-option >"$W/o.out" 2>"$W/o.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "未知选项退出 2"
else
    bad "未知选项退出 2" "rc=$rc"
fi
"$C6C99" >"$W/o.out" 2>"$W/o.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "无输入退出 2"
else
    bad "无输入退出 2" "rc=$rc"
fi
"$C6C99" -o >"$W/o.out" 2>"$W/o.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "-o 缺参数退出 2"
else
    bad "-o 缺参数退出 2" "rc=$rc"
fi

# ---- 2. 单文件模式：严格编译 + 运行对比（arith / array 两个 bench）----
for b in arith array; do
    "$C6C99" --emit-c99 --single-c -o "$W/$b.c" "$BENCH/$b.c6" \
        >"$W/$b.emit.out" 2>"$W/$b.emit.err"
    rc=$?
    if [ "$rc" = 0 ] && [ -f "$W/$b.c" ]; then
        ok "单文件发射 $b"
    else
        bad "单文件发射 $b" "rc=$rc $(head -1 "$W/$b.emit.err")"
        continue
    fi
    if strict_cc "$W/bin/${b}_c99" "$W/$b.c"; then
        ok "单文件 $b 严格 cc 编译"
    else
        bad "单文件 $b 严格 cc 编译" "$(head -2 "$W/cc.err")"
        continue
    fi
    "$C6C" -o "$W/bin/${b}_native" "$BENCH/$b.c6" \
        >"$W/$b.nat.out" 2>"$W/$b.nat.err"
    if [ $? != 0 ]; then
        bad "native $b 编译" "$(head -1 "$W/$b.nat.err")"
        continue
    fi
    "$W/bin/${b}_c99" >/dev/null 2>&1
    crc=$?
    "$W/bin/${b}_native" >/dev/null 2>&1
    nrc=$?
    if [ "$crc" = "$nrc" ]; then
        ok "单文件 $b 运行退出码与 native 一致（$crc）"
    else
        bad "单文件 $b 运行退出码" "c99=$crc native=$nrc"
    fi
done

# ---- 3. 逐文件模式：多输入映射到目录（绝对路径 -> basename）+ 严格编译 ----
"$C6C99" --emit-c99 -o "$W/pf/" "$BENCH/arith.c6" "$BENCH/array.c6" \
    >"$W/pf.out" 2>"$W/pf.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/pf/arith.c" ] && [ -f "$W/pf/array.c" ]; then
    ok "逐文件多输入映射（basename）"
else
    bad "逐文件多输入映射" "rc=$rc $(head -1 "$W/pf.err")"
fi
pf_ok=1
for b in arith array; do
    if ! "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -c \
            -o "$W/bin/$b.pf.o" "$W/pf/$b.c" >"$W/cc.out" 2>"$W/cc.err"; then
        pf_ok=0
        bad "逐文件 $b 严格 cc -c" "$(head -2 "$W/cc.err")"
    fi
done
if [ "$pf_ok" = 1 ]; then
    ok "逐文件产物严格 cc -c 编译"
fi
if strict_cc "$W/bin/arith_pf" "$W/pf/arith.c"; then
    "$W/bin/arith_pf" >/dev/null 2>&1
    prc=$?
    "$W/bin/arith_native" >/dev/null 2>&1
    nrc=$?
    if [ "$prc" = "$nrc" ]; then
        ok "逐文件 arith 链接运行退出码一致（$prc）"
    else
        bad "逐文件 arith 运行" "pf=$prc native=$nrc"
    fi
else
    bad "逐文件 arith 严格 cc 链接" "$(head -2 "$W/cc.err")"
fi

# ---- 4. 输出布局：module a.b / 相对路径 / basename / 越出 cwd ----
printf 'module a.b;\nint add(int x, int y) { return x + y; }\n' >"$W/src/mod.c6"
printf 'int bar(void) { return 3; }\n' >"$W/proj/foo/bar.c6"

"$C6C99" --emit-c99 -o "$W/out/" "$W/src/mod.c6" >"$W/m.out" 2>"$W/m.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/out/a/b.c" ]; then
    ok "module a.b -> <dir>/a/b.c（自动建子目录）"
else
    bad "module a.b 映射" "rc=$rc $(head -1 "$W/m.err")"
fi
if [ -f "$W/out/a/b.c" ] && "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror \
        -c -o "$W/bin/mod.o" "$W/out/a/b.c" >"$W/cc.out" 2>"$W/cc.err"; then
    ok "module 输出严格 cc -c"
else
    bad "module 输出严格 cc -c" "$(head -2 "$W/cc.err")"
fi

(cd "$W/proj" && "$C6C99" --emit-c99 -o "$W/rel/" foo/bar.c6) \
    >"$W/r.out" 2>"$W/r.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/rel/foo/bar.c" ]; then
    ok "相对路径 foo/bar.c6 -> <dir>/foo/bar.c"
else
    bad "相对路径映射" "rc=$rc $(head -1 "$W/r.err")"
fi

"$C6C99" --emit-c99 -o "$W/abs/" "$W/proj/foo/bar.c6" \
    >"$W/a.out" 2>"$W/a.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/abs/bar.c" ]; then
    ok "绝对路径 -> <dir>/<basename>.c"
else
    bad "绝对路径映射" "rc=$rc $(head -1 "$W/a.err")"
fi

(cd "$W/proj" && "$C6C99" --emit-c99 -o "$W/esc/" ../proj/foo/bar.c6) \
    >"$W/e.out" 2>"$W/e.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/esc/bar.c" ]; then
    ok "越出 cwd 的路径 -> <dir>/<basename>.c"
else
    bad "越出 cwd 映射" "rc=$rc $(head -1 "$W/e.err")"
fi

# 单输入 -o out.c（逐文件模式）写指定文件
"$C6C99" --emit-c99 -o "$W/one.c" "$W/src/mod.c6" >"$W/one.out" 2>"$W/one.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/one.c" ]; then
    ok "单输入 -o out.c 逐文件模式写该文件"
else
    bad "单输入 -o out.c" "rc=$rc $(head -1 "$W/one.err")"
fi

# 不给 -o：逐文件写当前目录 <basename>.c；单文件写 a.c
mkdir -p "$W/cwd1" "$W/cwd2"
(cd "$W/cwd1" && "$C6C99" "$W/proj/foo/bar.c6") >"$W/c1.out" 2>"$W/c1.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/cwd1/bar.c" ]; then
    ok "不给 -o 逐文件写当前目录 <basename>.c"
else
    bad "不给 -o 逐文件默认" "rc=$rc $(head -1 "$W/c1.err")"
fi
(cd "$W/cwd2" && "$C6C99" --single-c "$BENCH/arith.c6") >"$W/c2.out" 2>"$W/c2.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/cwd2/a.c" ]; then
    ok "不给 -o 单文件写 a.c"
else
    bad "不给 -o 单文件默认" "rc=$rc $(head -1 "$W/c2.err")"
fi

# ---- 5. -o 规则与错误 ----
"$C6C99" --emit-c99 -o "$W/two.c" "$W/src/mod.c6" "$W/proj/foo/bar.c6" \
    >"$W/x.out" 2>"$W/x.err"
rc=$?
if [ "$rc" = 2 ] && grep -q -- '--single-c' "$W/x.err" && [ ! -e "$W/two.c" ]; then
    ok "多输入 + -o 文件（无 --single-c）退出 2"
else
    bad "多输入 + -o 文件" "rc=$rc $(cat "$W/x.err")"
fi

mkdir -p "$W/dirout"
"$C6C99" --emit-c99 --single-c -o "$W/dirout/" "$W/src/mod.c6" \
    >"$W/y.out" 2>"$W/y.err"
rc=$?
if [ "$rc" = 2 ] && [ -z "$(ls -A "$W/dirout")" ]; then
    ok "--single-c + -o <dir>/ 退出 2"
else
    bad "--single-c + -o <dir>/" "rc=$rc $(cat "$W/y.err")"
fi

printf 'int f1(void){return 1;}\n' >"$W/other/same.c6"
# 两个输入映射到同一个输出（不同目录的同名文件）-> rc2 并报出两者
cp "$W/proj/foo/bar.c6" "$W/other/bar.c6"
"$C6C99" --emit-c99 -o "$W/conf/" "$W/proj/foo/bar.c6" "$W/other/bar.c6" \
    >"$W/cf.out" 2>"$W/cf.err"
rc=$?
if [ "$rc" = 2 ] && grep -q 'bar.c6' "$W/cf.err" \
    && grep -q '输出路径冲突' "$W/cf.err"; then
    ok "输出路径冲突退出 2 且报出两个输入"
else
    bad "输出路径冲突" "rc=$rc $(cat "$W/cf.err")"
fi

# ---- 6. --dump-ast / --check / 解析错误不写半截输出 ----
"$C6C99" --dump-ast "$W/src/mod.c6" >"$W/dump.out" 2>"$W/dump.err"
rc=$?
if [ "$rc" = 0 ] && grep -q '^(unit' "$W/dump.out"; then
    ok "--dump-ast 打印 ast_dump 并退出 0"
else
    bad "--dump-ast" "rc=$rc $(head -1 "$W/dump.err")"
fi

"$C6C99" --check -o "$W/check.c" "$W/src/mod.c6" >"$W/ch.out" 2>"$W/ch.err"
rc=$?
if [ "$rc" = 0 ] && [ ! -e "$W/check.c" ]; then
    ok "--check 干净文件退出 0 且不写 .c"
else
    bad "--check 干净文件" "rc=$rc $(head -1 "$W/ch.err")"
fi

printf 'int main(void) { int x = ; return x; }\n' >"$W/bad.c6"
"$C6C99" --check "$W/bad.c6" >"$W/bc.out" 2>"$W/bc.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'bad.c6:1:' "$W/bc.err" && grep -q 'error:' "$W/bc.err"; then
    ok "解析错误：file:line:col: error: 且退出 1"
else
    bad "解析错误诊断" "rc=$rc $(cat "$W/bc.err")"
fi
"$C6C99" -o "$W/badout.c" "$W/bad.c6" >"$W/bo.out" 2>"$W/bo.err"
rc=$?
if [ "$rc" = 1 ] && [ ! -e "$W/badout.c" ]; then
    ok "解析错误不写半截输出"
else
    bad "解析错误不写输出" "rc=$rc $(head -1 "$W/bo.err")"
fi

# ---- 7. --line-markers / -I 预处理 / 系统头保留 ----
"$C6C99" --line-markers --single-c -o "$W/lm.c" "$W/src/mod.c6" \
    >"$W/lm.out" 2>"$W/lm.err"
if [ $? = 0 ] && grep -q '#line ' "$W/lm.c"; then
    ok "--line-markers 发 #line"
else
    bad "--line-markers" "$(head -1 "$W/lm.err")"
fi

printf '#define K 7\n' >"$W/inc/defs.h"
printf '#include "defs.h"\n#include <stdio.h>\nint k(void) { return K; }\n' \
    >"$W/inc/pp.c6"
"$C6C99" --single-c -I "$W/inc" -o "$W/pp.c" "$W/inc/pp.c6" \
    >"$W/pp.out" 2>"$W/pp.err"
rc=$?
if [ "$rc" = 0 ] && grep -q 'return 7;' "$W/pp.c" \
    && grep -q '#include <stdio.h>' "$W/pp.c"; then
    ok "-I 预处理展开 #define 并保留系统 #include"
else
    bad "-I 预处理" "rc=$rc $(head -2 "$W/pp.err")"
fi
if "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -c \
        -o "$W/bin/pp.o" "$W/pp.c" >"$W/cc.out" 2>"$W/cc.err"; then
    ok "预处理产物严格 cc -c"
else
    bad "预处理产物严格 cc -c" "$(head -2 "$W/cc.err")"
fi

# ---- 8. c6c --emit-c99 转交等价 + C6_C99 ----
C6_C99="$C6C99" "$C6C" --emit-c99 --single-c -o "$W/viaenv.c" \
    "$BENCH/arith.c6" >"$W/v1.out" 2>"$W/v1.err"
rc=$?
if [ "$rc" = 0 ] && cmp -s "$W/arith.c" "$W/viaenv.c"; then
    ok "c6c --emit-c99 与 c6c99 产物逐字节一致"
else
    bad "c6c --emit-c99 转交" "rc=$rc $(head -1 "$W/v1.err")"
fi
"$C6C" --emit-c99 --single-c -o "$W/via.c" "$BENCH/arith.c6" \
    >"$W/v2.out" 2>"$W/v2.err"
rc=$?
if [ "$rc" = 0 ] && cmp -s "$W/arith.c" "$W/via.c"; then
    ok "c6c --emit-c99 自动找到同目录 c6c99"
else
    bad "c6c --emit-c99 同目录查找" "rc=$rc $(head -1 "$W/v2.err")"
fi
C6_C99=/no/such/c6c99 "$C6C" --emit-c99 --single-c -o "$W/no.c" \
    "$BENCH/arith.c6" >"$W/v3.out" 2>"$W/v3.err"
rc=$?
if [ "$rc" = 2 ] && grep -q 'C6_C99' "$W/v3.err"; then
    ok "C6_C99 指错退出 2 并点名"
else
    bad "C6_C99 指错" "rc=$rc $(cat "$W/v3.err")"
fi

# ---- 9. 单文件多个 main -> rc1 ----
printf 'int main(void) { return 0; }\n' >"$W/m1.c6"
printf 'int main(void) { return 1; }\n' >"$W/m2.c6"
"$C6C99" --single-c -o "$W/mm.c" "$W/m1.c6" "$W/m2.c6" \
    >"$W/mm.out" 2>"$W/mm.err"
rc=$?
if [ "$rc" = 1 ] && [ ! -e "$W/mm.c" ]; then
    ok "单文件多个 main 退出 1"
else
    bad "单文件多个 main" "rc=$rc $(head -1 "$W/mm.err")"
fi

# ---- 10. 不产生 .o / 临时文件残留 ----
(
    cd "$W/noobj" || exit 1
    "$C6C99" --single-c -o one.c "$BENCH/arith.c6" >/dev/null 2>&1
    "$C6C99" -o outdir/ "$BENCH/arith.c6" >/dev/null 2>&1
    "$C6C" --emit-c99 --single-c -o two.c "$BENCH/arith.c6" >/dev/null 2>&1
)
left=$(find "$W/noobj" -name '*.o' -print 2>/dev/null)
if [ -z "$left" ]; then
    ok "不产生 .o"
else
    bad "不产生 .o" "$left"
fi

echo "c99-cli: $pass 通过 / $fail 失败"
[ "$fail" -eq 0 ] || exit 1
exit 0
