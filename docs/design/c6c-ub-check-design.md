# c6c 内置 UB 检查（设计）

> **状态**：历史设计稿（**已废弃，未采用**）· **层**：编译器 / 分析 · **相关**：
> [ubcheck.md](../ubcheck.md)、[c6c-gap-fixes.md](c6c-gap-fixes.md) §5、[cli.md](../reference/cli.md)、
> `c6c/src/main.c6` 的 `c6c_run_ub`、`c6c/tests/ub-check.sh`、`tcc/tcc.c:557-633`
>
> 需求已改为交付**完整** UB 检查：唯一实现是 `examples/stdub.c6` + `std/analysis/*` 的
> 完整引擎，随 c6c 默认构建/安装（CMake target `stdub`，输出 `c6c/build/stdub`）；
> `c6c/src` 不保留内置 UB 规则，`--ub` 仍只 fork/exec stdub。本文保留作为当时 MVP 方案
> 的调研记录，§0–§8 的实现建议均已作废。

## 0. 结论（先看这段）

1. **现状不是「c6c 内置 UB 检查」**：`c6c --ub` 只是 `fork`/`execvp` 外部 `stdub`
   （`c6c/src/main.c6:1845-1907`），参数原样转交。默认构建（`C6_ENABLE_TCC=OFF`）里
   `stdub` **既不构建也不安装**（`cmake/C6Testing.cmake:136/231` 只在 TCC=ON 注册
   `std-ub`，`:295-317` 在 TCC=OFF 只打印「测试未注册」；`cmake/C6CCheck.cmake:91-93`
   自己写明这点；`cmake/C6Install.cmake:229-237` 只装 `c6c`）。**所以默认安装里 `c6c --ub`
   必然失败**（rc=2，`main.c6:1904-1906`）。
2. **推荐方案 C（混合，终点是 A）**：新增 C99 兼容的 `c6c/src/ub.c6`，**先用 c6c 前端现成的
   常量表/类型表做「常量可判定」那一层（9 类 = MVP）**，`--ub`/`-fub` 默认走内置、不编译、
   不产 `.o`；函数内数据流 5 类留到一期、跨函数/审计 2 类留到二期；`-S`（健全模式）在
   内置层还没做审计计数之前**拒绝假装通过**，转交外部 `stdub`（有就用，没有就 rc=2）。
   **不做**方案 B 的「把 std 的 AST+UB 引擎塞进 c6c」。
3. 兼容口径：`C6_STDUB` 非空 → 仍走外部（`ub-check.sh` 第 7、8 项因此原样全绿）；诊断首行、
   退出码（0/1/2）、`/// c6ub-ignore` / `/// c6ub-proven`、`-W`/`-S`/`-q`/`-n` 语义与
   `stdub` 对齐（`examples/stdub.c6:69-89`、`:353-400`）。

> 口径提醒：`docs/ubcheck.md` 正文写「十五类检查」，但表格是 **16 行**（`:100-115`），
> `std/analysis/ub.c6:70-88` 的 `enum UbCheck` 与 `:381-402` 的 `ub_check_name()` 也是
> **16 个编号**（含 `UB-RACE`、`UB-UNAUDITED`）。本设计按 **16 类** 编号讨论。

## 1. 现状盘点

### 1.1 `c6c --ub` 当前行为（逐条核对）

| 项 | 事实 | 证据 |
|---|---|---|
| 识别位置 | 只认 `argv[1]`，`setup_self_dir` 之后、`parse_args` 之前 | `c6c/src/main.c6:1929-1930` |
| 选项 | `--ub` / `-fub`；其余参数**原样**转交 stdub | `main.c6:1884-1886`、usage `:246` |
| 无源文件 | c6c 自己报错、退出 2，不调 stdub | `main.c6:1854-1860` |
| 查找顺序 | `$C6_STDUB` → `build/stdub` → `stdub` → `<c6c 同目录>/stdub`；设了 `C6_STDUB` 不再猜 | `main.c6:1861-1870` |
| 退出码 | 照抄子进程（`execvp` 失败返回 127 时试下一个候选） | `main.c6:1892-1899` |
| 找不到 | rc=2，提示 `make std-ub` 或 `C6_STDUB=` | `main.c6:1901-1906` |
| 不编译/不产 `.o` | 独立分支，不进 `M_*` 模式机 | `main.c6:1929-1930` vs `:21-32` |
| 回归 | `c6c/tests/ub-check.sh` 8 项；CMake target `ubcli` | `ub-check.sh:36-112`、`cmake/C6CCheck.cmake:94-95` |
| tcc 形态 | 同一套转交与同一处分派 | `tcc/tcc.c:557-633`、`:652-653` |

