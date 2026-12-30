# 命令行与构建目标

> **状态**：现行参考 · **索引**：[文档索引](../README.md) · **测试细节**：[manual/testing.md](../manual/testing.md) · **C99 后端**：[c99-backend.md](c99-backend.md)
>
> 一句话：默认编译器 `c6c` 的选项速查（旧 tcc 版 `tcc/c6` 需在 `tcc/` 目录手动 `make`，
> 产物不随 CMake 安装/交付） + c6c 验收与回归入口。**语言开关不是选项**，
> 是源文件后缀 `.c6`；`-std=c6` 已删除，传了会直接报错。

## 工程管理子命令（速查）

完整规范（清单字段、锁文件、workspace、固件、安装落点）在
[c6c/docs/management.md](../../c6c/docs/management.md)（仓库内链接；安装包只带
`docs/` 与根 `README.md` / `CHANGELOG.md`），本页只列名字：

`c6c scan` / `init` / `build` / `test` / `run` / `package` / `install` /
`publish` / `check` / `clean` / `env` / `list` / `lock` / `doctor` /
`workspace` / `flash` / `monitor` / `debug` / `help`。

第一个参数是这些名字时进入工程管理，其余情况仍是普通编译器。
回归入口：`cmake --build build --target pmtest`；当前 88 项（含 `build --locked`
正/反门禁，缺 `dpkg-deb` 时跳过 DEB 项）。

## 版本与发布号

两个版本文件各管一件事，不要混用：

| 来源 | 是什么 | 谁在用 |
|---|---|---|
| `VERSION`（仓库根） | **c6 自己的发布版本**，唯一来源（当前 `0.9.1`） | `c6 -v` 第一行、`pkgconf --modversion c6`、`find_package(c6 X.Y)`、DEB/RPM/TGZ 包名（`c6c-<version>-<release>-<arch>`）、`project(c6 VERSION)` |
| `tcc/VERSION` | 内嵌上游 TinyCC 的**兼容版本**（`0.9.28rc`），跟着上游走 | 手动 tcc 构建的 `TCC_VERSION` 宏、`-dumpversion`、`./tcc/c6 -v` 第二行、tcc 运行库命名与上游文档 |

- 改 c6 的发布号只改根 `VERSION` 一行。带预发布后缀时（如 `0.2.0-rc1`），deb 的
  `Version` 是 `0.2.0~rc1`、rpm 的 `Release` 是 `0.<release>.rc1`，排序才是对的。
- 发布：改根 `VERSION`、在 `CHANGELOG.md` 里补该版本一段，再提交一条**主题为
  `c6 <版本>`** 的提交——它的正文就是 GitHub Release 的说明（CI 只做取用与排版；
  package job 会挡住缺这条提交、或正文为空的版本）；最后 push 一个 `v*` tag
  （如 `v0.1.0`），release job 会跑完整回归、打 DEB/RPM/TGZ 三个包并附到 Release。
  tag 名应与根 `VERSION` 一致。

## 编译器选项

### c6 / tcc 选项

下表多数选项属于手动构建的 `tcc/c6`：先在 `tcc/` 目录手动构建（`cd tcc && make`；
产物 `tcc/c6` 不随 CMake 安装/交付）。默认交付的 c6c 也实现了
`-test` / `-test-filter`、`-emit-header`、`-emit-errbase` / `-errbase-file` /
`-no-errbase`、`--ub` / `-fub` 与部分诊断开关，其余以 `./c6c/build/c6c -h` 为准。

c6c 的 `-emit-header` 是按**实际 .o 里的符号名**写声明的（模块前缀、方法真名都以
`nm` 看到的名字为准），并且只导出主模块文件自己的顶层声明：`#include` 进来的头、
`import` 进来的模块都不算。切片/元组生成 `<module>__slice_N` /
`<module>__tuple_N` 的 typedef；`enum` 在 c6c 里就是 `int`，枚举常量不进对象文件。
**导出的函数签名必须是 C 真能调到的**：整数、指针、`_Bool`、枚举（就是 `int`）、
以及整数签名的函数指针可以（实测 C 侧传回调、取回调、按头里的原型调用都能跑）；
float/double/bf16 的形参/返回值不行——native 后端用**整数寄存器**传它们（`double
f(double,double)` 的实参在 `%rdi`/`%rsi`、结果在 `%rax`），不是 SysV 的 xmm0；
按值传/返回聚合和 `__int128` 也不行（参数是临时量指针、返回值是被调方栈地址，
见 `src/parse.c6` 的 `agg_ret_abi`，只有 C99 后端接隐藏 sret 形参）。变参函数
只验证了整数/指针实参（`int sumv(int, ...)` 从 C 侧调用通过）；C 侧往 `...`
里塞 double 仍会错位，头里没法表达这个限制。

以下情况会**报错、不写头**，不会生成"能编过但 ABI 不对"的头：上面这些不可调的
签名（含结构体里指向这类函数的指针成员）、匿名聚合没有 typedef
（`cannot write a C header for an anonymous struct type; give it a typedef first`）、
`T!error` 导出函数、`__thread` 变量（c6c 的 TLS 是自管影像，不是 ELF TLS）、
`#pragma pack` / `__attribute__((aligned))` 改过的布局（普通 C 声明写不出来），
以及另一个模块里定义的类型被按值使用。没有 `module NAME;` 声明时报
`-emit-header requires a 'module NAME;' declaration`。

