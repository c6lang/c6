# c6c 直出 wasm32：`--target=wasm32` 与 `.c6wasm` 应用

> **状态**：实施设计（配合 `docs/design/wasm-backend-scoping.md` 的评估结论）
> **目标产物**：`c6c --target=wasm32 -o app.c6wasm app.c6`，不经 clang/LLVM/emcc，
> 直接编码 wasm32 二进制；产物是 c6os-wasm-linux 的 **c6app（c6wasm 格式）**，
> 即能被 c6os 的 wasm-linux loader 加载的 `_start` 程序模块。

## 1. 目标 ABI（外部契约，以 c6os 仓库为准）

`~/rtos-c6/c6os`（= `/media/winger/_dde_data/c6wk/c6os`）的
`docs/c6os-wasm-linux-app.md` §§1–6 定义了 `.c6wasm`。本项目对齐其中的**程序模块（owner 形态）**：

| 项 | 要求 |
|---|---|
| 导入 | `linux.syscall`，签名 `(i64,i64,i64,i64,i64,i64,i64,i64) -> i64`（nr + 7 参），返回 Linux 风格 `-errno` / 非负结果。这是**唯一**必需导入 |
| 导入（可选） | `env.__x64_host_*` 一律不发；我们只需要 `linux.syscall` |
| 导出 | `_start: () -> i64`（入口，返回 guest 退出码）；`memory`（owner）；`__indirect_function_table`（owner） |
| 内存 | 模块自定义并导出；initial/max 见 §3.2 |
| 表 | 模块自定义并导出，elem 段把函数填进去；函数指针值 = **表下标** |
| 模块格式 | `c6os-wasm-linux-app/1`，guest abi = 1 |
| 陷阱 | 直接 `unreachable`（宿主看到 `RuntimeError: unreachable`）；诊断信息由运行库先 `write(2, …)` |
| syscall 号 | x86-64 Linux 号（`docs/c6os-linux-abi.md`；`abi/wasm-linux/wasm_abi.h` 的 `LX_SYS_*`），例如 read=0 write=1 close=3 brk=12 nanosleep=35 exit=60 clock_gettime=228 openat=257 |
| 字节序/宽度 | wasm32 + LP64（c6 的 `long`=64 位）→ 所有值走 i64；指针在线性内存里是 32 位偏移，但 IR 里按 i64 传递 |

**不做**（本设计范围外）：DSO/`x64_init_module` 的 §4 元数据表、重定位表、`dlopen`、
`env.__x64_host_*` 服务、`x64lang` 兼容层。程序模块先跑通，DSO 另立项。

本地验收不依赖 c6os 仓库：`c6c/tests/wasm/` 提供等价的 node 宿主（`linux.syscall` 的
x86-64 号子集）；c6os 的 `tools/x64lang/tests/preempt/guest-host.mjs` 与
`tools/wasm-linux/linux-host.mjs` 作为**外部互操作证据**（可选、不进 CI）。

## 2. 现状与差距（一句话）

- `src/ir.c6` 提供 55 个 opcode、24 字节定长记录，与目标无关；`ir_optimize` 可整套复用。
- 三个后端可参考：`x64.c6`（帧槽 = `-16*(n+1)`、寄存器分配）、`aout.c6`（666 行、文本汇编、
  同样的帧槽约定）、`llvm.c6`（55/55 op 的降级 + 数据段/重定位/ctor 处理，最像我们要做的事）。
- 缺的只有三样：**(a) wasm 二进制编码器；(b) 结构化控制流（wasm 无 goto）；(c) 运行库的
  wasm 分支（syscall 垫片 + 16 个汇编跳板替身 + 分配器）**。
- `asmblob.c6` 的 16 个跳板在 wasm 下必须换掉；其中 `__c6_memcpy_rep`/`__c6_memset_rep`/
  `__c6_strlen_rep`/`__c6_tsl`/`__c6_xchg8`/`__c6_atomic_inc`/`__c6_atomic_dec` 有纯 c6 等价物；
  `__c6_swapstack`/`__c6_co_*`/`__c6_th_*`/`__c6_fsbase`/`__c6_sigrestorer` 在 wasm 下不需要
  （c6 的 async 是无栈状态机，`rt.c6` 里 `__c6_swapstack` 引用 0 次）或永久不支持（线程）。

## 3. 架构

