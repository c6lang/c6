#!/bin/sh
# `c6c --ub` 走完整 stdub（examples/stdub.c6 + std/analysis/ub.c6）的回归。
#
# 口径：
#   * 不设 C6_STDUB，并且从临时 cwd 启动（cwd 下没有 build/stdub，PATH 只有
#     /usr/bin:/bin），验证 c6c 靠 <c6c 同目录>/stdub 找到随构建产出的 stdub；
#   * 27 类检查（DIV0/INTMIN/OVFL/SHIFT/OOB/NULL/UAF/DFREE/ESCAPE/UNINIT/
#     VLA/OVERLAP/NULLARG/BADFREE/RACE/ALIGN/STRICTALIAS/PTRARITH/PTRCMP/
#     NULLCALL/CALLTYPE/UNAUDITED/DANGLE/UNINIT-STACK/RODATA/NORETURN/
#     UNSEQ）各有正例命中对应 [UB-XXX]，
#     UNAUDITED 用 -S，RACE/UNINIT/ALIGN 用 -W 让「可能」也算失败；
#   * 负例不误报；两档置信度（一定/可能）、Fix 两行（修法/代码）；
#   * `/// c6ub-ignore` / `/// c6ub-proven` 抑制；
#   * -q / -W / -S / -n 行为；
#   * 语法错（-W 下「没看懂」算失败 rc=2）、读不了 rc=2、无文件 rc=2、目录递归；
#   * 只分析不编译，临时 cwd 不落 .o；
#   * 与直接跑 stdub 的退出码和编号集合一致。
set -u

C6C=${C6C:-./build/c6c}
if [ ! -x "$C6C" ] && [ -x ./c6c/build/c6c ]; then
    C6C=./c6c/build/c6c
fi
case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac
C6C_DIR=$(cd "$(dirname "$C6C")" && pwd)
STDUB="$C6C_DIR/stdub"
if [ ! -x "$STDUB" ]; then
    echo "需要随 c6c 构建的 stdub：$STDUB 不可执行（先构建 stdub target）" >&2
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

# 每次调用都清掉 C6_STDUB，并把 PATH 收窄到系统目录：cwd 是临时目录，
# 所以 c6c 只能从 <c6c 同目录>/stdub 找到检查器。
run_c6c() {
    (
        unset C6_STDUB
        PATH=/usr/bin:/bin
        export PATH
        exec "$C6C" --ub "$@"
    ) >"$OUT" 2>&1
}

# ---- 正例：27 类检查各一份最小触发源 ----
cat >div0.c6 <<'EOF'
int f(int a) { return a / 0; }
EOF
cat >intmin.c6 <<'EOF'
int f(void) { return (-2147483647 - 1) / -1; }
EOF
cat >ovfl.c6 <<'EOF'
int f(void) { return 2000000000 + 2000000000; }
EOF
cat >shift.c6 <<'EOF'
int f(void) { return 1 << 32; }
EOF
cat >oob.c6 <<'EOF'
int f(void) { int a[4] = { 0 }; return a[4]; }
EOF
cat >null.c6 <<'EOF'
int f(void) {
    int *p = 0;
    int x = *p;
    return x;
}
EOF
cat >uaf.c6 <<'EOF'
int f(void) {
    int *p = malloc(4);
    free(p);
    p[0] = 1;
    return 0;
}
EOF
cat >dfree.c6 <<'EOF'
int f(void) {
    int *p = malloc(4);
    free(p);
    free(p);
    return 0;
}
EOF
cat >escape.c6 <<'EOF'
int *f(void) {
    int x = 0;
    return &x;
}
EOF
cat >uninit.c6 <<'EOF'
int f(void) { int *p = malloc(4); int v = p[0]; free(p); return v; }
EOF
cat >vla.c6 <<'EOF'
int f(void) { int a[0] = { 0 }; return 0; }
EOF
cat >overlap.c6 <<'EOF'
int f(char *b) { memcpy(b, b, 4); return 0; }
EOF
cat >nullarg.c6 <<'EOF'
int f(char *b) { memcpy(b, 0, 0); return 0; }
EOF
cat >badfree.c6 <<'EOF'
void f(void) {
    int x = 1;
    free(&x);
}
EOF
cat >race.c6 <<'EOF'
int counter = 0;
int worker(void *arg) { counter = counter + 1; return 0; }
void f(void) {
    thread_spawn(worker, &counter);
}
EOF
cat >align.c6 <<'EOF'
int f(void) {
    char b[8] = { 0 };
    int *p = (int *)(b + 1);
    return *p;
}
EOF
cat >alignparam.c6 <<'EOF'
int f(char *buf) {
    int *p = (int *)(buf + 1);
    return *p;
}
EOF
cat >uninitstack.c6 <<'EOF'
struct S { int a; int b; };
int f(void) {
    struct S s;
    return s.b;
}
EOF
cat >rodatap.c6 <<'EOF'
int f(void) {
    char *s = "abc";
    s[0] = 120;
    return 0;
}
EOF
cat >danglep.c6 <<'EOF'
void f(int **out) {
    int x = 1;
    *out = &x;
}
EOF
cat >noreturnp.c6 <<'EOF'
int f(int c) {
    if (c)
        return 1;
}
EOF
cat >unseqp.c6 <<'EOF'
int f(int i) {
    i = i++ + 1;
    return i;
}
EOF
cat >strictalias.c6 <<'EOF'
int f(void) {
    int x = 1;
    float *p = (float *)&x;
    return (int)*p;
}
EOF
cat >ptrarith.c6 <<'EOF'
int f(void) {
    int a[4] = { 0 };
    int *p = a + 5;
    return *p;
}
EOF
cat >ptrcmp.c6 <<'EOF'
int f(void) {
    int x = 0;
    int y = 0;
    return &x < &y;
}
EOF
cat >nullcall.c6 <<'EOF'
void f(void) {
    void (*fp)(void) = 0;
    fp();
}
EOF
cat >calltype.c6 <<'EOF'
int add(int a, int b) { return a + b; }
int f(void) {
    int (*fp)(int) = add;
    return fp(1);
}
EOF
cat >auditnew.c6 <<'EOF'
int use(int (*fp)(int), int *p, int *q) {
    int x = p < q;
    return fp(x);
}
EOF
cat >unaudited.c6 <<'EOF'
int pick(int *p, int i) { return p[i]; }
EOF

