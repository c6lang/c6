# check-install：由 c6/CMakeLists.txt 生成，通过 `cmake -P` 执行。
#
# 把 install() 结果装进 DESTDIR 暂存树，然后：
#   0. 断言安装树里除 bin/ 外所有文件/软链都在 <prefix>/c6/ 下；
#   1. 按 install() 清单核对编译器 / c6c 自带头文件与运行时（tcc flavour
#      还核对 libtcc / 宿主头 / libtcc1.a / 内置 include / 兼容软链）；
#      c6c 专属文件跟着 C6_INSTALL_C6C、.pc 跟着 C6_INSTALL_PKGCONF、
#      嵌入库 libc6c / c6lib.h 跟着 C6_INSTALL_C6LIB：=OFF 的合法配置
#      改为断言这些文件确实没有被装进来；
#   2. 用装出去的编译器真的编译并运行一个程序（tcc 版 c6 用 -B 指向
#      tccdir；c6c 的自检退出码 91）；
#   3. 用暂存树里的 c6Config.cmake / c6cConfig.cmake 配置、编译并运行
#      find_package(c6) / find_package(c6c) 消费方（没有嵌入库时只验
#      c6::compiler / c6c::compiler，不链接任何库），再验证不存在的版本会被拒绝；
#   4. 用暂存树里的 c6.pc / c6c.pc 跑 pkgconf 典型查询，校验 prefix 随
#      DESTDIR 重定位，并断言 Cflags 不含 c6 语言头目录；
#   5. 两种 flavour 都校验：默认 C6_ENABLE_TCC=OFF 装的是 c6c，这正是用户
#      报的场景；-DC6_ENABLE_TCC=ON 才额外核对 tcc 专属文件。
# 生成的目录都在 CMake 构建目录里，不会污染源码树。

set(_c6_bin "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc")
set(_c6_cmake "/usr/bin/cmake")
set(_c6_prefix_rel "home/winger/.local")
set(_c6_bindir "bin")
set(_c6_libdir "c6/lib")
set(_c6_includedir "c6/host/include")
set(_c6_c6datadir "c6")
set(_c6_c6root "c6")
set(_c6_hostincludedir "c6/host/include")
set(_c6_pkgconfig "c6/lib/pkgconfig")
set(_c6_packagedir "c6/lib/cmake/c6")
set(_c6_have_cmake_pkg "ON")
set(_c6_have_pc "ON")
set(_c6_have_libtcc_pc "ON")
set(_c6_symlink "ON")
set(_c6_tccdir "c6/lib/tcc")
set(_c6_c6docdir "c6/share/doc/c6c")
set(_c6_have_docs "ON")
set(_c6_have_tcc "OFF")
set(_c6_have_c6c "ON")
set(_c6_have_c6lib "ON")
set(_c6_c6c_packagedir "c6/lib/cmake/c6c")
set(_c6_src "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0")
set(_c6_exe_suf "")
set(_c6_lib "libtcc.a")
set(_c6_cc "/usr/bin/cc")

set(_c6_stage "${_c6_bin}/check-install/stage")
set(_c6_consumer "${_c6_bin}/check-install/consumer")
file(REMOVE_RECURSE "${_c6_stage}" "${_c6_consumer}")
file(MAKE_DIRECTORY "${_c6_stage}" "${_c6_consumer}")

