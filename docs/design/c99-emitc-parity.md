# C99 后端替换失败归因清单 — `c6c --emit-c` → `c6c99`（`std/analysis/emitc.c6`）

生成：2026-12-15。基线：本 worktree `main`，`cmake --build build -j 40` 通过。

> **2026-12-19 现状提示（不改上文日期账）**：本页是切换前的能力差集与对拍历史账，不是现役能力清单。现役 public `c6c --emit-c` 已接通闭包五形状、`async`/`await`/`spawn`/`co`/`task`/`thread`、GC、泛型、完整 `AS_ASM` 原文与 test 块发射/运行；现行限制与全语料门禁见 [c99-backend.md](../reference/c99-backend.md)。

**只读诊断声明**：本文是本次任务唯一新增的文件。`std/analysis/emitc.c6`、`std/analysis/parse.c6`、`c6c/tests/c99-cli.sh`、`c6c/src/c99.c6` 均未改动（`std/analysis/emitc.c6` / `c6c/tests/c99-cli.sh` 由并行任务负责修复）。所有探针（`probe.c6`、`probe2.c6`）与中间产物放在 `/tmp/parity/`，不进仓库。

## 复现口径

三种组合（下表 A/B/C）：

| 组合 | 命令 | 说明 |
|---|---|---|
| A | `c6c99 -I . --c99-runtime=inline --single-c -o out.c tests/<f>.c6` | 单文件 TU + 内联运行时 |
| B | `c6c99 -I . --c99-runtime=inline -o . tests/<f>.c6` | 逐文件 + 内联运行时 |
| C | `c6c99 -I . --c99-runtime=shared -o . tests/<f>.c6` | 逐文件 + 共享 c6rt.c/h |

产物用 `cc -std=c99 -w -c` 编译。三态判定：

- `OK` —— 发射成功且每个 `.c` 都编过；
- `CC_FAIL` —— 发射成功，C 编译失败；
- `EMIT_FAIL` —— `c6c99` 退出非 0（解析错误或 `发射失败：有 N 处未支持构造`）。

判定函数是 CLI 侧的 `emitc_finish` 返回值（`examples/c6c99.c6`），`nerr>0 → -2`。

> **为什么需要探针**：CLI（`examples/c6c99.c6:1112`）只打印「发射失败：有 N 处未支持构造」，把 `em_todo` 缓冲的 C 整个丢掉；解析错误在 `examples/c6c99.c6:789-797` 被折叠成「解析器没认出这个构造」，连 `parse.c6` 里 `ps_err` 记下的真实文本（`prog->first_err`）也不打印。诊断用一个 /tmp 内的补丁版 CLI（把失败时的缓冲 `emitc_program` 再发一次并 `write_file`）+ 一个只打印 `first_err` 与错误位置源码行的探针（`probe2.c6`），才拿到逐构造证据。

## 结论

`tests/*.c6` 共 51 个文件。新后端（c6c99）在 A 组合下 **17 个能发射且能编、9 个发射成功但编不过、25 个发射失败**；B/C 各 16 OK / 10 CC_FAIL / 25 EMIT_FAIL。**B 与 C 在全部 51 个文件上逐个相同** —— `--c99-runtime=inline|shared` 不是变量，差异只来自 `--single-c` vs 逐文件。旧后端（`c6c --emit-c`）是 39 OK / 11 CC_FAIL / 1 EMIT_FAIL，**旧后端也不是全绿**：它失败的 11 个文件几乎全是同一类病（见「旧后端为什么也会失败」）。

35 个失败文件按四类归因（一文件可兼两类，此处取主类）：

| 归因类别 | 数量 | 文件 |
|---|---|---|
| **真没实现**（该构造在 parse/emitc 里就没有对应路径，走 `em_todo` 或解析拒绝） | **22** | async, async_frame, async_highfd, async_state, closure, enum_scope, foreach, foreach_iter, fn_lit, gc, gc_async, gc_drop, gc_return, generic, generic_fn, method, module, task_method, thread, thread_handle, tuple, tuple_async |
| **实现了但有 bug** | **5** | defer_scope, err_ids, slice, try, tuple_error |
| **只缺类型登记（自动 typedef）** | **7** | gc_chain, gc_field, gc_own, gc_thread, gc_type, typename, weak |
| **模式相关**（`--single-c` 能过、逐文件过不了） | **1** | iface_agg（兼有 bug：去重被关掉） |

按规模（小 = 改一处判定 / 中 = 新增一类发射或解析 / 大 = 动运行时 ABI）：

| 规模 | 数量 | 文件 |
|---|---|---|
| 小 | 11 | gc_chain, gc_field, gc_own, gc_thread, gc_type, weak, slice, iface_agg, try, tuple_error, defer_scope |
| 中 | 15 | typename, enum_scope, closure, fn_lit, generic, generic_fn, method, module, tuple, tuple_async, err_ids, foreach_iter, gc, gc_drop, gc_return |
| 大 | 9 | async, async_frame, async_highfd, async_state, gc_async, foreach, task_method, thread, thread_handle |

**三件事必须先说清楚，否则 17 个 OK 会严重误导：**

1. **所有 test 块体被丢弃**。`AD_TEST` 在 `std/analysis/emitc.c6:4967` 只发 `/* test: ... (MVP: test block not emitted) */` 注释。16 个「三组合全 OK」的文件里共 **123 个 test 块体（0 行代码）**；旧后端对同一批文件发出 **353 处 `s_c6test_*` 引用**（约 117 个真函数 + runner）。也就是说：这 17 个「能编」是**浅编译**，行为等价性为 0。
2. **module 名字空间丢了**。新后端把 module 里的符号原样发出（`int32_t twice(int32_t a);`，无前缀），旧后端按 `s_<module>__<name>` 变换（`c6c/src/c99.c6:175` `c99_sym`）。用两个不同 module 各定义一个 `shared_name` 实测：新后端两个 `.o` 链接时报 `multiple definition of 'shared_name'`。grammar §2.1 要求的 `mod__` 前缀在 emitc 里没有对应实现（`emitc.c6:7110-7129` 只发注释）。`module_single.c6`「通过」只因为它单 TU 无冲突。
3. **旧后端不是全绿**，它失败 11 个文件，全部是「引用了本 TU 未定义的符号、但不发前向声明」：`s_tu_boom`（fstr）、`s_tu_tail/s_tu_sum`（slice）、`s_tu_pair_sum`（tuple）、`s_tu_scale`（typename）、`s_tu_add`（thread）、`s_area`（interface）、`s_has/s_next`（foreach_iter）、`s_depth/s_vec_scale`（method）、`s_vat_int/s_vat_long`（generic_fn）、`s_btotal_int_long`（generic）、`s_c6c_clos_thunk_0`（closure）。机制在 `c6c/src/c99.c6:270` `c99_emit_ext_protos` —— 它只给 `c99_ext_add_sym`（`:197`）登记的 **libc/外部符号** 发 `uint64_t nm(uint64_t, ...);` 原型，c6 侧跨 TU 引用的符号不进这张表。这与新后端 `err_ids.c6` 里把 `tu.err_ids.fail_a()` 原样发射是同一类病（跨 TU / module 限定引用），只是发病部位不同。

### 51 行总表

| 文件 | A | B | C | 模式特异 | 归因类别 | 规模 | 一句话 |
|---|---|---|---|---|---|---|---|
| data_zero | OK | OK | OK | — | （通过） | — | ⚠ test 块 4 个全被丢弃 |
| defer | OK | OK | OK | — | （通过） | — | ⚠ test 11 个全被丢弃 |
| defer_iserr | OK | OK | OK | — | （通过） | — | ⚠ test 全被丢弃 |
| defer_reent | OK | OK | OK | — | （通过） | — | ⚠ test 全被丢弃 |
| defer_thread | OK | OK | OK | — | （通过） | — | ⚠ test 3 个全被丢弃 |
| err | OK | OK | OK | — | （通过） | — | ⚠ test 18 个全被丢弃 |
| foreach_head | OK | OK | OK | — | （通过） | — | ⚠ test 9 个全被丢弃 |
| foreach_module | OK | OK | OK | — | （通过） | — | ⚠ test 全被丢弃；module 前缀缺失 |
| fstr | OK | OK | OK | — | （通过） | — | ⚠ test 15 个全被丢弃 |
| generic_scope | OK | OK | OK | — | （通过） | — | ⚠ test 全被丢弃 |
| interface | OK | OK | OK | — | （通过） | — | ⚠ test 11 个全被丢弃（**与用户口径不符，见备注**） |
| macro | OK | OK | OK | — | （通过） | — | ⚠ test 11 个全被丢弃 |
| module_single | OK | OK | OK | — | （通过） | — | ⚠ 无 `mod__` 前缀（单 TU 不显病） |
| struct_copy | OK | OK | OK | — | （通过） | — | ⚠ test 1 个被丢弃 |
| test-block | OK | OK | OK | — | **（通过但有 bug）** | — | 测试框架文件本身：8 个 test 体 0 行代码 |
| tuple_thread | OK | OK | OK | — | （通过） | — | ⚠ test 4 个全被丢弃 |
| iface_agg | OK | CC_FAIL | CC_FAIL | **是** | 模式相关 + 有bug | 小 | 逐文件模式不去重 → `struct P{}` 空重定义 |
| enum_scope | CC_FAIL | CC_FAIL | CC_FAIL | — | 真没实现 | 中 | c6 作用域枚举 → C 裸枚举符同 TU 撞名 |
| gc_chain | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 小 | 无 `typedef struct A1 A1;` |
| gc_field | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 小 | 同上（`Node`） |
| gc_own | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 小 | 同上（`Node`/`Tree`） |
| gc_thread | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 小 | 同上（`Node`） |
| gc_type | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 小 | 同上（`Node`） |
| slice | CC_FAIL | CC_FAIL | CC_FAIL | — | 有bug | 小 | 自动 `c6_slice_Row` 排在用户 `typedef int32_t Row[3]` **之前** |
| typename | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 中 | struct/union/enum 三种 tag 全缺 typedef |
| weak | CC_FAIL | CC_FAIL | CC_FAIL | — | 只缺类型登记 | 小 | 同上（`Node`） |
| async | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×25, await×18, task×6, co×1 |
| async_frame | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×10, await×9, new×2 |
| async_highfd | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×1, await×1 |
| async_state | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×6, await×5, new×1 |
| closure | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `va_arg(ap,int)` 解析不认 |
| defer_scope | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 有bug | 小 | defer 只在函数体顶层作用域实现，嵌套块拒绝 |
| err_ids | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 有bug | 中 | catch 操作数类型未知 + `tu.err_ids.fail_a()` 原样发射 |
| fn_lit | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | 匿名 fn 字面量作语句 + 嵌套函数定义 + va_arg |
| foreach | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | foreach 本体 OK；文件里含 async/await |
| foreach_iter | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | 迭代器 `for` + `new` + async |
| gc | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `new T`（×2）无发射路径 |
| gc_async | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×8, new×5, await×2 |
| gc_drop | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `new`×1 |
| gc_return | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `new`×4 |
| generic | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | 表达式位置泛型实参 `total@(4)(raw)` 不认 |
| generic_fn | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | `vat@T(...)` 函数值泛型应用 + 单态化 |
| method | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `vat@int(&v,0)`（与 generic 同根因） |
| module | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `tu.module.Point p` 多段限定类型名不认 |
| task_method | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×3, await×1 |
| thread | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | async×1, spawn×1 |
| thread_handle | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 大 | `thread T f()` 语句（AS_THREAD） |
| try | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 有bug | 小 | `catch (e)` 带括号绑定解析不认（`catch e` OK） |
| tuple | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 + 有bug | 中 | 元组类型嵌套/指针元素/`_` 解构/标识符开头元组字面量 |
| tuple_async | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 真没实现 | 中 | `(_, int b) = await ...` |
| tuple_error | EMIT_FAIL | EMIT_FAIL | EMIT_FAIL | — | 有bug | 小 | 顶层非 static `struct P!error f(...)` 被当变量声明 |

**与用户口径的两处出入（如实记录）：**
- 「`interface.c6 --single-c` 发射失败、逐文件能发射」**在本基线上不复现**：interface.c6 三组合全 OK。真正模式特异的是 `iface_agg.c6`，且方向相反 —— `--single-c` OK、逐文件 CC_FAIL。可能与用户测的是旧 `--emit-c`（旧后端 interface.c6 确实 CC_FAIL，`s_area` 未声明）或混了这两个文件名。
- 「17/51 能编、26/51 发射成功」与本基线一致（A 组合 17 OK；51−25=26 发射成功）。

## 逐条明细

### 0. 通过组（16 个三组合全 OK + iface_agg 的 A 组合）的等价性 caveat

上表已列。唯一要展开的是 **test 块丢弃**：

| 文件 | 源码 test 块数 | 新后端发出的 test 标记 | 旧后端发出的 `s_c6test_*` 引用 |
|---|---|---|---|
| defer | 11 | 11 条注释（0 代码） | 33 |
| fstr | 15 | 15 | 45 |
| interface | 11 | 11 | 33 |
| foreach_head | 9 | 9 | 27 |
| err | 18 | 18 | 54 |
| macro | 11 | 11 | 33 |
| 其余 11 个 | … | 每个源块 1 条注释 | 每个源块 3 处引用 |

合计 123 个 test 体在新后端下变成 0 行代码。**结论：这 17 个文件不能计入「等价迁移完成」。**

### 1. CC_FAIL 组（9 个）

