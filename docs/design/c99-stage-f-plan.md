# 阶段 F：`--emit-c` 换成可读 C99 后端，删除旧后端与 `c6c99`

> **状态**：已被 [c99-switch-surface.md](c99-switch-surface.md) §8/§8b/§8c 取代，以下为历史计划；正文不回写。
>
> **索引**：[文档索引](../README.md) · **相关**：[c6-ast-c99-design.md](c6-ast-c99-design.md)（原始设计与 D4/D5）、
> [c99-backend.md](../reference/c99-backend.md)、[c99-legacy-removal.md](c99-legacy-removal.md)（影响面清单）、
> [c99-emitc-parity.md](c99-emitc-parity.md)（失败归因清单）
>
> 本文记录**为什么 0.8.0 押后**、**删旧前必须跨过哪些门槛**、以及**实测基线**。数字都是 2026-12-15 在
> 发版树上真跑出来的，不是估计。

## 1. 决策

原设计（[c6-ast-c99-design.md D4/D5](c6-ast-c99-design.md)）把新后端做成独立程序 `c6c99`，
`c6c --emit-c99` 只做 `fork`/`exec` 转交，并写明「切换放到阶段 F」。现在定下来：

1. **不要 `c6c99` 这个独立程序**，也不要 `--emit-c99` 转交入口；
2. **删除旧后端 `c6c/src/c99.c6`**，`c6c --emit-c` 直接产出人类可读 C99；
4. **落地路线定为 B1：把 AST 后端（`std/analysis/{lex,pp,ast,parse,emitc}.c6`）搬进 c6c**
   （2026-12-15 拍板）。同一轮实测过三个候选形状，判定见
   [c99-in-c6c-port-plan.md](c99-in-c6c-port-plan.md) §2、§4：

   - **B3 文本后处理**：构造上不可能满足「可读」——旧产物里类型已擦（`calls.c6` 的 492 个
     函数定义里 487 个返回 `uint64_t`、实参一律 `(uint64_t p0, ...)`），文本层无从还原。淘汰。
   - **B2 复用前端**（在 c6c 的 lowering 旁挂 24 B 形状事件流，发射时回扫 IR 区间重放）：
     三条目标全 PASS，净增只 +0.9…1.9%，**但它不是那个基于 AST 的后端**，等于把已投在
     `emitc.c6` 上的语义工作降级成参照实现再重写一遍。淘汰。
   - **B1 平移**：满足「基于 AST 的后端 + c6c 一个程序」的原意，代价按实测记账——
     净增 **+25,477 行（c6c 源码 +31.2%）**、c6c text **+47.5%**、边际驻留 13,517 B/行、
     16× 跨度 → **每行成本 多文件 2.79× / 单 TU 4.16×**（阈值 2.6 出自 `c6c/bench/thresholds.json`；
     原写「82.2× / 每行 5.14×，超 `c99-thresholds.json` 的 ≤2.6×」**两处口径都错**——那个 json 里没有
     linearity 键，而 `bench.py` 的线性度只跑 `-E`、不经过任何 C99 后端；详见
     `c99-in-c6c-port-plan.md` §2.1 下的更正块）。**这些代价
     是被接受的，不是被忽略的**，所以下面三刀是 B1 的前置而不是可选项。

   **B1 的三刀（顺序即依赖顺序）**：

   1. **bootstrap 死结**——stage0 是宿主 `cc -x c` 编**单个 TU**（`cmake/C6CBuild.cmake:26-35`），
      `std/analysis` 用 `module`/`import` 不是 C，三条合并路实测全踩坑。先拿最小的 `lex.c6`
      走通一条可复制配方（含 7 个函数名冲突 `if`/`ty_*`、2 个 tag `Arena`/`Sym`、6 个 typedef
      `i8..u64` 的改名侧决定），再按配方搬其余模块。
   2. **设计律改写**——`c6c/docs/design.md` 的「≤500 B/行 → 禁止驻留 token、禁止表达式 AST」
      收敛为**只约束 native 流水线**，`--emit-c` 的 AST 驻留列为登记在册的显式例外
      （已改，见该文件 §0 表格第三行）；native 路径的预算仍由 `bench` 与 CI 守着。
   3. **线性度**——两处真 O(N²) 必须修掉（`emitc.c6` 的逐声明全程序去重回扫
      `em_type_dup_program`/`em_proto_seen_program` + `parse.c6` 的无哈希符号链表），
      判据固定为「**发射/解析阶段、相邻 4× 段、每行成本比 ≤2.6**」；
      `c99-thresholds.json` **没有** linearity 键（我已核），要给它加线性度断言就得**新开一条键**并说明口径，
      **不许靠调阈值蒙过去**，改阈值必须在 CHANGELOG 里写明理由。

## 2. 现状基线（实测，2026-12-15）

同一份语料 `tests/*.c6`（51 个文件），同一编译口径 `cc -std=c99 -w -c`：

| 后端 | 发射成功 | 产物能编 |
|---|---|---|
| 旧 `c6c --emit-c`（`c6c/src/c99.c6`，IR 直译） | 50/51 | **39/51** |
| 新发射器（`std/analysis/emitc.c6`，AST 重建，`--single-c` + inline 运行时） | 26/51 | **17/51** |

新发射器失败清单（截至合入自动 typedef 修复 `e8f4a3e` 之前测得，typedef 一类已改判）：

- **发射失败**：`async`、`async_frame`、`async_highfd`、`async_state`、`gc_async`、`gc`、`closure`、
  `fn_lit`、`defer_scope`、`err_ids`、`foreach`、`foreach_iter`；`--single-c` 下另有
  `interface`、`method`、`slice`、`generic`、`generic_fn`、`typename`、`thread`、`tuple`、`fstr`
  （其中 `tests/interface.c6` 逐文件模式能发射——**模式相关**，要单独查）。
- **产物编不过**：`enum_scope`、`gc_chain` 等；根因是跨模块类型别名（`u8`/`u32`）不发、
  泛型模板体外漏裸 `T`。

旧后端在此语料上的缺口只有 `closure`/`fn_lit` 发射失败，以及 `foreach_iter`/`fstr`/`generic`/
`generic_fn`/`interface`/`method`/`slice`/`thread`/`tuple`/`typename` 产物编不过（**旧后端并非全对，
只是错得不同**）——所以「补齐到 ≥ 39/51」是地板，不是天花板。

## 3. 删除前必须跨过的门槛

> **口径修正**（[c99-legacy-removal.md §6.5](c99-legacy-removal.md) 复核）：上面那张 51 行表里的
> `tests/*.c6` 是 c6 语料；旧后端**自己的门禁**语料是 `c6c/tests/c/*.c`，实际有 **110** 个文件，
> 可比集 **103**（`c99-diff.sh:29-37` 排除 native-only 6 条 + compile-only 1 条）。同一把尺子
> （宿主 `cc -w -O1`，即 `c99-diff.sh:44` 现行口径）实测：
>
> | | 旧 `--emit-c` | 新发射器 |
> |---|---|---|
> | 行为与 native 一致 | **103/103（100 %）** | **61/103（59 %）** |
> | 发射失败 | 0 | 30 |
> | 产物连 `-w` 都编不过 | 0 | **4**（`c99-semantics`、`empty_agg_init`、`realworld`、`typedef_multi`） |
> | **值错/崩但编译通过** | 0 | **8**（`signed_load` int8/int16 零扩展而非符号扩展、`unary_promote`、
>   `vla_param`、`vla_multi`、`const_builtin`、`const_usual_conv`、`paren_string_init`、`c99_pp`） |
>
> 11 处 `--emit-c` 提及里**只有 2 处真消费产物**（`c99-diff.sh:41`、`tests/unit/run.sh:86`），其余 9 处
> 是旗子名出现在互斥/路径断言文本里，改名即可；仓库里**没有**提交进版本库的 `--emit-c` golden 或校验和。

0. **门槛 0（最硬的一道，先于覆盖数）**：清掉新发射器**静默给出错误结果或编不过**的那 12 条。
   旧后端在这把尺子上是 100 %，所以 `c99test` 今天是绿的；换成新发射器会让 8 条「值错而不知」
   进交付路径——这不是覆盖率问题，是正确性问题，语法面补齐补不掉它。
1. **覆盖不低于旧后端**：`tests/*.c6` 上「产物能编」≥ 39/51，且**旧后端能编而新后端不能编**的
   文件集合为空（逐文件比对，不看总数）；`c99-diff` 的 103 条可比集上行为一致率必须回到 100 %。
2. **`--emit-c` 的四类既有消费方全部迁移**（出现次数为实测值）：
   `c6c/tests/c99-diff.sh`（1 处，语料 `c6c/tests/c/*.c` 共 110 个文件）、
   `c6c/tests/emit-header.sh`（1）、`c6c/tests/out-flag.sh`（5）、`c6c/tests/test-flag.sh`（2）、
   `tests/unit/run.sh`（2）。基线按新产物形态重建，**不许**用放宽阈值或删除断言的方式凑绿。
3. **自举链不受影响**：`c6c/tests/selfhost.sh` 不引用 `--emit-c`（实测 grep 无命中），但发射器一旦
   进 c6c 的 TU，`selfhost` 的逐字节 fixpoint 必须重跑并保持一致。
4. **`--emit-ctu` 不动**：它服务纯 C 交叉编译（rtos-c6），与本次删除无关。
5. **文档与安装口径同步**：`docs/reference/cli.md`、`docs/reference/c99-backend.md`、`c6c/README.md`、
   `cmake/C6CInstall.cmake` 里 `--emit-c` / `--emit-c99` / `c6c99` / `C6_C99` 的叙述全部改写。

## 4. 结构性问题：发射器住哪儿（[sub-007] 判定 A 不可行）

