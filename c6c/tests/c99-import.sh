#!/bin/sh
# c6c/tests/c99-import.sh —— 真语料 import 闭包门禁（批次 L0-import 的第 3 门）。
#
# 这把尺子量的是**一件事**：`c6c --emit-c --single-c -I <根> <只列根模块>` 沿
# import 递归补齐闭包之后，宿主 cc 编译产物时 `unknown type name` 必须为 **0**。
# 为什么拿它当尺子（而不是「总 error 数」）：跨模块类型只要定义与引用**分了家**
# （定义按引用方前缀发、或干脆没把被导入模块的定义带进产物），报的就是
# `unknown type name 'std__text__str__Str'` 这一类 —— 它恰好是 import 的账。
# 而总 error 数里曾混着被依赖模块**自身**的缺陷（`std/text/str.c6` 单发曾有 43 条
# `subscripted value ...`，与 import 无关），拿总数当判据会把两笔账算成一笔，
# 既会假红（补好 import 后总数仍 >0）也会假绿（总数降了但 unknown 没归零）。
# C2 修复后这条残余已清零；判据仍保留「按分节归节、与单发逐条比」的分账口径。
#
# 所以这里的判据是三条，缺一不可：
#   1) unknown type name == 0（import 尺子，硬门）；
#   2) 闭包真补上了（产物分节 `/* ===== <路径> ===== */` 里必须出现依赖模块，
#      否则「0 unknown」可能只是碰巧没引用到跨模块类型）；
#   3) **残余 error 集 == 各依赖模块单独发射的残余集**：把每条 error 按它落在
#      哪个模块的分节里归给那个模块，再与该模块自己当根单独发射时同一分节的
#      error 集合逐条比（函数名 + 消息文本，不比行号）。合进来的产物不许新增任何
#      一条 error，也不许吞掉任何一条 —— 这条同时兜住「总数」不该变。
#
# 用法（工作目录随意，脚本自己按 ROOT 定位；产物一律显式 -o 到临时目录）：
#   sh c6c/tests/c99-import.sh
#   C6C=/abs/c6c CC=cc sh c6c/tests/c99-import.sh
# 退出码：0 = 全绿；1 = 有红；2 = 环境不对（缺 c6c / 缺 cc / 缺语料）。
#
# 已注册为 ctest target（cmake/C6CCheck.cmake 的 c99import，进 fast / check-all-c6c）；
# 也可手工直接跑这一条（几分钟以内）。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C=${C6C:-$ROOT/c6c/build/c6c}
CC=${CC:-cc}
# 宿主编译口径：`-w -c` —— 只编不链（依赖模块单独发射时没有 main），
# 并把 unknown type name 之外的噪声压掉，但**不**压 error（-w 不动 error）。
CCFLAGS="-std=c99 -w -c"
# 卡死上限：import 递归一旦被改成无脑递归就是死循环，卡住比报错更糟。
TMO=${TMO:-60}

if [ ! -x "$C6C" ]; then
    echo "c99-import: 找不到可执行的 c6c：$C6C（先 cmake --build build --target c6c）" >&2
    exit 2
fi
if ! command -v "$CC" >/dev/null 2>&1; then
    echo "c99-import: 没有宿主编译器 $CC" >&2
    exit 2
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-import.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT

pass=0
fail=0
# 这些是「每轮都会重新赋值」的状态变量：在 set -u 下必须**无条件初始化**，
# 否则第一条分支没走到就裸引用 → dash 直接 `parameter not set` 假绿（本会话踩过两次）。
UNK=0
ERC=9
CNT=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

# --- 发射：只列根模块，依赖靠 import 闭包 ---
# emit <输出 .c> <-I 目录> <根模块源文件>   ；置 EMITRC / EMITERRN
EMITRC=9
EMITERRN=0
emit() {
    e_out=$1
    e_inc=$2
    e_src=$3
    EMITRC=9
    EMITERRN=0
    rm -f "$e_out"
    timeout "$TMO" "$C6C" --emit-c --single-c -I "$e_inc" --c99-runtime=inline \
        -o "$e_out" "$e_src" >"$e_out.emit.log" 2>&1
    EMITRC=$?
    EMITERRN=$(grep -c '找不到源文件' "$e_out.emit.log")
    return 0
}

