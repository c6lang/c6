# UB 检查器迁移到完整 AST（`std/analysis/ast.c6`）设计

> **状态**：调研/设计稿 · **范围**：`std/analysis/parse.c6`、`std/analysis/ub.c6`、
> `examples/stdub.c6`、`tests/regression.sh` 相关段落 · **目标**：把 UB 检查器从
> 现在这张「只够 UB 用的简化 AST」迁到可复用的完整 AST，同时保持对外接口、CLI
> 输出与回归基线不变。

## 0. 核对前提

- 本工作树实测行数：`parse.c6` 2399、`ub.c6` 3455、`stdub.c6` 401、`regression.sh`
  1140；`std/analysis/ast.c6` **尚未出现在本工作树**（`std/analysis/` 只有 `lex.c6`/
  `parse.c6`/`ub.c6`）。本文 `Ast*` 映射以任务给出的设计为准，落地后按实际字段复核。
- `docs/design/c6c-ub-check-design.md` 当前也不存在；与 c6c 内置 UB 的边界只能按
  现有 `c6c --ub` 转交实现来写（见 §5.3）。
- **测试数核对**：源码里 `parse.c6` 有 8 个顶层 `test` 块（55 个 `err()` 断言）、
  `ub.c6` 有 35 个顶层 `test` 块（105 个 `err()` 断言）；`docs/stdlib.md:562-564`
  写的 28/43/71 与当前源码不符（疑似旧快照/旧口径）。迁移以源码实际 test 块为准，
  并把文档计数差异列为待修项（见 §3.4）。

## 1. 现状数据结构与接口清单

### 1.1 `std/analysis/parse.c6`

| 结构 / 枚举 | 行号 | 字段 / 取值 | UB 依赖的语义 |
|---|---|---|---|
| `TyKind` | 50-63 | `TY_UNKNOWN`/`VOID`/`BOOL`/`INT`/`FLOAT`/`PTR`/`ARRAY`/`SLICE`/`STRUCT`/`UNION`/`ENUM`/`FUNC` | 类型分类与大小判断 |
| `Type` | 65-74 | `kind`、`size`、`bits`、`is_unsigned`、`elem`、`n_elem`、`n_known`、`name` | 越界/位宽/堆块元素大小/修复建议里的类型名 |
| `OpId` | 78-88 | 二元/赋值/一元/`OP_PTR`/`OP_RANGE` | 常量折叠、守卫、指针算术、区间下标 |
| `NodeKind` | 92-111 | `ND_UNKNOWN`/NUM/FLOAT/CHAR/STR/IDENT/BIN/UN/ASSIGN/COND/CALL/INDEX/MEMBER/CAST/SIZEOF/COMMA/INIT/POSTFIX | UB 遍历的全部表达式形态 |
| `Node` | 113-127 | `kind`、`op`、`line/col`、`a/b/c/next`、`name`、`text`、`ival`、`is_unsigned`、`bits`、`type` | `text` 直接做 `snippet` 与修法代码；`name` 区分 `&`/`*`/`new`/`@`；`next` 串参数/初始化元素 |
| `SymKind` | 131-139 | `LOCAL/PARAM/GLOBAL/FUNC/TYPEDEF/TAG/ENUMCONST` | 全局符号查询（enum 常量、全局变量、typedef/tag） |
| `Sym` | 141-150 | `name`、`kind`、`line/col`、`is_static`、`cval`、`type`、`init`、`next` | 声明点状态、静态变量豁免、enum 常量折叠 |
| `StmtKind` | 154-175 | `BLOCK/DECL/EXPR/IF/WHILE/DO/FOR/SWITCH/CASE/DEFAULT/RETURN/BREAK/CONTINUE/GOTO/LABEL/DEFER/ERRDEFER/TRY/FOREACH`（`ST_UNKNOWN` 未使用） | 控制流与 defer/foreach 分析 |
| `Stmt` | 177-188 | `kind`、`line/col`、`next/body/els/init/step`、`cond/cond2`、`sym` | 语句链、for 头、foreach 区间上界、声明符号链 |
| `Func` | 190-197 | `name`、`ret`、`params`、`body`、`line/col`、`next` | 函数表、参数表、跨函数内联、test 块也建成 Func |
| `Program` | 199-214 | `funcs/ftail`、`syms`、`nerr`、`nfunc`、`nstmt`、`first_err_*`、`errl[32]`/`errc[32]`/`nerrl`、`imports[64]`/`nimports` | 函数遍历、全局符号、错误账本、import 名记录 |
| `Parser` | 218-227 | `lx/tok/arena/prog/depth/static_seen/last_end/quiet` | 递归下降游标、试解析回滚、原文切片 |

关键函数（行号均已核对）：

| 函数 | 行号 | 作用 / UB 依赖点 |
|---|---|---|
| `ty_new`/`ty_int`/`ty_ptr`/`ty_array`/`ty_slice` | 260/275/284/292/304 | 建简化 `Type`；数组大小在解析时乘出来（`n_known` 才乘） |
| `nd_new`/`st_new`/`fn_new`/`sym_new` | 312/333/351/365 | Arena 分配节点；节点 `text` 由 `ps_span` 填 |
| `prog_find`/`prog_is_typename` | 388/401 | 全局符号表线性查找；无作用域/遮蔽 |
| `ps_err` | 413-428 | 记账 `nerr` + 前 32 处 `errl/errc`；`quiet>0` 时不计 |
| `ps_span` | 446-454 | 用 `lx.src` 切出表达式原文（`Node.text`） |
| `ps_const_int`/`node_const_int` | 564/637 | 常量折叠：只认字面量/`ND_CHAR`/enum 常量/一元/强转/二元；**不认 `sizeof`/const 变量** |
| `ps_struct` | 645-731 | 结构体/联合体布局：对齐上限 8，未知成员令 size=-1；模板形参跳过（658-664）；体内方法体跳过（711-715） |
| `ps_enum` | 733-776 | enum 常量登记到全局 syms；`Color.RED` 只取最后一段 |
| `ps_post_type` | 782-804 | `T!error` 跳过（784-789）；`T[:]` → 16 字节切片（790-802） |
| `ps_typespec` | 807-913 | 基本类型/限定符/`@T`→指针/shared/struct/union/enum/ident；未知名字建 `TY_UNKNOWN` 并保留 `name`（899-908） |
| `ps_decl` | 916-1025 | 指针/数组/切片/函数参数声明符；数组长度调 `ps_const_int` 折成 `n_elem/n_known` |
| `ps_init`/`ps_primary`/`ps_postfix` | 1071/1120/1204 | 初始化列表、表达式、调用/下标/成员/后缀 |
| `ps_unary` | 1335-1443 | `sizeof`、强转/复合字面量（1413-1443）、`try/await/spawn`（1396-1402）、`@`（1403-1412）、`new T`（1159-1176） |
| `ps_binary`/`ps_cond`/`ps_assign`/`ps_expr` | 1444/1471/1490/1509 | C 优先级表达式树 |
| `ps_is_decl`/`ps_decl_stmt`/`ps_tuple_decl` | 1529/1567/1614 | 声明判定；元组解构把初始化器只挂在 `head` 上（1641-1642）；`_` 因名字为空被静默丢弃（1632-1636） |
| `ps_stmt` | 1695-1931 | 全部语句；`asm` 变成 `ST_EXPR`（1896-1901）；catch 体跳过（1840-1846/1918-1923）；`foreach` 绑定/区间（1851-1894） |
| `ps_block`/`ps_test_block`/`ps_typedef`/`ps_toplevel` | 1933/1971/1986/2014 | 块、`test` 当函数体、typedef、文件作用域声明 |
| `parse_program` | 2092-2180 | 入口：module/import、test、typedef、interface 跳过、顶层；末尾合并 `lx.nerr`（2178） |
| `parse_errors` | 2182 | 返回 `Program.nerr`（空指针按 1） |

