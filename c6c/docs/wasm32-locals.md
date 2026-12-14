# wasm32 后端 local 过度声明（V8 `local count too large`）

日期：2026-12-15。修的是 `c6c --target=wasm32` 的一个后端 bug：产物里单个函数
请求的 wasm local 数量等于 IR 的**全部 vreg 槽数**，而不是该函数真正读写的
local 数；x64lang 里的几个聚合局部量把 `run()` 推到 47 万个 local，V8 直接拒绝
编译（上限 50,000）。

## 1. 根因

### 1.1 IR 的 vreg 槽位也用来给聚合局部量占帧空间

前端给每个临时值/局部量发一个 vreg（`src/ir.c6:538` 的 `irfn_vreg`，每函数单调
递增，不复用）。大聚合局部量（数组/结构体）不是存进一个 vreg，而是让出一段连续
的 16 字节帧槽：

- `src/parse_stmt.c6:54` `frame_slots_for(size)`：`k = ceil(size / 16)`，连续调用
  `k` 次 `irfn_vreg` 占槽，返回最后一个槽号；
- 真正的读写走 `IR_ADDR` 的槽偏移（`X64_SLOT(n) = -16*(n+1)`），再按地址
  `LOAD/STORE/COPY/MEMSET`。这段里的**绝大多数槽号从未作为 vreg 出现在任何
  IR 操作数里**，只是栈帧保留区。

x64lang 正好撞上两个超大的聚合局部量：

| 位置 | 局部量 | 大小 | 槽数（ceil(/16)） |
|---|---|---:|---:|
| `src/x64/link.c6:407` `struct Linker`（`MODULE_MAX=256` @ `:89`、`LINK_NAME_MAX=96` @ `:62`；`mods[256]` + `missing_needed[256][96]` 等） | `run()` 里的 `Linker lk = {0};`（`src/main.c6:2451`，函数 `src/main.c6:2442`） | 6,786,424 B | 424,152 |
| `src/x64/link/tests.c6:252` 等 test 块 | 每个 test 里的 `Linker lk = {0};` | 6,786,424 B | 424,152（多个 test 叠加到 2.5M） |
| `src/x64/main.c6:2505` | `run()` 里的 `Elf libs[MODULE_MAX]`（`sizeof(Elf)=2720`） | 696,320 B | 43,520 |
| `src/main.c6:2447` | `run()` 里的 `Elf e` | 2,720 B | 170 |

`run()` 的 `nvreg` 因此是 **471,581**：424,152 + 43,520 + 170 = 467,842 槽是
聚合局部量保留区，剩下的约 3,739 才是真正的标量/临时 vreg。

### 1.2 wasm32 后端把每个 vreg 都声明成一个 wasm local

修复前的 `src/wasm.c6`（旧 `1983-1989` 行）：

```c
/* locals 声明：i32×3（entry/fp/pc）+ i64×(nvreg+便签) + i32×便签 */
wb_leb(b, 3); ... WV_I32;
wb_leb(b, nvreg + WASM_SCR_I64); ... WV_I64;
wb_leb(b, WASM_SCR_I32); ... WV_I32;
```

局部量下标写死为 `WL_VREG(n) = 15 + n`。也就是说，哪怕一个 vreg 只以
`IR_ADDR` 的立即数槽号出现在内存访问里，它也会被声明成一个 `i64` wasm local。

后果（当前 x64lang main `29e8e1d` 实测）：

- 修复前编译产物：5,228,407 B / 2,067 函数；
- 函数 #2065（1-based，`run()`）：body **21,706 B**，声明 **471,596** 个 local
  （3 个 i32 + 471,589 个 i64 + 4 个 i32；`nvreg=471,581` + 8 个便签 + 11 个固定量）；
- `new WebAssembly.Module` 报：
  `Compiling function #2065 failed: local count too large @+5019278`。

