# c6c —— 用 c6 写的 c6 编译器

[![CI](https://github.com/c6lang/c6/actions/workflows/ci.yml/badge.svg)](https://github.com/c6lang/c6/actions/workflows/ci.yml)
[![GitHub release](https://img.shields.io/github/v/release/c6lang/c6)](https://github.com/c6lang/c6/releases)
[![License](https://img.shields.io/github/license/c6lang/c6)](https://github.com/c6lang/c6)
[![AUR package](https://repology.org/badge/version-for-repo/aur/c6.svg)](https://repology.org/project/c6/versions)

自举、脱离 tcc、多后端（native x86-64 / C99 / LLVM IR）的 c6 编译器。

本目录是**独立项目边界**：自己的构建入口（CMake target `c6c`，没有自己的 Makefile 了）、
自己的许可证、不 `#include` `tcc/*.h`、不链接 `libtcc`、不复制 `tcc/` 的源码
（`cmake --build build --target lint` 机器可查）。仓库里的 `tcc/` 只承担
两件事：**引导第一步**（用它编出 c6c stage1）和**差分测试的 oracle**。

这两件事里的第一件**已经可以不用 tcc**：c6c 的源码是 C99 兼容的单 TU
（`src/c6c.c6` 把各模块 `#include` 进来），所以 stage0 可以换成宿主 C 编译器：

```sh
cmake -S . -B build && cmake --build build --target c6c
# 只要一个宿主 C 编译器：主 CMake 只构建 c6c，不构建 tcc，stage0 就是宿主 C 编译器
```

`tcc/` 剩下的是"语料 + oracle"这一件事：`build-tcc` / `tests1-check` /
`tests2-check` 仍然编它的源码来量 c6c 的深浅，但**不需要 tcc 的产品构建**
（主 CMake 不构建/安装 tcc，不出 `libtcc`）。需要 tcc 版 c6 时在 `tcc/` 目录
手动 `make`（`cd tcc && make`；产物 `tcc/c6` 不随 CMake 安装/交付）。其中
`build-tcc` 要的 `tcc/libtcc1.a` 是运行时，必须由能用的 tcc 编（宿主 cc 编的
等价物会让成绩从 118/144 掉到 102/144）；`c6c-tcc-corpus` 会在 `tcc/config.h` /
`config.mak` 缺失时自动 `cd tcc && ./configure -q`，在 `tcc/c6` 缺席时用宿主 cc
把 `tcc/tcc.c` 编一个**参考 tcc** 当夹具，再由它编运行时——仅验收，不安装、
不进交付物。CI 的 c6c 作业就是这条路的机器证据（构建完断言 `tcc/c6` 不存在，
再跑 `ctest -L c6c`）。

| 文档 | 内容 |
|---|---|
| [docs/management.md](docs/management.md) | 工程管理规范：清单 / 打包 / 固件 / lock / workspace |
| [docs/plan.md](docs/plan.md) | 目标、验收口径、实测基线、阶段计划、风险 |
| [docs/design.md](docs/design.md) | 架构、流式 IR（24 字节/条）、三后端、类型表位分配、镜像与落盘 |
| [docs/concurrency.md](docs/concurrency.md) | 协程 / 线程 / 原子 / TLS |
| [docs/modules.md](docs/modules.md) | 模块前缀、`import`、std/ 的 153 个模块 |
| [docs/todo.md](docs/todo.md) | 逐轮账本：做过什么、结论是什么、哪些是硬限制 |
| [docs/acceptance.md](docs/acceptance.md) | 四条验收的命令、实测数字、还差什么 |

## 帮助入口与用法速查

两套帮助别混：`c6c -h` / `c6c --help` 列**编译器选项**，`c6c help` 列**工程管理
子命令**（`init` / `build` / `run` / `workspace` …，规范见
[docs/management.md](docs/management.md)；`c6c build --help` 不是帮助，会被当未知
选项）。`c6c --version` 首行是 GNU ld 兼容串 `GNU ld (c6c <版本>) 2.42`
（`scripts/ld-version.sh` 要读它），第二行才是 c6c 版本；`c6c -v` 单独调用只打
首行，带其它参数时还开详细输出。

下面这些开关代码里都收，但上文各节与
[docs/reference/cli.md](../docs/reference/cli.md) 没单列（依据为 `src/main.c6`
的 `parse_args()` / `setup_incdirs()`；互斥关系同上文）：

| 开关 | 作用 |
|---|---|
| `-B 目录` | 只把 `<目录>/include` 加进头文件搜索路径；c6c 没有 `libtcc1.a` / crt 目录的概念（自带运行时按 `argv[0]` 找） |
| `--emit-iface=路径` / `--use-iface` / `--iface-dir=目录` | 只和 `-c` 配套：额外写声明式模块接口 `.c6i` / `import a.b;` 改找 `.c6i` / 接口的附加搜索目录（等价于一个 `-I`） |
| `-emit-header 文件` / `-emit-header=文件` / `--emit-header=文件` | 只和 `-c` 配套：把主模块文件自己的顶层导出写成普通 C 头，声明的名字按 `.o` 里的实际符号来（切片/元组生成 `<module>__slice_N` / `__tuple_N` typedef）。`#include`/`import` 进来的声明不导出；函数的形参/返回值必须是 C 能调的（整数/指针/`_Bool`/整数签名回调；float/double/bf16、按值聚合、`__int128` 会被拒绝），匿名聚合无 typedef、`T!error`、`__thread`、packed/aligned 布局、结构体里的浮点回调成员都会报错而不写头（理由见 [docs/reference/cli.md](../docs/reference/cli.md)） |
| `--emit-ctu` | 第三个文本后端：per-TU C，一个输入出一个 `.c`；模式定了之后 `-c` 不改回去 |
| `--emit-stdlib=目录` / `--stdlib-src=根` / `--jobs=N` | 从 `<根>/std/**/*.c6` 生成预编译标准库：`abi.key`（`c6std-abi 1 <backend> <ver> <hex>`）、`order.txt`（依赖优先、同层字典序）、`iface/std/.../*.c6i`、`libc6std.a`（GNU ar 长名表 + 符号索引，成员名与顺序同 `order.txt`）。`.c6i` 保留泛型函数模板体与泛型结构体体，普通函数体/test/static/全局初始化器剥离 |
| `--use-stdlib=目录`（或 `C6_STDLIB=目录`） | 消费预编译库：先校验 `abi.key`（当前 c6c 可执行文件 + 运行时 + 版本 + 后端哈希，`native`/`c99` 键不同），`import std.*` 只读 `<目录>/iface/...c6i`、不读 `std` 源码；native 直出/`-run`/`-c` 链接/`c6c build` 按未定义符号固定点从 `libc6std.a` 抽成员，链接顺序 `runtime → 用户对象 → std 成员`（`order.txt` 序），未引用的 std 模块不进产物。C99 `--emit-c` 路径只跳过 std 分片、由 iface 提供声明/原型（共享头含嵌套 std 声明），std 对象由调用方用 `--emit-c` 编好一起链；`c6c build --use-stdlib=`/`C6_STDLIB` 会把该开关透传给 build/模块编译并把 `abi.key`/`order.txt`/所需 iface 纳入缓存键 |
| `--print-stdlib-abi-key=<native\|c99>` | 无输入要求，打印当前 c6c 对应后端的 `abi.key` 行并 rc0（供脚本生成/核对 libdir；非法后端 rc2） |
| `--emit-c` | **public 进程内 std AST → 可读 C99 后端**（`std/analysis/emitc.c6` + `src/stdemitc.c6`）：不转交其他程序、不产 `.o`。默认真实 per-file，`-o <已存在目录>/` 按输入 basename 拍平，目录不会自动创建；`--single-c` 合并全部输入与 import 闭包。支持 `-o`/`-I`/`--line-markers`/`--c99-runtime=shared\|inline\|none`/`--no-bounds`/`-test`（单文件）及真 `--dump-ast`/`--check`，详见 [docs/reference/c99-backend.md](../docs/reference/c99-backend.md) |
| `-emit-errbase[=文件]` / `-errbase-file=文件` / `-no-errbase` | 错误码钉号表：按 `-fsyntax-only` 的口径把全部输入各当一个 TU 解析完，写表就停（默认 `./errbase.def`），不出 `.o` / 可执行文件；顶层 `std/` 输入跳过（std 号段内置，不写表）；指定的表必须存在（C128）；`-no-errbase` 不读也不写。语义见 [docs/manual/errors.md](../docs/manual/errors.md) |
| `--ub 文件/目录...` / `-fub` | 不编译、不产 `.o` 的 UB 检查：把参数原样转交随 c6c 构建/安装的完整 `stdub`（27 类：DIV0/INTMIN/OVFL/SHIFT/OOB/NULL/UAF/DFREE/ESCAPE/UNINIT/VLA/OVERLAP/NULLARG/BADFREE/RACE/ALIGN/STRICTALIAS/PTRARITH/PTRCMP/NULLCALL/CALLTYPE/DANGLE/UNINIT-STACK/RODATA/NORETURN/UNSEQ/UNAUDITED），目录递归扫 `*.c6`；支持 `-W` 安全门、`-S` 健全模式、`-q`、`-n N`、`-h` 和 `/// c6ub-ignore`/`/// c6ub-proven`。查找顺序 `C6_STDUB`（设了只用它）→ `./build/stdub` → `./stdub` → `<c6c 同目录>/stdub`；默认构建/安装都带 stdub，退出码 0/1/2 原样返回 |
| `--llvm-no-prefix` | `--emit-llvm` 时符号不加 `c6_` 前缀（对接 tcc 风格的 C 侧 ABI） |
| `-nostdinc` / `-include 文件` | 不搜系统 include（编内核必需：避开 `/usr/include` 里同名的 uapi 头）/ 编译前强制包含头文件，可多次 |
| `-P` / `-x <语言>` / `-` / `-E -C|-CC` | 预处理去行标记 / 输入语言收下即可 / 从 stdin 读（落临时 `.c`）/ 保留注释只在 `-E` 下收下 |
| `--run` / `--test` | `-run` / `-test` 的长别名；`-test-filter` 也支持分开写 `-test-filter <子串>` |
| `--dump-ast` / `--check` | public std AST/parser 诊断口，不要求另带 `--emit-c`：分别打印真实 AST / 只查错不写 C；非法输入 rc1 且带真实 `file:line:col`。它们与 native 前端的 `-fsyntax-only` 是不同路径，不要互相冒充 |
| `-std=c89|c99|c11` | 只决定 `__STDC_VERSION__`，不改语法；c90 / gnu89 / gnu99 / c17 / gnu17 / c18 / gnu18 / iso9899:* 这些别名也认。`-O` 等价 `-O1`（默认 `-O0`） |
| `-r` / `-Wl,-r`、`-T <脚本>` / `-Wl,-T,<脚本>` / `--script=<脚本>` | 部分链接出 ET_REL（`src/ldr.c6`）/ 按链接脚本布局 |
| `--whole-archive` / `--no-whole-archive` / `-u <符号>` | 逐文件控制 `.a` 成员是否全进链接 / 把符号记为外部引用（不认识的 `-Wl,...` 会直接报错，不会被静默吞掉） |
| `--emit-relocs` / `-pie` / `--no-dynamic-linker` | 保留重定位 / 静态 PIE（ET_DYN、无 `.dynamic`）/ 无解释器；内核 decompressor 用这一组 |
| `-fhost-tools` / `-ffreestanding-kernel` | kbuild host 工具形态 / 编内核身份宏（隐含 `-nostdlib`，内核模式还忽略 C89 隐式 int 诊断与一批 gcc `-f*`/`-m*` 开关） |
| `-Wp,-MMD,<文件>` / `-Wa,--version` / `-print-file-name=<名字>` | gcc 风格依赖文件 / GNU as 身份探针（`GNU assembler (GNU Binutils) 2.42`）/ gcc 风格文件查询（`include` 返回自带头目录绝对路径，其余原样打回） |
| `-L 目录` / `-l 名字` | 外部**静态**库：输入是 `.o` 的完整链接里按 `-L` 顺序（最后当前目录）找 `lib名字.a`，把成员全部展开后交给链接器（只支持 `.a`，只找到 `.so` 会明确报错；`-run` / `-c` 等源文件模式仍收下不生效）。见「链接」一节 |
| `-pthread` | 预定义 `_REENTRANT`（`-D`/`-U` 仍可覆盖/取消）；线程与同步面由自带运行时 `lib/rt.c6` 提供，不链 `-lpthread` |
| `-fPIC` / `-W*` / `-z ...` / `--hash-style` / `--build-id` | kbuild 命令行兼容：收下不生效（常用 libc/libm 面由自带运行时提供，缺符号仍在链接期如实报错） |

## 现状：四条验收

一条命令（仓库根 `cmake --build` 只编 c6c）：

```sh
cmake -S . -B build -DBUILD_TESTING=ON && cmake --build build --parallel
cmake --build build --target fast             # c6c 当编译器的快速门禁（≈40 s，含外部语料）
cmake --build build --target check-all-c6c    # c6c 当编译器的全量门禁（≈4 min，含外部语料）
cmake --build build --target check-c6c        # 验收 (1)(2)(3)（同上，走 ctest）
cmake --build build --target check-c6c-perf   # 再加上验收 (4)

# 等价的细粒度入口（CI 用这几个）：
ctest --test-dir build -L c6c -LE perf --output-on-failure   # 验收 (1)(2)(3)
ctest --test-dir build -L perf --output-on-failure           # 验收 (4) 性能/内存
```

`c6c` 和 `libc6c.o` 是两个独立的编译节点，`--parallel` 会同时跑；
`libc6c.so` 直接从同一个 `-fPIC` 对象链接，不再把单 TU 重编第二遍。

细到单条闸门也是 target（以前 `make -C c6c <目标>` 的那些名字，现在都是 CMake
target；`cmake --build build --target help` 能列全）：

```sh
cmake --build build --target fast            # 快速门禁（≈40 s）
cmake --build build --target check-all-c6c   # 验收 (1)(2)(3)
cmake --build build --target bench-c6c       # 验收 (4)
cmake --build build --target tests2-check    # 只跑 tcc 上游 tests2 的闸门
cmake --build build --target selfhost        # 只跑自举 fixpoint
cmake --build build --target objcheck        # 只跑 -c 目标文件的回归
```

| 原来的 `make -C c6c` 目标 | 现在的 CMake target |
|---|---|
| `build` / `libc6c` | `c6c` / `c6c-lib` |
| `test` / `ctest` | `test-c6c` / `ctest-c6c`（`test` 是 CMake 内建 target） |
| `fast` / `check-all` / `check-all-perf` | `fast` / `check-all-c6c` / `check-all-perf` |
| 其余（`lint unit irtest hello runflag testflag objcheck ldcheck dyncheck bcheck dbgcheck asmcheck a64check archcheck embedcheck pkgcheck selfhost selftest stdtest diagtest test-c6c c99test c99suite llvmtest tcc-tests tests1-check tests2-check build-tcc g2c-check scoreboard scan bench bench-c6c`） | 同名 |

`fast` 与 `check-all-c6c` 的口径一致——被测编译器就是 c6c 自己——只是 `fast` 把
`selfhost`/`selftest`/`stdtest`/`test`/`diagtest`/`c99test`/`build-tcc` 这几条
全量编译挪出去；第三方语料（`c99suite`、上游 `tests1`/`tests2`）两条都包含。

| # | 要求 | 现状 |
|---|---|---|
| 1 | 自举 fixpoint 逐字节、tests+std+诊断、三后端同一套用例 | ✅ fixpoint 逐字节相同；前端 52/0 + c6c 回归 92/0、std 381/381、诊断 316/316、C99 51/51、LLVM 51/0 |
| 2 | c6c 编出可用的 tcc，并由它跑通 tests2 与 selfhost | ✅ 那个 tcc 跑 tests2：`g2c-check` 口径 127/142（上游 TESTS 集；3 条 expect 旧 + 12 条 n/a 见 `c6c/tests/g2c-na.txt`），`build-tcc` 自检口径 118/144；**第三代 selfhost**（它再编一遍 tcc.c）出体 |
| 3 | c6c 直接跑 tcc 上游用例 | 通过 **115/144**，其余是 7 条架构性 n/a（每条写死了卡点）、8 条上游只编不跑、14 条上游 expect 过期；**意外失败 0** |
| 4 | native ≤135 ms、自编译 ≤100 ms、RSS ≤32 MB、线性度 ≤2.6x | ✅ **112 ms / 88 ms / 25 MB / 每行成本 0.39x** |

`cmake --build build --target lint` 仍然机器检查目录边界（不 `#include` `tcc/*.h`、不链接
`libtcc`、不复制 `tcc/` 源码）。

## 直接跑 c6 源码：`-run`

```sh
./c6c/build/c6c -run hello.c6          # 编到 $TMPDIR 的临时 ELF，exec 完就删
./c6c/build/c6c -run app.c6 a b        # 参数原样交给 main（argv[0] 是源文件名）
./c6c/build/c6c -run my_test.c6        # 只有 test 块的文件：合成入口，失败数当退出码
```

也能直接当脚本解释器用（内核把脚本路径排在 `-run` 后面）：

```c
#!/path/to/c6c/build/c6c -run
```

`-run` 走的是"落一份临时 ELF 再 `exec`"，不是 tcc 那种 mmap + 重定位的 JIT：
c6c 只产静态 ELF，`exec` 它没有 ld.so / PLT 的额外成本，也正好绕开 c6c
还没有动态链接这件事。退出码照抄程序（被信号杀按 shell 惯例 `128+sig`），
临时文件在子进程结束后删除，落在 `$TMPDIR`（默认 `/tmp`）。只支持 native
后端；`-o`、`-c`、`-E`、`-fsyntax-only`、`--emit-c`、`--emit-llvm` 都跟它互斥。
回归：`cmake --build build --target runflag`。

许可证：仓库根的 `LICENSE` 现在就是本文件的 MIT；与 `tcc/`（LGPL-2.1，见 `tcc/COPYING`）严格分离。

## 跑 `test "…" { }` 块：`-test`

```sh
./c6c/build/c6c -test my_test.c6                 # 跑全部 test 块（用户 main 不执行）
./c6c/build/c6c -test -test-filter=切片 x.c6     # 只跑描述里含"切片"的块
./c6c/build/c6c -test -o x my_test.c6 && ./x     # 只写文件，之后自己跑
./c6c/build/c6c -test x.c6 tests/tu/x.c6         # 多 TU 的块一起登记
```

输出协议和 tcc 的 native 运行器（`tcc/tccrun.c` 的 `tcc_run_tests`）逐字一致，
所以两个编译器可以互相替换：每块一行 `PASS: 描述` / `FAIL: 描述: 错误消息`
（FAIL 行走 stderr），收尾一行 `N test(s), M failure(s)` 在 stdout 最后，
**失败数当退出码**（全过是 0）。一个块都没有、或 `-test-filter` 过滤空了时
静默退出 0。不给 `-o` 时编到 `$TMPDIR` 的临时 ELF 再 `exec`（和 `-run` 同一条
路径），给了 `-o` 就只写文件不跑。只支持 native 后端；`-c`、`-E`、
`-fsyntax-only`、`--emit-c`、`--emit-llvm`、`-nostdlib` 都跟它互斥。
回归：`cmake --build build --target testflag`。

## 出目标文件：`-c`

`-c` 只编不链，输出**可重定位目标文件**（ET_REL `.o`）：段表、符号表、
`.rela.text` / `.rela.data` 都按 System V x86-64 ABI 走，所以系统的链接器
能直接接住它——一条源文件一个 `.o`，跨 TU 的全局变量和函数按名字互认。

```sh
./c6c/build/c6c -c lib.c6  -o lib.o        # 一个 TU 一个 .o
./c6c/build/c6c -c main.c6 -o main.o
cc main.o lib.o -o prog && ./prog          # 交给系统链接器
```

口径细节：

* 外部函数调用落成 `R_X86_64_PLT32` + `UND` 符号（和 gcc 一样，动态链接时
  才进 PLT），段内/本 TU 已定义的调用落成 `R_X86_64_PC32`；
* 数据段里指向别处的地址（`&f`、`p = "x"`、`&&label`）是 `R_X86_64_64`，
  不是拍死的常量——`.o` 里没有绝对地址；
* TU 私有的名字（字符串字面量 `.LC<n>`、`static` 的 `helper$2`、编译器自己的
  TLS 记账格 `__c6_tls_*`）是 `LOCAL`，两个 `.o` 不会撞车；
* `extern int counter;` 在 `-c` 下**只是引用**（C99 6.9.2p2），不分配存储；
* `-c` 不出 `_start`、不带运行时、不查 `main`，一次只编一个源文件。

还没有的：`.bss`（零初始化数据也落在 `.data` 里）、weak / 可见性 / 段 GC。
（`-fPIC` 收下即可——native 后端出来的代码本来就位置无关；`-shared` 见下面
「共享库」那节。）
回归：`cmake --build build --target objcheck`（单/多 TU 真编、真链、真跑 + readelf 结构核对）。

## 链接：`c6c -o prog a.o b.o`

输入里出现 `.o` 就走 c6c **自己的链接器**（`src/ld.c6`），不再借系统的 `cc`：

```sh
./c6c/build/c6c -c lib.c6  -o lib.o
./c6c/build/c6c -c main.c6 -o main.o
./c6c/build/c6c -o prog main.o lib.o && ./prog     # 静态链接，产物 ET_EXEC
```

它做什么：

* 读 ELF64 `ET_REL`（c6c 自己出的为主，`cc -c` 出的简单 C 目标文件也吃），
  按段名归并 `.text` / `.rodata` / `.data` / `.bss` / `.init_array` /
  `.fini_array`，其余（`.comment`、`.note*`、`.eh_frame`、调试段）丢掉；
* 符号解析：本地符号各管各的 `.o`，全局按名字，强定义盖弱定义，两个强定义
  报错；未定义符号默认**硬报错**（退出码 2，名字进 stderr）；
* 重定位：`R_X86_64_64` / `PC32` / `PLT32` / `32` / `32S`，越界报错不截断；
* 合成 `_start`：取 `argc/argv/envp` → 跑 `.init_array` → 调 `main` →
  跑 `.fini_array` → `syscall 60` 退出（退出码 = `main` 的返回值）；
* 产物：两个 `PT_LOAD`（代码 R+E / 数据 R+W）+ 不可执行的 `PT_GNU_STACK`。

口径与限制（都是刻意的，写在这儿免得被当成 bug）：

* 默认**静态**链接：给带 libc 名字的 `.o`（比如自带运行时 `rt.o` 里
  `environ`、`openat` 那些）要么加 `-Wl,--dynamic` 走动态链接，要么用
  `-Wl,--allow-undefined` 把未定义符号按 0 处理（打一条汇总警告，只要运行
  路径不碰它就能跑）。
* 多 TU 的 **TLS** 不合并：c6c 的 TLS 偏移按 TU 分配，跨 `.o` 会重叠。
  恰好一个 `.o` 带 TLS 时，链接器会把它的 `__c6_tls_img/len/delta` 抄给
  其它 `.o`（构造函数在运行时那侧，它得知道有 TLS 块要建）；两个以上就
  如实报错。
* 不做：段 GC、符号版本、调试信息重定位（`-shared` 出共享库在下一节）。

外部**静态库**（`-L` / `-l`）走同一条链接路径：`src/arlib.c6` 先把 GNU `ar`
归档拆成成员 `.o`（普通归档写到 `$TMPDIR` 下的临时文件、链接结束/失败都删掉；
thin 归档直接用成员路径），再交给 `ld_link()`：

```sh
./c6c/build/c6c -c -nostdlib lib_mod.c6 -o lib_mod.o
ar crs libfoo.a lib_mod.o
./c6c/build/c6c lib_main.o -L. -lfoo -o prog     # 也认 -L . -l foo 与显式 libfoo.a
```

口径：

* `.a` 优先：同名时永远先用静态库；只找到 `libfoo.so` 时不再拒绝，而是把它
  当动态库链进去（见下面「把 `.so` 当链接输入」一节）；连 `.so` 都没有时报出
  搜索过的目录（找的是 `libfoo.a` / `libfoo.so` 两个名字），退出 2；
* `-L` 按命令行顺序找，最后查当前目录；`-r` 部分链接仍由 `ldr.c6` 展开归档
  并按需取成员，`-l` 在 `-r` 下也接；
* 成员**全部**进链接（等价 `--whole-archive`）：一个库里两个成员定义同一个
  强符号会报「重复定义」——这是最小实现的已知口径，等 ld.c6 有按需取成员的
  能力再改；
* 源文件直接出 ELF 的模式（`-c` / `-run` / 默认）里 `-l` 仍「收下不生效」
  （`-lm` 兼容；libc/libm 常用面由自带运行时提供）。

回归：`cmake --build build --target libcheck`（20 项：真链真跑 / `-L`/`-l`
分开写 / `-L` 顺序 / 只有 `.so` 时改走动态库 / 缺库 / thin 归档 / 显式 `.a` /
重复定义口径 / 临时文件清理 / `-pthread` 的宏与 `-D`、`-U` 先后语义）。

回归：`cmake --build build --target ldcheck`（纯自足两个 `.o` / 真实规模的 `rt.o` 564 条
重定位 / 构造函数顺序 / 跨 `.o` TLS / 缺符号报错 / `readelf` 结构核对）。

## 动态链接：`c6c -Wl,--dynamic -o prog a.o rt.o`

加 `-Wl,--dynamic`，链接器就出一个**动态可执行文件**，把 libc 交给 ld.so：

```sh
./c6c/build/c6c -c app.c6 -o app.o
./c6c/build/c6c -Wl,--dynamic -o app app.o rt.o
./app                 # app.c6 里调 printf/getpid/getcwd…… 都真的走 libc
```

产物里有：

* `PT_INTERP` → `/lib64/ld-linux-x86-64.so.2`；
* `.dynstr` / `.dynsym` / `.hash`（SysV 哈希）——导入符号的名字与表项；
* `.rela.plt` + `.plt` + `.got.plt`——每个导入函数一条 `R_X86_64_JUMP_SLOT`；
* `.dynamic`——`DT_NEEDED libc.so.6`、`DT_STRTAB`/`DT_SYMTAB`、`DT_PLTGOT`、
  `DT_JMPREL`，外加 `DT_FLAGS = BIND_NOW`（非惰性绑定：ld.so 启动时把
  JUMP_SLOT 全解完，PLT 桩子就只剩一条 `jmp [rip+got]`）。

所以 `rt.o` 里那 22 个 libc 函数（`vsprintf`、`openat`、`feof`……）不用再
`--allow-undefined` 了——它们真从 libc.so.6 解析，`getpid()` 返回的 pid 就是
真 pid。

数据符号走 **COPY 重定位**：`extern int optind;`、`extern char **environ;`
这类在非 PIC 代码里是绝对地址，链接器在 `.bss` 里划一块、发一条
`R_X86_64_COPY`（进 `.rela.dyn`，配 `DT_RELA`/`DT_RELASZ`），ld.so 启动时把
libc 里那份定义拷过来——大小是从 libc.so.6 的 `.dynsym` 现查的（`optind` 4
字节、`environ` 8 字节），不是一律当 8 猜。

口径与限制：

* **libc 的启动初始化没做**：本程序的 `_start` 直接调 `main`，不经过
  `__libc_start_main`。所以"libc 启动时才填"的全局量（`environ`、`stdout`
  的缓冲区之类）拷进来仍是 0；纯函数的 libc 调用（`printf`/`getpid`/
  `malloc`/`strlen`……）不受影响。要用环境变量就自己读 `/proc/self/environ`
  或 `argv`（`rt.c6` 里就是这么干的）。
* 不做符号版本（`.gnu.version`）；`.rela.dyn` 里的 `R_X86_64_RELATIVE` 留给
  共享库（本程序是固定基址的 ET_EXEC，用不上）。
* 默认仍是静态链接：动态是**显式**选项（`-Wl,--dynamic`），拼错的链接器
  选项会直接报错，不会被当成告警开关静默忽略。

回归：`cmake --build build --target dyncheck`（14 条：不加 `--allow-undefined` 也能链、链接器
自报导入个数、数据符号点名警告、产物真跑且 libc 返回值对、`readelf` 逐项核对
ET_EXEC / 两个 `PT_LOAD` / `PT_INTERP` / `PT_DYNAMIC` / `DT_NEEDED` /
`BIND_NOW` / JUMP_SLOT 条数、`ldd` 认得 libc、默认静态仍会对未定义符号报错）。

## 共享库：`c6c -shared a.o -o liba.so`

```sh
./c6c/build/c6c -c lib.c6 -o lib.o
./c6c/build/c6c -shared lib.o -o liba.so
./c6c/build/c6c -shared -o libb.so b.o c.o     # 多个 .o 合成一个 .so
```

产物是 `ET_DYN`：

* **基址 0**：`st_value` 和段地址都是段内偏移，加载基址由 ld.so 选
  （所以同一个 `.so` 可以在不同进程里落到不同地址）；
* **没有 `PT_INTERP`、没有入口**（`e_entry = 0`）：它不自己起进程，是被
  `dlopen` 起来或者被别的产物链进去的；`_start` 那套合成代码也不生成；
* `.dynsym` 里除了导入的函数，还**导出**这个库里定义的全局/弱符号
  （函数 `T`、数据 `D`），`dlopen` + `dlsym` 就是查这张表；
* 代码本来位置无关（默认全局地址走 `lea rip+rel32` + 重定位），所以数据里剩下的
  绝对地址（字符串指针、初始化器、`.init_array` 里的函数指针）全进 `.rela.dyn`
  当 `R_X86_64_RELATIVE`，ld.so 加载时统一加基址；按 `-fPIC` 编时全局取址改走
  GOT（见下），槽里的值由 `.rela.dyn` 的 `R_X86_64_GLOB_DAT`/`RELATIVE` 填；
* `DT_SONAME` 就是输出文件名（别的产物按这个名字记 `DT_NEEDED`），
  `DT_INIT_ARRAY`/`DT_FINI_ARRAY` 让 `__attribute__((constructor))` 在
  `dlopen` 那一刻就跑；
* 末尾补一张**节头表**（`.text` / `.dynsym` / `.dynstr` / `.hash` /
  `.rela.dyn` / `.dynamic` / `.shstrtab`……）：ld.so 不看它，但 GNU ld 把
  `.so` 当**输入**时只认节头（没有就 `file in wrong format`），
  `readelf --dyn-syms` / `nm -D` 也一样。

口径与限制：

* 输入**必须**是 `.o`（先 `-c` 再 `-shared`）：`-shared lib.c6` 会直接报错，
  不猜；
* 外部**数据**符号（`extern int optind;`）要按 **`-fPIC`** 编：取地址改发
  `R_X86_64_GOTPCREL`（`mov r64,[rip+disp32]`），链接器把 GOT 槽落成
  `.rela.dyn` 里的 `R_X86_64_GLOB_DAT`，ld.so 加载时按名字解析；不加 `-fPIC`
  时如实拒绝（「需要按 -fPIC 编译（走 GOT 间接寻址）」），不悄悄写 0；
* `-fPIC` 下**可抢占**的取址都走 GOT：未定义外部符号 + 已定义的非 `static`
  全局/函数；文件作用域 `static`、汇编符号、`.L*` 字面量仍是 `lea`。所以
  可执行文件对库数据的 COPY 能被库自己看到（与 GCC `-fPIC` 的 interposition
  语义一致）；函数**调用**仍走 PLT；
* `-Wl,-soname=NAME` / `-Wl,-soname,NAME` 覆盖默认 SONAME（默认是输出文件名），
  别的产物按这个名字记 `DT_NEEDED`；非 `-shared` 时静默忽略；
* 导出符号的 `st_size` 是**真值**（`counter` 4、`greeting` 8）：消费端 COPY
  靠它划长度；
* 不做符号版本（`.gnu.version`）、`--gc-sections`、`-rpath`/`$ORIGIN`；GOT 表
  上限 2048 个符号，超了干净报错。

## 把 `.so` 当链接输入：`c6c app.o -L. -lfoo -o app`

`-l` 只找到 `libfoo.so`（没有 `libfoo.a`）时不再拒绝，而是把它当动态库链进去；
也可以直接写路径：

```sh
./c6c/build/c6c -c app.c6 -o app.o
./c6c/build/c6c app.o -L. -lfoo -o app           # 目录里只有 libfoo.so
./c6c/build/c6c app.o ./libfoo.so -o app2         # 显式路径
LD_LIBRARY_PATH=. ./app
```

有 `.so` 输入时产物**自动**是动态可执行文件（不用再写 `-Wl,--dynamic`）：

* `.dynamic` 的 `DT_NEEDED` 记库的 **SONAME**（没有 SONAME 就记文件名 base，
  不记路径），`libc.so.6` 那条仍在；
* 库里定义的**函数**走 PLT：`.rela.plt` 一条 `R_X86_64_JUMP_SLOT`；
* 库里定义的**数据**走 COPY：可执行文件的 `.bss` 里留一块同尺寸的区，加载时
  把库里的初值拷进来——长度取库 `.dynsym` 的 `st_size`；库自己读这块数据也
  走 GOT，所以看到的是 COPY 之后的同一份；
* 解析顺序：本链接里的定义 → `.so` 导出表 → libc.so.6；没被任何符号用到的
  库不会进 `DT_NEEDED`。

口径与限制：

* 输入 `.so` 必须带**节头表**（c6c 自己的产物有；`strip` 掉节头的库不收）；
  链接器只读它的 `.dynsym`/`.dynstr`/`.dynamic`，不合并段；
* `.a` 与 `.so` 同名时仍**优先 `.a`**（静态链接是默认口径）；
* `-r` 部分链接遇到 `.so` 如实报错；`.so` 与源文件混给仍报「先分别 -c」；
* 可执行文件自己定义、库里 `extern` 的符号不会反哺给库（GNU ld 的反向覆盖
  语义没做）。

回归：`cmake --build build --target sousecheck`（14 条：只有 `.so` 时 `-L/-l`、
显式 `.so`、`DT_NEEDED` + `JUMP_SLOT` + `COPY` 三条 `readelf` 断言、真跑退出码、
`-Wl,-soname` 别名与依赖方记 SONAME、`.a` 优先、混给/`-r` 两条边界）。

回归：`cmake --build build --target sharedcheck`（28 条：`ET_DYN` / 入口 0 /
无 `PT_INTERP` / 程序头 4 个 / `DT_SONAME` / `-Wl,-soname=alt.so` / `DT_INIT_ARRAY` /
`RELATIVE` / 节头表齐全 / 导出符号 `T`+`D` / `dlopen`+`dlsym` 真调通且数据读写一致 /
字符串指针经 `RELATIVE` 后指向正确 / 构造器在 `dlopen` 时跑 / `cc -L … -l`
直接链也能跑 / 源文件边界如实报错 / `-fPIC` 编出的 `.o` 恰有 `GOTPCREL` /
`-shared` 落成 `GLOB_DAT` / `extern int optind` 的 `dlopen` 读到 1 / 导出
`st_size` 是真值 / 不加 `-fPIC` 时如实拒绝）。

## 汇编文本：`-S`

`-S` 出 **x86-64 汇编文本**（GNU as 的 Intel 语法），不写 ELF：

```sh
./c6c/build/c6c -S -nostdlib prog.c6 -o prog.s
cc -x assembler -nostdlib -static -o prog prog.s && ./prog
```

* 从 IR 直接生成（`src/asmout.c6`），和 native 后端**同一套约定**：每个 vreg 一个
  栈槽（`[rbp-16*(n+1)]`）、二元运算 a→rax / b→rcx、比较结果物化成 0/1、调用走
  SysV 寄存器、`IR_RET` 里 `leave/ret`。所以两条路出的是同一串语义，只是这边交给
  as 去编码；
* 文件是**自足的**：`.intel_syntax noprefix` 开头，带 `_start`（`argc/argv` →
  `main` → `exit`）、数据段用 `.byte` 原样写出并按偏移插符号标签，末尾还有
  `.note.GNU-stack`；
* 符号名里的 `$`（TU 私有名的后缀）会换成 `.`——gas 的符号名收不了 `$`，所有
  引用都走同一个改名函数，所以是自洽的。

范围（v1）：整数/指针的运算、控制流、调用、递归、结构体、全局数据都能出文本；
**浮点、变参、内联汇编、TLS 还没写**，遇到会点名报错（`c6c: -S 暂不支持 i2f
（函数 …）`）并**拒绝写文件**——不做"静默产出一份错的 .s"。也就是说现在还不能
用 `-S` 编自带运行时（`rt.c6`）的程序，要用 `-nostdlib`。

回归：`cmake --build build --target asmcheck`（12 条：循环/调用/数组/递归/结构体/switch/全局量/
位运算八个程序都是"c6c → .s → 系统 as → 真跑"，退出码与 native 后端逐一对齐；
`.intel_syntax` / `_start` / C 名符号都在；没实现的 op 会拒绝写文件）。

## 调试信息：`-g`

`-g` 配 `-c` 出 .o，里面带一套 DWARF（v4 子集）：**函数名、函数地址范围、
指令地址→源码行**。用系统 `cc` 链成可执行文件就能直接调试：

```sh
./c6c/build/c6c -g -c prog.c6 -o prog.o
cc -g -o prog prog.o                     # 或者 cc -g -o prog prog.o rt.o
gdb prog -ex 'break main' -ex run -ex bt
# → Breakpoint 1, main () at prog.c6:10
addr2line -e prog -f 0x…                 # → main prog.c6:10
```

写进去的段：`.debug_abbrev` / `.debug_info` / `.debug_line` / `.debug_str`，
外加 `.rela.debug_info` / `.rela.debug_line`——.o 里的地址是 **`.text` 段内
偏移**，配 `R_X86_64_64` 重定位让链接器补成最终地址（这也是为什么地址字段在
文件里写 0）。

* 粒度是**语句**：表达式里跨行不影响，按语句停下就够了；
* 只有 DIE 是"编译单元 + 子程序"，**没有变量/类型信息**（gdb 里能按函数和行
  停、能 backtrace、能看源码，`info locals` 是空的）；
* 只对 `-c` 的产物生效：`-o`（c6c 自己链的可执行文件）没有段表，也就没带
  调试信息——要调试就走 `-c` + 系统 cc；
* 不加 `-g` 时目标文件里一个 `.debug_*` 段都没有（默认行为不变）。

回归：`cmake --build build --target dbgcheck`（9 条：六个段齐全、地址字段带重定位、行号表覆盖
源码每一行、DIE 里有 add/main、系统 cc 链得上跑得出、`addr2line` 与 `gdb` 都
认得出 `dbg.c6:10`、不加 `-g` 时没有调试段）。

## 边界检查：`-b`

加 `-b`，数组下标在取址之前先过一道检查：

```sh
./c6c/build/c6c -b -o prog prog.c6 && ./prog
# 越界时 stderr：c6c: 下标越界：index 5 不在 [0, 3) 之内，退出码 2
```

* 用**无符号**比较（`idx < n`）：负下标会变成巨大值，一次就抓住；
* 拦住之后直接退出（`write(2)` + `exit(2)`），不做恢复——越界写过的内存
  状态已经不可信，接着跑只会把损坏摊得更开；
* 检查跟着**数组类型**走：局部数组、多维数组的每一维、结构体里的数组字段
  都查（`m[2][0]`、`s.a[4]` 都会被拦）；
* 只查**编译期知道长度**的数组：指针下标（`int *p` 没有边界可言）和 VLA
  （长度在运行期才知道、类型里没有）不插检查，也就不会误报；
* 默认关闭：不加 `-b` 生成的目标文件里一条检查都没有（不改变默认行为，
  也不额外依赖运行时的 `c6c_bound_fail`）。

回归：`cmake --build build --target bcheck`（9 条：越界写/越界读各拦一次、消息点名下标与边界、
界内访问加不加 `-b` 输出一致、不加 `-b` 不检查、二维行越界、结构体数组字段
越界、指针下标与 VLA 不误报、`-run -b` 同效）。

## 库形态：把 c6c 嵌进别人的程序

`src/embed.c6` 把编译器包成一套 API（源码树里的 `include/c6lib.h`，安装后落在
`c6/host/include/`），同一份源码用
`-DC6C_NO_MAIN` 关掉 `main()` 就能编成库：

```sh
cmake --build build --target c6c-lib      # → c6c/build/libc6c.a + libc6c.so
```

```c
#include <c6lib.h>

C6State *s = c6_new();
c6_compile_string(s, "int printf(const char*,...);"
                     "int main(void){ printf(\"hi\\n\"); return 42; }");
if (c6_run(s, 0, NULL) != 42)          /* 编进内存，就地跑 */
    fprintf(stderr, "%s\n", c6_error(s));
void *m = c6_get_symbol(s, "main");    /* 取符号地址（必要时先 relocate） */
c6_output_file(s, "prog");             /* 或者落盘成可执行文件 */
c6_delete(s);
```

API 一览：`c6_new` / `c6_delete` / `c6_error` / `c6_add_include_path` /
`c6_set_runtime_path` / `c6_define_symbol` / `c6_compile_file` /
`c6_compile_string` / `c6_relocate` / `c6_get_symbol` / `c6_run` /
`c6_output_file`。库形态没有 `argv[0]` 可推，所以 `lib/rt.c6` 和自带
`include/` 的绝对路径在编译期就塞进去（`C6_DEFAULT_RT` / `C6_DEFAULT_INC`）。

**没有 `libtcc.h` / `tcc_*` 兼容层**：c6c 的宿主 API 只有 `c6lib.h` 里的
`c6_*` 一套；tcc 的嵌入头与库只在手动构建的 `tcc/` 树里（`cd tcc && make`），
不随 CMake 交付。原本写 `tcc_new` 那套的程序要改成 `c6_*`，不能靠换头/换库名顶替。

口径与限制：**一个进程只能编一次**（前端/后端/符号表都是文件级全局量，重置
那套还没做，换 state 也不行，见 `c6c/docs/todo.md`）；`c6_compile_file` 只收
`.c6`/`.c` 源文件，不收 `.o`/`.a`。

回归：`cmake --build build --target embedcheck`（5 条：动态库 / 静态库 /
落盘后独立跑 / 编译失败被报告 / 二次编译被拒绝）。

## 安装与包契约：没有 tcc 也能装出全套

主 CMake 的安装清单按 c6c 自己的搜索规则来定落点。
**除 `bin/` 外一切都在 `<prefix>/c6/` 下**。默认 CMake 安装的 bin 是
`c6` / `c6c` / `stdub` 三个名字、两件物理二进制：`c6` 与 `c6c` 同体，`stdub` 是
独立 UB 检查器。`c6c install` 与 CMake 安装用同一条落点规则，但它按 `c6c.yaml`
纯文件拷贝，只装 c6c 自己能生成且列入清单的文件（下表 ★ 的行），**不装 `stdub`**：

```
★ bin/c6c                                 编译器（CMake 另装同体的 bin/c6）
  bin/stdub                               独立 UB 检查器（仅 CMake）
★ c6/include/*.h                          c6 语言自带头（stdio.h / stddef.h / sys/stat.h …）
★ c6/host/include/c6lib.h                 宿主 C 程序用的头（没有 libtcc.h）
  c6/lib/libc6c.a   c6/lib/libc6c.so      嵌入库（仅 CMake）
★ c6/lib/rt.c6                            编译器自带的运行时源码
  c6/lib/cmake/c6{,c}/...                 find_package(c6) / find_package(c6c)（仅 CMake）
  c6/lib/pkgconfig/{c6,c6lib,c6c}.pc      pkgconf（仅 CMake）
  c6/share/doc/c6{,c}/...                 文档（仅 CMake）
```

`c6c install` 生成不出 `.pc` 与 CMake Config/Targets，所以 pkgconf /
`find_package`、嵌入库与文档只有 `cmake --install` 会装；`bin/c6` 与 `bin/stdub`
也都只由 CMake 安装提供。

c6c 用 `argv[0]` 推自己的目录去找 `<bin>/../c6/{include,lib/rt.c6}`，所以
整棵树搬走、换前缀都还能自己找到自带头文件。

CMake 交付里只能用 c6c 自己的包：

```cmake
find_package(c6c 0.1 REQUIRED COMPONENTS compiler libc6c)
target_link_libraries(app PRIVATE c6c::libc6c)
```

需要 `find_package(c6 COMPONENTS libtcc)` 或 `<libtcc.h>` 的老消费者不再有对应的
组件：CMake 交付只提供 c6c 的 `c6lib` 组件 / `c6::c6lib`，请求 `libtcc` 会失败；
需要 libtcc 时请到 `tcc/` 目录手动 `make`（产物不随 CMake 安装/交付）。

```sh
cc $(pkgconf --cflags --libs c6lib) host.c -o host   # → -lc6c
```

注意宿主头 `c6lib.h` 单独放在 `c6/host/include/`：pkgconf 的 `-I` 只指向这一层；
c6 自己的 `stdio.h`/`stddef.h` 在 `c6/include/`，两者混放会让宿主程序的系统头
被盖掉，`c6/include/` 里不装任何宿主头。老的 `<bin>/../lib/c6/`、`<prefix>/lib/`、
`<prefix>/include/`、`<prefix>/share/doc/` 只作读取兼容回退，不再是安装落点；
升级后旧文件需手工清理，示例见 [根 README](../README.md) 的「升级提示」。

回归：`cmake --build build --target pkgcheck`（12 条：不含 tcc 也能 configure /
安装树齐全 / 除 `bin/` 外所有文件/软链都在 `c6/` 下 / 没有 `libtcc.h` / `c6/include/` 不放宿主头 / `find_package(c6 COMPONENTS libtcc)`
按预期失败 / `find_package(c6c)` 消费者真编真跑 / `pkgconf` 旗子
`-Wall -Werror` 过得去 / 搬到别的前缀的 `c6` 与 `c6c` 自找头文件与运行时）。

## 回归：让 `tests/regression.sh` 换编译器跑

根目录 `tests/regression.sh` 里的用例仍可手动换编译器跑，被测编译器是
**`$C6_CC`**（默认 `tcc/c6`，也就是 tcc 那一侧，需先手动 `cd tcc && make`）。
把它指到 c6c 就整批换编译器：

```sh
C6_CC=c6c/build/c6c tests/regression.sh std-demo     # 单个用例
cmake --build build --target regression-c6c         # 已全绿的那批（列表见下）
./c6c/tests/regression-c6c.sh --all                 # 量基线：全部 std-* 用例
```

* `c6c/tests/regression-c6c.list` 是**单一数据源**：c6c 已经跑绿的用例名一行一个；
* 主 CMake 只把这张表注册成 CTest 用例（label `regression-c6c`，同时也带 `c6c`），
  另有 `bench-http`：`ctest --test-dir build -L regression-c6c -j 4`；
  tcc 侧的 `daily` / `regression` / `std-*` / `fstest-*` 用例不再由 CMake 注册，
  手动构建 `tcc/c6` 后用 `C6_CC=tcc/c6 tests/regression.sh <用例>` 或
  `make -C tcc/tests/tests2 tests2.all` 跑；
* selfhost / c99selfhost 那几个用例拿 tcc 的**源码**自举，只能由手动构建的 tcc 跑，
  脚本里仍直接用 tcc 那一侧的 `tcc/c6`——它们不在 c6c 的 CTest 回归集里。

当前基线（第 306 轮实测）：**92 / 92 全绿**，`regression-c6c.list` 92 条；CTest 只注册
c6c 用例（label `c6c` / `perf`，含 `regression-c6c`）与 `bench-http`。之前挂到最后的 `std-https`（co 那两路）在第 306 轮修好：根因是
`__c6_co_run` 的主循环对 `blocked_on` 的处理——`await 某个 async 调用` 会在父任务里
建一个子任务，主循环要么无条件跳过被挡住的父任务（子任务结束之后没人叫醒它），
要么无条件恢复它（父任务空转，实测同一个协程被恢复到 guard 上限）。正确条件是
"只在等的那个任务还没结束时才跳过"，历史过程记在 `c6c/docs/todo.md` 第
301~306 轮。当前基线与剩余缺口以 [docs/acceptance.md](docs/acceptance.md) 和
根 `CHANGELOG.md` 为准；`todo.md` 是施工账本，不应当作现行缺口清单。

格式化那一片（`%f` 的舍入、`%g` 的尾零、`%.0d`、`%#x`、`-0.0`、1e19 以上的
整数部分、二进制转义 `"\xde"`）已经在第 212 轮对齐 glibc，并各钉了一个
check（`printfcheck` / `esccheck`）——这两条线不再是用例挂掉的原因。

顺带一个容易掉进去的坑：`rt.c6` 的 syscall 薄壳现在会**设 `errno`**（返回值
仍是 `-errno`）。在这之前 `errno == EINPROGRESS` / `EAGAIN` / `EINTR` 这类分支
永远走失败那条路——`std/net/tcp.c6` 的非阻塞 connect 就是这么被卡死的。

## 第二套 native 后端：aarch64

`--target=aarch64 -S` 让 c6c 自己生成 **aarch64 汇编**（`src/aout.c6`）——指令
选择、调用约定、栈帧都是 c6c 这一侧的事，汇编器只负责编码：

```sh
./c6c/build/c6c -S --target=aarch64 -nostdlib prog.c6 -o prog.s
clang --target=aarch64-linux-gnu -c prog.s -o prog.o
ld.lld -m aarch64elf -e _start -o prog.elf prog.o
qemu-aarch64 ./prog.elf; echo $?        # 与 x86-64 后端的退出码一致
```

和 x86-64 后端**同一套语义**（同一份 IR、同一套槽位模型）：

| 事项 | x86-64 | aarch64 |
| --- | --- | --- |
| 函数序言 | `push rbp; mov rbp,rsp; sub rsp,frame` | `stp x29,x30,[sp,#-16]!; mov x29,sp; sub sp,sp,frame` |
| vreg 槽位 | `[rbp-16*(n+1)]` | `x29 - 16*(n+1)`（偏移大时先算进 x17） |
| 二元运算 | a→rax、b→rcx | a→x0、b→x1 |
| 比较 | `cmp` + `setcc`（0/1） | `cmp` + `cset`（0/1） |
| 分支 | `test` + `jne` | `cbnz` |
| 调用 | rdi/rsi/…/r9 | x0..x7 |
| 返回 | `leave; ret` | `mov sp,x29; ldp x29,x30,[sp],#16; ret` |
| 退出 | `mov eax,60; syscall` | `mov x8,#93; svc #0` |

范围（v1）：整数/指针运算、控制流、调用（≤8 实参）、递归、结构体、全局数据、
`_start`。浮点、变参、VLA、内联汇编、TLS、>8 实参一律明确报错（
`c6c: aarch64 后端暂不支持 …`）并拒绝写文件。

回归：`cmake --build build --target a64check`（11 条：八个程序都是「c6c 出 aarch64 汇编 → clang
汇编 → ld.lld 链接 → qemu 真跑」，退出码与 x86-64 后端逐一相同；汇编里是
aarch64 指令、`_start` 走 `svc #0`；未实现的 op 拒绝写文件）。

## x86-64 之外：IR 与目标无关，经 LLVM 落到 aarch64

c6c 自己的 native 后端只出 x86-64 机器码；但 IR（`src/ir.c6`，24 字节定长记录）
是**与目标无关**的，`--emit-llvm` 出来的 `.ll` 交给任何 LLVM 目标后端都能落到
别的架构。这条链在这里被真跑验过（`cmake --build build --target archcheck`）：

```sh
./c6c/build/c6c --emit-llvm -nostdlib calc.c6 -o calc.ll
grep -v '^module asm' calc.ll > calc.pure.ll     # 运行时跳板是 x86-64 内联汇编
llc -march=aarch64 -filetype=obj -o calc.o calc.pure.ll
clang --target=aarch64-linux-gnu -c start.s -o start.o   # 自己写的 _start（svc #0）
ld.lld -m aarch64elf -e _start -o calc.elf start.o mem.o calc.o
qemu-aarch64 ./calc.elf; echo $?        # → 91，和 x86-64 后端一致
```

口径（别读错）：这不是"c6c 有 aarch64 native 后端"。目前的三个后端是
**native x86-64 / C99 / LLVM IR**；跨到 aarch64 走的是第三条路 + LLVM。运行时
（`lib/rt.c6`）里的 syscall 跳板是 x86-64 内联汇编，所以跨目标只覆盖"自己算、
不碰运行时"的程序；`llc` 会把零初始化变成 `memset` 调用，宿主侧得自己补。

回归：`cmake --build build --target archcheck`（4 条：x86-64 对照 91、IR→aarch64 汇编里是 aarch64
指令且没有 x86 寄存器、产物是 ARM aarch64 ELF、qemu 上跑出 91；缺
llc/clang/ld.lld/qemu-aarch64 时自动跳过）。
