#!/bin/sh
# public c6c --emit-c（c6 -> std AST -> 可读 C99）CLI 回归。
#
# 口径（docs/design/c99-switch-surface.md §8b 6a/6b）：
#   * 默认真实逐文件输出：-o <已存在目录> 一律按输入 basename 拍平成 <dir>/<name>.c；
#     module 与输入子目录都不再改输出层级，并反钉 src/foo.c、a/b.c 等旧路径不存在；
#     不自动 mkdir，所以正例先建输出目录；
#   * 单文件模式 --single-c：-o out.c 写 out.c，不给 -o 写 a.c；与 -o <dir>/ 互斥；
#   * 多输入 + -o out.c 且无 --single-c -> rc2；两个输入映射同一输出 -> rc2 并报出两者；
#   * 纯 C 子集 bench 单文件/逐文件产物都能被
#     `cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror` 严格编译，运行退出码与 native 一致；
#   * public --dump-ast / --check / --line-markers / -I 预处理 / -h；未知选项与缺参数 rc2；
#   * 不产生 .o / 临时文件残留。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C=${C6C:-$HERE/../build/c6c}
CC=${CC:-cc}
BENCH="$ROOT/c6c/bench/c99"

if [ ! -x "$C6C" ]; then
    echo "c99-cli: 找不到可执行的 c6c：$C6C" >&2
    exit 1
fi
# 相对路径要绝对化：测试会在临时 cwd 子 shell 里调 c6c。
case "$C6C" in
/*) ;;
*) C6C="$(cd "$(dirname "$C6C")" && pwd)/$(basename "$C6C")" ;;
esac

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/noobj" "$W/src" "$W/proj/foo" "$W/inc" "$W/other" \
    "$W/pf" "$W/out" "$W/rel" "$W/abs" "$W/esc" "$W/conf"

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
"$C6C" -h >"$W/help.out" 2>"$W/help.err"
rc=$?
if [ "$rc" = 0 ] && grep -q '用法' "$W/help.out"; then
    ok "-h 退出 0 且打印用法"
else
    bad "-h" "rc=$rc $(head -1 "$W/help.err")"
fi
"$C6C" --no-such-option >"$W/o.out" 2>"$W/o.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "未知选项退出 2"
else
    bad "未知选项退出 2" "rc=$rc"
fi
"$C6C" >"$W/o.out" 2>"$W/o.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "无输入退出 2"
else
    bad "无输入退出 2" "rc=$rc"
fi
"$C6C" -o >"$W/o.out" 2>"$W/o.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "-o 缺参数退出 2"
else
    bad "-o 缺参数退出 2" "rc=$rc"
fi

# ---- 2. 单文件模式：严格编译 + 运行对比（arith / array 两个 bench）----
for b in arith array; do
    "$C6C" --emit-c --single-c -o "$W/$b.c" "$BENCH/$b.c6" \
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
"$C6C" --emit-c -o "$W/pf/" "$BENCH/arith.c6" "$BENCH/array.c6" \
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

# ---- 4. 输出布局：module / 相对路径 / 绝对路径都按 basename 拍平 ----
printf 'module a.b;\nint add(int x, int y) { return x + y; }\n' >"$W/src/mod.c6"
printf 'int bar(void) { return 3; }\n' >"$W/proj/foo/bar.c6"

"$C6C" --emit-c -o "$W/out/" "$W/src/mod.c6" >"$W/m.out" 2>"$W/m.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/out/mod.c" ] \
    && [ ! -e "$W/out/a/b.c" ] && [ ! -e "$W/out/src/mod.c" ]; then
    ok "module a.b + src/mod.c6 -> <dir>/mod.c（反钉 a/b.c 与 src/mod.c）"
else
    bad "module basename 映射" "rc=$rc $(head -1 "$W/m.err")"
fi
if [ -f "$W/out/mod.c" ] && "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror \
        -c -o "$W/bin/mod.o" "$W/out/mod.c" >"$W/cc.out" 2>"$W/cc.err"; then
    ok "module 输出严格 cc -c"
else
    bad "module 输出严格 cc -c" "$(head -2 "$W/cc.err")"
fi

(cd "$W/proj" && "$C6C" --emit-c -o "$W/rel/" foo/bar.c6) \
    >"$W/r.out" 2>"$W/r.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/rel/bar.c" ] && [ ! -e "$W/rel/foo/bar.c" ]; then
    ok "相对路径 foo/bar.c6 -> <dir>/bar.c（反钉 foo/bar.c）"
else
    bad "相对路径 basename 映射" "rc=$rc $(head -1 "$W/r.err")"
fi

"$C6C" --emit-c -o "$W/abs/" "$W/proj/foo/bar.c6" \
    >"$W/a.out" 2>"$W/a.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/abs/bar.c" ] && [ ! -e "$W/abs/foo/bar.c" ]; then
    ok "绝对路径 -> <dir>/<basename>.c"
else
    bad "绝对路径映射" "rc=$rc $(head -1 "$W/a.err")"
fi

(cd "$W/proj" && "$C6C" --emit-c -o "$W/esc/" ../proj/foo/bar.c6) \
    >"$W/e.out" 2>"$W/e.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/esc/bar.c" ] && [ ! -e "$W/esc/foo/bar.c" ]; then
    ok "越出 cwd 的路径 -> <dir>/<basename>.c"
else
    bad "越出 cwd 映射" "rc=$rc $(head -1 "$W/e.err")"
fi

# 单输入 -o out.c（逐文件模式）写指定文件
"$C6C" --emit-c -o "$W/one.c" "$W/src/mod.c6" >"$W/one.out" 2>"$W/one.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/one.c" ]; then
    ok "单输入 -o out.c 逐文件模式写该文件"
else
    bad "单输入 -o out.c" "rc=$rc $(head -1 "$W/one.err")"
fi

# 不给 -o：逐文件写当前目录 <basename>.c；单文件写 a.c
mkdir -p "$W/cwd1" "$W/cwd2"
(cd "$W/cwd1" && "$C6C" --emit-c "$W/proj/foo/bar.c6") >"$W/c1.out" 2>"$W/c1.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/cwd1/bar.c" ]; then
    ok "不给 -o 逐文件写当前目录 <basename>.c"
else
    bad "不给 -o 逐文件默认" "rc=$rc $(head -1 "$W/c1.err")"
fi
(cd "$W/cwd2" && "$C6C" --emit-c --single-c "$BENCH/arith.c6") >"$W/c2.out" 2>"$W/c2.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/cwd2/a.c" ]; then
    ok "不给 -o 单文件写 a.c"
else
    bad "不给 -o 单文件默认" "rc=$rc $(head -1 "$W/c2.err")"
fi

# ---- 5. -o 规则与错误 ----
"$C6C" --emit-c -o "$W/two.c" "$W/src/mod.c6" "$W/proj/foo/bar.c6" \
    >"$W/x.out" 2>"$W/x.err"
rc=$?
if [ "$rc" = 2 ] && grep -q -- '--single-c' "$W/x.err" && [ ! -e "$W/two.c" ]; then
    ok "多输入 + -o 文件（无 --single-c）退出 2"
else
    bad "多输入 + -o 文件" "rc=$rc $(cat "$W/x.err")"
fi

mkdir -p "$W/dirout"
"$C6C" --emit-c --single-c -o "$W/dirout/" "$W/src/mod.c6" \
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
"$C6C" --emit-c -o "$W/conf/" "$W/proj/foo/bar.c6" "$W/other/bar.c6" \
    >"$W/cf.out" 2>"$W/cf.err"
rc=$?
if [ "$rc" = 2 ] && grep -q 'bar.c6' "$W/cf.err" \
    && grep -q '输出路径冲突' "$W/cf.err"; then
    ok "输出路径冲突退出 2 且报出两个输入"
else
    bad "输出路径冲突" "rc=$rc $(cat "$W/cf.err")"
fi

# ---- 6. --dump-ast / --check / 解析错误不写半截输出 ----
"$C6C" --emit-c --dump-ast "$W/src/mod.c6" >"$W/dump.out" 2>"$W/dump.err"
rc=$?
if [ "$rc" = 0 ] && grep -q '^(unit' "$W/dump.out"; then
    ok "--dump-ast 打印 ast_dump 并退出 0"
else
    bad "--dump-ast" "rc=$rc $(head -1 "$W/dump.err")"
fi

"$C6C" --emit-c --check -o "$W/check.c" "$W/src/mod.c6" >"$W/ch.out" 2>"$W/ch.err"
rc=$?
if [ "$rc" = 0 ] && [ ! -e "$W/check.c" ]; then
    ok "--check 干净文件退出 0 且不写 .c"
else
    bad "--check 干净文件" "rc=$rc $(head -1 "$W/ch.err")"
fi

printf 'int main(void) { int x = ; return x; }\n' >"$W/bad.c6"
"$C6C" --emit-c --check "$W/bad.c6" >"$W/bc.out" 2>"$W/bc.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'bad.c6:1:' "$W/bc.err" && grep -q 'error:' "$W/bc.err"; then
    ok "解析错误：file:line:col: error: 且退出 1"
else
    bad "解析错误诊断" "rc=$rc $(cat "$W/bc.err")"
fi
"$C6C" --emit-c -o "$W/badout.c" "$W/bad.c6" >"$W/bo.out" 2>"$W/bo.err"
rc=$?
if [ "$rc" = 1 ] && [ ! -e "$W/badout.c" ]; then
    ok "解析错误不写半截输出"
else
    bad "解析错误不写输出" "rc=$rc $(head -1 "$W/bo.err")"
fi

# ---- 7. --line-markers / -I 预处理 / 系统头保留 ----
"$C6C" --emit-c --line-markers --single-c -o "$W/lm.c" "$W/src/mod.c6" \
    >"$W/lm.out" 2>"$W/lm.err"
if [ $? = 0 ] && grep -q '#line ' "$W/lm.c"; then
    ok "--line-markers 发 #line"
else
    bad "--line-markers" "$(head -1 "$W/lm.err")"
fi

printf '#define K 7\n' >"$W/inc/defs.h"
printf '#include "defs.h"\n#include <stdio.h>\nint k(void) { return K; }\n' \
    >"$W/inc/pp.c6"
"$C6C" --emit-c --single-c -I "$W/inc" -o "$W/pp.c" "$W/inc/pp.c6" \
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

# ---- 9. 单文件多个 main -> rc1 ----
printf 'int main(void) { return 0; }\n' >"$W/m1.c6"
printf 'int main(void) { return 1; }\n' >"$W/m2.c6"
"$C6C" --emit-c --single-c -o "$W/mm.c" "$W/m1.c6" "$W/m2.c6" \
    >"$W/mm.out" 2>"$W/mm.err"
rc=$?
if [ "$rc" = 1 ] && [ ! -e "$W/mm.c" ]; then
    ok "单文件多个 main 退出 1"
else
    bad "单文件多个 main" "rc=$rc $(head -1 "$W/mm.err")"
fi

# ---- 10. c6 裸 tag 名（§3.7）：struct/union/enum 自动 typedef ----
# 源码按 c6 惯例写：struct/union/enum 的 tag 名本身就是类型名，原型/成员/
# 局部变量/返回值和形参里都可以不带关键字裸用。生成的 C99 必须补同名
# typedef，且与源码里手写的 `typedef struct Box Box;` 不重复。
cat >"$W/baretag.c6" <<'EOF'
/* c6 惯用写法：tag 名本身就是类型名（grammar §3.7），struct/union/enum 三种
 * 都要能在原型、成员、局部变量、返回值、形参里裸用。 */
#include <stdio.h>

struct Point {
    int x;
    double[:] v;
};

struct Box {
    int w;
    int h;
};
typedef struct Box Box;         /* 手写恒等 typedef：产物里不能再补一条 */

union Word {
    unsigned int u;
    int i;
};

enum Color {
    RED = 1,
    GREEN = 2,
    BLUE = 4
};

int norm(Point *self)
{
    int i = 0;
    double total = 0.0;
    for (i = 0; i < (int)self->v.len; i++)
        total += self->v.data[i];
    return (int)total;
}

Point make_point(int x, double[:] v)
{
    Point p = { 0 };
    p.x = x;
    p.v = v;
    return p;
}

int area(Box *self) { return self->w * self->h; }
int bits(Word *self) { return self->i; }
Color next_color(Color c) { return (Color)((int)c + 1); }

int main(void)
{
    double arr[2] = { 3.0, 4.0 };
    Point p = make_point(7, arr);
    Point *q = &p;
    Box b = { 3, 5 };
    Box b2 = { 2, 4 };
    Word w = { 0 };
    Color c = GREEN;

    w.i = 9;
    printf("%d %d %d %d\n", p.x, q->norm(), (&b)->area(), b2.area());
    printf("%d %f %d\n", w.bits(), (double)p.x, (int)next_color(c));
    return 0;
}
EOF
"$C6C" --emit-c --single-c -o "$W/baretag.c" "$W/baretag.c6" \
    >"$W/bt.emit.out" 2>"$W/bt.emit.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/baretag.c" ]; then
    ok "裸 tag 名（struct/union/enum）单文件发射"
else
    bad "裸 tag 名单文件发射" "rc=$rc $(head -1 "$W/bt.emit.err")"
fi
n_pt=$(grep -c -x 'typedef struct Point Point;' "$W/baretag.c")
n_box=$(grep -c -x 'typedef struct Box Box;' "$W/baretag.c")
n_wd=$(grep -c -x 'typedef union Word Word;' "$W/baretag.c")
n_cl=$(grep -c -x 'typedef enum Color Color;' "$W/baretag.c")
if [ "$n_pt" = 1 ] && [ "$n_box" = 1 ] && [ "$n_wd" = 1 ] && [ "$n_cl" = 1 ]; then
    ok "§3.7 自动 typedef：struct/union/enum 各一条且与手写 typedef 不重复"
else
    bad "§3.7 自动 typedef 条数" \
        "Point=$n_pt Box=$n_box Word=$n_wd Color=$n_cl"
fi
tline=$(grep -n -x 'typedef struct Point Point;' "$W/baretag.c" | cut -d: -f1)
uline=$(grep -n '^Point make_point(' "$W/baretag.c" | head -1 | cut -d: -f1)
if [ -n "$tline" ] && [ -n "$uline" ] && [ "$tline" -lt "$uline" ] \
    && grep -q '^int32_t Point_norm(Point \*self);$' "$W/baretag.c" \
    && grep -q '^int32_t Word_bits(Word \*self);$' "$W/baretag.c" \
    && grep -q '^Color next_color(Color c);$' "$W/baretag.c"; then
    ok "§3.7 裸名作形参/返回值，且 typedef 在使用点之前"
else
    bad "§3.7 裸名用法/发射次序" "typedef=$tline use=$uline"
fi
if strict_cc "$W/bin/baretag_c99" "$W/baretag.c"; then
    ok "裸 tag 名产物严格 cc 编译+链接"
else
    bad "裸 tag 名产物严格 cc" "$(head -2 "$W/cc.err")"
fi
"$W/bin/baretag_c99" >"$W/bt.c99.out" 2>&1
crc=$?
"$C6C" -o "$W/bin/baretag_native" "$W/baretag.c6" \
    >"$W/bt.nat.out" 2>"$W/bt.nat.err"
if [ $? != 0 ]; then
    bad "native 裸 tag 名编译" "$(head -1 "$W/bt.nat.err")"
else
    "$W/bin/baretag_native" >"$W/bt.native.out" 2>&1
    nrc=$?
    if [ "$crc" = "$nrc" ] && cmp -s "$W/bt.c99.out" "$W/bt.native.out"; then
        ok "裸 tag 名运行输出+退出码与 native 一致（$crc）"
    else
        bad "裸 tag 名运行" "c99=$crc native=$nrc $(head -1 "$W/bt.c99.out")"
    fi
fi

# ---- 11. 自动 helper 与用户声明的次序（批次 2 / slice）----
# 发射次序必须是「接口值类型 → 裸 tag 自动 typedef → 用户 typedef → 自动
# helper（c6_slice_* / c6_tuple_* / c6_gen_*）→ struct/union/enum 定义」：
# helper 的体裸用用户别名（`struct c6_slice_Row { Row *data; }`），别名没先
# 成型就是 unknown type name；反过来用户结构体可能按值内嵌 helper
# （`struct Holder { int[:] s; }`），helper 排在后面又成 incomplete type。
# 两头都要卡住，否则 tests/slice.c6 这类语料在 strict cc 下必挂。
cat >"$W/sliceord.c6" <<'EOF'
#include <stdio.h>

struct Pair { int a, b; };
typedef int Row[3];                 /* 数组作元素类型需要先起名字 */

int row_sum(Row[:] rs)
{
    int i = 0, total = 0;
    for (i = 0; i < (int)rs.len; i++)
        total += rs.data[i][0] + rs.data[i][1] + rs.data[i][2];
    return total;
}

int pair_sum(struct Pair[:] ps)
{
    int i = 0, total = 0;
    for (i = 0; i < (int)ps.len; i++)
        total += ps[i].a + ps[i].b;
    return total;
}

/* 结构体按值内嵌自动 helper：helper 定义必须先于结构体定义 */
struct Holder { int[:] s; Row[:] r; };

int slice_total(int[:] s)
{
    int total = 0;
    foreach (int v = s) {
        total += v;
    }
    return total;
}

int main(void)
{
    Row rows[2] = { { 1, 2, 3 }, { 4, 5, 6 } };
    struct Pair ps[2] = { { 1, 2 }, { 3, 4 } };
    int a[4] = { 10, 20, 30, 40 };
    Row[:] rs = rows;
    struct Pair[:] pvs = ps;
    int[:] av = a;
    struct Holder h = { 0 };

    h.s.data = a;
    h.s.len = 4;
    h.r.data = rows;
    h.r.len = 2;
    printf("%d %d %d %d\n", row_sum(rs), pair_sum(pvs), slice_total(av),
           (int)h.s.len + (int)h.r.len);
    return 0;
}
EOF
"$C6C" --emit-c --single-c -o "$W/sliceord.c" "$W/sliceord.c6" \
    >"$W/so.emit.out" 2>"$W/so.emit.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/sliceord.c" ]; then
    ok "别名元素切片（Row[:] / struct Pair[:]）单文件发射"
else
    bad "别名元素切片发射" "rc=$rc $(head -1 "$W/so.emit.err")"
fi
td_line=$(grep -n '^typedef int32_t Row\[3\];' "$W/sliceord.c" | head -1 | cut -d: -f1)
sr_line=$(grep -n '^struct c6_slice_Row {' "$W/sliceord.c" | head -1 | cut -d: -f1)
si_line=$(grep -n '^struct c6_slice_i32 {' "$W/sliceord.c" | head -1 | cut -d: -f1)
hd_line=$(grep -n '^struct Holder {' "$W/sliceord.c" | head -1 | cut -d: -f1)
if [ -n "$td_line" ] && [ -n "$sr_line" ] && [ -n "$si_line" ] && [ -n "$hd_line" ] \
    && [ "$td_line" -lt "$sr_line" ] && [ "$si_line" -lt "$hd_line" ]; then
    ok "helper 夹在用户 typedef 与聚合定义之间（Row=$td_line < c6_slice_Row=$sr_line; c6_slice_i32=$si_line < Holder=$hd_line）"
else
    bad "helper 发射次序" "typedef=$td_line slice_Row=$sr_line slice_i32=$si_line Holder=$hd_line"
