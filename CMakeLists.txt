# c6 —— 带语言扩展的 TinyCC
#
# CMake 是仓库唯一的构建入口。tcc/CMakeLists.txt 按上游 configure 的规则生成
# config.mak / config.h / config.texi（不再运行 configure 脚本），编译仍由上游
# tcc/Makefile 完成；configure 与 Makefile 源码一行不改，参数都从 c6 侧传入。
#
# 本文件只做三件事：加载 CMake 内置模块、按顺序 include 各阶段模块、打印汇总。
#   C6Options          参数与安装路径
#   C6Tcc              add_subdirectory(tcc)，传参数并读回 tcc 导出的产物信息
#   C6Build            构建目标（薄封装 tcc-build）
#   C6C                c6c（用 c6 写的自举编译器）的编译目标与 CTest 验收
#   C6Install          install() 清单
#   C6LibraryConfig    find_package(c6) / pkgconf 库配置
#   C6Wasm             wasm 目标（直调 scripts/）
#   C6UtilityTargets   清理 / c6-help
#   C6CheckInstall     DESTDIR 安装树校验
#   C6Testing          原生 CTest：日常用例 + 完整回归矩阵
#   C6Packaging        TGZ / DEB / RPM 打包
#
# 仓库根的 Makefile 只是 GNU make 兼容转发入口（`make check-c6c/feat` → 下面的
# check-c6c target），不含构建逻辑；回归用例的实现在 tests/regression.sh
# （纯 shell），调度由 CTest 负责。scripts/bootstrap.sh 已移除，功能由
# tcc/CMakeLists.txt 取代。
#
#   cmake -S . -B build
#   cmake --build build --parallel
#   ctest --test-dir build -L daily --output-on-failure
#   ctest --test-dir build -L regression -j 8 --output-on-failure
#   cpack --config build/CPackConfig.cmake -G DEB -B packages
#   DESTDIR="$PWD/pkg" cmake --install build

cmake_minimum_required(VERSION 3.20)

# 版本以根目录 VERSION 为唯一来源：那是 c6 自己的发布版本（打包、pkgconf、
# c6Config.cmake、`c6 -v` 都用它）。tcc/VERSION 是内嵌上游 TinyCC 的兼容
# 版本，只影响 tcc 侧（TCC_VERSION 宏、libtcc 命名、tcc 文档），因为 c6 的
# 发布节奏跟上游 tcc 无关。
# CMake 的 project(VERSION) 只接受数值段，rc 之类的预发布后缀仍由
# C6_VERSION_RAW 保留给打包用。
file(READ "${CMAKE_CURRENT_LIST_DIR}/VERSION" _c6_version_raw)
string(STRIP "${_c6_version_raw}" _c6_version_raw)
string(REGEX MATCH "^[0-9]+(\\.[0-9]+)+" _c6_version_numeric "${_c6_version_raw}")
project(c6
  VERSION "${_c6_version_numeric}"
  DESCRIPTION "c6 - TinyCC with language extensions"
  HOMEPAGE_URL "https://github.com/c6lang/c6"
  LANGUAGES C)
set(C6_VERSION_RAW "${_c6_version_raw}")

if(NOT UNIX)
  message(FATAL_ERROR
    "c6 的 CMake 包装层只对应 tcc/Makefile 的 install-unx 路径。")
endif()

# 默认装到用户目录：可执行文件落 ~/.local/bin，其余按 GNUInstallDirs 的
# <prefix>/lib、<prefix>/share 等布局。显式 -DCMAKE_INSTALL_PREFIX（含 CI 与
# 打包用的 /usr）或同名环境变量优先；HOME 未定义时沿用 CMake 自身默认值。
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  if(DEFINED ENV{HOME} AND NOT "$ENV{HOME}" STREQUAL "")
    set(CMAKE_INSTALL_PREFIX "$ENV{HOME}/.local" CACHE PATH
        "Install prefix" FORCE)
  endif()
endif()

include(GNUInstallDirs)
include(CMakePackageConfigHelpers)
include(ProcessorCount)
include(CTest)

set(C6_MODULE_DIR "${CMAKE_CURRENT_LIST_DIR}/cmake")
include("${C6_MODULE_DIR}/C6Options.cmake")
# .pc / find_package 包配置 / LD_LIBRARY_PATH 的共用机制（c6 与 c6c 都走它）
include("${C6_MODULE_DIR}/C6Metadata.cmake")
include("${C6_MODULE_DIR}/C6Tcc.cmake")
include("${C6_MODULE_DIR}/C6Build.cmake")
include("${C6_MODULE_DIR}/C6C.cmake")
include("${C6_MODULE_DIR}/C6Install.cmake")
include("${C6_MODULE_DIR}/C6LibraryConfig.cmake")
include("${C6_MODULE_DIR}/C6Wasm.cmake")
include("${C6_MODULE_DIR}/C6UtilityTargets.cmake")
include("${C6_MODULE_DIR}/C6CheckInstall.cmake")
include("${C6_MODULE_DIR}/C6Testing.cmake")

math(EXPR _c6_gate_count
     "${C6_REGRESSION_CASE_COUNT} - ${C6_AUX_CASE_COUNT}")
if(C6_ENABLE_TCC)
  message(STATUS
    "c6 ${C6_VERSION_RAW}: ext=${C6_ENABLE_EXT}, ${C6_LIBTCC_FILENAME}, "
    "prefix=${CMAKE_INSTALL_PREFIX}, tccdir=${C6_INSTALL_TCCDIR}, "
    "CTest 用例 ${C6_REGRESSION_CASE_COUNT} 个"
    "（门禁 ${_c6_gate_count} / aux ${C6_AUX_CASE_COUNT}）")
else()
  message(STATUS
    "c6 ${C6_VERSION_RAW}: ext=${C6_ENABLE_EXT}, 无 tcc（C6_ENABLE_TCC=OFF，"
    "c6c 的 stage0 = ${C6_HOSTCC}）, prefix=${CMAKE_INSTALL_PREFIX}, "
    "CTest 只注册 c6c 自己的用例（label c6c / perf；tcc 侧 "
    "${C6_REGRESSION_CASE_COUNT} 个未注册）")
endif()

# CPack 必须在所有 install() 规则之后加载；模块名不与内置 CPack 冲突。
include("${C6_MODULE_DIR}/C6Packaging.cmake")
