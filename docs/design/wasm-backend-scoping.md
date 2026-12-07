# c6c 的 wasm 后端：工作量评估（scoping）

> **状态**：评估结论 · **不改任何源代码**（本文只记录调查与实测）· **基线**：main @ `1932ad8`
>
> **口径**：本文所有数字都可用文末附录的命令复现；行数用 `wc -l` 实测，判断附 `文件:行号`，
> "能跑/跑不通"都来自 `/tmp` 副本里的真实构建与 node 运行（未污染仓库）。
> 详细调查记录：`/tmp/wasm-assess/w1..w6-*.md`（不入库）。

## 0. 一句话结论

"支持 wasm"不是一件事，是四件事，工作量差两个数量级。按本仓库现状：

| 口径 | 拿到什么 | 增量人日 | 关键前提 |
|---|---|---|---|
| **L0 冒烟** | `c6c --emit-llvm` 的 `.ll` → `clang --target=wasm32` → node 里跑纯计算程序 | **0.5–1** | 已有 90%：今天手工就能跑通（实测 `main()=25`） |
| **L1 可用** | hello/printf 走控制台、GC 演示、async 演示、`-test` 报告能在 node 里跑 | **+10–16** | 运行库要有 wasm 分支出的一层（syscall 垫片、`memory.grow` 分配器、8 个汇编跳板替身、控制台 sink、async 帧） |
| **L2 入册** | 仓库门禁 `wasmcheck`（仿 `a64check`）进 `fast`/`check-all-c6c` + CI 作业，且缺工具链时**变红而不是跳过** | **+2.5–3** | c6c 的 `-test` 只支持 native，不能复用 `tests/run-tests.sh`；断言要自写 `main()` + node |
| **L3 直出** | c6c 自己编码 wasm 二进制（不经 clang/LLVM），与 x86-64/aarch64 同等待遇 | **+12–20** | 结构化控制流（wasm 无 goto）+ 函数表 + 载入期 init；`obj.c6`/`ld.c6`/`elf.c6` 基本不可复用 |

**推荐**：先做 L0+L1+L2（路线 A，复用 clang/wasm-ld 与 tcc 侧已验证的套路），**13–20 人日**
拿到"仓库自己的门禁在 wasm 上真跑"；L3 单独立项，别和 L1 捆在一起。

**另有一条捷径**（§3.4 实测）：路线 B（C99 → emcc）只需 **1.5–2.5 人日**就能做出一条
hello + 切片的绿色门禁，但 GC/`spawn`/`async` 过不去（栈溢出 / 挂起 / 前端拒绝），
适合当"先让 CI 真红一次"的过渡，不能当 L1 的验收口径。

## 1. 口径为什么必须分层

`--emit-llvm` 的产物**是可移植的 IR、但不可移植的 ABI**（实测结论）。同一句"wasm 后端"：

- 只要求"纯计算程序能跑" → 今天就能做到（附录 A 复现）；
- 要求"printf/GC/async 能跑" → 要过 §3 的 11 个阻塞点；
- 要求"c6c 自己出 wasm、不依赖 clang" → 要重写代码生成器（§4 路线 C）。

把这三件事塞进一个"人日"数字里，得到的估算没有意义。下面全部按层给。

## 2. 家底：谁已经做了什么（决定工作量的关键）

### 2.1 c6c 的四个后端（默认交付形态，`C6_ENABLE_TCC=OFF`）

| 后端 | 文件 / 行数 | 输入 → 输出 | 备注 |
|---|---|---|---|
| native x86-64 | `src/x64.c6` 2982 + `obj.c6` 2088 + `ld.c6` 3063 | IR → 机器码 → ELF（自带链接器） | 有线性扫描寄存器分配；运行时 `lib/rt.c6` 7048 行里 152 处 `c6c_sysN`/`__builtin_syscall` |
| aarch64 | `src/aout.c6` **666** | IR → aarch64 **汇编文本**（clang 汇编、ld.lld 链接、qemu 跑） | 唯一"加一个后端"的先例，见 §2.4 |
| C99 | `src/c99.c6` 750 | IR → `.c` | 有 `C6C_LLVM_WASM` 潜伏开关，见 §2.3 |
| LLVM IR | `src/llvm.c6` 1324 | IR → `.ll` | **没有 `--target`、没有 triple/datalayout** |

