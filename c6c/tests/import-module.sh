#!/bin/sh
# import-module.sh —— 模块 import 的「声明-only / 每模块一次 / 前缀导出 / RSS」回归。
#
# 口径（实现与验证）：import a.b; 只把模块 a.b 的导出声明带进当前 TU（函数原型、
# 类型/typedef/struct/enum/interface、extern 全局），实现体/test 块/static 定义/
# 全局初始化器不进入 importer；重复/菱形/环形 import 只展开一次声明，解析不死
# 循环。native 可执行/-test 自动按 import 闭包把每个被导入模块实现作为独立 TU
# 只编一次（命令行列了也不重复），模块 test 块仍恰好运行一次。native -c 的
# importer .o 只含自己的定义，对导入函数/全局是带模块前缀的未定义引用；模块
# .o 导出带前缀定义、不含它 import 的依赖实现；多个 .o 一起链接无 multiple
# definition。C99 --emit-c --single-c 每模块实现只发一次；逐文件模式 root .c
# 只带 import 的声明（带前缀原型/类型/extern），不发模块实现体、不增加输出
# 文件。--emit-iface 写纯声明 .c6i，--use-iface 让消费者真正从 .c6i 解析声明。
#
# 脚本用临时目录（mktemp + trap 清掉），不写工作树。依赖：c6c / cc / awk /
# grep / readelf / python3（只有 RSS 两项用 os.wait4 的 ru_maxrss；缺 python3
# 时这两项记 SKIP 并计数，其余断言照跑）。工作目录任意；ROOT 按脚本位置推。
#
# 环境变量：C6C（默认 $HERE/../build/c6c）、CC（默认 cc）、PYTHON3（默认 python3）、
# TMO（单条命令上限秒，默认 30）、IMPORT_TEST_RSS_MAX_KB / IMPORT_EXE_RSS_MAX_KB
# （覆盖下面两个 RSS 上限）。
#
# 旧实现（本仓库 a361538 的 c6c，未修 import）实测（Linux x86-64，ru_maxrss KiB）：
#   synthetic 68 文件（60 模块，50 函数/模块，8 roots，06 扇出）：
#     c6c -test -I syn root*.c6 syn/*.c6   → 340616 KiB / 4.89 s（rc0，60 test(s)）
#     c6c -o syn/app root0.c6              →  59400 KiB / 0.76 s（rc0）
#   只把 60 个模块各解析一次（去掉 import 的平坦对照）→ 20948 KiB / 0.12 s。
# 新实现应落在 ~20–25 MiB；阈值取保守上限，旧实现必超、新实现留足余量：
#   IMPORT_TEST_RSS_MAX_KB 默认 120000（旧 /2.8）
#   IMPORT_EXE_RSS_MAX_KB  默认 36864（旧 /1.6，36 MiB）
# 另外 synthetic 的 -c 符号/文本结构断言不依赖 RSS 阈值。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C=${C6C:-$HERE/../build/c6c}
case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac
CC=${CC:-cc}
PY=${PYTHON3:-python3}
TMO=${TMO:-30}
RSS_TEST_MAX=${IMPORT_TEST_RSS_MAX_KB:-120000}
RSS_EXE_MAX=${IMPORT_EXE_RSS_MAX_KB:-36864}

if [ ! -x "$C6C" ]; then
    echo "import-module: 找不到可执行的 c6c：$C6C（先 cmake --build build --target c6c）" >&2
    exit 2
fi
if ! command -v "$CC" >/dev/null 2>&1; then
    echo "import-module: 找不到宿主 C 编译器 $CC" >&2
    exit 2
fi
if ! command -v readelf >/dev/null 2>&1 || ! command -v awk >/dev/null 2>&1 \
   || ! command -v grep >/dev/null 2>&1; then
    echo "import-module: 需要 awk/grep/readelf" >&2
    exit 2
fi
if [ ! -f "$ROOT/tests/abi/module_plain.c" ] || [ ! -f "$ROOT/tests/abi/module.c6" ]; then
    echo "import-module: 缺 tests/abi/module{.c6,_plain.c}（ROOT=$ROOT）" >&2
    exit 2
fi
if [ ! -f "$ROOT/tests/module.c6" ] || [ ! -f "$ROOT/tests/tu/module.c6" ]; then
    echo "import-module: 缺 tests/module.c6 / tests/tu/module.c6（ROOT=$ROOT）" >&2
    exit 2
fi

HAVE_TIMEOUT=0
command -v timeout >/dev/null 2>&1 && HAVE_TIMEOUT=1
HAVE_PY=0
if command -v "$PY" >/dev/null 2>&1; then
    HAVE_PY=1
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-import-module.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT INT TERM HUP

