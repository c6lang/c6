# c6c 的验收 target。
#
# 全部走 c6c 自己的脚本（tests/*.sh、scripts/lint.sh、bench/bench.py），区别只在
# "谁来发起"：以前是 make，现在是 CMake。脚本的口径没变，所以数字可比。
#
# 由 cmake/C6C.cmake 顺序 include；聚合门禁（fast / check-all-c6c）与 CTest
# 注册在 C6CGate.cmake，安装与库元数据在 C6CInstall.cmake。

# c6c_target(<名字> [NO_C6C_DEP] [DEPENDS t...] [ENV k=v ...] COMMAND a b c ...)
#
# 给出一个 target：跑给定命令，工作目录固定在 c6c/，默认依赖编好的 c6c。
function(c6c_target name)
  cmake_parse_arguments(ARG "NO_C6C_DEP" "COMMENT" "COMMAND;ENV;DEPENDS" ${ARGN})
  set(_deps ${ARG_DEPENDS})
  if(NOT ARG_NO_C6C_DEP)
    list(APPEND _deps c6c)
  endif()
  if(NOT ARG_COMMENT)
    set(ARG_COMMENT "c6c: ${name}")
  endif()
  add_custom_target(${name}
    COMMAND ${CMAKE_COMMAND} -E env ${_c6c_ld_env} ${ARG_ENV} ${ARG_COMMAND}
    WORKING_DIRECTORY "${C6C_DIR}"
    DEPENDS ${_deps}
    USES_TERMINAL
    COMMENT "${ARG_COMMENT}"
    VERBATIM)
endfunction()

# --- 后端开关：C6_EMIT_BACKEND（唯一取值处 c6c/tests/emit-backend.inc）-----------
#
# 消费 `--emit-c` 产物的五条门禁（c99test / unitcheck / testflag / outflag /
# emitheader）不再各自写死旗子名，而是 source 同一张表，由这个变量选后端：
#
#   留空（默认）/ ast → `c6c --emit-c --single-c`（进程内 AST 后端）。
#   legacy             → 已随旧 IR 路由停用；configure 与脚本都显式拒绝，
#                        不让它走新后端却自称 legacy。
#
# 新路由只依赖 c6c，所有 C99 文本后门禁都在 public 进程内入口上运行。
set(C6_EMIT_BACKEND "$ENV{C6_EMIT_BACKEND}" CACHE STRING
  "c6c 门禁的 C99 文本后端：空或 ast=c6c --emit-c --single-c（默认）；legacy 已停用")
set(_c6c_emit_env)
set(_c6c_emit_deps)
if("${C6_EMIT_BACKEND}" STREQUAL "" OR "${C6_EMIT_BACKEND}" STREQUAL "ast")
  if("${C6_EMIT_BACKEND}" STREQUAL "ast")
    set(_c6c_emit_env C6_EMIT_BACKEND=ast)
  endif()
  message(STATUS "c6c: 门禁的 C99 文本后端 = ast（c6c --emit-c --single-c）")
else()
  message(FATAL_ERROR
    "C6_EMIT_BACKEND='${C6_EMIT_BACKEND}' 不认识（只支持 空 / ast；legacy 已停用）")
endif()

# --- 2.1 单元测试（统一入口：tests/unit/run.sh）---
# 内置自测（类型表 / IR 编码）、IR dump 稳定、以及 tests/unit/cases/*.c6
# 里每份自断言程序（`.meta` 里声明三后端就跑三遍）。加用例只改 tests/unit，
# 不用动 CMake / CI。
c6c_target(unitcheck ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT} ${_c6c_emit_env}
  DEPENDS c6c-tcc-corpus ${_c6c_emit_deps}
  COMMAND "${C6C_ROOT}/tests/unit/run.sh"
  COMMENT "c6c: unitcheck（tests/unit 单元测试：类型表/IR 自测 + IR 稳定 + 特性断言）")

c6c_target(hello
  COMMAND "${C6C_BIN}" --hello "${C6C_BUILD}/hello"
  COMMAND sh -c "\"${C6C_BUILD}/hello\"; rc=$?; if [ $rc -ne 42 ]; then echo \"c6c: hello 退出码 $rc（应为 42）\"; exit 1; fi; echo \"c6c: hello 退出码 42（IR -> x86-64 -> ELF -> 内核装载，不经 tcc/gcc/libc）\""
  COMMENT "c6c: hello（自己发的 ELF 能被内核装载）")