共用层：`src/ir.c6` 1149 行，24 字节定长记录、**55 个 opcode**（`ir.c6:16-17`），
`ir_optimize` 与目标无关可整套复用；帧槽布局 `-16*(n+1)` 由**前端**写进 `IR_ADDR`
（`x64.c6:378`、`parse_arith.c6:16`），所有后端照抄。

### 2.2 tcc 形态已有一条完整 wasm 链路（但默认不交付）

`tcc/llvm-gen.c`（3919 行，其中 wasm 相关 ≈1775 行 / 5 次提交 / 2026-11-11～12）
→ `tcc/llvm-link.c`（289 行，`--target=<triple>` 驱动、按 arch 找运行库）
→ `scripts/build-wasm-runtime.sh`（90 行，交叉编 `libtcc1-wasm32.a`）
→ `tcc/lib/wasm-rt.c`（574 行，libc/线程桩 + ILP32↔LP64 包装）
→ `scripts/wasm-smoke.sh`（199 行，node 实例化 + 断言）。

**它只在 `-DC6_ENABLE_TCC=ON` 时存在**（`cmake/C6Wasm.cmake:5-13`），而该开关默认 OFF
（`README.md:234`）。所以"仓库有 wasm 支持"这句话今天是**tcc 形态的历史资产，不是 c6c 的能力**。

### 2.3 c6c 里还有一条没人管的潜伏通路：`C6C_LLVM_WASM=1`

- 只有两处：`src/llvm.c6:964,1259`（汇编跳板改发 `ret i64 0` 的 IR 函数）、
  `src/c99.c6:126-139`（`C99_WASM_NARGS=12` 定参签名 + 跳板桩子）。
- **没有 CLI 参数、没有文档、没有测试、没有 CMake/CI 接线**
  （`grep -rn C6C_LLVM_WASM --include=*.md .` 为空）。
- 历史提交把这条路跑通过：`82a1420` "修复 C99→WASM 运行期崩溃（函数签名不匹配）"
  正文写明"emcc 编出的 wasm 在 Node 里跑通 30 帧，main 返回 0"；`9ea703c`、
  `f1c81d6`、`f212ec9` 是同一条线的后续。也就是说 **c6c → C99 → emcc → wasm 曾经端到端跑过**。

结论：这不是"从零开始"，而是"把一条试验性通路产品化"。

### 2.4 两个校准点（估算的锚）

| 锚 | 规模 | 用时 | 说明 |
|---|---|---|---|
| aarch64 后端（`690097f`） | `aout.c6` 666 行 + `a64check.sh` 209 行 + 接线 30 行 = **+969/-5** | **1 轮**（`c6c/docs/todo.md:3959`，第 206 轮），之后 1 次补丁 | "加一个后端"的**下界**：复用了 `-S` 脚手架、符号表、数据段，且 aarch64 与 x86 同构 |
| tcc 形态 wasm | ≈1775 行 / 5 提交 | ≈2 天 | 有 LLVM 兜底、不用自己写编码器 |

wasm 比 aarch64 难在两处：**栈机**（不需要寄存器分配，反而更简单）与**结构化控制流**
（无 goto、间接调用要函数表、函数地址不能静态编码）。

## 3. 实测现状：L0 能跑，L1/L2 有 11 个阻塞点

在 `/tmp` 副本（`cmake -DC6_ENABLE_TCC=OFF` 构建 c6c，clang 19.1.4 / wasm-ld 19.1.4 / node v24.13.1）实测：

### 3.1 L0 已通过（硬证据）