背景文档 `docs/x64lang-model-lazy-host-lift.md` §2.3 在 x64lang `f66cedb` 上记的
是 4,994,561 B / 1,978 函数、函数 #1976 声明 470,292 个 local；同一个根因、同一个
`run()`，只是 x64lang 后来多了 21 个提交、函数/字节数变了。

## 2. 改法

### 2.1 后端只声明真正被引用的 vreg（`src/wasm.c6`）

- `WEmit` 增加 `u32 *lmap`（vreg → 压缩后的 wasm local 下标，0 表示未声明）和
  `u32 nvl`（声明了多少个 vreg local）（`src/wasm.c6:629-630`）。
- 新增 `w_vloc(e, v)`（`src/wasm.c6:646`）：查 `lmap`，越界/未声明直接
  `wasm_err`（fail closed，不会静默读错 local）。
- `we_setv`/`we_getv`（`src/wasm.c6:719/738`）以及 `wasm_emit_fn2` 里直接发
  local 的地方全部改为 `w_vloc` / `e.nvl`。
- 在 `wasm_emit_fn2` 里加"预扫 1b"（`src/wasm.c6:1896-1953`）：
  1. 标记所有形参槽 `f->params[]` 和 async 保留槽 0..3；
  2. 按 `IR_FIELDS` / `IR_LABELS` 标记每个 op 用到的 vreg：`dst`，非标签的
     `a/b/c`，另补 `IR_ALLOCA`/`IR_MEMSET` 的 `a`、`IR_LABELADDR` 的 `dst`、
     `IR_JMPIND` 的 `a`（`IR_FIELDS` 表里 `labeladdr`/`jmpind` 两项缺省为 0）；
  3. 按 vreg 号升序把被标记的 vreg 压成 `15..15+nvl-1`（确定性，与出现顺序无关）。
- local 声明改为 `i64×(e.nvl + WASM_SCR_I64)`，便签起始下标
  `e.lt = 15 + e.nvl`（`src/wasm.c6:2070-2080`）。
- **帧布局不变**：`e.frame` 仍是 `16*nvreg + fextra`（async 仍是
  `wasm_async_fsz(nvreg)`），`IR_ADDR` 的 `$fp - 16*(n+1)` 地址、`e.need` 的
  写穿同步、形参落槽全部原样。省掉的只是"从没被任何 op 读写过的 vreg 的 wasm
  local"；那些槽只通过帧内存访问。wasm local 默认零初始化、未使用 local 不会被
  读取，因此没有丢任何 local 初始化语义。
- 错误路径补 `free(e.lmap)`（含标签表分配失败）。

### 2.2 同次修复的两个前置/连带问题（`lib/rt.c6`）

当前 HEAD（`09b26aa` 之后）的运行时有两处让 wasm32 前置验证跑不起来：

1. **wasm32 引用未定义的 `__c6_fsbase`**：`09b26aa` 把调度器/errno/临时缓冲改成
   每线程状态，`c6c_co2_tls`、`c6c_tls_ensure`、`c6c_at_lock` 引用了 x86-64
   汇编跳板 `__c6_fsbase`，但没有 `#ifdef __C6_WASM__`。结果连
   `int main(void){return 0;}` 用 `--target=wasm32` 编都报
   `未定义的符号 '__c6_fsbase'`。修法：wasm 单线程下用静态
   `C6Co2Tls c6c_wasm_tls`（`lib/rt.c6:893-911`），`c6c_tls_ensure` 直接置 ready
   返回（`lib/rt.c6:2344-2350`），`c6c_at_lock` 只在非 wasm 下调
   `__c6_fsbase`（`lib/rt.c6:2523-2527`）。这些改动都在 `#ifdef __C6_WASM__`
   分支里，native/C99 预处理结果不变。
