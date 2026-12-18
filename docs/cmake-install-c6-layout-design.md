# 安装全量收敛到 `<prefix>/c6/`（bin 除外）

## 目标

用户反馈：`cmake --install` / `make install` 装完后，除 `bin/` 外仍有文件散落在
`<prefix>/include/`、`lib/`、`lib/cmake/`、`lib/pkgconfig/`、`share/doc/`。
上一轮修复只把 c6c 的**自带头文件与 `rt.c6`**搬进了 `<prefix>/c6/`，宿主头文件、
嵌入库、CMake/pkgconf 元数据、文档仍走 GNUInstallDirs 的旧落点。本次要求：
**安装树里除 `bin/` 外所有文件都在 `<prefix>/c6/` 下**，CMake 安装与 `c6c install`
两条路径给出同一套布局。

## 规范布局（两种 flavour 共用）

| 路径 | 内容 |
| --- | --- |
| `<prefix>/bin/` | 默认无 tcc 时为 `c6`、`c6c`、`stdub` 三个名字、两件物理二进制；`c6`/`c6c` 同体，`stdub` 是独立 UB 检查器。另有可选的 `tcc` 兼容软链 / 交叉编译器；**唯一允许在 `c6/` 之外的目录** |
| `<prefix>/c6/include/` | c6c 自带的 c6 语言头文件（`stdio.h` / `stddef.h` / `sys/stat.h` …），c6c 按 `argv[0]` 找这里 |
| `<prefix>/c6/host/include/` | 宿主 C 程序用的头（`c6lib.h`、`libtcc.h`）；**必须与上一行分开**，否则 pkgconf 的 `-I` 会让 c6 的 `stdio.h` 盖掉系统头 |
| `<prefix>/c6/lib/` | `libc6c.a` / `.so`、`libtcc.*`、`rt.c6` |
| `<prefix>/c6/lib/pkgconfig/` | `c6.pc` / `c6lib.pc` / `c6c.pc` / `libtcc.pc` |
| `<prefix>/c6/lib/cmake/c6/`、`c6c/` | `find_package(c6)` / `find_package(c6c)` 三件套 |
| `<prefix>/c6/lib/tcc/` | tcc flavour 的 `libtcc1.a`、`.o`、内置头与交叉运行库 |
| `<prefix>/c6/share/doc/c6{,c}/`、`c6/share/doc/tcc/` | 两套文档 |
| `<prefix>/c6/share/man/`、`c6/share/info/` | 上游 tcc 文档 |

旧的 `<prefix>/lib/c6/`、`<prefix>/lib/`、`<prefix>/include/`、`<prefix>/share/`
只作为**既有安装的读取兼容**（源码里的 fallback 不动），不再是安装落点。

### `bin/` 装的是哪几条：权威清单 + 精确集合断言

上表 `bin/` 那行的「可选」有硬判据。`cmake/C6Install.cmake` 顶部的
`C6_INSTALLED_BINS` 逐名登记本次构建该装进 `bin/` 的可执行文件，两个校验点都拿它
做**精确集合相等**比对——少一条、多一条、名字打错都当场报错并点名缺谁/多谁，
不再是 `grep -q 'usr/bin/c6c'` 那种子串包含（子串匹配拦不住删除）：

| 校验点 | 实现在哪 | 看的是哪棵树 |
| --- | --- | --- |
| `cmake --build build --target check-install` | `cmake/c6-check-install.cmake.in` include configure 时烘焙的 `build/c6-installed-bin-manifest.cmake` | DESTDIR 暂存树的 `bin/` |
| `cpack`（DEB / RPM / TGZ） | `cmake/C6Packaging.cmake` 的 `CPACK_PRE_BUILD_SCRIPTS` → `build/c6-check-package-bins.cmake` | 包内暂存树的 `bin/`，红则**不出包** |

默认构建（`C6_ENABLE_TCC=OFF`）的 bin 精确为 **`c6 c6c stdub` 三个名字、两件物理
二进制**。其中 `c6` 与 `c6c` 是**同一个** `c6c/build/c6c` 的两次 `RENAME`，登记在
`C6_INSTALLED_BIN_DUPES` 并由校验逐字节比对；`stdub` 是另一件独立 UB 检查器二进制，
不是 c6c 的组成部分。tcc flavour 另有 `bin/tcc` 兼容软链（`C6_INSTALLED_BIN_LINKS`）；
`--enable-cross` 产出的 `<triple>-tcc` 由 `C6_INSTALLED_BIN_EXTRA_GLOBS` 按模式放行，
没开 cross 时 `bin/` 里出现 `*-tcc` 即违规。