当前解析器的**隐含假设/静默跳过点**（迁移必须继承或显式记账）：

- 认不出表达式：`ps_err("expected an expression")` 并建 `ND_UNKNOWN`（1194-1198）；
  深度超限也记 `ND_UNKNOWN`（1340-1344）。
- **不记账的跳过**：结构体模板参数（658-664）、结构体体内方法体（711-715）、
  `T!error`（784-789）、泛型实参（888-895）、`new T` 的类型部分（1159-1176）、
  f-string 整体当普通字符串、插值表达式不切词（lex.c6:334；parse.c6:1177-1185）、
  函数字面量整段跳过且建 `ND_UNKNOWN` 但**不调 `ps_err`**（1097-1118、1192-1193）、
  `try/await/spawn` 丢掉运算符只留操作数（1396-1402）、catch 体跳过（1592-1597、
  1840-1846、1918-1923）、`interface` 整段跳过（2162-2171）、`asm` 当空表达式（1896-1901）。
- `imports` 只按源码顺序记前 64 个名字（2130-2147），不解析依赖；`stdub` 当前也
  没有消费 `Program.imports`（只有 parse 自测检查它）。
- 符号表是**全局单表**：locals/params 不进 `Program.syms`，没有块作用域与遮蔽；
  `ps_const_int` 只能查全局 enum 常量。
- 宏/软关键字：`co`/`task`/`macro` 角色词等会被当普通标识符解析成声明/函数
  （例如 `co f(a);` 会走 `ps_is_decl` 的「IDENT IDENT」分支被当成声明），既可能
  误报也可能漏检；`spawn f(a);` 被当普通调用表达式。

### 1.2 `std/analysis/ub.c6`

| 结构 / 枚举 | 行号 | 字段 / 语义 |
|---|---|---|
| `UbCheck` | 70-88 | 16 个检查码：DIV0/INTMIN/OVFL/SHIFT/OOB/NULL/UAF/DFREE/ESCAPE/UNINIT/VLA/OVERLAP/NULLARG/BADFREE/RACE/UNAUDITED（文档常说「十五类 + UNAUDITED」） |
| `Conf` / `FixShape` | 91-94 / 97-102 | 一定/可能；替换/加判断/说明 |
| `Fix` / `Finding` | 106-111 / 113-122 | 修法 `shape/line/text/code`；发现 `check/conf/file/line/col/snippet/msg/fix/next` |
| `UbOpts` | 125-129 | `max`、`quiet_uncertain`、`audit_unproven` |
| `VarState` / `Var` | 132-141 / 143-161 | 变量堆状态/大小/行号/别名/返回值契约/常量值/出参指向/线程使用数/循环范围 |
| `FreeSum` | 164-168 | 函数「无条件释放了第几个参数」摘要位图 |
| `Ub` | 170-188 | Arena/file/src/`Program *prog`/opts/发现链表/抑制数/free 摘要/oom 兜底/`naccess`/`nproven` |
| `Ctx` | 190-200 | 当前函数、变量表、审计去重、方法接收者标记、内联深度/预算/父上下文 |

关键函数与规则（行号）：

| 能力 | 函数（行号） | 依赖的旧 AST 语义 |
|---|---|---|
| 抑制/摘录/发射 | `ub_ignored` 675、`ub_snip` 696、`ub_emit` 703 | `line_at(u->src,line)` 扫注释；`Node.text`；同线同检查去重 |
| 空/堆判定 | `is_nullish` 769、`heap_of` 785、`ident_of` 819 | `ND_IDENT`/`ND_CAST`/`ND_CALL` + `Node.name`、`node_const_int` |
| 解引用检查 | `deref_check` 831 | `Var` 状态、`Node.line/col/text`、审计记账 851-858 |
| 守卫/谓词 | `null_test` 967、`nonnull_test` 989、`stmt_terminates` 1014、`expr_null_tests` 1068、`stmt_null_tests` 1085、`fn_null_checks` 1098、`mark_pred_nonnull` 1113、`apply_ret_contract` 1152、`mark_or_guards` 1236 | 表达式形状与 `Stmt` 链；`Func.params/body` |
| 位宽 | `type_bits` 1039、`op_bits` 1250 | `Type.bits/kind/name`（名字认 `u64`/`size_t` 等）；`Node.bits/type` |
| 算术/越界 | `chk_bin` 1289、`chk_index_range` 1402、`chk_index` 1461、`chk_ptr_arith` 1613、`chk_member` 1590、`chk_un` 1640 | `Type.n_elem/n_known/size/elem`；`Node.op/kind/next`；`for_range` 2186 的 `Stmt.init/cond` |
| 库函数特判 | `chk_strcpy_lit` 1656、`chk_null_args` 1708、`chk_call` 1983 | 调用名/参数链/字符串长度/类型数组长度 |
| 跨函数 | `build_free_sums` 1765、`apply_free_sum` 1804、`find_func` 1851、`on_stack` 1864、`body_size` 1888、`try_inline` 1911 | `Program.funcs`、`Func.params/body`、`Stmt` 链；深度 3、预算 200、≤48 条语句（1921-1927、2635） |
| 赋值/表达式/声明 | `realloc_takeover` 2217、`ub_assign` 2230、`ub_expr` 2276、`chk_string_init` 2378、`ub_decl` 2412、`chk_return` 2476 | `Node` 全部 kind；`Sym` 声明链；`Var` 表 |
| 语句遍历 | `ub_stmt` 2517-2631、`ub_func` 2633 | 只显式处理 19 种 `StmtKind` 中的大部分；`default:` 静默跳过 |
| 对外接口 | `ub_opts_default` 2649、`ub_open` 2656、`ub_set_program` 2695、`ub_run` 2697、`ub_findings` 2710、`ub_count` 2712、`ub_suppressed` 2714、`ub_out_of_memory` 2717、`ub_unproven` 2720、`ub_accesses` 2728、`ub_not_analyzed` 2731、`ub_program` 2737 | `ub_run` 无 Program 时调 `parse_program`（2701-2702）；`ub_not_analyzed` 直接返回 `parse_errors(prog)` |