# --- 2.2 前端 / 后端 / 命令行回归 ---
c6c_target(runflag ENV C6C=${C6C_BIN} COMMAND ./tests/run-flag.sh)
c6c_target(testflag ENV C6C=${C6C_BIN} ${_c6c_emit_env} DEPENDS ${_c6c_emit_deps}
  COMMAND ./tests/test-flag.sh)
# `-o` 的路径语义：链接模式必须给文件（给目录 / 不存在的目录都要报错且不留
# 产物），只出文件的模式才允许给已有目录。issue 7 的回归。
c6c_target(outflag ENV C6C=${C6C_BIN} ${_c6c_emit_env} DEPENDS ${_c6c_emit_deps}
  COMMAND ./tests/out-flag.sh)
c6c_target(ctest-c6c ENV C6C=${C6C_BIN} COMMAND ./tests/run.sh
  COMMENT "c6c: ctest-c6c（前端/后端回归，tests/run.sh）")

# --- 2.2b 工程管理子命令（扫描 / 清单 / 编译 / 测试 / 打包安装 / 固件 / lock / workspace / 迁移）---
c6c_target(pmtest ENV C6C=${C6C_BIN} COMMAND ./tests/pm-tests.sh
  COMMENT "c6c: pmtest（c6c 工程管理子命令全链路回归，83 项检查）")

# --- 2.3 各后端 / 各特性的专项回归 ---
c6c_target(objcheck ENV C6C=${C6C_BIN} COMMAND ./tests/obj-check.sh)
# -emit-header FILE：模块导出写成普通 C 头；头必须能被宿主 cc 以
# `-std=c99 -Wall -Wextra -Werror` 编过，且 C 侧能按原型调用（见 tests/emit-header.sh）。
c6c_target(emitheader ENV C6C=${C6C_BIN} ${_c6c_emit_env} DEPENDS ${_c6c_emit_deps}
  COMMAND ./tests/emit-header.sh)
# stage1 自编：c6c（不带运行时）直接编 c6c.c6。tcc 用 C89 口径收隐式声明，
# 会遮住"头文件里少一个声明"这类问题（实测：memchr 只在 lib/rt.c6 里有定义，
# string.h 里没声明，tcc 编得出、c6c 编不出）。放进 fast：它只编一遍全量源码，
# 比 selfhost 的两遍便宜得多，却是引导链第一步的**唯一**机器证据。
c6c_target(stage1check ENV C6C=${C6C_BIN} SRC=${C6C_DIR}/src/c6c.c6
  COMMAND ./tests/stage1-check.sh)
