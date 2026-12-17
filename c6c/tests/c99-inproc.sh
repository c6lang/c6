#!/bin/sh
# c99-inproc.sh —— 批 2 的回归钉：默认 `c6c --emit-c --single-c` 必须与
# `c6c99 --emit-c99 --single-c --c99-runtime=inline` **逐字节**相同。
#
# 为什么是「逐字节」而不是「都编得过 / 都跑出同样 stdout」：下一批要把默认路由
# 从旧后端切到进程内新后端（`c6c/tests/emit-backend.inc` 的 ast 分支换成 `$C6C
# --emit-c-ast`），换的正是**产物文本本身**。只要两边有任何一个字节不同，切默认
# 那天所有吃 `--emit-c` 产物的门禁（c99test / unitcheck / testflag / outflag /
# emitheader）就会一起变账，而「两边都跑对」看不见这件事——差一个空格、差一条
# `#include` 的顺序、差一趟 runtime helper 的取舍，都是同一件事。所以这里的判据
# 只有 `cmp`，没有第二把尺子。
#
# 覆盖：
#   1) 语料 `tests/c/*.c` 全量（当前 113 份）：两边 rc 相同 + 产物逐字节相同；
#   2) `examples/*.c6` 里两边都能发射的一批（17 份，走 import 闭包那条路，
#      -I 仓库根）：同样逐字节；
#   3) 「两边同败」的钉（async_demo / fn_lit_demo）：rc 相同，且**谁都不许写半截
#      产物**——严格失败是 c6c99 的既有契约，进程内入口必须一起继承；
#   4) 批 2 的默认路由钉（三条）：
#      a. 带 bogus `C6_C99` 时 `--emit-c-ast` 照样成功 ⇒ 它没走 fork/exec 转交；
#      b. 带 bogus `C6_C99` 时 `--emit-c99` 照样失败 ⇒ 转交那条路仍在；
#      c. 同一份输入 `--emit-c --single-c` 的产物 == `--emit-c-ast` 的产物，
#         钉住默认路由已经真正切到进程内 AST。
#   5) `-o 目录` 退 2 且不写产物（本入口只有合并模式）。
#
# 跑法（工作目录随意；target ctest-c6c = `c6c/tests/run.sh` 会在末尾兜底调用它，
# 所以 `--target fast` / `check-all-c6c` / `ctest -L c6c` 都会跑到，不会没人跑）：
#   sh c6c/tests/c99-inproc.sh
#   C6C=/abs/c6c C6C99=/abs/c6c99 sh c6c/tests/c99-inproc.sh
#   EX_ONLY=1 sh c6c/tests/c99-inproc.sh        # 只跑 examples 那一段
# 退出码：0 = 全绿；1 = 有红（差异数）；2 = 环境不对（缺二进制 / 旗子不存在）。
#
# 硬约束（本会话踩过的假绿）：
#   * `--emit-c` / `--emit-c99` / `--emit-c-ast` 一律**显式 -o 到临时目录**，
#     不带 -o 会往当前目录写 `a.c` / 覆写被跟踪的 `a.out`。
#   * dash 兼容 + `set -u` ⇒ 所有计数器与状态变量**无条件初始化**。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
C6C=${C6C:-$HERE/../build/c6c}
# c6c99 与 c6c 同目录（emit-backend.inc 同一口径）；显式 C6C99 可覆盖。
C6C99=${C6C99:-$(dirname "$C6C")/c6c99}
CORPUS=${CORPUS:-$HERE/c}
ROOT=${ROOT:-$HERE/../..}
TMO=${TMO:-120}
EX_ONLY=${EX_ONLY:-0}

if [ ! -x "$C6C" ]; then
    echo "c99-inproc: 找不到可执行的 c6c：$C6C（先 cmake --build build）" >&2
    exit 2
fi
if [ ! -x "$C6C99" ]; then
    echo "c99-inproc: 找不到可执行的 c6c99：$C6C99（先 cmake --build build --target c6c99）" >&2
    exit 2
fi
# 防「测的是旧二进制」：旗子不在 --help 里就是这棵树没接线（或 build/ 里是上一批
# 的残留产物），此时后面的对拍全是假的，直接 rc2。
if ! "$C6C" --help 2>&1 | grep -q -- '--emit-c-ast'; then
    echo "c99-inproc: $C6C 不带 --emit-c-ast（先 rm -f c6c/build/c6c 再 cmake --build build）" >&2
    exit 2
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/c6c-inproc.XXXXXX") || exit 2
trap 'rm -rf "$W"' EXIT

