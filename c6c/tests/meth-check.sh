#!/bin/sh
# 方法表（METH_MAX=8192）回归：重复登记去重 + 满表响亮报错（提交 1ffbdbc）。
#
# 背景（airouter 合并树 c6c test 18 个假 missing-method）：
#   c6c test 是**多 TU**（rt.c6 + 122 个源 + import 闭包），方法表跨 TU 累积
#   且从不复位；每个 TU 重新解析导入的声明/重展开模板实例都会往表里追加同
#   (接收者, 名字) 的重复条目。旧实现照单全收、满 8192 后 `return` 静默丢方法，
#   接口满足性检查把「表里查不到」报成「结构体没实现接口：missing method」——
#   报错是假的，真因是方法表静默溢出。
#
# 本脚本生成两份合成输入（不往仓库里塞几千行语料），钉两件事：
#   1. 去重：同一 (类型, 方法) 重复登记不再占格。模板结构体实例化两趟（只登记
#      签名 + 重放方法体）会各 meth_add 一次同一个 (实例类型, 方法)，K=600 个
#      实例 × 8 方法 = 4800 条唯一、9600 次登记尝试。去重时唯一 4800 < 8192
#      应当全绿；旧实现按尝试占格，在第 8192 次登记之后把末尾实例的方法静默
#      丢掉，最后一条接口转换 `Store st = last;` 就报假 missing-method。
#   2. 满表响亮：8300 个唯一方法（> 8192）必须报**错误**并点名 METH_MAX/上限
#      8192，且同一次编译只报 1 条；接口满足性检查在溢出置位后不得再刷假的
#      「does not implement interface: missing method」（`METH_OVF` 粘住）。
#
# 口径：两例都只跑前端（-fsyntax-only / 完整编译运行），不依赖 nm/python。
set -u

C6C=${C6C:-./build/c6c}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1${2:+：$2}"; fail=$((fail + 1)); }

# ---- 1. 模板实例两趟重复登记：去重后不溢出、接口实现检查不误报 ----
DEDUP_K=${METH_DEDUP_K:-600}
DEDUP_SRC="$WORK/dedup.c6"
DEDUP_BIN="$WORK/dedup"
i=0
{
    printf 'interface Store {\n'
    i=0
    while [ "$i" -lt 8 ]; do
        printf '    int m%s(int x);\n' "$i"
        i=$((i + 1))
    done
    printf '}\n\nstruct Box@T {\n    int t;\n\n'
    i=0
    while [ "$i" -lt 8 ]; do
        printf '    int m%s(int x) { return x + %s; }\n' "$i" "$i"
        i=$((i + 1))
    done
    printf '};\n\n'
    i=0
    while [ "$i" -le "$DEDUP_K" ]; do
        printf 'struct S%s { int a; };\n' "$i"
        i=$((i + 1))
    done
    printf '\nint main(void)\n{\n    int r = 0;\n'
    i=0
    while [ "$i" -lt "$DEDUP_K" ]; do
        printf '    Box@S%s b%s = { 0 }; r += b%s.m0(%s);\n' "$i" "$i" "$i" "$i"
        i=$((i + 1))
    done
    printf '    Box@S%s last = { 0 };\n' "$DEDUP_K"
    printf '    Store st = last;\n\n'
    # sum(i=0..K-1) + last.m1(2) = K*(K-1)/2 + 3
    printf '    return (r + st.m1(2)) == %s ? 0 : 1;\n}\n' \
        "$((DEDUP_K * (DEDUP_K - 1) / 2 + 3))"
} >"$DEDUP_SRC"

if "$C6C" -o "$DEDUP_BIN" "$DEDUP_SRC" >"$WORK/dedup.log" 2>&1; then
    if "$DEDUP_BIN"; then
        ok "去重：$DEDUP_K 实例 × 8 方法（9600 次重复登记）编译运行 rc0"
    else
        bad "去重：接口方法调用结果" "退出码 $?"
    fi
else
    bad "去重：模板实例重复登记不该溢出/误报" "$(sed -n '1,3p' "$WORK/dedup.log")"
fi

# ---- 2. 满表：>8192 唯一方法必须响亮报错且只报 1 条、不刷假 missing-method ----
OVF_N=${METH_OVF_N:-8300}
OVF_SRC="$WORK/ovf.c6"
OVF_LOG="$WORK/ovf.log"
{
    printf 'struct S { int x; };\n'
    i=0
    while [ "$i" -lt "$OVF_N" ]; do
        printf 'int m%s(S *p) { return p->x + %s; }\n' "$i" "$i"
        i=$((i + 1))
    done
    printf '\ninterface I { int foo(); }\n'
    printf 'struct T { int x; };\n'
    printf 'int foo(T *t) { return t->x; }\n'
    printf 'int use_it(T *t) { I i = t; return i.foo(); }\n'
} >"$OVF_SRC"

"$C6C" -fsyntax-only "$OVF_SRC" >"$OVF_LOG" 2>&1
ovf_rc=$?
ovf_n=$(grep -c '方法表溢出' "$OVF_LOG" || true)
if [ "$ovf_rc" -ne 0 ] \
   && [ "$ovf_n" -eq 1 ] \
   && grep -F 'METH_MAX' "$OVF_LOG" >/dev/null \
   && grep -F '8192' "$OVF_LOG" >/dev/null \
   && grep -F '无法登记' "$OVF_LOG" >/dev/null; then
    ok "满表：>$OVF_N 唯一方法响亮报「方法表溢出」（点名 METH_MAX/8192，只报 1 条）"
else
    bad "满表：应报 1 条方法表溢出" \
        "rc=$ovf_rc 溢出条数=$ovf_n $(sed -n '1,2p' "$OVF_LOG")"
fi
if grep -E 'does not implement interface|missing method' "$OVF_LOG" >/dev/null; then
    bad "满表：溢出后不得再刷假 missing-method" \
        "$(grep -E 'does not implement interface|missing method' "$OVF_LOG" | head -1)"
else
    ok "满表：溢出置位后接口检查不再刷假 missing-method"
fi

echo "方法表回归：失败 $fail"
[ "$fail" -eq 0 ]