c6c 的类型系统只把 `const` 记在**对象**上（`int *const p`），基类型/指针指向
类型的 `const` 不保留，头里可能少写 `const`（ABI 不变）。枚举常量、宏、`#define`
不导出；`typedef int Color;` 这类别名会保留，但没有 `RED`/`GREEN`。同一个头只按
一个模块写：tag 名是短名，两个模块的同名 `struct` 不要放进同一个 C TU。

| 选项 | 作用 |
|---|---|
| `-test` | 跑源文件里的 `test "描述" { ... }` 块；没有 `main` 也能跑，有 `main` 时被测试运行器替换 |
| `-test-filter=PATTERN` | 只跑名字匹配的 test 块（配合 `-test`） |
| `-emit-header FILE` | 配合 `-c`（手动构建的 `tcc/c6` 也支持 `-emit-header=FILE` / `--emit-header=FILE`），把 `module` 的导出写成普通 C 头文件（切片/元组生成 `NAME__slice_N` / `NAME__tuple_N` typedef）；c6c 侧的支持范围与限制见本节开头 |
| `-emit-errbase[=FILE]` | 把这次编译能看见的应用模块错误码号段一次钉住；顶层 `std/` 输入跳过（std 号段内置）；不带 `=FILE` 写 `./errbase.def` |
| `-errbase-file=FILE` | 指定别的钉号表（必须存在，否则报 C128） |
| `-no-errbase` | 完全不读钉号表（自动号段照旧） |
| `-Wgeneric-depth` / `-Wno-generic-depth` | 泛型实例嵌套深度告警（默认开） |
| `--ub FILE|DIR...`（别名 `-fub`） | 不编译、不产 `.o` 的 UB 检查：把参数原样转交随 c6c 构建/安装的完整 `stdub`（16 类检查：`UB-DIV0`/`UB-INTMIN`/`UB-OVFL`/`UB-SHIFT`/`UB-OOB`/`UB-NULL`/`UB-UAF`/`UB-DFREE`/`UB-ESCAPE`/`UB-UNINIT`/`UB-VLA`/`UB-OVERLAP`/`UB-NULLARG`/`UB-BADFREE`/`UB-RACE`/`UB-UNAUDITED`），目录递归扫 `*.c6`；`-W` 安全门（「可能」与「没看懂」算失败）、`-S` 健全模式（逐条报 `UB-UNAUDITED`，`/// c6ub-proven` 可压）、`-q` 只留「一定」、`-n N` 限条数、`-h` 帮助，支持 `/// c6ub-ignore [UB-XXX]`。查找顺序 `C6_STDUB`（设了只用它）→ `./build/stdub` → `./stdub` → `<c6c 同目录>/stdub`；默认构建/安装都带 stdub，退出码 0/1/2 原样返回。详见 [ubcheck.md](../ubcheck.md) |

### 后端选择

| 选项 | 作用 |
|---|---|
| `--emit-c` | c6c 的 **public 进程内 std AST → 可读 C99 后端**，实现位于 `std/analysis/emitc.c6` + `c6c/src/stdemitc.c6`；不启动独立发射器、不产 `.o`。默认真实 per-file，支持 `-o`/`-I`/`--line-markers`/`--c99-runtime=shared\|inline\|none`/`--no-bounds` 与单文件 `-test`（[c99-backend.md](c99-backend.md)）。**逐文件（多 TU）模式按 `em_test_wanted` 的 release 口径不发 `test` 块、不合成 `int32_t main`**（否则每片各造一个 `main`，链接必 duplicate symbol）；`test` 进产物只在 `-test --single-c`（显式）或 `--emit-c --single-c` 无 main（静默 runner）两种单 TU 形态。在 `-D<片段>` 聚焦模式下启用 native 兼容诊断预检，按 `tests/errors/*.c6` 普通 `// EXPECT` 的英文文案报错（失败 rc1、不写产物）；无 `-D` 的常规发射保留 C99 后端既有扩展语义（真实数组捕获、module/import 闭包缺源告警与环处理等） |
| `--single-c` | 配 `--emit-c`：把命令行输入及其 import 闭包合并成一个 `.c`；缺省输出 `a.c`，不能配 `-o <目录>/` |
| `--split-c` | 配 `--emit-c` 的**多文件自举形态**：恰好一个输入 + 已有 `-o <目录>/`，按闭包里原始 `.c6` 来源拆成共享声明头 `<basename>_split.h` + 多个独立 `.c` 分片（c6c 自身 `c6c_split.h` + 58 分片；每片非空且含真实定义）。与 `--single-c` 互斥，不支持 `--dump-ast`/`--check`/`-test`；程序含闭包/async/GC/spawn/接口/泛型实例时显式报错不落盘。**`test` 块不是拒绝理由**：分片模式按 release 口径不登记、不扫描、不发射 test（runner 只能落共享头，而共享头被每片 `#include`，一份 `main` 会变成 N 份重定义），因此闭包里带 test 的合法程序照常分片。见 [c99-backend.md](c99-backend.md)「public C99 后端自举」 |
| `--emit-stdlib=目录` / `--stdlib-src=根` / `--jobs=N` | 生成预编译标准库目录：`abi.key`（`c6std-abi 1 <backend> <ver> <hex>`）、`order.txt`（依赖优先、同层字典序）、`iface/std/.../*.c6i`、`libc6std.a`（GNU ar 归档，成员名/顺序同 `order.txt`）。`.c6i` 保留泛型函数模板体/泛型结构体体，剥离普通函数体/test/static/全局初始化器 |
| `--use-stdlib=目录`（或环境 `C6_STDLIB`） | 消费预编译 std 库：校验 `abi.key`（不匹配/缺失 rc2），`import std.*` 只读 `<目录>/iface/...c6i`；native 直出/`-run`/`-c`+链接/`c6c build` 按未定义符号从 `libc6std.a` 按需选成员，链接顺序 runtime → 用户对象 → std 成员（`order.txt` 序）；未引用 std 模块不链接。C99 `--emit-c` 路径跳过 std 分片、共享头只出声明/原型，std 对象由 `--emit-c` 预编后一起链接。`c6c build --use-stdlib=DIR`（或 `C6_STDLIB`）同样生效 |
| `--print-stdlib-abi-key=<native\|c99>` | 不需要输入，打印当前编译器/后端对应的 `abi.key` 行并退出 0；用于脚本生成/核对 libdir（非法值 rc2） |
| `--dump-ast` / `--check` | public std AST/parser 诊断口，不要求另带 `--emit-c`：前者打印真实 AST，后者只查错且不写 C；非法输入 rc1，诊断带真实 `file:line:col`。native 的 `-fsyntax-only` 是另一条前端路径 |
| `-c99` / `-o *.c` / `-o <目录>` / `-o <路径>/` | 手动构建的 `tcc/c6`：选 C 后端；`-o <目录>` 给每个输入 TU 一个 `<目录>/<输入>.c` |
| `--emit-llvm` | 两边都有：输出 LLVM IR（c6c 见 [c6c/README.md](../../c6c/README.md)，手动构建的 `tcc/c6` 见 [llvm-backend.md](llvm-backend.md)） |
| `--target=TRIPLE`（或 `-target=`）/ `-cc <编译器>` / `--print-targets` | 手动构建的 `tcc/c6`：交叉目标，IR 交给 `clang`（[llvm-backend.md](llvm-backend.md)）；c6c 只有 `--target=aarch64 -S`（aarch64 汇编文本） |