清单在 configure 时烘焙成脚本，所以**改了 install() 或改了这张表都必须重新
configure** 才生效；`check-install` 目标额外依赖 `stdub`，保证「全新构建
目录 + 只建这一个 target」这条路径下独立 UB 检查器也已齐备。删一条 install() 而不同
批改清单，等价于把 `check-install` 与三个打包作业一起弄红。

## 根因

1. `cmake/C6Options.cmake` 用 GNUInstallDirs 的 `FULL_LIBDIR` / `FULL_INCLUDEDIR`
   派生 `C6_LIBDIR_REL` / `C6_INCLUDEDIR_REL` / `C6_PKGCONFIG_DIR_REL`，
   `C6_INSTALL_TCCDIR` / `C6_INSTALL_C6_DOCDIR` 默认也落在 `lib/` / `share/`。
2. `cmake/C6CInstall.cmake`、`cmake/C6LibraryConfig.cmake`、`cmake/c6.pc.in`
   一律使用上述变量，于是库、头、`.pc`、CMake 配置跟着落到旧目录。
3. `c6c/tests/pkgcheck.sh` 与 `.github/workflows/ci.yml` 仍断言旧布局；
   `check-install` 在默认 `C6_ENABLE_TCC=OFF` 下直接返回，没覆盖用户报的那条路径。

## 分解

1. **cmake 组**：在 `C6Options.cmake` 把安装树统一为 prefix 相对的 `c6/...`（保留
   `bin/` 不变）；宿主头单独走 `c6/host/include`，`pkgconf` 的 prefix 反推以新的
   `c6/lib/pkgconfig` 为基准；`CONFIG_TCCDIR` 默认值同步到 `c6/lib/tcc`。
   所有 install() 清单与包配置模板据此重定位。
2. **校验组**：`check-install` 支持两种 flavour 并断言「除 bin 外没有文件落在
   c6/ 之外」；`pkgcheck.sh`、CI 的 staged-install 路径与包内容断言改到新布局，
   保留「装出去的编译器真能编译运行」与 pkgconf/find_package 重定位判据。
3. **一致性组**：README、`docs/reference/cli.md`、`c6c/docs/management.md`
   写明规范布局与宿主头分层；`c6c/c6c.yaml` + `c6c.lock` + `pm-tests.sh` 的
   stage-install 用例把 `c6lib.h` 也放进 `c6/host/include`，与 CMake 一致；
   给出旧安装的清理提示（不自动删用户 `~/.local` 里的旧文件）。

## 验收判据

- 全新 `cmake -S . -B <tmp>/build`（默认 `C6_ENABLE_TCC=OFF`）→ `cmake --install`
  到 `DESTDIR=<tmp>/stage`：stage 内每个普通文件/软链的路径，除 `bin/` 外都以
  `<prefix>/c6/` 开头；逐项存在 `c6/lib/libc6c.a|.so`、`c6/host/include/c6lib.h`、
  `c6/include/stddef.h`、`c6/lib/rt.c6`、`c6/lib/pkgconfig/{c6,c6c,c6lib}.pc`、
  `c6/lib/cmake/{c6,c6c}`、`c6/share/doc/c6c/...`；`<prefix>/lib` / `include` /
  `share` 下无本包文件。
- `bin/` 的实际内容与权威清单 `C6_INSTALLED_BINS` **精确相等**（默认构建 =
  `c6 c6c stdub` 三个名字、两件物理二进制；`c6`/`c6c` 同体，`stdub` 为独立 UB
  检查器；tcc flavour 另有 `tcc` 软链），`check-install` 与 `cpack` 的 pre-build
  钩子都按它断言——见上文「`bin/` 装的是哪几条」：删一条 install() 而不同批改清单
  会当场红。
- `pkgconf` 以 `PKG_CONFIG_PATH=<stage>/<prefix>/c6/lib/pkgconfig` 查询 c6/c6lib/c6c
  成功，`--variable=prefix` 指到 DESTDIR 暂存根，`Cflags` 不含 c6 自带头文件目录；
  宿主 C 程序 `-Wall -Werror` 编得过并运行成功。
- `find_package(c6[c])` 以 `CMAKE_PREFIX_PATH=<stage>/<prefix>/c6` 找到包，消费方
  链接并运行成功；装出去的 `bin/c6` / `bin/c6c` 自找头文件与 `rt.c6` 编译运行成功。
