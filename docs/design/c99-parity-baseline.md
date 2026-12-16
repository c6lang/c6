# C99 后端对等基线复测（阶段 F 删除门槛依据）

> 本轮复测时间 **2026-12-15**，树 = 本 worktree HEAD `6b5364a`，宿主 `cc` = gcc 15.2.1（`/usr/bin/cc`），44 核并行 ≤ 8。
> **只读**：未改任何既有文件；新建文件只有本文一份。所有数字都是本轮真跑产出（原始 TSV 在仓库外
> `$TMPDIR=/media/winger/_dde_data/tmp-probe/base-66859/`，含每份产物、每份编译日志、每次运行的 stdout）。
>
> 用途：给阶段 F（删 `c6c/src/c99.c6`、让 `c6c --emit-c` 直出可读 C99）一份**同一时刻、同一棵树、同一把尺子**
> 的基线。口径与 `c99-legacy-removal.md` §6.5、`c99-stage-f-plan.md` §3/§6 对齐，可直接替换那两份里分批测的数。

## 结论

### 总计表

**尺子一：`tests/*.c6` 语料 51 个**（native 参照 = `c6c <f> [-I…] <f> <伴生 TU> -o bin`，native 自身 51/51 编好）

| 组合 | 发射成功 | 严格编译全过 | +`-Wno-unused-function` | +再去 `-Wno-unused-variable` | 可链接 | 行为一致 | **行为不符** |
|---|---|---|---|---|---|---|---|
| A `--single-c` + inline | 30 / 51 | 11 | 21 | **26** | 1 | 1 | **0** |
| B 逐文件 + inline | 30 / 51 | 11 | 21 | **26** | 1 | 1 | **0** |
| C 逐文件 + `shared` | 30 / 51 | 11 | 21 | **26** | 1 | 1 | **0** |
| 旧 `--emit-c`（同口径参照） | 50 / 51 | 0 | 0 | 0 | 46 | 44 | **2** |

**尺子二：`c6c/tests/c/*.c` 语料 110 个 → 可比集 103**（可比集口径 = `c99-diff.sh:29-37,44`：
减 `native-only.txt` 5 条（`btc_bitops` `cmpxchg16b` `mmio_readasm` `xadd_btsimm` `xchg_matching`；
原第 6 条 `tls_atomic` 的豁免行已随批次 16 摘掉 —— 新后端自 `7abd858` 起真发 `__thread`，
摘行后实测 legacy 104/0/1、ast 103/1/1，见提交 `fec5cb3`）+ compile-only 1 条（`builtin_memcpy`）
⇒ **可比集 104**（本文件早先写的 103 与「native 参照 103/103」是摘行前的口径，保留作历史）。

| 组合 | 发射成功 | 严格编译全过 | +`-Wno-unused-function` | 现行门禁 `cc -w -O1` | 行为一致 | **行为不符** |
|---|---|---|---|---|---|---|
| A `--single-c` + inline | 73 / 103 | 55 | 55 | 73 | 73 | **0** |
| B 逐文件 + inline | 73 / 103 | 55 | 55 | 73 | 73 | **0** |
| C 逐文件 + `shared` | 73 / 103 | 55 | 55 | 73 | 73 | **0** |
| 旧 `--emit-c`（同口径参照） | 103 / 103 | 0 | 0 | 103 | 103 | 0 |

### 这轮数说明什么（结论要点）

1. **可比集行为一致 = 73/103，与门槛 0 合入后记录的 73/103 完全吻合**——那批修复（自动 typedef、解析层五修、
   slice/去重/迭代器、门槛 0 的 12 条）确实已生效；本轮**没有新增静默错值**。
2. **`--c99-runtime=inline|shared` 与 `--single-c|逐文件` 在两把尺子上都不是变量**：A/B/C 三列每个数字逐个相同
   （含发射失败名单）。差异只来自「构造本身不支持」，不来自运行时装法。旧文档里 B/C 与 A 的差值是
   **绝对路径口径造成的假差**（见「与旧数字的差异说明」第 4 条）。
3. **删除门槛 1（行为一致率回到 103/103）还差 30 条发射失败**，且这 30 条**每一条都有确切诊断**：
   8 条卡在 `em_todo`（构造不支持）、22 条卡在解析层（语法没接）。没有一条是「说不清为什么失败」。
4. **严格编译这把尺子上旧后端自己就是 0/103**——旧产物结构性带 `unused-label`（每份 724 条量级）+
   `unused-function` + `cast-function-type`，`-Werror` 必炸。所以「产物过 `-std=c99 -pedantic -Wall -Wextra -Werror`」
   只能作为**新后端的绝对质量线**，不能当新旧对比的门槛；新旧对比必须用现行门禁 `cc -w -O1`。
5. **产物已完全脱离旧形态**：34 份新产物里 `R(` / `FR[` / `D[` / `__asm__` 命中 **0 / 0 / 0 / 0**，
   旧产物同一批是 1,564,293 / 28,084 / 129,637 / 715。「可读」这把尺子已经满足。
6. **最大的一块空白在 c6 语料的运行面**：51 个里只有 1 个（`test-block.c6`）的产物带可执行入口，
   其余 **29 份发射成功的产物根本没有 main**——因为 `AD_TEST` 还没发射（`std/analysis/emitc.c6:5314`
   只写注释 `(MVP: test block not emitted)`）。所以 c6 语料上「行为一致」这把尺子实际只测到 1 条，
   **旧后端在同一把尺子上测到 44 条**。这是删除前最该补的覆盖面，不是发射器的正确性缺口。

## 危险项：值错而不知

**判定**：产物过了编译（严格或 `cc -w -O1` 任一口径），但运行 stdout/rc 与 native 参照不符。