`ub-check.sh` 8 项：干净文件 rc0、越界 rc1 且含 `UB-OOB`、`-fub` 同义、无文件 rc2、不存在
文件 rc2、不落 `.o`、退出码与直跑 stdub 一致、`C6_STDUB` 指错 rc2 并点名。注意脚本第 13 行
的 `STDUB` 默认值是**开发机绝对路径**，`:18` 把它导出成 `C6_STDUB` —— **现有 8 项全部走外部
转交路径**，内置实现不能打破「`C6_STDUB` 非空 = 走外部」这条。

### 1.2 为什么它不算「c6c 内置 UB 检查」

- 检查逻辑 0 行在 `c6c/src/`：实现在 `std/analysis/ub.c6`（3455 行）+ `parse.c6`（2399 行）
  + `lex.c6`（793 行），c6c 只 `execvp`（`main.c6:1887`）。
- 默认构建/安装里没有那个二进制（§0 第 1 条），`--ub` 是「装了外部工具才可用」的可选路径。
- `ubcli` 不在 `fast` / `check-all-c6c` 清单里（`cmake/C6CGate.cmake:15-19`、`:21-26`），
  默认门禁从不验证 `--ub`。
- 能力上限 = stdub 上限：无 AST、不展开宏/预处理（`docs/ubcheck.md:332-340`）。

### 1.3 顺带核对到的关键约束（后面设计都要用）

- **单 TU、单遍、无 AST**：边解析边降 IR（`parse_core.c6:4-12`），`gen_*` 直接返回 vreg
  （`parse_arith.c6:1005` `gen_expr`）——检查只能挂在「值已经算出来」的那一刻。
- **函数级常量表**：`CV_GEN/CV_VAL/CV_CUR`（`parse_const.c6:18-23`）、`cv_set`（:42）、
  `cv_get`（:66）、`cv_fold`（:76），每进函数 `cv_next()` 换一代（`parse_toplevel.c6:216`）。
  **MVP 的立足点**：折叠过的常量都能在 vreg 上查到。
- **类型表 / 符号表**：`ty_array_n`（`type.c6:624`）、`ty_is_ptr`（:593）、`ty_is_int`（:581）；
  `Sym`（`sym.c6:21-53`）含 `is_shared`（:33）、`vla_cnt`（:42）、`slot`（:48）、`val`（:52）。
- **同类检查的先例**：`-b` 下标边界检查（`parse_postfix.c6:17-40`，插入点 `:286-287`）证明
  「下标分支上能拿到 `bty`/`idx`/`ty_array_n`」。
- **源文件文本可达**：`SrcFile` 有 `data/size/lines[]`（`src.c6:15-37`），`src_line_of`（:574）、
  `src_phys_line_of`（:556）、`src_path_of`（:616）——抑制注释按物理行扫文本即可。
- **词法器不留注释**：token 类型无注释（`lex.c6:11-18`），注释在 `lex_skip`（:301-302）被吃。
- **`import` 在 c6c 里是空操作**：`parse_data.c6:1567-1604` 明写「模块/导入暂不作语义处理…
  `TODO(modules)`」——**这就是方案 B 的硬障碍**。
- **运行库会自动注入**：`pa_compile_ex(..., with_rt)`（`parse_data.c6:3030`，调用点
  `main.c6:2357`）；`C6_RT_FILE` 记运行时 id（`parse_gc.c6:918`），`in_c6_tu()`（`:982`）
  可按文件类别过滤 → **UB 报告必须默认滤掉运行时与系统头**。
- **`-S`/`-W` 与现有选项冲突**：`parse_args` 里 `-S` 是「出汇编」（`main.c6:969`），
  `-W*`/`-w*` 被静默吞掉（`main.c6:1321-1325`，注释写「目前没有告警子系统」）→
  **`--ub` 必须继续留在 `argv[1]` 前置分派**。

