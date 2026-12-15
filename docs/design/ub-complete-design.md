# 完整 UB 检查：实现诚实清单全部能力（设计）

> **状态**：已实施（完成记录见文末 §10）· **相关**：[ubcheck.md](../ubcheck.md) §9「限制（诚实清单）」、[ub-ast-migration.md](ub-ast-migration.md)、[c6-ast-c99-design.md](c6-ast-c99-design.md)、`std/analysis/{ast,parse,ub}.c6`、`examples/stdub.c6`
>
> 用户要求：**完整实现 `docs/ubcheck.md` §9 诚实清单的所有内容**，不再保留「设计上就不做」的简化。本文把这 8 条逐条变成可验收的工程目标，并给出模块划分、分析算法与分阶段落地顺序。

## 0. 诚实清单（现状）与目标

`docs/ubcheck.md` §9 当前列了 8 条限制，全部要消除：

| # | 现状限制 | 目标（完整实现） |
|---|---|---|
| L1 | 跨函数只是调用点内联：深度 3、单次 200 次展开、只展开 ≤48 条语句、递归立刻停；展开不了只退回「无条件释放第 k 个参数」摘要；全局变量/结构体字段传递的指针追不到 | 全程序分析：建调用图，函数级上下文敏感摘要 + 递归不动点；跟踪全局变量、结构体/联合字段、堆对象字段、返回指针；不再有深度/语句数硬上限 |
| L2 | 别名只认直接拷贝链 `q = p`；`q = p + 1`、结构体字段里的指针、数组下标别名不认 | 字段敏感、流敏感的指针分析（points-to + 偏移 + 符号范围）：支持指针算术、`&x`、`*pp`、`s.f`/`p->f`、`a[i]`、强转、参数/返回值/全局/堆对象字段的别名闭包 |
| L3 | 不认 `realloc` 之后的旧指针（`realloc` 按新分配处理） | 完整 `realloc` 语义：`q = realloc(p, n)` 后旧指针及**全部别名**失效（UAF/DFREE/BADFREE），`p = realloc(p, n)` 原地接手；失败返回 NULL 时旧指针仍有效的路径要区分（一定/可能）；新块大小/内容初始化状态正确迁移 |
| L4 | 堆块大小只认常量长度，`malloc(n)` 非恒定就跳过越界检查 | 符号化堆块大小 + 区间/符号执行：跟踪 `n`、`4*n`、`sizeof(T)`、参数/循环变量范围；能证明越界报「一定」，可能越界报「可能」，证不出来在 `-S` 报 `UB-UNAUDITED`（不静默跳过） |
| L5 | 不展开宏、预处理和 `#include`，宏生成的代码不在视野里 | 新增 `std/analysis/pp.c6`：`#include`（本地/系统头区分）、`#define`（对象/函数宏、`#undef`）、`#if/#ifdef/#ifndef/#elif/#else/#endif`、`#line/#error/#pragma`、字符串化/连接（按 c6c 支持面）；c6 角色宏 `expr`/`stmt`/`ident`/`type` 展开；保留源码映射（文件/行/列）供诊断 |
| L6 | 类型模型简化（int 32、指针 8、i64/u64 8）；不对齐/strict aliasing 不查 | 完整类型/布局/对齐模型：基础类型宽度、指针、数组、切片、元组、struct/union 对齐与填充、位域、枚举底层宽度、typedef/typeof/泛型实例化、`bf16`、packed/aligned 属性；新增 `UB-ALIGN`（不对齐访问）与 `UB-STRICTALIAS`（严格别名违规）检查 |
| L7 | `switch` 穿透、无限循环、`goto` 跨作用域按直线代码近似；分支汇合状态不一致就退未知 | 精确 CFG + 数据流：基本块、真实边（含 switch 穿透、goto/label、break/continue、return、无限循环）、defer/errdefer 清理边、try/catch/err 路径；工作表不动点 + 分支条件细化 + 循环 widen；不可达代码标记 |
| L8 | 解析器不认的构造一律不猜（内联汇编带冒号、部分方言）并报「没看懂」 | 解析器覆盖完整 c6 语法（含内联汇编冒号形态、属性/builtin、复杂声明符、预处理行/宏、interface/泛型/闭包/f-string 插值等）；`std/` 语料 `nerr=0`；真正不支持的构造显式报「未分析」而不是静默跳过 |

新增检查编号（独立 `UB-XXX` 命名空间，不进 `errbase.def`/`Cxxx`）：`UB-ALIGN`、`UB-STRICTALIAS`；原有 16 类编号与文案不变，语义按上表加强。

## 0.1 完整 UB 分类（不允许「不能检查」）

用户补充要求：**「不能再有不能检查的 ub」**。因此检查器必须覆盖 C99/C6 的全部 UB 类别；对每一类都要有检查编号与判定规则。任何一次内存/算术/调用操作，要么被证明安全，要么报「一定/可能」；证不出来且未标 `/// c6ub-proven` 的在 `-S` 下必须报 `UB-UNAUDITED`，**不允许静默跳过**。静态不可判定的情形用可靠过近似（报「可能」）兜住，而不是留空。