# 先单独确认「不设 C6_STDUB + 临时 cwd」能找到 <c6c 目录>/stdub。
run_c6c oob.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '\[UB-OOB\]' "$OUT"; then
    ok "无 C6_STDUB：c6c 从 <c6c 同目录>/stdub 找到完整 stdub"
else
    bad "无 C6_STDUB：c6c 从 <c6c 同目录>/stdub 找到完整 stdub" "rc=$rc"
fi

for item in \
    "div0.c6 UB-DIV0 一定" \
    "intmin.c6 UB-INTMIN 一定" \
    "ovfl.c6 UB-OVFL 一定" \
    "shift.c6 UB-SHIFT 一定" \
    "oob.c6 UB-OOB 一定" \
    "null.c6 UB-NULL 一定" \
    "uaf.c6 UB-UAF 一定" \
    "dfree.c6 UB-DFREE 一定" \
    "escape.c6 UB-ESCAPE 一定" \
    "uninit.c6 UB-UNINIT 可能" \
    "vla.c6 UB-VLA 一定" \
    "overlap.c6 UB-OVERLAP 一定" \
    "nullarg.c6 UB-NULLARG 一定" \
    "badfree.c6 UB-BADFREE 一定" \
    "race.c6 UB-RACE 可能" \
    "align.c6 UB-ALIGN 一定" \
    "alignparam.c6 UB-ALIGN 可能" \
    "strictalias.c6 UB-STRICTALIAS 一定" \
    "ptrarith.c6 UB-PTRARITH 一定" \
    "ptrcmp.c6 UB-PTRCMP 一定" \
    "nullcall.c6 UB-NULLCALL 一定" \
    "calltype.c6 UB-CALLTYPE 一定" \
    "unaudited.c6 UB-UNAUDITED 可能" \
    "uninitstack.c6 UB-UNINIT-STACK 一定" \
    "rodatap.c6 UB-RODATA 一定" \
    "danglep.c6 UB-DANGLE 一定" \
    "noreturnp.c6 UB-NORETURN 一定" \
    "unseqp.c6 UB-UNSEQ 一定"
