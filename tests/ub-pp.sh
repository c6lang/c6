#!/bin/sh
# stdub 的预处理接入回归（docs/ubcheck.md §9 第 5 条已从「不展开宏」划掉）：
# 宏 / #include / 条件编译 / 角色宏生成的代码也要能被 UB 检查到，
# 而且报告的位置必须是**原始**文件与行列。
#
# 口径：
#   * 对象宏 `#define N 4` 的越界在原始行报 UB-OOB；
#   * 函数宏 `#define IDX(i) ((i)+1)` 生成的越界报出来并映射到调用点；
#   * `#if 0` 死代码不报（预处理阶段就没了）；
#   * 本地 `#include "x.h"` 被内联分析，findings 归因到头文件原始行列；
#   * `#pragma once` / include guard 重复包含不重复报；
#   * `expr` 角色宏生成的越界能报，并附「经宏」行；
#   * `-I DIR` 参与本地 include 搜索（不给 -I 时算预处理错误，不静默放过）；
#   * 系统头 `<...>` 保持 opaque：不炸、不误报；
#   * `/// c6ub-ignore` 在展开过的文件上仍然生效（按原始行判定）；
#   * 主行格式 `path:line:col: 一定|可能 [UB-XXX] 标题` 不变。
set -u

SELF=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF/.." && pwd)

# stdub 的定位：STDUB 覆盖 → $C6C 同目录 → 仓库/当前目录的 c6c/build/stdub
STDUB=${STDUB:-}
if [ -z "$STDUB" ] && [ -n "${C6C:-}" ]; then
    STDUB="$(dirname "$C6C")/stdub"
fi
for cand in "$STDUB" "$ROOT/c6c/build/stdub" ./c6c/build/stdub ../c6c/build/stdub \
            build/stdub ./stdub; do
    if [ -n "$cand" ] && [ -x "$cand" ]; then
        STDUB=$(cd "$(dirname "$cand")" && pwd)/$(basename "$cand")
        break
    fi
done
if [ -z "$STDUB" ] || [ ! -x "$STDUB" ]; then
    echo "需要 stdub（先构建 stdub target：cmake --build build --target stdub）" >&2
    exit 1
fi

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
OUT="$W/out"
cd "$W" || exit 1

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

run() { "$STDUB" "$@" >"$OUT" 2>&1; }

# ---- 1. 对象宏：#define N 4 的越界要落在原始行 ----
cat >o1.c6 <<'EOF'
#define N 4
int f(void) { int a[4] = { 0 }; return a[N]; }
EOF
run o1.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '^o1\.c6:2:[0-9][0-9]*: 一定 \[UB-OOB\]' "$OUT"; then
    ok "对象宏 #define N 4：越界在原始第 2 行报 UB-OOB"
else
    bad "对象宏 #define N 4：越界在原始第 2 行报 UB-OOB" "rc=$rc"
fi
# 显示的源码行必须是原文（带 N），不是展开后的 a[4]
if grep -q 'return a\[N\];' "$OUT" && ! grep -q 'return a\[(4)\];' "$OUT"; then
    ok "对象宏：源码行打的是原文 a[N]，不是展开文本"
else
    bad "对象宏：源码行打的是原文 a[N]，不是展开文本"
fi

# ---- 2. 函数宏生成的越界：映射回调用点 ----
cat >o2.c6 <<'EOF'
#define IDX(i) ((i)+1)
int f(void) {
    int a[4] = { 0 };
    return a[IDX(3)];
}
EOF
run o2.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '^o2\.c6:4:[0-9][0-9]*: 一定 \[UB-OOB\]' "$OUT" &&
    grep -q 'return a\[IDX(3)\];' "$OUT"; then
    ok "函数宏 #define IDX(i) ((i)+1)：生成的越界映射到调用点 o2.c6:4"
else
    bad "函数宏 #define IDX(i) ((i)+1)：生成的越界映射到调用点 o2.c6:4" "rc=$rc"
fi

# ---- 3. #if 0 死代码不报 ----
cat >o3.c6 <<'EOF'
#if 0
int dead(void) { int a[4] = { 0 }; return a[9]; }
#endif
int live(int a, int b) { return a + b; }
EOF
run -W o3.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" && grep -q '0 条发现' "$OUT"; then
    ok "#if 0 死代码里的越界不报（预处理阶段就删掉了）"
else
    bad "#if 0 死代码里的越界不报（预处理阶段就删掉了）" "rc=$rc"
fi