| 文件 | 报错原文（首个 cc 错误） | 归因 | 旧后端为何过 |
|---|---|---|---|
| gc_chain | `out.c:62:5: error: unknown type name 'A1'` | `em_struct_decl`（emitc.c6:4740）只发 `struct A0 { A1 *next; };`，**不发 `typedef struct A1 A1;`** → c6 的裸 tag 名拼写 `A1` 无对应 C 类型名 | 旧后端不产生任何用户 struct 声明；全部走 `uint64_t` + 帧槽 `R(i)`，`c6_st4/c6_ld4` 按 24 字节 IR 记录的 `IR_FIELDS` 布局 memcpy（c99.c6:957 `#define R(i)`）。没有 C tag 名要解析 |
| gc_field | `out.c:64:5: error: unknown type name 'Node'` | 同上 | 同上 |
| gc_own | 同上 | 同上（`em_type_decl` 2903-2911 把 AT_OWN 发成 `T *`） | 同上 |
| gc_thread | `out.c:75:16: error: unknown type name 'Node'` | 同上 | 同上 |
| gc_type | `out.c:67:5: error: unknown type name 'Node'` | 同上 | 同上 |
| weak | `out.c:67:5: error: unknown type name 'Node'` | 同上（AT_WEAK → `T *`） | 同上 |
| typename | `out.c:80:5: error: unknown type name 'Vec'` | 同上，且 **struct/union/enum 三种 tag 全缺**：`struct Vec`(out.c:91)、`union Word`(101)、`enum Color`(106) 都发了，typedef 一个没发；连 `typedef Vec VecAlias;`(118) 也原样发射失败 | 同上 |
| slice | `out.c:91:5: error: unknown type name 'Row'` | **不同根因（有bug）**：自动生成的 `struct c6_slice_Row { Row *data; }` 发在 out.c:91，而用户的 `typedef int32_t Row[3];` 在 out.c:101 —— **声明顺序反了**。类型登记是有的，只是排错了位置 | 同上（旧后端 slice 用 `c6_slice_at/c6_slice_span` helper + 位模式搬移，无聚合类型名） |
| enum_scope | `out.c:68:5: error: redeclaration of enumerator 'RED'` | `em_inline_items`（emitc.c6:2728）把枚举成员发成 C 裸名字（`RED = 1,` / `RED = 10,`）→ 同 TU 两个作用域枚举撞名。c6 的 `Color.RED` 限定访问语义需要成员改名（如 `Color_RED`）+ 常量表映射 | 旧后端枚举在 IR 里已是 `IR_CONST` 整数（前端 `parse_const.c6` 折叠），不产生 C 枚举符 |

**只缺类型登记组的修复点**：`em_struct_decl`（4740-4780）、`em_union_decl`、`em_enum_decl`（4959/5007 调 `em_inline_items`）三处各补一条 `typedef struct X X;`。**与并行任务（emitc.c6 自动 typedef）完全重合，此处 7 个文件预期由该任务直接修复，不另开工作项。**（enum_scope 不在此列，它是独立问题。）

### 2. 模式相关（1 个）

**iface_agg.c6** — A=OK，B=CC_FAIL，C=CC_FAIL

- 报错原文（B 组合首个 cc 错误）：`iface_agg.c:92:8: error: redefinition of 'struct P'`
- 证据链：B 产物里 `struct P { int32_t x; int32_t y; };`（:77）与 `struct P { };`（:92，**空体**）重复定义；后者的注释指向 `iface_agg.c6:25/:35`（接口方法声明）。A 产物里 `struct P {` 只有 1 处。
- 归因：`emitc_unit` 逐文件路径调 `em_type_defs_unit(self, u, 0)`（emitc.c6:7192，**p=0**），而单文件路径走 `:7227` 传真 `p`；`em_type_dup_program`（:6994）只在 `p != 0` 时做跨 unit 去重（:6511、:7170 同条件）。**p=0 把去重整个关掉了。**
- 类别：模式相关 + 有bug。规模：小（把逐文件模式也带上 unit 集合，或对单个 unit 内部去重）。
- 旧后端为何过：单 TU 全 IR、符号经 `c99_sym` 变换且 `C99_SEEN_FI`（c99.c6:380-396）做函数级去重；无重复 struct 概念。

### 3. 发射失败 —— 解析层拦下（10 个）

这 10 个**根本没走到 emitc**，卡在 `std/analysis/parse.c6`。`ps_err`（parse.c6:1052）只存行/列与第一条消息；真实文本用 /tmp 探针读 `prog->first_err` 拿到。

| 文件 | 真实解析错误（first_err）与位置 | 卡住的构造 | 归因点位 | 类别 / 规模 | 旧后端为何过 |
|---|---|---|---|---|---|
| closure | `expected an expression` @184:28 | `va_arg(ap, int)` | parse.c6:5065 `ps_primary` 兜底 | 真没实现 / 小+中 | 旧后端 IR 有 `IR_VASTART/IR_VAARG/IR_VAEND`，c99.c6:780-789 发 `__builtin_va_start/va_arg` |
| fn_lit | `expected ';' after a declaration` @62:17 | `void(int x){ ... }(4);`（匿名 fn 字面量作语句）+ 函数内嵌套 `int f(int x){...}` | parse.c6:4768 `ps_try_fn_lit` 只在**表达式位置**被调用（5042/5060），语句位置走声明分支（5750/7000） | 真没实现 / 中 | 旧后端：闭包→thunk + env（`c6c/src/parse_expr.c6:1987` `clos_thunk`、`:2054` `clos_alloc`），IR_CALL |
| generic | `expected a punctuator` @325:14 | `total@(4)(raw)`、`btotal@(int, 4)(&b)` | parse.c6:1133 `ps_expect`；`ps_generic_app` 只在**类型位置**接 `@`（3127 `ps_type_atom`、3942 `ps_typespec_raw`），表达式后缀链没有 `@` 分支 | 真没实现 / 中 | 旧后端泛型在前端单态化成 `s_total_long` 等具体符号，IR_CALL 直接调 |
| generic_fn | `expected ';' after an expression statement` @36:22 | `vat@T(self, i)`、`vat@int` 作为函数值 | 同上（同一根因）；另需函数模板单态化 | 真没实现 / 大 | 同上（`s_vat_int`/`s_vat_long`） |
| method | `expected a punctuator` @297:24 | `vat@int(&v, 0)`（与 generic 同根因；方法本身 `v.vat(0)` 不在报错列） | 同上 | 真没实现 / 中 | 同上 |
| module | `expected ';' after an expression statement` @45:21 | `tu.module.Point p = {4, 6};` 多段限定类型名 | parse.c6:3130 `ps_type_atom` 裸 IDENT → `t_named(nm, AST_TAG_NONE)` 只吃一段；`.` 后即断 | 真没实现 / 中 | 旧后端 `s_tu__module__Point_area` 式符号变换 + 跨 TU 原型（**但旧后端本身在这类跨 TU 场景也常失败**，见结论第 3 点） |
| try | `expected '{' after catch` @129:28 | `fetch(n) catch (e) { ... }` | parse.c6:5175-5190：只接受 `catch IDENT {`，`(` 不是 `TK_IDENT` → 跳过绑定名 → `ps_at("{")` 失败 → 5190 报错 | **有bug** / 小 | 旧后端 try/catch 前端已降级成错误槽检查序列 |
| tuple | `expected a type` @28:1 | 四个子问题：① 嵌套元组类型 `((int,int),int)`；② 元组元素带指针 `(char*,int)`/`(int,char*)`；③ 解构绑定 `_`；④ 标识符开头的元组字面量 `(x, 1)` | parse.c6:3146 `ps_tuple_type_ahead`：3155 显式拒绝 `(` 开头 → ①；3177 `ps_tuple_type` 对元素只调 `ps_typespec` 不接 `ps_post_type` → ②；③④ 是 **3159** 的误判：`x` 是 IDENT → `ps_typespec` 吃掉 → 看到 `,` → 把 `(x, 1)` 误判成**元组类型**而非元组字面量（实测 `(x*2, 1)` OK、`(x, 1)` FAIL，`(int,int) t = f();` OK、`(char*,int) t = f();` FAIL，佐证此判定） | 真没实现（①②）+ 有bug（③④）/ 中 | 旧后端元组在前端降成 IR 聚合 + `IR_FIELDS` 布局 + `c6_tuple_tuple_i32_i32` 命名 |
| tuple_async | `expected an expression` @35:9 | `(_, int b) = await a_pair(7);` | parse.c6:3146（`_` 绑定）+ 5065（`await`） | 真没实现 / 中 | 同上 + async 降级 |
| tuple_error | `expected ';' after a declaration` @25:20 | 顶层**非 static** `struct Point!error point(int ok)` | parse.c6:5750/7000：`struct X!error f(...)` 不带 `static` 时顶层声明分派器把它当成变量声明，`(` 处即断。实测：`static struct P!error f(...)` OK、`P!error f(...)` OK、`struct P f(...)` OK —— 只有这三者**同时成立**才触发 | **有bug** / 小 | 旧后端顶层函数一律走同一分派路径，无此歧义 |

### 4. 发射失败 —— emitc `em_todo`（15 个）

每格的「×N」来自探针 dump 里 `TODO emitc: <kind> @ <line>` 的计数。

| 文件 | em_todo 计数 | 归因点位（emitc.c6） | 类别 / 规模 | 旧后端为何过 |
|---|---|---|---|---|
| async | async×25, AE_AWAIT×18, AS_TASK×6, AS_CO×1 | async 函数：4785 `em_func_notes` 与 7020（两处都拦）；AE_AWAIT 4250；AS_TASK 5889；AS_CO 5879 | 真没实现 / **大** | 旧后端 async 是**完整实现**：任务体签名固定 `(task, frame, resume)`（c99.c6:386 `C99_FNNP = f->is_async_body ? 3 : f->nparams`；:406-417 `if (p2) goto L%u` 恢复分发，标签号 `f->async_dispatch`）；运行时 `__c6_co_new2/launch2/gate2/restore/suspend/finish/arg2/await2/io_wait/rev/wait/destroy/run` 全套原型在 `c99_prologue`（c99.c6:885-916） |
| async_frame | async×10, AE_AWAIT×9, AE_UNARY×2（`new`） | 4785/4250/3998 | 真没实现 / 大 | 同上 |
| async_highfd | async×1, AE_AWAIT×1 | 4785/4250 | 真没实现 / 大 | 同上 |
| async_state | async×6, AE_AWAIT×5, AE_UNARY×1 | 4785/4250/3998 | 真没实现 / 大 | 同上 |
| gc_async | async×8, AE_UNARY×5, AE_AWAIT×2 | 4785/3998/4250 | 真没实现 / 大 | 同上 + GC |
| foreach | async×2, AE_AWAIT×1 | 4785/4250（foreach 本体区间/数组形式是实现的） | 真没实现 / 大 | 同上 |
| task_method | async×3, AE_AWAIT×1 | 4785/4250 | 真没实现 / 大 | 同上 |
| thread | async×1, AS_SPAWN×1 | 4785；AS_SPAWN 5884 | 真没实现 / 大 | 旧后端线程用 `__asm__` 汇编 trampoline：`s___c6_th_spawn`（clone syscall 56）+ `s___c6_swapstack` + `s___c6_tsl`/`s___c6_unlock_`/`s___c6_atomic_inc|dec`（c99.c6:824 `c99_blobs` 生成） |
| thread_handle | AS_THREAD×1 | AS_THREAD 5894 | 真没实现 / 大 | 同上 |
| foreach_iter | AS_FOREACH (iterator unsupported)×3, AE_UNARY×2（`new`）, async×2 | AS_FOREACH 迭代器形式 5777（区间/数组形式 5851 另有报错位）；3998；4785 | 真没实现 / 中 | 旧后端迭代器 `for` 前端降成 `while (has(&it)) { next(&it) }` 调用链（IR_CALL `s_has`/`s_next`）—— 但旧后端 foreach_iter.c6 也 CC_FAIL（`s_has` 未声明） |
| gc | AE_UNARY×2 | AE_UNARY 3998：`new T`（parse 产 `AE_UNARY` op=NONE name="new"，parse.c6:69 注释、4924/4961 实现）；emitc 的 AE_UNARY 只特判 `name=="@"`，其余落到 op 表查不到 → todo | 真没实现 / 中 | 旧后端 `new` 前端直接换成 `__c6_gc_new`/`__c6_gc_new_arr` 调用（`c6c/src/parse_types.c6:1513`）；托管局部量的 retain/release 由 `parse_expr.c6:2358/2363` 插桩；弱槽 `__c6_gc_weak`（:2411） |
| gc_drop | AE_UNARY×1 | 3998 | 真没实现 / 中 | 同上 |
| gc_return | AE_UNARY×4 | 3998 | 真没实现 / 中 | 同上 |
| defer_scope | AS_DEFER (needs block scope)×1 | AS_DEFER 5743-5748 | **有bug** / 小 | 旧后端 defer 前端把清理体挂在每条退出边（IR_BR/IR_RET 前插），无作用域限制；旧后端 defer_scope.c6 OK |

**err_ids.c6（有bug / 中）单独说明** —— 它有两个独立病灶，探针 dump 同时抓到：

1. `/* TODO emitc: catch operand type unknown @ 28 */`（emitc.c6:5134）：`int v = plain() catch e { ... }`，`plain` 是本 TU 内 `int!error` 函数，类型推断没跟上。
2. **`int c6_try1 = tu.err_ids.fail_a();` 被原样发射成非法 C** —— module 限定调用（`tu.err_ids.fail_a()`）没有任何改写路径。这与结论第 2 点（module 前缀缺失）同根：emitc 对 `module` / `import` 只发注释（emitc.c6:7110-7129），不发前缀、不发跨 TU 原型。

## op 覆盖差集

### 5.1 旧后端：55/55 IR opcode 全覆盖

旧后端的「55-op 表」是 `c6c/src/ir.c6` 的 opcode 枚举（`IRK_N = 55`，ir.c6:17），`c99_emit_fn` 的 switch（c99.c6:466-798）**恰好覆盖全部 55 个**，没有遗漏。需要澄清一个易错点：在 `ir.c6` 里还有一批 `IR_` 前缀的**表和常量**（`IR_NAME`/`IR_FIELDS`/`IR_LABELS` 是元数据表、`IR_REC = 24` 是记录字节数、`IR_LINES`/`IR_OPT_LEVEL` 是开关、`IR_OVERFLOW`/`IR_ON_OVERFLOW` 是标志、`IR_VOID` 其实是类型码 `IRT_VOID`），grep 时容易误算成「9 个 op 未处理」。**那 9 个不是 opcode。**

结构性结论：**旧后端加特性从不改 `c99.c6`** —— 前端（`c6c/src/parse_*.c6`）把一切降成 IR，c99.c6 只按 24 字节记录翻译。这意味着旧后端的「op 差集」为空，但它把能力上限锁死在前端降级器上。

### 5.2 新后端：AST 构造级差集

新后端按 AST 节点发射（`em_expr`/`em_stmt_core`/`em_type_*`），覆盖面用「节点种类是否出现 + 是否纯 todo」衡量：