### 3.1 新增 `c6c/src/wasm.c6`（单 TU，C99 兼容，只能追加到 `src/c6c.c6` 的 include 链）

分两层，同文件内：

1. **二进制构建器**：`u8` 缓冲 + LEB128（u32/u64/i64/u32-padded）+ 节写入
   （type/import/function/table/memory/global/export/start/elem/code/data）+ 类型 interning。
   节顺序按 wasm 规范（1 type, 2 import, 3 func, 4 table, 5 memory, 6 global, 7 export,
   9 elem, 10 code, 11 data）；除自定义节外不得乱序。
2. **IR → wasm 代码生成**：与 `x64.c6` 同样的三段式
   `wasm_open(out)` / `wasm_emit_fn(IrFn*, u32 sym)` / `wasm_finish(out)`，
   在 `parse_core.c6:28 pa_emit_fn` 与 `parse_data.c6:2442 pa_finish` 里接一条分支
   （与 `llvm_mode()` 并列），不触碰 x64/C99/LLVM 现有路径。

符号解析用**定宽占位 + finish 回填**：函数下标、类型下标、table slot 在发射时未知，
写 5 字节「padded LEB」（高位全 1、末字节低位 0），`wasm_finish` 时改写真实值，长度不变。

### 3.2 内存布局（实现口径，2026-12 修订）

**数据地址与 native 字节一致**是省掉数据重定位的关键：`WASM_DATA_BASE = ELF_BASE_VA + ELF_HDR`
（= `0x400000 + ELF 头长度`），`DATA_IMG[i]` 就落在 `WASM_DATA_BASE + i`，前端写进 kpool/数据槽的
原生 VA 因此不用翻（这也是为什么不能图省事把数据段挪到 0x10000）。

```
0x0000_0000 ┌──────────────┐
            │ 4 MiB 空洞     │  null / 小偏移区（wasm 里可读，见下方说明）
0x0040_0078 ├──────────────┤ DATA_BASE = ELF_BASE_VA + ELF_HDR：数据镜像原样
            │ 数据段（预留 1 MiB）│  超过 1 MiB 直接报错，不会静默覆盖 BSS
0x0050_0078 ├──────────────┤ BSS_BASE = DATA_BASE + 1 MiB（固定，不随数据段大小变）
            │ BSS           │  未初始化全局；地址在发射函数时就要写死，所以必须是固定值
            ├──────────────┤ __heap_base = max(data_end, bss_end)（收尾时算，导出为全局量）
            │ 堆 ↑          │  运行库 brk/bump，必要时 memory.grow；不与栈相交
            │              │
            │ 栈 ↓          │ $sp 从 STACK_TOP 向下长
0x0100_0000 ├──────────────┤ STACK_TOP = initial memory 顶端（256 页 = 16 MiB）
            │ 未提交（max） │
0x0400_0000 └──────────────┘ max memory（1024 页 = 64 MiB，与 c6os 清单示例的 memoryBytes 对齐）
```

- 堆起点**必须**用后端导出的 `__heap_base`（数据段与 BSS 的末尾），不能用"内存大小/4"：
  16 MiB 的 1/4 正好是 4 MiB = 数据镜像起点，第一次 `malloc` 就会把全局量和字符串字面量抹掉
  （这个坑真踩过：async 任务块是运行期 `malloc` 的，恢复点读到被覆盖的
  `__c6_co_unwind_flag`，任务体一行都不执行）。运行库侧见 `lib/rt_wasm.c6` 的
  `c6c_wasm_heap_base()`。
- 栈上限：堆顶不得进入 `STACK_TOP - 256 KiB`，否则 `brk` 返回当前堆顶（`malloc` 判 OOM）。
  想把堆用满 64 MiB 得先把栈搬到可迁移的位置（P4）。
- 全局：`$sp: i32`（可变，不导出）、`__heap_base`（i32，导出，宿主可读）。

表格里那条「null / 小偏移越界必 trap」**在 wasm32 上做不到**：线性内存偏移 0 是合法可访问的
（没有任何保护页机制能把低地址设成不可读）。所以 wasm 下 `p = 0; *p` 读到 0、写就写进去，
**不会 trap**，与 native 的 SIGSEGV 不同口径。这是平台的永久偏差，靠"用例不依赖 null 解引用"
和 lint 来兜，不要指望后端拦住。越出内存顶端才会 trap（宿主看到
`RuntimeError: unreachable`/out of bounds，`run-c6wasm.mjs` 退出码 3）。