pass=0
fail=0
skipc=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() {
    fail=$((fail + 1))
    if [ $# -gt 1 ]; then
        echo "FAIL $1：$2"
    else
        echo "FAIL $1"
    fi
}
skip() {
    skipc=$((skipc + 1))
    if [ $# -gt 1 ]; then
        echo "SKIP $1：$2"
    else
        echo "SKIP $1"
    fi
}

run_lim_comb() {                # <日志> <命令...>（stdout+stderr 合并）
    rlc_log=$1
    shift
    if [ "$HAVE_TIMEOUT" = 1 ]; then
        timeout -k 5 "$TMO" "$@" >"$rlc_log" 2>&1
    else
        "$@" >"$rlc_log" 2>&1
    fi
    return $?
}

run_lim_sep() {                 # <stdout 文件> <stderr 文件> <命令...>
    rls_out=$1
    rls_err=$2
    shift 2
    if [ "$HAVE_TIMEOUT" = 1 ]; then
        timeout -k 5 "$TMO" "$@" >"$rls_out" 2>"$rls_err"
    else
        "$@" >"$rls_out" 2>"$rls_err"
    fi
    return $?
}

# --- readelf 符号表辅助 ---
symbol_dump() { readelf -sW "$1" 2>/dev/null; }
defined_syms() {
    symbol_dump "$1" | awk '$1 ~ /^[0-9]+:$/ && NF >= 8 && $4 != "SECTION" && $7 != "UND" { print $8 }'
}
defined_globals() {
    symbol_dump "$1" | awk '$1 ~ /^[0-9]+:$/ && NF >= 8 && $4 != "SECTION" && $7 != "UND" && ($5 == "GLOBAL" || $5 == "WEAK" || $5 == "UNIQUE") { print $8 }'
}
undef_syms() {
    symbol_dump "$1" | awk '$1 ~ /^[0-9]+:$/ && NF >= 8 && $7 == "UND" && $8 != "" { print $8 }'
}
sym_is_defined() { defined_syms "$1" | grep -Fxq -- "$2"; }
sym_is_undef() { undef_syms "$1" | grep -Fxq -- "$2"; }

need_defined() {                # <obj> <描述> <符号...>
    nd_obj=$1
    nd_desc=$2
    shift 2
    nd_miss=""
    for nd_s in "$@"; do
        sym_is_defined "$nd_obj" "$nd_s" || nd_miss="$nd_miss $nd_s"
    done
    if [ -z "$nd_miss" ]; then
        ok "$nd_desc"
    else
        bad "$nd_desc" "缺带前缀定义符号:$nd_miss（现有：$(defined_syms "$nd_obj" | tr '\n' ' ')）"
    fi
}

need_undef() {                  # <obj> <描述> <符号...>
    nu_obj=$1
    nu_desc=$2
    shift 2
    nu_miss=""
    for nu_s in "$@"; do
        sym_is_undef "$nu_obj" "$nu_s" || nu_miss="$nu_miss $nu_s"
    done
    if [ -z "$nu_miss" ]; then
        ok "$nu_desc"
    else
        bad "$nu_desc" "缺带前缀未定义引用:$nu_miss（现有 UND：$(undef_syms "$nu_obj" | tr '\n' ' ')）"
    fi
}

no_defined_match() {            # <obj> <ERE> <描述>
    ndm_obj=$1
    ndm_re=$2
    ndm_desc=$3
    ndm_hit=$(defined_syms "$ndm_obj" | grep -E -- "$ndm_re" | tr '\n' ' ')
    if [ -z "$ndm_hit" ]; then
        ok "$ndm_desc"
    else
        bad "$ndm_desc" "定义了不该出现的符号：$ndm_hit"
    fi
}

no_global_match() {             # <obj> <ERE> <描述>
    ngm_obj=$1
    ngm_re=$2
    ngm_desc=$3
    ngm_hit=$(defined_globals "$ngm_obj" | grep -E -- "$ngm_re" | tr '\n' ' ')
    if [ -z "$ngm_hit" ]; then
        ok "$ngm_desc"
    else
        bad "$ngm_desc" "导出了不该出现的全局符号：$ngm_hit"
    fi
}

count_fixed_file() {            # <文件> <固定串>
    grep -a -oF -- "$2" "$1" 2>/dev/null | wc -l | tr -d ' '
}
count_fixed_files() {           # <固定串> <文件...>
    cff_pat=$1
    shift
    for cff_f in "$@"; do
        grep -a -oF -- "$cff_pat" "$cff_f" 2>/dev/null
    done | wc -l | tr -d ' '
}

absent_markers() {              # <文件> <描述> <固定串...>（二进制安全 grep -a）
    am_file=$1
    am_desc=$2
    shift 2
    am_hit=""
    for am_p in "$@"; do
        if grep -aqF -- "$am_p" "$am_file" 2>/dev/null; then
            am_hit="$am_hit '$am_p'"
        fi
    done
    if [ -z "$am_hit" ]; then
        ok "$am_desc"
    else
        bad "$am_desc" "仍包含实现文本:$am_hit"
    fi
}

strict_cc_compile() {           # <源> <对象> <日志>
    scc_src=$1
    scc_obj=$2
    scc_log=$3
    run_lim_comb "$scc_log" "$CC" -std=c99 -pedantic -Wall -Wextra -Werror -pthread \
        -c "$scc_src" -o "$scc_obj"
    return $?
}

# 严格编译 dir 下所有 .c 到 dir/obj_<base>.o；置 PF_OBJECTS，逐项断言。
pf_compile_dir() {              # <dir> <描述>
    pfd_dir=$1
    pfd_desc=$2
    PF_OBJECTS=""
    pfd_ok=1
    pfd_failed=""
    for pfd_f in "$pfd_dir"/*.c; do
        [ -f "$pfd_f" ] || continue
        pfd_b=$(basename "$pfd_f" .c)
        pfd_o="$pfd_dir/obj_$pfd_b.o"
        if strict_cc_compile "$pfd_f" "$pfd_o" "$pfd_dir/$pfd_b.cc.log"; then
            PF_OBJECTS="$PF_OBJECTS $pfd_o"
        else
            pfd_ok=0
            pfd_failed="$pfd_failed $pfd_b"
        fi
    done
    if [ "$pfd_ok" = 1 ] && [ -n "$PF_OBJECTS" ]; then
        ok "$pfd_desc"
    else
        bad "$pfd_desc" "严格编译失败：${pfd_failed}（日志 $pfd_dir/*.cc.log：$(ls "$pfd_dir"/*.cc.log 2>/dev/null | head -1 | xargs sed -n '1,3p' 2>/dev/null | tr '\n' ' ')）"
    fi
    return 0
}

# ===========================================================================
# 1) 原生 fixture + import 声明-only / 重复 / 菱形 / 环 / 前缀 / 分开编译
# ===========================================================================
FIX="$W/fix"
mkdir -p "$FIX/m" "$FIX/cyc" "$FIX/ifroot"

cat > "$FIX/m/m1.c6" <<'EOF'
module m.m1;

struct Point { int x, y; };
typedef struct Point Point;
enum Color { RED, GREEN };

interface Shape {
    int area();
}

int counter = 7;
Point origin = { 3, 4 };
int marker_global = 9;

static int static_helper_unique(int x)
{
    const char *sm = "STATIC_HELPER_BODY_MARKER_M1";
    return sm != 0 ? x + 1 : x;
}

int used(int a, int b)
{
    return a + b + static_helper_unique(0) - 1;
}

int unused(int a)
{
    const char *m = "UNUSED_MARKER_M1_9f3a";
    return m != 0 ? a + 1 : a;
}

int proto_only(int x)
{
    const char *m = "PROTO_ONLY_BODY_MARKER_M1";
    return x + 5 + (m != 0);
}

int area(Point *p)
{
    return p->x * p->y;
}

int bump(void)
{
    return ++counter;
}

test "m1 module test once" {
    Point p = { 2, 2 };
    if (used(1, 1) != 2)
        return 1;
    if (area(&p) != 4)
        return 1;
    if (RED != 0 || GREEN != 1)
        return 1;
}
EOF

cat > "$FIX/m/m2.c6" <<'EOF'
module m.m2;
import m.m1;

int twice(int a)
{
    return used(a, a);
}

int origin_sum(void)
{
    return origin.x + origin.y;
}

int unused2(int a)
{
    const char *m = "UNUSED_MARKER_M2_7c4b";
    return m != 0 ? a + 2 : a;
}

test "m2 module test once" {
    if (twice(21) != 42)
        return 1;
    if (origin_sum() != 7)
        return 1;
}
EOF

cat > "$FIX/m/m3.c6" <<'EOF'
module m.m3;
import m.m1;

int triple(int a)
{
    return used(a, used(a, a));
}

int unused3(int a)
{
    const char *m = "UNUSED_MARKER_M3_5a8d";
    return m != 0 ? a + 3 : a;
}

test "m3 module test once" {
    if (triple(7) != 21)
        return 1;
    if (counter != 7)
        return 1;
}
EOF

# root：重复 import m.m1（直接两次 + 经 m2/m3 的菱形）+ 三层链 root→m2→m1。
# main 只调用 m.m1 的声明（所以 root.c 与 m1.c 两个逐文件产物足够链接运行），
# m2/m3 的导入闭包由 -o/-test/--single-c 覆盖，它们的 test 块验证被导入声明。
cat > "$FIX/root.c6" <<'EOF'
import m.m1;
import m.m2;
import m.m3;
import m.m1;
import m.m2;

int main(void)
{
    Point p = { 3, 4 };
    Shape s = p;
    int a = used(1, 2);
    int d = s.area();
    if (a != 3 || d != 12)
        return 1;
    if (counter != 7 || origin.x != 3 || origin.y != 4)
        return 2;
    if (marker_global != 9)
        return 4;
    if (m.m1.used(2, 3) != 5)
        return 5;
    m.m1.Point q = { 2, 5 };
    if (m.m1.area(&q) != 10)
        return 6;
    if (bump() != 8 || counter != 8)
        return 3;
    counter = 7;
    return 0;
}
EOF

# 只 import m.m1 的简洁根（--use-iface 消费者；逐文件链接用 root.c6 + m.m1.c6
# 本身已经是这个形状，sroot 额外验证“只 import 一个模块”的独立路径）。
cat > "$FIX/sroot.c6" <<'EOF'
import m.m1;

int main(void)
{
    Point p = { 4, 5 };
    Shape s = p;
    if (used(2, 3) != 5)
        return 1;
    if (s.area() != 20)
        return 2;
    if (counter != 7 || marker_global != 9)
        return 3;
    return 0;
}
EOF

# 第二个 importer TU（无 main）：多 importer .o + module .o 链接。
cat > "$FIX/imp2.c6" <<'EOF'
import m.m1;

int imp2_val(void)
{
    return used(4, 5) + counter;
}
EOF

# 多 root 同 import（逐文件产物链接，无重复定义 / 运行值对）。
cat > "$FIX/pr1.c6" <<'EOF'
import m.m1;

int pr2_entry(void);

int main(void)
{
    Point p = { 2, 5 };
    if (used(1, 2) != 3)
        return 1;
    if (pr2_entry() != 33)
        return 2;
    if (area(&p) != 10)
        return 3;
    return 0;
}
EOF

cat > "$FIX/pr2.c6" <<'EOF'
import m.m1;

int pr2_entry(void)
{
    Point p = { 3, 4 };
    return used(2, 3) + area(&p) + counter + marker_global;
}
EOF

# 互 import 环：cyc.a <-> cyc.b；两层都只在声明可见后用对方函数。
cat > "$FIX/cyc/a.c6" <<'EOF'
module cyc.a;
import cyc.b;

int a_step(int x)
{
    if (x <= 0)
        return 0;
    return 1 + b_step(x - 1);
}

int unused_a(int a)
{
    const char *m = "UNUSED_MARKER_CYC_A_31e2";
    return m != 0 ? a + 1 : a;
}

test "cyc.a test" {
    if (a_step(4) != 4)
        return 1;
}
EOF

cat > "$FIX/cyc/b.c6" <<'EOF'
module cyc.b;
import cyc.a;

int b_step(int x)
{
    if (x <= 0)
        return 0;
    return 1 + a_step(x - 1);
}

int unused_b(int a)
{
    const char *m = "UNUSED_MARKER_CYC_B_47d6";
    return m != 0 ? a + 1 : a;
}

test "cyc.b test" {
    if (b_step(4) != 4)
        return 1;
}
EOF

cat > "$FIX/cyc/root.c6" <<'EOF'
import cyc.a;
import cyc.b;

int main(void)
{
    if (a_step(4) != 4)
        return 1;
    if (b_step(6) != 6)
        return 2;
    return 0;
}
EOF

cat > "$FIX/missing.c6" <<'EOF'
import nope.missing;
int main(void) { return 0; }
EOF

# C99 逐文件链接用的无 test 块模块副本（同模块名 m.m1）：逐文件模式会把带
# test 块的模块文件合成 test runner 的 main（旧 emitter 还缺 printf 声明），
# 与 root.c 的 main 冲突；这里专测“import 声明-only + 模块实现产物链接”，
# 带 test 块的原生语义由 FIX/m/m1.c6 在 -test 与 --single-c 路径覆盖。
CFIX="$W/cfix"
mkdir -p "$CFIX/m"
cat > "$CFIX/m/m1.c6" <<'EOF'
module m.m1;

struct Point { int x, y; };
typedef struct Point Point;
enum Color { RED, GREEN };

interface Shape {
    int area();
}

int counter = 7;
Point origin = { 3, 4 };
int marker_global = 9;

static int static_helper_unique(int x)
{
    const char *sm = "STATIC_HELPER_BODY_MARKER_M1";
    return sm != 0 ? x + 1 : x;
}

int used(int a, int b)
{
    return a + b + static_helper_unique(0) - 1;
}

int unused(int a)
{
    const char *m = "UNUSED_MARKER_M1_9f3a";
    return m != 0 ? a + 1 : a;
}

int proto_only(int x)
{
    const char *m = "PROTO_ONLY_BODY_MARKER_M1";
    return x + 5 + (m != 0);
}

int area(Point *p)
{
    return p->x * p->y;
}

int bump(void)
{
    return ++counter;
}
EOF

cat > "$CFIX/root.c6" <<'EOF'
import m.m1;

int main(void)
{
    Point p = { 3, 4 };
    Shape s = p;
    if (used(1, 2) != 3)
        return 1;
    if (s.area() != 12)
        return 2;
    if (counter != 7 || marker_global != 9)
        return 3;
    return 0;
}
EOF

cat > "$CFIX/pr1.c6" <<'EOF'
import m.m1;

int pr2_entry(void);

int main(void)
{
    Point p = { 2, 5 };
    if (used(1, 2) != 3)
        return 1;
    if (pr2_entry() != 33)
        return 2;
    if (area(&p) != 10)
        return 3;
    return 0;
}
EOF

cat > "$CFIX/pr2.c6" <<'EOF'
import m.m1;

int pr2_entry(void)
{
    Point p = { 3, 4 };
    return used(2, 3) + area(&p) + counter + marker_global;
}
EOF

# --- 1a) -E root.c6：声明-only、带前缀原型、重复/菱形声明只展开一次 ---
run_lim_sep "$W/e_root.out" "$W/e_root.err" "$C6C" -E -I "$FIX" "$FIX/root.c6"
e_rc=$?
if [ "$e_rc" = 0 ] && [ -s "$W/e_root.out" ]; then
    ok "-E root.c6 rc=0 且产物非空（声明-only 预处理）"
else
    bad "-E root.c6" "rc=$e_rc：$(head -3 "$W/e_root.err" | tr '\n' ' ')"
fi
# c6c -E 的声明接口把原型按 token 换行重排（`int proto_only(int x)` 换行后 ` ;`），
# 判据按“声明原型存在（不绑定空白位置）+ 实现体 marker 不存在”组合，二者
# 一起才说明 import 只带声明。
e_proto=$(grep -cE '^[[:space:]]*(int[[:space:]]+)?(used|proto_only)[[:space:]]*\(' "$W/e_root.out" 2>/dev/null)
if [ "$e_proto" -ge 2 ]; then
    ok "-E root.c6 声明接口带函数原型（used(...) / proto_only(...)）"
else
    bad "-E root.c6 函数原型" "未见 used/proto_only 原型（命中 $e_proto 处；输出前 400 字节：$(head -c 400 "$W/e_root.out" | tr '\n' ' ')）"
fi
if grep -qE 'm__m1__used[[:space:]]*\(' "$W/e_root.out" \
   || [ "$e_proto" -ge 2 ]; then
    ok "-E root.c6 导入原型（前缀或源短名均可，按声明接口口径）"
else
    bad "-E root.c6 传入原型口径" "既无 m__m1__used 也无 used(...)/proto_only(...)"
fi
absent_markers "$W/e_root.out" "-E root.c6 不含实现体/test/static/初始化器文本" \
    "UNUSED_MARKER_M1_9f3a" "UNUSED_MARKER_M2_7c4b" "UNUSED_MARKER_M3_5a8d" \
    "PROTO_ONLY_BODY_MARKER_M1" "STATIC_HELPER_BODY_MARKER_M1" \
    "m1 module test once" "m2 module test once" "m3 module test once" \
    "marker_global = 9"
e_pc=$(grep -cE '^[[:space:]]*(int[[:space:]]+)?proto_only[[:space:]]*\(' "$W/e_root.out" 2>/dev/null)
e_mc=$(grep -cE 'extern[[:space:]]+(int[[:space:]]+)?marker_global[[:space:]]*;' "$W/e_root.out" 2>/dev/null)
e_usedc=$(grep -cE '^[[:space:]]*(int[[:space:]]+)?used[[:space:]]*\(' "$W/e_root.out" 2>/dev/null)
if [ "$e_pc" = 1 ] && [ "$e_mc" = 1 ] && [ "$e_usedc" = 1 ]; then
    ok "-E root.c6 重复/菱形 import 的声明只展开一次（used=1，proto_only=1，marker_global 声明=1）"
else
    bad "-E root.c6 重复声明去重" "used=$e_usedc proto_only=$e_pc marker_global=$e_mc（应各 1）"
fi

# --- 1b) native -c root.c6：importer .o 只含自己的定义，对导入符号是带前缀 U ---
run_lim_comb "$W/c_root.log" "$C6C" -c -I "$FIX" -o "$W/root.o" "$FIX/root.c6"
cr_rc=$?
if [ "$cr_rc" = 0 ] && [ -f "$W/root.o" ]; then
    ok "-c root.c6 rc=0 且产出 root.o"
else
    bad "-c root.c6" "rc=$cr_rc：$(head -5 "$W/c_root.log" | tr '\n' ' ')"
fi
if [ -f "$W/root.o" ]; then
    no_defined_match "$W/root.o" '^m__m[0-9]+__' \
        "-c root.o 不定义被导入模块的实现符号（m__m*__）"
    no_defined_match "$W/root.o" 'c6test' \
        "-c root.o 不定义模块 c6test 实现符号"
    need_undef "$W/root.o" "-c root.o 对导入函数/全局是带前缀未定义引用" \
        m__m1__used m__m1__bump m__m1__counter m__m1__origin m__m1__marker_global m__m1__Point_area
    absent_markers "$W/root.o" "-c root.o 不含被导入模块的未用实现/test 标记文本" \
        "UNUSED_MARKER_M1_9f3a" "UNUSED_MARKER_M2_7c4b" "UNUSED_MARKER_M3_5a8d" \
        "PROTO_ONLY_BODY_MARKER_M1" "STATIC_HELPER_BODY_MARKER_M1" \
        "m1 module test once" "m2 module test once" "m3 module test once"
fi

# --- 1c) -c 模块 .o：带前缀导出、不含依赖实现、不导出裸短名 ---
run_lim_comb "$W/c_m1.log" "$C6C" -c -I "$FIX" -o "$W/m1.o" "$FIX/m/m1.c6"
c1_rc=$?
if [ "$c1_rc" = 0 ] && [ -f "$W/m1.o" ]; then
    ok "-c m.m1.c6 rc=0 且产出 m1.o"
    need_defined "$W/m1.o" "-c m1.o 带前缀导出 m__m1__used/counter/Point_area/bump" \
        m__m1__used m__m1__counter m__m1__marker_global m__m1__bump m__m1__Point_area
    no_global_match "$W/m1.o" '^(used|unused|proto_only|counter|origin|marker_global|area|Point_area|bump)$' \
        "-c m1.o 不导出裸短名（used/counter/area 等）"
else
    bad "-c m.m1.c6" "rc=$c1_rc：$(head -5 "$W/c_m1.log" | tr '\n' ' ')"
fi

run_lim_comb "$W/c_m2.log" "$C6C" -c -I "$FIX" -o "$W/m2.o" "$FIX/m/m2.c6"
c2_rc=$?
if [ "$c2_rc" = 0 ] && [ -f "$W/m2.o" ]; then
    ok "-c m.m2.c6 rc=0 且产出 m2.o"
    need_defined "$W/m2.o" "-c m2.o 带前缀导出 m__m2__twice/origin_sum" \
        m__m2__twice m__m2__origin_sum
    no_defined_match "$W/m2.o" '^m__m1__' \
        "-c m2.o 不含它 import 的 m.m1 依赖实现"
    no_global_match "$W/m2.o" '^(twice|origin_sum)$' \
        "-c m2.o 不导出裸短名（twice/origin_sum）"
    absent_markers "$W/m2.o" "-c m2.o 不含 m.m1 的未用实现标记" \
        "UNUSED_MARKER_M1_9f3a" "PROTO_ONLY_BODY_MARKER_M1" "STATIC_HELPER_BODY_MARKER_M1"
else
    bad "-c m.m2.c6" "rc=$c2_rc：$(head -5 "$W/c_m2.log" | tr '\n' ' ')"
fi

run_lim_comb "$W/c_m3.log" "$C6C" -c -I "$FIX" -o "$W/m3.o" "$FIX/m/m3.c6"
c3_rc=$?
if [ "$c3_rc" = 0 ] && [ -f "$W/m3.o" ]; then
    ok "-c m.m3.c6 rc=0 且产出 m3.o"
else
    bad "-c m.m3.c6" "rc=$c3_rc：$(head -5 "$W/c_m3.log" | tr '\n' ' ')"
fi

run_lim_comb "$W/c_imp2.log" "$C6C" -c -I "$FIX" -o "$W/imp2.o" "$FIX/imp2.c6"
ci_rc=$?
if [ "$ci_rc" = 0 ] && [ -f "$W/imp2.o" ]; then
    ok "-c imp2.c6 rc=0 且产出 imp2.o"
    no_defined_match "$W/imp2.o" '^m__m1__' "-c imp2.o 只含自己定义，不含 m__m1__ 实现"
    need_undef "$W/imp2.o" "-c imp2.o 引用 m__m1__used/counter 为 U" \
        m__m1__used m__m1__counter
else
    bad "-c imp2.c6" "rc=$ci_rc：$(head -5 "$W/c_imp2.log" | tr '\n' ' ')"
fi

# 多个 importer .o + module .o 一起 cc 链接：无 multiple definition、运行值对。
# 链接用无 test 块的模块副本（-c 下带 test 的模块会合成 test runner 的 main，
# 与 importer 的 main 撞名；test 块的 -test/--single-c 语义由 1e 与 2a 覆盖）。
run_lim_comb "$W/c_cfix_m1.log" "$C6C" -c -I "$CFIX" -o "$W/cfix_m1.o" "$CFIX/m/m1.c6"
run_lim_comb "$W/c_cfix_root.log" "$C6C" -c -I "$CFIX" -o "$W/cfix_root.o" "$CFIX/root.c6"
if [ -f "$W/cfix_m1.o" ] && [ -f "$W/cfix_root.o" ] && [ -f "$W/imp2.o" ]; then
    run_lim_comb "$W/link_objs.log" "$CC" -std=c99 -pthread \
        -o "$W/link_objs.bin" "$W/cfix_root.o" "$W/imp2.o" "$W/cfix_m1.o"
    lo_rc=$?
    if [ "$lo_rc" = 0 ] && [ -x "$W/link_objs.bin" ]; then
        ok "多 importer .o + module .o 链接无 multiple definition"
        run_lim_comb "$W/link_objs.run" "$W/link_objs.bin"
        if [ $? = 0 ]; then
            ok "多 importer .o + module .o 链接产物运行 rc=0"
        else
            bad "多 importer .o + module .o 运行" "$(head -3 "$W/link_objs.run" | tr '\n' ' ')"
        fi
    else
        bad "多 importer .o + module .o 链接" "rc=$lo_rc：$(head -6 "$W/link_objs.log" | tr '\n' ' ')"
    fi
else
    bad "多 importer .o + module .o 链接" "前置 -c 对象缺失"
fi

# --- 1d) 纯 C ABI：tests/abi/module_plain.c + module.c6 分开 -c，两种链接顺序 ---
run_lim_comb "$W/abi_mod.log" "$C6C" -c -o "$W/abi_module.o" "$ROOT/tests/abi/module.c6"
am_rc=$?
if [ "$am_rc" = 0 ] && [ -f "$W/abi_module.o" ]; then
    ok "ABI: c6c -c tests/abi/module.c6 产出 abi_module.o"
    need_defined "$W/abi_module.o" "ABI: module.o 导出带前缀 math__add/counter/Point_area" \
        math__add math__counter math__Point_area
    no_global_match "$W/abi_module.o" '^(add|counter|Point_area)$' \
        "ABI: module.o 不导出裸短名 add/counter/Point_area"
else
    bad "ABI: c6c -c tests/abi/module.c6" "rc=$am_rc：$(head -5 "$W/abi_mod.log" | tr '\n' ' ')"
fi
run_lim_comb "$W/abi_plain.log" "$CC" -std=c99 -pedantic -Wall -Wextra -Werror \
    -c -o "$W/abi_plain.o" "$ROOT/tests/abi/module_plain.c"
ap_rc=$?
if [ "$ap_rc" = 0 ] && [ -f "$W/abi_plain.o" ]; then
    ok "ABI: cc -c tests/abi/module_plain.c 产出 abi_plain.o"
else
    bad "ABI: cc -c module_plain.c" "rc=$ap_rc：$(head -5 "$W/abi_plain.log" | tr '\n' ' ')"
fi
if [ -f "$W/abi_plain.o" ] && [ -f "$W/abi_module.o" ]; then
    for abi_order in 1 2; do
        if [ "$abi_order" = 1 ]; then
            set -- "$W/abi_plain.o" "$W/abi_module.o"
        else
            set -- "$W/abi_module.o" "$W/abi_plain.o"
        fi
        run_lim_comb "$W/abi_link$abi_order.log" "$CC" -std=c99 -pthread \
            -o "$W/abi_bin$abi_order" "$@"
        ab_rc=$?
        if [ "$ab_rc" = 0 ] && [ -x "$W/abi_bin$abi_order" ]; then
            ok "ABI: 分开 -c 后按顺序 $abi_order 链接通过"
            run_lim_comb "$W/abi_run$abi_order.log" "$W/abi_bin$abi_order"
            if [ $? = 0 ]; then
                ok "ABI: 顺序 $abi_order 链接产物运行 rc=0"
            else
                bad "ABI: 顺序 $abi_order 运行" "$(head -3 "$W/abi_run$abi_order.log" | tr '\n' ' ')"
            fi
        else
            bad "ABI: 顺序 $abi_order 链接" "rc=$ab_rc：$(head -6 "$W/abi_link$abi_order.log" | tr '\n' ' ')"
        fi
    done
else
    bad "ABI: 两种顺序链接" "前置对象缺失"
fi

# --- 1e) 原生可执行 / -test：自动补闭包、模块 test 恰一次 ---
run_lim_comb "$W/o_root.log" "$C6C" -I "$FIX" -o "$W/root.bin" "$FIX/root.c6"
or_rc=$?
if [ "$or_rc" = 0 ] && [ -x "$W/root.bin" ]; then
    ok "-o root.c6（只列根自动补闭包）rc=0 且产出可执行"
    run_lim_comb "$W/o_root.run" "$W/root.bin"
    if [ $? = 0 ]; then
        ok "-o root.c6 产物运行 rc=0（三层链/重复/diamond 值对）"
    else
        bad "-o root.c6 运行" "$(head -3 "$W/o_root.run" | tr '\n' ' ')"
    fi
else
    bad "-o root.c6" "rc=$or_rc：$(head -6 "$W/o_root.log" | tr '\n' ' ')"
fi

run_lim_sep "$W/t_root.out" "$W/t_root.err" "$C6C" -I "$FIX" -test "$FIX/root.c6"
tr_rc=$?
tr_p=$(grep -c '^PASS: ' "$W/t_root.out" 2>/dev/null)
tr_p1=$(grep -cx 'PASS: m1 module test once' "$W/t_root.out" 2>/dev/null)
tr_p2=$(grep -cx 'PASS: m2 module test once' "$W/t_root.out" 2>/dev/null)
tr_p3=$(grep -cx 'PASS: m3 module test once' "$W/t_root.out" 2>/dev/null)
tr_tail=$(tail -n 1 "$W/t_root.out" 2>/dev/null)
if [ "$tr_rc" = 0 ] && [ "$tr_p" = 3 ] \
   && [ "$tr_p1" = 1 ] && [ "$tr_p2" = 1 ] && [ "$tr_p3" = 1 ] \
   && [ "$tr_tail" = "3 test(s), 0 failure(s)" ]; then
    ok "-test root.c6 只列根：3 个模块 test 各 PASS 恰一次，统计 3/0"
else
    bad "-test root.c6 只列根" "rc=$tr_rc PASS=$tr_p m1=$tr_p1 m2=$tr_p2 m3=$tr_p3 tail='$tr_tail' 输出：$(cat "$W/t_root.out" 2>/dev/null | tr '\n' ' ')$(head -2 "$W/t_root.err" | tr '\n' ' ')"
fi

run_lim_sep "$W/t_root2.out" "$W/t_root2.err" "$C6C" -I "$FIX" -test \
    "$FIX/root.c6" "$FIX/m/m1.c6" "$FIX/m/m2.c6" "$FIX/m/m3.c6"
tr2_rc=$?
tr2_p=$(grep -c '^PASS: ' "$W/t_root2.out" 2>/dev/null)
tr2_tail=$(tail -n 1 "$W/t_root2.out" 2>/dev/null)
if [ "$tr2_rc" = 0 ] && [ "$tr2_p" = 3 ] \
   && [ "$(grep -cx 'PASS: m1 module test once' "$W/t_root2.out" 2>/dev/null)" = 1 ] \
   && [ "$(grep -cx 'PASS: m2 module test once' "$W/t_root2.out" 2>/dev/null)" = 1 ] \
   && [ "$(grep -cx 'PASS: m3 module test once' "$W/t_root2.out" 2>/dev/null)" = 1 ] \
   && [ "$tr2_tail" = "3 test(s), 0 failure(s)" ]; then
    ok "-test root.c6 + 显式列模块：模块 test 不重复（3/0）"
else
    bad "-test root.c6 + 显式列模块" "rc=$tr2_rc PASS=$tr2_p tail='$tr2_tail'：$(cat "$W/t_root2.out" 2>/dev/null | tr '\n' ' ')$(head -2 "$W/t_root2.err" | tr '\n' ' ')"
fi

# tests/module.c6 只列根时，tests/tu/module.c6 的模块 test 仍恰一次（10 个）
run_lim_sep "$W/t_tm.out" "$W/t_tm.err" "$C6C" -I "$ROOT" -test "$ROOT/tests/module.c6"
tt_rc=$?
tt_mod=$(grep -cx 'PASS: 模块内部照样用短名' "$W/t_tm.out" 2>/dev/null)
tt_p=$(grep -c '^PASS: ' "$W/t_tm.out" 2>/dev/null)
tt_tail=$(tail -n 1 "$W/t_tm.out" 2>/dev/null)
if [ "$tt_rc" = 0 ] && [ "$tt_mod" = 1 ] && [ "$tt_p" = 10 ] \
   && [ "$tt_tail" = "10 test(s), 0 failure(s)" ]; then
    ok "tests/module.c6 只列根 -test：模块内 test 恰一次，10/0"
else
    bad "tests/module.c6 -test" "rc=$tt_rc 模块内 test=$tt_mod PASS=$tt_p tail='$tt_tail'：$(head -2 "$W/t_tm.err" | tr '\n' ' ')"
fi

# --- 1f) 互 import 环：不死循环、结果对、test 各一次 ---
run_lim_comb "$W/cyc_o.log" "$C6C" -I "$FIX" -o "$W/cyc.bin" "$FIX/cyc/root.c6"
co_rc=$?
if [ "$co_rc" = 0 ] && [ -x "$W/cyc.bin" ]; then
    ok "互 import 环 -o rc=0（无死循环）"
    run_lim_comb "$W/cyc_run.log" "$W/cyc.bin"
    if [ $? = 0 ]; then
        ok "互 import 环 -o 产物运行 rc=0"
    else
        bad "互 import 环 -o 运行" "$(head -3 "$W/cyc_run.log" | tr '\n' ' ')"
    fi
else
    bad "互 import 环 -o" "rc=$co_rc（124=超时/死循环）$(head -5 "$W/cyc_o.log" | tr '\n' ' ')"
fi

run_lim_sep "$W/cyc_t.out" "$W/cyc_t.err" "$C6C" -I "$FIX" -test "$FIX/cyc/root.c6"
ct_rc=$?
ct_a=$(grep -cx 'PASS: cyc.a test' "$W/cyc_t.out" 2>/dev/null)
ct_b=$(grep -cx 'PASS: cyc.b test' "$W/cyc_t.out" 2>/dev/null)
ct_tail=$(tail -n 1 "$W/cyc_t.out" 2>/dev/null)
if [ "$ct_rc" = 0 ] && [ "$ct_a" = 1 ] && [ "$ct_b" = 1 ] \
   && [ "$ct_tail" = "2 test(s), 0 failure(s)" ]; then
    ok "互 import 环 -test：两个模块 test 各恰一次，2/0"
else
    bad "互 import 环 -test" "rc=$ct_rc cyc.a=$ct_a cyc.b=$ct_b tail='$ct_tail'：$(head -2 "$W/cyc_t.err" | tr '\n' ' ')"
fi

# --- 1g) 缺源诊断英文文案（-fsyntax-only 与 -E） ---
for miss_mode in fsyntax e; do
    if [ "$miss_mode" = fsyntax ]; then
        run_lim_sep "$W/miss_$miss_mode.out" "$W/miss_$miss_mode.err" \
            "$C6C" -fsyntax-only "$FIX/missing.c6"
    else
        run_lim_sep "$W/miss_$miss_mode.out" "$W/miss_$miss_mode.err" \
            "$C6C" -E "$FIX/missing.c6"
    fi
    m_rc=$?
    if [ "$m_rc" != 0 ] && grep -qF "cannot find module 'nope.missing': expected a file at 'nope/missing.c6'" \
            "$W/miss_$miss_mode.out" "$W/miss_$miss_mode.err"; then
        ok "缺源诊断文案（$miss_mode，非 0 退出）"
    else
        bad "缺源诊断文案（$miss_mode）" "rc=$m_rc：$(cat "$W/miss_$miss_mode.err" "$W/miss_$miss_mode.out" 2>/dev/null | head -4 | tr '\n' ' ')"
    fi
done

# --- 1h) --emit-iface 纯声明 + --use-iface 真正从 .c6i 解析 ---
IFACE="$W/iface"
mkdir -p "$IFACE/m"
run_lim_comb "$W/iface_emit.log" "$C6C" -c --emit-iface="$IFACE/m/m1.c6i" \
    -I "$FIX" -o "$W/m1_iface.o" "$FIX/m/m1.c6"
ie_rc=$?
if [ "$ie_rc" = 0 ] && [ -s "$IFACE/m/m1.c6i" ] \
   && grep -qE 'used[[:space:]]*\(' "$IFACE/m/m1.c6i"; then
    ok "--emit-iface 写出声明式 .c6i（含 used 声明）"
    absent_markers "$IFACE/m/m1.c6i" "--emit-iface 产物无函数体/test/初始化器" \
        "UNUSED_MARKER_M1_9f3a" "PROTO_ONLY_BODY_MARKER_M1" "STATIC_HELPER_BODY_MARKER_M1" \
        "m1 module test once" "marker_global = 9"
else
    bad "--emit-iface" "rc=$ie_rc：$(head -5 "$W/iface_emit.log" | tr '\n' ' ')"
fi

cp "$FIX/sroot.c6" "$FIX/ifroot/root.c6"
run_lim_comb "$W/useif.log" "$C6C" -c --use-iface --iface-dir="$IFACE" \
    -o "$W/sroot_iface.o" "$FIX/ifroot/root.c6"
ui_rc=$?
if [ "$ui_rc" = 0 ] && [ -f "$W/sroot_iface.o" ]; then
    ok "--use-iface 消费者在只有 .c6i（无 .c6 源）时编译 rc=0"
    no_defined_match "$W/sroot_iface.o" '^m__m1__' "--use-iface 消费者 .o 不含模块实现定义"
    need_undef "$W/sroot_iface.o" "--use-iface 消费者 .o 引用 m__m1__used 为 U" \
        m__m1__used m__m1__counter m__m1__marker_global m__m1__Point_area
else
    bad "--use-iface 消费者" "rc=$ui_rc：$(head -6 "$W/useif.log" | tr '\n' ' ')"
fi

# --- 1i) async 纯声明（导入接口 / 跨 TU 重声明）不污染下一条普通方法 ---
# `async T f(...);` 这样的纯声明走不到 pa_func_def 的清零；以前
# PA_ASYNC 只在模块/接口路径清，root 里 import 带来的 async 声明 + 显式
# 重声明之后紧跟普通方法会被误判成 async 方法。这里 root 同时覆盖
# "import 接口带的 async 声明"与"显式重复声明"两种形态。
AFIX="$W/asyncfix"
mkdir -p "$AFIX/m"
cat > "$AFIX/m/amod.c6" <<'EOF'
module m.amod;

struct ABox { int x; };

async int aplus(int x)
{
    return x + 1;
}
EOF
cat > "$AFIX/root.c6" <<'EOF'
import m.amod;

async int aplus(int x);

struct BBox { int y; };

int bump(struct BBox *b)
{
    return b->y + 1;
}

int main(void)
{
    struct BBox b = { 41 };

    if (bump(&b) != 42)
        return 1;
    return 0;
}
EOF
run_lim_comb "$W/async_ok.log" "$C6C" -I "$AFIX" -o "$W/async_ok.bin" "$AFIX/root.c6"
ao_rc=$?
if [ "$ao_rc" = 0 ] && [ -x "$W/async_ok.bin" ]; then
    ok "async 声明（import / 重复声明）后的普通方法编译链接通过"
    run_lim_comb "$W/async_ok.run" "$W/async_ok.bin"
    if [ $? = 0 ]; then
        ok "async 声明后的普通方法运行 rc=0"
    else
        bad "async 声明后的普通方法运行" "$(head -3 "$W/async_ok.run" | tr '\n' ' ')"
    fi
else
    bad "async 声明后的普通方法" "rc=$ao_rc：$(head -5 "$W/async_ok.log" | tr '\n' ' ')"
fi

# 负例：真正的 async 方法仍必须报 'async' functions cannot be methods。
cat > "$AFIX/bad_async_method.c6" <<'EOF'
struct AC { int x; };

async int ac_bad(struct AC *c)
{
    return c->x;
}

int main(void)
{
    return 0;
}
EOF
run_lim_sep "$W/async_bad.out" "$W/async_bad.err" \
    "$C6C" -fsyntax-only "$AFIX/bad_async_method.c6"
ab_rc=$?
if [ "$ab_rc" != 0 ] && grep -qF "'async' functions cannot be methods" "$W/async_bad.err"; then
    ok "真正的 async 方法仍报 'async' functions cannot be methods"
else
    bad "async 方法负例" "rc=$ab_rc：$(head -3 "$W/async_bad.err" "$W/async_bad.out" 2>/dev/null | tr '\n' ' ')"
fi

# ===========================================================================
# 2) C99 --emit-c：单文件一次发射 + 严格 cc 运行；逐文件只带声明
# ===========================================================================
c99_cc_compile_run() {          # <标签> <源.c> <bin>
    ccr_l=$1
    ccr_src=$2
    ccr_bin=$3
    if run_lim_comb "$W/$ccr_l.cc.log" "$CC" -std=c99 -pedantic -Wall -Wextra -Werror \
        -pthread -o "$ccr_bin" "$ccr_src"; then
        ok "$ccr_l: 严格 cc 编译通过"
        run_lim_comb "$W/$ccr_l.run.log" "$ccr_bin"
        if [ $? = 0 ]; then
            ok "$ccr_l: 运行 rc=0"
        else
            bad "$ccr_l: 运行" "$(head -3 "$W/$ccr_l.run.log" | tr '\n' ' ')"
        fi
    else
        bad "$ccr_l: 严格 cc 编译" "rc=$?：$(head -6 "$W/$ccr_l.cc.log" | tr '\n' ' ')"
    fi
}

# --- 2a) --single-c root（重复/diamond/三层链）+ 环 ---
run_lim_comb "$W/c99_root.log" "$C6C" --emit-c --single-c -I "$FIX" \
    --c99-runtime=inline -o "$W/c99_root.c" "$FIX/root.c6"
sr_rc=$?
if [ "$sr_rc" = 0 ] && [ -s "$W/c99_root.c" ]; then
    ok "C99 --single-c root.c6 rc=0 且产物非空"
    m1c=$(count_fixed_file "$W/c99_root.c" "UNUSED_MARKER_M1_9f3a")
    m2c=$(count_fixed_file "$W/c99_root.c" "UNUSED_MARKER_M2_7c4b")
    m3c=$(count_fixed_file "$W/c99_root.c" "UNUSED_MARKER_M3_5a8d")
    p1c=$(count_fixed_file "$W/c99_root.c" "PROTO_ONLY_BODY_MARKER_M1")
    if [ "$m1c" = 1 ] && [ "$m2c" = 1 ] && [ "$m3c" = 1 ] && [ "$p1c" = 1 ]; then
        ok "C99 --single-c root：每个模块实现标记恰一次（m1/m2/m3/proto_only=1）"
    else
        bad "C99 --single-c root 实现只发一次" "m1=$m1c m2=$m2c m3=$m3c proto=$p1c（应各 1）"
    fi
    c99_cc_compile_run "c99_root" "$W/c99_root.c" "$W/c99_root.bin"
else
    bad "C99 --single-c root.c6" "rc=$sr_rc：$(head -5 "$W/c99_root.log" | tr '\n' ' ')"
fi

run_lim_comb "$W/c99_cyc.log" "$C6C" --emit-c --single-c -I "$FIX" \
    --c99-runtime=inline -o "$W/c99_cyc.c" "$FIX/cyc/root.c6"
sc_rc=$?
if [ "$sc_rc" = 0 ] && [ -s "$W/c99_cyc.c" ]; then
    ok "C99 --single-c 环 root rc=0 且产物非空"
    ca=$(count_fixed_file "$W/c99_cyc.c" "UNUSED_MARKER_CYC_A_31e2")
    cb=$(count_fixed_file "$W/c99_cyc.c" "UNUSED_MARKER_CYC_B_47d6")
    if [ "$ca" = 1 ] && [ "$cb" = 1 ]; then
        ok "C99 --single-c 环 root：两个模块实现各恰一次"
    else
        bad "C99 --single-c 环 root 实现只发一次" "cyc.a=$ca cyc.b=$cb（应各 1）"
    fi
    c99_cc_compile_run "c99_cyc" "$W/c99_cyc.c" "$W/c99_cyc.bin"
else
    bad "C99 --single-c 环 root" "rc=$sc_rc：$(head -5 "$W/c99_cyc.log" | tr '\n' ' ')"
fi

# --- 2b) 逐文件 root.c6：只带声明、不增加输出文件、严格 cc -c 过 ---
PF_ROOT="$W/pf_root"
mkdir -p "$PF_ROOT"
run_lim_comb "$W/pf_root.log" "$C6C" --emit-c -I "$FIX" -o "$PF_ROOT/" "$FIX/root.c6"
pfr_rc=$?
if [ "$pfr_rc" = 0 ] && [ -f "$PF_ROOT/root.c" ]; then
    pf_n=$(ls "$PF_ROOT"/*.c 2>/dev/null | wc -l | tr -d ' ')
    if [ "$pf_n" = 1 ] && [ ! -e "$PF_ROOT/m1.c" ] && [ ! -e "$PF_ROOT/m2.c" ] \
       && [ ! -e "$PF_ROOT/m3.c" ]; then
        ok "C99 逐文件 root only：输出文件集合不变（只有 root.c）"
    else
        bad "C99 逐文件 root only 输出文件集合" "*.c 数量=$pf_n，目录：$(ls "$PF_ROOT" 2>/dev/null | tr '\n' ' ')"
    fi
    r_miss=""
    grep -qE 'm__m1__used[[:space:]]*\([^;]*;' "$PF_ROOT/root.c" || r_miss="$r_miss 原型m__m1__used"
    grep -qF 'm__m1__Point' "$PF_ROOT/root.c" || r_miss="$r_miss 类型m__m1__Point"
    grep -qE 'extern[^;]*m__m1__counter' "$PF_ROOT/root.c" || r_miss="$r_miss extern m__m1__counter"
    if [ -z "$r_miss" ]; then
        ok "C99 逐文件 root.c 含带前缀原型/类型/extern"
    else
        bad "C99 逐文件 root.c 声明" "缺:$r_miss"
    fi
    absent_markers "$PF_ROOT/root.c" "C99 逐文件 root.c 不含模块实现体/marker" \
        "UNUSED_MARKER_M1_9f3a" "UNUSED_MARKER_M2_7c4b" "UNUSED_MARKER_M3_5a8d" \
        "PROTO_ONLY_BODY_MARKER_M1" "STATIC_HELPER_BODY_MARKER_M1" \
        "m1 module test once" "m2 module test once" "m3 module test once"
    if strict_cc_compile "$PF_ROOT/root.c" "$W/pf_root_obj.o" "$W/pf_root.cc.log"; then
        ok "C99 逐文件 root.c 严格 cc -std=c99 -pedantic -Wall -Wextra -Werror -c 通过"
    else
        bad "C99 逐文件 root.c 严格 cc -c" "rc=$?：$(head -8 "$W/pf_root.cc.log" | tr '\n' ' ')"
    fi
else
    bad "C99 逐文件 root.c6" "rc=$pfr_rc：$(head -5 "$W/pf_root.log" | tr '\n' ' ')"
fi

# --- 2c) 逐文件 root.c6 + m.m1.c6：严格 cc 链接运行值对（CFIX 无 test 块副本）---
PF_LINK="$W/pf_link"
mkdir -p "$PF_LINK"
run_lim_comb "$W/pf_link.log" "$C6C" --emit-c -I "$CFIX" -o "$PF_LINK/" \
    "$CFIX/root.c6" "$CFIX/m/m1.c6"
pfl_rc=$?
if [ "$pfl_rc" = 0 ] && [ -f "$PF_LINK/root.c" ] && [ -f "$PF_LINK/m1.c" ] \
   && [ ! -e "$PF_LINK/m2.c" ] && [ ! -e "$PF_LINK/m3.c" ]; then
    ok "C99 逐文件 root.c6+m.m1.c6：输出 root.c/m1.c，无额外模块 .c"
    mc=$(count_fixed_files "UNUSED_MARKER_M1_9f3a" "$PF_LINK"/*.c)
    if [ "$mc" = 1 ]; then
        ok "C99 逐文件 root+m1：m.m1 实现只发一次（marker=1）"
    else
        bad "C99 逐文件 root+m1 实现只发一次" "UNUSED_MARKER_M1 出现 $mc 次（应 1）"
    fi
    pf_compile_dir "$PF_LINK" "C99 逐文件 root+m1：产物严格 cc -c 全部通过"
    run_lim_comb "$W/pf_link.link.log" "$CC" -std=c99 -pedantic -Wall -Wextra -Werror \
        -pthread -o "$W/pf_link.bin" $PF_OBJECTS
    pll_rc=$?
    if [ "$pll_rc" = 0 ] && [ -x "$W/pf_link.bin" ]; then
        ok "C99 逐文件 root+m1：链接无重复定义"
        run_lim_comb "$W/pf_link.run.log" "$W/pf_link.bin"
        if [ $? = 0 ]; then
            ok "C99 逐文件 root+m1：链接产物运行 rc=0"
        else
            bad "C99 逐文件 root+m1 运行" "$(head -3 "$W/pf_link.run.log" | tr '\n' ' ')"
        fi
    else
        bad "C99 逐文件 root+m1 链接" "rc=$pll_rc：$(head -8 "$W/pf_link.link.log" | tr '\n' ' ')"
    fi
else
    bad "C99 逐文件 root.c6+m.m1.c6 发射" "rc=$pfl_rc：$(head -5 "$W/pf_link.log" | tr '\n' ' ') 目录：$(ls "$PF_LINK" 2>/dev/null | tr '\n' ' ')"
fi

# --- 2d) 多 root 同 import 逐文件产物链接无重复定义 ---
PF_MULTI="$W/pf_multi"
mkdir -p "$PF_MULTI"
run_lim_comb "$W/pf_multi.log" "$C6C" --emit-c -I "$CFIX" -o "$PF_MULTI/" \
    "$CFIX/pr1.c6" "$CFIX/pr2.c6" "$CFIX/m/m1.c6"
pfm_rc=$?
if [ "$pfm_rc" = 0 ] && [ -f "$PF_MULTI/pr1.c" ] && [ -f "$PF_MULTI/pr2.c" ] \
   && [ -f "$PF_MULTI/m1.c" ]; then
    ok "C99 多 root 同 import：逐文件发射 rc=0（pr1.c/pr2.c/m1.c）"
    mm=$(count_fixed_files "UNUSED_MARKER_M1_9f3a" "$PF_MULTI"/*.c)
    if [ "$mm" = 1 ] \
       && [ "$(count_fixed_file "$PF_MULTI/pr1.c" "UNUSED_MARKER_M1_9f3a")" = 0 ] \
       && [ "$(count_fixed_file "$PF_MULTI/pr2.c" "UNUSED_MARKER_M1_9f3a")" = 0 ]; then
        ok "C99 多 root：m.m1 实现只出现在 m1.c（marker=1），root .c 只带声明"
    else
        bad "C99 多 root 实现只发一次" "总 marker=$mm（应 1）；pr1/pr2 内 marker 应 0"
    fi
    pf_compile_dir "$PF_MULTI" "C99 多 root：逐文件产物严格 cc -c 全部通过"
    run_lim_comb "$W/pf_multi.link.log" "$CC" -std=c99 -pedantic -Wall -Wextra -Werror \
        -pthread -o "$W/pf_multi.bin" $PF_OBJECTS
    pml_rc=$?
    if [ "$pml_rc" = 0 ] && [ -x "$W/pf_multi.bin" ]; then
        ok "C99 多 root 同 import 链接无重复定义"
        run_lim_comb "$W/pf_multi.run.log" "$W/pf_multi.bin"
        if [ $? = 0 ]; then
            ok "C99 多 root 链接产物运行 rc=0"
        else
            bad "C99 多 root 链接产物运行" "$(head -3 "$W/pf_multi.run.log" | tr '\n' ' ')"
        fi
    else
        bad "C99 多 root 链接" "rc=$pml_rc：$(head -8 "$W/pf_multi.link.log" | tr '\n' ' ')"
    fi
else
    bad "C99 多 root 同 import 发射" "rc=$pfm_rc：$(head -5 "$W/pf_multi.log" | tr '\n' ' ') 目录：$(ls "$PF_MULTI" 2>/dev/null | tr '\n' ' ')"
fi

# ===========================================================================
# 3) 合成 import-heavy fixture：结构断言（不依赖 RSS）+ Python wait4 峰值 RSS
# ===========================================================================
BENCH="$W/syn"
mkdir -p "$BENCH/syn"

gen_bench_core() {              # <dir> <k>
    gbc_dir=$1
    gbc_k=$2
    awk -v k="$gbc_k" -v nf=50 '
    BEGIN {
        printf "module syn.core%d;\n", k
        printf "struct S_core%d { int a, b; };\n", k
        printf "typedef struct S_core%d S_core%d;\n", k, k
        printf "enum E_core%d { E_core%d_A, E_core%d_B };\n", k, k, k
        printf "int table_core%d[8] = { 1, 2, 3, 4, 5, 6, 7, 8 };\n", k
        printf "int g_core%d = %d;\n", k, k + 3
        for (j = 0; j < nf; j++) {
            printf "int c%d_%d(int x)\n{\n", k, j
            printf "    int a = x + %d + %d;\n", k, j
            printf "    int b = a * 3 - %d;\n", j
            printf "    for (int q = 0; q < 4; q++)\n        b += q * %d;\n", k + 1
            printf "    if (b < 0)\n        b = -b;\n"
            printf "    int c = b + a;\n    int d = c - a;\n"
            printf "    return d + %d * 2 + %d;\n}\n", j, k % 5
        }
        printf "int c%d_unused_%d(int x)\n{\n", k, k
        printf "    const char *m = \"SYN_UNUSED_CORE_%d\";\n", k
        printf "    int a = x + %d;\n", k
        printf "    for (int q = 0; q < 3; q++)\n        a += q;\n"
        printf "    return m != 0 ? a : x;\n}\n"
        printf "int c%d_sum(int x)\n{\n    int t = x;\n", k
        for (j = 0; j < nf; j++)
            printf "    t += c%d_%d(x);\n", k, j
        printf "    return t + g_core%d + table_core%d[0];\n}\n", k, k
        printf "test \"syn core %d\" {\n    if (c%d_sum(1) < 0)\n        return 1;\n}\n", k, k
    }' > "$gbc_dir/syn/core$gbc_k.c6"
}

gen_bench_leaf() {              # <dir> <i>
    gbl_dir=$1
    gbl_i=$2
    awk -v i="$gbl_i" -v nf=50 '
    BEGIN {
        printf "module syn.mod%02d;\n", i
        for (q = 0; q < 10; q++) {
            c = (i * 3 + q) % 12
            printf "import syn.core%d;\n", c
            if (q == 0) c0 = c
        }
        printf "struct S_mod%d { int a, b; };\n", i
        printf "int g_mod%d = %d;\n", i, i + 5
        for (j = 0; j < nf; j++) {
            printf "int f%d_%d(int x)\n{\n", i, j
            printf "    int a = x + %d + %d;\n", i, j
            printf "    int b = a * 3 - %d;\n", j
            printf "    for (int q = 0; q < 4; q++)\n        b += q * %d;\n", i + 1
            printf "    if (b < 0)\n        b = -b;\n"
            printf "    int c = b + a;\n    int d = c - a;\n"
            printf "    return d + %d * 2 + %d;\n}\n", j, i % 5
        }
        printf "int f%d_unused_%d(int x)\n{\n", i, i
        printf "    const char *m = \"SYN_UNUSED_MOD_%02d\";\n", i
        printf "    int a = x + %d;\n", i
        printf "    for (int q = 0; q < 3; q++)\n        a += q;\n"
        printf "    return m != 0 ? a : x;\n}\n"
        printf "int f%d_sum(int x)\n{\n    int t = x;\n", i
        for (j = 0; j < nf; j++)
            printf "    t += f%d_%d(x);\n", i, j
        printf "    t += c%d_sum(x);\n", c0
        printf "    return t + g_mod%d;\n}\n", i
        printf "test \"syn mod %d\" {\n    if (f%d_sum(1) < 0)\n        return 1;\n}\n", i, i
    }' > "$gbl_dir/syn/mod$(printf '%02d' "$gbl_i").c6"
}

gen_bench_root() {              # <dir> <r>
    gbr_dir=$1
    gbr_r=$2
    awk -v r="$gbr_r" '
    BEGIN {
        if (r == 0) {
            for (m = 0; m < 48; m++) printf "import syn.mod%02d;\n", m
            for (k = 0; k < 12; k++) printf "import syn.core%d;\n", k
        } else {
            for (k = 0; k < 30; k++) {
                m = (r * 7 + k) % 48
                mods[k] = m
                printf "import syn.mod%02d;\n", m
            }
            for (k = 0; k < 4; k++) {
                c = (r + k) % 12
                printf "import syn.core%d;\n", c
            }
        }
        printf "int main(void)\n{\n    int total = 0;\n"
        if (r == 0) {
            for (m = 0; m < 48; m++) printf "    total += f%d_sum(1);\n", m
        } else {
            for (k = 0; k < 30; k++) printf "    total += f%d_sum(1);\n", mods[k]
        }
        printf "    return total > 0 ? 0 : 1;\n}\n"
    }' > "$gbr_dir/root$gbr_r.c6"
}

bi=0
while [ "$bi" -lt 12 ]; do
    gen_bench_core "$BENCH" "$bi"
    bi=$((bi + 1))
done
bi=0
while [ "$bi" -lt 48 ]; do
    gen_bench_leaf "$BENCH" "$bi"
    bi=$((bi + 1))
done
bi=0
while [ "$bi" -lt 8 ]; do
    gen_bench_root "$BENCH" "$bi"
    bi=$((bi + 1))
done

# --- 3a) synthetic -c 结构断言 ---
run_lim_comb "$W/syn_mod.log" "$C6C" -c -I "$BENCH" -o "$W/syn_mod00.o" "$BENCH/syn/mod00.c6"
sm_rc=$?
if [ "$sm_rc" = 0 ] && [ -f "$W/syn_mod00.o" ]; then
    ok "synthetic -c syn/mod00.c6 rc=0"
    need_defined "$W/syn_mod00.o" "synthetic mod00.o 带前缀导出自己的 f0_0/f0_sum" \
        syn__mod00__f0_0 syn__mod00__f0_sum
    no_defined_match "$W/syn_mod00.o" '^(syn__core[0-9]+__|c[0-9]+_)' \
        "synthetic mod00.o 不含被 import 的 core 实现符号"
    absent_markers "$W/syn_mod00.o" "synthetic mod00.o 不含依赖模块的未用实现 marker" \
        "SYN_UNUSED_CORE_"
else
    bad "synthetic -c syn/mod00.c6" "rc=$sm_rc：$(head -5 "$W/syn_mod.log" | tr '\n' ' ')"
fi

run_lim_comb "$W/syn_root.log" "$C6C" -c -I "$BENCH" -o "$W/syn_root0.o" "$BENCH/root0.c6"
sr0_rc=$?
if [ "$sr0_rc" = 0 ] && [ -f "$W/syn_root0.o" ]; then
    ok "synthetic -c root0.c6 rc=0"
    no_defined_match "$W/syn_root0.o" '^syn__' \
        "synthetic root0.o 不定义任何导入模块实现符号（syn__*）"
    need_undef "$W/syn_root0.o" "synthetic root0.o 对导入函数是带前缀 U" \
        syn__mod00__f0_sum syn__mod47__f47_sum
    absent_markers "$W/syn_root0.o" "synthetic root0.o 不含被导入模块的未用实现 marker 文本" \
        "SYN_UNUSED_MOD_" "SYN_UNUSED_CORE_"
else
    bad "synthetic -c root0.c6" "rc=$sr0_rc：$(head -5 "$W/syn_root.log" | tr '\n' ' ')"
fi

# --- 3b) Python wait4 峰值 RSS ---
if [ "$HAVE_PY" = 1 ]; then
    WAIT4PY="$W/wait4.py"
    cat > "$WAIT4PY" <<'PYEOF'
import os
import sys
import time

out = sys.argv[1]
err = sys.argv[2]
cmd = sys.argv[3:]
t0 = time.monotonic()
pid = os.fork()
if pid == 0:
    try:
        fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644)
        os.dup2(fd, 1)
        fd2 = os.open(err, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644)
        os.dup2(fd2, 2)
        os.execvp(cmd[0], cmd)
    except BaseException:
        os._exit(127)
_, st, ru = os.wait4(pid, 0)
if os.WIFEXITED(st):
    rc = os.WEXITSTATUS(st)
elif os.WIFSIGNALED(st):
    rc = -os.WTERMSIG(st)
else:
    rc = -1
print("%d %d %.3f" % (rc, ru.ru_maxrss, time.monotonic() - t0))
PYEOF

    wait4_run() {               # <out> <err> <result> <cmd...>
        w4_out=$1
        w4_err=$2
        w4_res=$3
        shift 3
        if [ "$HAVE_TIMEOUT" = 1 ]; then
            timeout -k 5 "$TMO" "$PY" "$WAIT4PY" "$w4_out" "$w4_err" "$@" \
                >"$w4_res" 2>"$w4_res.pyerr"
        else
            "$PY" "$WAIT4PY" "$w4_out" "$w4_err" "$@" \
                >"$w4_res" 2>"$w4_res.pyerr"
        fi
        return $?
    }

    ALL_BENCH=""
    for bf in "$BENCH"/root*.c6 "$BENCH"/syn/*.c6; do
        ALL_BENCH="$ALL_BENCH $bf"
    done
    # shellcheck disable=SC2086
    wait4_run "$W/bt.out" "$W/bt.err" "$W/bt.res" "$C6C" -test -I "$BENCH" $ALL_BENCH
    bt_pyrc=$?
    bt_rc=$(awk 'NR==1{print $1}' "$W/bt.res" 2>/dev/null)
    bt_rss=$(awk 'NR==1{print $2}' "$W/bt.res" 2>/dev/null)
    bt_wall=$(awk 'NR==1{print $3}' "$W/bt.res" 2>/dev/null)
    bt_tail=$(tail -n 1 "$W/bt.out" 2>/dev/null)
    bt_pass=$(grep -c '^PASS: ' "$W/bt.out" 2>/dev/null)
    if [ "$bt_pyrc" = 0 ] && [ "$bt_rc" = 0 ] && [ "$bt_pass" = 60 ] \
       && [ "$bt_tail" = "60 test(s), 0 failure(s)" ]; then
        ok "RSS bench: c6c -test root*.c6 syn/*.c6 运行 rc=0，60 个模块 test 恰一次"
    else
        bad "RSS bench -test 运行" "pyrc=$bt_pyrc rc=${bt_rc:-?} PASS=${bt_pass:-?} tail='$bt_tail'：$(head -3 "$W/bt.err" 2>/dev/null | tr '\n' ' ')$(sed -n '1,2p' "$W/bt.res.pyerr" 2>/dev/null | tr '\n' ' ')"
    fi
    if [ -n "$bt_rss" ] && [ "$bt_rss" -le "$RSS_TEST_MAX" ]; then
        ok "RSS bench: 多 TU -test 峰值 RSS ${bt_rss} KiB <= 上限 ${RSS_TEST_MAX} KiB（旧实现 340616 KiB；耗时 ${bt_wall}s）"
    else
        bad "RSS bench: 多 TU -test 峰值 RSS" "实测 ${bt_rss:-?} KiB > 上限 ${RSS_TEST_MAX} KiB（旧实现 340616 KiB；耗时 ${bt_wall:-?}s）"
    fi
    if [ -n "$bt_wall" ] && awk -v t="$bt_wall" 'BEGIN { exit !(t < 5.0) }'; then
        ok "RSS bench: 多 TU -test 耗时 ${bt_wall}s < 5s"
    else
        bad "RSS bench: 多 TU -test 耗时" "${bt_wall:-?}s >= 5s"
    fi

    wait4_run "$W/be.out" "$W/be.err" "$W/be.res" "$C6C" -I "$BENCH" \
        -o "$W/bench_app" "$BENCH/root0.c6"
    be_pyrc=$?
    be_rc=$(awk 'NR==1{print $1}' "$W/be.res" 2>/dev/null)
    be_rss=$(awk 'NR==1{print $2}' "$W/be.res" 2>/dev/null)
    be_wall=$(awk 'NR==1{print $3}' "$W/be.res" 2>/dev/null)
    if [ "$be_pyrc" = 0 ] && [ "$be_rc" = 0 ] && [ -x "$W/bench_app" ]; then
        run_lim_comb "$W/be.run" "$W/bench_app"
        if [ $? = 0 ]; then
            ok "RSS bench: c6c -o root0.c6（自动补 60 模块）rc=0 且运行 rc=0"
        else
            bad "RSS bench -o 运行" "$(head -3 "$W/be.run" | tr '\n' ' ')"
        fi
    else
        bad "RSS bench -o root0.c6" "pyrc=$be_pyrc rc=${be_rc:-?}：$(head -3 "$W/be.err" 2>/dev/null | tr '\n' ' ')$(sed -n '1,2p' "$W/be.res.pyerr" 2>/dev/null | tr '\n' ' ')"
    fi
    if [ -n "$be_rss" ] && [ "$be_rss" -le "$RSS_EXE_MAX" ]; then
        ok "RSS bench: -o root0.c6 峰值 RSS ${be_rss} KiB <= 上限 ${RSS_EXE_MAX} KiB（旧实现 59400 KiB；耗时 ${be_wall}s）"
    else
        bad "RSS bench: -o root0.c6 峰值 RSS" "实测 ${be_rss:-?} KiB > 上限 ${RSS_EXE_MAX} KiB（旧实现 59400 KiB；耗时 ${be_wall:-?}s）"
    fi
    if [ -n "$be_wall" ] && awk -v t="$be_wall" 'BEGIN { exit !(t < 5.0) }'; then
        ok "RSS bench: -o root0.c6 耗时 ${be_wall}s < 5s"
    else
        bad "RSS bench: -o root0.c6 耗时" "${be_wall:-?}s >= 5s"
    fi
else
    skip "RSS bench（缺 python3，未做 wait4 峰值 RSS 实测）" "装 python3 后重跑；synthetic -c 结构断言已独立跑过"
fi

echo "import-module: 通过 $pass / 失败 $fail / 跳过 $skipc"
[ "$fail" -eq 0 ] || exit 1
exit 0