public C99 的逐文件输出规则如下：

- `-o <已存在目录>/` 时，每个命令行输入都按**输入 basename 拍平**为 `<dir>/<name>.c`；
  `module a.b;` 与输入所在的相对/绝对子目录均不改变输出层级。目录必须已经存在，
  驱动不自动 `mkdir`；不给 `-o` 时写当前目录 `<basename>.c`。
- 单输入也可给 `-o out.c`；多输入给 `-o out.c` 必须加 `--single-c`。两个输入拍平到
  同一路径会在写盘前以 rc2 报冲突；`--single-c` 中至多一个 `main`，多个以 rc1 拒绝。
- `--split-c` 只接受单输入 + 现有 `-o <目录>/`：不按 basename 拍平，而按闭包里
  原始 `.c6` 源文件分片（路径非字母数字字符换成 `_` 再加 `.c`）；给 `-o` 文件/
  不存在目录、多输入或与 `--single-c` 同用都 rc2 拒绝。共享头承接类型/原型/extern，
  分片只放各源文件自己的定义并首行 include 共享头；顶层 `static`/`inline` 提升为
  外部链接、未定长数组 extern 从初值列表补上界、同名 tentative 变量只留一条定义。
- `--dump-ast` 打印每个 unit 的真实 `ast_dump` 后退出 0，不写 C；`--check` 合法输入
  rc0、非法输入 rc1，成功或失败都不写 C。未知选项、缺参数与非法用法 rc2。
- 旧的独立 C99 发射器、转交选项及其环境变量已经移除；旧合并别名在外层与内层均按
  未知选项 rc2 拒绝。用户入口只有 `c6c --emit-c [--single-c]`。

### 常用选项（默认 c6c；部分仅手动 tcc 构建）

下表标「tcc 手动构建」的选项只在 `cd tcc && make` 产出的 `tcc/c6` 里存在；
其余在默认交付的 `c6c` 与 `tcc/c6` 里都用同一套写法。