fi
if strict_cc "$W/bin/sliceord_c99" "$W/sliceord.c"; then
    ok "别名元素切片产物严格 cc 编译+链接"
else
    bad "别名元素切片严格 cc" "$(head -2 "$W/cc.err")"
fi
"$W/bin/sliceord_c99" >"$W/so.c99.out" 2>&1
crc=$?
"$C6C" -o "$W/bin/sliceord_native" "$W/sliceord.c6" \
    >"$W/so.nat.out" 2>"$W/so.nat.err"
if [ $? != 0 ]; then
    bad "native 别名元素切片编译" "$(head -1 "$W/so.nat.err")"
else
    "$W/bin/sliceord_native" >"$W/so.native.out" 2>&1
    nrc=$?
    if [ "$crc" = "$nrc" ] && cmp -s "$W/so.c99.out" "$W/so.native.out"; then
        ok "别名元素切片运行输出+退出码与 native 一致（$crc）"
    else
        bad "别名元素切片运行" "c99=$crc:$(head -1 "$W/so.c99.out") native=$nrc:$(head -1 "$W/so.native.out")"
    fi
fi

# ---- 12. 逐文件模式的类型定义去重（批次 2 / iface_agg）----
# 顶层 `struct P mk(...)` 会让 parse 额外登记一条空的 AD_STRUCT（接口签名重放
# 的副产物）。单文件模式靠跨 unit 集合去重，逐文件模式以前漏了这一步，同一个
# .c 里发两遍 `struct P`（第二遍还是空体）→ redefinition of 'struct P'。
cat >"$W/typdup.c6" <<'EOF'
#include <stdio.h>

struct P { int x, y; };

interface Box {
    struct P mk(int x);
    int total(struct P p);
}

struct P mk(struct P *self, int x)
{
    struct P r = { 0 };
    r.x = self->x + x;
    r.y = self->y + x;
    return r;
}

int total(struct P *self, struct P p)
{
    return self->x + self->y + p.x + p.y;
}

int main(void)
{
    struct P a = { 1, 2 };
    struct P b = a.mk(10);
    printf("%d %d %d\n", b.x, b.y, a.total(b));
    return 0;
}
EOF
mkdir -p "$W/td"
"$C6C" --emit-c -o "$W/td/" "$W/typdup.c6" \
    >"$W/td.emit.out" 2>"$W/td.emit.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/td/typdup.c" ]; then
    ok "接口聚合签名逐文件发射"
else
    bad "接口聚合签名逐文件发射" "rc=$rc $(head -1 "$W/td.emit.err")"
fi
"$C6C" --emit-c --single-c -o "$W/typdup_1c.c" "$W/typdup.c6" \
    >>"$W/td.emit.out" 2>>"$W/td.emit.err"
n_sp=$(grep -c '^struct P {' "$W/td/typdup.c")
n_sp1=$(grep -c '^struct P {' "$W/typdup_1c.c")
if [ "$n_sp" = 1 ] && [ "$n_sp1" = 1 ]; then
    ok "同一 typedef 逐文件/单文件都只发一份（struct P=1）"
else
    bad "类型定义去重" "perfile=$n_sp single=$n_sp1"
fi
if strict_cc "$W/bin/typdup_c99" "$W/td/typdup.c"; then
    ok "去重后逐文件产物严格 cc 编译+链接"
else
    bad "去重后逐文件产物严格 cc" "$(head -3 "$W/cc.err")"
fi
"$W/bin/typdup_c99" >"$W/td.c99.out" 2>&1
crc=$?
"$C6C" -o "$W/bin/typdup_native" "$W/typdup.c6" \
    >"$W/td.nat.out" 2>"$W/td.nat.err"
if [ $? != 0 ]; then
    bad "native 接口聚合签名编译" "$(head -1 "$W/td.nat.err")"
else
    "$W/bin/typdup_native" >"$W/td.native.out" 2>&1
    nrc=$?
    if [ "$crc" = "$nrc" ] && cmp -s "$W/td.c99.out" "$W/td.native.out"; then
        ok "接口聚合签名运行输出+退出码与 native 一致（$crc）"
    else
        bad "接口聚合签名运行" "c99=$crc:$(head -1 "$W/td.c99.out") native=$nrc:$(head -1 "$W/td.native.out")"
    fi
fi

# ---- 13. foreach 的迭代器协议形式（批次 7）----
# `foreach (T v = it)` 里 it 既不是切片也不是定长数组时，按 has()/next() 降级成
# `while (S_has(&槽)) { T v = S_next(&槽); body }`（同旧后端 parse_gen.c6 的
# is_iter 分支）。要点：可迭代表达式只求值一次；值形态推进隐藏槽副本、原对象
# 不动；指针形态直接持有指针、推进原对象；接口形态走 vtable；`_` 绑定照样
# 推进；数组的元素类型是迭代器时仍按下标迭代。
cat >"$W/iterform.c6" <<'EOF'
#include <stdio.h>

struct Countdown { int n; };

int has(struct Countdown *s) { return s->n > 0; }
int next(struct Countdown *s) { return s->n--; }

interface IntIter {
    int has();
    int next();
}

int bind(struct Countdown *s) { return (int)(size_t)s; }

static int sum_val(int n)
{
    struct Countdown c = { n };
    int total = 0;
    foreach (int v = c) {
        total += v;
    }
    printf("val rest=%d total=%d\n", c.n, total);
    return total;
}

static int sum_ptr(int n)
{
    struct Countdown c = { n };
    int total = 0;
    foreach (int v = &c) {
        total += v;
    }
    printf("ptr rest=%d total=%d\n", c.n, total);
    return total;
}

static int sum_iface(IntIter it)
{
    int total = 0;
    foreach (int v = it) {
        total += v;
    }
    printf("iface=%d\n", total);
    return total;
}

static int drop(int n)
{
    struct Countdown c = { n };
    int k = 0;
    foreach (int _ = c) {
        k++;
    }
    return k;
}

static int brk(int n)
{
    struct Countdown c = { n };
    int total = 0;
    foreach (int v = c) {
        if (v == 3)
            continue;
        if (v == 1)
            break;
        total += v;
    }
    return total;
}

static int arr_cnt(void)
{
    struct Countdown cs[2] = { { 2 }, { 3 } };
    int k = 0;
    foreach ((size_t i, struct Countdown v) = cs) {
        (void)i;
        if (v.n > 0)
            k++;
    }
    return k;
}

int main(void)
{
    struct Countdown d = { 4 };
    sum_val(4);
    sum_ptr(4);
    printf("%d %d\n", drop(4), brk(4));
    sum_iface(d);
    printf("%d\n", arr_cnt());
    return 0;
}
EOF
"$C6C" --emit-c --single-c -o "$W/iterform.c" "$W/iterform.c6" \
    >"$W/it.emit.out" 2>"$W/it.emit.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$W/iterform.c" ]; then
    ok "迭代器协议 foreach 发射（不再报 iterator unsupported）"
else
    bad "迭代器协议 foreach 发射" "rc=$rc $(head -1 "$W/it.emit.err")"
fi
if grep -q 'unsupported' "$W/it.emit.err" 2>/dev/null; then
    bad "迭代器协议不应有未支持构造" "$(grep -m1 unsupported "$W/it.emit.err")"
elif grep -q 'while (Countdown_has(&c6it' "$W/iterform.c" \
    && grep -q 'while (Countdown_has(c6it' "$W/iterform.c" \
    && grep -q 'while (((c6it2).vt->has)((c6it2).obj)' "$W/iterform.c"; then
    ok "降级形态为 while(has)/next（值形态带 &、指针形态不带、接口形态走 vtable）"
else
    bad "迭代器降级形态" "$(grep -n 'while (' "$W/iterform.c" | head -3 | tr '\n' ' ')"
fi
if strict_cc "$W/bin/iterform_c99" "$W/iterform.c"; then
    ok "迭代器协议产物严格 cc 编译+链接"
else
    bad "迭代器协议产物严格 cc" "$(head -3 "$W/cc.err")"
fi
"$W/bin/iterform_c99" >"$W/it.c99.out" 2>&1
crc=$?
"$C6C" -o "$W/bin/iterform_native" "$W/iterform.c6" \
    >"$W/it.nat.out" 2>"$W/it.nat.err"
if [ $? != 0 ]; then
    bad "native 迭代器协议编译" "$(head -1 "$W/it.nat.err")"
else
    "$W/bin/iterform_native" >"$W/it.native.out" 2>&1
    nrc=$?
    if [ "$crc" = "$nrc" ] && cmp -s "$W/it.c99.out" "$W/it.native.out"; then
        ok "迭代器协议运行语义与 native 一致（$crc：$(tr '\n' '|' < "$W/it.c99.out")）"
    else
        bad "迭代器协议运行" "c99=$crc:$(head -1 "$W/it.c99.out") native=$nrc:$(head -1 "$W/it.native.out")"
    fi
fi

# ---- 14. 不产生 .o / 临时文件残留 ----
(
    cd "$W/noobj" || exit 1
    "$C6C" --emit-c --single-c -o one.c "$BENCH/arith.c6" >/dev/null 2>&1
    mkdir -p outdir
    "$C6C" --emit-c -o outdir/ "$BENCH/arith.c6" >/dev/null 2>&1
    "$C6C" --emit-c --single-c -o two.c "$BENCH/arith.c6" >/dev/null 2>&1
)
left=$(find "$W/noobj" -name '*.o' -print 2>/dev/null)
if [ -z "$left" ]; then
    ok "不产生 .o"
else
    bad "不产生 .o" "$left"
fi

# ---- 15. 门槛 0：旧后端自己的「静默错值/产物编不过」逐条钉住 ----
# 语料口径（c6c/tests/c/*.c 是 C 源文件，直接喂两个后端）：同一段 C，
# native = `c6c f.c -o bin`，新后端 = `c6c --emit-c --single-c
# --c99-runtime=inline -o out.c f.c` 再 strict cc；判据 = 严格编译通过
# 且运行 stdout + 退出码与 native 一致。这里带的是最小自足样本（不依赖
# 语料文件，语料增删不会让本用例漂移），每条对应一次修复。
gate_case() {
    name=$1
    f="$W/g_$name.c"
    cat >"$f"
    "$C6C" -o "$W/bin/${name}_nat" "$f" >"$W/g_$name.nat.cb" 2>&1
    if [ $? != 0 ]; then
        bad "门槛0 $name native 编译" "$(head -1 "$W/g_$name.nat.cb")"
        return
    fi
    "$W/bin/${name}_nat" >"$W/g_$name.nat.out" 2>&1
    nrc=$?
    "$C6C" --emit-c --single-c --c99-runtime=inline -o "$W/g_$name.99.c" "$f" \
        >"$W/g_$name.em.out" 2>"$W/g_$name.em.err"
    rc=$?
    if [ "$rc" != 0 ] || [ ! -s "$W/g_$name.99.c" ]; then
        bad "门槛0 $name 发射" "rc=$rc $(head -1 "$W/g_$name.em.err")"
        return
    fi
    if ! strict_cc "$W/bin/${name}_99" "$W/g_$name.99.c"; then
        bad "门槛0 $name 产物严格 cc 编不过" "$(head -2 "$W/cc.err")"
        return
    fi
    "$W/bin/${name}_99" >"$W/g_$name.99.out" 2>&1
    crc=$?
    if [ "$crc" = "$nrc" ] && cmp -s "$W/g_$name.99.out" "$W/g_$name.nat.out"; then
        ok "门槛0 $name 严格编译+运行与 native 一致（rc=$crc：$(tr '\n' '|' < "$W/g_$name.99.out")）"
    else
        bad "门槛0 $name 静默错值" \
            "c99=$crc:$(head -1 "$W/g_$name.99.out") native=$nrc:$(head -1 "$W/g_$name.nat.out")"
    fi
}

# signed_load：int8/int16 槽加载必须按符号扩展，unsigned char 槽必须发成
# unsigned char（以前一律发 char，%u 打出 4294967295）
gate_case gate_char <<'EOF'
#include <stdio.h>
signed char g_c = -3;
short g_s = -2;
int g_i = -1;
unsigned char g_uc = 0xFF;
unsigned short g_us = 0xFFFF;
unsigned int g_ui = 0xFFFFFFFFu;
int main(void)
{
    printf("globals %d %d %d %u %u %u\n", g_c, g_s, g_i, g_uc, g_us, g_ui);
    return 0;
}
EOF

# unary_promote + const_usual_conv：整型提升与窄整型的符号性（signed char
# 槽以前被发成 char/unsigned，比较、乘法和 sizeof(+c) 全走错支）。混符号
# 比较不进样本——gcc 对 `int < unsigned` 本身就给 -Wsign-compare，那不是
# 发射器的错，别让严格门禁替我们背锅。
gate_case gate_conv <<'EOF'
#include <stdio.h>
int main(void)
{
    signed char sc = -1;
    unsigned char uc = 200;
    int wide = 0;
    if (sc < uc)
        wide += 1;
    if (uc * 2 == 400)
        wide += 2;
    if ((int)sizeof(+sc) == 4 && (int)sizeof(+uc) == 4)
        wide += 4;
    printf("conv %d\n", wide);
    return 0;
}
EOF

# vla_param / vla_multi / realworld：二维/三维数组形参的维度顺序必须按源码
# 顺序发（以前 a[m][n] 发成 a[n][m]、a[][3] 发成 a[3][]），VLA 直通不许砍
gate_case gate_vla2d <<'EOF'
#include <stdio.h>
static int fill(int m, int n, int a[m][n])
{
    int i = 0;
    int j = 0;
    for (i = 0; i < m; i++)
        for (j = 0; j < n; j++)
            a[i][j] = i * 10 + j;
    return a[1][2];
}
int main(void)
{
    int m = 3;
    int n = 4;
    int b[m][n];
    int r = 0;
    r = fill(m, n, b);
    printf("vla %d %d %d\n", r, b[2][3], b[0][1]);
    return 0;
}
EOF

gate_case gate_multidim <<'EOF'
#include <stdio.h>
static int colsum(int rows, int a[][3], int col)
{
    int i = 0;
    int s = 0;
    for (i = 0; i < rows; i++)
        s += a[i][col];
    return s;
}
static int cube(int x[2][2][2])
{
    return x[0][1][0] + x[1][0][1];
}
int main(void)
{
    static int g[2][3] = { { 1, 2, 3 }, { 4, 5, 6 } };
    static int c[2][2][2] = { { { 1, 2 }, { 3, 4 } }, { { 5, 6 }, { 7, 8 } } };
    printf("md %d %d\n", colsum(2, g, 1), cube(c));
    return 0;
}
EOF

# typedef_multi：一条 typedef 多个声明符（含数组/指针声明符、匿名聚合共享
# 定义体只发一次）
gate_case gate_typedefs <<'EOF'
#include <stdio.h>
typedef int A, B;
typedef struct {
    int i;
} Rec_Type, *Rec_Pointer;
typedef int Scalar, Arr2[2];
typedef enum { E1, E2 } Enum_A, *Enum_P;
int main(void)
{
    typedef unsigned long ULong, *ULongP;
    A a = 5;
    B b = 6;
    Rec_Type r = { 7 };
    Rec_Pointer rp = &r;
    Arr2 arr = { 8, 9 };
    Scalar s = 10;
    Enum_A e = E2;
    Enum_P ep = &e;
    ULong u = 11;
    ULongP up = &u;
    printf("td %d %d %d %d %d %d %d %lu\n",
           a, b, r.i, rp->i, arr[1], e, *ep, *up);
    if (s != 10)
        return 1;
    return 0;
}
EOF

# empty_agg_init：`typedef struct {} X;` 不能发成不完整类型，`= {}` 要成立
gate_case gate_empty_agg <<'EOF'
#include <stdio.h>
typedef struct {} empty_s;
struct Holder {
    int v;
    empty_s e;
};
empty_s ge = {};
struct Holder gh = { 7, {} };
int main(void)
{
    empty_s le = {};
    empty_s le2 = le;
    struct Holder lh = { 3, le2 };
    printf("ea %d %d\n", gh.v, lh.v);
    (void)ge;
    (void)le;
    (void)le2;
    return 0;
}
EOF

# paren_string_init + 相邻字符串拼接：初始化里的 ("x")/(("x")) 和 "a" "b"
# 不能丢内容（以前 ps_span 把整段括号文本盖进 AE_STR）
gate_case gate_parenstr <<'EOF'
#include <stdio.h>
struct nmiaction {
    int (*handler)(unsigned int);
    const char *name;
};
#define REG(fn, n) { (fn), (n), }
static int handler(unsigned int cmd)
{
    return (int)cmd;
}
static struct nmiaction act = REG(handler, "smp_stop");
static const char *direct = ("plain");
static const char *nested = (("nested"));
int main(void)
{
    if (act.handler(7) != 7)
        return 1;
    printf("ps %s %s %s\n", act.name, direct, nested);
    return 0;
}
EOF

gate_case gate_strcat <<'EOF'
#include <stdio.h>
#define NAME_PREFIX "c6-"
#define NAME_SUB "emitter"
int main(void)
{
    const char *full = "read" "able" "-c99";
    printf("sc %s %s\n", NAME_PREFIX NAME_SUB, full);
    return 0;
}
EOF

# c99-semantics：#undef 前用过的宏必须展开（以前阶段一提前把 defined 置 0，
# 整个文件的 CHK 都原样进产物 → 链接期 undefined reference）
gate_case gate_ppundef <<'EOF'
#include <stdio.h>
#define CHK(x) do { if (!(x)) return 1000 + (x); } while (0)
#define TWICE(x) ((x) + (x))
static int f(void)
{
    CHK(TWICE(2) == 4);
    CHK(TWICE(3) == 6);
    return 42;
}
#undef CHK
static int g(void)
{
    return TWICE(5);
}
#define CHK(x) ((x) + 1)
static int h(void)
{
    return CHK(1);
}
int main(void)
{
    printf("pp %d %d %d\n", f(), g(), h());
    return 0;
}
EOF

# c99_pp：__STDC__/__STDC_VERSION__ 要有预定义（口径同 native 的
# BUILTIN_DEFS），`#if defined(__STDC__) && __STDC_VERSION__ >= 199901L` 为真
gate_case gate_ppstdc <<'EOF'
#include <stdio.h>
#if defined(__STDC__) && __STDC_VERSION__ >= 199901L
#define HAVE_C99 1
#else
#define HAVE_C99 0
#endif
int main(void)
{
    printf("c99=%d\n", HAVE_C99);
    return 0;
}
EOF

# const_builtin：__builtin_constant_p 由发射期按常量性定值，不能交给宿主
# 编译器判（gcc -O2 看见 `int v = 8;` 就把 __builtin_constant_p(v) 折成 1）。
# 实参 v 折叠后不再被引用，所以样本另外把 v 打出来（否则严格编译报
# unused-variable）。
gate_case gate_constp <<'EOF'
#include <stdio.h>
int main(void)
{
    int v = 8;
    printf("cp %d %d %d\n",
           __builtin_constant_p(16) ? 100 : 42,
           __builtin_constant_p(v) ? 100 : 42, v);
    return 0;
}
EOF