## 2. 可选方案对比

### 方案 A：c6c 原生内置检查（新增 `c6c/src/ub.c6`）

新建 C99 兼容的 `ub.c6`，按 `c6c/src/c6c.c6` include 链插在 `sym.c6`（53 行）之后、
`parse.c6`（54 行）之前；在 `parse_*.c6` 既有分支加钩子，用 `cv_get`/类型/符号判定；
`--ub` 走内置（`M_UB` 模式）。**成本**：全量高（要自己长变量状态表 + 分支汇合 + 跨函数
摘要，等于在单遍前端里重写 stdub 的数据流层）；MVP 只做常量层则低（1 文件 + 6 钩子）。
**覆盖**：9 → 14 → 16，上限受单遍流式限制。**自举/体积**：新文件被 `C6C_SRCS` 的 GLOB
自动收（`cmake/C6C.cmake:54`），`selfhost` 两阶段同源 → fixpoint 安全。**性能**：只在
`M_UB` 下干活，正常编译每条钩子一个 `if`。

### 方案 B：复用 std 的 AST + UB 引擎

- **B1（原样复用，不可行）**：c6c 不能 `import std.analysis.ub;`（`parse_data.c6:1567-1604`
  空操作）；把 `std/analysis/*.c6` 拼进 c6c 单 TU 更不行——`c6c/src/*.c6` 必须被**宿主 cc
  以 C99 编译**（`cmake/C6CBuild.cmake` 的 `C6_ENABLE_TCC=OFF` 分支 `cc -x c -O2`），而 std
  模块用 c6 语义（`module`/`import`/方法/`@T`/`test` 块）。
- **B2（可行变体：把 stdub 变成默认构建产物并安装）**：给 stdub 加默认 target 并装到 c6c
  同目录，`c6c_run_ub` 查找顺序**不用改**（`main.c6:1866-1869` 已在找 `<c6c 同目录>/stdub`）。
  改动点：`cmake/C6CCheck.cmake:94-95` 旁加 `std-ub-builtin` target、`cmake/C6Install.cmake`
  加 `install(PROGRAMS ...)`、`ubcli` 加 `DEPENDS`。**成本低、覆盖 16 类**；但**仍不满足
  「c6c 内置」**（外部进程、另一份二进制、`-S` 的 107386 处说不准照旧）。**价值**：作为
  方案 C 的配套项（让默认安装里 `-S` 也能用）很值得做。

### 方案 C：混合（c6c 做前端可判定层，复杂数据流转交 stdub）

= A 的 MVP + 保留外部 stdub 做深度模式；`-S` 默认转交外部；B2 作为可选配套。**成本中**
（1 个新文件 + 6 处钩子 + 1 个诊断发射器 + 1 个新测试脚本），**覆盖 9 内置 + 16 深度**，
**兼容性最好**（外部路径一字不改，内置路径按 stdub 格式打印）。

### 对比表

| 维度 | A（纯内置） | B1（塞 std 引擎） | B2（stdub 默认构建/安装） | **C（混合，推荐）** |
|---|---|---|---|---|
| 实现成本 | 高（数据流层重写） | 不可行 | 低（CMake 3 处 + 文案） | **中（1 文件 + 6 钩子）** |
| 覆盖 16 类 | 9 → 14 → 16，上限受单遍限制 | — | 16（外部进程） | **9 内置 + 16 深度** |
| 诊断/退出码兼容 | 需自己对齐 | — | 天然一致 | **一致（同格式同退出码）** |
| 满足「c6c 内置」 | 是 | 否 | **否** | **是（默认路径在 c6c 内）** |
| 自举 / fixpoint | 同源，安全 | 破坏（C99 约束） | 安全 | **安全** |
| 正常编译性能 | 一条 `if` | — | 0 | **一条 `if`** |
| 默认构建开箱可用 | 是 | — | 是（需装 stdub） | **是（内置层）；`-S` 需外部** |
| 主要风险 | 误报/漏报自己兜 | — | 依赖 c6c 编 stdub 稳定性 | **两套判定分叉（要钉同一规则）** |