message(STATUS "check-install: DESTDIR=${_c6_stage} cmake --install ${_c6_bin}")
execute_process(
  COMMAND "${_c6_cmake}" -E env "DESTDIR=${_c6_stage}"
          "${_c6_cmake}" --install "${_c6_bin}"
  RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(NOT _r EQUAL 0)
  message(FATAL_ERROR "check-install: 安装失败 (${_r})\n${_out}\n${_err}")
endif()

set(_c6_root "${_c6_stage}/${_c6_prefix_rel}")

# 规范布局的硬判据：暂存树里每个普通文件/软链，除 bin/ 外必须以
# <prefix>/c6/ 开头。只看「几个关键文件在不在」会让 lib/、include/、
# share/ 里的散落文件蒙混过关——那正是用户报的问题。
file(GLOB_RECURSE _c6_all_paths LIST_DIRECTORIES false "${_c6_root}/*")
foreach(_f IN LISTS _c6_all_paths)
  file(RELATIVE_PATH _rel "${_c6_root}" "${_f}")
  if(NOT _rel MATCHES "^${_c6_bindir}/"
     AND NOT _rel MATCHES "^${_c6_c6root}/")
    message(FATAL_ERROR
      "check-install: 安装树里有文件落在 bin/ 与 ${_c6_c6root}/ 之外：${_rel}")
  endif()
endforeach()
list(LENGTH _c6_all_paths _c6_file_count)
message(STATUS
  "check-install: ${_c6_file_count} 个文件/软链全部在 bin/ 与 ${_c6_c6root}/ 下")

# ---------------------------------------------------------------------------
# 已安装可执行文件清单：精确集合相等（不是「grep 子串在不在」）。
# 期望集合来自 cmake/C6Install.cmake 顶部的权威清单 C6_INSTALLED_BINS，在
# configure 时烘焙成下面的脚本；少一条（删了 install() 没改表）、多一条、
# 名字打错都当场 FATAL_ERROR，报错点名缺谁 / 多谁。断言本体两个调用方共用，
# 另一路是 cmake/C6Packaging.cmake 的 CPack 打包前校验。
# ---------------------------------------------------------------------------
set(C6_BINCHECK_ROOT "${_c6_root}")
set(C6_BINCHECK_WHO "check-install")
if(NOT EXISTS "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6-installed-bin-manifest.cmake")
  message(FATAL_ERROR
    "check-install: 找不到权威清单脚本 /media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6-installed-bin-manifest.cmake"
    "（由 cmake/C6Install.cmake 在 configure 时生成）—— 重新 configure")
endif()
include("/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6-installed-bin-manifest.cmake")

# 派生变量：这次安装是否会装 c6c（自举编译器本体 + 它自己的数据文件）。
#   * C6_ENABLE_TCC=OFF：不构建 tcc，c6c 就是唯一编译器（装成 bin/c6 与 bin/c6c）；
#   * C6_ENABLE_TCC=ON + C6_INSTALL_C6C=ON：c6c 作为第二个编译器与 tcc 并存。
# 已知合法用法 C6_ENABLE_TCC=ON + C6_INSTALL_C6C=OFF（README 记录）不装这些
# 文件，所以 bin/c6c、rt.c6、c6 语言头不能放进「无条件必需」清单。
set(_c6_install_c6c OFF)
if(_c6_have_c6c STREQUAL "ON" OR NOT _c6_have_tcc STREQUAL "ON")
  set(_c6_install_c6c ON)
endif()

# 不只是「几个关键文件」：编译器、嵌入库、宿主头、运行时、元数据逐一
# 按 install() 清单核对；c6c 专属文件只在 _c6_install_c6c 为 ON 时核对，
# tcc 专属文件只在 tcc flavour 里核对，嵌入库（libc6c.a / c6lib.h /
# c6lib.pc）只在 C6_INSTALL_C6LIB=ON 时核对。.pc 受 C6_INSTALL_PKGCONF
# 控制，统一归到下面 if(_c6_have_pc) 的断言组。
foreach(_f IN ITEMS "${_c6_root}/${_c6_bindir}/c6${_c6_exe_suf}")
  if(NOT EXISTS "${_f}")
    message(FATAL_ERROR "check-install: 安装树里缺 ${_f}")
  endif()
endforeach()
if(_c6_install_c6c)
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_bindir}/c6c${_c6_exe_suf}"
      "${_c6_root}/${_c6_c6datadir}/lib/rt.c6"
      "${_c6_root}/${_c6_c6datadir}/include/stddef.h"
      "${_c6_root}/${_c6_c6datadir}/include/stdarg.h"
      "${_c6_root}/${_c6_c6datadir}/include/sys/stat.h")
    if(NOT EXISTS "${_f}")
      message(FATAL_ERROR "check-install: 安装树里缺 ${_f}")
    endif()
  endforeach()