| 选项 | 作用 |
|---|---|
| `-B DIR` | 只把 `<DIR>/include` 加进头文件搜索路径；c6c 没有 `libtcc1.a` / crt 目录概念，自带运行时按 `argv[0]` 自己找（依据 `setup_incdirs()`，`src/main.c6:1388-1394`；`-h` 里 `-B` 行也按此口径写） |
| `-run file.c6 [...]` | 编译并立刻运行，不落盘 |
| `-c` / `-o FILE` | 只编译 / 指定输出 |
| `-I DIR` / `-D` / `-U` | include 路径与宏 |
| `-E` | 只预处理 |
| `-g` / `-O0..3` | 调试信息 / 优化 |
| `-b` | 边界检查（不能与 `async` 同用，C67） |
| `-pthread` | c6c 与手动构建的 `tcc/c6` 都接受：c6c 只预定义 `_REENTRANT`（用 `#ifndef` 保护，`-D_REENTRANT=0` 能覆盖、`-U_REENTRANT` 能取消；任何模式都接受），线程/同步面由自带运行时 `lib/rt.c6`（clone + futex）提供，**不会**去链 `-lpthread`；`tcc/c6` 是 `-D_REENTRANT + -lpthread`。依据 `push_defines_at()`、`tests/lib-check.sh` |
| `-std=c99` 等 | 只影响被编译的 C 语言；`-std=c6` 是错误（后缀才是开关） |
| `--emit-iface=路径` / `--use-iface` / `--iface-dir=目录` | `--emit-iface=路径`（仅配 `-c`）：额外写声明式模块接口 `.c6i`（函数原型/类型/extern，无函数体/test 块/static 定义/全局初始化器，带 guard）；`--use-iface`：`import a.b;` 真正优先从已存在的 `a/b.c6i` 解析声明（不再文本展开整份 `.c6`，只带声明、不把实现打进 importer）；`--iface-dir=目录`：`.c6i` 的附加搜索目录（等价一个 `-I`）。`--use-iface` 之前只在 main/iface 记了开关、import 查找未接入，现由 src.c6/src_load 的信号接入；纯源码路径默认由 `.c6` 源按需生成声明接口，无源时可回退磁盘 `.c6i` |
| `--emit-ctu` | 第三个文本后端：per-TU C，一个输入出一个 `.c`，模式定了之后 `-c` 不改回去（依据 `main.c6:805-811`、`ctu.c6`）；`import` 仍按旧行为文本内联实现（外部 rtos 契约的 CTU 例外） |
| `--llvm-no-prefix` | `--emit-llvm` 时符号不加 `c6_` 前缀（对接 tcc 风格的 C 侧 ABI）；依据 `main.c6:925-926` |
| `-nostdinc` / `-nostdinc++` / `-include 文件` | 不搜系统 include（编内核必需：避开 `/usr/include` 里同名的 uapi 头；自带 include 与 `-I` 仍在）/ 强制包含头文件可多次；依据 `main.c6:929-952`、`setup_incdirs():1395-1406` |
| `-P` / `-x <语言>` / `-` / `-E -C\|-CC` / `-dM` | 预处理去行标记 / 输入语言收下即可（只认 C）/ 从 stdin 读（落临时 `.c`）/ `-C\|-CC` 保留注释只在 `-E` 下收下 / `-dM` 只列宏、收下不生效；依据 `main.c6:791-804,1109-1111,1136-1170` |
| `-print-file-name=<名字>` / `-Wa,--version` / `-Wp,-MMD,<文件>` | gcc 风格文件查询（`include` 返回自带头目录绝对路径，其余原样打回）/ GNU as 身份探针（`GNU assembler (GNU Binutils) 2.42`）/ gcc 风格依赖文件；依据 `main.c6:782-788,1079-1082,1518-1547` |
| `-r`（或 `-Wl,-r`）/ `-T <脚本>`（或 `--script[=脚本]`、`-Wl,-T,`）/ `-Map=`（或 `-Wl,-Map,`） | 部分链接出 ET_REL / 按链接脚本布局 / 写链接 map；依据 `main.c6:1023-1041`、`src/ldr.c6` |
| `--whole-archive` / `--no-whole-archive` / `-u <符号>`（`--undefined[=符号]`） | 逐文件控制 `.a` 成员是否全进链接（记录在 `C6C_WHOLE[]`，`main.c6:1172-1176`）/ 把符号记为外部引用（不认识的 `-Wl,...` 会直接报错，不会静默吞掉；`main.c6:836-843,1084-1095`） |
| `--emit-relocs` / `-pie`（或 `--pie`）/ `--no-dynamic-linker` | 保留重定位（内核 decompressor）/ 静态 PIE（ET_DYN、无 `.dynamic`）/ 无解释器；依据 `main.c6:821-832`、`src/ldscript.c6` |
| `-fhost-tools` / `-ffreestanding-kernel` | kbuild host 工具形态（预定义 `__must_be_array`）/ 编内核身份宏（隐含 `-nostdlib`，忽略 C89 隐式 int 诊断与一批 gcc `-f*`/`-m*` 开关）；依据 `main.c6:861-865,1050-1061,1112-1120` |
| `-L 目录` / `-l 名字`（`-L目录`、`-l名字` 也认） | c6c 原生静态库链接：输入是 `.o` 的完整链接里，按 `-L` 命令行顺序（最后查当前目录）找 `lib名字.a`，把归档成员展开成临时 `.o` 交给 `ld_link()`；普通归档（`ar crs`）与 thin 归档（`ar crsT`，成员是外部路径）都支持，显式 `.a` 输入在完整链接里同样展开。成员**全部**进链接（等价 `--whole-archive`），所以同一库两个成员定义同一个强符号会报「重复定义」；只找到 `.so` 时明确报「只支持静态 .a」，找不到时报出搜索过的目录并退出 2。源文件直接出 ELF 的模式（`-c` / `-run` / 默认）里 `-l` 仍「收下不生效」（`-lm` 兼容；libc/libm 常用面由自带运行时提供）。依据 `src/main.c6` 的 `-L`/`-l` 解析、`src/arlib.c6`、`tests/lib-check.sh`（19 项） |
| `-shared` / `-nostdlib` / `-Wl,--dynamic` / `-Wl,--allow-undefined` / `-fPIC` / `-z ...` / `--hash-style` / `--build-id` / `-W*` | 链接动作与兼容开关：`-Wl,...` 只认列明的几个、其余报错，`-z` / `--hash-style` / `--build-id` 等 kbuild 开关收下不生效；依据 `parse_args()` |
| `--run` / `--test` / `-test-filter <子串>` | `-run` / `-test` 的长别名；`-test-filter` 也支持分开写。另有长别名 `--help=-h`；依据 `main.c6` 的参数解析与 `usage()` |
| `--dump-ast` / `--check` | public std AST/parser 诊断口，不要求另带 `--emit-c`；`--check` 只查错不写 C，非法输入 rc1 且带真实位置。native `-fsyntax-only` 仍是另一条前端路径，两者不得混称 |
| `-O` / `-std=c89\|c99\|c11` | `-O` 等价 `-O1`（默认 `-O0`）；`-std` 的 c90/gnu89/gnu99/c17/gnu17/c18/gnu18/iso9899:* 别名也认；依据 `main.c6:876-997` |