2. **`-c lib/rt.c6` 的 c6 语言规则**：`c6c_sys_calib` 的 `snap0[128]` /
   `snap1[128]` 未初始化（`lib/rt.c6:128-129`），在 `09b26aa` 引入；直接
   `c6c -c lib/rt.c6` 会报 `variable 'snap0' must be initialized`（`ldcheck`
   因此红）。改成 `= {0}`。这是 c6 的既有规则，不改写只影响本文件；
   副作用见 §3.4：native/C99 产物因此多出两条零初始化，字节数 +16~24 B
   （C99 `--emit-c` 文本 +243 B）。

## 3. 验证

环境：Node v24.13.1；c6c 0.7.0（本树，宿主 gcc 12.3.0 `-x c -O2` 构建）；
x64lang main `29e8e1d`（只读）。

### 3.1 编译产物

```sh
cd /media/winger/_dde_data/x64lang
/tmp/superc-wt/c6c/build/c6c -I src --target=wasm32 \
  -o /tmp/x64lang-final1.wasm src/main.c6 src/hash.c6 src/x64/*.c6 src/x64/wasm/*.c6
# c6c: /tmp/x64lang-final1.wasm（wasm32 后端，2067 个函数，5202666 字节）  ≈1.4 s
```

| 指标 | 修复前 | 修复后 |
|---|---:|---:|
| 模块字节 | 5,228,407 B | **5,202,666 B** |
| 函数数 | 2,067 | 2,067 |
| 最大声明 local | 471,596（#2065 `run`，body 21,706 B） | **6,096**（#235，body 107,137 B） |
| 超过 50,000 local 的函数 | 1 | **0** |
| `run()` 声明 local | 471,596 | **1,147**（body 21,706 → 19,184 B，local 下标从 3 字节 LEB 变 1~2 字节） |
| local 总数 | 854,152 | 340,210 |

```sh
node -e 'const fs=require("fs");const b=fs.readFileSync("/tmp/x64lang-final1.wasm");console.log(WebAssembly.validate(b));new WebAssembly.Module(b);'
# true
node c6c/tests/wasm/inspect.mjs /tmp/x64lang-final1.wasm   # 契约检查（import 仅 linux.syscall 等）
```

`new WebAssembly.Module(...)` 编译通过，不再有 `local count too large`。

### 3.2 `_start` 能在 Node 里跑进 x64lang

用仓库自带的 `c6c/tests/wasm/linux-host.mjs`（提供 `linux.syscall` shim）：

```sh
node --input-type=module -e '
  import { runWasm } from "./c6c/tests/wasm/linux-host.mjs";
  const r = runWasm("/tmp/x64lang-final1.wasm", { argv: ["x64lang"], cwd: "/tmp" });
  console.log(r.exitCode, r.syscalls, r.stdout.length);
'
# 2 165 10849
```

`_start` 进入 `main` → `parse_args`，打印 x64lang 的 usage 全文（10,849 B，无
trap），随后因 `c->input == 0` 以退出码 2 结束（共 165 次 `linux.syscall`）。
注意 c6c 的 wasm `_start` 目前把 `argc/argv` 按 0 传（`src/wasm.c6` 的
`wasm_emit_start`），所以命令行 `--version/--help` 的 argv 传不进去；它执行到
的是"无参数 → usage + exit 2"这条 main 路径，已证明模块真在宿主里跑了 x64lang 的
main。

### 3.3 确定性

同一输入连续两次编译：

```sh
sha256sum /tmp/x64lang-final1.wasm /tmp/x64lang-final2.wasm
# b03ae375d0b027c4cc1506cc8f64a356b66e5c8c7903840b198ad771d83b2280  both
cmp /tmp/x64lang-final1.wasm /tmp/x64lang-final2.wasm   # 相同
```

### 3.4 负控（非 wasm32 目标）

- **wasm.c6 改动本身不影响 native/C99**：用同一个 `rt.c6`（`C6C_RT=<原 rt.c6>`）
  分别跑原 c6c 与修后 c6c，native ELF 与 C99 `--emit-c` 输出逐字节相同
  （`t1=7880 B`、`t2=32424 B`、`07-stdlib=41952 B`、`10-fileio=34152 B`）。
