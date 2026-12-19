# 删除 c6c 旧 C99 后端（`c6c/src/c99.c6`）：影响面与迁移方案清单

> **状态**：调研（2026-12-15 快照，未改任何既有文件） · **索引**：[文档索引](../README.md)
> **相关**：[c6-ast-c99-design.md](c6-ast-c99-design.md)（D4/D5、阶段 F）、
> [c99-backend.md](../reference/c99-backend.md)、[c99-emitc-parity.md](c99-emitc-parity.md)（并行会话在写，本文不覆盖其结论）
>
> 一句话：`--emit-c` 的旧后端（976 行）与 native/LLVM 后端**共用一张数据重定位表**，
> 所以「删一个文件」实际上是一次跨 5 个文件、含共享基础设施拆分的改动；好消息是
> 自举链（`selfhost`）与 tcc 形态那条 C99 路都**不依赖**它，仓库里也**没有**任何
> 提交进版本库的 `--emit-c` 期望产物，删除的阻力全在五条消费脚本与文档口径上。
>
> **2026-12-19 现状提示**：本页是 2026-12-15 删除面调研/迁移历史快照；旧后端与 `c6c99` 已按 §6 计划删除（完成账见 [c99-switch-surface.md](c99-switch-surface.md) §8c/§11）。现行 C99 门禁：`c99cli` 136、`c99ext` 62、`c99import` 38、新增 `c99c6` 432（tests/ 全语料 111 份 + 3 EXPECT-C99 片段 + 315 条普通 EXPECT 片段 + 3 份 freestanding 宿主运行示例），见 [c99-backend.md](../reference/c99-backend.md)。

## 0. 七节结论速览

| # | 项 | 一句话结论 |
|---|---|---|
| 1 | 构建图 | 需要动的只有 `c99test`（跑 `c99-diff.sh`，旧后端唯一门禁）；`c99cli`/`c99ext`/`c99perf`/`c6c99` 已经是新后端的，`c99suite`/`ctutest`/`selfhost`/daily 那 5 条**一条都不碰旧后端** |
| 2 | 消费脚本 | 5 个脚本共 11 处 `--emit-c`，其中只有 `c99-diff.sh:41` 与 `tests/unit/run.sh:86` 是**真消费产物**；其余 9 处是旗子名出现在互斥/路径断言的文本里，改名即可 |
| 3 | golden | **没有**提交进版本库的 `--emit-c` 期望产物或校验和；164 个 `.expected` 全是 wasm（14）与上游 c-testsuite（150）的，跟 `--emit-c` 无关 |
| 4 | 安装打包 | 只有 `cmake/C6CInstall.cmake:55-57` 装 `c6c99` 这一处是**装独立程序**；`c6c --emit-c` 从没进过任何 pc/CMake 包配置或 CI 清单 |
| 5 | tcc 那条路 | `tcc/c99-gen.c` 与 c6c 旧后端**零交集**：daily 的 `c6-c99-selftest`/`c6-c99tcc-selftest` 与回归的 `c99test`/`c99selfhost`/`c99selfhost-tcc` 用的都是 `tcc/c6 -c99`，删旧码不影响它们；但 `docs/reference/c99-backend.md:55-57` 那段 `__c99_r[8]` 描述确实容易被读成 c6c 的产物，要钉死 |
| 6 | 移植路线 | **(i) 不可行**（`std/analysis` 的 `module`/`import` 与 `Str`/切片过不了 `gcc -x c`，且有 9 处硬撞名）；**(ii) 才可能落到 c6c 单 TU**。但有个更便宜的第 (iii) 步：**先把 `--emit-c` 改名语义切到 `--emit-ctu` 那条已在 c6c 内的真 C 路，再逐特性把 AST 发射器移植进来** |
| 7 | 回滚 | 按「拆共享表 → 并存切默认 → 删旧码 → 清文档」4 段切，每段单独可 revert；切默认那一段必须**同提交**改 5 个脚本，否则门禁自相矛盾 |

**总判定（go / no-go）**：**现在还不该删**，但拦路的东西已经换了一批。写下本节时（2026-12-15 上午）的判断依据是「旧后端在自己的门禁上 103/103、新后端在同一把尺子上 61/103，其中 12 条静默错值或产物编不过」。**那 12 条静默错现已清零**（见 §6.5 门槛 0 的完成标注），三条落地路线也实测完了：**A 路线（旧后端复用新前端）不可行**——闭包 12 文件 / 28,563 行，且宿主 `gcc -x c` 咽不下 `module`/`import`；**C 路线（把新后端编成库链进 c6c）链接干净但进程内调用死锁**（rc=124 停在 `sigsuspend`，或 SIGSEGV rc=139，两套 `lib/rt.c6` 调度器抢 `%fs`）；**只剩 B 路线**（≈25,000 行量级的移植/重写，且必须去掉对 rt 的依赖）。所以现在挡删除的是：30 条发射缺口（其中约 22 条是纯 C 语法，属「c6c 早就会、新前端还看不懂」）、批次 5/6 的运行时面（`new`/GC 与 async 任务帧，契约见 `docs/design/c99-runtime-contract.md`）、以及横切的 module 前缀 + 跨 TU 原型表 + `AD_TEST` runner。工程侧的删除动作本身仍然很小（976 行 + 33 处调用点、无 golden 羁绊），且 §8 坑 1 那张共享重定位表**已经搬完**（`c6c/src/datareloc.c6`，三后端共用，旧产物逐字节未变）。

## 1. 构建图

### 1.1 先分清三条都叫「C99」的路

| 路 | 代码 | 入口 | 谁的门禁 |
|---|---|---|---|
| **c6c 旧 C99 后端** | `c6c/src/c99.c6`（976 行，消费 `c6c/src/ir.c6` 的 IR） | `c6c --emit-c` | `c99test`（`cmake/C6CCheck.cmake:251-254`） |
| **c6c 新可读 C99 后端** | `std/analysis/{ast,lex,pp,parse,emitc}.c6` | 独立程序 `c6c99`；`c6c --emit-c99` 只是 fork/exec 转交（`c6c/src/main.c6:1914-1973`、派发点 `:1996`） | `c99cli`/`c99ext`（`C6CCheck.cmake:308-318`）+ `c99perf`（`:323-325`） |
| **tcc 形态 C99 后端** | `tcc/c99-gen.c` + `tcc/c99-link.c`（编进 `tcc/c6`） | `tcc/c6 -c99` / `-o *.c` | daily 的 `c6-c99-selftest`/`c6-c99tcc-selftest`（`cmake/C6Testing.cmake:148-163`）、回归的 `c99test`/`c99tcc-test`/`c99selfhost`/`c99selfhost-tcc`（`tests/regression.sh:1034,1038,1079,1097`） |

本文只谈第一条的删除。第二、三条不动语义，只动「`--emit-c` 这个名字归谁」。

### 1.2 C99 相关 target / 依赖 / 标签逐条

| target | 定义处 | 依赖 | 进哪条聚合 | 删旧后端后 |
|---|---|---|---|---|
| `c99test` | `cmake/C6CCheck.cmake:251-254`（`CORPUS=${C6C_DIR}/tests/c`，跑 `./tests/c99-diff.sh`） | `c6c` | 只进 `check-all-c6c`（`cmake/C6CGate.cmake:24`），**不在** `fast`（`:16-18`） | **保留名字、换后端**：把脚本里的 `--emit-c` 改成新发射器；`C6CGate.cmake:13` 那句「c99test（51 条 gcc 差分，165 s）」要同步改数字 |
| `c99cli` | `C6CCheck.cmake:308-310`（跑 `tests/c99-cli.sh`） | `c6c99` | `fast`（`C6CGate.cmake:17`）+ `check-all-c6c`（`:23`） | 保留；若 `c6c99` 独立程序被取消，`ENV C6C99=${C6C_C99}` 这条注入要改成指 `c6c`（脚本第 19 行读 `C6C99`） |
| `c99ext` | `C6CCheck.cmake:315-318`（`tests/c99-ext.sh`，三向差分） | `c6c99` | `fast:17` + `check-all-c6c:23` | 同上（`c6c/tests/c99-ext.sh:17` 读 `C6C99`） |
| `c99perf` | `C6CCheck.cmake:323-325`（`tests/c99-perf.sh` → `c6c/bench/c99perf.py`） | `c6c99` | 只进 `check-all-perf`（`C6CGate.cmake:29`）与 CTest `perf`（`:98-101`） | 同上（`c6c/tests/c99-perf.sh:16` 读 `C6C99`，缺失退 2） |
| `c6c99` | `C6CCheck.cmake:127-154`（`add_custom_target(... ALL)`，源列表 `:131-143`） | `c6c` | 随默认构建（`ALL`） | **这是要消失的 target**；消失后它的源列表必须换个去处（见 §6.4） |
| `stdub` | `C6CCheck.cmake:91-125`（`ALL`，源列表 `:98-114`） | `c6c` | 随默认构建 | 不动；但它和 `c6c99` 共用 `std/analysis/*`，两边源列表是**手写重复**的（`:101-107` vs `:133-143`），改动时容易只改一处 |
| `c99suite` | `C6CCheck.cmake:271-273`（`tests/c99-suite.sh`，150 条 c-testsuite） | `c6c` | `fast:18` + `check-all-c6c:25` | **不动**：它用 c6c 当 C 编译器**直接 native 编**，脚本里没有 `--emit-c`（判定链见 `c6c/tests/c99-suite.sh:1-30`） |
| `ctutest` | `C6CCheck.cmake:256-262`（`tests/ctu/run.sh`） | `c6c` | `fast:18` + `check-all-c6c:24` | 不动，但**建议承接 `--emit-c` 的语义**（§6.3） |
| `llvmtest` | `C6CCheck.cmake:264-269`（`${C6C_LLVM_TARGETS}` 进两条聚合） | `c6c` | `fast:18`/`check-all:25` | 不动；`c6c/tests/c/llvm-only.txt` 是空的，与 `native-only.txt` 是两套清单 |
| `selfhost` / `selfhost-O{1,2,3}` / `selfhost-opt` / `selftest` | `C6CCheck.cmake:212-237` | `c6c` | `check-all-c6c:24` | **与旧后端无关**：`c6c/tests/selfhost.sh:14-15` 用的是 `$C6C -o c6c2 src/c6c.c6`（native 链接模式出 ELF），第二遍带 `C6C_RT` 与 `-I include`；整脚本 20 行里没有 `--emit-c` |
| `unitcheck` | `C6CCheck.cmake:34-36` → `tests/unit/run.sh` | `c6c-tcc-corpus` | `fast:16` + `check-all:22` | **要改**：`tests/unit/run.sh:83-94` 的 `c99` 分支调 `--emit-c` |
| `emitheader` | `C6CCheck.cmake:58-60` → `tests/emit-header.sh` | `c6c` | **两条聚合都不含它**（`fast` 与 `check-all-c6c` 的 DEPENDS 列表里都没有 `emitheader`，`C6CGate.cmake:15-26`），只能手工或 CTest 触发 | **要改**：`emit-header.sh:294` 的循环里有 `--emit-c` |
| `outflag` / `testflag` | `C6CCheck.cmake:44-48` | `c6c` | `fast:16` + `check-all:22` | **要改**：`out-flag.sh:71,79`、`test-flag.sh:215` |
| `c99`（c6 产品侧） | `cmake/C6Build.cmake:34-37`：只 echo「后端已内置在 tcc/c6」 | 无 | 独立（`cmake/C6Testing.cmake:287` 的保留名列表） | 不动，但文案里「见 docs/reference/cli.md」那句在 `--emit-c` 消失后要跟着改 |
| daily 的 `c6-c99-selftest` / `c6-c99tcc-selftest` | `C6Testing.cmake:148-163`（`ENVIRONMENT ... BACKEND=c99`，`TCC/C99TCC=${C6_TCC_DIR}/c6`） | tcc | CTest `daily`（`:156`） | **不动**（走 tcc 形态，见 §5） |
| 回归 `c99test`/`c99tcc-test`/`c99selfhost`/`c99selfhost-tcc` | `tests/regression.sh:1034,1038,1079,1097` | tcc | CTest `regression` + `backend`/`selfhost` 标签（`C6Testing.cmake:193,203-205`） | **不动** |

