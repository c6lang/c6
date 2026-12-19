# c6 → AST → 人类可读 C99 设计

> **状态**：设计已落地并接管现行 public `c6c --emit-c`（默认 per-file、`--single-c` 合并；旧 IR 后端与独立 `c6c99` 已删除；现役门禁 `c99cli`/`c99ext`/`c99import`/`c99c6`/`c99test`/`c99perf`；见文末「实现记录」与 [c99-backend.md](../reference/c99-backend.md)） · **索引**：[文档索引](../README.md) · **相关**：[c99-backend.md](../reference/c99-backend.md)、[cli.md](../reference/cli.md)、[ubcheck.md](../ubcheck.md)、[grammar.md](../reference/grammar.md)、[stdlib.md](../stdlib.md)
>
> 一句话：在 `std/analysis/` 补一份可复用的 c6 AST（`std.analysis.ast`），以它作为语法唯一事实来源；在 AST 之上做语义整理，再发**默认一源文件一 `.c`、可选单文件合并**的人类可读 C99。该设计已成现行实现；写作时的旧 `--emit-c` 路径已删除，历史口径保留在文末实现记录。

## 目录

1. [现状与问题](#1-现状与问题)
2. [总体架构与模块分工](#2-总体架构与模块分工)
3. [AST 契约](#3-ast-契约)
4. [人类可读 C99 输出准则](#4-人类可读-c99-输出准则)
5. [体积目标与度量](#5-体积目标与度量)
6. [输出布局与 CLI 草案](#6-输出布局与-cli-草案)
7. [c6 语言特性的降级策略](#7-c6-语言特性的降级策略)
8. [分阶段里程碑与验收](#8-分阶段里程碑与验收)
9. [风险与未决问题](#9-风险与未决问题)
10. [附：事实核对索引](#10-附事实核对索引)

## 0. 决策速览

| # | 决策 | 理由 |
|---|---|---|
| D1 | 新增 `std/analysis/ast.c6`（`std.analysis.ast`），Arena 分配、零堆分配、节点带 `line/col/text` | 语法事实只存一份；`parse`/`ub`/新发射器共用，不再各写一套简化 AST |
| D2 | AST **只描述语法**；符号、类型、常量折叠、泛型单态化、降级属于独立语义层 | 防止「语法树里塞半套类型检查」导致复用困难 |
| D3 | 新发射器默认**一源文件一 `.c`**；单文件合并用 `--single-c` | 模块/`import` 的路径模型天然是一文件一 TU；单文件是打包/演示/小工具的需求 |
| D4 | 新工具 `c6c99`（c6 写，`import std.analysis.*`）；c6c 只加 `--emit-c99` 入口（先 fork/exec 转交） | c6c 是 C99 兼容单 TU（`c6c/src/c6c.c6` 串 `#include`，stage0 由宿主 cc 编），不能直接 `import std`；也不该破坏其流式 IR/自举路径 |
| D5 | 旧 `--emit-c`（`c6c/src/c99.c6`）与 `--emit-ctu`（`c6c/src/ctu.c6`）并存，不改变现有输出 | `c99test`/`c99-diff.sh`/`ctu/run.sh`/`selfhost` 都以现有输出为基线；切换放到阶段 F |
| D6 | 运行时不内联进每个 `.c`：公共 `c6rt.h` 声明 + 一份 `c6rt.c`（或静态库），按需链接 | 消除「每个 TU 都带一份 16 个汇编跳板 + 4 MB alloca 缓冲 + 8 MB 数据数组」的重复 |
| D7 | 保留源码标识符；冲突时确定性改名；优先真实 C 类型/结构体/控制流/初始化器 | 这是「人类可读」的定义；可检查判据见 §4 |

## 1. 现状与问题

### 1.1 两条 C99 路径与术语

- **旧后端**：`c6c/src/c99.c6`，由 `--emit-c` 选中，消费 `c6c/src/ir.c6` 的 IR（24 字节定长记录，55 个 op）。
- **tcc 形态**：`tcc/c99-gen.c`，需 `-DC6_ENABLE_TCC=ON`，不在默认交付里。
- 需要纠正一处常见混淆：`__c99_r[8]`、`__c99_frm.f`、`__c99_init()` 是 **tcc 形态**的产物（见 `docs/reference/c99-backend.md` 与 `tcc/c99-gen.c` 文件头）。c6c 的 `--emit-c` 实际用 `R(i)` 宏、`FR[]`、`D[]`、`c6c_init_data()`，机制不同但同样低层。

### 1.2 旧 `--emit-c` 的具体机制（为什么不可读、为什么大）

`c6c/src/c99.c6` 的口径是「与 native 后端逐条对齐」：虚拟寄存器一律 64 位、浮点走位模式、聚合按地址传、调用约定是全部 64 位整数参数。由此产生以下输出特征：

| 机制 | 代码位置 | 输出后果 |
|---|---|---|
| vreg 落帧槽 | `c99_prologue()`：`#define R(i) (*(uint64_t*)(rbp - 16 * (long)(i) - 16))` | 每条 IR 一行 `R(n) = ...;`；没有源码变量名 |
| 字节帧 | `c99_emit_fn()`：`unsigned char FR[n]; unsigned char *rbp = FR + n; memset(FR, 0, sizeof FR);` | 每个函数一个字节数组 + 清零；参数用 `c6_st8(rbp + (int)-16, p0)` 落槽，读参数是 `c6_ld4s((void*)R(2))` |
| 符号改名/去重 | `c99_sym()` 加 `s_` 前缀、非标识符字符换 `_`；`C99_SEEN_NAMES`（32768×256）按名字去重 | 用户函数叫 `s_add`、`s_main`；模块前缀变成 `s_foo__bar`；函数原型统一 `uint64_t s_NAME(uint64_t, ...);` |
| 调用点强转 | `c99_emit_fn()` 的 `IR_CALL` 分支：`((uint64_t(*)(uint64_t, ...))s_add)(...)` | 每处调用都是函数指针强转，不是普通调用 |
| 数据段字节化 | `parse_data.c6` 的 `c99_emit_data()`：`static unsigned char D[N];`（最小 8 MiB），每 500 字节拆一个 `c6c_init_data_k()`，逐字节 `D[i] = v;` | 字符串/表全部变成字节数组和几千行赋值；重定位在 `c6c_init_data()` 里 `c6_st8(D + off, ...)` |
| 运行时/序言整份内联 | `c99_prologue()` 发 15 个 `__c6_co_*` 原型、浮点/读写助手、`c6_alloca_buf[4u << 20]`；`c99_blobs()` 发 16 个 `__asm__` 汇编跳板；默认 `--emit-c` 还把 `lib/rt.c6` 编进同一 TU | 十行程序也带完整运行时、汇编跳板和全部 helper |
| 临时流与前向声明 | `pa_setup()` 建 `C99_FNOUT`（`out.c.fn`），`pa_finish()` 先写 `uint64_t` 原型再拷函数体、数据与 `main` 包装 | 输出是「声明块 + 函数体 + 数据初始化 + main」的机械拼装 |

**实测基线**（构建命令：`cmake -S . -B build -DC6_ENABLE_TCC=OFF -DBUILD_TESTING=OFF && cmake --build build --target c6c -j 8`，产物 `c6c/build/c6c`；`cc` 为宿主 gcc；数字为写作时实测，仅作现状证据）：

| 源文件 | 源 B/L | 旧 `--emit-c`（单文件，含运行时）B/L | 去空白 B | `-c --emit-c`（逐 TU，不含运行时）B/L |
|---|---:|---:|---:|---:|
| `/tmp/sample.c6`（10 行小例子） | 169 / 10 | 1,203,016 / 38,522 | 1,001,180 | 8,286 / 187 |
| `tests/defer.c6` | 6,347 / 258 | 1,281,148 / 41,600 | 1,063,492 | 77,259 / 3,170 |
| `tests/slice.c6` | 5,834 / 200 | 1,304,433 / 42,280 | 1,082,823 | 100,281 / 3,850 |
| `tests/foreach.c6` | 7,216 / 287 | 1,306,644 / 42,409 | 1,084,566 | 编译失败（`-c` 不带运行时，缺 `__c6_co_wait`） |
| `tests/fstr.c6` | 11,519 / 336 | 1,393,456 / 45,398 | 1,155,505 | 编译失败（缺 `__c6_str_len`） |
| `tests/err.c6` | 12,101 / 429 | 1,343,341 / 43,961 | 1,113,782 | 132,032 / 5,435 |
| `examples/slice_demo.c6` | 2,376 / 73 | 1,221,471 / 39,085 | 1,016,453 | 26,267 / 756 |
| `c6c/tests/c/arith_conv.c` | 1,325 / 34 | 1,210,815 / 38,770 | 1,007,528 | — |
| `c6c/tests/c/array_index.c` | 198 / 9 | 1,204,235 / 38,560 | 1,002,193 | — |
| `c6c/tests/c/struct_return.c` | 3,746 / 163 | 1,228,994 / 39,313 | 1,022,849 | — |

小例子输出里还能数到：999 处 `uint64_t s_` 原型/定义、26,800 处 `R(`、834 行 `D[...]` 初始化；用户函数 `s_add` 在 37,606 行、`s_main` 在 37,625 行，用户代码只占约 53 行（其余约 99.9% 是序言/运行时/声明/数据）。严格编译：`cc -std=c99 -pedantic -Wall -Wextra -c /tmp/sample.c` 有 0 error 但 1,096 条 warning（主要是 `-Wunused-label`），加 `-Werror` 直接失败；所以现有 `c6c/tests/c99-diff.sh` 用 `$CC -w -O1` 绕过告警。

### 1.3 其他现状

- `--emit-c -o <dir>/` **一次只接受一个输入**：`c6c/src/main.c6` 对 `out_is_dir && O.nfiles > 1` 报 `-o 给目录一次只编一个源文件（多个输入请分别调用）`（退出 2）。多输入 per-TU 目前由 `--emit-ctu -o <dir>/` 支持（`c6c/tests/ctu/run.sh` 同时传 `a.c6 b.c6`）。
- `--emit-ctu`（`c6c/src/ctu.c6`）是**按预处理后 token 流**的 per-TU C：真 C ABI、不要求 `main`、不带 `lib/rt.c6`，但对 c6 扩展（`fn`/`let`/`defer`/切片/泛型/async）原样落到输出，由目标 cc 报错；它只服务纯 C 的交叉编译（rtos-c6）。
- `--ub` / `-fub` 目前不是 c6c 原生检查：`c6c/src/main.c6` 的 `c6c_run_ub()` 用 `fork`/`execvp` 转交 `stdub`，候选顺序 `$C6_STDUB` → `build/stdub` → `stdub` → 与 c6c 同目录的 `stdub`（`c6c/docs` 的缺口清单见 `docs/design/c6c-gap-fixes.md` 阶段 4）。
- `std/analysis/parse.c6` 是「够 UB 检查用」的简化解析器：`Program` 有 `nerr`、`errl[32]`、`errc[32]`、`imports[64]`；宏、函数字面量、`interface`、`async` 等直接跳过并记入 `nerr`。它不能直接当完整编译器前端。
- `std/analysis/ast.c6` 正在新增（写作时本 worktree 里尚未出现，本设计定义其契约）；`docs/design/c6c-ub-check-design.md` 由并行设计产出，本文阶段 C 写作「见 c6c UB 检查设计」。

## 2. 总体架构与模块分工

### 2.1 数据流

```
c6 源码（.c6 / .c，预处理与 #include 保留）
   │  std.analysis.lex   （流式分词，纯值 Lexer）
   ▼
std.analysis.parse        （递归下降，产出语法 AST）
   │
   ▼
std.analysis.ast          （AstProgram / AstUnit，Arena，节点带 line/col/text）
   │
   ├─► std.analysis.sema（符号/类型/常量/模块/泛型/降级；语义结果另存，不写回 AST）
   │        ├─► std.analysis.ub（15 类 UB 检查，供 stdub / c6c --ub）
   │        └─► std.analysis.emitc（C99 发射器）
   │                 ├─ 默认：每个 AstUnit → 一份 .c（+ 模块 .h）
   │                 ├─ 可选：--single-c 合并全部 unit → 一份 .c
   │                 └─ 共享运行时：c6rt.h + c6rt.c（按需）
   ▼
C99 源码 ──► 宿主 cc（-std=c99 -pedantic -Wall -Wextra）──► 目标码/可执行文件
```

### 2.2 放 std 还是放 c6c/独立工具

| 位置 | 放什么 | 为什么 |
|---|---|---|
| `std/analysis/lex.c6` | 现有流式分词器（保持） | 零分配、可回溯，已被 parse/ub 复用 |
| `std/analysis/ast.c6` | AST 节点/构造器/`AstUnit`/`AstProgram`/`ast_dump` | 纯 c6 标准库模块，c6 程序、stdub、c6c99 都能 `import` |
| `std/analysis/parse.c6` | 解析器；阶段 B 改为产出 `ast`（保留兼容包装） | 语法只有一份；UB 与发射器共用 |
| `std/analysis/sema.c6`（新） | 符号解析、类型表、常量折叠、模块/泛型/降级 | 把「语义」从发射器里拆出来，UB 也可复用类型/常量信息 |
| `std/analysis/emitc.c6`（新） | AST→可读 C99 发射器（含格式化、优先级、头文件生成） | 可独立测试；不依赖 c6c 内部 IR |
| `std/analysis/ub.c6` | 15 类检查；阶段 B 改为消费 `ast` | 现有 `ub_open/ub_run/ub_findings` 接口与 `stdub` CLI 不变 |
| `c6c/src/*` | 旧 `--emit-c`、`--emit-ctu`、链接/驱动；新增 `--emit-c99` 入口 shim | c6c 是 C99 单 TU，不 `import std`；旧后端保持基线 |
| `tools/c6c99.c6`（新，或 `examples/c6c99.c6` 起步） | 新发射器的独立 CLI，`import std.analysis.*` | 用 c6c/tcc 编成 `c6c99` 二进制；实现迭代不碰自举链 |

### 2.3 c6c 如何集成（推荐方案与理由）

**推荐：先独立工具 `c6c99`，c6c 用 `--emit-c99` 做转交入口。**

1. `c6c99` 用 c6 写（`import std.analysis.lex/parse/ast/sema/emitc`），由 c6c（native）或 tcc 形态构建成独立可执行文件。CLI 接受 `.c6`/`.c` 输入、`-o`、`--single-c`、`-I/-D/-U`、`--check` 等（见 §6）。
2. c6c 新增 `--emit-c99`：在 `parse_args` 阶段识别后，走与 `c6c_run_ub()` 相同的 `fork`/`exec` 转交路径调用 `c6c99`（候选可用 `$C6_C99` → `build/c6c99` → `<c6c 同目录>/c6c99`），参数原样传递、退出码照抄。这样：
   - c6c 不需要改单 TU C99 构建，也不破坏 `selfhost` fixpoint；
   - `--emit-c` / `--emit-ctu` 行为零变化；
   - `c6c99` 可以独立发布/测试，CI 也能直接跑。
3. 长期如果确实需要 c6c 自带可读 C 输出（例如自举产物直接给人读），再把 `emitc` 的算法移植进 `c6c/src/`（C99 兼容子集），或继续由 c6c 调 `c6c99`；**不要把 `std` 模块塞进 c6c**。

**不推荐**一开始就在 c6c 里建完整 AST：`c6c/docs/design.md` 明确「不建表达式 AST、不驻留 IR」且内存预算 ≤500 B/行；为可读输出引入 AST 会改变 c6c 的性能/自举模型。独立工具可以承受 AST 的内存与时间开销。

## 3. AST 契约

### 3.1 `std/analysis/ast.c6` 必须提供什么

- **分配**：全部节点来自调用方 `Arena`（`std.core.mem` 的 `Arena`），零堆分配、零释放；指针在 Arena 生命周期内稳定。
- **O(1) 追加**：`AstUnit`/`AstProgram` 维护尾指针（`tail`），`ast_unit_add_decl()`/`ast_add_child()` 是常数时间；不按 token/节点做二次线性扫描。
- **节点覆盖**（语法层）：

| 类别 | 必须覆盖的节点（c6 + C99 子集） |
|---|---|
| 文件/模块 | `module`、`import`、`interface`、`test "描述" { ... }`、c6 角色宏定义（`expr`/`stmt`/`ident`/`type`）、顶层声明、预处理指令节点（`#include`/`#define`/`#if`/`#pragma` 原文，供原样重发） |
| 声明 | `typedef`、`struct`/`union`/`enum`（tag、字段、位域、体内成员函数）、全局变量、函数声明/定义、`extern`/`static`/`inline`、`T!error` 返回、泛型模板 `struct V@T`、`struct Buf@(T, int N)`、`|T|` 函数/typedef 模板、`async` 函数 |
| 类型 | 基本类型（含 `bf16`）、指针、数组、切片 `T[:]`、元组 `(T1, T2)`、函数类型/函数指针、托管引用 `@T`/`shared`/`weak`/`own`、`T!error`、泛型应用 `Vect@int`、`closure RET (P...)`、`typeof`、`_Alignof`/`sizeof` |
| 表达式 | 字面量（整数/浮点/字符/字符串/`f"..."`/`@f"..."`）、标识符、一元/二元/赋值/条件/逗号、调用、下标、区间下标 `a[lo:hi]`、成员 `.`/`->`、强转、复合字面量、初始化列表、前后缀自增、`sizeof`、`new T`、`move()`、`try`/`catch`、`await`、`co`/`spawn` 表达式、`err()`/`iserr()`、函数字面量/`closure` 字面量 |
| 语句 | 块、声明、表达式语句、`if`/`else`、`while`、`do`、`for`、`switch`/`case`/`default`、`return`/`break`/`continue`/`goto`/标签、`defer`/`errdefer`、`try`/`catch`、`foreach`、`err(id, msg)`、`task t = f()`、元组解构 `(int q, int r) = f()` |
| 位置/原文 | 每个节点：`kind`、`line`、`col`、`Str text`（源码切片，诊断和 `/* file:line */` 用）、`Str name`（标识符/字段名）；子节点与兄弟链指针 |

- **Unit 边界**：`AstUnit` 保留 `Str path`、`Str module`、`imports`（名字列表）、顶层声明链、源码视图、预处理指令链；`AstProgram` 串起多个 `AstUnit`（`units` + `nunits`）。一个 `.c6` 文件对应一个 unit，`--single-c` 不改变 unit 边界，只在发射时合并。
- **错误记账**：`AstUnit`/`AstProgram` 带 `nerr`、`errl[32]`、`errc[32]`、`nerrl`（与现有 `parse.c6` 的 `Program` 同口径），`nerr` 含词法错误；`ast_errors()` 返回总数。**`nerr > 0` 表示「这块没检查」**：`ub` 据此报未检查区域，发射器默认拒绝产出（退出 1），绝不把没看懂的源码悄悄发成 C。
- **构造器与稳定 dump**：`ast_program_new`/`ast_unit_new`/`ast_node_new`/各类 `ast_new_*` 构造器；`ast_kind_name(kind)` 返回稳定字符串；`ast_dump(AstProgram *, StrBuf *)` 按「unit 顺序 → 前序节点」输出 `kind line:col text`，不含地址/时间/指针值，同一输入两次运行逐字节相同，供 golden 测试。
- **不承载类型检查结果**：节点里的字面量只保存词法值（如 `ival`/`is_unsigned`/`bits`）和原文；不存解析后的 `Type *`、符号表绑定、折叠结果、隐式转换、方法解析结果。

### 3.2 AST 之上还需要的语义信息（独立层）

| 语义能力 | 内容 | 谁用 |
|---|---|---|
| 符号解析 | 作用域链、局部/参数/全局/函数/typedef/tag/枚举常量、模块前缀 `mod__`、方法按接收者解析、`import` 与 `mod.member` | emitc、ub |
| 类型求值 | 类型表（大小/对齐/有符号/元素/字段布局/位域）、整型提升与转换、切片/元组/泛型实例类型、`T!error` 合法返回类型（C9） | emitc、ub |
| 常量折叠 | 数组长度、`case` 标签、位域宽度、枚举值、`sizeof`/`_Alignof`、`try` 常量条件、`f".."` 段数 | emitc、ub |
| 模块/import | 按 `grammar.md §2.1` 的路径规则解析 `a/b.c6`（或 `.c6i`），检查 `module` 声明与路径一致，处理循环依赖 | emitc、ub |
| 泛型单态化 | 模板收集、实例化、mangle（`Vect_int`、`Buf_int_4`、负值 `m4`）、实例去重、体内成员函数 | emitc |
| 降级 | 方法/接口 vtable、`defer`/`errdefer` 清理点、闭包 env、`async` 状态机、`foreach` 隐藏槽、`f".."` 构造器、`@T` GC 描述符 | emitc |
| 名称 | 源码名 → C 名的确定性映射（保留原名；冲突/关键字/保留前缀改名）、模块前缀 | emitc |
| 错误 ABI | `T!error` 哨兵、错误槽 `struct __tcc_error { int id; const char *msg; }`、`err()`/`iserr()`/`try`/`catch` 展开 | emitc、runtime |

## 4. 人类可读 C99 输出准则

### 4.1 准则

1. **保留源码标识符**：局部、形参、字段、结构体/枚举 tag、函数名尽量原样输出。模块符号按 c6 规则带 `mod__` 前缀（`grammar.md §2.1`）。只有以下情况确定性改名（按源码出现顺序，不看地址/哈希）：
   - 与 C 关键字/标准库保留名冲突：追加 `_`；
   - 与运行时保留前缀 `c6_`/`__c6_`/`__tcc_` 冲突：加 `c6u_` 前缀；
   - 同一作用域重名：`name_2`、`name_3`…；跨 TU 由模块前缀消歧。
2. **真实 C 类型与聚合**：`struct Point`/`enum Color`/`typedef` 原样；c6 裸 tag 类型名落成 `typedef struct Point Point;` 或统一写 `struct Point`（二选一并全局一致）；切片落成 `struct c6_slice_T { T *data; size_t len; }`（布局按 `grammar.md §3.3`）；元组落成 `struct c6_tuple_N { T0 __c6_t0; ... }`；`bf16` 落成 2 字节存储 + helper；`T!error` 落成普通返回类型 + 错误槽。
3. **结构化控制流**：`if/else`、`while`、`do`、`for`、`switch/case/default`、`break/continue/return` 直接输出；`goto` 只用于确实需要的降级（`defer` 清理派发、`err`/`try` 传播、`async` 恢复分发、源码里的 `goto`）。禁止把简单条件发成 `if (c) goto L5; else goto L3;`。
4. **表达式按优先级/结合性最小加括号**：用 C 优先级表打印；子表达式优先级低才加括号，同优先级按结合性判断；有副作用或依赖求值顺序时先落临时变量（保持从左到右、短路语义），不做重排/常量折叠改变可观察行为。
5. **局部变量替代 vreg**：每个源码变量/临时量一个 C 局部（`int total;`），编译器临时量用 `c6_tmp_<n>`；地址被取的变量就是真变量/结构体字段；VLA 用 C99 VLA 或 `alloca`（需运行时）；不出现 `FR[]`、`rbp`、`R(i)`、`memset(FR,0,...)`。
6. **数据用 C 初始化器**：字符串 → 字符串字面量；表/结构体 → `static const ... = { ... };`；函数指针 → `&f`/`f`；重定位在 C 常量表达式能表达时直接写 `&g + 2`；只有非常量动态初始化才发一个可读的 `c6_init_<name>()`。不出现 `D[i] = byte;` 字节数组。
7. **注释与行号**：每个函数/语句块前发 `/* path:line */`（默认）；需要调试时 `--c99-line-markers` 额外发 `#line line "path"`；不编造注释，源码注释保留留到后续阶段（`lex` 目前跳过注释）。
8. **运行时不内联膨胀**：公共声明在 `c6rt.h`，实现只在 `c6rt.c`（或静态库）出现一次；只有用到的特性才发对应 helper（不用 `async` 就不发 `__c6_co_*`，不用线程就不发 16 个汇编跳板）；`--c99-runtime=inline|shared|none` 控制。
9. **稳定格式**：4 空格缩进、函数间空行、按源码顺序输出（单文件按依赖拓扑排序，同级按命令行顺序），不写时间/地址/临时文件名，同一输入两次输出逐字节相同。

### 4.2 可检查的可读性判据

| 编号 | 判据（可脚本检查） |
|---|---|
| R1 | 对纯 C 子集语料，生成 C 中 `grep -E '\bR\(|FR\[|D\[[0-9]+\]|c6_(ld\|st\|narrow)|__asm__|__c6_co_'` 命中数为 0（未用 c6 扩展时） |
| R2 | 源码级标识符保留率：对每个不冲突的局部/形参/字段/函数名，输出中按原样出现；`s_` 前缀只允许出现在 `extern`/ABI 兼容符号上 |
| R3 | 控制流形状：非清理路径的 `goto` 数 ≤ 源码 `goto` 数；源码的 `if/while/for/switch` 在输出中各有对应结构，不出现纯数字标签 `L<digits>:` |
| R4 | 体积：纯 C 子集逐 TU 输出总字节 ≤ 2× 源码字节（含必要声明头）；去空白字节 ≤ 2× 源码去空白字节；运行时副本数 = 0（shared 模式） |
| R5 | 严格编译：`cc -std=c99 -pedantic -Wall -Wextra -Werror -c` 全部输出 0 warning 0 error |

## 5. 体积目标与度量

### 5.1 指标

- 总字节数（`wc -c`）、总行数（`wc -l`）、去空白字节数（`tr -d '[:space:]' | wc -c`）。
- 运行时占比：`/* c6rt:begin */` … `/* c6rt:end */` 之间字节 / 总字节；以及每个 TU 里运行时定义（非声明）的出现次数。
- 重复副本数：同一运行时符号在输出树中定义的次数（目标 1 或 0，取决于 shared/inline）。
- 严格编译告警数、native vs C99 行为差异数。

### 5.2 目标（阶段 D/E 验收口径）

| 语料 | 目标 |
|---|---|
| 纯 C 子集（`c6c/tests/c/*.c` 中可运行、非 compile-only/native-only） | 逐 TU 输出总字节 ≤ 2× 源码；去空白 ≤ 2× 源码；严格编译 0 warning；native vs 新 C99 stdout+退出码全等 |
| 固定 c6 语料（`tests/defer.c6`、`slice.c6`、`foreach.c6`、`fstr.c6`、`err.c6`、`examples/slice_demo.c6`，基线见 §1.2） | 同等功能下新单文件总字节 ≤ 旧 `--emit-c` 的 10%（即下降 ≥90%），行数 ≤ 10%；阶段 E 后进一步收紧到 ≤ 5% 或绝对值 ≤ 2× 源码 + 共享运行时 |
| 运行时 | `c6rt.h`/`c6rt.c` 只一份；每 TU `.c` 不含运行时函数定义（shared 模式）；`async`/线程未用时 0 个协程/汇编跳板符号 |
| 数据 | 0 行 `D[i] = ...`；字符串/表用 C 初始化器；数据段字节数不进入输出 |
| 自举/回归 | 旧 `c99test`、`ctutest`、`selfhost` 仍全绿（阶段 F） |

### 5.3 测量脚本思路

新增 `tests/measure-c99-size.sh`（或 `tools/measure-c99-size.sh`）：

1. 输入语料目录（默认 `c6c/tests/c`、`tests/*.c6`、`tests/c6ext/*.c6`、`examples/*.c6` 的可运行子集）。
2. 对每个文件分别用旧 `c6c --emit-c -o /tmp/old.c` 和新 `c6c99`（逐文件/单文件）生成，记录 `wc -c`、`wc -l`、去空白字节、运行时区间字节、运行时定义符号数（按 `c6rt:` 标记或符号表 `nm`）。
3. 汇总为 TSV + 总计行，输出下降百分比；同时用 `cc -std=c99 -pedantic -Wall -Wextra -Werror -c` 编一遍并统计 warning，再与 native 运行结果比对（stdout+退出码）。
4. 阈值写进脚本参数（例如 `--max-ratio 2.0`、`--min-reduction 0.9`），不达标退出 1，供 CI 门禁使用。

### 5.4 性能门禁（c6c99）

与体积测量并行，新后端另有独立的性能门禁：语料 `c6c/bench/c99/*.c6`（纯 C
子集、无 c6 扩展、确定性校验和），脚本 `c6c/bench/c99perf.py`，阈值
`c6c/bench/c99-thresholds.json`，CMake target `c99perf`（只进
`check-all-perf` 与 CTest `perf` 标签）。它把 §4.2 的 R1/R5、§5.2 的纯 C
子集体积目标与「生成 C 用 `-O2` 编译后运行不慢于原生 1.5 倍」的耗时目标
一起卡住；口径、指标定义与调阈值/加 bench 方法见
[reference/c99-backend.md](../reference/c99-backend.md) 的「新 C99 后端（c6c99）性能门禁」一节。

## 6. 输出布局与 CLI 草案

### 6.1 默认：一源文件一 `.c`（`--emit-c99`）

- 每个输入 `.c6`（或 `.c`）对应一个 `.c`；不要求 `main`（模块/库可单独出）；有 `main` 就留在它自己的 TU。
- `-o <dir>`（`dir` 必须是已存在目录，结尾带 `/` 或本身是目录；不自动创建根目录，延续 `out-flag.sh` 的口径）：
  - 有 `module a.b;`：输出 `<dir>/a/b.c`（模块名就是路径，`grammar.md §2.1`）；
  - 无 `module`：保留输入相对路径，`foo/bar.c6 -> <dir>/foo/bar.c`；绝对路径/越出 cwd 的输入用 `<dir>/<basename>.c`；
  - 多输入各自映射；映射冲突（两个输入同一输出路径）→ 退出 2 并报出两个输入；`<dir>` 下缺失的子目录按映射创建（根目录本身必须存在）。
- `-o out.c` 且只有一个输入：写 `out.c`；多个输入 + `-o out.c` 且没有 `--single-c` → 退出 2（提示用 `-o <dir>/` 或 `--single-c`）。
- 不给 `-o`：按 `--emit-ctu` 的口径写当前目录 `<basename>.c`；多输入冲突报错。
- 头文件策略：
  - `c6rt.h`：运行时 ABI、类型/宏、helper 原型（只有声明）；
  - `<module path>.h`（无模块用 `<base>.h`）：该 unit 导出的 struct/union/enum/typedef、函数原型、全局 `extern`；`static` 与内部 helper 不导出；被 `import` 的模块头由 `.c` 直接 `#include`；
  - `c6rt.c`（或 `libc6rt.a`）：运行时实现，只编一次，按需链接；
  - 可选 `--emit-c99-header=DIR` 指定头目录，默认与 `.c` 同目录。

### 6.2 单文件模式（`--single-c`）

- 只和 `--emit-c99` 连用；把所有输入 unit + 需要的运行时合并成一份 `.c`。
- `-o out.c` 写单文件；不给 `-o` 默认 `a.c`；`-o <dir>/` → 退出 2（单文件模式不能给目录）。
- 合并顺序：按模块依赖拓扑序（被依赖者在前），同层按命令行顺序；所有跨 unit 声明先发（或按拓扑顺序自然可见），无重复定义。
- 入口 `main`：所有输入中至多一个 `main`；多个 `main` → 退出 1（语义冲突）；没有 `main` 允许（产出可被别的 C 链接的翻译单元）。
- `static`：源码 `static` 保持 `static`（同文件内唯一；跨文件同名冲突按 §4.1 改名）；模块私有 helper 若只在单文件内用可保持 `static`。
- 跨文件符号：单文件模式不需要头文件；需要导出的符号在文件顶部发前向声明/typedef；`extern` 声明保留。
- `-test`：MVP 只在 `--single-c` 下支持（合成测试运行器 `main` 替换用户 `main`，与现有 `-test` 口径一致）；逐文件模式 `-test` 先报退出 2，后续可发单独 runner 文件。

### 6.3 CLI 选项草案

| 选项 | 适用 | 含义 |
|---|---|---|
| `--emit-c99` | 新后端 | 选可读 C99 发射器；默认逐文件输出；与旧 `--emit-c`/`--emit-ctu` 互斥（同时给报退出 2） |
| `--single-c`（别名 `--emit-c99-single`） | 仅 `--emit-c99` | 合并成单文件；与 `-o <dir>/` 互斥 |
| `-o FILE\|DIR` | 两者 | 见 §6.1/§6.2 路径规则 |
| `--c99-runtime=shared\|inline\|none` | 新后端 | 默认 `shared`（`c6rt.h`+`c6rt.c`）；`inline` 把所需运行时放进单文件；`none` 不发运行时（纯 C 子集/`-nostdlib`/自带 runtime） |
| `--c99-line-markers` | 新后端 | 额外发 `#line N "path"`（默认只发 `/* path:line */`） |
| `--dump-ast` | 新后端 | 打印稳定 `ast_dump` 后退出（调试/测试） |
| `-I DIR` / `-D` / `-U` | 新后端 | 传给预处理/模块查找 |
| `-fsyntax-only` / `--check` | 新后端 | 只解析+语义检查，不写 `.c` |
| `--emit-c99` 的 `--ub`? | 不新增 | UB 仍用 `c6c --ub`/`stdub`；后续可让 `c6c99 --ub` 复用同一 AST |

### 6.4 退出码与错误场景

| 码 | 场景 |
|---|---|
| 0 | 成功（`--check` 干净；`--dump-ast` 成功） |
| 1 | 源码/语义/发射错误：`nerr > 0`（有没看懂的构造，默认拒绝产出）、语义错误、单文件多个 `main`、不支持的构造（如无法降级的 computed goto）、写文件失败 |
| 2 | 用法错误：无输入、未知选项、`--emit-c99` 与 `--emit-c`/`--emit-ctu` 同用、`--single-c` 配 `-o <dir>/`、多输入配 `-o out.c` 且无 `--single-c`、`-o` 根目录不存在、输出路径冲突、`--c99-runtime` 取值非法、逐文件模式配 `-test`（MVP） |

诊断统一 `文件:行:列: error: ...`（与 c6c/stdub 一致），输出路径/改名冲突要打印源文件与目标路径。

## 7. c6 语言特性的降级策略

优先级：**D** = MVP 先做；**E** = 阶段 E；**F** = 阶段 F/后做。所有涉及运行时的特性共享 `c6rt.h`/`c6rt.c`，按需链接。

| 特性 | 可读 C99 落法 | 运行时/前置 | 优先级 |
|---|---|---|---|
| 标量/指针/数组/字符串/struct/union/enum/位域 | 直接 C99；`_Alignof` 用 C99 可移植 helper（`offsetof`/`sizeof` 技巧或 `__alignof__` 仅扩展模式）；位域直接用 C 位域；`#pragma pack`/`aligned` 只在源码使用时用编译器扩展并注明，严格 C99 不承诺 | 无 | D |
| 函数/调用/控制流/局部 | 直接 C99；局部变量名保留；表达式按优先级打印 | 无 | D |
| 预处理/`#include`/`#define` | AST 保留指令原文并原样重发；`#define` 交给宿主 C 预处理器；c6 角色宏在解析/语义阶段展开 | 无 | D |
| 宏（`expr/stmt/ident/type`） | 展开后发 C；局部卫生名 `<宏>__<变量>__h<n>` 原样保留；可选在展开点加 `/* macro ... */` | 无 | D/E |
| `test "..." {}` | 默认不输出（或 `#ifdef C6_TESTS`）；`-test` 时生成 `static int __c6_test_N(void)` + runner | 无 | D/E |
| `extern`/C 互操作 | `extern` 声明、`#include`、系统头原样保留；C 符号不改名；`@c` 在当前 grammar/编译器中未定义（已核对），按 `extern` 处理，若未来引入再映射为 C ABI 标注 | 宿主 libc | D |
| 切片 `T[:]` | `struct c6_slice_T { T *data; size_t len; }`；数组→切片 `(c6_slice_T){ a, N }`；`s[i]` 带边界检查（`c6_slice_at` 或内联 `if`），`s[lo:hi]` 用 helper | `c6rt.h` 小 helper | D/E |
| 元组 `(T1,T2)` | `struct c6_tuple_N { T0 __c6_t0; T1 __c6_t1; }`；复合字面量 `(c6_tuple_N){...}`；`t[k]`→字段；解构 → 临时结构体 + 逐字段绑定（`_` 丢弃） | 无 | E |
| 方法/接口 | `T_f(T *self, ...)`；`p->f(a)`→`T_f(p,a)`；`v.f(a)`→`T_f(&v,a)`；接口 → `struct I { void *obj; const struct I_vt *vt; }`；按用到的 `(接口,结构体)` 对生成 `static const struct I_vt` + `static inline` 包装方法；赋值/实参/返回/`(I)c`/`&c` 插入转换；接口方法调用 `((s).vt->m)((s).obj,...)`；支持 `T!error` 接口方法（复用错误槽 runtime）；暂不做短名弱别名（只用 `T_f` 规范名） | 错误槽（可失败接口方法） | D/E（已落地基础形态） |
| 泛型单态化 | 语义层按实参实例化，mangle `Vect_int`/`Buf_int_4`；每个实例是普通 struct/函数；跨 TU 同名去重 | 无 | E |
| `T!error`/`try`/`catch`/`err(id,msg)`/`err()`/`iserr()` | 返回哨兵（整数类 `-1`，聚合/浮点清零，C9）；`try` 检查并传播；`catch e` 取错误槽并执行块；`err()` 存槽；清理体里 `iserr()`/`err()` 展开为帧局部量/只读槽；错误槽 `struct __tcc_error { int id; const char *msg; }` | `c6rt` 错误槽 helper | E |
| `defer`/`errdefer` | 编译期清理点；直线块尾内联清理，早退/`break`/`goto` 走 `c6_cleanup_N` 标签（或 `switch` 派发）；LIFO、深度过滤、128 点上限（C101）；`iserr()` 尽量折成 0/1 | 与 `try`/GC 共用清理链 | E |
| 函数字面量/闭包 | `closure RET(P...)` → `void *`（单指针）；无捕获/捕获字面量 → `struct c6_cenv_N { struct c6_closig_N head; Cap cap; ... }` + `c6_fn_N` + `c6_clos_new` 堆拷贝；调用 `((struct c6_closig_N *)(f))->code(f, args)`；支持标量/结构体/切片捕获与状态副本、返回闭包、`defer`、struct 返回；函数指针→闭包按签名生成 `struct c6_cwrap_N` + `static inline` 跳板；数组捕获只支持 `sizeof(a)`；变参/可失败闭包、托管捕获、嵌套闭包、非 `sizeof` 数组捕获显式 `em_todo` 报未支持 | `stdlib.h`/`string.h`（`malloc`/`memcpy` 的 `c6_clos_new`） | E（已落地基础形态） |
| `@T` 托管引用/GC | `@T` 就是 `T *`；`new T`→`c6_gc_new(size,1,&desc,0)`；赋值/出作用域→`c6_gc_store`/`c6_gc_release`；`own/weak/shared` 走对应模式；结构体发 `static const c6_type_desc` 字段表；编译期环检查沿用 | `c6rt` GC + 描述符 | F |
| `f"..."`/`@f"..."` | `f"..."`→借用 `const char *`：按段 `c6_fmt_begin`/`c6_fmt_i64`/`c6_fmt_s`/`c6_fmt_end`，每段求值一次从左到右；`@f"..."`→`@char` 托管对象；非常量初始化式 | `c6rt` 格式化 helper | E/F |
| `foreach` | 数组/切片：隐藏 `{data,len}` 槽 + `for (size_t i=0; i<len; i++)`；区间：隐藏上下界 + `for (T i=lo; i<hi; i++)`；迭代器：`while (has(&it)) { E v = next(&it); ... }`；`break/continue` 自然映射 | 无（迭代器需方法） | E |
| `async`/`await`/`co`/`spawn`/`task`/`thread` | `async` 函数 → `struct NAME_task { struct c6_task head; T val; P0 p0; ... }` + 状态机函数（`switch`/标签恢复）；`await`→挂起/恢复；`co f()`→launch；`task t=f()`→句柄+清理；`spawn f()`→线程跳板+参数块；`thread h`→join/done/value | `c6rt` 协程/线程运行时（`__c6_co_*`、`__tcc_th_*`） | F |
| 宏展开（`#define` 与 c6 宏的区别） | `#define` 保留；c6 角色宏在解析阶段展开（`grammar.md §6`），不发宏定义 | 无 | D/E |
| 对齐/位域/`bf16` | 位域直接 C；对齐用 C99 helper 或扩展；`bf16` 用 `uint16_t` + RNE helper（2 字节、对齐 2） | `c6rt` bf16 helper | E/F |
| `__thread`/TLS | 目标 C99 无 `_Thread_local`（C11）；用 `__thread` 扩展或 `c6_tls_*` 运行时；无扩展时明确报错 | `c6rt` TLS | F |
| 内联汇编/计算 goto | 内联汇编原样 `__asm__`（非严格 C99，单独开关/降级到旧后端）；`&&label`/`goto *` C99 无法表达，MVP 报错或回退旧后端 | — | F |

## 8. 分阶段里程碑与验收

### 阶段 A：新 AST 模块（`std/analysis/ast.c6` + 测试）

- 交付：`std/analysis/ast.c6`（`AstProgram`/`AstUnit`/节点/构造器/`ast_kind_name`/`ast_dump`/`nerr,errl,errc`）；模块自带 `test` 块（构造、O(1) 追加、错误记账、dump 稳定性、覆盖各语法类别）。
- 验收命令：
  ```sh
  cmake --build build --target stdtest
  ctest --test-dir build -R '^stdtest$' --output-on-failure
  ```
- 通过标准：`stdtest` 输出 `std/analysis/ast.c6 ... test(s), 0 failure(s)`，全 std 模块 0 失败；同一输入两次 `ast_dump` 逐字节相同；`nerr/errl/errc` 对坏输入非 0 且位置正确。

### 阶段 B：用 AST 重构 std `parse`/`ub` + `stdub` 回归

- 交付：`parse.c6` 改为产出 `ast`（保留 `parse_program`/`parse_errors` 兼容包装或迁移调用方）；`ub.c6` 消费 `ast`；`examples/stdub.c6` 与 `tests/regression.sh` 的 `std-ub` 构建行补上 `std/analysis/ast.c6` 依赖；15 类检查、`UbOpts`、`ub_open/ub_set_program/ub_run/ub_findings/ub_not_analyzed` 接口不变。
- 验收命令：
  ```sh
  ctest --test-dir build -R '^std-ub$' --output-on-failure
  cmake --build build --target ubcli      # tests/ub-check.sh（8 项）
  cmake --build build --target stdtest
  ```
- 通过标准：`stdub` 演示样例仍是 `9 条（一定 8、可能 1）`，退出码 0/1/2 与 `-q/-W/-S` 行为不变；`ub-check.sh` 全过；`std/analysis/{lex,parse,ub}.c6` 的 test 数不倒退（当前文档基线 28/43/71）；`nerr` 未检查区域统计保留。

### 阶段 C：c6c UB 检查

- 交付：按 **c6c UB 检查设计**（`docs/design/c6c-ub-check-design.md`，由并行设计产出；本文写作时该文件尚未出现）落地 c6c 的 UB 检查：先保持 `--ub`/`-fub` 的转交与退出码兼容，再把 AST/UB 检查以 C99 兼容方式移植进 `c6c/src/`（或由 c6c 调 `c6c99 --ub`/`stdub`，二者行为必须一致）；不产生 `.o`。
- 验收命令：
  ```sh
  cmake --build build --target c6c
  ctest --test-dir build -R '^ubcli$' --output-on-failure
  ./c6c/build/c6c --ub -W <fixture.c6>     # 退出码与 stdub 一致
  ```
- 通过标准：`c6c/tests/ub-check.sh` 8/8；安全样本 rc0、越界样本 rc1 且含 `UB-OOB`、目录递归 rc1、无文件/坏 `C6_STDUB` rc2；`--ub` 不产生 `.o`；c6c 原生路径与 `stdub` 在回归 fixture 上输出/退出码一致。

### 阶段 D：新 C99 发射器 MVP

- 交付：`std/analysis/sema.c6`（最小符号/类型/常量）、`std/analysis/emitc.c6`、`tools/c6c99.c6`；覆盖函数、控制流、标量、指针、struct/union/enum、数组、字符串、调用、`#include`/`#define`、`extern`；支持逐文件（多输入 `-o <dir>/` 路径映射）与 `--single-c`；`c6rt.h`/`c6rt.c` 骨架；CMake target `c6c99`。
- 验收命令：
  ```sh
  cmake --build build --target c6c99
  ./build/c6c99 --emit-c99 -o /tmp/c99out/ c6c/tests/c/arith_conv.c c6c/tests/c/array_index.c c6c/tests/c/struct_return.c
  cc -std=c99 -pedantic -Wall -Wextra -Werror -c /tmp/c99out/*.c
  ./build/c6c99 --emit-c99 --single-c -o /tmp/one.c c6c/tests/c/arith_conv.c
  cc -std=c99 -pedantic -Wall -Wextra -Werror -o /tmp/one /tmp/one.c && /tmp/one
  ```
- 通过标准：选定 C 子集语料逐文件/单文件都能严格 C99 0 warning 编译；输出与 native 的 stdout+退出码逐字节一致；§4.2 的 R1–R5 在纯 C 子集上通过；多输入 `-o <dir>/` 生成路径符合 §6.1（`foo/bar.c6 -> dir/foo/bar.c`）。

### 阶段 E：c6 扩展与 runtime 共享、体积对比

- 交付：切片、元组、方法/接口、泛型单态化、`foreach`、`f".."`、`defer`/`errdefer`、`T!error`/`try`/`catch`、`test` 块（`-test` 单文件）、`bf16`（可选）；共享 `c6rt.h`/`c6rt.c`；`tests/measure-c99-size.sh`；`c6c99test`（新后端差分/严格编译门禁）。
- 当前进度：已完成切片、`foreach`、方法（规范形态）、元组（`struct c6_tuple_<tag>` + 字面量/解构/常量下标）、`defer`/`errdefer`（块尾 LIFO 清理，早退/`return`/`break`/`continue`/`goto` 正确执行，`errdefer` 仅错误路径）、`T!error`/`try`/`err`/`catch`/`iserr`（普通返回类型 + 线程局部错误槽）、f-string/`@f-string`（`c6_fmt_*` helper，逐 part 求值，支持格式说明）、简单 `struct Vec@T` 单态化（按需实例化去重，冲突加 `_gN` 后缀）、接口（两指针胖指针 + 按需静态 vtable/包装方法 + 结构体→接口转换 + 可失败接口方法）、闭包基础形态（`closure RET(params)` 单指针、env 结构体 + 堆拷贝 + 隐藏 env 首参、标量/结构体/切片捕获、函数指针→闭包跳板、推断闭包声明；未支持形态显式 `em_todo` + `nerr`）；`c6rt` 按位掩码按需输出 slice/err/fstr 三组，支持 shared/inline/none；`c99-ext.sh` 扩到 25 项，新增 `tuple`/`defer`/`iface`/`closure` bench。剩余见 §9 末尾「未落地 / 限制」。
- 验收命令：
  ```sh
  cmake --build build --target c6c99test
  ./build/c6c99 --emit-c99 --single-c -o /tmp/ext.c tests/defer.c6 tests/slice.c6
  cc -std=c99 -pedantic -Wall -Wextra -Werror -o /tmp/ext /tmp/ext.c && /tmp/ext
  ./tests/measure-c99-size.sh --min-reduction 0.9 --max-ratio 2.0
  ```
- 通过标准：上述特性在 `tests/*.c6`、`tests/c6ext/*.c6`、`tests/c99/*.c6` 对应语料上与 native 行为一致（`-test` 通过数一致）；严格编译 0 warning；体积达到 §5.2 目标（旧 `--emit-c` 总字节下降 ≥90%，纯 C 子集 ≤2× 源码，运行时副本 0）；`c6rt` 只链接一次。

### 阶段 F：切换/并存策略与回归门禁

- 交付：`c6c --emit-c99` 转交入口（`$C6_C99` 查找、退出码透传）；文档更新（`cli.md`、`c99-backend.md`、`README.md` 索引）；新后端加入 `fast`/`check-all-c6c` 的适当层级（严格全量编译可先放 `check-all-c6c`，避免拖慢 `fast`）；明确 `--emit-c`/`--emit-ctu` 的保留/弃用计划。
- 验收命令：
  ```sh
  cmake --build build --target fast
  cmake --build build --target check-all-c6c
  cmake --build build --target selfhost
  ./c6c/build/c6c --emit-c99 -o /tmp/x.c tests/c6ext/basic.c6
  ```
- 通过标准：`fast`、`check-all-c6c`、`selfhost`（c6c 两遍 fixpoint）全过；旧 `c99test`、`ctutest` 不回归；`c6c --emit-c99` 与直接 `c6c99` 的产物/退出码一致；`--emit-c` 仍可用（至少保留一个发布周期，之后可标 legacy/弃用，`--emit-ctu` 继续服务纯 C 交叉编译）。

## 9. 风险与未决问题

| 风险/未决 | 说明 | 缓解/决策 |
|---|---|---|
| 语义正确性 | 求值顺序、序列点、有符号溢出/UB、整型宽度（c6 `long` 64 位）、别名/strict aliasing、对齐/打包、`volatile`、浮点 NaN/舍入、`bf16`、`-b` 边界检查 | 先按源码顺序和显式临时量发；不做重排；严格编译 + native 差分；对齐/别名问题在阶段 E/F 专项测试 |
| 可读性与正确性冲突 | 最小括号、临时量合并可能改变副作用/短路；`goto` 清理链变复杂 | 有疑问就保留显式临时量与括号；可读性判据 R1–R5 与行为差分同时作为门禁；必要时回退到显式形式 |
| 运行时 ABI | 错误槽、GC 描述符、协程 task 结构、线程跳板、`syscall`/TLS 必须与 `lib/rt.c6`/native 对齐；跨 TU weak 符号/别名 | `c6rt.h` 固定 ABI；先只做纯 C + 错误/切片，GC/协程分阶段；用现有 `tests/abi`、`tests/c99` 做差分 |
| 模块/import 与头文件 | 模块路径映射、重名、循环依赖、`.c6i` 接口、`#include` 与 `import` 双轨、`static` 处理 | 按 `grammar.md §2.1` 映射；输出路径冲突显式报错；头文件由同一 sema 生成；保留 `static`；测试多模块/多输入 |
| 两套前端漂移 | std 的 `lex/parse/ast` 与 c6c 前端对宏、`__C6__`、系统头、诊断可能分叉；现有 `parse.c6` 跳过宏/字面量/interface/async | 语法以 `grammar.md` 为单一事实源；新增 AST 覆盖全部 c6 扩展；差分测试用 c6c native 输出作 oracle；长期考虑共享前端或让 c6c 调 c6c99 |
| 自举/性能 | c6c 是 C99 单 TU（不能 `import std`）；c6c99 由 c6c 编出，AST 比流式 IR 吃内存/时间 | 保持 c6c 旧路径与 fixpoint 不动；c6c99 独立二进制；测量 AST 内存/时间（不进自举预算）；阶段 F 再决定是否移植进 c6c |
| 与 `--emit-c`/`--emit-ctu` 的关系 | 三套 C 输出可能长期并存、维护成本高 | 旧 `--emit-c` 作机器可读 oracle/自举；`--emit-ctu` 作纯 C 交叉编译快路；新 `--emit-c99` 作可读输出主路；阶段 F 定弃用时间表，`--emit-ctu` 在纯 C 场景可继续保留 |
| `@c` 语法 | 当前 `docs/reference/grammar.md` 与 `c6c/src/*.c6` 中没有 `@c` 声明（已检索）；只有 `@T` 托管引用与后缀 `@` 泛型应用 | 暂按 `extern`/C ABI 处理；若后续引入 `@c` 标注，在 AST 增加节点并在 sema 映射，不影响现有设计 |
| C99 严格性 | `_Alignof`（C11）、`_Thread_local`（C11）、`#pragma pack`、`__attribute__`、`__asm__`、`__builtin_*`、computed goto 在 `-std=c99 -pedantic` 下可能告警/不可表达 | 默认输出只用严格 C99；扩展特性走显式开关或运行时 helper；不可降级构造明确报错/回退旧后端 |
| 预处理归属 | AST 是否含 `#if`/`#include` 展开结果、宏与 c6 角色宏的先后顺序（`grammar.md §5.1/§6`） | AST 保留指令原文、c6 宏在解析期展开；`#define` 交给宿主 C 预处理器；阶段 A 先定契约并写 golden 测试 |
| `test` 块与 `-test` | 逐文件模式跨 TU 测试运行器、`test` 块是否进普通输出 | MVP 只支持 `--single-c -test`；普通输出默认省略或 `#ifdef C6_TESTS`；后续加 runner 文件 |
| 运行时打包/许可 | `c6rt.c` 与 `lib/rt.c6` 的关系、静态库/安装路径、freestanding 目标 | 阶段 E 定打包方案；`--c99-runtime=none` 保证裸机/自带 runtime 可用；文档与 `c6c` 安装布局一起评审 |

## 10. 附：事实核对索引

| 事实 | 核对位置（写作时快照） |
|---|---|
| 旧 `--emit-c` 的 vreg/帧/数据机制 | `c6c/src/c99.c6`：`c99_emit_fn()`、`c99_prologue()`（`#define R(i)`）、`c99_sym()`、`C99_SEEN_NAMES`；`c6c/src/parse_data.c6`：`c99_emit_data()`、`pa_finish()` |
| tcc 形态的 `__c99_r`/`__c99_frm`/`__c99_init` | `tcc/c99-gen.c` 文件头与 `c99_prologue` 相关输出；`docs/reference/c99-backend.md` |
| 旧 `--emit-c -o dir/` 单输入限制 | `c6c/src/main.c6`：`out_is_dir && O.nfiles > 1` 分支 |
| `--emit-ctu` per-TU 与多输入 | `c6c/src/ctu.c6` 文件头、`ctu_out_path()`；`c6c/tests/ctu/run.sh` |
| `--ub`/`-fub` 转交 stdub | `c6c/src/main.c6`：`c6c_run_ub()`；`docs/design/c6c-gap-fixes.md` 阶段 4；`docs/reference/cli.md` |
| `std/analysis` 现有 API | `std/analysis/lex.c6`（`lx_open/lx_next`）、`parse.c6`（`parse_program`/`Program.nerr/errl/errc/imports`）、`ub.c6`（`ub_open/ub_run/ub_findings/ub_not_analyzed`）；`docs/ubcheck.md`、`docs/stdlib.md` |
| AST 新模块状态 | 写作时本 worktree 的 `std/analysis/` 只有 `lex.c6/parse.c6/ub.c6`，`ast.c6` 尚未出现；本文 §3 是它的契约 |
| `c6c UB 检查设计` | 写作时本 worktree 的 `docs/design/` 尚无 `c6c-ub-check-design.md`；阶段 C 引用该设计名 |
| c6 语法与降级规则 | `docs/reference/grammar.md` §2.1（模块路径）、§3.2（方法）、§3.3（切片）、§3.4（async）、§3.9（元组）、§3.10（字面量/闭包）、§3.11（泛型）、§4（foreach）、§5.1（f-string）、§6（宏）、§8.1–8.3（GC/defer/err） |
| 构建与回归入口 | `c6c/README.md`、`docs/reference/cli.md`、`cmake/C6CCheck.cmake`（`stdtest`/`c99test`/`ctutest`/`ubcli`/`c99suite`）、`cmake/C6CGate.cmake`（`fast`/`check-all-c6c`） |

## 11. 实现记录（c6c99 CLI 落地）

已落地（2025 起，worktree 实测）：

- **`examples/c6c99.c6`**（CMake target `c6c99`，产物 `c6c/build/c6c99`）：实现
  §6.3 选项 `--emit-c99`（可省略）、`--single-c`/`--emit-c99-single`、`-o FILE|DIR`、
  `-I DIR`、`--line-markers`、`--c99-runtime=shared|inline|none`、`--no-bounds`、
  `--dump-ast`、`--check`、`-h/--help`；未知选项/缺
  参数/无输入/多输入+`-o` 文件/`--single-c`+`-o` 目录/输出路径冲突/`--c99-runtime`
  非法取值 → rc2；
  解析/发射/写文件错误、单文件多个 `main` → rc1；成功 rc0。不产生 `.o`/临时
  文件，所有输入先解析并发射到内存，失败时一个输出都不写。
- **输出布局（§6.1）**：有 `module a.b` → `<dir>/a/b.c`；无 module 保留输入相对
  路径；绝对路径/越出 cwd → `<dir>/<basename>.c`；子目录自动创建；`-o` 根目录
  不存在时 `mkdir -p`（建不了 rc2）；不给 `-o` 逐文件写当前目录 `<basename>.c`，
  单文件模式写 `a.c`。
- **预处理**：有 `#` 行时调用 `std.analysis.pp`；引号 include 按当前文件目录 →
  `-I` 预读进 `PpFiles` 虚拟表，系统头保持 opaque；解析错误用 `pp_locate` 反查
  原文件行号；展开后仍保留的 `#include` 行放到生成 C 顶部。
- **`c6c --emit-c99`**（`c6c/src/main.c6`）：在 `setup_self_dir` 之后、
  `parse_args` 之前识别，`fork/execvp` 原样转交，候选 `C6_C99`（设了只用它）→
  `<c6c 同目录>/c6c99` → `build/c6c99` → `c6c99`，退出码透传，找不到 rc2；
  usage 增加一行；不破坏 `--ub` / 正常编译 / 自举（C99 兼容写法）。
- **门禁**：`cmake/C6CCheck.cmake` 新增 `c6c99` 与 `c99cli`（`c6c/tests/c99-cli.sh`，
  36 项），`c99perf` 挂 `DEPENDS c6c99`；`cmake/C6CGate.cmake` 把 `c99cli` 接入
  `fast` 与 `check-all-c6c`（`c99perf` 仍只在 `check-all-perf`）；
  `cmake/C6CInstall.cmake` 把 `c6c99` 与 c6c 同目录安装。
- **emitc 修正**：对 GCC `-Wparentheses` 会告警的混写优先级组合（如
  `a + b & c`、`a << b + c`、`a & b | c`、`a == b < c`、`a && b || c`）补一对
  括号，保证纯 C 子集在 `-pedantic -Wall -Wextra -Werror` 下 0 warning。
- **一期 c6 扩展（emitc 内自洽，无 sema）**：
  - 切片 `T[:]` → `struct c6_slice_T { T *data; size_t len; }`（元素 tag 复用
    `em_slice_tag`）；数组→切片退化（声明 `int[:] s = a;` 与调用点实参
    `sum(a)` → `sum((struct c6_slice_i32){ a, N })` 复合字面量）；`s[i]` →
    `s.data[c6_slice_at(s.len, i)]`；`s[lo:hi]`（含开边界）→
    `(struct c6_slice_T){ base.data + lo, c6_slice_span(len, lo, hi) }`；切片可作
    形参/返回/成员。
  - `foreach` 数组/切片 → 隐藏下标 + `for (; c6feN < len; c6feN++)`，1/2 个绑定
    分别取值/（下标,值），`_` 跳过；区间 `foreach`（`AST_SF_RANGE`）沿用既有降级。
  - 方法（规范形态：顶层函数首参为接收者）：调用点 `x.m()`/`p->m()` 与定义点统一
    mangle 成 `T_m`；指针接收者 `T_m(p)`、值接收者 `T_m(v)`，值调用补 `&`、指针调
    用值接收者补 `*`。同名不同接收者互不覆盖。
  - 切片运行时：`s[i]`/`s[lo:hi]` 默认发 `c6_slice_at`/`c6_slice_span`；`shared`
    逐文件产物 `#include "c6rt.h"` 且 CLI 向输出根目录写 `c6rt.h` + `c6rt.c`（各
    一次），`inline` 单文件把 `static inline` helper 内联进自包含 `.c`，`none` 不
    发；`--no-bounds` 关闭边界 helper。名字表/作用域在发射两趟内平衡（函数进出入
    push/pop，两趟字节一致）。
- **实测性能门禁**（`python3 c6c/bench/c99perf.py --assert`，本机 gcc）：
  arith/array/branch/calls/structs/slice/foreach/methods/tuple/defer/iface/closure
  单文件 run_ratio 0.05–0.33、emit_ms 1.6–4.8、cc_ms 40–86、size_ratio 1.59–4.03、
  warn 0、forbidden 0；逐文件 size_ratio 1.40–3.88，全部 PASS。
- **门禁（阶段 E 扩展）**：`c6c/tests/c99-ext.sh`（CMake target `c99ext`，已接入
  `fast` / `check-all-c6c`）扩到 25 项：对 `slice`/`foreach`/`methods`/`tuple`/
  `defer`/`fstr`/`gen`/`cleanup`/`iface`/`closure` 做三向差分（native vs 逐文件 vs
  单文件，退出码 + stdout 一致），覆盖接口/闭包跨 TU 逐文件一致、inline
  runtime 内容、泛型实例命名、共享 runtime 按需裁剪（仅 err/fstr 时不带 slice helper）、`--no-bounds`、
  `--c99-runtime=none`、非法取值 rc2，以及闭包未支持构造（可失败/变参/嵌套/
  数组非 sizeof/托管捕获）退出非 0 且不落产物。
- **接口/闭包实现记录（emitc 内自洽，无 sema）**：
  - 接口：`AD_INTERFACE` 扫描登记成员方法名（与普通方法共享 `meth` 集合）并记录
    `AstDecl*`；`em_expr_type`/`em_iface_of_type` 识别接口类型；转换点（变量初始化、
    普通赋值、函数实参、`return`、`(I)c` 强转、`&c`）通过 AST 上下文收集
    `(接口, 结构体)` 对并按需发 `static const struct I_vt c6_vt_I_S` 与
    `static inline` 包装函数；`em_iface_pair_ok` 校验所有接口方法在实现结构体上有
    对应 `fr_struct` 声明，缺失按 `em_todo("interface conversion (missing vtable)")`
    报错；接口方法调用降为 `((s).vt->m)((s).obj, args)`；可失败接口方法直接复用
    `T!error` 错误槽与 `try`/`catch`。
  - 闭包：`AT_CLOSURE` 发 `void *`；两趟扫描收集 `AE_FN_LIT` 及其捕获（作用域表
    `sn_*`，捕获跳过体形参/局部声明/`catch` 绑定）；`em_clos_types` 发
    `struct c6_closig_N`、`struct c6_cwrap_N`（非变参）、`struct c6_cenv_N`；
    `em_closure_def` 发 `static` thunk（首参 `void *c6_env`），`em_wrap_thunk_def`
    发 `static inline` 函数指针跳板；`em_preamble` 在用到闭包时加 `<stdlib.h>` /
    `<string.h>` 与 `c6_clos_new`；`AE_FN_LIT` 发
    `c6_clos_new(sizeof(env), &(env){ { c6_fn_N }, caps... })`；推断声明
    `f = int(){...};` 在 `AS_EXPR` 补成 `void *f = ...;` 并登记类型；所有函数定义
    发 `(void)param;` 抑制严格 `-Wunused-parameter`。
  - 未支持（各分支 `em_todo` + `nerr`，CLI 不写输出）：变参闭包、可失败闭包（含
    `closure int!error(...)` 类型与函数指针转换）、托管/`own`/`weak`/`shared`
    捕获、嵌套闭包、非 `sizeof` 数组捕获、超过 16 个捕获；并在生成 C 前报
    `emitc_finish = -2`。
- **未落地 / 限制**：`sema.c6`（符号/类型/常量/接口 vtable/结构体内联方法）仍未
  做——方法仅支持规范形态（顶层函数 + 点调用糖），`x.m()` 的接收者需可静态判定
  为具名聚合；接口转换依赖 AST 能静态判定源结构体（结构体值/指针）；闭包不支持
  变参、可失败、托管捕获、嵌套闭包与非 `sizeof` 数组捕获；函数
  模板 `|T|`（parse 阶段即拒绝）、嵌套/依赖型复杂泛型与泛型函数、`async`/`await`、
  `@T`/GC、迭代器 `foreach`、嵌套元组类型 `((int,int),int)`、`u[0][1]`/
  `t.__c6_t0` 直接成员名、`try`/`catch` 在 `for` 头等非表达式位置仍按未支持节点报
  `emitc_errors` 并退出 1；数组→切片退化只在「数组名（简单式）」这一形态识别；
  `-test`（单文件测试运行器）、`--ub` 复用 AST 未做；`#define` 展开后不进生成 C
  （宏已展开）；`pp` 不处理 `#include_next`/`__has_include`。