c6c_target(ldcheck ENV C6C=${C6C_BIN} COMMAND ./tests/ld-check.sh)
# 外部静态库（`-L` / `-l` / 显式 `.a`）与 `-pthread`：真编 .o → ar 成 .a →
# 链接运行；缺库 / 只有 .so / thin 归档 / 全成员进链接的重复定义 / 临时文件
# 清理都各有一条用例（见 tests/lib-check.sh 顶部的口径）。
c6c_target(libcheck ENV C6C=${C6C_BIN} COMMAND ./tests/lib-check.sh)
c6c_target(dyncheck ENV C6C=${C6C_BIN} COMMAND ./tests/dyn-check.sh)
c6c_target(sharedcheck ENV C6C=${C6C_BIN} COMMAND ./tests/shared-check.sh)
# 动态库**消费端**：只有 .so 时 `-L/-l` / 显式 .so 能链能跑（NEEDED / JUMP_SLOT /
# COPY），`-Wl,-soname=` 覆盖 SONAME，`.a` 与 `.so` 同目录仍优先 `.a`，`-r` 遇
# .so 报错。见 tests/so-use-check.sh 顶部的口径。
c6c_target(sousecheck ENV C6C=${C6C_BIN} COMMAND ./tests/so-use-check.sh)
# printf 的口径（宽度/精度/标志/%x/%g/舍入/-0.0）：同一份矩阵用宿主 cc 与 c6c
# 各跑一遍逐行 diff，c6c/lib/rt.c6 的 c6c_vfmt 一旦和 glibc 分叉就在这里露出来。
c6c_target(printfcheck ENV C6C=${C6C_BIN} COMMAND ./tests/printf-check.sh)
# 二进制转义（`"\xde"` 是**一个字节**，不是 UTF-8 的 0xc3 0x9e）：窄字面量里
# 只有 `\u` 和源码里的 UTF-8 才该重新编码，这条线曾经把 std 的 5 个用例带偏。
c6c_target(esccheck ENV C6C=${C6C_BIN} COMMAND ./tests/esc-check.sh)
# 嵌套模板实例化：A@T 的方法里用到 B@T 时，B 的方法体要真发出来（否则链接期
# 报 `<实例名>_<方法>` 未定义）。std 的 `Vect@T.iter()` 返回 `Iter@T` 就是这个形状。
c6c_target(tmplcheck ENV C6C=${C6C_BIN} COMMAND ./tests/tmpl-check.sh)
# TAGNAME 反查表动态扩容：>512 个 struct/同名方法，验证方法真符号仍为
# <Struct>_<method>（固定 512 槽时第 513 个起退化成裸名，出现同名碰撞）。
c6c_target(tagnamecheck ENV C6C=${C6C_BIN} COMMAND ./tests/tagname-check.sh)
# 方法表 METH_MAX 去重 + 满表响亮报错（修多 TU 假 missing-method）：模板实例
# 两趟重复登记去重后不溢出、接口实现检查不误报；>8192 唯一方法报 1 条
# 「方法表溢出」且不再刷假 missing-method。
c6c_target(methcheck ENV C6C=${C6C_BIN} COMMAND ./tests/meth-check.sh)
# 用 c6c 跑根目录 tests/regression.sh 里已经全绿的那批用例（列表单一数据源：
# c6c/tests/regression-c6c.list）。交付物要能不带 tcc，这批回归就得能只靠 c6c 跑。
c6c_target(regression-c6c ENV C6C=${C6C_BIN} COMMAND ./tests/regression-c6c.sh)
c6c_target(bcheck ENV C6C=${C6C_BIN} COMMAND ./tests/bcheck.sh)
# --ub/-fub 用的完整 UB 检查器 stdub：用刚编好的 c6c 编译 examples/stdub.c6 +
# std/analysis/*，输出 c6c/build/stdub。c6c 的 --ub 查找候选里有
# <c6c 同目录>/stdub，所以不设 C6_STDUB 也能找到；默认构建（ALL）会把它编出来，
# ubcli / ubcli-complete 也显式依赖它。
# ast.c6 是 std/analysis 迁移到新 AST 后新增的模块：本 worktree 里还没有时
# 不硬塞进编译命令（否则当前树直接编不过），文件出现后重新配置即自动加入。
set(C6C_STDUB "${C6C_BUILD}/stdub")
set(_C6C_STDUB_SRCS
  "${C6C_ROOT}/examples/stdub.c6"
  "${C6C_ROOT}/std/analysis/ub.c6"
  "${C6C_ROOT}/std/analysis/pp.c6"
  "${C6C_ROOT}/std/analysis/parse.c6"
  "${C6C_ROOT}/std/analysis/lex.c6"
  "${C6C_ROOT}/std/analysis/cfg.c6")
if(EXISTS "${C6C_ROOT}/std/analysis/ast.c6")
  list(APPEND _C6C_STDUB_SRCS "${C6C_ROOT}/std/analysis/ast.c6")
endif()
list(APPEND _C6C_STDUB_SRCS
  "${C6C_ROOT}/std/core/mem.c6"
  "${C6C_ROOT}/std/core/types.c6"
  "${C6C_ROOT}/std/text/str.c6"
  "${C6C_ROOT}/std/os/fs.c6"
  "${C6C_ROOT}/std/os/walk.c6"
  "${C6C_ROOT}/std/os/path.c6")
add_custom_command(
  OUTPUT "${C6C_STDUB}"
  COMMAND ${CMAKE_COMMAND} -E make_directory "${C6C_BUILD}"
  COMMAND ${CMAKE_COMMAND} -E env ${_c6c_ld_env}
          "${C6C_BIN}" -I "${C6C_ROOT}" -o "${C6C_STDUB}" ${_C6C_STDUB_SRCS}
  # 依赖比命令行**多一项**：std/core/err.c6 不在上面的编译列表里，却是真输入
  # ——std/core/mem.c6:36 与 std/os/{fs,walk}.c6 传递 import std.core.err，
  # c6c 编 stdub 时经 -I 的模块解析真读它（import 闭包实测：stdub 闭包 14 个
  # 文件、上面只声明 13 个）。c6c 只看得到命令行那批源文件，不声明就不会在
  # err.c6 变更时重编 stdub。只挂 DEPENDS、不改命令行：产物体逐字节不变
  # （实测修前后 sha 相同）。
  DEPENDS ${_C6C_STDUB_SRCS} "${C6C_ROOT}/std/core/err.c6"
  COMMENT "c6c: 用 c6c 编出完整 stdub（c6c/build/stdub，27 类 UB 检查）"
  VERBATIM)