do
    set -- $item
    pfile=$1
    pcode=$2
    pconf=$3
    case "$pcode" in
    UB-UNAUDITED) pflags="-S" ;;
    UB-UNINIT | UB-RACE | UB-ALIGN) pflags="-W" ;;
    *) pflags="" ;;
    esac
    if [ -n "$pflags" ]; then
        run_c6c "$pflags" "$pfile"
    else
        run_c6c "$pfile"
    fi
    rc=$?
    if [ "$rc" = 1 ] && grep -q "\[$pcode\]" "$OUT" &&
        grep -q "$pconf \[$pcode\]" "$OUT" &&
        grep -q '修法 |' "$OUT" && grep -q '代码 |' "$OUT"; then
        ok "正例 $pcode（$pfile，$pconf，Fix 两行）"
    else
        bad "正例 $pcode（$pfile，$pconf，Fix 两行）" "rc=$rc"
    fi
done

# ---- 负例：干净程序不误报 ----
cat >safe.c6 <<'EOF'
int safe(int a, int b) { return a + b; }
EOF
cat >bounds.c6 <<'EOF'
int ok(void) { int a[4] = { 0 }; return a[3]; }
EOF
cat >heap.c6 <<'EOF'
int f(void) { int *p = malloc(4); p[0] = 7; int v = p[0]; free(p); return v; }
EOF
run_c6c -W safe.c6 bounds.c6 heap.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" && grep -q '0 条发现' "$OUT"; then
    ok "负例：干净程序（含合法下标、写后读、单次 free）不误报"
else
    bad "负例：干净程序不误报" "rc=$rc"
fi
run_c6c -S safe.c6 bounds.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT"; then
    ok "负例：-S 下能证明的安全访问不报 UNAUDITED"
else
    bad "负例：-S 下能证明的安全访问不报 UNAUDITED" "rc=$rc"
fi
cat >newsafe.c6 <<'EOF'
int add(int a, int b) { return a + b; }
int f(void) {
    int a[4] = { 1, 2, 3, 4 };
    int *p = malloc(16);
    int (*fp)(int, int) = add;
    int x = 0;
    p[0] = 1;
    if (p)
        x = p[0] + (int)(&a[0] < &a[3]) + fp(a[0], a[1]);
    free(p);
    p = 0;
    return x;
}
EOF
run_c6c -W newsafe.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" && grep -q '0 条发现' "$OUT"; then
    ok "负例：对齐/别名/指针关系/函数指针的安全写法不误报"
else
    bad "负例：对齐/别名/指针关系/函数指针的安全写法不误报" "rc=$rc"
fi
cat >uninitstack_ok.c6 <<'EOF'
struct S { int a; };
int f(void) {
    int x = 1;
    int a[2] = { 0, 0 };
    struct S s = { 1 };
    return x + a[1] + s.a;
}
EOF
cat >rodata_ok.c6 <<'EOF'
int f(void) {
    char buf[] = "abc";
    char *s = "abc";
    buf[0] = 120;
    s = "xyz";
    return buf[0];
}
EOF
cat >dangle_ok.c6 <<'EOF'
static int keep = 1;
int *gp;
void save(void) { gp = &keep; }
int f(void) {
    int x = 1;
    int *p = &x;
    *p = 2;
    return x;
}
EOF
cat >noreturn_ok.c6 <<'EOF'
int f(int c) {
    if (c)
        return 1;
    return 0;
}
int g(int c) {
    if (c)
        return 1;
    abort();
}
int h(int c) {
    if (c)
        return 1;
    err();
}
EOF
cat >unseq_ok.c6 <<'EOF'
int g(int a, int b) { return a + b; }
int f(int i) {
    int j = i++;
    int k = g(j, i++);
    return k + (i + 1);
}
EOF
for nfile in uninitstack_ok.c6 rodata_ok.c6 dangle_ok.c6 noreturn_ok.c6 unseq_ok.c6; do
    run_c6c -W "$nfile"
    rc=$?
    if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" && grep -q '0 条发现' "$OUT"; then
        ok "负例：$nfile 不误报"
    else
        bad "负例：$nfile 不误报" "rc=$rc"
    fi
done

# ---- 两档置信度与 -q / -W / -S / -n ----
run_c6c uninit.c6
rc=$?
if [ "$rc" = 0 ] && grep -q '可能 \[UB-UNINIT\]' "$OUT" &&
    ! grep -q '一定 \[UB-UNINIT\]' "$OUT"; then
    ok "置信度：UB-UNINIT 是「可能」，默认不拦（rc=0）"
else
    bad "置信度：UB-UNINIT 是「可能」，默认不拦（rc=0）" "rc=$rc"
fi
run_c6c -q uninit.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-UNINIT\]' "$OUT" && grep -q '0 条发现' "$OUT"; then
    ok "-q 过滤「可能」：UB-UNINIT 不报"