# const_array_typedef_member：typedef 的数组元素是 tag 引用时定义必须提前
# （内核 parser.h 的 `typedef struct match_token match_table_t[]`）。
# 样本里不写 `const struct mt *p = &g[1]`：发射器现在会丢指针目标的 const
# （语料那条在 -w 口径下看不出来），严格编译会撞 -Wdiscarded-qualifiers，
# 那是另一批要还的债，不该混进这条次序用例里。
# 2025-12 更新：这条债还掉了一半——发射器侧不再丢限定符（`const void *` 的
# const 挂在 AT_VOID 上，以前 void 分支不调 em_quals；见 gate_constvoid）。
# 剩下的 `const struct mt *` 仍是 parse 侧丢的：ps_typespec 的 KW_STRUCT/
# KW_UNION/KW_ENUM 分支没把 qflags 施加到类型节点上，AST 里根本没有 const，
# 发射器无从打印，所以本条样本继续避开这个写法。
gate_case gate_arrtag <<'EOF'
#include <stdio.h>
struct mt {
    int token;
    int pattern;
};
typedef struct mt table_t[];
const table_t g = { { 1, 10 }, { 2, 20 } };
static int peek(const table_t t, int i)
{
    return t[i].pattern;
}
int main(void)
{
    printf("at %d %d\n", g[1].token, peek(g, 0));
    return 0;
}
EOF

# ---- 16. 类型保真 / 按需头文件可见性（严格口径 cc -std=c99 -pedantic
# -Wall -Wextra -Werror）----
# 这批钉的是「发射器不许把类型发糊」：指针目标类型的 const、64 位整数的
# printf 长度类、整型常量表达式里的 __builtin_constant_p、POSIX 符号的
# 可见性。样本自足，不依赖语料。

# host_headers / strnlen 类：语料直接用 ssize_t 与 strnlen。源里的
# `#include` 被 CLI 重发在生成体之前，我们的 feature 宏来不及作用到它们，
# 靠发射器 preamble 里的「按需可见性块」（em_vis_tab）补上。
gate_case gate_vis <<'EOF'
#include <string.h>
#include <stdio.h>
static ssize_t my_nlen(const char *s, size_t cap)
{
    return (ssize_t)strnlen(s, cap);
}
int main(void)
{
    ssize_t a = my_nlen("hello", 8);
    ssize_t b = my_nlen("hello", 3);
    printf("vis=%d %d\n", (int)a, (int)b);
    return 0;
}
EOF

# arith_conv / signed_load / realworld 类：AST 的 AT_INT 只有位宽，`long` 与
# `long long` 同形，64 位一律发 int64_t（= long），而宿主编译器的 -Wformat 按
# 类型名匹配 `%lld`。发射器按格式串给实参补宽度不变的强转。
gate_case gate_llfmt <<'EOF'
#include <stdio.h>
static long gl;
static long long gll;
static unsigned long long gull;
int main(void)
{
    char buf[64];
    gl = 1234567890123L;
    gll = -9876543210123LL;
    gull = 18446744073709551615ULL;
    printf("ll=%lld %llu %llx l=%ld u=%lu\n", gll, gull, gull, gl, (unsigned long)gl);
    snprintf(buf, sizeof buf, "n=%lld", gll);
    printf("sn=%s\n", buf);
    return (int)(gll != 0);
}
EOF

# addr_of_global 类：`const void *` 参数的 const 挂在 AT_VOID 上，以前
# em_type_decl 的 void 分支不调 em_quals，发成 `void *a` 之后把它当比较函数
# 交给 qsort 就是 -Wincompatible-pointer-types（半条语义都变了）。
gate_case gate_constvoid <<'EOF'
#include <stdio.h>
#include <stdlib.h>
static int cmpi(const void *a, const void *b)
{
    int x = *(const int *)a;
    int y = *(const int *)b;
    return x - y;
}
int main(void)
{
    int v[3];
    v[0] = 3;
    v[1] = 1;
    v[2] = 2;
    qsort(v, 3, sizeof v[0], cmpi);
    printf("cv=%d %d %d\n", v[0], v[1], v[2]);
    return 0;
}
EOF

# const_builtin 类：数组维是整型常量表达式。发射器平时会把
# `__builtin_constant_p(x)` 折成 1/0（statement 里必须折，否则 -O1 的 GCC
# 自己折出别的值，见 tests/c/const_builtin.c:47），但在 ICE 上下文里折完
# 剩下的 `1 ? A : B` 会让 GCC 因为未选中支的函数调用把维度判成 VLA，
# `static int arr[ilog2(16) + 1]` 直接编不过——所以 ICE 里原样发给宿主。
gate_case gate_ice <<'EOF'
#include <stdio.h>
static int __ilog2_u64(unsigned long n)
{
    return n < 1 ? 0 : 8 * (int)sizeof(long) - (int)__builtin_clzll(n) - 1;
}
#define ilog2(n) \
    (__builtin_constant_p(n) ? ((n) < 2 ? 0 : 63 - (int)__builtin_clzll(n)) : __ilog2_u64(n))
static int arr[ilog2(16) + 1];
int main(void)
{
    printf("ice=%d %d\n", (int)(sizeof arr / sizeof arr[0]), ilog2(1024));
    return 0;
}
EOF

# is_constexpr 类（sizeof 的目标类型）：`long double` 以前发成 double，
# sizeof 与 varargs 的实参类型一起退化。这条的比较基准是**宿主 cc 编译原
# 文件**，不是 native——旧后端同样把 long double 降级成 double（sizeof 8 vs
# 16），拿 native 当基准会把这个缺陷钉成期望值，所以单独一条。
name=ldbl
f="$W/g_$name.c"
cat >"$f" <<'EOF'
#include <stdio.h>
static long double gl;
static void show(long double x, double y)
{
    printf("ld=%.4Lf d=%.4f sz=%d\n", x, y, (int)sizeof gl);
}
int main(void)
{
    long double v = 1.0L / 3.0L;
    show(v, 2.5);
    return 0;
}
EOF
"$CC" -std=c99 -O1 -o "$W/bin/${name}_host" "$f" >"$W/g_$name.host.err" 2>&1
if [ $? != 0 ]; then
    bad "类型保真 $name 宿主 cc 编不过原文件" "$(head -1 "$W/g_$name.host.err")"
else
    "$W/bin/${name}_host" >"$W/g_$name.host.out" 2>&1
    "$C6C" --emit-c --single-c --c99-runtime=inline -o "$W/g_$name.99.c" "$f" \
        >"$W/g_$name.em.out" 2>"$W/g_$name.em.err"
    rc=$?
    if [ "$rc" != 0 ] || [ ! -s "$W/g_$name.99.c" ]; then
        bad "类型保真 $name 发射" "rc=$rc $(head -1 "$W/g_$name.em.err")"
    elif ! grep -q 'long double' "$W/g_$name.99.c"; then
        bad "类型保真 $name long double 退化" "产物里没有 long double"
    elif ! strict_cc "$W/bin/${name}_99" "$W/g_$name.99.c"; then
        bad "类型保真 $name 产物严格 cc 编不过" "$(head -2 "$W/cc.err")"
    else
        "$W/bin/${name}_99" >"$W/g_$name.99.out" 2>&1
        if cmp -s "$W/g_$name.99.out" "$W/g_$name.host.out"; then
            ok "类型保真 $name 产物=宿主 cc（$(tr '\n' '|' < "$W/g_$name.99.out")）"
        else
            bad "类型保真 $name 与宿主 cc 不一致" \
                "c99=$(head -1 "$W/g_$name.99.out") host=$(head -1 "$W/g_$name.host.out")"
        fi
    fi
fi

# ---- 17. 批次 9：模块名字空间（多 TU 链接）与 -test runner ----
# 口径见 docs/design/c99-emitc-parity.md 批次 9：模块文件的文件作用域符号按
# 所属模块加前缀（tu.module -> tu__module__），跨编译单元引用发 extern 原型表；
# -test 才把 test 块发成可调用函数并合成 runner main。
mkdir -p "$W/ns9/src/aa" "$W/ns9/src/bb"
cat >"$W/ns9/src/aa/util.c6" <<'EOF'
module aa.util;

int shared_name(int x)
{
    return x + 1;
}

int util_only(int x)
{
    return x * 3;
}
EOF
cat >"$W/ns9/src/bb/other.c6" <<'EOF'
module bb.other;

/* 与 aa.util 同名的顶层函数：不加前缀就会在链接期撞车 */
int shared_name(int x)
{
    return x + 2;
}

int other_only(int x)
{
    return x - 7;
}
EOF
cat >"$W/ns9/src/main.c6" <<'EOF'
import aa.util;
import bb.other;

/* 运行期只调名字唯一的两个函数：跨模块同名函数的限定解析旧后端本身就会挑错
 * 实现，那条口径不在这里比；同名只在链接期撞车才是本用例要钉的（改动前：
 * multiple definition）。 */
int main(void)
{
    int a = aa.util.util_only(4);
    int b = bb.other.other_only(4);

    if (a != 12 || b != -3)
        return 1;
    return 0;
}
EOF
rm -rf "$W/ns9/out"
mkdir -p "$W/ns9/out"
"$C6C" --emit-c -o "$W/ns9/out/" "$W/ns9/src/aa/util.c6" \
    "$W/ns9/src/bb/other.c6" "$W/ns9/src/main.c6" \
    >"$W/ns9.emit.out" 2>"$W/ns9.emit.err"
rc=$?
if [ "$rc" != 0 ]; then
    bad "批次9 多 TU 发射" "rc=$rc $(head -1 "$W/ns9.emit.err")"
elif [ -e "$W/ns9/out/aa/util.c" ] || [ -e "$W/ns9/out/bb/other.c" ] \
        || ! grep -q 'int32_t aa__util__shared_name(int32_t x)' "$W/ns9/out/util.c" \
        || ! grep -q 'int32_t bb__other__shared_name(int32_t x)' "$W/ns9/out/other.c"; then
    bad "批次9 模块前缀或 basename 布局没生效" "缺前缀产物，或旧 aa/util.c、bb/other.c 层级路径仍存在"
elif ! grep -q 'int32_t bb__other__other_only(int32_t x);' "$W/ns9/out/main.c" \
        || ! grep -q 'int32_t aa__util__util_only(int32_t x);' "$W/ns9/out/main.c"; then
    bad "批次9 跨 TU 原型表缺失" "main.c 里没有外来模块函数的声明"
else
    ok "批次9 模块前缀 + 跨 TU 原型表"
fi
# 链接：改动前这里是 `multiple definition of 'shared_name'`
ns9c=$(find "$W/ns9/out" -name '*.c' ! -name 'c6rt.c' | sort)
ns9rt="$W/ns9/out/c6rt.c"
[ -f "$ns9rt" ] || ns9rt=""
if ! strict_cc "$W/ns9/bin" -I "$W/ns9/out" $ns9c $ns9rt; then
    bad "批次9 多 TU 严格 cc 链接" "$(head -2 "$W/cc.err")"
else
    "$W/ns9/bin" >"$W/ns9.run.out" 2>&1
    prc=$?
    "$C6C" -o "$W/ns9/bin.n" -I "$W/ns9/src" "$W/ns9/src/main.c6" \
        "$W/ns9/src/aa/util.c6" "$W/ns9/src/bb/other.c6" \
        >"$W/ns9.n.log" 2>&1
    if [ $? -ne 0 ]; then
        bad "批次9 native 多 TU 编译" "$(tail -1 "$W/ns9.n.log")"
    else
        "$W/ns9/bin.n" >/dev/null 2>&1
        nrc=$?
        if [ "$prc" = "$nrc" ] && [ "$prc" = 0 ]; then
            ok "批次9 多 TU 链接运行与 native 一致（rc=0）"
        else
            bad "批次9 多 TU 运行码不一致" "pf=$prc native=$nrc"
        fi
    fi
fi

# 逐文件模式 + -test：显式报错（不静默发没有 runner 的产物）
rm -rf "$W/ns9/pftest"
"$C6C" --emit-c -test -o "$W/ns9/pftest/" "$W/ns9/src/main.c6" \
    >"$W/ns9/pf.out" 2>"$W/ns9/pf.err"
rc=$?
if [ "$rc" = 2 ] && grep -q '需要 --single-c' "$W/ns9/pf.err" \
        && [ ! -d "$W/ns9/pftest" ]; then
    ok "批次9 逐文件 + -test 显式报错 rc2（且不写产物）"
else
    bad "批次9 逐文件 + -test 应 rc2" "rc=$rc $(head -1 "$W/ns9/pf.err")"
fi

# -test runner：两个过、一个必败；判定与报告口径同 native -test
cat >"$W/t9.c6" <<'EOF'
int add(int a, int b)
{
    return a + b;
}

test "t9pass 加法" {
    if (add(2, 3) != 5)
        return err(1, "add 不对");
    return 0;
}

test "t9fail 减法" {
    if (add(5, -2) != 99)
        return err(2, "5 + (-2) 不等于 99");
    return 0;
}

test "t9pass 比较" {
    if (add(1, 1) != 2)
        return err(3, "不该失败");
    return 0;
}
EOF
"$C6C" -test -o "$W/t9.n" "$W/t9.c6" >"$W/t9.n.log" 2>&1
if [ $? -ne 0 ]; then
    bad "批次9 native -test 编译" "$(tail -1 "$W/t9.n.log")"
else
    "$W/t9.n" >"$W/t9.n.out" 2>"$W/t9.n.err"
    nrc=$?
    "$C6C" --emit-c --single-c -test -o "$W/t9.c" "$W/t9.c6" \
        >"$W/t9.em.out" 2>"$W/t9.em.err"
    rc=$?
    if [ "$rc" != 0 ] || [ ! -s "$W/t9.c" ]; then
        bad "批次9 -test 发射" "rc=$rc $(head -1 "$W/t9.em.err")"
    elif ! grep -q 'void c6test_0(void)' "$W/t9.c"; then
        bad "批次9 test 函数没发出来" "产物里没有 c6test_0"
    elif ! strict_cc "$W/t9.b" "$W/t9.c"; then
        bad "批次9 -test 产物严格 cc 编不过" "$(head -2 "$W/cc.err")"
    else
        "$W/t9.b" >"$W/t9.s.out" 2>"$W/t9.s.err"
        src=$?
        grep -E '^(PASS|FAIL)' "$W/t9.n.out" "$W/t9.n.err" \
            | sed 's/^[^:]*://' | sort >"$W/t9.n.set"
        grep -E '^(PASS|FAIL)' "$W/t9.s.out" "$W/t9.s.err" \
            | sed 's/^[^:]*://' | sort >"$W/t9.s.set"
        if ! cmp -s "$W/t9.n.set" "$W/t9.s.set"; then
            bad "批次9 通过/失败集合与 native 不一致" \
                "native=$(tr '\n' '|' <"$W/t9.n.out") new=$(tr '\n' '|' <"$W/t9.s.out")"
        elif [ "$src" = "$nrc" ] && [ "$src" -gt 0 ]; then
            ok "批次9 runner 与 native 同集合、失败退出非零（rc=$src）"
        else
            bad "批次9 退出码不一致" "native=$nrc new=$src"
        fi
        # 过滤：只跑描述含 t9pass 的块（同 c6c -test-filter）
        "$C6C" -test "-test-filter=t9pass" -o "$W/t9f.n" "$W/t9.c6" >/dev/null 2>&1
        "$W/t9f.n" >"$W/t9f.n.out" 2>&1
        frc=$?
        "$C6C" --emit-c --single-c -test "-test-filter=t9pass" \
            -o "$W/t9f.c" "$W/t9.c6" >/dev/null 2>&1
        strict_cc "$W/t9f.b" "$W/t9f.c" 2>/dev/null
        "$W/t9f.b" >"$W/t9f.s.out" 2>&1
        srcf=$?
        npass=$(grep -c '^PASS' "$W/t9f.n.out")
        spass=$(grep -c '^PASS' "$W/t9f.s.out")
        if [ "$srcf" = "$frc" ] && [ "$srcf" = 0 ] && [ "$npass" = "$spass" ] \
                && [ "$spass" = 2 ]; then
            ok "批次9 -test-filter 只跑命中的块（$spass 个，rc=$srcf）"
        else
            bad "批次9 -test-filter 不一致" \
                "native(pass=$npass rc=$frc) new(pass=$spass rc=$srcf)"
        fi
    fi
fi

# ============ 18–21：本轮已落地能力的回归防护（值级 + 文本级） ============
# 这批条目守的是「产物编得过、跑得出、**值错**」那一类（docs/design/c99-stage-f-plan.md
# 的危险类账：complex rc 0≠3、is_constexpr rc 42≠9）。只断言「发射 rc=0 / 宿主 cc
# 编得过」抓不到它们，所以每条都比 rc + 标准输出，并把已知的历史错值写进断言当反例。
#
# 两把宿主编译尺子的分工（口径唯一来源见 tests/emit-backend.inc 与本脚本顶部）：
#   strict_cc —— `-std=c99 -O2 -pedantic -Wall -Wextra -Werror`（本脚本既有 helper）；
#   ruler_cc  —— `-w -O1`，与 C6_EMIT_BACKEND=ast 的 c99-diff.sh（EMIT_CC_C99DIFF）
#                是同一把尺子，记分板能对上（ast 那侧 97/6/1）。
# 只有 is_constexpr 与 typeof_qualifier 走 ruler_cc：它们在「C 普查·严格零告警」里
# 本来就落在告警桶（sizeof(*(void *)) 触发 -Werror=pointer-arith；typeof 看穿后原
# 表达式里的用户变量不再被引用，触发 -Werror=unused-variable）。那是告警记账、不是
# 值不符，别让它冒充成一条红，更不许为此去放宽 strict_cc 的定义。
ruler_cc() {
    _rcc_out=$1
    shift
    "$CC" -w -O1 -o "$_rcc_out" "$@" >"$W/ruler.out" 2>"$W/ruler.err"
}

