# 安装：复刻 tcc/Makefile 的 install-unx 清单，支持 DESTDIR 与 --prefix 落点。

# ---------------------------------------------------------------------------
# 0. 权威清单：这次构建往 <prefix>/<C6_BINDIR_REL> 装**哪些可执行文件**。
#
# 这张表是断言基准，不是 install() 规则的副产品：cmake/C6CheckInstall.cmake
# 生成的 check-install 脚本（cmake/c6-check-install.cmake.in）会把 DESTDIR
# 暂存树里 bin/ 的**实际文件集合**与它做精确集合相等比对，多一条、少一条、
# 名字打错都报错（报错点名缺谁/多谁）。所以：
#   * 增删任何 install(PROGRAMS ... DESTINATION "${C6_BINDIR_REL}") 都必须
#     同批改这张表 —— 反过来，删掉 install() 里的一行而不改表（例如将来删
#     独立程序 c6c99），check-install 会以「缺 c6c99 / 清单不符」变红，
#     不再是「正向 grep 子串还在」的静默通过。
#   * 表按 config 分支写死，条件与 install() 一一对应但**独立**于它们。
#
# 当前默认构建（C6_ENABLE_TCC=OFF，仓库缺省）实测 bin/ 是 4 条：
#   c6  c6c  c6c99  stdub
# 其中 c6 与 c6c 是**同一个二进制** c6c/build/c6c 的两次 RENAME（下面两个
# install(PROGRAMS ... RENAME)），清单按名字数 4 条、按产物数 3 件 —— 别把
# 它数成两个产物；这层「同一件产物」关系由 C6_INSTALLED_BIN_DUPES 钉死，
# check-install 会逐字节比对这一对。
#
# 条目去处在哪装：
#   bin/c6 / bin/c6c      本文件 §1 的两个 install(PROGRAMS ... RENAME)；
#   bin/stdub / bin/c6c99 cmake/C6CInstall.cmake 的 if(_c6c_installed) 块
#                         （stdub 是 c6c --ub 的
#                         转交目标，c6c99 是 --emit-c99 的转交目标，都按
#                         argv[0] 同目录找）；
#   bin/tcc               本文件尾部的 install(SCRIPT c6-post-install.cmake)
#                         兼容软链，只属于 tcc flavour；
#   bin/<triple>-tcc      --enable-cross 的交叉编译器（构建期产物，安装期
#                         glob，cmake/c6-install-cross.cmake.in），数量只有
#                         安装时才知道，单独用模式集合放行。
# ---------------------------------------------------------------------------
set(C6_INSTALLED_BINS "")
# bin/c6：两种 flavour 都装（c6c-only flavour 是 c6c 的 RENAME，tcc flavour
# 是 tcc 编的 c6），所以无条件一条。
list(APPEND C6_INSTALLED_BINS "c6${C6_TCC_EXESUF}")
# bin/c6c + 两个独立程序：跟「装 c6c」同一把开关（与 C6CInstall.cmake 的
# _c6c_installed 同一个条件）。C6_INSTALL_C6C=OFF 且有 tcc 时这条不进清单，
# 反向断言（装了才算错）在 check-install 脚本里已有。
if(C6_INSTALL_C6C OR NOT C6_ENABLE_TCC)
  list(APPEND C6_INSTALLED_BINS "c6c${C6_TCC_EXESUF}" "stdub" "c6c99")
endif()
# 同一个二进制装出的多个名字（RENAME 对）：check-install 逐字节比对，防止
# 有人把「c6 是 c6c 的别名」改掉而不动注释。
set(C6_INSTALLED_BIN_DUPES "")
if(NOT C6_ENABLE_TCC)
  list(APPEND C6_INSTALLED_BIN_DUPES "c6${C6_TCC_EXESUF}:c6c${C6_TCC_EXESUF}")
endif()
# bin/ 里的兼容软链（不是产物，但也是 bin/ 的一等居民）：bin/tcc -> c6。
set(C6_INSTALLED_BIN_LINKS "")
if(C6_ENABLE_TCC AND C6_INSTALL_TCC_SYMLINK)
  list(APPEND C6_INSTALLED_BIN_LINKS "tcc")
