# c6c 的聚合门禁 + CTest 注册。
#
# 由 cmake/C6C.cmake 在 C6CCheck.cmake 之后 include（依赖那里定义的全部
# 验收 target 名字）。
#
#   fast            ≈85 s（合并树 -j8 暖态实测）：日常改一行跑这条（外部语料也是它的一部分，不是可选）
#   check-all-c6c   ≈221 s（合并树 -j8 实测，含 c6c99selfhost 多文件自举单跑 ≈211 s
#                   但并发重叠、kernelvmlinux 阶段 B 真跑 PASS）：提交/发布前，再加自举
#                   fixpoint / c99test / std / 诊断 / 嵌出 tcc（Linux 内核另注册独立用例
#                   c6c-kernelvmlinux，CI 可单独调度；check-all-c6c 默认也真跑阶段 B）
#   check-all-perf  再加验收 (4) 的跑分与内存门槛
#
# fast 挪出去的都是"要重跑一整遍全量编译"的：selfhost + selftest（两遍 ~12 MB
# 全量编译）、stdtest（401 个模块）、test（162 前端 / 96 跑通）+ diagtest（43 文件
# 327 条诊断）、c99test（public C99 差分 112/0/跳过 1）、build-tcc（编 tcc + 第三代
# selfhost）、c6c99selfhost（--split-c 多文件 c6c 自举，单跑 211.0 s；合并树
# check-all-c6c 全量 221.1 s，含 c6c99selfhost 复验 12/0 与 kernelvmlinux 阶段 B PASS）。

add_custom_target(fast
  DEPENDS lint unitcheck hello ctest-c6c runflag testflag outflag pmtest stage1check
          objcheck ldcheck dyncheck sharedcheck sousecheck printfcheck esccheck tmplcheck tagnamecheck methcheck bcheck c99cli c99ext c99import importcheck c99c6 ubcli ubcli-complete ubpp dbgcheck asmcheck asmnativecheck a64check archcheck wasmcheck
          embedcheck pkgcheck tests2-check tests1-check ctutest c99suite stdlibcheck ${C6C_LLVM_TARGETS}
  COMMENT "c6c: fast（快速门禁 ≈85 s（合并树 -j8 暖态），含外部语料 c99suite / 上游 tests1·tests2 / native 内联汇编机器码 / wasm32 直出 / public C99 import 闭包与 tests/ 全语料 c99c6 / tests/unit 单元测试（含 bf16 三后端））")

add_custom_target(check-all-c6c
  DEPENDS unitcheck hello ctest-c6c runflag testflag outflag pmtest stage1check
          objcheck ldcheck dyncheck sharedcheck sousecheck printfcheck esccheck tmplcheck tagnamecheck methcheck bcheck c99cli c99ext c99import importcheck c99c6 c6c99selfhost ubcli ubcli-complete ubpp dbgcheck asmcheck asmnativecheck a64check archcheck wasmcheck
          embedcheck pkgcheck ctutest selfhost selfhost-opt selftest stdtest diagtest c99test
          c99suite stdlibcheck ${C6C_LLVM_TARGETS} test-c6c build-tcc tests1-check tests2-check regression-c6c kernelvmlinux
  COMMENT "c6c: check-all-c6c（全量验收：fixpoint / 全部后端 / wasm32 直出 / 语料 / 编出 tcc + 第三代 selfhost + c6c .o 链接 vmlinux 启动）")

add_custom_target(check-all-perf
  DEPENDS check-all-c6c bench-c6c c99perf
  COMMENT "c6c: check-all-perf（全量验收 + 性能/内存硬指标）")