# value_case <标签> <源文件> <期望 rc> <历史错值(-1=无)> <严格口径 1/0> [期望 stdout 首行]
# 一条断言 = 四道闸：native 编得过 → 新后端发射 rc=0 且产物非空 → 按选定尺子编得过
# → rc 与 stdout 与 native 逐字相同；再叠加「等于写死的期望值」与「不是历史错值」。
# 产物留在 $W/<标签>.99.c，调用方还能对它追加文本级断言（text_pin）。
CORPUSD=${CORPUS:-$HERE/c}
value_case() {
    vc_label=$1
    vc_src=$2
    vc_exp=$3
    vc_bad=$4
    vc_strict=$5
    vc_vout=${6-}
    if [ ! -f "$vc_src" ]; then
        bad "回归防护 $vc_label 源文件缺失" "$vc_src（缺文件就是红，不许跳过）"
        return 1
    fi
    "$C6C" -o "$W/bin/${vc_label}_nat" "$vc_src" >"$W/$vc_label.nat.cb" 2>&1
    if [ $? != 0 ]; then
        bad "回归防护 $vc_label native 编译" "$(head -1 "$W/$vc_label.nat.cb")"
        return 1
    fi
    "$W/bin/${vc_label}_nat" >"$W/$vc_label.nat.out" 2>&1
    vc_nrc=$?
    "$C6C" --emit-c --single-c -o "$W/$vc_label.99.c" "$vc_src" \
        >"$W/$vc_label.em.out" 2>"$W/$vc_label.em.err"
    vc_erc=$?
    if [ "$vc_erc" != 0 ] || [ ! -s "$W/$vc_label.99.c" ]; then
        bad "回归防护 $vc_label 显式发射失败" "rc=$vc_erc $(head -1 "$W/$vc_label.em.err")"
        return 1
    fi
    if [ "$vc_strict" = 1 ]; then
        if ! strict_cc "$W/bin/${vc_label}_99" "$W/$vc_label.99.c"; then
            bad "回归防护 $vc_label 产物严格 cc 编不过" "$(head -2 "$W/cc.err")"
            return 1
        fi
    else
        if ! ruler_cc "$W/bin/${vc_label}_99" "$W/$vc_label.99.c"; then
            bad "回归防护 $vc_label 产物尺子口径(-w -O1)编不过" "$(head -2 "$W/ruler.err")"
            return 1
        fi
    fi
    "$W/bin/${vc_label}_99" >"$W/$vc_label.99.out" 2>&1
    vc_crc=$?
    if [ "$vc_crc" != "$vc_nrc" ] || ! cmp -s "$W/$vc_label.99.out" "$W/$vc_label.nat.out"; then
        bad "回归防护 $vc_label 静默错值" \
            "ast=$vc_crc:$(head -1 "$W/$vc_label.99.out") native=$vc_nrc:$(head -1 "$W/$vc_label.nat.out")"
        return 1
    fi
    if [ "$vc_bad" != -1 ] && [ "$vc_crc" = "$vc_bad" ]; then
        bad "回归防护 $vc_label 退回历史错值 rc=$vc_bad" \
            "见 docs/design/c99-stage-f-plan.md 的危险类那一条"
        return 1
    fi
    if [ "$vc_crc" != "$vc_exp" ]; then
        bad "回归防护 $vc_label rc 与写死的期望不符" "rc=$vc_crc 期望 $vc_exp"
        return 1
    fi
    if [ -n "$vc_vout" ] && [ "$(head -1 "$W/$vc_label.99.out")" != "$vc_vout" ]; then
        bad "回归防护 $vc_label stdout 与写死的期望不符" \
            "得=$(head -1 "$W/$vc_label.99.out") 期望=$vc_vout"
        return 1
    fi
    vc_ccname=rulercc-w-O1
    [ "$vc_strict" = 1 ] && vc_ccname=严格cc
    ok "回归防护 $vc_label 发射+$vc_ccname+运行与 native 逐字一致（rc=$vc_crc$( [ -n "$vc_vout" ] && printf '，stdout=%s' "$vc_vout")）"
    return 0
}

# text_pin <标签> <产物> <说明> [正例...] [!:负例...]   —— 负例必须整体加引号写成一项
text_pin() {
    tp_label=$1
    tp_file=$2
    tp_desc=$3
    shift 3
    for tp_pat in "$@"; do
        case "$tp_pat" in
        '!:'*)
            if grep -Fq "${tp_pat#!:}" "$tp_file"; then
                bad "回归防护 $tp_label 文本特征：$tp_desc" \
                    "产物里出现了不该有的 ${tp_pat#!:}"
                return 1
            fi
            ;;
        *)
            if ! grep -Fq "$tp_pat" "$tp_file"; then
                bad "回归防护 $tp_label 文本特征：$tp_desc" "产物里找不到 $tp_pat"
                return 1
            fi
            ;;
        esac
    done
    ok "回归防护 $tp_label 文本特征：$tp_desc"
    return 0
}

# ---- 18. 批次 9 回归防护（一）：模块名字空间前缀的链接期证据 + 跨 TU 值一致 ----
# §17 已钉「产物文本里有前缀名 + 链得上 + rc 一致」。这里补它没覆盖的四件事：
#   1) 两个模块**真的导出同名符号**时的链接证据（改动前：multiple definition）；
#   2) 最终**符号表**里两个前缀名都在、裸名一个都没有（nm 口径，不信产物文本）；
#   3) 跨 TU 引用发的是**前缀名 extern 原型**（发裸名就会链到另一个模块那一份）；
#   4) 运行**值**：stdout 逐字 + rc 与 native 一致，且等于写死的预期值——同 TU 内
#      自调用、跨 TU 调用、函数内 static 的累计状态三样都在预期值里。
# 同名 dup_sym 为什么只比链接不比值：native 后端自己对跨模块同名函数的限定解析就会
# 挑错实现（§17 记过这条口径），所以两条 dup_sym 只被各自 TU 的 wrapper 引用、main
# 不直接调它们；「链得上 + 符号表两个前缀名俱在」才是这条能力的完整断言。
mkdir -p "$W/ns18/src/aa" "$W/ns18/src/bb"
cat >"$W/ns18/src/aa/util.c6" <<'EOF'
module aa.util;

int dup_sym(int x)
{
    return x + 1;
}

/* 引用同名函数：不加模块前缀，两份 dup_sym 在链接期直接撞车 */
int aa_keep(int x)
{
    return dup_sym(x) + 100;
}

int util_only2(int x)
{
    return x * 3;
}
EOF
cat >"$W/ns18/src/bb/other.c6" <<'EOF'
module bb.other;

int dup_sym(int x)
{
    return x + 2;
}

int bb_keep(int x)
{
    return dup_sym(x) + 200;
}

/* 函数内 static：累计状态只有本模块这一份，不能被别的模块串台 */
int other_acc(int x)
{
    static int g_acc;

    g_acc += x;
    return g_acc;
}
EOF
cat >"$W/ns18/src/main.c6" <<'EOF'
#include <stdio.h>
import aa.util;
import bb.other;

int main(void)
{
    int a = aa.util.util_only2(4);
    int b = bb.other.other_acc(10);
    int c = bb.other.other_acc(5);
    int bad = 0;

    if (a != 12)
        bad += 1;
    if (b != 10)
        bad += 2;
    if (c != 15)
        bad += 4;
    printf("ns18 %d %d %d\n", a, b, c);
    return bad == 0 ? 6 : 1;
}
EOF
rm -rf "$W/ns18/out"
mkdir -p "$W/ns18/out"
"$C6C" --emit-c -o "$W/ns18/out/" "$W/ns18/src/aa/util.c6" \
    "$W/ns18/src/bb/other.c6" "$W/ns18/src/main.c6" \
    >"$W/ns18.emit.out" 2>"$W/ns18.emit.err"
rc=$?
if [ "$rc" != 0 ]; then
    bad "批次9 前缀加强：多 TU 发射" "rc=$rc $(head -1 "$W/ns18.emit.err")"
else
    ns18u="$W/ns18/out/util.c"
    ns18o="$W/ns18/out/other.c"
    ns18m="$W/ns18/out/main.c"
    ns18c=$(find "$W/ns18/out" -name '*.c' ! -name 'c6rt.c' | sort)
    ns18rt="$W/ns18/out/c6rt.c"
    [ -f "$ns18rt" ] || ns18rt=""
    if [ ! -s "$ns18u" ] || [ ! -s "$ns18o" ] || [ ! -s "$ns18m" ] \
        || [ -e "$W/ns18/out/aa/util.c" ] || [ -e "$W/ns18/out/bb/other.c" ]; then
        bad "批次9 前缀加强：逐文件 basename 布局不对" \
            "缺 util.c / other.c / main.c，或旧 aa/util.c、bb/other.c 层级路径仍存在"
    elif ! grep -Fq 'int32_t aa__util__dup_sym(int32_t x)' "$ns18u" \
            || ! grep -Fq 'int32_t bb__other__dup_sym(int32_t x)' "$ns18o"; then
        bad "批次9 前缀加强：同名函数没各自加前缀" \
            "aa__util__dup_sym / bb__other__dup_sym 缺一"
    else
        ok "批次9 前缀加强：两个模块的同名 dup_sym 各发成 aa__util__/bb__other__ 前缀名"
    fi
    # 裸名必须一处不剩（只在定义处加前缀、调用点漏掉的话，由这条抓）
    if [ -n "$ns18c" ] && grep -Eq '(^|[^_[:alnum:]])dup_sym[[:space:]]*\(' $ns18c; then
        bad "批次9 前缀加强：产物里还有裸 dup_sym" \
            "$(grep -En '(^|[^_[:alnum:]])dup_sym[[:space:]]*\(' $ns18c | head -1)"
    else
        ok "批次9 前缀加强：产物里没有任何裸 dup_sym 声明/定义（前缀没漏半边）"
    fi
    if grep -Fq 'int32_t aa__util__util_only2(int32_t x);' "$ns18m" \
            && grep -Fq 'int32_t bb__other__other_acc(int32_t x);' "$ns18m"; then
        ok "批次9 跨 TU 原型表加强：main.c 收到的是前缀名 extern 原型"
    else
        bad "批次9 跨 TU 原型表加强：main.c 没有前缀名 extern 原型" "两个 extern 声明缺一"
    fi
    if ! strict_cc "$W/ns18/bin99" -I "$W/ns18/out" $ns18c $ns18rt; then
        bad "批次9 前缀加强：多 TU 严格 cc -Wall -Wextra -Werror 编译链接不过" \
            "$(head -3 "$W/cc.err")"
    else
        NM=${NM:-nm}
        ns18sym=$("$NM" "$W/ns18/bin99" 2>/dev/null | awk '{print $NF}')
        if [ -z "$ns18sym" ]; then
            bad "批次9 前缀加强：nm 读不到符号表" "$NM 对 $W/ns18/bin99 无输出"
        elif [ "$(printf '%s\n' "$ns18sym" | grep -c '_dup_sym$')" != 2 ] \
                || printf '%s\n' "$ns18sym" | grep -qx 'dup_sym'; then
            bad "批次9 前缀加强：链接后符号表不符合前缀口径" \
                "前缀 dup_sym 个数=$(printf '%s\n' "$ns18sym" | grep -c '_dup_sym$') 裸名个数=$(printf '%s\n' "$ns18sym" | grep -cx 'dup_sym')"
        else
            ok "批次9 前缀加强：符号表里两个前缀 dup_sym 俱在、无裸名（改动前是 multiple definition）"
        fi
        "$C6C" -o "$W/ns18/binn" -I "$W/ns18/src" "$W/ns18/src/main.c6" \
            "$W/ns18/src/aa/util.c6" "$W/ns18/src/bb/other.c6" \
            >"$W/ns18.nat.log" 2>&1
        if [ $? != 0 ]; then
            bad "批次9 前缀加强：native 多 TU 编译" "$(tail -1 "$W/ns18.nat.log")"
        else
            "$W/ns18/bin99" >"$W/ns18.99.out" 2>&1
            p99=$?
            "$W/ns18/binn" >"$W/ns18.nat.out" 2>&1
            pnat=$?
            if [ "$p99" != "$pnat" ] || ! cmp -s "$W/ns18.99.out" "$W/ns18.nat.out"; then
                bad "批次9 前缀加强：多 TU 运行值与 native 不一致" \
                    "ast=$p99:$(head -1 "$W/ns18.99.out") native=$pnat:$(head -1 "$W/ns18.nat.out")"
            else
                ok "批次9 前缀加强：多 TU 运行 rc+stdout 与 native 逐字一致（rc=$p99 $(head -1 "$W/ns18.99.out")）"
                if [ "$p99" = 6 ] && [ "$(head -1 "$W/ns18.99.out")" = "ns18 12 10 15" ]; then
                    ok "批次9 前缀加强：跨 TU 值等于写死的预期（rc=6、ns18 12 10 15，含函数内 static 累计）"
                else
                    bad "批次9 前缀加强：跨 TU 值与预期不符" \
                        "rc=$p99 out=$(head -1 "$W/ns18.99.out")（期望 rc=6 / ns18 12 10 15）"
                fi
            fi
        fi
    fi
fi

# ---- 19. 批次 9 回归防护（二）：AD_TEST 的 runner 产物特征 ----
# 入口是 int32_t main(void)——**grep 'int main' 匹配不到**（c6 的整型是 int32_t），
# 口径见 std/analysis/emitc.c6 的 em_test_runner。这里钉五件事：runner main 恰好
# 一个、AD_TEST 逐块发成 c6test_N、每块按描述登记、不开 -test 时一条 c6test_ 都不发、
# 以及逐文件 + -test 必须显式 rc=2（§17 那条用的是无 test 块的源，这里补另一半）。
cat >"$W/rt19.c6" <<'EOF'
int add(int a, int b)
{
    return a + b;
}

test "r19 加法" {
    if (add(1, 2) != 3)
        return err(1, "1+2 不等于 3");
    return 0;
}

test "r19 必败" {
    if (add(2, 2) != 5)
        return err(2, "2+2 不等于 5");
    return 0;
}

test "r19 恒过" {
    return 0;
}

/* 用户的 main：开 -test 时要让位改名，入口归合成的 runner */
int main(void)
{
    return add(1, 1);
}
EOF
"$C6C" -test -o "$W/rt19.nat" "$W/rt19.c6" >"$W/rt19.nat.log" 2>&1
if [ $? != 0 ]; then
    bad "批次9 runner 加强：native -test 编译" "$(tail -1 "$W/rt19.nat.log")"
else
    "$W/rt19.nat" >"$W/rt19.nat.out" 2>"$W/rt19.nat.err"
    rt_nrc=$?
    rm -f "$W/rt19.c"
    "$C6C" --emit-c --single-c -test -o "$W/rt19.c" "$W/rt19.c6" \
        >"$W/rt19.em.out" 2>"$W/rt19.em.err"
    rt_erc=$?
    if [ "$rt_erc" != 0 ] || [ ! -s "$W/rt19.c" ]; then
        bad "批次9 runner 加强：-test 发射" "rc=$rt_erc $(head -1 "$W/rt19.em.err")"
    else
        # 入口：int32_t main( 恰好一处（runner），且不是 int main
        rt_mains=$(grep -c 'int32_t main(' "$W/rt19.c")
        rt_naive=$(grep -c 'int main' "$W/rt19.c")
        if [ "$rt_mains" != 1 ] || [ "$rt_naive" != 0 ]; then
            bad "批次9 runner 加强：-test 产物入口不是唯一 int32_t main(" \
                "int32_t main( 个数=$rt_mains，int main 个数=$rt_naive"
        else
            ok "批次9 runner 加强：-test 产物有且仅有一个 int32_t main( 入口（runner），且无 int main"
        fi
        if ! grep -Fq 'int32_t c6_user_main(void)' "$W/rt19.c"; then
            bad "批次9 runner 加强：用户 main 没让位改名" "产物里没有 c6_user_main"
        else
            ok "批次9 runner 加强：用户 main 改名让位给 runner（c6_user_main）"
        fi
        rt_nf=$(grep -c '^void c6test_' "$W/rt19.c")
        rt_nr=$(grep -c 'c6_test_run("' "$W/rt19.c")
        if [ "$rt_nf" != 3 ] || ! grep -Fq 'void c6test_0(void)' "$W/rt19.c" \
                || ! grep -Fq 'void c6test_1(void)' "$W/rt19.c" \
                || ! grep -Fq 'void c6test_2(void)' "$W/rt19.c"; then
            bad "批次9 runner 加强：AD_TEST 没逐块发成 c6test_N" \
                "c6test_ 函数个数=$rt_nf（期望 3）"
        elif [ "$rt_nr" != 3 ]; then
            bad "批次9 runner 加强：runner 没逐块登记描述" "c6_test_run 调用数=$rt_nr（期望 3）"
        else
            ok "批次9 runner 加强：三块 AD_TEST 发成 c6test_0/1/2 且逐块按描述登记进 runner"
        fi
        if ! strict_cc "$W/rt19.bin" "$W/rt19.c"; then
            bad "批次9 runner 加强：-test 产物严格 cc 编不过" "$(head -2 "$W/cc.err")"
        else
            "$W/rt19.bin" >"$W/rt19.out" 2>"$W/rt19.err"
            rt_src=$?
            grep -hE '^(PASS|FAIL|[0-9]+ test)' "$W/rt19.nat.out" "$W/rt19.nat.err" \
                | sort >"$W/rt19.nat.set"
            grep -hE '^(PASS|FAIL|[0-9]+ test)' "$W/rt19.out" "$W/rt19.err" \
                | sort >"$W/rt19.set"
            if ! cmp -s "$W/rt19.nat.set" "$W/rt19.set"; then
                bad "批次9 runner 加强：PASS/FAIL/汇总行与 native 不同" \
                    "native=$(tr '\n' '|' <"$W/rt19.nat.set") new=$(tr '\n' '|' <"$W/rt19.set")"
            elif [ "$rt_src" != "$rt_nrc" ]; then
                bad "批次9 runner 加强：runner 退出码与 native 不一致" \
                    "native=$rt_nrc new=$rt_src"
            else
                ok "批次9 runner 加强：runner 报告与退出码与 native 逐字一致（rc=$rt_src，含 3 test(s), 1 failure(s)）"
            fi
        fi
    fi
fi
# 不开 -test：一条 c6test_ 都不发（「静默发一份没有 runner 的产物」的反面）
rm -f "$W/rt19x.c"
"$C6C" --emit-c --single-c -o "$W/rt19x.c" "$W/rt19.c6" \
    >"$W/rt19x.em.out" 2>"$W/rt19x.em.err"
rc=$?
if [ "$rc" != 0 ] || [ ! -s "$W/rt19x.c" ]; then
    bad "批次9 runner 加强：不开 -test 的发射" "rc=$rc $(head -1 "$W/rt19x.em.err")"
elif grep -Eq 'c6test_|c6_test_run\(' "$W/rt19x.c"; then
    bad "批次9 runner 加强：不开 -test 却发了 test 函数/runner" "产物里出现 c6test_"
else
    ok "批次9 runner 加强：不开 -test 时 c6test_/runner 一条都不发"
fi
# 单文件 + -test 但源里**一块 test 都没有**：runner 照发——入口仍是合成的
# int32_t main，用户 main 让位成 c6_user_main（零块时没人调它，这是 -test 的既定
# 口径）。这条钉的是「不许静默发一份没有 runner 的产物」：产物必须有入口、必须
# 编得过链得上、必须真去跑 runner 并打汇总行。
cat >"$W/rt19n.c6" <<'EOF'
int add(int a, int b)
{
    return a + b;
}

int main(void)
{
    return add(1, 1);
}
EOF
rm -f "$W/rt19n.c"
"$C6C" --emit-c --single-c -test -o "$W/rt19n.c" "$W/rt19n.c6" \
    >"$W/rt19n.em.out" 2>"$W/rt19n.em.err"
rc=$?
if [ "$rc" != 0 ] || [ ! -s "$W/rt19n.c" ]; then
    bad "批次9 runner 加强：无 test 块 + -test 的发射" "rc=$rc $(head -1 "$W/rt19n.em.err")"
