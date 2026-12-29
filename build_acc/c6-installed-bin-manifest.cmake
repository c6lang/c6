# 由 cmake/C6Install.cmake 在 configure 时生成；不要手改，改清单去改
# cmake/C6Install.cmake 顶部的 C6_INSTALLED_BINS。本次 configure 的取值：
set(_c6_m_bindir "bin")
set(_c6_m_bins "c6;c6c;stdub")
set(_c6_m_links "")
set(_c6_m_dupes "c6:c6c")
set(_c6_m_globs "")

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