**推荐：方案 C。** 默认构建下 `--ub` 必须开箱可用（现状不满足），而把 std 引擎搬进 c6c 在
语言层就被挡住（C99 宿主 + `import` 空操作）；c6c 手里已有常量表/类型表/符号表，**常量可
判定的 9 类几乎零成本**，剩下 5 类数据流检查 stdub 已经做得更好（有 AST、别名、一层内联），
没必要在单遍前端里重造一份更差的。

## 3. 推荐方案的落点（文件 / 函数 / 行号）

### 3.1 新文件与 include 位置

- 新增 `c6c/src/ub.c6`（C99 兼容；只用 `<stdio.h>`/`<string.h>`/`<stdlib.h>`）。
- include 位置：`c6c/src/c6c.c6` **第 53 行 `#include "sym.c6"` 之后、第 54 行
  `#include "parse.c6"` 之前**（`ub.c6` 要 `SrcFile`（`src.c6`，40 行）、`diag_emit`
  （`diag.c6`，41 行）、类型表（`type.c6`，43 行）、`Sym`（`sym.c6`）；而 `parse_*.c6`
  必须**先声明后调用**，见 `parse.c6:17-20`）。
- **`ub.c6` 不得依赖 parse 内部状态**：`pa_cur()`/`CV_*`/`GEN_TY` 都在 `parse.c6` 之后定义。
  钩子由 parse 侧**把数据当参数传进来**（`Tok *t`、`u64 val`、`int known`、`u32 ty`）。
- CMake 不用改（`C6C_SRCS` 是 GLOB，`cmake/C6C.cmake:54`）。

### 3.2 新增数据结构（`ub.c6` 内）

```c
typedef struct UbOpts {          /* 对齐 std.analysis.ub 的 UbOpts（ub.c6:125-129） */
    int strict, sound, quiet, max, external;
} UbOpts;
typedef struct UbCtx {           /* 整个 TU 一份（静态全局） */
    UbOpts o;
    u32 nfind, ncertain, npossible, nsuppressed, nunproven, naccess, nnotunder, shown;
} UbCtx;
/* 一期才用：函数内变量状态（对应 ub.c6:132-141 的 VarState） */
enum { VS_UNKNOWN=0, VS_HEAP, VS_HEAP_ZERO, VS_HEAP_INIT, VS_FREED,
       VS_FREED_DEFER, VS_NULL, VS_REALLOC };
typedef struct UbVar { const Sym *sym; u8 state, checked_null; u64 nbytes; } UbVar;
```

开关 `static int UB_ON;`（`-1` 未决，首次询问时看 `O.mode == M_UB`）；每条钩子首行
`if (!UB_ON) return;`。

### 3.3 钩子清单（MVP 9 类）

| 检查 | 钩子（文件:函数:行） | 现场信息 | 判定 |
|---|---|---|---|
| `UB-DIV0` | `parse_arith.c6:gen_mul:159`（`/`）、`:178`（`%`） | `av`/`b` 是 vreg，`cv_get` 取常量；`cty2`（`:170`）给符号/浮点 | 除数常量 0 且 `!ty_is_float(cty2)` → 一定 |
| `UB-INTMIN` | 同上 | `cv_get(av)`、`cv_get(b)`、`ty_size(cty2)` | 被除数 = `INT_MIN`(按宽度) 且除数 = -1 |
| `UB-OVFL` | `parse_types.c6:gen_bin2:2286`（`cv_set(d, cr)`） | `cv_fold` 已算出未截断 `cr`（`parse_const.c6:76`） | 有符号且 `cv_fit(cr,ty) != cr` |
| `UB-SHIFT` | `parse_arith.c6:gen_shift_one:289-313`（`:308`） | `cv_get(b)`、提升后 `aty`（位宽 `ty_size(aty)*8`） | 移位量已知且 `<0` 或 `>= 位宽`（`u64 v; v>>33` 合法，同 `docs/ubcheck.md:136`） |
| `UB-OOB` | `parse_postfix.c6:gen_postfix_ops:286-287`（`-b` 的 `pa_bound_check` 旁） | `bty`（`ty_is_array`）、`ty_array_n(bty)`、`cv_get(idx)` | 下标可折且落在 `0..n-1` 外；指针/VLA 不报（与 stdub 一致） |
| `UB-VLA` | `parse_init.c6:1661-1686`（`d->vla` 分支） | `d->vla_cnt` 是 vreg → `cv_get` | 长度常量 0 |
| `UB-ESCAPE` | `parse_types.c6:gen_unary:1565`（`&`，返回 `PEND_ADDR` 在 `:1591`）+ `parse_gen.c6:gen_stmt:449`（`return`） | `&` 的 vreg、`return` 的 `v` | 返回的 vreg 在「局部对象取址表」里 |
| `UB-NULLARG` | `parse_expr.c6:gen_call:3007`（`IR_CALL` 在 `:3220`/`:3231`） | `fs->name`、实参 `args[]`/`av0[]`（`:3015-3016`）、`cv_get` | 名字 ∈ {memcpy,memset,strcpy,strcat,memmove} 且该位置实参常量 0 |
| `UB-OVERLAP` | 同上 | 两个实参的根 `Sym*` | memcpy 且 src/dst 同一对象 |

