# c6 配置参数与安装路径：所有 cache 变量、平台检查、路径归一化。
# 只在 CMakeLists.txt 的顶层作用域被 include 一次。
#
# 主构建只构建/安装/打包 c6c；tcc 源码树只当语料与夹具保留，不再由 CMake
# 配置、构建或安装（需要 tcc 时在 tcc/ 目录手动 make）。

# ---------------------------------------------------------------------------
# 1. 选项
# ---------------------------------------------------------------------------

# tcc 源码树只作语料/夹具：c6c 的语料用例 `#include "config.h"` 要用，
# 由 tcc/configure 生成配置，构建与安装都不再走主 CMake。
set(C6_TCC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/tcc")
set(C6_TCC_DIR_REL "tcc")

option(C6_INSTALL_CMAKE_PACKAGE "安装 c6Config.cmake / c6Targets.cmake 与 c6c 包配置" ON)
option(C6_INSTALL_PKGCONF "安装 c6.pc / c6lib.pc / c6c.pc" ON)
option(C6_INSTALL_C6LIB "安装 c6c 的嵌入库 libc6c.a/.so 与头文件（c6lib.h）" ON)
option(C6_INSTALL_DOCS "安装 c6 的 docs/、README、CHANGELOG 与 license" ON)
set(C6_PACKAGE_NAME "c6c" CACHE STRING
    "包名（TGZ/DEB/RPM 与 <datarootdir>/doc/<名>）；默认 c6c")
if(NOT C6_PACKAGE_NAME)
  set(C6_PACKAGE_NAME "c6c")
endif()
# 安装树统一收敛到 <prefix>/c6/（bin/ 除外）；这些目录默认都在 c6/ 下面。
set(C6_INSTALL_C6_DOCDIR "" CACHE STRING
    "c6 自己的文档目录；留空 = <prefix>/c6/share/doc/<包名>（c6c）；相对值按安装前缀解析")

ProcessorCount(_c6_ncpu)
if(_c6_ncpu EQUAL 0)
  set(_c6_ncpu 4)
endif()
set(C6_JOBS "${_c6_ncpu}" CACHE STRING "CTest / 子 make 的 -j 并发数")

# 回归用例脚本 tests/regression.sh 用到的变量。C6Testing.cmake 通过
# CTest 的 ENVIRONMENT 属性注入；脚本里都带同名默认值，单独运行也能工作。
set(C6_HOSTCC "gcc" CACHE STRING
    "自举 / c6selfcheck 的宿主编译器（原 HOSTCC）")
set(C6_SELFTEST "tests/run-tests.sh" CACHE STRING "自测脚本（原 SELFTEST）")
set(C6_ERRBASE "tests/run-errbase.sh" CACHE STRING "errbase 脚本（原 ERRBASE）")
set(C6_CHECK_JOBS "" CACHE STRING
    "check-all / test-all 的 CTest -j 并发数；留空 = C6_JOBS")
set(C6_LLVMCC "" CACHE STRING "wasm 运行库用的 clang；留空交给脚本探测")
set(C6_LLVMAR "" CACHE STRING "wasm 运行库用的 llvm-ar；留空交给脚本探测")
set(C6_NODE "" CACHE STRING "wasm 冒烟测试用的 node；留空交给脚本探测")
set(C6_WASM_TRIPLE "" CACHE STRING
    "wasm 目标 triple；留空则用 scripts/ 脚本自己的默认值")

find_program(C6_MAKE_EXECUTABLE NAMES gmake make REQUIRED)
if(NOT EXISTS "${C6_TCC_DIR}/Makefile")
  message(FATAL_ERROR
    "找不到 tcc 源码树：${C6_TCC_DIR}/Makefile 缺失。")
endif()

# 把绝对安装目录换成相对 prefix 的形式，交给 install() 用；这样
# cmake --install --prefix 与 DESTDIR 都能正常工作。
function(c6_prefix_relative out path)
  if(IS_ABSOLUTE "${path}")
    file(RELATIVE_PATH _rel "${CMAKE_INSTALL_PREFIX}" "${path}")
  else()
    set(_rel "${path}")
  endif()
  set(${out} "${_rel}" PARENT_SCOPE)
endfunction()

# 归一化写回 cache，而不是用普通 set() 遮蔽用户传入的 cache 值：后者会让
# 第二次 configure 又读到未归一化的旧值，CMakeCache 里也看不出 -D 的结果。
set(_c6_c6docdir_doc
    "c6 自己的文档目录；留空 = <prefix>/c6/share/doc/<包名>（c6c）；相对值按安装前缀解析")
if(NOT C6_INSTALL_C6_DOCDIR)
  set(C6_INSTALL_C6_DOCDIR
      "${CMAKE_INSTALL_PREFIX}/c6/share/doc/${C6_PACKAGE_NAME}"
      CACHE STRING "${_c6_c6docdir_doc}" FORCE)
elseif(NOT IS_ABSOLUTE "${C6_INSTALL_C6_DOCDIR}")
  set(C6_INSTALL_C6_DOCDIR "${CMAKE_INSTALL_PREFIX}/${C6_INSTALL_C6_DOCDIR}"
      CACHE STRING "${_c6_c6docdir_doc}" FORCE)
endif()

# install(DESTINATION) 与 configure_package_config_file(PATH_VARS) 都以
# 「目录位于 CMAKE_INSTALL_PREFIX 内」为前提；prefix 外的绝对路径会让
# DESTDIR / CPack 的内容落到前缀之外，c6Config.cmake 也无法重定位。
# pkgconf 的 ${pcfiledir} 以这里为基准反推 prefix：从 c6/lib/pkgconfig 往上
# 三级正好是安装根，装到别的 prefix / DESTDIR 暂存树后仍然指向真正的前缀。
set(C6_PKGCONFIG_DIR "${CMAKE_INSTALL_PREFIX}/c6/lib/pkgconfig")

foreach(_c6_dir IN ITEMS C6_INSTALL_C6_DOCDIR C6_PKGCONFIG_DIR)
  file(RELATIVE_PATH _c6_dir_rel "${CMAKE_INSTALL_PREFIX}" "${${_c6_dir}}")
  if(_c6_dir_rel MATCHES "^\\.\\./" OR IS_ABSOLUTE "${_c6_dir_rel}")
    message(FATAL_ERROR
      "c6: ${_c6_dir}=${${_c6_dir}} 不在安装前缀 ${CMAKE_INSTALL_PREFIX} 内。"
      "请改用相对路径，或把 CMAKE_INSTALL_PREFIX 设为包含它的位置。")
  endif()
endforeach()

# 除 bin/ 外，所有安装文件都落在 prefix 下固定的 c6/ 树里。c6c 的自带数据
# （头文件与 rt.c6）就在 c6/include 与 c6/lib，与 `c6c install` 的布局一致；
# c6c 按 argv[0] 找 <bin>/../c6/...，旧的 <bin>/../lib/c6/... 只作为读取兼容，
# 不再作为安装落点。宿主 C 头（c6lib.h）单独走 c6/host/include，不能和 c6
# 语言头混放，否则 pkgconf 的 -I 会让 c6 的 stdio.h 盖掉系统头。
# 固定相对路径不依赖 GNUInstallDirs 的 libdir，对 DESTDIR /
# cmake --install --prefix / CPack 都是前缀内安全路径。
set(C6_C6DATADIR_REL "c6")

c6_prefix_relative(C6_BINDIR_REL "${CMAKE_INSTALL_FULL_BINDIR}")
c6_prefix_relative(C6_LIBDIR_REL "${CMAKE_INSTALL_PREFIX}/c6/lib")
c6_prefix_relative(C6_INCLUDEDIR_REL "${CMAKE_INSTALL_PREFIX}/c6/host/include")
c6_prefix_relative(C6_C6_DOCDIR_REL "${C6_INSTALL_C6_DOCDIR}")
c6_prefix_relative(C6_PKGCONFIG_DIR_REL "${C6_PKGCONFIG_DIR}")