```
$ c6c --emit-llvm -nostdlib prog.c6 -o prog.ll          # 355 行，其中 124 行 module asm
$ grep -v '^module asm' prog.ll > prog.pure.ll          # 剥掉 x86 汇编跳板
$ clang --target=wasm32-unknown-unknown -nostdlib -Wl,--no-entry \
        -Wl,--export-all -Wl,--allow-undefined prog.pure.ll -o prog.wasm   # 1842 字节
$ node run.mjs
add(2,3) = 5n
mul(4,5) = 20n
main() = 25        # 与 x86-64 后端一致
```

**代价**：必须手工 `grep -v '^module asm'`、必须 `--allow-undefined`（一个纯计算程序也被迫
import `memset`）。L0 的全部工作就是把这个手工过程变成 `--target=wasm32` 一条命令。

### 3.2 阻塞点清单（全部实测，附难度）

| # | 阻塞点 | 证据 | 难度 |
|---|---|---|---|
| B1 | IR 无 `target triple`/`datalayout`，靠 clang `-Woverride-module` 覆盖 | `grep -c 'target triple' prog.ll` = 0；`llvm.c6` 里 `grep -c triple` = 0 | 中 |
| B2 | 每个模块无条件带 **124 行** x86-64 `module asm` → wasm 后端 `cannot compile inline asm` | 实测原文 | 硬 |
| B3 | 剥掉 `module asm` 同时丢掉 **13 个运行期助手**的定义（`__c6_memcpy_rep`/`atomic_inc`/`th_spawn`…） | `gc.ll` 里 13 个 `.globl` | 硬 |
| B4 | `int`/指针在 IR 里是 i64（LP64），wasm32 是 ILP32；导出函数只能 BigInt 调 | `define i64 @c6_add(i64,i64)`；JS `Cannot convert 2 to a BigInt` | 硬 |
| B5 | 变参按 **8 字节槽**写、wasm32 C 按 4 字节读 → **静默算错** | 实测输出 `2 + 0 = 3`（期望 `2 + 3 = 5`） | 硬 |
| B6 | C 库引用被改名为 `c6_printf`，任何标准 wasm libc 都对不上 | `undefined symbol: c6_printf` | 中 |
| B7 | 纯计算程序也强制 import `memset` | `undefined symbol: memset` | 易 |
| B8 | 静态初始化器里的 `ptrtoint ... to i64` 被 wasm 后端拒绝 | `error in backend: Unsupported expression in static initializer`（`gc.ll` 4.8 MB，codegen 就死） | 硬 |
| B9 | LLVM 后端不支持 async 帧，`gc_demo.c6` **前端就拒绝** | `async 帧在任务里，该后端未实现；请用 native x64` | 硬 |
| B10 | 10 个汇编助手的 wasm 实现在 `libtcc1-wasm32.a` 里**全缺** | `llvm-nm` 逐个查空 | 中 |
| B11 | `wasm-rt.o` 的 i64 包装与 tcc 侧 ILP32 调用签名冲突 → **仓库自带 `wasmtest` 在干净副本里是红的** | `wasm-ld: function signature mismatch: __c6_gc_new` → node `RuntimeError: unreachable` | 中 |

### 3.3 顺带发现的两个既有问题（只记录，未修）

1. **`cmake --build build --target wasmtest` 今天是红的**（`C6_ENABLE_TCC=ON` 干净副本实测：
   `wasmrt` 成功、`wasmtest` 退出码 2）。原因是运行库侧已按 c6c 的 LP64 口径加包装
   （`wasm-rt.c:36` `int64_t size`），而冒烟仍在跑 tcc 的 ILP32 口径 —— 两条线互相矛盾，
   谁都不绿。而 `docs/reference/llvm-backend.md:219-220` 仍写着"node 里跑出 `全部检查通过`"。
2. **文档口径过期**：`c6c/README.md:39` 说 std 153 个模块，实测 `ls std/*/*.c6 | wc -l` = **397**
   （166 423 行、1267 个 test 块）；`docs/design/gc-design.md:110-125` 的 GC 头 32 字节是
   tcc 侧口径，c6c 侧 `C6GcHdr` 是 40 字节（`rt.c6:372-378`），且 40 不是 16 的倍数。

### 3.4 路线 B（C99 → `emcc`）也实测了：能跑 hello，但到不了 GC/async