c6c 的 stage0 是**宿主 C 编译器直接编单 TU**：`C6_ENABLE_TCC=OFF` 时构建命令就是
`${CMAKE_C_COMPILER} -x c -O2 -o c6c/build/c6c c6c/src/c6c.c6`（`cmake/C6CBuild.cmake:26-35`）。

- **A 源码直进 —— 不可行**（三条独立硬伤，见 [c99-legacy-removal.md §6.1](c99-legacy-removal.md)）：
  ① `std/analysis/*.c6` 开头就是 `module std.analysis.lex;` / `import std.core.types;`，
  `gcc -std=c99 -x c -fsyntax-only std/analysis/lex.c6` 直接 `error: unknown type name 'module'`，
  而同一命令对 `c6c/src/c6c.c6` 是过的——要 include 就得把 `ast 3523 + lex 793 + pp 3809 +
  parse 8197 + emitc 8327 = 24,649` 行里的 `module`/`import`/`Str`/切片全退化成 C99，那是重写；
  ② 单 TU 下 7 个函数名 + 2 个 struct tag 硬撞（`Arena`/`Sym`/`ty_array`/`ty_ptr`/`ty_func`/
  `ty_slice`/`path_join`），tag 撞名意味着**两套类型系统长期共存**；
  ③ 架构上被写死禁止：`c6c/docs/design.md:5,15` 的「不建表达式 AST、不驻留 IR、≤500 B/行」，
  以及 `c6-ast-c99-design.md:124`（§2.3 第 3 条）「**不要把 `std` 模块塞进 c6c**」；
  `bench-c6c` 的阈值（`C6CCheck.cmake:300-303`）就是这条模型的机器证据。
- **B 适配移植**：能同时满足「无独立程序」与「stage0 只要宿主 cc」，代价是单 TU 体积 +约 30%
  （对照 `c6c/src/*.c6` 现 81,783 行），冲击 `stage1check` 与 `bench-c6c` 预算；c6c 侧
  `c6c/src/arena.c6:18-131` 可替 `std.core.mem.Arena`，但 `Str`/切片签名要逐个降级成 `const char*`。
  `lib/rt.c6` **不受牵连**（新后端自带 `emitc_runtime_header/source`，`emitc.c6:7612/7617`）。
- **C 构建期生成物嵌入 —— 已实测：链接可行、运行不可行**。闭包是 **12 文件 / 28,563 行**
  （`C6CCheck.cmake:131-143` 的 `_C6C_C99_SRCS`：`examples/c6c99.c6 1311`、`parse 8197`、
  `emitc 8327`、`ast 3,523`、`lex 793`、`pp 3,809`、`std/core/{mem,types,err}`、`std/text/str`、
  `std/os/{fs,path}`；**`cfg.c6` 不在此闭包内**，只进 `stdub`）。把它编成 `libc99cli.a` 链进 c6c：
  引导**不成环**（破环点是 stage0 `tcc/c6`），854 个导出符号里**只撞 `main` 一个**（`objcopy
  --redefine-sym` 即清），旧 `--emit-c` 产物 **5 个文件逐字节 0 差异**；代价是 c6c 二进制
  4,144,248 → 6,077,965 B（**+46.7 %**）。但**进程内调用跑不起来**：`--emit-c-ast` 单条
  `arith.c6` 即 `rc=124`，`/proc/<pid>/wchan = sigsuspend`（嵌在 c6c 内死锁），改由外部 `main`
  调用则**段错误 rc=139**——`.a` 是带 `lib/rt.c6` 完整 `_start`/TLS/协程调度的**程序形态**，
  两套运行时抢 `%fs` 与 `sigsuspend` 调度器。同一份 `.a` 当独立程序经 tcc `_start` 引导则
  12 个 fixture `emit 12/12`、`cc 12/12`。**卡点是运行时模型，不是命名**。
- **B 适配移植**：`A`、`C` 都到不了终点后，「一个二进制内产出可读 C99」**只剩这一条**：
  ≈25,000 行 c6→C99 重写（切片 ≈145 处、`Str` 值类型 ≈394 处、泛型 `T@` 需手工单态化、
  `module`/`import` 需手搓链接；C 层函数名真撞只有 6 个 `ty_*`，加前缀即可）。除体量外还要
  推翻 c6c 自己的设计指标（`c6c/docs/design.md:5,15`「不建表达式 AST、不驻留 IR、≤500 B/行」，
  由 `bench-c6c` 阈值把守）。

**spike 建议**：维持现状（`--emit-c99` 继续 fork/exec 转交）。若确要「c6c 自己产出可读 C99」，
只有路线 B，且必须先剥掉发射器对 `lib/rt.c6` 的运行时依赖。

**另一处澄清（写给下一个读这份文档的人）**：「删旧后端」与「用户不该看到两个编译器程序」
这两件事，**不必然**要求「发射器源码进 c6c 单 TU」——把 helper 降级成不装进 PATH、不写进
`--help` 的私有可执行（gcc 的 `cc1plus` 就是这个形状）也能满足；真正的前提是 §3 的**门槛 0**。

## 5. 提交切分（回滚友好）

1. 发射器落地 c6c TU（新开关，旧 `--emit-c` 输出**逐字节不变**，作为对照组）；
2. 补齐语言面（每批一类构造，各自带语料）；
3. 切默认：`--emit-c` 走新发射器，五条消费方基线重建；
4. 删码：`c6c/src/c99.c6`、`examples/c6c99.c6`、`--emit-c99`/`--emit-c99-single`/`C6_C99`、
   相关 CMake target；
5. 文档与发版说明。

任何一步出问题都能单独退，不必整体回滚。

## 6. 进度（滚动更新，数字均为实测）

### 已合入

| 提交 | 内容 | 实测 |
|---|---|---|
| `fix(c99): emitc 为 c6 裸用的聚合标签补自动 typedef…` | struct/union/enum 裸名补发 typedef，与源码显式 typedef 双向去重；块作用域聚合改显式 `em_todo` | `tests/interface.c6` 严格编译通过；`std/text/str.c6` 的 `unknown type name 'Str'` 归零 |
| `fix(analysis): 解析层五项修复…` | 批次 3/4：`catch (e)` 括号绑定、`struct X!error f()` 分派歧义、元组前瞻（`((` 递归 / 元素走 `ps_post_type` / IDENT 先查已声明名 / `_` 解构）、表达式位置泛型 `f@T(...)`、限定名 `a.b.C` | 目标 8 条语料「解析器没认出」清零；`tests/*.c6` 发射 22/51 |
| `fix(c99): 修 slice 自动 helper 的发射顺序…` | 批次 2/7：helper 挪到用户 typedef 之后、逐文件模式 `em_type_defs_unit` 统一走带去重集合的口径、`AS_FOREACH` 迭代器降级为 `while (has/next)` | 矩阵 A 22/4/25→**24/2/25**，B、C 各 21/5/25→**24/2/25**；`c99cli` 41→**53/0** |
| `fix(analysis): 清掉门槛 0 的 12 条静默错值与产物编不过…` | int8/int16 改符号扩展、整数提升与返回码截断、数组形参长度保真、多维 VLA 崩溃、内建常量求值与 usual arithmetic conversions、带括号字符串初始化、预处理语义、空聚合/匿名 tag 类型登记、多声明符 typedef、二维数组形参保留尾维 | **静默错值 8→0、产物编不过 5→0、可比集行为一致 60→73/103**；VLA 走 C99 直通而非 `em_todo` |
| `chore(gitignore): 忽略 /.vtmp/ 与 /.gate-tmp/` | 见下方事故记录 | 跟踪中的 scratch 归零 |
| `refactor(c6c): 共享数据重定位表搬到 datareloc.c6…` | 坑 1 处置：`C99_RLOFF[]`/`C99_RLTGT[]`/`C99_NRL` → `c6c/src/datareloc.c6` 的 `DR_OFF[]`/`DR_TGT[]`；`c99_wasm_mode()` → `env.c6` 的 `env_llvm_wasm()` | 旧 `--emit-c` 产物逐字节 0 差异、`c99test` 103/0/跳过 1、`selfhost` `c6c2 == c6c3`（3,494,160 B） |
| `docs(c99): 冻结新后端要复刻的运行时契约` | 协程 21 符号 / GC 10 项 / 16 个 `__asm__` 跳板 + helper 缺口三列表（新后端 20 个 helper 与旧后端 53 个 `__c6_*` **零重叠**）+ 批次 5/6 必发清单 | 批次 5/6 的前置，纯文档 |
| `fix(c99): 类型保真度与头文件可见性第一批` | 「符号 → 所需头/feature 宏」按需表；feature 宏发在所有系统头之前 | 严格零告警 55→**59**；`host_headers`/`strnlen` 严格零告警；`c99cli` 65→**70/0** |
| `refactor(c6c): 发射模式查询口 emitmode.c6 归口 C99_MODE` | 13 处外部读点收进唯一查询口，`llvm.c6` 裸 `getenv` 收进 `env.c6` | 旧产物 6 输入逐字节一致、`c99test` 103/0、selfhost 定点、`c6c-objcopy`/`c6c-ar` rc=0 |
| `refactor(c6c): 五条 --emit-c 消费门禁后端可参数化` | `C6_EMIT_BACKEND=legacy\|ast`，唯一取值处 `c6c/tests/emit-backend.inc` | 默认 legacy 的构建图与命令行逐字节不变：`c99test` 103/0、`outflag` 11/0、`emitheader` 22/0、`unitcheck` 21/0 |
| `docs(c99): 四把尺子的同刻基线复测` | `c99-parity-baseline.md`；查明 A/B/C 三组合数字本就相同、旧文档差值是相对路径假差 | 行为不符两语料均为 **0**；产物 `R(`/`FR[`/`D[`/`__asm__` 命中 0/0/0/0 |
| `fix(analysis): 解析层补齐 C 语料缺口` | 区间/嵌套指定初始化、`va_arg`、`_Complex`/`__int128`、函数 typedef 声明符、`int (*p)[4]`、`[const 4]`、三字符组、`__builtin_offsetof` 带下标等 | C 语料发射 **73→94/110**、严格零告警 **55→70**、可比集行为一致 **73→91/103** |
| `std/analysis: 批次 F-1 —— 不捕获的 fn 字面量真发成普通 C 函数`（`36c766f`） | 闭包 ABI **真接通**（非跳板）：五条判据同时成立才发 `c6_fnp_N`（无 env 首参/无 cenv/无 thunk/无静态槽）；捕获族保留 `em_todo` | 五正控三方同值且严格 0 告警、两反证仍 rc=1 不落盘；两把尺子仍 **104/0/1**、普查 **110/110 / 严格 85**、selfhost **4,243,680 未变**、`em_todo(self` 106→106 |
| `std/analysis: 批次 IMPORT —— 驱动层补 import 闭包 + em_program_all 定义趟复位 owner`（`8360b33`） | 新后端首次能吃多模块；`bag` 的 `unknown type name` 18→0 | 人造两模块**三种命令行顺序都 0 error 0 warning**、`Str` 命中 0→114、L0 集（mem/heap/base64/err）unknown 全归 0、两把尺子仍 **104/0/1**、非 import 的 **6 份产物逐字节全等**（变化的 15 份全是带 import 语料）、selfhost **4,243,680 未变** |
| `test(c6c): 批次 补语料 —— 14 份闭包形状 c6 语料 + 3 份区间 case C 语料 + c99-cli §22`（`8015466`） | 尺子分母 104→107 仍齐平；补上 F-1 通路的门禁零覆盖 | 两把尺子 **107/0/1** 双方一致（`不一致` 仍 0）、普查 **113/113 / 严格 87**、unit **49/0/0** 与 **44/5/0**（失败仍那 5 条）、`c99-cli` **139/0**、`ctest` 7/7、`daily` 5/5、两张豁免清单未新增 |