- `AE_*` 33 种全部出现；`AS_*` 28 种中 27 种出现（**AS_UNKNOWN 缺**）；`AT_*` 24 种中 22 种出现（**AT_AUTO / AT_VALUE 缺**）；`AD_*` 缺 AD_UNKNOWN。
- `em_todo` 调用点共 **62 处**，其中纯拦截（无任何降级实现）的有：AD_INTERFACE、AD_MACRO、AE_AWAIT、AE_ALIGNOF、AE_ERR、AE_STMT_EXPR、AE_UNKNOWN、AS_ASM、AS_CO、AS_ERR、AS_ERRDEFER、AS_SPAWN、AS_TASK、AS_THREAD、AT_TYPEOF，以及 AT_CLOSURE/AE_BINARY/AE_CAST/AE_TUPLE_LIT 的部分分支。
- 头注释（emitc.c6:89-96）自述的未支持清单与实测 51 文件命中完全一致：`async/await/GC`、函数模板与复杂/嵌套泛型、`AS_ASM/AS_CO/AS_SPAWN/AS_TASK/AS_THREAD`、非区间非数组/切片 `AS_FOREACH`、`AT_TYPEOF/AT_AUTO/AT_VALUE/AT_UNKNOWN`、嵌套元组类型、`AD_MACRO`、`AD_TEST` 默认不输出。

**旧后端有、新后端无对应发射路径的语义差集**（不是 IR op 级，而是能力级）：

| 能力 | 旧后端机制 | 新后端状态 | 实测证据 |
|---|---|---|---|
| `va_arg` / 变参 | `IR_VASTART/VAARG/VAEND` → `__builtin_va_*`（c99.c6:780-789） | **无路径**（parse 就拒绝 `va_arg`） | closure.c6:184、fn_lit.c6:146 |
| 计算 goto（`&&label` / `goto *p`） | `IR_LABELADDR` / `IR_JMPIND` → C 标签地址 + 间接 goto（c99.c6:790-795） | **无路径**（无 AST 节点、emitc 无分支） | `tests/*.c6` 无用例 —— **未测，不算回归，只是迁移后能力缺口** |
| `new` / 托管分配 + GC 插桩 | 前端 → `__c6_gc_new(_arr)`（parse_types.c6:1513）、retain/release（parse_expr.c6:2358/2363）、weak（:2411） | **无路径**（AE_UNARY 3998 todo；c6rt 只有 err/slice/fstr 三组 helper，`EMIT_RT_*` 位标志 emitc.c6:266-269 无 GC 位） | gc*.c6 8 个文件 |
| async / await / spawn / task / thread / co | 完整：任务体 3 参 ABI + 恢复分发 + `__c6_co_*` 12 个符号 + `__asm__` trampoline | **无路径**（7 种语句/表达式 todo） | async*.c6 4 个、thread*.c6 2 个、task_method、foreach |
| 迭代器 `for` | 前端 → `while(has) { next }` | **无路径**（AS_FOREACH 5777） | foreach_iter.c6 |
| VLA | `IR_ALLOCA`/`IR_SETRSP`（c99.c6:555） | **有**（AT_ARRAY 直接发 `T v[n]`，换机制但覆盖） | 无失败 |
| 边界检查 / 陷阱 | `IR_TRAP`（c99.c6:726） | **有**（`--no-bounds` 可关） | 无失败 |
| slice 运行时 | `c6_slice_at/span` | **有**（emitc.c6:6223 起，3 组 helper：err/slice/fstr） | slice.c6 因声明顺序失败，不是缺 helper |
| bf16（f16） | 无独立 op（按位模式搬移） | **仅 2 字节占位，无 RNE helper**（emitc.c6:42、2669 自述） | `tests/*.c6` 无用例 —— **未测** |
| module 名字空间 | `c99_sym`（c99.c6:175）`s_<module>__<name>` | **缺失**（无前缀、无跨 TU 原型） | 实测两 module 同名 → `multiple definition` |
| test 块 | 前端 → `s_c6test_N` 函数 + runner | **丢弃**（AD_TEST 4967 只发注释） | 123 个 test 体变 0 行 |
| 接口 / vtable | 前端 → vtable 结构 + IR_CALL 间接 | **有**（`((s).vt->m)((s).obj, ...)`，emitc.c6:79 自述） | interface.c6 三组合 OK |

### 5.3 三条结论

1. **op 级差集不存在**（旧 55/55），真实差集在**语义/能力级**：async·GC·va_arg·计算 goto·迭代器 for·module 名字空间·test 块，共 7 项。
2. 新后端的「节点出现 ≠ 支持」必须靠 `em_todo` 分支清单衡量（62 处），头注释的 8 行清单（emitc.c6:89-96）与实测 51 文件命中完全吻合，可作为后续回归基线。
3. 两项差集（计算 goto、bf16）在 `tests/*.c6` 里**没有用例**，本文对它们只标「能力缺口，未测」，不下回归结论。

## 建议的补齐顺序

按「修一个文件能救几条 + 是否动 ABI + 与并行任务冲突面」排序。**注意：`std/analysis/emitc.c6` 与 `c6c/tests/c99-cli.sh` 由并行任务持有，下面凡标 ⚠ 的步骤都落在那两个文件里，本文只列内容不落改动。**

### 批次 1 —— 只缺类型登记（7 文件，小）⚠ emitc.c6

`em_struct_decl`(4740)、union、enum 声明三处补 `typedef struct X X;`（含 `union`/`enum` tag）。
救活：gc_chain, gc_field, gc_own, gc_thread, gc_type, typename, weak。
无跨文件冲突、无 ABI 改动、无运行时依赖。**与并行任务重合，直接等它。**

### 批次 2 —— 声明顺序 + 单文件去重（2 文件，小）⚠ emitc.c6

1. slice：把自动 `c6_slice_*` helper 结构体挪到用户 typedef 之后（或对 `Row` 这类别名先登记再发 helper）。
2. iface_agg：逐文件路径把 `em_type_defs_unit(self, u, 0)`（7192）改为带上去重集合（同 7227 的口径），或至少做单 unit 内去重。
救活：slice, iface_agg。

### 批次 3 —— 解析层小修（3 文件，小-中）⚠ parse.c6

按收益排：
1. `catch (e)` 带括号绑定（parse.c6:5183-5190，加一个 `( IDENT )` 分支）→ try
2. 顶层 `struct X!error f(...)` 不带 `static` 的分派歧义（5750/7000 上游的类型/函数判定）→ tuple_error
3. defer 嵌套块作用域（emitc.c6:5743-5748，把 defer 记录表从「函数体一份」改成「每块一份，块出口逆序清」）→ defer_scope
救活：try, tuple_error, defer_scope。

### 批次 4 —— 解析层中改（5 文件，中）⚠ parse.c6 + emitc.c6

1. **元组**：`ps_tuple_type_ahead`(3146) ① 允许 `((`递归、② 元素走 `ps_post_type` 以支持 `char *`、③ **修正 ③④ 误判**（IDENT 开头时先查是否已声明变量名再决定类型/字面量）、④ `_` 解构绑定。→ tuple, tuple_async
2. **表达式位置泛型应用** `f@T(...)` / `f@(4)(...)`（在 `ps_expr_fin` 后缀链加 `@` 分支，复用 `ps_generic_app` 的判定）→ generic, generic_fn, method
   - 注意：generic_fn 需要**函数模板单态化**，那是新工作量，先只修解析（报错从「解析器没认出」变成「发射失败」，便于继续归因）。
3. **多段限定类型名** `a.b.C`（`ps_type_atom` 3130 允许 `.` 链，配合 module 表）→ module
4. `va_arg`（`ps_primary` 加关键字，emitc 侧映射 `__builtin_va_arg`）→ closure
救活：tuple, tuple_async, generic, method, module, closure（6 文件）；generic_fn 只改善报错。

### 批次 5 —— `new` / 托管分配 + GC（4 文件，中）⚠ emitc.c6 + c6rt

`new T` 在 AE_UNARY(3998) 接 `name=="new"` 分支；需要：
- c6rt 新增 GC helper 组（`EMIT_RT_*` 加 GC 位，emitc.c6:266-269、6223/6265 各扩一组），
- 与 `c6c/lib/rt.c6:594` `__c6_gc_new(sz, desc)` 的 C6GcDesc 布局对齐（这是**跨 ABI 对齐点**，动之前必须先冻结 desc 布局），
- 托管局部量 retain/release 插桩（对应 `c6c/src/parse_expr.c6:2322-2411` 那套语义）。
救活：gc, gc_drop, gc_return（gc_async 还要等批次 6）。

### 批次 6 —— async / await / spawn / task / thread / co（9 文件，大）⚠ emitc.c6 + c6rt + rt.c6

最大一块，也是唯一动 **运行时 ABI** 的批次。必须复刻旧后端契约：
- 任务体签名固定 `(task, frame, resume)` 三字（c99.c6:386、406-417 的恢复分发语义，标签号对应旧 `f->async_dispatch`）；
- `__c6_co_new2(body, tsize, fsz, env, run, val_off)` / `launch2` / `gate2` / `restore` / `suspend(task, kind, site)` / `finish` / `arg2` / `await2` / `io_wait` / `rev` / `wait` / `destroy` / `run` —— 契约文档在 `c6c/lib/rt.c6:1043-1044`；
- 线程走 `__asm__` trampoline：`s___c6_th_spawn`（clone 56）、`s___c6_swapstack`、`s___c6_tsl`/`s___c6_unlock_`/`s___c6_atomic_*`（旧由 c99.c6:824 `c99_blobs` 生成；新后端可改成独立 `c6rt.S` 或继续内联 `__asm__` 字符串）。
救活：async, async_frame, async_highfd, async_state, gc_async, foreach, task_method, thread, thread_handle（9 文件，其中 5 个还需批次 5 的 GC）。
**建议拆成三步验收**：先 `async` 单层（无 await）→ 再 `await` 挂起点 → 最后 spawn/thread。

### 批次 7 —— 迭代器 for（1 文件，中）⚠ emitc.c6

`AS_FOREACH` 迭代器形式（5777）降成 `while (has(&it)) { next(&it) }`（与旧后端同形）。
救活：foreach_iter（其 async 部分依赖批次 6）。

### 批次 8 —— 匿名 fn 字面量作语句 / 嵌套函数定义（1 文件，中）⚠ parse.c6 + emitc.c6

`ps_try_fn_lit` 提到语句分派入口（把 5750/7000 的声明分支先试一次 fn-literal）；嵌套函数定义走闭包降级（复用 `AE_FN_LIT` 现有路径）。
救活：fn_lit。

#### 批次 7 / 8 的定性更正（2026-12-16，sub-059 取证 + monitor 在自己树复现）

**批次 7「迭代器 for 未实现」是纸面缺口，主体早就通了。** 我实测（三向真值逐字节）：
值绑定 `foreach (int v = it)`、指针 `&v`、接口 vtable、联合体、枚举 + `_` 丢弃
**五种形态新后端已与 native 同值**（`sum=6 cnt=3 / psum=3` 全等），实现点在
`emitc.c6` 锚点串 `static int em_foreach_iter(EmitC *self, AstStmt *s)`。
**只剩托管元素**：`foreach (@MNode v = it)` native/旧 = `total=3`，新后端 rc=1
（`AE_UNARY op` + `AS_FOREACH (iterator unsupported)`），且代码里自己写明了原因
（锚点串 `AT_MANAGED || bd->type->kind == AT_OWN`，托管绑定要 GC 收尾）
⇒ **批次 7 塌缩成「批次 5（GC）的子条目」**，估行从「中」改成 ≈120 行 + 前置 400–500 行。

**批次 8 的 `fn_lit` 不是「响亮失败」，而是「发一份编得过、跑必段错误的产物」** ——
比原定性严重一档，我复现了四个变体（单层字面量、作实参、进结构体成员、交给 `qsort`）：
```
native / 旧后端产物： lit=42  rc=0
新后端产物：          emit rc=0、stderr 全空、宿主 cc 编得过、跑 **rc=139 SIGSEGV**
```
根因不是缺出口，是**接错 ABI**：产物把 **closure 环境对象地址**直接塞进
`int32_t (*)(int32_t)` 槽（`int (*twice)(int) = c6_clos_new(...)`），
而现成的跳板 `c6_fnwrap_0` 在产物里**只有定义、0 次调用**。
⇒ 拆成两批：**F-0（止血，本批只做「不发坏产物」，空槽/未接通路径一律 `em_todo`）→
F-1（真修：把 `c6_fnwrap_*` 接进调用点，≈120–180 行，不动运行时 ABI）**；
`ps_try_fn_lit` 提到语句分派（原批次 8 的主体）排在 F-1 之后。
A 族（字面量作语句）确实是 parse 拒、B 族（嵌套定义）确实是 `em_todo` —— 只有 C 族是静默。

**计算 goto 要拆成两条，别再写「两处 parse 直接拒」**：`&&label` 是 parse 拒（响亮），
但 **`goto *ptr` 是 rc=0 发一份非法 C**——病灶**只有一个**：`parse.c6` 的 `goto` 分支只吃
`IDENT`，非 IDENT 时留下空 name 且不报错，`emitc.c6` 的 `em_ident` 再把空名渲染成 `_`
⇒ 产物里 `goto _;`（未定义标号，宿主 cc 才拦下）。
⚠ **我先前写「解引用语句整段被吞」是错的**：我自己抓的产物里 `*p;` 一直在（是条合法的空表达式语句），
被吞的说法来自 sub-059 报告，我没核自己的取证就抄了进来。已只留「空标号」这一条，也归 **F-0**。另有一条限定别丢：
**旧后端的计算 goto 不是无条件能过** —— `&&label`/`goto *` 纯形态能过（stdout 逐字节同 native），
但叠上函数作用域 `defer` 旧后端产物自己就 rc=139（属旧后端自己的 bug，
**既不能当新后端的挡箭牌，也不能指望「照抄旧后端」白拿**）。

### 批次 9 —— 名字空间与 test 块（横切，中-大）⚠ emitc.c6 + c6rt

