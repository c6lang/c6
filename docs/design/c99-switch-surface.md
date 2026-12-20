# 切默认操作面与批次切分（阶段 F 的施工图）

> 状态：**取证已完成、口径已拍板；B-b 已把批 1 的绝大部分做掉**。基线 HEAD `15b0b7a`（locator 接线已合入）。**2026-12-19 收官现役账见 §11（上文日期段保留历史原样）。**
> 来源：sub-083 只读取证报告 + monitor 逐条自己复核（复核记录见文末 §9）。
> 本文件取代 `c99-stage-f-plan.md` 里「切默认 ≈100 行」那句估计——**那句是错的**，错在漏了驱动层。
> **⚠ 2026-12-17 更新**：B-b（`96ff4fa`）已把批 1 的绝大部分做掉（见 §0b），**批 1 并入批 2**。

## 0. 一句话结论

`--emit-c` 换宿主在 **CLI 层真的一行**（`main.c6:1122 c99_set_mode()` 是全仓唯一调用点），
但**切默认 ≠ 那一行**：新后端目前只是**发射器进了 c6c 进程**（`std/analysis/emitc.c6` 已桥、
`c6c/src/stdemitc.c6` 只有 290 行且 `grep fopen|c6rt|mkdir|MAX_IMP` 除一处读文件外**零命中**），
而**驱动层整体还留在独立程序里**（`examples/c6c99.c6`，1824 行：import 闭包、`write_file`、
`c6rt` 落盘、`mkdir_p`、输出布局、六个旗子）。⇒ **真实工量 = 批 1 驱动移植，不是改路由。**

## 0b. ⚠ 2026-12-17 更新：B-b 已把批 1 的绝大部分做掉

**B-b（`96ff4fa`）+ locator 接线（`15b0b7a`）之后，`c6c/src/stdemitc.c6` 已从 290 行涨到 1555 行**，
批 1 原计划搬的东西**大部分已就位**（我逐项 `grep -c` 实测）：

| 批 1 原计划 | 现状 | 命中数 |
|---|---|---|
| import 闭包（`imp_discover`/`imp_walk`/`imp_parse_one`/`imp_mod_rel`/`imp_inc_cap`/`mod_name_of`） | **已搬** | 7 处 |
| `write_file` | **已搬** | 1 |
| `c6rt` 落盘 | **已搬** | 1 |
| 输出布局（单文件模式） | **已搬** | 3 |
| `--c99-runtime=MODE` | **已搬** | 6 |
| `--no-bounds` | **已搬** | 3 |
| `-test` / `-test-filter` | **已搬** | 8 |
| `mkdir_p` | **未搬** | 0（但 U4 拍沿用 basename 拍平，**不需要**） |
| `--check` / `--dump-ast` | **明确不接**（退 2，合理边界） | — |
| `-o 目录` 逐文件模式 | **明确不接**（退 2；U4 拍沿用 basename，**不需要**） | — |
| **locator 反查** | **已接**（`15b0b7a`，坐标 20/20 与独立 c6c99 逐条相同） | 3 处 `emitc_set_locator` |

⇒ **批 1 已被 B-b 完成，不再需要单独一批**。剩下的就是**批 2 扳机**本身：
`main.c6:1122` 换入口 + IR 短路（`parse_core.c6:39-43`、`llvm.c6:1319-1323`）+
`parse_data.c6:2859-2874` 开流改道 + `emit-backend.inc:32/58/59/60/70` 翻转 +
`C6CCheck.cmake:42-57` 同步 + `-test` 语义决定 + §4 那条子目录断言。

**批次切分修正**：原「批 0 → 批 1 → 批 2 → …」改为「批 0（已完成 `1cc6569`）→ **批 2 扳机 ⛓** → 批 3 换锚 ⛓ → …」，
批 1 不再单列（已被 B-b 完成）。

## 1. 拍板（monitor 决定，工人在此口径下干活，不要再自行判断）

| # | 问题 | 决定 | 理由 |
|---|---|---|---|
| U1 | 切默认的语义 | **(A) `--emit-c` 保留旗子、换实现** | 用户已锁「AST 后端最终替换旧 c99 后端」；(B) 加 `--emit-c=new` 会多留一条过渡 CLI，与「源码小」相反；(C) 切默认与拆除同笔，红点无法归因 |
| U1b | `EM_C99` 位复用还是新开 `EM_C99AST` | **复用 `EM_C99`**，但批 2 **同批短路 IR 路**（`parse_core.c6:39-43`、`llvm.c6:1319-1323`），13 处消费者里 IR 专属的那批在批 4 清 | 新开一位要把 13 处逐条重判一遍，而那 13 处里 6 处随旧后端一起删——先删再判更省 |
| U2 | 四个移植期脚手架（`--lex-dump`/`--ast-dump`/`--pp-dump`/`--parse-dump`）何时摘 | **本阶段全留**，推迟到旧后端删完、`c99.c6` 已不存在之后另批处置 | 它们是「进程内 vs 独立程序」交叉验证的现成工具；现在摘等于自断 oracle |
| U2b | `stdemitc.c6` 是脚手架还是本体 | **本体**——`c6c.c6:117-119` 那句「切默认之后连本行带 `src/stdemitc.c6` 一起摘」是**错的**，批 2 必须改掉；同类过期拆除条件共 **6 个文件**（见 §5d 清单） | 接线完成后它就是新后端的宿主 |
| U3 | 进程内要不要保留 `--single-c` | **给 `c6c` 新增 `--single-c`**，`--emit-c` 默认仍逐文件；尺子侧 `emit-backend.inc` 的 ast 腿写成 `--emit-c --single-c` | 尺子的 107 条可比集是在 `--single-c` 语义下量的，不设这个旗子就得改尺子——**改尺子来凑绿是禁区** |
| U4 | `-o <目录>` 的布局换不换 | **不换**：沿用 `c6c` 现有的 basename 拍平（`main.c6:1685-1706`），**同时补一条断言**——「输入在子目录 + 带 `module a.b;`」两种情形都要钉 | 已证两条路语义不同（`c6c99` 保留层级并按 module 改名），而 `out-flag.sh:88` 用的是浅路径**恰好同形、测不出分叉**；不补就是静默 ABI 变更 |
| U5 | `run.sh` 三后端比不比 stdout | **不比**（我复核：全文 `diff/cmp/md5` 零命中，只有 `ok` 行）⇒ **R3 成立**，语料必须自断言；切默认批要**加**跨腿 stdout 比对或明确接受这条盲区 | 与我账上早先「只比退出码」一致，现在是第二次确认 |
| U6 | `c99suite`（150 条语言层闸门）受不受影响 | **不受影响**（我复核：`c99-suite.sh` 里 `--emit-c` **0 命中**） | 它是语言层、不吃文本后端旗子 |
| U7 | `build.log` / `build3.log` / `c6c/bench/__pycache__/*.pyc` **被跟踪** | 归入批 7 出仓；**拆除批不许拿「全仓 0 命中」当判据**（它们单独贡献 14 hits / 3 files） | `git ls-files` 实测确系被跟踪；历史误提交 |
| U8 | `c6c.lock` | **本阶段不动**。单独一批：重生成 **+ 同批注册 `--locked` 门禁**（只重生成不加校验 = 把 29 个缺失文件再漏一遍） | CI 里 `c6c lock`/`--locked` **0 命中**（复核成立）；实测 82 行 / 31 条 vs `c6c/src/*.c6` 实际 **60 个** ⇒ 缺 **29** 条，且 `c99.c6` 还在表里 |