# ---------------------------------------------------------------------------
# CTest 视角（同一套验收，CI 按标签跑）
#
#   ctest -L c6c            验收 (1)(2)(3) + tests1 + tests2（几分钟）
#   ctest -R c6c-check-all  只跑那一条
#   ctest -L perf           验收 (4) 的性能/内存门槛（共享 runner 抖动大，
#                           CI 里用 `-LE perf` 排除，本机跑）
# ---------------------------------------------------------------------------
if(BUILD_TESTING)
  add_test(NAME c6c-build
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}" --target c6c)
  set_tests_properties(c6c-build PROPERTIES LABELS "c6c" TIMEOUT 600
                       RESOURCE_LOCK "c6c-builddir")

  add_test(NAME c6c-lint
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}" --target lint)
  set_tests_properties(c6c-lint PROPERTIES LABELS "c6c" TIMEOUT 300
                       RESOURCE_LOCK "c6c-builddir")

  add_test(NAME c6c-check-all
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target check-all-c6c)
  set_tests_properties(c6c-check-all PROPERTIES LABELS "c6c" TIMEOUT 3000
                       RESOURCE_LOCK "c6c-builddir")

  add_test(NAME c6c-tests2
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target tests2-check)
  set_tests_properties(c6c-tests2 PROPERTIES LABELS "c6c" TIMEOUT 1800
                       RESOURCE_LOCK "c6c-builddir")

  add_test(NAME c6c-tests1
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target tests1-check)
  set_tests_properties(c6c-tests1 PROPERTIES LABELS "c6c" TIMEOUT 1800
                       RESOURCE_LOCK "c6c-builddir")

  # wasm32 直出：结构契约 + node 宿主真跑 + 与 native 逐字节比。target 里带
  # C6_WASM_REQUIRED=1，所以缺 node 时这条用例是**红**的（不会静默 SKIP）。
  add_test(NAME c6c-wasmcheck
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target wasmcheck)
  set_tests_properties(c6c-wasmcheck PROPERTIES LABELS "c6c" TIMEOUT 600
                       RESOURCE_LOCK "c6c-builddir")

  # public C99 import 闭包真语料门：unknown type name 必须归零，且残余 error 集与
  # 各依赖模块单独发射时逐条相同。与 c99ext / c99cli 共用 c6c/build/ 的产物
  # 路径，必须挂同一把 RESOURCE_LOCK，否则并发跑就是假绿/假红。
  add_test(NAME c6c-c99import
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target c99import)
  set_tests_properties(c6c-c99import PROPERTIES LABELS "c6c" TIMEOUT 900
                       RESOURCE_LOCK "c6c-builddir")

  # import 语义回归（c6c/tests/import-module.sh）：声明-only / 每模块一次 /
  # 模块前缀导出 / -c 分开编译链接 / --use-iface / C99 逐文件声明 / synthetic
  # import-heavy 的 wait4 峰值 RSS。产物全在脚本 mktemp，不写 c6c/build/；
  # 挂 c6c-builddir 锁与其它 c6c 用例串行调度。
  add_test(NAME c6c-importcheck
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target importcheck)
  set_tests_properties(c6c-importcheck PROPERTIES LABELS "c6c" TIMEOUT 900
                       RESOURCE_LOCK "c6c-builddir")

  # 预编译标准库（stdlib.c6 + C99 iface/stdemitc）：emit/abi/iface/按需链接/
  # public C99 split-c 跳过 std 分片。脚本自包含 mktemp，不写 c6c/build/。
  add_test(NAME c6c-stdlibcheck
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target stdlibcheck)
  set_tests_properties(c6c-stdlibcheck PROPERTIES LABELS "c6c" TIMEOUT 300
                       RESOURCE_LOCK "c6c-builddir")

  # tests/ 全语料 C99 门禁（111 份语料 + 3 EXPECT-C99 片段 + 315 条普通 EXPECT 片段
  # + freestanding 3 例 = 432 项检查；普通 EXPECT 逐片段 -D 兼容预检，失败非零且不落产物）。脚本只读
  # 语料、产物全在 mktemp，不写 c6c/build/，仍挂同一把 RESOURCE_LOCK 与 public
  # C99 家族一起串行，避免和写 builddir 的用例并发抢资源。
  add_test(NAME c6c-c99c6
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target c99c6)
  set_tests_properties(c6c-c99c6 PROPERTIES LABELS "c6c" TIMEOUT 900
                       RESOURCE_LOCK "c6c-builddir")

  # public C99 后端 c6c 自举（--split-c 多文件 + 并行 -c 编 stage2/stage3 +
  # 逐字节 fixpoint + native 样例）。与 tcc 形态的 regression `c99selfhost`
  # 不同；产物全在脚本 mktemp，不写 build，仍挂 c6c-builddir 锁与 C99 家族串行。
  add_test(NAME c6c-c99selfhost
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target c6c99selfhost)
  set_tests_properties(c6c-c99selfhost PROPERTIES LABELS "c6c" TIMEOUT 1800
                       RESOURCE_LOCK "c6c-builddir")

  add_test(NAME c6c-pm
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}" --target pmtest)
  # pm-tests.sh 含两次 dogfood 自编译（加载中的 CI runner 上更慢），
  # 88 项检查较重（含 install/--locked 正反/并发/新布局等）；TIMEOUT 给 1800 s 留余量，
  # 且在 -j 并发下 CTest 杀掉本用例的 pmtest 构建进程树时会连带打断 c6c-check-all 里同一 target 的构建。
  set_tests_properties(c6c-pm PROPERTIES LABELS "c6c" TIMEOUT 1800
                       RESOURCE_LOCK "c6c-builddir")

  # Linux 内核链接 + qemu 启动：重量级（gcc 基线 + 6 个 c6c .o 替换重链 + qemu 启动）。
  # 只挂 linux-kernel 标签（ctest -L c6c 不选它），但名字仍被 check-c6c 的
  # `-R "^c6c-"` 选中，且 check-all-c6c 自身也依赖 kernelvmlinux target（两者会
  # 先后各触发一次脚本）；因此不能只靠"不放 c6c 标签"避免重复，更要防并发。
  # 必须与其它 c6c-* 一样挂 RESOURCE_LOCK "c6c-builddir"：
  #   * kernelvmlinux target 默认依赖 c6c，会触发 cmake --build 重建，须与
  #     c6c-build / c6c-check-all 等串行，不能并发踩同一个 c6c/build/；
  #   * 脚本会替换并恢复 /tmp/linux-6.12 的 6 个 .o 再重链 + qemu；与 c6c-check-all
  #     并发跑会互相覆盖内核树，重负载还会把 qemu 启动等待饿成 0 字节 qemu.log 的
  #     假红（脚本默认 QEMU_TIMEOUT 已提到 60s）。
  # CI 仍可用 `ctest -R '^c6c-kernelvmlinux$'` 单独调度（无锁竞争，只跑这一条）。
  # 脚本默认只跑阶段 B（SKIP_ALL_TU=1）；依赖不全/缺内核树时 SKIP(0)，CI job 备好
  # /tmp/linux-6.12 与 pc-bios 让它真链真启动；全量 TU 阶段 A 用 SKIP_ALL_TU=0 显式诊断
  # （6.12 实测 PASS=2781/FAIL=89，失败全在 i915 前端已知缺口，如实退出 1，不伪绿）。
  add_test(NAME c6c-kernelvmlinux
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}" --target kernelvmlinux)
  set_tests_properties(c6c-kernelvmlinux PROPERTIES LABELS "linux-kernel" TIMEOUT 3600
                       RESOURCE_LOCK "c6c-builddir")

  add_test(NAME c6c-bench
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target bench-c6c)
  set_tests_properties(c6c-bench PROPERTIES LABELS "perf" TIMEOUT 1800)

  # public 进程内 C99 后端性能门禁（c6c 缺失时脚本报错退出 2，不静默跳过）。
  add_test(NAME c6c-c99perf
           COMMAND "${CMAKE_COMMAND}" --build "${CMAKE_BINARY_DIR}"
                   --target c99perf)
  set_tests_properties(c6c-c99perf PROPERTIES LABELS "perf" TIMEOUT 900)

  # 一条命令的入口（和仓库里 `check-install` 同一个风格）：
  #   cmake --build build --target check-c6c       验收 (1)(2)(3) + 上游 tests1/tests2
  #   cmake --build build --target check-c6c-perf  再加上验收 (4)
  # 用例之间无共享输出目录，按 C6_CHECK_JOBS 并发（与 C6Testing.cmake 的
  # _c6_ctest_jobs 同一口径）。本文件由 C6C.cmake 在 C6Testing.cmake 之前
  # include，不能复用那里定义的变量，故按同样的规则在这里算：C6_CHECK_JOBS
  # 优先，留空则用 C6Options.cmake 算好的 CPU 核数；只有非空才追加 -j。
  set(_c6c_ctest_jobs "${C6_CHECK_JOBS}")
  if("${_c6c_ctest_jobs}" STREQUAL "")
    set(_c6c_ctest_jobs "${C6_TCC_JOBS}")
  endif()
  set(_c6c_ctest_jflag)
  if(NOT "${_c6c_ctest_jobs}" STREQUAL "")
    list(APPEND _c6c_ctest_jflag -j "${_c6c_ctest_jobs}")
  endif()

  add_custom_target(check-c6c
    COMMAND "${CMAKE_CTEST_COMMAND}" ${_c6c_ctest_jflag}
            --output-on-failure -R "^c6c-" -LE perf
    DEPENDS c6c
    VERBATIM USES_TERMINAL
    COMMENT "c6c: 验收 (1)(2)(3)：fixpoint / 全部后端 / 语料 / 编出 tcc + 第三代 selfhost / 上游 tests1·tests2")

  # CMake target 名不能含 `/`，但 GNU make 会优先读取 GNUmakefile。先包含
  # CMake 生成的 Makefile，保留 default_target、全部内建规则与 `<target>/fast`
  # 语义；兼容入口只依赖原 target，不另写 COMMAND，也不递归调用 make。
  if(CMAKE_GENERATOR STREQUAL "Unix Makefiles")
    file(CONFIGURE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/GNUmakefile"
         CONTENT [=[include Makefile

check-c6c/feat: check-c6c
.PHONY : check-c6c/feat
]=])
  endif()

  add_custom_target(check-c6c-perf
    COMMAND "${CMAKE_CTEST_COMMAND}" ${_c6c_ctest_jflag}
            --output-on-failure -R "^c6c-|^c6c$"
    COMMAND "${CMAKE_CTEST_COMMAND}" ${_c6c_ctest_jflag}
            --output-on-failure -L perf
    DEPENDS c6c
    VERBATIM USES_TERMINAL
    COMMENT "c6c: 上面全部 + 验收 (4) 性能/内存")
endif()