### 当前门禁状态（合入批次 11 用户 asm + 101 条 CLI 断言之后，monitor 在自己树实测，2026-12-15）

**下面每个数都是在同一棵已合并树上、按 CI 的调用方式（`dash`，即 `sh ./tests/c99-diff.sh`）跑的。**

`build rc=0`（先 `rm -f c6c/build/c6c` 强制重编，避开 ON/OFF 共用产物的假绿，见 §事故记录 3）、
`-L daily` **5/5**、`std-ub`/`ubcheck`/`c6c-lint` **3/3**、**`-L c6c -LE perf` 7/7**（合入 101 条
断言后由 job-6 复跑一次仍 7/7）、
`aux` **4/4**（`-L regression -LE aux` 在批次 9 之前为 114/114，之后未完整复跑，重验排在
sub-037 的双树复核里）；`c99perf` PASS（`size_ratio ≤4.03`、`run_ratio ≤0.33`，阈值文件未动）。

**`-L c6c -LE perf` 的条数随 configure 变，别把两种报数当矛盾**（2026-12-16 sub-047 预演实测）：
monitor 自己那棵（`-DC6_ENABLE_TCC=ON` + Ninja，cache 2026-12-15 23:14）注册 **7 条**，
`-N` 复核 `Total Tests: 7`（全量 134 条）；而 CI 形态那棵（`-DC6_ENABLE_TCC=OFF` +
**Unix Makefiles** + gcc）是 **100 条** = 8 门禁 + 92 条 `c6c-regression/*`
（⚠ 这条数字在 `e730ed4` 把 `c6c-c99import` 注册进 `-L c6c` 之后从 99 变 **100**；
本文件早先写的 99 与「7 门禁」都是那时的口径。`regression-c6c.list` 生效行我实测 **92**）
（`cmake/C6Testing.cmake:232-257` 的 `elseif(BUILD_TESTING)` 分支把
`c6c/tests/regression-c6c.list` 也打上了 `c6c` 标签）。两边都是全绿，
但**账面必须同时写条数与 configure**，否则「7/7」和「99/99」看起来像互相打脸。

**两条被证伪的辨版判据**（本文件早先与发版 skill 都写过，已更正）：
`nm -u c6c/build/c6c | grep -c libtcc` 与 `ldd | grep -c tcc` 在 ON/OFF 两棵树上**都是 0**
——链 libtcc 的是 `tcc/c6`，c6c 本体根本不链，**毫无区分力**。可靠判据只有
① stage0 日志文案（`用 /usr/bin/cc 编出自举编译器` = OFF / `用 <repo>/tcc/c6 编出` = ON）
② 产物大小与 sha（本机 OFF 1,617,552 B、ON 4,952,079 B 级）。
另有一条**CI 特有的假绿面**：CI 的 runner 不写 `-G`，默认 **Unix Makefiles**，而 make 对自定义
命令**只比时间戳不比内容**——把 `/bin/true` 拷成 `c6c/build/c6c` 并把 mtime 拨到未来，
`make -C build c6c` 照样 `[100%] Built target c6c` rc=0 且不重写冒充者；
Ninja 会 re-check glob → 重跑 CMake → 重做，所以**本地 Ninja 永远复演不出这个坑**。
套件：`c99cli` **139/0**（批次 11 之前是 75/0，sub-041 补的 26 条
防回归断言每条都有「改坏→变红→还原」的反向凭据；sub-077 又补 §22 八条 `value_case`×`text_pin`
钉 F-1 降形通路）、`c99ext` **25/0**、
`c99suite` **149 通过 / 语言层失败 0 / 超出口径 1（共 150）/ 闸门绿**。
C 语料普查：**发射 113/113、严格零告警 87**（本轮起点 73/55 → 批次 9 后 95/72 →
pp/parse 两刀后 98/74 → 批次 11 asm 后 105/81 → C-A 后 106/81 → C-B 后 108/83 →
批次 16 后 109/84 → C-C 后 110/84 → F-0b/F-0c 后 110/85 → **补语料后 113/87**；
严格红名单 26 → 25（`cleanup_attr` 随 `EmitC.flow_dead` 转绿而行为 md5 一字未变，
改的是产物形状不是语义）→ **26**（补语料批新收的 `case_range_fallthrough`：**行为完全正确**，
我实测三方同值 `fall 3 2 -1` / rc=0，严格侧只 2 条 `-Werror=implicit-fallthrough`
——区间展成 `case 1/2/3:` 后没打跌落标记，归「fallthrough 注释发射」那笔 pending；
余 26 份 = 21 份语料自身账 + 4 份新后端独有告警 + 这 1 份）。
**尺子分母已随补语料批从 104 涨到 107**（可比集 107 = 113 条 − 5 条 asm 豁免 − 1 条 compile-only），
两把尺子仍**完全齐平**：legacy **107/0/1**、ast **107/0/1**（`不一致` 全程 0）；
`tests/unit/run.sh` 分母 **legacy 49/0/0 / ast 44/5/0**（固定 5 条红一字未变）。
普查口径的唯一权威命令：`gcc -std=c99 -O2 -pedantic -Wall -Wextra -Werror -c`（sub-051 已核对
`c99perf.py:443-447/535-541` 与 `c99-cli.sh:55/134`、`c99-ext.sh:41` 的旗子集与此一致，
差别只在编译+链接 vs 只编，不影响告警集合）。
**`-O2` 不能省**：去掉 `-O2` 严格绿是 **82/106**，差额恰好 `sym_sub_const`
（`-Warray-bounds` 只在优化后出现）。而 `c99-backend.md:36/:82` 那两条命令本来就没有 `-O2`
——那是 `c99test` 的宿主编译口径与手工三步示例，**不是普查口径，别互相冒充**，
所以这里不改那两条命令，只把口径差异写死在这里。
可比集 **104**（批次 16 摘掉 `tls_atomic` 豁免行之后；`C6_EMIT_BACKEND=ast`）：
**一致 104 / 不一致 0 / 跳过 1** —— 批次 C-C（`3e6d6a2`）把最后一条 `cleanup_attr`
追平后，**新后端与同尺旧后端完全齐平**（旧后端红线 104/0/1 逐字节未动；摘行前口径是
legacy 103/0/1、ast 102/1/1，C-B 合入当天我复跑过，留作历史）。
自举两条线都在：`C6_ENABLE_TCC=OFF` 强制重编 stage0（`用 /usr/bin/cc 编出自举编译器`，
产物 1,617,552 B，`nm -u` 无 libtcc、`ldd` 无 tcc）；
`--target selfhost` → **`c6c2 == c6c3` 逐字节相同**（4,218,152 B）。

**双树账（sub-037，2026-12-15）**：无 tcc 那棵树（B 树）`-L c6c -LE perf` **99/99** 全绿、
selfhost 逐字节相同；ON 树（A 树）`-L regression -LE aux` **114/114**、`aux` 4/4、
`wasmcheck` **15/0**、`check-install` 通过。**两条口径更正**：
① `c6-selfhost-kernelvmlinux` 在无 tcc 树上是**绿-by-SKIP**（缺输入即 skip 且 rc=0），
**不得计入「通过数」**；② `-L daily` **只在 ON 树注册**（`cmake/C6Testing.cmake:136` 的
`if(BUILD_TESTING AND C6_ENABLE_TCC)`，默认 configure 是 OFF），B 树跑 `-L daily` 是
**0 条命中**而不是 5/5——写「5/5」时必须同时说明用的是 `build-tcc`。