# ---- 3b. #if/#else 只保留命中的分支 ----
cat >o3b.c6 <<'EOF'
#define MODE 1
int f(void) {
    int a[4] = { 0 };
#if MODE == 2
    return a[77];
#else
    return a[1];
#endif
}
EOF
run -W o3b.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT"; then
    ok "#if/#else：未命中分支里的越界不参与分析"
else
    bad "#if/#else：未命中分支里的越界不参与分析" "rc=$rc"
fi

# ---- 4. 本地 #include "x.h" 内联分析，归因到头的原始行列 ----
cat >hdr.h <<'EOF'
#define HN 5
int in_hdr(void) { int a[2] = { 0 }; return a[HN]; }
EOF
cat >o4.c6 <<'EOF'
#include "hdr.h"
int f(int a, int b) { return a + b; }
EOF
run o4.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '^hdr\.h:2:[0-9][0-9]*: 一定 \[UB-OOB\]' "$OUT" &&
    grep -q 'return a\[HN\];' "$OUT"; then
    ok "本地 #include \"hdr.h\"：头文件里的宏越界被内联分析并归因到 hdr.h:2"
else
    bad "本地 #include \"hdr.h\"：头文件里的宏越界被内联分析并归因到 hdr.h:2" "rc=$rc"
fi

# ---- 4b. 同目录 include + #pragma once 不重复报 ----
mkdir -p sub
cat >sub/once.h <<'EOF'
#pragma once
#define ON 9
int in_once(void) { int a[3] = { 0 }; return a[ON]; }
EOF
cat >o4b.c6 <<'EOF'
#include "sub/once.h"
#include "sub/once.h"
int f(int a, int b) { return a + b; }
EOF
run o4b.c6
rc=$?
n=$(grep -c '\[UB-OOB\]' "$OUT")
if [ "$rc" = 1 ] && [ "$n" = 1 ] && grep -q 'sub/once.h:3:' "$OUT"; then
    ok "#pragma once：重复包含只分析一次（$n 条 UB-OOB）"
else
    bad "#pragma once：重复包含只分析一次" "rc=$rc，命中 $n 条"
fi

# ---- 4c. include guard（#ifndef/#define/#endif）同样不重复报 ----
cat >guard.h <<'EOF'
#ifndef GUARD_H
#define GUARD_H
#define GN 8
int in_guard(void) { int a[2] = { 0 }; return a[GN]; }
#endif
EOF
cat >o4c.c6 <<'EOF'
#include "guard.h"
#include "guard.h"
int f(int a, int b) { return a + b; }
EOF
run o4c.c6
n=$(grep -c '\[UB-OOB\]' "$OUT")
if [ "$n" = 1 ] && grep -q 'guard.h:4:' "$OUT"; then
    ok "include guard：重复包含只分析一次（$n 条 UB-OOB）"
else
    bad "include guard：重复包含只分析一次" "命中 $n 条"
fi

# ---- 5. expr 角色宏生成的越界 ----
cat >o5.c6 <<'EOF'
expr OOB(expr a, expr i) { a[i]; }
int f(void) { int a[4] = { 0 }; return OOB(a, 7); }
EOF
run o5.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '^o5\.c6:2:[0-9][0-9]*: 一定 \[UB-OOB\]' "$OUT" &&
    grep -q '经宏 | OOB' "$OUT"; then
    ok "expr 角色宏：生成的越界报出并标注「经宏 OOB」"
else
    bad "expr 角色宏：生成的越界报出并标注「经宏 OOB」" "rc=$rc"
fi

# ---- 6. -I 搜索：不给 -I 时算预处理错误，给了就能分析 ----
mkdir -p inc
cat >inc/syslike.h <<'EOF'
#define INCD 3
int in_incdir(void) { int a[2] = { 0 }; return a[INCD]; }
EOF
cat >o6.c6 <<'EOF'
#include "syslike.h"
int f(int a, int b) { return a + b; }
EOF
run o6.c6
rc_noinc=$?
if grep -q '预处理有 .* 处错误' "$OUT"; then
    ok "-I 缺失时：本地 include 找不到算预处理错误（不静默通过）"
else
    bad "-I 缺失时：本地 include 找不到算预处理错误（不静默通过）" "rc=$rc_noinc"
fi
run -W o6.c6
rc=$?
if [ "$rc" = 2 ] && grep -q -- '--strict 下不接受预处理错误' "$OUT"; then
    ok "-W：预处理错误不算通过（rc=2）"
else
    bad "-W：预处理错误不算通过（rc=2）" "rc=$rc"