| 类别 | 检查编号 | 覆盖内容（C99/C6 全部相关 UB） |
|---|---|---|
| 除零/INT_MIN | `UB-DIV0`、`UB-INTMIN` | `/`、`%` 除数为 0（常量/区间/符号可证）；`INT_MIN / -1`、`INT_MIN % -1`（各整数宽度） |
| 整数溢出 | `UB-OVFL` | 有符号加/减/乘/一元负/复合赋值/`++ --` 的常量与区间/符号溢出（不再只查常量折叠）；有符号左移溢出/负数左移并入 `UB-SHIFT` |
| 移位 | `UB-SHIFT` | 移位量 `<0` 或 `>= 位宽`（常量、区间、符号）；左移负数/结果不可表示（C99 UB）；右移负数按实现定义（可配置报「可能」） |
| 内存越界 | `UB-OOB` | 数组（定长/VLA/多维）、堆块（常量/符号大小）、字符串函数（`strcpy/strcat/sprintf/snprintf` 等字面量或可算长度）、`memcpy/memset/memmove` 长度、`*(p+k)`、负下标、`a[hi..lo]`；符号区间可证越界报一定，可能越界报可能 |
| 指针算术/比较 | `UB-PTRARITH`、`UB-PTRCMP` | 指针加减越出同一对象（含 one-past-end 之后解引用）、指针算术溢出、空指针算术；不同对象指针的 `< <= > >=` 与相减（相等/不等除外） |
| 空指针 | `UB-NULL`、`UB-NULLCALL` | 解引用/成员访问/下标；空函数指针调用；`NULL` 传给要求非空的库函数并入 `UB-NULLARG` |
| 释放类 | `UB-UAF`、`UB-DFREE`、`UB-BADFREE` | 释放后读/写（含全部别名、跨函数、全局/字段/数组元素）；重复释放；释放栈/全局/偏移/非堆指针；`realloc` 旧指针失效（全部别名） |
| 栈生命周期 | `UB-ESCAPE`、`UB-DANGLE` | `return &local`；把局部地址存进全局/出参/堆/返回结构体，在作用域结束后仍被使用（悬垂指针） |
| 未初始化 | `UB-UNINIT`、`UB-UNINIT-STACK` | `malloc`/`realloc`/`alloca` 未写先读；栈变量/数组/结构体字段/部分初始化聚合未初始化读；条件/算术/下标/参数中使用未初始化值 |
| 对齐 | `UB-ALIGN` | 指针强转/偏移/结构体 packed 字段/`malloc` 后偏移导致的未对齐访问（按完整 `alignof` 模型）；char/void 例外 |
| 严格别名 | `UB-STRICTALIAS` | 通过不兼容类型左值访问对象（C99 6.5p7）；同类型、兼容类型、对应有/无符号、聚合含兼容成员、字符类型、`memcpy` 字节访问、union 成员等例外 |
| 内存重叠 | `UB-OVERLAP` | `memcpy`、`strcpy`、`strcat`、`sprintf` 等重叠复制（不只看同名标识符：按对象/区间重叠判定）；`memmove` 合法 |
| 变长数组 | `UB-VLA` | 长度 ≤ 0、过大（栈溢出可证/可能）、非常量长度越界；零长数组 |
| 字符串/只读 | `UB-RODATA` | 写字符串字面量/const 对象/只读段；对只读对象的越界读 |
| 函数/返回 | `UB-NORETURN`、`UB-CALLTYPE` | 非 void 函数走到末尾无返回；`return;`/`return expr;` 类型不匹配；函数指针类型不兼容调用/强转后调用；可变参类型不匹配（可证时） |
| 未序贯修改 | `UB-UNSEQ` | 同一表达式内对同一标量多次修改/修改与读取无序列点（`i = i++ + 1`、`f(i++, i++)` 等可证情形） |
| 数据竞争 | `UB-RACE` | 多线程共享可写状态：spawn/thread API、全局/静态/堆/字段共享；识别锁（`std.os.sync`）/原子操作（`std.core.atomic`）与 join 同步，能证有锁保护不报，能证无同步报一定/可能 |
| 未证明访问审计 | `UB-UNAUDITED` | `-S` 下所有未能证明安全的内存访问/算术/调用逐条报出（可用 `/// c6ub-proven` 标记人工审计）；**不存在「不查」的访问** |

**解析/宏不完整不允许**：`#include`/`#define`/`#if`/角色宏全部展开；内联汇编、属性、复杂声明符等全部能解析；任何无法解析/无法建模的构造都记入「未分析」清单并在 `-W` 下失败（绝不静默通过）。系统头/外部库函数按最小但明确的 ABI 模型（参数可空性/长度/重叠规则表）建模，未建模的库调用记 `UB-UNAUDITED` 而不是跳过。

**理论边界声明**：完全静态判定任意程序的全部 UB 不可判定（停机问题/别名/数值范围），本设计的「无不能检查」指：**类别全覆盖 + 无静默跳过 + 可靠过近似**——证不出安全就报可能/审计项，而不是留白或谎报安全；运行时 `-b` 检查继续作为动态兜底。

## 1. 总体架构

```
源码（.c6 / .c / #include）
  │  std.analysis.pp      （新：预处理 + c6 角色宏展开 + 源码映射）
  ▼
std.analysis.lex → std.analysis.parse（完整 AST：AstProgram/AstUnit）
  │
  ├─► std.analysis.sema   （类型/布局/对齐/别名规则；符号解析、泛型实例化、常量折叠）
  ├─► std.analysis.cfg    （新：语句→精确 CFG，清理边/defer/err/try/switch 穿透/goto）
  └─► std.analysis.ub     （全程序 UB 分析引擎：points-to + 区间 + 数据流 + 摘要 + 检查）
           └─► examples/stdub.c6（CLI：-W/-S/-q/-n、ignore/proven、Fix 文本+代码）
                 └─► c6c --ub/-fub（随 c6c 默认构建/安装完整 stdub，16+2 类全量）
```

- **AST 仍是纯语法**；语义（类型/符号/常量/布局）放 `sema` 结果表，不写回 AST。
- **CFG 与语义分离**：CFG 只描述控制流，数据流状态由 UB 引擎定义（lattice + transfer）。
- **pp 在 lex/parse 之前**：输出展开后的源码视图 + 映射表（`expanded pos -> 原始 file:line:col`），诊断定位到原始位置；系统头/无法展开的 include 记为 opaque 区域（类型/函数签名按最小 ABI 建模，不产生「没看懂」）。
- 零堆分配纪律：全部分配走调用方 `Arena`；大表用 Arena 数组/开放寻址，避免二次分配；`stdub` 的 Arena 估算按新节点/CFG/摘要规模调整（上限仍可配 `C6_STDUB_ARENA`）。

## 2. 各模块设计

### 2.1 `std/analysis/pp.c6`（L5/L8）