else
    bad "-q 过滤「可能」：UB-UNINIT 不报" "rc=$rc"
fi
run_c6c -q oob.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '\[UB-OOB\]' "$OUT"; then
    ok "-q 仍报「一定」：UB-OOB 照常命中"
else
    bad "-q 仍报「一定」：UB-OOB 照常命中" "rc=$rc"
fi
run_c6c -W uninit.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '\[UB-UNINIT\]' "$OUT" &&
    grep -q -e '--strict 下「可能」级也算失败' "$OUT"; then
    ok "-W：可能级也算失败（UB-UNINIT rc=1）"
else
    bad "-W：可能级也算失败（UB-UNINIT rc=1）" "rc=$rc"
fi
run_c6c unaudited.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-UNAUDITED\]' "$OUT"; then
    ok "默认模式不报 UB-UNAUDITED"
else
    bad "默认模式不报 UB-UNAUDITED" "rc=$rc"
fi
run_c6c -S unaudited.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '可能 \[UB-UNAUDITED\]' "$OUT" &&
    grep -q -e '--strict 下「可能」级也算失败' "$OUT"; then
    ok "-S：逐条报出说不准的访问（UB-UNAUDITED rc=1）"
else
    bad "-S：逐条报出说不准的访问（UB-UNAUDITED rc=1）" "rc=$rc"
fi
cat >multi.c6 <<'EOF'
int f(void) {
    int a[4] = { 0 };
    int b[4] = { 0 };
    int c[4] = { 0 };
    return a[4] + b[5] + c[6];
}
EOF
run_c6c -n 1 multi.c6
rc=$?
n=$(grep -c '\[UB-' "$OUT")
if [ "$rc" = 1 ] && [ "$n" = 1 ] && grep -q '1 条发现' "$OUT"; then
    ok "-n 1：最多只报 1 条"
else
    bad "-n 1：最多只报 1 条" "rc=$rc，命中 $n 条"
fi

# ---- 抑制注释 ----
cat >ign1.c6 <<'EOF'
int f(void) {
    int a[4] = { 0 };
    return a[4];   /// c6ub-ignore UB-OOB
}
EOF
cat >ign2.c6 <<'EOF'
int f(void) {
    int a[4] = { 0 };
    return a[4];   /// c6ub-ignore
}
EOF
cat >proven.c6 <<'EOF'
int pick(int *p, int i) { return p[i]; }
int pick2(int *p, int i) { return p[i];   /// c6ub-proven
}
EOF
cat >provenonly.c6 <<'EOF'
int pick2(int *p, int i) { return p[i];   /// c6ub-proven
}
EOF
run_c6c ign1.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-OOB\]' "$OUT" && grep -q '压掉 1 条' "$OUT"; then
    ok "/// c6ub-ignore UB-OOB 压掉指定检查"
else
    bad "/// c6ub-ignore UB-OOB 压掉指定检查" "rc=$rc"
fi
run_c6c ign2.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-' "$OUT" && grep -q '压掉 1 条' "$OUT"; then
    ok "/// c6ub-ignore 不带编号压掉该行全部检查"
else
    bad "/// c6ub-ignore 不带编号压掉该行全部检查" "rc=$rc"
fi
run_c6c -S provenonly.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-UNAUDITED\]' "$OUT" && grep -q '压掉 1 条' "$OUT"; then
    ok "/// c6ub-proven 在 -S 下放过已审计的访问"
else
    bad "/// c6ub-proven 在 -S 下放过已审计的访问" "rc=$rc"
fi
run_c6c -S proven.c6
rc=$?
n=$(grep -c '\[UB-UNAUDITED\]' "$OUT")
if [ "$rc" = 1 ] && [ "$n" = 1 ] && ! grep -q 'proven.c6:2:' "$OUT" &&
    grep -q '压掉 1 条' "$OUT"; then
    ok "/// c6ub-proven 只放过标注行，未标注行仍报"
else
    bad "/// c6ub-proven 只放过标注行，未标注行仍报" "rc=$rc，命中 $n 条"
fi
cat >ign_align.c6 <<'EOF'
int f(void) {
    char b[8] = { 0 };
    int *p = (int *)(b + 1);
    return *p;   /// c6ub-ignore UB-ALIGN
}
EOF
run_c6c ign_align.c6
rc=$?
if [ "$rc" = 0 ] && ! grep -q '\[UB-ALIGN\]' "$OUT" &&
    grep -q '压掉 1 条' "$OUT"; then
    ok "/// c6ub-ignore UB-ALIGN 压掉新检查"