### 3.3 函数签名与调用约定

- 内部统一签名 **`(i64 × 12) -> i64`**：与 `c99.c6` 的 `C99_WASM_NARGS=12` 同一口径，
  好处是 `call_indirect` 永远签名匹配、函数指针=表下标即可；代价是每个调用点多 12 条
  `i64.const 0`（P4 再按 `nparams` 分型优化）。
- 参数在 callee 的 `$p0..$p11` 局部量里；变参函数在序言把它们写进帧内 128 字节保存区，
  `IR_VASTART` 的 `imm`（named_gp 个数）决定保存区游标，`IR_VAARG` 按 8 字节步进
  （与 SysV 的 va_list 语义一致，rt.c6 的 `s_c6c_vfmt` 不用改）。**实参 > 12 直接报错**
  （P2 之前只给清晰诊断）。
- 返回值 i64；`IR_VOID` 返回 0。
- 函数指针：`IR_ADDR` 取函数符号 → 立即数 = 该函数的**表下标**（slot 0 保留给空指针）；
  `IR_CALLI` → `call_indirect`。数据段里存函数指针的槽由 `__wasm_init` 在 `_start` 最前面写表下标。

### 3.4 帧与控制流

- 帧：`$frame` = `align16(16 * nvreg + 128 /* va 保存区 */ + 16)`；
  序言 `$entry = $sp; $sp = $entry - $frame; $fp = $entry;`
  尾声 `$sp = $entry`（`IR_SETRSP`/`IR_ALLOCA` 只改 `$sp`，VLA 因此自然回收）。
  槽地址 = `$fp - 16*(n+1)`，与前端的编码完全一致，`IR_ADDR`/`IR_LEA` 不用改语义。
- 控制流用**分发循环**（wasm 无 goto）：
  ```
  (loop $dispatch
    (block $lN ... (block $l0
      local.get $pc; br_table $l0 ... $lN
    ) code(label 0); br $dispatch
    ) code(label 1); br $dispatch
    ...)
  ```
  `IR_BR`/`IR_JMP` 写 `$pc` 后 `br $dispatch`；顺序落入下一个标签的块尾补 `br $dispatch`。
- 每个 vreg 直接映射成 wasm **局部量 i64**（`nvreg` 个；V8 上限 5 万，够用），
  `IR_LOAD`/`IR_STORE` 的地址是 i64 线性偏移，用 `i32.wrap_i64` 后按宽度读写（不要求对齐）。
- 浮点：`IR_F*` 用 f64（单精度用 f32 转换），`IR_F2I`/`IR_I2F`/`IR_FCVT` 用 wasm 的
  trunc/convert；越界语义与 C 的 UB 一致，不做 saturating。
- `IR_TRAP` → `unreachable`；`IR_LABELADDR`/`IR_JMPIND` → **明确诊断并拒绝**
  （`--target=wasm32 不支持 &&label`），不做静默降级。

### 3.5 数据段与载入期初始化

- 数据段：`DATA_IMG` 原样作为 `data` 节（offset `DATA_BASE`），符号 VA 按
  `VA = DATA_BASE + (sym_va - ELF_BASE_VA - ELF_HDR)` 平移；镜像内指向数据符号的
  绝对地址（native 口径的 0x400000 基址）需要**重定位回填**，与 `llvm.c6` 读同一张
  重定位表（`obj.c6`/`parse_data.c6` 的 fix 表），在发射 data 节时按目标宽度改写。
- 导出 `_start`：`call $__wasm_init` → `call $main`（若用户定义了 main）→ 返回值即退出码；
  若程序显式 `exit_group`，运行库发 `linux.syscall(231, code)`，宿主抛哨兵结束。
- 未定义符号（除 `__c6_wasm_*` 内建与 `linux.syscall`）→ 链接期诊断，不生成 import。

### 3.6 后端内建（按名字识别的内部函数，不产生导入）

| 名字 | 签名 | 实现 |
|---|---|---|
| `__c6_wasm_syscall6` | `(i64 nr, i64 a0..a5) -> i64` | `call $linux.syscall(nr, a0..a5, 0, 0)` |
| `__c6_wasm_grow` | `(i64 pages) -> i64` | `memory.grow`（返回旧页数，-1 失败） |
| `__c6_wasm_memsize` | `() -> i64` | `memory.size` |
| `__c6_wasm_trap` | `(i64 code) -> void` | `unreachable` |

