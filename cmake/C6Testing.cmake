# CTest 是唯一的测试调度器（c6c 形态：tcc 已退出主构建）。
#
# 用例实现仍在 tests/regression.sh（纯 shell），但注册、并发、互斥、超时、
# 日志、过滤、重跑全部交给 CTest；不再为每个用例注册一个 custom target，
# 也不再用 shell 的 xargs -P + 递归调用来做聚合。
#
#   ctest --test-dir build -L regression-c6c --output-on-failure
#   ctest --test-dir build -L c6c -LE perf --output-on-failure
#   ctest --test-dir build -R '^c6c-regression/' --output-on-failure
#   ctest --test-dir build --rerun-failed --output-on-failure
#
# c6c 回归清单单一数据源：c6c/tests/regression-c6c.list。

set(_c6_regression_script "${CMAKE_CURRENT_SOURCE_DIR}/tests/regression.sh")
if(NOT EXISTS "${_c6_regression_script}")
  message(FATAL_ERROR "c6: 缺回归用例脚本 ${_c6_regression_script}")
endif()

# ---------------------------------------------------------------------------
# 1. 读取脚本里的分组清单（作为兼容 target 与标签校验的元数据）
# ---------------------------------------------------------------------------

file(STRINGS "${_c6_regression_script}" _c6_meta_lines
     REGEX "^C6_(STD_TARGETS|CHECK_PARALLEL|TEST_ALL)=\"")
foreach(_line IN LISTS _c6_meta_lines)
  string(REGEX MATCH "^C6_([A-Z_]+)=\"([^\"]*)\"" _unused "${_line}")
  set(_meta_name "${CMAKE_MATCH_1}")
  set(_meta_value "${CMAKE_MATCH_2}")
  string(STRIP "${_meta_value}" _meta_value)
  string(REGEX REPLACE "[ \t]+" ";" _c6_group_${_meta_name} "${_meta_value}")
endforeach()
foreach(_required IN ITEMS STD_TARGETS CHECK_PARALLEL TEST_ALL)
  if(NOT DEFINED _c6_group_${_required})
    message(FATAL_ERROR "c6: tests/regression.sh 缺 C6_${_required} 分组清单")
  endif()
endforeach()

# ---------------------------------------------------------------------------
# 2. 扫描用例分支
# ---------------------------------------------------------------------------

file(STRINGS "${_c6_regression_script}" _c6_case_lines
     REGEX "^[A-Za-z0-9_.-]+\\)$")
set(_c6_cases "")
foreach(_line IN LISTS _c6_case_lines)
  string(REGEX MATCH "^([A-Za-z0-9_.-]+)\\)$" _unused "${_line}")
  # if(MATCHES) 会覆盖 CMAKE_MATCH_1，先存进普通变量。
  set(_case "${CMAKE_MATCH_1}")
  if(NOT _case MATCHES "^__" AND NOT _case MATCHES "^(check-all|test-all|check-std-serial)$")
    list(APPEND _c6_cases "${_case}")
  endif()
endforeach()
list(REMOVE_DUPLICATES _c6_cases)

# test-plain 会重建上游模式编译器，不能和其它用例并发，也不适合当普通
# CTest 用例（构建动作不是测试）。保留成独立目标，见 C6Build.cmake。
list(REMOVE_ITEM _c6_cases "test-plain")

# aux：不属于任何分组清单、也不该进聚合门禁的用例。
#   check-tcc   只检查源码完整性
#   ubcheck     std-ub 的派生封装
#   safegate    运行时 -b 冒烟
#   bench-async 需要 g++/rustc/go/uya 等额外工具链，是有副作用的性能基准
#   bench-http  需要 wrk/python3 等工具，起真实服务端打流的 HTTP 异步基准；
#               被测对象是 c6c，主构建里单独注册（见第 4 节）
# 它们仍可用 ctest -R / --target <用例> 单独运行。
set(_c6_aux_cases check-tcc ubcheck safegate bench-async bench-http)

# 被测 c6 程序内部写死了相对 CWD 的 build/... 路径：std/os/{io,fs,walk,
# lock,mmap,temp}.c6 与 std/net/{assets,resolver,uds}.c6 的 test 块（只有
# stdtest 的 `-test` 会执行），以及 examples/{stdkit,stdclient,stdserve,
# stdfsx}.c6 的 main。C6_CASE_OUT 覆盖不了它们，只能给这 5 个用例加一把
# 共享锁；其余 100+ 用例仍可全并发。
set(_c6_source_tree_writers
  stdtest std-kit std-client std-serve std-fsx)