**四把取证脚手架的位置已核准**：`--lex-dump`/`--ast-dump`/`--pp-dump`/`--parse-dump`
**四个入口在 `c6c` 本体（`c6c/src/c6c.c6:96` 起的桥块），不在 `c6c99`**。之前记的「dump 输出
0 行」是调用错二进制所致，**不是回归**。带 `-I .` 从仓库根实测 `std/analysis/parse.c6`：
lex **62,452** / ast **10,736** / pp **9,533** / parse **5,988** 行——B1 四桥全部健在
（摘除排在切默认之后）。

**余 4 条不一致全部是显式发射失败**（会报错，不会给错答案）：`cleanup_attr`、
`generic_array_decay`、`packed_size`、`ternary_npc`——分别对应批次 C-C / C-B×2 / C-A，
规格见 `c99-emitc-parity.md`；批次 11 已把 `invlpg`/`ltr_clflush` 从这张表摘掉。
**但「4 条显式失败」不等于新后端安全**：sub-046 的出口盘点实测出一条**静默值错**——
`case 1 ... 5:` 在 native/gcc/旧后端产物上都是 `ok=15`，新后端产物给 `ok=1`，且 `rc=0` 无任何
诊断（`... 5` 在 parse 阶段就没进 AST）。两把尺子在缺该语料时都看不见它。已列为
**批次 15（危险类，排在 C-B/C-C 之前）**。

- 危险类 2 条**已清零**（原记「静默错计数从 0 回到 2」的倒退已回收）：`complex` 的根因是
  复数目标类型被磨平（改按拼写发 `long double _Complex`）；`is_constexpr` 是 ICE 三目
  折叠丢掉空指针常量的类型合成。各自有最小复现，改动前值错、改动后与 native 同值。
- `invlpg`/`ltr_clflush` 的定性**更正过一次**：它们曾被准备登记成「旧后端同样做不到」，
  但三向对拍实测 native 与旧后端产物行为一致（`ok=7`/`ok=9`）——旧后端是靠**整段丢弃用户
  `__asm__`** 过尺子，新后端是显式报错。按登记口径它们属真缺口，归 `c99-emitc-parity.md`
  **批次 11（用户 `__asm__` 发射）**，不进 out-of-scope。

### CI 形态预演（发版前，2026-12-16，基线 `f11e606`）

发版走「先推 main 盯 CI 绿，再打 tag」，所以推之前必须在**和 Actions 同形态**的树上量一次，
而不是只信我这棵 `C6_ENABLE_TCC=ON` + Ninja 的开发树。两棵独立树（sub-070 一棵、我自己一棵）互相印证：

- **configure/build**：`cmake -S <仓库根> -B <新目录> -DC6_ENABLE_TCC=OFF -DCMAKE_BUILD_TYPE=Release`
  （⚠ **入口是仓库根**，`c6c/` 下没有 `CMakeLists.txt`；我第一版写 `-S c6c` 直接 configure 失败）。
  生成器不写 `-G` ⇒ **Unix Makefiles**（与 CI 一致；Ninja 复演不出 make 只比时间戳那个坑）。
- **stage0 文案是唯一的辨版凭据**：我这棵打出
  `c6c: 用 /usr/bin/cc 编出自举编译器 (c6c/build/c6c，stage0 = 宿主 CC)` ⇒ 确为 OFF 形态。
  （`nm -u | grep libtcc`、`ldd | grep tcc` 在两棵树上都是 0，**没有区分力**。）
- **`-L c6c -LE perf` 的条数在两种形态下不同，且都对**：开发树（ON + Ninja）注册 **8 条**
  （`e730ed4` 注册 `c6c-c99import` 后从 7 变 8），
  CI 形态（OFF + Makefiles + gcc）注册 **100 条** = 8 条门禁 + 92 条 `c6c-regression/*`
  （分叉在 `cmake/C6Testing.cmake:232-257` 的 `elseif(BUILD_TESTING)` 分支）。
  sub-070 实测 **99/99 通过（944.93s）**；我自己那棵跑完 952.10s 后
  `Testing/Temporary/` 里**没有 `LastTestsFailed.log`**（ctest 只在存在失败时才写这个文件），
  且 `c6c-wasmcheck` 在 `LastTest.log` 里是 `Test Passed.`。
  两个数不同**不是矛盾**，报数时必须带上 configure 口径。
- **`package` 作业的三条身份断言（`ci.yml:405-434`）我逐条实跑**：
  ① `VERSION` == `C6C_VERSION` == tcc `C6_VERSION` → **绿**（三处都是 `0.8.0`）；
  ② `grep -q "^## 0.8.0 — " CHANGELOG.md` → **绿**（破折号逐字节核过是 U+2014，不是连字符）；
  ③ 存在主题**完全等于** `c6 0.8.0` 且正文非空的提交 → **红：`git log --format=%s | grep -cxF 'c6 0.8.0'` = 0**。
  ⇒ 这就是发版链上**唯一**的红点，而且是「还没写那笔版本提交」，不是缺陷。
  注意连带后果：`release` 作业 `needs: package`，③ 不放行时 Release **整体 skipped** 而不是红。
- **⚠ 一条容易被误读的口径**：`grep -rn 'EMIT_BACKEND' .github/` = **0 命中** ⇒
  CI 今天那五条 `--emit-c` 链**全部跑 legacy**，新后端在 CI 里**零覆盖**。
  所以「切默认之后 CI 变绿」才第一次构成对新后端的 CI 验证；在那之前，
  ast 侧的账全靠手工尺子（本文件里所有 ast 数字都是我手跑 `C6_EMIT_BACKEND=ast` 得到的）。
  详见 `c99-legacy-removal.md` §6.4c。

### 切默认批的真实成本（2026-12-16 两路取证：sub-072 桥接依赖面 + sub-073 import 闭包；六条我都自己复验过）

**先给结论**：「把 `emitc.c6` 桥进 c6c 单 TU」**技术上没有阻塞**（零撞名、不用改 cmake），
但「切默认」不是一个批，而是 **4 个子批**，而且中途会撞上一条**我们所有尺子都照不到的盲区**（见下）。

#### 1) 桥接本身：可行，且比预想小

| 事实 | 我的复验 |
|---|---|
| `emitc.c6` 的顶层名与 c6c 原生名**交集为空**（321 × 1567 求交） | `emitc` 的函数名全带 `em_`/`emitc_`/`cl_` 前缀、tag 全带 `Em`/`Emit` 前缀，天然避让；**一个 alias 都不需要** |
| **含 emitc 桥的完整单 TU 能用宿主 cc 编过** | 我在 sub-072 留下的探针上重跑：`gcc -x c -fsyntax-only c6c/src/c6c.c6` → **rc=0、0 error、1 warning**；`gcc -O0 -c` 出的 `.o` 里 `nm` 见 **5** 个 `emitc_*`（open/unit/program/finish/errors）——真编进去了，不是被静默跳过 |
| 桥 `emitc` **不需要改 cmake** | `cmake/C6C.cmake:54` 是 `file(GLOB src/*.c6 CONFIGURE_DEPENDS)`，`:80-81` 已经把 `${C6C_ROOT}/std/analysis/*.c6` 整个 glob 进 `C6C_SRCS`（上一批为「改 std 不触发重编」补的那条） |
| `emitc.c6` 的 `C6C_STD_C` 双口径分支数 = **0** | `grep -c C6C_STD_C std/analysis/emitc.c6` → 0（对照 `pp.c6` = 6、`parse.c6` = 6）⇒ 双口径**完全没开工**，但机械可解（它那 4 个 `#endif` 全在发射出去的字符串字面量里，别被骗） |
| `c6c.lock` 不是连带负担 | CI 里 `c6c lock` / `--locked` **0 命中**；锁本身在 `be68a8b` 上就已陈旧（31 条 vs 实际闭包 61 条），**别把它混进这批**（重生成会把工程外的 `../std/analysis/*.c6` 写进锁，那是独立卫生决策） |

子批切分（每批都能单独验证、都不改默认行为）：
**B-a 纯桥** ~150–200 行（**已完成 `b6bab11`**）→ **B-b 进程内脚手架** `--emit-c-dump` ~450 行 →
**import 批**（见 §3，**已完成 `8360b33`**）→ **⚠ 切默认的工量估计此前写作「~100 行」，已被 sub-083 取证推翻**：
`--emit-c` 换宿主在 CLI 层确实只有一行（`main.c6:1122` 是 `c99_set_mode()` 全仓唯一调用点），
但**发射器进了进程 ≠ 驱动进了进程**——`c6c/src/stdemitc.c6` 现在只有 290 行，
`grep fopen|c6rt|mkdir|MAX_IMP` 除一处读文件外**零命中**，而 import 闭包、`write_file`、`c6rt` 落盘、
`mkdir_p`、输出布局、六个旗子**全留在 `examples/c6c99.c6`（1824 行）里**。
⇒ 真实批次切分、13 处 `EM_C99` 消费者的去留、两张豁免表怎么换锚、七条自证循环风险，
**全部以 `docs/design/c99-switch-surface.md` 为准**（含 U1–U8 拍板与批 0–7 的 ⛓ 同批约束）。

#### 2) ⚠ 真盲区：**我们的尺子一条都照不到 import**

`grep -rl '^import ' --include='*.c6'` 实测：`c6c/tests` **0 条**、`c6c/bench` **0 条**、`tests/unit/cases` **0 条**；
而 `std` + `examples` 下有 **494 条**。
⇒ 可比集 104 那条尺子、`c99ext` 的 25 条、unit 的 21 条**全部是单 unit 语料**，
`C6_EMIT_BACKEND=ast` 分支**永远碰不到** import 闭包这条路径。
账面那句「新后端与旧后端完全齐平」**只覆盖单 unit 语义**，不覆盖多模块工程。