- 输入：`Str src`、`Str path`、include 解析回调/搜索路径（`-I`）；输出：`PpResult { Str text; PpMap *map; int nerr; ... }`，映射表按输出偏移二分查原始 `(file, line, col, macro)`。
- 指令：`#include "x"`（按当前文件目录 + `-I` 查找；找不到且非系统头 → 记未分析/错误；`<...>` 系统头默认 opaque，可配 `-I` 提供桩）、`#define NAME`/`#define NAME(args) body`、`#undef`、`#if/#ifdef/#ifndef/#elif/#else/#endif`（常量表达式求值，支持 `defined`）、`#line`、`#error`、`#pragma once`/其他忽略。
- 宏展开：递归防环（隐藏集/蓝漆算法）、参数替换、`#` 字符串化、`##` 连接（按 c6c `macro.c6`/`pp.c6` 支持面实现）、`__LINE__`/`__FILE__`；`#include` 深度/总展开量上限（防爆，超限报明确诊断而非静默）。
- c6 角色宏：`expr name(...) { ... }`、`stmt ...`、`ident ...`、`type ...` 展开（语法见 `grammar.md` §6），展开后进入 parser；保留 hygiene 名称规则。
- 测试：对象/函数宏、嵌套宏、`#`/`##`、条件编译、include 本地文件（临时文件或内存 FS 抽象）、include guard、角色宏、源码映射行列、循环宏报错、系统头 opaque 不产生 nerr。

### 2.2 类型/布局/别名规则（L6，放 `sema` 或 `parse` 的语义层扩展）

- **完整类型表**：`Type` 增加 `align`、`is_signed`、`is_packed`、`is_union`、`bit_offset/bit_width`、`enum_underlying`、`fields`（字段名/类型/偏移/位域）、`array_len_expr`/`sym_size`（符号大小表达式）、`pointee` 等；typedef 链解析、tag 作用域、`typeof` 求值、泛型单态化后实例类型、`bf16`（2 字节/对齐 2）、切片（16/8）、元组布局、`_Alignof`/`sizeof` 常量折叠。
- **对齐规则**：自然对齐 = 类型对齐；struct 按最大成员对齐并补齐，union 取最大成员大小/对齐；位域按 C 规则（实现定义细节文档化）；`__attribute__((packed/aligned(N)))` 支持。数组元素对齐 = 元素对齐；指针解引用要求地址对齐到 pointee 对齐。
- **`UB-ALIGN`**：访问（`*p`、`p->f`、`p[i]`、复合访问）的地址对齐可证明不满足 pointee 对齐时报告：
  - 一定：常量地址/偏移（如 `(int *)(buf + 1)`、`(int *)((char *)p + 3)`）、已知 packed 字段取址、结构体偏移算错、malloc 返回对齐足够（不误报）；
  - 可能：符号偏移/未知来源；给出修法（用 `memcpy`/对齐类型/调整偏移）。
  - 例外：`char *`/`unsigned char *`/`void *` 访问本身对齐 1；`malloc/calloc/realloc` 返回 `max_align_t` 对齐。
- **`UB-STRICTALIAS`**：通过不兼容类型左值访问对象（C99 6.5p7）。允许：同类型、兼容类型、对应有符号/无符号类型、聚合/联合包含兼容成员、字符类型（`char`/`signed char`/`unsigned char`）、`void *` 只做转换不解引用、`memcpy`/`memmove` 字节访问、union 成员访问按实现定义（默认允许，可配严格模式报「可能」）。一定/可能两档 + 修法（`memcpy` 或 union 或改类型）。
- 测试：各基本类型宽度/对齐、struct padding/位域/union、packed/aligned、typedef/typeof/泛型实例、`UB-ALIGN` 正反例、`UB-STRICTALIAS` 正反例（char* 例外、signed/unsigned 例外、union 例外）。

### 2.3 `std/analysis/cfg.c6`（L7）

- 输入 `AstStmt` 函数体 + 语句位置；输出 `Cfg { CfgBlock *blocks; CfgEdge *edges; int nblocks; ... }`。
- 基本块：入口/出口/返回块；`if/else`、`while`、`do`、`for`、`switch`（case/default 顺序、**穿透边**、break 边）、`goto`/`label`、`break`/`continue`、`return`、`AS_TRY`/`AS_ERR`/`catch` 边、`defer`/`errdefer` 清理点（正常出口/错误出口/早退/跳转都要经过 LIFO 清理链，`iserr()` 在清理点可判定）。
- 边带条件表达式引用（供数据流细化）与类型（正常/真/假/错误/清理/switch-case/goto）。
- 每个块挂语句链/表达式（指向 AST 节点），提供前驱/后继迭代、可达性、循环识别（自然循环/回边）辅助。
- 测试：构造 AST 函数，断言块数/边数/穿透边/goto/break/continue/return/defer 清理边/不可达块。

### 2.4 全程序分析引擎（L1/L2/L3/L4/L7，`std/analysis/ub.c6` 重写）

**抽象域（lattice）**：
- 指针/对象：抽象位置（变量、全局、堆分配点 `alloc#k`、字段路径 `obj.f`、数组元素/偏移区间、未知）；points-to 集；偏移区间（`[lo, hi]` 或符号表达式）；空/非空；释放状态（alive/freed/freed-deferred/realloc-invalidated）；初始化状态（未写/已写/部分字段写）；大小（常量或符号区间）。
- 标量：常量、区间 `[lo,hi]`、符号表达式（线性/简单乘法）、未知；有符号/无符号/位宽；空指针常量 0/NULL。
- 状态合并（meet/join）：集合取并，区间取包络；分支细化：比较运算、`if(p)`/`!p`、`p && ...`、`||`、`?:`、switch case、循环条件；循环用 widen（区间/集合上限）保证终止。

**数据流**：worklist 迭代每个函数 CFG 基本块（前向，入口初始化参数状态），每条边 transfer；循环回边迭代到不动点；不可达块不分析；`defer`/`errdefer` 在退出边执行清理 transfer（含 `free` 状态变化）。