一期（5 类，需状态表）的钩子：`UB-NULL` 在 `parse_types.c6:gen_unary:1593`（`*`）与
`parse_postfix.c6:439`（`->`）；`UB-UAF`/`UB-DFREE`/`UB-BADFREE`/`UB-UNINIT` 在
`parse_arith.c6:gen_assign:802`、`parse_init.c6:gen_local_decl:2013`、`gen_call:3007`
（按名字认 `malloc/calloc/realloc/free`）；每函数复位放在 `parse_toplevel.c6:pa_func_def:204`
（与 `irfn_reset`/`cv_next` 同处，`:215-216`），收尾在 `:593` 的 `pa_emit_fn` 之前。

### 3.4 诊断输出（`diag.c6` 新增发射器）

现有 `diag_error`/`diag_warn`（`diag.c6:52/60`）打 `path:line:col: error: msg`，**形状对不上**
stdub 的 `path:line:col: 一定 [UB-OOB] 标题`（`examples/stdub.c6:10`）；`pa_error`
（`parse_gc.c6:1036-1076`）**没有列号**。所以新增：

```c
/* diag.c6：ub 发现行。conf = "一定"/"可能"；发现走 stdout（与 stdub 一致） */
static void diag_ub_finding(SrcFile *f, u32 off, const char *conf, const char *code,
                            const char *title, const char *msg, const char *fix);
```

- 首行 `%s:%u:%u: %s [%s] %s`（路径/行列取 `src_path_of`/`src_line_of`/`src_phys_line_of`）。
- 第二行 `   修法 | %s`；`N | 源码` 与 `代码 | …` 两行留到一期（那时按 `f->lines[]` 切原文）。
- 汇总行（stdout）`c6c --ub: %u 条发现（一定 %u、可能 %u），压掉 %u 条`，同
  `examples/stdub.c6:374-381` 形状。
- **默认过滤**：只报 `in_c6_tu()` 且 `!= C6_RT_FILE` 的文件（`parse_gc.c6:918/982`）；
  `.h`/系统头/注入的 `lib/rt.c6` 一律不报（否则每份文件都被 rt 淹没）。

### 3.5 抑制注释（`/// c6ub-ignore` / `/// c6ub-proven`）

词法器不留注释（`lex.c6:11-18`、`:301-302`），**不改词法器**：在 `ub.c6` 里按 `SrcFile.data`
+ `f->lines[]` 取**物理行**（`src_phys_line_of`，`src.c6:556`）与上一行文本做子串匹配，语义
与 `std.analysis.ub:674-691` 的 `ub_ignored()` 一致：`c6ub-ignore` 全压、
`c6ub-ignore UB-OOB` 只压一类、`c6ub-proven` 只压 `UB-UNAUDITED`；被压条数进 `nsuppressed`
并在汇总里报（「抑制不等于消失」）。

### 3.6 模式与驱动（`main.c6`）

保留 `argv[1]` 分派（`main.c6:1929-1930`，理由见 §1.3），在 `c6c_run_ub` 内先解析 UB 选项
（`-W/-S/-q/-n/-h`、文件/目录列表），再选路：

1. `C6_STDUB` 非空，或 `--ub-ext` → **原样走现有 `fork/execvp`**（`main.c6:1871-1900` 不动）
   → `ub-check.sh` 8 项原样全绿。
