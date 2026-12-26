# C99 输出后端（c6c `--emit-c`；tcc `-c99` / `-o *.c`）

> **状态**：现行实现（两条路径） · **索引**：[文档索引](../README.md) · **同级后端**：[llvm-backend.md](llvm-backend.md)
>
> 一句话：复用前端，把机器码换成**可移植的 C99 源码**。默认交付的 c6c 在进程内走
> std AST → 人类可读 C99；`tcc/c99-gen.c` 那条路径属于 **tcc 形态**
> （需 `-DC6_ENABLE_TCC=ON`），不随默认构建交付。

默认路径的实现在 **`std/analysis/emitc.c6` + `c6c/src/stdemitc.c6`**，由 public
`c6c --emit-c` 选中。它默认真实 per-file；`--single-c` 合并命令行输入及 import 闭包：

```sh
cmake --build build --target c6c
mkdir -p /tmp/c99out
./c6c/build/c6c --emit-c -o /tmp/c99out/ prog.c6       # /tmp/c99out/prog.c
./c6c/build/c6c --emit-c --single-c -o /tmp/out.c prog.c6
cc -std=c99 -o /tmp/prog /tmp/out.c && /tmp/prog       # 用任意 C 编译器编结果
cmake --build build --target c99test                   # public c6c ast vs native 差分（c6c/tests/c；见下文）

mkdir -p /tmp/c6c-split
./c6c/build/c6c --emit-c --split-c -o /tmp/c6c-split/ -I c6c/src -I . c6c/src/c6c.c6
# → c6c_split.h (350,850 B) + 58 个 .c 分片 (3,787,180 B，共 59 文件 4,138,030 B)；多文件自举链路见下文「public C99 后端自举」
cmake --build build --target c6c99selfhost             # public C99 多文件自举门禁（stage2/stage3 + fixpoint + native）
```

以下属于 **tcc 形态**（显式 `-DC6_ENABLE_TCC=ON`）：`tcc/c99-gen.c` 编进 `tcc/c6`，
`-o out.c` 靠后缀或 `-c99` 选中 C 后端。

```sh
cmake --build build --target tcc-build     # 一个 tcc，两个后端
./tcc/c6 -B tcc -o out.c prog.c            # prog.c -> out.c（.c 后缀选中 C 后端）
./tcc/c6 -B tcc -c99 -o out.c prog.c       # 同上，显式指定
cc -std=c99 -o prog out.c && ./prog        # 用任意 C 编译器编结果

./tcc/c6 -B tcc -c -o out/ a.c b.c         # out/a.c、out/b.c（每个 TU 一个 .c）

cmake --build build --target c99test                                # 现行 public c6c ast vs native 差分（c6c/tests/c；见下文）
cmake --build build --target c99selfhost-tcc                        # tcc 形态：C 输出自举，宿主也用 tcc（见下文）

# 注意：这里的 `c99selfhost` / `c99selfhost-tcc` 都是 tcc 形态；
# c6c 自己 public `--emit-c` 的多文件自举是 `c6c99selfhost`（见下文）。
```

`cmake --build build --target c99test` 现在跑 `c6c/tests/c99-diff.sh`（`c6c/tests/c`
语料，public `c6c --emit-c --single-c` 对 native 的差分）。tcc 形态的
`BACKEND=c99 tests/run-tests.sh` 仍用 `tcc/c6 -o *.c` 生成 C、再由系统 cc 严格编译，
覆盖顶层 `tests/*.c6` 等语料（`C99FLAGS` 默认
`-std=c99 -pedantic -Wall -Wextra -Werror -pthread`）；仅因 C 输出后端而不同的诊断在
`tests/errors/*.c6` 里用 `// EXPECT-C99` 单独声明，其余断言共享。public `--emit-c` 在
`-D<片段>` 聚焦模式下做 native 兼容诊断预检（英文口径、失败非零且不落产物），无 `-D`
的常规发射保留 C99 后端既有扩展语义。public
`c99c6` 门禁（`c6c/tests/c99-c6.sh`，CMake target `c99c6`）把同一套顶层 tests/ 口径
改走 public `c6c --emit-c --single-c`，其中 c6ext 其余断言按 `-test` + 同名 tu 复刻
run-tests 口径（见下文「语料与 CLI 约定」）。`tests/c99/c99test.c6` 另外用一个程序同时
覆盖普通 C 与下面列出的所有 c6 特性。

`-c99` 只选输出后端，不是语言标准开关，被编译的语言仍然是 C。原生二进制里两个生成器都在：
`-c99` 选中 C 生成器；`-o` 指向 `.c` 文件、已存在的目录或以 `/` 结尾的路径时也会自动选中。
所以 `./tcc/c6 -B tcc -o out.c prog.c` 写出的是 C 源码；只给 `-c99` 不给 `-o` 时默认写
`a.c`。`-c` 表示「每个翻译单元一个生成的 C 文件」，`-test` 配合 `.c` 输出会写出生成的
测试运行器文件。`-o <dir>` 让每个输入 TU 得到自己的 `<dir>/<input>.c`，所以
`-c -o out/ a.c b.c` 不经 `-c99` 也产出 `out/a.c` 与 `out/b.c`。预处理（`-E`）和链接动作
（`-shared`、`-r`、`-run`）保持原生语义；向 C 后端要机器码/链接动作会报错而不是产出空文件；
会覆盖自己输入的输出文件被拒绝。`-B tcc` 是必需的，工具要靠它找到 tcc 自己的 `include/`。
多架构系统 include 目录从 `config.h` 的 `CONFIG_TRIPLET` 加上；宿主三元组没被识别时，
手工加 `-I/usr/include/$(cc -print-multiarch)`。`cmake --build build` 需要 `objcopy`（binutils；
`llvm-objcopy` 也行）来本地化内嵌编译器的符号。

生成的文件只需要 `<string.h>` 的 `memcpy`/`memmove`/`memset`：vstack 寄存器变成
`union` 数组 `__c99_r[8]`，栈帧是按 tcc 自己的局部偏移寻址的字节数组 `__c99_frm.f`，
比较结果物化进 `__c99_cnd`，数据段以字节数组发出，启动时由 `__c99_init()` 按重定位表打补丁。