endif()
# bin/ 里按名字枚举不了的条目（交叉编译器）：只在真开了 cross 时放行模式，
# 没开 cross 时 bin/ 出现任何 *-tcc 都是清单违规。
set(C6_INSTALLED_BIN_EXTRA_GLOBS "")
if(C6_ENABLE_TCC AND C6_TCC_CROSS)
  list(APPEND C6_INSTALLED_BIN_EXTRA_GLOBS "^[a-z0-9_]+-tcc$")
endif()

# 断言本体只写一遍：configure 时烘焙成 ${CMAKE_CURRENT_BINARY_DIR}/
# c6-installed-bin-manifest.cmake，两个调用方各自算出「该看哪个目录」再 include：
#   * cmake/c6-check-install.cmake.in —— check-install 目标，看 DESTDIR 暂存树；
#   * cmake/C6Packaging.cmake 的 CPACK_PRE_BUILD_SCRIPTS —— 看 CPack 打包暂存树，
#     于是 DEB / RPM / TGZ 三个包作业也跟着红（CI 的打包作业原本只用
#     grep -q 'usr/bin/c6c' 这种子串匹配，删一条 install() 谁也发现不了）。
# 调用方须在 include 前设：
#   C6_BINCHECK_ROOT 内含 bin/ 的那层目录（暂存树的 <prefix>）
#   C6_BINCHECK_WHO  报错自报家门的标签（check-install / cpack-DEB ...）
# 清单是 configure 时烘焙进去的字面值：改 install() 或改这张表都必须重新
# configure 才生效。走生成器不手工敲 cmake 的人也不会踩到陈旧脚本：Unix
# Makefiles 给每个目标都挂了 `cmake_check_build_system` 前置（本目录的
# included .cmake 都在 CMakeFiles/Makefile.cmake 的依赖表里），实测
# `make check-install` 会先自动重跑 configure 再校验；手工 configure 更不必说。
set(_c6_manifest_script "${CMAKE_CURRENT_BINARY_DIR}/c6-installed-bin-manifest.cmake")
# string(CONCAT 而不是 set(VAR "a" "b")：后者会得到一个 **列表**，展开时元素
# 之间插进字面 ";"，把生成的脚本第一行劈成 `;` 语法错误（清单值里的 ";" 也会
# 被一起劈开）。
string(CONCAT _c6_manifest_baked
    "# 由 cmake/C6Install.cmake 在 configure 时生成；不要手改，改清单去改\n"
    "# cmake/C6Install.cmake 顶部的 C6_INSTALLED_BINS。本次 configure 的取值：\n"
    "set(_c6_m_bindir \"${C6_BINDIR_REL}\")\n"
    "set(_c6_m_bins \"${C6_INSTALLED_BINS}\")\n"
    "set(_c6_m_links \"${C6_INSTALLED_BIN_LINKS}\")\n"
    "set(_c6_m_dupes \"${C6_INSTALLED_BIN_DUPES}\")\n"
    "set(_c6_m_globs \"${C6_INSTALLED_BIN_EXTRA_GLOBS}\")\n")
