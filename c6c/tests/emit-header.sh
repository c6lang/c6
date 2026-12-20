#!/bin/sh
# `-emit-header FILE`（c6c 侧）：模块导出写成普通 C 头。
#
# 口径：
#   * 只导出**主模块文件**里的非 static 文件作用域声明；`#include` 进来的
#     头、import 进来的模块都不算；
#   * 头按实际 `.o` 符号名写：模块文件（含默认 -c）的函数/全局/方法是带模块
#     前缀的名字（`header_mod__add` / `linkmod__P_sum`），类型 tag/typedef 仍
#     是短名；切片/元组生成 `<module>__slice_N` / `<module>__tuple_N` typedef；
#   * 匿名聚合没有 typedef、`T!error`、native 后端的按值聚合 ABI、以及
#     packed/aligned 布局都明确报错，不写一个能编过但 ABI 错的头；
#   * 头必须能过 `cc -std=c99 -Wall -Wextra -Werror`，且 C 侧能按原型调用。
#
# 运行（在 c6c/ 目录下）：
#   C6C=./build/c6c ./tests/emit-header.sh
set -u

C6C=${C6C:-./build/c6c}
CC=${CC:-cc}
# 互斥断言里的旗子名从唯一取值处来（C6_EMIT_BACKEND 切换时与 main.c6 一起跟上）。
HERE=$(cd "$(dirname "$0")" && pwd)
[ -f "$HERE/emit-backend.inc" ] || { echo "c6c: 缺少后端取值表 $HERE/emit-backend.inc" >&2; exit 1; }
. "$HERE/emit-backend.inc"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TMPDIR="$WORK/tmp"
export TMPDIR
mkdir -p "$TMPDIR"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

hdr_ok() {
    "$CC" -std=c99 -Wall -Wextra -Werror -fsyntax-only -xc \
        -include "$1" /dev/null >/dev/null 2>"$WORK/cc.err"
}

# 1) 基本导出 + C 编译器语法检查
rm -f "$WORK/hdr.h" "$WORK/hdr.o"
"$C6C" -c -emit-header="$WORK/hdr.h" -o "$WORK/hdr.o" \
    ./tests/header_mod.c6 >"$WORK/o.log" 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 0 ] && [ -s "$WORK/hdr.h" ] && [ -s "$WORK/hdr.o" ] \
    && grep -q 'struct Point {' "$WORK/hdr.h" \
    && grep -q 'typedef struct Point Point;' "$WORK/hdr.h" \
    && grep -q 'int header_mod__add(int, int);' "$WORK/hdr.h" \
    && grep -q 'struct Point \*header_mod__make(void);' "$WORK/hdr.h" \
    && grep -q 'extern int header_mod__g;' "$WORK/hdr.h" \
    && grep -q '#ifndef C6_HEADER_MOD_H' "$WORK/hdr.h"; then
    ok "基本导出（struct/typedef/全局量/函数原型/枚举别名）"
else
    bad "基本导出" "退出码 $rc：$(cat "$WORK/o.err")"
fi
if hdr_ok "$WORK/hdr.h"; then
    ok "头文件过 cc -std=c99 -Wall -Wextra -Werror"
else
    bad "头文件过 C 编译器" "$(cat "$WORK/cc.err")"
fi

# 2) C 消费侧能按原型编译
cat > "$WORK/use.c" <<'EOF'
#include "hdr.h"

int main(void)
{
    struct Point p = {1, 2};
    return header_mod__add(p.x, p.y) - 3;
}
EOF
if "$CC" -std=c99 -Wall -Wextra -Werror -I"$WORK" -c \
        -o "$WORK/use.o" "$WORK/use.c" >"$WORK/cc.err" 2>&1; then
    ok "C 消费侧按头里的原型编译"
else
    bad "C 消费侧编译" "$(cat "$WORK/cc.err")"
fi