普通 C 程序可用：整数、浮点、指针、数组与字符串字面量；局部与全局；`if`/`while`/`for`/
`do`/`switch`；递归与直接/间接调用；`static` 函数；`?:`、位运算、移位与全部类型转换；
结构体、联合体与返回结构体的函数；变参函数定义（`va_start`/`va_arg`/`va_end`，以及把
`va_list` 传给 `vsnprintf` 这类宿主函数），采用 x86-64 SysV 的 `va_list` 布局。

只被这个 TU 导入的符号（libc 调用、别的 TU 的函数或对象）统一声明一次，用私有的
`__c99_ext_N` 名字加 `__asm__` 标签绑到真正的链接符号；生成的代码通过源名的 `#define`
够到它们，这层 `#define` 在运行时前导代码之前又会撤掉。这样声明块可以保留编译器自己的
原型观（tcc 的 `long` 与 `long long` 是同一个 64 位整数类型，它看到的每个 struct 都是
不透明字节块），又不会与前导代码 `#include <stdlib.h>`、`<pthread.h>` 时的宿主声明冲突。
`cc out.c`（不加 `-w`、不加额外 include 开关）就够。

c6 程序同样可用。一个 c6 翻译单元（`.c6` 源文件）的产物末尾会附上一份可移植的 C 实现，
覆盖 defer/错误/切片/协程/线程运行时。它就是普通 C99 加 POSIX（`async`/`await`、`spawn`
和 `c6_io` 用到 `pthread` 与 `select`），不需要 `libtcc1`。运行库符号在 GCC/Clang 上是
weak 链接，所以同一个程序的所有生成 TU 共享一份运行时（错误槽、协程与 join 都能跨 TU）；
没有 weak 符号的编译器退化为每 TU 一份私有副本。`tests/*.c6` 覆盖的特性包括
`defer`/`errdefer`、`err`、`try`/`catch`、切片、`foreach`、元组、方法/接口、`typename`、
`async`/`await`、`co`、`spawn`、字符串插值（`f".."` / `@f".."`；运行时前导代码带着同一组
`__c6_fmt_*` 构造器）和 `test` 块：

```sh
./tcc/c6 -B tcc -o out.c prog.c6
cc -std=c99 -pedantic -Wall -Wextra -Werror -o prog out.c
./prog
```

带 `test` 块但没有 `main` 的生成文件会得到一个合成的 `main` 来跑它们；有重定位但没有
`main` 的文件改得到一个 `__attribute__((constructor))` 初始化器。带 `-test` 时合成的运行器
替换用户 `main`（改名成 `__c99_orig_main`），与原生 `-test` 运行器一致；public
`cmake --build build --target c99c6`（`c6c/tests/c99-c6.sh`）就是这样驱动顶层 test 块文件的，
`c99test` 则跑 `c6c/tests/c` 的 native vs C99 差分。

不超过 8 字节、只含整数/指针字段的结构体走 x86-64 寄存器返回 ABI，所以能与普通 C 互操作
（`tests/abi/`）。9–16 字节且字段全是整数/指针的结构体同样可以：生成的 C 按值返回它们，
宿主编译器就把它们放进 `rax:rdx`，与原生后端一致（`tests/abi/sret12.c6`）。带浮点字段的
结构体和大于 16 字节的结构体用这个后端自己选的隐藏结果指针：c6 TU 之间一致，大于 16 字节
时也与原生 ABI 一致，但把含 `float`/`double` 的 9–16 字节结构体与普通 C 混用不受支持。

不支持（都给出明确错误而不是错编译）：计算 goto 与变长数组。非 POSIX 宿主上生成的运行时
仍能编译，但 `async`/`spawn`/`c6_io` 需要平台移植。

## 用 C 后端自举（tcc 形态：`c99selfhost` / `c99selfhost-tcc`）

`cmake --build build --target c99selfhost` 是 tcc 形态的端到端证明：生成的 C 是一个能用的编译器，不只是能用的代码。

```sh
./tcc/c6 -B tcc -DONE_SOURCE=1 -DC6_EXT -c99 -o build/selfhost/c99/tcc-c99.c tcc/tcc.c
cc -std=c99 -o build/selfhost/c99/tcc-stage2 build/selfhost/c99/tcc-c99.c -lm -ldl -lpthread
build/selfhost/c99/tcc-stage2 -B tcc -DONE_SOURCE=1 -DC6_EXT -c tcc/tcc.c -o stage3.o
build/selfhost/c99/tcc-stage2 -B tcc -o tcc-stage3 stage3.o -lm -ldl -lpthread
build/selfhost/c99/tcc-stage3 -B tcc -DONE_SOURCE=1 -DC6_EXT -c tcc/tcc.c -o stage4.o
cmp stage3.o stage4.o                    # 自举不动点
```

`stage2` 是宿主 C 编译器从 tcc 的 C 输出编出来的完整编译器（自己的 x86-64 后端、链接器和
驱动）；`stage3` 由 `stage2` 从原始源码编出，两者产出的目标文件逐字节相同。`cmake --build build --target selfhost`
做同一条往返但不绕 C（`tcc` → `stage1` → `stage2`，比对目标文件），是「c6 后端还能编自己」
的快速检查。

`cmake --build build --target c99selfhost-tcc` 是同一条路，但宿主编译器就是 tcc 自己：整条链不需要 gcc。生成的 C 里有
两处就是为它存在的（tcc 不是 GNU C 编译器）：

- `va_list` 遍历器叫 `__c99_va_arg`，不叫 `__va_arg`——后者 tcc 自己在 `include/tccdefs.h` 里声明；
- 方法的原始源码名（`CRect_c6_area` 的 `c6_area`）只在 GCC/clang 下用 GNU `alias` 属性导出；
  在 tcc 下改发一个小的转发函数，别的编译单元照样能调用原始名。

导入的 libc 名字靠「私有标识符 + `__asm__` 标签」绕开宿主头文件；tcc 也支持 asm 标签，
所以只有 `alias` 属性需要额外那条路。

以上 `c99selfhost` / `c99selfhost-tcc` 是 tcc 形态（`tcc/c6 -c99` 生成 `tcc` 自己的 C）。
public c6c `--emit-c` 的自身自举是另一条路：`c6c99selfhost`（`--split-c` 多文件 +
并行编译 + 逐字节 fixpoint），见下文「public C99 后端自举（c6c99selfhost）」。