`lib/rt.c6` 的 wasm 分支只依赖这 4 个内建 + `-D__C6_WASM__`（P1 在 `main.c6` 的
predefines 里按 target 自动加），因此运行库可以**同一份源码**编成 native 与 wasm。

### 3.7 运行库 wasm 分支（`lib/rt.c6` + 新增 `lib/rt_wasm.c6`）

- 16 个汇编跳板：`memcpy/memset/strlen/tsl/xchg8/atomic_inc/atomic_dec` 换成纯 c6 实现
  （`#ifdef __C6_WASM__`）；`swapstack/co_*/th_*/fsbase/sigrestorer` 保持「不存在」，
  相关调用点已在 wasm 分支里被裁掉（async 是无栈状态机，没有 swapstack 调用）。
- `c6c_sysN` → `__c6_wasm_syscall6`；分配器（`brk`/`mmap` 路径）→ bump + `__c6_wasm_grow`；
  时钟 → `clock_gettime(228)` + 宿主；`poll` 恒就绪（单线程宿主）。
- 先支持 syscall 子集：0 1 3 8 12 35 39 60 228 231 257 262 217 22 33 16 9 11 158。
  未收录号返回 `-ENOSYS`，且 `errno` 走运行库既有路径。

## 4. 分期与验收（每期都要有可执行的验收命令）

| 期 | 交付 | 验收 |
|---|---|---|
| **P0** | 编码器骨架 + `--target=wasm32` + 最小 IR 子集（const/算术/cmp/br/jmp/label/ret/call/load/store/addr）+ `_start` + memory/table 导出 + node 宿主与 `wasmcheck.sh` 第 1 例 | `node c6c/tests/wasm/run-c6wasm.mjs t.wasm` 打印 `main()=25`，`WebAssembly.validate` 通过，导入表恰为 `["linux.syscall"]` |
| **P1** | 55/55 op（除 `labeladdr/jmpind`）+ 数据段/全局 + 递归/多函数/函数指针 + 运行库 wasm 分支 + hello/printf | `tests/wasmcheck.sh` 10 例全绿；`hello.c6` 输出与 native 逐字节一致 |
| **P2** | 变参（`printf` 家族）、`-test` 报告、`async` 任务体、GC 对拍 | `tests/gc.c6`（11 块）与 `-test` 的 5 个 async 断言里**非线程部分**在 wasm 上全过；`std/` 的 397 个带 `test "` 的模块对拍基线：FAIL 只剩平台/前端项（见 §7）；线程相关断言（`pthread_create`、procfs 线程数）如实失败并记录，不做假通过 |
| **P3** | 门禁入册：`wasmcheck` 进 `c6c` CTest label、CI 作业、缺 node 时 `C6_WASM_REQUIRED=1` 硬失败、文档 3 处（README/参考/设计） | `ctest -R '^c6c-wasmcheck$'` 绿；`C6_WASM_REQUIRED=1` 且无 node 时**红** |
| **P4** | 体积/性能：按 `nparams` 分型减少 12 个零参、`--wasm-initial-memory`、数据段去重 | 产物体积与 P3 比下降，`wasmcheck` 保持绿 |

## 5. 文件归属（并行工作的边界；worker 只动自己那一列）

| 任务 | 独占文件 |
|---|---|
| 编码器/代码生成 | 新增 `c6c/src/wasm.c6`；`c6c/src/c6c.c6`、`main.c6`、`parse_core.c6`、`parse_data.c6`（只加分支与 CLI） |
| node 宿主 | 新增 `c6c/tests/wasm/linux-host.mjs`、`c6c/tests/wasm/run-c6wasm.mjs` |
| 运行库 wasm 分支 | 新增 `c6c/lib/rt_wasm.c6`；`c6c/lib/rt.c6`（只加 `#ifdef __C6_WASM__` 分支） |
| 门禁 | 新增 `c6c/tests/wasmcheck.sh`；`c6c/tests/CMakeLists.txt` 或根 `CMakeLists.txt` 的接线、`.github/workflows/ci.yml` |
| 验证工具 | 新增 `c6c/tests/wasm/inspect.mjs`（导入/导出/节结构断言）、`c6c/tests/wasm/cases/*.c6` |