#### 3) import 缺口：真实存在，但成本已定量（推翻了「无法定量」）

我复现的凭据（`std/container/bag.c6`，`:28-29` import `std.core.types` / `std.text.str`）：

| 做法 | 宿主结果 |
|---|---|
| `c6c99 --emit-c99 --single-c` 单发 `bag.c6` | **18 error**：`unknown type name 'i64'`×16、`'u32'`×2；产物里 `Str` **0 次**（基线 sha256 `610bde1f…` 可复现） |
| 命令行再追加 `std/text/str.c6` | 更糟（工人实测 **129 error**）⇒「多列几个文件」这条路是死的，原因见下面的前缀塌陷 |
| 旧后端 `c6c --emit-c` 同一份 | `-Wall -Wextra` 下 **0 error / 1608 warning**（全是 `unused-label`）；**注意：我先前记的「旧后端 0 error」只在无告警口径成立**，加 `-Werror` 它自己就 1608 |

根因（三条都我树核过）：
- `std/analysis` 六文件 `fopen` **全 0** ⇒ 这层**零文件 IO 是设计边界**（`pp.c6` 的 `#include` 只查调用方注入的虚拟文件表）；
- `parse.c6:9317-9321` 的 `ps_import_decl` **只记名字**（`unit_add_import` + `AD_IMPORT` 节点），不加载、不报错、不忽略；
- `emitc.c6:8779-8782` `case AD_MODULE: case AD_IMPORT: case AD_EMPTY: return;` ⇒ **import 在 C 产物里一个字节都不产**。

外加一条**独立真 bug**：`em_program_all` 的四个 per-unit 循环里**只有 `em_unit_body` 那趟复位 `cur_unit`**
（全文 `self->cur_unit = ` 只有 3 个赋值点：`:3780` / `:4326` / `:12096`）。
⇒ 合并模式下所有 unit 的**定义**都按「最后扫到的那个 unit」的模块前缀发，而**引用**按真 owner 前缀发
⇒ **定义与引用两套名**。单 unit 语料下这条恒等，所以现有尺子也照不到它。

**最小修法（原型已在 `be68a8b` 上跑通）**：
- **A**：`emitc.c6` `em_program_all` 三个共享定义趟各加 `self->cur_unit = u; self->ctx_unit = 0;` —— **+22 行（12 条真语句）**；
- **B**：驱动层补闭包（`examples/c6c99.c6`，将来随 CLI 搬进 main）—— **+171 行**（5 个函数 + main 里 ~30 行接线），
  用 **DFS 后序**天然把依赖排前面，环靠「先记账再递归终止」+ `AST_MAX_IMPORTS=64` 兜底；
- **A/B 缺一不行**（只 B：bag 仍 149 error；只 A 手工列 unit：149）。
  合上之后：人造 `m1/m2` 单文件 → 宿主 `-pedantic -Wall -Wextra -Werror` **0 error 0 warning**；
  `bag.c6` → `unknown type name` **18 → 0**、`Str` **0 → 114**、三级前缀正确。
- **出口判据用 `grep -c 'unknown type name' == 0`**（这才是 import 的尺子）；
  总 error 允许 > 0，但必须逐项等于「依赖模块单独发射的 error 集」——
  补上闭包会**暴露**各模块自身的发射缺陷（`str.c6` 43、`ini.c6` 45、`ass.c6` 43、`json.c6` 97、`map.c6` 泛型形参 4、
  `path.c6` 三级可见性 3、`analysis/ast.c6` 定义点漏前缀 252），**那些是另外的账，别混进 import 这条**。
- **「桥进 c6c 就白拿」不成立**：c6c 认 `import` 靠 `src.c6:163 c6_rewrite_modules()` 把
  `import a.b.c;` **文本改写成 `#include`**，AST 侧是它**自己的 `Sym`/`type`/`ir`**，运行期从不构造 `AstProgram`
  （`grep -rn 'AstProgram|emitc_program' c6c/src/*.c6` 只命中 `stdast.c6:317` 的 `--ast-dump` 脚手架）。
  但**文件层可以白拿**：`src_load`/`find_include`（`-I`、include-once、路径缓存）与
  `pm.c6:1540-1613` 那份「扫 import→建依赖→拓扑排序→报环」的实现可直接复用。
  ⚠ 反例已实测封死：把 `import` 手写成 `#include` 内联成单 unit **能编过但语义错**
  （全部符号前缀塌成最后一个 module 名；真语料 `bag` 里出现 `typedef int64_t std__text__str__i64;` 这种东西）。

#### 4) 因此排期上的两条硬约束

1. **A 与 sub-068 改的是同一个文件、正是 `em_program_all` 那几个循环** ⇒ import-A 必须排在 F-1 **之后**，
   不能并行（本会话 std/analysis 互斥纪律的具体体现）。
2. **L0 import 门禁批要先立**（`core/mem`、`core/err`、`container/heap`、`encoding/base64` + 人造 `m1/m2`）：
   否则切完默认，多模块这条路径仍然是**没有回归保护**的状态——今天 494 份真语料全靠「调用方自己按拓扑序把文件名列在命令行上」这个隐式约定。

### B1 移植进度（`std/analysis/*` → c6c 单 TU；配方＝std 侧双口径 + c6c 侧桥文件 + 移植期脚手架）

| 刀 | 模块 | 桥文件 | 脚手架 | 状态（均含两路 stage0 + 进程内取证） |
|---|---|---|---|---|
| 1 | `lex.c6` | `c6c/src/stdlex.c6` | `--lex-dump` | **已合入** |
| 2 | `ast.c6` + `cfg.c6` | `c6c/src/stdast.c6` | `--ast-dump` | **已合入** |
| 3 | `pp.c6` | `c6c/src/stdpp.c6` | `--pp-dump` | **已合入**（无 tcc 二进制输出 4,090 行） |
| 4 | `parse.c6` | `c6c/src/stdparse.c6` | `--parse-dump` | **已合入**（输出 5,988 行；27 语料两口径 diff=0；`c6c99` 产物 95 份字节相同） |
| 5 | `emitc.c6` | 待定 | — | **未做**；与 asm 发射批次同文件，必须串行 |

**第五刀的真实拦路项**——顺带更正我此前记的一条：~~「emitc 依赖 Str 方法，是个设计死结」~~，
sub-35 在搬 parse 时实测**该拦路项不存在**。真正要做的是四件体力活 + 两件 runtime 对齐：
① **243 处构造糖**（c6 语法糖在单 TU 口径下没有现成声明可用）、② **7 处切片字面量**、
③ `S(lit)` 老写法（各模块自定义宏、不随 import 传播，见 `std/AGENTS.md`）、
④ `emitc.c6` 自带的**自测段**并入时要排掉；runtime 侧剩 inline 片段的**文本对齐**
（`emitc_runtime_source` 那类 blob 与真 `lib/rt.c6` 的一致性）与 `__c6c_test_run` 约定。

四个 `--*-dump` 都是移植期脚手架：**第五刀之后随 `c6c99`、`--emit-c99`、`C6_C99` 一起摘掉**，
这正是「c6c 一个程序」那条硬目标的收尾动作。

⚠ **但这句话只能说到「发射器只剩一个」为止，不能说到「交付只剩一个可执行文件」**
（2026-12-16 sub-075 取证 + 我逐条复验）：

- **交付 `usr/bin/` 实际是 4 条**（这 4 个名字已登记为权威清单
  `cmake/C6Install.cmake:35` 的 `C6_INSTALLED_BINS`，`check-install` 与 CPack 打包前校验
  按它做**精确集合相等**断言）：
  `cmake/C6Install.cmake:229-237` 把**同一个** `c6c/build/c6c` 用 `RENAME` 装成 `c6` 与 `c6c`
  （一份二进制两个名字，**不算**多程序，但清单上是两条；`C6_INSTALLED_BIN_DUPES`
  登记了这对，check-install 会逐字节比对），
  加 `cmake/C6CInstall.cmake:53` 的 **`stdub`**、`:56` 的 `c6c99`。
  ⇒ 阶段 F 删完 `c6c99` 之后仍是 `c6` + `c6c` + `stdub`，**但要同批把 `c6c99` 从
  `C6_INSTALLED_BINS` 里删掉**，否则 `check-install` 报「缺 c6c99」、`cpack` 出不了包。
- **`stdub` 不是纯冗余**（我复核）：`strings -a c6c/build/c6c | grep -oc 'UB-[A-Z]'` = **0**，
  而 `strings -a c6c/build/stdub` = **85** ⇒ UB 引擎**根本没编进 c6c 单 TU**，
  `c6c --ub` 是**转交**（`C6_STDUB` / argv[0] 同目录，见 `c6c/tests/ub-check.sh:16-38`）。
- **想把 `stdub` 并进来，前置是一笔递归深度护栏**，否则等于新增崩溃面：
  我用真实调用形 `c6c --ub -W <文件>`（8MB 默认栈）实测 **300 层嵌套块就 `rc=139`（SIGSEGV）**，
  3000 / 20000 层同样崩（工人报的是 20,000 层，**我复现到 300 层就够**）。
  今天的形态是「子进程崩、c6c 存活并透传退出码」；**并进同一地址空间后就是整个编译器一起崩**。
- **顺带纠正我自己账面上的一处标签误记**：`std-ub` 与 `ubcheck` **不在 `-L daily`**
  （daily 只有 5 条：`c6-selftest` / `c6-errcheck` / `c6-tests2` / `c6-c99-selftest` / `c6-c99tcc-selftest`，
  我实测 `ctest -L daily -N` = 5），它们挂在 **`-L aux` / `-L regression`**
  （`ci.yml:379` 的 `-L regression -LE aux` 与 `:381` 的 `-L aux -E '^bench-async$'`）。
  ⇒ 之前我写「daily 5/5 里含 std-ub/ubcheck」是错的；UB 那条链的覆盖面比我以为的更靠后、更窄。