## public c6c：std AST → 可读 C99

现行实现由 **`std/analysis/emitc.c6` + `c6c/src/stdemitc.c6`** 组成，直接运行在
`c6c` 进程内。旧 IR 实现 `c6c/src/c99.c6`、独立 `c6c99` 程序/target/安装项、
`--emit-c99` 转交与 `C6_C99` 环境变量均已删除，`examples/c6c99.c6` 也已删除；
`--emit-c99` 现在按未知选项 rc2 拒绝。人类可读性、体积与运行性能仍由
`c6c/bench/c99perf.py` + `c6c/bench/c99-thresholds.json` 守住，旧 IR 的内联运行时、
字节数组与大体量 C 是这条门禁明确要挡住的回退形态。

### public CLI 与输出布局（`c6c --emit-c`）

```sh
# 单文件合并：命令行输入 + import 闭包
./c6c/build/c6c --emit-c --single-c -o /tmp/one.c c6c/bench/c99/arith.c6
cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror -o /tmp/one /tmp/one.c && /tmp/one

# 逐文件（默认；一个命令行输入一个 .c，目录预先创建）
mkdir -p /tmp/c99out
./c6c/build/c6c --emit-c -o /tmp/c99out/ c6c/bench/c99/arith.c6 c6c/bench/c99/array.c6
```

选项：`--single-c`、`--split-c`、`-o FILE|DIR`、`-I DIR`（可重复，传给预处理/头搜索）、
`--line-markers`（额外发 `#line N "path"`）、
`--c99-runtime=shared|inline|none`（c6 运行时按需落法：切片边界、错误槽
`c6_err_*`、格式化 `c6_fmt_*`；缺省 AUTO：单文件内联、逐文件共享，纯 C 子集不发）、
`--no-bounds`（切片下标/区间不发边界检查 helper）、`--dump-ast`、`--check`、
`-test` / `-test-filter`（仅 `--single-c`）与 `-h/--help`。旧别名
`--emit-c99-single` 在 public 外层和 stdemitc 内层均按未知选项 rc2 拒绝。

`--split-c`（配 `--emit-c`）是 c6c 自身自举用的多文件形态：只接受恰好一个命令行
输入 + 已有 `-o <目录>/`，与 `--single-c` 互斥，不支持 `--dump-ast`/`--check`/`-test`。
它用 `std.analysis.pp` 的 `pp_locate` 把每个顶层声明映射回原始 `.c6` 源文件，按来源
拆成一份共享声明头 `<输入 basename>_split.h` 与若干独立 `.c` 分片（c6c 自身是
`c6c_split.h` + 58 个 `c6c_src_*.c` / `c6c_src_______std_analysis_emitc.c` 等）。共享头
含系统 include、前导/typedef/struct/enum/tag typedef/切片/闭包/async 类型、原型与
extern 全局；每个分片只放该源文件自己的函数体/全局定义，首行 `#include "<hdr>"`，
不是空壳文件。分片模式把顶层 `static`/`inline` 提升为外部链接，给未定长数组的 extern
声明从定义的花括号初值推算显式上界（如 `extern const AsmBlob ASMBLOBS[13];`），并对
同一名字的多条 tentative 顶层变量只保留选中的一条定义（如 `NLOOP`/`DEF_DEPTH`）。
当前 `--split-c` 只支持不含闭包/async/GC/spawn/接口/泛型实例的程序（c6c 自身
满足），其它程序按显式 `em_todo` 报错且不落盘。**`test` 块不是拒绝条件**：分片
模式按 `em_test_wanted` 的口径不登记/不扫描/不发射 test（runner 只能落共享头，
而共享头被每片 `#include`，一份 `int32_t main` 就是 N 份重定义），所以闭包里带
test 的合法程序照常分片；要跑 test 用 `-test --single-c`（CLI 已强制二者同用）。
单文件 `--single-c` 仍只作对照/其它
门禁，最终自举门禁走多文件 + 并行编译。

### 预编译 std 库（`--use-stdlib=<libdir>`）

C99 后端也认 `--use-stdlib=<libdir>`（或 `C6_STDLIB`）：先按当前 `--emit-c` 路径校验
`<libdir>/abi.key` 的 `c99` 键（与 native 键不同；不匹配/缺失 rc2 且不落产物），然后
`import std.*` 只读 `<libdir>/iface/std/.../*.c6i`、绝不读 std `.c` 源码。发射时
std iface unit 只贡献声明/类型/模板体，**不产生 std 分片**；`--emit-c --split-c` 的
输出目录只有 app 共享头 + app 分片（+ 按需的 `c6rt.c`），共享头带上（含嵌套 iface
import 的）std 原型/extern/typedef。头里保留泛型函数模板体与泛型结构体体，
`--emit-c --single-c` 可从 iface 实例化泛型模板；`--split-c` 含泛型实例时仍按既有
限制显式报错。std 模块的 C 对象由调用方预先 `c6c --emit-c` 编成 `.o`，与 app 分片
一起交给宿主 cc 严格编译/链接：

```sh
# libdir 可由 native 库的 iface/order + c99 abi.key 组成
c6c --print-stdlib-abi-key=c99 > /tmp/c6std-c99/abi.key
mkdir -p /tmp/appout
c6c --emit-c --split-c --use-stdlib=/tmp/c6std-c99 -o /tmp/appout app.c6
cc -std=c99 -pedantic -Wall -Wextra -Werror -pthread -c -I /tmp/appout /tmp/appout/app_*.c
# 再与预编好的 std C99 对象链接运行
```

**逐文件（默认 `--emit-c`，多 TU 交付）也不发 test、不合成 runner**：本产物只是
同一条链接里的一片，每个「自带 test 块且没有 main」的 TU 各合成一份 `int32_t main`
会在链接期 duplicate symbol（`em_test_wanted` 的 `peers && !single_file` 口径）。
`test` 块进产物只有两条合法入口：`-test --single-c`（显式）与 `--emit-c --single-c`
无 main（静默 runner，见上 §5 `c99test.c6`）。

逐文件输出布局：

- `-o <已存在目录>/` → 每个命令行输入按**输入 basename 拍平**为 `<dir>/<name>.c`；
  `module a.b;`、输入相对路径、绝对路径或越出 cwd 都不再改变目录层级；