2. 否则（内置）：设 `O.mode = M_UB`、`UB_ON = 1`，逐输入走 `pa_compile_ex`（`main.c6:2357`
   的单文件路径 / `M_CHECK` 的做法见 `:2425-2462`，其中 `PA_SYNTAX_ONLY = 1`
   （`parse_const.c6:590`）就是「完整跑前端、不写输出、不要求 main」），最后
   `return ub_summary();`。
3. `-S`（健全）：内置层还没做审计计数 → 找到外部 `stdub` 就转交，找不到就
   `c6c: --ub -S 需要外部 stdub（C6_STDUB=/path 或 make std-ub）` + rc=2，**不假装通过**。
4. 目录递归：c6c 自己走（`opendir/readdir` + `stat`，只收 `.c6`，符号链接不跟随，上限对齐
   stdub 的 `UB_MAX_FILES = 8192`，`examples/stdub.c6:161`）。

退出码（对齐 `examples/stdub.c6:353-400`）：干净或只剩「可能」→ 0；有「一定」或 `-W` 下有
「可能」→ 1；用法错/文件读不了/无可分析文件/`-W` 下前端语法错（= stdub 的「没看懂」）/
内存不足 → 2。

## 4. 检查范围与分期

### 4.1 16 类分组

| 组 | 检查 | 需要的信息 | 误报控制 |
|---|---|---|---|
| **G1 常量/类型（MVP）** | DIV0、INTMIN、OVFL、SHIFT、VLA、OOB（常量下标）、ESCAPE（直接返回局部地址）、NULLARG（字面量 0）、OVERLAP（同一对象名） | `cv_get`/`cv_fold`（`parse_const.c6:66/76`）、类型表（`type.c6:581/593/624`）、`Sym` 存储类 | 只报常量能定死的；浮点除零不报；无符号回绕不报；指针/VLA 下标不报；`-q` 只留「一定」 |
| **G2 函数内数据流（一期）** | NULL（解引用）、UAF、DFREE、BADFREE、UNINIT | `UbVar` 状态表 + `malloc/free/calloc/realloc` 名字识别（`gen_call:3007`）+ `defer` 分支 | 只在「直线、单一赋值、无分支汇合」给「一定」；两分支状态不同退回未知（同 `docs/ubcheck.md:131`）；堆大小非常量则跳过（`:330`） |
| **G3 跨函数（二期）** | UAF/DFREE 经一层调用 | 每函数摘要「无条件 free 第 k 个参数 / 写过哪个 `*out`」，在 `pa_func_def:204` 收尾登记 | 只登记**无条件**释放；有分支的释放不进摘要（宁漏不误） |
| **G4 审计/全局（二期）** | UNAUDITED（`-S`）、RACE | 访问点计数（`*`/`->`/下标）+ `Sym.is_shared`（`sym.c6:33`）+ 起线程 API 名 | UNAUDITED 只在 `-S` 报；RACE 只报「全局/静态或 shared 槽的地址进了线程入口」 |

### 4.2 分期与验收边界

| 期 | 交付 | 验收判据 |
|---|---|---|
| **MVP** | G1 9 类 + 内置驱动 + 抑制注释 + 退出码 + `-W/-q/-n` | 9 类正/负例全过；不产 `.o`；无外部 stdub 也能跑；`ub-check.sh` 8 项仍全绿 |
| **一期** | G2 5 类 | 正/负例 + 「分支汇合降级」用例（不误报）；同批样本与 stdub 结论一致（差异记文档） |
| **二期** | G3 + RACE + UNAUDITED | `--ub -S` 由内置逐条报 `UB-UNAUDITED`、`c6ub-proven` 能压住；与 `stdub -S` 计数差异可解释 |

**防分叉**：规则表以 §3.3/§4.1 为单一数据源，两侧各实现一份；测试用同一批样本
（`c6c/tests/ub-cases/`）比「检查编号集合 + 置信度 + 行号」，不一致即 bug；修法文案不逐字比。

## 5. CLI 与兼容