UB 对旧 AST 的硬依赖（迁移重点）：

- `ub_expr` 的 `default:`（2371-2372）与 `ub_stmt` 的 `default:`（2627-2628）会**静默
  忽略**未列出的 kind；新 AST 节点变多后，若不同步补 case，不会报错但会漏检。
- `chk_ptr_arith` 在栈上合成一个临时 `Node idx = { ND_INDEX, ... }`（1615-1623）
  再调 `chk_index`；迁到 `AstExpr` 后不能再用旧结构体字面量。
- `chk_member` 用 `c->in_callee` 判断方法接收者可显式空（1590-1602）；新 AST 的
  member/call 表达要保留 `->`/`.` 区分与调用上下文。
- `ub_decl` 假设 `Sym.init` 挂在声明上、`Sym.type` 已是展开后的类型；元组解构只有
  `head->init` 有值。
- `ub_ignored` 只看源码行文本（不依赖 AST），可原样保留。

### 1.3 `examples/stdub.c6`

| 位置 | 行号 | 依赖 |
|---|---|---|
| 编译说明/imports | 14-23、33-38 | 直接 `import std.analysis.ub/parse/lex`；编译命令列 `parse.c6` 等 |
| 演示样例 | 41-56 | 9 条预期发现（一定 8、可能 1） |
| `Stats` | 59-67 | total/certain/possible/suppressed/not_analyzed/unproven/oom |
| `analyze` | 215-287 | Arena 估算 `len*512 + 4MB`，上限 512MB，可用 `C6_STDUB_ARENA` 调（217-228）；`ub_open` 240、`ub_run` 241；按 `Finding` 字段打印 242-263；统计 264-268；`ub_program` 取 `p->nerrl/errl/errc` 打印「没看懂」位置 269-285 |
| CLI 选项 | 302-333 | `-h`、`-q`、`-W`、`-S`、`-n N`；未知选项退出 2 |
| 演示/文件分支与退出码 | 348-400 | 演示汇总；`-W` 下 not_analyzed→2、possible→1；oom→2；否则 certain>0→1 |

### 1.4 `tests/regression.sh` 与构建/调用链

| 位置 | 行号 | 内容 |
|---|---|---|
| `C6_STD_TARGETS` / `C6_TEST_ALL` | 47 / 49 | 含 `std-ub` |
| `std-ub)` | 575-579 | 编译 `examples/stdub.c6 std/analysis/ub.c6 std/analysis/parse.c6 std/analysis/lex.c6 std/core/mem.c6 std/core/types.c6 std/text/str.c6 std/os/fs.c6 std/os/walk.c6 std/os/path.c6`（577）；运行允许退出码 ≤1（578） |
| `stdtest)` 的 `-test` 依赖表 | 649-943 | `std/analysis/lex.c6` 934、`parse.c6` 935、`ub.c6` 936；第 942 行统一 `-test $f $deps` |
| `ubcheck)` | 945-952 | 先跑 `std-ub`，再 `stdub -W std`，要求退出码 0 |
| CMake/CTest | `cmake/C6Testing.cmake:62,68`；`cmake/C6CCheck.cmake:91-95` | `ubcheck`/`safegate` 为 aux；`ubcli` 跑 `tests/ub-check.sh` |
| c6c 边界 | `c6c/src/main.c6:1845-1870,1929`；`tests/ub-check.sh` | `--ub`/`-fub` 只 fork/exec `stdub`，不编译、不落 `.o`；退出码照抄 |
| 其它入口 | `c6c/tests/std-tests.sh` | 对 `std/**/*.c6` 逐个 `c6c -fsyntax-only`；新增 `ast.c6` 会自动纳入 |
| 模块编号表 | `tcc/tccgen.c:13109-13111`；`docs/reference/grammar.md:1298`；`CHANGELOG.md:2075` | `std.analysis.lex/parse/ub` 已占 0x615a/0x615b/0x615c；新模块 `std.analysis.ast` 需登记编号（c6c 侧也核对） |

`parse_program` 的实际调用方：`ub.c6:2702`、`parse.c6` 自测（`pp` 2186）、
`docs/ubcheck.md:188`；`examples/stdub.c6` 虽然 import 了 `parse`，但只通过
`ub_program()` 读错误账，不直接调用 `parse_program`。`ub_set_program` 的调用方
是文档示例与未来外部工具（当前仓库内无其它 `.c6` 调用）。

## 2. 字段映射表

> 说明：新 AST 只有语法；下表「新节点」只写 `Ast*` 种类，具体字段名待 `ast.c6`
> 落地后核对。旧结构体里凡是「语义结果」的字段都标了需要语义层补。

### 2.1 `Type` → `AstType`