add_custom_target(stdub ALL DEPENDS "${C6C_STDUB}")
add_dependencies(stdub c6c)
set_target_properties(stdub PROPERTIES ADDITIONAL_CLEAN_FILES "${C6C_STDUB}")

# --ub/-fub 命令行回归（tests/ub-check.sh）：用随 c6c 构建的 stdub（不依赖
# 仓库里 out/tests 下那份开发机产物），脚本仍验 C6_STDUB 覆盖路径。
c6c_target(ubcli ENV C6C=${C6C_BIN} STDUB=${C6C_STDUB} DEPENDS stdub
  COMMAND ./tests/ub-check.sh)
# 完整 UB 引擎回归（tests/ub-complete.sh）：不设 C6_STDUB，验证 c6c --ub 通过
# <c6c 同目录>/stdub 找到完整 stdub，覆盖 27 类检查、两档置信度、抑制注释、
# -q/-W/-S/-n、退出码、目录递归、不落 .o，以及与直接跑 stdub 的结果对照。
c6c_target(ubcli-complete ENV C6C=${C6C_BIN} DEPENDS stdub
  COMMAND ./tests/ub-complete.sh)
# stdub 的预处理接入回归（tests/ub-pp.sh）：宏/#include/条件编译/角色宏生成的代码
# 也能被 UB 检查，且报告位置映射回原始文件与行列；脚本自己找 c6c/build/stdub，
# 这里显式传 STDUB 并依赖 stdub target，保证跑的是本次构建的产物。
c6c_target(ubpp ENV C6C=${C6C_BIN} STDUB=${C6C_STDUB} DEPENDS stdub
  COMMAND "${C6C_ROOT}/tests/ub-pp.sh"
  COMMENT "c6c: ubpp（stdub 预处理/宏/#include 接入回归）")
# 原生 bf16：2 字节存储 + RNE 舍入，native / C99 / LLVM 三个后端跑同一份断言；
# 顺带钉住"`.c` 里 bf16 仍是普通标识符"这条软门控（老代码不能断）。
c6c_target(dbgcheck ENV C6C=${C6C_BIN} COMMAND ./tests/dbgcheck.sh)
c6c_target(asmcheck ENV C6C=${C6C_BIN} COMMAND ./tests/asmcheck.sh)
# native 后端直接发机器码的内联汇编回归（rdtsc/wrmsr/cpuid + 固定寄存器
# 装值/写回）。asmcheck 只验 -S 文本那条路，这条补 native machine code 路。
c6c_target(asmnativecheck ENV C6C=${C6C_BIN} OBJDUMP=${CMAKE_OBJDUMP}
  COMMAND ./tests/asm-native-check.sh
  COMMENT "c6c: asmnativecheck（native 内联汇编机器码 + 固定寄存器约束）")
# c6c .o 链接进 Linux vmlinux 并在 qemu 启动（重量级：默认阶段 B 用 6 个 c6c .o
# 重链 vmlinux/bzImage + qemu 判据；阶段 A 全量 TU 用 SKIP_ALL_TU=0 显式诊断，有已知
# i915 前端失败不冒充全绿）。不放 fast / check-all-c6c；由 CTest 用例 c6c-kernelvmlinux 单独调度。
# 脚本自带 K/QEMU_BIOS 环境默认值与依赖不全 SKIP(0) 边界。
c6c_target(kernelvmlinux ENV C6C=${C6C_BIN}
  COMMAND ./tests/kernel-vmlinux.sh
  COMMENT "c6c: kernelvmlinux（c6c .o 链接 vmlinux + qemu 启动验证）")
c6c_target(a64check ENV C6C=${C6C_BIN} COMMAND ./tests/a64check.sh)
c6c_target(archcheck ENV C6C=${C6C_BIN} COMMAND ./tests/archcheck.sh)
# wasm32 直出后端（--target=wasm32）：每个 .c6wasm 先做结构契约检查，再在 node
# 宿主里真跑，stdout/退出码与 native `c6c -run` 逐字节比。期望值是 native 的快照
# （cases/*.expected），不是 wasm 的输出。门禁里**不允许**静默跳过：缺 node 时
# C6_WASM_REQUIRED=1 让它硬失败（脚本默认只在"node 缺失且未要求"时 SKIP(0)）。
set(_c6c_wasmcheck_env C6C=${C6C_BIN} C6_WASM_REQUIRED=1)
if(NOT "${C6_NODE}" STREQUAL "")
  list(APPEND _c6c_wasmcheck_env NODE=${C6_NODE})
