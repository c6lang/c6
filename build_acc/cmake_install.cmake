# Install script for directory: /media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0

# Set the install prefix
if(NOT DEFINED CMAKE_INSTALL_PREFIX)
  set(CMAKE_INSTALL_PREFIX "/home/winger/.local")
endif()
string(REGEX REPLACE "/$" "" CMAKE_INSTALL_PREFIX "${CMAKE_INSTALL_PREFIX}")

# Set the install configuration name.
if(NOT DEFINED CMAKE_INSTALL_CONFIG_NAME)
  if(BUILD_TYPE)
    string(REGEX REPLACE "^[^A-Za-z0-9_]+" ""
           CMAKE_INSTALL_CONFIG_NAME "${BUILD_TYPE}")
  else()
    set(CMAKE_INSTALL_CONFIG_NAME "")
  endif()
  message(STATUS "Install configuration: \"${CMAKE_INSTALL_CONFIG_NAME}\"")
endif()

# Set the component getting installed.
if(NOT CMAKE_INSTALL_COMPONENT)
  if(COMPONENT)
    message(STATUS "Install component: \"${COMPONENT}\"")
    set(CMAKE_INSTALL_COMPONENT "${COMPONENT}")
  else()
    set(CMAKE_INSTALL_COMPONENT)
  endif()
endif()

# Install shared libraries without execute permission?
if(NOT DEFINED CMAKE_INSTALL_SO_NO_EXE)
  set(CMAKE_INSTALL_SO_NO_EXE "1")
endif()

# Is this installation the result of a crosscompile?
if(NOT DEFINED CMAKE_CROSSCOMPILING)
  set(CMAKE_CROSSCOMPILING "FALSE")
endif()

# Set path to fallback-tool for dependency-resolution.
if(NOT DEFINED CMAKE_OBJDUMP)
  set(CMAKE_OBJDUMP "/usr/bin/objdump")
endif()

if(NOT CMAKE_INSTALL_LOCAL_ONLY)
  # Include the install script for the subdirectory.
  include("/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/tcc/cmake_install.cmake")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/host/include" TYPE FILE FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/c6lib.h")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib" TYPE FILE FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/build/libc6c.a")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib" TYPE PROGRAM FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/build/libc6c.so")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/bin" TYPE PROGRAM FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/build/stdub")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib/cmake/c6c" TYPE FILE FILES
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6cConfig.cmake"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6cConfigVersion.cmake"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6cTargets.cmake"
    )
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib/pkgconfig" TYPE FILE FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6c.pc")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/bin" TYPE PROGRAM RENAME "c6" FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/build/c6c")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/bin" TYPE PROGRAM RENAME "c6c" FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/build/c6c")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/include" TYPE FILE FILES
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/ctype.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/errno.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/fcntl.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/float.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/fnmatch.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/getopt.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/iso646.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/limits.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdalign.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdarg.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdatomic.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdbool.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stddef.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdint.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdio.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdlib.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/stdnoreturn.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/string.h"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/unistd.h"
    )
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/include" TYPE DIRECTORY FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/include/sys")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib" TYPE FILE FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/lib/rt.c6")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/share/doc/c6c/docs" TYPE DIRECTORY FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/docs/" FILES_MATCHING REGEX "/[^/]*\\.md$")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/share/doc/c6c" TYPE FILE FILES
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/README.md"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/CHANGELOG.md"
    )
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/share/doc/c6c" TYPE FILE OPTIONAL RENAME "copyright" FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/LICENSE")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/share/doc/c6c" TYPE FILE OPTIONAL FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/LICENSE")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib/cmake/c6" TYPE FILE FILES
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6Config.cmake"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6ConfigVersion.cmake"
    "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6Targets.cmake"
    )
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib/pkgconfig" TYPE FILE FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6.pc")
endif()

if(CMAKE_INSTALL_COMPONENT STREQUAL "Unspecified" OR NOT CMAKE_INSTALL_COMPONENT)
  file(INSTALL DESTINATION "${CMAKE_INSTALL_PREFIX}/c6/lib/pkgconfig" TYPE FILE FILES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6lib.pc")
endif()

string(REPLACE ";" "\n" CMAKE_INSTALL_MANIFEST_CONTENT
       "${CMAKE_INSTALL_MANIFEST_FILES}")
if(CMAKE_INSTALL_LOCAL_ONLY)
  file(WRITE "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/install_local_manifest.txt"
     "${CMAKE_INSTALL_MANIFEST_CONTENT}")
endif()
if(CMAKE_INSTALL_COMPONENT)
  if(CMAKE_INSTALL_COMPONENT MATCHES "^[a-zA-Z0-9_.+-]+$")
    set(CMAKE_INSTALL_MANIFEST "install_manifest_${CMAKE_INSTALL_COMPONENT}.txt")
  else()
    string(MD5 CMAKE_INST_COMP_HASH "${CMAKE_INSTALL_COMPONENT}")
    set(CMAKE_INSTALL_MANIFEST "install_manifest_${CMAKE_INST_COMP_HASH}.txt")
    unset(CMAKE_INST_COMP_HASH)
  endif()
else()
  set(CMAKE_INSTALL_MANIFEST "install_manifest.txt")
endif()

if(NOT CMAKE_INSTALL_LOCAL_ONLY)
  file(WRITE "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/${CMAKE_INSTALL_MANIFEST}"
     "${CMAKE_INSTALL_MANIFEST_CONTENT}")
endif()
