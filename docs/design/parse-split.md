# parse.c6 拆分设计（28.9k 行 → 15 段）

## 1. 目标

`c6c/src/parse.c6` 一个文件 28,889 行（653 KB），是全仓最大的源码文件，也是
唯一大到影响导航/检索/评审的文件。把它按语义切成 15 段，每段 ≤ 3.3k 行：

- **行为零变化**：只做行区间搬移，不重命名、不调整语句、不增删代码。
- 构建方式不变：c6c 仍然是**单 TU**（`src/c6c.c6` 串起所有 `#include`），
  拆分只把一段连续文本切成多段，`#include` 顺序 = 原文件行序，所以
  "先声明后用"的顺序约束、共享全局状态、`#define` 可见性全部原样成立。
- `src/parse.c6` 保留为**入口薄壳**（文件头说明 + `#include` 顺序表），
  `src/c6c.c6` 不用改。

不在本次范围（并说明为什么）：

| 文件 | 行数 | 不拆的理由 |
|---|---|---|
| `c6c/lib/rt.c6` | 7048 | 它是**发布物**（`c6c.yaml` 的 `pkg_files` 把 `lib/rt.c6` 装到 `c6/lib/rt.c6`），被自动 include 进每个用户 TU；拆它要改打包/安装/find_runtime，与本任务无关 |
| `c6c/src/asms.c6` / `asmx.c6` | 5991 / 4953 | 已在常规规模（<6k），且是各自独立的后端/汇编器模块 |
| `c6c/src/pm.c6` | 3551 | 同上 |
| `docs/**/*.md` | — | 文档不做"行区间搬移"，另有任务 |

## 2. 切分表（1-based，含首尾行）

切点全部落在**文件顶层、brace 深度 0、`#if` 深度 0 的段注释边界**上
（已用词法感知的扫描器验证），因此不存在"切进函数体/未闭合 `#if`"的风险。

| # | 新文件 | 原行区间 | 行数 | 内容 |
|---|---|---|---|---|
| 1 | `src/parse_core.c6` | 1–302 | 302 | 文件头/`PA_LOOK`/后端声明/两遍发射（kernel DCE=2）/token 流/interface |
| 2 | `src/parse_gc.c6` | 303–1416 | 1114 | `@T` GC 描述符/模板 token 重放/最热的 token 谓词 |
| 3 | `src/parse_decl.c6` | 1417–2981 | 1565 | 类型说明符与声明符/多 TU/c6 角色宏 |
| 4 | `src/parse_const.c6` | 2982–5095 | 2114 | vreg 编译期常量值/async 状态机/字面量解码/常量表达式 |
| 5 | `src/parse_tmpl.c6` | 5096–7818 | 2723 | 方法表/模板表/前向 goto 清理审计/函数模板/函数字面量 |
| 6 | `src/parse_expr.c6` | 7819–11056 | 3238 | C99 `_Complex`/表达式/闭包/spawn·thread/托管引用 refcount |
| 7 | `src/parse_postfix.c6` | 11057–14109 | 3053 | `-b` 数组下标边界检查/整·浮点字面量/postfix |
| 8 | `src/parse_types.c6` | 14110–16398 | 2289 | `parse_typename`/f-string/sizeof/unary/整型提升与转换/二元·比较 |
| 9 | `src/parse_arith.c6` | 16399–17414 | 1016 | 复数值运算/乘加移位/关系·相等·位/短路/三元/赋值/`gen_expr` |
| 10 | `src/parse_stmt.c6` | 17415–19191 | 1777 | 语句入口/聚合初始化器/全局初始化器/地址常量 |
| 11 | `src/parse_init.c6` | 19192–22388 | 3197 | 初始化器叶子游标引擎/defer·errdefer/返回出口清理链合并 |
| 12 | `src/parse_asm.c6` | 22389–23751 | 1363 | 内联汇编文本与操作数/顶层 asm/pack 指令/interface 调用 |
| 13 | `src/parse_gen.c6` | 23752–25402 | 1651 | `gen_stmt`（块/if/while/for/switch/return/try/defer…） |
| 14 | `src/parse_toplevel.c6` | 25403–26198 | 796 | 顶层函数定义/原型/typedef/多层 VLA 形参 stride |
| 15 | `src/parse_data.c6` | 26199–28889 | 2691 | 数据段重定位/一次编译公共前半段（`pa_setup`）/多 TU 驱动 |

合计 28,889 行，与拆分前逐行对应。

`src/parse.c6` 拆后形如：

```c
/* parse.c6 —— 声明层 + 表达式/语句 → IR（流式，不建表达式树）。
 * 原 28,889 行的单文件已按语义切成 15 段（见 docs/design/parse-split.md）。
 * 本文件只留拆分说明 + #include 顺序表；顺序 = 原文件行序，不可调整：
 * c6c 是单 TU 构建，这些段共享全局状态，且"先声明后用"依赖行序。
 */
#include "parse_core.c6"
… 15 行，按上表顺序 …
```

每个 part 文件顶部加 3 行 banner 注释（文件名、原行区间、内容摘要），
banner 是注释，不影响预处理结果。

## 3. 验收标准

- **A1 预处理等价**（强等价证明）：`cc -x c -E -P src/c6c.c6` 的输出，
  拆前/拆后去掉所有空白字符后**逐字节相同**；非空行行数相同。
- **A2 构建**：宿主 cc 编 `src/c6c.c6` 成功，新增 warning 为 0（与基线集合相同）。
- **A3 差分**：新旧 c6c 二进制对语料（`tests/*.c6`、`tests/c6ext/*.c6`、
  `examples/*.c6`、`src/c6c.c6` 自编）的 `-S` / `-c` 产物逐字节相同；
  只有诊断里的 `文件:行` 允许不同（拆文件必然导致）。
- **A4 测试**：`tests/run-tests.sh` 全量：失败集合 ⊆ 基线失败集合（无新增失败）。
- **A5 门禁**：`cmake --build build --target fast` 通过；
  `stage1check`（c6c 自编自己）与 `selfhost`（fixpoint）通过。
- **A6 规模**：每个 part ≤ 3.3k 行（最大 3238）。
- **A7 文档**：本设计文档 + `docs/manual/bf16.md` 里 `c6c/src/parse.c6：func`
  的定位改成新文件名 + `c6c/docs/design.md` 加一条拆分说明。

## 4. 风险与对策

| 风险 | 对策 |
|---|---|
| 切点切进函数体/未闭合 `#if` | 切点只在段注释边界，且 A1/A2 立刻暴露 |
| 嵌套 `#include` 的相对路径解析（c6c 自己的 pp / tcc / 宿主 cc 三条链） | `pp.c6` 的 `find_include` 对 quoted include 先查"当前文件所在目录"；A2/A5 三条链都覆盖 |
| 诊断里的文件名/行号变了 | 已知且接受；A3 明确豁免，`tests/errors` 只断言消息片段 |
| `out/` 里已提交的构建元数据引用 `src/parse.c6` | 只影响 `out/CMakeFiles/VerifyGlobs.cmake` 这类生成物，CI 新建 `build/`，不碰 |
| 文档里大量 `parse.c6:NNNN` 行号引用失效 | 本表给出"行区间 → 文件"映射，按函数名 `grep` 即可；只在 bf16 手册与 c6c/design.md 做定点更新 |