## 2. 账面被这份取证纠正的两处数字

- **拆除面比旧记录更大**：`c6c99` **371 hits / 47 files**（旧账 316/40）、`--emit-c99` **162/25**（旧 155/23）、
  `C6C99` **93/11**、`C6_C99` **29/9** 未变。增量主要来自 `b6bab11` 新建的 `stdemitc.c6` 与 `docs/design/c99-*.md`。
  ⇒ **排工必须用新数，别引用 `c99-legacy-removal.md` 里的旧计数。**
- **CI 形态的 `-L c6c` 是 100 条，不是 99 条**：`e730ed4` 把 `c6c-c99import` 注册进 `-L c6c`
  ⇒ ON 树 7→**8**、OFF+Makefiles = 8 + `regression-c6c.list` 生效行 **92**（我实测） = **100**。
  `-LE perf` 不掉任何一条（`c6c-bench`、`c6c-c99perf` 是 `perf`，`c6c-kernelvmlinux` 是 `linux-kernel`）。

## 3. 路由点全表（判定：删 / 改 / 留）

### 3a. 主干

| 位置 | 内容 | 判定 |
|---|---|---|
| `main.c6:1121-1122` | `--emit-c` → `c99_set_mode()`（**全仓唯一调用点**） | **改（唯一扳机）** |
| `c99.c6:41` | `c99_set_mode()` 纯转发 | **删**（随 `c99.c6`） |
| `emitmode.c6:48/50/60-61` | `EM_C99_ON` / 唯一 writer / 查询口 | **留** |
| `c99.c6:42` | `c99_mode()`，3 个调用点全在 `c99.c6` 内 | **删** |
| `parse_core.c6:39-43` | IR 管线派发口（新后端吃 AST，不吃 IR） | **改（批 2 ⛓）**——否则 **IR 产物与 AST 产物双写同一个 `out`** |
| `llvm.c6:1319-1323` | `if (emit_mode() & EM_C99) c99_emit_fn(...)` | **改（批 2 ⛓）** |
| `parse_data.c6:2859-2874` | 旧后端**唯一落盘开流点**（`C99_OUT` + `%s.fn` 暂存流） | **改**：新路两趟发到内存缓冲再一次写盘，**不需要 `.fn` 暂存文件** |
| `parse_data.c6:3100-3245` | 约 180 行旧后端收尾块 | **删（批 5 ⛓）** |
| `parse_data.c6:352-402` | **本文件自己的** `static c99_emit_data` 副本（不是 `c99.c6` 那份） | **删（批 5 ⛓）**——删时认文件，别以为只有一份 |
| `main.c6:240-242`、`:1940-1998`、`:2046-2047` | `--emit-c99` 帮助三行 / `c6c_run_c99()` 四候选 fork+execvp / 转交点 | **删（批 6 ⛓）** |

### 3b. ⚠ 我原清单漏掉的 13 处 `EM_C99` 消费者（真实工作面）

`git grep -n 'EM_C99' -- c6c/src/*` 共 31 命中，跨文件真判据 **13 条**：

| 位置 | 判定 | 备注 |
|---|---|---|
| `main.c6:1493`（`-run` 互斥） | **留** | 新后端也不产可执行体，拒得对 |
| `main.c6:1511`（`-test` 互斥） | **⚠ 改，最危险的一条** | 旧后端 `-test` 被拒，但 **`c6c99` 自己支持 `-test`**（`examples/c6c99.c6:106`）⇒ 切默认会让「`c6c --emit-c -test`」**凭空多出一项能力**，与「行为不变」口径冲突。批 2 要么保持拒（新路 `-test` 另开旗子），要么**同批**改 `test-flag.sh:227` |
| `main.c6:1547`（`--emit-header`） | **改文案** | 断言 `emit-header.sh:303` 靠 `$EMIT_FLAG_NAME` 拼，切默认后仍成立但错误文本要核 |
| `main.c6:1570`（wasm 互斥）、`:2382`（errbase 不建表）、`parse_data.c6:2519` | **留** | 新路同样成立 |
| `main.c6:2277`（`ext = ".c"`） | **⚠ 改** | 见 §4 命名口径分叉 |
| `parse_decl.c6:225`（`pa_bss_ok`） | **待定** | 「C99 路不能落 BSS」是 **IR 后端**的限制；照抄会白白削掉新后端收益 |
| `parse_expr.c6:2925/2996`、`parse_gc.c6:820`、`parse_gen.c6:681/694`、`parse_toplevel.c6:198/580-581/821` | **删（批 4）** | sret/agg-ret ABI、async 序言——新后端不吃 IR，切默认后这些分支变成**永真/永假死码** |

⇒ `emitmode.c6:11` 自称「旧 C99 后端被这样读了 13 处」与上表吻合：**当初收口只解决了「住哪」，没解决「谁还需要」。**

## 4. 隐藏的第二处语义分叉：`-o <目录>` 的命名（按 U4 处理）

- `main.c6:1685-1706`（`c6c_out_in_dir`）：**拍平成 basename**（`:1694-1695 if (slash) base = slash + 1;`）。
- `examples/c6c99.c6:113-115`：**保留层级 + 按 `module a.b` 改名**；`mkdir_p_wrap` 在驱动侧（`:457-464`），不在 `emitc.c6`。
- `emit-backend.inc:23` 已登记为「坑 3」，但 **`out-flag.sh:88` 只测浅路径 → 恰好同形、测不出分叉**。
- ⇒ 处置：沿用 basename（U4），**批 2 同批补一条子目录 + `module` 的断言**，否则这是一次静默 ABI 变更。

## 5. `emit-backend.inc`：source 面不动，取值面必改

五处 source（`c99-diff.sh:17`、`emit-header.sh:22`、`out-flag.sh:26`、`test-flag.sh:19`、
**`tests/unit/run.sh:30`（注意是仓库根 `tests/unit/`，`c6c/tests/unit/` 不存在）**）一个字都不改——这是当初收口的设计意图。
要改的是表里的取值：

| 位置 | 现状 | 切默认后 |
|---|---|---|
| `:32` | `C6_EMIT_BACKEND=${C6_EMIT_BACKEND:-legacy}` | **`:-ast`**（默认翻转；`C6CCheck.cmake:39` 早写了「阶段 F 只剩改这一处」） |
| `:43` | `C6C99=${C6C99:-$(dirname "$C6C")/c6c99}` | **批 2 暂留**（外部 oracle，见 §7 R1/R2），批 7 才删 |
| `:58` | `EMIT_PROG=$C6C99` | **`EMIT_PROG=$C6C`** ← 这就是「ast 腿其实调独立程序」的写点 |
| `:59` | `EMIT_FLAGS='--emit-c99 --single-c'` | `'--emit-c --single-c'`（按 U3） |
| `:60` | `EMIT_FLAG_NAME='--emit-c99'` | `'--emit-c'`（三个消费脚本靠它拼断言） |
| `:67` | `EMIT_READ_OOS=1` | **留 1**（语义换锚见 §6） |
| `:70` | `-o 给目录只适用于 -c / -S / --emit-c99 / --emit-llvm` | 与 `:55` 合流成同一句（`main.c6:2288` 本来就写 `--emit-c`） |
| `:46-75` | `case legacy) ast) *)` 双分支 | 退化成单层赋值 |