**本轮口径决定**：用户原话是「不要 `c6c99` 这个程序」+「把旧的 c99 后端删除」，
针对的是**发射器**，UB 检查器不在其中 ⇒ **阶段 F 只删 `c6c99`**，`stdub` 单独记账、另议。
因此**发版说明里不得写「交付只有一个可执行文件」**，要写成
「C99 文本后端已合入 `c6c` 本体，不再有独立的 `c6c99` 程序；
`usr/bin/` 含 `c6`、`c6c`（同一二进制的两个名字）与 `stdub`（UB 检查器）」。

### 事故记录（工程纪律，写给下一个接手的人）

`worktree worker-finish` 会把 worker 树里**未跟踪**的文件一并提交。第一批合并因此把
`.vtmp/` 探针目录（206 个文件，含 17 个 `.c6`）带进了分支历史，导致 `c6-errcheck`（它会扫全仓库
`.c6`）在下一位 worker 的树里报红——一度被误判成代码缺陷。处置：随 `f45ac0a` 提交把这些路径
清出跟踪，并补 `.gitignore` 规则（`/.vtmp/`、`/.gate-tmp/`）。**以后每次 worker-finish 前，
先确认它树里没有 scratch。**

同类事故又记两笔（都出在并行验收的工程边界上，不是代码缺陷）：

1. **工人在 monitor 的工作树里写文件，成品被我一次还原删掉。** 门槛 3（登记表）那批交付时，
   `c6c/tests/{c99-diff.sh,c99-out-of-scope.txt,emit-backend.inc}` 同时出现在工人树**和 monitor
   树**里，内容还不同（工人树是含 2 条已撤销生效行的旧版，monitor 树是修正版）。因为门槛 3
   从未提交（`git log -S EMIT_READ_OOS` 为空、HEAD 的 `c99-diff.sh` 里 0 处该变量），monitor 树
   那份就是唯一副本；我为「回到干净基线」执行 `git checkout --` 时把它删了，只能令工人重做。
   教训：**工人只能写自己那棵树**（派工单里已写成硬条款），monitor 侧还原前必须先确认
   「HEAD 里有没有这份成品」，两者内容不同时以提交为准、不许直接覆盖。
2. **`c99test` 用 dash 跑，`set -u` 下引用未定义变量就红。** `ctest -L c6c` 的 `c6c-check-all`
   报 `./tests/c99-diff.sh: 44: EMIT_READ_OOS: parameter not set`——不是代码退步，而是 CMake
   目标用 `./tests/c99-diff.sh`（即 `/bin/sh`=dash）执行，而手工验收习惯用 `bash`，两边行为不同。
   凡是往 `c6c/tests/*.sh` 加变量，必须同时保证**跨 shell**：变量在 `emit-backend.inc` 里无条件
   赋值，或引用处写 `${VAR:-默认}`。自查命令：`cd c6c && sh ./tests/c99-diff.sh`。
3. **ON 与 OFF 两棵构建树的 stage0 产物同名同路径**（`cmake/C6CBuild.cmake` 里 `${C6C_BIN}`
   实际落在 `c6c/build/c6c`）。所以「`C6_ENABLE_TCC=OFF` 也编得过」这条判据裸跑
   `cmake --build build-off` 会得到**假绿**（被上一个树的产物顶着、ninja 认为无需重做）。
   取证必须：`rm -f c6c/build/c6c` → `cmake --build build-off --target c6c` → 看日志出现
   `用 /usr/bin/cc 编出自举编译器`、`nm -u | grep -c libtcc` 为 0、`ldd | grep -c tcc` 为 0；
   验完**记得再 `cmake --build build` 把 ON 版盖回去**，否则后续门禁用的是无 tcc 的产物。
4. **`--emit-c` 不带 `-o` 会把 C 源写进 `a.out`，而 `a.out`/`a.out.fn` 在这个仓库里是被跟踪的文件。**
   monitor 复验 async 那笔账时按 `--emit-c <src> > out.c` 的直觉调用了一次，结果 stdout 只拿到
   44 字节提示、真正的 C 源写进了工作树的 `a.out`，`git status` 当场出现 ` M a.out` / ` D a.out.fn`。
   已 `git checkout -- a.out a.out.fn` 还原，并逐棵树确认六位工人没有被同样污染（各自只有预期改动）。
   规矩：**调 `--emit-c` 一律显式给 `-o` 且路径落在 `$TMPDIR`**，跑完 `git status --porcelain` 看一眼。
   附带一条待办：仓库里跟踪着 `a.out` 这种构建残渣本身就是坑，值得单独一笔 `chore` 清掉（本轮不做，
   避免与并行工人冲突）。
