# emit-backend.inc —— C99 文本后端的唯一取值处（source 本文件，别再各写一份旗子名）。
#
# 五条消费 `--emit-c` 的门禁脚本都从这里取「用哪个程序、哪个旗子、产物扩展名、
# 宿主编译口径、硬编码诊断文本、要不要读「不支持登记表」」：
#
#   c6c/tests/c99-diff.sh      真消费产物（native vs C99 差分，文本后端唯一门禁）
#   tests/unit/run.sh          真消费产物（unit 用例 `backends=` 里的 c99 分支）
#   c6c/tests/out-flag.sh      `-o` 路径语义：旗子名 + 硬编码中文诊断文本
#   c6c/tests/emit-header.sh   互斥断言里的旗子名
#   c6c/tests/test-flag.sh     互斥断言里的旗子名
#
# 取值（阶段 F「切默认」= 只改这一个环境变量，或把下面 legacy 那一列换成 ast）：
#
#   C6_EMIT_BACKEND=legacy（默认）  旧 IR 后端：`c6c --emit-c`
#                                  —— 本轮之前全部门禁的实际口径，输出逐字节不变。
#   C6_EMIT_BACKEND=ast            新 AST 后端：`c6c99 --emit-c99 --single-c`
#                                  （单文件模式 helper 内联进同一个 .c，不引外部头）
#
# 切到 ast 时要一并注意的坑（都写在 docs/design/c99-legacy-removal.md）：
#   * §8 坑 2 —— `--emit-c99` 在 parse_args **之前**就 fork/exec 转交给 c6c99，
#     c6c 侧的互斥/路径校验对它一条都不生效；out-flag/test-flag/emit-header 里
#     凡是「断言 c6c 的 mode 机」的条目都因此只属于 legacy（脚本里已标 LEGACY-ONLY）。
#   * §8 坑 3 —— `-o 目录` 的语义两条路不同（legacy 拒绝不存在的目录，ast mkdir -p）。
#
# 口径对齐说明：两张编译口径列在 legacy / ast 两个分支里**故意保持相同**
# （都是现在 legacy 实际用的那把尺子）。这样 `C6_EMIT_BACKEND=ast` 跑出来的
# 差距就是**纯后端差距**，能和 legacy 的记分板对得上。阶段 F 若要收紧
# （docs/design/c99-legacy-removal.md §2.1 建议的 `-std=c99 -O2 -pedantic
# -Wall -Wextra -Werror`），只改 ast 分支里那两行，不会波及 legacy。

# 后端选择：默认 legacy（本轮零变化）。
C6_EMIT_BACKEND=${C6_EMIT_BACKEND:-legacy}

# 「不支持登记表」开关：**在 case 之前无条件给默认值**，ast 分支再覆盖成 1。
# 不在分支里从零赋值的原因：CI 走 `./tests/c99-diff.sh`（/bin/sh = dash）且脚本 `set -u`，
# 只要有一条分支漏赋值、或者新脚本配上了旧 inc，裸引用就直接死在
# `EMIT_READ_OOS: parameter not set`（本轮真踩过）。默认 0 = 不读登记表 = legacy 口径，
# 是安全方向；legacy 分支因此不再重复赋值。
EMIT_READ_OOS=0

# c6c99 与 c6c 同目录（c6c --emit-c99 按 argv[0] 同目录查找，本脚本直接调用它）。
# 从 C6C 的目录推导，两个消费脚本（c6c/ 与仓库根）都能解析到同一个位置。
C6C99=${C6C99:-$(dirname "$C6C")/c6c99}

# --- 后端表：一个分支一行「程序 / 旗子 / 扩展名 / 两把编译尺子 / 诊断文本」 ---
case "$C6_EMIT_BACKEND" in
legacy)
    EMIT_PROG=$C6C                                # 用哪个程序
    EMIT_FLAGS='--emit-c'                         # 发射旗子（完整旗子串）
    EMIT_FLAG_NAME='--emit-c'                     # 旗子名（给互斥/路径断言用）
    EMIT_C_EXT=c                                  # 产物扩展名
    EMIT_CC_C99DIFF='-w -O1'                      # c99-diff.sh 宿主编译口径
    EMIT_CC_UNIT='-std=c99 -O0 -w'                # tests/unit/run.sh 宿主编译口径
    # `-o 给目录只适用于 …`：c6c/src/main.c6 的硬编码诊断整句（out-flag.sh grep 它）。
    EMIT_DIAG_O_DIR="-o 给目录只适用于 -c / -S / --emit-c / --emit-llvm"
    ;;
ast)
    EMIT_PROG=$C6C99
    EMIT_FLAGS='--emit-c99 --single-c'
    EMIT_FLAG_NAME='--emit-c99'
    EMIT_C_EXT=c
    EMIT_CC_C99DIFF='-w -O1'                      # 与 legacy 同一把尺子（见顶部说明）
    EMIT_CC_UNIT='-std=c99 -O0 -w'                # 同上
    # 登记表只在新后端生效：命中「行首是用例名」的条目 ⇒ c99-diff.sh 计入「跳过（登记）」。
    # 收条目的口径见那张表头部：只有旧后端在同一把尺子（stdout+rc）上也过不了的才配进，
    # 目前生效行 0 条；别在这里放宽。
    EMIT_READ_OOS=1
    # 注意：ast 模式下 c6c 的这句诊断**不会被触发**（转交发生在 parse_args 之前），
    # 这里按「旗子名换掉」给出预期文本；真要成立须同提交改 main.c6 的诊断串。
    EMIT_DIAG_O_DIR="-o 给目录只适用于 -c / -S / --emit-c99 / --emit-llvm"
    ;;
*)
    echo "emit-backend: 不认识的 C6_EMIT_BACKEND=$C6_EMIT_BACKEND（只支持 legacy / ast）" >&2
    exit 2
    ;;
esac
