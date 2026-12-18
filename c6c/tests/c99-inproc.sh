#!/bin/sh
# c99-inproc.sh —— public c6c --emit-c 的单侧自证，不再以独立 c6c99 为 oracle。
#
# 固定覆盖：
#   1) tests/c/*.c 恰好 113 份 + 写死名单 examples/*.c6 恰好 17 份：逐份 rc=0
#      且产物非空，普通语料不接受「同败」或静默跳过；
#   2) async_demo / fn_lit_demo 恰好 2 份指定失败：rc 非零、诊断匹配、无半截产物；
#   3) 现役路由钉 4/4：public 进程内成功、旧旗子与旧别名拒绝（rc2/未知选项，
#      含 public/内层 --emit-c99-single 与内层 --emit-c99）、public single == --emit-c-ast、
#      内部目录拒绝；
#   4) stdasync5 import 闭包的 20 条未支持构造坐标，ROOT 规范化并排序后与
#      golden 多重集合逐条相等；显式反钉 (buf)、临时缓冲路径与失败产物。
#
# 跑法（工作目录随意；c6c/tests/run.sh 末尾也调用本脚本）：
#   sh c6c/tests/c99-inproc.sh
#   C6C=/abs/c6c sh c6c/tests/c99-inproc.sh
# 退出码：0 = 全绿；1 = 有红；2 = 环境不对（缺二进制 / 旗子 / 语料数不对）。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
C6C=${C6C:-$HERE/../build/c6c}
CORPUS=${CORPUS:-$HERE/c}
ROOT=${ROOT:-$HERE/../..}
TMO=${TMO:-120}

if [ ! -x "$C6C" ]; then
    echo "c99-inproc: 找不到可执行的 c6c：$C6C（先 cmake --build build）" >&2
    exit 2
fi
# 防「测的是旧二进制」：路由钉需要这个现役内部测试旗子。
if ! "$C6C" --help 2>&1 | grep -q -- '--emit-c-ast'; then
    echo "c99-inproc: $C6C 不带 --emit-c-ast（先重建 c6c）" >&2
    exit 2
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-inproc.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT

success_ok=0
success_bad=0
expected_ok=0
expected_bad=0
pin=0
pin_bad=0
coord_bad=0
bad() { printf 'FAIL %s\n' "$1"; }

# 每份普通语料都是独立硬断言：rc0 与 -s 缺一不可。
emit_success() {
    s_tag=$1
    s_src=$2
    s_inc=$3
    s_out="$W/$s_tag.c"
    s_log="$W/$s_tag.log"
    rm -f "$s_out"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c -I "$s_inc" \
        --c99-runtime=inline -o "$s_out" "$s_src" >"$s_log" 2>&1
    s_rc=$?
    if [ "$s_rc" -eq 0 ] && [ -s "$s_out" ]; then
        success_ok=$((success_ok + 1))
    else
        success_bad=$((success_bad + 1))
        bad "$s_tag：普通语料应成功且产物非空（rc=$s_rc，$(sed -n '1p' "$s_log")）"
    fi
}