elif [ "$(grep -c 'int32_t main(' "$W/rt19n.c")" != 1 ] \
        || ! grep -Fq 'int32_t c6_user_main(void)' "$W/rt19n.c" \
        || grep -q 'c6test_' "$W/rt19n.c" \
        || [ "$(grep -c 'c6_test_run("' "$W/rt19n.c")" != 0 ]; then
    bad "批次9 runner 加强：无 test 块时 runner 入口口径不对" \
        "int32_t main( 个数=$(grep -c 'int32_t main(' "$W/rt19n.c") c6_user_main=$(grep -c 'int32_t c6_user_main(void)' "$W/rt19n.c") c6test=$(grep -c 'c6test_' "$W/rt19n.c") 登记=$(grep -c 'c6_test_run("' "$W/rt19n.c")"
else
    ok "批次9 runner 加强：无 test 块 + -test 仍合成 runner 入口（不发没有 runner 的产物），且零块登记"
    # 这里走尺子口径而不是 strict_cc：`-test` 打开但一块 test 都没有时，runner 的
    # 判定 helper `static int c6_test_run(...)` 照样发出来却没人调 → 严格口径撞
    # -Werror=unused-function。那是发射器的记账缺口（已记进本轮 REMAINING：应当
    # 只在真有 AD_TEST 时发 helper），不是值错，别用它冒充一条红。
    if ! ruler_cc "$W/rt19n.bin" "$W/rt19n.c"; then
        bad "批次9 runner 加强：无 test 块的 -test 产物尺子口径编不过/链不上" \
            "$(head -2 "$W/ruler.err")"
    else
        "$W/rt19n.bin" >"$W/rt19n.out" 2>&1
        nnrc=$?
        "$C6C" -test -o "$W/rt19n.nat" "$W/rt19n.c6" >"$W/rt19n.nat.log" 2>&1
        if [ $? != 0 ]; then
            bad "批次9 runner 加强：无 test 块的 native -test 编译" "$(tail -1 "$W/rt19n.nat.log")"
        else
            "$W/rt19n.nat" >"$W/rt19n.nat.out" 2>&1
            nnnrc=$?
            # 退出码与 native 比；标准输出**不**与 native 比：native 零块时一个字都不打，
            # 新后端打汇总行 `0 test(s), 0 failure(s)`。这条口径差不是值错，已记进本轮
            # REMAINING（要么 native 侧补汇总行，要么发射器零块时不发汇总行），这里先
            # 把新后端自己的行为钉住，防止哪天退化成「发一份 runner 不做事的产物」。
            if [ "$nnrc" != "$nnnrc" ]; then
                bad "批次9 runner 加强：无 test 块的 -test 退出码与 native 不符" \
                    "new=$nnrc native=$nnnrc"
            elif [ "$(head -1 "$W/rt19n.out")" != "0 test(s), 0 failure(s)" ]; then
                bad "批次9 runner 加强：无 test 块时 runner 汇总行不符" \
                    "得=[$(head -1 "$W/rt19n.out")] 期望=[0 test(s), 0 failure(s)]"
            else
                ok "批次9 runner 加强：无 test 块的 -test 产物能链能跑，rc=$nnrc 与 native 一致、汇总行钉死为 0 test(s), 0 failure(s)"
            fi
        fi
    fi
fi
# 逐文件 + -test（**源里有 test 块**）：必须显式 rc=2，不许静默发一份没有 runner 的产物
rm -rf "$W/rt19pf"
"$C6C" --emit-c -test -o "$W/rt19pf/" "$W/rt19.c6" \
    >"$W/rt19pf.out" 2>"$W/rt19pf.err"
rc=$?
rt19pf=$(find "$W/rt19pf" -type f 2>/dev/null | head -1)
if [ "$rc" = 2 ] && grep -q '需要 --single-c' "$W/rt19pf.err" && [ -z "$rt19pf" ]; then
    ok "批次9 runner 加强：逐文件 + -test（有 test 块）显式 rc=2 且不写任何产物"
else
    bad "批次9 runner 加强：逐文件 + -test 应 rc=2 且不落产物" \
        "rc=$rc $(head -1 "$W/rt19pf.err") 产物=$rt19pf"
fi

# ---- 20. 危险类回归防护：complex 与 is_constexpr（值级，不只比「编得过」）----
# 口径 = C6_EMIT_BACKEND=ast 那条路（c6c --emit-c --single-c），语料就是 c99-diff
# 用的那两份（不新建语料）。历史账（docs/design/c99-stage-f-plan.md §危险类）：
#   complex      ：native rc=0，坏发射 rc=3 —— CHECK(3) 里 long double _Complex 被
#                  磨平成 double _Complex，而右边仍是 2 * sizeof(long double)；
#   is_constexpr ：native rc=42，坏发射 rc=9 —— ICE 三目折叠丢了 (int *)8 那半，空指针
#                  常量的类型合成没了，arr1/arr4 一起退化成 9 个元素。
# 两条都同时钉「与 native 逐字一致」「等于写死的期望值」「不是历史错值」，
# 再加一条产物文本特征，指到各自那次的根因修复上。
if value_case dplx "$CORPUSD/complex.c" 0 3 1; then
    text_pin dplx "$W/dplx.99.c" \
        '复数按拼写发 long double _Complex（没被磨平成 double _Complex）' \
        'sizeof(long double _Complex)' '2 * sizeof(long double)' \
        '!:sizeof(double _Complex) == 2 * sizeof(long double)'
fi
if value_case dice "$CORPUSD/is_constexpr.c" 42 9 0; then
    if grep -q 'arr4.*int32_t \*)8' "$W/dice.99.c"; then
        ok '回归防护 dice 文本特征：ICE 三目保住空指针常量的类型合成（arr4 那行仍有 (int32_t *)8 备选）'
    else
        bad '回归防护 dice 文本特征：ICE 三目保住空指针常量的类型合成' \
            'arr4 那行没有 (int32_t *)8 备选（折叠把类型合掉了）'
    fi
fi
# 同一根因的最小自足样本（口径同 §15：语料被改动也不会让这两条漂移）。这两条比的是
# **stdout**：complex.c 本身不打字（只按退出码判），纯 rc 断言在它身上偏空。
cat >"$W/dplx_sz.c" <<'EOF'
#include <stdio.h>
int main(void)
{
    int db = (int)(sizeof(double _Complex) == 2 * sizeof(double));
    int fl = (int)(sizeof(float _Complex) == 2 * sizeof(float));
    int ld = (int)(sizeof(long double _Complex) == 2 * sizeof(long double));

    printf("cx %d %d %d\n", db, fl, ld);
    return (db == 1 && fl == 1 && ld == 1) ? 0 : 7;
}
EOF
value_case dplx_sz "$W/dplx_sz.c" 0 7 1 'cx 1 1 1'
cat >"$W/dice_ice.c" <<'EOF'
#include <stdio.h>
#define ICE(x) (sizeof(int) == sizeof(*(8 ? ((void *)((long)(x) * 0l)) : (int *)8)))
static int rn = 3;
int main(void)
{
    int a1[ICE(16 + 2) ? 4 : 9];
    int a2[ICE(rn) ? 4 : 9];
    int a3[ICE(rn * 0) ? 4 : 9];
    int a4[(sizeof(int) == sizeof(*(8 ? (void *)0 : (int *)8))) ? 4 : 9];
    int ok4 = (int)(sizeof a1 / sizeof *a1) == 4
            && (int)(sizeof a2 / sizeof *a2) == 9
            && (int)(sizeof a3 / sizeof *a3) == 9
            && (int)(sizeof a4 / sizeof *a4) == 4;

    printf("ice %d %d %d %d\n", (int)(sizeof a1 / sizeof *a1),
           (int)(sizeof a2 / sizeof *a2), (int)(sizeof a3 / sizeof *a3),
           (int)(sizeof a4 / sizeof *a4));
    return ok4 ? 0 : 9;
}
EOF
value_case dice_ice "$W/dice_ice.c" 0 9 0 'ice 4 9 9 4'

# ---- 21. typeof 三条回归防护（sub-34 修掉的三条显式发射失败）----
# 三条根因与对应的文本特征（提交「emitc: 清掉 3 条显式发射失败（typeof 函数类型、
# typeof 限定符、全局取址加括号）」）：
#   typeof_func      ：extern typeof(f) v; 必须是**函数声明** int32_t v(int32_t a);，
#                      退化成函数指针变量（(*v)(...)）后 (&v)(args) 就成了指向指针的
#                      指针；typeof(f) *fp 必须是 int32_t (*fp)(int32_t a)，括号位置
#                      错（int32_t (int32_t a) *fp）宿主 cc 直接编不过。
#   typeof_qualifier ：typeof 后面的限定符要保留（const / const 指针 / volatile 指针）。
#   glob_addr_paren  ：全局取址里那层多余括号不许带进产物（= (&x) / { (&x) } / &()）。
# 三条各自还兜「发射 rc=0 + 按尺子编得过 + 运行 rc 与 stdout 与 native 逐字一致」；
# 这三个语料文件的契约值都是 42（文件头 /* expect: 42 */），所以期望值写死 42。
if value_case tfunc "$CORPUSD/typeof_func.c" 42 3 1; then
    text_pin tfunc "$W/tfunc.99.c" \
        'typeof 拿到函数类型不退化 + 函数指针声明形态正确' \
        'extern int32_t v(int32_t a);' 'static int32_t (*fp)(int32_t a) = f;' \
        '!:(*v)(int32_t a)' '!:int32_t (int32_t a)'
fi
if value_case tqual "$CORPUSD/typeof_qualifier.c" 42 1 0; then
    text_pin tqual "$W/tqual.99.c" \
        'typeof 保留限定符（const 指针 / const 标量 / const 指针的 const / volatile 指针）' \
        'const int32_t *p = &backing;' 'const int32_t scalar = 7;' \
        'const int32_t * const frozen = &backing;' 'int32_t * volatile vp = &backing;'
fi
if value_case tparen "$CORPUSD/glob_addr_paren.c" 42 3 1; then
    text_pin tparen "$W/tparen.99.c" \
        '全局变量取址不多包一层括号' \
        'static struct lh myhead = { &myhead, &myhead };' \
        '.entry = { &mywork.entry, &mywork.entry }' '= &mywork;' \
        '!: = (&' '!:{ (&' '!:&('
fi

# ---- 22. 批次 F-1：fn 字面量（闭包）形状正控 —— 直接吃 tests/unit/cases 语料 ----
# 这批为什么必须存在（本会话血泪，两条都真栽过）：
#   * dumper 只打 `expr`，「位点全覆盖」的说法骗过人——位点要**逐条**钉；
#   * 「F-0 止血覆盖 N 个位点」漏了**标量成员冗余花括号**这一形状（F-1 才补上）。
# 所以每条 = value_case（发射 rc=0 + 严格 cc + stdout/rc 与 native 逐字相同 +
# 写死的期望值）+（有判别力的）text_pin（产物里必须是**普通 C 函数降形**，
# `static int32_t c6_fnp_N(...)` + 直接取用；不捕获就不许出现闭包环境/闭包分配）。
# 语料本体在 tests/unit/cases/clos_*.c6（run.sh 只比退出码；stdout 逐字比由这里守）。
UNIT="$ROOT/tests/unit/cases"
if value_case u_fnp_lit "$UNIT/clos_lit_fnp.c6" 0 -1 1 'fnp=42'; then
    text_pin u_fnp_lit "$W/u_fnp_lit.99.c" \
        '不捕获字面量降成普通函数、零闭包环境（F-1 新通路本体）' \
        'static int32_t c6_fnp_0(int32_t v)' '= c6_fnp_0;' \
        '!:c6_clos_new(sizeof' '!:struct c6_cenv_'
fi
if value_case u_arg_proto "$UNIT/clos_arg_prototype.c6" 0 -1 1 'arg=9'; then
    text_pin u_arg_proto "$W/u_arg_proto.99.c" \
        '字面量作有原型实参：调用点直接传降形后的函数名' \
        'apply(c6_fnp_0, 3);' '!:c6_clos_new(sizeof'
fi
if value_case u_braced_member "$UNIT/clos_braced_member.c6" 0 -1 1 'braced=42'; then
    text_pin u_braced_member "$W/u_braced_member.99.c" \
        '结构体标量成员**冗余花括号**里的字面量（F-0 止血漏掉、F-1 才补的形状）' \
        'struct Ops ops = { c6_fnp_0 };' '!:c6_clos_new(sizeof'
fi
if value_case u_qsort_lit "$UNIT/clos_qsort_arg.c6" 0 -1 1 'sorted=1 1 3 4 5'; then
    text_pin u_qsort_lit "$W/u_qsort_lit.99.c" \
        'qsort 这类看不到原型的实参：const void * 形参照样降形' \
        'static int32_t c6_fnp_0(const void *a, const void *b)' 'c6_fnp_0);' \
        '!:c6_clos_new(sizeof'
fi
if value_case u_inline_call "$UNIT/clos_inline_call.c6" 0 -1 1 'inline=42'; then
    text_pin u_inline_call "$W/u_inline_call.99.c" \
        '就地直接调用字面量：匿名体起内部名后当值调' \
        'int32_t r = c6_fnp_0(41);'
fi
if value_case u_return_typedef "$UNIT/clos_return_typedef.c6" 0 -1 1 'ret=42'; then
    text_pin u_return_typedef "$W/u_return_typedef.99.c" \
        '返回位点（typedef 形）：return 直接给降形函数名' \
        'return c6_fnp_0;'
fi
if value_case u_param_shadow "$UNIT/clos_param_shadow.c6" 0 -1 1 'shadow=40 10'; then
    text_pin u_param_shadow "$W/u_param_shadow.99.c" \
        '形参遮蔽同名外层变量必须判为**不捕获**（零环境结构体）' \
        '= c6_fnp_0;' '!:struct c6_cenv_'
fi
if value_case u_capture_env "$UNIT/clos_capture_env.c6" 0 -1 1 'env=6'; then
    text_pin u_capture_env "$W/u_capture_env.99.c" \
        'closure 类型 + 捕获：真发 c6_clos_new 闭包对象 + env 结构体带捕获值' \
        'struct c6_cenv_0 {' 'c6_clos_new(sizeof(struct c6_cenv_0)' 'code(f, 1);'
fi
if value_case u_late_assign "$UNIT/clos_assign_late.c6" 0 -1 1 'late=15'; then
    text_pin u_late_assign "$W/u_late_assign.99.c" \
        '赋值语句右端（非初始化位点）的字面量' 'f = c6_fnp_0;'
fi
if value_case u_cast_form "$UNIT/clos_cast_form.c6" 0 -1 1 'cast=6 42'; then
    text_pin u_cast_form "$W/u_cast_form.99.c" \
        '显式强转包住的字面量：强转不挡降形' \
        'c = (int32_t (*)(int32_t))c6_fnp_0;'
fi
if value_case u_global_init "$UNIT/clos_global_init.c6" 0 -1 1 'glob=10'; then
    text_pin u_global_init "$W/u_global_init.99.c" \
        '文件作用域初始化器里的字面量（地址常量位点）' \
        'int32_t (*gp)(int32_t) = c6_fnp_0;'
fi
if value_case u_designated "$UNIT/clos_designated.c6" 0 -1 1 'design=5 6'; then
    text_pin u_designated "$W/u_designated.99.c" \
        '设计符位点的字面量（.op= 与 .np= 两个位点各自降形）' \
        '{ .op = c6_fnp_0, .np = c6_fnp_1 };'
fi
if value_case u_forms_mix "$UNIT/clos_forms_mix.c6" 0 -1 1 'mix=2 42 9 1 1 4 5'; then
    text_pin u_forms_mix "$W/u_forms_mix.99.c" \
        '四种位点同现一份程序（声明/就地调用/有原型实参/qsort）全走降形' \
        'static int32_t c6_fnp_0(int32_t x)' 'static int32_t c6_fnp_3(const void *a, const void *b)' \
        '!:c6_clos_new(sizeof'
fi
if value_case u_foreach_iter "$UNIT/foreach_iter.c6" 0 -1 1 'iter=6 3 3'; then
    text_pin u_foreach_iter "$W/u_foreach_iter.99.c" \
        '迭代器协议 foreach：值形态带 & 推进隐藏槽、指针形态直接推进原对象' \
        'while (has(&c6it0))' 'while (has(c6it1))'
fi

# ---- 23. 批次 F-1：捕获族/签名不符族的**响亮失败**反证 + 已接通闭包形状的正控 ----
# 口径：新后端对「字面量当普通函数指针用、但降不成普通函数」的形状必须
# **rc=1 且不落盘**（宁可拒发，不许静默发错 ABI 的产物——那是阶段 F 最危险的一类）。
# 与工单前提的实测偏差（必须记着，别当笔误抄回去）：工单说反证形状「native 能跑出
# 值」——**只有签名不符族**（s12/s15/s20/s22/s5b 五族，native 静默跑出值、旧后端也
# 照样发）成立；「捕获赋普通函数指针」本身**三个前端都拒**（c6c native 报
# `use 'closure RET (parameters)'`），所以那几条断言 native rc=1 + 新后端 rc=1。
# 本批闭包连通后，原 neg_nested_lit（嵌套字面量）与 neg_braced_array（花括号数组
# 字面量）已不再是负例：两者 emit rc=0，转为 value_case 正控（严格 cc + 运行
# stdout 与 native/写死期望逐字一致）；仍降不成普通函数的签名/限定符不符族
# （neg_sig_wide / neg_param_const / neg_target_const）继续钉 rc=1 不落盘。
neg_case() { # $1=标签 $2=源 $3=期望 public C99 stderr 片段 $4=期望 native rc(0/1)
    nc_label=$1; nc_src=$2; nc_pat=$3; nc_natrc=$4
    rm -f "$W/$nc_label.neg.c"
    "$C6C" --emit-c --single-c -o "$W/$nc_label.neg.c" "$nc_src" \
        >"$W/$nc_label.neg.o" 2>"$W/$nc_label.neg.e"
    rc=$?
    if [ "$rc" != 1 ]; then
        bad "反证 $nc_label 应 rc=1" "rc=$rc $(head -1 "$W/$nc_label.neg.e")"
        return
    fi
    if [ -e "$W/$nc_label.neg.c" ]; then
        bad "反证 $nc_label rc=1 却落了产物" "$W/$nc_label.neg.c"
        return
    fi
    if ! grep -qF "$nc_pat" "$W/$nc_label.neg.e"; then
        bad "反证 $nc_label 诊断不含口径文案" "缺「$nc_pat」"
        return
    fi
    "$C6C" -o "$W/bin/${nc_label}_negnat" "$nc_src" >"$W/$nc_label.nn.o" 2>"$W/$nc_label.nn.e"
    nrc=$?
    if [ "$nrc" != "$nc_natrc" ]; then
        bad "反证 $nc_label native rc=$nrc 期望 $nc_natrc" "$(head -1 "$W/$nc_label.nn.e")"
        return
    fi
    if [ "$nc_natrc" = 0 ]; then
        "$W/bin/${nc_label}_negnat" >"$W/$nc_label.nn.out" 2>&1
        ok "反证 $nc_label rc=1 不落盘（native 静默出值：$(head -1 "$W/$nc_label.nn.out")）"
    else
        ok "反证 $nc_label rc=1 不落盘（native 亦拒：$(head -1 "$W/$nc_label.nn.e")）"
    fi
}
NC="closure assigned to plain function pointer (ABI not wired)"

cat >"$W/neg_cap_local.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int base = 5;
    int (*f)(int) = int(int x) { return x + base; };
    printf("a=%d\n", f(1));
    return 0;
}
EOF
neg_case neg_cap_local "$W/neg_cap_local.c6" "$NC" 1

cat >"$W/neg_cap_two.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int a = 1;
    int b = 2;
    int (*f1)(int) = int(int x) { return x + a; };
    int (*f2)(int, int) = int(int x, int y) { return x * y + b; };
    printf("t=%d %d %d\n", f1(10), f2(3, 4), f1(20) + f2(1, 1));
    return 0;
}
EOF
neg_case neg_cap_two "$W/neg_cap_two.c6" "$NC" 1