| 旧字段 | 新对应 | 备注 / 缺口 |
|---|---|---|
| `kind` | `AstType.kind`（`AT_INT`/`AT_PTR`/`AT_ARRAY`/`AT_SLICE`/`AT_STRUCT`/`AT_UNION`/`AT_ENUM`/`AT_NAMED`/`AT_FUNC`/`AT_TUPLE`/`AT_MANAGED`/`AT_GENERIC`/`AT_TYPEOF` 等） | `TY_UNKNOWN` 映射到 `AT_NAMED`（未解析名字）或语义层未知态；`TY_BOOL` 用 `AT_INT(1, unsigned)` 还是独立 bool 需确认 |
| `size` | `AstType.size`（可填） | **新 AST 不自动求值**；结构体布局、数组大小、指针/切片/元组/managed 大小由语义层填，未知保持 -1 |
| `bits`、`is_unsigned` | `AT_INT(bits, unsigned)` | 直接映射；`AT_NAMED` 名字（`u64`/`size_t`…）仍需 UB `type_bits` 名字回退 |
| `elem` | `AT_PTR`/`AT_ARRAY`/`AT_SLICE` 的 `elem`；`AT_MANAGED` 的内层 | `TY_FUNC.elem`（返回类型）→ `AT_FUNC` 的返回类型 |
| `n_elem`、`n_known` | `AT_ARRAY(elem, n_elem, has_len, len_expr)` | `len_expr` 保留表达式；**常量折叠要语义层重做**（enum 常量、`sizeof`、算术、const 变量） |
| `name` | `AT_STRUCT`/`AT_UNION`/`AT_NAMED` 的 `name` | 旧 `TY_UNKNOWN` 靠 `name` 认位宽；新 AST 同样要保留 |
| （无） | `AT_TUPLE`、`AT_GENERIC`、`AT_TYPEOF`、`AT_MANAGED` | 旧 parse 把它们压成 unknown/指针；新语义层要决定：元组布局、泛型实例化大小、typeof 求值、managed 当指针（8 字节）还是独立语义 |
| `T!error` | `AstType` 是否带 error 标记？ | 旧 parse 直接跳过（784-789）；新 AST 若只有 `AT_NAMED("error")` 或独立标记，UB 需明确「不改变 UB 大小」 |
| struct 布局 | `AT_STRUCT` 的字段列表 + 语义层 | 旧算法：自然对齐、对齐上限 8、未知成员→-1（645-731）；**packed/bitfield/模板/泛型实例** 仍需处理或标未知 |
| `bf16` | `AT_NAMED("bf16")` 或新标量类型 | 旧 parse 不认，大小 -1；语义层应给 2 字节（`docs/reference/grammar.md:887`） |

### 2.2 `Node` → `AstExpr`

| 旧 `NodeKind` | 新 `AstExpr` | 注意 |
|---|---|---|
| `ND_UNKNOWN` | 新 AST 列表里无对应 | 需要显式「错误占位」或依赖 `AstUnit.nerr` + 不生成节点；**不能让 ub 把未知节点当空表达式静默通过** |
| `ND_NUM`/`ND_FLOAT`/`ND_CHAR`/`ND_STR` | 字面量节点 | 保留 `ival`/`bits`/`is_unsigned` 等元数据或由语义层补；f-string 现在是字符串节点（1177-1185），新 AST 有 `f-string` 节点与 `AstFStrPart`，插值表达式首次可见 |
| `ND_IDENT` | `ident` | 名字视图；无符号绑定结果，UB 仍用名字查自己的 `Var` 表 |
| `ND_BIN` | `binary` | 运算符枚举替代 `OpId`；优先级已由树体现 |
| `ND_UN`（`name` 为 `&`/`*`/`new`/`@`） | `unary`（`&`/`*`）；`new`、`@` 需确认 | **新 AST 列表未显式列 `new` 节点**；`@` 是托管解引用/引用；UB 的 `chk_un` 只认 `*` |
| `ND_ASSIGN` | `assign` | 复合赋值运算符需保留 |
| `ND_COND` | `cond` | 分支状态快照/合并 |
| `ND_CALL` | `call` | 参数链 `next` → 新 AST 子节点列表；方法调用/`->` 区分 |
| `ND_INDEX`（普通） | `index` | 保留 `a`/`b` |
| `ND_INDEX` + `OP_RANGE` | `slice`（`lo`/`hi` 可缺省） | 旧 `b`/`c` 是两端；新节点需保留缺省 lo/hi 语义 |
| `ND_MEMBER`（`OP_PTR`/`OP_NONE`） | `member` | 保留 `.`/`->` 区分；`c->in_callee` 依赖 |
| `ND_CAST`（右边非 `{`） | `cast` | 类型 `AstType` |
| `ND_CAST`（右边是 `ND_INIT`） | `compound lit` | 旧代码把复合字面量塞在 `ND_CAST`（1426-1431），新 AST 分开 |
| `ND_SIZEOF` | `sizeof` | 旧 `node_const_int` 不折 `sizeof`；语义层应折成常量 |
| `ND_COMMA` | `comma` | 求值顺序 |
| `ND_INIT` | `init list` / `designated` | 旧 parse 只支持无指定初始化；新 AST 支持 designated，UB 需遍历字段值 |
| `ND_POSTFIX` | `postfix` | 自增/自减 |
| （无） | `try`/`catch`/`await`/`iserr`/`err`/`fn lit`/`tuple lit`/`stmt expr`/`f-string` | 旧 parse 或丢弃（try/await/spawn 1396-1402）、或整段跳过（fn lit 1097-1118）、或只当字符串（f-string）；**UB 必须决定每个新节点是分析子表达式还是显式标未覆盖** |

### 2.3 `Stmt` → `AstStmt`

| 旧 `StmtKind` | 新 `AstStmt` | 注意 |
|---|---|---|
| `ST_BLOCK` | `block` | `Stmt.next` 链 → 新 AST 子语句列表；需要适配遍历 |
| `ST_DECL` | `decl`（或元组模式） | 旧 `sym` 链含多声明符/元组解构；新 AST 有 `AstDecl var`，元组解构模式需确认落点 |
| `ST_EXPR` | `expr`（含空语句 `;` 是 `empty`？） | 旧空语句也建 `ST_EXPR`（1709-1710） |
| `ST_IF`/`WHILE`/`DO`/`FOR`/`SWITCH` | `if`/`while`/`do`/`for`/`switch` | `for` 的 `init/cond/step` 要保留声明与表达式 |
| `ST_CASE`/`DEFAULT` | `case`/`default` | 旧 `case` 支持 `...` 范围（1784） |
| `ST_RETURN`/`BREAK`/`CONTINUE`/`GOTO`/`LABEL` | `return`/`break`/`continue`/`goto`/`label` | `goto`/label 名字旧放在 `cond`（1816/1906） |
| `ST_DEFER`/`ERRDEFER` | `defer`/`errdefer` | 旧可挂表达式或块（1828-1832）；UB 把 `errdefer` 与 `defer` 同待遇（2595-2609），语义上需复核 |
| `ST_TRY` | `try`/`catch` | 旧 catch 体跳过（1840-1846）；新 AST 有完整 catch，UB 需处理或记账 |
| `ST_FOREACH` | `foreach` | 旧 `sym` 存 1/2 个绑定、`cond2` 存区间上界（1851-1894）；新 AST 应给绑定列表/迭代对象/区间 |
| （无） | `empty`/`err`/`co`/`spawn`/`task`/`thread`/`destruct`/`asm` | 旧 parse 无或误解析（`asm`→`ST_EXPR` 1896-1901）；新 AST 新增节点必须显式处理，不能落 `default` 静默跳过 |

