# check-install：把 install() 结果装进 DESTDIR 暂存树，再校验安装清单、
# 用装出去的编译器编译运行、跑 find_package(c6[c]) 消费方与版本负例、
# 核对 pkgconf 的 prefix 重定位，并断言除 bin/ 外所有文件都落在 <prefix>/c6/。
# 两种 flavour 都跑：默认 C6_ENABLE_TCC=OFF（用户报的场景，装的是 c6c），
# 以及显式 -DC6_ENABLE_TCC=ON 的 tcc 形态。CI 与本地共用这一条验收链路。
set(C6_INSTALL_PREFIX_REL "${CMAKE_INSTALL_PREFIX}")
string(REGEX REPLACE "^/+" "" C6_INSTALL_PREFIX_REL "${C6_INSTALL_PREFIX_REL}")
# c6c 自带数据的 prefix 相对目录（C6Options.cmake 里定为 c6）；check-install
# 模板据此核对 <stage>/<prefix>/c6/{lib/rt.c6,include/...}。
if(NOT C6_C6DATADIR_REL)
  set(C6_C6DATADIR_REL "c6")
endif()
# 安装树的顶层目录，来自规范布局：bin/ 与 c6/ 是唯一允许的两棵子树。
set(C6_C6ROOT_REL "${C6_C6DATADIR_REL}")
# 宿主头目录：规范布局里与 c6 语言头分开，不跟着 GNUInstallDirs 的 includedir。
set(C6_HOST_INCLUDEDIR_REL "${C6_C6DATADIR_REL}/host/include")
# c6c 的包配置落点（C6CInstall.cmake 只在"这次会装 c6c"时设 C6C_PACKAGE_DIR；
# 没设时留空，脚本里按空值跳过 find_package(c6c) 那一段）。
if(NOT DEFINED C6_PACKAGE_DIR)
  set(C6_PACKAGE_DIR "")
endif()
if(NOT DEFINED C6C_PACKAGE_DIR)
  set(C6C_PACKAGE_DIR "")
endif()
configure_file("${CMAKE_CURRENT_SOURCE_DIR}/cmake/c6-check-install.cmake.in"
               "${CMAKE_CURRENT_BINARY_DIR}/c6-check-install.cmake" @ONLY)
add_custom_target(check-install
  COMMAND "${CMAKE_COMMAND}" -P "${CMAKE_CURRENT_BINARY_DIR}/c6-check-install.cmake"
  WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
  COMMENT "c6: 校验 DESTDIR 安装树布局与 CMake / pkgconf 库配置"
  VERBATIM USES_TERMINAL)
# check-install 走的是「全新构建目录 + 只建这一个 target」的路径：它要装的
# 每个产物都必须由依赖图里的 target 生成，否则 install() 会在缺失文件上失败。
#   * c6：两种 flavour 都装它（默认 flavour 里就是 c6c 本体）；
#   * c6c-lib：libc6c.a/.so 是独立 target（不是 c6 的副产物），装了嵌入库
#     （C6_INSTALL_C6LIB）就必须一并建出来，否则 install 报
#     「file INSTALL cannot find .../c6c/build/libc6c.a」。
add_dependencies(check-install c6)
if(C6_INSTALL_C6LIB)
  add_dependencies(check-install c6c-lib)
endif()
