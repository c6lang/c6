# 根 Makefile —— GNU make 的兼容转发入口，不含任何构建逻辑。
#
# CMake 仍是本仓库唯一的构建系统（见 CMakeLists.txt 与 c6c/docs/acceptance.md）；
# 本文件只做两件事：
#   1) 默认目标只打印用法，直接 `make` 绝不会触发数分钟的验收；
#   2) `make check-c6c/feat` 等价于 `cmake --build $(BUILD) --target check-c6c`，
#      即验收 (1)(2)(3) 的完整口径，语义完全由 CMake target 决定。
# 转发用 `cmake --build`，不依赖构建目录里 CMake 生成的 Makefile / GNUmakefile，
# 所以这个兼容入口的形状由本文件固定，跟构建目录新旧无关。
# 本文件不生成、也不应提交任何构建产物：构建目录默认 out，可用 BUILD=<dir> 覆盖。

BUILD ?= out
CMAKE ?= cmake

.PHONY: help check-c6c/feat
.DEFAULT_GOAL := help

help:
	@printf '%s\n' \
	  '根 Makefile 只是 GNU make 兼容转发入口，构建系统仍是 CMake。' \
	  '' \
	  '  make check-c6c/feat          完整 CMake 验收，等价于' \
	  '                               cmake --build $(BUILD) --target check-c6c' \
	  '  make BUILD=<dir> check-c6c/feat   换构建目录（默认 BUILD=out）' \
	  '' \
	  '其它入口（fast / check-all-c6c / check-c6c-perf / ctest -L ...）见' \
	  'c6c/docs/acceptance.md；本 Makefile 不复制它们。'

check-c6c/feat:
	@set -e; \
	cache='$(BUILD)/CMakeCache.txt'; \
	src=`pwd`; \
	if [ -f "$$cache" ]; then \
	  home=`sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$$cache" | tail -1`; \
	  if [ -n "$$home" ] && [ "$$home" != "$$src" ]; then \
	    printf 'make: 构建目录 %s 是由 %s 配置的，与当前源码树 %s 不一致。\n' '$(BUILD)' "$$home" "$$src" >&2; \
	    printf 'make: 请换一个空的构建目录，例如 make BUILD=build-feat check-c6c/feat\n' >&2; \
	    exit 1; \
	  fi; \
	  if [ "`sed -n 's/^BUILD_TESTING:BOOL=//p' "$$cache" | tail -1`" != ON ]; then \
	    printf 'make: %s 的 BUILD_TESTING 不是 ON，先原地重配置\n' '$(BUILD)'; \
	    $(CMAKE) -S . -B $(BUILD) -DBUILD_TESTING=ON; \
	  fi; \
	else \
	  printf 'make: 配置构建目录 %s（-DBUILD_TESTING=ON）\n' '$(BUILD)'; \
	  mkdir -p $(BUILD); \
	  $(CMAKE) -S . -B $(BUILD) -DBUILD_TESTING=ON; \
	fi; \
	$(CMAKE) --build $(BUILD) --target check-c6c