else()
  # C6_INSTALL_C6C=OFF 是公开选项（与 tcc 并存时只装 tcc 版 c6）：这里显式
  # 「跳过并反向断言」，选项真生效的表现是这些文件不出现——出现了才说明选项
  # 没起作用，不能把断言悄悄删掉。
  message(STATUS
    "check-install: C6_INSTALL_C6C=OFF —— 跳过 bin/c6c / rt.c6 / c6 语言头的"
    "必需断言（该配置不安装 c6c）")
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_bindir}/c6c${_c6_exe_suf}"
      "${_c6_root}/${_c6_c6datadir}/lib/rt.c6"
      "${_c6_root}/${_c6_c6datadir}/include/stddef.h")
    if(EXISTS "${_f}")
      message(FATAL_ERROR
        "check-install: C6_INSTALL_C6C=OFF 却装了 ${_f}")
    endif()
  endforeach()
endif()
if(_c6_have_c6lib STREQUAL "ON")
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_libdir}/libc6c.a"
      "${_c6_root}/${_c6_hostincludedir}/c6lib.h")
    if(NOT EXISTS "${_f}")
      message(FATAL_ERROR "check-install: 安装树里缺 ${_f}")
    endif()
  endforeach()
  # c6lib.pc 与 c6.pc 一样装在 C6_INSTALL_PKGCONF 之下（见 C6LibraryConfig.cmake）；
  # PKGCONF=OFF 的合法配置里连 .pc 都不生成，这里不能无条件要求它存在。
  if(_c6_have_pc AND NOT EXISTS "${_c6_root}/${_c6_pkgconfig}/c6lib.pc")
    message(FATAL_ERROR
      "check-install: 安装树里缺 ${_c6_root}/${_c6_pkgconfig}/c6lib.pc")
  endif()
else()
  # C6_INSTALL_C6LIB=OFF 是公开选项，装出来本来就没有嵌入库与宿主头：
  # 这里显式「跳过并反向断言」，而不是把断言悄悄删掉——选项真生效的表现
  # 是这些文件不出现，它们出现了才说明选项没起作用。
  message(STATUS
    "check-install: C6_INSTALL_C6LIB=OFF —— 跳过 libc6c.a / c6lib.h / "
    "c6lib.pc 的必需断言（该配置不安装嵌入库）")
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_libdir}/libc6c.a"
      "${_c6_root}/${_c6_hostincludedir}/c6lib.h")
    if(EXISTS "${_f}")
      message(FATAL_ERROR
        "check-install: C6_INSTALL_C6LIB=OFF 却装了 ${_f}")
    endif()
  endforeach()
  if(_c6_have_pc AND EXISTS "${_c6_root}/${_c6_pkgconfig}/c6lib.pc")
    message(FATAL_ERROR
      "check-install: C6_INSTALL_C6LIB=OFF 却装了 "
      "${_c6_root}/${_c6_pkgconfig}/c6lib.pc")
  endif()
endif()
if(_c6_have_tcc STREQUAL "ON")
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_libdir}/${_c6_lib}"
      "${_c6_root}/${_c6_includedir}/libtcc.h"
      "${_c6_root}/${_c6_tccdir}/libtcc1.a"
      "${_c6_root}/${_c6_tccdir}/include/tcclib.h"
      "${_c6_root}/${_c6_tccdir}/include/stdarg.h")
    if(NOT EXISTS "${_f}")
      message(FATAL_ERROR "check-install: 安装树里缺 tcc 的 ${_f}")
    endif()
  endforeach()
endif()
if(_c6_symlink STREQUAL "ON" AND _c6_have_tcc STREQUAL "ON"
   AND NOT EXISTS "${_c6_root}/${_c6_bindir}/tcc")
  message(FATAL_ERROR "check-install: 安装树里缺 bindir/tcc -> c6 兼容软链")
endif()