⚠ **`legacy` 分支绝不能留成静默兼容路径**：批 2 摘掉 `main.c6:1122` 后，
`C6_EMIT_BACKEND=legacy` 会走新后端却**自称 legacy**，`c99-diff.sh:20-21` 的标注行立刻变成假信息
⇒ 要么 `case` 里直接 `exit 2` 报错，要么同批删。

`C6CCheck.cmake` 侧同步（批 2 ⛓）：`:43` help 串里 `ast=c6c99 --emit-c99 --single-c` 已过期、
`:46-53` 的 `_c6c_emit_deps` 不再挂 `c6c99`、`:52` 注释作废。

## 6. 两张豁免表怎么换锚才算不作弊

**先纠正一处前提**：`c99-out-of-scope.txt` **两张表的现役生效行都是 0 条**（第一张表原先唯一那条数字键
`00046` 已随 native 匿名聚合修复转正并摘行；第二张表（文本后端能力账）文件内自述也是 0 条）。
⇒ 换锚问题在第二张表，而它当前是**空集**——最干净，也意味着**切默认后新后端所有的红会直接砸在门禁上，没有任何缓冲**。

现锚（`:36-39`）：*旧后端在同一把尺子上也过不了 ⇒ 才许写生效行；旧后端能过 ⇒ 新后端真缺口 ⇒ 只许写注释、红着*。
**这个锚的左端在批 5 之后消失** ⇒ 口径当场失效。换成的新锚只能是**不依赖被删对象**的事实：

1. **native 能过而新后端过不了**（这就是 `c99-diff.sh` 自己的判据：native vs 文本后端 stdout+rc）；
2. **C 标准条文**（`:3-4` 的「100% 兼容 C99」口径与 `c11`/`c23` 标签）；
3. **批次归属**（`:42-43` 要求指向 `c99-emitc-parity.md` 的补齐顺序）。

三条硬纪律：
- **不许**把 `cleanup_attr` 从注释挪进生效行凑绿。换锚后按新口径 1 它仍是「native 能过、新后端过不了」⇒ **继续红**。
- 于是有**硬时序**：`c99-diff.sh:120-123` 只要 `bad != 0` 就 `exit 1` ⇒ **切默认当天 `c99test` 必红**。
  要么**先补齐 C-C 再切**，要么批 2 明确接受该条已知红——**用登记豁免消音就是 `:48` 禁止的「给门禁静音」**。
- `:29-33` 记分板（`104/0/1` 那组）**全部作废**：右侧数字是 **`c6c99 --emit-c99 --single-c`** 跑的，
  不是「`c6c --emit-c` 进程内 AST」跑的 ⇒ **必须重测再改数字**（批 0）。
- `native-only.txt` 5 条（`:9-13`）锚点是「文本后端做不到」，且 `c99-out-of-scope.txt:51-53` 记着
  这 5 条在**两个分支里都整条排除、连跳过都不计** ⇒ 切默认**不会自动改变计数**，
  但 `:41` 记着旧后端对 `invlpg`/`ltr_clflush` 是**靠丢弃用户 asm 蒙对**的反向账 ⇒
  **切默认那天必须逐条重测**：新路也只能丢 asm ⇒ 原样保留、只重写 `:4-7` 锚点注释；
  新路直接编不过 ⇒ **不能留在本表**，改按新锚 1 进第二张表红着。
  **绝对不许**为了少改这 5 行把 `EMIT_READ_OOS` 改回 0。

## 7. 自证循环风险（切默认那天真正要防的东西）

- **R1（会缓解，但新增一条隐性同源）**：今天 `native`(IR 前端) vs `legacy`(`c99.c6`，**同一 IR 前端**)
  ⇒ **今天已是半自证**；切默认后 native(c6c 前端) vs AST(`std/analysis/parse` 另一套前端) ⇒ **交叉更强**。
  **但**两条腿从此**同进程、同二进制、同 argv**：`main.c6` 的 CLI/`-o` 一旦错，两边一起错，
  而 `out-flag.sh`/`test-flag.sh`/`emit-header.sh` 全在断言这个 ⇒ **三条门禁从「测后端」退化成「测 CLI 自己」**。
  **补法**：批 2 把 `c99-cli.sh` 的断言集**参数化**，让同一份 CLI 断言在**独立程序**与**进程内**两条路上**各跑一遍**；
  `c6c99` 在批 7 之前不删，正是为了保住这个交叉。
- **R2（传递性自证）**：`C6CCheck.cmake:187` 用 **`c6c` 编 `c6c99`** ⇒ `c6c` codegen 有缺陷时，
  `c6c99` 的行为会被读成「新后端本来就这样」。
  **补法**：加一条**与 c6c 无关**的参照——用**宿主 `cc`** 编一份 `c6c99`（现成先例：`ctutest` 拿宿主 cc 当 oracle），
  门禁判据「`cc` 版 与 进程内 `--emit-c` 产物逐字节 diff=0」。
  `stdemitc.c6:108-109` 已写了这条判据的**注释原型**——**把它从注释升级成真门禁**，别让它停在注释里。
- **R3（已确认成立，见 U5）**：`run.sh` 只比退出码 ⇒ 三后端「结果相同」的设计初衷**并未被执行**。
- **R4 ★**：`c6c-c99import` 是**唯一进 CTest `-L c6c` 的新后端用例，而它只测独立程序**
  （`C6CCheck.cmake:363-366` 注入 `C6C99=${C6C_C99}`）⇒ 切默认后 CI 会出现
  「**测着已删的东西、不测新落地的东西**」。**批 6 必须同批改指 `c6c --emit-c`。**
- **R5**：删 `c6c99` = 拆掉唯一的异构 oracle ⇒ **R2 的宿主-cc 参照必须在批 7 之前建好进门禁**，顺序不能反。
- **R6**：`pkgcheck`/`check-install` 不会自证，但别顺手把 `C6Install.cmake:42` 的
  `if(C6_INSTALL_C6C OR NOT C6_ENABLE_TCC)` 改掉——否则 OFF flavour 下清单可能变空，
  退化成「bin/ 必须为空」（`:98-103` 的空清单 FATAL 会拦，但没必要去撞）。
- **R7（明确排除）**：OFF 树那 92 条**不是**自证循环——`tests/regression.sh` 里 `--emit-c` **0 命中**，
  它们是 native 直出可执行体的语料，与文本后端**零交集**。
  ⇒ 「数字大 = 覆盖广」是错觉：**切默认的真实门禁影响面只有 5 条 target + 1 条 CTest 用例。**

## 8. 批次切分（⛓ = 必须同一笔）