# 3) 空格形式 `-emit-header FILE`
rm -f "$WORK/space.h"
"$C6C" -c -emit-header "$WORK/space.h" -o "$WORK/space.o" \
    ./tests/header_mod.c6 >/dev/null 2>"$WORK/o.err"
if [ "$?" = 0 ] && [ -s "$WORK/space.h" ] \
    && cmp -s "$WORK/hdr.h" "$WORK/space.h"; then
    ok "空格形式 -emit-header FILE（与 = 形式逐字节一致）"
else
    bad "空格形式 -emit-header" "$(cat "$WORK/o.err")"
fi

# 4) 切片/元组 typedef 与结构体成员（按值只允许在成员/typedef 里）
cat > "$WORK/extra.c6" <<'EOF'
module extra_mod;

typedef int[:] Ints;
typedef (int, long) Pair;

struct Holder { Ints xs; Pair pr; };

extern struct Holder holder;
int touch(struct Holder *h);
EOF
"$C6C" -c -emit-header="$WORK/extra.h" -o "$WORK/extra.o" \
    "$WORK/extra.c6" >/dev/null 2>"$WORK/o.err"
if [ "$?" = 0 ] && grep -q 'extra_mod__slice_0' "$WORK/extra.h" \
    && grep -q 'extra_mod__tuple_0' "$WORK/extra.h" && hdr_ok "$WORK/extra.h"; then
    ok "切片/元组生成 typedef，成员内联展开"
else
    bad "切片/元组导出" "$(cat "$WORK/o.err")"
fi

# 5) 负例：没有 module
cat > "$WORK/nomod.c6" <<'EOF'
int f(void) { return 1; }
EOF
rm -f "$WORK/nomod.h" "$WORK/nomod.o"
"$C6C" -c -emit-header="$WORK/nomod.h" -o "$WORK/nomod.o" \
    "$WORK/nomod.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q "requires a 'module NAME;' declaration" "$WORK/o.err" \
    && [ ! -e "$WORK/nomod.h" ] && [ ! -e "$WORK/nomod.o" ]; then
    ok "没有 module：诊断且不写产物"
else
    bad "没有 module 的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 6) 负例：导出了匿名 struct 又没有 typedef
cat > "$WORK/anon.c6" <<'EOF'
module anon_mod;
struct { int x; } g = {1};
EOF
rm -f "$WORK/anon.h"
"$C6C" -c -emit-header="$WORK/anon.h" -o "$WORK/anon.o" \
    "$WORK/anon.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'anonymous struct type' "$WORK/o.err" \
    && [ ! -e "$WORK/anon.h" ]; then
    ok "匿名 struct 无 typedef：诊断且不写头"
else
    bad "匿名 struct 的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 7) 负例：packed 布局不可复现
cat > "$WORK/pack.c6" <<'EOF'
module pack_mod;
#pragma pack(1)
struct Pk { char c; int x; };
#pragma pack()
int sz(void);
EOF
rm -f "$WORK/pack.h"
"$C6C" -c -emit-header="$WORK/pack.h" -o "$WORK/pack.o" \
    "$WORK/pack.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'packed/aligned layout' "$WORK/o.err" \
    && [ ! -e "$WORK/pack.h" ]; then
    ok "packed 布局：诊断且不写头"
else
    bad "packed 布局的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 8) 负例：T!error 没法用 C 表达
cat > "$WORK/fall.c6" <<'EOF'
module fall_mod;
int!error load(void) { return err(1, "x"); }
EOF
rm -f "$WORK/fall.h"
"$C6C" -c -emit-header="$WORK/fall.h" -o "$WORK/fall.o" \
    "$WORK/fall.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q "'T!error' has no C spelling" "$WORK/o.err" \
    && [ ! -e "$WORK/fall.h" ]; then
    ok "T!error：诊断且不写头"
else
    bad "T!error 的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 9) 负例：按值聚合 ABI（native 后端不是 SysV）