# C6_CHECK_PARALLEL 是历史上验证过可并发的用例白名单：消费它打 parallel
# 标签（ctest -L parallel），并校验清单没有随用例重命名而腐烂。
foreach(_case IN LISTS _c6_group_CHECK_PARALLEL)
  if(NOT _case IN_LIST _c6_cases)
    message(FATAL_ERROR
      "c6: C6_CHECK_PARALLEL 里的用例 '${_case}' 在 regression.sh 中不存在")
  endif()
endforeach()
foreach(_case IN LISTS _c6_aux_cases _c6_source_tree_writers)
  if(NOT _case IN_LIST _c6_cases)
    message(FATAL_ERROR "c6: 标注用例 '${_case}' 在 regression.sh 中不存在")
  endif()
endforeach()

list(LENGTH _c6_cases C6_REGRESSION_CASE_COUNT)
list(LENGTH _c6_aux_cases C6_AUX_CASE_COUNT)

# ---------------------------------------------------------------------------
# 3. 注入环境：CTest 的 ENVIRONMENT 属性，替代 cmake -E env 包装
# ---------------------------------------------------------------------------

# C6_TCC_DIR_REL 由 C6Options.cmake 统一计算：regression.sh 里有
# `$PWD/$C6_TCC_DIR/c6` 这类写法，必须用相对源码根的路径。
set(_c6_tcc_dir_env "${C6_TCC_DIR_REL}")

# 输出目录按用例隔离，在下面 foreach 里逐用例注入；这里只放真正共用的变量。
set(_c6_test_env
  "C6_TCC_DIR=${_c6_tcc_dir_env}"
  "C6_MAKE=${C6_MAKE_EXECUTABLE}"
  "C6_SELFTEST=${C6_SELFTEST}"
  "C6_ERRBASE=${C6_ERRBASE}"
  "C6_HOSTCC=${C6_HOSTCC}"
  "C6_CFLAGS=-g -O0 -Wall -Wno-unused-result"
  "C6_LLVMCC=${C6_LLVMCC}"
  "C6_NODE=${C6_NODE}"
  "C6_WASM_TRIPLE=${C6_WASM_TRIPLE}"
)

# regression.sh 里部分 $C6_OUT/... 引用没有加引号，含空格的构建目录会让
# 这些用例以难以诊断的方式失败，这里提前给出明确提示。
if(CMAKE_CURRENT_BINARY_DIR MATCHES "[ \t;]")
  message(WARNING
    "c6: 构建目录路径含空格或分号：${CMAKE_CURRENT_BINARY_DIR}\n"
    "  regression.sh 的部分路径未加引号，请把构建目录放到无空格路径下。")
endif()

set(_c6_ctest_jobs "${C6_CHECK_JOBS}")
if("${_c6_ctest_jobs}" STREQUAL "")
  set(_c6_ctest_jobs "${C6_JOBS}")
endif()

# ---------------------------------------------------------------------------
# 4. 注册测试：c6c 回归清单 + bench-http
# ---------------------------------------------------------------------------

# c6c 已经全绿的那一批（单一数据源：c6c/tests/regression-c6c.list），label
# `regression-c6c`（同时带 `c6c`，所以 `ctest -L c6c` 也能捎上）。
# 还没绿的不注册——不注册必红用例，缺口清单在 c6c/docs/todo.md。
set(_c6_c6c_list "${CMAKE_CURRENT_SOURCE_DIR}/c6c/tests/regression-c6c.list")
set(_c6_c6c_cases "")
if(EXISTS "${_c6_c6c_list}")
  # 只认"整行就是一个用例名"的行：注释行里有空格和中文，正好被这条滤掉
  file(STRINGS "${_c6_c6c_list}" _c6_c6c_lines REGEX "^[a-z0-9][a-z0-9-]*$")
  foreach(_line IN LISTS _c6_c6c_lines)
    list(APPEND _c6_c6c_cases "${_line}")
  endforeach()
endif()
list(LENGTH _c6_c6c_cases _c6_c6c_count)
set(C6_C6C_REGRESSION_COUNT "${_c6_c6c_count}")