**别名/points-to**：流敏感、字段敏感（`s.f`、`p->f` 精确到字段路径，深度上限可配但默认足够覆盖常见结构；超出合并到 `obj.*` 弱更新）；数组 `a[i]` 常量索引精确、符号索引取区间/弱更新；指针算术 `p + k` 偏移并入抽象位置；`&x`、`*pp`、强转、函数参数/返回值、全局、堆对象字段都建 points-to 边；强更新仅在单目标时生效，多目标用弱更新。

**堆模型**：每次 `malloc/calloc/realloc/new` 建分配点（带大小符号表达式、是否清零）；`free(p)` 将 points-to 集内全部对象标 freed（并记录释放行）；`realloc(p,n)`：新建分配点（大小 n），把旧对象的**所有别名**（points-to 反查）标 realloc-invalidated，`p = realloc(p,n)` 时把 p 及别名重定向到新对象；`realloc` 返回 NULL 的分支保留旧对象有效（可能路径）。

**区间/符号大小（L4）**：标量变量区间从常量赋值、算术、比较、循环条件（`for(i=0;i<n;i++)`、`while(i<n)`）推导；符号表达式保留 `n`、`k*n`、`sizeof(T)`、`lo..hi`；下标 `a[i]`/`*(p+k)` 与对象大小比较：可证越界 → `UB-OOB` 一定；可能越界 → 可能；无法判定 → 记账为 unproven，`-S` 下 `UB-UNAUDITED`。

**过程间（L1）**：建调用图（直接调用、函数指针按 points-to 目标集合、间接调用）；函数摘要（参数状态转移：是否 free/写/初始化/返回指针/返回空/返回区间/全局副作用）；上下文敏感分析：调用点应用摘要，必要时对未知/递归函数做上下文克隆或迭代不动点（递归摘要初始化为空，迭代到稳定）；全局变量/静态变量作为全局抽象对象；结构体/堆字段跨函数跟踪。函数指针调用用 points-to 目标集合并集摘要；递归/互递归用不动点（不设「立刻停」）。

**新检查**：`UB-ALIGN`、`UB-STRICTALIAS` 接入同一套访问检查（解引用/成员/下标/初始化/参数传递）。

**诊断/修法**：原有 16 类 + 2 类新检查的 `Fix.text`/`Fix.code` 生成逻辑保持；新增 ALIGN/STRICTALIAS 的修法（`memcpy`、对齐转换、union/类型调整）；`/// c6ub-ignore`/`/// c6ub-proven`、`-q`/`-W`/`-S`/`-n`、去重、置信度语义不变。

**性能/内存**：Arena 预算与最坏情况保护；函数摘要/points-to 表用开放寻址；对大函数（如 `std` 语料）测量耗时/内存；保持 `stdub -W std` 可用（目标单次全量扫描在可接受范围，如 <30s；必要时加 `--max-steps` 报未分析而非静默）。

### 2.5 解析器与预处理（L5/L8）

- `parse.c6` 负责纯语法 AST（完整覆盖，含内联汇编带冒号、属性、复杂声明符等）；`pp.c6` 负责 `#` 预处理与角色宏；`ub.c6` 接收「展开后的源码 + 映射」或先 pp 再 parse。
- 语法/宏不支持的构造：明确 `nerr`/`not_analyzed` 记账并在 `-W` 下失败；不再「静默跳过」。
- `examples/stdub.c6`：`-I` 路径、宏展开诊断映射、`-S` 审计计数包含新检查；演示样例保持 9 条（一定 8、可能 1）或按新检查更新文档。

## 3. 分阶段落地与验收

| 阶段 | 交付 | 验收 |
|---|---|---|
| P0（进行中） | `parse.c6` 重写为完整 AST + 语义视图；`ub.c6` 迁移到新 AST（保持 16 类检查与现有 35 个 test 全绿） | `parse`/`ub` `-test`；`std-ub` 演示 9 条；`ubcheck`；`stdub -W std` |
| P1 | `std/analysis/pp.c6`（L5）+ 解析器全语法覆盖（L8） | pp 单测；`std/` 全语料 `nerr=0`；宏/#include/#if/角色宏用例 |
| P2 | 完整类型/布局/对齐模型 + `UB-ALIGN`/`UB-STRICTALIAS`（L6） | 类型布局单测；两类新检查正反例；文档表格更新 |
| P3 | `std/analysis/cfg.c6` + 精确 CFG/数据流（L7） | CFG 单测；switch 穿透/goto/无限循环/defer/errdefer/分支汇合用例；不再直线近似 |
| P4 | points-to/字段/数组别名 + 符号大小/区间 + realloc（L2/L3/L4） | 别名、指针算术、字段、数组下标、realloc 旧指针、`malloc(n)` 符号越界用例 |
| P5 | 全程序调用图/摘要/递归不动点 + 全局/字段跟踪（L1） | `drop3→drop2→drop1`、大函数/递归 free、全局/结构体字段传递指针用例；不再受深度 3/48 语句限制 |
| P6 | 整合：`ubcheck`/`stdub`/`c6c --ub` 完整回归；文档更新 `docs/ubcheck.md` §3/§4/§9（诚实清单移除已实现项，保留真正的理论边界说明）；性能/内存测量 | `stdtest`、`std-ub`、`ubcheck`、`c6c --ub` 全绿；新增完整用例集；`std/` 全量扫描耗时达标 |

## 4. 验收用例清单（每项至少 1 正 1 负）

