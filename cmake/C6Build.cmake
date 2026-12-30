# 构建入口：c6c 由 C6C.cmake / C6CBuild.cmake 定义并挂到 ALL；这里的 c6 / build
# 只是它的兼容别名（依赖在 C6CBuild.cmake 里挂到 c6c 上）。tcc 已退出主构建，
# 需要时在 tcc/ 目录手动 make。

add_custom_target(c6 ALL)
add_custom_target(build)

# tcc 已退出主构建；这些旧入口保留同名 target，只打印手动构建提示。
add_custom_target(build-plain
  COMMAND "${CMAKE_COMMAND}" -E echo
    "c6: tcc 已退出主构建；手动构建：cd tcc && make（plain 模式 make EXTRA-DEFS=）；tests2 手动：make -C tcc/tests/tests2 tests2.all"
  VERBATIM)

foreach(_mode IN ITEMS ext plain)
  add_custom_target("mode-${_mode}"
    COMMAND "${CMAKE_COMMAND}" -E echo
      "c6: tcc 已退出主构建；手动构建：cd tcc && make（plain 模式 make EXTRA-DEFS=）；tests2 手动：make -C tcc/tests/tests2 tests2.all"
    VERBATIM)
endforeach()

add_custom_target(c99
  COMMAND "${CMAKE_COMMAND}" -E echo
    "c6: tcc 已退出主构建；C99 输出后端属于 tcc/c6，手动构建后可用（cd tcc && make）；用法见 docs/reference/cli.md"
  VERBATIM)

add_custom_target(test-plain
  COMMAND "${CMAKE_COMMAND}" -E echo
    "c6: tcc 已退出主构建；test-plain 需手动：make -C tcc EXTRA-DEFS= && make -C tcc/tests/tests2 tests2.all"
  VERBATIM)