if(BUILD_TESTING)
  foreach(_case IN LISTS _c6_c6c_cases)
    set(_case_root "${CMAKE_CURRENT_BINARY_DIR}/tests/${_case}")
    file(MAKE_DIRECTORY "${_case_root}")
    set(_case_env ${_c6_test_env}
      "C6_CC=${C6C_BIN}"
      "C6_CASE_OUT=${_case_root}"
      "C6_TMP=${_case_root}/tmp")
    add_test(NAME "c6c-regression/${_case}"
             COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/regression.sh" "${_case}")
    set_tests_properties("c6c-regression/${_case}" PROPERTIES
      WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
      ENVIRONMENT "${_case_env}"
      LABELS "regression-c6c;c6c"
      TIMEOUT 1800)
  endforeach()
  # bench-http（HTTP 层异步基准，bench/http/run.sh）的被测对象是 c6c。
  # 入口仍是 tests/regression.sh 的 `bench-http)` 分支；标签 aux;bench，
  # 不进 `ctest -L c6c` 门禁，只打一轮（约 1 分钟）。
  set(_c6_bench_http_root "${CMAKE_CURRENT_BINARY_DIR}/tests/bench-http")
  file(MAKE_DIRECTORY "${_c6_bench_http_root}")
  add_test(NAME bench-http
           COMMAND "${_c6_regression_script}" bench-http)
  set_tests_properties(bench-http PROPERTIES
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    ENVIRONMENT "C6_CC=${C6C_BIN};BENCH_HTTP_REPEAT=1;C6_CASE_OUT=${_c6_bench_http_root}"
    LABELS "regression;aux;bench"
    TIMEOUT 600)
  message(STATUS
    "c6: 注册 ${_c6_c6c_count} 个 c6c 回归用例（label `regression-c6c`，被测编译器 "
    "${C6C_BIN}）+ bench-http；c6c 的其余验收用 `ctest -L c6c -LE perf` 或 "
    "`cmake --build build --target check-all-c6c`")
endif()

# ---------------------------------------------------------------------------
# 5. 兼容入口：无论 BUILD_TESTING 是否开启都保留同名目标
# ---------------------------------------------------------------------------
# 文档与旧流程里大量使用 `cmake --build build --target <用例>`。只有 bench-http
# 在有测试时转发给同一个 CTest 用例（保证「只有一个调度器」）；其余回归用例
# 是 tcc 侧入口，tcc 已退出主构建，目标只打印提示。新代码应直接用 ctest -R / -L。

set(_c6_reserved_targets
  test all clean help install package package_source
  build build-plain c6 c99
  wasmrt wasmtest distclean mode-ext mode-plain
  check-install c6-clean clean-all c6-help tcc-clean tcc-distclean
  check-all test-all check-std-serial test-plain check-aux
  fast check-all-c6c check-c6c
  # 这四个名字归 c6c 的验收（cmake/C6C.cmake 定义的 target）：它们跑的是 c6c
  # 自己的脚本，不转发给 CTest 用例。
  selfhost selftest stdtest c99test)
foreach(_case IN LISTS _c6_cases)
  if(NOT _case IN_LIST _c6_reserved_targets)
    if(_case STREQUAL "bench-http")
      if(BUILD_TESTING)
        add_custom_target("${_case}"
          COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${CMAKE_CURRENT_BINARY_DIR}"
                  -R "^${_case}$" --output-on-failure
          WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
          COMMENT "c6: ctest -R ^${_case}$（兼容入口）"
          VERBATIM USES_TERMINAL)
      else()
        add_custom_target("${_case}"
          COMMAND "${CMAKE_COMMAND}" -E echo
            "c6: 测试未注册，请用 -DBUILD_TESTING=ON 重新配置"
          VERBATIM)
      endif()
    else()
      add_custom_target("${_case}"
        COMMAND "${CMAKE_COMMAND}" -E echo
          "c6: tcc 已退出主构建；'${_case}' 是 tcc 侧用例（未注册）。c6c 用例见 c6c-regression/<case>（ctest -L c6c 或 check-all-c6c）"
        VERBATIM)
    endif()
    add_dependencies("${_case}" c6)
    if(_case STREQUAL "bench-http")
      # bench/http/run.sh 要拿 c6c 编服务端：先把它编出来（-O2 探针也靠它）
      add_dependencies("${_case}" c6c)
    endif()
  endif()
endforeach()

# ---------------------------------------------------------------------------
# 6. 聚合入口：tcc 侧旧入口只打印提示，指向 c6c 的门禁
# ---------------------------------------------------------------------------

function(c6_add_ctest_target target)
  add_custom_target("${target}"
    COMMAND "${CMAKE_COMMAND}" -E echo
      "c6: ${target} 是 tcc 侧的聚合入口（tcc 已退出主构建）；"
      "c6c 的验收用 `ctest -L c6c -LE perf`、`cmake --build build --target check-all-c6c` 或 `fast`"
    VERBATIM)
endfunction()

c6_add_ctest_target(check-all)
c6_add_ctest_target(test-all)
c6_add_ctest_target(check-std-serial)
c6_add_ctest_target(check-aux)