endif()
c6c_target(wasmcheck ENV ${_c6c_wasmcheck_env}
  COMMAND ./tests/wasmcheck.sh
  COMMENT "c6c: wasmcheck（wasm32 直出：结构契约 + node 真跑 + native 逐字节对照）")

c6c_target(embedcheck DEPENDS c6c-lib
  ENV C6C_LIB=${C6C_BUILD} C6C_INC=${C6C_DIR}/include
  COMMAND ./tests/embed-check.sh)

c6c_target(pkgcheck DEPENDS c6c-lib
  ENV CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/pkgcheck.sh)

# --- 2.4 隔离检查（目录边界 / 许可证 / 必需文件）---
c6c_target(lint NO_C6C_DEP COMMAND ./scripts/lint.sh)

# --- 2.5 自举：fixpoint 与"产出的编译器也能自测" ---
c6c_target(selfhost
  ENV C6C=${C6C_BIN} BUILD=${C6C_BUILD} SRC=${C6C_DIR}/src/c6c.c6
      C6C_RT=${C6C_DIR}/lib/rt.c6 INC=${C6C_DIR}/include
  COMMAND ./tests/selfhost.sh
  COMMENT "c6c: selfhost（c6c 编自己两遍，逐字节 fixpoint）")

# 分级优化：每一级都要有自己的逐字节 fixpoint（c6c2 == c6c3）。
# 用同一份 selfhost.sh，只多给一个 C6C_FLAGS；默认 -O0 的门禁口径不变。
foreach(_opt 1 2 3)
  c6c_target(selfhost-O${_opt}
    ENV C6C=${C6C_BIN} BUILD=${C6C_BUILD}/selfhost-O${_opt}
        SRC=${C6C_DIR}/src/c6c.c6 C6C_RT=${C6C_DIR}/lib/rt.c6
        INC=${C6C_DIR}/include C6C_FLAGS=-O${_opt}
    COMMAND sh -c "mkdir -p '${C6C_BUILD}/selfhost-O${_opt}' && ./tests/selfhost.sh"
    COMMENT "c6c: selfhost-O${_opt}（-O${_opt} 独立逐字节 fixpoint）")
endforeach()
add_custom_target(selfhost-opt DEPENDS selfhost-O1 selfhost-O2 selfhost-O3
  COMMENT "c6c: selfhost-opt（O1/O2/O3 三级 fixpoint）")

add_custom_target(selftest
  COMMAND "${C6C_BIN}" -o "${C6C_BUILD}/c6c-self" "${C6C_DIR}/src/c6c.c6"
  COMMAND "${C6C_BUILD}/c6c-self" --type-selftest
  COMMAND "${C6C_BUILD}/c6c-self" --ir-selftest
  DEPENDS c6c
  USES_TERMINAL
  COMMENT "c6c: selftest（自举产出的编译器通过自带自测）")

# --- 2.6 语料与记分板 ---
c6c_target(stdtest ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/std-tests.sh -j ${C6C_JOBS})

c6c_target(test-c6c ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/run-tests.sh -j ${C6C_JOBS}
  COMMENT "c6c: test-c6c（tests/ 下的 c6 用例：前端能过 + test 块能跑）")

c6c_target(diagtest ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/diag-tests.sh -j ${C6C_JOBS}
  COMMENT "c6c: diagtest（tests/errors 里的编译期诊断）")

c6c_target(c99test ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  CORPUS=${C6C_DIR}/tests/c ${_c6c_emit_env} DEPENDS ${_c6c_emit_deps}
  COMMAND ./tests/c99-diff.sh
  COMMENT "c6c: c99test（native vs C99 后端差分）")

# --- per-TU C 后端（--emit-ctu，见 src/ctu.c6）---
# 这条路交出去的是**真 C**，所以参照物就是宿主 cc 自己：同一份源走 ctu 后端与
# 直接当 C 编，两个程序的输出必须逐字节相同。交叉构建（rtos-c6 的 xtensa）
# 另有 tests/ctu/rtos-smoke.sh，要目标工具链，不进这条门禁。
c6c_target(ctutest ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/ctu/run.sh
  COMMENT "c6c: ctutest（--emit-ctu 的 per-TU C 后端与宿主 cc 参照逐字节比）")

if(C6C_LLC)
  c6c_target(llvmtest ENV C6C=${C6C_BIN} LLC=${C6C_LLC} CC=${CMAKE_C_COMPILER}
    CORPUS=${C6C_DIR}/tests/c
    COMMAND ./tests/llvm-diff.sh
    COMMENT "c6c: llvmtest（native vs LLVM IR 后端差分，LLC=${C6C_LLC}）")
endif()