### 1.3 一个已经存在的名字地雷（删之前先记住）

`c99test` 这个名字**同时**是：

- c6c 侧的 CMake target（跑 `c6c/tests/c99-diff.sh`，`cmake/C6CCheck.cmake:251`），且
- tcc 侧回归用例名（跑 `BACKEND=c99 tests/run-tests.sh`，`tests/regression.sh:1034`，CTest 用例名同名、标签 `regression;backend`）。

两条靠 `cmake/C6Testing.cmake:285-294` 那段「`selfhost selftest stdtest c99test` 这四个名字归 c6c 的验收」硬划开。后果：`cmake --build build --target c99test` 打的是 c6c 旧后端，`ctest -R '^c99test$'` 打的是 tcc 形态。**删旧后端时别顺手把 target 改名**，否则 `C6Testing.cmake:294` 的保留名单与实际 target 失配，兼容入口会退回「转发给 tcc 用例」那条分支（`C6Testing.cmake:305-311`）。建议保留 `c99test` 名字、只换脚本内容；要区分就在脚本头注释里写明「本 target 量的是 c6c 的 C99 文本后端」。

### 1.4 门禁规模复核（与并行会话给的数字对齐）

我这棵树按默认 `C6_ENABLE_TCC=OFF` 配置（`cmake -S . -B build -DC6_ENABLE_TCC=OFF`），标签规模是：
`-L c6c` **100 条**（`c6c-build`/`lint`/`check-all`/`tests2`/`tests1`/`wasmcheck`/`c99import`/`pm` 8 条 + `c6c-regression/*` 92 条）、`-L perf` 2 条（`c6c-bench`、`c6c-c99perf`）、`-L regression` 93 条、`-L aux` 1 条、`-L daily` **0 条**。
并行会话给的「daily 5 条 / regression 114 条 / aux 4 条」是 **`C6_ENABLE_TCC=ON`** 才有的数（daily 五条见 `C6Testing.cmake:142-163`，只在 `if(BUILD_TESTING AND C6_ENABLE_TCC)` 分支里注册，`C6Testing.cmake:136`）。两套数都对，别互相否掉；写文档时统一注明「tcc 开/关」。

## 2. 五条消费脚本：现在断言什么、怎么改

### 2.1 `c6c/tests/c99-diff.sh`（唯一真消费产物的一条）

- **语料**：`CORPUS=${CORPUS:-tests/c}`（`:11`），由 target 注入 `c6c/tests/c`，共 **110** 个 `.c`。
- **排除口径**：`native-only.txt` 精确名匹配跳过（`:29-31`，**当前 5 条**：都是内核内联汇编
  `btc_bitops` `cmpxchg16b` `mmio_readasm` `xadd_btsimm` `xchg_matching`（`native-only.txt:9-13`）。
  原第 6 条 `tls_atomic` 的豁免行**已摘掉**——批次 16（`7abd858`）让新后端真发 `__thread`，
  摘行后两把尺子复跑实测 legacy **104/0/1**、ast **103/1/1**，提交 `fec5cb3`；
  理由与反向账见 `c6c/tests/c99-out-of-scope.txt` 门槛 4①）；
  带 `/* compile-only */` 的计入 SKIP（`:34-37`，1 条）。→ **可比用例 104 条**。
- **差分对象**：**native 后端是参照物**，被测的是「`--emit-c` 出来的 C 经宿主 cc 编出来的程序」（`:47-54` 比退出码 + stdout 逐字节）。不是拿旧产物当尺子。
- **宿主编译口径**：`$CC -w -O1`（`:44`）——**故意关掉所有告警**，因为旧产物过不了 `-Werror`（`docs/design/c6-ast-c99-design.md:69`：1,096 条 warning，主要是 `-Wunused-label`）。
- **没有 golden**：产物只在 `$TMP` 里比行为，不落盘、不校验和（`:16-18` trap 删除）。

**换新后端要怎么改**（4 处，逐行）：

1. `:41` `$C6C --emit-c "$f" -o "$TMP/$name.c"` → `$C6C --emit-c "$f" -o "$TMP/$name.c"` **可以整行不变**，只要 `--emit-c` 这个名字被新发射器承接（见 §6.3 的语义迁移）。若走 `--emit-c99`，则改成 `--emit-c99 --single-c -o ...`（新后端逐文件模式对 `-o` 文件路径的规则不同：`docs/reference/c99-backend.md:164-175`）。
2. `:44` `$CC -w -O1` → **必须**收紧成 `cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror`，理由：新后端已经由 `c99perf` 的 `strict_warnings_max=0`（`c6c/bench/c99-thresholds.json`）承诺严格 0 告警，差分脚本继续 `-w` 等于把新后端最好的一条性质扔掉不测。
3. `:38-40` 的 `native-cc` 分支不变（native 仍是 oracle）。
4. `:24-26` 注释里「C99/LLVM 后端还没发构造函数里调 `c6c_tls_setup()`」这条对 `__thread` 的口径要**整段重写**（2026-12-16 实测更正）：新后端**不需要**任何构造函数补丁——它发的是宿主 cc/glibc 的真 TLS，初值、`%fs` 基址、跨 TU 可见性全由宿主负责（`c6c/lib/rt.c6` 那套 `c6c_tls_setup`/`__c6_fsbase` 镜像方案是 native 后端的私事，与 C99 路无关）。真正的拦路是**前端不认识关键字**：`std/analysis/lex.c6:186-205` 关键字表与 `parse.c6:4052-4060` 说明符循环都没有 `__thread`/`_Thread_local`/`thread_local`（各 0 命中），于是 `__thread` 落进 `parse.c6:4249` 的 AT_NAMED 兜底被当类型名、声明被拆坏。所以这条注释不该说成「新后端也不支持」，而该说成「**旧后端能过、新后端缺前端识别**」（`c6c/tests/c/tls_atomic.c` 三向 native 33 / 旧产物 33 / 新后端 rc=1，见 `c99-emitc-parity.md` 批次 16）。拼写纪律：产物只发 `__thread`——`_Thread_local` 与 `_Atomic` 在宿主口径 `-std=c99 -pedantic -Werror` 下被 gcc 直接拒（实测），与批次 12 的 `__alignof__` vs `_Alignof` 同条红线。

**会失去意义的断言**：

- 「与 native 后端**逐条对齐**」这一整类断言。旧后端的口径是「虚拟寄存器一律 64 位、浮点走位模式、聚合按地址传、调用约定全 64 位整数」（`docs/design/c6-ast-c99-design.md:40-42`），所以 `c99-diff.sh` 实际上同时在校准 **native 后端的 IR 语义**（同一份 IR 两个消费者互相印证）。新后端**不消费 c6c 的 IR**（走 `std.analysis.ast`，`docs/design/c6-ast-c99-design.md:36-37`），差分变成「两套前端互校」——仍然有价值（能同时抓前端 bug），但**抓不到**「IR 到 C 的 lowering 与 IR 到 x64 的 lowering 不一致」这一类 bug 了。
- 因产物形态变化而失效的具体断言：`tests/c/struct_return.c:5`（该文件头注释说「`--emit-c` 出来的 C 在 `gcc -O0` 下碰巧能读对、`-O1` 就崩」）和 `tests/c/global_addr.c:2`（「三种后端都要跑」）——这两条**注释级**断言描述的是旧后端的按值结构体返回/绝对地址处理，新后端走真 C 类型（`docs/stdlib.md:559`），断言本身（比 stdout+rc）仍然成立，但注释要重写，否则后来人按旧机制读用例。
- `c6c/tests/c99-diff.sh:32-33` 的「仅编译用例比不了 stdout」逻辑不变。

### 2.2 `c6c/tests/emit-header.sh`（1 处，纯互斥断言）

- 断言内容：`-emit-header` 必须配 `-c`（`:189-197`）、只导主模块文件的声明（`:199-216`）、过 `cc -std=c99 -Wall -Wextra -Werror`（`:30-33`）、C 侧能按原型链并跑（`:306-342`）。
- `--emit-c` 只出现在 `:294-304` 的循环 `for be in --emit-c --emit-llvm --emit-ctu`，断言「文本后端混用 `-emit-header` → 退出码 2 且报 `只支持 native 目标文件|只能和 -c 一起用`」，对应实现 `c6c/src/main.c6:1521-1526`。
- **怎么改**：把循环项换成新旗子名（`--emit-c99` 若仍与 `-emit-header` 互斥，则 `main.c6:1521` 的判定要跟着从 `c99_mode()` 换成新的 mode 判定；若新后端压根不进 c6c 的 mode 机，就把这一项从循环里删掉，并在 `main.c6:1521` 同步去掉 `c99_mode()`）。**注意**：`-emit-header` 的实现是 `c6c/src/header.c6`，与旧后端无关，删 `c99.c6` 不影响头文件导出。

### 2.3 `c6c/tests/out-flag.sh`（5 处，路径语义 + 硬编码诊断文本）

- 断言内容（口径见 `:4-11`）：链接模式 `-o` 给目录退 2（`:34-54`）、给不存在目录退 2 且不 `mkdir`（`:56-68`）、只出文件的模式允许已有目录且产物名取 basename（`:70-87`）、`-c` 同样不建目录（`:89-97`）、链接模式给文件正常（`:99-106`）。
- `--emit-c` 的 5 处：`:9`（头注释）、`:40`（**硬编码诊断文本** `-o 给目录只适用于 -c / -S / --emit-c / --emit-llvm`）、`:70-71`（循环项）、`:79`（期望产物 `$WORK/outdir/hello.c`）。
- 对应的 c6c 实现：`c6c/src/main.c6:2225-2241`（`c99_mode()` → `ext=".c"`，否则 `ext=NULL` → 退 2 报那句硬编码文本）与 `:2248-2250`（多输入 + 目录退 2）。
- **怎么改**：三处要**同步**——(a) `main.c6:2236` 的诊断文本、(b) `out-flag.sh:40` 的 grep、(c) `out-flag.sh:71/79` 的循环与期望名。这是最容易漏的一处：脚本 grep 的是**中文整句**，改了实现不改脚本会直接红。
- **失去意义**：`:79` 的 basename 映射规则在新后端里换了一套（`module a.b;` → `a/b.c`、无 module 保留相对路径、绝对路径退化成 basename，见 `docs/reference/c99-backend.md:164-175`）。`hello.c6` 无 module，映射后仍是 `hello.c`，**这条断言恰好不变**；但 `out-flag.sh:70-71` 的语义（「只出文件的模式允许已有目录」）要确认新后端是否也「`-o` 根目录不存在时 `mkdir -p`」——它**是**这么做的（`c6c99: 输出目录 '%s' 无法创建` 前的 `mkdir -p` 路径，`examples/c6c99.c6:1275-1290` 与 `docs/reference/c99-backend.md:169-170`），而 c6c 侧的 `-c`/`--emit-c` 是**拒绝**不存在目录（`main.c6:2220-2223`）。→ 这是新旧后端**已经存在的行为分歧**，删旧后端前要在 `out-flag.sh` 里显式钉住其中一种，否则用户会拿到「同一个 `-o 目录` 开关两种语义」。

