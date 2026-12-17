# C6Packaging：c6 的 TGZ / DEB / RPM 打包配置。
# 由 CMakeLists.txt 在 install() 规则之后 include；CPack 会复用同一套
# install() 清单，所以包内容与 `cmake --install` / AUR PKGBUILD 完全一致。
# 文件名刻意不叫 CPack.cmake：避免与 CMake 内置的 CPack 模块同名，在
# CMAKE_MODULE_PATH 包含本目录时造成 include(CPack) 的歧义。
#
#   cmake -S . -B build -DCMAKE_INSTALL_PREFIX=/usr
#   cmake --build build --parallel
#   cpack --config build/CPackConfig.cmake -G DEB -B packages
#   cpack --config build/CPackConfig.cmake -G RPM -B packages

# ---------------------------------------------------------------------------
# 版本：C6_VERSION_RAW 来自仓库根目录 VERSION，是 c6 自己的发布版本
# （tcc/VERSION 只是内嵌上游 TinyCC 的兼容版本，不参与打包号）。
# 版本串带预发布后缀时（例如 0.2.0rc1），后缀不能直接当 deb/rpm 的正式
# 版本：数值段 0.2.0 做 Version，预发布标记放进 deb 的 ~rc1 与 rpm 的
# Release，这样 deb 的排序（0.2.0~rc1 < 0.2.0）才是正确的。
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# flavour：有 tcc 时出 c6 包（tcc 版编译器 + libtcc + libtcc1.a + 上游文档），
# C6_ENABLE_TCC=OFF 时出 c6c 包（自举编译器 + libc6c + <prefix>/c6/ 布局）。两者复用同一
# 份 install() 清单，差别只在包名、描述、许可证与 Provides/Conflicts：它们装的
# 是同一批路径（/usr/bin/c6、<prefix>/c6/…），所以互相 Conflicts，同一个系统
# 上只能装一个。
# ---------------------------------------------------------------------------

set(C6_PACKAGE_RELEASE "1" CACHE STRING
    "DEB/RPM 的 Release 字段；CI 可注入构建号，例如 42.1a2b3c4")
set(C6_PACKAGE_PRERELEASE "" CACHE STRING
    "预发布标记（如 rc）；留空则从 C6_VERSION_RAW 自动推断")

if(NOT C6_PACKAGE_PRERELEASE)
  # 去掉开头的数值版本段（0.1.0 / 0.2.0.1 …），剩下的才是预发布标记。
  # 不能用「^[0-9]+(\.[0-9]+)+(.+)$」那种带捕获组的写法：正则回溯会把
  # 干净的 0.1.0 拆成「0.1 + .0」，于是 deb 版本变成 0.1.0~.0。
  string(REGEX REPLACE "^[0-9]+(\\.[0-9]+)*" "" _c6_ver_suffix "${C6_VERSION_RAW}")
  string(REGEX REPLACE "^[-._~+]+" "" _c6_ver_suffix "${_c6_ver_suffix}")
  if(_c6_ver_suffix)
    set(C6_PACKAGE_PRERELEASE "${_c6_ver_suffix}")
  endif()
endif()

string(REGEX MATCH "^([0-9]+)\\.([0-9]+)\\.([0-9]+)" _c6_num_match
       "${C6_VERSION_NUMERIC}")
set(CPACK_PACKAGE_VERSION_MAJOR "${CMAKE_MATCH_1}")
set(CPACK_PACKAGE_VERSION_MINOR "${CMAKE_MATCH_2}")
set(CPACK_PACKAGE_VERSION_PATCH "${CMAKE_MATCH_3}")