| 批 | 内容 | 为什么这么切 |
|---|---|---|
| **0** | 换锚前置取证（零改动）：进程内路跑 107 条出**新记分板**；三向对拍（native / `c6c99` / 进程内）定性 `native-only.txt` 5 条 | **已完成 `1cc6569`**（含拆表决策：C99 侧清空、LLVM 侧新建 `native-only-llvm.txt`） |
| ~~**1 ⛓**~~ | ~~**驱动层移植**~~ | **已被 B-b（`96ff4fa`）+ locator 接线（`15b0b7a`）完成**，见 §0b。import 闭包 / `write_file` / `c6rt` / 输出布局 / `--c99-runtime` / `--no-bounds` / `-test` 全搬了；`mkdir_p` 与 `-o 目录` 逐文件模式按 U4 不需要；`--check`/`--dump-ast` 明确不接（退 2） |
| **2 ⛓** | **扳机**：`main.c6:1122` 换入口 + `parse_core.c6:39-43`/`llvm.c6:1319-1323` 短路 IR + `parse_data.c6:2859-2874` 开流改道 + `emit-backend.inc:32/58/59/60/70` 翻转 + `C6CCheck.cmake:42-57` 同步 + `-test` 语义决定 + §4 那条子目录断言 | 任一单独落地都会让五条门禁各红一次，或**双写产物** |
| **3 ⛓** | **两张表换锚**（与批 2 **同批或紧随，不可先于批 2**）：口径改写成不依赖被删对象 + 数字按批 0 重测 + C-C 那条先补齐或明确接受已知红 | 不换锚就是拿静音凑绿。**⚠ 实测追加的硬约束（2026-12-18）**：main（HEAD）的 CI 默认分支是 **legacy**（`C6CCheck.cmake:46` 接受 空/legacy/ast），而拆表后 legacy 尺子**必红 5 条**（那 5 条 asm 豁免解除后，legacy 丢 asm 的假绿暴露为 stdout 不一致）。⇒ **批 3 若先于批 2 提交，main 的 CI 会红**；必须等批 2 把 legacy 关掉（`exit 2`）之后才能落批 3。批 2 又被 4 条 AST 类型推断缺口（agg_try/bf16/fallible_types/fstring_enum）挡着 ⇒ **批 2 + 批 3 + 4 条修复必须作为同一波一起落** |
| 4 | 拆 IR 侧死码（§3b 那 6+ 处 `EM_C99` 判据） | **已完成 `3d81f56`**：只删 `parse_data.c6` 的 `pa_finish` 旧 C99 写盘收尾 **143 行**（0 新增），`EM_C99` 38→37；`parse_core.c6:39`、`parse_data.c6:2859`、`llvm.c6:1322` 与 `parse_toplevel.c6` 4 处共 **7 处**因 `-fsyntax-only` 可达性存疑而保守保留。113 份产物零差异，native/LLVM 未受影响 |
| **5 ⛓** | **删旧后端本体** | **已完成 `7e97c5b`**：删 `c99.c6` 942 行、`c99_emit_data()` 55 行、include 与现役注释；113 份产物零差异，unit 87/0/0、CTest 8/8、daily 5/5，fixpoint 4,790,160。`stdemitc.c6:15` 历史注释归批 7 |
| **6 ⛓** | **拆转交链 + 测试迁移 + 安装面**：`main.c6` 的 `c6c_run_c99`/argv 转交；`C6CCheck.cmake` 的 c6c99 target 与 CLI/ext/import/perf 注入；`C6CInstall.cmake`、`C6Install.cmake`、`pkgcheck.sh` 的 want **与 ok 文案**、`C6CheckInstall.cmake`；所有相关 CTest 改指 `c6c --emit-c` | **⚠ 2026-12-18 盘点追加**：`c99-cli/ext/import/perf/inproc` 仍直接执行独立 `c6c99`，且覆盖 `-test`、`--check`、`--dump-ast`、逐文件目录输出；只删 target/脚本会红，删测试凑绿禁止。先做只读迁移取证，保留每条有效覆盖；`-o 目录` 继续按 U4 的 c6c basename 语义改断言，`-test`「保持拒」仅是批 2 切默认口径，最终删除独立程序前须另作明确决定。安装面仍须同批改，否则 configure/install 校验红 |
| 7 | 收尾：`std/analysis/*.c6` 与 `examples/c6c99.c6` 处置（+ `c6c.cmake:58-63` 依赖修补）、6 处过期拆除条件注释、`c6c lock` 重生成 **+ `--locked` 门禁**、`build.log`/`build3.log`/`*.pyc` 出仓、文档五处重写 | 无功能影响，放最后 |

**已核实为充分的两道闸（不必再跑反证）**：`0c160d6` 的断言是**双向精确集合相等**
（`C6Install.cmake:114-121` 用**相对路径** glob、`:133-139` 少装 → missing、`:140-156` 多装 → extra、
`:158-162` FATAL），且 cmake 侧（`-P` 看暂存树）与 `pkgcheck.sh:77-81`（shell 看真安装树）**两道防线独立**
⇒ 只改清单不改 install、只改 install 不改清单、只改一处清单，三种作弊**都会红**。

## 8b. 批 6 拍板与细分（2026-12-18，sub-097/098 取证后）

**总原则：删的是独立程序与转交机制，不删语言/CLI 覆盖。** 6a/6b 完成时 c99-cli/ext/import 仍须 **139/61/38**；6c 只许删 3 条转交专属断言，目标是 **136/61/38**。任何其他计数下降都必须当作覆盖损失，不许写成「自然减少」。

### 6a：c6c 能力承接（**已完成 `9dad320`**，独立 c6c99 暂留作对照）

落地结果：public `--emit-c` 默认真实 per-file，`--single-c` 合并；shared sidecar、跨 TU peers、冲突预检、临时文件+rename 原子写均已接入；public single+test/filter 与真实 std AST `--dump-ast`/`--check` 已承接。独立新鲜验收：out-flag **25/0**（相对/绝对 C6C 均过，失败注入 exit 1）、test-flag **26/0**、cli/ext/import **139/61/38**、113/130 对拍零差异、CTest 8/8、daily 5/5、perf 12/12，fixpoint **4,806,096**。

