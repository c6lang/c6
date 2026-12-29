# c6 IMPORTED targets（由 c6/CMakeLists.txt 生成，请勿手改）
# 由 c6Config.cmake include；C6_EXECUTABLE / C6_LIBTCC_LIBRARY 等在那里定义。

if(NOT DEFINED C6_LIBTCC_LIBRARY)
  message(FATAL_ERROR
    "c6Targets.cmake 必须由 find_package(c6) 通过 c6Config.cmake 引入")
endif()

if(NOT TARGET c6::compiler)
  add_executable(c6::compiler IMPORTED)
  set_target_properties(c6::compiler PROPERTIES
    IMPORTED_LOCATION "${C6_EXECUTABLE}")
endif()

if(NOT TARGET c6::c6lib AND DEFINED C6_C6LIB_LIBRARY AND EXISTS "${C6_C6LIB_LIBRARY}")
  # c6c 自己的嵌入库（c6_* API），不依赖 tcc。
  add_library(c6::c6lib STATIC IMPORTED)
  set_target_properties(c6::c6lib PROPERTIES
    IMPORTED_LOCATION "${C6_C6LIB_LIBRARY}"
    INTERFACE_INCLUDE_DIRECTORIES "${C6_INCLUDE_DIR}")
endif()

if(NOT TARGET c6::libtcc AND EXISTS "${C6_LIBTCC_LIBRARY}")
  # 只有真装了 tcc 才有 c6::libtcc；无 tcc 的构建不拿 libc6c 冒充它。
  add_library(c6::libtcc STATIC IMPORTED)
  set_target_properties(c6::libtcc PROPERTIES
    IMPORTED_LOCATION "${C6_LIBTCC_LIBRARY}"
    INTERFACE_INCLUDE_DIRECTORIES "${C6_INCLUDE_DIR}"
    INTERFACE_LINK_LIBRARIES "m;dl;pthread")
endif()

if(TARGET c6::libtcc)
  set(c6_LIBRARIES c6::libtcc)
elseif(TARGET c6::c6lib)
  set(c6_LIBRARIES c6::c6lib)
endif()
set(c6_INCLUDE_DIRS "${C6_INCLUDE_DIR}")