set(CPACK_PACKAGE_NAME "${C6_PACKAGE_NAME}")
set(CPACK_PACKAGE_VERSION "${C6_VERSION_NUMERIC}")
set(CPACK_PACKAGE_VENDOR "c6lang")
set(CPACK_PACKAGE_CONTACT "taotieren <admin@taotieren.com>")
set(CPACK_PACKAGE_HOMEPAGE_URL "https://github.com/c6lang/c6")
if(C6_ENABLE_TCC)
  set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "c6 - TinyCC with language extensions")
  string(CONCAT CPACK_PACKAGE_DESCRIPTION
    "c6 is a small, fast C compiler derived from TinyCC, extended with\n"
    "modules, generics, slices, closures, async and a C99 output backend.\n"
    "This package ships the c6 compiler, the embeddable libtcc library,\n"
    "the runtime library (libtcc1.a), headers, CMake package config,\n"
    "pkgconf metadata and the c6 documentation under c6/share/doc/c6.\n")
  set(CPACK_RESOURCE_FILE_LICENSE "${C6_TCC_DIR}/COPYING")
  set(_c6_rpm_license "LGPL-2.1-or-later")
  set(_c6_deb_provides "tcc")
  set(_c6_deb_conflicts "tcc, c6c")
  set(_c6_rpm_provides "tcc")
  set(_c6_rpm_conflicts "tcc c6c")
else()
  set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "c6c - the c6 compiler written in c6")
  string(CONCAT CPACK_PACKAGE_DESCRIPTION
    "c6c is the c6 language compiler written in c6 itself: self-hosting, no\n"
    "tcc involved, with native x86-64, C99 and LLVM IR backends.\n"
    "This package ships the compiler (installed as both c6 and c6c), the\n"
    "embeddable libc6c library, its bundled headers and runtime source\n"
    "(c6/lib/rt.c6 under the installation prefix, with bundled headers under\n"
    "c6/include/), the CMake package config, pkgconf metadata and the c6\n"
    "documentation under c6/share/doc/c6c.\n")
  set(CPACK_RESOURCE_FILE_LICENSE "${CMAKE_CURRENT_SOURCE_DIR}/c6c/LICENSE")
  set(_c6_rpm_license "MIT")
  set(_c6_deb_provides "c6")
  set(_c6_deb_conflicts "c6, tcc")
  set(_c6_rpm_provides "c6")
  set(_c6_rpm_conflicts "c6 tcc")
endif()
set(CPACK_RESOURCE_FILE_README "${CMAKE_CURRENT_SOURCE_DIR}/README.md")

# install() 用的是相对 prefix 的路径，包内根必须与配置时一致，否则
# DESTDIR / CPack 会把文件装到与 c6Config.cmake 记录的不同前缀下。
set(CPACK_PACKAGING_INSTALL_PREFIX "${CMAKE_INSTALL_PREFIX}")

# 把 prerelease 与 Release 编入公共文件名：TGZ 直接拿它当最终产物名，
# DEB / RPM 则用它命名各自的 staging 目录，三种生成器互不覆盖，CI 注入的
# 构建号也能在产物名上区分。
set(_c6_pkg_tag "${CPACK_PACKAGE_VERSION}")
if(C6_PACKAGE_PRERELEASE)
  string(APPEND _c6_pkg_tag "~${C6_PACKAGE_PRERELEASE}")
endif()
set(CPACK_PACKAGE_FILE_NAME
    "${CPACK_PACKAGE_NAME}-${_c6_pkg_tag}-${C6_PACKAGE_RELEASE}-${CMAKE_SYSTEM_PROCESSOR}")
set(CPACK_PACKAGE_CHECKSUM "SHA256")

# 默认只开 TGZ，避免本机没有 rpmbuild/dpkg-shlibdeps 时 `cpack` 直接失败；
# CI 用 `cpack -G DEB` / `-G RPM` 显式覆盖。
set(CPACK_GENERATOR "TGZ" CACHE STRING "cpack 默认生成器，分号分隔")
set(CPACK_SOURCE_GENERATOR "TGZ")
# 源码包不能带上一次构建留下的产物：除了 config.*，还要排除 tcc/Makefile
# 生成的 c6 / libtcc* / libtcc1.a / 文档 / .o 以及测试留下的 core dump。
set(CPACK_SOURCE_IGNORE_FILES
    "/\\\\.git/" "/build/" "/build-.*/" "/packages/" "/stage/"
    "/tcc/config\\\\.mak$" "/tcc/config\\\\.h$" "/tcc/\\\\.c6-"
    "/tcc/c6$" "/tcc/libtcc\\\\.(a|so|dylib)" "/tcc/libtcc1.*\\\\.a$"
    "/tcc/config\\\\.texi$" "/tcc/tcc\\\\.1$"
    "/tcc/tcc-doc\\\\.(info|html)$"
    "/\\\\.o$" "/\\\\.a$" "/\\\\.so" "/\\\\.dylib$" "/\\\\.exe$"
    "/\\\\.core$" "/bench/async/.*/target/")