规则：`c6c/src/*.c6` 全部要求 **C99 兼容**（stage0 是宿主 cc）、4 空格缩进、`static` 函数、
声明先于语句、不使用 c6 专有语法；**禁止**修改 `x64.c6`/`llvm.c6`/`c99.c6`/`aout.c6` 的既有行为；
worker 不跑 git，由监控者统一提交。

## 6. 风险

| # | 风险 | 缓解 |
|---|---|---|
| W1 | 数据段重定位（全局指针）算错会**静默**跑出错误结果 | P1 每例都比数值/文本，不只看退出码；先用「无全局数据」的纯计算例打底 |
| W2 | 控制流分发块深度算错 → `WebAssembly.validate` 报 `br_table` 越界或栈类型错 | 编码器把「块深度」当显式栈维护；`validate` 放在每条验收命令里 |
| W3 | 帧槽与前端 `-16*(n+1)` 约定不一致 → 读到别人的槽 | 一个断言函数：`ADDR` 只允许落在 `[$fp-$frame, $fp)`，否则编译期报错 |
| W4 | LP64 与 wasm32 指针宽度混用（`(u32)(void*)` 到处有） | 线性内存偏移就是 32 位，指针按 i64 存；只允许在 load/store 处 `i32.wrap_i64` |
| W5 | 运行库 7000 行里散落的 x86 假设 | 先只开 syscall 子集，`-D__C6_WASM__` 编译报错处逐个裁；不追求首次全绿 |
| W6 | 与 c6os 主机的内存窗口/表大小不匹配（`WASM_MEM_LIMIT=2 MiB` 的内核路径） | 本地宿主按 [0, memsize) 全窗口；接 c6os 内核路径另做「guest base」适配（P4/另立项） |
| W7 | `-test` 只支持 native（`main.c6:1424`），wasm 的测试报告要另写路径 | P2 先让 `synth_test_main` 的 `main` 在 wasm 下跑起来，报告走 stdout 断言 |
| W8 | 前端把不同模块里的**同名 `static` 并成一份**（`hex_is`/`unhex`/`fill_range` 在 aes/chacha20/sha512 里重名且签名不同），谁最后定义谁赢 | native 是 last-wins、wasm 是 first-wins，两边结论相反且 native 侧直接 SIGSEGV（`std/net/{h3c,h3conn,h3d,quicconn,quicd,quichp}`）。这是前端符号身份问题（static 应带模块前缀），不在后端；这 6 个模块进 `std-parity-skip.txt` 的 (c) 类，等前端修 |
| W9 | 模块体积：整份 `lib/rt.c6` 全链进去，最小程序也是 ~370 KB / 489 个函数 | P4 做可达性裁剪（按 `IR_CALL` 图只发可达函数），预计能砍到 1/4 以下；c6os 侧对体积敏感时再做 |

## 7. 进展记录（每期追加，含证据）

### P0/P1 已完成（提交 `e4c79b8`）