- 输出目录必须已经存在，驱动不自动 `mkdir`；不给 `-o` → 当前目录 `<basename>.c`，
  `--single-c` 不给 `-o` → `a.c`；
- 单输入 + `-o out.c`（逐文件模式）写该文件；多输入 + `-o out.c` 且没有
  `--single-c` 退出 2；`--single-c` + `-o <dir>/` 退出 2；两个输入拍平到同一输出
  路径会在写盘前退出 2 并报出两个输入；
- `--split-c` 只给单输入 + 现有目录：写一份共享头 + 多个分片 `.c`（**不再**按输入
  basename 拍平，而是按闭包里原始 `.c6` 源文件分片；分片名把源路径里的非字母数字
  字符换成 `_` 后加 `.c`）；`-o` 缺省/给文件/给不存在目录、与 `--single-c` 同用、
  多输入都 rc2 拒绝；
- 单文件模式合并所有输入及 import 闭包，其中至多一个 `main`，多个退出 1。

流程与错误口径：读源文件 → 若含预处理行则调用 `std.analysis.pp`（引号 include
按当前目录/`-I` 预读进虚拟文件表，系统头 opaque，解析诊断用 `pp_locate` 反查
原文件行号；展开后仍保留的系统 `#include` 行会原样放到生成 `.c` 顶部）→
`parse_program_file(&a, path, src)` → `Program.ast/unit` → 逐文件
`emitc_open/emitc_unit/emitc_finish` 或单文件 `emitc_program`。所有输入先全部
解析并发射到内存，任何解析/发射错误都退出 1 且不留下半截产物；写文件失败退出 1，
未知选项、缺参数、无输入或 `--c99-runtime` 非法取值退出 2。不产生 `.o`，临时文件
在成功 rename 或失败清理后均无残留。

public `--dump-ast` 打印每个 unit 的真实 `ast_dump` 后退出 0，不写 C；`--check`
只经 std parser 解析与语义检查，合法输入 rc0、非法输入 rc1 且诊断含真实
`file:line:col`，成功或失败都不写 C。这两个诊断口不要求另带 `--emit-c`；native
前端的 `-fsyntax-only` 仍是另一条路径。

已知限制：现行 public `c6c --emit-c` 已落地常见 c6 扩展——切片 `T[:]`（数组隐式退化、
`s.data`/`s.len`、下标/区间 `s[i]`/`s[lo:hi]`、作形参/返回值）、`foreach`
数组/切片迭代（区间 `foreach` 本已降级为 C `for`）、规范形态的方法（顶层函数
首参为接收者，点调用 `x.m()`/`p->m()` mangle 成 `T_m`）；元组 `(T1,T2)` 落成
`struct c6_tuple_<tag> { T0 __c6_t0; ... }`，支持元组字面量 `(T1,T2){...}`、
`return {a,b}`、`(int q,int r)=f()` 解构（`_` 丢弃、已有变量赋值）、常量下标
`t[0]`；`defer`/`errdefer` 降级为块尾 LIFO 清理，直线路径、早退、`return`、
`break`/`continue`/`goto` 都执行对应清理，`errdefer` 只在错误路径执行，清理体内
`iserr()`/`err()` 折成当前路径；`T!error` 返回普通类型 + 线程局部错误槽，
`return err(id,msg)` 设槽并执行清理，`try` 提升为 clear + 调用 + iserr 检查并
传播，`catch e { ... }` 读槽并运行处理块，`iserr()` 查槽；f-string/`@f-string`
逐 part 求值并调用 `c6_fmt_*`（`c6_fmt_begin/text/str/slice/int/uint/bool/char/
ptr/dbl/end[_dup]`），支持 `{expr}` 与宽度/对齐/精度/进制格式说明；泛型模板/应用
（`struct Vec@T` → `struct Vec_int`/`Vec_char`/`Vec_double` 按需单态化并去重；
`tests/generic.c6`、`tests/c99/generic_fn.c6` 全语料通过）；`async`/`await`、
`spawn`/`co`/`task`/`thread`、GC（`@T`/`weak`/`own`/`shared`/`drop`）与完整
`AS_ASM` 原文透传均已接通。

接口与闭包：接口 `interface I { ... }` 落成两指针值
`typedef struct I { void *obj; const struct I_vt *vt; } I;`，对用到的
`(接口, 结构体)` 对生成静态 vtable（`c6_vt_<I>_<S>`）与 `static inline` 包装
方法（按实现函数首参绑定接收者，支持指针/值接收者与同名方法）；在变量初始化、
赋值、函数实参、`return`、`(I)c` 强转与 `&c` 处插入结构体→接口转换，方法调用
`s.m(args)` 降为 `((s).vt->m)((s).obj, args)`；接口方法可返回 `T!error`
（`try`/`catch` 与错误槽 runtime 复用普通可失败函数路径）。闭包
`closure RET(params)` 映射为单指针 `void *`（`sizeof` 与 `void *` 相同）；
无捕获/捕获字面量 `AE_FN_LIT` 生成 `struct c6_cenv_N`（`struct c6_closig_N head`
加捕获字段）、`c6_fn_N` 与 `c6_cenv_N` 堆拷贝，调用发
`((struct c6_closig_N *)(f))->code(f, args)`；标量/结构体/切片/数组/托管 `@T`
捕获五形状已接通（含每个实例状态副本、返回闭包、嵌套闭包、`defer` 清理、
struct 返回值闭包、推断声明 `f = int(){...};`；托管捕获走真实 GC 堆；数组按
类型发 `sizeof`/env），函数指针转闭包生成 `struct c6_cwrap_N` + 跳板 thunk +
`c6_clos_new` 包装。仍按 `em_todo` 显式报未支持并计入 `emitc_errors` 的只剩
闭包边角：闭包赋给普通函数指针、未知/变参函数指针造闭包、`own`/`weak` 捕获边角；
不输出错误语义 C。