| 语料 | 测到行为差异的样本数 | **值错而不知** |
|---|---|---|
| `c6c/tests/c/*.c` 可比集 103 | 73 | **0 条** |
| `tests/*.c6` 51 | 1 | **0 条** |

- **本轮静默错值 = 0 条**，与门槛 0 合入时记录的「8 → 0」一致，没有回归。
- `c99-legacy-removal.md` §6.5 记的 8 条（`signed_load` `unary_promote` `vla_param` `vla_multi`
  `const_builtin` `const_usual_conv` `paren_string_init` `c99_pp`）本轮**全部复测通过**：
  逐字节 stdout + rc 与 native 一致（`signed_load` 那条 int8/int16 符号扩展的老坑没有再犯）。
- **但这不是「行为面 0 风险」**，而是「可测面 0 风险」：c6 语料 29 份发射成功的产物**没有入口**，
  运行面完全没测到；C 语料另有 30 条发射失败、18 条严格编译不过。危险项为 0 的前提是「编译过 + 跑得起来」。

### 顺带记两条**不是**危险项、但值得点名的运行面观察

| 用例 | 现象 | 归属 |
|---|---|---|
| `test-block.c6` | 新后端唯一可跑通的 c6 样本：严格链接因 `helper defined but not used` 失败，`-w` 档链接后运行与 native 逐字节一致（rc=0） | 属「未发射 test 体」的连带，不是值错 |
| 旧后端 `fstr.c6` / `gc_thread.c6` | 旧后端 `--emit-c` 产物运行与 native **不符**：`fstr` 打 `c6c: free(): 不是 malloc/realloc 的指针`、rc 3 vs 0；`gc_thread` 卡死被 timeout 杀（rc 124 vs 0） | **旧后端自身的运行缺陷**，本轮实测。删除时不构成门槛，但说明「旧后端 100 % 绿」只在 `c99-diff` 的 C 语料上成立 |

## em_todo 命中聚合

`em_todo(self, kind, line)`（`std/analysis/emitc.c6:567`）向缓冲写 `/* TODO emitc: <kind> @ <line> */` 并
`nerr++`；`emitc_finish` 在 `nerr > 0` 时返回 **-2，但缓冲内容照样写出去了**。而 `c6c99` 官方 CLI 在第一趟
（只量长度的那趟）就因为 `emitc_errors() > 0` 打印「发射失败：有 N 处未支持构造」并 `return 1`，**把带 TODO
的产物丢掉**——所以逐构造证据必须用一个打过补丁的 CLI 副本才拿得到（见「复现方法」）。`emitc.c6` 里
89 处 `em_todo` 调用点，下面是本轮**实际命中**的。

### `tests/*.c6` 语料（21 条发射失败全部有归属）

| 构造名（`em_todo` 的 kind / 解析层拦下点） | 命中文件数 | 涉及文件 |
|---|---|---|
| `async function` | 10 | `async` `async_frame` `async_highfd` `async_state` `foreach` `foreach_iter` `gc_async` `task_method` `thread` `tuple_async` |
| `AE_AWAIT` | 9 | `async` `async_frame` `async_highfd` `async_state` `foreach` `foreach_iter` `gc_async` `task_method` `tuple_async` |
| `AE_UNARY op` | 8 | `async_frame` `async_state` `foreach_iter` `gc` `gc_async` `gc_drop` `gc_return` `generic_fn` |
| `AT_GENERIC` | 2 | `generic` `generic_scope` |
| 解析层拦下：`expected an expression` | 2 | `closure` `err_ids` |
| `catch operand type unknown` | 2 | `generic_fn` `generic_scope` |
| `AS_CO` | 1 | `async` |
| `AS_DEFER (needs block scope)` | 1 | `defer_scope` |
| `AS_DESTRUCT (rhs is not tuple)` | 1 | `tuple_async` |
| `AS_FOREACH (iterator unsupported)` | 1 | `foreach_iter` |
| `AS_SPAWN` | 1 | `thread` |
| `AS_TASK` | 1 | `async` |
| `AS_THREAD` | 1 | `thread_handle` |
| 解析层拦下：`expected ';' after a declaration` | 1 | `fn_lit` |

### `c6c/tests/c/*.c` 语料（30 条发射失败全部有归属）

| 构造名（`em_todo` 的 kind / 解析层拦下点） | 命中文件数 | 涉及文件 |
|---|---|---|
| 解析层拦下：`expected an expression` | 12 | `braced_string_array` `c99_init` `cleanup_attr` `init_bound` `kernel_builtins` `kernel_init` `qualifier_types` `range_desig_expr` `range_string_ptr` `union_designated_nested` `union_init` … |
| `AS_ASM` | 7 | `btc_bitops` `cmpxchg16b` `invlpg` `ltr_clflush` `mmio_readasm` `xadd_btsimm` `xchg_matching` |
| 解析层拦下：`expected ';' after a typedef` | 4 | `complex` `func_typedef_param` `u128_compound` `u128_union_halves` |
| `AT_TYPEOF` | 3 | `glob_addr_paren` `typeof_func` `typeof_qualifier` |
| 解析层拦下：`expected ';' after a declaration` | 3 | `global_addr` `tls_atomic` `widecharlit` |
| `AE_UNKNOWN` | 2 | `generic_array_decay` `ternary_npc` |
| 解析层拦下：`expected a punctuator` | 2 | `elvis_op` `regress_all` |
| 解析层拦下：`expected a type` | 2 | `pragma_macro_arg` `trigraph` |
| `AE_ALIGNOF` | 1 | `packed_size` |

> 可比集边界：上表里的 `btc_bitops` `cmpxchg16b` `mmio_readasm` `xadd_btsimm` `xchg_matching` `tls_atomic`
> 属于 `native-only.txt`（在可比集 **外**）——剔掉它们后，可比集 103 条里的发射失败正好 **30 条**。
> `builtin_memcpy` 属 compile-only。上表按**语料全集**统计，所以条数比 30 大。