| 选项 | 语义 | 与现状的关系 |
|---|---|---|
| `--ub FILE\|DIR...`（别名 `-fub`） | 不编译、不产 `.o`；目录递归扫 `*.c6`；退出码 0/1/2 | **不变**（`main.c6:1929`、`ub-check.sh` 口径） |
| `--ub -W`（`--strict`） | 安全门：可能级也算失败；「没看懂」（前端语法错）算失败 rc=2 | 语义不变，内置实现 |
| `--ub -S`（`--sound`） | 健全模式：说不准的访问逐条报并算失败 | MVP 转交外部；二期内置 |
| `--ub -q` / `--ub -n N` | 只报「一定」/ 最多 N 条（0=不限） | 不变 |
| `--ub -h` | UB 帮助 | 新增（stdub 有 `-h`，内置路径必须给） |
| `--ub-ext` | 强制走外部 stdub（等价旧行为） | 新增 |
| `--ub-builtin` | 强制内置（忽略 `C6_STDUB`） | 新增（测试/CI 用） |
| `C6_STDUB=/path` | **保留**：非空即强制外部并覆盖候选；指错仍 rc=2 且点名 | 不变（`main.c6:1861-1862`、`:1901-1902`） |

**保留 `--ub`/`-fub` 而不是新增名字**：8 项回归、`docs/reference/cli.md:82`、`c6c/README.md:63`、
`docs/ubcheck.md:23`、`c6c/docs/acceptance.md` 都按 `--ub`/`-fub` 写；且「不编译、不产 `.o`、
目录递归、退出码」已是契约，内置化只改「谁在检查」。

**文档要改的地方**：`docs/reference/cli.md:82`（默认内置、`C6_STDUB`/`--ub-ext` 转交、`-S` 需
外部）、`docs/ubcheck.md:23` 与 `:17-28`/`:342-351`（c6c 内置 + 外部两档、覆盖范围与分期）、
`c6c/README.md:63`、`docs/design/c6c-gap-fixes.md:94-98`（追加实现/验证记录）、
`c6c/src/main.c6:246`（usage 那行）。

## 6. 测试与验收

### 6.1 现有 `ub-check.sh` 8 项如何保持

8 项都在 `C6_STDUB` 导出下跑（`ub-check.sh:18`），按 §3.6 第 1 条走外部路径 → **一行不用改**；
`ubcli`（`cmake/C6CCheck.cmake:94-95`）继续传 `STDUB=...`。顺带把脚本第 13 行的绝对路径默认值
改成相对口径（低风险顺手项，另议）。

### 6.2 新增 `c6c/tests/ub-builtin.sh`（新 target `ubcli-builtin`）

口径：**不设 `C6_STDUB`**（或显式 `--ub-builtin`），只验内置路径。

| # | 用例 | 期望 |
|---|---|---|
| 1 | 干净文件 `--ub -W` | rc=0，无 `[UB-` |
| 2 | 9 类各一条正例 | rc=1，输出含对应 `[UB-XXX]` |
| 3 | 9 类各一条负例（`a/1`、`INT_MIN/1`、无符号回绕、`u64>>33`、变量下标、`int a[4]`、返回堆指针、`memcpy(p,q,4)`） | rc=0，**一条不报** |
| 4 | `/// c6ub-ignore UB-OOB` 压一条、同行别的照报；`/// c6ub-ignore` 压整行；上一行也生效 | 输出 + 计数双验 |
| 5 | `-q` 只留「一定」；`-n 1` 只打一条 | 输出条数 |
| 6 | `--ub -W` 给语法错文件 | rc=2（=「没看懂」） |
| 7 | 目录递归（子目录里放一个越界文件）；无文件 rc=2 且提示「需要至少一个源文件」 | 与 `ub-check.sh` 第 4 项同文案 |
| 8 | 临时 cwd 不落 `.o`；`--ub -S` 无外部 stdub 时 rc=2 且说明需要外部 | 不假装通过 |
| 9 | 与 `stdub` 同批样本的编号集合一致（有外部 stdub 才跑，缺了 SKIP 并打印原因） | 集合相等 |
| 10 | 注入的 `lib/rt.c6` 不出现在报告里 | 输出无 `rt.c6:` |

### 6.3 CMake / 门禁改动点

- `c6c_target(ubcli-builtin ENV C6C=${C6C_BIN} COMMAND ./tests/ub-builtin.sh)`，放
  `cmake/C6CCheck.cmake:94-95` 旁；**不挂 `DEPENDS`**（同 `ubcli` 口径）。
- 进 `fast`：加进 `cmake/C6CGate.cmake:15-19` 的 `DEPENDS`（只跑 c6c 自己，符合 `fast` 口径）；
  `check-all-c6c`（`:21-26`）一并加。`ubcli` 保持不进（它要外部 stdub）。