cat > "$WORK/agg.c6" <<'EOF'
module agg_mod;
struct P { int a; int b; };
struct P mk(void);
EOF
rm -f "$WORK/agg.h"
"$C6C" -c -emit-header="$WORK/agg.h" -o "$WORK/agg.o" \
    "$WORK/agg.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'by-value aggregate ABI is not C-compatible' "$WORK/o.err" \
    && [ ! -e "$WORK/agg.h" ]; then
    ok "按值聚合 ABI：诊断且不写头"
else
    bad "按值聚合 ABI 的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 10) 负例：-emit-header 必须配 -c
"$C6C" -emit-header="$WORK/noc.h" ./tests/header_mod.c6 \
    >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 2 ] && grep -q -- "-emit-header 只能和 -c 一起用" "$WORK/o.err"; then
    ok "必须配 -c"
else
    bad "必须配 -c 的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 11) 纯 C 头里的声明不跟着导出
cat > "$WORK/dep.h" <<'EOF'
int dep_fn(void);
struct Dep { int z; };
EOF
cat > "$WORK/main_mod.c6" <<'EOF'
module main_mod;
#include "dep.h"
int own_fn(void);
EOF
"$C6C" -c -emit-header="$WORK/main.h" -o "$WORK/main.o" \
    "$WORK/main_mod.c6" >/dev/null 2>"$WORK/o.err"
if [ "$?" = 0 ] && grep -q 'main_mod__own_fn' "$WORK/main.h" \
    && ! grep -q 'dep_fn' "$WORK/main.h"; then
    ok "#include 进来的声明不导出"
else
    bad "#include 过滤" "$(cat "$WORK/o.err")"
fi

# 12) 负例：__thread 导出（c6c 的 TLS 影像不是 ELF TLS）
cat > "$WORK/tls.c6" <<'EOF'
module tls_mod;
__thread int tv = 0;
int get(void);
EOF
rm -f "$WORK/tls.h"
"$C6C" -c -emit-header="$WORK/tls.h" -o "$WORK/tls.o" \
    "$WORK/tls.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'thread-local variable' "$WORK/o.err" \
    && [ ! -e "$WORK/tls.h" ]; then
    ok "__thread：诊断且不写头"
else
    bad "__thread 的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 13) 负例：-emit-header 和 -o 同一个路径（不能先写头再被 .o 覆盖）
rm -f "$WORK/same.out"
"$C6C" -c -emit-header="$WORK/same.out" -o "$WORK/same.out" \
    ./tests/header_mod.c6 >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q '同一个文件' "$WORK/o.err" \
    && [ ! -e "$WORK/same.out" ]; then
    ok "头/目标文件同路径：诊断且不写"
else
    bad "头/目标文件同路径的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 13b) 负例：浮点形参/返回值（native 后端用整数寄存器传，不是 SysV）
cat > "$WORK/bf.c6" <<'EOF'
module bf_mod;
double addd(double a, double b) { return a + b; }
bf16 mk(void) { return 1.5; }
EOF
rm -f "$WORK/bf.h"
"$C6C" -c -emit-header="$WORK/bf.h" -o "$WORK/bf.o" \
    "$WORK/bf.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'floating-point parameters and returns' "$WORK/o.err" \
    && [ ! -e "$WORK/bf.h" ]; then
    ok "浮点形参/返回值：诊断且不写头"
else
    bad "浮点形参/返回值的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 13c) 负例：结构体里的浮点回调（C 直接调用会走错寄存器）
cat > "$WORK/cbfp.c6" <<'EOF'
module cbfp_mod;
struct Ops { double (*fn)(double); };
extern struct Ops ops;
EOF
rm -f "$WORK/cbfp.h"
"$C6C" -c -emit-header="$WORK/cbfp.h" -o "$WORK/cbfp.o" \
    "$WORK/cbfp.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 1 ] && grep -q 'function-pointer member' "$WORK/o.err" \
    && [ ! -e "$WORK/cbfp.h" ]; then
    ok "浮点回调成员：诊断且不写头"