这两项**不在 35 个失败文件里显式出现**，但决定「替换后能不能真跑起来」：
1. module 前缀（`mod__`/`s_<module>__<name>` 同口径）+ 跨 TU 原型表 —— 否则多 TU 链接必炸（已实测复现 `multiple definition`）；顺带修 `err_ids.c6` 的 `tu.err_ids.fail_a()`。
2. `AD_TEST` 真正发出 test 函数 + runner —— 否则 123 个 test 体继续为 0，任何「迁移完成」的宣称都站不住。

### 批次 10 —— 暂不排（能力缺口，未测）

计算 goto（`&&label` / `goto *p`）、bf16 RNE helper：`tests/*.c6` 无用例，等有用例再排。

### 批次 11 —— 用户 `__asm__` 发射（2 文件，中）⚠ emitc.c6 + parse.c6

**2026-12-15 新增本批**：门槛 3 的登记表落地时，`c6c/tests/c/invlpg.c` 与 `ltr_clflush.c` 一度被写成「旧后端同样做不到 ⇒ 设计上不支持」的生效行。我实测三向对拍后撤销了这个定性：

| 用例 | native | 旧后端 `--emit-c` 产物 | 新后端 `--emit-c99` |
|---|---|---|---|
| `invlpg` | `rc=0`，stdout `ok=7` | **`rc=0`，`ok=7`（行为一致）** | 发射 `rc=1`（`em_todo("AS_ASM")`） |
| `ltr_clflush` | `rc=0`，`ok=9` | **`rc=0`，`ok=9`（行为一致）** | 发射 `rc=1`（两个 asm 块皆 `em_todo`） |

旧后端「过」的方式是**把用户 `__asm__` 整段丢弃**（语料里 asm 不影响 stdout，于是行为尺子量不出来）；新后端是显式报错。按删除门槛的登记口径「旧后端在同一把尺子上能过 ⇒ 新后端真缺口」，这两条**不许进 out-of-scope**，只能靠本批结掉——它们同时是「旧后端静默错编」的又一个实证：丢弃 asm 在内核线之外同样是坑，只是语料没照到。

要做的：AST 侧已有 `AS_ASM` 节点（`parse.c6` 解析 gcc 扩展 asm 模板 + 约束串 + 输出/输入/clobber 列表），发射侧在 `emitc.c6` 原样透传 `__asm__ __volatile__(...)` 到产物即可（宿主 `cc` 原生支持，不需要我们编码指令）。验收样本就是 `invlpg`、`ltr_clflush` 两条 + `native-only.txt` 里那 5 条内核线汇编（`btc_bitops`、`cmpxchg16b`、`mmio_readasm`、`xadd_btsimm`、`xchg_matching`）——**本批做完，这 7 条应与 native 同值，且 `native-only.txt` 的 asm 行可整段删除**（`tls_atomic` 那条属 `%fs`/TLS，另计）。

### 批次 11 —— 落地记录（2026-12-15，合入 `ce582c6`）

实现口径：**原文逐字节透传 + 拼写归一**，而不是我们自己去编码指令——
`parse.c6` 已把 `asm`/`__asm__`/`__asm` 语句存成 `AS_ASM.text`（从关键字起的原文），
`emitc.c6` 把模板串/约束串/操作数表达式/相邻字符串拼接**原样搬进产物**，只把
`asm`/`volatile` 归一成 `__asm__`/`__volatile__`（产物要过 `cc -std=c99 -pedantic`）；
**保不住原文的场景退回 `em_todo` 显式失败**（分支保留，没有把失败改成静默）。

我在工人树独立复验（合入前）：

| 判据 | 结果 |
|---|---|
| 旧后端同尺（红线） | `103 / 0 / 1` 一字节未动 |
| 新后端尺子 | `97 / 6 / 1` → **`99 / 4 / 1`**（清掉 `invlpg`、`ltr_clflush`） |
| C 语料普查 | 发射 `98 → **106**/110`、严格零告警 `74 → **81**` |
| 套件 | `c99cli 75/0`、`c99ext 25/0`、`-L daily 5/5` |
| **机器码凭据**（本批唯一可信凭据） | ast 产物 objdump：`0f 01 3f  invlpg (%rdi)`、`0f 01 38  invlpg (%rax)`；字节扫描 `0F 01`+reg=/7 命中 native **1** 处、新产物 **2** 处（语料两个 asm 站点），与 native 同形 |

**为什么必须看机器码**：这两条语料的 asm 结果**不参与 stdout**（`ok=7`/`ok=9` 由别的断言产生），
只比 stdout+rc 的尺子对「发没发指令」是盲的——这正是旧后端能靠丢弃 asm 蒙过 103 条的同一机理
（见 `c99-parity-baseline.md` §尺子可信度限定）。所以本批的验收凭据是**指令编码本身**，
`rc`/stdout 只能算副证。**批次 11 之后对 `native-only.txt` 五条 asm 豁免的回收实测（2026-12-15，sub-045，净改动 0）**

结论：**新后端已经全部做对，但今天还不能从名单里删行**——卡点在尺子，不在编译器。

| 用例 | 新后端（严格 `cc -std=c99 -pedantic -Werror -O1`） | 旧后端 `--emit-c` 产物 |
|---|---|---|
| `btc_bitops` | rc+stdout 与 native **逐字节同**，产物里 `btcq/btsq/btrq` 三站点齐 | `a=0 b=0 c=0 d=0 e=0`（native 是 `a=8 b=0 c=28 d=1 e=20`）——**静默错值** |
| `cmpxchg16b` | 同 | `r1=0 v=1111,2222`（native `r1=1 v=3333,4444`），`<main>` 内 cmpxchg **0 命中** |
| `mmio_readasm` | 同（`f=1234`） | `f=0`；旧 `<s_f>` 全体只有 `mov $0x0,%eax; ret`——**丢弃指纹** |
| `xadd_btsimm` | 同（5 站点齐） | `m=100 bits=0 old=0 ret=0`（native `m=2322 bits=28 …`） |
| `xchg_matching` | 同 | `x1: r=2222 m=1111`（native `x1: r=1111 m=2222`）——值对调了 |

统一凭据：5 个旧二进制里 btc/bts/btr/cmpxchg/xadd/xchg 命中数**恒为 8 且逐地址相同**
（PLT nop、`s___c6_tsl`/`atomic_inc`/`_dec`/`xchg8`、`round_even`/`fmt_double` 里的 `btc $0x3f`），
**与语料无关**；新产物按语料分别是 4/3/1/6/3。旧 `.c` 里用户助记符命中 `0 0 0 0 0`，新 `.c` 是 `3 8 1 5 2`。

**为什么删了必须恢复**：`c6c/tests/c99-diff.sh:59` 读名单**不分后端**，删一行等于同时把这
5 条塞进 legacy 和 ast 两个记分板。实测删行态：

- legacy：**`103 / 5 / 1`**（五条全 `out`）——撞「旧后端红线 0 不一致」这条硬约束；
- ast：**`104 / 4 / 1`**（+5 一致，不一致项一字未变、无新增红）→ 证明新后端确实已就绪。

`native-only.txt` 因此保持与 HEAD 逐字节相同，可比集仍是 103。顺带证伪了一种读法：
这 5 条被豁免**不是**「asm 结果不进 stdout 所以尺子安全」，恰恰是它们**会让旧后端当场红**
（值真的算错了），于是当年被请进跳过。

**回收排期（决定：推迟到 C-A/C-B/C-C 三批合完之后）**。两条可选路线，届时二选一：
1. **尺子分流（推荐，改动 1 行级）**：让 `native-only.txt` 按 `$C6_EMIT_BACKEND` 生效，
   或另立 `legacy-only.txt`——改完这 5 行可直接删，legacy 仍 103/0/1、ast 涨到 **104/4/1**
   （两个数今天都已实测）。不碰旧后端一行代码，符合「旧后端只等删」的方针。
2. 补旧后端出口（`c6c/src/c99.c6:695` 的 `case IR_COMMENT` 加 `AX_MARK` 分支，
   照 `asmout.c6:261` 取文本，并处理 `asmout.c6:272-275` 的 `ASO_SEEN[]` 去重）——
   **不做**：给即将删除的后端补功能，还会改动它 1.2 MB 级的产物文本、动摇 fixpoint 基线。

**为什么不现在做路线 1**：C-A/C-B/C-C 三名工人正拿 `99/4/1` 当验收基线，中途把可比集从
103 改成 108 会让他们的数字无法对账。`native-only.txt:11` 那句「文本后端补齐这些操作数形式后
删掉下面这 5 行」的指代（当时指 legacy，现在 ast 已补齐）也一并在那次改。
`tls_atomic` **另计**：它卡的不是 asm 文本层而是 `%fs`/TLS 基址注册（新后端已发 `__thread`
关键字但缺用户 `__thread` 变量的初始化+基址注册，`emitc.c6:8905-8907`；旧后端 `grep __thread`
0 命中），两侧都做不到，属批次 5/6 的运行时账。

**文件级 `asm` 与声明级 `register asm` 仍在 parse 显式报错**（未做，归后续 em_todo 盘点）。

### 批次 12（C-A）—— `packed_size`：属性上行 + `AE_ALIGNOF` 发射（3 文件，中）⚠ ast.c6 + parse.c6 + emitc.c6

诊断（sub-039，探针在 `$TMPDIR/root4/`）：**两层，必须同修**——

1. 表层：`__alignof__(struct X)` → `AE_ALIGNOF` 节点（`parse.c6` 的 `ps_alignof_expr`，
   `_Alignof`/`__alignof__`/`alignof` 三拼写收敛于此），`emitc.c6` 只有 `em_todo` → 显式失败。
   补发射支且**必须发 `__alignof__` 拼写**（实测 `cc -std=c99 -pedantic` 对 `_Alignof` 报
   `ISO C99 does not support '_Alignof'`），不许拿 `sizeof` 替代（`align==1` 时算错）。
2. 里层（被 ①遮住的**静默值错**）：`packed`/`aligned` 只活在 `parse.c6` 的私有 side table
   （`AttrInfo`/`attr_record`）与语义层 `Type.is_packed` 里，`AstType`/`AstDecl` **没有字段**，
   于是 `em_struct_decl`/`em_inline_fields`/`em_type_decl`/`em_var_decl` 重建定义时**一条属性都不发**。
   实测坐实：最小语料 native 打 `5 14 7 5`，新后端产物打 **`8 16 16 8`**，产物里
   `struct P { char c; int32_t i; };` 无任何 `__attribute__`。

**红线：只上 ① 不上 ② = 把显式失败换成静默值错（危险类），验收必须拿 native 值对拍。**
落法：`AST_TF_PACKED=256`/`AST_DF_PACKED=512` + 两侧各加 `int align;`（对齐值不进位域）；
`parse.c6` 在现有 `attr_record` 写入点旁**双写**（side table 保留——语义层 `--parse-dump`/sizeof 折叠/UB 引擎还在用）；
`emitc.c6` 仅在位真置起时发属性。回归重点：`aligned_string_global`、`elvis_op` 今天绿是靠
「自然布局恰好一致」，最容易被顺手改坏。验收：尺子 `99/4/1 → 100/3/1`。

**批次 12 落地记录（2026-12-16，sub-044 交付、我树 job-7 复验）：已合入，`100 / 3 / 1`**。
min1 探针 native `5 14 7 5` == 改后产物 `5 14 7 5`（改前 `8 16 16 8`），严格口径编译过、
产物里 `packed` 属性 3 处；`packed_size` 产物 6 处 `__alignof__`、0 处 `_Alignof`、运行 rc=0；
三条绿条 stdout 逐字节不变；`--parse-dump` 65 份无属性语料 0 差异；普查 105/80 → **106/81**；
selfhost `c6c2 == c6c3` 逐字节 4,219,096 B。改动只落 3 文件 +134/−8。

**本批有意未覆盖的属性形态（真账，别当已修）**：
1. **成员级 packed 挂在具名字段类型上**（`struct Outer { struct __attribute__((packed)) Inner in; };`
   且 `Inner` 无独立定义）：parse 已在 `parse.c6:3582` 镜像到 `mtype`，但发射层走 `AT_NAMED`
   分支刻意不发属性（避免与 `em_record_type` 重复挂文本）→ 定义处没写、字段处写了会少一份属性。
2. **变量级 packed**（`__attribute__((packed)) char buf[10];`）：`em_var_decl` 会读
   `AST_DF_PACKED`，但**没有任何写入点**——前导属性在 `ps_typespec` 落类型节点（`:4393`）
   而非声明节点，`AST_DF_PACKED` 只有 `ps_struct_decl`/`ps_struct_spec` 两处写。**宁可不发也不猜**。
3. **`_Alignas` 关键字路径**：`ps_skip_attrs_ex` 只认 `packed|__packed__` / `aligned|__aligned__`
   两种 `__attribute__` 拼写，`_Alignas(T)`/`_Alignas(N)` 根本不进捕获链，`align` 保持 0
   → 与改前行为一致（未新增风险，也未覆盖）。
4. **`__declspec` / `#pragma pack`**：解析层无捕获点。
5. **非编译期常量的 `aligned(N)`**：`ps_attr_aligned_val` 折不出常量时**回落到 16**，镜像继承同一个
   16 —— 语义层与发射层同源，但那 16 本身是猜测值（要修得动 `ps_attr_aligned_val`，属语义层）。
6. **20 处丢弃型 `ps_skip_attrs(self)` 调用点**（实测计数）：这些位置的属性被直接吞掉，
   连 side table 都不写，镜像无从谈起。
7. 附带挖出一个**构建图漏洞**（不在本批可改文件内）：`cmake/C6C.cmake:54` 的 `C6C_SRCS`
   只 GLOB `c6c/src/*.c6`，不含 `std/analysis/*.c6` → 改 std/analysis 后 `c6c` 目标**不会重编**，
   取证会拿到旧二进制（本批工人第一次跑 dump 全 0 就是这个原因，不是镜像失效）。
   现绕法是 `touch c6c/src/c6c.c6`，属人肉依赖；**已修（2026-12-16，`ee240a4`）**：
   sub-050 的补丁把 `std/analysis/*.c6` 整目录 glob 进 `DEPENDS`（另补 `objcopy`/`ar`
   的 `c6c/lib/rt.c6` 与 `stdub` 的 `std/core/err.c6`），命令行未动、产物体逐字节不变；
   monitor 复验凭据：`cc -x c -M c6c/src/c6c.c6` 闭包 61 个 .c6（56+5）、touch emitc.c6
   后 stage 真重跑且 sha 不变、二次构建收敛、touch err.c6 后 stdub 真重编。
   从此「改 std/analysis 必须 touch 桥块」的人肉纪律退役。