同一份 `/tmp` 副本里，`C6C_LLVM_WASM=1 c6c --emit-c` + `emcc 3.1.69` 的结果：

| 样本 | 结果 |
|---|---|
| `hello`（printf） | **跑通**（`hello from c6 on wasm` / `add3=6`，退出码 0；-O0/-O1/-O2 与 `-sSTANDALONE_WASM` 都对）——但要两处外部修补：45 行 `syscall()` 垫片（Emscripten 没有通用 syscall），以及把真变参调用点的 cast 改成"精确 named 个数 + `...`"（约 10 行） |
| `examples/slice_demo.c6`（全局数据+切片+边界检查） | **完全通过**，10 行输出与 `c6c -run` native 逐字节相同 |
| `tests/gc.c6` | 失败：`-O0` 栈溢出（`s_c6c_vfmt` 单帧 21 KB，默认 64 KB 栈），`-O1 -sSTACK_SIZE=1MB` 能进 main，11 个 test 块 7 个 FAIL 后 `memory access out of bounds` |
| `spawn` 探针 | **挂起**（`__c6_th_spawn/__c6_tsl/__c6_swapstack` 桩返回 0，join 自旋，120 s 无输出） |
| `examples/gc_demo.c6` / `async_demo.c6` | **不可发射**：`async 帧在任务里，该后端未实现` → 提交 `82a1420` 里"emcc 出的 wasm 在 Node 里跑通 30 帧"在本树**不可复现** |

静默损坏三例（不崩、算错）：`strlen("hello")` 返回 0、`puts` 输出 0 字节、printf 全空且退出码 0。
根因是 13 个汇编跳板在 wasm 下只是 `{ return 0; }` 桩（`c99.c6:636-645`）。

## 4. 三条路线与工作量

### 路线 A（推荐）：`--emit-llvm` + `--target=wasm32`，复用 clang/wasm-ld

改动面：`src/llvm.c6`（+450–650）、`src/main.c6`（+40：`Opts`/`--target=`/模式闸门/fork+exec clang）、
`src/c99.c6`（+30，若同时保留 C99 路）、`parse_data.c6`（+20）、运行库 wasm 分支（+400–700）、
门禁与文档（+250–350）。合计 **≈800–1300 行**。

| 阶段 | 内容 | 人日 |
|---|---|---|
| A1 | `--target=wasm32-unknown-unknown` 解析 + datalayout/triple + 调 `clang -c`/`wasm-ld` + `.ll` 中间产物保留策略（B1） | 1–1.5 |
| A2 | `module asm` 在 wasm 下不发/发桩（B2），13 个助手按需改写成真函数调用（B3） | 1–2 |
| A3 | 数据段指针槽：wasm 分支改成"槽留零 + 载入期 `__llvm_init` + `llvm.global_ctors`"（B8，照 `llvm-gen.c:3464-3504,3841-3866`） | 1.5–3 |
| A4 | 变参/调用签名：wasm 下非真变参统一 12 定参（`c99.c6:134-147` 已有现成做法），printf 家族保留真变参（B5/B6） | 1–2 |
| A5 | async 帧在 LLVM 后端落地（B9）——注意 c6c 的 async 是**无栈状态机**（`rt.c6:783-800`，`grep -c __c6_swapstack rt.c6` = 0），wasm 缺栈切换**不构成障碍**，障碍只是 `llvm.c6` 没实现这个帧 ABI | 1.5–3 |
| A6 | mem intrinsic 的 index 类型（`.i32` vs `.i64`）+ 帧清零（`llvm.c6:325,484,494,918-919` 全是硬编码 `.i64`） | 0.5 |
| **编译器侧小计** | | **6.5–12** |
| R1 | 运行库 wasm 分支：`c6c_sysN` 垫片（先实现 12 个号：0 1 3 8 9/12 60 231 228 35 7 202 186）+ 8 个跳板 C 替身 + `memory.grow` 分配器 + 控制台 sink + `poll` 恒就绪 | **5–8** |
| **L1 合计** | | **≈10–16**（A1/A2/A4/A6 与 R1 的垫片、控制台 sink 是同一段工作的两半，按重叠折减；下界=照抄 tcc 配方、不做 ILP32 互通，上界=要 C ABI 互通且 async 帧从零做） |
| G1 | `wasmcheck.sh`（10–14 条自写 `main()` 断言 + node runner）+ CMake 接线 + CI 作业 + 文档 | **2.5–3** |

