# 辅助目标：清理与帮助。主 CMake 只清 c6c 的产物；tcc 的清理给出手动命令提示。

# 回归用例的产物都落在 CMake 构建目录下（每用例一个 tests/<用例>/ 子目录），
# 用 CMAKE_CURRENT_BINARY_DIR 而不是硬编码源码树里的 build/。
set(_c6_tree_artifacts "${CMAKE_CURRENT_BINARY_DIR}/tests")

add_custom_target(c6-clean
  COMMAND "${CMAKE_COMMAND}" -E rm -rf ${_c6_tree_artifacts}
  COMMAND "${CMAKE_COMMAND}" -E rm -rf "${CMAKE_CURRENT_SOURCE_DIR}/c6c/build"
  COMMENT "c6: 清理回归产物与 c6c/build"
  VERBATIM USES_TERMINAL)

add_custom_target(clean-all
  COMMAND "${CMAKE_COMMAND}" -E rm -rf ${_c6_tree_artifacts}
  COMMAND "${CMAKE_COMMAND}" -E rm -rf "${CMAKE_CURRENT_SOURCE_DIR}/c6c/build"
  COMMENT "c6: 清理回归产物与 c6c/build"
  VERBATIM USES_TERMINAL)
add_custom_target(distclean)
add_dependencies(distclean clean-all)

# tcc 已退出主构建，它的清理仍走 tcc/Makefile；这里只给手动命令提示。
add_custom_target(tcc-clean
  COMMAND "${CMAKE_COMMAND}" -E echo
    "c6: tcc 已退出主构建；清理 tcc 目标文件请手动：make -C tcc clean"
  VERBATIM)
add_custom_target(tcc-distclean
  COMMAND "${CMAKE_COMMAND}" -E echo
    "c6: tcc 已退出主构建；清理 tcc 配置与产物请手动：make -C tcc distclean"
  VERBATIM)

# `help` 是 CMake 内置目标（`--target help` 列出全部 target）；c6-help 打印
# 常用命令与用例分组，文本单独放在 cmake/C6Help.txt，不再依赖任何 Makefile。
add_custom_target(c6-help
  COMMAND "${CMAKE_COMMAND}" -E cat "${CMAKE_CURRENT_SOURCE_DIR}/cmake/C6Help.txt"
  VERBATIM USES_TERMINAL)