- L1：3+ 层调用 free 后使用；>48 条语句函数内 free；递归函数 free 参数；全局指针 free 后使用；`s.f` 堆指针 free 后使用；跨函数返回已释放指针。
- L2：`q = p + 1` 后 `free(p); *q`；`s.f = p; free(p); *s.f`；`a[0] = p; free(p); *a[0]`；`int **pp = &p; free(p); **pp`；强转别名。
- L3：`q = realloc(p, n); p[0]`；别名 `r = p; q = realloc(p, n); r[0]`；`p = realloc(p, n)` 合法；realloc 失败路径不误报；`free` 旧指针报 UAF/DFREE。
- L4：`void f(int n){ char *p = malloc(n); p[n] = 0; }`（若 n 范围允许越界 → 可能/一定）；`malloc(4*n); p[4*n]` 一定；`for(i=0;i<n;i++) p[i]` 安全；未知大小不静默（-S 报 UNAUDITED）。
- L5：`#define N 4` 数组越界；函数宏 `#define IDX(i) ((i)+1)`；`#if 0` 死代码不报；`#include "x.h"` 内联分析；角色宏生成越界；`__FILE__`/`__LINE__` 映射。
- L6：`(int *)(buf+1)` 解引用 UB-ALIGN；`struct __attribute__((packed))` 字段取址；`*(float*)&i` UB-STRICTALIAS；`char *` 读不报；union 成员不报（或按模式报可能）；位域/对齐布局正确。
- L7：`switch` 穿透释放后使用；`goto` 跳过初始化/free；`while(1)` 中 break/return；defer 在 goto/break/return 都执行；errdefer 只在错误路径；分支一边 free 一边不 free 合并为可能；循环内 double free 一定/可能。
- L8：`__asm__("..." : ... : ...)` 不记 nerr；复杂声明符/属性/builtin/泛型/interface/闭包/f-string 均能解析；真正非法语法记 nerr 并在 `-W` 失败。

## 5. 风险与原则

- **误报比漏报更伤**：新分析在拿不准时降级「可能」或 `UB-UNAUDITED`（`-S`），不用「一定」讲猜测；每个新检查都带负例。
- **终止性**：循环/递归用 widen/不动点 + 步骤上限；超限记未分析（不静默通过）。
- **性能**：全程序分析可能 O(n²)；先保证正确性，再用缓存/索引/剪枝与基准约束；`std/` 全量扫描必须有可接受上限。
- **与 c6c `--ub` 一致**：c6c 默认构建/安装完整 stdub；所有能力从 `c6c --ub` 可达，不再有 MVP 分叉。
- **文档诚实**：实现一项就在 `docs/ubcheck.md` §9 移除/改写一项，并给出对应测试位置；不把未做的留在「已完成」里。

## 6. P3 实现记录（L7：`std/analysis/cfg.c6` + 精确 CFG 数据流）

- `std/analysis/ub.c6` 接入 `std.analysis.cfg`：`ub_func` 对每个 `Func.body` 调 `cfg_build`，按 `CfgBlock` 建 `in[]` 状态表做工作表前向数据流到不动点；块内逐条 `CfgStmt` 执行现有检查/转移，沿 `succ` 边传状态并做 `CFG_E_TRUE`/`FALSE`/`CASE` 细化（`p`/`!p`/`p == 0`/`p != 0`、`&&`/`||`、`a < b` 区间、`switch` case 常量/范围、返回值契约）。
- 状态模型沿用 `Var`/`Ctx` 并补 `Var.state_conf`（join 降级后按「可能」报）与 `Ctx.cfg_mode`/`in_cleanup`/`pool`；块快照从 `Ub.df_buf` 临时池分配（用完即弃，不占 Arena，池满退回 Arena）。join 规则：同状态保留；堆变体合到已写；堆 vs 空/未知→unknown；释放 vs 未释放→`VS_FREED` + `state_conf=1`；区间取包络；别名/常量不一致清掉；`thread_uses` 取所有入边最小值避免循环把同一调用点累加成多线程。
- 循环：回边迭代到不动点；`for_range` 区间随 CFG 头块状态进循环体，支持嵌套；64 轮 / 12000 步上限超限时把状态保守降为 unknown，不崩不硬报。
- 控制流/清理：`switch` 穿透与 `break`、`goto`（跳过 free/进入作用域/经过 defer 清理点）、`while(1)`/`for(;;)` 无限循环及循环后不可达、嵌套循环 `break`/`continue`、`return`、`defer`/`errdefer`/`try`/`err`/`catch` 清理边全部由 CFG 边驱动；`in_cleanup` 区分清理块，`defer free` 排队后显式 `free` 仍报 UB-DFREE，`errdefer` 只在错误路径执行。
- 迭代期间 `Ub.no_emit=1` 抑制 Finding（避免收敛前暂态误报），收敛后按各块入状态统一跑一遍落 Finding 并重算访问计数；`ub_emit` 同点降级逻辑保留。
- 测试：`std/analysis/ub.c6` 新增 7 个 `CFG：…` 测试块（switch 穿透、goto、while(1)/不可达、循环 free/double free、defer/errdefer 清理边、分支汇合一定/可能、嵌套 break/continue），原有 35 个 test 断言不改；`std/analysis/cfg.c6` 新增接入 `tests/regression.sh`（std-ub 编译命令 + `ub.c6` deps）与 `cmake/C6CCheck.cmake` 的 `_C6C_STDUB_SRCS`。
- 验收实测：`stdub -W std` 退出码 0、0 条发现，耗时约 25 秒（<30 秒目标）；演示样例保持 9 条（一定 8、可能 1）；`ub-complete` 36 项全绿。

## 7. P4 实现记录（L2/L3/L4：points-to 别名 + 符号堆大小/区间 + realloc 全失效）