- `C6_ENABLE_TCC=ON` 的 staged install 同样满足「除 bin 外都在 c6/ 下」，
  `cmake --build <tmp>/build --target check-install` 通过；`c6c/tests/pkgcheck.sh`
  全绿；CI 中的落点断言与新布局一致。
- 文档不再把 `<libdir>/c6/`、`lib/`、`share/doc/` 写成安装落点。
- 不提交构建产物；构建目录与 stage 放 `/tmp`；一次只集成一个 worker 并核验提交。

## 风险与边界

- CPack 复用 install() 清单，DEB/RPM/TGZ 内容随之改变（正是本需求）；源码里
  旧路径读取 fallback 保留，已安装用户升级后仍可读旧数据，但需手工删旧文件。
- `c6/host/include` 是新增的宿主头层：不能与 `c6/include`（c6 语言头）混用，
  否则 `pkgconf --cflags` 会污染宿主 C 编译。`c6c.yaml` 同步改动会牵动 lock 文件。
- `C6_INSTALL_TCCDIR` 是 cache 变量，旧 build 目录会保留旧值；验收一律用全新
  configure。tcc 二进制里的 `CONFIG_TCCDIR` 是配置期绝对路径，需随默认值一起改。
- 默认形态 `C6_ENABLE_TCC=OFF` 才是用户报的场景；`check-install` 以前跳过它，
  本次要覆盖，避免再出现「测试绿的但用户装出来还是旧布局」。

## 接手记录（本会话）

上一轮会话（worktree `session-8a2bba07…`，基于 main `6bd0ca2`）已把 21 个文件的
改动完成到「实现完成、两条 flavour 各自验证了一部分」的阶段后中断，改动未提交。
本会话接手该工作，按以下边界继续：

- 来源只读：`/media/winger/_dde_data/superc/.git/dsh-worktrees/session-8a2bba07-a49b-468c-97e4-bcac353f`
  的未提交改动（同一份快照在 `/tmp/prev-8a2b/full.diff`）。
- 已确认的既有证据（上一会话日志）：tcc flavour 的 `check-install` 通过
  （99 个文件/软链全在 `bin/` 与 `c6/` 下，pkgconf / find_package / c6c 编译运行
  判据全绿）；默认 flavour 只完成了 configure + build，**尚未跑
  `check-install`**，这是本会话必须补齐的核心验收。
- `pm-tests` 上一会话 84 通过 / 3 失败，失败仅为既有问题（增量构建 / package 出
  TGZ / install 安装），本轮不追。
- 本会话由 monitor 集成：worker 只写工作树、不碰 git 历史；集成后由 monitor
  用全新 `/tmp` 构建目录独立复跑两种 flavour 的 `check-install` 与 `pkgcheck`，
  通过后才提交。

## 本轮修复记录（2026-11-30）

接手后独立复核（monitor 自己跑 + 一个只读审计 worker）确认：**install() 的落点
本身已全部收敛**，三种包格式的清单里也没有旧路径。发现的问题都集中在「验收判据
与文档自述」，已修：

1. CI 的「除 `usr/bin/` 外必须在 `usr/c6/` 下」断言原先对 DEB/RPM/TGZ 三种清单
   格式都不成立（dpkg 的 `./` 前缀、rpm 的绝对路径、tar 的 CPack 顶层目录；
   原来的 `NR>2` 还会漏掉真实条目），三个打包作业必红。现在两处 package 作业
   共用同一段 `norm()` 归一化 + 白名单判据，并用本地三种包与注入负例（
   `./usr/lib/evil`、`<pkg>/lib/evil`）验证能检出。
2. `check-install` 以前在 `C6_ENABLE_TCC=OFF` 直接早退；现在两种 flavour 都跑，
   并跟随三个安装开关：`C6_INSTALL_C6C`（`bin/c6c`、`rt.c6`、c6 语言头）、
   `C6_INSTALL_PKGCONF`（`.pc` 要求）、`C6_INSTALL_C6LIB`
   （`libc6c.a` / `c6lib.h` / `c6lib.pc`；=OFF 时改为反向断言「确实没装」）。
   `c6Config.cmake` / `c6cConfig.cmake` 的宿主头目录也只在真会装宿主头的配置里
   `set_and_check`，否则 `find_package(c6 COMPONENTS compiler)` 会在合法配置下失败。