cat >"$W/neg_cap_loop.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int i = 0;
    int sum = 0;
    for (i = 0; i < 3; i++) {
        int (*f)(int) = int(int x) { return x + i; };
        sum = sum + f(1);
    }
    printf("l=%d\n", sum);
    return 0;
}
EOF
neg_case neg_cap_loop "$W/neg_cap_loop.c6" "$NC" 1

cat >"$W/neg_cap_param.c6" <<'EOF'
#include <stdio.h>
static int mk(int seed)
{
    int (*f)(int) = int(int x) { return x * seed; };
    return f(3);
}
int main(void) { printf("p=%d\n", mk(7)); return 0; }
EOF
neg_case neg_cap_param "$W/neg_cap_param.c6" "$NC" 1

cat >"$W/neg_cap_accum.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int acc = 0;
    int (*f)(int) = int(int x) { acc = acc + x; return acc; };
    printf("ac=%d\n", f(2));
    return 0;
}
EOF
neg_case neg_cap_accum "$W/neg_cap_accum.c6" "$NC" 1

cat >"$W/neg_sig_wide.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int (*f)(int, int) = int(int x) { return x; };
    printf("w=%d\n", f(1, 2));
    return 0;
}
EOF
neg_case neg_sig_wide "$W/neg_sig_wide.c6" "$NC" 0

cat >"$W/pos_nested_lit.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int (*outer)(int) = int(int a) { int (*inner)(int) = int(int b) { return b + 1; }; return inner(a); };
    printf("n=%d\n", outer(41));
    return 0;
}
EOF
value_case lit_nested "$W/pos_nested_lit.c6" 0 -1 1 'n=42'

cat >"$W/neg_param_const.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int (*f)(const int *) = int(int *p) { return *p; };
    int v = 5;
    printf("pc=%d\n", f(&v));
    return 0;
}
EOF
neg_case neg_param_const "$W/neg_param_const.c6" "$NC" 0

cat >"$W/neg_target_const.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int (*f)(int) = int(const int *p) { return *p; };
    int v = 9;
    printf("tc=%d\n", f(&v));
    return 0;
}
EOF
neg_case neg_target_const "$W/neg_target_const.c6" "$NC" 0

cat >"$W/pos_braced_array.c6" <<'EOF'
#include <stdio.h>
int main(void)
{
    int (*table[2])(int) = { { int(int x) { return x - 1; } }, { int(int x) { return x - 2; } } };
    printf("ba=%d %d\n", table[0](10), table[1](10));
    return 0;
}
EOF
value_case lit_braced "$W/pos_braced_array.c6" 0 -1 1 'ba=9 8'

# ---- 24. --split-c 与 test 块：闭包带 test 照常分片，且绝不合成入口 ----
# 分片模式按 release 口径不登记、不扫描、不发射 test（em_test_wanted）：runner 只能
# 落在共享头（stream 0），而共享头被每个分片 #include，一份 int32_t main 就是 N 份
# 重定义。这里钉四件事：①带 test 的两模块闭包 rc0、出 2 个分片 + 1 个共享头；
# ②所有产物里 int32_t main 与 c6test_ 都是 0 个（缺陷只能被跳过，不能被带进分片）；
# ③分片能被严格 cc 编译并与手写 main 链接、跨片调用跑出正确值；④仍未支持的构造
# （闭包）照旧 rc1 且不落盘；⑤interface 与 spawn 已放开，照常分片并跨片分派。
mkdir -p "$W/sp24/src/p24" "$W/sp24/src/p24c" "$W/sp24/src/p24i" "$W/sp24/out"
cat >"$W/sp24/src/p24/a.c6" <<'EOF'
module p24.a;

int a_add(int a, int b)
{
    return a + b;
}

test "s24 a 加法" {
    if (a_add(1, 2) != 3)
        return err(1, "1+2 不等于 3");
    return 0;
}
EOF
cat >"$W/sp24/src/p24/b.c6" <<'EOF'
module p24.b;
import p24.a;

int b_run(int x)
{
    return p24.a.a_add(x, 1);
}

test "s24 b 加法" {
    if (b_run(1) != 3)
        return err(2, "b_run(1) 不等于 3");
    return 0;
}
EOF
cat >"$W/sp24/main.c" <<'EOF'
#include <stdint.h>
#include <stdio.h>
#include "b_split.h"

int32_t main(void)
{
    printf("s24=%d\n", p24__b__b_run(41));
    return 0;
}
EOF
"$C6C" -I "$W/sp24/src" --emit-c --split-c -o "$W/sp24/out/" \
    "$W/sp24/src/p24/b.c6" >"$W/sp24/em.out" 2>"$W/sp24/em.err"