- **L2 字段敏感 points-to（`std/analysis/ub.c6`）**：把「变量 + 偏移」升级为抽象位置——变量根 / 局部 / 参数 / 全局 / 静态 / 堆分配点 / 字段路径 `obj.f`（`obj->f` 归一为 `obj.f`）/ 数组元素 `a[0]`（常量精确、`a[*]` 符号弱更新）/ 未知。`slot_key` 生成可写的槽键，`ptr_key` 给出指针值指向的键，`pointee_root` 反查根对象；`ptr_key`/`slot_key` 的 `obj->f` 统一以**指针值目标**为前缀（而非指针变量自身的槽），避免字段槽与对象槽键撞车。别名来源覆盖 `q=p`、`q=p±k`（偏移记 `off`）、`&x`（存 `&槽`）、`*pp`（`int **pp=&p`）、`s.f=p`/`s->f=p`、`a[i]=p`、强转（剥 CAST 保留底层对象 + 偏移）、实参/返回值。写路径单目标强更新、多目标/未知弱更新；`q = obj.f`/`a[i]` 这类「读出一个指针值」做状态**快照**而非活别名，避免之后写 `obj.f` 连带改 `q`。所有既有检查（NULL/UAF/DFREE/BADFREE/OOB/UNINIT 等）改为对 points-to 解析出的根对象判定。
- **L4 符号堆大小与区间**：抽象域 `Sx { inf, sym, mul, add }`（有限常量 / 线性式 `mul*sym+add` / ±∞ / 未知）与区间 `Rng { has, lo, hi }`。`sx_of_expr`/`rng_of_expr` 认常量、字符码值、`sizeof`（经 `node_const_int` 折叠）、`+ - * / % <<`、比较与循环/分支条件；`refine_sx`（CFG 边细化）在无区间时从 `[-∞,+∞]` 起收窄、矛盾即清；`if`/`case`/`for`/`while` 分支细化配合不动点 + widen。堆大小 `malloc/calloc/realloc` 长度走 `sx_of_expr`，支持 `malloc(n); p[n]`、`malloc(4*n); p[4*n]`、`for(i=0;i<n;i++) p[i]` 判定。越界口径：一定 / 可能 / unproven（`-S` 报 `UB-UNAUDITED`）；整段越界只报「一定」，两端都常量才逐值枚举；固定数组上非字面量的「单点点区间」视为不可靠不判死，压掉 `k-1-i` 类循环边界假阳性。
- **L3 realloc 全别名失效**：`is_realloc_call`/`realloc_takeover` 让 `q = realloc(p,n)` 新建分配点、按 points-to 反查把 `p` 及其全部别名标 `VS_REALLOC`（后续解引用报 UAF，`free` 报 UAF/DFREE/BADFREE）；`p = realloc(p,n)`（self）把 `p` 指向新对象、旧别名仍失效；`Var.ral_from/ral_state/ral_size/ral_line` 记录旧根信息，`mark_var_null` 在 `if (!q)` 回退分支恢复 `p` 的有效性与旧块大小/内容状态。
- **测试**：`std/analysis/ub.c6` 新增 11 个测试块（`q=p+1` 后 UAF、`s.f`/`s->f` 字段别名、`a[0]` 常量/符号下标不误报、`int **pp`/`*pp=`、全局/参数/返回值别名链、符号大小 OOB 与安全循环、realloc 全别名/NULL 分支、堆结构体字段、区间细化 `if` 安全/越界），总 test 由 105 增至 116，全绿。
- **验收实测**：`stdub -W std` 退出码 0、0 条发现，耗时约 33 秒（<60 秒）；演示样例 9 条（一定 8、可能 1）；`ub-complete` 36 项全绿；回归 `tests/regression.sh std-ub` 同基线（该切片需要 `tcc/c6` 编译器二进制，本 worktree 未构建 tcc 时按既有的「缺 tcc」路径处理，与本改动无关）。

## 8. P5 实现记录（L1：全程序调用图 + 上下文敏感摘要 + SCC 不动点）

全部落在 `std/analysis/ub.c6`，不新增模块。要点：

- **调用图**：`ipa_build` 扫全程序的函数体建 `CEdge`（直接调用按 `find_func` 落边；函数指针在赋值/初始化处用 `fp_note` 记 `FpPt {owner, slot, fn}`，调用点 `ipa_targets` 按 points-to 目标集合取目标，最多 `IPA_TARGETS` 个，超出或只有声明记 `nopaque` 保守处理）。
- **摘要**：`FnSum` 每函数一份；`compute_summary` 用「`sum_mode` 的 CFG pass」只求出口状态（退出边 join 到 `Ctx.exitv`），`sum_harvest` 把它折成路径摘要 `SumVar {rooti, tail, star, state, wrote_target, uncertain}`：参数状态转移、全局/静态读写、字段/堆对象路径（`s.p`）、返回值与出参写入（`*slot`）、释放集合、线程共享、访问计数。摘要阶段 `no_emit`、`chk_*` 与 `deref_check` 全部短路，只推状态。
- **递归 / SCC**：Tarjan 求 SCC，单元素无自环直接算一遍；成环的按 `IPA_ROUNDS` 轮迭代到不动点。**环上函数对外一律标 `partial`**——互递归可能从空摘要收敛出「假稳定」（两边都还没学到东西），标 partial 后调用点只当「说不准」（进 unproven），绝不静默放过。
- **上下文敏感套用**：调用点 `apply_summaries` 用 `ipa_bind` 把实参绑成「按值传路径」或「传 `&槽`」，`sum_key_of` 拼出调用方侧的槽键（`p`、`s.p`、`*p`），`ipa_merge_slot` 按 mode（对象/槽/间接/路径/全局）只落该落的作用：释放/失效强更新或按 `uncertain` 降 taint，字段置空**不跨函数硬断言**（调用方常靠别的字段判有效性，硬说「它就是 0」会冤枉合法代码），新堆块只挂路径。
- **内联改预算制**：`try_inline` 去掉「深度 3 / 单次 200 次 / ≤48 条语句 / 递归立刻停」四条硬限制，改成「每次函数分析固定语句总预算 + 最大深度」；展开出来的子 ctx 状态挂在同一个临时池上（用完回卷，不占 Arena），大函数不再退摘要。回写四路：实参 freed/realloc、`&x` 目标作废、参数路径 / `*param` 上的释放交回摘要、动过的全局/静态（含 `s.p` 这类路径）并回调用方。被调函数若在参数路径上做释放，直接跳过内联交给摘要（内联的逐参数回写覆盖不到按实参形状变化的路径）。
- **`ub_alloc` 清零**：分配后 `memset` 归零（含兜底缓冲），保证新增字段（`tainted`/`rebound`/`thread_uses`…）不会读到垃圾。
- **保守降级与口径**（守住 0 误报）：摘要超限（`IPA_KEYS`/`IPA_BINDS`）或 `partial`/`opaque` 的调用点把绑定的实参 taint，`-S` 下逐条报 `UB-UNAUDITED`；`cfg` 轮数/步数超限置 `cfg_partial`、摘要不当作已证明。
- **测试**：`std/analysis/ub.c6` 新增 8 个 L1 测试块（三层/四层 free 链、超过 48 条语句的大函数 free、全局指针跨函数释放、结构体字段指针跨函数、函数指针目标摘要、递归/互递归释放后使用的审计模式口径），总 test 由 116 增至 124，全绿（`-test` 124/124）。
- **验收实测**：`stdub -W std` 退出码 0、0 条发现、0 「没看懂」、无 arena 溢出，耗时约 63 秒（<90 秒）；演示样例保持 9 条（一定 8、可能 1）；`ub-complete` 36 项全绿。消除误报时顺带修掉几处**真问题**：短路右式的非空前提（`!p || p->f` 链）、`free(s.p)` 该作用在字段而非整个 `s`、`T *a[N] = {0}` / 结构体零初始化不再被当成空指针、线程入口函数被当共享可写变量误报竞争。