set(_c6_manifest_logic [==[

if(NOT DEFINED C6_BINCHECK_ROOT OR C6_BINCHECK_ROOT STREQUAL "")
  message(FATAL_ERROR
    "c6 清单断言调用方没设 C6_BINCHECK_ROOT —— 宁可报错也不要把「没看成目录」当成通过")
endif()
if(NOT DEFINED C6_BINCHECK_WHO OR C6_BINCHECK_WHO STREQUAL "")
  set(C6_BINCHECK_WHO "c6")
endif()
# 空清单会让下面的集合相等退化成「bin/ 必须是空的」，那是最坏的假绿，先堵掉。
if(NOT _c6_m_bins)
  message(FATAL_ERROR
    "${C6_BINCHECK_WHO}: 权威清单 C6_INSTALLED_BINS 为空：bin/ 至少得装一个编译器。"
    "生成脚本 ${_c6_m_bindir}/ 的清单在 cmake/C6Install.cmake 顶部。")
endif()
if(NOT IS_DIRECTORY "${C6_BINCHECK_ROOT}/${_c6_m_bindir}")
  message(FATAL_ERROR
    "${C6_BINCHECK_WHO}: 要核对的目录不存在：${C6_BINCHECK_ROOT}/${_c6_m_bindir}"
    " —— 清单断言一次都没看到内容，不算通过")
endif()

# 实际装出来的集合（普通文件与软链都算，目录不算）。用 GLOB_RECURSE + 相对路径
# 而不是只取 basename：bin/ 里万一出现子目录装的东西（install(PROGRAMS ...
# DESTINATION "bin/sub")），相对路径会带着 "sub/" 出现，匹配不上清单里的任何
# 名字，于是按「多」报出来；只取 basename 会把它伪装成同名文件放过。
file(GLOB_RECURSE _c6_seen LIST_DIRECTORIES false
     "${C6_BINCHECK_ROOT}/${_c6_m_bindir}/*")
set(_c6_actual "")
foreach(_c6_p IN LISTS _c6_seen)
  file(RELATIVE_PATH _c6_n "${C6_BINCHECK_ROOT}/${_c6_m_bindir}" "${_c6_p}")
  list(APPEND _c6_actual "${_c6_n}")
endforeach()
list(SORT _c6_actual)

# 期望集合 = 可执行文件清单 + 软链清单
set(_c6_want ${_c6_m_bins})
foreach(_c6_l IN LISTS _c6_m_links)
  list(APPEND _c6_want "${_c6_l}")
endforeach()
list(SORT _c6_want)

# 用 list(FIND) 而不是 `x IN_LIST y`：本脚本被 `cmake -P` 的脚本模式 include，
# 那里不带项目的 cmake_policy(VERSION)，IN_LIST 会因 CMP0057 未设而直接
# 「Unknown arguments」报错。list(FIND) 没有策略依赖。
set(_c6_missing "")
foreach(_c6_n IN LISTS _c6_want)
  list(FIND _c6_actual "${_c6_n}" _c6_at)
  if(_c6_at EQUAL -1)
    list(APPEND _c6_missing "${_c6_n}")
  endif()
endforeach()
set(_c6_extra "")
foreach(_c6_n IN LISTS _c6_actual)
  set(_c6_known FALSE)
  list(FIND _c6_want "${_c6_n}" _c6_at)
  if(NOT _c6_at EQUAL -1)
    set(_c6_known TRUE)
  else()
    foreach(_c6_g IN LISTS _c6_m_globs)
      if(_c6_n MATCHES "${_c6_g}")
        set(_c6_known TRUE)
      endif()
    endforeach()
  endif()
  if(NOT _c6_known)
    list(APPEND _c6_extra "${_c6_n}")
  endif()
endforeach()

if(_c6_missing OR _c6_extra)
  string(REPLACE ";" ", " _c6_missing_d "${_c6_missing}")
  string(REPLACE ";" ", " _c6_extra_d "${_c6_extra}")
  string(REPLACE ";" ", " _c6_want_d "${_c6_want}")
  string(REPLACE ";" ", " _c6_actual_d "${_c6_actual}")
  # string(CONCAT 而不是 set(VAR "a" "b")：后者得到的是列表，展开时元素之间
  # 会插进字面 ";"，报错信息里就多出「; 」这种噪音。
  string(CONCAT _c6_msg
    "${C6_BINCHECK_WHO}: 已安装可执行文件清单不符（${_c6_m_bindir}/）\n"
    "  期望（权威清单 cmake/C6Install.cmake 的 C6_INSTALLED_BINS + 软链）：${_c6_want_d}\n"
    "  实际（${C6_BINCHECK_ROOT}/${_c6_m_bindir}）：${_c6_actual_d}")
  if(_c6_missing)
    string(APPEND _c6_msg
      "\n  缺 ${_c6_missing_d} —— install() 里删了这行？那就必须同批改权威清单")
  endif()
  if(_c6_extra)
    string(APPEND _c6_msg
      "\n  多 ${_c6_extra_d} —— 新装了没登记的东西（要放行就把它加进清单，"
      "或登记进 C6_INSTALLED_BIN_LINKS / C6_INSTALLED_BIN_EXTRA_GLOBS）")
  endif()
  string(APPEND _c6_msg
    "\n  注意：清单是 configure 时烘焙的，改完 cmake/C6Install.cmake 要重新 configure。")
  message(FATAL_ERROR "${_c6_msg}")
endif()

# 「同一个二进制的两次 RENAME」不许悄悄变成两个不同产物
foreach(_c6_pair IN LISTS _c6_m_dupes)
  string(REPLACE ":" ";" _c6_names "${_c6_pair}")
  list(GET _c6_names 0 _c6_a)
  list(GET _c6_names 1 _c6_b)
  if(NOT EXISTS "${C6_BINCHECK_ROOT}/${_c6_m_bindir}/${_c6_a}"
     OR NOT EXISTS "${C6_BINCHECK_ROOT}/${_c6_m_bindir}/${_c6_b}")
    message(FATAL_ERROR
      "${C6_BINCHECK_WHO}: 清单登记 ${_c6_a} 与 ${_c6_b} 是同一件产物的两次改名，"
      "但暂存树里至少一个不存在")
  endif()
  file(READ "${C6_BINCHECK_ROOT}/${_c6_m_bindir}/${_c6_a}" _c6_ha HEX)
  file(READ "${C6_BINCHECK_ROOT}/${_c6_m_bindir}/${_c6_b}" _c6_hb HEX)
  if(NOT _c6_ha STREQUAL _c6_hb)
    message(FATAL_ERROR
      "${C6_BINCHECK_WHO}: ${_c6_m_bindir}/${_c6_a} 与 ${_c6_m_bindir}/${_c6_b} "
      "内容不同，但清单把它们登记为同一个二进制的两次 RENAME"
      "（cmake/C6Install.cmake 的 C6_INSTALLED_BIN_DUPES）")
  endif()
endforeach()

list(LENGTH _c6_m_bins _c6_m_count)
list(LENGTH _c6_m_links _c6_m_link_count)
list(LENGTH _c6_m_dupes _c6_m_dupes_count)
math(EXPR _c6_m_artifacts
     "${_c6_m_count} + ${_c6_m_link_count} - ${_c6_m_dupes_count}")
message(STATUS
  "${C6_BINCHECK_WHO}: ${_c6_m_bindir}/ 可执行文件清单精确匹配（${_c6_actual}）"
  " —— 名字 ${_c6_m_count} 条 + 软链 ${_c6_m_link_count} 条，"
  "同一产物的多次改名 ${_c6_m_dupes_count} 对，所以是 ${_c6_m_artifacts} 件产物")
]==])
file(WRITE "${_c6_manifest_script}" "${_c6_manifest_baked}${_c6_manifest_logic}")