if(_c6_have_docs STREQUAL "ON")
  # c6 与上游 tcc 有差异，文档必须随包分发（两种 flavour 都装）：抽查索引、子目录、根
  # README / CHANGELOG，并按源码树篇数核对，防止 FILES_MATCHING 漏装。
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_c6docdir}/docs/README.md"
      "${_c6_root}/${_c6_c6docdir}/docs/manual/testing.md"
      "${_c6_root}/${_c6_c6docdir}/docs/reference/cli.md"
      "${_c6_root}/${_c6_c6docdir}/README.md"
      "${_c6_root}/${_c6_c6docdir}/CHANGELOG.md")
    if(NOT EXISTS "${_f}")
      message(FATAL_ERROR "check-install: 安装树里缺 c6 文档 ${_f}")
    endif()
  endforeach()
  if(NOT EXISTS "${_c6_root}/${_c6_c6docdir}/copyright")
    message(FATAL_ERROR "check-install: 安装树里缺 c6 文档 copyright")
  endif()
  file(GLOB_RECURSE _c6_src_docs "${_c6_src}/docs/*.md")
  file(GLOB_RECURSE _c6_stage_docs "${_c6_root}/${_c6_c6docdir}/docs/*.md")
  list(LENGTH _c6_src_docs _c6_src_count)
  list(LENGTH _c6_stage_docs _c6_stage_count)
  if(NOT _c6_src_count EQUAL _c6_stage_count)
    message(FATAL_ERROR
      "check-install: c6 文档篇数不符：源码 ${_c6_src_count}，"
      "安装树 ${_c6_stage_count}")
  endif()
  message(STATUS
    "check-install: c6 文档 ${_c6_stage_count} 篇 -> "
    "${_c6_root}/${_c6_c6docdir}/docs")
endif()

# 共享库形态时，装出去的可执行文件在暂存树里也要能找到库。
set(_c6_run_env "${_c6_cmake}" -E env
    "LD_LIBRARY_PATH=${_c6_root}/${_c6_libdir}")