- **使用修后 `rt.c6` 时** native ELF 有 +16~+24 B、C99 `--emit-c` 有 +243 B 的
  差异，唯一来源是 §2.2 第 2 条给 `snap0/snap1` 补的 `= {0}` 零初始化（HEAD
  `09b26aa` 的既有 `ldcheck` 失败）；与 wasm local 压缩无关。

### 3.5 c6c 自身测试

在 `/tmp/superc-wt`（`C6_ENABLE_TCC=OFF`，复制 superc 仓的最小目录布局，CMake
构建）跑，最终修后二进制 `build/c6c` 上：

- `cmake --build build --target fast`：**全绿**。其中
  `unitcheck 21/0`、`ctest-c6c 117/0`、`pmtest 88/0`、`ldcheck 13/0`、
  `wasmcheck 15/0`（14 用例 + trap）、`c99suite` 语言层失败 0（149 通过 / 150，
  1 条匿名成员 C11 超出口径）、`tests1-check` 3 通过 / 0 运行失败 / 0 编不过、
  `tests2-check 117 通过 / 0 意外失败`（1 条已知 `99_fastcall` SIGSEGV 运行期
  异常，不计失败）、`llvmtest 103/0`、`a64check 11/0`、`archcheck 4/0`、
  `embedcheck 5/0`、`pkgcheck 12/0`。
- 扩展目标全部 `RC=0`：
  `selfhost` 自举两遍逐字节 fixpoint（3,490,008 B）、`selfhost-opt` 的
  O1/O2/O3 三级 fixpoint、`selftest`（20026 类型 + IR 自测）、
  `stdtest 397/0`、`diagtest` 327 条预期报错 / 0 条没报错、
  `c99test 103 一致 / 0 不一致 / 1 跳过`、`test-c6c` 前端 139/0、跑通 78/0、
  `regression-c6c 92/0`。
- `check-all-c6c` 唯一未跑全的是 `kernelvmlinux`（会联网下载 Linux 6.12 源码并
  需要 qemu，本机环境不适合）；其余 `check-all-c6c` 目标与上述 `fast` + 扩展目标
  覆盖（`build-tcc` 在早先同版本树上 `Built target` 通过，未发现回归）。

## 4. 剩余限制

- **只压缩"未被引用"的 vreg 局部量，不做活跃区间复用/溢出**：若某个函数真的
  有超过 50,000 个被 IR 操作数引用的 vreg，仍会撞 V8 上限（x64lang 最大 6,096，
  离上限很远）。
- **帧内存仍按 `16*nvreg` 保留**：聚合局部量仍占真实帧空间（x64lang `run()`
  约 7.5 MB，测试块里有 40 MB 级的帧，但那些 test 函数不在 `_start` 调用链上）。
  wasm `$sp` 初值只有 16 MB，实际运行大函数 + 深调用链仍可能撞栈/数据段；这是
  前端"16 字节/槽"布局的既有约束，不是 local 数量问题。
- **`_start` 不传 argv**：wasm 后端 `wasm_emit_start`（`src/wasm.c6:3200`）仍用全 0 参数调 `main`；
  x64lang 只能跑出无参数 usage 路径，不能从宿主传 `--version`/输入文件。
- **运行时多线程**：wasm32 没有 `%fs`/线程克隆，`lib/rt.c6` 的 per-thread 状态
  在 wasm 下退化成静态单槽；需要多 worker 的 x64lang `--lift-jobs` 只能在原生
  宿主跑（wasm 必须单线程）。
- 本次验证未发现其它 V8 上限问题（模块 5.2 MB / 2,067 函数 / 最大 body 107 KB
  均远低于引擎限制）；`check-all-c6c` 的 `kernelvmlinux` 会联网下载内核并跑 qemu，
  在本机离线/无 qemu 环境未跑（其余本地目标单独跑）。