### 2.4 `c6c/tests/test-flag.sh`（2 处，互斥）

- `:10` 头注释、`:215-223` 循环 `for badflag in -fsyntax-only -c -E --emit-c --emit-llvm -nostdlib`，只断言退出码 2，不断言文本。
- 对应实现 `c6c/src/main.c6:1485-1487`（`-test` + `c99_mode()` → 报「只支持 native 后端」）。
- **怎么改**：如果 `--emit-c` 这个名字被新后端承接且新后端仍是「c6c 内部模式」，`:215` 不用动；如果 `--emit-c` 从 c6c 消失（只在独立程序上存在），就把 `--emit-c` 换成 `--emit-c99`，并**同提交**在 `main.c6` 里给 `--emit-c99` + `-test` 加一条退 2 的判定（现在 `--emit-c99` 是在 `parse_args` 之前就 fork/exec 转交的，`main.c6:1996`，**永远不会**与 `-test` 冲突报错——它会原样把 `-test` 丢给 c6c99）。这是个真实的口径缺口，见 §8 坑 3。

### 2.5 `tests/unit/run.sh`（2 处，真消费产物）

- 机制：`tests/unit/cases/*.meta` 里 `backends=` 决定跑几遍（`:68-74`）；当前 **6** 份声明了三后端：`unsigned_assign`、`catch_terminate`、`fstring_enum`、`bf16`、`agg_try`、`fallible_types`（各 `.meta:1` = `backends=native c99 llvm`）。
- `c99` 分支（`:83-94`）：`$C6C --emit-c "$case" -o "$WORK/$name.c"` → `$CC -std=c99 -O0 -w` → 运行比退出码/stdout（`run_case_backend`，`:61-67`）。这里同样是 `-w` 放水。
- **怎么改**：`:86-88` 三行改成新入口，且 `:88` 的 `-w` 应改成 `-pedantic -Wall -Wextra -Werror`（新后端承诺 0 告警）。`SKIP` 分支（`:84-85`）保留。
- **注意**：这 6 个 case 里有 `bf16`（`c6c/tests/../tests/unit/cases/bf16.c6`），而 `docs/reference/c99-backend.md:199-224` 的「仍未支持」清单里没有 bf16 helper 的明确条目——`--emit-llvm`/`c99` 三后端跑同一份断言这件事（`C6CCheck.cmake:171-173` 的 `dbgcheck` 注释）在旧后端删除后需要重新验证，不能假定新后端已覆盖 bf16 的 2 字节存储 + RNE 舍入。

### 2.6 汇总：11 处的性质

| 处 | 性质 | 删除旧后端时 |
|---|---|---|
| `c99-diff.sh:41` | 真消费产物 | 改旗子 + 收紧宿主编译 |
| `tests/unit/run.sh:86,87` | 真消费产物 | 改旗子 + 收紧宿主编译 |
| `emit-header.sh:294` | 互斥断言 | 换旗子名，同步 `main.c6:1521` |
| `out-flag.sh:9,40,70,71,79` | 路径语义 + **硬编码中文诊断** | 四处同步改（含 `main.c6:2236` 文本） |
| `test-flag.sh:10,215` | 互斥断言 | 换旗子名，并补 `--emit-c99` 与 `-test` 的互斥判定 |

## 3. golden / 基线文件盘点

**结论：仓库里没有提交进版本库的 `--emit-c` 期望产物、校验和或字节基线。**

| 类别 | 有没有 | 依据 |
|---|---|---|
| `*.expected` | 164 个，全部与 `--emit-c` 无关 | 14 个 `c6c/tests/wasm/cases/*.expected`（wasm 的 **native** 快照，`C6CCheck.cmake:188-198` 说明「期望值是 native 的快照」）+ 150 个 `third_party/c-testsuite/single-exec/*.c.expected`（上游给 c-testsuite 的，`c6c/tests/c99-suite.sh:5-6` 照抄其口径） |
| `*.golden` / `*.sha256` / `*.cksum` | 0 | `git ls-files` 过滤无命中 |
| 脚本内嵌期望文本 | 只有**文本断言**，没有产物基线 | `emit-header.sh:41-46,99-100` grep 的是头文件里的声明文本；`out-flag.sh:40` grep 的是诊断文本 |
| 提交进仓库的**生成物** | 有，但都是 **tcc 形态**的 | `out/` 目录被提交（`git ls-files out/` = 1573 个文件，含 `out/CMakeCache.txt` 整棵构建树），其中有 `out/tests/c99selfhost/selfhost/c99/tcc-c99.c`、`out/tests/c99selfhost-tcc/selfhost/c99tcc/tcc-c99.c`、`out/tests/c6selfcheck/selfhost/c6/selfcheck.c`。**逐个 grep 旧后端指纹（`c6c_init_data`、`uint64_t s_`）命中 0** |
| 反 old-form 的**禁忌表**（不是基线，是禁令） | 有 | `c6c/bench/c99perf.py:44-53` 的 `FORBIDDEN`：`R(`、`FR[`、`__c99_`、`__asm__`、`D[`、`c6_ld/c6_st`、`c6c_init_data`、`__c6_co_`，上限 `forbidden_hits_max=0`（`c6c/bench/c99-thresholds.json`）。这套正则正是旧 `--emit-c` 的指纹，**删旧后端不会让它变红**，反而少一个误报来源 |
| 文档里的**数字基线** | 有，且会过期 | `docs/design/c6-ast-c99-design.md:53-67`（旧 `--emit-c` 单文件 1.2 MB 级体积表）、`c6c/docs/acceptance.md:109`（「C99 **51/51**、LLVM **51/51**」）、`c6c/README.md:123`（同）、`CHANGELOG.md:1494`（「`c99-diff` 51–0」）、`CHANGELOG.md:1806`（「`c6c/tests/c/` 扩到 **51** 条」）、`CHANGELOG.md:1811`（「C99 51/51、LLVM 51/51」） |

⚠️ **51 这个数是历史值**：语料现在是 110 个 `.c`（103 条可比）。`c6c/docs/acceptance.md:109`、`c6c/README.md:123`、`CHANGELOG.md:1811` 三处的「51/51」都已经是**过期记分板**，删旧后端写 CHANGELOG 时不要照抄，要按 §6.5 的实测数重写。

## 4. 安装与打包面

### 4.1 装独立程序的地方只有一处

- `cmake/C6CInstall.cmake:55-57`：`install(PROGRAMS "${C6C_BUILD}/c6c99" DESTINATION "${C6_BINDIR_REL}")`，注释说「与 c6c 同目录安装：`c6c --emit-c99` 按 argv[0] 同目录找 c6c99」。
- 对照：`cmake/C6CInstall.cmake:51-54` 同样装 `stdub`（`c6c --ub` 的转交目标），`cmake/C6Install.cmake:229-237` 装 `c6c` 本体。
- **删掉独立程序后该写什么**：把 `:55-57` 这 3 行删掉，并在 `:50-58` 的注释里写明「C99 文本后端已在 c6c 内，无伴随程序」；`--ub`/`stdub` 那条**留着**（不在这次范围）。
- **同批必须改权威清单，否则门禁红（安装清单换锚那批起生效）**：`cmake/C6Install.cmake` 顶部的
  `C6_INSTALLED_BINS` 已**显式登记 `c6c99`**（连同 `stdub` / `c6` / `c6c`），两处校验都按它对
  `bin/` 做**精确集合相等**断言——
  * `check-install`（`cmake/C6CheckInstall.cmake` 生成的脚本 `include` 了 configure 时烘焙的
    `build/c6-installed-bin-manifest.cmake`）；
  * CPack 打包前校验（`cmake/C6Packaging.cmake` 的 `CPACK_PRE_BUILD_SCRIPTS`，DEB/RPM/TGZ 三种生成器都跑）。
  删掉 `:50-52` 而不把 `c6c99` 从清单里去掉 → 报错点名「缺 c6c99 —— install() 里删了这行？
  那就必须同批改权威清单」，`cpack` 一样红且不出包。清单是 configure 时烘焙的字面值，
  **改完必须重新 configure** 才算数。
- 校验安装清单的脚本：`cmake/C6CheckInstall.cmake` + `cmake/c6-check-install.cmake.in` 除了上面的精确清单断言外，还逐项核对嵌入库 / 头 / 运行时 / pkgconf（若 §6 决定新增 `c6rt.h`/`c6rt.c` 之类的安装物，要在这里与权威清单**同批**补）。`c6c/tests/pkgcheck.sh` 的 12 项是**正向存在性**检查（不看 `c6c99`、也不核对多出来的东西），兜不住这次删除——**动手前先单独跑它**：`C6C=... ./c6c/tests/pkgcheck.sh`。

### 4.2 文档提及点与建议文本