### 批次 13（C-B）—— `generic_array_decay` + `ternary_npc`：`_Generic` 落地（3 文件，中-大）⚠ ast.c6 + parse.c6 + emitc.c6

**两条同根因，不许拆批**：`_Generic(...)`（含 `__builtin_choose_expr`）在 `parse.c6` 里被
**整段 `ps_skip_parens` 跳过**、返回 `AE_UNKNOWN`（注释自陈「AstExprKind 没有此节点」）——
控制表达式与关联表**根本不进 AST**，所以「数组退化」只是修好 `_Generic` 后暴露的第二层。
证据：`_Generic(1,int:5)`（无数组）一样 AE_UNKNOWN；而普通三目含数组退化**已经是对的**。

要求：新 `AE_GENERIC` 节点（关联表**复用现成 `AstGenArg`**，别造平行结构）；
`parse.c6` 替换跳过分支为正经解析；`emitc.c6` 新增 `em_generic_pick` +
**`em_lvalue_conv`（数组→指针、函数→函数指针、剥顶层限定符）** +
`em_type_same_generic`（忽略顶层限定符，`int (*)[4]` 与 `int (*)[]` 视为兼容——gcc 自己在
`_Generic` 里也把它们当兼容），**只发选中支、外壳必须消失**（产物留外壳会被
`-std=c99 -pedantic` 判 `_Generic` 不支持，这条是给懒实现的红线）。
`ternary_npc` 另需 C11 6.5.15p6 的三目类型合成：**空指针常量规则必须先判**
（`(void*)0` 是 npc、`(long*)0` 不是），再是指向不完整数组的补全、`void*` 合成、限定符并集，
兜底保留「取 b 支」以锁旧行为。顺带更正一条我此前的记录：**`is_constexpr` 那次修复
只补了发射文本分支（`in_ice` 特判），没补类型推导分支**（`em_expr_type`/`ps_expr_type` 的
`AE_COND` 都只取 b 支），所以本批要抽 `em_cond_type` 同时供两处。
验收：尺子 `100/3/1 → 102/1/1`；正控 **`complex` 仍 0**、**`is_constexpr` 仍 42**、三目+数组退化 min 用例仍对。
（期望值我搞反过一次并在这里更正：三向实测 native / 新后端产物 / 旧后端产物 =
`complex` **0/0/0**、`is_constexpr` **42/42/42**，即「坏发射」产生的才是 `3` 与 `9`；
派工单时我把方向写反，sub-041 实测纠回。两条危险类在 asm 批次合入后仍守住原值。）

**批次 13 复验记录（2026-12-16，monitor 实测；本批**暂不合并**，退回原作者修 3 条缺陷）**

已成立的部分（我树上打补丁 + 重编后实测）：尺子 `100/3/1 → **102/1/1**`，不一致项只剩
`cleanup_attr(c99-emit)`；两份目标语料的新产物 grep **无 `_Generic`/`__builtin_choose_expr` 残留**；
`sizeof(_Generic(a, int: (char[4]){0}, default: buf))` 新后端给 **4（与源码同）**，而**旧后端这里给 8 是错的**
——本批第一次出现「新后端在某条上比旧后端准」的实测样本。
附带一条**旁证**：打上补丁后不做任何 `touch`，`cmake --build build --target c6c` 仍自动重跑 stage
（c6c 4,965,005 → 4,969,606、c6c99 3,564,856 → 3,614,672）——`ee240a4` 的依赖修复实战生效。

三条缺陷都是**我自写的正控**抓出来的，工人报告里没有，且**尺子结构性看不见**（`tests/c/` 无此形态）：

| # | 最小复现 | 源码真值 | 旧后端 | 新后端（本批） | 性质 |
|---|---|---|---|---|---|
| 1 | `_Generic(&a, int *: "pi", default: buf)`（`a` 是局部 `int`） | `[pi]` | 一致 | **`[pi]` 变 `[]`**；把 default 换成 `"dd"` 则得 `[dd]` | **红线级**：打补丁前这类是 AE_UNKNOWN → 发射 rc=1 **显式失败**，打完变成 **rc=0 选错支**。正是本文件反复禁止的「只上①不上② = 把显式失败换成静默值错」 |
| 2 | `__builtin_choose_expr(sizeof(long)==8, 11, 22)`、`__builtin_choose_expr(__builtin_constant_p(x), 11, 22)` | `11` / `22` | **都能过**（11 / 22） | 发射失败 `__builtin_choose_expr with non-constant condition` | 真缺口（旧后端同尺能过 ⇒ 不许进 out-of-scope）；且 `1`/`0`/`3>2`/`2+3==5` 四种条件**都能折**，只缺 `sizeof` 与 `constant_p` 两条折叠 ⇒ 现有诊断文案对 `sizeof(long)==8` 是**错的**（它是常量表达式），属误导型诊断。**改动面已核到很窄**：我读了 `em_cexpr_val` 的骨架，它对未知节点一律 `return 0`（=不是常量）而**不会静默折成 0**，`AE_INT/AE_CHAR/AE_BOOL/AE_CAST/AE_UNARY(NEG/POS/NOT/BNOT)/AE_BINARY(算术+移位+位运算+关系)` 都齐 ⇒ 缺陷 2 只差 `AE_SIZEOF`（以及 `__builtin_constant_p` 的显式口径）一条折叠，不是结构性重写 |
| 3 | `typedef int myint; _Generic(v, myint: "my", int: "int", default: "d")` | **gcc 直接拒绝** | 静默给 `my` | 静默给 `my` | 与旧后端持平（不算退步），但 C11 6.5.1.1p2 是 constraint violation ⇒ 应显式 `em_todo(ambiguous _Generic association)`，别静默挑一支 |

缺陷 1 的**范围很窄**（对照组全对：控制表达式是数组 lvalue、指针变量、struct 值、字符串字面量时都选对支），
指向 `em_lvalue_conv`/`em_generic_ctrl`/`em_gen_cmp` 对 **`AE_ADDR`（一元取地址）结果类型**的判同
——`&a` 推出来的 `int *` 与关联表里写的 `int *` 没判成同一类型（大概率是两侧 `AstType` 的
构造路径/flags 不同，或 `em_ptr_arr_*` 把 `&a` 误走了数组退化分支）。
**排产**：sub-055 就地修（只许碰 `std/analysis/{ast,parse,emitc}.c6`），验收要求上述 6 段代码
逐字落成最小语料并给「改前→改后」三方值对照；`_Generic` 的这三类形态要进**补语料工单**
（进 `c6c/tests/c99/*.c6` 那条 c6 语料线还是 `tests/c/*.c` 纯 C 线，取决于形态是否含 c6 专有语法——
本批三条全是纯 C，应进 `tests/c/` 让 `c99-diff.sh` 直接吃到）。

### 批次 14（C-C）—— `cleanup_attr`：声明属性 → 作用域退出调用（3 文件，大）⚠ ast.c6 + parse.c6 + emitc.c6

三层缺口，不是「发射层不认 cleanup」一句话：**解析层故意拦截**（`ps_skip_attrs_ex` 认得
`cleanup` 但直接 `ps_err`，注释原文「作用域退出调用要发射层补」——**这条线发射层一直没接**）
+ **表示层无槽位**（`AstDecl` 没有 cleanup 字段，`Parser` 只有 `attr_packed/attr_aligned`）
+ **发射层无 lowering**（`EmClean` 只承载 defer 的 `AstStmt*`，`em_var_decl` 没有按变量注册的入口，
for-init 不建块）。6 处报错覆盖 3 个不同语法位置（块内声明、声明符后、for-init）。
落法：`AstDecl` 加 `Str cleanup`；`ps_skip_attrs_ex` 加第 4 个出口参数并在 `quiet>0`（试解析探测）
时**不填**，否则 for-init 那段属性前置探测会被污染；`EmClean` 加 `fn/var/kind`，
`em_run_cleanups_range` 在 `body==0` 时发 `fn(&var);`（变量名必须用声明时同一写法，
别用 `em_name_lookup` 反查——同名 shadow 会错）；**for-init 只在真有 cleanup 时合成块**
（零变化红线：现有 97 条 for 的产物文本不许变）。`return`/`goto` 路径已走 `em_run_cleanups_*`，
是回归重点（cleanup 与 defer 共用同一个数组与 scope 栈）。
验收：尺子 `103/1/1 → **104/0/1**`（**口径已更新**：本批原写 `102/1/1 → 103/0/1`，那是
`tls_atomic` 还在 `native-only.txt` 时的分母 103；批次 16 摘行后可比集变 **104**，
见提交 `fec5cb3`）；`cleanup_attr` 的 32 行 stdout 与 gcc **逐字节一致**
（md5 `a7b090a7bb23048e753d819fcd7514ab`）；`c99ext` 的 defer/errdefer 25 条不许动。
语料未覆盖需补测的两条：cleanup 作用域内 `return`、`goto` 跨 cleanup 作用域。

> **三批合完的账面预期**：`99/4/1 → 103/0/1`，即新后端在可比集上与旧后端**完全齐平**；
> 叠上 `native-only.txt` 那 5 条 asm 行的回收（批次 11 已具备发射能力，正在实测），
> 可比集还可能从 103 扩到 108。**这是「可以删旧后端」的核心凭据**。

### 批次 14（C-C）的落地记录（2026-12-16，`3e6d6a2` 合入）

**这是可比集上的最后一条：新后端 ast 尺子由 `103/1/1` 追平到 `104/0/1`，与旧后端完全齐平。**

改动分三层（规格里判断的三层缺口全部成立，不是「发射层不认」一句话）：
`ast.c6` `AstDecl` 加 `Str cleanup`；`parse.c6` 的 `ps_skip_attrs_ex` 加第 4 个出口参数回填
（**`quiet>0` 试解析时一律不填**，否则 for-init 那段属性前置探测会被污染），并删掉
「语法认得，但作用域退出调用要发射层补」那 6 处 `ps_err`（改前 `cleanup_attr.c` 的
`--parse-dump` 就是 **nerr=6**，改后 **nerr=0**）；`emitc.c6` 的 `EmClean` 加 `fn/var/kind`、
`em_run_cleanups_range` 在 `body==0` 时发 `fn(&var);`，**for-init 只在真有 cleanup 时合成块**。

monitor 自己树的凭据（不采信工人自报）：
- **行为 oracle**：`c6c/tests/c/cleanup_attr.c` stdout md5 **`a7b090a7bb23048e753d819fcd7514ab`**，
  **gcc 原生 / c6c native / 新后端产物三方逐字节相同**；语料文件头列的三个坑
  （说明符属性作用于每个声明符、for-init 的 `continue` 不清 / `break` 清、
  `continue` 目标是外层循环而 switch 层与循环体层的 cleanup 都要跑）全对。
- **两条语料没覆盖、我自补的**：cleanup 作用域内提前 `return`（`clean 2 n=0|clean 1 n=1|ret=7 n=2`）
  与 `goto` 跨 cleanup 作用域跳出（`clean 1 n=0|clean 2 n=1|done n=2 r=2`）——
  **都是三方逐字节相同**（逆序清理与跳出清理的形状正确）。
- **零变化红线**：**109 份**不含 cleanup 的既有语料，改前/改后 `--emit-c99 --single-c` 产物
  **逐字节全等 109/109**（合成块没有污染既有 for 的产物文本）。
- 尺子 legacy **104/0/1** 一字未动、ast **104/0/1**；普查 **发射 110/110**、严格 **84/110**；
  `c99cli` 101/0、`c99ext` **25/0**（defer/errdefer 与 cleanup 共用同一个 `EmClean` 数组与 scope 栈，
  这 25 条是本批最重要的回归防护）；unit 尺 21/0/0 与 16/5/0、失败清单逐字不变；
  `ctest -L c6c -LE perf` 7/7、`-L daily` 5/5；selfhost **c6c2 == c6c3 逐字节 4,243,680**。
- 出口计数：`em_todo(self` **101→104**、`ps_err(self` **35→40**。

**遗留（我抓到、工人没报，另开 F-0c）**：控制流已被 `continue`/`break`/`return`/`goto` 终结时，
块尾 cleanup **又重发了一遍** —— `sw()` 的 `case 0:` 里 `… continue;` 之后还跟着一条
`done_int(&inner);`（不可达死代码），宿主严格口径因此报
`error: this statement may fall through [-Werror=implicit-fallthrough=]`
⇒ `cleanup_attr` 在普查严格那一口径仍红（84 而非 85）。行为不受影响（三方 stdout 相同），
但这是发射层的形状缺陷，修法：终结路径上跳过块尾清理的发射。

### 批次 F-0b / F-0c 的落地记录（2026-12-16，`891a4e2` 合入）

F-0（`90525a7`）只做了「静默 → 响亮」，这一笔补上它剩下的两处 + C-C 的产物形状缺陷 + CLI 折叠文案：

| 项 | 改前（我树实测） | 改后 |
|---|---|---|
| ① TLS 非常量初值 | `static __thread int *p = &g;` emit **rc=0 写产物** → 宿主 `error: initializer element is not constant` | **rc=1、不落盘**，`thread-local static initializer is not a link-time constant @ 2` |
| ② 直接调用字面量 | `int(int x){…}(41)` emit rc=0 发 `c6_clos_new(…)(41)` → 宿主 `called object is not a function or function pointer`（native/旧后端都能跑出 42） | **rc=1、不落盘**，`direct call of a function literal (closure ABI not wired) @ 4`；止血层次是 `case AE_CALL` 的 **callee 闸**（不是 `AE_FN_LIT` 表达式位置） |
| ③ 块尾重复清理 | `case 0: { …; continue; done_int(&inner); }` —— 控制流终结后又发一遍清理，留不可达死代码，宿主严格口径报 `this statement may fall through` ⇒ `cleanup_attr` 在普查严格那一口径**红** | 加 `EmitC.flow_dead`：`AS_RETURN/AS_BREAK/AS_CONTINUE/AS_GOTO` 发射后置 1，`em_pop_scope` 见 1 **跳过清理发射但仍回退 `n_cl` 计数**；`case/default/label` 入口与各循环出口清 0 ⇒ 死清理 **0 处**、严格 **rc=0 告警 0**、**行为 md5 仍是 `a7b090a7…`** |
| ④ CLI 折叠诊断 | `report_parse_errors` 三处硬编码「解析器没认出这个构造」，真实 `ps_err` 文案只能在 `--parse-dump` 看见 | 透传原文成 `file:line:col: error: <ps_err 消息>`；空槽/空串保留旧字面量兜底；`pp_locate` 的完整映射留给 N1-b |