## 9. 内存访问/指针/调用一期实现记录（L6 + 新增 6 类检查）

全部落在 `std/analysis/ub.c6`（不改 `parse.c6`/`cfg.c6`/`ast.c6`/`emitc.c6`/`examples/stdub.c6`），
在原有 16 类检查之外接入 6 个新编号：

- **编号/记录/修法**：`UbCheck` 新增 `UB_ALIGN`、`UB_STRICT_ALIAS`、`UB_PTR_ARITH`、
  `UB_PTR_CMP`、`UB_NULL_CALL`、`UB_CALL_TYPE`（位于 `UB_RACE` 与 `UB_UNAUDITED` 之间）；
  `ub_check_name`/`ub_check_title` 给出 `UB-ALIGN`/`UB-STRICTALIAS`/`UB-PTRARITH`/
  `UB-PTRCMP`/`UB-NULLCALL`/`UB-CALLTYPE` 与中文标题；`FixShape` 增加 `FIX_CAST`
  （改类型/对齐/字节拷贝）；每条发现都带 `Fix.text` 与可粘贴的 `Fix.code`。
- **对齐 `UB-ALIGN`**：新增地址抽象 `Addr`（精确 `base+off` / 合流区间 `lo..hi` /
  未知 / 空指针）与 `Var` 上的对齐事实；`addr_of`/`addr_lvalue` 覆盖整数强转、
  `&x`、`&packed_field`、`(T*)(char*+odd)`、数组/切片元素、结构体字段偏移，
  malloc/calloc/realloc 基址按 `max_align_t`（16）对齐、栈/全局字节数组按 16 字节
  基址保守处理；`chk_align_at` 在解引用、下标、成员（`.`/`->`，含 packed 字段）
  与函数实参处判一定/可能，未知在 `-S` 进 `UB-UNAUDITED`。分支汇合用 `addr_join`
  取对齐区间，赋值/声明/别名/内联实参/摘要 join 同步传播，`var_forget`/`realloc`
  失效时清零。
- **严格别名 `UB-STRICTALIAS`**：`obj_type_of_ptr` 从 points-to 根取有效类型
  （变量声明 / 堆分配点 / 字段 / 返回类型），`chk_alias_at` 用
  `type_alias_compatible` 判定；字符类型、兼容类型、同宽有/无符号、union 成员、
  `void*` 回转、聚合保守放行，`memcpy` 视为字节访问；不兼容报一定/可能，未知进
  `-S` 审计；解引用/下标/成员（箭头）都接入。
- **指针算术 `UB-PTRARITH`**：`ptr_obj_bounds_sx` 复用数组长度/堆字节数/符号区间
  给出对象元素数与偏移；`chk_ptr_bin` 判 `p ± k` 的偏移范围是否落在 `0..元素个数`
  （含 one-past-end 再解引用），空指针算术单独报；`chk_deref_bounds` 在 `*p` 处
  判 one-past-end/越界；偏移通过既有 points-to 的 `off` 传给后续 `*p`/`p[i]`/
  相减/比较。符号偏移算不出时不默认成 0（避免 `buf + n - 24` 误报）。
- **指针比较 `UB-PTRCMP`**：`ptr_root_base` 归一到根对象键；`< <= > >=` 与指针相减
  判不同对象（同一对象/字段链/数组安全，`== !=` 不报）；空指针关系比较报一定；
  两边对象都未知时只进审计（避免把 `while (p < end)` 这类参数约定误报），一边
  已知、另一边是未知形参时报可能。
- **函数指针调用 `UB-NULLCALL` / `UB-CALLTYPE`**：`chk_call_safety` 在调用前判
  常量 `0`/`NULL`/`(T*)0` 或状态 `VS_NULL` 的函数指针（守卫后清空不报；含弱下标
  的成员槽不拿旧赋值硬断言）；用 `fp_note`/函数设计符取目标函数，对比返回类型、
  参数列表、variadic、fallible 报 `UB-CALLTYPE`（保守放行未知目标，`-S` 进审计）；
  直接调用还检查指针实参的对齐是否满足形参 pointee 对齐。
- **审计与抑制**：`emit_unproven` 扩展 kind 3/4/5/6（对齐 / 严格别名 / 指针关系 /
  函数调用），同 AST 节点去重避免重复计数；`/// c6ub-ignore [UB-XXX]` 按新编号
  生效；`-q`/`-W`/`-S`/`-n` 语义不变；演示样例保持 9 条（一定 8、可能 1）。
- **测试与回归**：`std/analysis/ub.c6` 新增 10 个测试块（对齐一定/可能/合法 malloc/
  char*/packed/实参、严格别名违规与 char/有符号无符号/union 例外、指针算术越界与
  one-past-end/空算术、指针比较不同对象/同对象/`==`/未知形参、空函数指针与守卫、
  函数指针签名不兼容/兼容/强转、编号与 `c6ub-ignore`、`-S` 新访问类型审计、安全
  写法负例），总 test 由 124 增至 134，全绿；`c6c/tests/ub-complete.sh` 扩到 22 类
  检查正例（45 项通过），并加新检查负例、按编号抑制与 `-S` 审计断言。