### 2.4 `Sym` / `Func` / `Program` → 新 AST + 语义层

| 旧结构 | 新 AST 对应 | 需要语义层自建 |
|---|---|---|
| `Sym`（LOCAL/PARAM/GLOBAL/FUNC/TYPEDEF/TAG/ENUMCONST） | `AstDecl`（var/func/typedef/struct/union/enum/test/macro）、`AstParam`、`AstField`、`AstEnumItem` | **新 AST 没有符号表**：需从声明/参数/字段/enum 项重建符号表与作用域链；enum 值要常量折叠并自动递增；`is_static` 从声明存储类取；`init` 从 `AstDecl` 初始化式取 |
| `Func`（name/ret/params/body/line/col/next） | `AstDecl func` + `AstParam` + `AstStmt block` | 函数表（含原型/定义、`test` 块是否当函数、跨函数内联目标）需语义层建；`Func.next` → 新 AST 声明列表 |
| `Program`（funcs/syms/nerr/nfunc/nstmt/first_err_*/errl/errc/nerrl/imports） | `AstProgram.units` / `AstUnit`（path/module/decls/imports/nerr/errl/errc/nerrl/next） | 函数表/符号表/计数由语义层汇总；`nfunc/nstmt` 可重新计数；`first_err` 文本可保留在兼容层；`imports` 从 `AstUnit.imports` 或 `AstDecl import` 取；多 unit 时聚合 `nerr/errl/errc` |

### 2.5 新 AST 没有、需要 ub 自建或 parse 补充语义层的信息

| 项 | 旧实现位置 | 迁移方案 / 风险 |
|---|---|---|
| `Type.size` / 结构体布局 | `parse.c6:260-310, 645-731` | 语义层 `sema` 计算：基本类型、指针 8、切片 16、数组 elem×len（仅 `has_len`）、struct/union 自然对齐（上限 8）、enum 4、tuple、managed=8；未知→-1 |
| 数组长度常量折叠 | `parse.c6:564-643`（`ps_const_int`） | 语义层折叠 `AstArray.len_expr`；补 `sizeof`、enum 常量、const 变量（可选）、算术/强转；结果写回 `n_elem/has_len` 或 side table |
| 符号表 / 作用域 | `Program.syms` + `prog_find`（388-410） | 语义层建全局/函数/块作用域；至少支持全局、函数参数、局部声明、enum/typedef/tag；处理遮蔽与 `_` |
| 函数表与跨函数内联 | `Program.funcs`、`find_func`（1851）、`try_inline`（1911） | 语义层建函数表（名字→定义/原型/参数类型）；保留深度 3/预算 200/≤48 语句的预算与递归保护 |
| `Fix.code` 需要的源码原文 | `Node.text` + `ps_span`（446）、`ub_snip`（696） | 新节点带 `line/col/text`；确认**所有**表达式/声明/语句节点都填 `text`，缺失时退回 `line_at(u->src,line)`；多行代码拼接仍由 ub 生成 |
| `// c6ub-ignore` / `/// c6ub-proven` | `ub_ignored`（675-694） | 不依赖 AST，保留 `line_at(u->src, line-1..line)` 扫描即可；新 AST 注释节点可选但不必依赖 |
| 未知构造记账 | `ps_err`（413-429）、`Program.nerr/errl/errc/nerrl` | 新 AST `AstUnit` 同名字段要承接；**必须合并**语法错误 + 语义未解析/UB 未覆盖节点，不能只看 `nerr` |
| `imports` 依赖解析 | `Program.imports[64]`（212-213、2130-2147） | `AstUnit.imports` / import 声明保留顺序与名字；若仍做依赖解析，需保留去重/上限策略；stdub 目前只记录不解析 |
| `_` 占位 | `ps_tuple_decl`（1632-1636 丢弃空名） | 新 AST 元组模式要保留 `_`；语义层不为它建变量，UB 不查它 |
| `new T` 表达式 | `parse.c6:1159-1176`（`ND_UN` name `"new"`） | 新 `AstExpr` 列表未列 `new`；需确认用 unary/独立节点；UB 当前不把 `new` 当堆分配，迁移后至少保持不误报并记账 |
| `sizeof` 常量 | `parse.c6:1378-1394`；`node_const_int` 未覆盖 | 语义层把 `sizeof(type/expr)` 折成常量（按 `AstType.size`），用于数组长度/堆大小/下标 |
| 元组解构 | `ps_tuple_decl`（1614-1648） | 旧只把 `init` 挂 head；新 AST 需表达「模式 ↔ 右值」；UB 要处理每个绑定变量的类型/初始化 |
| `foreach` 绑定 | `parse.c6:1851-1894`；`ub.c6:2615-2620` 只 `var_get` 第一个绑定 | 新 AST 给出绑定列表与 iterable/range；UB 至少遍历所有绑定、评估 iterable/区间，并考虑元素大小/范围 |
| 宏 / 泛型 | `macro` 被当函数（`ps_typespec`/`ps_toplevel`）；模板参数/泛型实参跳过（658-664、888-895） | 新 AST 有 `AstDecl macro`/`AstMacroParam`、`AstGenParam`/`AstGenArg`/`AT_GENERIC`；UB 需决定宏体不分析且显式记账，泛型实例大小未知或按实参实例化 |
| managed / slice / tuple / enum / bf16 / typeof | `@T`→ptr（834-840）、切片 16、元组 unknown、enum 4、bf16 unknown | 语义层统一映射到 `AstType`；未知类型保留名字供 `type_bits` 回退 |
| 函数字面量 / 闭包 | `ps_try_skip_fn_lit`（1097-1118）静默跳过 | 新 AST `fn lit` 完整；UB 要么分析体（可能引入局部/捕获状态）要么显式标未覆盖；`closure` 关键字现被当限定符跳过（822-827） |
| async / co / spawn / task / thread | `async`/`await`/`spawn` 解包（1396-1402）；`co/task/thread` 软关键字误解析 | 新 AST 有 `await`/`try`/`co`/`spawn`/`task`/`thread`；UB 需处理表达式内子表达式、线程入口（`UB-RACE` 可能从 `spawn` 语句发现） |
| err / iserr / catch | `err` 目前当普通调用；`iserr()` 当调用；catch 体跳过 | 新 AST 有 `err`/`iserr`/`try`/`catch`；UB 需遍历参数/体并决定错误路径语义 |
| f-string 插值 | lex 整段当字符串（`lex.c6:334`）；parse 当 `ND_STR`（1177-1185） | 新 AST 拆出 `AstFStrPart`；UB 需遍历插值表达式（可能含 `free`/下标） |
| 指定初始化 / 语句表达式 | designated 目前报错记账；`({ ... })` 解析受限 | 新 AST 有 `designated`/`stmt expr`；UB 遍历子表达式 |
| `T!error` | 跳过（784-789） | 新 AST 需保留或明确忽略；不影响 UB 大小但影响 `try`/错误路径 |
| interface / asm / test | interface 跳过（2162-2171）、asm 空（1896-1901）、test 当函数（1971-1984） | 新 AST 有 interface/test/asm；test 是否继续分析需定策略（当前 ubcheck 依赖它扫 test 块）；interface 方法体与 asm 要显式记账 |