1. **真实逐文件模式**：修正批 2 后 public main 无条件追加 `--single-c` 的过渡行为，恢复 U3 原意：`--emit-c` 默认逐文件，`--single-c` 才合并。逐文件必须保留 import peers、跨 TU 声明收集、同名输出冲突预检与失败原子性；**禁止用循环调用 single-file 冒充**。shared runtime 必须继续生成对应 sidecar；inline/none 语义不变。
2. **输出语义**：`-o <已存在目录>` 沿用 U4 的 **basename 拍平**，并反钉 `src/foo.c`、`a/b.c` 等层级路径不存在；**不新增自动 mkdir**，迁移测试先建目录。无 `-o` 时，逐文件按输入 basename 写 `<name>.c`，`--single-c` 保持 `a.c`；同名冲突必须 rc2 且不写半截产物。
3. **`-test` 开放给 public AST 单文件路**：这是删除独立程序后为保留 runner 覆盖所作的新决定，**取代批 2 的临时「保持拒」**。main 转发 `O.test/O.test_filter`；filter-only 同样开启 test mode；逐文件 + test 仍明确 rc2。`test-flag.sh` 同批改成新的分层判据，不能一边开放一边留旧互斥断言。
4. **真实 `--dump-ast` / `--check`**：由 std parser/AST 驱动承接原语义：合法输入 rc0、非法输入 rc1、诊断含真源位置、check 不写 C 文件。**不得拿 native 前端的 `--ast-dump` 或 `-fsyntax-only` 冒充**（实测非法源仍 rc0/诊断格式不同）。现有四个移植期 `--lex/ast/pp/parse-dump` 脚手架不动，留批 7。
5. 6a 验收除全链外，必须有：多输入逐文件跨 TU 运行、shared sidecar、同名冲突、test PASS/FAIL/filter、真实 dump/check 负例；113 份单文件产物与 c6c99 仍逐字节相同。

### 6b：测试迁移（**已完成 `703d88b`**，c6c99 仅剩 3 条转交测试使用）

独立验收结果：cli/ext/import **139/61/38**；inproc 单侧自证 **130 成功 + 2 指定失败 + 4 路由 + 20 golden 坐标**；`run.sh` **121/0/0**；perf 两模式 **12/12** 且阈值文件零 diff；unit **87/0/0**、CTest c6c **8/8**、daily **5/5**，fixpoint **4,806,096**。除 cli §8 的 3 条转交测试外，ext/import/perf/inproc 已不再执行独立 c6c99。

- `c99-cli.sh` 139 条、`c99-ext.sh` 61 条、`c99-import.sh` 38 条逐组迁到 public `c6c --emit-c [--single-c]`；A 直接换命令，B 只按 basename 改路径，D 用 6a 的真实能力，E 的 3 条转交测试在 6c 才删。
- `c99-inproc.sh` 删除独立 oracle 对拍前，先改成**单侧自证**：固定 **113 份 C + 17 份 examples = 130 份成功**、**2 份指定失败**，断言产物非空/预期诊断/无半截文件；坐标固定为 sub-097 实测的 **20 条 golden 多重集合**，继续反钉 `(buf)` 与缓冲坐标。`--emit-c` 对 `--emit-c-ast` 自 cmp 不算新增覆盖。
- `c99-perf.sh`/`c99perf.py` 迁移 single 与真正 per-file 两种模式，**12/12 bench 与阈值不放宽**；perf 虽不在默认 8 条 CTest 中，仍必须实测。
- `emit-backend.inc` 的 ast 腿继续是 `$C6C --emit-c --single-c`，不得借迁移改尺子口径。

### 6c：转交、构建、安装拆除（**已完成 `0686515`**）

独立验收通过并已合并：默认构建不再生成或注册 `c6c99`，`--emit-c99` 按未知选项 rc2；cli/ext/import **136/61/38**，inproc **130 成功 + 2 指定失败 + 4 路由 + 20 golden 坐标**，unit **87/0/0**、AST **112/0/1**、LLVM **107/0**、out-flag **25/0**、test-flag **26/0**、perf **12/12**、ON 主门禁 **8/8**、daily **5/5**。OFF 回归另为 **100/100**（主门禁 8 + 92 回归），两种注册口径不得混报。安装与 TGZ/DEB/RPM 均精确为 `c6/c6c/stdub` 三名字、两产物，c6==c6c；临时多装 c6c99 的 manifest 反例仍 rc1 并点名。fixpoint **4,802,960**。

- 删 `main.c6` 的 `--emit-c99` help、`c6c_run_c99()` 与 argv 派发；保留 `C6C_SELF_DIR`、`C6C_ARGV0`、stdub/native 共用 fork/exec 设施。
- 删 `C6CCheck.cmake` 的 c6c99 target 与 4 个 DEPENDS，保留 c99cli/ext/import/perf target 名及聚合关系；删 cli §8 的 **3 条**转交断言与 inproc 的转交钉。
- 安装面同批改：no-tcc bin 从 **4 名字/3 产物**变为 **3 名字 `{c6,c6c,stdub}` / 2 产物**；`c6` 与 `c6c` 仍是同一二进制的两个名字。`C6CInstall.cmake`、`C6Install.cmake`、`C6CheckInstall.cmake`、`C6Packaging.cmake` 注释、`pkgcheck.sh` want/ok 文案缺一不可。
- `examples/c6c99.c6` 源码在 6c 可暂留但不得再由构建/安装引用，批 7 才处置；`c6c.lock` 本阶段仍不动。
- 验收必须含 stage/check-install/pkgcheck 与 TGZ（工具允许时 DEB/RPM）内容精确集合，以及「多装 c6c99 仍红」的反例。GitHub Release 仍是 **7 资产**：删除的是包内 bin，不是包/矩阵/校验和。

**文件所有权串行**：6a（`main.c6`/`stdemitc.c6`/必要 CLI 测试）→ 6b（五个测试脚本 + perf Python）→ 6c（`main.c6` + CMake/安装 + 转交专属测试）。这些文件不得无协调并行。

## 8c. 批 7 收尾定案（全部完成，阶段 F 冻结）

- **7a 脚手架与现役注释（已完成 `4d80c89`）**：删除 `--lex-dump`、`--ast-dump`、`--pp-dump`、`--parse-dump` 的 help/dispatch 及四个桥中的 dumper 实现（明确块约 **1,522 行**）；四个宿主 C 桥保留，因为现役 std AST 后端仍使用其中的类型、arena、parser、pp/locator 与 parse ring。public 真 `--dump-ast`/`--check` 与内部 `--emit-c-ast` 不动。
- **旧 CLI 别名同批删**：`--emit-c99-single` 不再作为 public `--single-c` 的兼容别名；public 与 stdemitc 内层都按未知选项 rc2 拒绝。合并入口统一为 `--single-c`。7a 为 public 外层和内层各加定向拒绝断言，防止只删外层后由 stdemitc 静默收下。
- **7b 示例与垃圾（已完成 `2881101`）**：删除无构建/安装/测试依赖的 `examples/c6c99.c6`（**1,925 行**）；删除 `git ls-files` 确认的 13 个根目录日志/C 残渣/空文件与 tracked pyc，补精准 ignore。`out/` 的 1,573 个 tracked 文件另立治理批，不混入。
- **7c lock 与门禁（已完成 `6a78dac`）**：所有 `.c6` 改完后用 `c6c lock` 重生成真实闭包（6c+7a 快照为 **62 条**），不得手工凑数；三个独立入口与 `std/analysis/ub.c6` 不属于此闭包。升级 `pm-tests.sh` 现有单项钉，在 TMP 镜像同时验 `build --locked` 正例 rc0、缺 `src/pm.c6` 一条后 rc2 且报「不符」。
- **7d 现行文档与 CHANGELOG（已完成 `a6b8b13`）**：README/CLI/C99 后端/安装布局与发版 skill 改为 public `--emit-c`、默认 per-file、`--single-c`、真 dump/check；安装 bin 为 `{c6,c6c,stdub}` 三名字/两产物。`stdub` 是独立 UB 检查器；不得写成「交付只有一个可执行文件」。历史设计文档与旧 CHANGELOG 段不做全仓替换。
- **依赖顺序**：必须先等 6c 合并，再按 **7a → 7b → 7c → 7d**。lock 含 main/stdemitc hash，不能提前生成；7d 不改 `.c6`，不会使 7c 失效。每批独立验收。