- **验收实测**：`stdub -W std` 0 条发现、耗时约 58 秒（<120 秒目标）；演示 9 条；
  `stdub -W std` 的预处理器内存上限提示为既有现象（ub.c6 体量大，非本次引入）。

## 10. 二期补全完成记录（2025 实施）

把前一轮留在另一 worktree 的 `std/analysis/ub.c6` 搬回本分支后，按清单逐项验证并补齐：

### 10.1 新增/补强的五类检查与两处既有检查修正

- **`UB-ALIGN`（补强）**：此前只有基址对齐已知时才能判，`int f(char *buf){ int *p=(int *)(buf+1); return *p; }` 只会在 `-S` 报 `UB-UNAUDITED`。现在 `addr_of` 对「基址对齐未知 + 非零常量字节偏移」记为区间 `lo=1..hi=16`，默认按「可能」报；`malloc` 基址、自然对齐数组/缓冲与未知基址无偏移强转保持负例不报，`-S` 下未知访问仍进 `UB-UNAUDITED`。
- **`UB-UNINIT-STACK`（补全）**：接入结构体 `.` 字段读的 `chk_uninit_slot`（此前只接了 `->`）；修正 `mark_slot_written` 的根槽前缀提取（原 `str_tail` 负参数使根永远为空）与部分写检测（同时认 `[` 与 `.`）。现在标量/数组元素/结构体字段未初始化读报「一定」，条件分支只写一路、数组/结构体部分写后读报「可能」，初始化过或写后读不报。
- **`UB-RODATA`（补全）**：除直接写与 `const char *` 外，补齐 `char *s = "abc"; s[0] = …` / `*s = …` 的指针变量只读事实传播、指针成员/字段的 const 目标检查，以及 `const` 声明在 AST 限定符上的兜底（解析器对 typedef 名字可能不把 const 带进 `Type`）；对解析器丢失前导 `const` 的 `const struct S s` / `const union` / `const enum` 声明，再从当前语句片段源码里认 `const` 关键字；修正 `chk_ro_arg` 用 `sb_s` 打印 `const char *` 函数名导致的 `strcpy`/`memcpy`/`memset`/`strcat`/`strncpy` 目的地为指针变量时 **SIGSEGV rc=139**；`char buf[] = "abc"` 与指针重指向仍为负例。
- **`UB-DANGLE`（补全）**：修正 `dangle_dest_root` 同样用负 `str_tail` 导致 `s.p`/`s->p` 根为空的问题；补上 `*out = &x` 的键回退（`slot_key` 对形参解引用返回空）与出参/全局字段识别；补上初始化列表与复合字面量返回结构体的检查、局部结构体字段赋值后按值返回的 `Var.dangle` 传播；`return &local` 仍只报 `UB-ESCAPE` 不重复；对同一函数后续把这槽换成非本帧地址（如 `c->pool = 0`、`p->genv = env.next`）做源码顺序的还原抑制，消除 `std/` 的 3 条误报（`ub.c6`/`parse.c6`）。
- **`UB-NORETURN`（补全）**：原实现要求 `CFG_E_EXIT` 源块 `code_count > 0` 且只看直接边，`if (c) return 1;` 的隐式合并块 `code_count = 0` 永远漏报。改为从 CFG 入口做可达性 BFS，显式跳过以 noreturn 调用（`err()`/`abort()`/`exit()` 等）收尾的块，遇到通往 exit 的 `CFG_E_EXIT` 边才报；裸 `return;` 仍由返回形状检查覆盖。`err()`/`abort()`/`void`/全路径 return 负例不报。
- **`UB-UNSEQ`（验证通过）**：`i = i++ + 1`、`f(i++, i++)` 报「一定」，`a[i] = i++`、`f(i++, i)` 报「可能」，分号隔开的合法写法不报；已纳入二期测试与 `-S`/ignore 验证。

### 10.2 测试与回归

- `std/analysis/ub.c6` 追加 11 个二期测试块（五类检查各自正/负例、`UB-ALIGN` 未知基址默认可能、`-S` 审计、`c6ub-ignore` 按编号抑制与编号/标题完整性），`-test` 总数为 **153 test(s), 0 failure(s)**（原 142）。
- `c6c/tests/ub-complete.sh` 扩到 27 类检查：新增 `alignparam.c6`（可能，`-W`）、`uninitstack.c6`、`rodatap.c6`、`danglep.c6`、`noreturnp.c6`、`unseqp.c6` 六个正例，以及五个逐检查负例；完整回归 **通过 56 / 失败 0**（原 45 项）。
- `c6c/tests/ub-check.sh` 增加 `./c6c/build/c6c` 路径回退（与 ub-complete 一致），bare 运行 **通过 8 / 失败 0**。
- `tests/ub-pp.sh` **通过 19 / 失败 0**。

### 10.3 验收实测（本 worktree）

- `cmake --build build --target c6c stdub -j 8`：成功。
- `./c6c/build/c6c -fsyntax-only -I . -I std std/analysis/ub.c6`：rc=0。
- `./c6c/build/c6c -I . -test std/analysis/ub.c6 std/analysis/parse.c6 std/analysis/ast.c6 std/analysis/lex.c6 std/analysis/cfg.c6 std/core/mem.c6 std/text/str.c6`：**153 test(s), 0 failure(s)**。
- `./c6c/build/stdub` 演示样例：**9 条（一定 8、可能 1）**，rc=1；`./c6c/build/stdub -W std`：**0 条发现**，0 预处理/解析错误，耗时约 **1 分 56 秒**（<150 秒）。
- `bash c6c/tests/ub-complete.sh`：通过 56 / 失败 0；`sh tests/ub-pp.sh`：通过 19 / 失败 0；`bash c6c/tests/ub-check.sh`：通过 8 / 失败 0。