**③ 里有一个次序陷阱，值得单独记**（写工单时我没想到、工人踩对了）：
**`AS_FOR` 的 `flow_dead` 清零必须排在 hoist 块的 `em_pop_scope` 之前** ——
否则 for-init 声明的 cleanup 会因为在清零前就弹出作用域而被**整体跳过**，
表现是「条件自然变假」那条正常退出路径上漏清（静默资源泄漏，比原缺陷更难查）。

凭据（我树）：两把尺子仍 **104/0/1 与 104/0/1 齐平**；普查 **发射 110/110**（没有任何语料被新出口打死）、
**严格 84 → 85**；**20 份无关语料产物逐字节全等**；`--parse-dump` 6 份里只有被改的 `emitc.c6` 自己变；
`c99cli` 101/0、`c99ext` 25/0、unit **21/0/0** 与 **16/5/0**（清单逐字不变）、ctest **7/7**、daily **5/5**、
selfhost **`c6c2 == c6c3` 逐字节 4,243,680**；出口计数 `em_todo(self` **104→106**、`ps_err(self` 40 不变。

**① 的圈定是保守的**（别误读成「TLS 初值全查了」）：只拦本批复现的形状
（取址/直读/调用等），`static __thread int v = gg;`（静态存储期初值读普通全局）
与非 ICE 的二元/三元初值**仍放行**；**③ 的可达性取「标号即入口清零」的保守口径**，
跨函数/循环回跳的真 CFG 可达性属后续批次。**② 的真跳板 `c6_fnwrap_*` 接进调用点是 F-1**
（sub-067 在跑）。

### 批次 F-1 的落地记录（2026-12-16，`36c766f` 合入）—— 闭包 ABI 真接通，且**走的是我预判错的方向**

F-0/F-0b 只做到「静默段错误 → 响亮失败」。F-1 是正主：让不捕获的 `fn` 字面量真发出能跑对的 C。

**我（和 sub-068 的工单）原本以为真修 = 把现成跳板 `c6_fnwrap_*` 接进调用点。这个方向是错的。**
`c6_fnwrap_N` 是「跳板里存一份 env、再调 `head.code(head.env, …)`」的形状 ——
一旦一个 TU 里有多个闭包交替调用，共享 env 就会串值，那是**把响亮失败换成静默错值**
（正是本阶段反复退回的那条红线）。F-1 实际做法是**根本不产生闭包对象**：

> 不捕获的字面量 → 直接发成签名完全一致的普通 C 函数 `c6_fnp_N(形参)`，
> 站点取它的名字（退化就是函数指针）。**无 `void *c6_env` 隐藏首参、无 cenv 结构体、无 thunk、
> 无静态槽存 env**（我实测 `grep -E 'static [a-z0-9_]+ \*?c6_(env|clos)|g_env|last_env|env_slot'` 命中 0）。

**五条同时成立才真发**（缺一即回退到原 `em_todo`，保留响亮）：
1. `ncap == 0` —— 捕获表是 `em_collect_*` 沿字面量体对每个 `AE_IDENT` 与局部作用域表比对出的
   **自由变量清单**（实测引用分析，不是「看起来没捕获」的近似）；
2. `sn_drop == 0` —— `em_sn_add` 表满时记账，作用域丢过名字就**不据此**判「不捕获」；
3. 站点是普通 C 函数指针且 `em_fnsig_same()` **逐项**相同 —— 底层 `em_ftype_same` 逐层比
   `const/volatile/restrict/atomic`，`int(void)`/`int()` 归一；
   ⚠ **绝不能拿 `em_type_same` 当判据，它整条不看限定符**；
4. **看不到原型就不猜**（`qsort`、就地调用）：按字面量自己声明的签名发，
   让宿主拿 `<stdlib.h>` 真原型去查，签名写错宿主当场报错；
5. 无变元/可失败/嵌套/托管捕获/超容量；落在闭包位点则 `taint=1` 作废整条判定。

**它纠正了我工单里的一条前提，我也实测证实**：改前 `n_struct.c6` **不是** rc=1 响亮失败，而是
**emit rc=0 落盘** + 宿主严格两条错（`braces around scalar initializer`、
`ISO C forbids initialization between function pointer and 'void *'`）+ **行为尺 run `rc=139` 段错误**
（native 出 `op=5`）⇒ F-0 的「初始化表逐成员」扫描漏掉了**标量成员上的冗余花括号组**这一形状。
教训：**止血批自报的「覆盖 N 个位点」不等于每个位点的所有形状都堵住了**，
形状矩阵要自己造反例去撞（`{ { lit } }` 这种冗余花括号是我没想到的）。

凭据（我树实测）：**五条正控三方逐字节同值**（`lit=42`/`arg=12`/`op=5`/`1 2 3 4 5 6`/就地 `42`，
严格口径告警全 0）；**两条反证仍 rc=1 不落盘**（带捕获、两不同签名都带捕获交替调用）；
两把尺子仍 **104/0/1 齐平**；25 份无关语料 **rc 变 0 条、16 份有产物 md5 全等**；
普查 **110/110、严格 85/110**（红名单一字未变）；unit **21/0/0** 与 **16/5/0**（无变差）；
`c99cli` 101/0、`c99ext` 25/0、ctest **7/7**、daily **5/5**、selfhost **4,243,680 一字未变**
（`emitc.c6` 还没桥进 c6c，改它本就不该动 c6c 自举产物 —— 这个数变了才说明出事了）；
`em_todo(self` **106→106**（一个位点没拆，只加了「能不能真发」的前置判定）、`ps_err(self` 40 不变、
新增 `c6_fnp_` 发射点 **7** 处。

**刻意保留的响亮失败（工人交代、我核实为既有缺陷、非本批引入）**：
① 函数指针**数组** declarator 本身发错（`int (*t[2])(int)` → `int32_t (*table)(int32_t)[2]`，
   **不含任何字面量**也能复现，改前后同样坏）⇒ 数组元素位**刻意不接通**，
   否则就是把 rc=1 换成 rc=0+坏产物；② **返回函数指针** declarator 同病；
   ③ 推断声明 `heavier = lit;` 走闭包路径且文件作用域变量排在定义前。
三条都要靠另开一批修 `em_type_decl` 才能收口。`examples/fn_lit_demo.c6` 的 `em_todo` 由 5 处降到 **1 处**
（只剩可失败的 `divi`），仍 rc=1 不落盘。

### 冲突面小结

| 批次 | 触碰文件 | 与并行任务的冲突 |
|---|---|---|
| 1 | emitc.c6 | **⚠ 重合**（并行任务正在做） |
| 2, 5, 6, 7, 9 | emitc.c6 / c6rt / parse.c6 | ⚠ emitc.c6 部分需等并行任务合入 |
| 3, 4, 8 | parse.c6（+emitc.c6 少量） | 无冲突（emitc.c6 侧改动很小） |
| 11 | emitc.c6 + parse.c6 | ⚠ 与移植通道的 emitc.c6 一刀重合，须串行 |

批次 1-4 合计救活 **18/35**（51%，其中 generic_fn 只改善报错、不算救活）且几乎不动 ABI；批次 5-7 才进入运行时 ABI 区，是「替换能否交付」的真正门槛。

### 批次 16（E-1）—— `__thread` 上行：缺口只在**前端一层**（2 文件，小，运行时零改动）

**这条推翻了我先前写在 `c99-legacy-removal.md` 门槛 4 的结论**（原话是「挡箭牌从三类缩到一类，
只剩 `__thread`」）。sub-048 实测 + **我在自己树上逐条复现**：

| 用例 | native | 旧后端 `--emit-c` 产物 | 新后端（ast） |
|---|---|---|---|
| `c6c/tests/c/tls_atomic.c` | **rc=33** ✔ | 发射 rc=0、1,203,835 B、`cc -w -O1` 编译过、**运行 rc=33** ✔ | **rc=1、无产物**，四处 `error: 解析器没认出这个构造`（5:21 / 6:15 / 7:13 / 11:14） |
| 两线程读写同一 `__thread`（sub-048 探针） | rc=55 | rc=55 | 无产物 |
| 块内 `__thread` 存储期 | rc=2 | rc=2 | 无产物 |

把 `tls_atomic` 摘出 `native-only.txt` 后跑整轮尺子：**legacy `一致 104 / 不一致 0 / 跳过 1`**、
ast `99 / 5 / 1`（红名单多出的就是 `tls_atomic(c99-emit)`）。
⇒ 按登记表自己的口径（「旧后端在同一把尺子上也过不了」才可登记），**`__thread` 不够格进
out-of-scope，它是新后端真缺口**。旧后端唯一的 TLS 死角是 `-emit-header`（`c6c/src/header.c6:1386-1387`
硬拒，因为 native 的 TLS 影像是手写 `%fs` 方案不是 ELF TLS）——**切到新后端在这块不倒退，反而变简单**
（新后端发的是宿主真 TLS，头文件里 `__thread` 是普通声明）。所以门槛 4 上最后一类挡箭牌也撤了。

**根因不是基址注册、不是初始化落地、不是链接可见性**（三个候选缺因全部排除，见下），
而是 `std/analysis` 前端**根本不认识这三个词**：`grep -c '__thread' std/analysis/lex.c6` = 0、
`std/analysis/parse.c6` = 0（关键字表 `lex.c6:186-205` 无、说明符循环 `parse.c6:4052-4060` 无），
于是 `__thread` 落进 `parse.c6:4249` 的 `TK_IDENT → t_named()` 兜底被当**类型名**，声明被拆坏
（变量名错取成 `int`、`init=0` 初值丢失），报 `expected ';' after a declaration`
（`parse.c6:7130`/`:8425`），CLI 折叠成「解析器没认出这个构造」后 rc=1 不写产物
（`examples/c6c99.c6:876-883`）。`_Atomic` 在同文件是第二个缺口（`ast.c6:123 AST_TF_ATOMIC`
全仓 0 写点），`tls_atomic.c:7` 当场炸——**这两个必须同批修**，否则 tls_atomic 整条绿不了。

排除三个候选缺因的实证：新后端今天能过的产物里 `static int32_t a = 11;` 手工改成
`static __thread int32_t a = 11;`，严格 `gcc -std=c99 -O2 -pedantic -Wall -Wextra -Werror`
rc=0、运行 rc=15 与 native 一致；再按 tls_atomic 完整形状（含块内 `__thread int *p = &a;`）造的
探针同样严格编译 rc=0、运行 **rc=33** ⇒ 宿主 cc/glibc 自己就把初值、基址、跨 TU 可见性全包了，
**运行时（`c6c/lib/rt.c6`、c6rt）需要改 0 行**，不依赖批次 5（GC）也不依赖批次 6（async/thread）。

**落点（行号级）**：
1. `std/analysis/parse.c6:4058`（`ps_typespec_raw` 说明符循环，`KW_EXTERN` 之后）加
   `__thread` / `_Thread_local` / `thread_local` → `spec_flags |= AST_DF_THREAD_LOCAL;
   static_seen = 1; ps_adv; continue;`（仿 `:4061-4065` 的 `__inline` 形状）。
   `static_seen = 1` 借现成通路解决「块内必须 static」：块内 `:7106`、顶层 `:8405` 的
   `is_static ? AST_DF_STATIC` 自动落位。**不加新字段**——`ast.c6:229 AST_DF_THREAD_LOCAL` 已存在，
   透传通路（`d->flags = spec_flags | ...`）也是现成的。
2. 同一循环加 `_Atomic` → `qflags |= AST_TF_ATOMIC; ps_adv; continue;`。发射层
   `em_quals`（`emitc.c6:4451-4459`）只认 const/volatile/restrict，天然不发它 —— 与旧后端
   `c6c/src/parse_expr.c6:351`「接受并丢弃」同口径。
3. `std/analysis/emitc.c6:6900-6904`：删掉 `em_todo(self, "thread-local", d->line)`，改在
   storage-class 发完之后（`:6912-6921` 段末）、`:6922 em_type_decl` 之前补
   `if (d->flags & AST_DF_THREAD_LOCAL) em_str(self, "__thread ");`。
4. `std/analysis/emitc.c6:4132-4150 em_extern_var`（`extern ` 在 4146）**也要发 `__thread`**，
   否则多 unit 与 `:10297` 分支的产物当场 TLS mismatch（同 TU 报
   `non-thread-local declaration of 'g' follows thread-local declaration`；跨 TU 是
   `ld: TLS definition ... mismatches non-TLS reference`，两条都实测）。
5. 块内形状（本批唯一非平凡处，≈8–12 行）：`em_var_decl` 的 `:6951-6963` 初值分支前加
   「`in_function && AST_DF_THREAD_LOCAL` ⇒ 只发 `static __thread T n;`，初值由调用点
   `:7531-7536` 的 AS_DECL 循环补发独立一句 `n = init;`」。依据：块内 `__thread` 的语义是
   **每次执行重新初始化**（native/旧产物 rc=2；发成声明内静态初始化得 3，值对拍当场红），
   且 `__thread int *p = &a;` 的 `&a` 本来就不许进静态初始化（gcc `initializer element is not
   constant`；native 侧 `c6c/src/parse_stmt.c6:941-944` 同样硬拒）。

**三条实测红线**（宿主当场拒的形状，写在这里防懒实现）：
- 拼写只能发 `__thread`：`gcc -std=c99 -pedantic -Wall -Wextra -Werror` 下 `__thread` **过**
  （gcc 对 `__` 前缀扩展不做 pedantic 告警，clang 19 同口径也过），而 `_Thread_local` 报
  `ISO C99 does not support '_Thread_local'`、`_Atomic` 报
  `ISO C99 does not support the '_Atomic' qualifier` ⇒ **两个都不许发进产物**
  （和批次 12 的 `__alignof__` vs `_Alignof` 是同一条纪律）。