# ---------------------------------------------------------------------------
# DEB
# ---------------------------------------------------------------------------

if(C6_PACKAGE_PRERELEASE)
  set(_c6_deb_version "${C6_VERSION_NUMERIC}~${C6_PACKAGE_PRERELEASE}")
else()
  set(_c6_deb_version "${C6_VERSION_NUMERIC}")
endif()
set(CPACK_DEBIAN_PACKAGE_VERSION "${_c6_deb_version}")
set(CPACK_DEBIAN_PACKAGE_RELEASE "${C6_PACKAGE_RELEASE}")
# 用 CPack 的规范命名（<name>_<version>-<release>_<arch>.deb），而不是
# 复用给 TGZ 用的 CPACK_PACKAGE_FILE_NAME。
set(CPACK_DEBIAN_FILE_NAME "DEB-DEFAULT")
set(CPACK_DEBIAN_PACKAGE_MAINTAINER "taotieren <admin@taotieren.com>")
set(CPACK_DEBIAN_PACKAGE_SECTION "devel")
set(CPACK_DEBIAN_PACKAGE_PRIORITY "optional")
set(CPACK_DEBIAN_PACKAGE_HOMEPAGE "${CPACK_PACKAGE_HOMEPAGE_URL}")
set(CPACK_DEBIAN_PACKAGE_DEPENDS "libc6 (>= 2.17)")
set(CPACK_DEBIAN_PACKAGE_PROVIDES "${_c6_deb_provides}")
set(CPACK_DEBIAN_PACKAGE_CONFLICTS "${_c6_deb_conflicts}")
# 不探测本机的 dpkg：没有 dpkg 时 CPack 会悄悄默认成 i386。直接从
# CMake 的目标架构映射，保证在任何打包机上架构都是对的。
set(_c6_deb_arch "${CMAKE_SYSTEM_PROCESSOR}")
if(_c6_deb_arch STREQUAL "x86_64")
  set(_c6_deb_arch "amd64")
elseif(_c6_deb_arch MATCHES "^(aarch64|arm64)$")
  set(_c6_deb_arch "arm64")
elseif(_c6_deb_arch MATCHES "^armv")
  set(_c6_deb_arch "armhf")
elseif(_c6_deb_arch MATCHES "^(i[3-6]86|x86)$")
  set(_c6_deb_arch "i386")
endif()
set(CPACK_DEBIAN_PACKAGE_ARCHITECTURE "${_c6_deb_arch}")
# 编译器是按 -g -O0 编的且静态/共享两种模式的可执行文件不同，
# 不让 dpkg-shlibdeps 在打包机上重新推导依赖。
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS OFF)

# ---------------------------------------------------------------------------
# RPM
# ---------------------------------------------------------------------------

if(C6_PACKAGE_PRERELEASE)
  set(_c6_rpm_release "0.${C6_PACKAGE_RELEASE}.${C6_PACKAGE_PRERELEASE}")
else()
  set(_c6_rpm_release "${C6_PACKAGE_RELEASE}")