**为什么不是更贵**：LLVM 后端已有 55/55 op 的完整降级、单模块多 TU、静态数据都通；
`--llvm-no-prefix` 已经存在；node runner 42 行可逐字复用（`wasm-smoke.sh:148-190`）；
运行库 73%（≈5140 行）与平台无关（GC 296 行只依赖 `malloc`、格式化 512 行、string 219 行、数学 337 行、
协程调度器 1313 行全部可用）。

**为什么不是更便宜**：B5 这类"链接上了、跑起来了、算错了"的坑不报错，只能靠断言暴露；
ILP32 与前端 LP64 模型的冲突只能靠"不跨 C ABI"（自包含 i64 模块 + JS 侧 BigInt）绕过去，
一旦要求与标准 wasm libc/WASI 互通，就要再加 2–4 人日做 ABI 适配层（照 `wasm-rt.c:29-96`）。

### 路线 B：C99 → `emcc` → wasm（已有试验，可做"便宜的冒烟门禁"）

- 资产：`C6C_LLVM_WASM=1` 的 C99 输出（12 定参 + 跳板桩；`c99.c6:126-148,246-258,515-535,636-645`）。
- **实测（§3.4）**：hello 与 slice_demo 已经能跑，缺的只有两处外部修补
  （45 行 `syscall()` 垫片 + `c99.c6` 里约 10 行变参 cast 修正）。
  把这两处落进仓库 + 加一条 `wasmcheck`（hello 两行输出、slice_demo 与 native 逐字节一致、退出码）
  ≈ **1.5–2.5 人日**，就能拿到一条**绿色、不依赖 c6c 自己出 wasm 的后端**的门禁。
- **上限很低**：GC（7/11 FAIL + trap）、`spawn`（挂起）、`async`（前端直接拒绝）都过不去；
  13 个汇编跳板要真实现（mem\*/strlen/atomic 容易，`co_*`/`th_*` 不确定）。
- 代价：引入 **emscripten 工具链依赖**（本机 `emcc 3.1.69`），C 产物 1.37 MB → wasm 365 KB（-O0）
  / 37 KB（-O2）；"c6c 自己的后端"这条叙事断了（wasm 由 emcc 出），且 `long` 在 wasm32 下变 32 位、
  syscall 号空间不存在，垫片是长期维护面。
- 适用场景：**浏览器里跑演示**、以及"先有一条能红的门禁"的过渡；不适合作为 GC/async 的回归口径。

### 路线 C：c6c 自己编码 wasm 二进制（`src/wasm.c6`）

| 部分 | 估算行数 |
|---|---|
| LEB128 + 节框架（复用 `obj.c6:145-300` 的 `ObjBuf`） | 90 |
| type 节 + 签名 intern | 70 |
| function/table/memory/global/export/elem 节 | 230 |
| code 节：55 op → wasm opcode（栈机取放，无寄存器分配） | 700–900 |
| CFG → 结构化（dispatch loop + `br_table`；`IR_LABELADDR` 无法表达，只能拒绝） | 250–350 |
| data 段 + 载入期 init + 导出表 + trap/诊断 | 240 |
| 接线（main/parse_data/x64/c6c.c6/CMake） | 60 |
| 门禁 + 用 `std/data/wasm.c6`（483 行现成解析器）校验产物结构 | 300 |
| **合计** | **1900–2300 行 / 12–20 人日** |

`obj.c6`/`ld.c6`/`elf.c6` 一行不用（全是 ELF）。好处：单模块自包含，**免重定位、免链接器**；
坏处：结构化控制流 + 函数表 + 载入期 init 是全新工程量，且 L1 的运行时工作一分不少。

## 5. 建议的分期与验收