7a 独立验收已合并 `4d80c89`：19 文件 **+213 / −1,997**（四个 dumper 明确块 1,557 行，另含专属宏与过期注释）；四旧 flag 与 `--emit-c99-single` 外层/内层均 rc2 未知选项零产物，真 `--dump-ast`/`--check` 正反例、per-file 与 single 严格编译、cli/ext/import **136/61/38**、inproc **130+2+4+20**、unit **87/0/0**、AST **112/0/1**、LLVM **107/0**、perf **12/12**、CTest **8/8**、daily **5/5**，fixpoint **4,735,248**。

7b 独立验收已合并 `2881101`：15 文件 **+5 / −59,612**（14 deletion + `.gitignore` 5 条精准规则），`examples/*.c6` **115→114**；三份 boot 证据日志经 `git check-ignore` 验证不被根锚 `/*.log` 误伤，构建/测试对 example 零引用，C99 **136/61/38**、run **121/0/0**、CTest **8/8**、daily **5/5**。

7c 独立验收已合并 `6a78dac`：lock 实测 **62 = 56 c6c/src + 6 std/analysis**，删陈旧 `src/c99.c6`，三个独立入口与 `ub.c6` 未被手工塞入；pm-tests/pmtest **88/0**，手工正例 rc0、只删 `src/pm.c6` 一行反例 rc2+「不符」，C99 **136/61/38**、inproc **130+2+4+20**、unit **87/0/0**、CTest **8/8**、daily **5/5**，fixpoint **4,735,248**。

7d 独立验收已合并 `a6b8b13`：仅 9 个文档 **+212/−144**；CHANGELOG 唯一变更为 0.8.0 段头后插入 **34 行**，段头 U+2014 字节复核，0.7.0 及更早逐字节相同；`c99-stage-f-plan.md` 仅文首 +2 行历史提示。CLI 实测 public `--emit-c99`/`--emit-c99-single`、内层 `--emit-c99-single`、四旧 dump flag 均 rc2 零产物；真 dump/check、per-file/single/缺目录语义、build、CTest **8/8** 与 daily **5/5** 全过；现行文档完成账与 §8b/§8c 全 MATCH，未出现「交付只有一个可执行文件」。

- **7e 内层旧别名封口（已完成 `ee66b40`）**：7d 实测发现内部 `--emit-c-ast --emit-c99` 仍被当同义模式收下并写 C（rc0），虽非独立程序转交、也不影响 7d 文档真实性，但与「旧 C99 CLI 清干净」口径不齐。现 stdemitc 内层也把 `--emit-c99` 按未知选项 rc2 拒绝并加回归钉；`c6c.lock` 同批用 `c6c lock` 重生成，pm `--locked` 正/反门禁保持 88/0。阶段 F 到此冻结。

7e 独立验收已合并 `ee66b40`（生产者 `f6fd50c`）：仅 `stdemitc.c6`、`c99-inproc.sh`、`c6c.lock` 三文件；public/内层 `--emit-c99`、`--emit-c99-single` 四路均 rc2 未知选项零产物，内层/public single 与 per-file 正向探针保持 rc0。lock 在干净镜像真实重生成并与交付逐字节相同，仍 **62 = 56 c6c/src + 6 std/analysis**，正例 rc0、删 `src/pm.c6` 一行反例 rc2。C99 **136/61/38**、inproc **130+2+4+20**、run **121/0/0**、unit **87/0/0**、pm/pmtest **88/0**、AST **112/0/1**、LLVM **107/0**、perf **12/12**、CTest **8/8**、daily **5/5**，fixpoint **4,735,136**。

- **7f 发版 CI 兼容补丁（新增，主 CI `50211968806` 取证）**：版本提交 `214ae0f` 推 main 后，wasm32 job 的 GCC **15.2.0** 将既有 `em_tag_def_find` 中 `want == AD_ENUM ? d->items : d->fields` 的 `AstEnumItem *` / `AstField *` 条件表达式指针类型不匹配作为 error 拒绝；其余 job 全绿，未打 tag。小批只允许改 `std/analysis/emitc.c6` 这一条语句为无歧义且逐语义等价的判断，并用真实生成器重生成 `c6c.lock`。必须复现该诊断消失、全链与 selfhost 复核；若 fixpoint 字节数改变，立即报告，因为已推送的版本提交正文记录 **4,735,136**，不得悄悄留下过期 Release 正文。7f 独立验收合并、推 main 且新 SHA 的整个 CI run 全绿后，才允许在新 HEAD 打附注 tag。

7f 独立验收已合并 `429a633`（生产者 `21d1f83`）：仅 `std/analysis/emitc.c6` 与 `c6c/c6c.lock` 两文件；源码只把两个条件臂分别 cast 为 `void *`，保留原三目结构，lock 由真实 `c6c lock` 重生成，emitc 条目 **512838/3b6b157d**，总数仍 **62 = 56 c6c/src + 6 std/analysis**，重生成前后 SHA-256 均为 `ef77328c167e8d88dd3b947c7029f14df9b1a0c93b850efcd8f1687a143a37ba`，`build --locked` rc0。构建日志中 emitc.c6:12316 原诊断消失；C99 **136/61/38**、inproc **130+2+4+20**、run **121/0/0**、unit **87/0/0**、pm/pmtest **88/0**、perf **12/12**、AST **112/0/1**、LLVM **107/0/1**、CTest **8/8**、daily **5/5**；public/内层四个旧旗子均 rc2 未知选项零产物，public per-file/single-c 正探针分别生成 **789/916** 字节。selfhost `c6c2 == c6c3`，仍为 **4,735,136** 字节，两者 SHA-256 均为 `cd6135c31e64690d4a36295f82fac1db07898cda4bddfb835448c99eff0a4fc1`，故版本提交正文无需改数。首次验收曾发现改动误落 monitor 树而拒绝；清理错位后在指定生产者树对同一最终 diff 重新全链验收，未追加代码变更。本机非 GCC 15，最终兼容性仍以新 main CI 为准。