endif()
set(CPACK_RPM_PACKAGE_RELEASE "${_c6_rpm_release}")
# 同样交给 CPack 生成 <name>-<version>-<release>.<arch>.rpm。
set(CPACK_RPM_FILE_NAME "RPM-DEFAULT")
set(CPACK_RPM_PACKAGE_LICENSE "${_c6_rpm_license}")
set(CPACK_RPM_PACKAGE_GROUP "Development/Tools")
set(CPACK_RPM_PACKAGE_URL "${CPACK_PACKAGE_HOMEPAGE_URL}")
set(CPACK_RPM_PACKAGE_SUMMARY "${CPACK_PACKAGE_DESCRIPTION_SUMMARY}")
set(CPACK_RPM_PACKAGE_DESCRIPTION "${CPACK_PACKAGE_DESCRIPTION}")
set(CPACK_RPM_PACKAGE_REQUIRES "glibc")
set(CPACK_RPM_PACKAGE_PROVIDES "${_c6_rpm_provides}")
set(CPACK_RPM_PACKAGE_CONFLICTS "${_c6_rpm_conflicts}")
set(CPACK_RPM_PACKAGE_AUTOREQ OFF)
set(CPACK_RPM_PACKAGE_AUTOPROV OFF)
set(CPACK_RPM_PACKAGE_RELOCATABLE OFF)

# rpmbuild 的打包钩子会给带 build-id 的 ELF 自动在 /usr/lib/.build-id/ 下建
# 链接，发行版默认开 debuginfo 时还会另出 -debuginfo 子包（/usr/lib/debug/**、
# /usr/src/debug/**）。这些内容都不在 install() 清单里，会把包内布局撑到
# usr/bin 与 <prefix>/c6 之外，破坏本仓库的「<prefix>/c6」规范。
# CPackRPM 把 CPACK_RPM_SPEC_MORE_DEFINE 原样插进生成的 spec 前导区
# （%description、%files 之前），在这里关掉它们：
#   _build_id_links none         rpmbuild 不再造 usr/lib/.build-id/**
#   debug_package %{nil}         不再生成 -debuginfo 子包
#   __debug_install_post %{nil}  即使发行版默认启用 debuginfo 也不执行收集钩子
# 只作用于 RPM spec；DEB/TGZ 生成器不读这些宏，包内清单不受影响。
if(CPACK_RPM_SPEC_MORE_DEFINE)
  string(APPEND CPACK_RPM_SPEC_MORE_DEFINE "\n")
endif()
string(APPEND CPACK_RPM_SPEC_MORE_DEFINE
  "%define _build_id_links none\n"
  "%define debug_package %{nil}\n"
  "%define __debug_install_post %{nil}")

# ---------------------------------------------------------------------------
# 包内容断言：bin/ 里装的是不是权威清单那几条
#
# 权威清单与断言本体的唯一取值处是 cmake/C6Install.cmake（C6_INSTALLED_BINS，
# configure 时烘焙成 build/c6-installed-bin-manifest.cmake）。这里挂的是 CPack
# 的 CPACK_PRE_BUILD_SCRIPTS 钩子：文件已装进 CPACK_TEMPORARY_DIRECTORY、包还
# 没生成时执行，DEB / RPM / TGZ 三种生成器都走这条路。于是「删掉一行
# install(PROGRAMS .../c6c99) 而没改清单」不再只是 check-install 红，而是连
# 打包作业一起红 —— CI 的 package 作业原本只对 tar -tzf 的输出做
# grep -q 'usr/bin/c6c' 子串匹配，删东西是抓不住的。
#
# 钩子失败 = cpack 非零退出（FATAL_ERROR 的点名信息 + CPack Error），不会静默出包。
# ---------------------------------------------------------------------------
set(_c6_pkg_check_script "${CMAKE_CURRENT_BINARY_DIR}/c6-check-package-bins.cmake")
# 断言本体放在一个独立的方括号参数里（bracket argument 不能与字符串拼接成
# 一个 token，否则 CMake 会把它当成不闭合的字符串，configure 直接 Parse error）。
string(CONCAT _c6_pkg_check_baked
    "# 由 cmake/C6Packaging.cmake 在 configure 时生成：CPack 打包前的 bin/ 清单校验。\n"
    "# 断言本体（烘焙自 cmake/C6Install.cmake 的权威清单）在这个绝对路径：\n"
    "set(_c6_pkg_manifest_script \"${_c6_manifest_script}\")\n")
set(_c6_pkg_check_logic [==[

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
]==])
file(WRITE "${_c6_pkg_check_script}" "${_c6_pkg_check_baked}${_c6_pkg_check_logic}")
set(CPACK_PRE_BUILD_SCRIPTS "${_c6_pkg_check_script}")

include(CPack)