# --- 计数器：全部无条件初始化（dash + set -u，裸引用会直接死） ---
same=0
bytes=0
rcd=0
same_ex=0
bytes_ex=0
rcd_ex=0
bothfail=0
halffit=0
pin=0
pink=0
difflist=""

bad() {
    printf 'FAIL %s\n' "$1"
}

# parity <标签> <输入> <include 根>：默认 --emit-c 与独立 c6c99 对拍。
# 两边都跑、比 rc、比产物字节；任一边没产物就按「没有可比」计红（不许静默算过）。
parity() {
    tag=$1
    f=$2
    a="$W/$tag.a.c"
    b="$W/$tag.b.c"
    if ! timeout -k 5 "$TMO" "$C6C" --emit-c --single-c -I "$3" --c99-runtime=inline \
            -o "$a" "$f" >"$W/$tag.a.log" 2>&1; then
        arc=1
    else
        arc=0
    fi
    if ! timeout -k 5 "$TMO" "$C6C99" --emit-c99 --single-c -I "$3" \
            --c99-runtime=inline -o "$b" "$f" >"$W/$tag.b.log" 2>&1; then
        brc=1
    else
        brc=0
    fi
    if [ "$arc" != "$brc" ]; then
        rcd=$((rcd + 1))
        difflist="$difflist $tag(rc)"
        bad "$tag：退出码不同（进程内 $arc vs c6c99 $brc）"
        return
    fi
    if [ "$arc" != 0 ]; then
        # 两边同败：只钉 rc 一致（发射失败是已知账，见 c99-out-of-scope.txt），
        # 但半截产物不许有——严格失败是 c6c99 的契约。
        if [ -f "$a" ] || [ -f "$b" ]; then
            halffit=$((halffit + 1))
            bad "$tag：发射失败却写了产物（进程内或 c6c99 不严格）"
        fi
        return
    fi
    if cmp -s "$a" "$b"; then
        same=$((same + 1))
    else
        bytes=$((bytes + 1))
        difflist="$difflist $tag(bytes)"
        bad "$tag：产物字节不同（进程内 $(wc -c <"$a") vs c6c99 $(wc -c <"$b")）"
    fi
}