仍未支持（按未支持节点报 `emitc_errors` 并退出 1，或 parse 显式拒）：`async` 函数外的
`AE_AWAIT`、`AE_STMT_EXPR`、接口缺失 vtable 的转换、`AD_MACRO`、
`AT_TYPEOF`/`AT_AUTO`/`AT_VALUE`/`AT_UNKNOWN`、非区间非数组/切片
`AS_FOREACH`、不完整 `AS_ASM` 原文或操作数名会被改名、嵌套元组类型/`u[0][1]`、
`t.__c6_t0` 直接成员名、闭包上述边角；计算 goto 与 VLA 按明确错误拒绝。
`AD_TEST`：普通编译无 main 时同 native 静默运行 test 块（发 `c6test_N` + 合成
runner main）；有 main 且未开 `-test` 只留 `test:` 注释；开 `-test` 发全部
`c6test_N` 与 runner（支持过滤串）。`#define` 由预处理展开后不进生成 C（**c6 宏声明**
`expr f(...) { ... }` **同理被预处理消化**，`AD_MACRO` 出口因此不可达）；
不生成每模块 `.h`。

无 `main` 但定义 `_start` 的 freestanding 程序（`examples/freestanding_fstr.c6` /
`freestanding_go.c6` / `freestanding_noos.c6`）走宿主入口适配：发射器把用户
`_start` 的原型、定义与调用统一改名为 `c6_freestanding_start`，并在末尾合成宿主
`int32_t main(void)` 包装调用它，生成的 C 因此可直接经宿主 cc 的 crt/libc/TLS/
pthread 启动，不再与 crt 自带的 `_start` 撞多重定义；`_start` 自己发 `write`/`exit`
syscall 或 `ud2`/空指针写的运行语义原样保留。这是**宿主 libc 运行口径**，不是
无 libc/裸机验证（真裸机路径见 `docs/manual/freestanding.md` 的 `fstest*`）。

全语料 C99 门禁（2026-12-19 收官；2026-12-20 诊断兼容补齐、sub-015 整合与 sub-016 合入自举后合并树复测）：`cmake --build build --target c99c6`
（`c6c/tests/c99-c6.sh`，接入 `fast` / `check-all-c6c` / CTest `c6c-c99c6`）用 public
`c6c --emit-c --single-c` 覆盖 tests/ 111 份语料（tests 51 / c6ext 3 / exit 4 /
abi 7 / c99 6 / errors 正常 40）加 3 个 `EXPECT-C99` 片段（4 行）加 315 个普通
`EXPECT` 片段（316 行）加 `examples/freestanding_{fstr,go,noos}.c6` 3 份宿主运行
示例，严格
`-std=c99 -pedantic -Wall -Wextra -Werror -pthread`，正常路径发射通道要求无诊断输出；
当前 **432 通过 / 0 失败**（合并树实测 23 s、check-all 复验 24 s）。普通 EXPECT 的 public `--emit-c`
兼容预检查在 `-D<片段>` 模式启用：用 native 前端预检并把英文诊断按
`path:line: error: <文案>` 对齐，失败必须 rc!=0 且不落产物；无 `-D` 的常规发射保留
C99 后端既有扩展语义（真实数组捕获、module/import 闭包缺源告警与环处理等）。
另：sub-012 把匿名聚合成员名/长度纳入 `C6Type` 键（`type.c6`/`parse_tmpl.c6`），补掉同布局异成员名共享 type id 的串扰，`c99suite` 00046 转正至 **150/0（超出口径 0）**。
口径注记：

- `tests/c99/generic.c6` 的 `// OUTPUT 7` 已对齐实测/native 末行 `7`；该文件与其余
  `tests/c99/*.c6` 统一走 `// OUTPUT` 子串匹配，并另做 native rc 与整段 stdout 逐字节对照；
- `tests/errors/*.c6` 普通 `// EXPECT` 共 **321 行 / 40 文件**；其中 4 行/3 片段被
  `// EXPECT-C99` 覆写并由 EXPECT-C99 段核对，未覆写 317 行/316 片段；其中 `NATIVE-ONLY`
  的 `cycle_cross` 1 行/1 片段显式 skip，余下 **316 行/315 片段逐片段 `-D<frag>` 发射、
  要求 rc!=0 + 无产物 + stderr 命中 EXPECT 全文**，实核 **315/0 失败**（不再有未核对的
  blind 账；残余仅上述覆写 3 片段与 NATIVE-ONLY 1 片段）；
- c6ext 按 run-tests 的 `build_test_exe` 口径走 `-test` + 同名 tu（只有 `c6mod` 有 tu）；
  `tests/errors/gc_cycle_cross_tu.c6` 正常路径必须带 `tests/tu/gc_cycle_cross_tu.c6`；
- freestanding 三例按无 main + `_start` 宿主入口适配发射后严格 cc + 运行核对：fstr
  精确比对 4 行 stdout 且 rc0；go 用宿主 `-pthread` 真并发，spinner/setter 两行齐全、
  末行 `spawn: ok` 且 rc0；noos 期望 `ud2` 的 SIGILL（rc132）且 stdout 空，rc139
  （SIGSEGV=失败零地址写）直接红。三例仍是宿主 libc 运行口径，不替代裸机无 libc 验证。

### public C99 后端自举（`c6c99selfhost`，2026-12-20 sub-014；sub-016 合并树实测）

c6c 自己的自举不再只走单文件对照，而是 public `--emit-c --split-c` 的**多文件发射
→ 宿主 cc 并行 `-c` → 链接 stage2 → 再发射 fixpoint → stage3** 全链。固定命令
（仓库根、工作目录固定，保证原始 `.c6` 相对路径与分片名稳定）：

```sh
./c6c/build/c6c --emit-c --split-c -o "$OUT/" -I c6c/src -I . c6c/src/c6c.c6
# 输出 59 文件：c6c_split.h (350,850 B) + 58 个 .c 分片 (3,787,180 B 合计，总 4,138,030 B)
find "$OUT" -name '*.c' -print0 | xargs -0 -n1 -P"$(nproc)" \
  cc -std=c99 -O2 -Wall -Wextra -c -I "$OUT"   # 44 并发实测 14.1 s（单跑 14.3 s）/ 58 对象
cc -o stage2 "$OUT"/*.o -lm -ldl -lpthread      # 76 ms / 2,103,664 B
stage2 --emit-c --split-c -o "$OUT2/" -I c6c/src -I . c6c/src/c6c.c6
cmp 每个文件 stage1==stage2                    # 59/59 逐字节相同
# stage2 产物并行编译 -> stage3，stage3 --version/-h + 再发射仍 59/59 相同
```