| 项 | 状态 | 证据（本机 node v24.13.1、c6c 0.6.8） |
|---|---|---|
| `--target=wasm32` 直出 | ✅ | `c6c --target=wasm32 -o x.c6wasm x.c6`，产物 `validate=true` |
| 模块契约 | ✅ | 导入恰为 `["linux.syscall"]`；导出 `_start`(func)/`memory`/`__indirect_function_table`；memory 256/1024 页 |
| 整数/控制流/调用 | ✅ | `return 25`、循环求和 55、递归 `fib(10)=55`，共 7 个程序 native 与 wasm 的 stdout + 退出码逐字节一致 |
| 浮点/变参/printf | ✅ | `%.3f`、`%s`、`sorted: 1 2 …` 全对（`qsort`+`double`+`snprintf` 用例） |
| 数据段/全局/重定位 | ✅ | 静态字符串表、全局数组、`const char *tab[2]` 与指针槽都对 |
| 函数指针/闭包 | ✅ | 表下标 + `call_indirect`（`__indirect_function_table` 4096 槽） |
| 运行库 | ✅ | `lib/rt.c6` 的 `#ifdef __C6_WASM__` 分支 + `lib/rt_wasm.c6`；7 个汇编跳板有纯 c6 替身，单元测试 31/31 |
| native 回归 | ✅ | `ctest -L c6c` **99/99 通过**（含 `c6c-check-all`、117 项前端回归、自举链；`c6c-check-all` 单独跑约 75s） |
| async 任务体 | ✅ P2（`0ce63ae`） | 发"公开包装 + 隐藏 `f$body(task,frame,resume)`"，恢复走 `br_table` 分发；`tests/gc.c6` 11 块与 `tests/async_state.c6` 的非线程断言一致 |
| `-test` | ✅ P2（`31f1eea`） | `--target=wasm32 -test` 落盘 + node 跑，报告与 native 逐字节一致（`tests/weak.c6` 6 块、`tests/defer_reent.c6` 5 块） |
| 门禁/CI | ✅ P3（`b705c84`） | `wasmcheck.sh` 15 项（14 用例 + trap 负例）入 `fast`/`check-all-c6c`/CTest；CI 独立并行 job `wasm32`（ctest + 直跑 + "缺 node 必须红"负例） |
| std 对拍 | ✅ 终稿（`921cc1d`…`f3c1756`） | 397 个带 `test "` 的 std 模块：**PASS 351 / FAIL 0 / SKIP 46**（rc=0，全量约 5 分钟）。过程：基线 338/10/49 → 宿主补目录 fd/poll/getrandom 351/6/40 → 别名表 352/6/39 → 宿主补 procfs 351/0/46（多出的 SKIP 是前端同名 static 塌缩的 6 个模块，native 侧自己 SIGSEGV）。CI 只跑 `STD_PARITY_PRESET=smoke` 子集（220 模块 / 52.7s / FAIL 0） |
| procfs | ✅（`f3c1756`） | 宿主合成 `/proc/self/{status,stat,maps,cmdline,exe,version,cpuinfo,meminfo}` 与 `/proc/self/fd/` 目录；`tests/async_state.c6` 5 块与 native 一致（`Threads: 1` 在单线程宿主上是真值） |

已知取舍与后续项：
- 产物把整份 `lib/rt.c6` 链进去了：≈490 个函数 / ≈370 KB（未优化）。P4 再做可达性裁剪与
  `nparams` 分型；现在优先正确性。
- 堆起点已改为后端导出的 `__heap_base`（`0ce63ae`）；栈仍固定在 initial memory 顶端，
  想把堆用满 64 MiB 要先让栈可迁移（P4）。
- 外部互操作：c6os 仓里的两个现成 node 宿主（`tools/wasm-linux/linux-host.mjs`、
  `tools/x64lang/tests/preempt/guest-host.mjs`）分别按 musl asm-generic 号 / x86-64 号
  实现，**导入签名是 i32 系**；本后端的 `linux.syscall(i64×8)` 按
  `docs/c6os-wasm-linux-app.md` §2 的规范签名，接 c6os 真实 loader 时需要一层
  i32↔i64 的宿主适配（P4/另立项）。

## 8. 与 clang 的 wasm 产物对比（2026-12 实测）

脚本：`c6c/tests/wasm/bench-vs-clang.sh`（node v24 / V8，每组 warmup 2 + 9 次取中位数；
4 个纯计算 fixture 的**同一份 `.c`** 同时喂 c6c 与 clang，四个产物的校验和必须完全相同
才认为可比）。fixture：`fib`（递归）、`sieve`（4 MiB 静态数组筛素数）、`matmul`
（120×120 `double` 点积）、`scan`（1 MiB FNV-1a 逐字节哈希）。

```
fixture  compiler       bytes     gzip   funcs  inst_ms  run_ms   checksum
fib      c6c           377086   106473     501    0.27   373.4   14930352
fib      c6c-nostdlib     656      427       3    0.21   286.8   14930352
fib      clang -O2        197      186       2    0.04    46.7   14930352
sieve    c6c           378434   107196     500    0.27   498.9  425232549
sieve    c6c-nostdlib    2005     1215       2    0.18   483.6  425232549
sieve    clang -O2       1307      338       1    0.06    74.8  425232549
matmul   c6c           379561   107762     500    0.24   246.1  649853999
matmul   c6c-nostdlib    3132     1923       2    0.12   253.9  649853999
matmul   clang -O2        881      565       1    0.04    42.0  649853999
scan     c6c           377654   106818     500    0.24   154.1  381459909
scan     c6c-nostdlib    1225      802       2    0.14   154.5  381459909
scan     clang -O2        351      274       1    0.05    38.1  381459909
```

