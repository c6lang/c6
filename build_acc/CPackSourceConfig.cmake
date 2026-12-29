# This file will be configured to contain variables for CPack. These variables
# should be set in the CMake list file of the project before CPack module is
# included. The list of available CPACK_xxx variables and their associated
# documentation may be obtained using
#  cpack --help-variable-list
#
# Some variables are common to all generators (e.g. CPACK_PACKAGE_NAME)
# and some are specific to a generator
# (e.g. CPACK_NSIS_EXTRA_INSTALL_COMMANDS). The generator specific variables
# usually begin with CPACK_<GENNAME>_xxxx.


set(CPACK_BUILD_SOURCE_DIRS "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0;/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc")
set(CPACK_CMAKE_GENERATOR "Unix Makefiles")
set(CPACK_COMPONENT_UNSPECIFIED_HIDDEN "TRUE")
set(CPACK_COMPONENT_UNSPECIFIED_REQUIRED "TRUE")
set(CPACK_DEBIAN_FILE_NAME "DEB-DEFAULT")
set(CPACK_DEBIAN_PACKAGE_ARCHITECTURE "amd64")
set(CPACK_DEBIAN_PACKAGE_CONFLICTS "c6, tcc")
set(CPACK_DEBIAN_PACKAGE_DEPENDS "libc6 (>= 2.17)")
set(CPACK_DEBIAN_PACKAGE_HOMEPAGE "https://github.com/c6lang/c6")
set(CPACK_DEBIAN_PACKAGE_MAINTAINER "taotieren <admin@taotieren.com>")
set(CPACK_DEBIAN_PACKAGE_PRIORITY "optional")
set(CPACK_DEBIAN_PACKAGE_PROVIDES "c6")
set(CPACK_DEBIAN_PACKAGE_RELEASE "1")
set(CPACK_DEBIAN_PACKAGE_SECTION "devel")
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS "OFF")
set(CPACK_DEBIAN_PACKAGE_VERSION "0.9.1")
set(CPACK_DEFAULT_PACKAGE_DESCRIPTION_FILE "/usr/share/cmake-3.31/Templates/CPack.GenericDescription.txt")
set(CPACK_DEFAULT_PACKAGE_DESCRIPTION_SUMMARY "c6 built using CMake")
set(CPACK_DMG_SLA_USE_RESOURCE_FILE_LICENSE "ON")
set(CPACK_GENERATOR "TGZ")
set(CPACK_GENERATOR "TGZ")
set(CPACK_IGNORE_FILES "/\\.git/;/build/;/build-.*/;/packages/;/stage/;/tcc/config\\.mak$;/tcc/config\\.h$;/tcc/\\.c6-;/tcc/c6$;/tcc/libtcc\\.(a|so|dylib);/tcc/libtcc1.*\\.a$;/tcc/config\\.texi$;/tcc/tcc\\.1$;/tcc/tcc-doc\\.(info|html)$;/\\.o$;/\\.a$;/\\.so;/\\.dylib$;/\\.exe$;/\\.core$;/bench/async/.*/target/")
set(CPACK_INNOSETUP_ARCHITECTURE "x64")
set(CPACK_INSTALLED_DIRECTORIES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0;/")
set(CPACK_INSTALL_CMAKE_PROJECTS "")
set(CPACK_INSTALL_PREFIX "/home/winger/.local")
set(CPACK_MODULE_PATH "")
set(CPACK_NSIS_DISPLAY_NAME "c6c 0.9.1")
set(CPACK_NSIS_INSTALLER_ICON_CODE "")
set(CPACK_NSIS_INSTALLER_MUI_ICON_CODE "")
set(CPACK_NSIS_INSTALL_ROOT "$PROGRAMFILES")
set(CPACK_NSIS_PACKAGE_NAME "c6c 0.9.1")
set(CPACK_NSIS_UNINSTALL_NAME "Uninstall")
set(CPACK_OBJCOPY_EXECUTABLE "/usr/bin/objcopy")
set(CPACK_OBJDUMP_EXECUTABLE "/usr/bin/objdump")
set(CPACK_OUTPUT_CONFIG_FILE "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/CPackConfig.cmake")
set(CPACK_PACKAGE_CHECKSUM "SHA256")
set(CPACK_PACKAGE_CONTACT "taotieren <admin@taotieren.com>")
set(CPACK_PACKAGE_DEFAULT_LOCATION "/")
set(CPACK_PACKAGE_DESCRIPTION "c6c is the c6 language compiler written in c6 itself: self-hosting, no
tcc involved, with native x86-64, C99 and LLVM IR backends.
This package ships the compiler (installed as both c6 and c6c), the
embeddable libc6c library, its bundled headers and runtime source
(c6/lib/rt.c6 under the installation prefix, with bundled headers under
c6/include/), the CMake package config, pkgconf metadata and the c6
documentation under c6/share/doc/c6c.
")
set(CPACK_PACKAGE_DESCRIPTION_FILE "/usr/share/cmake-3.31/Templates/CPack.GenericDescription.txt")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "c6c - the c6 compiler written in c6")
set(CPACK_PACKAGE_FILE_NAME "c6c-0.9.1-Source")
set(CPACK_PACKAGE_HOMEPAGE_URL "https://github.com/c6lang/c6")
set(CPACK_PACKAGE_INSTALL_DIRECTORY "c6c 0.9.1")
set(CPACK_PACKAGE_INSTALL_REGISTRY_KEY "c6c 0.9.1")
set(CPACK_PACKAGE_NAME "c6c")
set(CPACK_PACKAGE_RELOCATABLE "true")
set(CPACK_PACKAGE_VENDOR "c6lang")
set(CPACK_PACKAGE_VERSION "0.9.1")
set(CPACK_PACKAGE_VERSION_MAJOR "0")
set(CPACK_PACKAGE_VERSION_MINOR "9")
set(CPACK_PACKAGE_VERSION_PATCH "1")
set(CPACK_PACKAGING_INSTALL_PREFIX "/home/winger/.local")
set(CPACK_PRE_BUILD_SCRIPTS "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/c6-check-package-bins.cmake")
set(CPACK_READELF_EXECUTABLE "/usr/bin/readelf")
set(CPACK_RESOURCE_FILE_LICENSE "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/c6c/LICENSE")
set(CPACK_RESOURCE_FILE_README "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/README.md")
set(CPACK_RESOURCE_FILE_WELCOME "/usr/share/cmake-3.31/Templates/CPack.GenericWelcome.txt")
set(CPACK_RPM_FILE_NAME "RPM-DEFAULT")
set(CPACK_RPM_PACKAGE_AUTOPROV "OFF")
set(CPACK_RPM_PACKAGE_AUTOREQ "OFF")
set(CPACK_RPM_PACKAGE_CONFLICTS "c6 tcc")
set(CPACK_RPM_PACKAGE_DESCRIPTION "c6c is the c6 language compiler written in c6 itself: self-hosting, no
tcc involved, with native x86-64, C99 and LLVM IR backends.
This package ships the compiler (installed as both c6 and c6c), the
embeddable libc6c library, its bundled headers and runtime source
(c6/lib/rt.c6 under the installation prefix, with bundled headers under
c6/include/), the CMake package config, pkgconf metadata and the c6
documentation under c6/share/doc/c6c.
")
set(CPACK_RPM_PACKAGE_GROUP "Development/Tools")
set(CPACK_RPM_PACKAGE_LICENSE "MIT")
set(CPACK_RPM_PACKAGE_PROVIDES "c6")
set(CPACK_RPM_PACKAGE_RELEASE "1")
set(CPACK_RPM_PACKAGE_RELOCATABLE "OFF")
set(CPACK_RPM_PACKAGE_REQUIRES "glibc")
set(CPACK_RPM_PACKAGE_SOURCES "ON")
set(CPACK_RPM_PACKAGE_SUMMARY "c6c - the c6 compiler written in c6")
set(CPACK_RPM_PACKAGE_URL "https://github.com/c6lang/c6")
set(CPACK_RPM_SPEC_MORE_DEFINE "%define _build_id_links none
%define debug_package %{nil}
%define __debug_install_post %{nil}")
set(CPACK_SET_DESTDIR "OFF")
set(CPACK_SOURCE_GENERATOR "TGZ")
set(CPACK_SOURCE_IGNORE_FILES "/\\.git/;/build/;/build-.*/;/packages/;/stage/;/tcc/config\\.mak$;/tcc/config\\.h$;/tcc/\\.c6-;/tcc/c6$;/tcc/libtcc\\.(a|so|dylib);/tcc/libtcc1.*\\.a$;/tcc/config\\.texi$;/tcc/tcc\\.1$;/tcc/tcc-doc\\.(info|html)$;/\\.o$;/\\.a$;/\\.so;/\\.dylib$;/\\.exe$;/\\.core$;/bench/async/.*/target/")
set(CPACK_SOURCE_INSTALLED_DIRECTORIES "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0;/")
set(CPACK_SOURCE_OUTPUT_CONFIG_FILE "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/CPackSourceConfig.cmake")
set(CPACK_SOURCE_PACKAGE_FILE_NAME "c6c-0.9.1-Source")
set(CPACK_SOURCE_TOPLEVEL_TAG "Linux-Source")
set(CPACK_STRIP_FILES "")
set(CPACK_SYSTEM_NAME "Linux")
set(CPACK_THREADS "1")
set(CPACK_TOPLEVEL_TAG "Linux-Source")
set(CPACK_WIX_SIZEOF_VOID_P "8")

if(NOT CPACK_PROPERTIES_FILE)
  set(CPACK_PROPERTIES_FILE "/media/winger/_dde_data/superc/.git/dsh-worktrees/session-51d47064-acf2-4744-9fde-4881afd0/build_acc/CPackProperties.cmake")
endif()

if(EXISTS ${CPACK_PROPERTIES_FILE})
  include(${CPACK_PROPERTIES_FILE})
endif()