- **7g 发布阻塞修复（tag run `50224192986` 取证）**：tag workflow 的 `Full regression matrix` 114 条中 113 过、仅 `stdtest` 红，唯一非零为 `std/analysis/emitc.c6` 39 test 中 1 failure；`publish release` 被 skip，**当前没有 Release**。sub-128 只读取证在 fe01292 上连续两次 ctest（rc8）与两次直接 `-test`（rc1）稳定复现同一失败：第 5 块「二期：tuple/defer/err/f-string 降级与 runtime flags」的 `catch 降级缺失`（emitc.c6:14386-14387）。根因是 cd12148 按 native 语义删除正常 catch 收尾的 `c6_catch_fallthrough()` abort 调用，却漏改此处旧断言（该断言由 dc65e98 引入）；实际发射仍有 `c6_err_take()`，与 7f 的 tag 指针 cast 无关、非 flaky。修复只允许一行：保留 `c6_err_take()` 必须存在，把第二个 `!strstr(out, "c6_catch_fallthrough()")` 改为正断言该调用**不存在**，不改 catch 发射实现；`c6c/c6c.lock` 用真实 `c6c lock` 重生成。独立验收须含定向「二期」1/0、emitc 39/0、stdtest 绿、完整 `ctest -L regression` 114/114、C99/c6c/unit/AST/LLVM 全链、lock 与 `build --locked`、selfhost `c6c2 == c6c3` 且仍为 **4,735,136** 字节（版本提交正文已写死此数，若变则停下重评）。合并后先推 main 盯新 run 全绿，再把已存在的附注 `v0.8.0` 移到新顶点并重跑整个 tag workflow；Release 标题、正文、7 资产与 SHA256SUMS 最终硬验。

7g 独立验收已合并 `530f333`（生产者提交 `056dea4`，sub-130 ACCEPT）：仅 `std/analysis/emitc.c6` 与 `c6c/c6c.lock` 两文件 **+2/−2**，emitc 只删第二个 `!`，lock 由真实生成器重生成（emitc 条目 **512837/60c74b3e**，总 SHA-256 `f7bf15c139bdf4c0b81b4990c11d6a5e8c2f8742108581d53d732faf2292ac48`，仍 **62 = 56 + 6**）。验收含**反向复现**：临时还原旧断言回到 39/1，恢复后 diff 与交付逐字节一致，证明该断言非恒真。定向「二期」1/0、emitc 39/0、stdtest 绿；完整回归 `-L regression -LE aux` **114/114**（不加 `-LE aux` 为 119/119，含 5 个 aux）；C99 **136/61/38**、inproc **130+2+4+20**、run **121/0/0**、unit **87/0/0**、CTest c6c **8/8**、daily **5/5**；public/内层旧旗子均 rc2 零产物。selfhost `c6c2 == c6c3`，仍 **4,735,136** 字节、SHA-256 `cd6135c31e64690d4a36295f82fac1db07898cda4bddfb835448c99eff0a4fc1`，版本提交正文无需改数；`214ae0f` 仍为祖先、精确主题计数 1、正文非空。验收另记录一条**基线既有**噪音：冷构建 `./build/c6c build --locked` 自覆盖时 stderr 有 `c6c: 无法写出 build/c6c`（ETXTBSY）而 rc 仍 0，非本次引入、不影响上述门禁，留作另案，不扩大本次发布范围。

## 9. monitor 复核记录（不采信工人自报的部分，逐条）

- `tests/unit/run.sh:60-120` 内 `diff|cmp|md5` **0 命中**（只有 `ok` 行）⇒ U5 定案。
- `c6c/tests/c99-suite.sh` 里 `--emit-c` **0 命中** ⇒ U6 定案。
- `git ls-files` 确认 `build.log`、`build3.log`、`c6c/bench/__pycache__/c99perf.cpython-312.pyc` **被跟踪** ⇒ U7。
- `git grep -c`：**371/47**、**162/25**、**29/9** 与工人一字不差 ⇒ 旧账作废。
- `grep -cE '^[a-z0-9][a-z0-9-]*$' c6c/tests/regression-c6c.list` = **92** ⇒ CI 形态 100 条（我旧账 99 过期）。
- 安装面六处行号我逐条 `grep -n` 命中：`C6Install.cmake:43`、`C6CheckInstall.cmake:69`、
  `pkgcheck.sh:71` 与 `:78`。

## 10. 尚未回答（要用户拍板，不许我代拍）

1. **`--emit-c` 换宿主后要不要顺带获得 `-test` 能力**（`c6c99` 有、旧 `c6c --emit-c` 拒）——
   这决定批 2 是「保持拒」还是「开新路 + 同批改 `test-flag.sh:227`」。**默认口径：保持拒**（不新增能力，
   避免把「换实现」与「加功能」混在一笔里）。
2. `examples/c6c99.c6`：已于 §8c 按用户「不留独立发射器」定案删除；其异构 oracle 职责已由 6b 的单侧固定语料、诊断与 golden 坐标断言承接，不再保留第二份 CLI。

## 11. 2026-12-19 收官现役账（sub-33 收尾 + c99c6 全语料门禁）