倍率（相对 clang -O2）：

| 组 | raw | gzip | 实例化 | 运行 |
|---|---|---|---|---|
| c6c 默认（含整份运行库） | 289–1914x | 191–572x | 4.3–5.6x | 4.1–8.2x |
| c6c `-nostdlib`（纯代码生成） | 1.5–3.6x | 2.3–3.6x | 2.4–3.2x | 4.1–6.6x |

怎么读这三列：

- **体积**：默认产物 ≈377–380 KB，其中 **376,429 B 是整份 `lib/rt.c6`**（≈500 个函数，
  四个 fixture 完全相同）——对 clang 的百倍级倍率随 fixture 代码量从 289x 摆到 1914x，
  衡量的是"还缺可达性裁剪"，不是代码生成质量。`-nostdlib` 去掉运行库后 656–3132 B，
  对 clang -O2 是 **1.5–3.6 倍**（gzip 2.3–3.6 倍），这才是真实的代码生成差距：统一
  `(i64 × 12) -> i64` 签名（每个调用点多 12 条 `i64.const`）、vreg 落帧内存、无寄存器分配。
- **速度**：稳定慢 **4.1–8.2 倍**；`fib` 最差（调用密集，签名与调用开销被放大）、
  `scan` 最好（纯访存）。`-nostdlib` 与默认产物的运行时间几乎一样 → 慢在代码生成，
  不是运行库布局。
- **实例化**：默认 0.24–0.28 ms vs clang 0.04–0.06 ms；`-nostdlib` 0.12–0.21 ms。
  主因是 500 个函数在实例化时被编译。这一列是亚毫秒量级、离散 30–100%，只看量级。
- 与 native（x86-64 clang -O2）的对照没进脚本，临时量的量级：fib 40 ms、sieve 56 ms、
  matmul 5 ms、scan 40 ms —— 即 wasm 侧再乘 ~3–8 倍。V8 的 wasm 与 native 本就不是
  同一量级，这个数字只作参考。

**P4 进展（2026-12-07 已落地两项）**：

| 改动 | 效果（同一套 bench） |
|---|---|
| `c432ce4` wasm32 函数可达性裁剪（`--wasm-no-dce` 可 A/B 回退） | 最小程序 307,086 → **8,338 B**（500 → 17 函数）；printf 用例 307,139 → **44,961 B**（500 → 28 函数）；基准四例默认产物 8.7–11.2 KB，对 clang -O2 的 raw 倍率 **928x → 22.7x**、gzip **367x → 13.5x**、实例化 **0.28 → 0.18 ms**；运行时间不变（裁剪不改代码生成） |
| `28089c1` wasm 数据段可达性裁剪（`--wasm-no-data-dce` 可单独 A/B） | 最小程序 8,338 → **6,941 B**（DATA 1,546 → 149 B，死区整段不发射）；printf 用例 44,961 → 43,629；bench 四例各 −1,397 B，平均 raw 倍率 22.7x → **19.3x**。地址布局一字节不动（`DATA_BASE`/BSS/`__heap_base` 不变），只改"发几段" |
| `73458bc` 全零初始化器进 BSS（前端通用） | `static char buf[1<<20] = {0}` 不再给产物加 1 MiB；rt 的 environ 缓冲（69,632 B）也不再进数据段：native `int main(){return 25;}` 275,832 → 206,200（-25.2%，`filesz` 变小而 `memsz` 不变），wasm 同一条少 69,632 B |

**P4 剩余（按性价比排序）**：
① wasm 的**数据段**可达性（当前 DATA 里仍有 rt 的死载荷估计 >95%：只被死函数引用的
字符串与表；需要符号级可达性 + `wasm_data_va`/`wasm_bss_va` 重映射，连带 DFIX 绝对地址）；
② 统一签名按 `nparams` 分型（省 12 条 `i64.const`，调用密集的 fib 受益最大）；
③ vreg 直接住 wasm 局部量，而不是每次 load/store 帧内存；
④ native（x64）侧的"整份 rt 链进产物"：直出路径没有链接器、`ld.c6` 不支持
`--gc-sections`，可行路线是前端按"用户 TU 的未定义符号集"按需解析 rt 函数
（实测上限：m25 206 KB → 3.8 KB、典型 printf 程序 → ≈35 KB；估计 3–6 人日，
风险中高）。

