# wasm 目标：直接调用 scripts/ 下的两个脚本。
#
# wasm 运行库（libtcc1-<arch>.a）与冒烟测试都用 tcc/c6 当编译器；tcc 已退出
# 主构建，需要先在 tcc 目录手动 make。这里不依赖 c6/c6c，只在执行前检查
# tcc/c6 是否存在。

# wasm：CMake 直接调用 scripts/ 下的两个脚本。LLVMCC / LLVMAR /
# NODE / WASM_TRIPLE 都从 -D 参数注入脚本的环境。
set(_c6_wasm_env "${CMAKE_COMMAND}" -E env)
if(NOT "${C6_LLVMCC}" STREQUAL "")
  list(APPEND _c6_wasm_env "LLVMCC=${C6_LLVMCC}")
endif()
if(NOT "${C6_LLVMAR}" STREQUAL "")
  list(APPEND _c6_wasm_env "LLVMAR=${C6_LLVMAR}")
endif()
if(NOT "${C6_NODE}" STREQUAL "")
  list(APPEND _c6_wasm_env "NODE=${C6_NODE}")
endif()
if(NOT "${C6_WASM_TRIPLE}" STREQUAL "")
  set(_c6_wasm_args "${C6_WASM_TRIPLE}")
else()
  set(_c6_wasm_args "")
endif()

set(_c6_wasm_check
  "if [ ! -x tcc/c6 ]; then echo 'c6: 需要先在 tcc 目录手动构建：cd tcc && make' >&2; exit 1; fi")

add_custom_target(wasmrt
  COMMAND sh -c "${_c6_wasm_check}"
  COMMAND ${_c6_wasm_env}
          "${CMAKE_CURRENT_SOURCE_DIR}/scripts/build-wasm-runtime.sh"
          ${_c6_wasm_args}
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
  COMMENT "c6: 编 wasm 交叉运行库 tcc/libtcc1-<arch>.a"
  VERBATIM USES_TERMINAL)
add_custom_target(wasmtest
  COMMAND sh -c "${_c6_wasm_check}"
  COMMAND ${_c6_wasm_env}
          "${CMAKE_CURRENT_SOURCE_DIR}/scripts/wasm-smoke.sh" ${_c6_wasm_args}
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
  COMMENT "c6: --emit-llvm -> .wasm -> node 端到端冒烟"
  VERBATIM USES_TERMINAL)