else
    bad "浮点回调成员的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 14) 负例：多文件
"$C6C" -c -emit-header="$WORK/multi.h" -o "$WORK/multi.o" \
    ./tests/header_mod.c6 tests/module_single.c6 \
    >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 2 ] && grep -q '一次只能配一个源文件' "$WORK/o.err" \
    && [ ! -e "$WORK/multi.h" ]; then
    ok "多文件：诊断且不写头"
else
    bad "多文件的负例" "退出码 $rc：$(cat "$WORK/o.err")"
fi

# 15) 负例：文本后端混用（符号规则不同）。切默认后 --emit-c 仍由 c6c 的
#     mode 机拒绝；这里消费的是进程内 AST 模式，不再是独立程序的转交参数。
for be in "$EMIT_FLAG_NAME" --emit-llvm --emit-ctu; do
    "$C6C" -c "$be" -emit-header="$WORK/be.h" -o "$WORK/be.out" \
        ./tests/header_mod.c6 >/dev/null 2>"$WORK/o.err"
    rc=$?
    if [ "$rc" = 2 ] && grep -Eq '只支持 native 目标文件|只能和 -c 一起用' \
        "$WORK/o.err"; then
        ok "$be 混用 -emit-header：诊断"
    else
        bad "$be 混用的负例" "退出码 $rc：$(cat "$WORK/o.err")"
    fi
done

# 16) 真链接：C 侧按头调用 c6c 目标文件里的整数/指针 API
cat > "$WORK/linkmod.c6" <<'EOF'
module linkmod;

struct P { int x; int y; };
int g = 7;

int add(int a, int b) { return a + b; }
int sum(struct P *p) { return p->x + p->y; }
void swap(struct P *p) { int t = p->x; p->x = p->y; p->y = t; }
void bump(void) { g = g + 1; }
EOF
cat > "$WORK/linkuse.c" <<'EOF'
#include "linkmod.h"
int main(void)
{
    struct P p = {3, 4};
    if (linkmod__add(2, 3) != 5 || linkmod__P_sum(&p) != 7 || linkmod__g != 7) return 1;
    linkmod__P_swap(&p);
    linkmod__bump();
    return (p.x == 4 && p.y == 3 && linkmod__g == 8) ? 0 : 2;
}
EOF
"$C6C" -c -emit-header="$WORK/linkmod.h" -o "$WORK/linkmod.o" \
    "$WORK/linkmod.c6" >/dev/null 2>"$WORK/o.err"
rc=$?
if [ "$rc" = 0 ] \
    && grep -q '^int linkmod__add(int, int);' "$WORK/linkmod.h" \
    && grep -q '^int linkmod__P_sum(struct P \*);' "$WORK/linkmod.h" \
    && "$CC" -std=c99 -Wall -Wextra -Werror -I"$WORK" \
        -o "$WORK/linkuse" "$WORK/linkuse.c" "$WORK/linkmod.o" \
        >"$WORK/cc.err" 2>&1 \
    && "$WORK/linkuse"; then
    ok "C 侧链接并运行 c6c 目标文件（整数/全局量/结构体指针）"
else
    bad "C 侧链接运行" "退出码 $rc：$(cat "$WORK/cc.err" 2>/dev/null)"
fi

# 17) 不带头文件开关的 -c 回归：产物照旧
"$C6C" -c -o "$WORK/plain.o" ./tests/header_mod.c6 >/dev/null 2>"$WORK/o.err"
if [ "$?" = 0 ] && [ -s "$WORK/plain.o" ]; then
    ok "-c 不带 -emit-header（对照）"
else
    bad "-c 对照" "$(cat "$WORK/o.err")"
fi

echo "c6c -emit-header 回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]