## 9. native（x64）产物体积：同一个病，同一个处方

审计结论（2026-12-07）：**native 侧是同一个病，而且更重**——`src/parse_data.c6` 的
`pa_push_rt()` 把整份 `lib/rt.c6`（513 个函数、400 个全局符号）压进**同一个 TU**、
先于用户 TU 解析、单遍解析边发射；`-o` 直出由 `elf_write_parts()` 原地回填单镜像，
**没有链接器参与**，而 `ld.c6` 明文不支持 `--gc-sections`/`.a`，所以"链接期丢段"这条路
不存在。已有的两套 DCE 都不是这件活：`C6C_KERNEL_DCE=1` 只把 `static` 死函数入口写成
`ret`；`C6C_KERNEL_DCE=2` 在 `-c` 分支沿 `IR_CALL` 求可达集，但根集是"所有非 static
函数"（rt 一个都剔不掉），exec 路径也不走。

落地的三步（都是默认开、都有逃生开关）：

| 提交 | 做法 | `int main(){return 25;}` | printf 用例 |
|---|---|---|---|
| 改动前 | 整份 rt 进数据段 + 代码段 | 275,832 B | 275,920 B |
| `f3e482c` | rt 的 environ 缓冲（64 KiB + 4 KiB）不写 `= {0}`，落 BSS | 206,200 B（-25.2%） | 206,288 B |
| `73458bc` | 全零初始化器 → BSS（前端通用，用户大数组同样受益） | 不变 | 不变 |
| `4a704da` | 运行库**按需保留**（用户未定义符号集 + 不动点；`C6_RT_ONDEMAND=0` 回退） | **3,091 B**（-98.5%） | **27,608 B** |

- `readelf -lW` 侧证：`filesz` 0x43578 → 0x32578（BSS 那步），`memsz` 0x58410 不变；
  按需保留那步 `-c` 语义不变（ET_REL 仍带真 `.bss`）。
- 按需保留的机制是**发射期过滤**（不是"只解析"）：解析期只把"起笔文件是
  `lib/rt.c6`"的函数定义压进已有的两遍发射缓存，用户 TU 照旧边解析边发射；根集取自
  `X64.fix[]`（每条 call/取地址，无论目标是否已定义）+ `DFIX_SYM[]`（函数指针表、
  ctor 暂存、atexit、vtable）+ `CTORS/DTORS` + 别名目标 + 汇编跳板 rel 目标 +
  `c6c_tls_*` 钩子，再沿缓存 IR 的 `IR_CALL`/`IR_ADDR` 求不动点闭包，每轮用新增
  fixup 复核（两条线索互为兜底）。用户代码的解析顺序、发射顺序、fnseq、数据段布局
  都没动——风险面只剩"根集漏了谁"，而漏了会直接变成「未定义的符号」编译错误，
  不会静默错。
- 踩到的关键边界（写进注释了）：native 单镜像里**符号地址 = 最后一次发射写进去的
  那个**。以前 rt 先发射、用户后定义同名函数会顶掉 rt；按需保留把 rt 挪到最后发射后
  方向反转——`tests/async.c6` 的 `async int connect(void)` 正好与 rt 的 socket 垫片
  同名，实测会顶掉用户实现（调用落到垫片、返回 `-errno` 被当任务指针 → SIGSEGV）。
  修法：发射前查 `X64.sym[].defined`，已被解析期发射的同名定义整条作废（用户/标准库
  那份赢），语义与改动前逐字一致。
- 上限（审计用 `C6C_RT` 裁剪副本量的）：m25 3,848 B、printf 28,488 B——落地值已经
  贴着上限走。
- 环境说明：`check-all-c6c` 全绿，其中 **kernel-vmlinux 那一步按脚本设计 SKIP**——这台
  机器没有缓存的内核源码树，脚本要现下 140 MB 的 `linux-6.12.tar.gz`（实测 ~1.5 MB/min），
  `KERNEL_NO_DOWNLOAD=1` 时脚本自己走到 `skip`（exit 0），与改动无关。
- 剩余头寸：native 的数据段已经没什么可裁（rt 全文字符串字面量只有 1,322 B）；下一步
  是代码质量（c6c 不做内联/寄存器分配），以及"按需保留"对编译时间的影响（要重跑
  自举链的耗时基线）。