5. **发版预演抓到一个真回归，而且现有门禁全绿抓不到它**（2026-12-16，sub-047 按 ci.yml 逐链预演，
   monitor 在自己树复现）：`std/data/pe.c6` 的 **native** 产物运行期 **SIGSEGV（rc=139）**——
   `c6c -I . -test -o $T/pe.bin std/data/pe.c6` 编译 rc=0（119,885 B），跑起来在 27 个 PASS
   （末条 `PASS: PE：PE32+ 头、节表与 RVA 映射`）之后、进第 28 块「PE：PE32 与坏头」时死。
   二分（`git archive` + 单文件 gcc，不碰仓库）收敛到首个坏提交 **`09b26aa`**
   「rt: 每线程运行时状态（调度器/epfd/错误槽/errno/临时缓冲挂 %fs 块）」，**只改 `c6c/lib/rt.c6`
   （+388/−117）**，父提交 `d20c026` 复验 rc=0。2×2 交叉：`origin 编译器+origin 库=0`、
   `HEAD 编译器+origin 库=139`，且 `std/data/pe.c6`/`std/text/str.c6`/`std/core/types.c6`
   在 `origin/main..HEAD` **零改动**。
   ⚠ **我当场下的结论「锅在编译器/运行时侧」是错的**，sub-052 用 gdb 现场推翻：
   真因是 `std/data/pe.c6` 里**长期潜伏的越界写**——`mk_pe`（`:291-293`）填 `.text` 节时写
   `buf[0x400..0x5FF]` 并 `return 0x600`，而三个调用方（`:297/:345/:368`）给的都是
   `static char [1024]` ⇒ **每次调用无条件越界 512 字节**。崩不崩只取决于「最后一个 static
   尾部到页边界还剩多少」：`d20c026` 时余量 1016 B 被零填页吸收，`09b26aa` 把 bss 顶高到只剩
   376 B ⇒ 跨进未映射页。这也解释了那条**不对称指纹**（单跑第 28 块 rc=0、全量跑崩：
   单跑时前 26 块 static 不进镜像，bss 小、余量 3432 B）。旁证：`FS=0` 证明崩的是普通 bss store
   与 `%fs` 块无关；给 rt.c6 再加 16 KB 静态数组**仍 rc=139**（越界跟着 bss 尾走）——
   **靠改 rt.c6 让它变绿纯属再掷一次骰子**。修法见 `ee240a4` 之后的 pe 批次（缓冲 1024→0x600，
   不动任何断言/期望值/skip）。
   **教训加一条**：`09b26aa..HEAD` 零改动 ≠ 无罪；越界写只有撞上布局变化才现形，
   「哪个提交引入的」和「哪个文件有 bug」可以不是同一个。
   **为什么 `daily 5/5`、`regression 114/114`、`-L c6c 99/99`、两把尺子全绿却漏它**：
   `c6c/tests/std-tests.sh:1-2` 逐模块是 `-fsyntax-only`（**只编不跑**，从不执行 test 块），
   全 CI 只有 wasm32 作业的 `c6c/tests/wasm/std-parity.sh` 真跑 `c6c -test`。
   上次绿 run（`47984695648`，2026-12-08）该步骤是 `PASS 220, FAIL 0, SKIP 4`。
   **教训（已写进发版 skill）**：本地门禁必须补跑 std-parity smoke，
   「只编不跑」的 std 覆盖等于没有覆盖。禁止用往 `std-parity-skip.txt` 塞 pe 的方式换绿。
   **顺带一次 401 模块横扫的既有账**（sub-052，native `-test` 真跑 + `timeout 60`，
   rc=0: 372 / SIGSEGV 139: 15 / 其他非零: 14；全部拿 `d20c026` 的 rt.c6 重跑交叉）：
   只有 `std/data/pe.c6` 随 rt 版本翻转（139↔0），**其余全部既有、与 `%fs` 块无关**——
   `std/net/*` 10 个模块 rc=139（h3c/h3conn/h3d/httpsa/https/quicconn/quicd/quictls/tlsclient/tlsrec，
   wild-pointer load 或先 `FAIL: CTR 的 SP 800-38A…` 再 wild-read）、
   `container/chan` 143 / `data/stl` 与 `os/resource` 137（挂死被 kill）、
   `container/map|pqueue|set` 与 `encoding/aead` 139（= `std-parity-skip.txt` 已登记的 4 项）、
   `container/span` 5 / `os/sync` 3 / `os/env` 2 / `core/geo, half` 等 rc=1（断言失败，部分依赖环境/libm）。
   **两个后果**：① native `-test` 真跑**今天任何 CI 都不覆盖**，真要加进门禁会先撞出这十几个红
   ⇒ 登记为阶段 F 之后的独立批次（先修 net/* 那批再加门禁，别用 skip 把它们合法化）；
   ② 本轮 pe 修完后的横扫对照表要存档，作为「没有把既有问题弄得更糟」的凭据。

6. **`worker-finish` 会把工人工作树里**未提交**的改动再提交一遍，叠在 monitor 已经合入的同内容提交之上**
   （2026-12-16，批次 15）。我把 sub-056 的补丁 `git apply` 到自己树并复验、提交为 `08c8bd9` 之后，
   按惯例调 `worker-finish` 收尾 —— 它先 commit 了工人树里那份一字未变的脏改动（`41d526c`），
   再 merge 出一个空内容的合并提交（`bf89d9a`），历史里同一改动出现三遍。
   凭 `git diff 08c8bd9 HEAD` = **0 行**（内容逐字节相同，不是丢了东西）才 `reset --hard` 擦回。
   ⇒ **纪律**：monitor 自己 apply + commit 过的工人补丁，收尾一律用 **`worker-discard`**；
   `worker-finish` 只用于「改动还没进我树、需要它代劳提交合并」的情形。用完先 `git log --oneline -3`
   与 `git diff <我那一笔> HEAD` 确认没有叠层。

7. **我引用的「旧后端能过 async」凭据是张冠李戴的**（2026-12-16，sub-059 盘覆盖面时撞上，我复核确认）：
   `examples/stdasync.c6` **一个 `async`/`await` 关键字都没有**（grep 只命中注释与 `std.core.task` import），
   而我把它当作「`async` 语言构造旧后端能发射」的证据写进了 CHANGELOG 与 `c99-legacy-removal.md`。
   真凭据换成 `tests/async.c6`（`async int add(int a, int b)`）：旧后端 `-I . --emit-c` **rc=0、
   1,458,836 B、产物 `__c6_co_` 命中 421 处**；新后端 rc=1 **显式失败**
   （`AE_AWAIT` ×9 + `async function` ×11）。
   ⇒ 教训：**拿某份语料当某个构造的凭据之前，先 grep 那个关键字**；同族文件名（`stdasync*`）极易认错。
   已在 `c7b742c` 改掉两处文档并把教训写进去。

8. **第三条尺子此前不在我台账里**：`tests/unit/run.sh` 收 `.c6` 语料、认 `C6_EMIT_BACKEND`，
   实测 **legacy 通过 21 / 失败 0** vs **ast 通过 16 / 失败 5**（起点是批次 15 合入后的树）。
   `c99-diff.sh` 只看纯 C 语料，而 `c6c/tests/c99/` 这个目录**根本不存在**
   （`c99test` 的 `CORPUS` 在 `cmake/C6CCheck.cmake:291` 写死 `${C6C_DIR}/tests/c`）——
   我好几张工单里写「c6 专有构造进 `c6c/tests/c99/*.c6` 走 `c99test`」是**错的落点**。
   ⚠ 这条尺子**只比退出码、不比 stdout**，所以往里放语料**必须自断言**（值错就 `return` 非 0），
   否则又是一条「两边都空 = 一致」的哑条：仓库现成的 `tests/async.c6`、`tests/fn_lit.c6`、
   `tests/foreach_iter.c6` **`grep -c printf` 全是 0**，就是这个形状。

### 剩余门槛（按危险度）

> 本段 2026-12-16 重写：早先版本还写着「危险类 2 条 + 10 条显式发射失败 + invlpg/ltr 旧后端也做不到」，
> 那是批次 9/11/12 之前的账，已按下面的实测数替掉。

0. ~~**发版阻断**：`std/data/pe.c6` native 产物运行期 SIGSEGV~~ **已修并提交**（`ec94c47`，
   根因是夹具越界不是编译器/运行时，见 §事故记录 5）。**发版链上现在只剩一条红：
   还没有主题恰为 `c6 0.8.0` 的版本提交**（`package` 作业的身份断言）。
1. ~~危险类 2 条（`complex`、`is_constexpr`）~~ **已清**（批次「显式发射三项清理」+ 26 条防回归断言）：
   三向实测 `complex` native/新/旧 = `0/0/0`、`is_constexpr` = `42/42/42`，
   两条正控值已写进 `c99cli` 断言，改坏立刻变红（反向凭据齐全）。
   **注意派工单里的期望方向我写反过一次**，sub-041 实测纠回并记在 `c99-emitc-parity.md` 批次 13 末尾。
2. ~~**尺子上剩 N 条显式发射失败**~~ **已结清（`3e6d6a2`，批次 C-C）**：
   可比集 **104**，两把尺子**都是** `一致 104 / 不一致 0 / 跳过 1` ——
   **新后端与旧后端在同一把尺子上完全齐平**（这是门槛 2 的完成判据）。
   最后一条 `cleanup_attr` 的凭据不是尺子分而是行为 oracle：
   stdout md5 `a7b090a7bb23048e753d819fcd7514ab`（gcc 原生 / native / 新产物三方逐字节相同），
   加上我自补的 cleanup+提前 `return`、cleanup+`goto` 跳出两条（语料未覆盖）也三方逐字节；
   **109 份不含 cleanup 的既有语料产物改前/改后逐字节全等**（for-init 只在真有 cleanup 时合成块）。
   遗留（另开 F-0c）：**控制流已终结时块尾又重发一遍 cleanup**
   （`continue;` 之后还有 `done_int(&inner);`，不可达死代码），
   它正是 `cleanup_attr` 产物在严格口径报 `this statement may fall through` 的原因
   ⇒ 普查严格那一口径还差这一份（84，见 §门禁状态）。
   已由旧账清掉的：`generic_array_decay`/`ternary_npc`（C-B `2ff5ccf`）、`packed_size`（C-A）、
   `invlpg`/`ltr_clflush`（批次 11 `ce582c6`）、`typeof_func`/`typeof_qualifier`/
   `glob_addr_paren`/`trigraph`（前几批）。
   ~~`generic_array_decay` + `ternary_npc`~~ 由 **批次 C-B 结掉**（本文件撰写后的 `2ff5ccf`：
   发射层三段式 `em_lvalue_conv`/`em_generic_ctrl`/`em_generic_pick` 把 `_Generic` 与
   `__builtin_choose_expr` 在发射期解掉、产物外壳零残留；我复验 ast **102/1/1**、
   旧后端红线 **103/0/1** 一字节未动、普查 `106→108/110`、严格 `81→83`、
   selfhost 逐字节 **4,234,184**，十条正控值全对）。
   C-B 第一轮（sub-049）我曾**退回不合并**——它把「显式发射失败」换成了「静默选错支」，
   复验记录与退回理由见 `c99-emitc-parity.md` 批次 13 末尾。
   已由旧账清掉的：`packed_size`（批次 C-A）、`invlpg`/`ltr_clflush`（批次 11 asm）、
   `typeof_func`/`typeof_qualifier`/`glob_addr_paren`/`trigraph`（前几批）。
   **`invlpg`/`ltr_clflush` 的旧定性已撤销**——它们不是「旧后端也做不到」，而是旧后端
   **把用户 `__asm__` 整段丢弃且不报错**（`c6c/src/c99.c6:695` 的 `case IR_COMMENT`），
   详见 `c99-legacy-removal.md` 门槛 4 与 `c99-parity-baseline.md` 的「尺子可信度限定」。
3. ~~横切两项~~ **已完成**（批次 9）：module 前缀 + 跨 TU `extern` 原型/类型表 +
   `AD_TEST` 发 `c6test_N` 与 runner `main`。覆盖面账：带 `-test` 8 份能链能跑且
   PASS/FAIL 判定与 native 一致（此前 0），`c99cli` 70→**101/0**（含 sub-041 的 26 条）。
   **现在真正的覆盖面缺口换了两处**：
   ① **无出口静默错**（`emitc.c6` 的 91 处出口之外，`emitc_errors` 不计数、尺子看不见）——
   **2026-12-16 sub-053 逐条复证后账本重记**（原记 8 条，实测 **1 条真静默值错 + 6 条静默坏产物 +
   1 条与旧后端持平（原账面写错）+ 2 条方向写反**，详见 `c99-backend.md` 的表）：
   `case 1 ... 5:` 区间仍是**唯一一条「旧对、新错值」**（我复证 `s1a`：native/旧产物
   `range 100 100 100 0 0 100` vs 新产物 `range 100 0 0 0 0 0`，`rc=0`），但**根因在
   `emitc.c6:8703` 不读 `AS_CASE.expr2`，不在 parse**（`parse.c6:7863-7875` 早就存了上界；
   我被 `ast.c6:2816` 的 dumper 只打 `expr` 骗了一次）⇒ **批次 15 从「前端重写」缩成
   emitc 一处 + dumper 一行**，排在 C-C 之前。
   另有两处被推翻：变参 fnptr→闭包其实是**显式 em_todo 且与旧后端持平**（不是静默 thunk）；
   `typeof(类型)` 的强弱方向**反了**（新后端 `typeof(P)` 能过、旧后端与 native 报错）。
   新增一条**真退步**（旧后端能过 ⇒ 按口径不许进 out-of-scope）：**计算 goto**
   `void *p = &&lab; goto *p;`——native/旧产物都跑出 `cgoto 111 222`，新后端 parse 层无此节点直接拒。
   ② 普查严格口径只有 **81/110**（25 份产物过不了 `gcc -std=c99 -O2 -pedantic -Wall -Wextra -Werror`），
   根因分类**已盘完（sub-051，2026-12-16，monitor 用真 ast 口径复证）**：
   A 摞 4 份 = 已知发射失败（`cleanup_attr` 走批次 14、`generic_array_decay`+`ternary_npc` 走批次 13、
   `tls_atomic` 走批次 16）；B 摞 25 份里 **21 份是语料自己的账**
   （B1 语料 GNU 拼写 6：`elvis_op`/`global_addr`/`glob_compound_lit`/`kernel_init`/`shift_overflow`/`u128_compound`；
   B2 语料初始化写法 4；B3 语料语义本身 11：sign-compare/array-bounds/override-init/sizeof-array-argument 等），
   **只有 4 份带新后端独有告警**：`realworld`（丢 `/* fallthrough */` 注释）、
   `typeof_qualifier`（typeof 看穿后变量未被引用 → unused-variable）、
   `u128_union_halves`（匿名聚合成员不穿透 → `%llx` 没补强转）、
   `c99-semantics`（pp 展开用户宏让 tautological-compare 变可见；判为记账，不修）。
   **登记表结论：0 条够格进 `c99-out-of-scope.txt`**——不是判据卡住了它们，而是
   「旧后端同口径也过不了」这条判据在严格口径下**彻底失效**：旧后端产物是寄存器转写
   （bits.c 实测 1,209,087 B、**728 条告警**、首条恒为 `label 'L9' defined but not used`），
   **110 份严格绿 0 份**，任何缺口都自动被豁免 ⇒ 判据只能用在**行为尺子**口径上，
   严格口径的账要记到「语料账」列。净账另有一条：**0 份「语料绿而新后端弄红」**，
   反向 9 份「语料红 → 新后端绿」（`trigraph` 语料 21 条、新产物 964 B 零告警）。
   可收的三条留成新批次（见下条）；`c99-out-of-scope.txt` 注释里 ast 红 11 条名单已过期
   2 条（`packed_size`、`typeof_func` 现 rc=0 且严格绿），等 C-B/C-C 合完刷一次。
   **由此新排一批「严格口径告警」**（sub-051 给的行号级落点，都不改行为、只改产物文本，
   所以每条都要重跑 selfhost/fixpoint 逐字节基线）：
   `em_init_list`(emitc.c6:5378) 给 C 聚合补内层括号（对照 `:5640 em_init_braces_typed` 只给
   `AT_TUPLE` 补；60–120 行；`override-init` 类涉及真语义重叠，补了会改值，**先别碰**）、
   `em_var_decl`(:6962) 给只被 typeof/sizeof 引用的静态量补 `(void)x;`（15–40 行，
   可参照现成的 `:7219 em_param_suppress`）、
   `em_expr_type`(:1949) 的 AE_MEMBER 分支穿透匿名 struct/union（15–30 行，**红线最低**：
   具名成员已在补转，实证 `p_named.99.c:25` 有 `(unsigned long long)s->a` 而 `p_anon.99.c:29` 没有）。
   `realworld` 那条要先定纪律：**注释进不进产物字节**（进就得永久重基线 selfhost）。
4. **`__thread` 已从前置研究转为可排批次**：批次 **16（E-1）**，`parse.c6` + `emitc.c6` 共
   **16–26 行、运行时 0 行**（三个候选缺因基址注册/初始化落地/链接可见性全部实测排除）。
   旧后端在同一把尺子上**能过**（`tls_atomic` rc=33，摘出豁免后 legacy `104/0/1`）⇒
   **不够格进 out-of-scope，门槛 4 上最后一类挡箭牌撤销**。规格、三条实测红线
   （只发 `__thread`、必须发在存储类之后、`em_extern_var` 也得带上）见 `c99-emitc-parity.md` 批次 16。
   大块语法面仍是 GC（批次 5，须先冻结 `C6GcDesc` 布局，已在 `c99-runtime-contract.md` 冻结）
   与 async（批次 6，任务帧 + 剥 `rt` 的纯函数入口），以及 **N1 位置出口 = 硬门槛 2**
   （**口径已按 sub-076 取证更正**：`em_todo` 定义在 `emitc.c6:763` 而非 `:712`；调用点 **106** 处而非 91；
   分类是 **A=0 / B=101 / C=5**——**没有任何一处拿到原文件行号**，
   `->line` 存的是 **pp 展开缓冲坐标**（我实测：带 `#include` + 宏的真语料，源文件第 5 行的
   `spawn` 报成 `AS_SPAWN @ 7`，漂移 +2）；**列号其实一直在手**（10 类节点 `line`/`col` 成对拷贝），
   只是 `em_todo` 不打；4 处传产物游标 `self->line` + 1 处字面 `0`（`:7091`）属 C 档。
   接线现状：`pp_locate`（`pp.c6:3522`）在 `emitc.c6` 命中 **0**、在 `examples/c6c99.c6` 命中 2
   （F-0b 的错误路径已接，发射路径完全没接）。
   **两条省事的结论**：① 改文案**不破尺子**——`c99-cli.sh`/`c99-ext.sh` 里 `TODO emitc` **0 命中**，
   真断言在 `emitc.c6:13626`/`:14024` 的 `strstr` **前缀**，保留 `TODO emitc: <kind>` 前缀即可；
   ② **不需要给 AST 补位置字段**。成本 = 补 col 约 120 行机械 diff + 接 `pp_locate` 约 40–60 行新增。）