# ---------------------------------------------------------------------------
# c6c（c6 写的自举编译器）与它自己的数据文件。
#
# c6c 不认 tcc 的 <prefix>/lib/tcc，它按 argv[0] 推自己的目录找东西：
#   * 自带头文件：<bin>/../c6/include（见 src/main.c6 的 setup_incdirs）；
#   * 运行时源码：<bin>/../c6/lib/rt.c6（见 src/parse.c6 的 find_runtime）。
# c6c install 与 CMake 安装统一到这套 <prefix>/c6/ 布局；源码仍保留
# <bin>/../lib/c6/... 的读取兼容，供旧安装升级后继续使用，但安装落点只有
# <prefix>/c6/。所以「二进制 + 自带头文件 + rt.c6」必须成套出现：只装二进制
# 的话它连 hello 都编不出来，只会报「找不到自带运行时 lib/rt.c6」。二进制
# 搬家也能自己找到，不依赖构建期的绝对路径。
#
# 三种配置共用这份清单：
#   * C6_ENABLE_TCC=OFF：没有 tcc，c6c 就是 c6 —— 装成 bin/c6，再加一个同内容
#     的 bin/c6c，让两种配置的落点一致；
#   * 默认（tcc 在）+ C6_INSTALL_C6C=ON：c6c 当第二个编译器装成 bin/c6c，
#     和 tcc 版 c6 并存（包里既能用 tcc 版 c6，也能用 c6c 自举）；
#   * C6_INSTALL_C6C=OFF：不装 c6c，只装 tcc 版 c6。
# 嵌入库 libc6c.a/.so 与它的头文件在 C6C.cmake 里装。
# ---------------------------------------------------------------------------
if(NOT C6_ENABLE_TCC)
  install(PROGRAMS "${C6C_DIR}/build/c6c"
          DESTINATION "${C6_BINDIR_REL}"
          RENAME "c6${C6_TCC_EXESUF}")