c6c_target(c99suite ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/c99-suite.sh -j ${C6C_JOBS}
  COMMENT "c6c: c99suite（third_party/c-testsuite 150 条，语言层闸门）")

c6c_target(tests1-check ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/tcc-tests1.sh
  COMMENT "c6c: tests1-check（tcc 上游 tests/ 老式单文件用例）")

c6c_target(tests2-check ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/tcc-tests2.sh -j ${C6C_JOBS}
  COMMENT "c6c: tests2-check（tcc 上游 tests2，tests/tcc-na.txt 之外不许失败）")

c6c_target(tcc-tests ENV C6C=${C6C_BIN}
  COMMAND ./tests/tcc-tests2.sh -j ${C6C_JOBS})

c6c_target(scoreboard ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND ./tests/scoreboard.sh -j ${C6C_JOBS})

c6c_target(scan ENV C6C=${C6C_BIN} ROOT=${C6C_ROOT}
  COMMAND sh -c "ok=0; bad=0; for f in \$(ls \"${C6C_ROOT}/tcc\"/*.c | grep -v il-gen.c) \$(find \"${C6C_ROOT}/std\" -name '*.c6' | sort); do if \"${C6C_BIN}\" --scan \"\$f\" > /dev/null 2>&1; then ok=\$((ok + 1)); else bad=\$((bad + 1)); echo \"扫描失败：\$f\"; fi; done; echo \"c6c: 预处理+词法 通过 \$ok / 失败 \$bad\"; [ \$bad -eq 0 ]"
  COMMENT "c6c: scan（用 c6c 的词法扫 tcc/*.c 与 std/*.c6）")

# --- 2.7 性能（验收 (4)，门槛在 bench/thresholds.json）---
c6c_target(bench ENV C6C=${C6C_STAGE0} ROOT=${C6C_ROOT}
  COMMAND "${Python3_EXECUTABLE}" "${C6C_ROOT}/c6c/bench/bench.py" --root ${C6C_ROOT} --cc ${C6C_STAGE0}
          --runs 5 --json "${CMAKE_BINARY_DIR}/c6c-bench-last.json"
  NO_C6C_DEP
  COMMENT "c6c: bench（用 tcc/c6 跑基线；BOOTSTRAP=host 时不适用）")

c6c_target(bench-c6c DEPENDS c6c-opt ENV ROOT=${C6C_ROOT}
  COMMAND "${Python3_EXECUTABLE}" "${C6C_DIR}/bench/bench.py" --root ${C6C_ROOT} --cc "${C6C_OPT}"
          --runs 5 --assert --json "${CMAKE_BINARY_DIR}/c6c-bench-last.json"
  COMMENT "c6c: bench-c6c（c6c-opt 跑分并按 thresholds.json 断言）")

# public 进程内 C99 后端（c6 -> AST -> 可读 C99）CLI 回归：tests/c99-cli.sh
# 覆盖逐文件/单文件输出布局（module a.b、相对路径、basename）、-o 规则与错误、
# 严格编译运行对比、--dump-ast/--check、-h、无 .o。c99cli 进 fast / check-all-c6c。
c6c_target(c99cli ENV C6C=${C6C_BIN}
  COMMAND ./tests/c99-cli.sh
  COMMENT "c6c: c99cli（public C99 后端 CLI：路径映射/-o 规则/严格编译运行/--dump-ast/--check）")

# c6 一期扩展回归：切片 T[:]、foreach（数组/切片）、方法 mangle，以及 c6 共享
# runtime（逐文件写 c6rt.h/c6rt.c，单文件内联）与 --no-bounds/--c99-runtime 开关。
# 三向差分（native vs 逐文件 vs 单文件）退出码 + stdout 一致。
c6c_target(c99ext ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/c99-ext.sh
  COMMENT "c6c: c99ext（public C99 后端切片/foreach/方法 + c6rt 共享/内联三向差分回归）")

# 真语料 import 闭包门禁（批次 L0-import 的第 3 门）：public --emit-c --single-c
# 只列根模块时，必须沿 import 递归补齐闭包——判据是「unknown type name 为 0」
# 加上「残余 error 集 == 各依赖模块单独发射的残余集」（import 的账单独算，
# 不把被依赖模块自身的缺陷混进来）。c99import 进 fast / check-all-c6c。
c6c_target(c99import ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/c99-import.sh
  COMMENT "c6c: c99import（public import 闭包：unknown type name 归零 + 残余 error 集不增不减）")