| 期 | 交付 | 验收（可执行） | 人日 |
|---|---|---|---|
| M0 | L0：`--target=wasm32` 一条命令出 `.wasm`，`wasmcheck` 骨架 2 条 | node 里 `main()` 返回 25（附录 A 的手工步骤变成 1 条命令） | 1–2 |
| M1 | 运行库 wasm 分支：hello/printf 控制台 + `-test` 报告 | node 里打印与 native 逐字相同的 `N test(s), M failure(s)` | 6–9 |
| M2 | GC/切片/全局数据 + async 帧 | `examples/gc_demo.c6` 在 node 里输出 `全部检查通过`、`main()==0`（即现在 `wasmtest` 想验而验不了的那条） | 4–7 |
| M3 | 入册：`wasmcheck` 10–14 条 + CI 作业 + `C6_WASM_REQUIRED` 硬失败 + 文档 4 处 | `ctest -R '^c6c-wasmcheck$'` 绿；缺 node/clang 时**红** | 2.5–3 |
| M4（可选） | 路线 C 直出 | `wasmcheck` 不再需要 clang，产物能被 `std.data.wasm` 逐节校验 | 12–20 |

## 6. 明确不做（或永久降级）的清单

- **wasm64**：LLVM 19 的 `wasm-ld` 给 table64 发的 elem 段偏移是内存地址而非表下标，
  一实例化就 `table index is out of bounds`（`docs/reference/llvm-backend.md:190-200` 有实测记录）。
  短期内只能 wasm32。
- **真线程/`spawn`/`shared`**：依赖 `clone`+`futex`+`%fs`（`rt.c6:1950-2180`）；
  wasm threads 是可选提案，不追。wasm 下单线程语义 + `__c6_atomic_*` 退化成普通读写。
- **网络**：WASI preview1 无 socket（rt.c6 里 36 个 socket 函数 + 67 个 getaddrinfo 函数）；
  `std/net` 的 49 个**协议编解码**模块（http/ws/dns/quic 帧）是纯 buffer 计算，反而能跑。
- **fork/exec/`/proc`/信号/`mmap` 页保护/`ioctl`/pty/`dlopen`/共享库/TLS 的 `__thread`**。
- **内联汇编与 `rep` 字符串指令**：13 个跳板里 5 个被 C 替身取代，其余永久删。
- **`long double`**：wasm 上是 `f128`，任何运算引 `__addtf3` 等 compiler-rt 符号，freestanding 链接没有
  （tcc 侧的处理是 `XFtype` 退成 `double`，`libtcc1.c:53-58`）。
- **`&&label`（`IR_LABELADDR`）**：把标签当地址在 wasm 里无法表达，直出后端只能拒绝。

## 7. 风险登记

| # | 风险 | 已证实/推断 | 缓解 |
|---|---|---|---|
| R1 | **静默算错**（B5：变参 4/8 字节槽） | 实测 `2 + 0 = 3` | 每个阶段都跑数值断言，不只看"能编译" |
| R2 | 仓库现状不自洽：`wasmtest` 红、文档说绿 | 实测 | 先决定口径（LP64 自包含 or ILP32 互通），再修 `wasm-rt.c`/冒烟；本文不改代码 |
| R3 | LP64 与 ILP32 的长期冲突 | 前端 `type.c6` 无目标宽度开关，`grep triple` 全空 | 走"自包含 i64 模块"可绕；要 C ABI 互通就得加适配层（+2–4 人日） |
| R4 | async 帧在 LLVM 后端缺失 | 实测前端报错 | 单独一期（M2），不要藏在 L0 里 |
| R5 | 门禁形同虚设（缺工具链 `exit 0`） | `a64check.sh:30-35`、`archcheck.sh:39-44` 三处 `exit 0`；`ci.yml:265-267` 自己写明踩过这个坑 | `C6_WASM_REQUIRED=1` 时缺 node/clang/wasm-ld 直接失败；CI 里显式装齐 |
| R6 | 估算偏差 | 两个锚：aarch64 666 行/1 轮（下界）、tcc wasm 1775 行/2 天（同型） | 本文给区间不给点值；M0 一天内可验证前半段 |
| R7 | 文档与实现漂移（std 153 vs 397、GC 头 32 vs 40） | 实测 | L2 入册时一起校正 |
| R8 | 变参 ABI 假设只在 wasm 暴露（x86-64 上全走寄存器，永远测不出来） | 两路都实测到：LLVM 路 `2 + 0 = 3`；C99 路 printf 全空但退出码 0 | 断言必须比数值/文本，不能只看退出码；wasmcheck 里固定几条格式化输出 |