endif()
if(C6_INSTALL_C6C OR NOT C6_ENABLE_TCC)
  install(PROGRAMS "${C6C_DIR}/build/c6c"
          DESTINATION "${C6_BINDIR_REL}"
          RENAME "c6c${C6_TCC_EXESUF}")

  # 自带头文件（stddef.h / stdarg.h / stdint.h …）装到 <prefix>/c6/include，
  # 不装进 <prefix>/c6/host/include：那一层是给**宿主 C 程序**用的
  # （c6lib.h / libtcc.h），把 c6 自己的 stdio.h 塞进去会把系统头文件盖掉，
  # pkgconf 的 Cflags 就没法用了。c6lib.h 虽然和 c6 语言头同目录存放，却是宿主
  # API 头：由 C6CInstall.cmake 单独装到 c6/host/include，不能跟着 glob 混进
  # c6/include（c6c.yaml 的安装清单也按这个分层）。
  file(GLOB _c6c_hdrs "${C6C_DIR}/include/*.h")
  list(REMOVE_ITEM _c6c_hdrs "${C6C_DIR}/include/c6lib.h")
  install(FILES ${_c6c_hdrs} DESTINATION "${C6_C6DATADIR_REL}/include")
  install(DIRECTORY "${C6C_DIR}/include/sys"
          DESTINATION "${C6_C6DATADIR_REL}/include")

  # 自带运行时源码：编译时被拼进 TU，装在 <prefix>/c6/lib/rt.c6 才找得到。
  install(FILES "${C6C_DIR}/lib/rt.c6" DESTINATION "${C6_C6DATADIR_REL}/lib")
endif()

# ---------------------------------------------------------------------------
# c6 自己的文档：语言扩展、std、测试与后端只在这里有说明，和上游 tcc 的
# tcc-doc.html 分开装。保留 docs/ 子目录结构，文档内 reference/*.md 之类的
# 相对链接才能继续用；根 README / CHANGELOG 放在它的上一层，正好对应
# docs/README.md 的 ../README.md 与 docs/history/ 的 ../../CHANGELOG.md。
#
# 两种 flavour 都装（c6c 包没有 tcc 也照样要带文档）；落点跟着包名走：
# c6 包在 c6/share/doc/c6、c6c 包在 c6/share/doc/c6c。
# ---------------------------------------------------------------------------
if(C6_INSTALL_DOCS)
  install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/docs/"
          DESTINATION "${C6_C6_DOCDIR_REL}/docs"
          FILES_MATCHING PATTERN "*.md")
  install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/README.md"
                "${CMAKE_CURRENT_SOURCE_DIR}/CHANGELOG.md"
          DESTINATION "${C6_C6_DOCDIR_REL}")
  # Debian 惯例 /usr/share/doc/<pkg>/copyright；CPack DEB 不会自动生成。
  # 许可证跟着 flavour 走：c6 包里是 tcc 的 LGPL（COPYING），c6c 包（没有 tcc）
  # 里是 c6c 自己的 MIT——别装错那一份。
  if(C6_ENABLE_TCC)
    set(_c6_license_file "${C6_TCC_DIR}/COPYING")
  else()
    set(_c6_license_file "${CMAKE_CURRENT_SOURCE_DIR}/c6c/LICENSE")
  endif()
  install(FILES "${_c6_license_file}"
          DESTINATION "${C6_C6_DOCDIR_REL}" RENAME "copyright" OPTIONAL)
  # 仓库根的 LICENSE 现在就是 c6c 的 MIT（仓库主体是 c6c；tcc/ 子目录仍按
  # 上游 LGPL-2.1 走自己的 tcc/COPYING）。它只随 c6c 包：c6/tcc 包装一份
  # MIT 会误导（那份包里的代码是 LGPL）。
  if(NOT C6_ENABLE_TCC)
    install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/LICENSE"
            DESTINATION "${C6_C6_DOCDIR_REL}" OPTIONAL)
  endif()
