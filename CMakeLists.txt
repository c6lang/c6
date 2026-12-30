# c6c —— c6 语言的自举编译器
#
# CMake 是仓库唯一的构建入口，主 CMake 只构建/安装/打包 c6c（bin/c6 是它的
# 别名，嵌入库 libc6c）。tcc 已退出主构建，只保留「在 tcc/ 目录手动 make」：
#   cd tcc && make                 # c6 扩展模式（EXTRA-DEFS=-DC6_EXT，见 config-extra.mak）
#   make EXTRA-DEFS=               # 上游 plain 模式
#   make -C tcc/tests/tests2 tests2.all
#
# 本文件只做三件事：加载 CMake 内置模块、按顺序 include 各阶段模块、打印汇总。
#   C6Options          参数与安装路径
#   C6Build            构建入口（c6 / build = c6c 的兼容别名）
#   C6C                c6c 的编译目标与 CTest 验收
#   C6Install          install() 清单（c6c + 自带头/运行时 + 文档）
#   C6LibraryConfig    find_package(c6) / pkgconf 库配置
#   C6Wasm             wasm 目标（直调 scripts/，需先手动构建 tcc/c6）
#   C6UtilityTargets   清理 / c6-help
#   C6CheckInstall     DESTDIR 安装树校验
#   C6Testing          原生 CTest：c6c 回归用例
#   C6Packaging        TGZ / DEB / RPM 打包
#
# 仓库根的 Makefile 只是 GNU make 兼容转发入口（`make check-c6c/feat` → 下面的
# check-c6c target），不含构建逻辑；回归用例的实现在 tests/regression.sh
# （纯 shell），调度由 CTest 负责。
#
#   cmake -S . -B build
#   cmake --build build --parallel
#   ctest --test-dir build -L c6c -LE perf --output-on-failure
#   ctest --test-dir build -L regression-c6c --output-on-failure
#   cpack --config build/CPackConfig.cmake -G DEB -B packages
#   DESTDIR="$PWD/pkg" cmake --install build

cmake_minimum_required(VERSION 3.20)

# 版本以根目录 VERSION 为唯一来源：那是 c6c 自己的发布版本（打包、pkgconf、
# c6Config.cmake、`c6 -v` 都用它）。tcc/VERSION 是内嵌上游 TinyCC 的兼容
# 版本，只影响手动构建的 tcc（TCC_VERSION 宏等），因为 c6 的发布节奏跟上游
# tcc 无关。
# CMake 的 project(VERSION) 只接受数值段，rc 之类的预发布后缀仍由
# C6_VERSION_RAW 保留给打包用。
file(READ "${CMAKE_CURRENT_LIST_DIR}/VERSION" _c6_version_raw)
string(STRIP "${_c6_version_raw}" _c6_version_raw)
string(REGEX MATCH "^[0-9]+(\\.[0-9]+)+" _c6_version_numeric "${_c6_version_raw}")
project(c6
  VERSION "${_c6_version_numeric}"
  DESCRIPTION "c6c - the c6 language compiler written in c6"
  HOMEPAGE_URL "https://github.com/c6lang/c6"
  LANGUAGES C)
set(C6_VERSION_RAW "${_c6_version_raw}")
set(C6_VERSION_NUMERIC "${PROJECT_VERSION}")

if(NOT UNIX)
  message(FATAL_ERROR
    "c6c 的 CMake 构建当前只支持 UNIX（安装布局按 GNUInstallDirs / prefix 内相对路径）。")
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
# .pc / find_package 包配置的共用机制（c6c 与 c6 兼容名都走它）
include("${C6_MODULE_DIR}/C6Metadata.cmake")
include("${C6_MODULE_DIR}/C6Build.cmake")
include("${C6_MODULE_DIR}/C6C.cmake")
include("${C6_MODULE_DIR}/C6Install.cmake")
include("${C6_MODULE_DIR}/C6LibraryConfig.cmake")
include("${C6_MODULE_DIR}/C6Wasm.cmake")
include("${C6_MODULE_DIR}/C6UtilityTargets.cmake")
include("${C6_MODULE_DIR}/C6CheckInstall.cmake")
include("${C6_MODULE_DIR}/C6Testing.cmake")

if(NOT DEFINED C6_C6C_REGRESSION_COUNT)
  set(C6_C6C_REGRESSION_COUNT 0)
endif()
message(STATUS
  "c6 ${C6_VERSION_RAW}: c6c（stage0 = ${CMAKE_C_COMPILER}）, "
  "prefix=${CMAKE_INSTALL_PREFIX}, "
  "CTest c6c 回归用例 ${C6_C6C_REGRESSION_COUNT} 个"
  "（label regression-c6c；c6c 验收用 ctest -L c6c -LE perf 或 check-all-c6c）")

# CPack 必须在所有 install() 规则之后加载；模块名不与内置 CPack 冲突。
include("${C6_MODULE_DIR}/C6Packaging.cmake")