典型命令：

```sh
./c6c/build/c6c -run examples/err_demo.c6                 # 直接跑
./c6c/build/c6c -test tests/defer.c6                      # 跑 test 块
./c6c/build/c6c -c -o shape.o geo/shape.c6                # 出可重定位目标文件
./c6c/build/c6c --emit-c -o out.c prog.c6 && cc -std=c99 -o prog out.c  # C99 后端
./c6c/build/c6c -c -emit-header geo/shape.h -o geo/shape.o geo/shape.c6  # 导出 C 头文件
./tcc/c6 -B tcc -c -emit-header geo/shape.h geo/shape.c6  # 同一选项的 tcc 手动构建版本
```

## CMake 构建目标与 CTest 用例

`cmake --build build --target c6-help` 打印常用命令；`--target help` 列出全部
CMake target。主 CMake 只构建 c6c，CTest 只注册 c6c 用例（label `c6c` / `perf`，
含 `regression-c6c`）与 `bench-http`；tcc 侧的 `daily` / `regression` / `std-*` /
`fstest-*` 用例不再注册。默认门禁用
`ctest --test-dir build -L c6c -LE perf --output-on-failure`，单个用
`ctest --test-dir build -R '^<用例名>$' --output-on-failure`，性能门禁用 `-L perf`，
失败重跑用 `--rerun-failed`。日志、超时、互斥都由 CTest 负责；同名 CMake target 仍保留，
但只是转发给 `ctest -R` 的兼容薄壳（`BUILD_TESTING=OFF` 时改为打印提示）。
**只有回归用例能换成 `ctest -R`**：`build-plain`、`test-plain`、`c6-clean` 这类
构建/清理动作没有对应的 CTest 用例，`test` 也是 CMake 内置目标。

分组按「你此刻想干什么」。

### 构建

| 目标 | 作用 |
|---|---|
| `cmake -S . -B build` | 配置 c6c 构建（配置期对源码树零写入，不联网；主 CMake 不配置、不构建 tcc） |
| `cmake --build build` | 只构建 c6c：产物 `c6c/build/c6c` 与独立 UB 检查器 `c6c/build/stdub`；`build` / `c6` target 也是 c6c |
| `build-plain` | tcc 侧旧入口：只打印提示，不再构建；要上游 plain 模式请 `cd tcc && make EXTRA-DEFS=` |
| `cmake --build build --target check-tcc` | 检查 `tcc/` 源码是否完整（旧 CMake 目标只打印提示；手动跑 `tests/regression.sh check-tcc`） |
| `cmake --build build --target c6-clean` | 清理回归产物与 c6c 构建目录（`c6c/build`） |
| `cmake --build build --target clean-all` | 同上；`tcc/` 手动构建产物用 `cd tcc && make clean` / `make distclean` 清理 |