# --- 宿主编译 ---
# ccprod <产物 .c>  ；置 CCCRC（编译退出码），error 行在 <产物>.cc
CCCRC=9
ccprod() {
    c_c=$1
    CCCRC=9
    "$CC" $CCFLAGS "$c_c" -o "$c_c.o" >"$c_c.cc" 2>&1
    CCCRC=$?
    return 0
}

# --- 分节与 error 归节 ---
# sections <产物 .c> <-I 根前缀>   每行输出一个「模块相对路径」
sections() {
    awk -v BP="$2" '
        function norm(p,   k) {
            k = length(BP)
            if (BP != "" && substr(p, 1, k) == BP) p = substr(p, k + 1)
            sub(/^\.\//, "", p)
            return p
        }
        /^\/\* ===== / { s = $0; sub(/^\/\* ===== /, "", s); sub(/ ===== \*\/$/, "", s); print norm(s) }
    ' "$1"
}

# errkeys <产物 .c> <cc 日志> <-I 根前缀>   每行「模块<TAB>函数<TAB>消息」（按分节归节）
errkeys() {
    awk -v BP="$3" '
        function norm(p,   k) {
            k = length(BP)
            if (BP != "" && substr(p, 1, k) == BP) p = substr(p, k + 1)
            sub(/^\.\//, "", p)
            return p
        }
        FNR == NR {
            if ($0 ~ /^\/\* ===== /) {
                s = $0
                sub(/^\/\* ===== /, "", s); sub(/ ===== \*\/$/, "", s)
                n++; L[n] = FNR; S[n] = norm(s)
            }
            next
        }
        /^In function / {
            f = $0
            sub(/^In function /, "", f)
            gsub(/^[^A-Za-z0-9_]+/, "", f); gsub(/[^A-Za-z0-9_]+$/, "", f)
            pfun = f
            next
        }
        /: error: / {
            # 行号取「倒数第三段」：cc 的是 <路径>:<行>:<列>: —— 路径里带冒号也不能错位
            m = split($1, a, ":"); ln = a[m - 2] + 0
            owner = "(prologue)"
            for (i = 1; i <= n; i++) if (L[i] <= ln) owner = S[i]
            msg = $0; sub(/^.*: error: /, "", msg)
            fn = pfun; if (fn == "") fn = "(toplevel)"
            print owner "\t" fn "\t" msg
        }
    ' "$1" "$2" | sort
}

# --- 真语料（L0 四份 + 一份多依赖的 bag）---
STD_ROOTS="std/core/mem.c6 std/core/err.c6 std/container/heap.c6 \
std/encoding/base64.c6 std/container/bag.c6"
# 人造链：两模块 + 三层 + 环形（放临时目录，不落仓库）
ART="$W/art"
mkdir -p "$ART/imp" "$ART/c3" "$ART/pkg" "$ART/lost"
cat >"$ART/imp/m2.c6" <<'EOF'
module m2;

typedef long word;

struct Point {
    int x;
    int y;
};

word word_of(word a, word b)
{
    return a * 100 + b;
}

int dist2(struct Point p)
{
    return p.x * p.x + p.y * p.y;
}
EOF
cat >"$ART/imp/m1.c6" <<'EOF'
#include <stdio.h>
module m1;
import m2;

int total(struct Point a, struct Point b)
{
    return a.x + b.x + a.y + b.y;
}

int main(void)
{
    struct Point p = { 1, 2 };
    struct Point q = { 3, 4 };
    int t = total(p, q);
    long w = (long)word_of(2, 3);

    printf("imp2 %d %ld\n", t, w);
    return t == 10 && w == 203 ? 0 : 1;
}
EOF
cat >"$ART/c3/leaf.c6" <<'EOF'
module c3.leaf;

int leafv(int x)
{
    return x * 3;
}
EOF
cat >"$ART/c3/mid.c6" <<'EOF'
module c3.mid;
import c3.leaf;

int midv(int x)
{
    return leafv(x) + 100;
}
EOF
cat >"$ART/c3/root.c6" <<'EOF'
#include <stdio.h>
module c3.root;
import c3.mid;

int main(void)
{
    int v = midv(4);

    printf("chain3 %d\n", v);
    return v == 112 ? 0 : 1;
}
EOF
cat >"$ART/pkg/a.c6" <<'EOF'
module pkg.a;
import pkg.b;

int a_step(int x)
{
    if (x <= 0)
        return 0;
    return 1 + b_step(x - 1);
}
EOF
cat >"$ART/pkg/b.c6" <<'EOF'
module pkg.b;
import pkg.a;

int b_step(int x)
{
    if (x <= 0)
        return 0;
    return 1 + a_step(x - 1);
}
EOF
cat >"$ART/pkg/root.c6" <<'EOF'
#include <stdio.h>
import pkg.a;
import pkg.b;

int main(void)
{
    int n = a_step(6);
    int m = b_step(4);

    printf("ring %d %d\n", n, m);
    return n == 6 && m == 4 ? 0 : 1;
}
EOF
cat >"$ART/lost/l0.c6" <<'EOF'
#include <stdio.h>
module l0;
import nosuch.mod;

int kept(void)
{
    return 41;
}

int main(void)
{
    printf("lost %d\n", kept());
    return kept() == 41 ? 0 : 1;
}
EOF

# --- 每条根模块跑一遍三门 ---
# gate <标签> <-I 目录> <根源文件> <分节前缀> <期望闭包（空格分隔，可空）>
gate() {
    g_label=$1
    g_inc=$2
    g_src=$3
    g_bp=$4
    g_want=$5
    g_c="$W/$g_label.c"

    emit "$g_c" "$g_inc" "$g_src"
    if [ "$EMITRC" != 0 ] || [ ! -s "$g_c" ]; then
        bad "$g_label 发射" "rc=$EMITRC（124=超时即死循环）$(head -1 "$g_c.emit.log")"
        return 1
    fi
    ok "$g_label 只列根模块发射 rc=0 且产物非空（告警 $EMITERRN 条）"

    # 门 2：闭包真补上了
    g_secs=$(sections "$g_c" "$g_bp")
    if [ -z "$g_secs" ]; then
        bad "$g_label 产物没有分节标记" "看不出闭包补齐了哪些模块"
        return 1
    fi
    for gw in $g_want; do
        if ! printf '%s\n' "$g_secs" | grep -qxF "$gw"; then
            bad "$g_label import 闭包没补齐" "分节里没有 $gw（现有：$(printf '%s ' $g_secs)）"
            return 1
        fi
    done
    CNT=$(printf '%s\n' "$g_secs" | wc -l)
    ok "$g_label 闭包含 $CNT 个模块（要求出现：${g_want:-无}）"

    # 门 1：unknown type name 必须为 0（这就是 import 的尺子）
    ccprod "$g_c"
    UNK=$(grep -c 'unknown type name' "$g_c.cc")
    if [ "$UNK" != 0 ]; then
        bad "$g_label unknown type name != 0" "得 $UNK：$(grep -m1 'unknown type name' "$g_c.cc")"
        return 1
    fi
    ok "$g_label unknown type name = 0（宿主 cc $CCFLAGS；总 error $(grep -c ': error:' "$g_c.cc") 条）"

    # 门 3：残余 error 按分节归节后，必须与「该模块自己当根单独发射」的同一分节逐条相同
    g_keys=$(errkeys "$g_c" "$g_c.cc" "$g_bp")
    for gm in $g_secs; do
        g_ms="$ART/$gm"
        if [ -f "$g_inc/$gm" ]; then
            g_ms="$g_inc/$gm"
        elif [ -f "$ROOT/$gm" ]; then
            g_ms="$ROOT/$gm"
        fi
        if [ ! -f "$g_ms" ]; then
            bad "$g_label 分节里的模块找不到源，无法单发对照" "$gm"
            return 1
        fi
        emit "$W/single_$(basename "$gm").c" "$g_inc" "$g_ms"
        if [ "$EMITRC" != 0 ] || [ ! -s "$W/single_$(basename "$gm").c" ]; then
            bad "$g_label 依赖模块单发失败" "$gm rc=$EMITRC"
            return 1
        fi
        ccprod "$W/single_$(basename "$gm").c"
        # 按分节取该模块的残余（tab 分隔，用 awk 而不是把 tab 写进 grep 模式）
        g_us=$(errkeys "$W/single_$(basename "$gm").c" \
            "$W/single_$(basename "$gm").c.cc" "$g_bp" | awk -v m="$gm" -F'\t' '$1 == m')
        g_them=$(printf '%s\n' "$g_keys" | awk -v m="$gm" -F'\t' '$1 == m')
        if [ "$g_us" != "$g_them" ]; then
            printf '%s\n' "$g_them" >"$W/diff_merged.txt"
            printf '%s\n' "$g_us" >"$W/diff_single.txt"
            bad "$g_label 残余 error 集与单发不等（$gm）" \
                "合包 $(grep -c . "$W/diff_merged.txt") 条 / 单发 $(grep -c . "$W/diff_single.txt") 条；第一处差异：$(diff -u "$W/diff_merged.txt" "$W/diff_single.txt" | sed -n '3,4p' | tr '\n' ' ')"
            return 1
        fi
    done
    ok "$g_label 残余 error 集 == 各依赖模块单发的残余集（按分节归节逐条比）"
    return 0
}

echo "== 真语料（std 里的 L0 四份 + 一份多依赖的 bag）=="
for r in $STD_ROOTS; do
    if [ ! -f "$ROOT/$r" ]; then
        bad "语料缺失 $r" "$ROOT/$r 不存在"
        continue
    fi
    gate "std_$(basename "$r" .c6)" "$ROOT" "$ROOT/$r" "$ROOT/" ""
done
# bag 的账要单独钉清楚：C2 修复后残余已清零——本体那一节与 `std/text/str.c6`
# 分节都是 0 条，合包里没有任何 error 落在 import 头上，也不再是被依赖模块的账。
bag_own=$(errkeys "$W/std_bag.c" "$W/std_bag.c.cc" "$ROOT/" | awk -F'\t' '$1 == "std/container/bag.c6"' | grep -c .)
bag_str=$(errkeys "$W/std_bag.c" "$W/std_bag.c.cc" "$ROOT/" | awk -F'\t' '$1 == "std/text/str.c6"' | grep -c .)
bag_tot=$(grep -c ': error:' "$W/std_bag.c.cc")
if [ "$bag_own" = 0 ] && [ "$bag_str" = 0 ] && [ "$bag_tot" = 0 ]; then
    ok "std_bag 残余 0 条（bag 本体 0 / str 分节 0 / 总数 0；import 闭包无新增 error）"
else
    bad "std_bag 的残余应为 0（C2 后已清零，不许回潮）" \
        "总数 $bag_tot / bag 本体 $bag_own / str 分节 $bag_str"
fi

echo "== 人造链（两模块 / 三层 / 环形 / 缺源）=="
gate "art_two 两模块_m1_m2" "$ART/imp" "$ART/imp/m1.c6" "$ART/imp/" "m2.c6"
gate "art_chain 三层_c3_root_mid_leaf" "$ART" "$ART/c3/root.c6" "$ART/" \
    "c3/mid.c6 c3/leaf.c6"
gate "art_ring 环形_pkg_a_pkg_b" "$ART" "$ART/pkg/root.c6" "$ART/" \
    "pkg/a.c6 pkg/b.c6"
gate "art_lost import_缺源_nosuch_mod" "$ART/lost" "$ART/lost/l0.c6" "$ART/lost/" ""
if [ "$EMITRC" = 0 ] && [ "$EMITERRN" = 1 ]; then
    ok "art_lost 缺源「响亮告警」恰好 1 条（rc 仍是 0，按 import 只带声明出片）"
else
    bad "art_lost 缺源的告警与 rc 语义" "rc=$EMITRC 告警=$EMITERRN（应为 0 / 1）"
fi

echo "c99-import: $pass 通过 / $fail 失败"
[ "$fail" -eq 0 ] || exit 1
exit 0