| 文件:行 | 现在写的是什么 | 删除后该写什么 |
|---|---|---|
| `docs/reference/cli.md:88` | `--emit-c` = 「c6c：选 C99 输出后端，写 `.c` 源文件」 | 改成「c6c：可读 C99 发射器，一个输入一个 `.c`（旧 IR 后端已删除）」并指向 `c99-backend.md` |
| `docs/reference/cli.md:89` + `:94-99` | `--emit-c99` = 转交 `c6c99`，列 `C6_C99` 查找顺序 | **合并进 `--emit-c`**：`--emit-c99` 作为别名保留一个发布周期（`docs/design/c6-ast-c99-design.md:377` 已承诺「至少保留一个发布周期」），删掉 `C6_C99` 那一整段查找顺序描述 |
| `docs/reference/cli.md:90` | tcc 形态 `-c99` / `-o *.c` | 不动（那是 `tcc/c6`） |
| `docs/reference/cli.md:120` | `--emit-ctu` 行，「依据 `main.c6:805-811`、`ctu.c6`」 | 保留；若采纳 §6.3 的「`--emit-c` 先承接 ctu 语义」，在此行补一句与 `--emit-c` 的分工 |
| `docs/reference/cli.md:140` | 示例 `./c6c/build/c6c --emit-c -o out.c prog.c6 && cc -std=c99 -o prog out.c` | 换成新后端等价命令（并去掉 `c6c99` 依赖） |
| `docs/reference/cli.md:274-292` | 「C99 输出后端」小节，`c99`/`c99test`/`c99tcc-test`/`c99selfhost`/`c99selfhost-tcc` 五个 target | `c99test` 那行（`:282`）改成「native vs 新 C99 文本后端差分」；tcc 四条标注「tcc 形态，需 `-DC6_ENABLE_TCC=ON`」；`:281` 的占位 target 描述去掉「c6c 用 `--emit-c`」 |
| `docs/reference/cli.md:319-322` | 环境变量 `TCC`/`C99TCC`/`BACKEND`/`C99CC`/`C99FLAGS` | 全是 tcc 侧的，**保留**；只删 `C6_C99`（若它出现在别处） |
| `docs/reference/c99-backend.md:1-16` | 「默认路径是 c6c 的 `src/c99.c6`，用 `--emit-c` 选中」+ `cmake --build --target c99test` | 整段重写为「c6c 的 `--emit-c` 是 AST→可读 C99 发射器」；`:18-31` 的 tcc 形态段保留 |
| `docs/reference/c99-backend.md:128-141` | 「新 C99 后端（`c6c99`…）」一节，含「独立工具」「查找顺序」「`cmake --build build --target c6c99`」 | 与上面**合并成一节**，删掉「独立工具」「转交入口」两个说法（`:130` 的「独立工具 `c6c99`」、`:135-141` 的 CLI 段） |
| `c6c/README.md:61-62` | `--emit-ctu` 行 + `--emit-c99` 行（含 `C6_C99` 查找顺序、「默认构建/安装都带 `c6c99`」） | `--emit-c99` 行改成 `--emit-c`，删查找顺序与安装描述 |
| `c6c/README.md:115,118` | target 映射表里列 `c99test` | 名字保留（§1.3），把「C99 后端差分（165 s）」的说明改成新口径 |
| `c6c/README.md:123` | 「C99 **51/51**、LLVM **51/51**」 | 按 §6.5 实测数改写 |
| `c6c/README.md:149,169` | 「`-o`、`-c`、`-E`、`-fsyntax-only`、`--emit-c`、`--emit-llvm` 都跟它互斥」两处 | 若 `--emit-c` 名字延续则文本不动；若改名，这两行 + `main.c6` 的诊断要一起改 |
| `c6c/README.md:8,15` | 「多后端（native x86-64 / C99 / LLVM IR）」、c6c 源码是 C99 兼容单 TU | 不动（后端数量没变，变的是实现位置） |
| `CHANGELOG.md`（「未发布」段，`:7-9`） | 当前是「（暂无）」；`0.8.0` 段里 `:76-90` 描述了 `c6c99` 独立工具与 `C6_C99` 转交 | 在「未发布」新增一段：`--emit-c` 改由可读 C99 发射器承担、删除 `c6c/src/c99.c6`、移除 `c6c99` 独立程序与 `C6_C99`；`0.8.0` 的**历史条目不要回改**（那是当时事实） |
| `std/AGENTS.md:307` | 唯一一处「C99」，讲的是 `next()` 别返回 `void *` | **与本次无关，不动**。但 `std/AGENTS.md:84,549-560` 的「移动文件就是重命名模块，必须同步所有 import」+「有 import 依赖时把依赖正文一起放上命令行；新增 import 必须在 `tests/regression.sh` 的 deps 表补一行」两条规则，在任何把 `std/analysis/*` 挪位置的方案里都强制生效 |
| `cmake/C6Packaging.cmake:59,73` | 包描述串里有「a C99 output backend」/「native x86-64, C99 and LLVM IR backends」 | 不动——后端还在，只是换了实现 |
| `cmake/C6Help.txt:21,40,50` | daily 标签说明、第三方语料说明、`c99（后端已内置，只打印说明）` | 不动；`c99` 占位 target 的文案（`cmake/C6Build.cmake:36`）指向 `cli.md`，随 §4.2 第一行一起改 |
| `docs/README.md:39,64,71` | 「两个后端」、`c99-backend.md` 的索引描述「（c6c 默认 + tcc 形态；含 c6c99 性能门禁）」、设计文档状态「已落地（CLI/发射器/性能门禁）」 | `:64` 去掉「c6c 默认」歧义与 `c6c99` 字样；`:71` 状态改成「已接管 `--emit-c`」 |
| `docs/manual/testing.md:197,214-215,246,255` | 门禁说明里带 `c99test`；`.meta` 里 `backends=native c99 llvm` 的写法说明 | `:197` 的 `c99test` 描述随 §2.1 改；`:246,255` 的 `c99` 后端标签**不动**（那是 runner 里的后端名） |
| `c6c/docs/todo.md:417,433,1882,2876,3345,3396,4128,4172` | 历史缺口记录里大量以 `--emit-c` 为证据（「`--emit-c src/c6c.c6` → 4.3 MB C」等） | 历史文档不回改；如需自证，在 `c99-legacy-removal.md` 里指一句「历史证据见 todo.md」 |
| `c6c/docs/jit/plan.md:10` | 「`-o` / `-c` / `-S` / `--emit-c` / `--emit-llvm` 五条路的产物**一个字节都不动**（这是硬门禁）」 | **这条必须正面处理**：它把旧 `--emit-c` 的字节稳定性写成硬门禁。删除时在该行加「（旧 IR 后端已于 vX 删除，此门禁作废）」，否则 JIT 阶段的自检脚本会按旧文本找基线 |
| `c6c/docs/wasm32-locals.md:103,169,171` | 用「`--emit-c` 输出逐字节相同」当回归证据 | 历史文档，加一句作废说明即可 |
| `.github/workflows/ci.yml:69,142,148,343` | CI 只按标签跑（`-L daily`、`-L c6c -LE perf`、`-L perf`、`build-notcc -L c6c -LE perf`） | **不用改**：没有一处直接写 `--emit-c` 或 `c6c99` |

## 5. tcc 形态那条 C99 路：删旧后端不影响它

### 5.1 事实链

- `tcc/c99-gen.c` 是 TinyCC 的一个后端（`:1-24` 文件头）：vstack 寄存器变 `__c99_r[NB_REGS]`、栈帧变字节数组 `__c99_frm.f`、比较物化进 `__c99_cnd`、数据段按重定位在 `__c99_init()` 里打补丁。它编进 `tcc/c6`，需要 `-DC6_ENABLE_TCC=ON`（`docs/reference/c99-backend.md:6-7,18-19`）。
- daily 的两条：`cmake/C6Testing.cmake:148-163` 注册 `c6-c99-selftest`（`BACKEND=c99`）与 `c6-c99tcc-selftest`（再加 `C99CC=${C6_TCC_DIR}/c6`、`C99FLAGS=-B ... -std=c99 -w`），两者跑的都是 `tests/run-tests.sh`；该脚本的 `BACKEND=c99` 分支用的是 `$TCC`（`tests/run-tests.sh:57-90,135-145`），而 `TCC` 被注入成 `${C6_TCC_DIR}/c6${C6_TCC_EXESUF}`（`C6Testing.cmake:139`）。→ **被测对象是 tcc/c6，不是 c6c**。
- 回归四条同理：`tests/regression.sh:1034-1035`（`c99test` = `BACKEND=c99 ./$C6_SELFTEST`）、`:1038-1039`（`c99tcc-test`）、`:1079-1094`（`c99selfhost`，命令行是 `$C6_TCC_DIR/c6 ... -c99 -o ... tcc/tcc.c`）、`:1097-1111`（`c99selfhost-tcc`）。
- c6c 旧后端与 tcc 形态的唯一「血缘」是文档把它们写在一起（`docs/reference/c99-backend.md` 一份文件里既讲 `src/c99.c6` 又讲 `c99-gen.c`）。

### 5.2 判定

**删除 `c6c/src/c99.c6` 对 tcc 形态零影响**：`tcc/c99-gen.c` 一行不碰，daily 的 `c6-c99-selftest`/`c6-c99tcc-selftest`、回归的 `c99selfhost*` 全部照绿。唯一的连带是**文字**上的。

### 5.3 那句混淆要不要钉死——要

- 精确出处有两个，都该改：
  - `docs/design/c6-ast-c99-design.md:38`：已经写对了（「`__c99_r[8]`、`__c99_frm.f`、`__c99_init()` 是 **tcc 形态**的产物……c6c 的 `--emit-c` 实际用 `R(i)` 宏、`FR[]`、`D[]`、`c6c_init_data()`」）——**这句是正确基线，别动**。
  - `docs/reference/c99-backend.md:55-57`：该段直接描述 `__c99_r[8]`/`__c99_frm.f`/`__c99_cnd`/`__c99_init()`，但它所在的位置紧跟 `:9-16` 那段「默认路径是 c6c 的 `src/c99.c6`，用 `--emit-c` 选中」，中间只隔了 `:18-19` 的两行 tcc 提示——**读者很容易把这段当成 `--emit-c` 的输出形态**。这才是混淆源。
- 建议：把 `:55-69` 整段（含 `__c99_ext_N`/`__asm__` 标签那段）明确挂到 `:18` 起的「以下属于 tcc 形态」标题层级下（现在它们是裸段落，没有小标题），并加一句「c6c 侧对应符号是 `R(i)`/`FR[]`/`D[]`/`c6c_init_data()`，见 `c6c/bench/c99perf.py:44-53` 的禁忌表」。这样删掉 `src/c99.c6` 之后，两套指纹的归属仍然唯一。

## 6. 移植路线：判定与建议

### 6.1 (i)「直接 `#include` 进 c6c 单 TU」——**不可行**，三条独立硬伤

1. **语言面不通**：c6c 的 stage0 是宿主 C 编译器直接编单 TU——`C6_ENABLE_TCC=OFF` 时构建命令就是 `"${CMAKE_C_COMPILER}" -x c -O2 -o c6c/build/c6c c6c/src/c6c.c6`（`cmake/C6CBuild.cmake:26-35`），`c6c-opt` 同理（`:51-57`），`libc6c.o` 是 `-x c -O2 -fPIC -DC6C_NO_MAIN c6c/src/c6c-lib.c6`（`:69-80`）。而 `std/analysis/*.c6` 第一行就是 `module std.analysis.lex;` / `import std.core.types;`（`std/analysis/lex.c6:33-35`，其余 `ast.c6:53-56`、`pp.c6:70-73`、`parse.c6:101-106`、`emitc.c6:114-118`）。实测：`gcc -std=c99 -x c -fsyntax-only std/analysis/lex.c6` → `error: unknown type name 'module'` / `'import'`；同一命令对 `c6c/src/c6c.c6` 是过的（只有 `readlink` 隐式声明一类告警）。要 include 就得先让 24,649 行（`ast 3523 + lex 793 + pp 3809 + parse 8197 + emitc 8327`）里的 `module`/`import`/`Str`/切片全部退化成 C99——那不是 include，那是重写。
2. **撞名**（单 TU 下 `static` 函数与 struct tag 都是同一命名空间，重复定义直接编不过）：

   | 名字 | c6c 侧 | std 侧 |
   |---|---|---|
   | `Arena`（tag） | `c6c/src/arena.c6:18` `typedef struct Arena {` | `std/core/mem.c6:38` `struct Arena {` |
   | `Sym`（tag） | `c6c/src/sym.c6:21` `typedef struct Sym {` | `std/analysis/parse.c6:208` `struct Sym {` |
   | `ty_array` | `c6c/src/type.c6:382` | `std/analysis/parse.c6:532` |
   | `ty_ptr` | `c6c/src/type.c6:300` | `std/analysis/parse.c6:506` |
   | `ty_func` | `c6c/src/type.c6:396` | `std/analysis/parse.c6:518` |
   | `ty_slice` | `c6c/src/parse_tmpl.c6:661` | `std/analysis/parse.c6:552` |
   | `path_join` | `c6c/src/pp.c6:889` | `std/os/path.c6:144` |

   （`ty_int`/`ty_float` 只在 std 侧出现，无冲突；两边共 1,644 / 1,137 个顶层函数名，交集就是上面 7 个函数 + 2 个 tag。名字冲突可加前缀解决，但 tag 冲突意味着**两套类型系统**要在一个 TU 里长期共存。）
3. **架构上被明确禁止**：`c6c/docs/design.md:5,15` 写死「一次 lowering + 流式 IR + 三个发射器；**不建表达式 AST、不驻留 IR**」与「硬指标 ≤500 B/行 → 禁止驻留 token、禁止表达式 AST」；`docs/design/c6-ast-c99-design.md:124`（§2.3 第 3 条）结论是「**不要把 `std` 模块塞进 c6c**」，`:388`（风险表）写的是「保持 c6c 旧路径与 fixpoint 不动…阶段 F 再决定是否移植进 c6c」，而阶段 F 本身（`:377`）只承诺「`--emit-c` 至少保留一个发布周期后标 legacy/弃用」。把 AST 发射器塞进单 TU 等于推翻 c6c 的性能与自举模型，而 `c6c/bench/bench.py` 的阈值（`C6CCheck.cmake:300-303`，`bench-c6c` 按 `bench/thresholds.json` 断言）就是这条模型的机器证据。