- 若做 B2 配套：`ubcli` 加 `DEPENDS std-ub-builtin`，并改 `cmake/C6CCheck.cmake:91-93` 注释。
- 需要 `ctest -L c6c` 覆盖时，按 `C6CGate.cmake:40-95` 样式加 `add_test(NAME c6c-ub-builtin ...)`。

### 6.4 分阶段验收命令

```sh
cmake --build build --target c6c               # 宿主 cc 编（stage0 口径，自举链不变）
cmake --build build --target ubcli-builtin     # 新：内置路径
cmake --build build --target ubcli             # 旧：外部转交 8 项（需 out/tests/std-ub/stdub）
cmake --build build --target fast              # 日常门禁（含 ubcli-builtin）
cmake --build build --target selfhost          # 两阶段逐字节 fixpoint
cmake --build build --target stage1check       # c6c 自己编 c6c.c6
cmake --build build --target diagtest          # 确认没把 UB 诊断混进 Cxxx 套件
cmake --build build --target check-all-c6c     # 提交前全量
```

## 7. 风险与对策

| 风险 | 表现 | 对策 |
|---|---|---|
| **误报**（最伤） | `u64 v; v>>33` 报成 SHIFT、无符号回绕报成 OVFL、`memcpy(p,p,0)` 报成 OVERLAP | 位宽按提升后类型；无符号不报 OVFL；`n==0` 的 memcpy 不报；负例进 `ub-builtin.sh` 第 3 组，**误报即门禁红** |
| **漏报** | 单遍流式无 AST、无块级状态合并 → 分支里的 UAF/DFREE 追不到；别名只认直接拷贝 | 能力清单写进文档（对齐 `docs/ubcheck.md:318-340`）；`-S` 永不假装通过；保留外部 stdub 做深度 |
| **与 stdub 分叉** | 同一文件两边报不同编号 | 同批样本 + 集合比对用例（§6.2 第 9 项）；规则表单一数据源 |
| **自举两阶段不一致** | stage0（gcc）与 stage1（c6c）对 `ub.c6` 的语义差异 | 只用最保守 C99 写法（显式初值、无 VLA、无位域）；`stage1check` + `selfhost` 必跑 |
| **性能** | `--ub` 跑完整前端；`std/` 397 个文件 | 内置层只跑一遍前端（少一遍独立词法/解析）；`UB_ON==0` 一条判断；目录顺序扫（stdub 实测 6.4 s / 397 文件） |
| **把运行时/头文件报出来** | `lib/rt.c6` 注入每个 TU（`main.c6:2357`）会刷屏 | 默认只报 `in_c6_tu()` 且 `!= C6_RT_FILE`；用例第 10 项钉住 |
| **命名空间冲突** | 编译诊断是 `C1–C138`（`docs/reference/diagnostics.md:1`） | UB 用独立 `UB-XXX`，永不复用 `Cxxx`、不进 `errbase.def`；`diagtest` 只看 `Cxxx` |
| **`--ub` 位置假设** | 只认 `argv[1]`，`c6c -I. --ub x.c6` 当普通编译 | 文档写明「`--ub` 必须是第一个参数」；放宽需单独评估（`-S`/`-W` 冲突） |
| **默认构建仍缺 `stdub`** | `-S` 与深度模式在默认安装不可用 | 建议配套做 B2（默认构建 + 安装 stdub），不作本 MVP 前置 |

## 8. 证据与实测记录

- 正文里的文件:行号都逐条 `grep`/`read` 核对过；推断项一律标注「建议/估」。
- 实测（本工作区 `./out/tests/std-ub/stdub`，425 KB 可执行）：
  - `-W /tmp/ubdemo.c6`（含 `a[5]` 与 `a/0`）→ 首行 `path:1:38: 一定 [UB-OOB] 常量下标越界`，
    汇总 `stdub: 2 条发现（一定 2、可能 0）`，**rc=1**。
  - `-W std`（397 个 `.c6`）→ **rc=0**、`0 条发现`、`另有 107386 处访问说不准`，`real` **6.4 s**。
- 环境事实：`c6c/build/` 在本工作区不存在（未构建），c6c 侧结论均为源码核对，未跑 `c6c --ub`。