`mode-ext` / `mode-plain` / `c99` / `tcc-clean` / `tcc-distclean` / `wasmrt` / `wasmtest`
是 tcc 侧旧入口：只打印提示，或提示到 `tcc/` 目录手动 `make`（切模式用
`cd tcc && make` / `make EXTRA-DEFS=`）；`check-all` / `test-all` / `check-std-serial` /
`check-aux` 也只打印指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf` 的提示。

c6c 自己的文档由 `C6_INSTALL_DOCS`（默认 `ON`）装到 `C6_INSTALL_C6_DOCDIR`
（默认 `<prefix>/c6/share/doc/c6c`）：`docs/` 的
33 篇文档保留子目录结构放在 `docs/` 下，`README.md` / `CHANGELOG.md` / `copyright`
放在它的上一层，因此 `docs/README.md` 里 `../README.md` 之类的相对链接仍然可用。
文档里指向 `examples/` / `tests/` 源码的链接只在仓库内有效，安装包里不携带源码。

自举编译器 c6c 默认随安装走：CMake 安装 `bin/c6c`、同体的另一个名字 `bin/c6`，
以及独立 UB 检查器 `bin/stdub`，合计三个名字、两件物理二进制。`c6c install` 则按
`c6c/c6c.yaml` 只装 `bin/c6c`，不装 `stdub`。主 CMake 不构建 tcc；需要 tcc 版 c6 时
在 `tcc/` 目录手动 `make`（`cd tcc && make`；产物不随 CMake 安装/交付）。
**除 `bin/` 外都装在 `<prefix>/c6/` 下**，CMake 安装与 `c6c install` 给出同一套落点：

| 路径 | 内容 |
| --- | --- |
| `<prefix>/c6/include/` | c6c 自带的 c6 语言头（`stddef.h` / `stdarg.h` / `stdint.h` …），**不进** `<prefix>/include` |
| `<prefix>/c6/host/include/` | 宿主 C 头（`c6lib.h`） |
| `<prefix>/c6/lib/` | `libc6c.a` / `.so`、`rt.c6`（编译时拼进 TU 的运行时源码） |
| `<prefix>/c6/lib/pkgconfig/` | `c6.pc` / `c6lib.pc` / `c6c.pc` |
| `<prefix>/c6/lib/cmake/c6{,c}/` | `find_package(c6)` / `find_package(c6c)` 三件套 |
| `<prefix>/c6/share/doc/c6c/`、`c6/share/man/`、`c6/share/info/` | 文档 |

宿主头单独放 `c6/host/include/`：pkgconf 的 `-I` 只指向这一层；若与 c6 语言头
混放，`pkgconf --cflags` 会让 c6 的 `stdio.h` 盖掉宿主程序的系统头。c6c 按 `argv[0]`
推自己的目录去找 `../c6/include` 与 `../c6/lib/rt.c6`，所以二进制与它们必须成套
出现——只装二进制的话它连一个 hello 都编不出来，只会报「找不到自带运行时」。旧的
`<prefix>/lib/c6/`、`<prefix>/lib/`、`<prefix>/include/`、`<prefix>/share/doc/`
只作既有安装的读取兼容回退，不再是安装落点；升级后旧文件的手工清理示例见
[根 README](../../README.md) 的「升级提示」。

安装包只有 `c6c` 一种：自举编译器 + 独立 UB 检查器 `stdub` + `libc6c`，bin 为
`c6`/`c6c`/`stdub` 三名字、两件物理二进制，文档在 `c6/share/doc/c6c/`，许可证是
c6c 的 MIT。包名与文档落点由 `C6_PACKAGE_NAME` 决定（默认 `c6c`）。CMake 交付
没有 tcc 的包、库或元数据（没有 `libtcc` / `libtcc.pc` / `bin/tcc` / `c6/lib/tcc`）。

`tcc/` 是独立的手动 make 构建，不参与主 CMake：`cd tcc && make`（缺 `config.mak`
时自动 `./configure -q`；默认 `EXTRA-DEFS=-DC6_EXT`）、`make EXTRA-DEFS=`（上游 plain
模式）、`make distclean`。`-DC6_EXT` 会改 `struct TCCState` 的布局，切模式或换
`CFLAGS` 后要全量重编（`make clean` / `make distclean`），不要混用带与不带
`C6_EXT` 的目标文件。

### 测试与回归

主 CMake 只注册 c6c 用例（label `c6c` / `perf`，含 `regression-c6c`）与 `bench-http`；
tcc 侧的 `daily` / `regression` / `std-*` / `fstest-*` 用例不再注册。

| 目标 / 命令 | 作用 |
|---|---|
| `ctest --test-dir build -L c6c -LE perf` | c6c 默认门禁（验收 (1)(2)(3)） |
| `ctest --test-dir build -L perf` | 性能/内存门禁（验收 (4)） |
| `ctest --test-dir build -L regression-c6c` | c6c 已跑绿的 `std-*` 回归子集（列表 `c6c/tests/regression-c6c.list`） |
| `ctest --test-dir build -R '^bench-http$'` | HTTP 异步基准（被测对象是 c6c） |
| `cmake --build build --target fast` | **c6c 快速门禁**（本机合并树 -j8 实测 85 s，含 c99c6 23 s）：`lint` + `unitcheck`/`hello`/`ctest-c6c` + `runflag`/`testflag`/`outflag`/`pmtest`/`stage1check` + `objcheck`/`ldcheck`/`dyncheck`/`sharedcheck`/`sousecheck`/`printfcheck`/`esccheck`/`tmplcheck`/`bcheck`/`c99cli`/`c99ext`/`c99import`/`importcheck`/`c99c6`/`ubcli`/`ubcli-complete`/`ubpp`/`dbgcheck`/`asmcheck`/`asmnativecheck`/`a64check`/`archcheck`/`wasmcheck`/`embedcheck`/`pkgcheck` + 外部语料 `c99suite`（c-testsuite 150 条）+ 上游 `tests1-check`/`tests2-check`/`ctutest` + LLVM 后端差分门禁（`C6C_LLVM_TARGETS`）。就是 CMake target `fast` 本身，不走 ctest |
| `cmake --build build --target check-all-c6c` | **c6c 全量门禁**（本机合并树 -j8 实测 221 s，含 `c6c99selfhost` 12/0 与 `/tmp/linux-6.12` 下 `kernelvmlinux` 阶段 B 真链真启动 PASS（6 个 c6c .o 替换重链 + qemu 启动到 VFS panic，验证日志 `/tmp/c6c-vmlinux-backup.2297958`）；缺内核树且 `KERNEL_NO_DOWNLOAD=1` 时按脚本边界 SKIP(0)）：`check-all-c6c` 覆盖的全量验收（自举 fixpoint O0/O1/O2/O3 / 三后端 / std 401 / tests 162+96 / 诊断 327（43 文件，逐字命中 10 条） / c99c6 432/0（tests 111 份 + generic `OUTPUT 7` 统一 / 3 EXPECT-C99 / 315 普通 EXPECT 全覆盖 / freestanding 3 例） / c99suite 150/0（超出口径 0，00046 转正） / `c6c99selfhost` public C99 多文件自举 12/0（59 文件 4,138,030 B、manifest `b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656`） / `build-tcc` 编出 tcc 跑上游 tests2 118/8/18 + 第三代 selfhost）再加 `tests1-check`、`tests2-check` 两条上游闸门；`kernelvmlinux` 默认只跑阶段 B（Linux 6.12：6 个 c6c .o 替换重链 vmlinux/bzImage，qemu 启动到预期 VFS panic，实测 PASS），缺内核树/依赖按脚本边界 SKIP(0)；全量 TU 阶段 A 用 `SKIP_ALL_TU=0` 显式诊断（6.12：2870 TU，PASS=2781/FAIL=89，失败全在 i915 前端已知缺口，如实 exit 1，不冒充全绿） |
| `cmake --build build --target check-c6c` | 同一套 c6c 验收的 ctest 入口（`-L c6c -LE perf`；`check-all-perf` / `check-c6c-perf` 再加性能/内存门槛） |
| `cmake --build build --target build-tcc` | c6c 编 `tcc/tcc.c` 并跑上游 tests2 / 第三代 selfhost；运行时 `tcc/libtcc1.a` 由 `c6c-tcc-corpus` 夹具生成（仅验收，不安装） |
| `cmake --build build --target tests1-check` / `tests2-check` / `c6c-tcc-corpus` | 上游 tests1/tests2 语料闸门与语料依赖夹具（`tcc/config.h`/`config.mak` 缺失时自动 `cd tcc && ./configure -q`） |
| `cmake --build build --target selftest` | `tests/` 下全部 c6 自测（test 块 + 编译期诊断） |
| `cmake --build build --target errcheck` | `errbase.def` 本身与 C126–C128 的检查 |
| `test-all` | tcc 侧旧入口：只打印提示，指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf` |
| `check-all` | tcc 侧旧入口：只打印提示，指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf` |
| `check-aux` | tcc 侧旧入口：只打印提示，指向 `check-all-c6c` / `fast` / `ctest -L c6c -LE perf` |
| `test-plain` | tcc 侧旧入口：只打印提示；plain 模式 tcc 用 `cd tcc && make EXTRA-DEFS=` |

### 标准库

| 目标 | 作用 |
|---|---|
| `cmake --build build --target stdtest` | `std/` 全部模块逐个 `-fsyntax-only` 检查（c6c） |
| `cmake --build build --target std-demo` | 编译并运行 `examples/wordcount.c6`（标准库集成示例） |
| `cmake --build build --target std-tour` | 编译并运行 `examples/stdtour.c6`（新模块自带自检） |
| `cmake --build build --target std-kit` | 编译并运行 `examples/stdkit.c6`（第三批模块的拼装示例） |
| `cmake --build build --target std-box` | 编译并运行 `examples/stdbox.c6`（第四批模块的拼装示例） |
| `cmake --build build --target std-web` | 编译并运行 `examples/stdweb.c6`（第五批模块的拼装示例） |
| `cmake --build build --target std-net` | 编译并运行 `examples/stdnet.c6`（第六批模块的拼装示例） |
| `cmake --build build --target std-more` | 编译并运行 `examples/stdmore.c6`（第七批模块的拼装示例） |
| `cmake --build build --target std-next` | 编译并运行 `examples/stdnext.c6`（第八批模块的拼装示例） |
| `cmake --build build --target std-node` | 编译并运行 `examples/stdnode.c6`（第九批模块的拼装示例） |
| `cmake --build build --target std-form` | 编译并运行 `examples/stdform.c6`（第十批模块的拼装示例） |
| `cmake --build build --target std-embed` | 编译并运行 `examples/stdembed.c6`（第十一批：crc/fixed/pool/frame 嵌入式基础） |

### freestanding、裸机与交叉目标

这些用例属于手动构建的 `tcc/c6`：主 CMake 不再注册 `fstest-*` CTest 用例；先在
`tcc/` 目录手动 `make`（`cd tcc && make`；产物 `tcc/c6` 与运行库不随 CMake 安装/交付），
再直接跑 `tests/regression.sh`：

| 命令 | 作用 |
|---|---|
| `tests/regression.sh fstest` | 无 libc 冒烟：不链接 crt/libc，入口是 `_start` |
| `tests/regression.sh fstest-go` | freestanding + 程序自己实现的 pthread 层（`spawn` / `thread`） |
| `tests/regression.sh fstest-noos` | 完全没有操作系统：程序里一个 syscall 都没有 |
| `tests/regression.sh fstest-qemu` | 用 `qemu-x86_64` 用户态模拟器跑（需要 qemu-user） |
| `tests/regression.sh fstest-bare` | 512 字节 BIOS 引导扇区，在 `qemu-system-x86_64` 空机器上跑 |
| `tests/regression.sh fstest-bare-tests` | 把 `tests/*.c6` 的 test 块搬上裸机跑 |
| `tests/regression.sh fstest-bare-go` | 裸机上的 `go`：自己写的抢占式调度器（8259A + 8254） |
| `tests/regression.sh fstest-bare-handle` | 裸机上的 `spawn` 句柄：`h->join()` / `h->value()` |
| `tests/regression.sh fstest-bare-smp` | 裸机 SMP：2 核与 1 核各跑一遍 |
| `scripts/build-wasm-runtime.sh` | 编目标平台运行库 `tcc/libtcc1-<arch>.a`（需要 clang；需先手动构建 tcc；旧 CMake 目标 `wasmrt` 只打印提示） |
| `scripts/wasm-smoke.sh` | `--target=<triple>` 出 `.wasm`，再用 node 跑一遍（需先手动构建 tcc；旧 CMake 目标 `wasmtest` 只打印提示） |

public `c6c --emit-c` 也覆盖 `examples/freestanding_{fstr,go,noos}.c6` 的宿主运行口径：
程序无 `main` 但定义 `_start` 时，发射器把 `_start`（原型/定义/调用）改名
`c6_freestanding_start` 并合成宿主 `int32_t main(void)` 包装，生成 C 由宿主 gcc
严格编译链接运行（`c99c6` 门禁：fstr rc0/stdout 4 行、go `-pthread` 真并发 rc0、
noos rc132 SIGILL 且 stdout 空；rc139 失败直接红）。它依赖宿主 libc，不是无 libc/
裸机验证；真裸机仍走上面的 `tests/regression.sh fstest*`。

### C99 输出后端

默认 c6c 用 `--emit-c`；手动构建的 `tcc/c6` 用 `-c99` / `-o *.c`。两条路径的细节见
[c99-backend.md](c99-backend.md)。

| 目标 | 作用 |
|---|---|
| `c99` | tcc 侧旧入口：只打印提示；c6c 用 `--emit-c`，手动 tcc 用 `-c99` |
| `cmake --build build --target c99test` | public `c6c --emit-c --single-c` 对 native 差分（`c6c/tests/c` 语料，`c6c/tests/c99-diff.sh`） |
| `c99tcc-test` | tcc 侧旧用例，主 CMake 不再注册；手动构建 `tcc/c6` 后同一个 `tcc/c6` 产出的 C 再由 tcc 自身编（整条链不需要 gcc） |

### 自举

| 目标 | 作用 |
|---|---|
| `cmake --build build --target selfhost` | **默认路径**：宿主 cc 引导出 c6c，c6c 编自己两遍，逐字节 fixpoint |
| `c6selfcheck` | tcc 侧旧用例，主 CMake 不再注册；手动构建 `tcc/c6` 后把 `tcc/tcc.c` 拷成 `.c6` 用 c6 规则编译（「变量必须初始化」最严格的回归） |
| `cmake --build build --target c6c99selfhost` | **public C99 后端的 c6c 自身多文件自举**：`--emit-c --split-c`（`c6c_split.h` 350,850 B + 58 `.c` 分片 3,787,180 B，共 59 文件 4,138,030 B）→ 宿主 cc `-std=c99 -O2 -Wall -Wextra` 并行 `-P $(nproc)` 逐片 `-c`（61 警告记账/0 error，check-all-c6c 实测 14.1 s、单跑 14.3 s）→ 链接 stage2（76 ms，2,103,664 B，sha256 `c112c391abe0940e620f4cd47e6c34bda3e7cde8f8533f81ae776be32992395d`）→ stage2 再发射 59/59 逐字节 fixpoint（manifest `b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656`）→ 并行编 stage3 复验运行/再发射（stage3 与 stage2 二进制 sha256 相同）+ stage2 native 样例 15/0；脚本 `c6c/tests/c99-selfhost.sh`，CTest `c6c-c99selfhost`（label `c6c`，`RESOURCE_LOCK c6c-builddir`，TIMEOUT 1800），门禁 12 通过 / 0 失败（单跑 211.0 s ≈3.5 min，check-all-c6c 复验 12/0；check-all-c6c 全量 221 s），只进 `check-all-c6c`，不进 `fast` |
| `c99selfhost` / `c99selfhost-tcc` | tcc 侧旧路线，主 CMake 不再注册；手动构建 `tcc/c6` 后按 [c99-backend.md](c99-backend.md) 的步骤手动跑（生成 C → `gcc` → `stage2` → `stage3` → 比对），与 `c6c99selfhost` 区分 |

c6c 的两条自举路线（`selfhost` 与 `c6c99selfhost`）都会做 bootstrap fixpoint 比对，
再用最终编译器编并运行一个小程序；手动 tcc 的 C99 自举同样比对目标文件。产物在
各自的 `build/tests/<用例>/selfhost/`（`cmake --build build --target c6-clean` 一起删）。

## 环境变量

构建期的并行度、CFLAGS、宿主编译器都是 `cmake -S . -B build -D...` 的 cache
参数，完整清单见 README 的参数表；常用的几个：

| CMake 参数 | 默认 | 作用 |
|---|---|---|
| `C6_JOBS` | CPU 核数 | 并行任务（含验收/子构建）的 `-j` 并发度 |
| `C6_HOSTCC` | `gcc` | 自举 / 回归的宿主编译器 |
| `C6_CHECK_JOBS` | 空（= `C6_JOBS`） | 聚合门禁 / CTest 的 `-j` |
| `C6_LLVMCC` / `C6_LLVMAR` / `C6_NODE` / `C6_WASM_TRIPLE` | 空 | wasm/LLVM 工具链与 triple（wasm 目标需手动构建 tcc） |

运行时变量由 `cmake/C6Testing.cmake` 通过 CTest 的 `ENVIRONMENT` 注入；脚本里
都有同名默认值，单独运行 `tests/regression.sh <用例>` 也能工作：

| 变量 | 默认 | 作用 |
|---|---|---|
| `C6_CASE_OUT` | 单独运行时 `build/` | 每用例独立输出目录（`build/tests/<用例>/`） |
| `C6_CC` | `tcc/c6` | 被测编译器（`tests/regression.sh` 用；需先手动 `cd tcc && make`） |
| `C6_MAKE` | `make` | 回归脚本用的 make 可执行文件 |
| `C6_SELFHOST` / `C6_BARE` / `C6_TMP` | `<C6_CASE_OUT>/{selfhost,bare,tmp}` | 自举、裸机与临时产物目录 |
| `TCC` / `C99TCC` | `tcc/c6` | 手动 tcc 的 `tests/run-tests.sh` 用的编译器；c6c 用例用 `C6C` |
| `BACKEND` | `native` | `native` / `c99` / `llvm` |
| `C99CC` | `gcc` | C99 后端的宿主编译器（`clang` 也行） |
| `C99FLAGS` | gcc 的一整套严格开关 | 编译生成 C 的开关（换成 tcc 时自动去掉 gcc 专有开关） |
| `LLVMCC` / `LLVMFLAGS` | `clang` / `-fuse-ld=lld` | LLVM 后端的编译器与链接开关 |