### 6.2 (ii)「适配移植到 c6c 内部的 arena/strbuf」——**是唯一能同时满足「无独立程序」与「stage0 只要宿主 cc」的路**

代价与边界（读码后的量化）：

- 规模：要移植的是 `emitc.c6` 8,327 行 + 它依赖的 `ast.c6` 3,523 + `parse.c6` 8,197 + `pp.c6` 3,809 + `lex.c6` 793（`C6CCheck.cmake:131-143` 给的正是这个闭包）。对照 c6c 现有全量 `c6c/src/*.c6` = 81,783 行——**新增约 30% 的单 TU 体积**，直接冲击 `stage1check`（`C6CCheck.cmake:61-66`，注释里说它「只编一遍全量源码」）和 `bench-c6c` 的编译耗时预算。
- c6c 侧可复用的内部件确实齐了：`c6c/src/arena.c6:18-131`（`Arena` + `arena_alloc`/`arena_zalloc`/`arena_strdup` + 带 tag 的 `arena_alloc_t`，tag 名表在 `:48-52`）能直接替 `std.core.mem.Arena`；字符串侧 c6c 用裸 `char*`+长度而非 `Str`（`c6c/src/*.c6` 里没有一处 `Str` 是代码，全部出现在注释里，如 `c6c/src/iface.c6:5`），`StrBuf` 只在 `c6c/src/parse_postfix.c6` 出现 1 次——所以 `Str`/切片签名（如 `std/os/path.c6:144` 的 `int path_join(char[:] a, char[:] b, char *dst, int cap)`）要逐个降级成 `const char*`。这是**语义等价但机械量大**的活。
- `lib/rt.c6` 会不会被牵连：**不会**。旧 `--emit-c` 之所以带整份运行时，是因为驱动在链接模式下自动把 `lib/rt.c6` 编进同一 TU（`c6c/src/main.c6:2114-2130` 的自动挂运行时逻辑；`docs/design/c6-ast-c99-design.md:51` 记录「默认 `--emit-c` 还把 `lib/rt.c6` 编进同一 TU」）。新后端**不用 `lib/rt.c6`**，它自带 `c6rt.h`/`c6rt.c` 文本（`std/analysis/emitc.c6:7612` `emitc_runtime_header`、`:7617` `emitc_runtime_source`，按需位掩码 `emitc_runtime_flags` `:7541`）。native/aarch64/LLVM/wasm 四个后端继续用 `lib/rt.c6`，`c6c-objcopy`/`c6c-ar` 用 `C6C_LINK_WITH_RT=1`（`cmake/C6CBuild.cmake:104,119`）——一行都不用动。
- `-DC6C_NO_MAIN` 的 `libc6c.o/.a/.so` 会不会变：**默认不变**。嵌入 API 是 `c6_new/c6_compile_file/c6_relocate/c6_get_symbol/c6_run/c6_output_file`（`c6c/include/c6lib.h:37-53`，实现 `c6c/src/embed.c6:56-371`），**没有**任何「出 C 文本」的入口，`c6c/tests/embed-check.sh` 也不测 `--emit-c`。只有当你想让宿主进程能直接调「可读 C99 发射」时，才需要把发射器编进 `libc6c` —— 而那一编就**必须**让 `libc6c` 也能吃 std 模块，`C6CBuild.cmake:73-80` 那条「宿主 C 编译器单命令编出 libc6c.o」的规则当场作废，连带 `pkgcheck` 12 项与 `C6CheckInstall` 的安装契约（§4.1）。建议：**明确不嵌**，把「embeddable C99 emission」写进 `docs/reference/cli.md` 的非目标。

### 6.3 建议的实际路线（三小步，不是一次大移植）

1. **先让 `--emit-c` 语义换到已经在 c6c 内的真 C 路**：`--emit-ctu`（`c6c/src/ctu.c6`，2,774 行，`--emit-c` 删掉后仍在树里）。它已经是「一个输入一个 `.c`、真 C ABI、不要求 `main`、不带 `lib/rt.c6`」（`ctu.c6:3-32`），且已由 `ctutest` 用宿主 cc 当 oracle 逐字节守（`C6CCheck.cmake:256-262`）。这一步只改 `c6c/src/main.c6:1095-1096`：`--emit-c` 不再 `c99_set_mode()`，而是 `ctu_set_mode()`（或直接 alias），旧行为留一个 `--emit-c-legacy` 过渡开关。
   - 但要说清 **ctu 不是可读后端的终点**：它对 c6 扩展是「原样落到输出，由目标 cc 报错」（`ctu.c6:26-31`），即纯 C 子集恒等翻译，切片/defer/泛型/async 不翻。
2. **再把 AST 可读发射器按特性逐个搬进 c6c**（走 §6.2 的 (ii)），搬一块就把 `c99-diff.sh`/`c99-ext.sh` 的一块语料从 ctu 路切到 AST 路。顺序按 §6.5 的缺口清单（先补 parse 的语法缺口，再补发射的 `em_todo`）。
3. **最后删 `c6c/src/c99.c6` 与 `--emit-c-legacy`**：见 §6.4 的删除清单与 §7 的提交切分。

### 6.4 删除清单（照这个改，别只删文件）

**先拆共享基础设施**（否则 native `.o` 与 LLVM 后端当场编不过/丢重定位）：

- 数据段内部重定位表 `C99_RLOFF[]`/`C99_RLTGT[]`/`C99_NRL[]` 与 `c99_reloc_add()`/`c99_reloc_drop_range()` 定义在 `c6c/src/c99.c6:38-68`，但**消费者是三处**：`c6c/src/obj.c6:1173`（`for (i = 0; i < C99_NRL; i++)`，native `.o` 的 `R_X86_64_64`）、`c6c/src/obj.c6:1537-1563`、`c6c/src/llvm.c6:1117,1137-1142`（LLVM 数据段重定位表）；**生产者**是 `c6c/src/parse_stmt.c6:124,129`（`glob_store` 里，与 `data_fixup_drop_range` 并列、对所有后端生效，见该处注释 `:118-123`）。→ 把这块（约 31 行）抽成 `c6c/src/datareloc.c6`（或并进 `parse_data.c6` 的 DFIX 旁边），改名 `DR_*`/`dr_reloc_add`，在 `c6c/src/c6c.c6:38-73` 的 include 链里加一行、删 `:48` 的 `#include "c99.c6"`。
- 顺带：`c99_wasm_mode()` 就是读 `C6C_LLVM_WASM` 环境变量（`c6c/src/c99.c6:153-157`），它被 `c6c/src/parse_data.c6:3117,3161,3194` 用；`llvm.c6:961` 的注释也引用它。删 c99.c6 时这个 env 判定要另找位置或随旧后端一起作废（`docs/design/wasm-backend-scoping.md:133` 记录过这条实验路）。

**再删调用点**（共 33 处 `c99_*` + 53 处 `C99_*` 引用分布在 5 个文件）：

| 文件 | 行 | 处理 |
|---|---|---|
| `c6c/src/llvm.c6` | `:1317-1321`（`if (c99_mode()) c99_emit_fn(...)`） | 删分支，`be_emit_fn` 只剩 LLVM |
| `c6c/src/main.c6` | `:239-242`（usage 两行）、`:1095-1096`、`:1467`、`:1485`、`:1521`、`:1544`、`:2225-2226`、`:2236`、`:2328-2331`、`:1914-1973`+`:1996`（`--emit-c99` 转交） | 删/改名；`:2236` 的中文诊断文本要与 `out-flag.sh:40` 同步 |
| `c6c/src/parse_data.c6` | `:352-402`（`c99_emit_data`）、`:977`、`:2519`、`:2859-2871`（开 `C99_OUT`/`C99_TMP`/`C99_FNOUT`）、`:3100-3240`（前向声明块 + 函数体拷贝 + ctor/dtor/main 名） | 约 180 行旧后端专属发射逻辑，整块删；`:977` 换成新的 `dr_reloc_add` |
| `c6c/src/parse_stmt.c6` | `:124,129` | 换成共享表 API |
| `c6c/src/parse_core.c6` | `:39-43`（`if (C99_MODE) c99_set_data_range(...)`） | 删分支 |
| `c6c/src/c6c.c6` | `:48` | 删 `#include "c99.c6"` |

构建侧：`file(GLOB C6C_SRCS CONFIGURE_DEPENDS "${C6C_DIR}/src/*.c6")`（`cmake/C6C.cmake:54`）会自动收新文件、去旧文件，**无需改 CMake**；但 `c6c99` 的源列表（`C6CCheck.cmake:131-143`）与 `stdub` 的（`:98-114`）是手写的，删 `c6c99` target 时要把「哪些 std 文件属于 C99 后端」这件事的新去处写清（建议：迁到 `c6c/src/emitc/` 后由 §6.2 的 include 链承担，两份手写列表一起消失）。

**取消独立程序 `c6c99` 时会连带失效的断言**（这批不属于「`--emit-c` 消费脚本」，但同一次删除必须一起处理）：

- `c6c/tests/c99-cli.sh:327`「`c6c --emit-c99` 与 `c6c99` 产物逐字节一致」、`:335`「`c6c --emit-c99` 自动找到同目录 c6c99」、`:339`「`C6_C99=/no/such/c6c99` 时退 2」——三条都是**转交机制本身**的断言，独立程序一消失就没有被测对象（并行会话正在改这个脚本，本文只登记依赖点：`c99-cli.sh:19,25,32` 读 `C6C99` 环境变量与默认 `../build/c6c99`）。
- `c6c/tests/c99-ext.sh:16,22` 与 `c6c/tests/c99-perf.sh:16,21-22` 同样默认 `${C6C99:-$ROOT/c6c/build/c6c99}` 并在缺失时报错退 2（`C6CCheck.cmake:310,316,324` 注入 `ENV C6C99`、`C6CGate.cmake:97` 注明「c6c99 缺失时用例为红而不是静默跳过」）——删 target 后这三处默认路径要么指向 `c6c`，要么整段作废。
- `cmake/C6CInstall.cmake:55-56`（安装）、`cmake/C6CGate.cmake:97`（注释）、`c6c/bench/c99perf.py`、`c6c/bench/c99-thresholds.json`（阈值里的 `emit_ms_max` 量的就是这个进程的耗时，见 §6.5 门槛 5）。
- ~~好消息：这些文件里都没有 `c6c99` 字样，取消安装它不会让安装契约检查变红。~~ **已不成立**：
  `cmake/C6Install.cmake` 顶部的权威清单 `C6_INSTALLED_BINS` 现在显式登记 `c6c99`（`grep -n c6c99 cmake/C6Install.cmake` 有命中），
  `check-install` 与 CPack 打包前校验按它做 `bin/` 的**精确集合相等**断言——**取消安装 `c6c99` 而不改这张表就会红**，
  这正是本批要的那个「显式改清单」的动作。`c6c/tests/pkgcheck.sh` 仍是正向存在性检查（未登记 `c6c99`），不是兜底。

### 6.4b 移除面复核（2026-12-16，基线 `f11e606`；上面 §6.4 的行号是早期基线，以本节为准）