- **多文件形态**：c6c.c6 的 include 闭包（61 个被包含源 + 根文件，62 条锁项；合并树 `c6c/c6c.lock` SHA-256 `6f58ab995ef9d3a712e2bf4d05bf8180dcaf96223354d970856978d3a987641c`）按
  `pp_locate` 反查的原始文件归属分片；`c6c/src` 各片段各为一片，`std/analysis` 桥
  包含进来的源也按自身路径单独成片。共享头承接前导/typedef/struct/enum/tag typedef/
  切片/闭包/async 类型/函数原型/extern 全局；每个 `.c` 只放本文件自己的定义体，首行
  `#include "c6c_split.h"`，且每个对象都至少有一个外部定义符号（门禁用 `nm -g
  --defined-only` 逐片断言，不是空文件/单文件凑数）。`--single-c` 仅保留作中间对照/
  其它门禁，不是本门禁的最终口径。
- **分片模式修的三件事**：① 顶层 `static`/`inline` 提升外部链接（跨片可见）；
  ② 未定长数组的共享头 extern 从定义初值列表补长度（`ASMBLOBS[13]`、`AX_VEC`/
  `AX_VEX` 等，避免 `sizeof` 不完整数组类型）；③ 同一名字的多条 tentative 顶层
  变量（`NLOOP`、`DEF_DEPTH`）只发一条定义，避免链接多重定义。
- **实测口径（本机 44 核，2026-12-20 sub-016 合并树）**：发射 stage1
  **61,125 ms**、stage2 **58,482 ms**、stage3 **56,623 ms**（check-all-c6c
  复验；合并树单跑 62,623/58,788/57,491 ms；均 rc0、stderr 空）；并行编译
  stage2 **14,085 ms**、stage3 **14,032 ms**（`xargs -P 44`，58/58 对象；
  单跑 14,321/14,346 ms）；链接 76/68 ms（单跑 70/68 ms）；stage2 二进制
  **2,103,664 B**，sha256
  `c112c391abe0940e620f4cd47e6c34bda3e7cde8f8533f81ae776be32992395d`（stage2 与
  stage3 二进制逐字节相同）；发射文件数 **59**（共享头 **350,850 B** + 58 分片
  **3,787,180 B**，总 **4,138,030 B**）；三阶段 manifest sha256 均为
  `b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656`（59/59 文件
  逐字节 fixpoint）。门禁单跑总耗时 **211.0 s**（≈3.5 min，12 通过 / 0 失败），
  `check-all-c6c` 全量 **221.1 s**（≈3.7 min，含本门禁复验 12/0）。
- **宿主 cc 告警来源**：门禁用 `-std=c99 -O2 -Wall -Wextra`（不加 `-w`/`-Werror`），
  58 片共 **61 条 warning / 0 error**：26 `-Wmissing-field-initializers`（`PpTok`/
  `Parser` 等初始化列表）、10 `-Wstrict-aliasing`、9 `-Wsign-compare`、4
  `-Wstringop-truncation`、3 `-Wrestrict`、2 `-Wpointer-sign`、2 `-Waddress`，其余为
  `-Wformat-extra-args`/`-Wparentheses`/`-Wint-in-bool-context` 等零散项。全部来自
  c6c 源码 C 兼容形态里既有写法，不是发射器生成的语法错误；门禁在摘要里记账，不靠
  `-w` 掩盖为 0。
- **stage2 仍保留 native 后端**：`C6C_RT=c6c/lib/rt.c6` 下 `stage2 -I c6c/include
  -test tests/foreach.c6` 实测 **15 test(s), 0 failure(s)**；另编带 `main` 的小 c6
  程序运行 stdout/退出码 7 正确。
- **门禁入口**：脚本 `c6c/tests/c99-selfhost.sh`（自包含 mktemp 目录 + cleanup，
  环境缺 c6c/cc/nm/sha256sum/语料退出 2，断言失败退出 1，每步 `timeout` 保护），
  CMake target **`c6c99selfhost`**，CTest **`c6c-c99selfhost`**（label `c6c`、
  `RESOURCE_LOCK c6c-builddir`、`TIMEOUT 1800`），只接入 **`check-all-c6c`**（单跑 211.0 s ≈3.5 min、
  check-all-c6c 内复验 12/0；不进 `fast`）。与 tcc 形态 `c99selfhost`/`c99selfhost-tcc` 名称明确区分。

### 历史结果（2026-12-15/16：切换前出口盘点与三方对拍）

> **以下是带日期的历史账，不是现役操作说明。** 当时“新”指独立 `c6c99` 路径，
> “旧”指已删除的 IR `c6c --emit-c` 路径；其中命令、文件名与行号只用于保存当时的
> 对拍证据。现役入口、输出布局与性能命令以本页上文的 public `c6c --emit-c` 为准。

上面这段清单已按 2026-12-15 的出口盘点（见 `docs/design/c99-emitc-parity.md`
「出口盘点」一节，91 处 `em_todo` + 26 C/41 c6 探针三向对拍）对账，四处更正：

- **删**「嵌套元组类型 `((int,int),int)`」——探针实测与 native SAME（`ok=5`），已可用；
- **改**「结构体内联方法」——已有 MVP 通路（`emitc.c6:7009`，方法发成普通函数），
  真问题是 `this` 不映射 → 产物引用未声明的 `this`，属下面的**无出口静默错**；
- **补** c6 宏声明与 `#define` 同理被预处理消化；
- **新增**下表：显式报错清单之外，还有一类**不报错**的。

**无出口静默错（比显式失败更危险：产物编得过、跑得出、结果错或是非法 C，`emitc_errors` 不计数）**：

下表 2026-12-16 由 sub-053 用 `c6c99 --emit-c99 --single-c`（新）/ `c6c --emit-c`（旧）
两路真产物 + native 三方对拍逐条重做，monitor 抽验后**推翻了原表的四处描述**（见每行 ⚠ 与表下注）：