**两种模式（`--single-c` 与逐文件）的命中集合完全一致**（两把尺子上都一致）。也就是说剩下的缺口是
**构造性的**，不是「某种模式多支持一点」。下一批工单按上面的文件数排序取头几条即可，优先级建议：

1. `async function` / `AE_AWAIT` / `AS_*`（协程面）：c6 语料 10 个文件的唯一拦点。
2. `AE_UNARY op`：8 个文件，且多半是协程态里的取地址/移动语义，跟着第 1 条一起解。
3. `AS_ASM`：C 语料 7 个文件全在 `native-only.txt` 附近（内联汇编），**可以永久不做**——旧后端在这 7 条上
   也只是靠原样透传 `__asm__`。
4. 解析层拦下的 22 条（C 语料）+ 3 条（c6 语料）：语法没接，跟 `em_todo` 无关，单独一批。

## 语料级明细

### `tests/*.c6`（51 行 × 新 A 组合 / 旧后端）

列义：`新 发射` 失败时括号里是 `c6c99` 报的未支持构造数；`可运行` = 产物里有 `main` 定义且链接成功；
`—` = 该组合下没测到（无产物或无入口）。

| 用例 | 新 发射 | 新 严格 | 新 +nou | 新 可运行 | 新 行为 | 旧 发射 | 旧 严格 | 旧 可运行 | 旧 行为 |
|---|---|---|---|---|---|---|---|---|---|
| `async` | ❌（50 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `async_frame` | ❌（21 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `async_highfd` | ❌（2 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `async_state` | ❌（12 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `closure` | ❌（? 处） | — | — | 否 | — | ✅ | ❌ | 否 | — |
| `data_zero` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `defer` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `defer_iserr` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `defer_reent` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `defer_scope` | ❌（1 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `defer_thread` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `enum_scope` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `err` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `err_ids` | ❌（? 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `fn_lit` | ❌（? 处） | — | — | 否 | — | ❌ | — | 否 | — |
| `foreach` | ❌（3 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `foreach_head` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `foreach_iter` | ❌（6 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `foreach_module` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `fstr` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ❌ |
| `gc` | ❌（2 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_async` | ❌（15 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_chain` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_drop` | ❌（1 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_field` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_own` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_return` | ❌（4 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `gc_thread` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ❌ |
| `gc_type` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `generic` | ❌（3 处） | — | — | 否 | — | ✅ | ❌ | 否 | — |
| `generic_fn` | ❌（5 处） | — | — | 否 | — | ✅ | ❌ | 否 | — |
| `generic_scope` | ❌（2 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `iface_agg` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `interface` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `macro` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `method` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 否 | — |
| `module` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `module_single` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `slice` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `struct_copy` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `task_method` | ❌（4 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `test-block` | ✅ | ❌ | ✅ | 是 | ✅ | ✅ | ❌ | 是 | ✅ |
| `thread` | ❌（2 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `thread_handle` | ❌（1 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `try` | ✅ | ❌ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `tuple` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `tuple_async` | ❌（12 处） | — | — | 否 | — | ✅ | ❌ | 是 | ✅ |
| `tuple_error` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `tuple_thread` | ✅ | ✅ | ✅ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `typename` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |
| `weak` | ✅ | ❌ | ❌ | 否 | — | ✅ | ❌ | 是 | ✅ |

### `c6c/tests/c/*.c` 可比集（103 行；三组合数字逐个相同，故只列 A）