## 8. 结论

- **"wasm 后端"最小可用版本只要 0.5–1 天**（L0 已实测通过，只差把手工步骤变成 CLI）。
- **真正的工作量在 L1**（10–16 人日），且几乎全在"运行库的 wasm 分支"和"LLVM 后端的
  async 帧 / 数据段 ctor / 调用签名"这三处，不在"接一个新后端"这件事上。
- **入册门禁另算 2.5–3 人日**，它不能复用 `tests/run-tests.sh`（`c6c/src/main.c6:1424`
  `-test` 只支持 native），必须仿 `a64check` 自写断言。
- **自己编码 wasm 二进制（L3）12–20 人日**，收益是脱离 clang 依赖，建议单独立项。
- **路线 B 值得先花 1–2 天**（如果目标是"CI 先有一条真门禁"）：C99→emcc 的 hello+切片今天就能绿，
  但它永远到不了 GC/async，别把它当 L1 口径。
- 一句话给决策：**先花 1 天把 L0 变成 `--target=wasm32`，再用两到三周把 L1+L2 做成绿色门禁**；
  L3 与"真线程/网络/wasm64"不进这一期。

## 附录 A：L0 复现命令（本次实测）

```sh
# 1) 构建 c6c（stage0 是宿主 cc，约 1 分钟）
cmake -S . -B build -DC6_ENABLE_TCC=OFF -DBUILD_TESTING=OFF -DCMAKE_BUILD_TYPE=Release
cmake --build build --target c6c -j8        # 产物在 c6c/build/c6c

# 2) 出 IR，剥掉 x86 汇编跳板
./c6c/build/c6c --emit-llvm -nostdlib prog.c6 -o prog.ll
grep -v '^module asm' prog.ll > prog.pure.ll

# 3) 落 wasm32
clang --target=wasm32-unknown-unknown -nostdlib -Wl,--no-entry -Wl,--export-all \
      -Wl,--allow-undefined prog.pure.ll -o prog.wasm

# 4) node 里跑（导出名是 c6_ 前缀；整数是 i64，JS 侧要 BigInt）
node -e '
const fs=require("fs");
const ex=new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync("prog.wasm")),{}).exports;
if (ex.__wasm_call_ctors) ex.__wasm_call_ctors();
console.log("add(2,3)=",ex.c6_add(2n,3n),"main()=",Number(ex.main()));'
# => add(2,3)= 5n main()= 25
```

## 附录 B：本评估的依据（不入库的调查记录）

| 文件 | 内容 |
|---|---|
| `/tmp/wasm-assess/w1-backend-arch.md` | c6c 四后端与 IR 契约、钩子清单、路线 B/C 的分解 |
| `/tmp/wasm-assess/w2-tcc-wasm.md` | tcc 形态 wasm 链路清点、能力对 c6c 的差距表（11 项） |
| `/tmp/wasm-assess/w3-runtime-surface.md` | `lib/rt.c6` 21 个功能块、80 个 syscall、5 个必需跳板、GC/async 可移植性、std 397 模块分层 |
| `/tmp/wasm-assess/w4-tests-ci.md` | 用例分类（111 文件驱动 + 119 CTest）、`a64check` 模板、CI 8 个 job 的增量 |
| `/tmp/wasm-assess/w5-probe.md` | L0/L1 实测、11 个阻塞点的原文报错、`wasmtest` 红的证据 |
| `/tmp/wasm-assess/w6-c99-emcc.md` | `C6C_LLVM_WASM=1` → `emcc` 通路的实测（路线 B） |