3. 全新构建目录直接 `--target check-install` 曾因缺 `libc6c.a` 失败（`check-install`
   只依赖 `c6` target）；`cmake/C6CheckInstall.cmake` 现在补 `c6c-lib` 依赖。
4. 文档口径：`c6c install` 只是 CMake 安装的子集（纯文件拷贝，生成不出 `.pc` /
   CMake Config/Targets，也没有 `bin/c6`、嵌入库与文档）；根 README / `c6c/README.md` /
   `c6c/docs/management.md` 的表格已标出每行的提供方；`pkgcheck` 自述从 11 条
   改为 12 条；旧设计记录 `docs/modules-runtime-fix-design.md` 标注已被本文件取代。

已知限制（本轮不修，均非默认路径）：

- `tcc/config.mak` 里 `TCC_INSTALL_LIBDIR/INCLUDEDIR/MANDIR/INFODIR` 仍是
  GNUInstallDirs 值；`make -C tcc install` 会把 libtcc/头/man/info 装到旧路径。
  产品入口是 CMake（`tcc/CMakeLists.txt` 里没有 `install()`，根 README 也写明
  CMake 是唯一构建入口），所以不算交付落点。
- 覆盖型选项能主动破坏规范布局：`C6_INSTALL_TCCDIR/DOCDIR/C6_DOCDIR` 的校验只
  拒绝 `../`（prefix 外），不拒绝 prefix 内但不在 `c6/` 下的值（如
  `-DC6_INSTALL_TCCDIR=lib/tcc`）；`CMAKE_INSTALL_BINDIR` 也没有钉死为 `bin`。
  默认值全是规范落点；`pkgcheck` 的硬 `bin/` 判据会挡住 bindir 变体，但
  `check-install` 的锚点跟随配置。后续若要收紧，可给这三个目录加 `^c6/` 校验、
  并把 bindir 钉死为 `bin`。
- `C6_ENABLE_TCC=OFF` + `C6_INSTALL_C6LIB=OFF` 时 `c6.pc` 仍写 `-lc6c`（该组合
  本来就没有可嵌入库）；本轮只保证 `check-install` 不因此误报。
- 同一 build 目录里切换 `-DC6_ENABLE_TCC` 不会重算 FORCE 写 cache 的
  `C6_INSTALL_C6_DOCDIR`；验收一律用全新 configure。
- `pm-tests.sh` 的 3 条失败（增量构建 / package 出 TGZ / install 安装）根因是既有
  的 `c6c/src/x64.c6:904` 未初始化变量，与本改动无关，本轮不追。

## 最终验收结果（monitor 独立执行，全部全新 `/tmp` 构建目录）

| 配置 | `check-install` | stage 条目 | `bin/` 与 `c6/` 之外 | 旧落点 |
| --- | --- | --- | --- | --- |
| 默认 `C6_ENABLE_TCC=OFF` | 通过 | 78 | 0 | 无 |
| `C6_ENABLE_TCC=ON`（`CMAKE_INSTALL_LIBDIR=lib`，CI 形态） | 通过 | 99 | 0 | 无 |
| `C6_ENABLE_TCC=ON` + `C6_INSTALL_C6C=OFF` | 通过（显式跳过 c6c 专属断言） | 73 | 0 | 无 |
| 默认 + `C6_INSTALL_C6LIB=OFF` | 通过（显式跳过嵌入库断言） | 74 | 0 | 无 |
| `pkgcheck` | 12/12 | — | — | — |

- CPack（c6c-only）DEB/RPM/TGZ 三种包的清单用 CI 同一段归一化判据检查：越界
  0/0/0；`bin/c6`、`c6/lib/rt.c6`、`c6/include/stddef.h`、`c6/lib/libc6c.a|.so`、
  `c6/host/include/c6lib.h`、`c6/lib/pkgconfig/c6.pc`、`c6/lib/cmake/{c6,c6c}`、
  `c6/share/doc/c6c/*` 全部在包内；旧路径 `usr/lib/c6`、`usr/lib/pkgconfig`、
  `usr/include/c6lib.h`、`usr/share/doc/c6c` 均未出现。
- tcc flavour 的 TGZ 同样越界 0，且 `usr/bin/tcc` 兼容软链在包内。
- 注入负例（`./usr/lib/evil`、`<pkg>/lib/evil`）能被同一段 CI 判据检出。
- `pm-tests.sh` 84 通过 / 3 失败（既有 `c6c/src/x64.c6:904` 问题，与本改动无关）。