- **顺序**：`__thread static int a;` → `error: '__thread' before 'static'` ⇒ 必须发在存储类之后。
- **每条声明都得带**：见第 4 点。

**规模与风险**：`parse.c6` 6–10 行、`emitc.c6` 10–16 行，合计 **16–26 行**。风险面是
`static_seen = 1` 会顺带亮 STATIC 位 ⇒ 回归重点是现有绿条产物文本逐字节不变（只有真写
`__thread` 的源码才走新路径）。**sub-046 判 `emitc.c6:6902` 是死分支这件事复核成立**
（全仓 `AST_DF_THREAD_LOCAL` 只有定义 + 一处读、无写点），但理由要说准：不是「静默发成普通
static」，而是 parse 期就 2 条错、rc=1 无产物；真补时若只加 flag 不修声明拆坏，会造出更糟的
**静默错**（变量名取成 `int`、初值丢失）——本批的危险类注意事项在此。

**验收**：可比集 **103 → 104**（`native-only.txt` 摘掉 `tls_atomic`）；legacy 期望
`104 / 0 / 1`（sub-048 已实测）；ast 在 C-A 之后是 `100/3/1`，本批后 **`101/3/1`**
（分母 +1，红名单不变）；`llvm-diff.sh` 期望 +1 一致；`c99cli` 101/0、`c99ext` 25/0；
值对拍三方 stdout+rc 逐字节（native 33 / 旧 33 / 新 33），并核产物
`grep -c '_Thread_local\|_Atomic' = 0`、`grep -c '__thread static' = 0`。
**建议同时补 2 条语料**（现语料只盖单线程 + 一个局部指针）：两线程各自读写同一 `__thread`
变量（native/旧 55）、块内 `__thread` 的重初始化次序（native/旧 2）——按补语料工单一起走，
避免中途改分母。
表侧由 monitor 改：`native-only.txt:17` 行删 + `:4-5` 理由重写、
`c99-diff.sh:54-56` 与 `llvm-diff.sh:33-35` 的同款抄写、
`c99-out-of-scope.txt:52-53,103` 里「旧后端同样做不到」的定性**撤回**（那是照抄没跑三向）。
另记一处账本勘误：`emitc.c6` 从来不在 `c6c/src/`（它在 `std/analysis/`），登记表与本仓若干
文档里 `c6c/src/emitc.c6:8905` 这类写法要改。

## 出口盘点：91 处 `em_todo` 与后续批次 N1–N9（2026-12-15，sub-046 只读普查，monitor 复核）

> **⚠ 2026-12-16 本节的条数已过期：实测是 95 处调用点（`grep -c 'em_todo(' std/analysis/emitc.c6` = 96，
> 含 `:709` 定义）。91→95 不是行号漂，是**条数**漂：C-B（`2ff5ccf`）给 emitc 净增 4 处
> （`_Generic has no matching association`、`ambiguous _Generic association`、
> `__builtin_choose_expr condition not foldable`、`_Generic controlling type unknown`）。
> 下面 §行号 一律按「函数名 + 可 grep 锚点串」用，别抄裸行号。
> 复核与三批切分见本节末尾「### N1 复核（2026-12-16，sub-056 之前的只读盘点 sub-058）」。

全仓 `em_todo(self, …)` 调用点 **91 处**（`grep -c em_todo` = 96 行里 1 处是函数定义、4 处是注释）。
用 161 个语料文件普查 + 26 个 C 探针 + 41 个 c6 探针逐条定位，分类：

| 分类 | 数 | 备注 |
|---|---|---|
| 死分支（parse 产不出/被提前过滤） | **8** | `6902` thread-local（parse 无 `_Thread_local`，flag 从不置位）、`7482` AD_INTERFACE、`7503` AD_MACRO（宏被 pp 吃掉，AST 无该节点）、`7508` 顶层 default、`6511`/`6546`/`8852` 三处 default（可达 kind 全覆盖）、`8823` AS_CO |
| 偏死·防御性出口 | 9 | 今天触发不了但**建议保留**（6113/6202/6288/7012/7564/8098/8103/4373 等） |
| 语料已覆盖 | 12 | async/await/spawn/new@、AT_GENERIC、AE_UNKNOWN、AE_ALIGNOF、AS_DESTRUCT、foreach_iter、catch 类型未知 |
| **真盲区（探针实测触发）** | **39** | 见下候选批次 |
| 容量守卫 | 6 | 5 处 16KB 前缀名池 + try/catch >16 |
| 存疑未造出用例 | 17 | 多数是 `em_hoist_walk` 的细分位置——**不能判死判活** |

普查只触发了 **11 条不同消息**（161 文件 137 rc=0 / 24 rc=1）——91 处出口里绝大多数在今天
的真实语料里是冷的，这也是「按语料计数会严重低估工作量」的原因。

**位置信息（删除门槛 2）的真实账**：**0 处带 file、0 处带 col**。第 3 参：87 处传真实节点
`line`、3 处传条件值（`node ? node->line : 0`，可能落 0）、**1 处硬编码 0**（`5619`）；另有
**4 处传 `self->line`**（`3626`/`3734`/`3869`/`7089`）——那是**输出缓冲游标**（`em_ch` 遇 `\n`
自增、声明边界重置），**不是源码行，位置会漂**。所以有可靠行号的只有 83/91。
好消息：`EmitC` 已有 `file/col` 字段、AST 节点全带 `line+col`，改动集中在 `em_todo` 一个函数
加 91 个第 3 参；CLI 侧 `report_todos`（`examples/c6c99.c6:119-143`）**已经在打 `MSG @ 行号`**，
缺的只是 file 与 col（`c99-legacy-removal.md:351` 的「只报总数」措辞据此已更正）。

### 无出口静默错 8 条（比显式失败更危险：产物编得过、跑得出、结果错）

| # | 构造 | 三向对拍（monitor 已复核第 1 条） | 判定 |
|---|---|---|---|
| **1** | **`case 1 ... 5:` GNU 区间** | **native `ok=15` / gcc `ok=15` / 旧后端产物 `ok=15` / 新后端产物 `ok=1`**，`rc=0` 无诊断 | **静默值错**——根因**不在 parse**（我早先在这里写「`... 5` 在 parse 阶段就没进 AST」是**错的**：`parse.c6:7863-7875` 已把上界解析并存进 `AS_CASE.expr2`，`:9599` 还有自测断言说它非空）。真正两处：`emitc.c6:8703` 的 `case AS_CASE:` 只发 `s->expr` **从不读 `expr2`**（`expr2` 全文件只出现在 `:2524`/`:2962`/`:8881`），而 `ast.c6:2816` 的 dumper 也只打 `expr` ⇒ **骗过了我用来取证的脚手架本身**（我据此把批次 15 估成前端重写）。产物退化成 `case 1:` |
| 2 | 元组字面量赋给元组变量 `(int,int) t = (1,2);` | 产物 `struct c6_tuple_… t = 1, 2;` → `cc: invalid initializer` | 静默坏产物：被解析成**逗号表达式**而非 `AE_TUPLE_LIT`，所以 `6535` 那个出口根本不触发 |
| 3 | 闭包临时值调用 `mk()(3)` | 产物里 `static int32_t k` 声明在使用它的 `c6_fn_0` **之后** → `'k' undeclared` | 静默坏产物（声明顺序），`6113` 的 `em_simple` 守卫没拦住 |
| 4 | 变参函数指针→闭包 | **静默包 thunk、ABI 凑巧对**；而旧后端**明确报错** `a variadic function pointer cannot be wrapped into a closure` | **比旧后端退步 + 丢一条已有诊断**：`4373` 的守卫看的是**目标闭包签名**而非**源函数签名**，永远拦不住 |
| 5 | 非 async 函数体里的裸 `co;` | 产物逐字 `co;` → `'co' undeclared`；旧后端报「未声明的标识符」 | 静默坏产物（`8823` 死分支的另一面） |
| 6 | 接口/闭包临时值接收者 `pick(2).area()` | 产物 `Circle_area(&pick(2))` → 对临时值取地址，非法 C | 静默坏产物 |
| 7 | 全局闭包初始化 | 产物是**非常量初始化器** | 静默坏产物（旧后端同样限制，需按尺子分流） |
| 8 | 结构体内联方法的 `this` | 已有 MVP 通路（`emitc.c6:7009`「emitted as plain function」）但 `this` 未映射 | 文档措辞要从「不支持」改成「**发坏 C**」 |

外加 `计算 goto`（`&&lab`/`goto *p`）与 `typeof(类型)` 两处 **parse 直接拒**，而旧后端两者全能过
（p01 与 gcc 一致 ok=111；typeof 结构体指针 ok=9）——按登记口径「旧后端能过 ⇒ 真缺口」，
批次 10 把计算 goto 记成「语料无用例暂不排」是**站不住的**，已撤销该定性。

### 批次 13 的落地记录（2026-12-16，`2ff5ccf` 合入；v1 退回、v2 通过）

**v1（sub-049）退回的三条，v2（sub-055）全部修好**——关键是第一条踩的是本阶段反复写死的红线：

| v1 的问题 | 我复验的实测 | v2 的做法 |
|---|---|---|
| **把「显式发射失败」换成「静默选错支」** | `_Generic(&a, int *: "pi", default: buf)` 改前 `rc=1` 报 `未支持构造: AE_UNKNOWN`；v1 变 `rc=0` 且产物打 `[]`（源码真值 `[pi]`） | `em_generic_ctrl` 里**把取址排在 `em_expr_type` 之前**：`em_expr_type` 对 `AE_UNARY` 是透明的（`emitc.c6:2070-2077` 直接 `return t` 返回**被指类型**），先走它就把 `&a` 拿成 `int` → 两条关联都不相交 → 静默落 default。`&x` 已是右值，左值转换对它是恒等映射；`&arr` 另挡一层，防 `int (*)[4]` 被 `em_lvalue_conv` 退化成 `int *`；`&f` 按 6.5.3.2p4 与 `f` 同型 |
| **`__builtin_choose_expr` 条件折叠缺 `sizeof`** | v1 报 `未支持构造: __builtin_choose_expr with non-constant condition`；**根因不是漏了折叠入口**——`em_cexpr_val` 已覆盖 `AE_INT/CHAR/BOOL/CAST(非浮点)/UNARY(NEG/POS/NOT/BNOT)/BINARY(算术·移位·位运算·关系)`，未知节点一律 `return 0`（**不会静默折成 0**），只缺 `AE_SIZEOF` 一类 | 补 `AE_SIZEOF` 两处折叠 + `__builtin_constant_p` **复用 `em_expr` 里那条同一定值口径**（不另起一套判据） |
| **typedef 等价误判静默选支** | v1 对 `typedef int myint; _Generic(v, myint:"my", int:"i", ...)` 静默选一支 | 新增 `EM_GOK_AMBIG`，重叠时报**显式** `ambiguous _Generic association`（源程序 gcc 同样拒编，方向一致） |

**monitor 在自己树的复验凭据**（不采信工人自报）：
两把尺子 **ast `102/1/1`（只剩 `cleanup_attr`）/ legacy 红线 `103/0/1` 一字节未动**；
十条正控值对拍全对（`&a`→`[pi]`、default 换串仍 `[pi]`、`sizeof(long)==8`→`11`、
`__builtin_constant_p(x)`→`22`、`_Generic(&a, int (*)[4]:)`→`[pa4]`、`&buf` 取 `char (*)[8]:`→`[pa8]`、
`(char)1`→`[c]`、字符串字面量→`[ps]`、typedef 歧义→显式 ambiguous）；
产物外壳 grep `_Generic`/`__builtin_choose_expr` 三份均 **0**；
`--parse-dump` 9 份改前/改后**逐字节 0 差异**；`c99cli` **101/0**、`c99ext` **25/0**、
`-L c6c -LE perf` **7/7**、`-L daily` **5/5**、`selfhost` **`c6c2 == c6c3` 逐字节相同（4,234,184 B）**；
C 语料普查 **发射 108/110、严格 83/110**（工人自报 82，我逐份核 25 条严格红名单后是 83）。

**v2 自己交代的未收项**（别当已解决，已排进后续批次）：被丢弃支里 `static` 函数唯一引用会触
`-Wunused-function`；关联表兼容但不同类型现在报 ambiguous，但**限定符并集**与**匿名聚合判匹配**
未实现；**嵌套 `_Generic` 未实测**；`ub.c6` 不 walk `gens`（少报不误报）；
`ps_pure_expr` 对 `AE_GENERIC` 一律判不纯（少折，保守方向）。
新加的 `_Generic` 正控语料 r1–r9/s1–s10 留在 `$TMPDIR/rb/`，属「补语料工单」范围——
**纯 C 的进 `tests/c/` 走尺子，c6 专有构造只能进 `c6c/tests/c99/*.c6` 走 `c99test`**
（尺子只遍历 `tests/c/*.c`，往那里放 `.c6` 会静默不进账）。

### 批次 15（D-1）：`case X ... Y` 区间——危险类，优先级高于 C-C（C-B 已合入）

第 1 条不是「新后端少支持一个构造」，而是**同一段构造在旧后端算对、在新后端算错且不吭声**，
且今天没有任何语料覆盖它 → 两把尺子都看不见。
根因**在 emitc 不在前端**（本节 2026-12-16 由 sub-053 复证、monitor 抽验后订正，
原先写的「parse 只取第一个表达式、`...` 之后的界被丢弃」**是错的**）：
`parse.c6:7863-7875` 已把上界解析并存进 `AS_CASE.expr2`（`:9599` 还有自测断言非空），
而 `emitc.c6:8703` 的 `case AS_CASE:` 只 `em_expr(s->expr)`，**从不读 `expr2`**
（`expr2` 在 emitc 里只被 `:8881` 的 `AS_FOREACH` 区间降级用到）→ 产物退化成 `case 1:`。
误导源头是 dumper：`ast.c6:2816` 打印 `AS_CASE` 时同样只 `du_expr(s->expr)`，
所以 `--ast-dump` 看着像「AST 里没有右界」。**当初我据此把本批判成前端重写，代价估高了一个量级。**