execute_process(
  COMMAND ${_c6_run_env} "${_c6_root}/${_c6_bindir}/c6${_c6_exe_suf}" --version
  RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(NOT _r EQUAL 0)
  message(FATAL_ERROR "check-install: c6 --version 失败 (${_r})\n${_out}\n${_err}")
endif()
message(STATUS "check-install: c6 --version -> ${_out}")

# 真的用装出去的 c6 编译并运行一个程序。tcc flavour 用 -B 显式指到暂存树的
# tccdir，验证 libtcc1.a 与内置 include 在包内自洽；c6c flavour 则靠 argv[0]
# 推出来的 <bin>/../c6 自找自带头文件与 rt.c6，退出码 91 是自检结论。
file(WRITE "${_c6_consumer}/hello.c"
"#include <stdio.h>\nint main(void) { puts(\"c6 -B ok\"); return 0; }\n")
if(_c6_have_tcc STREQUAL "ON")
  set(_c6_compile_cmd ${_c6_run_env} "${_c6_root}/${_c6_bindir}/c6${_c6_exe_suf}"
      -B "${_c6_root}/${_c6_tccdir}")
else()
  set(_c6_compile_cmd "${_c6_root}/${_c6_bindir}/c6${_c6_exe_suf}")
endif()
execute_process(
  COMMAND ${_c6_compile_cmd}
          -o "${_c6_consumer}/hello" "${_c6_consumer}/hello.c"
  RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(NOT _r EQUAL 0)
  message(FATAL_ERROR
    "check-install: 装出去的 c6 编译失败 (${_r})\n${_out}\n${_err}")
endif()
execute_process(
  COMMAND "${_c6_consumer}/hello"
  RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(NOT _r EQUAL 0 OR NOT _out MATCHES "c6 -B ok")
  message(FATAL_ERROR
    "check-install: 编译产物运行失败 (${_r})\n${_out}\n${_err}")
endif()
message(STATUS "check-install: c6 编译运行 -> ${_out}")

# c6c：默认（tcc 在）也装一份 bin/c6c，包里就有第二个编译器可用。它的自带头
# 文件与 rt.c6 全靠 argv[0] 推出来的 <bin>/../c6 找，所以只查文件存在不够，
# 还要真的用暂存树里的 c6c 编一个程序并运行；装漏了 rt.c6 或 include/ 的时候，
# 这一步会以「找不到自带运行时 lib/rt.c6」失败。
if(_c6_install_c6c)
  # 退出码 91 是自检结论：既用到自带的 <stddef.h>，也用到自带的 rt.c6。
  file(WRITE "${_c6_consumer}/pk.c6"
"#include <stddef.h>
int main(void)
{
    size_t n = 7;

    return (int)n + 84;
}
")
  execute_process(
    COMMAND "${_c6_root}/${_c6_bindir}/c6c${_c6_exe_suf}"
            -o "${_c6_consumer}/pk" "${_c6_consumer}/pk.c6"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR
      "check-install: 装出去的 c6c 编译失败 (${_r})\n${_out}\n${_err}")
  endif()
  execute_process(
    COMMAND "${_c6_consumer}/pk"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 91)
    message(FATAL_ERROR
      "check-install: c6c 编出的程序退出码 ${_r}（应为 91）\n${_out}\n${_err}")
  endif()
  message(STATUS "check-install: c6c 编译运行 -> 退出码 91")
endif()

# c6c 的 pkgconf 名：和 c6 并列的第二个包（自举编译器 + libc6c）。装 c6c 却
# 只给 c6.pc，下游只能靠"c6 其实就是 c6c"这种口耳相传的知识去猜。
if(_c6_install_c6c AND _c6_have_pc)
  set(_c6_c6c_pc_dir "${_c6_root}/${_c6_pkgconfig}")
  find_program(_c6_c6c_pkgconf NAMES pkgconf pkg-config)
  if(_c6_c6c_pkgconf)
    foreach(_c6_c6c_pc_args IN ITEMS
        "--modversion;c6c"
        "--cflags;--libs;c6c")
      execute_process(
        COMMAND "${_c6_cmake}" -E env "PKG_CONFIG_PATH=${_c6_c6c_pc_dir}"
                "${_c6_c6c_pkgconf}" ${_c6_c6c_pc_args}
        RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
      if(NOT _r EQUAL 0)
        message(FATAL_ERROR
          "check-install: pkgconf ${_c6_c6c_pc_args} 失败 (${_r})\n${_err}")
      endif()
      message(STATUS "check-install: pkgconf ${_c6_c6c_pc_args} -> ${_out}")
      if(_out MATCHES "-I[^ ]*/${_c6_c6datadir}/include( |$)")
        message(FATAL_ERROR
          "check-install: pkgconf ${_c6_c6c_pc_args} 暴露了 c6 语言头目录：${_out}")
      endif()
    endforeach()
    execute_process(
      COMMAND "${_c6_cmake}" -E env "PKG_CONFIG_PATH=${_c6_c6c_pc_dir}"
              "${_c6_c6c_pkgconf}" --variable=prefix c6c
      RESULT_VARIABLE _r OUTPUT_VARIABLE _c6c_pc_prefix
      OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_VARIABLE _err)
    if(NOT _r EQUAL 0)
      message(FATAL_ERROR
        "check-install: pkgconf --variable=prefix c6c 失败 (${_r})\n${_err}")
    endif()
    get_filename_component(_c6c_pc_prefix "${_c6c_pc_prefix}" ABSOLUTE)
    get_filename_component(_c6_root_abs2 "${_c6_root}" ABSOLUTE)
    if(NOT _c6c_pc_prefix STREQUAL _c6_root_abs2)
      message(FATAL_ERROR
        "check-install: c6c.pc 的 prefix 未随 DESTDIR 重定位："
        "${_c6c_pc_prefix} != ${_c6_root_abs2}")
    endif()
    message(STATUS "check-install: pkgconf c6c prefix -> ${_c6c_pc_prefix}")
  endif()
endif()

# find_package(c6c)：c6c 有自己的命名空间（c6c::compiler / c6c::libc6c），
# 不靠 c6::libtcc 那条兼容路径也能被下游正常消费。
if(_c6_install_c6c AND _c6_have_cmake_pkg AND _c6_c6c_packagedir)
  set(_c6_c6c_config_dir "${_c6_root}/${_c6_c6c_packagedir}")
  foreach(_f IN ITEMS
      "${_c6_c6c_config_dir}/c6cConfig.cmake"
      "${_c6_c6c_config_dir}/c6cConfigVersion.cmake"
      "${_c6_c6c_config_dir}/c6cTargets.cmake")
    if(NOT EXISTS "${_f}")
      message(FATAL_ERROR "check-install: 安装树里缺 ${_f}")
    endif()
  endforeach()

  # C6_INSTALL_C6LIB=OFF 的包里没有 libc6c：既不能请求 libc6c 组件（组件
  # 找不到会让 REQUIRED 直接失败），也不能链 c6c::libc6c（target 不存在，
  # configure 阶段就报错）。这种合法配置只验 c6c::compiler。
  if(_c6_have_c6lib STREQUAL "ON")
    set(_c6_c6c_components "compiler libc6c")
    set(_c6_c6c_link "target_link_libraries(c6c-consumer PRIVATE c6c::libc6c)")
  else()
    set(_c6_c6c_components "compiler")
    set(_c6_c6c_link "")
    message(STATUS
      "check-install: C6_INSTALL_C6LIB=OFF —— find_package(c6c) 只验 "
      "c6c::compiler，不请求/不链接 c6c::libc6c")
  endif()
  file(MAKE_DIRECTORY "${_c6_consumer}/c6c")
  file(WRITE "${_c6_consumer}/c6c/CMakeLists.txt"
"cmake_minimum_required(VERSION 3.18)
project(c6c-consumer LANGUAGES C)
find_package(c6c REQUIRED COMPONENTS ${_c6_c6c_components})
if(NOT TARGET c6c::compiler)
  message(FATAL_ERROR \"c6cConfig 没有给出 c6c::compiler\")
endif()
add_executable(c6c-consumer main.c)
${_c6_c6c_link}
")
  if(_c6_have_c6lib STREQUAL "ON")
    file(WRITE "${_c6_consumer}/c6c/main.c"
"#include <c6lib.h>
#include <stdio.h>
int main(void)
{
    C6State *s = c6_new();
    if (!s) { fprintf(stderr, \"c6_new() failed\\n\"); return 1; }
    c6_delete(s);
    puts(\"c6c lib ok\");
    return 0;
}
")
  else()
    file(WRITE "${_c6_consumer}/c6c/main.c"
"#include <stdio.h>
int main(void)
{
    puts(\"c6c compiler ok\");
    return 0;
}
")
  endif()
  execute_process(
    COMMAND "${_c6_cmake}" -S "${_c6_consumer}/c6c" -B "${_c6_consumer}/c6c/build"
            "-Dc6c_DIR=${_c6_c6c_config_dir}" "-DCMAKE_C_COMPILER=${_c6_cc}"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR
      "check-install: c6c 消费方 configure 失败 (${_r})\n${_out}\n${_err}")
  endif()
  execute_process(
    COMMAND "${_c6_cmake}" --build "${_c6_consumer}/c6c/build"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR
      "check-install: c6c 消费方编译失败 (${_r})\n${_out}\n${_err}")
  endif()
  execute_process(
    COMMAND ${_c6_run_env} "${_c6_consumer}/c6c/build/c6c-consumer"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR
      "check-install: c6c 消费方运行失败 (${_r})\n${_out}\n${_err}")
  endif()
  message(STATUS "check-install: find_package(c6c) 消费方运行 -> ${_out}")
endif()

if(_c6_have_pc)
  set(_c6_pc_dir "${_c6_root}/${_c6_pkgconfig}")
  if(NOT EXISTS "${_c6_pc_dir}/c6.pc")
    message(FATAL_ERROR "check-install: 安装树里缺 ${_c6_pc_dir}/c6.pc")
  endif()
  # c6c.pc 与 c6c 的二进制/数据同进退：只有这次装了 c6c 才该有它。
  if(_c6_install_c6c AND NOT EXISTS "${_c6_pc_dir}/c6c.pc")
    message(FATAL_ERROR "check-install: 安装树里缺 ${_c6_pc_dir}/c6c.pc")
  elseif(NOT _c6_install_c6c AND EXISTS "${_c6_pc_dir}/c6c.pc")
    message(FATAL_ERROR
      "check-install: C6_INSTALL_C6C=OFF 却装了 ${_c6_pc_dir}/c6c.pc")
  endif()
  if(_c6_have_c6lib STREQUAL "ON" AND NOT EXISTS "${_c6_pc_dir}/c6lib.pc")
    message(FATAL_ERROR "check-install: 安装树里缺 ${_c6_pc_dir}/c6lib.pc")
  endif()
  if(_c6_have_libtcc_pc STREQUAL "ON" AND _c6_have_tcc STREQUAL "ON"
     AND NOT EXISTS "${_c6_pc_dir}/libtcc.pc")
    message(FATAL_ERROR "check-install: 安装树里缺 ${_c6_pc_dir}/libtcc.pc")
  endif()
  find_program(_c6_pkgconf NAMES pkgconf pkg-config)
  if(_c6_pkgconf)
    foreach(_c6_pc_args IN ITEMS
        "--modversion;c6"
        "--cflags;--libs;c6"
        "--static;--libs;c6")
      execute_process(
        COMMAND "${_c6_cmake}" -E env "PKG_CONFIG_PATH=${_c6_pc_dir}"
                "${_c6_pkgconf}" ${_c6_pc_args}
        RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
      if(NOT _r EQUAL 0)
        message(FATAL_ERROR
          "check-install: pkgconf ${_c6_pc_args} 失败 (${_r})\n${_err}")
      endif()
      message(STATUS "check-install: pkgconf ${_c6_pc_args} -> ${_out}")
      # c6 语言头（c6/include，含它自己的 stdio.h）绝不能出现在宿主 C
      # 程序的 Cflags 里：宿主头只在 c6/host/include。
      if(_out MATCHES "-I[^ ]*/${_c6_c6datadir}/include( |$)")
        message(FATAL_ERROR
          "check-install: pkgconf ${_c6_pc_args} 暴露了 c6 语言头目录：${_out}")
      endif()
    endforeach()
    # .pc 的 prefix 用 ${pcfiledir} 反推，必须指到 DESTDIR 里的暂存根，
    # 否则包被搬到别的前缀后会去找打包机上的绝对路径。
    execute_process(
      COMMAND "${_c6_cmake}" -E env "PKG_CONFIG_PATH=${_c6_pc_dir}"
              "${_c6_pkgconf}" --variable=prefix c6
      RESULT_VARIABLE _r OUTPUT_VARIABLE _pc_prefix
      OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_VARIABLE _err)
    if(NOT _r EQUAL 0)
      message(FATAL_ERROR
        "check-install: pkgconf --variable=prefix 失败 (${_r})\n${_err}")
    endif()
    get_filename_component(_pc_prefix "${_pc_prefix}" ABSOLUTE)
    get_filename_component(_c6_root_abs "${_c6_root}" ABSOLUTE)
    if(NOT _pc_prefix STREQUAL _c6_root_abs)
      message(FATAL_ERROR
        "check-install: pkgconf prefix 未随 DESTDIR 重定位："
        "${_pc_prefix} != ${_c6_root_abs}")
    endif()
    message(STATUS "check-install: pkgconf prefix -> ${_pc_prefix}")
  else()
    message(STATUS "check-install: 没找到 pkgconf，跳过 .pc 运行时校验")
  endif()
else()
  # C6_INSTALL_PKGCONF=OFF 也是公开选项：同样「跳过并反向断言」，而不是让
  # 断言悄悄消失——选项真生效的表现是 .pc 一个都不出现。
  message(STATUS
    "check-install: C6_INSTALL_PKGCONF=OFF —— 跳过 .pc 断言（该配置不安装 "
    "pkgconf 元数据）")
  foreach(_f IN ITEMS
      "${_c6_root}/${_c6_pkgconfig}/c6.pc"
      "${_c6_root}/${_c6_pkgconfig}/c6c.pc")
    if(EXISTS "${_f}")
      message(FATAL_ERROR
        "check-install: C6_INSTALL_PKGCONF=OFF 却装了 ${_f}")
    endif()
  endforeach()
endif()

if(_c6_have_cmake_pkg)
  set(_c6_config_dir "${_c6_root}/${_c6_packagedir}")
  foreach(_f IN ITEMS
      "${_c6_config_dir}/c6Config.cmake"
      "${_c6_config_dir}/c6ConfigVersion.cmake"
      "${_c6_config_dir}/c6Targets.cmake")
    if(NOT EXISTS "${_f}")
      message(FATAL_ERROR "check-install: 安装树里缺 ${_f}")
    endif()
  endforeach()

  # tcc flavour 有 c6::libtcc；默认 c6c-only flavour 装了嵌入库时由
  # c6::c6lib（libc6c）承接同一个 find_package(c6) 的名字；两者都没有
  # （C6_INSTALL_C6LIB=OFF）时只验 c6::compiler，不请求也不链接任何库。
  if(_c6_have_tcc STREQUAL "ON")
    set(_c6_consumer_components "libtcc compiler")
    set(_c6_consumer_target "c6::libtcc")
    set(_c6_consumer_link "target_link_libraries(c6-consumer PRIVATE c6::libtcc)")
    file(WRITE "${_c6_consumer}/main.c"
"#include <libtcc.h>
#include <stdio.h>
int main(void)
{
    TCCState *s = tcc_new();
    if (!s) { fprintf(stderr, \"tcc_new() failed\\n\"); return 1; }
    tcc_delete(s);
    puts(\"libtcc ok\");
    return 0;
}
")
  elseif(_c6_have_c6lib STREQUAL "ON")
    set(_c6_consumer_components "c6lib compiler")
    set(_c6_consumer_target "c6::c6lib")
    set(_c6_consumer_link "target_link_libraries(c6-consumer PRIVATE c6::c6lib)")
    file(WRITE "${_c6_consumer}/main.c"
"#include <c6lib.h>
#include <stdio.h>
int main(void)
{
    C6State *s = c6_new();
    if (!s) { fprintf(stderr, \"c6_new() failed\\n\"); return 1; }
    c6_delete(s);
    puts(\"libc6c ok\");
    return 0;
}
")
  else()
    set(_c6_consumer_components "compiler")
    set(_c6_consumer_target "c6::compiler")
    set(_c6_consumer_link "")
    message(STATUS
      "check-install: C6_INSTALL_C6LIB=OFF 且无 tcc —— find_package(c6) "
      "只验 c6::compiler，不请求/不链接任何库")
    file(WRITE "${_c6_consumer}/main.c"
"#include <stdio.h>
int main(void)
{
    puts(\"c6 compiler ok\");
    return 0;
}
")
  endif()
  file(WRITE "${_c6_consumer}/CMakeLists.txt"
"cmake_minimum_required(VERSION 3.18)
project(c6-consumer LANGUAGES C)
find_package(c6 REQUIRED COMPONENTS ${_c6_consumer_components})
if(NOT TARGET ${_c6_consumer_target})
  message(FATAL_ERROR \"c6Config 没有给出 ${_c6_consumer_target}\")
endif()
add_executable(c6-consumer main.c)
${_c6_consumer_link}
")

  # c6_DIR 直接指向暂存树：configure_package_config_file 生成的路径以
  # PACKAGE_PREFIX_DIR 为基准，所以 DESTDIR 里的配置也能正确重定位。
  execute_process(
    COMMAND "${_c6_cmake}" -S "${_c6_consumer}" -B "${_c6_consumer}/build"
            "-Dc6_DIR=${_c6_config_dir}" "-DCMAKE_C_COMPILER=${_c6_cc}"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR "check-install: 消费方 configure 失败 (${_r})\n${_out}\n${_err}")
  endif()
  execute_process(
    COMMAND "${_c6_cmake}" --build "${_c6_consumer}/build"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR "check-install: 消费方编译失败 (${_r})\n${_out}\n${_err}")
  endif()
  execute_process(
    COMMAND ${_c6_run_env} "${_c6_consumer}/build/c6-consumer"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(NOT _r EQUAL 0)
    message(FATAL_ERROR "check-install: 消费方运行失败 (${_r})\n${_out}\n${_err}")
  endif()
  message(STATUS "check-install: find_package(c6) 消费方运行 -> ${_out}")

  # 负例：一个明显不存在的版本必须被 c6ConfigVersion.cmake 拒绝，否则
  # 版本文件没有真正生效。
  file(MAKE_DIRECTORY "${_c6_consumer}/negative")
  file(WRITE "${_c6_consumer}/negative/CMakeLists.txt"
"cmake_minimum_required(VERSION 3.18)
project(c6-negative LANGUAGES NONE)
find_package(c6 999.0 REQUIRED)
")
  execute_process(
    COMMAND "${_c6_cmake}" -S "${_c6_consumer}/negative"
            -B "${_c6_consumer}/negative/build" "-Dc6_DIR=${_c6_config_dir}"
    RESULT_VARIABLE _r OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
  if(_r EQUAL 0)
    message(FATAL_ERROR
      "check-install: find_package(c6 999.0) 竟然通过，版本文件没生效")
  endif()
  message(STATUS "check-install: find_package(c6 999.0) 按预期被拒绝")
endif()

message(STATUS "check-install: 通过（stage=${_c6_stage}）")