else
    bad "/// c6ub-ignore UB-ALIGN 压掉新检查" "rc=$rc"
fi
run_c6c -S auditnew.c6
rc=$?
if [ "$rc" = 1 ] && grep -q '\[UB-UNAUDITED\]' "$OUT" &&
    grep -q '指针关系' "$OUT" && grep -q '函数指针' "$OUT"; then
    ok "-S 审计覆盖新访问类型（指针比较/函数指针调用）"
else
    bad "-S 审计覆盖新访问类型（指针比较/函数指针调用）" "rc=$rc"
fi

# ---- 出错路径：无文件 / 读不了 / 语法错 / 目录递归 ----
run_c6c
rc=$?
if [ "$rc" = 2 ] && grep -q '需要至少一个源文件' "$OUT"; then
    ok "无源文件：c6c 自己报错退出 2"
else
    bad "无源文件：c6c 自己报错退出 2" "rc=$rc"
fi
run_c6c no-such.c6
rc=$?
if [ "$rc" = 2 ] && grep -q '读不了' "$OUT" && grep -q '没有可分析的文件' "$OUT"; then
    ok "文件读不了：退出 2 并说明读不了"
else
    bad "文件读不了：退出 2 并说明读不了" "rc=$rc"
fi
cat >syntax.c6 <<'EOF'
int f(void) { int x = ; return x; }
EOF
run_c6c -W syntax.c6
rc=$?
if [ "$rc" = 2 ] &&
    grep -q -e '没看懂' -e '没认出来' -e '--strict 下不接受' "$OUT"; then
    ok "语法错：-W 下「没看懂」不算通过（rc=2）"
else
    bad "语法错：-W 下「没看懂」不算通过（rc=2）" "rc=$rc"
fi
mkdir -p d/sub
cat >d/sub/oob.c6 <<'EOF'
int f(void) { int a[4] = { 0 }; return a[4]; }
EOF
run_c6c d
rc=$?
if [ "$rc" = 1 ] && grep -q 'd/sub/oob.c6' "$OUT" && grep -q '\[UB-OOB\]' "$OUT"; then
    ok "目录递归：d 收进 d/sub/oob.c6 并报 UB-OOB"
else
    bad "目录递归：d 收进 d/sub/oob.c6 并报 UB-OOB" "rc=$rc"
fi

# ---- 与直接跑 stdub 的退出码 / 编号集合一致 ----
mkdir -p cmp
cat >cmp/div0.c6 <<'EOF'
int f(int a) { return a / 0; }
EOF
cat >cmp/uninit.c6 <<'EOF'
int f(void) { int *p = malloc(4); int v = p[0]; free(p); return v; }
EOF
cat >cmp/unaudited.c6 <<'EOF'
int pick(int *p, int i) { return p[i]; }
EOF
run_c6c -W -S cmp
c_rc=$?
c_codes=$(grep -o '\[UB-[A-Z0-9]*\]' "$OUT" | sort -u | tr '\n' ' ')
"$STDUB" -W -S cmp >"$W/stdout" 2>&1
s_rc=$?
s_codes=$(grep -o '\[UB-[A-Z0-9]*\]' "$W/stdout" | sort -u | tr '\n' ' ')
if [ "$c_rc" = "$s_rc" ] && [ "$c_codes" = "$s_codes" ] && [ -n "$c_codes" ] &&
    printf '%s' "$c_codes" | grep -q 'UB-DIV0' &&
    printf '%s' "$c_codes" | grep -q 'UB-UNINIT' &&
    printf '%s' "$c_codes" | grep -q 'UB-UNAUDITED'; then
    ok "与直接跑 stdub 一致（rc=$c_rc，编号集合相同）"
else
    bad "与直接跑 stdub 一致" "c6c rc=$c_rc [$c_codes]，stdub rc=$s_rc [$s_codes]"
fi

# ---- 只分析不编译：临时 cwd 不落 .o ----
left=$(find "$W" -name '*.o' -print 2>/dev/null)
if [ -z "$left" ]; then
    ok "c6c --ub 只分析不编译：不落 .o"
else
    bad "c6c --ub 只分析不编译：不落 .o" "留下 $left"
fi

echo "c6c --ub 完整回归：通过 $pass / 失败 $fail"
if [ "$fail" -ne 0 ]; then
    exit 1
fi
exit 0