| 用例 | 源严格 | 新 发射 | 新 严格 | 新 -w | 新 行为 | 旧 发射 | 旧 严格 | 旧 -w | 旧 行为 | 新后端失败原因 |
|---|---|---|---|---|---|---|---|---|---|---|
| `addr_of_global` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[incompatible-pointer-types]:error: initialization of ‘struct ops *’ from  |
| `aggr_byval` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `aligned_string_global` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `alloca_runtime` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `arith_conv` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[format,sign-compare]:error: comparison of integer expressions of differen |
| `array_index` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `array_ptr` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `auto_type` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `bits` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `braced_string_array` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `break_continue` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `builtin_bits` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `builtin_bswap` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `builtin_overflow` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `builtin_overflow_ptr` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `builtin_strlen` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `bundled_headers` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[unused-but-set-variable]:error: variable ‘x’ set but not used [-Werror=un |
| `c99-semantics` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[address,missing-field-initializers,sign-compare,tautological-compare]:err |
| `c99_init` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `c99_pp` | 告警 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `call` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `char_buf` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `charlit` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `cleanup_attr` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `complex` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected ';' after a typedef |
| `compound` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `compound_lit_array` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `const64` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `const_array_typedef_member` | 干净 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[discarded-qualifiers]:error: initialization discards ‘const’ qualifier fr |
| `const_builtin` | 干净 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[]:error: variably modified ‘arr’ at file scope [-Werror]\|lenient |
| `const_uac_divmod` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `const_usual_conv` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[sign-compare]:error: comparison of integer expressions of different signe |
| `constfold_uac` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `decl_init` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `decl_ptr_typedef_fnptr` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `designator_array_len` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `divmod` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `do_while` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `elvis_op` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected a punctuator |
| `empty_agg_init` | 告警 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `fact` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `fib` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `for_sum` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `func_typedef_param` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected ';' after a typedef |
| `generic_array_decay` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AE_UNKNOWN` |
| `glob_addr_paren` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AT_TYPEOF` |
| `glob_compound_lit` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[pedantic]:error: initializer element is not constant [-Werror=pedantic]\|l |
| `global_addr` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected ';' after a declaration |
| `global_scalar` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `global_str` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `global_zero` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `host_headers` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[return-type]:error: unknown type name ‘ssize_t’\|lenient |
| `init_bound` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `init_member_array_decay` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `invlpg` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AS_ASM` |
| `is_constexpr` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[pointer-arith,unused-variable]:error: invalid application of ‘sizeof’ to  |
| `kernel_builtins` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `kernel_init` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `logic` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `ltr_clflush` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AS_ASM` |
| `member_named_after_type` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `mixed_const_arith` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `mixed_runtime_arith` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `nested_if` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `packed_size` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AE_ALIGNOF` |
| `paren_string_init` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `plain_c_header` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `postfix_lit` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[tautological-compare]:error: self-comparison always evaluates to false [- |
| `pragma_macro_arg` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected a type |
| `ptr_basic` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `ptr_diff` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `qualifier_types` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `range_desig_expr` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `range_string_ptr` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `realworld` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[format,implicit-fallthrough,incompatible-pointer-types]:error: passing ar |
| `regress_all` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected a punctuator |
| `ret42` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `selfref_init` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `shift_overflow` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[pedantic,shift-count-overflow]:error: left shift count >= width of type [ |
| `signed_load` | 干净 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[format]:error: format ‘%lld’ expects argument of type ‘long long int’, bu |
| `sizeof_cast` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `static_local_selfref` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `string_scan` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `strnlen` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[implicit-function-declaration]:error: implicit declaration of function ‘s |
| `struct_return` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `sym_sub_const` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `ternary_npc` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AE_UNKNOWN` |
| `trigraph` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected a type |
| `typedef_multi` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `typeof_func` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AT_TYPEOF` |
| `typeof_qualifier` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | `AT_TYPEOF` |
| `u128_compound` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected ';' after a typedef |
| `u128_union_halves` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected ';' after a typedef |
| `uint_cmp` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[sign-compare]:error: comparison of integer expressions of different signe |
| `unary_promote` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `union_designated_nested` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `union_init` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `unnamed_bitfield` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `varargs` | 干净 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected an expression |
| `vla_multi` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[sign-compare]:error: comparison of integer expressions of different signe |
| `vla_param` | 告警 | ✅ | ❌ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | strict[sizeof-array-argument]:error: ‘sizeof’ on array function parameter ‘a’ wi |
| `while_sum` | 干净 | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |  |
| `widecharlit` | 告警 | ❌ | — | — | — | ✅ | ❌ | ✅ | ✅ | 解析层：expected ';' after a declaration |
## 产物体量

样本 = `tests/*.c6` 全 51 + 额外 5 份 std/接口样本。新 = `--single-c --c99-runtime=inline`，旧 = `c6c --emit-c`。
标记列同「结论」第 5 条（本轮新产物四项全 0）。

| 源文件 | 新 字节 | 新 行 | 旧 字节 | 旧 行 | 旧/新 | 新残留标记 `R(`/`FR[`/`D[`/`__asm__` |
|---|---|---|---|---|---|---|
| `vec` | 6,813 | 198 | 2,039,734 | 66,682 | 299× | 0 0 0 0 |
| `strbuf` | **发射失败** | — | 1,762,746 | 57,227 | — | — |
| `str` | 36,789 | 1,108 | 1,606,473 | 52,241 | 44× | 0 0 0 0 |
| `async` | **发射失败** | — | 1,458,836 | 47,130 | — | — |
| `fs` | 17,340 | 550 | 1,414,009 | 46,306 | 82× | 0 0 0 0 |
| `try` | 21,248 | 603 | 1,401,388 | 46,331 | 66× | 0 0 0 0 |
| `fstr` | 16,182 | 464 | 1,396,615 | 45,445 | 86× | 0 0 0 0 |
| `mem` | 14,645 | 444 | 1,357,020 | 44,109 | 93× | 0 0 0 0 |
| `err` | 17,074 | 503 | 1,343,341 | 43,961 | 79× | 0 0 0 0 |
| `generic` | **发射失败** | — | 1,340,244 | 43,415 | — | — |
| `foreach_iter` | **发射失败** | — | 1,338,901 | 43,564 | — | — |
| `async_state` | **发射失败** | — | 1,338,317 | 43,112 | — | — |
| `async_frame` | **发射失败** | — | 1,325,439 | 42,621 | — | — |
| `tuple` | 8,693 | 228 | 1,324,654 | 42,925 | 152× | 0 0 0 0 |
| `method` | 18,440 | 494 | 1,324,050 | 43,275 | 72× | 0 0 0 0 |
| `slice` | 8,626 | 228 | 1,309,662 | 42,405 | 152× | 0 0 0 0 |
| `foreach` | **发射失败** | — | 1,306,644 | 42,409 | — | — |
| `gc_async` | **发射失败** | — | 1,301,905 | 41,955 | — | — |
| `typename` | 9,577 | 265 | 1,299,301 | 42,168 | 136× | 0 0 0 0 |
| `defer_iserr` | 16,338 | 539 | 1,292,576 | 41,919 | 79× | 0 0 0 0 |
| `closure` | **发射失败** | — | 1,291,448 | 41,798 | — | — |
| `thread` | **发射失败** | — | 1,290,438 | 41,715 | — | — |
| `defer` | 9,927 | 327 | 1,281,148 | 41,600 | 129× | 0 0 0 0 |
| `gc` | **发射失败** | — | 1,277,332 | 41,407 | — | — |
| `interface` | 13,298 | 367 | 1,273,644 | 41,133 | 96× | 0 0 0 0 |
| `err_ids` | **发射失败** | — | 1,271,953 | 41,246 | — | — |
| `generic_fn` | **发射失败** | — | 1,267,916 | 40,821 | — | — |
| `macro` | 4,858 | 125 | 1,265,261 | 40,964 | 260× | 0 0 0 0 |
| `task_method` | **发射失败** | — | 1,258,575 | 40,503 | — | — |
| `defer_scope` | **发射失败** | — | 1,258,061 | 40,669 | — | — |
| `tuple_async` | **发射失败** | — | 1,255,941 | 40,310 | — | — |
| `gc_return` | **发射失败** | — | 1,252,624 | 40,435 | — | — |
| `foreach_head` | 4,650 | 135 | 1,250,968 | 40,399 | 269× | 0 0 0 0 |
| `weak` | 3,091 | 96 | 1,250,325 | 40,258 | 405× | 0 0 0 0 |
| `gc_thread` | 7,631 | 220 | 1,250,033 | 40,224 | 164× | 0 0 0 0 |
| `gc_field` | 3,671 | 117 | 1,246,961 | 40,118 | 340× | 0 0 0 0 |
| `thread_handle` | **发射失败** | — | 1,246,459 | 40,126 | — | — |
| `module` | 5,789 | 161 | 1,246,301 | 40,146 | 215× | 0 0 0 0 |
| `gc_drop` | **发射失败** | — | 1,246,012 | 40,135 | — | — |
| `gc_chain` | 14,041 | 421 | 1,244,995 | 39,492 | 89× | 0 0 0 0 |
| `generic_scope` | **发射失败** | — | 1,238,642 | 39,769 | — | — |
| `enum_scope` | 3,313 | 94 | 1,238,299 | 39,976 | 374× | 0 0 0 0 |
| `defer_reent` | 7,690 | 243 | 1,233,417 | 39,724 | 160× | 0 0 0 0 |
| `defer_thread` | 7,785 | 227 | 1,232,432 | 39,616 | 158× | 0 0 0 0 |
| `gc_type` | 3,707 | 115 | 1,232,382 | 39,739 | 332× | 0 0 0 0 |
| `gc_own` | 3,052 | 103 | 1,232,171 | 39,536 | 404× | 0 0 0 0 |
| `tuple_error` | 8,746 | 269 | 1,230,004 | 39,560 | 141× | 0 0 0 0 |
| `tuple_thread` | 4,704 | 139 | 1,228,732 | 39,457 | 261× | 0 0 0 0 |
| `data_zero` | 3,678 | 103 | 1,226,354 | 39,436 | 333× | 0 0 0 0 |
| `iface_agg` | 4,869 | 158 | 1,224,100 | 39,270 | 251× | 0 0 0 0 |
| `foreach_module` | 5,563 | 170 | 1,223,791 | 39,311 | 220× | 0 0 0 0 |
| `async_highfd` | **发射失败** | — | 1,219,381 | 39,077 | — | — |
| `test-block` | 4,959 | 136 | 1,217,914 | 39,081 | 246× | 0 0 0 0 |
| `module_single` | 2,272 | 80 | 1,207,872 | 38,723 | 532× | 0 0 0 0 |
| `struct_copy` | 2,193 | 81 | 1,206,085 | 38,650 | 550× | 0 0 0 0 |
| `fn_lit` | **发射失败** | — | **发射失败** | — | — | — |

合计（新发射成功 34 份 / 旧发射成功 55 份）：

| | 新 `c6c99 --emit-c99` | 旧 `c6c --emit-c` |
|---|---|---|
| 总字节 | 321,252 | 71,899,826 |
| 总行数 | 9,511 | 2,323,624 |
| 中位体量比（旧/新，按可双测的 34 份） | — | **163×** |
| 残留旧形态 `R(` / `FR[` / `D[` / `__asm__` | **0 / 0 / 0 / 0** | 1,564,293 28,084 129,637 715 |

> 注意解读方式：旧产物每份都自带一坨**常量级**运行时（`unsigned char D[8388608u]` 声明 + 全部 helper +
> `__asm__` 里的 trampoline），与源文件大小几乎无关——`data_zero.c6`（源 30 行）旧产物 1,226,354 B，
> `async.c6`（源 251 行）旧产物 1,458,836 B，只差 19 %。新产物大小与源大小同阶。
> 所以「体量小 163×」不是压缩率，而是**旧后端有 ~1.2 MB 固定开销，新后端没有**。

## 复现方法

> **纪律**：所有中间产物只落在仓库外的 scratch；本轮 `S=/media/winger/_dde_data/tmp-probe/base-66859`。
> 全程没有在本 worktree 里建任何目录/文件（`git status --porcelain` 只有本文一条 `??`）。
> 并行度 ≤ 8（`xargs -P 4..6`），没有跑 `ctest -L c6c` 全套（883 s）与 `-L regression` 全量。

### 0. 构建树

```sh
cmake -S . -B build -DC6_ENABLE_TCC=OFF >/dev/null && cmake --build build -j 8 >/dev/null 2>&1
# 实际二进制在 c6c/build/：c6c(4,144,732 B)、c6c99(3,252,040 B)、libc6c.{a,so}、stdub
```

### 1. 三把尺子的公共口径

```sh
ST="-std=c99 -pedantic -Wall -Wextra -Werror"     # 用户指定的严格口径（无 -O2：旧产物 1.4 MB，带 -O2 单文件要 18.6 s）
NOU="$ST -Wno-unused-function"                    # 放宽一档（必须注明）
NOUV="$NOU -Wno-unused-variable"                  # 再放宽一档，只为把「真错」和「未发射 test 体带来的未引用」分开
LE="-w -O1"                                       # 旧后端现行门禁口径，见 c6c/tests/c99-diff.sh:44
```

- **发射**：`c6c99 -I . -I std -I tests --emit-c99 <模式> -o <out> <源…>`，rc=0 记 `OK`，否则 `EMIT_FAIL`。
- **严格编译**：产物里**每一份** `.c`（逐文件模式会出多份 + `c6rt.c`）都要过；任一失败即整条记 `FAIL`，
  note 里留首条 `error:` 原文与告警类别集合。
- **行为一致**：`native` = `c6c <f> -o bin` 直接编出来的参照；比 stdout **逐字节** + rc。有 `main` 才测。
- **必须用相对路径**（从仓库根跑）。绝对路径会让逐文件模式把两个**同名** TU
  （`tests/x.c6` 与伴生 `tests/tu/x.c6`）映射到同一个 `<dir>/x.c`，直接报「输出路径冲突」rc=2，
  从而假造出一批「逐文件模式发射失败」。本轮 c6 语料的 B/C 与 A 之所以完全一致，就是因为按相对路径跑。

### 2. `em_todo` 逐构造证据要补丁版 CLI

`examples/c6c99.c6` 在两趟发射的**第一趟**（只为量长度）就因为 `emitc_errors(&e) > 0` 退出，缓冲里的
`/* TODO emitc: … */` 永远看不到。本轮把它的仓库外副本 `$S/probe99.c6` 改了 5 处（**没有动仓库里的文件**）：

```text
两处  if (need < 0 || r < 0 || emitc_errors(&e) > 0) { fprintf(…未支持构造…); return 1; }
   →  fprintf(stderr, "PROBEEMIT nerr=%d\n", emitc_errors(&e)); need = 1 << 23;
两处  if (got != need || r < 0 || emitc_errors(&e) > 0) { …; return 1; }
   →  need = e.len;                                   /* 让第二趟照常把带 TODO 的产物落盘 */
report_parse_errors() 里插入一句
   →  if (p->first_err.s.len > 0) fprintf(stderr, "PROBEERR: %.*s\n", …);   /* 区分解析层 vs 发射层 */
```

```sh
./c6c/build/c6c -I . -o $S/bin/probe99 $S/probe99.c6 \
    std/analysis/{parse,emitc,ast,lex,pp}.c6 std/core/{mem,types,err}.c6 std/text/str.c6 std/os/{fs,path}.c6
# rc=0，产物 3,586,360 B
grep -o 'TODO emitc: [^@]*@ [0-9]*' <产物> | sed 's/TODO emitc: //;s/ @ /|/' | sort -u   # → 构造名 × 文件
```

### 3. 四把尺子的驱动脚本

| 尺子 | 脚本（仓库外） | 输出 | 用法 |
|---|---|---|---|
| 一 `tests/*.c6` | `h_c6.sh` + 运行面补测 `h_c6_run.sh` | `c6_all.tsv`(204 行) `c6_run.tsv`(204 行) | `cd <repo> && ls tests/*.c6 \| xargs -P 6 -I{} $S/h_c6.sh {}` |
| 二 `c6c/tests/c/*.c` | `h_c6.sh` 同逻辑的 `h_c.sh`（多一列 `LE`） | `c_all.tsv`(437 行) | `ls c6c/tests/c/*.c \| xargs -P 8 -I{} $S/h_c.sh {}` |
| 三 体量 | `h_size.sh` | `size_all.tsv`(52) `size_std.tsv`(5) | `$S/h_size.sh <源文件>` |
| 四 `em_todo` | `h_todo.sh`（M=`--single-c`+inline，P=逐文件+`shared`，走 `probe99`） | `todo_c6.tsv`(63) `todo_all.tsv`(420) | `ls tests/*.c6 \| xargs -P 4 -I{} $S/h_todo.sh {}` |
| 聚合 | `agg.py`（列名口径同上） `agg_todo.py` `mktbl.py` | 本文各表 | `python3 $S/agg.py $S/c_all.tsv c` |

同 TU 伴生规则照 `c6c/tests/run-tests.sh:96-98` 执行：`tests/X.c6` 若存在 `tests/tu/X.c6` 则**一起放上命令行**
（17 个 twin 存在）。`tests/abi/X.c6` 需 `X_plain.c` 一并编，本轮未单列（见「没测到的」）。

### 4. 单条复现示例

```sh
cd <repo>
# 尺子一 A 组合，以 defer.c6 为例
c6c/build/c6c99 -I . -I std -I tests --emit-c99 --single-c --c99-runtime=inline -o /tmp/x.c tests/defer.c6 && \
  cc -std=c99 -pedantic -Wall -Wextra -Werror -c -o /dev/null /tmp/x.c
# 尺子二，以 signed_load.c 为例
c6c/build/c6c99 -I . -I c6c/tests/c --emit-c99 --single-c --c99-runtime=inline -o /tmp/y.c c6c/tests/c/signed_load.c && \
  cc -std=c99 -pedantic -Wall -Wextra -Werror -o /tmp/y c6c/tests/c/signed_load.h.c /tmp/y.c 2>/dev/null || true
```

## 与旧数字的差异说明

本轮与既有文档的分歧，**逐条给出原因**（都是口径差异，不是同一把尺子上退步）：

1. **严格编译「旧后端 0/103」不是新发现**。`c99-legacy-removal.md:278` 早就记了
   「旧产物过 `-std=c99 -pedantic … -O1` = 0/109，即 `c6-ast-c99-design.md:69` 那 1,096 条告警」。
   本轮复核到同一现象并给出具体来源：`aggr_byval/old/x.c` 一份就 724 条 `unused-label` + 2 `unused-function`
   + 2 `cast-function-type`；**加 `-Wno-unused-function -Wno-unused-label` 后仍剩 2 条 `cast-function-type`**，
   所以旧后端在任何带 `-Werror` 的口径上都是 0。→ 删除门槛里这一栏应写成「新后端绝对线」，不做新旧对比。
2. **C 语料行为一致 73/103 = 门槛 0 合入后的记录值（`c99-stage-f-plan.md:137` 的「60 → 73/103」）**。
   本轮独立复测得到同一个 73，且**静默错值仍为 0 条**（`c99-legacy-removal.md:288` 的 8 条已修完没回归）、
   「连 `-w` 都编不过」的 4 条也已消失（本轮 `73/73` = 发射成功者 100 % 过 `-w`）。
   `c99-legacy-removal.md:277` 那句「新 73/103（30 条发射报错）」同样吻合。
3. **c6 语料发射数从旧记的 16/25 档升到 30/51**：本轮树包含自动 typedef、解析层五修、slice/去重/迭代器、
   门槛 0 十二修之后的 `emitc.c6`；旧数是修复前分批测的。
4. **旧文档里 B/C（逐文件）比 A（`--single-c`）差 6~10 条，本轮三者完全相等——那是假差**。
   原因见「复现方法」第 1 节最后一条：同名 TU（`tests/x.c6` + `tests/tu/x.c6`）在绝对路径下会撞输出路径。
   按相对路径重跑，`interface/method/slice/thread/tuple/typename/fstr` 7 条在逐文件模式下**都发射成功**。
   → 结论：`--single-c` 与逐文件模式在**发射能力**上已经等价，差异只剩「逐文件会多出 `c6rt.c` 与模块边界」。
5. **严格编译失败数（c6 语料 30 条发射成功里 19 条不过）拆干净后只剩 4 条真错**。19 条中 **10 条**只需
   `-Wno-unused-function`、再 **5 条**只需加 `-Wno-unused-variable`（两档都是「test 体未发射 → static helper
   与全局没人引用」的连带，见实测：严格 11 → +nou 21 → +nou+novar 26），真错只有 4 条：

| 用例 | 报错原文 | 性质 |
|---|---|---|
| `enum_scope.c6` | `redeclaration of enumerator 'RED'`（`:68` vs `:62`） | **模块名字空间前缀缺失**（`std/analysis/emitc.c6` 里搜 `mod__`、`ns_prefix` 均无命中） |
| `gc_thread.c6` | `implicit declaration of function 'usleep'`；`implicit declaration of function 'c6u___c6_gc_live'` | POSIX feature-test 宏没设 + GC helper 在 `--single-c` 里没发 |
| `method.c6` | `unknown type name 'T'`（`:70`、`:158`） | 泛型模板体里的裸类型名漏出 |
| `tuple_error.c6` | `expected expression before '{' token`（`:117`） | 复合字面量发射位置错 |

   → 这 4 条 + `em_todo` 头两档（`async function`/`AE_AWAIT`）就是下一批工单的全部内容。
6. **C 语料严格失败 18 条里只有 3 条该算发射器头上**。可比集 103 条中源侧本身严格干净的只有 68 条
   （`src_strict.txt`，名单 `clean.txt`）；只在这 68 条上重算：新 A/B/C = 发射 56 / 严格 53 / `-w` 56 / 一致 56，
   旧 = 发射 68 / 严格 **0** / `-w` 68 / 一致 68。全部 18 条严格失败按告警类别聚合为
   `sign-compare`×5、`format`×3、`tautological-compare`×2、`pedantic`×2、`incompatible-pointer-types`×2、
   其余各 1；其中源本身带告警（免责）15 条，真属发射器的只有
   `const_array_typedef_member`（`discarded-qualifiers`）、`signed_load`（`format '%lld'`）、
   `const_builtin`（`variably modified 'arr' at file scope`——注意这条**只在 `-O0` 成立，`-O1` 起就能编过**，
   所以它是「产物不是严格 C99、靠 gcc 常量折叠兜住」的软肋，不是硬错）。三条 `-w` 口径都能过且 `run=SAME`。

## 本轮没测到 / 测不动的东西

诚实清单——下面这些**不算通过，也不算失败**：

| 项 | 状态 | 原因 |
|---|---|---|
| `tests/*.c6` 的运行等价 | **50/51 不可测** | 只有 `generic`、`generic_fn`、`test-block` 三个源含 `main`；且 `AD_TEST` 仍不发射（`emitc.c6:5314`），test 体整体丢弃 → 产物无入口。实测只有 `test-block.c6` 一条能跑 |
| `tests/generic.c6`、`tests/generic_fn.c6` 的新后端运行 | 不可测 | 这两条 A 组合发射就失败（`AT_GENERIC` + `catch operand type unknown`） |
| `tests/abi/*.c6` + `*_plain.c` 的 ABI 交叉验证 | 未做 | 需要与 `c6c/tests/run-tests.sh` 的 `X_plain.c` 配对链接，本轮三组合脚本没覆盖 |
| module 名字空间前缀 | **确认缺失**，不是「没测到」 | `std/analysis/emitc.c6` 里搜 `mod__`、`ns_prefix` 均无命中；`enum_scope.c6` 的 `redeclaration of enumerator` 就是它的直接后果。多 TU 场景下同名符号会**链接期必炸**，本轮 c6 语料没有一条能测到跨 TU 符号冲突（因为唯一的多 TU 用例 `interface.c6` 等只到编译层） |
| 计算 `goto`、bf16 | **无语料** | `c6c/tests/c/` 与 `tests/` 里都没有对应 `.c`/`.c6`，本轮无数据可给 |
| `ctest -L c6c`（883 s）、`-L regression` 全量 | **按要求没跑** | 本轮只跑自建四把尺子，没跑任何 ctest 套件 |
| `c99cli` 65/0、`c99ext` 25/0 的官方套件数 | 未复测 | 本轮数字全部来自自建 harness；套件级结果与 harness 级不完全同构，引用时请回 `c99-stage-f-plan.md:142` |
| 旧后端 `-O2` 严格编译耗时 | 放弃该口径 | 实测 18.6 s/文件 × 110 条会拖垮并行预算；按「必要时可加但必须注明」的口子去掉了 `-O2` |
| `strbuf.c6` 的新后端产物 | 发射失败（1 处未支持） | 不是超时/崩溃，是确定性 `em_todo`；体量列里记 `EMITFAIL` |
| `fn_lit.c6` 旧后端 | 发射失败（唯一一条） | 解析层 `expected ';' after a declaration`；旧后端也发不出，无对比基线 |
| 弱参照用例 | 5 条 | C 语料可比集里 native 参照是「空 stdout + rc 0」的有 5 条，这几条的 `SAME` 判定信息量低（其余 98 条参照有非空输出或非 0 rc） |

---

## 复测更新：横切批次 9 合入后（2026-12-15，我在本分支 HEAD 实测）

本档上面那两张表是**批次 9 之前**的快照，`AD_TEST 不发射`、`module 前缀缺失` 两条当时都记为「确认缺失」，现已落地，复测数如下（尺子不变，`--c99-runtime=inline --single-c`，逐条与 native 对拍 stdout 逐字节 + rc）：

| 口径 | 发射成功 | 可链接 | 与 native 行为一致 |
|---|---|---|---|
| 不带 `-test`（本档原口径） | **32 / 51**（原 30） | 1 | 1 |
| 带 `-test`（批次 9 新增可测面） | 16 / 51 | **8** | **8**（此前 **0**） |

- 「可执行入口」这件事的真相与本文 §不可测清单里写的一致：**不带 `-test` 时 c6 语料本来就不该有入口**（test 块不是 `main`），所以那一列的 1 条不是退步而是口径本身的上限。批次 9 的意义在于 **`-test` 现在会发 runner**：产物里实测 `int32_t main(`，`tests/test-block.c6` 含 **14** 个 `c6test_` 函数、`tests/interface.c6` 含 **22** 个，跑出的 `N test(s), M failure(s)` 判定与 `c6c -test` 一致。
- 取数教训（我在这轮自己踩了两次，写下来免得下次又照抄错数）：① 入口符号是 **`int32_t main`**，`grep 'int main'` 匹配不到，会得出「产物无入口」的假结论；② 给全部 51 份无差别加 `-test` 会把「本就没有 test 块 / test 体仍含未支持构造」的文件算进发射失败，16 与 32 的差是**口径差不是退步**。
- 未闭的账（不在本批）：`tests/method.c6`、`tests/async.c6` 在 `-test` 下仍发射失败（test 体内的点方法调用 / async 构造），分别归 跨 TU 点方法 与 批次 6；`complex`、`is_constexpr` 两条值不符**已清零**（2026-12-15 复测 `complex` rc=3、`is_constexpr` rc=42，与 native 同值）。

---

## 尺子可信度限定（2026-12-15，旧后端静默丢弃审计之后补）

本档「旧 `--emit-c` 同口径参照 **103/103、不一致 0**」那一行**不能**读成「旧后端语义正确」。
审计（工单 sub-042）加我自己的复验坐实这把尺子有**两个结构性盲区**：

| 盲区 | 机理 | 我复验到的事实（合入树上，2026-12-15） |
|---|---|---|
| **只比 stdout + rc**，且只比 native vs 旧产物 | 无输出副作用的构造被**整段丢弃**时两个产物打印一样，尺子读作「一致」 | `invlpg_old.c` 里 `__asm__` 命中 **13** 处，逐条看**全是 rt 跳板**（`s___c6_th_spawn`/`s___c6_swapstack`/`s___c6_tsl`/`s___c6_unlock_`/`s___c6_co_spawn`/`s___c6_atomic_inc`），**用户 asm 一条没进**；`grep invlpg` 的 3 处命中是函数名 `s_c6c_invlpg_compile_only`，**不是指令** |
| **从不与真正的 C 编译器对拍** | 前端类型降级会**同时**污染 native 与旧产物，两边一起偏离 gcc，尺子按构造看不见 | `p_int128`：`gcc rc=1` / `native rc=0` / `旧产物 rc=0` / **新后端 rc=1**（新后端反而对）；`p_ldouble2`：`gcc rc=1` / `native rc=0` / `旧产物 rc=0` / 新后端 rc=0 |

三条使用规范：

1. **`103/0/1` 只表示「旧后端与 native 在这 103 条的可观测输出上不分裂」**，不是语义正确性的证明。
   新后端切默认后这条判据继续用，但必须同时靠 `c99cli`/`c99ext` 的值级断言与 `-test` 覆盖面兜着。
2. **`native-only.txt` 里那 5 条 asm 豁免不是「尺子安全」**，是「会红所以被请进跳过」
   （`btc_bitops`/`cmpxchg16b`/`mmio_readasm`/`xadd_btsimm`/`xchg_matching`）；新后端 asm 落地后应收回。
3. **引入第三方 ground truth**：`gcc -O1` 直接编原始 C 语料，做 native/旧/新 **三向**对拍。
   四类能暴露盲区的语料已开进补语料工单：去 `getenv` 守卫的 invlpg/ltr 版（实测 native 与 gcc 都
   `rc=139` 真执行了特权指令、旧产物 `rc=0`）、asm 输出喂 printf 版、`long double` 精度版、`__int128` 位宽版。

顺带一条与本档直接相关的账：`p_ldouble2` 说明**新后端同样继承了 `long double`→`double` 的前端降级**
（`c6c/src/parse_expr.c6` 的 `ir_ty_of` 把 `TY_LDOUBLE` 折成 `IRT_F64`）。这不是旧后端私产，
**删旧后端不会自动消掉**；`__int128` 那条新后端已经发对（因为发射走真 C 类型、由宿主编译器算）。
需要单开一批「前端类型宽度保真」的账。