fi
run -I inc o6.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '^inc/syslike\.h:2:[0-9][0-9]*: 一定 \[UB-OOB\]' "$OUT"; then
    ok "-I inc：头文件被搜到并分析，越界归因到 inc/syslike.h:2"
else
    bad "-I inc：头文件被搜到并分析，越界归因到 inc/syslike.h:2" "rc=$rc"
fi
# -I<dir> 紧挨着写的形式也要认
run "-Iinc" o6.c6
rc=$?
if [ "$rc" = 1 ] && grep -q 'inc/syslike.h:2:' "$OUT"; then
    ok "-I<dir> 紧凑写法同样生效"
else
    bad "-I<dir> 紧凑写法同样生效" "rc=$rc"
fi
# 多个 -I 可重复给
mkdir -p inc2
cat >inc2/two.h <<'EOF'
#define T2 6
int in_two(void) { int a[2] = { 0 }; return a[T2]; }
EOF
cat >o6b.c6 <<'EOF'
#include "syslike.h"
#include "two.h"
int f(int a, int b) { return a + b; }
EOF
run -I inc -I inc2 o6b.c6
rc=$?
if [ "$rc" = 1 ] && grep -q 'inc/syslike.h:2:' "$OUT" &&
    grep -q 'inc2/two.h:2:' "$OUT"; then
    ok "-I 可以给多个：两个目录里的头都被分析"
else
    bad "-I 可以给多个：两个目录里的头都被分析" "rc=$rc"
fi

# ---- 7. 系统头 <...> 保持 opaque：不炸、不误报 ----
cat >o7.c6 <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int safe(int a, int b) { return a + b; }
EOF
run -W o7.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" &&
    ! grep -q '预处理有' "$OUT" && grep -q '0 条发现' "$OUT"; then
    ok "系统头 <...> opaque：不炸、不误报、不算预处理错误"
else
    bad "系统头 <...> opaque：不炸、不误报、不算预处理错误" "rc=$rc"
fi
# opaque 之后本行的宏越界仍要报出来
cat >o7b.c6 <<'EOF'
#include <string.h>
#define OFF 9
int f(char *b) { memcpy(b, b, 4); return 0; }
int g(void) { int a[4] = { 0 }; return a[OFF]; }
EOF
run o7b.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '\[UB-OVERLAP\]' "$OUT" &&
    grep -q '^o7b\.c6:4:' "$OUT" && ! grep -q '预处理有' "$OUT"; then
    ok "系统头 opaque + 本地宏：越界照报（o7b.c6:4），重叠照报，无预处理错误"
else
    bad "系统头 opaque + 本地宏：越界照报（o7b.c6:4），重叠照报，无预处理错误" "rc=$rc"
fi

# ---- 8. /// c6ub-ignore 在展开过的文件上仍然生效（按原始行判定） ----
cat >o8.c6 <<'EOF'
#define N8 4
int f(void) {
    int a[4] = { 0 };
    return a[N8];   /// c6ub-ignore UB-OOB
}
EOF
run o8.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" && grep -q '压掉 1 条' "$OUT"; then
    ok "/// c6ub-ignore UB-OOB：展开过的文件里也能压掉宏生成的越界"
else
    bad "/// c6ub-ignore UB-OOB：展开过的文件里也能压掉宏生成的越界" "rc=$rc"
fi
cat >o8b.c6 <<'EOF'
#define N8 4
int f(void) { int a[4] = { 0 }; return a[N8]; }
EOF
run -q o8b.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '\[UB-OOB\]' "$OUT"; then
    ok "-q：宏生成的「一定」级越界照常上报"
else
    bad "-q：宏生成的「一定」级越界照常上报" "rc=$rc"
fi

# ---- 9. 目录递归时预处理也生效（宏定义在被扫到的文件里） ----
mkdir -p tree
cat >tree/o9.c6 <<'EOF'
#define T9 7
int f(void) { int a[3] = { 0 }; return a[T9]; }
EOF
run tree
rc=$?
if [ "$rc" = 1 ] && grep -q 'tree/o9.c6:2:' "$OUT" && grep -q '\[UB-OOB\]' "$OUT"; then
    ok "目录递归：tree/o9.c6 的宏越界被报出并归因到原始行"
else
    bad "目录递归：tree/o9.c6 的宏越界被报出并归因到原始行" "rc=$rc"
fi

echo "stdub 预处理回归：通过 $pass / 失败 $fail"
if [ "$fail" -ne 0 ]; then
    exit 1
fi
exit 0