## 3. 兼容性约束

### 3.1 对外 API 尽量不变

| 模块 | 保持不变 |
|---|---|
| `std.analysis.parse` | `parse_program(Arena *, Str) -> Program *`、`parse_errors(Program *)`、`node_const_int(Program *, Node *, i64 *)`、`prog_find`、`prog_is_typename`；`Program`/`Func`/`Sym`/`Stmt`/`Node`/`Type` 字段在过渡期保留（可作为兼容视图/适配层） |
| `std.analysis.ub` | `ub_opts_default`、`ub_open`、`ub_set_program`、`ub_run`、`ub_findings`、`ub_count`、`ub_suppressed`、`ub_out_of_memory`、`ub_unproven`、`ub_accesses`、`ub_not_analyzed`、`ub_program`、`ub_check_name`/`title`、`ub_conf_name`、`ub_fix_name` |
| 记录结构 | `UbOpts`（max/quiet_uncertain/audit_unproven）、`Finding`（check/conf/file/line/col/snippet/msg/fix/next）、`Fix`（shape/line/text/code）、`UbCheck`/`Conf`/`FixShape` 值不变 |
| CLI | `stdub` 输出格式 `文件:行:列: 一定/可能 [UB-XXX] 标题`、修法/代码栏、汇总行、退出码 0/1/2、`-W`/`-S`/`-q`/`-n`、`C6_STDUB_ARENA`、`ub_program()` 的错误位置打印 |

### 3.2 构建与回归接线

- `tests/regression.sh:577` 的 `std-ub` 编译命令加入 `std/analysis/ast.c6`；依赖表
  934-936 增加 `ast.c6` 条目并给 `parse.c6`/`ub.c6` 的 `deps` 补上它（依赖以
  `ast.c6` 实际 import 为准，至少含 `lex.c6`、`core/mem.c6`、`text/str.c6`）。
- `ubcheck`（945-952）会跑 `stdub -W std`，**新 `ast.c6` 自身也会被扫**：它必须
  在当前 UB 规则下 0 发现、0「没看懂」，否则门禁失败；必要时在 `ast.c6` 中避免
  触发当前检查器的写法，或先完成对应检查迁移。
- `stdtest`（649-943）会自动发现并跑 `ast.c6` 的 test；`c6c/tests/std-tests.sh`
  也会自动编译它；`docs/stdlib.md` 的模块表/测试计数需同步。
- 模块编号：`tcc/tccgen.c:13109-13111` 的 std 模块表与 `grammar.md:1298` 的编号池
  需为 `std.analysis.ast` 留位（并核对 c6c 侧是否需要同一张表）。
- `examples/stdub.c6` 的 import 可保留 `parse`/`ub`，新增 `ast` 仅在需要直接用 AST
  时加；过渡期不改变其编译参数（除 regression.sh 增加 `ast.c6`）。

### 3.3 `parse_program` 调用方过渡

- 方案 A（推荐）：`parse_program` 内部改用 `AstBuilder` 构建完整 AST，再经
  `Program` 兼容视图/转换层返回，旧调用方不改；方案 B：保留旧 `parse_program`，
  新增 `parse_ast` 返回 `AstUnit/AstProgram`，`ub.c6` 切换后再让旧入口转发。
- `ub_set_program(u, p)` 签名不变；`Program` 若内部持有 `AstUnit *`，`ub_run` 可
  优先走新遍历；外部仍可传旧 `Program`（适配层转换或双表示）。

### 3.4 测试保留/改写策略

- `parse.c6` 现有 **8 个 test 块**直接断言旧内部结构（`Program.funcs`/`Sym.type`/
  `Stmt.kind`/`Node.kind`/`Node.text` 等）：过渡期靠兼容 `Program` 视图保证全绿；
  切换后改写为 `Ast*` 等价断言（覆盖点不变：函数/数组/切片/struct 大小/enum 折叠/
  强转/复合字面量/c6 语句/元组/import/坏源码记账）。
- `ub.c6` 现有 **35 个 test 块**只通过公开 API 和 `Finding` 字段断言（只读
  `f->check/conf/fix/line/msg/snippet`），**无需改写**，作为迁移回归锚点。
- `docs/stdlib.md:562-564` 的 28/43/71 计数与源码 6/8/35 不一致：迁移时一并修正
  文档或确认是否按断言数口径生成；验收以 `stdtest` 实际输出为准。

## 4. 分步重构方案