# 固定 113 份 tests/c：先钉集合大小，再逐份跑，不能靠通配缩账。
set -- "$CORPUS"/*.c
if [ "$#" -ne 113 ] || [ ! -f "$1" ]; then
    echo "c99-inproc: tests/c 应恰好 113 份，实际 $#（CORPUS=$CORPUS）" >&2
    exit 2
fi
for f in "$CORPUS"/*.c; do
    n=$(basename "$f" .c)
    emit_success "c-$n" "$f" "$CORPUS"
done

# 固定 17 份 examples：写死名单，新增不能静默发射的示例不会让旧覆盖消失。
for n in err_demo foreach_demo foreach_iter_demo fstr_demo slice_demo \
         try_demo tuple_demo typename_demo stdtext stdstruct stdhash \
         stdalgo stdnum stdops stdclean stdsys stdtime; do
    f="$ROOT/examples/$n.c6"
    if [ ! -f "$f" ]; then
        success_bad=$((success_bad + 1))
        bad "examples/$n.c6 不存在（固定 17 份语料缺一份就是红）"
        continue
    fi
    emit_success "ex-$n" "$f" "$ROOT"
done
echo "c6c: public 单侧自证：$success_ok 成功/$success_bad 失败（固定 tests/c 113 + examples 17 = 130；逐份 rc0 + 产物非空）"

# 两份指定失败各自钉 rc、诊断与原子失败，绝不计入普通语料成功数。
for n in async_demo fn_lit_demo; do
    f="$ROOT/examples/$n.c6"
    out="$W/fail-$n.c"
    log="$W/fail-$n.log"
    rm -f "$out"
    timeout -k 5 "$TMO" "$C6C" --emit-c --single-c -I "$ROOT" \
        --c99-runtime=inline -o "$out" "$f" >"$log" 2>&1
    rc=$?
    case "$n" in
    async_demo)
        diag_ok=0
        grep -q '未支持构造: async function' "$log" \
            && grep -q '未支持构造: AE_AWAIT' "$log" && diag_ok=1
        ;;
    fn_lit_demo)
        diag_ok=0
        grep -q '未支持构造: closure assigned to plain function pointer (ABI not wired)' \
            "$log" && diag_ok=1
        ;;
    esac
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ "$diag_ok" -eq 1 ] && [ ! -e "$out" ]; then
        expected_ok=$((expected_ok + 1))
    else
        expected_bad=$((expected_bad + 1))
        bad "$n：指定失败应 rc 非零、诊断匹配且无半截产物（rc=$rc diag=$diag_ok artifact=$([ -e "$out" ] && echo yes || echo no)）"
    fi
done
echo "c6c: 指定失败：$expected_ok/2（async_demo / fn_lit_demo；rc 非零 + 预期诊断 + 无半截产物）"

# 路由钉 a：public 单文件入口在进程内成功并写出非空产物。
bogus="$W/probe.c"
if timeout -k 5 "$TMO" "$C6C" --emit-c --single-c \
        -o "$bogus.ast" "$CORPUS/fib.c" >"$W/pin-a.log" 2>&1 && [ -s "$bogus.ast" ]; then
    pin=$((pin + 1))
else
    pin_bad=$((pin_bad + 1)); bad "钉 a：public --emit-c --single-c 进程内发射失败"
fi
# 路由钉 b：旧转交旗子与旧别名都必须按未知选项退 2 且不写产物。
# 各条分别钉 public 外层与直接调用 stdemitc 的内层，不共享同一条命令；
# 最后一条钉内层不再把旧名 --emit-c99 当同义模式收下（7e）。
rm -f "$bogus.t" "$bogus.public-single" "$bogus.internal-single" \
    "$bogus.internal-c99"
"$C6C" --emit-c99 --single-c -o "$bogus.t" "$CORPUS/fib.c" >"$W/pin-b.log" 2>&1
rc=$?
"$C6C" --emit-c --emit-c99-single -o "$bogus.public-single" "$CORPUS/fib.c" \
    >"$W/pin-b-public-single.log" 2>&1
public_single_rc=$?
"$C6C" --emit-c-ast --emit-c99-single -o "$bogus.internal-single" "$CORPUS/fib.c" \
    >"$W/pin-b-internal-single.log" 2>&1
internal_single_rc=$?
"$C6C" --emit-c-ast --emit-c99 -o "$bogus.internal-c99" "$CORPUS/fib.c" \
    >"$W/pin-b-internal-c99.log" 2>&1
internal_c99_rc=$?
if [ "$rc" -eq 2 ] && grep -q '未知选项' "$W/pin-b.log" \
        && grep -q -- '--emit-c99' "$W/pin-b.log" && [ ! -e "$bogus.t" ] \
        && [ "$public_single_rc" -eq 2 ] \
        && grep -q '未知选项' "$W/pin-b-public-single.log" \
        && grep -q -- '--emit-c99-single' "$W/pin-b-public-single.log" \
        && [ ! -e "$bogus.public-single" ] \
        && [ "$internal_single_rc" -eq 2 ] \
        && grep -q '未知选项' "$W/pin-b-internal-single.log" \
        && grep -q -- '--emit-c99-single' "$W/pin-b-internal-single.log" \
        && [ ! -e "$bogus.internal-single" ] \
        && [ "$internal_c99_rc" -eq 2 ] \
        && grep -q '未知选项' "$W/pin-b-internal-c99.log" \
        && grep -q -- '--emit-c99' "$W/pin-b-internal-c99.log" \
        && [ ! -e "$bogus.internal-c99" ]; then
    pin=$((pin + 1))
else
    pin_bad=$((pin_bad + 1)); bad "钉 b：旧旗子/旧别名应双层按未知选项退 2 且不写产物（rc=$rc public=$public_single_rc internal=$internal_single_rc internal-c99=$internal_c99_rc）"
fi
# 路由钉 c：public 默认与内部 AST 入口同产物；这只是现役路由钉，不算语料新增覆盖。
"$C6C" --emit-c --single-c -o "$bogus.default" "$CORPUS/fib.c" >"$W/pin-c.log" 2>&1
"$C6C" --emit-c-ast -o "$bogus.internal" "$CORPUS/fib.c" >>"$W/pin-c.log" 2>&1
if [ -s "$bogus.default" ] && [ -s "$bogus.internal" ] && cmp -s "$bogus.default" "$bogus.internal"; then
    pin=$((pin + 1))
else
    pin_bad=$((pin_bad + 1)); bad "钉 c：--emit-c --single-c 的产物与 --emit-c-ast 不同"
fi
# 路由钉 d：--emit-c-ast 只有合并模式，目录参数退 2 且不写产物。
if "$C6C" --emit-c-ast -o "$W/" "$CORPUS/fib.c" >"$W/pin-d.log" 2>&1; then
    pin_bad=$((pin_bad + 1)); bad "钉 d：-o 目录竟然退 0"
elif [ -f "$W/fib.c" ]; then
    pin_bad=$((pin_bad + 1)); bad "钉 d：-o 目录失败却写了文件"
else
    pin=$((pin + 1))
fi
echo "c6c: 默认路由钉（public 成功 / 旧旗子与旧别名双层拒绝 / public == 内部 / 内部目录拒）：$pin/4"

# 20 条真实 golden 坐标（sub-097 的 std/async 四文件多重集合，已按 LC_ALL=C 排序）。
cat >"$W/coord.golden" <<'EOF'
std/async/abench.c6:242:9
std/async/abench.c6:51:11
std/async/abench.c6:57:11
std/async/abench.c6:63:22
std/async/abudget.c6:45:11
std/async/abudget.c6:50:11
std/async/abudget.c6:57:21
std/async/acancel.c6:123:11
std/async/aio.c6:107:11
std/async/aio.c6:118:20
std/async/aio.c6:141:11
std/async/aio.c6:145:33
std/async/aio.c6:46:11
std/async/aio.c6:52:22
std/async/aio.c6:56:11
std/async/aio.c6:63:22
std/async/aio.c6:70:11
std/async/aio.c6:78:20
std/async/aio.c6:89:11
std/async/aio.c6:97:20
EOF
coord_src="$ROOT/examples/stdasync5.c6"
rm -f "$W/coord.c"
"$C6C" --emit-c-ast -I "$ROOT" -o "$W/coord.c" "$coord_src" \
    >"$W/coord.log" 2>&1
coord_rc=$?
sed '/未支持构造/s/^c6c: --emit-c-ast: //' "$W/coord.log" |
    sed -n 's/^\(.*:[0-9][0-9]*:[0-9][0-9]*\): error:.*/\1/p' |
    awk -v root="$ROOT" '{ if (index($0, root "/") == 1) $0=substr($0, length(root) + 2); print }' |
    LC_ALL=C sort >"$W/coord.actual"