# import 语义回归（c6c/tests/import-module.sh）：
#   * import 只带声明（原型/类型/extern；无实现体/test/static/初始化器），重复/
#     菱形/环只展开一次；`-E`/`-c`/`-fsyntax-only` 一致，缺源英文诊断；
#   * native 可执行/-test 自动补 import 闭包实现（每模块作为独立 TU 只编一次），
#     模块 test 恰一次；native -c importer .o 只含自己定义、对导入符号是带前缀
#     未定义引用，module .o 带前缀导出且不含依赖实现；多 .o 链接无重复定义；
#     tests/abi/module.c6 + module_plain.c 两种 >-c + cc 链接顺序通过；
#   * --emit-iface 写纯声明 .c6i，--use-iface 真正从 .c6i 解析；
#   * C99 --emit-c --single-c 每模块实现一次；逐文件 root .c 只带声明、严格 cc -c；
#   * synthetic import-heavy fixture 的 Python wait4 ru_maxrss 峰值 RSS（旧实现
#     340616/59400 KiB，阈值 120000/36864 KiB；缺 python3 时 RSS 两项 SKIP）。
# 脚本用 mktemp 工作目录，不写 c6c/build/；进 fast / check-all-c6c，CTest 名
# c6c-importcheck(label c6c)。
c6c_target(importcheck ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/import-module.sh
  COMMENT "c6c: importcheck（import 声明-only / 每模块一次 / 带前缀导出 / --use-iface / C99 逐文件声明 / RSS 回归）")

# 预编译标准库（libc6std.a / iface / abi.key）端到端回归：
#   * --emit-stdlib 产出 abi.key/order.txt/iface/libc6std.a，ar 成员顺序同
#     order.txt，nm -s 索引与模块前缀定义符号齐全；.c6i 保留泛型模板体、
#     剥离普通体/test/static/初始化器；
#   * 隐藏伪 std 源码根后，native 直出/-run/-c 链接/c6c build/泛型实例化全
#     只靠 libdir；ABI 坏哈希/缺键/跨后端被拒 rc2；未引用 std 模块不进二进制；
#   * public C99 --emit-c --split-c --use-stdlib=<c99lib> 只发 app 分片与共享
#     头（无 std 分片），严格 cc 编译 app 分片并与 C99 std 对象链接运行正确；
#     --single-c 可从 iface 解析泛型模板体。
# 脚本自包含 mktemp，不写 c6c/build/；进 fast / check-all-c6c，CTest 名
# c6c-stdlibcheck(label c6c)。
c6c_target(stdlibcheck ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/stdlib-archive.sh
  COMMENT "c6c: stdlibcheck（预编译标准库：emit/iface/ABI/按需链接/C99 跳过 std 分片）")

# tests/ 全语料 C99 单文件门禁：tests/*.c6 51、c6ext 3、exit 4、abi 7、c99 6
# （c99 组含 generic 的 native rc/stdout 逐字节对照）、errors 正常 40 + EXPECT-C99
# 3 片段 + 普通 EXPECT 未覆写 316 行/315 片段（321 行/40 文件 = 覆写 4 行/3 片段
# + 未覆写 317 行/316 片段，其中 NATIVE-ONLY 1 行/1 片段显式 skip）+
# examples/freestanding_{fstr,go,noos}.c6 3 份无 main + _start 宿主运行适配；严格
# -std=c99 -pedantic -Wall -Wextra -Werror -pthread，发射/编译/运行全走 public
# --emit-c --single-c；普通 EXPECT 片段逐条核对（-D<frag> 兼容预检英文诊断 + 非零 +
# 无产物），共 111 + 3 + 315 + 3 = 432 项；无“未覆盖账只打印”残留。c99c6 进 fast /
# check-all-c6c。
c6c_target(c99c6 ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/c99-c6.sh
  COMMENT "c6c: c99c6（tests/ 全语料 C99 单文件门禁：测试块/c6ext/exit/abi/c99/errors + EXPECT-C99 + 普通 EXPECT 诊断 + freestanding 3 例 432 项）")