| 步骤 | 内容 | 验收命令 |
|---|---|---|
| 0. 基线 | 记录当前 `parse`/`ub` 测试、`std-ub` 演示输出、`ubcheck` 结果；确认无未提交噪声 | `./tcc/c6 -B tcc -I . -test std/analysis/parse.c6 std/analysis/lex.c6 std/core/mem.c6 std/text/str.c6`；`./tcc/c6 -B tcc -I . -test std/analysis/ub.c6 std/analysis/parse.c6 std/analysis/lex.c6 std/core/mem.c6 std/text/str.c6`；`tests/regression.sh std-ub`；`tests/regression.sh ubcheck` |
| 1. 新 AST 落地并稳定 | 完成 `std/analysis/ast.c6`（Arena 零堆、AstBuilder、全部节点、`AstUnit` 错误账）；补自身 test；登记模块编号；确保它本身过当前 `stdub -W` | `./tcc/c6 -B tcc -I . -test std/analysis/ast.c6 <ast 依赖>`；`cmake --build build --target std-ub`；`./build/stdub -W std/analysis/ast.c6`（0 发现、0 没看懂）；`c6c/tests/std-tests.sh -j N`（全 std 语法通过） |
| 2. `parse.c6` 内部改用 `AstBuilder`/`AstUnit` | `parse.c6` 产出完整 AST，再用兼容转换层填回 `Program`/`Func`/`Sym`/`Stmt`/`Node`/`Type`；对外签名不变；`regression.sh` 加 `ast.c6` 到 `std-ub` 编译与 deps；旧 parse 8 个 test 先不改 | `tests/regression.sh std-ub`；`tests/regression.sh ubcheck`；`stdtest` 中 parse/ub 两行全绿；`./build/stdub` 演示输出仍为 9 条（一定 8、可能 1） |
| 3. 语义整理层 | 新增独立语义整理（可在 `parse.c6` 内或新模块，如 `sema`）：从 `Ast*` 建符号表/作用域、类型大小与结构体布局、数组长度与 `sizeof` 常量折叠、函数表、枚举值、`imports`；把 UB 需要的语义挂到 side table/兼容 `Type`；对未解析类型/未覆盖节点产生「未检查」计数 | 新增 sema 单测（类型大小/布局/常量折叠/作用域）；`parse`/`ub` 原 test 全绿；`tests/regression.sh ubcheck`；对 `std/` 抽样对比迁移前后 `ub_accesses()`/`ub_unproven()`/发现数 |
| 4. `ub.c6` 改用新节点遍历 | 先加适配遍历器把 `AstExpr/AstStmt` 映射为现有检查函数，逐检查迁移（先常量/算术/下标/解引用，再 free/别名/跨函数/线程/审计）；对每个新 `Ast*` 节点显式处理或计入未覆盖；`ub_stmt`/`ub_expr` 禁止静默 `default` | 每迁一类跑 `ub.c6` 35 个 test + `tests/regression.sh std-ub` + `ubcheck`；`tests/run-tests.sh`（或相关子集）；`tests/ub-check.sh`（c6c `--ub` 路径） |
| 5. 清理旧结构 | 删除 `parse.c6` 旧 AST 构造（或把 `Program` 缩成薄兼容壳并标废弃）；改写 parse 8 个 test 到 `Ast*`；更新 `docs/ubcheck.md`/`docs/stdlib.md`/`examples/stdub.c6` 注释与编译命令；清理双份节点内存 | `tests/regression.sh std-ub`、`ubcheck`、`stdtest`；`c6c/tests/std-tests.sh`；`tests/run-tests.sh`；`cmake --build build --target safegate`（若环境具备） |

## 5. 风险与开放问题

### 5.1 最大风险

1. **「解析通过」被误当成「检查过了」（静默漏检）**：新 AST 只有语法；若语义层
   拿不到 `Type.size`/数组常量/符号解析，或 `ub_expr`/`ub_stmt` 的 `default:` 跳过
   新节点，`nerr` 可能变成 0 而实际没查，`ubcheck`/`-W` 会假通过。旧 parse 已有
   静默跳过先例（interface、fn lit、catch 体、struct 方法、f-string 插值都不记
   `nerr`）。必须建立「语法错误 + 语义未解析 + UB 未覆盖节点」统一账本，由
   `ub_not_analyzed()` 汇总；`-W` 继续把非 0 当失败。
2. **旧检查器对新 AST 形状的隐含假设**：UB 依赖 `Node.name` 区分 `&`/`*`/`new`/`@`、
   `ND_INDEX.op==OP_RANGE`、`ND_CAST` 兼作复合字面量、`Node.next` 参数/初始化链、
   `Sym.init` 只挂 head 的元组解构、`Func` 表与 test 块、`foreach` 只取第一个绑定；
   同时新语法（宏、泛型实例、managed/slice/tuple/bf16、async/co/task/thread、
   err/iserr/catch、defer/errdefer、f-string 插值、designated init、stmt expr、
   `new T`、`sizeof`、`_`）在旧 parse 里多数被跳过/误解析。直接切换会同时产生
   漏检和误报，必须逐节点列「分析/不分析/记账」清单并保留现有 35 个 ub test 作锚。
3. **兼容与资源边界**：过渡期双份 AST/适配层会放大 Arena 占用（`stdub` 按
   `len*512 + 4MB`、512MB 封顶，OOM 直接退出 2，见 `examples/stdub.c6:217-228`、
   `ub.c6:444-461`）；新 AST 节点带 `text` 且节点种类更多，节点体积需实测并调整
   估算。新增 `ast.c6` 还要登记模块编号、改 `regression.sh` 编译/依赖、自身通过
   `ubcheck`，并处理 `docs/stdlib.md` 测试计数与源码不符的问题。

### 5.2 开放问题

- `ast.c6` 落地后的实际字段：`AstStmt` 是否保留 `next` 链还是子列表？`AstExpr`
  如何表达 `new T`、`T!error`、`@T` 托管引用、`_` 占位、元组解构模式、语句表达式、
  指定初始化、`f-string` 各部分？`AstUnit.nerr` 是否包含词法错误与语义错误？
- `AstType.size` 由谁填：`AstBuilder` 只建语法，还是提供可选 `resolve` 钩子？
  `AT_ARRAY.len_expr` 与折叠后的 `n_elem/has_len` 是否分两个字段？`AT_GENERIC`
  是否保留实例化实参（用于 `Buf@(int,4)` 大小）？`AT_MANAGED` 的 UB 语义按指针还是
  独立对象？语义层放 `parse.c6` 内部兼容转换、独立 `sema` 模块，还是 `ub.c6` 内建？
  若新增 `std.analysis.sema`，同样要登记模块编号并纳入 `stdtest`/`ubcheck`。
- 宏/泛型/async/interface/asm/closure 的 UB 策略：是「不分析但计入未检查」还是
  「分析实例化/宏展开后的形态」？当前 `ubcheck` 能通过 `std/`，说明这些构造在
  std 里的当前形态没有触发 `nerr`；迁移后若收紧记账，`ubcheck` 可能新增
  「没看懂」而失败，需要一次性清理或保留旧口径并在文档说明。