endif()

# C6_ENABLE_TCC=OFF：c6c 的二进制与数据、文档都装完了，剩下的全是 tcc 的
# 库、头文件、man/info 与兼容软链。
if(NOT C6_ENABLE_TCC)
  return()
endif()

# ---------------------------------------------------------------------------
# 4. 安装：与 tcc/Makefile 的 install-unx 同一套文件，但由 CMake 自己装，
#    文件落点 / DESTDIR 按 CMake 语义生效，且与生成的库配置共用一套路径。
#    注意二进制里的 CONFIG_TCCDIR、rpath 由 tcc/CMakeLists.txt 在配置阶段写入
#    config.h / config.mak，不能用 cmake --install --prefix 改；换前缀要重跑
#    cmake -S . -B build 再 cmake --build build。
# ---------------------------------------------------------------------------

install(PROGRAMS "${C6_TCC_DIR}/c6${C6_TCC_EXESUF}"
        DESTINATION "${C6_BINDIR_REL}")
# install-unx 对共享库用 IBw（0755），静态库用 IFw（0644）
if(C6_TCC_STATIC)
  install(FILES "${C6_TCC_DIR}/${C6_LIBTCC_FILENAME}"
          DESTINATION "${C6_LIBDIR_REL}")
else()
  install(PROGRAMS "${C6_TCC_DIR}/${C6_LIBTCC_FILENAME}"
          DESTINATION "${C6_LIBDIR_REL}")
endif()
install(FILES "${C6_TCC_DIR}/libtcc.h"
        DESTINATION "${C6_INCLUDEDIR_REL}")
install(FILES "${C6_TCC_DIR}/libtcc1.a"
        DESTINATION "${C6_TCCDIR_REL}")
# 这几个 .o 是否存在取决于 CONFIG_bcheck / CONFIG_backtrace（bt-dll.o 只在
# win32 下产出），逐个 OPTIONAL；libtcc1.a 则必须存在。
foreach(_o IN ITEMS runmain.o bt-exe.o bt-dll.o bt-log.o bcheck.o bcheck_run.o)
  install(FILES "${C6_TCC_DIR}/${_o}" DESTINATION "${C6_TCCDIR_REL}" OPTIONAL)
endforeach()
file(GLOB _c6_tcc_headers "${C6_TCC_DIR}/include/*.h")
install(FILES ${_c6_tcc_headers} "${C6_TCC_DIR}/tcclib.h"
        DESTINATION "${C6_TCCDIR_REL}/include")
install(FILES "${C6_TCC_DIR}/tcc.1"
        DESTINATION "${C6_MANDIR_REL}/man1" OPTIONAL)
install(FILES "${C6_TCC_DIR}/tcc-doc.info"
        DESTINATION "${C6_INFODIR_REL}" OPTIONAL)
install(FILES "${C6_TCC_DIR}/tcc-doc.html"
        DESTINATION "${C6_DOCDIR_REL}" OPTIONAL)

# 交叉产物是构建期生成的，安装时才枚举（见 cmake/c6-install-cross.cmake.in）。
if(C6_TCC_CROSS)
  configure_file("${CMAKE_CURRENT_SOURCE_DIR}/cmake/c6-install-cross.cmake.in"
                 "${CMAKE_CURRENT_BINARY_DIR}/c6-install-cross.cmake" @ONLY)
  install(SCRIPT "${CMAKE_CURRENT_BINARY_DIR}/c6-install-cross.cmake")
endif()

if(C6_INSTALL_TCC_SYMLINK)
  configure_file("${CMAKE_CURRENT_SOURCE_DIR}/cmake/c6-post-install.cmake.in"
                 "${CMAKE_CURRENT_BINARY_DIR}/c6-post-install.cmake" @ONLY)
  install(SCRIPT "${CMAKE_CURRENT_BINARY_DIR}/c6-post-install.cmake")
endif()
