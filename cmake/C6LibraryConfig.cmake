# 生成并安装 CMake 包配置（find_package(c6)）与 pkgconf 元数据。
#
# 主构建只产出 c6c：find_package(c6) 是兼容面，描述的是 c6c 的嵌入库
# libc6c（c6_* API）；没有 libtcc / libtcc.h，请求 libtcc 组件会失败。
#
# c6c 自己的包名（find_package(c6c) / c6c.pc）见 C6CInstall.cmake；两边的
# 生成机制是同一套：cmake/C6Metadata.cmake 的 c6_install_cmake_package() 与
# c6_install_pc()。
#
# 注意：这里的 ${...} 是**配置期**展开，\${...} 才是留给 pkgconf 的变量引用。
set(C6_PC_LIBS "-lc6c")
set(C6_PC_VARS "c6=\${bindir}/c6")

# ---------------------------------------------------------------------------
# 1. CMake 库配置：find_package(c6) -> c6::c6lib / c6::compiler
# ---------------------------------------------------------------------------

if(C6_INSTALL_CMAKE_PACKAGE)
  set(C6_BINDIR "${CMAKE_INSTALL_FULL_BINDIR}")
  # 库与宿主头都在 <prefix>/c6/ 下；@PACKAGE_*@ 仍以安装前缀（而不是 c6/
  # 子目录）为基准重定位，所以这里必须传 prefix 内的绝对路径。
  set(C6_LIBDIR "${CMAKE_INSTALL_PREFIX}/${C6_LIBDIR_REL}")
  set(C6_INCLUDEDIR "${CMAKE_INSTALL_PREFIX}/${C6_INCLUDEDIR_REL}")
  # C6CheckInstall.cmake 的 check-install 要按这个落点核对安装树
  set(C6_PACKAGE_DIR "${C6_LIBDIR_REL}/cmake/c6")
  c6_install_cmake_package(c6 "${C6_PACKAGE_DIR}"
    c6Config.cmake.in c6Targets.cmake.in
    C6_BINDIR C6_LIBDIR C6_INCLUDEDIR)
endif()

# ---------------------------------------------------------------------------
# 2. pkgconf 库配置：pkgconf --cflags --libs c6 / c6lib
# ---------------------------------------------------------------------------

if(C6_INSTALL_PKGCONF)
  c6_install_pc(c6 "c6"
    "c6 - TinyCC-compatible C compiler (c6c embeddable library)"
    "${C6_PC_LIBS}" "${C6_PC_VARS}")

  # c6c 的嵌入库：pkgconf --cflags --libs c6lib → -lc6c
  if(C6_INSTALL_C6LIB)
    c6_install_pc(c6lib "c6lib"
      "c6lib - c6c embeddable compiler (c6_* API)"
      "-lc6c" "c6=\${bindir}/c6")
  endif()
endif()