- `test` 块是否继续纳入 UB 分析：现在 `parse` 把 `test "..."` 建成 `Func`
  （1971-1984），`ubcheck` 会检查它们；新 AST 的 `AstDecl test` 需保持同等覆盖。
  `errdefer` 与 `defer` 当前在 UB 里同待遇（`ub.c6:2595-2609`）；是否借迁移修正
  （`errdefer` 只在错误路径释放）需单独确认，避免改变现有回归预期。

### 5.3 与 c6c 内置 UB 的边界

- 现有实现里 `c6c --ub`/`-fub` 只是把参数转交 `stdub`（`c6c/src/main.c6:1845-1870,
  1929`），`tests/ub-check.sh` 锁定退出码与「不编译、不落 `.o`」；`cmake/C6CCheck.cmake:91-95`
  的 `ubcli` 跑这条回归。
- 提议边界：静态 UB 分析继续由 `std.analysis.ast` + `parse` + `ub`（+ 语义层）唯一
  实现；c6c 的 `--ub` 保持转发，不在编译器内复制一套 AST/检查规则；c6c 的运行时
  `-b`（`safegate` 覆盖）仍是独立层，与静态层正交。`c6c-ub-check-design.md` 若后续
  加入「c6c 内置静态 UB」方案，应复用同一 `std.analysis.ast` 或调用 stdub。

## 6. 实现记录：parse 语义类型层补齐 L6（对齐/严格别名信息）

> 注：本节原本计划写在 `docs/design/ub-complete-design.md` §3 P2，但仓库里没有
> 该文件（`docs/design/` 下与 UB 相关的设计文档是 `ub-ast-migration.md` 与
> `c6c-ub-check-design.md`），因此实现记录落在这里。

### 6.1 做了什么

`std/analysis/parse.c6` 的语义视图 `Type` 从「只有 `kind`/`bits`/`n_elem`」扩成
完整的类型/布局/对齐/严格别名层，为 `ub.c6` 后续接入 `UB-ALIGN`/`UB-STRICTALIAS`
提供准确信息（本次只补 parse 层，不改 `ub.c6` 的检查开关）：

- `Type` 新增字段（保留旧字段名与含义）：`align`（0=未知、1=无对齐要求）、
  `is_signed`/`is_const`/`is_volatile`/`is_enum`/`is_packed`/`is_union`/`is_func`/
  `is_closure`/`is_tuple`/`is_slice`/`is_managed`、`TypeField *fields` + `nfields`、
  `Type *underlying`（typedef/enum 底层）、`array_known`（数组长度是否已知）。
- x86-64 SysV 基础宽度/对齐：`char`/`bool` 1/1、`short` 2/2、`int` 4/4、
  `long`/`long long` 8/8、`float` 4/4、`double` 8/8、`long double` 16/16、
  `bf16` 2/2、指针 8/8、切片 16/8、`void` size 0 align 1、未知 `-1/0`。
- 标准别名表：`u8`…`u64`、`i8`…`i64`、`f32`/`f64`、`usize`/`isize`、
  `size_t`/`ssize_t`/`ptrdiff_t`/`uintptr_t`/`intptr_t`、`byte` 等，即使源码没有
  `typedef` 也能直接解析；8 位字符别名 `underlying` 指向字符类型。
- 布局：struct/union 按 SysV 算 padding；位域非 packed 按存储单元（同 `bits`
  相邻打包、零宽位域强制对齐到该类型边界），packed 按位紧排；支持
  `__attribute__((packed))` / `((aligned(N)))`（前/后位置、字段级属性）；
  数组/tuple/嵌套匿名聚合（`type_find_field`/`type_field_offset` 递归查找）；
  typedef 别名包装带 `underlying`；`typeof(expr)` 取表达式语义类型；泛型实例按
  「模板名 + 规范化实参签名」缓存（先占位防递归，嵌套同名形参按外层环境求值），
  按模板字段做实例布局；enum 默认 `int` 4/4，值超出 `int` 范围取 `long` 8/8。
- `node_const_int` 支持 `sizeof(type/expr)`、`_Alignof(type/expr)`、enum 常量、
  typedef、算术与强转（`sizeof` 局部变量在解析中/解析后都能查）。
- 公开 API：`type_align_of`/`type_size_of`/`type_find_field`/`type_field_offset`/
  `type_is_compatible`/`type_alias_compatible`/`type_is_char`/`type_is_integer`/
  `type_is_pointer`/`type_is_scalar`/`type_is_aggregate`/`type_is_void`/
  `type_is_float`/`type_can_align`。
- 严格别名口径（C99 6.5p7）：同类型/兼容（忽略 const/volatile，typedef/enum 走
  `underlying`）、同 bits 的有/无符号对应类型、字符类型（`char`/`signed char`/
  `unsigned char`/`u8`/`i8`/`byte`/`int8_t`/`uint8_t`）、聚合递归含兼容成员、
  union 成员放行、指针仅一侧 `void*` 放行；未知类型按兼容处理（不误报）。

### 6.2 边界与兼容

- 只增字段/辅助函数，旧字段名与含义、旧公开 API、`AstType`/`AstProgram` 双产物
  均未改；`ast.c6`/`ub.c6`/`cfg.c6`/`emitc.c6`/`pp.c6` 未动。
- 布局按 x86-64 SysV 近似（不含位域跨存储单元打包、MSVC 规则、`_Alignas` 声明级
  对齐、`#pragma pack`）；未知/未解析类型一律 `size=-1 align=0`，调用方需自己
  处理未知而不是当 0。
- 属性捕获用 `Program` 内的 side table（按 `AstType*`/`AstDecl*` 记 packed/aligned），
  不改变 AST 结构；泛型实例化期间跳过 AstType 缓存与属性记录，避免污染模板。
- `ub.c6` 的 `UB-ALIGN`/`UB-STRICTALIAS` 检查本次未接入（见 `docs/ubcheck.md` §9
  第 6 条）；`stdub` 演示仍为 9 条（一定 8、可能 1），`stdub -W std` 0 发现、
  0 没看懂。

### 6.3 验证

- `std/analysis/parse.c6`：新增 3 个 test 块（基础类型/别名/指针切片函数指针
  数组 tuple；padding/位域/union/packed/aligned/嵌套/enum/typedef/typeof/泛型；
  `sizeof`/`_Alignof` 折叠 + 严格别名正反例），58 test(s), 0 failure(s)。
- `std/analysis/ub.c6`：98 test(s), 0 failure(s)（含被一并跑到的 parse 新测试）。
- `stdub` 演示 9 条（一定 8、可能 1）；`stdub -W std` rc=0、0 条发现、0 没看懂。