| 构造 | 表现 | 三向对拍 |
|---|---|---|
| GNU 区间 case `case 1 ... 5:` | ⚠ **根因不在 parse**：`parse.c6:7863-7875` 确实把上界解析进 `AS_CASE.expr2`（`:9599` 还有自测保证非空），是 **`emitc.c6:8703` 的 `case AS_CASE:` 只发 `s->expr`、从不读 `expr2`** → 产物退化成 `case 1:`。误导来源是 dumper：`ast.c6:2816` 打印 AS_CASE 时也只 `du_expr(s->expr)` | **静默值错，唯一一条**：`s1a` native `range 100 100 100 0 0 100` / 旧产物同 / **新产物 `range 100 0 0 0 0 0`**，`rc=0` 无诊断。三个变体同根因（`s1b` 重叠区间 `10 10 20`→`0 0 0`、`s1c` 区间+fallthrough `3 2 -1`→`-1 2 -1`、`s1d` 区间在 default 后 `99 7`→`7 7`），**没有第二种错法** |
| 元组字面量赋元组变量 `(int,int) t = (1,2);` | 解析成**逗号表达式**（非 `AE_TUPLE_LIT`），产物 `struct c6_tuple_… t = 1, 2;` | `cc: invalid initializer`。对照：花括号写法 `(int,int) u = {3,4};` **三后端都对**（`3 4`） |
| 闭包临时值调用 `mk()(3)` | ⚠ 不是「`k` 声明顺序错」——env 与声明顺序都正常（产物里是合法的 `c6_cenv->k`）。真因：**调用点没过闭包跳板**，`mk` 返回 `void *` 却被原样发成 `mk()(3)` | `cc: called object is not a function`（native/旧产物都是 `clostemp 43`） |
| 非 async 函数里裸 `co;` | 原样透传成 `co;` | `cc: 'co' undeclared`。注意 native 与旧后端**都先显式报错**（native 报「未声明的标识符」），所以这条尺子结构上量不到（走 `native-cc` 分支） |
| 临时值接收者 `pick(2).area()` | 产物 `Circle_area(&pick(2))` | 对临时值取地址，非法 C（`lvalue required`）；native/旧产物都是 `temprecv 6` |
| 全局闭包初始化 | 产物是非常量初始化器 `void *g = c6_clos_new(...)` | `cc: initializer element is not constant`。旧后端同限制**但给的是干净的 c6 错误** ⇒ 新后端是「把一条好诊断退化成 cc 错」 |
| 结构体内联方法 `struct Box { int len; int size(){…} };` | ⚠ 产物引用的不是 `this` 而是**裸字段名**：`emitc.c6:7009` 的 MVP 把方法发成 `int32_t Box_size(void) { return len + 1; }`（丢接收者形参），且调用点 `b.size()` 未 mangle | `cc: 'len' undeclared` + 成员不存在。native/旧后端都先明确拒绝「不能在 struct 内定义函数」 |

⚠ **从本表删除的一行**：「变参函数指针→闭包 = 静默包 thunk、ABI 凑巧对、比旧后端退步」——
实测新后端**显式报错**（`发射失败：有 2 处未支持构造 / variadic closure type @ 11 /
closure from function pointer (variadic/unknown)`），旧后端同样明确拒绝
（`a variadic function pointer cannot be wrapped into a closure`），
**属显式 `em_todo` 且与旧后端持平**，不是静默错。

另有**一处真退步**（按登记口径「旧后端能过 ⇒ 新后端真缺口」，不许进 out-of-scope）：
**计算 goto**（`void *p = &&lab; goto *p;`）——native 与旧后端产物都正常跑出
`cgoto 111 222`（旧后端有 `IR_LABELADDR`/`IR_JMPIND`），新后端在 **parse 层**就没这个
AST 节点，直接显式拒（`解析器没认出这个构造 @ 4`）。
⚠ 原表把 `typeof(类型)` 也列成「parse 直接拒而旧后端能过」，**方向完全写反**：
实测 `typeof(P)` / `typeof(struct P)` 是**新后端能过（rc=0）、旧后端与 native 报错**
（`variable 'p' must be initialized`）；`typeof(int)` / `typeof(变量)` 三后端都通；
真正还不通的是 `typeof(算术表达式)`（`typeof(3+4)`），且它走的是 **emitc 层 `AT_TYPEOF`
的 `em_todo`（显式报错）**，不是 parse 拒。

### 切片边界检查与 `c6rt` 运行时

默认对 `s[i]` 发 `c6_slice_at(len, i)`、对区间
`s[lo:hi]` 发 `c6_slice_span(len, lo, hi)`（越界打印并 `abort`）。错误槽
（`c6_err_set/iserr/clear/take/peek/catch_fallthrough`）和 f-string 构造器
（`c6_fmt_*`）同样按需进入运行时；`emitc_runtime_flags` 以位掩码 1=slice、
2=err、4=fstr 告知 CLI，`c6rt.h`/`c6rt.c` 只声明/实现实际用到的组。运行时随
`--c99-runtime=MODE` 决定落法：`shared`（逐文件默认）生成 `.c` 里 `#include
"c6rt.h"`，CLI 另把 `c6rt.h` + `c6rt.c` 写到输出根目录一次；`inline`（单文件默认）
把用到的 `static inline` helper 直接内联进同一个自包含 `.c`；`none` 不发任何
helper（使用切片边界/错误槽/f-string 的代码需自带实现）。`--no-bounds` 只让
下标/区间不发边界 helper（纯 C 子集与只含 err/fstr 的语料同样不触发 slice 组）。

### 语料与 CLI 约定

- 语料在 `c6c/bench/c99/*.c6`：纯 C 子集的 `arith` / `array` / `calls` / `structs` /
  `branch`，加上扩展语料 `slice`（切片退化 + 边界检查下标）、`foreach`（数组/切片
  迭代）、`methods`（值/指针接收者方法）、`tuple`（元组返回/解构/字面量/下标）、
  `defer`（defer/errdefer/err/try/catch 热循环）、`iface`（接口转换 + vtable 分派
  热循环）、`closure`（捕获式/无捕获闭包调用热循环）；所有局部变量带初始化器
  （C19），`int main(void)` 返回确定性校验和（0-255）。扩展语料单文件模式内联
  runtime（自包含），逐文件模式额外发 `c6rt.c`（作为其中一个 `.c` 一起严格 `-c`
  编译）。
- `c6c/tests/c99-ext.sh`（CMake target `c99ext`）现有 **62 项**：`slice`/`foreach`/
  `methods`/`tuple`/`defer`/`fstr`/`gen`/`cleanup`/`iface`/`closure` 等语料三向
  差分、接口/闭包跨 TU 逐文件三向一致、闭包五形状（可失败/变参/嵌套/数组/托管
  捕获）正向发射+严格编译+与 native 同 rc（数组捕获另注 native 仍拒，C99 侧对照
  核对）、`typeof(expr)` 等未支持边角显式报错且不落产物、inline runtime 内容、
  泛型实例命名、共享 runtime 按需裁剪（err/fstr 不含 slice helper）、`--no-bounds`、
  `--c99-runtime=none` 与非法取值。