> ⚠ **计数已再次刷新，排工请用新数**（sub-083 取证 + 我 `git grep -c` 复核，基线 `b6bab11`）：
> `c6c99` **371 hits / 47 files**（本节早先记 316/40）、`--emit-c99` **162/25**（旧 155/23）、
> `C6C99` **93/11**、`C6_C99` **29/9** 未变。增量主要来自 `b6bab11` 新建的 `c6c/src/stdemitc.c6`
> 与 `docs/design/c99-*.md`，另有 **14 hits / 3 files 是被跟踪的垃圾**
> （`build.log`、`build3.log`、`c6c/bench/__pycache__/c99perf.cpython-312.pyc`，`git ls-files` 已确认）
> ⇒ **拆除批不许拿「全仓 0 命中」当判据**，那三个文件归收尾批出仓。
> 完整施工图（含 U1–U8 拍板、批 0–7 的 ⛓ 同批约束、七条自证循环风险）见
> **`docs/design/c99-switch-surface.md`**。

sub-069 只读盘点 + **我逐条在自己树上复验**（每条给命令）：

| 结论 | 我的复验命令与结果 |
|---|---|
| **`emitc.c6` 还没桥进 `c6c` 单 TU** —— 已桥的只有 lex / pp / ast / cfg / parse | `grep -rn '#include.*emitc' --include='*.c6' c6c/src/` → **0**；`grep -n '#include "../../std/analysis' c6c/src/std*.c6` → `stdast.c6:107,108`（ast/cfg）、`stdlex.c6:70`、`stdparse.c6:157`、`stdpp.c6:72` |
| ⇒ **「切默认」这一批本身还不存在**，它是删 `c99.c6` 的前置，不能跳 | 今天 `c6c --emit-c` 走的仍是旧 IR 后端：`grep -n 'c99_set_mode' c6c/src/main.c6` → `:1122`；可读 C99 只存在于独立程序 `examples/c6c99.c6`（`:42 import std.analysis.emitc`） |
| **wasm32 不依赖旧后端**（删除顺序不必先解 wasm） | `grep -c 'c99_' c6c/src/wasm.c6` → **0**；`--target=wasm32` 的置位入口是 `main.c6` 的 `wasm_set_mode()`，且与 `--emit-c` 互斥 |
| 旧后端本体规模与**唯一**跨文件 include 点 | `wc -l c6c/src/c99.c6` → **942 行**；`grep -rn '"c99.c6"' c6c/src/*.c6` → **只有 `c6c.c6:59`**（不是早先记的 `:48`） |
| 跨文件残余比 §6.4 记的少：**18 处真函数调用 + 15 处 `C99_*` 全局直读，集中在 4 个文件** | `grep -n '\bc99_[a-z_]*(' c6c/src/*.c6 \| grep -v 'src/c99.c6:'`；`grep -n '\bC99_[A-Z]' c6c/src/*.c6 \| grep -v 'src/c99.c6:'`（`main.c6:1122`、`parse_core.c6:42`、`llvm.c6:1322-1323`、`parse_data.c6:352-399 / 2859-2871 / 3100-3245`） |
| 早先记的三笔「搬家」**已确认完成**：重定位表 → `datareloc.c6`、`c99_wasm_mode` → `env.c6`、`C99_MODE` → `emitmode.c6` | `grep -n 'EM_C99\|env_llvm_wasm' c6c/src/emitmode.c6 c6c/src/env.c6` |
| **`EM_C99` 这个位不是删除对象**（26 处非 `c99.c6` 消费者是「我在发 C 文本」的前端 ABI 契约） | 消费点在 `parse_{gc,gen,expr,decl,toplevel,data}.c6` 与 `main.c6` 的 `-run/-test/-emit-header/--target=wasm32` 互斥守卫；切默认批只改**写入方是谁** |
| `c6c99` 确实会被装进交付包 | `cmake/C6CInstall.cmake:56-57` 的 `install(PROGRAMS "${C6C_BUILD}/c6c99")`；CPack 复用同一份 install 清单（`cmake/C6Packaging.cmake:2-3`）⇒ **删 target 必须同批删 install**，否则 `cmake --install` 报 file-not-found |
| 打包作业**会**因删除而红（安装清单换锚那批起） | `grep -n 'c6c99' .github/workflows/ci.yml` → 仍 **0**，两条清单断言也只**正向** `grep -q 'usr/bin/c6c'`（子串匹配，抓不住删除）——但 `cmake/C6Packaging.cmake` 的 `CPACK_PRE_BUILD_SCRIPTS` 会把 `bin/` 实际集合与 `cmake/C6Install.cmake` 的权威清单做精确相等比对，**cpack 直接失败且不出包**，不需要动 `.github` |

### 6.4c 一条必须写死的口径：**CI 今天对新后端零覆盖**

`grep -rn 'EMIT_BACKEND' .github/` → **0 命中**。也就是说 `ci.yml` 里那五条 `--emit-c` 链
**全部跑 legacy**；`C6_EMIT_BACKEND=ast` 只存在于手工运行（我这棵树的实测数都是手工切出来的）。

⇒ 两个后果，别混：
1. **「切默认之后 CI 变绿」不等于「新后端被 CI 验过」**——切默认那一批做完，CI 的 `--emit-c`
   链才**第一次**开始跑新发射器；那一刻的绿/红才是它的真实覆盖面。
2. 反过来说，今天新后端的红点也不会红 CI——所以**删旧后端之前必须先把 ast 侧账跑平**
   （可比集 104 上两把尺子都是 `一致 104 / 不一致 0 / 跳过 1`，`3e6d6a2` 已达成），
   否则切完默认 CI 直接红，而且红的是一批从未在 CI 里跑过的路径。

### 6.4d 删除后的门禁基线（推荐方案，含一个已核对的前提）

先纠一处常见误读：**`c99-diff.sh` 的 oracle 从来不是旧后端，而是 native ELF**
（脚本 `:91` 用 `c6c <f> -o n` 编 native，`:99-103` 用文本后端产物 → 宿主 cc → 跑，`:107` 比 stdout+rc；
`C6_EMIT_BACKEND` 只换「被测的那条文本后端」）。
⇒ **删掉 legacy 不会拆掉这把尺子的 oracle**，切默认后 `c6c --emit-c` 直接顶上被测腿。
真正消失的只有「legacy 在同一把尺子上的记分」，它当前承担两个角色：

1. **登记表准入判据**（`c99-out-of-scope.txt` 表头：「旧后端同一把尺子也过不了 ⇒ 才许写生效行」）
   ⇒ 换锚到 **native**：改成「native 也过不了（语言层限制，走 `native-only.txt`）
   或该构造属 parity 文档已登记的缺口」。现成的 `native-only.txt` 就是这个机制，删除对它零影响。
2. `c99-parity-baseline.md` 的对等基线 ⇒ 可选地在删除前跑一轮 legacy 记分**存档**当快照；
   但**不能**拿它当准入判据——legacy 的绿里已知含反向账
   （`invlpg`/`ltr_clflush` 靠丢弃用户 asm、`tls_atomic` 靠丢弃 `__thread` 恰好同 rc，见 §门槛 4①②），
   用它当准许等于把「静默丢弃」洗成合法跳过。
3. **不要**冻结 104 份新后端产物的校验和当基线：产物拼写在 parity 批次里持续演化，
   校验和天天红，且与「本仓库 golden 文件为零」的现状冲突（`c99-legacy-removal.md:146-149` 自查过）。

**删除前的硬性先后**（顺序错了就量不到东西）：
① 语言面门槛结清（**已完成**：`3e6d6a2` 后两把尺子 `104/0/1` 齐平）→
② **切默认批**（桥 `emitc` 进 c6c + `--emit-c` 改路由 + `examples/c6c99.c6` 的 CLI 逻辑并入 `main.c6`）→
③ 登记表换锚 + （可选）legacy 记分存档 → ④ 才轮到删 `c99.c6` 本体与残余调用点 →
⑤ 删 `c6c99` 程序（cmake target、`C6CInstall.cmake:56-57`、`main.c6:1940-1998/2046-2047/240-242`、
三个测试脚本默认值与 §8 转交断言、`c99perf.py`、`emit-backend.inc` 退化）→ ⑥ 文档与 `c6c lock` 重生成。

### 6.5 语言面门槛（我自己复核的数，不用别人的 39/51）

> **本节数字是 2026-12-15 上午的初始基线，之后已经被修掉一批，别照它判定 go/no-go。**
> 本文件保留原数是为了留住「为什么当时判 no-go」的证据链。当前口径见
> `docs/design/c99-stage-f-plan.md` §6 的进度表与耦合归零表，逐项要点：
> 门槛 0 的 **12 条「静默错」已清零**（8 条值错/崩 + 4 条产物编不过全修，同尺子下
> 发射成功 60→73）；**五条消费门禁已后端参数化**（`C6_EMIT_BACKEND=legacy|ast`，
> 默认 legacy 与开关存在之前逐字节相同）；**共享重定位表与 `C99_MODE` 两块耦合已归零**。
> 严格零告警数与行为一致数正在由基线复测重新出数，届时以
> `docs/design/c99-parity-baseline.md` 为准，本表只作历史对照。

先说口径差异：并行的「39/51 vs 17/51」里那个 **51 是历史语料数**（`CHANGELOG.md:1806`：`c6c/tests/c/` 当年「扩到 51 条」；`c6c/docs/acceptance.md:109` 与 `c6c/README.md:123` 的「51/51」同源）。语料现在是 **110 个 `.c`**（`ls c6c/tests/c/*.c | wc -l`），可比集现在是 **104**
（减 `native-only.txt` **5** 条 + `compile-only` 1 条，见 `c6c/tests/c99-diff.sh:29-37`；
**本节撰写时是 103** —— 那时 `tls_atomic` 还在豁免表里，批次 16（`7abd858`）后摘行，
提交 `fec5cb3`。以下数字来自本 worktree 实测（`cmake -S . -B build -DC6_ENABLE_TCC=OFF` → `cmake --build build --target c6c c6c99`，`gcc` 宿主）：

| 指标 | 旧 `--emit-c` | 新 `--emit-c99`（`--single-c`） |
|---|---|---|
| 发射成功（110 全量） | **109**/110（唯一失败是 `builtin_memcpy`，`/* compile-only */` + `-nostdlib` 无 main） | **74**/110 |
| 发射成功（103 可比集内） | **103**/103 | **73**/103（30 条发射报错，见上表） |
| 生成 C 过 `cc -std=c99 -pedantic -Wall -Wextra -Werror -O1` | **0**/109（整批被 `-Werror` 杀掉，即 `c6-ast-c99-design.md:69` 记的 1,096 条告警） | **53**/74（21 条产物带真告警/真错误，样本见下） |
| 行为与 native 一致（严格编译通过者内） | 0/109（被编译门槛挡住） | **50**/53 |

同一把更松的尺子（宿主 `cc -w -O1`，即 `c99-diff.sh:44` 现在实际用的口径），**103 条可比集全量**实测：

| 结果 | 旧 `--emit-c` | 新 `--emit-c99` |
|---|---|---|
| 行为与 native 一致 | **103 / 103（100 %）** | **61 / 103（59 %）** |
| 发射失败 | 0 | 30 |
| 产物连 `-w` 都编不过 | 0 | **4**：`c99-semantics`、`empty_agg_init`（`new/empty_agg_init.c:11` `unknown type name 'empty_s'`）、`realworld`（`:32` `array type has incomplete element type 'int32_t[]'`）、`typedef_multi`（`:29` `unknown type name 'B'`） |
| **值错/崩但编译通过**（最危险的一档） | 0 | **8**：`signed_load`（rc 18 vs 0）、`unary_promote`（1 vs 0）、`vla_param`（1 vs 0）、`vla_multi`（233 vs 0）、`const_builtin`（5 vs 42）、`const_usual_conv`（31 vs 42）、`paren_string_init`（2 vs 42）、`c99_pp`（同 rc、内容不同） |

