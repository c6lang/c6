#!/bin/sh
# 三后端同一套用例（验收第 1 条）：同一份 C 源，native 后端和 C99 后端
# 各编一遍，比**标准输出 + 退出码**，不是只看"编过了"。
#
# C99 后端出的是 C 源文件，还要过一遍宿主 cc——这是它和 native 后端的
# 本质区别：native 直出 ELF，C99 出可移植的 C。
set -u

# 脚本自己定位（这样从仓库根 `bash c6c/tests/c99-diff.sh` 与从 c6c/ 目录跑都行；
# c99test target 注入的是绝对 C6C/CORPUS，这一组默认值只在手工跑时生效）。
HERE=$(cd "$(dirname "$0")" && pwd)
C6C=${C6C:-$HERE/../build/c6c}
CC=${CC:-gcc}
CORPUS=${CORPUS:-$HERE/c}
# 后端开关 + 「程序/旗子/扩展名/编译口径」表都在 emit-backend.inc 里（唯一取值处）。
[ -f "$HERE/emit-backend.inc" ] || { echo "c6c: 缺少后端取值表 $HERE/emit-backend.inc" >&2; exit 1; }
. "$HERE/emit-backend.inc"
# legacy（默认）**不打印任何东西**，输出与本轮之前逐字节相同；只有切到别的后端
# 才多一行标注，方便把切换日的红名单读成"哪个后端跑出来的"。
[ "$C6_EMIT_BACKEND" = legacy ] || \
    echo "c6c: C6_EMIT_BACKEND=$C6_EMIT_BACKEND → $EMIT_PROG $EMIT_FLAGS（宿主 cc $EMIT_CC_C99DIFF）"
# 上限（秒）：TMO 管"编一遍"（c6c / 宿主 cc），RUN_TMO 管"跑一下"。
# 一条用例卡死不该把整轮验收挂住；`timeout -k` 保证不理 SIGTERM 的也收得掉。
TMO=${TMO:-120}
RUN_TMO=${RUN_TMO:-60}
TMP=${TMPDIR:-/tmp}/c6c-c99diff.$$
mkdir -p "$TMP" || exit 1
trap 'rm -rf "$TMP"' EXIT

ok=0
bad=0
skip=0
badlist=""
# 阶段 F 门槛 3（docs/design/c99-legacy-removal.md §6.5 门槛 3 + 门槛 4）：
# 「不支持」必须是**登记过的**，不能靠测试红来表态。登记表在
# `tests/c99-out-of-scope.txt`（第二张表），口径也写在那张表的头部：
# **只有旧后端在同一把尺子上也过不了的条目才有资格进表**，新后端真缺口一律留红
# （本轮实测下来：清单里生效行 0 条，ast 红的 11 条全是新后端缺口，含 invlpg /
# ltr_clflush —— 旧后端靠丢弃用户 asm 恰好跑对，属反向账，见清单门槛 4②）。
#
# 要不要读这张表由 emit-backend.inc 的 EMIT_READ_OOS 决定（取值处：文件头无条件默认 0，
# 只有 ast 分支覆盖成 1）。这里再写 `${EMIT_READ_OOS:-0}` 兜底，防的是「脚本已改、inc
# 还没跟上」的合入窗口：CI 走 dash 且本脚本 `set -u`，裸引用会直接死在
# `EMIT_READ_OOS: parameter not set`（实测：/bin/sh -c 'set -u; [ "$X" = 1 ]' ⇒ rc=2）。
# legacy（ctest 的 c99test 走的就是它）⇒ `oos` 保持空串，循环里那段判断整条短路，
# 连清单文件都不 open，判定与输出与加这张表之前逐字节相同。
oos=""
[ "${EMIT_READ_OOS:-0}" = 1 ] && oos=${OOS:-$HERE/c99-out-of-scope.txt}
if [ -n "$oos" ] && [ ! -f "$oos" ]; then
    echo "c6c: 警告：登记清单不存在（$oos），本轮没有任何「跳过（登记）」" >&2
