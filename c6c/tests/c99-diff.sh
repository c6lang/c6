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
# 账面（批次 16 `7abd858` + 摘行 `fec5cb3` 之后实测）—— 现在**只剩 5 条**，全部是
# 内核内联汇编：`btc_bitops` / `cmpxchg16b` / `mmio_readasm` / `xadd_btsimm` /
# `xchg_matching`，卡在文本后端（asmout）没实现那些操作数形式（"m" 内存输入、
# "0" 数字匹配约束、固定寄存器、@cc 条件码输出、立即数 bts/btr/btc），与 TLS 无关。
# 原第 6 条 `tls_atomic` 的豁免行**已摘**：新后端（`C6_EMIT_BACKEND=ast`）从 `7abd858`
# 起真发 `__thread`，产物 run rc=33 与 native 逐字节一致、严格口径 0 告警。
# 反向账（摘行的理由，必须留着）：旧后端 `--emit-c` 产物里 `grep -c '__thread'` = **0**，
# TLS 变量声明整段丢弃，靠单线程用例恰好同 rc 才过的尺（`c6c/src/header.c6:1386` 还硬拒
# TLS 出头）⇒ 旧后端不是「做不到」，是「丢得干净」；新后端是第一个真发 `__thread` 的
# 文本后端。拼写纪律：产物只发 `__thread` —— `_Thread_local` / `_Atomic` / `_Alignof`
# 在宿主口径 `cc -std=c99 -pedantic -Wall -Wextra -Werror` 下被 gcc 直接拒（实测）。
# 命中这里是整条 `continue`、连 `跳过` 都不计 ⇒ 可比集 104 = 110 条语料 − 5 条 asm 豁免
# − 1 条 compile-only（`builtin_memcpy`）；实测 legacy 一致 104 / 不一致 0 / 跳过 1，
# ast 一致 103 / 不一致 1 / 跳过 1（不一致只有 `cleanup_attr`）。
# 等文本后端补齐上面那些操作数形式，就把这个文件删掉。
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