- 单文件模式：`c6c --emit-c --single-c -o out.c bench.c6`，生成 C 经宿主
  `cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror` 编译+链接后运行。
- 逐文件模式：先建 `outdir`，再跑 `c6c --emit-c -o outdir/ bench.c6`；检查生成的
  `.c` 存在、总字节数与可读性禁忌，并逐个严格 `-c` 编译一次（不计时，单文件模式
  已测 `cc_ms`）。

### 指标与口径

- `native_build_ms` / `native_run_ms`：`c6c -o native bench.c6` 的编译耗时，
  以及原生可执行文件跑 `--runs` 次取最快（先 warmup 一次，不计时）。
- `emit_ms` / `emit_rss_mb`：public `c6c --emit-c` 的发射耗时与峰值 RSS（单文件和
  真实 per-file 分别测量，best-of-N，`os.wait4` 的 `ru_maxrss`，每个子进程独立）。
- `cc_ms`：宿主 cc 严格编译+链接单文件生成 C 的耗时（best-of-N）。
- `c99_run_ms`：生成的可执行文件跑 `--runs` 次取最快；与原生比较退出码和 stdout。
- `run_ratio = c99_run_ms / max(native_run_ms, 1)`；`native_run_ms < min_abs_ms`
  时改用绝对差 `c99_run_ms <= native_run_ms + min_abs_ms`，避免毫秒噪声放大比值。
- `size_ratio = 生成单文件 C 字节 / 源字节`；逐文件模式另有 `perfile_size_ratio`。
- `forbidden_hits`：生成 C 中 `R(`、`FR[`、`__c99_`、`__asm__`、`D[`、`c6_ld`/
  `c6_st`、`c6c_init_data`、`__c6_co_` 的命中数（纯 C 子集应为 0）。
- `strict_warnings`：宿主 cc 严格编译的告警数（`-Werror` 默认开启，`--allow-warnings`
  仅供自测）；`total_ms = emit_ms + cc_ms + c99_run_ms`。

### 阈值与命令

阈值文件：`c6c/bench/c99-thresholds.json`（带 note 说明）。默认门槛：
`run_ratio_max=1.5`、`min_abs_ms=5`、`cc_ms_max=2000`、`emit_ms_max=1000`、
`emit_rss_mb_max=256`、`size_ratio_max=8`、`perfile_size_ratio_max=8`、
`forbidden_hits_max=0`、`strict_warnings_max=0`。

```sh
# 直接跑（默认 both 模式；public c6c 由 --c6c 或环境变量 C6C 指定）
python3 c6c/bench/c99perf.py --c6c c6c/build/c6c --assert
python3 c6c/bench/c99perf.py --c6c c6c/build/c6c --mode single --filter arith --json /tmp/c99perf.json --assert

# 薄封装（自动定位仓库根；只读 C6C，缺省 c6c/build/c6c）
C6C=$PWD/c6c/build/c6c c6c/tests/c99-perf.sh

# CMake / CTest
cmake --build build --target c99perf
cmake --build build --target check-all-perf     # 全量验收 + 性能门禁
ctest --test-dir build -L perf                  # c6c-bench + c6c-c99perf
ctest --test-dir build -LE perf                 # 常规回归排除性能门禁
```

退出码：0 通过；1 `--assert` 下任一门槛超限或行为不一致；2 用法错误或工具
（public `c6c` / `cc`）缺失。`c99perf` 不在 `fast` / `check-all-c6c` 里，
只进 `check-all-perf` 与 CTest `perf` 标签；CMake target `c99perf` 依赖 `c6c`，
与 native 基线共用同一个 public 二进制。CLI 回归是
`cmake --build build --target c99cli`（`c6c/tests/c99-cli.sh`，**136 项**），
另有 `c99ext` **62 项**、`c99import` **38 项**、`c99c6` **432 项**（tests/ 111 份
语料 + 3 个 EXPECT-C99 片段 + 315 个普通 EXPECT 片段 + 3 份 freestanding 宿主运行示例）、`c99inproc` **132 成功 + 0 指定失败 + 4 路由钉 +
stdasync5**；上列现役 C99 门禁均被 `fast` / `check-all-c6c` 覆盖（`c99c6` 另有 CTest
`c6c-c99c6`；`c99inproc` 经 `ctest-c6c` 的 `tests/run.sh` 实际执行），性能门禁
`c99perf` 实测 **12/12 PASS**（single + per-file，rc0）。public C99 后端自举门禁
`c6c99selfhost`（脚本 `c6c/tests/c99-selfhost.sh`、CTest `c6c-c99selfhost`，59 文件
多文件发射 + 并行编译 stage2/stage3 + 三阶段逐字节 fixpoint + stage2 native 样例，
合并树实测 12/0 通过（12 项检查全过）、单跑 211.0 s ≈3.5 min、59 文件 4,138,030 B / manifest `b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656`）只进 `check-all-c6c`，不进 `fast`；与 tcc 形态
`c99selfhost` 区分。

### 加 bench / 调阈值

- 加 bench：在 `c6c/bench/c99/` 放一个纯 C 子集 `.c6`（15–40 行，所有局部变量
  必须带初始化器，避免有符号溢出等 UB，`int main(void)` 返回 0–255 校验和或
  固定输出；native 耗时做到 ≥30 ms，最好 50–300 ms）。脚本按文件名自动发现，
  不需要改 CMake。
- 调阈值：只改 `c6c/bench/c99-thresholds.json` 的数值，并在对应 `*_note` 写明
  实测基线与放宽/收紧理由；不要把 `forbidden_hits_max` / `strict_warnings_max`
  当成临时放水口，它们对应设计文档 §4.2 的 R1/R5。
- 自测脚本本身：可用 `--c6c` 指向临时 shim 模拟 public `c6c --emit-c`（把纯 C
  子集原样 `cat` 成 `.c`），用 `--allow-warnings` 与临时阈值文件验证超限判定；
  不要改正式阈值。
