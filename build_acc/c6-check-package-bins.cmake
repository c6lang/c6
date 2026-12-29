# 由 cmake/C6Packaging.cmake 在 configure 时生成：CPack 打包前的 bin/ 清单校验。
# 断言本体（烘焙自 cmake/C6Install.cmake 的权威清单）在这个绝对路径：
set(_c6_pkg_manifest_script "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6-installed-bin-manifest.cmake")

# 源码包（cpack --config CPackSourceConfig.cmake）里装的是源码树，没有
# <prefix>/bin，这条断言不适用。CPACK_SOURCE_PACKAGE_FILE_NAME 只在源码配置里
# 被设置，是「源码包 / 二进制包」的可靠判据 —— 这里是**显式跳过并说明理由**，
# 不是「没看见目录就当通过」（那种假绿在下面的 CPACK_TEMPORARY_DIRECTORY /
# bin 目录存在性检查里会被堵死）。
if(DEFINED CPACK_SOURCE_PACKAGE_FILE_NAME)
  message(STATUS
    "cpack: 源码包 ${CPACK_SOURCE_PACKAGE_FILE_NAME} 不含安装树，"
    "bin/ 清单断言不适用（安装树由 check-install 与二进制包作业把关）")
  return()
endif()

if(NOT DEFINED CPACK_TEMPORARY_DIRECTORY OR CPACK_TEMPORARY_DIRECTORY STREQUAL "")
  message(FATAL_ERROR
    "cpack: CPACK_TEMPORARY_DIRECTORY 未定义 —— 定位不到包内 bin/，"
    "宁可打包失败也不要把「没看成目录」当成通过")
endif()
if(NOT EXISTS "${_c6_pkg_manifest_script}")
  message(FATAL_ERROR
    "cpack: 找不到清单断言脚本 ${_c6_pkg_manifest_script}"
    "（由 cmake/C6Install.cmake 在 configure 时生成）—— 重新 configure")
endif()

# 包内 <prefix> 那一层：CPack 把文件装到
# ${CPACK_TEMPORARY_DIRECTORY}${CPACK_PACKAGING_INSTALL_PREFIX}/bin。
file(TO_CMAKE_PATH "${CPACK_PACKAGING_INSTALL_PREFIX}" _c6_pfx)
if(_c6_pfx STREQUAL "/")
  set(_c6_pfx "")
endif()
set(C6_BINCHECK_ROOT "${CPACK_TEMPORARY_DIRECTORY}${_c6_pfx}")

if(CPACK_GENERATOR)
  string(REPLACE ";" "+" _c6_gen_d "${CPACK_GENERATOR}")
else()
  set(_c6_gen_d "未知")
endif()
set(C6_BINCHECK_WHO "cpack(${_c6_gen_d})")
include("${_c6_pkg_manifest_script}")