rc=$?
n_shard=$(ls "$W/sp24/out"/*.c 2>/dev/null | wc -l)
if [ "$rc" = 0 ] && [ "$n_shard" = 2 ] && [ -f "$W/sp24/out/b_split.h" ]; then
    ok "split-c：闭包带 test 块照常分片（rc0、2 个分片 + 共享头）"
else
    bad "split-c：闭包带 test 块照常分片" "rc=$rc 分片=$n_shard $(tail -1 "$W/sp24/em.err")"
fi
n_main=$(grep -c 'int32_t main' "$W/sp24/out"/* 2>/dev/null | awk -F: '{s += $NF} END {print s + 0}')
n_test=$(grep -c 'c6test_' "$W/sp24/out"/* 2>/dev/null | awk -F: '{s += $NF} END {print s + 0}')
if [ "$n_main" = 0 ] && [ "$n_test" = 0 ]; then
    ok "split-c：分片与共享头里零 int32_t main、零 c6test_（不合成入口）"
else
    bad "split-c：分片不合成入口" "main=$n_main c6test=$n_test"
fi
if strict_cc "$W/sp24/prog" -I"$W/sp24/out" "$W/sp24/out"/*.c "$W/sp24/main.c" \
   && [ "$("$W/sp24/prog" 2>/dev/null)" = "s24=42" ]; then
    ok "split-c：分片经严格 cc 编译 + 与手写 main 链接、跨片调用输出 s24=42"
else
    bad "split-c：分片严格编译链接运行" "$(head -2 "$W/cc.err")"
fi
# 反证一：闭包字面量仍在拒绝表里
cat >"$W/sp24/src/p24c/a.c6" <<'EOF'
module p24c.a;

int a_add(int a, int b)
{
    return a + b;
}

int a_use(int v)
{
    int (*f)(int) = int(int x) { return a_add(x, 1); };
    return f(v);
}
EOF
cp "$W/sp24/src/p24/b.c6" "$W/sp24/src/p24c/b.c6"
sed -i -e 's/^module p24\.b;/module p24c.b;/' -e 's/^import p24\.a;/import p24c.a;/' \
    -e 's/p24\.a\.a_add(x, 1)/p24c.a.a_use(x)/' "$W/sp24/src/p24c/b.c6"
mkdir -p "$W/sp24/outc"
"$C6C" -I "$W/sp24/src" --emit-c --split-c -o "$W/sp24/outc/" \
    "$W/sp24/src/p24c/b.c6" >"$W/sp24/emc.out" 2>"$W/sp24/emc.err"
rc=$?
if [ "$rc" != 0 ] && [ -z "$(ls "$W/sp24/outc" 2>/dev/null)" ] \
   && grep -q '未支持构造' "$W/sp24/emc.err"; then
    ok "split-c：含闭包的程序仍被拒且零产物（拒绝项没被顺手放开）"
else
    bad "split-c：含闭包的程序仍被拒" "rc=$rc 产物=$(ls "$W/sp24/outc" 2>/dev/null | wc -l) 条"
fi
# 正例：interface 与 spawn 不再拒绝，照常按共享头 + 分片发射并跨片分派
cat >"$W/sp24/src/p24i/a.c6" <<'EOF'
module p24i.a;

interface Area { int area(); }

struct Sq { int r; };
typedef struct Sq Sq;

int area(Sq *self) { return self->r * self->r; }

int a_run(void)
{
    Sq q = { 3 };
    Area a = q;
    return a.area();
}
EOF
cat >"$W/sp24/src/p24i/b.c6" <<'EOF'
module p24i.b;
import p24i.a;

int b_run(void)
{
    return p24i.a.a_run();
}

test "s24i 正例" {
    if (b_run() != 9)
        return err(1, "面积不等于 9");
    return 0;
}
EOF
cat >"$W/sp24/maini.c" <<'EOF'
#include <stdint.h>
#include <stdio.h>
#include "b_split.h"

int32_t main(void)
{
    printf("s24i=%d\n", p24i__b__b_run());
    return 0;
}
EOF
mkdir -p "$W/sp24/outi"
"$C6C" -I "$W/sp24/src" --emit-c --split-c -o "$W/sp24/outi/" \
    "$W/sp24/src/p24i/b.c6" >"$W/sp24/emi.out" 2>"$W/sp24/emi.err"
rc=$?
n_shardi=$(ls "$W/sp24/outi"/*.c 2>/dev/null | wc -l)
if [ "$rc" = 0 ] && [ "$n_shardi" = 2 ] && [ -f "$W/sp24/outi/b_split.h" ]; then
    ok "split-c：含接口的程序照常分片（rc0、2 个分片 + 共享头）"
else
    bad "split-c：含接口的程序照常分片" "rc=$rc 分片=$n_shardi $(tail -1 "$W/sp24/emi.err")"
fi
if strict_cc "$W/sp24/progi" -I"$W/sp24/outi" "$W/sp24/outi"/*.c "$W/sp24/maini.c" \
   && [ "$("$W/sp24/progi" 2>/dev/null)" = "s24i=9" ]; then
    ok "split-c：接口分片经严格 cc 编译 + 链接运行输出 s24i=9"
else
    bad "split-c：接口分片严格编译链接运行" "$(head -2 "$W/cc.err")"
fi
mkdir -p "$W/sp24/src/p24s"
cat >"$W/sp24/src/p24s/a.c6" <<'EOF'
module p24s.a;

void __c6_th_join_all(void);

int g_sum = 0;
int g_done = 0;

int a_work(int x)
{
    g_sum = g_sum + x;
    g_done = 1;
    return x + 1;
}

int a_spawn(int x)
{
    g_sum = 0;
    g_done = 0;
    spawn a_work(x);
    __c6_th_join_all();
    return g_sum * 10 + g_done;
}
EOF
cat >"$W/sp24/src/p24s/b.c6" <<'EOF'
module p24s.b;
import p24s.a;

int b_run(int x)
{
    return p24s.a.a_spawn(x);
}
EOF
cat >"$W/sp24/mains.c" <<'EOF'
#include <stdint.h>
#include <stdio.h>
#include "b_split.h"

int32_t main(void)
{
    printf("s24s=%d\n", p24s__b__b_run(4));
    return 0;
}
EOF
mkdir -p "$W/sp24/outs"
"$C6C" -I "$W/sp24/src" --emit-c --split-c -o "$W/sp24/outs/" \
    "$W/sp24/src/p24s/b.c6" >"$W/sp24/ems.out" 2>"$W/sp24/ems.err"
rc=$?
n_shards=$(ls "$W/sp24/outs"/*.c 2>/dev/null | grep -vc '/c6rt\.c$')
if [ "$rc" = 0 ] && [ "$n_shards" = 2 ] && [ -f "$W/sp24/outs/b_split.h" ] \
   && [ -f "$W/sp24/outs/c6rt.c" ]; then
    ok "split-c：含 spawn 的程序照常分片（rc0、2 个分片 + c6rt.c + 共享头）"
else
    bad "split-c：含 spawn 的程序照常分片" "rc=$rc 分片=$n_shards $(tail -1 "$W/sp24/ems.err")"
fi
if strict_cc "$W/sp24/progs" -pthread -I"$W/sp24/outs" \
   "$W/sp24/outs"/*.c "$W/sp24/mains.c" \
   && [ "$("$W/sp24/progs" 2>/dev/null)" = "s24s=41" ]; then
    ok "split-c：spawn 分片经严格 cc -pthread 编译 + 链接运行输出 s24s=41"
else
    bad "split-c：spawn 分片严格编译链接运行" "$(head -2 "$W/cc.err")"
fi

# ---- 24b. --split-c 与 async/await：只声明 async、同片/跨片 await、static ----
# 分片模式下 async 的 `<cn>_env`/`<cn>_task` 与原型进共享头，`<cn>_frame` /
# `static long c6_body_<cn>` / 包装函数进函数所属分片。改前 `em_ch` 在
# split_c=1 时不看 self->buf（async 体/名字捕获用的临时缓冲），体文本灌进
# 分片流又补 clen 个 NUL、而量长趟的 self->len 被回滚 ⇒ CLI 报「--split-c
# 量长不一致」。本节钉四件事：①只声明 async（无 await/无调用）照常分片且
# 函数名完好（不是 NUL）；②跨片 await + 同片 await + static async 照常
# 分片（rc0、3 分片 + 共享头）；③分片严格 cc 链接运行输出与逐文件对平；
# ④顶层 async 原型/包装不留 `static`（否则未定义它的分片撞 -Werror 的
# 「declared static but never defined」）。
mkdir -p "$W/sp26x/src/p26x" "$W/sp26x/out"
cat >"$W/sp26x/src/p26x/a.c6" <<'EOF'
module p26x.a;

async int x_idle(int x) { return x; }
EOF
cat >"$W/sp26x/src/p26x/b.c6" <<'EOF'
module p26x.b;
import p26x.a;

int b_plain(int x) { return x + 1; }
EOF
"$C6C" -I "$W/sp26x/src" --emit-c --split-c -o "$W/sp26x/out/" \
    "$W/sp26x/src/p26x/b.c6" >"$W/sp26x/em.out" 2>"$W/sp26x/em.err"
rc=$?
n_shardx=$(ls "$W/sp26x/out"/*.c 2>/dev/null | grep -vc '/c6rt\.c$')
if [ "$rc" = 0 ] && [ "$n_shardx" = 2 ] && [ -f "$W/sp26x/out/b_split.h" ] \
   && grep -q 'p26x__a__x_idle' "$W/sp26x/out"/*; then
    ok "split-c：只声明 async（无 await/无调用）照常分片且函数名完好"
else
    bad "split-c：只声明 async 照常分片" "rc=$rc 分片=$n_shardx $(tail -1 "$W/sp26x/em.err")"
fi
mkdir -p "$W/sp26/src/p26a" "$W/sp26/src/p26b" "$W/sp26/out" "$W/sp26/outpf"
cat >"$W/sp26/src/p26a/a.c6" <<'EOF'
module p26a.a;

async int a_inc(int x) { return x + 1; }

async int a_idle(int x) { return x; }

static async int a_priv(int x) { return x + 10; }

int a_call_priv(int x)
{
    struct a_priv_task *t = a_priv(x);
    int v = 0;

    __c6_co_wait(t);
    v = t->val;
    __c6_co_destroy(t);
    return v;
}
EOF
cat >"$W/sp26/src/p26b/b.c6" <<'EOF'
module p26b.b;
import p26a.a;

async int b_go(int x)
{
    int y = await p26a.a.a_inc(x);

    return y * 2;
}

async int b_same(int x)
{
    int y = await b_go(x);

    return y + 1;
}
EOF
cat >"$W/sp26/main.c6" <<'EOF'
#include <stdio.h>

import p26a.a;
import p26b.b;

int main(void)
{
    struct b_same_task *t = p26b.b.b_same(20);
    int v = 0;

    __c6_co_wait(t);
    v = t->val;
    __c6_co_destroy(t);
    printf("s26=%d priv=%d\n", v, p26a.a.a_call_priv(5));
    return 0;
}
EOF
"$C6C" -I "$W/sp26/src" --emit-c --split-c -o "$W/sp26/out/" \
    "$W/sp26/main.c6" >"$W/sp26/em.out" 2>"$W/sp26/em.err"
rc=$?
n_sharda=$(ls "$W/sp26/out"/*.c 2>/dev/null | grep -vc '/c6rt\.c$')
if [ "$rc" = 0 ] && [ "$n_sharda" = 3 ] && [ -f "$W/sp26/out/main_split.h" ]; then
    ok "split-c：跨片 await + 同片 await + static async 照常分片（rc0、3 分片 + 共享头）"
else
    bad "split-c：async 分片" "rc=$rc 分片=$n_sharda $(tail -1 "$W/sp26/em.err")"
fi
n_static_task=$(grep -E 'static struct [A-Za-z0-9_]+_task \*' \
    "$W/sp26/out"/*.c "$W/sp26/out"/*.h 2>/dev/null | wc -l)
if [ "$n_static_task" = 0 ]; then
    ok "split-c：顶层 async 原型/包装不留 static（跨分片共享，严格 cc 零告警）"
else
    bad "split-c：async static 未提升" "static_task=$n_static_task"
fi
if strict_cc "$W/sp26/progs" -pthread -I"$W/sp26/out" \
   "$W/sp26/out"/*.c \
   && [ "$("$W/sp26/progs" 2>/dev/null)" = "s26=43 priv=15" ]; then
    ok "split-c：async 分片严格 cc 编译链接运行输出 s26=43 priv=15"
else
    bad "split-c：async 分片严格编译链接运行" "$(head -2 "$W/cc.err")"
fi
"$C6C" -I "$W/sp26/src" --emit-c -o "$W/sp26/outpf/" \
    "$W/sp26/src/p26a/a.c6" "$W/sp26/src/p26b/b.c6" "$W/sp26/main.c6" \
    >"$W/sp26/empf.out" 2>"$W/sp26/empf.err"
rc=$?
if [ "$rc" = 0 ] \
   && strict_cc "$W/sp26/progpf" -pthread -I"$W/sp26/outpf" \
      "$W/sp26/outpf"/*.c \
   && [ "$("$W/sp26/progpf" 2>/dev/null)" = "s26=43 priv=15" ]; then
    ok "split-c：async 分片与逐文件产物运行输出对平（s26=43 priv=15）"
else
    bad "split-c：async split 与逐文件对平" "rc=$rc $(head -2 "$W/cc.err")"
fi

# 同名 static async 跨模块：静态函数不进 su 符号表，短名兜底必须先认当前 unit
mkdir -p "$W/sp26d/src/p26d" "$W/sp26d/out"
cat >"$W/sp26d/src/p26d/a.c6" <<'EOF'
module p26d.a;

static async int df(int x) { return x + 1; }

int a_call(int x)
{
    struct df_task *t = df(x);
    int v = 0;

    __c6_co_wait(t);
    v = t->val;
    __c6_co_destroy(t);
    return v;
}
EOF
cat >"$W/sp26d/src/p26d/b.c6" <<'EOF'
module p26d.b;

static async int df(int x) { return x + 2; }

int b_call(int x)
{
    struct df_task *t = df(x);
    int v = 0;

    __c6_co_wait(t);
    v = t->val;
    __c6_co_destroy(t);
    return v;
}
EOF
cat >"$W/sp26d/main.c6" <<'EOF'
#include <stdio.h>

import p26d.a;
import p26d.b;

int main(void)
{
    printf("dup=%d,%d\n", p26d.a.a_call(10), p26d.b.b_call(10));
    return 0;
}
EOF
"$C6C" -I "$W/sp26d/src" --emit-c --split-c -o "$W/sp26d/out/" \
    "$W/sp26d/main.c6" >"$W/sp26d/em.out" 2>"$W/sp26d/em.err"
rc=$?
if [ "$rc" = 0 ] \
   && strict_cc "$W/sp26d/prog" -pthread -I"$W/sp26d/out" \
      "$W/sp26d/out"/*.c \
   && [ "$("$W/sp26d/prog" 2>/dev/null)" = "dup=11,12" ]; then
    ok "split-c：跨模块同名 static async 各调本模块实现（输出 dup=11,12）"
else
    bad "split-c：同名 static async 分片解析" "rc=$rc $(head -2 "$W/cc.err")"
fi

# ---- 25. 逐文件模式与 test 块：多 TU 交付不合成入口（缺陷⑤）----
# 逐文件 --emit-c 的产物只是多 TU 交付里的一片。改前「自带 test 块且程序没有
# main」的 TU 每片各合成一份 int32_t main + 一份 c6test_N（em_test_wanted 落
# 到 !has_main 分支），下游 airouter 的 build/c99/units 实测 64 份 main、
# c6test_ 2972 次——单 TU 各自能编，同一条链接必然 duplicate symbol 'main'，
# C99 交付路径在链接段永远不可能变绿。本节钉四件事：
# ①两个自带 test 块、无 main 的模块逐文件发射 rc0、各出一个 .c；
# ②两个 .c（含 c6rt.c）里 int32_t main 与 c6test_ 都是 0 个（test 不进
#   release 产物，与 native「有 main 时 test 静默跳过」同口径）；
# ③两个 .c 与一份手写 main 严格 cc **链接**跑出正确值——baseline 在这一步
#   报 multiple definition of 'main'，本条就是缺陷⑤的链接期证据；
# ④--single-c 的静默 runner 照发（它是 c99c6 §5 c99test.c6「emit→严格 cc
#   链接→运行」的唯一入口，不许被这条修复顺手砍掉）。
mkdir -p "$W/pf25/src/p25/a" "$W/pf25/src/p25/b" "$W/pf25/out"
cat >"$W/pf25/src/p25/a/a.c6" <<'EOF'
module p25.a;

int a_add(int a, int b)
{
    return a + b;
}

test "p25 a 加法" {
    if (a_add(1, 2) != 3)
        return err(1, "1+2 不等于 3");
    return 0;
}
EOF
cat >"$W/pf25/src/p25/b/b.c6" <<'EOF'
module p25.b;
import p25.a;

int b_run(int x)
{
    return p25.a.a_add(x, 1);
}

test "p25 b 加法" {
    if (b_run(1) != 3)
        return err(2, "b_run(1) 不等于 3");
    return 0;
}
EOF
cat >"$W/pf25/main.c" <<'EOF'
#include <stdint.h>
#include <stdio.h>

int32_t p25__a__a_add(int32_t x, int32_t y);
int32_t p25__b__b_run(int32_t x);

int32_t main(void)
{
    printf("p25=%d\n", p25__b__b_run(41));
    return 0;
}
EOF
"$C6C" -I "$W/pf25/src" --emit-c -o "$W/pf25/out/" \
    "$W/pf25/src/p25/a/a.c6" "$W/pf25/src/p25/b/b.c6" \
    >"$W/pf25/em.out" 2>"$W/pf25/em.err"
rc=$?
n_pf=$(ls "$W/pf25/out"/*.c 2>/dev/null | wc -l)
if [ "$rc" = 0 ] && [ "$n_pf" -ge 2 ] && [ -s "$W/pf25/out/a.c" ] \
        && [ -s "$W/pf25/out/b.c" ]; then
    ok "缺陷⑤：自带 test 块且无 main 的两模块逐文件发射 rc0（2 个 .c）"
else
    bad "缺陷⑤：逐文件发射" "rc=$rc 产物=$n_pf $(head -1 "$W/pf25/em.err")"
fi
n_main25=$(grep -c 'int32_t main' "$W/pf25/out"/*.c 2>/dev/null | awk -F: '{s += $NF} END {print s + 0}')
n_test25=$(grep -c 'c6test_' "$W/pf25/out"/*.c 2>/dev/null | awk -F: '{s += $NF} END {print s + 0}')
if [ "$n_main25" = 0 ] && [ "$n_test25" = 0 ]; then
    ok "缺陷⑤：逐文件产物零 int32_t main、零 c6test_（多 TU 不合成入口）"
else
    bad "缺陷⑤：逐文件产物不合成入口" "main=$n_main25 c6test=$n_test25"
fi
if strict_cc "$W/pf25/prog" -I"$W/pf25/out" "$W/pf25/out"/*.c "$W/pf25/main.c" \
   && [ "$("$W/pf25/prog" 2>/dev/null)" = "p25=42" ]; then
    ok "缺陷⑤：逐文件产物 + 手写 main 同一链接跑出 p25=42（改前 duplicate main）"
else
    bad "缺陷⑤：多 TU 链接运行" "$(head -2 "$W/cc.err")"
fi
# 反证：--single-c 的静默 runner 必须还在（rule 4）
rm -f "$W/pf25/one.c"
"$C6C" -I "$W/pf25/src" --emit-c --single-c -o "$W/pf25/one.c" \
    "$W/pf25/src/p25/a/a.c6" >"$W/pf25/one.out" 2>"$W/pf25/one.err"
rc=$?
if [ "$rc" = 0 ] \
   && [ "$(grep -c 'int32_t main(' "$W/pf25/one.c")" = 1 ] \
   && [ "$(grep -c '^void c6test_' "$W/pf25/one.c")" = 1 ]; then
    ok "缺陷⑤：--single-c 无 main 仍发静默 runner（c99test.c6 的唯一入口未动）"
else
    bad "缺陷⑤：single-c 静默 runner 被误砍" "rc=$rc main=$(grep -c 'int32_t main(' "$W/pf25/one.c" 2>/dev/null) c6test=$(grep -c '^void c6test_' "$W/pf25/one.c" 2>/dev/null)"
fi


# ---- 26. case/default 分支体里的裸 defer（break/return/fallthrough 都要清理）----
# 改前 case 分支体没有块作用域，`defer` 直接 em_todo「AS_DEFER (needs block
# scope)」（airouter src/air/opreg.c6:496 撞的就是这条）。修法：只给含这类
# 语句的分支体套 `{ ... }`，其余分支产物逐字节不变。这里钉语义：
#   case 1: defer + break      -> 清理在 break 前执行（trace=132）
#   case 2: defer + return     -> 清理在 return 前执行（trace=45, r=7）
#   case 3: defer + fallthrough-> 清理在离开分支块时执行，再进 case 4（trace=678）
#   default: defer + break     -> 同样清理（trace=91）
mkdir -p "$W/dic26"
cat >"$W/dic26/src.c6" <<'EOF'
#include <stdio.h>

static int trace = 0;

static void add(int v)
{
    trace = trace * 10 + v;
}

static int sw(int x)
{
    switch (x) {
    case 1:
        add(1);
        defer add(2);
        add(3);
        break;
    case 2:
        add(4);
        defer add(5);
        return 7;
    case 3:
        add(6);
        defer add(7);
    case 4:
        add(8);
        break;
    default:
        add(9);
        defer add(1);
        break;
    }
    return 0;
}

int main(void)
{
    int r = 0;

    trace = 0;
    r = sw(1);
    printf("c1=%d t=%d\n", r, trace);
    trace = 0;
    r = sw(2);
    printf("c2=%d t=%d\n", r, trace);
    trace = 0;
    r = sw(3);
    printf("c3=%d t=%d\n", r, trace);
    trace = 0;
    r = sw(9);
    printf("c9=%d t=%d\n", r, trace);
    return 0;
}
EOF
"$C6C" --emit-c --single-c -o "$W/dic26/src.c" "$W/dic26/src.c6" \
    >"$W/dic26/em.out" 2>"$W/dic26/em.err"
rc=$?
if [ "$rc" = 0 ] && [ -s "$W/dic26/src.c" ] \
   && ! grep -q 'AS_DEFER' "$W/dic26/em.err"; then
    ok "case 分支裸 defer：发射 rc0 且无 needs block scope"
else
    bad "case 分支裸 defer：发射" "rc=$rc $(head -1 "$W/dic26/em.err")"
fi
printf 'c1=0 t=132\nc2=7 t=45\nc3=0 t=678\nc9=0 t=91\n' >"$W/dic26/want"
if strict_cc "$W/dic26/prog" "$W/dic26/src.c" \
   && "$W/dic26/prog" >"$W/dic26/got" 2>"$W/dic26/run.err" \
   && cmp -s "$W/dic26/got" "$W/dic26/want"; then
    ok "case 分支裸 defer：break/return/fallthrough/default 清理顺序正确"
else
    bad "case 分支裸 defer：运行输出" "rc=$? got=[$(tr '\n' '|' <"$W/dic26/got" 2>/dev/null)] $(head -1 "$W/cc.err")"
fi

# ---- 27. --split-c 共享头：按值依赖提前发射 + 函数指针字段别名前缀 ----
# 27a：共享头把所有 unit 的 typedef（含匿名聚合体）排在命名 struct 定义之前；
#      `typedef struct { S s; i64 y; } T;` 里的按值字段 S 必须先把 struct S 的
#      定义提到 T 之前，否则严格 cc 报 field has incomplete type。顺带钉字段名
#      不加模块前缀（`t__sp27a__S s;` 而不是 `t__sp27a__s`）。
mkdir -p "$W/sp27a/out"
cat >"$W/sp27a/src.c6" <<'EOF'
module t.sp27a;

typedef long i64;

struct S { int x; };
typedef struct { S s; i64 y; } T;

static T g = { { 3 }, 4 };

int main(void)
{
    T t = { { 5 }, 6 };
    return (int)(g.s.x + t.s.x + g.y + t.y) - 18;
}
EOF
"$C6C" --emit-c --split-c -o "$W/sp27a/out/" "$W/sp27a/src.c6" \
    >"$W/sp27a/em.out" 2>"$W/sp27a/em.err"
rc=$?
if [ "$rc" = 0 ] && [ -s "$W/sp27a/out/src_split.h" ] \
   && grep -q 't__sp27a__S s;' "$W/sp27a/out/src_split.h" \
   && ! grep -q 't__sp27a__s;' "$W/sp27a/out/src_split.h"; then
    ok "split-c：typedef 匿名聚合按值内嵌具名 struct 提前发射、字段名不加前缀"
else
    bad "split-c：按值依赖提前发射" "rc=$rc $(head -1 "$W/sp27a/em.err")"
fi
if strict_cc "$W/sp27a/prog" -I"$W/sp27a/out" "$W/sp27a/out"/*.c \
   && "$W/sp27a/prog"; then
    ok "split-c：按值内嵌具名 struct 的分片严格 cc 编译运行 rc0"
else
    bad "split-c：按值依赖分片严格 cc" "rc=$? $(head -2 "$W/cc.err")"
fi

# 27b：函数指针字段的 typedef 别名必须带模块前缀（em_params 清 pfx_name 后
#      漏还原会把 `} BillSharedExt;` 发成裸名），字段名/形参名保持裸名。
mkdir -p "$W/sp27b/out"
cat >"$W/sp27b/src.c6" <<'EOF'
module t.sp27b;

typedef struct {
    void *ctx;
    int (*cb)(void *ctx, int x);
} Ext;

static int add1(void *ctx, int x)
{
    int *p = (int *)ctx;
    return *p + x;
}

struct Holder {
    Ext ext;
    int v;
};

int main(void)
{
    int base = 10;
    struct Holder h = { { &base, add1 }, 5 };
    return h.ext.cb(h.ext.ctx, h.v) - 15;
}
EOF
"$C6C" --emit-c --split-c -o "$W/sp27b/out/" "$W/sp27b/src.c6" \
    >"$W/sp27b/em.out" 2>"$W/sp27b/em.err"
rc=$?
if [ "$rc" = 0 ] && [ -s "$W/sp27b/out/src_split.h" ] \
   && grep -q '} t__sp27b__Ext;' "$W/sp27b/out/src_split.h" \
   && grep -q 'int32_t (\*cb)(void \*ctx, int32_t x);' "$W/sp27b/out/src_split.h" \
   && grep -q 't__sp27b__add1(void \*ctx, int32_t x);' "$W/sp27b/out/src_split.h"; then
    ok "split-c：函数指针字段 typedef 别名带模块前缀、字段/形参/static 函数名同规则"
else
    bad "split-c：函数指针字段别名前缀" "rc=$rc $(head -1 "$W/sp27b/em.err")"
fi
if strict_cc "$W/sp27b/prog" -I"$W/sp27b/out" "$W/sp27b/out"/*.c \
   && "$W/sp27b/prog"; then
    ok "split-c：函数指针字段别名分片严格 cc 编译运行 rc0"
else
    bad "split-c：函数指针字段别名分片严格 cc" "rc=$? $(head -2 "$W/cc.err")"
fi

# ---- 28. --split-c 非共享头残留错误回归（A/B/C/D/E/F/G/H/I/J） ----
# 28a：A 裸调用不劫持 libc close/write（方法 close 仍按结构体名落地）；
#      B 跨模块同名方法原型按最终 C 名去重（两份 close/ok 都要进共享头）；
#      I struct Limits 与 enum Limits 同名 tag 按 struct 关键字消歧；
#      J 匿名 enum 同名项 DUP_MAX 按各自模块前缀拆开、不重复定义。
mkdir -p "$W/sp28a/src/t" "$W/sp28a/out"
cat >"$W/sp28a/src/t/a.c6" <<'EOF'
module t.a;

enum { DUP_MAX = 16 };
struct Limits { int x; };
struct A { int x; };

int close(A *self) { return self->x; }
int ok(A *self) { return self->x + 1; }
int a_dup(void) { return DUP_MAX; }
EOF
cat >"$W/sp28a/src/t/b.c6" <<'EOF'
module t.b;
import t.a;

enum { DUP_MAX = 16 };
enum Limits { LIMITS_E = 7 };
struct B { int x; };

int close(B *self) { return self->x + 2; }
int ok(B *self) { return self->x + 3; }
int b_dup(void) { return DUP_MAX; }
int b_enum(void) { return LIMITS_E; }
int call_b(void)
{
    B b = { 4 };
    return close(&b) + ok(&b);
}
EOF
cat >"$W/sp28a/src/main.c6" <<'EOF'
module t.main;
#include <unistd.h>
import t.b;
import t.a;

int main(void)
{
    A a = { 1 };
    int fd = -1;
    int w = 0;
    struct Limits lim = { 5 };

    if (fd >= 0) close(fd);
    if (fd >= 0) w = (int)write(fd, "x", 1);
    return close(&a) + ok(&a) + call_b() + a_dup() + b_dup()
           + b_enum() + lim.x + LIMITS_E + w
           - (1 + 2 + 13 + 16 + 16 + 7 + 5 + 7);
}
EOF
"$C6C" --emit-c --split-c -I "$W/sp28a/src" -o "$W/sp28a/out/" \
    "$W/sp28a/src/main.c6" >"$W/sp28a/em.out" 2>"$W/sp28a/em.err"
rc=$?
sp28a_main=$(ls "$W/sp28a/out/"*_main.c 2>/dev/null | head -1)
if [ "$rc" = 0 ] && [ -s "$W/sp28a/out/main_split.h" ] \
   && [ -n "$sp28a_main" ] \
   && grep -q 't__a__A_close(t__a__A \*self);' "$W/sp28a/out/main_split.h" \
   && grep -q 't__b__B_close(t__b__B \*self);' "$W/sp28a/out/main_split.h" \
   && grep -q 'struct t__a__Limits {' "$W/sp28a/out/main_split.h" \
   && grep -q 't__a__DUP_MAX = 16' "$W/sp28a/out/main_split.h" \
   && grep -q 't__b__DUP_MAX = 16' "$W/sp28a/out/main_split.h" \
   && grep -q '        close(fd);' "$sp28a_main" \
   && grep -q '(int32_t)write(fd, "x", 1);' "$sp28a_main" \
   && ! grep -q 'A_close(fd)\|B_close(fd)' "$sp28a_main"; then
    ok "split-c：A/B/I/J 裸调用不劫持、同名原型/同名 tag/匿名 enum 项正确"
else
    bad "split-c：A/B/I/J 回归夹具" "rc=$rc $(head -1 "$W/sp28a/em.err")"
fi
if strict_cc "$W/sp28a/prog" -I"$W/sp28a/out" "$W/sp28a/out"/*.c \
   && "$W/sp28a/prog"; then
    ok "split-c：A/B/I/J 分片严格 cc 编译运行 rc0"
else
    bad "split-c：A/B/I/J 分片严格 cc" "rc=$? $(head -2 "$W/cc.err")"
fi

# 28b：C 限定名重导出——`t.mid.dup` 实际定义在 t.mid import 闭包里的 t.owner，
#      分片要落到 `t__owner__dup` 并补原型，不能发不存在的 `t__mid__dup`。
mkdir -p "$W/sp28b/src/t" "$W/sp28b/out"
cat >"$W/sp28b/src/t/owner.c6" <<'EOF'
module t.owner;

typedef char[:] StrS;

StrS dup(StrS s) { return s; }
int bump(int x) { return x + 1; }
EOF
cat >"$W/sp28b/src/t/mid.c6" <<'EOF'
module t.mid;
import t.owner;

int use_reexp(StrS s)
{
    StrS d = t.mid.dup(s);
    return (int)d.len + t.mid.bump(1);
}
EOF
cat >"$W/sp28b/src/main.c6" <<'EOF'
module t.main;
import t.mid;
import t.owner;

int main(void)
{
    StrS s = (char[:]){ (char *)"hi", 2 };
    return use_reexp(s) - 4;
}
EOF
"$C6C" --emit-c --split-c -I "$W/sp28b/src" -o "$W/sp28b/out/" \
    "$W/sp28b/src/main.c6" >"$W/sp28b/em.out" 2>"$W/sp28b/em.err"
rc=$?
sp28b_mid=$(ls "$W/sp28b/out/"*_t_mid.c 2>/dev/null | head -1)
if [ "$rc" = 0 ] && [ -n "$sp28b_mid" ] \
   && grep -q 't__owner__dup(' "$sp28b_mid" \
   && ! grep -q 't__mid__dup(' "$sp28b_mid"; then
    ok "split-c：C 限定名重导出落到真实 owner 符号 t__owner__dup"
else
    bad "split-c：C 限定名重导出" "rc=$rc $(head -1 "$W/sp28b/em.err")"
fi
if strict_cc "$W/sp28b/prog" -I"$W/sp28b/out" "$W/sp28b/out"/*.c \
   && "$W/sp28b/prog"; then
    ok "split-c：C 限定名重导出分片严格 cc 编译运行 rc0"
else
    bad "split-c：C 限定名重导出分片严格 cc" "rc=$? $(head -2 "$W/cc.err")"
fi

# 28c：D 聚合全局标量 0 初值 -> { 0 }；E catch 里 StrS = e.msg（char* -> slice）
#      补 <string.h> 且运行时带 c6_err_set_slice 声明/实现；F err(id, slice) 走
#      c6_err_set_slice；G 逗号 return 加括号；H catch 里 return e 传播错误槽。
mkdir -p "$W/sp28c/src/t" "$W/sp28c/out"
cat >"$W/sp28c/src/t/h1.c6" <<'EOF'
module t.h1;

typedef char[:] StrS;

struct Atomic { long v; };
struct Atomic g_atom = 0;

int comma_ret(int x)
{
    int z = x;
    defer z = 0;
    return z + 1, 3;
}

StrS msg_of(int rc)
{
    return rc ? (char[:]){ (char *)"bad", 3 } : (char[:]){ (char *)"ok", 2 };
}

int!error fail_slice(int rc)
{
    if (rc) return err(9, msg_of(rc));
    return 0;
}

int!error inner(int *len)
{
    fail_slice(1) catch e {
        StrS em = e.msg;
        *len = (int)em.len;
        return e;
    };
    return 0;
}
EOF
cat >"$W/sp28c/src/main.c6" <<'EOF'
module t.main;
import t.h1;

int main(void)
{
    int n = 0;
    int rc = 0;
    int id2 = 0;

    inner(&n) catch e2 { rc = (int)e2.id; };
    if (rc != 9 || n != 3) return 1;
    fail_slice(1) catch e3 { id2 = (int)e3.id; };
    if (id2 != 9) return 2;
    if (comma_ret(5) != 3) return 3;
    if (g_atom.v != 0) return 4;
    return 0;
}
EOF
"$C6C" --emit-c --split-c -I "$W/sp28c/src" -o "$W/sp28c/out/" \
    "$W/sp28c/src/main.c6" >"$W/sp28c/em.out" 2>"$W/sp28c/em.err"
rc=$?
sp28c_h1=$(ls "$W/sp28c/out/"*_t_h1.c 2>/dev/null | head -1)
if [ "$rc" = 0 ] && [ -n "$sp28c_h1" ] \
   && grep -q 'g_atom = { 0 };' "$sp28c_h1" \
   && grep -q 'c6_ret[0-9]* = (z + 1, 3);' "$sp28c_h1" \
   && grep -q 'c6_err_set_slice(9,' "$sp28c_h1" \
   && grep -q 'strlen(e.msg)' "$sp28c_h1" \
   && grep -q 'c6_err_set(e.id, e.msg);' "$sp28c_h1" \
   && grep -q 'void c6_err_set_slice' "$W/sp28c/out/c6rt.h" \
   && grep -q 'void c6_err_set_slice' "$W/sp28c/out/c6rt.c" \
   && grep -q '#include <string.h>' "$W/sp28c/out/main_split.h"; then
    ok "split-c：D/E/F/G/H 聚合 0 初值、slice 转换/传参、逗号 return、catch return e 正确"
else
    bad "split-c：D/E/F/G/H 回归夹具" "rc=$rc $(head -1 "$W/sp28c/em.err")"
fi
if strict_cc "$W/sp28c/prog" -I"$W/sp28c/out" "$W/sp28c/out"/*.c \
   && "$W/sp28c/prog"; then
    ok "split-c：D/E/F/G/H 分片严格 cc 编译运行 rc0"
else
    bad "split-c：D/E/F/G/H 分片严格 cc" "rc=$? $(head -2 "$W/cc.err")"
fi

# ---- 28d. --split-c 跨模块同名 static 变量：去重只在「落地成同一个 C 符号」内 ----
# 两个模块各有同名顶层 static 变量（一组 a 带初值/b 不带，一组 a 不带/b 带初值）。
# 旧逻辑按短名跨模块去重、只留一条定义，另一个模块分片里引用的带模块前缀符号
# 在链接期 undefined reference（airouter bill/bill_snap 的 bs_msg_buf、
# bill_store/bill_scan 的 bs_bad 就是被这样吞掉的）。这里钉：各自定义都在分片
# 里（带模块前缀），严格 cc 编译 + 链接 + 运行通过。
mkdir -p "$W/sp28d/src/t" "$W/sp28d/out"
cat >"$W/sp28d/src/t/a.c6" <<'EOF'
module t.a;

static int dup_init = 7;
static int dup_late;

int a_get(void) { return dup_init; }
void a_set_late(int v) { dup_late = v; }
int a_get_late(void) { return dup_late; }
EOF
cat >"$W/sp28d/src/t/b.c6" <<'EOF'
module t.b;

static int dup_init;
static int dup_late = 11;

int b_get(void) { return dup_init; }
void b_set_init(int v) { dup_init = v; }
int b_get_late(void) { return dup_late; }
EOF
cat >"$W/sp28d/src/main.c6" <<'EOF'
module t.main;
import t.a;
import t.b;

int main(void)
{
    if (a_get() != 7) return 1;
    if (b_get_late() != 11) return 2;
    b_set_init(5);
    a_set_late(9);
    if (b_get() != 5) return 3;
    if (a_get_late() != 9) return 4;
    return 0;
}
EOF
"$C6C" --emit-c --split-c -I "$W/sp28d/src" -o "$W/sp28d/out/" \
    "$W/sp28d/src/main.c6" >"$W/sp28d/em.out" 2>"$W/sp28d/em.err"
rc=$?
sp28d_a=$(ls "$W/sp28d/out/"*_t_a.c 2>/dev/null | head -1)
sp28d_b=$(ls "$W/sp28d/out/"*_t_b.c 2>/dev/null | head -1)
if [ "$rc" = 0 ] && [ -n "$sp28d_a" ] && [ -n "$sp28d_b" ] \
   && grep -q 'int32_t t__a__dup_init = 7;' "$sp28d_a" \
   && grep -q 'int32_t t__a__dup_late;' "$sp28d_a" \
   && grep -q 'int32_t t__b__dup_init;' "$sp28d_b" \
   && grep -q 'int32_t t__b__dup_late = 11;' "$sp28d_b"; then
    ok "split-c：跨模块同名 static 各发各的定义（带初值/不带初值两组）"
else
    bad "split-c：跨模块同名 static 定义" "rc=$rc $(head -1 "$W/sp28d/em.err")"
fi
if strict_cc "$W/sp28d/prog" -I"$W/sp28d/out" "$W/sp28d/out"/*.c \
   && "$W/sp28d/prog"; then
    ok "split-c：跨模块同名 static 分片严格 cc 编译链接运行 rc0"
else
    bad "split-c：跨模块同名 static 分片严格 cc" "rc=$? $(head -2 "$W/cc.err")"
fi

# ---- 29. 逐文件 / --split-c 放开 airouter 6 族源级构造（781ae5f）----
# 6 族（每族各一条 ok/bad 形状断言，两种发射模式都要落到同一形状）：
#   1) fstring expr type unknown：f-string 里插 catch 绑定字段 {e.id}/{e.msg}
#      （catch 变量绑运行时发明的 struct c6_err_info，旧发射器推不出类型）以及
#      切片 typedef 别名字段的 .data（`k.data.data`，旧发射器不解 typedef 别名）；
#   2) catch operand type unknown：catch 操作数是接口指针接收者的方法调用
#      （`sp->version(out) catch e`，旧发射器不剥指针、判不出接口且错发直调）；
#   3) AE_AWAIT unsupported operand：模块限定 await 且目标模块是**传递依赖**
#      （mid 只 import p29.link，link import timer；`await p29.timer.t_add(...)`），
#      旧发射器只按 AE_IDENT 短名查 async 表；
#   4) AE_ERR (use return err)：`return c ? err(5, "d-bad") : 7;` 表达式位置，
#      旧发射器直接报未支持；
#   5) AE_CATCH (unsupported position)：async 函数里声明式 catch
#      （`int n = t_fail(x) catch e {...};`，旧 async decl 路径不调 hoist）；
#   6) AE_AWAIT（裸，无带后缀）：await 落在 else-if 条件里（`x < 0 || !await f()`
#      的宏体形状；旧 em_if_core 递归 else-if 不过 prep，await 没进 awmap）。
# 口径：逐文件 `--emit-c`（多输入）与 `--emit-c --split-c` 两侧都 rc0、零未支持
# 构造、分片经 `cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror -pthread` 严格
# 编译链接、运行输出与期望逐字一致（两模式互相对平）。
mkdir -p "$W/p29/src/p29" "$W/p29/pf" "$W/p29/sp"
cat >"$W/p29/src/p29/timer.c6" <<'EOF'
module p29.timer;

async int t_add(int x, int ms)
{
    return x + ms;
}

async int t_iszero(int x)
{
    return x == 0 ? 1 : 0;
}

int!error t_fail(int n)
{
    if (n < 0)
        return err(11, "tneg");
    return n;
}
EOF
cat >"$W/p29/src/p29/link.c6" <<'EOF'
module p29.link;
import p29.timer;

int link_idle(int x)
{
    return x;
}
EOF
cat >"$W/p29/src/p29/istore.c6" <<'EOF'
module p29.istore;
import p29.timer;

interface StoreS {
    int version(int *out);
}

struct ImplS { int v; };

typedef char[:] StrS;

struct Kind {
    StrS data;
    int n;
};

static char fm_buf[64] = { 0 };

int version(ImplS *self, int *out)
{
    *out = self->v;
    return 0;
}

StoreS istore_make(ImplS *im)
{
    return *im;
}

int iface_probe(StoreS *sp, int *out)
{
    return sp->version(out) catch e {
        return -1;
    };
}

int fmt_in_catch(void)
{
    return p29.timer.t_fail(-1) catch e {
        const char *s = f"id={e.id} msg={e.msg}";
        int i = 0;

        while (i < 63 && s[i]) {
            fm_buf[i] = s[i];
            i++;
        }
        fm_buf[i] = 0;
        return 1;
    };
}

int fmt_kind(int n)
{
    char buf[6] = { 'h', 'e', 'l', 'l', 'o', 0 };
    Kind k = { { buf, 5 }, n };
    const char *s = f"d={k.data.data} n={k.n}";
    int i = 0;

    while (i < 63 && s[i]) {
        fm_buf[i] = s[i];
        i++;
    }
    fm_buf[i] = 0;
    return (int)k.data.len;
}

const char *fm_text(void)
{
    return fm_buf;
}
EOF
cat >"$W/p29/src/p29/mid.c6" <<'EOF'
module p29.mid;
import p29.link;
import p29.istore;

async int m_call(int x)
{
    int y = await p29.timer.t_add(x, 5);

    return y * 2;
}

async int m_cond(int x)
{
    int r = 0;

    if (x < 0) {
        r = 1;
    } else if (x < 0 || !await p29.timer.t_iszero(x)) {
        r = 2;
    } else {
        r = 3;
    }
    return r;
}

async int m_catch(int x)
{
    int n = p29.timer.t_fail(x) catch e {
        return 100 + (int)e.id;
    };

    return n + 1;
}

int!error pick(int c)
{
    return c ? err(5, "d-bad") : 7;
}
EOF
cat >"$W/p29/main.c6" <<'EOF'
#include <stdio.h>
#include <string.h>
import p29.mid;
import p29.istore;

static int last_id = 0;

static int pick_catch(int c)
{
    last_id = 0;
    return p29.mid.pick(c) catch e {
        last_id = (int)e.id;
        return 0;
    };
}

int main(void)
{
    struct m_call_task *t1 = p29.mid.m_call(20);
    struct m_cond_task *t2 = p29.mid.m_cond(0);
    struct m_cond_task *t3 = p29.mid.m_cond(5);
    struct m_catch_task *t4 = p29.mid.m_catch(-1);
    struct m_catch_task *t5 = p29.mid.m_catch(3);
    int v1 = 0, v2 = 0, v3 = 0, v4 = 0, v5 = 0;
    int pr = 0;
    int out = 0;
    int irc = 0;
    char f1[64] = { 0 };
    char f2[64] = { 0 };
    int fl = 0;
    ImplS im = { 9 };
    StoreS iface = p29.istore.istore_make(&im);
    StoreS *sp = &iface;

    __c6_co_wait(t1);
    v1 = t1->val;
    __c6_co_destroy(t1);
    __c6_co_wait(t2);
    v2 = t2->val;
    __c6_co_destroy(t2);
    __c6_co_wait(t3);
    v3 = t3->val;
    __c6_co_destroy(t3);
    __c6_co_wait(t4);
    v4 = t4->val;
    __c6_co_destroy(t4);
    __c6_co_wait(t5);
    v5 = t5->val;
    __c6_co_destroy(t5);
    pr = pick_catch(1);
    irc = p29.istore.iface_probe(sp, &out);
    p29.istore.fmt_in_catch();
    snprintf(f1, sizeof(f1), "%s", p29.istore.fm_text());
    fl = p29.istore.fmt_kind(2);
    snprintf(f2, sizeof(f2), "%s", p29.istore.fm_text());
    printf("v=%d,%d,%d,%d,%d pick=%d id=%d ist=%d,%d f1=%s f2=%s len=%d\n",
           v1, v2, v3, v4, v5, pr, last_id, irc, out, f1, f2, fl);
    return 0;
}
EOF
"$C6C" -I "$W/p29/src" --emit-c -o "$W/p29/pf/" \
    "$W/p29/src/p29/timer.c6" "$W/p29/src/p29/link.c6" \
    "$W/p29/src/p29/istore.c6" "$W/p29/src/p29/mid.c6" \
    "$W/p29/main.c6" >"$W/p29/pf.out" 2>"$W/p29/pf.err"
pf_rc=$?
"$C6C" -I "$W/p29/src" --emit-c --split-c -o "$W/p29/sp/" \
    "$W/p29/main.c6" >"$W/p29/sp.out" 2>"$W/p29/sp.err"
sp_rc=$?
p29_want="v=50,3,2,111,4 pick=0 id=5 ist=0,9 f1=id=11 msg=tneg f2=d=hello n=2 len=5"
p29_pf_mid="$W/p29/pf/mid.c"
p29_pf_ist="$W/p29/pf/istore.c"
p29_sp_mid=$(ls "$W/p29/sp/"*_p29_mid.c 2>/dev/null | head -1)
p29_sp_ist=$(ls "$W/p29/sp/"*_p29_istore.c 2>/dev/null | head -1)
p29_sp_timer=$(ls "$W/p29/sp/"*_p29_timer.c 2>/dev/null | head -1)
if [ "$pf_rc" = 0 ] && [ ! -s "$W/p29/pf.err" ] \
   && [ -s "$W/p29/pf/main.c" ] && [ -s "$p29_pf_mid" ] \
   && [ -s "$p29_pf_ist" ] && [ -s "$W/p29/pf/timer.c" ] \
   && ! grep -q '未支持构造' "$W/p29/pf.out" "$W/p29/pf.err"; then
    ok "p29：逐文件 --emit-c 6 族夹具 rc0、零未支持构造、产物齐"
else
    bad "p29：逐文件 --emit-c 6 族夹具" "rc=$pf_rc $(head -1 "$W/p29/pf.err")"
fi
if [ "$sp_rc" = 0 ] && [ ! -s "$W/p29/sp.err" ] \
   && [ -s "$W/p29/sp/main_split.h" ] && [ -n "$p29_sp_mid" ] \
   && [ -s "$p29_sp_mid" ] && [ -n "$p29_sp_ist" ] \
   && [ -s "$p29_sp_ist" ] && [ -n "$p29_sp_timer" ] \
   && [ -s "$p29_sp_timer" ] \
   && ! grep -q '未支持构造' "$W/p29/sp.out" "$W/p29/sp.err"; then
    ok "p29：--split-c 6 族夹具 rc0、零未支持构造、分片与共享头齐"
else
    bad "p29：--split-c 6 族夹具" "rc=$sp_rc $(head -1 "$W/p29/sp.err")"
fi
if grep -q 'c6_fmt_int((long long)(e.id)' "$p29_pf_ist" \
   && grep -q 'c6_fmt_str((const char \*)(e.msg)' "$p29_pf_ist" \
   && grep -q 'c6_fmt_str((const char \*)(k.data.data)' "$p29_pf_ist" \
   && grep -q 'c6_fmt_int((long long)(e.id)' "$p29_sp_ist" \
   && grep -q 'c6_fmt_str((const char \*)(e.msg)' "$p29_sp_ist" \
   && grep -q 'c6_fmt_str((const char \*)(k.data.data)' "$p29_sp_ist"; then
    ok "p29 族1/6：f-string 插 catch e 字段与切片 typedef .data 都发成 c6_fmt_*"
else
    bad "p29 族1/6：f-string 表达式类型" "形状不符（$(basename "$p29_pf_ist")/$(basename "$p29_sp_ist")）"
fi
if grep -q '((sp)->vt->version)((sp)->obj, out)' "$p29_pf_ist" \
   && grep -q '((sp)->vt->version)((sp)->obj, out)' "$p29_sp_ist"; then
    ok "p29 族2/6：接口指针接收者的方法调用发成 vt 分派（catch 操作数有类型）"
else
    bad "p29 族2/6：接口指针 catch 操作数" "未发成 vt 分派"
fi
if grep -q '(void \*)(p29__timer__t_add(' "$p29_pf_mid" \
   && grep -q '(void \*)(p29__timer__t_add(' "$p29_sp_mid"; then
    ok "p29 族3/6：模块限定 await（传递依赖）发成 async 包装器调用"
else
    bad "p29 族3/6：AE_AWAIT unsupported operand" "未找到 p29__timer__t_add 调用"
fi
if grep -q 'return c ? (c6_err_set(5, "d-bad"), -1) : 7;' "$p29_pf_mid" \
   && grep -q 'return c ? (c6_err_set(5, "d-bad"), -1) : 7;' "$p29_sp_mid"; then
    ok "p29 族4/6：三元 err(id,msg) 发成 (c6_err_set(..), -1) 逗号表达式"
else
    bad "p29 族4/6：AE_ERR (use return err)" "三元 err 形状不符"
fi
if grep -qE 'int32_t c6_try[0-9]+ = p29__timer__t_fail\(' "$p29_pf_mid" \
   && grep -q '100 + (int32_t)e.id' "$p29_pf_mid" \
   && grep -qE 'int32_t c6_try[0-9]+ = p29__timer__t_fail\(' "$p29_sp_mid" \
   && grep -q '100 + (int32_t)e.id' "$p29_sp_mid"; then
    ok "p29 族5/6：async 函数声明式 catch 提升成 try 临时量"
else
    bad "p29 族5/6：AE_CATCH (unsupported position)" "声明式 catch 未提升"
fi
if grep -q '(void \*)(p29__timer__t_iszero(' "$p29_pf_mid" \
   && grep -q 'c6_co_await2(' "$p29_pf_mid" \
   && grep -q '(void \*)(p29__timer__t_iszero(' "$p29_sp_mid" \
   && grep -q 'c6_co_await2(' "$p29_sp_mid"; then
    ok "p29 族6/6：else-if 条件里的 await 也进 awmap（发成 c6_co_await2）"
else
    bad "p29 族6/6：AE_AWAIT（else-if 条件）" "else-if await 未登记"
fi
if strict_cc "$W/p29/pf_prog" -pthread -I"$W/p29/pf" "$W/p29/pf"/*.c \
   && [ "$("$W/p29/pf_prog" 2>/dev/null)" = "$p29_want" ]; then
    ok "p29：逐文件 6 族夹具严格 cc 编译链接运行输出对平"
else
    bad "p29：逐文件严格编译/运行" \
        "rc=$? $(head -2 "$W/cc.err") out=$("$W/p29/pf_prog" 2>/dev/null)"
fi
if strict_cc "$W/p29/sp_prog" -pthread -I"$W/p29/sp/" "$W/p29/sp"/*.c \
   && [ "$("$W/p29/sp_prog" 2>/dev/null)" = "$p29_want" ]; then
    ok "p29：split 6 族夹具严格 cc 编译链接运行输出对平"
else
    bad "p29：split 严格编译/运行" \
        "rc=$? $(head -2 "$W/cc.err") out=$("$W/p29/sp_prog" 2>/dev/null)"
fi

echo "c99-cli: $pass 通过 / $fail 失败"
[ "$fail" -eq 0 ] || exit 1
exit 0