fi
ooslist=""
: >"$TMP/c99-oos.txt"
# 只有 native 后端能跑的用例（`native-only.txt` 一行一个文件名）：
# 目前是 `__thread`——C99/LLVM 后端还没发"构造函数里调 c6c_tls_setup()"那条，
# 跑起来会踩空 %fs 基址。等三后端都支持了就把这个文件删掉。
for f in "$CORPUS"/*.c; do
    name=$(basename "$f" .c)
    if [ -f "$CORPUS/native-only.txt" ] && grep -qx "$name" "$CORPUS/native-only.txt"; then
        continue
    fi
    # 登记过的「设计上不支持 / 旧后端同样做不到」条目：计入 `跳过`，不计入 `不一致`。
    # `[ -n "$oos" ]` 让 legacy 分支整条短路（见上面的 oos 赋值）。命中条件是
    # 「行首就是用例名」，所以清单里的注释行（`#` 开头）永远不会命中。
    if [ -n "$oos" ] && grep -E -q "^$name([[:space:]]|\$)" "$oos" 2>/dev/null; then
        skip=$((skip + 1))
        ooslist="$ooslist $name"
        grep -E "^$name([[:space:]]|\$)" "$oos" | head -1 |
            sed "s|^$name[[:space:]]*|       登记 $name ← |" >>"$TMP/c99-oos.txt"
        continue
    fi
    # 仅编译用例（`/* compile-only */`，通常没有 main）：比不了"标准输出 + 退出码"，
    # 和 llvm-diff.sh 一样如实跳过（run.sh 那边会按 -fsyntax-only 单独验）。
    if grep -q 'compile-only' "$f"; then
        skip=$((skip + 1))
        continue
    fi
    if ! timeout -k 5 "$TMO" "$C6C" "$f" -o "$TMP/$name.n" >"$TMP/$name.nlog" 2>&1; then
        bad=$((bad + 1)); badlist="$badlist $name(native-cc)"; continue
    fi
    # 发射口径全部来自 emit-backend.inc（EMIT_PROG / EMIT_FLAGS / EMIT_C_EXT /
    # EMIT_CC_C99DIFF）。legacy 分支展开后与本轮之前的命令行逐字节相同。
    if ! timeout -k 5 "$TMO" "$EMIT_PROG" $EMIT_FLAGS "$f" -o "$TMP/$name.$EMIT_C_EXT" >"$TMP/$name.clog" 2>&1; then
        bad=$((bad + 1)); badlist="$badlist $name(c99-emit)"; continue
    fi
    if ! timeout -k 5 "$TMO" "$CC" $EMIT_CC_C99DIFF -o "$TMP/$name.cx" "$TMP/$name.$EMIT_C_EXT" >>"$TMP/$name.clog" 2>&1; then
        bad=$((bad + 1)); badlist="$badlist $name(c99-cc)"; continue
    fi
    timeout -k 5 "$RUN_TMO" "$TMP/$name.n" >"$TMP/$name.nout" 2>&1; nrc=$?
    timeout -k 5 "$RUN_TMO" "$TMP/$name.cx" >"$TMP/$name.cout" 2>&1; crc=$?
    if [ "$nrc" -ne "$crc" ]; then
        bad=$((bad + 1)); badlist="$badlist $name(rc $nrc!=$crc)"; continue
    fi
    if ! cmp -s "$TMP/$name.nout" "$TMP/$name.cout"; then
        bad=$((bad + 1)); badlist="$badlist $name(out)"; continue
    fi
    ok=$((ok + 1))
done

echo "c6c: C99 后端 vs native 后端（$CORPUS）：一致 $ok / 不一致 $bad / 跳过 $skip"
# `跳过` 的构成说清楚（**只有 ast 会走到**：legacy 的 ooslist 恒为空）。
# 少了这一段，「跳过 3」和「跳过 1 + 2 条登记」在记分板上长得一模一样。
if [ -n "$ooslist" ]; then
    echo "c6c: 跳过里有登记条目（$(basename "$oos")，仅 $C6_EMIT_BACKEND）：$ooslist"
    cat "$TMP/c99-oos.txt"
fi
if [ "$bad" -ne 0 ]; then
    echo "c6c: 不一致项：$badlist"
    exit 1
fi