- **清理落地**：sub-33 的 4 个文件（`c6c/src/main.c6`、`c6c/src/stdemitc.c6`、`std/analysis/pp.c6`、`std/analysis/emitc.c6`）收口并保留；`emitc.c6` 补齐 40 处未初始化局部 `= { 0 }`，emitc 模块 test 46/0、stdtest 401/0、`c6c selftest` rc0（类型表 20026 types / 桶 32768 / arena 3.03 MB；IR 55 op / 24 B；`c6c-self` 5202956 B / 18291 symbols；sub-016 合并树 + 本轮 8MB 栈修复）。
- **门禁刷新**：`c99cli` **136/0**、`c99ext` **62/0**（闭包五形状转正 + `typeof(expr)` 负例）、`c99import` **38/0**、`c99inproc` **132 成功 + 0 指定失败 + 4 路由钉 + stdasync5**（经 `ctest-c6c` 的 `tests/run.sh` 实际执行，0 未支持坐标）。上文 6b/7e 的 61/ext、130+2、golden20 等是历史账，保留原样。
- **新门禁 c99c6**：`c6c/tests/c99-c6.sh` + CMake target `c99c6`，接入 `fast` / `check-all-c6c` / CTest `c6c-c99c6`。用 public `c6c --emit-c --single-c` 覆盖 tests/ 111 份语料（tests 51、c6ext 3、exit 4、abi 7、c99 6、errors 正常 40）+ 3 个 `EXPECT-C99` 片段（4 行）+ 普通 EXPECT 未覆写 316 行/315 片段 + `examples/freestanding_{fstr,go,noos}.c6` 3 份无 main + `_start` 宿主运行示例（fstr rc0/4 行 stdout、go `-pthread` 并发 rc0、noos rc132 SIGILL 且 stdout 空、rc139 直接红），严格 `-std=c99 -pedantic -Wall -Wextra -Werror -pthread`；正常路径要求发射 stderr 为空 + 严格编译 + 运行对齐。整合后实测 **432 通过 / 0 失败（23 s）**。输出钉死账：EXPECT-C99 3/0；普通 EXPECT 共 321 行/40 文件，其中 4 行/3 片段被 EXPECT-C99 覆写，未覆写 317 行/316 片段；其中 NATIVE-ONLY 1 行/1 片段（`gc_cycle_cross_tu:cycle_cross`）显式 skip，余下 **316 行/315 片段逐片段 `-D<frag>` 发射并核对（要求非零退出 + 无产物 + stderr 命中 EXPECT 全文）全过 315/0**，不再有未核对的 blind 账；public `--emit-c` 的 `-D<片段>` 模式走 native 兼容预检（英文口径），无 `-D` 常规发射保留 C99 后端扩展语义；`tests/c99/generic.c6` 的 `// OUTPUT 7` 已对齐实测/native（sub-011；统一走 OUTPUT 匹配并另验 native rc/stdout 逐字节一致）；`gc_cycle_cross_tu` 正常路径按 run-tests 口径带同名 tu。
- **lock**：`c6c/c6c.lock` 用 `c6c lock` 重生成，**62 条**（56 c6c/src + 6 std/analysis；sub-015 五项边界整合、sub-016 合入 sub-014 自举、sub-1 发射器堆分配修复与本轮 x64 栈槽复用/`@f` 托管对象修复后均重生成，条目随源更新）；合并树条目 emitc `981549/db43061d`、pp `131358/caa09ded`、main `128644/60c782a8`、stdemitc `94956/eb195548`、diag `2591/5c68e16a`、obj `90678/d5f2a8a8`、parse_tmpl `113636/f95c76fc`、type `37122/fef9ea9a` 等与当前源一致，本轮更新 ir `41552/ea9ca70d`、parse_stmt `73693/aadeb337`、parse_types `103478/6f75face`、x64 `132580/c0a85f24`；lock SHA-256 `6f58ab995ef9d3a712e2bf4d05bf8180dcaf96223354d970856978d3a987641c`；`build --locked` rc0，失配反例 rc2「不符」（见单项验收）。
- **全量验收（sub-016 合并树实测）**：`fast` rc0，本机 **85,403 ms**（-j8 暖态，含 c99c6 23 s）：c99suite 150/0（超出口径 0，00046 转正）、tests2 117/10/8/9/0（144）、tests1 3/0/0/缺外部符号 1/跳过 7、ctest-c6c 前端回归 121/0/0 + c99inproc 132 成功/0 指定失败/4 路由钉/stdasync5、wasm32 15/0、llvm 107/0（跳过 1）、unitcheck 87/0/0、pmtest 88/0（含 `--locked` 正/反）、c99cli 136/0、c99ext 62/0、c99import 38/0、c99c6 432/0（23 s）等。`check-all-c6c` rc0，本机 **221,131 ms**（-j8 合并树；`/tmp/linux-6.12` 已备好，`kernelvmlinux` 默认阶段 B 实测 PASS：6 个 c6c .o 替换重链 + qemu `Linux version 6.12.0 ... #20`、Console、5 NET、VFS panic，验证日志 `/tmp/c6c-vmlinux-backup.2297958`；阶段 A 显式诊断沿用见 (7) 的 2781/89 i915 残余）：selfhost `c6c2 == c6c3`（5202956 B / 18291 symbols）、selfhost-opt O1/O2/O3 各自 fixpoint 相等、stdtest 401/0、diagtest 327/0（43 文件，逐字命中上游措辞 10 条）、c99test 112/0/跳过 1、test-c6c 前端 162/0、跑通 96/仅编译 7/0（第二 TU 17）、build-tcc tcc 946569 B / 4299 symbols 跑 tests2 118/8/18（144）、第三代 selfhost 编出 OK/抽查 4/坏 0、regression-c6c 92/0、c6c99selfhost 12/0（59 文件 4,138,030 B / manifest `b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656` / 门禁单跑 211.0 s）。`c99perf` 另跑：rc0 **12/12 PASS**（single + per-file，断言通过，18.5 s）。
- **文档**：`c99-backend.md` 把 `c99test` 现行口径改为 public `c6c ast vs native` 差分，补 `AD_TEST`/闭包五形状/未支持边沿与全语料门禁口径账；`c6-ast-c99-design.md`、`c99-emitc-parity.md`、`c99-legacy-removal.md`、`c99-in-c6c-port-plan.md`、`c6c-async-state-machine-design.md`、`c99-switch-surface.md` 加 2026-12-19 现状提示/收官账；`c6c/docs/acceptance.md` 更新 live 计数（std 401、diag 327、tests2 117/10/8/9/0、c99test 112/0/1、LLVM 107/0、pkg 13/13、fast/check-all 实测时长）与新增 c99c6 行；`cli.md` 同步 `c99test` 现行语义与 fast/check-all 依赖清单。历史日期段保留原样。
- **诊断兼容补齐（sub-009，2026-12-20）**：public `c6c --emit-c` 在 `-D<片段>` 聚焦模式下启用 native 兼容预检（`c6c/src/main.c6:c6c_compat_precheck`；英文诊断 `path:line: error: ...`，失败 rc!=0 且不写产物）；普通 EXPECT 未覆写 316 行/315 片段逐片段核对全过 315/0（余下 4 行/3 片段为 EXPECT-C99 覆写，NATIVE-ONLY 1 行/1 片段显式 skip）；无 `-D` 常规发射保留数组捕获/module-import 闭包等 C99 扩展语义。文档同步 `c99-backend.md`、`acceptance.md` §6、`cli.md`、`diagnostics.md`、`manual/errors.md` 与 CMake 注释。
- **5 项整合（sub-015，2026-12-20）**：sub-009 诊断兼容预检、sub-010 freestanding 宿主入口适配、sub-011 generic `OUTPUT 7` 对齐、sub-012 匿名聚合成员名进类型键（`c99suite` 00046 转正 150/0）、sub-013 Linux 6.12 vmlinux/qemu 阶段 B 真跑 + 空具名段 `SHT_NULL` 合并入 `sub/015-integrate`；lock 重生成 62 条、`build --locked` rc0；`fast` 370 s / `check-all-c6c` 275 s / `c99perf` 19 s 全 rc0；c99c6 432/0、c99suite 150/0、`kernelvmlinux` 阶段 B 整合树 PASS；自测 arena 3.03 MB、`c6c-self` 5266902 B / 18195 symbols。
- **sub-016 合并自举（2026-12-20）**：在 sub-015 五项边界之上合入 `sub/014-selfhost`（public C99 后端 `--split-c` 多文件自举、共享头 350,850 B + 58 分片 3,787,180 B = 59 文件 4,138,030 B、stage2/stage3 2,103,664 B sha `c112c391abe0940e620f4cd47e6c34bda3e7cde8f8533f81ae776be32992395d`、三阶段 manifest `b62b51ef8f13385a8311728a2621744068acc4caab2e9dbcf85d311794b0d656` 59/59 fixpoint、门禁 12/0、单跑 211.0 s、check-all-c6c 全量 221,131 ms 内复验 12/0 与 kernelvmlinux 阶段 B 真跑 PASS #20 / 日志 `/tmp/c6c-vmlinux-backup.2297958`）；lock 重生成 62 条（SHA-256 `0eaaaf805500fb852ed50c8145ae327dd0a2a0d4a6e8d80d0c9e2a5c6218cb4f`）、`build --locked` rc0；合并树 `fast` 85,403 ms / `check-all-c6c` 221,131 ms / `c99perf` 18.5 s 全 rc0；c99c6 432/0、c99suite 150/0（超出口径 0，00046 转正）、诊断 315/0 全覆盖、freestanding 3 例、generic `OUTPUT 7` 统一；自举 selfhost `c6c2==c6c3` 5311170 B / 18276 symbols、selftest 同尺寸 + 类型 20026/arena 3.03 MB/IR 55 op·24 B；阶段 A 2870 TU 的 2781/89 i915 残余沿用显式诊断账。