5. **类型保真度第二批**：第一批已合入，余量除 `parse.c6` qflags（`addr_of_global` 指针目标 const、
   `realworld` 二维数组形参、`/* fallthrough */` 注释）之外，**批次 C-A 有意没覆盖的属性形态
   要一并接走**：成员级 packed 挂具名字段类型、变量级 packed 无写入点、`_Alignas` 关键字不进捕获链、
   `__declspec`/`#pragma pack` 无捕获点、非常量 `aligned(N)` 回落 16 是猜测值、
   20 处丢弃型 `ps_skip_attrs` 吞属性——逐条见 `c99-emitc-parity.md` 批次 12 落地记录。
6. **构建图与测量环境的三处地基问题**（都会让人「全绿但没测到东西」）：
   `C6C_SRCS` 不含 `std/analysis/*.c6` —— **已修（2026-12-16，`ee240a4`，sub-050 补丁我复验后合并）**：
   桥块是宿主 cc 的文本 include（我复核闭包 `cc -x c -M c6c/src/c6c.c6` = **61 个 .c6** =
   56 个 `c6c/src` + `std/analysis` 的 lex/ast/cfg/pp/parse 5 个），CMake 原先只声明前者；
   补丁只往 `DEPENDS` 追加（外加 `objcopy`/`ar` 的 `c6c/lib/rt.c6`、`stdub` 的
   `std/core/err.c6`），命令行一字未改 ⇒ 我实测 `touch std/analysis/emitc.c6` 后 stage 真重跑
   而 `sha256(c6c/build/c6c)` 不变，再构建一次即收敛。顺带订正我早先的说法：
   `cmake/C6C.cmake:54` 那条 src glob **本来就有 `CONFIGURE_DEPENDS`**，洞只在 std 侧整目录没进名单。
   余下两处未修：CI 用 Makefiles 时自定义命令只比时间戳（`/bin/true` 能冒充 c6c）；
   `std-tests.sh` 只 `-fsyntax-only` 不跑 test 块。

### 删除前的耦合归零（进行中）

`c99.c6` 不能一删了之，它还有一批**被别的后端读**的东西：

| 耦合点 | 位置 | 处置 |
|---|---|---|
| 数据段内部重定位表 `C99_RLOFF[]`/`C99_RLTGT[]`/`C99_NRL` | 原在 `c99.c6:38-68`，被 `obj.c6:1173`（native `.o` 的 `R_X86_64_64`）、`obj.c6:1537-1563`、`llvm.c6:1117,1137-1142` 消费 | **已完成**：搬到 `c6c/src/datareloc.c6`，改名 `DR_OFF[]`/`DR_TGT[]`/`dr_reloc_add()`/`dr_reloc_drop_range()`；旧符号在 `c99.c6` 内彻底消失，不留 `#define` 别名 |
| `c99_wasm_mode()`（读 `C6C_LLVM_WASM`），被 `parse_data.c6:3117,3161,3194` 调用 | 原在 `c99.c6:153-157` | **已完成**：搬到 `c6c/src/env.c6` 的 `env_llvm_wasm()`，环境变量名与判定语义不变 |
| `C99_MODE` 13 处被外部引用（最硬 `wasm.c6:2480`）、`llvm.c6:964,1259` 裸 `getenv` | `c6c/src/**` | **已完成**：归口到新文件 `c6c/src/emitmode.c6`（71 行，全仓库唯一发射模式查询口），外部模块不再认识 `C99_MODE` 这个符号；两处裸 `getenv` 收进 `c6c/src/env.c6`。`grep -rn 'C99_MODE' c6c/src/ \| grep -v '^c6c/src/c99.c6:'` 只剩 emitmode.c6 里两条历史注释 |
| `c99.c6` 体内符号仍被外部引用的残余点（删它时要一并处理） | `main.c6:1096`、`parse_core.c6:39-43`、`llvm.c6:1319,1323`、`parse_data.c6:352-404`、`parse_data.c6:2859-2874`、`parse_data.c6:3100-3242`、`emitmode.c6:48-61` 的那一位 | **登记**：状态查询已经走口，剩下的是这些点里的**函数调用**；删除批次一次性处理，清单见 `c99-legacy-removal.md` §6.4 |

搬家是否无害的判据（均已实测）：旧 `--emit-c` 产物逐字节 0 差异、`c99test` 一致 103 / 不一致 0 / 跳过 1、
`selfhost` 的 `c6c2 == c6c3` 逐字节相同（3,494,160 字节）、`c6c-objcopy`/`c6c-ar` rc=0、`daily` 5/5。

目标仍是 §3 的门槛：可比集行为一致回到 **0 不一致**。但**分母本身正在被扩**，别把 103 当常数：
批次 11 之后可回收 5 条 asm 豁免（→108，卡在尺子不分后端，见 `c99-emitc-parity.md` 批次 11 落地记录）、
批次 16 之后可回收 `tls_atomic`（→109，legacy 已实测 `104/0/1`）。
所以「103/103」这句要读成：**在回收后的最终可比集上，新后端与旧后端行为一致且旧后端红线不动**。