# public C99 后端自举（与 tcc 形态的 c99selfhost 区分）：c6c --emit-c --split-c
# 把 c6c 自身源按原始 .c6 来源拆成共享声明头 c6c_split.h (350,850 B) + 58 个
# 独立 `.c` 分片 (3,787,180 B 合计，总 4,138,030 B，共 59 文件，每片非空且有外部定义)；
# 宿主 cc -std=c99 -O2 -Wall -Wextra 用 xargs -P $(nproc) 并行逐片 `-c` (61 警告记账，
# 0 error) 再链接成 stage2 (2,103,664 B，sha256 c112c391abe0940e620f4cd47e6c34bda3e7cde8f8533f81ae776be32992395d)，
# stage2 同命令再发射 59/59 逐字节 fixpoint (manifest sha256 b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656)，
# 再并行编出 stage3 复验运行/再发射；另用 stage2 的 native 后端在 C6C_RT=c6c/lib/rt.c6
# 下跑 tests/foreach.c6 -test (15/0) + 小 main 程序。全链在脚本 mktemp 内，不写 build；
# 合并树实测单跑 211.0 s (12 通过/0 失败)，放进 check-all-c6c 复验 12/0
# （不进 fast；check-all-c6c 全量本轮 221.1 s）；CTest 名 c6c-c99selfhost(label c6c)。
c6c_target(c6c99selfhost ENV C6C=${C6C_BIN} CC=${CMAKE_C_COMPILER}
  COMMAND ./tests/c99-selfhost.sh
  COMMENT "c6c: c6c99selfhost（public C99 后端多文件自举：共享头+多分片并行编译 stage2/stage3 + 逐字节 fixpoint + native 样例）")

# public 进程内 C99 后端性能门禁：语料在 c6c/bench/c99/，阈值在
# c6c/bench/c99-thresholds.json；c99perf 只进 check-all-perf / CTest perf。
c6c_target(c99perf ENV C6C=${C6C_BIN}
  COMMAND ./tests/c99-perf.sh
  COMMENT "c6c: c99perf（public C99 后端性能门禁：可读性/体积/运行比/发射+编译耗时）")

# 可选（不进 ALL / fast）：用刚编好的 c6c 从仓库真实 std/ 树生成共享预编译库
# <build>/libc6std（abi.key / order.txt / iface / libc6std.a）。
c6c_target(c6c-stdlib ENV C6C=${C6C_BIN}
  COMMAND "${C6C_BIN}" "--emit-stdlib=${C6C_BUILD}/libc6std"
          "--stdlib-src=${C6C_ROOT}" "--jobs=${C6C_JOBS}"
  COMMENT "c6c: c6c-stdlib（从仓库 std/ 树生成 ${C6C_BUILD}/libc6std/libc6std.a）")

# --- 2.8 c6c 编出上游 tcc（G2c），再让那个 tcc 跑 tests2 ---
# 这一步编的是 tcc 的**源码**（语料），它要用三个**生成**物：
#   config.h / config.mak —— tcc/CMakeLists.txt 生成（tcc-config target）
#   tccdefs_.h            —— tcc/Makefile 的规则（宿主 cc 出 c2str 再转换）
#   libtcc1.a             —— tcc 的 C 运行库，必须由**能用的 tcc** 编
# 三个都不需要产品构建的 tcc（一个靠 cmake，另两个靠宿主 cc），所以 tcc 没建
# 也能把语料备齐。已经由 tcc 的 CMake 构建备好时这三步都是空操作。
c6c_target(c6c-tcc-corpus NO_C6C_DEP DEPENDS c6c-opt
  ENV ROOT=${C6C_ROOT} BUILD=${C6C_BUILD} CMAKE=${CMAKE_COMMAND}
      MAKE=${C6_MAKE_EXECUTABLE}
  COMMAND ./tests/tcc-corpus.sh
  COMMENT "c6c: 备齐 tcc 的语料依赖（config.h / tccdefs_.h / libtcc1.a）")

add_custom_target(build-tcc
  COMMAND "${CMAKE_COMMAND}" -E make_directory "${C6C_BUILD}"
  COMMAND "${C6C_OPT}" -o "${C6C_BUILD}/tcc-c6c" -DONE_SOURCE=1
          "-I${C6C_ROOT}/tcc" "-I${C6C_DIR}/include" "${C6C_ROOT}/tcc/tcc.c"
  COMMAND ${CMAKE_COMMAND} -E env ${_c6c_ld_env}
          "C6C_TCC_SELF_MIN=$ENV{C6C_TCC_SELF_MIN}"
          "${C6C_DIR}/tests/tcc-self-check.sh" "${C6C_BUILD}/tcc-c6c"
  DEPENDS c6c-tcc-corpus
  WORKING_DIRECTORY "${C6C_DIR}"
  USES_TERMINAL
  COMMENT "c6c: build-tcc（c6c 编出上游 tcc，再由它跑 tests2 + 第三代 selfhost）")

c6c_target(g2c-check DEPENDS build-tcc ENV ROOT=${C6C_ROOT}
  COMMAND ./tests/g2c-tests2.sh
  COMMENT "c6c: g2c-check（c6c 编出的 tcc 跑它自己的 tests2）")