# 1) 语料全量（113 份 .c，-I 语料目录 = c99-diff.sh 的 ast 口径）
if [ "$EX_ONLY" != 1 ]; then
    for f in "$CORPUS"/*.c; do
        n=$(basename "$f" .c)
        parity "$n" "$f" "$CORPUS"
    done
    echo "c6c: 语料 tests/c 逐字节对拍：相同 $same / 字节差异 $bytes / rc 差异 $rcd"
fi

# 2) examples（带 import 闭包 + 预处理，-I 仓库根）。写死名单而不是通配：
#    通配会让「新后端今天发射不了的例子」从账面上消失，钉就虚了。
for n in err_demo foreach_demo foreach_iter_demo fstr_demo slice_demo \
         try_demo tuple_demo typename_demo stdtext stdstruct stdhash \
         stdalgo stdnum stdops stdclean stdsys stdtime; do
    [ -f "$ROOT/examples/$n.c6" ] || { bad "examples/$n.c6 不存在"; pink=$((pink + 1)); continue; }
    same0=$same
    parity "ex-$n" "$ROOT/examples/$n.c6" "$ROOT"
    [ "$same" = "$same0" ] || same_ex=$((same_ex + 1))
done
echo "c6c: examples 逐字节对拍：相同 $same_ex / 其余计入上面总数"

# 3) 两边同败 + 不写半截产物
for n in async_demo fn_lit_demo; do
    f=$ROOT/examples/$n.c6
    [ -f "$f" ] || continue
    same0=$same
    parity "fail-$n" "$f" "$ROOT"
    if [ "$same" = "$same0" ]; then
        bothfail=$((bothfail + 1))
    else
        bad "fail-$n：这一条本该两边同败，却出现差异"
    fi
done
echo "c6c: 两边同败（且都不写产物）：$bothfail"

# 4) 默认路由没被本批切走的三条钉
bogus="$W/probe.c"
if C6_C99=/nonexistent/c6c99 timeout -k 5 "$TMO" "$C6C" --emit-c-ast \
        -o "$bogus.ast" "$CORPUS/fib.c" >"$W/pin-a.log" 2>&1 && [ -s "$bogus.ast" ]; then
    pin=$((pin + 1))
else
    pink=$((pink + 1)); bad "钉 a：--emit-c-ast 依赖 C6_C99（说明它转交了，不是进程内）"
fi
if C6_C99=/nonexistent/c6c99 "$C6C" --emit-c99 --single-c \
        -o "$bogus.t" "$CORPUS/fib.c" >"$W/pin-b.log" 2>&1; then
    pink=$((pink + 1)); bad "钉 b：--emit-c99 在 bogus C6_C99 下竟然成功（转交路径被动过）"
else
    pin=$((pin + 1))
fi
"$C6C" --emit-c --single-c -o "$bogus.default" "$CORPUS/fib.c" >"$W/pin-c.log" 2>&1
if [ -s "$bogus.default" ] && [ -s "$bogus.ast" ] && cmp -s "$bogus.default" "$bogus.ast"; then
    pin=$((pin + 1))
else
    pink=$((pink + 1)); bad "钉 c：--emit-c --single-c 的产物与 --emit-c-ast 不同（默认路由没切到 AST）"
fi
# 5) -o 目录：本入口只写单个合并文件
if "$C6C" --emit-c-ast -o "$W/" "$CORPUS/fib.c" >"$W/pin-d.log" 2>&1; then
    pink=$((pink + 1)); bad "钉 d：-o 目录竟然退 0"
elif [ -f "$W/fib.c" ]; then
    pink=$((pink + 1)); bad "钉 d：-o 目录失败却写了文件"
else
    pin=$((pin + 1))
fi
echo "c6c: 默认路由钉（进程内不转交 / --emit-c99 仍转交 / --emit-c --single-c == --emit-c-ast / -o 目录拒）：$pin/4"

# 6) N1 locator 接线：同一份带 import 闭包的失败语料，两边 未支持构造 的
#    (path,line,col) 多重集合排序后必须逐条相等；不比本就不同的命令名前缀。
coord_bad=0
coord_src="$ROOT/examples/stdasync5.c6"
"$C6C" --emit-c-ast -I "$ROOT" -o "$W/coord-inproc.c" "$coord_src" \
    >"$W/coord-inproc.log" 2>&1 || :
"$C6C99" --emit-c99 --single-c -I "$ROOT" -o "$W/coord-c99.c" "$coord_src" \
    >"$W/coord-c99.log" 2>&1 || :
for side in inproc c99; do
    sed '/未支持构造/s/^c6c: --emit-c-ast: //' "$W/coord-$side.log" |
    sed -n 's/^\(.*:[0-9][0-9]*:[0-9][0-9]*\): error:.*/\1/p' |
        sort >"$W/coord-$side.sorted"
    ncoord=$(wc -l <"$W/coord-$side.sorted")
    if [ "$ncoord" -lt 2 ]; then
        coord_bad=$((coord_bad + 1))
        bad "坐标钉：$side 只抽到 $ncoord 条坐标（至少 2 条，不能拿空集充数）"
    fi
done
if ! cmp -s "$W/coord-inproc.sorted" "$W/coord-c99.sorted"; then
    coord_bad=$((coord_bad + 1))
    bad "坐标钉：进程内与 c6c99 的排序坐标集合不同"
    diff -u "$W/coord-c99.sorted" "$W/coord-inproc.sorted" || :
fi
if [ "$coord_bad" -eq 0 ]; then
    echo "c6c: 未支持构造坐标集合相等：ok $(wc -l <"$W/coord-inproc.sorted") 条"
else
    pink=$((pink + coord_bad))
fi

if [ "$pink" -ne 0 ] || [ "$bytes" -ne 0 ] || [ "$rcd" -ne 0 ] || [ "$halffit" -ne 0 ]; then
    echo "c6c: --emit-c 对拍有红：字节差异 $bytes / rc 差异 $rcd / 半截产物 $halffit / 路由钉失败 $pink"
    echo "c6c: 差异清单：$difflist"
    exit 1
fi
echo "c6c: --emit-c --single-c 进程内入口与 c6c99 --single-c 逐字节一致（相同 $((same + 0)) 份，差异 0 条）"
exit 0