修法（比原计划小得多，且**必须 C99 干净**——不能直接发 `case 1 ... 5:`，那是 GNU 扩展，
过不了 `-std=c99 -pedantic`）：
1. `emitc.c6:8703`（以及 `:8685` 的 switch 内联标号扫描分支）读 `s->expr2`，
   常量整数界情形**展开成 `case 1: case 2: case 3: case 4: case 5:`** 共用同一段 body；
   非常量/枚举/浮点界显式 `em_todo` 失败（**不许退回静默**）。
2. `ast.c6:2816` 顺手补打 `expr2`，否则下一个读 dump 的人会被同一处骗倒。
3. 绿条产物文本不变（无 `expr2` 的普通 case 走原路径）。

**验收硬条件**：
- 四方值对拍（native / 手写 gcc / 旧后端产物 / 新后端产物），不能只跑尺子的 stdout 比对——
  没有语料时它是绿的。已复现的四个变体都在 `/media/winger/_dde_data/tmp-probe/silent/silent/`：
  `s1a_range`（`100 100 100 0 0 100` → 新产物 `100 0 0 0 0 0`）、
  `s1b_overlap`（重叠区间 `10 10 20` → `0 0 0`；注：gcc 对源码本身报 duplicate case，
  c6 前端比 gcc 宽松）、`s1c_fall`（区间+贯穿 `3 2 -1` → `-1 2 -1`）、
  `s1d_afterdef`（区间在 default 之后 `99 7` → `7 7`）——**同一根因，无第二种错法**。
- **语料要进哪条线**：`c99-diff.sh` 只遍历 `c6c/tests/c/*.c`（纯 C 语料），而区间 case 这些构造是
  **`.c6`**，进不了那把尺子 ⇒ 必须落进 c6 语料线（`c6c/tests/c99/*.c6`，由 `c99test` 消费）
  才算真门禁。排产时与「补语料工单」并做，别默认加了 `.c` 就完事。

### N1 复核（2026-12-16，sub-058 只读盘点；monitor 对我树 spot-check 全命中）

sub-058 那一单没写仓库任何文件（交付就是报告本身），四条关键实测我逐条在自己树上复验过：

| 结论 | 我的复验命令与结果 |
|---|---||
| 调用点 **95** 处（91 是 C-B 之前的数） | `grep -c 'em_todo(' std/analysis/emitc.c6` → **96**（95 调用 + `:709` 定义）；`git show 2ff5ccf -- std/analysis/emitc.c6 \| grep '^+.*em_todo('` 抓到那 4 条净增 |
| **列号是白拿的，`lex.c6` 零改动** | `std/analysis/lex.c6:95 int col; /* 1 起 */`、`:246 self->col = 1`、`:248 self->col++`；`std/analysis/ast.c6` 有 30 处 `col`（`set_pos` 逐个抄）；`std/analysis/parse.c6:3356 set_pos(&self->b, self->tok.line, self->tok.col);` |
| `self->line` 那 **4 处不是源行号**，是**输出缓冲游标** | `grep -n 'em_todo(self,.*self->line'` → 4；`struct EmitC` 的 `line/col` 由 `em_ch()` 每吐一个 `\n` 自增。sub-058 的反证很硬：往引用方文件顶部插 10 个空行（源行号全体 +10、代码一字未改），诊断仍是 `module symbol name pool @ 1274/1275/1276` **纹丝不动** |
| 另有 1 处硬编码 0 | `:6347 em_todo(self, "AE_TUPLE_LIT without tuple type", 0);` |
| `pp_locate` 这条翻译通路**现成且已在用** | `examples/c6c99.c6:871 if (pp && pp_locate(pp, line, col, &loc) && loc.line > 0)` |

**比「缺 file」更硬的一条新发现（务必别让它在排期里丢掉）**：
`->line` 本身是**预处理后的缓冲坐标**，不是源文件行号——语料里只要出现 `#include`/块注释等
指令，行号就整体错位。sub-058 的受控实验（同一 `await` 构造，真行号 → 打印值）：
块注释+引号 include **−6**、块注释+系统头 **−6**、20 行块注释+引号头 **+20**、
只有指令无注释 **0**、无指令（含注释）**0**；真实语料量化（`std/**` + `examples/*` 共
**219 条 TODO / 30 个文件**）：`AE_AWAIT` 行号命中 **3/40（7%）**、`async function` **2/28**。
⇒ **N1 的正确形状是三段，不是「给 em_todo 加个参数」就完事**：

1. **N1-a**（只 `std/analysis/emitc.c6`，≈110 行）：签名加 col、输出 `@ <path>:<line>:<col>`
   （`em_path()` 现成），并把 §2 那 5 处「手上没节点」的站点穿线（`em_qual_ref` 已有 `e` 零成本；
   最贵的是 `em_ref_sym`→`em_ref_type_name`→`em_iface_name` 这条 3 签名 / ~12 调用点的链）。
2. **N1-b**（只 `examples/c6c99.c6`，≈40–60 行）：`report_todos()` 走该 unit 的 `PpResult` +
   `pp_locate` → 打 `<file>:<line>:<col>: error: 未支持构造: …`，与 `report_parse_errors` 同格式。
   **N1-b 不是可选项**：只做 N1-a 的话，带 file 了但**行号仍有 93% 是错的**。
3. **N1-c**（只 `c6c/tests/c99-ext.sh` ≈30 行 + 刷文档里 `grep -o 'TODO emitc: [^@]*@ [0-9]*'`
   那三处探针口径）：钉住「含块注释 + 引号 include 的语料触发 `AE_AWAIT`，stderr 的
   `file:line` 必须等于真行号」这条回归。
   依赖顺序 **a → b → c**；与在跑的 sub-056 同文件（emitc.c6），**必须排在它之后重取行号**。

三条待补测（sub-058 自己标了「未证实」，别当已知）：
① `self->file` 在全部 95 处是否都非空（`em_path()` 空则打 `?`；判据：全量跑 `std/**`+`examples/*`
的 `--emit-c99`，`grep '未支持构造.*@ ?'` 期望 0 命中）；
② `em_iface_name` 10 个调用点里余下 4 个是否都有节点可传；
③ 改 marker 文本对 110 条 C 语料的严格编译口径（`gcc -std=c99 -O2 -pedantic -Wall -Wextra -Werror`）
有无影响——它只在失败路径发 TODO，理论零风险，但没人跑全量证过。

### 后续批次（按「删旧后端的最小必要集」排序）

| 批次 | 内容 | em_todo 数 | 规模 | 依赖 | 删旧后端必需？ |
|---|---|---|---|---|---|
| **N1 位置出口（=硬门槛 2）** | `em_todo` 发 `file:line:col`、CLI 逐条打印、4 处 `self->line`/硬 0 改传节点位置 | 0（91 处全受益） | 小（≈150–250 行） | 无 | **必需**；风险**零**（TODO 只写失败路径缓冲，99 条绿条产物不含 TODO） |
| **N2 死分支清理** | 删 8 处 DEAD（含 `7481-7484` 那段丢标号的死代码），9 处 DEF 加注释或改断言 | 17 | 小（≈80 行删除） | 无 | 建议（顺带把「AD_INTERFACE 出口从未生效」这件事从账上摘掉） |
| **N3 纯 C99 本体** | 语句表达式 `({})`、`_Generic`（=C-B）、`_Alignof`+packed（=C-A）、typeof 全位、AT_UNKNOWN、块内聚合定义、asm 保不住出口、AE_UNARY 三分支拆位、**case 区间（=批次 15）** | 9 + 区间 | 大 | ast.c6 / parse.c6 | **必需**（这些旧后端全能过） |
| **N4 try/catch 提升器** | 通用临时量化替换 13 个位置特判 + 6465/7610/8047/8053 + `err` 作表达式 | 25 | 大（≈500–700 行） | 可能加 c6rt 错误槽 helper | 否（可比集 try 已过），但 c6 行为等价需要 |
| **N5 闭包家族** | csig 支持 fallible/variadic、捕获类型系统（`@T`/own/weak/shared→GC）、数组捕获、嵌套/变参字面量、`4373` 改看**源**签名 | 15 | 大 | **依赖 GC 批次 5** | 闭包语料必需 |
| **N6 元组+f-string+切片基量** | 动态下标、元数不符、f-string 三态、**逗号表达式误当元组字面量**（上表第 2 条） | 10 | 中 | ast.c6 元组表示 | 部分必需 |
| **N7 接口面** | 无 vtable 转换、成员不存在、临时接收者（上表第 6 条）守卫补全 | 4 | 小-中 | 无 | 建议 |
| **N8 并发/async 大区** | async/await/co/spawn/task/thread/err 语句/defer 越块/foreach 迭代器 | 13 | **最大**（批次 6 ≈1500+ 行） | c6rt + `lib/rt.c6` ABI | 否（可比集无 async） |
| **N9 容量守卫** | 5 处名池 + `MAX_TRY`，并给 ~20 处**无出口的静默截断**补 em_todo（slices/tuples/vis/iface/gen/ifvt/syms/reqs/tests/scopes/td_early） | 6 + 20 | 小 | 无 | 建议必需——真实工程会撞 320 符号/16KB 池 |

**与文档的对账**：`docs/reference/c99-backend.md` 有 4 处该销账（嵌套元组 `((int,int),int)` 实测
已 SAME；结构体内联方法措辞；`#define` 之外 c6 宏声明同理被 pp 消化；「只报总数」的旧措辞），
并把上面 8 条静默错补进「已知限制」——已按此更正。

## 附录：诊断工具（/tmp，不入库）

- `/tmp/parity/run.sh` —— 51 文件 × 3 组合扫描，产出 `/tmp/parity/matrix.txt`。
- `/tmp/parity/probe.c6` —— 补丁版 c6c99 CLI：发射失败时把 `em_todo` 缓冲的 C 落盘再返回 0（`/tmp/parity/pw/*.c`）。
- `/tmp/parity/probe2.c6` —— 打印 `parse.c6` 的 `prog->first_err` 真实文本 + 每个错误位置的源码行。
- `/tmp/parity/w/<b>_{A,B,C}/` —— 新后端三组合产物与 cc.log；`/tmp/parity/old/<b>/` —— 旧后端产物与 cc.log。
- `/tmp/parity/repro/` —— 最小复现片段（元组类型/泛型应用/`struct X!error`/`catch (e)`/`new`/fn-literal 各一组）。

---

## 批次 IMPORT（`8360b33`）与批次 补语料（`8015466`）落地记录

### IMPORT：新后端第一次能吃多模块
补之前的事实（我实测）：`emitc.c6` 对 `AD_IMPORT` 是直接 `return`（C 产物里一个字节都不产），
`parse.c6:9292 ps_import_decl` 只记名不解析文件，驱动层 `examples/c6c99.c6` 的单元列表
**只含命令行显式传入的文件** ⇒ 后果是「发射 rc=0、产物里 `unknown type name` 一片」的
**静默假成功**（`examples/stdasync5.c6` 改前 rc=0 但产物含 8 处 unknown；
`std/container/bag.c6` 改前 rc=0 但含 18 处 unknown）。

两半改法：
- **B（驱动层）**：`imp_note/imp_find_name/imp_find_unit/imp_mod_rel/imp_parse_one/imp_discover/`
  `imp_walk/imp_inc_cap/mod_name_of` —— DFS **后序** `program_add_unit`
  （环靠「先记账再递归」+ `MAX_IMP=256` / `AST_MAX_IMPORTS=64` 兜底），
  找不到源**响亮告警一次**并按「import 只带声明」出片；
  **闭包只在 `--single-c` 生效**，逐文件 / `--dump-ast` / `--check` 一条指令都不走；
  文件 IO 全部留在驱动层（`std/analysis` 六文件 `fopen` 全 0 是设计边界，没破）。
- **A（发射层）**：`em_program_all` 三条共享定义趟各补 `self->cur_unit = u; self->ctx_unit = 0;`
  （全文 `cur_unit` 赋值点 **3→6**）。根因是定义点前缀走 `em_def_sym → em_owner_unit`
  （`ctx_unit ? : cur_unit`），而 `em_scan_program` 跑完 `cur_unit` 停在**最后扫到的 unit** 上
  ⇒ 所有 unit 的**定义**按那个 unit 的前缀发、**引用**按真 owner 发（两套名）。
  **这是「静默给错值」类**：`em_type_defs_unit(u)` 形参带着 `u`，里面却不用它。

取证纪律（两条都值得记进 skill）：
- 「**三种命令行顺序都过**」才是 A 的专属证据——只过一种不算（工人撤掉 A 重建同源对照树报
  `cc_err=15 / unknown=8`、定义塌成 `m1__word`/`m1__Point`）。
- 单 unit 语料下 `cur_unit` 本来就等于那个 `u` ⇒ **104 条尺子一条都照不到这个 bug**；
  这是「尺子齐平 ≠ 多模块可用」的实证。

### 补语料：把两条刚接通的通路写进门禁
- `tests/unit/cases/clos_*.c6` **14 份**（全部自断言：`run.sh` 只比退出码不比 stdout）
  + `c6c/tests/c/case_range_*.c` **3 份** + `c99-cli.sh` §22 八条 `value_case`×`text_pin`。
- **`text_pin` 是 F-1 通路唯一的形状回归保护**：正向钉 `static int32_t c6_fnp_0(int32_t v)`
  与 `= c6_fnp_0;`，反向钉 `!:c6_clos_new(sizeof`、`!:struct c6_cenv_`
  （不捕获就不许出现闭包环境）。改前门禁对 F-1 的覆盖是 **0 处**。
- 新分母：尺子 **107/0/1**（两把都齐平）、普查 **113/113 / 严格 87**、
  unit **49/0/0** 与 **44/5/0**（失败仍原来那 5 条）、`c99-cli` **139/0**。
- 一条**已知形状**记在这（不是本批引入，也不挡合并）：区间 case 展开后没打跌落标记，
  `case_range_fallthrough` 严格口径报 2 条 `-Werror=implicit-fallthrough`——
  **行为是对的**（三方同值 `fall 3 2 -1`、rc=0），属「fallthrough 注释发射」pending。
- 另一条**既有缺陷**记在 stage-f §切默认批：`--single-c` 下**互相不 import** 的两个命令行模块，
  原型趟发裸名（`int32_t n1__f1(struct P1 p);` vs 定义 `struct n1__P1`）→ 4 error；
  属 `em_protos_program` 的跨 unit owner 归属，不在 IMPORT 批那三条定义趟内。