这张表就是「能不能删」的量化答案：旧后端在**自己的门禁**上是 100 %（这就是 `c99test` 今天绿的原因），新后端在**同一把尺子**上只有 59 %，而且其中 12 条不是「报个错」而是**静默给出错误结果或产物编不过**。所以 `--emit-c` 换默认不能只等语法面补齐，必须先清掉这 12 条语义缺陷（门槛 1 之前的一道更硬的门槛）。

**新后端产物带告警/带错的 21 条，按成因聚成三类**（样本，`gcc -std=c99 -pedantic -Wall -Wextra -Werror -O1 -c`）：

1. **类型保真度丢失**（发射出「能编但有告警/值错」的 C）：
   - `addr_of_global`：`new/addr_of_global.c:64` `initialization of 'struct ops *' from incompatible pointer type 'int32_t *'`——指针目标类型被磨平；
   - `arith_conv`：`new/arith_conv.c:27` `comparison of integer expressions of different signedness`——有/无符号信息丢了；
   - `vla_param`：`new/vla_param.c:76` `sizeof` on array parameter——数组形参退化成指针后长度信息丢了；
   - `is_constexpr`：`new/is_constexpr.c:24` `invalid application of 'sizeof' to a void type`。
2. **头文件可见性**（发射的 include 集不够 / 没带 feature 宏）：`host_headers`：`new/host_headers.c:9` `unknown type name 'ssize_t'`；`strnlen`：`new/strnlen.c:16` 隐式声明（要 `_POSIX_C_SOURCE`）。
3. **真 codegen 错误**：`typedef_multi`：`new/typedef_multi.c:29` `unknown type name 'B'`（多声明符 typedef 的第二个声明符看不到前一个）；`realworld`：`new/realworld.c:32` `array type has incomplete element type 'int32_t[]'`（二维数组形参发射成 `int32_t a[2][]`，这不是告警，是**连 `-w` 都编不过**的硬错误）。

**更严重的是「值错而不知」的 8 条**（`-w` 松口径下编译通过、运行结果与 native 不符，均实测复核；下表给 4 条带 stdout 差异的，另 4 条 `vla_multi`（rc 233 vs 0）、`const_builtin`（rc 5 vs 42）、`const_usual_conv`（rc 31 vs 42）、`paren_string_init`（rc 2 vs 42）是直接崩/退错码）：

| 用例 | native | 新后端 |
|---|---|---|
| `signed_load`（文件头明说「三个后端必须逐字节一致」） | `globals -3 -2 -1 255 65535 4294967295` | `globals -3 -2 -1 **4294967295** 65535 4294967295`——int8/int16 槽**零扩展**而不是符号扩展 |
| `unary_promote`（C99 6.5.3.3p2） | `unary ok=1 bad=0 -1 -1 200` | `unary ok=0 bad=1 -1 -1 **-56**`——一元 `+` 没做整型提升 |
| `vla_param`（6.7.5.3p7） | `vla_param ok=1 bad=0 sum=15 sum2c=25` | `vla_param ok=0 **bad=2** sum=16 sum2c=22` |
| `c99_pp`（6.10 预处理器边角） | `version=2.7 branch=ok c99=1 charc=1` | `version=**2** branch=ok c99=**0** charc=1`——浮点宏常量与 `__STDC_VERSION__` 判定错 |

`signed_load` 这一条尤其要写进 CHANGELOG：旧后端**修过一模一样的坑**（`c6c/src/c99.c6:322-334` 的注释「有符号窄类型必须走符号扩展的载入助手（c6_ld1s/2s/4s），不能一律零扩：`int i = -1` 的槽里躺的是 0xFFFFFFFF，零扩读出来就是 4294967295」），新后端在同一个用例上把坑又踩了一遍。删旧后端 = 把这条已知修复的语义契约交给一个刚回归它的实现。

已确认的新后端**语法/语义缺口**（跑 `c6c99 --emit-c99 --single-c` over `c6c/tests/c/*.c`，74 rc0 / 36 rc≠0；其中 6 条本来就是 `native-only.txt` 的内联汇编与 `__thread`，**可比集内失败 30 条**）。按缺口聚类，每条给一个源码位置：

| 缺口 | 报错阶段 | 证据 |
|---|---|---|
| 指定初始化器的**区间** `[0 ... 9] = v` | parse（`解析器没认出这个构造`） | `c6c/tests/c/init_bound.c:10`、`range_string_ptr.c:10`、`range_desig_expr.c:22` |
| **嵌套**指定初始化 `[2][1] = 9` / `.c[0] = 1` / `.u.f = 2.0f` | parse | `c99_init.c:54`、`union_designated_nested.c:5`、`union_init.c:23` |
| `va_arg(ap, T)` | parse | `varargs.c:22`、`kernel_builtins.c:20` |
| `typedef double _Complex` / `unsigned __int128` | parse | `complex.c:11`、`u128_compound.c:2`、`u128_union_halves.c:2` |
| 函数 typedef 声明符 `typedef int (dist_fn)(unsigned, unsigned)` | parse | `func_typedef_param.c:11` |
| 数组指针声明符 `int (*p)[4]` | parse | `global_addr.c:43` |
| `__attribute__((aligned(...)))` 挂在 struct 尾 | parse | `elvis_op.c:22` |
| `__attribute__((cleanup(...)))` 出现在 `for` 初始化 | parse | `cleanup_attr.c:49` |
| `int x[const 4]`（限定数组形参） | parse | `qualifier_types.c:18` |
| `L"..."` 宽字符串 | parse | `widecharlit.c:10` |
| 三字符组 `??=` | parse | `trigraph.c:6` |
| `__builtin_offsetof(struct T, node[2])` | parse | `kernel_init.c:35` |
| 宏展开产物（`D(push)` 之类） | parse | `pragma_macro_arg.c:11` |
| `typeof` 及带限定符的 `typeof` | emit（`发射失败：有 N 处未支持构造`） | `typeof_func`、`typeof_qualifier` |
| packed/aligned 的 `sizeof` | emit | `packed_size`（6 处） |
| 数组→切片退化的非简单形态 | emit | `generic_array_decay`（6 处）、`glob_addr_paren`、`packed_size` |
| 内联汇编 / `__asm__` 桩 | emit | `invlpg`、`ltr_clflush`、`mmio_readasm`、`btc_bitops`、`cmpxchg16b`、`xadd_btsimm`、`xchg_matching`（后 5 条 + `tls_atomic` 已在 `native-only.txt`，不计入门禁） |

**门槛建议**（满足即允许删旧后端，按最小成本排序）：

0. **先清 12 条「静默错」的语义缺陷**（比语法缺口更硬的门槛）——**已完成（2026-12-15）**：8 条值错/崩（`signed_load`、`unary_promote`、`vla_param`、`vla_multi`、`const_builtin`、`const_usual_conv`、`paren_string_init`、`c99_pp`）+ 4 条产物编不过（`c99-semantics`、`empty_agg_init`、`realworld`、`typedef_multi`）全部修掉，`signed_load` 的 int8/int16 槽改回符号扩展载入（与旧后端 `c6c/src/c99.c6:322-334` 那条历史修复同口径）。同尺子下发射成功 60→73，值错档计数归零。**门槛 1 的判据不变**：`c99-diff.sh` 换成新后端后仍要求 `不一致 == 0`（即 103/103，不是 73）。
1. **纯 C 子集必须 100%**：上表 parse 段的 13 类是「c6c 早就会、新前端还看不懂」的语法——它们不是 c6 扩展，是 C99 本体，**没有理由不齐**。判据脚本化：把 `c6c/tests/c99-diff.sh` 的后端开关切到新后端（已由 `C6_EMIT_BACKEND=ast` 参数化，见阶段 F 进度表）后，要求**可比集 103 条全部进入判定且 `不一致 == 0`**。
   - **计数口径更正（原写「`跳过 == 7`」是错的）**：`c99-diff.sh:29-37` 计算可比集时**已经排除** `native-only.txt` 的 6 条（两个分支都 `continue` 掉、连 `跳过` 都不计），所以「6 + 1 = 7」把两个层次混在了一起。脚本现状是正确的一侧：`跳过` 只计 compile-only 那 **1** 条（`builtin_memcpy`）。判定就是 `不一致 == 0`，不要拿 `跳过` 凑数。
   - **进度（2026-12-15 实测）**：解析层那批合入后，可比集已从 **73/103 → 92/103 一致**（发射 95/110、严格零告警 72）。剩 11 条：2 条危险类（`complex` rc 0≠3、`is_constexpr` rc 42≠9）+ 9 条显式发射失败（`cleanup_attr`、`generic_array_decay`、`glob_addr_paren`、`packed_size`、`ternary_npc`、`typeof_func`、`typeof_qualifier` + `invlpg`/`ltr_clflush`）。
   - **`invlpg`/`ltr_clflush` 不得进 out-of-scope 清单**（原门槛 4 曾把它们算作「旧后端也不行」）：三向对拍实测 native 与旧后端产物**行为一致**（`invlpg` 两边 `rc=0 out=ok=7`；`ltr_clflush` 两边 `out=ok=9`），只是旧后端过的方式是**把用户 `__asm__` 整段丢弃**，新后端是 `em_todo("AS_ASM")` 显式报错退出。按本文件自己定的登记口径——「旧后端能过 ⇒ 是新后端真缺口 ⇒ 不许登记」——它们属补齐 asm 发射的账，靠登记绕过去等于把两条真红藏起来。
2. **诊断必须先能定位**：措辞按 2026-12-15 的出口盘点更正——CLI 侧 `report_todos`
   （`examples/c6c99.c6:119-143`）**已经逐条打印 `MSG @ 行号` 到 stderr**，不是只报总数
   （早先记的「只报总数、`examples/c6c99.c6:1113`」已过时一半）。真正缺的是**文件名与列**：
   `c6c/src/emitc.c6` 的 **91 处** `em_todo` 出口里 **0 处带 file、0 处带 col**，且只有
   **83 处的行号可靠**——4 处传 `self->line`（`3626`/`3734`/`3869`/`7089`，那是输出缓冲游标，
   遇 `\n` 自增、声明边界重置，**不是源码行，位置会漂**）、3 处传条件值（可能落 0）、
   1 处硬编码 0（`5619`）。节点侧不缺料：`EmitC` 已有 `file/col` 字段、AST 节点全带 `line+col`
   （`c6-ast-c99-design.md:143` 的要求已满足），改动集中在 `em_todo` 一个函数 + **95** 个第 3 参
   （早先记的 91 是 C-B `2ff5ccf` 之前的数，那批净增 4 条 `_Generic`/choose_expr 出口）。
   否则线上一旦有用户程序落到未支持分支，没人知道是哪一行。**完成标准三条**：
   `em_todo` 带 `file:line:col`、CLI 逐条打印、**零处 `self->line`/硬 0**。
   这条是硬门槛（排期见 `c99-emitc-parity.md` 的批次 N1），成本最低、收益最大，
   且对 100 条绿条产物**零风险**——TODO 只写在失败路径的缓冲里。