coord_n=$(wc -l <"$W/coord.actual")
if [ "$coord_rc" -eq 0 ] || [ "$coord_rc" -eq 124 ]; then
    coord_bad=$((coord_bad + 1)); bad "坐标钉：stdasync5 应响亮失败（rc=$coord_rc）"
fi
if [ -e "$W/coord.c" ]; then
    coord_bad=$((coord_bad + 1)); bad "坐标钉：失败却写了 coord.c"
fi
if [ "$coord_n" -ne 20 ]; then
    coord_bad=$((coord_bad + 1)); bad "坐标钉：抽到 $coord_n 条，固定应为 20"
fi
if grep '未支持构造' "$W/coord.log" | grep -E '\(buf\)|<buffer>|\(buffer\)' >/dev/null \
    || grep '未支持构造' "$W/coord.log" | grep -F "$W" >/dev/null; then
    coord_bad=$((coord_bad + 1)); bad "坐标钉：诊断漏出 (buf) 或临时缓冲路径"
fi
if ! cmp -s "$W/coord.golden" "$W/coord.actual"; then
    coord_bad=$((coord_bad + 1)); bad "坐标钉：ROOT 规范化后的 20 条多重集合与 golden 不同"
    diff -u "$W/coord.golden" "$W/coord.actual" || :
fi
if [ "$coord_bad" -eq 0 ]; then
    echo "c6c: golden 坐标多重集合：20/20（ROOT 规范化；aio/abench/abudget/acancel；无 (buf)/缓冲坐标/失败产物）"
else
    echo "c6c: golden 坐标多重集合：FAIL（实际 $coord_n 条，错误 $coord_bad 项）"
fi

if [ "$success_bad" -ne 0 ] || [ "$expected_bad" -ne 0 ] \
    || [ "$pin_bad" -ne 0 ] || [ "$coord_bad" -ne 0 ] \
    || [ "$success_ok" -ne 130 ] || [ "$expected_ok" -ne 2 ] || [ "$pin" -ne 4 ]; then
    echo "c6c: 单侧自证有红：普通失败 $success_bad / 指定失败错误 $expected_bad / 路由错误 $pin_bad / 坐标错误 $coord_bad"
    exit 1
fi
echo "c6c: --emit-c 单侧自证全绿：130 成功 + 2 指定失败 + 4 路由钉 + 20 golden 坐标"
exit 0
