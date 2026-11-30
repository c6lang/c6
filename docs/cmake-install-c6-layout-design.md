# CMake 安装补齐 `<prefix>/c6/` 布局

## 目标

用户反馈：`make install`（即 `cmake --install build` / `cmake --build build --target install`）
装完后 prefix 下没有 `c6` 目录。此前只有 `c6c install`（`c6c/c6c.yaml` 的
`pkg_files`）改成了「可执行在 `bin/`，运行时与自带头收进 `<prefix>/c6/`」，
CMake 的安装清单没跟着改，所以 `make install` 仍把数据落到
`<prefix>/lib/c6/`。目标是让两条安装路径给出同一套布局：

- `<prefix>/bin/c6c`（以及默认形态的 `bin/c6` 兼容别名）；
- `<prefix>/c6/lib/rt.c6`；
- `<prefix>/c6/include/*.h` 与 `<prefix>/c6/include/sys/*.h`。

## 根因

`cmake/C6Install.cmake` 里 c6c 的自带头文件与 `rt.c6` 的 `DESTINATION` 是
`${C6_LIBDIR_REL}/c6/...`。`c6c/src/{main,parse,pm}.c6` 已经能按 `argv[0]`
找到 `<bin>/../c6/...`，也保留 `<bin>/../lib/c6/...` 作为旧安装的读取兼容；
但 CMake 安装从不创建前者，因此 `make install` 的产品没有 `c6` 目录。

## 分解

1. **安装规则**（cmake 组）：在 `cmake/C6Options.cmake` 增加 prefix 相对的
   `C6_C6DATADIR_REL = c6`；`cmake/C6Install.cmake` 把自带头、`sys/` 与
   `rt.c6` 装到该目录；`cmake/C6CheckInstall.cmake` /
   `cmake/c6-check-install.cmake.in` 的 DESTDIR 暂存树校验改查新路径，并保留
   「装出去的 c6c 真能编译并运行」这条端到端判据。
2. **文档与包元数据**（docs 组）：`README.md`、`docs/reference/cli.md`、
   `c6c/docs/management.md`、`cmake/C6CInstall.cmake`、`cmake/C6Packaging.cmake`
   中把 CMake/c6c 安装的**规范**路径写成 `<prefix>/c6/`；
   旧的 `<prefix>/lib/c6/` 只作为「读取兼容」出现，不再当成安装落点。

## 验收判据

- 全新 `cmake -S . -B <tmp>/build`（默认 `C6_ENABLE_TCC=OFF`）→
  `cmake --build <tmp>/build --target c6c` →
  `DESTDIR=<tmp>/stage cmake --install <tmp>/build` 后存在：
  `<stage>/usr/local/bin/c6c`、`<stage>/usr/local/c6/lib/rt.c6`、
  `<stage>/usr/local/c6/include/stddef.h`、
  `<stage>/usr/local/c6/include/sys/stat.h`；`<prefix>/lib/c6` 不再是安装落点。
- `cmake --build <tmp>/build --target check-install` 通过（含 c6c 编译运行判据）。
- 用暂存树里的 `bin/c6c` 在 `C6C_RT` unset 的环境里编译并运行一个
  `#include <stddef.h>` 的程序，退出码符合脚本断言，无「找不到自带运行时」。
- 文档里不存在仍把 `<libdir>/c6/` 当作 CMake 安装落点的描述。
- 不提交构建产物；构建目录与 stage 放 `/tmp`。

## 风险与边界

- CPack 复用 install() 清单，改路径会改变 DEB/RPM/TGZ 的内容；这是本需求的
  本意（两条安装路径统一），但源码侧的旧路径读取 fallback 必须保留，避免
  已装用户升级后失效。
- `c6` 是相对 prefix 的固定目录，不走 GNUInstallDirs 的 libdir；这对
  DESTDIR / `--prefix` / CPack 都是安全的前缀内相对路径。
- 只集成一个 worker 的改动后立刻核验并提交；不追与本轮无关的既有失败。