3. **c6 扩展的未支持清单要显式化**：把 `docs/reference/c99-backend.md:219-224` 的「仍未支持」搬进 `c6c/tests/c99-out-of-scope.txt` 同格式的清单，让「不支持」是**登记过的**，不是测试红的。
4. **`__thread`/内联汇编/`async` 这笔账要重算——原文有两条记错了（2026-12-15 我在合入树上复验）**：
   - **`async` 更正（两层）**：原写「`--emit-c` 遇到 async body 直接 rc=1」是**错的**——
     旧后端有完整的协程/任务发射路径（`c99.c6:184-188` 那张 `s___c6_co_*` 入口表就是它的痕迹）。
     ⚠ **但我第一次拿错了凭据文件**：上面那条 `examples/stdasync.c6`（rc=0、2,012,665 B、
     「25 check(s), 0 failure(s)」）**不能证明 async 关键字**——那份示例里
     **一个 `async` 都没有**（只有注释命中），它 import `std.core.task` 走的是 task API。
     真凭据换成 `tests/async.c6`（`async int add(int a, int b)`）：
     `./c6c/build/c6c -I . --emit-c -o $TMP/async.c tests/async.c6` → **rc=0、1,458,836 B、
     产物 `__c6_co_` 命中 421 处**（native 侧 rc=0 跑通）；新后端
     `c6c99 -I . --emit-c99 --single-c` → **rc=1 显式失败**，
     `未支持构造: AE_AWAIT` ×9 + `未支持构造: async function` ×11。
     ⇒ 结论不变但换了证据：async 属旧后端**已做对**、新后端**还没做**（归批次 6），
     且新后端是**响亮失败**不是静默，不进 out-of-scope。
     教训写给下一个引用这条的人：**拿语料当某构造的凭据前先 grep 那个关键字**，
     同族文件名（`stdasync*`）极易张冠李戴。
     `docs/design/c6c-async-state-machine-design.md:357-358` 那句「只在 native x64 实现」需按此复核。
   - **内联汇编更正**：丢弃点精确在 **`c99.c6:695` 的 `case IR_COMMENT:`**（该分支无差别把 IR 节点
     发成 `/* %u */` 注释）。上游 `parse_asm.c6` 已把整条 asm 正确落成带 `AX_MARK` 的节点，native 路
     与文本/LVM 路（`asmout.c6:261`）都会发——**只有 `--emit-c` 这条 C99 路不分 `AX_MARK`**。
     所以准确说法不是「旧后端做不到汇编」，而是「**旧后端做都不做、且不报错**」：实测旧产物里
     `__asm__` 恒 13 处全是 rt 跳板、用户 asm 0 处，`invlpg` 字样 3 处全是函数名。
  - ~~真正仍属「旧后端也做不到」的只剩 **`__thread`**~~ —— **这条也错了，2026-12-16 实测推翻**：
    `tls_atomic.c` 三向对拍 native **rc=33**、旧后端 `--emit-c` 产物（1,203,835 B）`cc -w -O1`
    编译过且**运行 rc=33**、旧 `--emit-llvm` 路同样 rc=33；把 `tls_atomic` 摘出豁免后整轮
    legacy 尺子是 **`104 / 0 / 1`**（monitor 在自己树逐条复现）。新后端则是 **rc=1 无产物**，
    四处 `解析器没认出这个构造`——根因只在 **std/analysis 前端不认识 `__thread`/`_Atomic`**
    （`lex.c6`/`parse.c6` 各 0 命中），不是基址注册、不是初始化落地、不是链接可见性
    （三者均已排除：把已过严格口径的产物手工改成 `static __thread` 形状，宿主 cc 全包了）。
    修复约 **16–26 行、运行时 0 行**，规格见 `c99-emitc-parity.md` 批次 16（E-1）。
    旧后端唯一的 TLS 死角是 `-emit-header`（`c6c/src/header.c6:1386-1387` 硬拒，因为它的 TLS 是
    手写 `%fs` 影像而非 ELF TLS）——**切到新后端在这块不倒退**（新后端发宿主真 TLS）。
  - **结论：三类挡箭牌全部撤销**——`async` 记错（旧后端能做对）、asm 是静默丢弃（不是做不到）、
    `__thread` 旧后端实测能过。删旧后端时**一类都不许再拿来当「旧后端也不行」**；
    这三条恰恰都是新后端必须补齐的账（asm 已落地=批次 11，`__thread`+`_Atomic`=批次 16）。
5. **性能不回退**：`c99perf` 的 `size_ratio_max=8` / `cc_ms_max=2000`（`c6c/bench/c99-thresholds.json`）已经在挡旧形态，切默认后要求这两条继续绿；同时注意 `emit_ms_max=1000` 量的是 `c6c99` 进程耗时，搬进 c6c 之后这个数会包含 c6c 自身启动成本（`c6c/bench/bench.py` 的编译耗时口径，`C6CCheck.cmake:294-303`），阈值可能要重标。另外旧产物是 1.2 MB 级、新产物是 KB 级，`cc_ms` 会**大幅下降**——阈值要重标而不是照抄（旧后端实测单文件 `arith_conv` = 1,210,815 B、`struct_return` = 1,228,994 B）。

## 7. 回滚方案与提交切分

### 7.1 建议的提交顺序（每段都能单独 revert）

| # | 提交 | 内容 | revert 后果 |
|---|---|---|---|
| C1 | `refactor(c6c): 把数据段内部重定位表从 c99.c6 抽成共享模块` | `c99.c6:38-68` → 新文件；改 `obj.c6`/`llvm.c6`/`parse_stmt.c6` 引用名。**产物一字节不变** | 纯改名/搬家，`selfhost` fixpoint 与 `c99test`/`llvmtest`/`objcheck` 全绿即证明等价；坏了一个 revert 干净 |
| C2 | `feat(c6c): --emit-c 支持 C6C_EMITC_IMPL 选路（legacy\|ctu\|ast）` | 只加派发表达式，默认 `legacy`。附一条新回归：三种取值下 `--emit-c` 都能出 `.c` | 默认行为不变，revert 无感 |
| C3 | `feat(c6c): --emit-c 默认切到新后端，旧路保留 --emit-c-legacy` | **同提交**改 5 个脚本（§2.6 全表）+ `main.c6:2236` 诊断文本 + `out-flag.sh:40`；`c99-diff.sh` 的宿主编译从 `-w -O1` 收紧；CHANGELOG「未发布」段落笔 | 这是唯一有行为变化的一段；回滚 = 单 revert C3，`--emit-c-legacy` 仍在，旧代码可继续验证 |
| C4 | `chore(c6c): 移除 c6c99 独立程序与 C6_C99 转交` | 删 `cmake/C6CCheck.cmake:127-154`、`C6CInstall.cmake:55-57`、`main.c6:1914-1973`+`:1996`；`examples/c6c99.c6` 的 CLI 逻辑并进 `main.c6`；三个脚本（`c99-cli.sh:19`、`c99-ext.sh:17`、`c99-perf.sh:16`）不再注入 `C6C99` | 回滚 = revert C4，回到「c6c 里有两条入口 + 一个伴随二进制」的 C3 状态 |
| C5 | `refactor(c6c)!: 删除 c6c/src/c99.c6 与旧 IR→C 发射路径` | 删 `c99.c6` 全文、`c6c.c6:48` include、§6.4 表格里 5 个文件的全部调用点、`--emit-c-legacy` | 回滚 = revert C5；此后 C1 的共享表成为唯一残留（正确状态） |
| C6 | `docs: C99 后端文档合一，钉死 tcc 形态与 c6c 形态的指纹归属` | §4.2 与 §5.3 全表；`c6c/docs/jit/plan.md:10` 与 `wasm32-locals.md` 的作废标注；`docs/README.md:64,71` 状态行 | 纯文档 |

要点：**C1 必须先于 C5**（共享表不搬家，删文件就断 native `.o` 与 LLVM）；**C3 必须先于 C4**（先证明默认能换，再取消独立程序）；**C3 里的脚本改动不能拆到 C4**（否则出现「默认新后端 + 脚本按旧产物断言」的红窗口）。每段的最小验收：`cmake --build build --target c6c` + 单独跑被改的那条脚本 + `cmake --build build --target selfhost`（证明 C1/C5 没碰自举）——**不要**每段都跑 `-L c6c` 全套。

### 7.2 出问题时的退回粒度

- 只影响某条门禁：`git revert <C3>`（默认切回旧后端），旧代码还在（C5 未跑），零损失。
- 旧代码已删（C5 之后）：先 `git revert <C5>` 把 976 行 + 5 个文件的调用点一次拉回；因为 C1 把共享表搬走了，revert C5 不会重新引入 `C99_RLOFF` 的重复定义——这是 C1 单列一段的主要收益。
- 想保住「无独立程序」这条承诺但后端有 bug：不要 revert C4，改为在 `main.c6` 的 `--emit-c` 派发到 ctu 路（§6.3 第 1 步），因为 ctu 代码始终在树里（`c6c/src/ctu.c6`，未删）。这是设计好的第二落点。

## 8. 最大的三个坑

1. **`C99_RLOFF`/`C99_NRL` 是共享基础设施，不是旧后端私产。** 它定义在 `c6c/src/c99.c6:38-41`，被 native `.o` 写入（`c6c/src/obj.c6:1173,1537-1563`）和 LLVM 后端（`c6c/src/llvm.c6:1117,1137-1142`）消费，由 `c6c/src/parse_stmt.c6:124,129` 在**所有**后端下填充。按「删掉一个后端文件」的直觉直接 `git rm c6c/src/c99.c6`，会连坏 `objcheck`（11 项）、`llvmtest`、以及 `tests/c/range_string_ptr.c` 这类「数据段内部指针」用例（该文件正是往数据里写 `"wide"` 的场景）。→ 必须先做 C1。
2. **`--emit-c99` 今天不是 c6c 的一个 mode，是 `parse_args` 之前的 fork/exec。** 派发点在 `c6c/src/main.c6:1996`（紧跟 `--ub` 的 `:1994`），意味着 `--emit-c99` 与 `-test`/`-run`/`-c`/`--emit-llvm`/`--target=wasm32`/`-emit-header` 的**所有互斥判定（`main.c6:1467,1485,1521,1544`）现在一条都不生效**——参数被原样丢给 `c6c99`。把 `--emit-c` 换成它之后，`test-flag.sh:215`、`emit-header.sh:294`、`out-flag.sh:71` 这些断言的性质从「检查文本后端互斥」变成「检查转交前是否混进了不该有的旗子」，必须重新设计（要么在 c6c 里先做模式校验再转交，要么让 `c6c99` 自己拒收——见 `examples/c6c99.c6:882-952` 的选项解析，它目前只认自己的选项，会拿 `不认识的选项 %s` 退 2，但文本不是 c6c 那套）。
3. **`-o 目录` 语义在两条路上已经不一致，而 `out-flag.sh` 只钉了旧的那一种。** c6c 侧：目录不存在 → 退 2 且不创建（`main.c6:2220-2223`，`out-flag.sh:56-68,89-97` 守着）；新后端：目录不存在 → `mkdir -p`，建不了才退 2（`examples/c6c99.c6:1275-1290`，`docs/reference/c99-backend.md:169-170`）。另外新后端有 `module a.b;` 时会输出 `<dir>/a/b.c`（不是 basename），所以 `out-flag.sh:79` 的 `want="$WORK/outdir/hello.c"` 只在「输入是 `hello.c6` 且无 module」时成立。换默认前必须选一个口径并写进 `docs/reference/cli.md`，否则脚本会绿、用户会被惊到。
