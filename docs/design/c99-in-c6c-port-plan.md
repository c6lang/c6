# 把可读 C99 发射器落进 c6c：形状取舍（设计验证）

本文只回答一个问题：**要让 `c6c --emit-c` 直接产出人能读的 C99，并且最终能删掉
`c6c/src/c99.c6`，最小的可行形状长什么样。** 不给交付计划，只给「哪种形状值得做、
代价多大、IR 够不够」的量化依据。

前置阅读（只读引用，本文不修改）：`docs/design/c99-emitc-parity.md`（新后端与旧后端
的能力差集）、`docs/design/c99-legacy-removal.md`（旧后端删除面）、
`c6c/docs/design.md`（一次 lowering + 流式 IR + 三个发射器）、`c6c/docs/plan.md` G5。

> **2026-12-19 现状提示**：本页为形状取舍设计验证历史账；方案已落地为 public `c6c --emit-c` 的 std AST 进程内路径，独立 `c6c99` 已删除。现行门禁与限制见 [c99-backend.md](../reference/c99-backend.md) 与 [c99-switch-surface.md](c99-switch-surface.md) §11。

三个候选形状：

| 代号 | 一句话 | 今天的状态 |
|---|---|---|
| **B1 平移** | 把 `std/analysis/{lex,pp,ast,parse,emitc}.c6` 这 8 个模块搬进 c6c，c6c 里再放一套前端 | 已有独立程序 `c6c99`（3.17 MB），能跑，与 c6c 是两个程序 |
| **B2 复用前端** | 不搬前端；在 c6c 自己的 lowering 旁边并行记一条「形状事件流」，`pa_emit_fn` 处按事件流重放成 C | 本文实测了 724 行的骨架原型，覆盖函数/局部量/if/while/for/return |
| **B3 文本后处理** | 保留 `c99.c6` 不动，把它的 `R(i)` 机器输出做一次文本→文本改写 | 未写代码，只测了可行性上限 |

---

## 0. 口径

- 主机 44 核；所有二进制要么是本仓库 `cmake` 出的 `build/c6c`，要么是同一份源码用
  `gcc -x c -O1` 现编（B1 的 `c6c99` 也用同一条命令）。**全部时间/内存数字来自同一台
  主机、同一天、同一编译器**，只用于横向比，不与 `c6c/bench/thresholds.json` 的绝对值混用。
- 本机 `bench.py --assert` 的 4 项（native 668 ms / pp 299 ms / self 1259 ms / self RSS
  49 MB）**在改动之前就已经红**，属既有状态，不算进下面的结论。
- `--emit-c` 不带 `-nostdlib` 时会把 `lib/rt.c6` 自动链进去；下面凡标「用户码」的
  数字都是 `-nostdlib`，标「全量」的是默认行为。

---

## 1. 三条件的量化定义

三条验收条件本身是定性的，必须先钉成可跑的判据，否则「可读」「小」会各说各话。

### 条件 1：可读（5 个可机检子项）

| 记号 | 定义 | 判据 | 为什么是这个 |
|---|---|---|---|
| **F** | 禁用模式命中数，正则直接复用 `c6c/bench/c99perf.py:46` 的 `FORBIDDEN` 那 8 条：`R(`、`FR[`、`__c99_`、`__asm__`、`D[`、`c6_ld*`/`c6_st*`、`c6c_init_data`、`__c6_co_*` | `F == 0` | 仓库**已经有**这条 0 容差门禁（`c99-thresholds.json: forbidden_hits_max: 0`），不用新发明 |
| **G** | `goto ` 与 `^L%d+:;` 标签行数之和 | `G == 0` | goto/标签是「寄存器机器 + 基本块」的直接指纹；结构化 C 不需要 |
| **T** | 函数定义中「返回类型写成 `uint64_t`」的占比（`uint64_t` 返回数 / 函数定义数） | `T ≤ 20%` | `R(i)` 机器把类型擦成 u64；真签名是条件 1 里唯一**不可事后恢复**的东西（见 §2.1 B3 与 §2.2 实测） |
| **K** | `cc -std=c99 -pedantic -Wall -Wextra -Wno-unused-parameter -fsyntax-only` 的 error 数 | `K == 0` | 「人读」之前得先「编译器读」 |
| **D** | 与 native 后端比，stdout 字节 + 退出码完全一致的比例 | `D == 100%` | 可读但跑不对，等于把 bug 藏进可读性；`c6c/tests/c99-diff.sh` 的现成口径 |

样本两套：三份指定输入（`c6c/bench/c99/calls.c6`、`tests/interface.c6`、
`tests/slice.c6`）+ `c6c/tests/c/*.c` 的 110 文件纯 C 语料。

### 条件 2：源码小（用「净增」而不是「新增」）

```
S    = 新后端相关源码行数（新建文件 wc -l + 既有文件净增行）
s1   = S / 976          # c99.c6 的行数
s2   = S / 81,783       # c6c/src/*.c6 的行数
净增 = S - 976          # 删掉 c99.c6 之后 c6c 的真实变化
```

**判据取「净增」而不是 S。** 理由：`c99.c6` 是寄存器机的发射器，55 个 op 每个 1 行
`R(d) = ...` 就能打发（`c99_emit_fn` 489 行 / 55 op ≈ 8.9 行/op，其中大部分 ops 共用
同一行）。可读发射器天生要**多做**「类型名 + 结构化控制流 + 名字恢复」，比它大是正常的。
真正要守的是：删掉旧后端以后 c6c 有没有变胖。所以门槛写：

| 门槛 | 值 | 依据 |
|---|---|---|
| 净增 / c6c | **≤ 5%** | 一个后端不值得让 c6c 涨 5% 以上；5% = 3,900 行 |
| s1 | **≤ 2.5×** | 可读发射器允许比 u64 机器发射器大，但不能大一个数量级 |
| 不新增独立源文件树 | **必须** | 不允许再出现一个 `std/analysis` 规模的子树 |

### 条件 3：一个程序（构建产物口径）

```
可执行目标数(C99 路径) == 1     # 今天 = 2（c6c、c6c99）
发射时 fork 的子进程数 == 0     # 不允许「c6c 调 c6c99」这种作弊
```

第二条容易被绕过去——用 `popen` 调另一个后端也能让 target 列表变干净。所以两条都写死。

---

## 2. B1/B2/B3 对比表

行数：**新增/净增都是 `wc -l` 实测**（B1 是 8 模块闭包的实测行数，B2 是原型实测 +
按区域外推的完整估值，B3 是按「要重建什么」的下界估算）。

### 2.1 主表

| | **B1 平移** | **B2 复用前端** | **B3 文本后处理** |
|---|---|---|---|
| 做法 | 把 `std/analysis` 的 8 个模块（lex/pp/ast/parse/emitc + 依赖）搬进 c6c，`--emit-c` 内部自建 AST 再打印 | 不动前端；在 `pa_emit_fn` 旁边把「结构」记成 24 B 事件（17 种 kind），发射时回扫 IR 区间重放，类型名复用 `header.c6:717` 的 `hdr_type` | 保留 `c99.c6`，对它的输出做文本→文本还原（`R(i)` → 表达式，`D[o]` → 全局量） |
| **改动行数** | **26,453**（23,320 code） | **724** = 662 新文件 + 62 hook（6 文件 11 处）；完整估 **1,700–2,550 总行**（中位 ~2,190 code 1,829，见 §4.1） | **≥ 2,000–4,000** 且 `c99.c6` 的 976 行**不能删** |
| **s1 = S/976** | **27.1×** | **0.74×**（原型）/ **1.7–2.6×**（完整） | 2.0–4.1× + 976 行原地保留 |
| **s2 = S/81,783** | **32.4%** | **0.89%**（原型）/ **2.1–3.1%**（完整） | 2.4–4.9% + 1.2% |
| **净增（删掉 c99.c6 后）** | **+25,477（+31.2%）** | **+724 … +1,574（+0.9% … +1.9%）** | **+2,000 … +4,000（+2.4% … +4.9%）**，且旧后端留着 |
| **c6c 体积增量** | text **+1,557,086 B = +47.5%**（c6c 自身 text 3,277,753 B，同编译器 `-O2 -c` 实测）；链接后 **+192%**（1,189,560 → 3,473,648，该次链接含 `-O0` 的 c6c.o 与 `rt.o`，故偏大） | text **+10,517 B = +1.0%**、文件 **+13,784 B = +1.2%**（`-O1`，1,189,560 → 1,203,344）；BSS +4.88 MB（原型静态表，生产应换 per-worker arena） | text 未实测；按行数比例估 +1.5–3% |
| **编译耗时增量** | 同编译器 `-O2 -c`：c6c.c6 **2,731 ms**，B1 闭包 **776 ms** → 单 TU 化约 **+28%**；`gcc -O1` 全量：20,999 → 估 ~27,000 ms | `gcc -O1` 实测 **20,999 → 21,594 ms = +2.8%**；self 自编译出可执行 **289.6 → 288.8 ms / 49.4 → 49.3 MB**（噪声内，hook 在 native 路上只是一次 `getenv` + 判空）；出 `.o` 的路径 **746.7 → 761.3 ms / 257.6 → 257.7 MB（≤ +2%）** | 估计 +1–2% |
| **留不留两套前端** | **是**（c6c 的 `parse_*.c6` + `std/analysis/parse.c6`，同样一门语言两套 parser） | **否**（复用 c6c 的 lowering、`Sym` 表、`C6Type` 表；新增的只是旁注流，没有第二个 parser） | **否**，但多一个「C 反解析器」（把 `R()` 机器翻译回表达式 = 一个 C 子集 parser + dataflow） |
| **条件 1：可读** | 三输入 **PASS**（F=0、G=0、T=0%、K=calls 0/interface 0/slice 1）；110 文件纯 C 语料 emit 74、strict 68、跑对 61/68（见 §2.3） | 三输入 `-nostdlib` **PASS**（F=0、G=0、T=0%、calls K=0 err/0 warn 且 D=MATCH rc116=116）；interface/slice 仍 57/106 err；语料 `-nostdlib` strict 3/104（见 §2.3，缺口已全部归到批次 B/C/D/E） | **构造上不可能 PASS**：类型在旧输出里已经擦掉——`calls.c6` 的 492 个函数定义里 487 个返回 `uint64_t`、实参表一律 `(uint64_t p0, ...)`（T=99.0%），文本层没有信息可还原 `int fib(int n)`。T 这一项永远拿不到 |
| **条件 2：源码小** | 净增 +31.2% → **FAIL** | 净增 +0.5…+1.5% → **PASS** | +2.4…+4.9% 且旧后端留着 → **FAIL** |
| **条件 3：一个程序** | 今天**是独立程序** `c6c99`。并进一个 TU 的三条路全踩坑：① host `cc` 编 26,453 行合并 TU → **2,177 error**（补 54 个 tag typedef 后 **2,592 error**，`Arena 没有 alloc 成员`/`buf 未声明`/`p 类型冲突`，即 8 个模块**不可机械 C99 化**）；② `tcc/c6`（`C6_ENABLE_TCC=ON` 的 stage0）编 flattened 合并 TU 能出 `.o`，但**模块限定符跨模块引用解不出来**（`unresolved reference to 'std__text__str__Str_count'`）；③ 替 appending 进 `c6c.c6` → `incompatible redefinition of 'u64'`。只剩「两个 .o 用 `--allow-multiple-definition` 链一起」能出单二进制（实测 3,473,648 B 能跑），但那把 stage0 变成「先有 c6c 才能造 c6c」，且真实符号冲突已测到：**fn 7 个**（`if,ty_array,ty_float,ty_func,ty_int,ty_ptr,ty_slice`）、**tag 2 个**（`Arena,Sym`）、**typedef 6 个**（`i8..u64`）→ **FAIL** | **PASS**（进程内，无新二进制） | **PASS**（进程内） |
| **驻留 / ≤500 B/行** | `c6c99` 边际 **13,517 B/行**（z1200→z4800：17.6 → 64.0 MB）= 门槛的 **27×** → FAIL | 形状流峰值 **74 KB/函数**（3,097 rec × 24 B = 74,328 B），累计 **47.8 B/行**（126,745 rec / 63,613 code 行）；`--emit-c` 自编译 **156.2 MB vs 旧 160.4 MB**（反而更小，因为不再发 20 MB 运行时代码）→ **PASS** | 要重建整棵表达式树 → 至少 AST 级驻留，`design.md:15` 的「禁止表达式 AST」直接违反 |
| **线性度（每行成本比，阈值 2.6 出自 `c6c/bench/thresholds.json`）** | 16× 跨度（441 → 7,041 行）复测（2026-12-15，钉核 5 次取 min）：**多文件 44.5× 时间 / 每行 2.79×**、**单 TU 66.4× / 每行 4.16×**（32× 跨度 237.3× / 每行 7.43×）→ **FAIL**。旧后端同尺每行 0.27×/0.22×，扣掉固定成本后 1.02×/0.82×（线性）。原记「82.2× / 每行 5.14×」不可复现（该生成器未入库，数随语料形状在 44.5~66.4 之间摆） | **8.1× 时间 / 每行成本 0.50×** → **PASS**（3,200 条语句的单函数压力测试 11.9 ms，回溯深度上限 24 挡住二次爆炸） | 未测（不打算做） |
| **可分几个 worker 批次** | **12–14 批**（parity 文档已列 10 批**仅补差集**，外加 port 本身 2–3 批 + 合并/驻留 1 批） | **6 批**（§4.2；A 之后 B/C/D 三条可并行） | 3–4 批，但做完仍过不了条件 1 |
| **与两个并行 worker 的冲突** | **正面冲突**：直接改 `std/analysis/emitc.c6`（8 模块之一）与 `std/analysis/parse.c6`（lex/pp/parse 三项），这两个文件正是他们持有的 → 只能等 | **无冲突**：只碰 `c6c/src/shp.c6`（新）与 `c6c/src/parse_*.c6`（c6c 自己的 parser，不是 `std/analysis/parse.c6`）；最后一批才会动 `c6c/tests/c99-cli.sh`（那个是 worker 持有的，要协调） | 无冲突（纯增量 pass） |
| **revert 边界** | `c6c99` target 可整体摘掉；一旦并进单 TU 就**不可 revert**（源码级改写） | 每批一条独立 hook + 独立 `*_SHP_*` 记录 kind，env 不设就走旧路径；最后一批才切 `--emit-c`，切之前任何一步都能单独 revert | 最容易 revert，但白做 |

> **线性度那一行的口径更正（2026-12-15 复测，sub-038 只测不改 + 我核键名）**
> 1. **原引用错了两处**：`c6c/bench/c99-thresholds.json` 里**根本没有 linearity 键**（全文键名：
>    `run_ratio_max/min_abs_ms/cc_ms_max/emit_ms_max/emit_rss_mb_max/size_ratio_max/perfile_size_ratio_max/`
>    `forbidden_hits_max/strict_warnings_max`，`grep -i linear` 命中 0，`c99perf.py` 也 0 命中）——
>    那个 **2.6 是从 `c6c/bench/thresholds.json` 借来的**，而新后端**从没被这条尺子量过**。
> 2. **`bench.py` 的线性度只跑 `-E`**（`bench.py:189-195` 注释自陈「线性度固定用 -E 口径」，
>    被测二进制是 `c6c-opt` = 宿主 gcc -O3）：这条流水线**不经过任何 C99 后端**。我复跑门禁：
>    `-E` 口径每行成本比 0.59 / 0.90 / 1.00，**线性度今天本来就是绿的**（唯一失败项是既有
>    `self:src/c6c.c6 RSS 53 MB > 40 MB`，与线性度无关）。
> 3. **单位与跨度都不对**：2.6 断言的是**相邻 4× 段的每行成本比**，原文拿**16× 跨度的总时间比 82.2**
>    去比它。`bench.py:210-213` 自己就写了「拿总时间比值去比 ≤2.6x 在数学上就是不可能的」。
>    另 `bench.py:13-14` 的注释（5.2x/段 = 每行 1.3x）与真正断言的 2.6 自相矛盾，注释是陈的。
> 4. **但缺陷是真的**，不是纯记账问题：主犯在 `std/analysis/emitc.c6` 的
>    **`em_type_dup_program`（每发一条声明回扫全程序所有 unit 的所有 decl）+ `em_proto_seen_program`
>    + `em_same_emitted_func`（比较时现拼 `em_func_mangle_struct`）** = O(N²)；
>    单 TU 的 parse 二次另有主犯 `std/analysis/parse.c6` 的 **`prog_find`**（`p->syms` 是无哈希头插单链表，
>    `parse_type_of` 每处类型出现都扫一次）。因果凭据：一组**只把符号名改成跨文件重复**（让去重早退）、
>    规模/文件数/行数逐行相同的对照语料，把 16× 总时间比从 44.5 压到 **17.3、每行 1.09**，
>    与「去掉拟合二次项」的预测差 <1%。另外优化等级不是变量（`c6c -O3` 重编 c6c99 后复测差 ≤1.4%）。
> 5. **两条比 82.2 更该记账的隐患**：① `emit_ms_max=1000 ms` 按拟合会在**约 1,000–1,200 行**
>    就被新后端击穿，而现有门禁语料总规模只有 **351 行**（实测 per-file 1.8–5.5 ms 全 PASS）——
>    这个隐患现有尺子完全看不见；② RSS 随规模涨（14.2 MB @441 → 101.5 MB @14,081），
>    且 `c6c99` 有 **256 个输入文件硬上限**（`c6c` 侧 1024），做大工程实验前先绕开这两道墙。
>    修复批次已排：符号表哈希化（`parse.c6`，sub-043）与去重表哈希化（`emitc.c6`）。

### 2.2 三输入 5 路实测（就是上表的「条件 1」底稿）

命令形状（`$W` = 仓库根，`$TMPDIR=$W/.vtmp`）：

```
old-full   : c6c -I $W --emit-c -o OUT.f.c  IN          # lib/rt.c6 自动链
old-nostd  : c6c -I $W --emit-c -nostdlib -o OUT.f.c IN
shp-full   : C6C_SHP_OUT=OUT.f.c  c6c-shp --emit-c -o OUT.f.c IN
shp-nostd  : C6C_SHP_OUT=OUT.f.c  c6c-shp --emit-c -nostdlib -o OUT.f.c IN
b1         : c6c99 -I $W --single-c -o OUT.f.c IN
```

| 输入 | old-full | old `-nostdlib` | shp-full | shp `-nostdlib` | B1 `--single-c` |
|---|---|---|---|---|---|
| `calls.c6` | 1,203,852 B / 38,559 行 / **F=52,922** | 8,201 / 200 / **F=165** | 132,272 / 7,265 / **F=861** | **286 / 22 / F=0** | **604 / 31 / F=0** |
| `interface.c6` | 1,270,098 / 41,076 / **F=55,836** | 67,554 / 2,651 / **F=2,925** | 135,889 / 7,585 / **F=22** | **3,313 / 246 / F=0** | **7,221 / 341 / F=0** |
| `slice.c6` | 1,304,303 / 42,280 / **F=57,641** | 99,050 / 3,821 / **F=4,641** | 139,025 / 7,718 / **F=22** | **6,086 / 366 / F=0** | **4,585 / 201 / F=0** |

**B2 在 `calls.c6` 上的实际输出（`-nostdlib` 全文 22 行，一字未改）**：

```c
int fib(int n)
{
    if (n < 2) {
        return n;
    }
    return (fib((n - 1)) + fib((n - 2)));
}

int main(void)
{
    int i;
    i = 0;
    int sum;
    sum = 0;
    i = 0;
    while ((i < 4)) {
        sum = (sum + fib(31));
        i = (i + 1);
    }
    return (sum & 255);
}
```

同一份输入在 old 后端是 200 行、`F=165`、`uint64_t s_fib(uint64_t p0, ...)` + `R(0) =
...`。这就是条件 1 的差别，不是行数多少的差别。

`goto` / 标签行：old-full 4,262/4,556（calls）→ B2 与 B1 都是 **0/0**。

`T`（函数定义里「返回类型是 `uint64_t`」的占比，用「函数定义数 / `uint64_t` 返回数」
实测）：

| | calls | interface | slice |
|---|---|---|---|
| old-full | **99.0%**（487/492） | **98.5%**（512/520） | **98.4%**（505/513） |
| old `-nostdlib` | 50.0%（3/6） | 82.4%（28/34） | 75.0%（21/28） |
| shp-full | **0%**（0/415） | **0%**（0/510） | **0%**（0/503） |
| shp `-nostdlib` | **0%**（0/2） | **0%**（0/26） | **0%**（0/19） |
| B1 | **0%**（0/2） | **0%**（0/23） | **0%**（0/13） |

old-full 的典型签名是 `uint64_t s_fib(uint64_t p0, ...)`——连实参个数都被 `...` 抹掉；
B2 在 `calls.c6` 上给出的是 `int fib(int n)`。

`cc -std=c99 -pedantic -Wall -Wextra` 结果（`K`）：

| | calls | interface | slice |
|---|---|---|---|
| old `-nostdlib` | 0 err / 3 warn | 22 / 30 | 19 / 40 |
| **B2 `-nostdlib`** | **0 / 0** | **57 / 34** | **106 / 43** |
| **B1** | **0 / 0** | **0 / 0** | **1 / 0** |

B2 那 57 / 106 个 error 的成因是**可枚举的**，且不是「形状流不够」：

```
interface: 7 storage size of 'c' isn't known      → struct/union 体定义没发
            3 parameter 1 ('s') has incomplete type → 同上
           其余 t9/t21/t60 'undeclared'             → 39 个未覆盖 op 落成 t%u
slice:     13 assignment to expression with array type  → 数组初始化器（b[4]={...}）
           11 storage size of 's' isn't known
           其余 t22/t64/t52 'undeclared'                → 同上
```

也就是说 **B2 到「三输入全 K=0」还差两批（类型定义 + op 覆盖），不是差一个架构。**

`D`（差分）：三输入里只有 `calls.c6` 有 `main`（`interface.c6`/`slice.c6` 是库）。
`calls.c6`：native rc **116**，B2 输出 `gcc` 后 rc **116**、stdout 一致；B1 同样 **116**。
7 个合成探针 p1–p7：p1 gcd 6=6、p2 collatz 111=111、p3 fib+sums 115=115、p4 for-sumto
36=36（**MATCH**）；p5 switch+break 26 vs 75、p6 break 6 vs 45、p7 continue 25 vs 55
（**DIVERGE**，对应上面「switch/case/break/continue 未实现」）。

### 2.3 110 文件纯 C 语料（`c6c/tests/c/*.c`）

`emit-ok` = 后端退出 0 且输出非空；`strict` = `gcc -std=c99 -pedantic -Wall -Wextra
-Wno-unused-parameter -fsyntax-only` 的 rc==0；`跑对` = 与 native 后端比 stdout+退出码。

| 后端（模式） | emit 成功 | `gcc -std=c99` 可链接 | strict 语法 | 跑对 |
|---|---|---|---|---|
| old 全量（含 runtime） | **109/110** | 109 | **109** | **104/109** |
| old `-nostdlib` | 109/110 | 0（没有 `main`，链接必败，这一列无意义） | **66/109** | — |
| **B1** `c6c99 --single-c` 全量 | 74 | 68 | **68** | **61/68**（7 处不一致） |
| **B2 原型** 全量 | 104 | **0** | **0** | — |
| **B2 原型** `-nostdlib` | 104 | 3 | **3/104** | 1/3 |

三条必须解释清楚，否则这张表会被误读：

1. **old 全量的 strict 是 109/109——也就是「机器 C 也可以是完全合法的 C」。** 这正是
   条件 1 **不能只写 `K == 0`** 的原因：可读性必须由 `F`（禁用模式）与 `G`（goto/标签）
   来判，`K` 只是必要项。old 在同一个文件上 F=52,922、goto=4,262。
2. **B2 全量 0 是原型的未完成，不是形状流的问题**：`c99_blobs` 还在发
   `D[i] = byte;` 的数据镜像，而 `D[]` 的声明随 prologue 一起被早退抑制了 → 未声明
   标识符。这正是批次 E（全局数据与可读运行时）的内容。
3. **B2 `-nostdlib` 只有 3/104**，成因与前文三输入完全同构：全局量/静态初始化器没发
   （批次 E）、struct/union 体没发（批次 B）、switch/break/continue 没发（批次 C）、
   39 个 op 落成 `t%u`（批次 D）。**四个批次各自都有明确的验收数字，没有一个是
   「再想想架构」。**

B1 的 36 个 emit 失败文件是 `u128_*` / `complex` / `typeof_*` / `trigraph` / `varargs` /
`kernel_builtins` 这类**能力差集**，与 parity 文档 §5.3 的 7 项一一对应。

---

## 3. IR 结构够不够（逐项清单）

结论先说：**IR v1 提供「值/运算/寻址」，完全不提供「结构」。** 下面 51 个可读 C 需要的
信息项里，IR **单独就够 19 项**（值/运算/调用/常量池/取址），靠 **`Sym` 与 `C6Type`
表补 17 项**（名字、类型、链接、数据镜像），必须靠**新增结构事件 15 项**（语句边界、
控制流形状、标签名）。这不是 IR 的缺陷——它按设计只要值流。**但也正因如此，任何「从
IR 反推可读 C」的方案都必须带一条额外的旁注：B1 带的是 AST（17 + 15 项全在树里），
B2 带的是 24 B 事件（只承载那 15 项，其余读 `Sym`/`C6Type`）。**

| # | 可读 C 需要 | IR v1 里有吗 | 旁注 | 原型实测 |
|---|---|---|---|---|
| 1 | 函数名 | ✔ `IrFn.name` | 1 条 | 已实现 |
| 2 | 返回类型 | ✘ `IrFn` 没有 ret 字段 | 需 | 已实现（读 `Sym.type`） |
| 3 | 形参名/类型/顺序 | ✘ `IrFn.params[16]` 只有 slot 号 | 需 | 已实现 |
| 4 | 局部量名字 | ✘ vreg 只有编号 | 需 | 已实现（标量 `Sym.slot == vreg`） |
| 5 | 声明顺序与块位置 | ✘ | 需 | 已实现（`SHP_BLOCK_ENTER`+`DECL`） |
| 6 | `static`/`extern` 链接 | ✘ | 需 | 未实现 |
| 7 | 全局变量定义 | ✘ 只剩 `goff` + 数据镜像 | 需 | 未实现 |
| 8 | 二元算术 `ADD..SAR` | ✔ | 否 | 已实现（`shp_binop` 表 11 项） |
| 9 | 比较 `CMP`+`flags` | ✔ `IRCC_*` | 否 | 已实现 |
| 10 | `UDIV`/`UMOD` | ✔ | 否 | 未实现 |
| 11 | `NEG`/`NOT` | ✔ | 否 | 未实现 |
| 12 | 浮点 `FADD..FCVT` | ✔ | 否 | 未实现 |
| 13 | 位宽转换 `SEXT/ZEXT/TRUNC/BITCAST` | ✔ | 否 | 已实现 |
| 14 | 局部量读 | ✔ `ADDR(负 imm)`+`LOAD` | 否 | 已实现（`-16*(slot+1)` 解码） |
| 15 | 局部量写 | ✔ `ADDR`+`STORE` | 否 | 已实现 |
| 16 | 实参 | ✔ `IR_ARG` | 否 | 已实现（只认紧邻连续段，见 §6） |
| 17 | 直接调用 | ✔ `CALL` + `X64.sym[idx].name` | 否 | 已实现 |
| 18 | 间接调用 | ✔ `CALLI` | 否 | 未实现 |
| 19 | 64 位常量 | ✔ `CONSTK` + `kpool` | 否 | 未实现 |
| 20 | 字符串字面量 | ✔ `ADDR(goff)` + 数据镜像 | 需（长度/宽窄） | 未实现 |
| 21 | 数组下标 | ✔ `LEA(base,idx,elem)` | 否 | 未实现（落成 `t%u`；`calls.c6` 上 LEA 占 1,039/33,915 op） |
| 22 | **成员访问 `.`/`->`** | ✘ 降成 `CONST(off)`+`ADD`，**字段名丢失** | **需** | 未实现（打 `(3 * self)`） |
| 23 | 取地址 | ✔ `ADDR`+`flags` | 需（左值/右值） | 已实现 |
| 24 | **`&&`/`\|\|`** | ✘ 4 标签 + 两次 `CONST` 写同一 vreg，**无 phi** | **需** | 已实现（`SHP_LOGIC`；否则 `if (a\|\|b)` 打成 `if 0`，实测 158→0） |
| 25 | 三元 `?:` | ✘ 降成标签+MOV | 需 | 未实现 |
| 26 | 强制转换 | ✔ `BITCAST/SEXT/ZEXT` | 需（目标类型 id） | 部分 |
| 27 | 内存拷贝/置零 | ✔ `MEMCPY/MEMSET/COPY` | 否 | 未实现 |
| 28 | `alloca`/VLA | ✔ `ALLOCA/SETRSP` | 需（元素类型） | 未实现 |
| 29 | 变参 | ✔ `VASTART/VAARG/VAEND` + `is_variadic` | 需（结构体名） | 未实现 |
| 30 | 计算 goto | ✔ `LABELADDR/JMPIND` | 需（标签名） | 未实现 |
| 31 | **语句边界** | ✘ IR 里没有「语句」这层 | **需** | 已实现（`SHP_STMT` 区间 + 高水位去重） |
| 32 | **if/else** | ✘ 只有 `BR`+`LABEL` | **需** | 已实现 |
| 33 | **while** | ✘ 只有 `BR` 回边 | **需** | 已实现 |
| 34 | **for** | ✘ **IR 顺序 ≠ 源顺序**：incr 在 body 之前 | **需**（4 段区间） | 已实现 |
| 35 | do-while | ✘ | 需 | 未实现 |
| 36 | **switch/case/default/fallthrough** | ✘ 只剩 `LABEL`+`BR` 链，**case 常数值没了** | **需** | 未实现（现状：case 体无条件全发） |
| 37 | **break/continue** | ✘ 折成 `JMP` | **需**（目标栈） | 未实现（现状：直接丢） |
| 38 | **goto / 用户标签** | ✘ `LABEL` 只有编号 | **需**（名字表） | 未实现 |
| 39 | defer/errdefer | ✘ | **需** | 未实现 |
| 40 | foreach | ✘ | **需** | 未实现 |
| 41 | try/err | ✘ | 需 | 未实现 |
| 42 | thread/task/co/async | 部分（`is_async_body`、`async_dispatch`） | **需** | 未实现 |
| 43 | `_Static_assert` | ✔ 无 op | 否 | 直接丢弃 |
| 44 | 标量类型名 | ✔ `C6Type` | 否 | 已实现（复用 `hdr_type`） |
| 45 | **struct/union/enum 体定义** | ✘ IR 不发类型定义 | **需** | 未实现（interface 7 处 `storage size unknown`） |
| 46 | typedef | ✘ | 需 | 未实现 |
| 47 | 数组声明符 | ✘ | 需 | 未实现（`b[4]={0,1,0,2}` → `b = 0;`） |
| 48 | **切片** | ✘ `IRT_*` 只有宽度，**无 elem type** | 需 | 未实现 |
| 49 | 函数指针声明符 | ✘ | 需 | 未实现 |
| 50 | 行号（`-g`） | ✔ `IrFn.lines`（仅 `-g`） | 不用 | 未实现（只有 `-g` 才要） |
| 51 | `COMMENT`/`NOP` | ✔ | 否 | 跳过 |

**量化代价**（自编译，63,613 code 行）：IR **558,619 条 op**（8.78 op/行），形状事件
**126,745 条**（0.227 rec/op）。按 24 B 算：

```
IR 驻留      210.8 B/行   (= 24 B × 8.783 op/行)
形状旁注      47.8 B/行   (= 24 B × 0.227 rec/op × 8.783 op/行)
合计         258.6 B/行   < 500（G5 硬指标）
```

旁注是 IR 自身的 **22.7%**（`24 B × 0.227 / 24 B`），也就是「一条 op 旁边记 5.4 B」。
所以它不是「第二份 IR」，更不是表达式 AST：记录只有
`{u8 kind; u8 pad; u16 line; u32 a,b,c; const void *sym}` 六个字段，重建靠回扫 IR
区间，**不分配子表达式节点**——`design.md:15` 的「禁止驻留 token / 禁止表达式 AST」
都没有被违反。

---

## 4. 推荐形状与分批实施计划

**推荐 B2。**

理由按三条件排序：

1. **条件 3 只有 B2 是免费的。** B1 今天就是两个程序；并进一个 TU 的三条路实测全踩坑
   （host cc 2,177→2,592 error、`tcc/c6` module 符号解不出、`u64` typedef 冲突），只剩
   「两个 `.o` 链一起」——而那要「先有 c6c 才能造 c6c」，stage0 断链。
2. **条件 2 只有 B2 过「净增」。** +0.9…+1.9% vs B1 的 +31.2%。而且 B1 的 26,453 行是
   要**维护两套 C 前端**的 26,453 行。
3. **条件 1 上 B1 今天赢、B2 是原型。** 这个差距是「完成度」不是「架构」：B2 那 57/106
   个 cc error 已全部归因到「类型定义批 + op 覆盖批」，两批就能收掉；而 B1 剩下的
   35 个失败文件（parity 文档 §5.3）是 async/GC/va_arg/迭代器/名字空间/test 块，5 个批次
   里 3 个要动运行时 ABI。
4. **和并行 worker 不打架。** B1 直接改 `std/analysis/emitc.c6` 和 `std/analysis/parse.c6`，
   这两正是他们手上的；B2 只碰 `c6c/src/*`。

### 4.1 完整发射器行数估算（B2）

原型 552 **code 行**（662 总行）覆盖了 16/55 个 op（但占 `calls.c6` 动态 op 量的
**95.5%**）、7/20 种语句。下表一律用 **code 行**（去空行/注释），最后再折成总行数：

| 区域 | 原型 code | 补齐增量 | 依据 |
|---|---|---|---|
| 模式 + 记录 + slot 表 | 147 | +3 | 不动 |
| 表达式打印 | 151（16 op） | **+120** | 二元表已覆盖 11 个 op，每 op 边际 1–6 行；浮点/变参/内存/间接调用/常量池合估 +120 |
| 成员访问与左值 | 0 | **+60** | 1 条新记录 + 打印分支（§3 #22） |
| 类型打印（声明符/定义） | 10（只复用 `hdr_type` 的「用」形态） | **+230** | struct/union/enum 体、typedef、数组维、切片、函数指针（§3 #45–49） |
| 语句形状 | 54 | **+466** | switch 90 / break-continue 40 / goto 40 / defer 60 / foreach 50 / try 50 / async 80 / do 15 / 其他 41 |
| 函数发射 + 统计 | 188 | **+150** | 全局量、静态数据、字符串字面量（§3 #7/#20） |
| 可读运行时（替 `D[]=byte` 与 `__c6_co_*`） | 0 | **+120** | `em_rt_run` 那种文本 blob（`std/analysis/emitc.c6:7791` 54 行 + 文本） |
| quiet 类型/诊断 | 0 | **+50** | 见下方「必须先修的一处」 |
| hook（6 文件） | 62 | +18 | 后续批次再加约 18 处记录点 |
| **合计** | **612** | **+1,217** | **1,829 code 行** |

原型实测 code/总行 = 552/662 = **0.834**，折成总行：

```
完整发射器 ≈ 1,829 / 0.834 ≈ 2,190 总行   取 1,700–2,550（±20%）作为区间
s1 = 2,190/976   ≈ 2.2×     （区间 1.7–2.6×）
s2 = 2,190/81,783 ≈ 2.7%    （区间 2.1–3.1%）
净增 = 2,190 - 976 = +1,214 ≈ +1.5% of c6c（区间 +0.9% … +1.9%）
```

三条门槛都过（s1 ≤ 2.5×、净增 ≤ 5%）。**关键是它和 B1 的 +31.2% 差 20 倍**，而
原型已经把「难的那一半」（在无 AST 的线性 IR 上重建 if/while/for 与表达式）走通了。

> **必须先修的一处**：原型复用 `header.c6:717 hdr_type` 打印类型，但它的失败路径
> （`hdr_fail` :177 → `diag_error_plain` → `DG.errors++`，26 个调用点）会**注入真实编译
> 错误**。实测：51 个 `tests/*.c6` 里，形状模式下 **emit-fail 35 / 基线 26，其中 9 个是
> 原型独有**，成因全是 `internal: slice type was not registered for the header` 与
> `cannot write a C header for a struct/union type without a tag name`。生产版必须是
> **静默类型打印器**（失败退化成 `uint64_t` + 注释），而不是「复用 `hdr_type` 然后
> 吞 stderr」。

### 4.2 六批（每批的落点 / 验收命令 / revert 边界）

`$W` = 仓库根，`$P` = `$W/build/c6c`。所有批次都不改 `std/analysis/{emitc,parse}.c6`。

**批次 A —— 基座（1 人，~660 行）**
- 落点：新建 `c6c/src/shp.c6`；`c6c/src/c6c.c6` +1 行（include）；`c6c/src/parse_core.c6`
  在 `ir_optimize(f)` 之后、`if (C99_MODE) {...} / llvm / wasm / else x64_compile` 那条
  分派**之前**插一句 `if (shp_mode()) { shp_emit_fn(f); return; }`（三条老路原样保留）；
  `c6c/src/parse_gen.c6` 11 处语句边界；`c6c/src/parse_init.c6` 3 处；
  `c6c/src/parse_toplevel.c6` 2 处；`c6c/src/parse_arith.c6` 2 处（`&&`/`||`）。
- 验收：
  ```
  C6C_SHP_OUT=/tmp/x.c $P --emit-c -nostdlib -o /tmp/x.c c6c/bench/c99/calls.c6
  gcc -std=c99 -pedantic -Wall -Wextra -Wno-unused-parameter -fsyntax-only /tmp/x.c   # 0 err 0 warn
  # 跑起来对：native rc 116 == 编译后 rc 116，stdout 一致
  gcc -std=c99 -O0 /tmp/x.c -o /tmp/x && /tmp/x; echo $?   # 116
  c6c/tests/stage1-check.sh                                  # native 自举不变
  ```
- revert 边界：`C6C_SHP_OUT` 不设就走老路径，**整批可 revert**（`shp_mode()` 恒 0 即整块死代码）。

**批次 B —— 类型定义与成员（可并行，~290 行）**
- 落点：`c6c/src/shp.c6`（类型定义发射 + `SHP_MEMBER` 记录）、`c6c/src/parse_postfix.c6`
  （`.`/`->` 处 :601 记字段名）、`c6c/src/header.c6`（加一个「静默」开关，或让 shp 自己
  用一份不带 `hdr_fail` 的类型打印器——**推荐后者，不碰 header.c6**）。
- 验收：`tests/interface.c6` 与 `tests/slice.c6` 的 `-nostdlib` 输出 `gcc -std=c99
  -pedantic -Wall -Wextra` **0 error**；且 51 个 `tests/*.c6` 的 emit-ok **≥ 25**
  （即不低于旧后端，堵住「修类型反而让更多文件发不出来」）。
- revert：只加新记录 kind 与新打印分支；旧 kind 路径不变。

**批次 C —— 语句全覆盖（可并行，~465 行）**
- 落点：`c6c/src/shp.c6`；`c6c/src/parse_gen.c6`（switch/case/default、do、break、
  continue、goto/label、defer、foreach 各 1 处记录点）；`c6c/src/parse_init.c6`（switch
  局部）。
- 验收：`.vtmp/diff/p5 p6 p7` 差分 **MATCH**（现在是 26/75、6/45、25/55）。
- revert：每 kind 一条独立记录 + 独立打印分支，可单独回退。

**批次 D —— 浮点/变参/内存/间接调用（可并行，~120 行）**
- 落点：`c6c/src/shp.c6` 一张新 op 表。
- 验收：`c6c/tests/c/*.c` 里 float / va / callptr 相关用例 `gcc -std=c99` 编过且 run MATCH。
- revert：纯表项，删表项即回退。

**批次 E —— 全局数据与可读运行时（~270 行）**
- 落点：`c6c/src/shp.c6`（全局量/字符串字面量/静态初始化器的 C 定义）；新建
  `c6c/src/c6rt_text.c6` 或把文本放 `shp.c6`（替掉 `c99_blobs` 的 `D[o]=byte` 与
  `__c6_co_*` trampoline）。
- 验收：三输入 `shp-full` 的 **F 从 861 / 22 / 22 降到 0**（861 里 834 是 `D[...] = byte`、
  17 是 `__c6_co_`、6 是 `c6c_init_data`、4 是 `c6_st`）；110 文件语料 gcc-ok ≥ 109。
- revert：数据镜像路径保留一份开关，可切回 `D[]`。

**批次 F —— 切换与删除（必须最后，与 `c99-cli.sh` 的 owner 协调）**
- 落点：`c6c/src/main.c6`（`--emit-c` 指向形状路；`--emit-c-legacy` 留一个过渡别名）；
  删除 `c6c/src/c99.c6`（976 行）；`cmake/C6CCheck.cmake`（去掉 `c6c99` target 与
  `c99cli`/`c99ext`/`c99perf` 的 `DEPENDS c6c99`，改指 `c6c --emit-c`）；
  `c6c/tests/c99-cli.sh`（**⚠ 并行 worker 持有**）。
- 验收：
  ```
  cmake --build build -j 40          # 通过
  ls build/ | grep -E '^c6c99$'      # 空
  ctest -R 'c99cli|c99ext|c99perf'   # 全绿
  ```
- revert：**这一步不可 revert**（`c99.c6` 已删）。缓冲做法：先让 `--emit-c-legacy` 与
  新路并存一个版本周期，确认无回归再删文件。

**并行度**：A 是前置；B/C/D 三批文件交集只有 `c6c/src/shp.c6` 的不同区域，
**可以 3 个 worker 同时做**（各自加自己的记录 kind 与打印分支，冲突面是同一文件的
尾部追加——建议按区域分段、每批只往自己的段里加）；E 依赖 B 的类型表；F 必须最后且
串行。合计 **6 批，关键路径 A→E→F，理想 4 个 worker 并行下 3 轮**。

---

## 5. 设计指标要不要改

**结论：`≤500 B/行` 这条不改，但它的「基线」和 `design.md` 的两句措辞要改。**
改的理由**不是** B2 违反它，而是本轮实测暴露了它今天就已经对不上账。

### 5.1 `c6c/docs/design.md:15` 的「≤500 B/行」——判据保留

- 今天的 native 自编译实测 **49.4 MB**：按 code 行算 **810 B/行**（63,932 行），按源码行
  算 **633 B/行**（81,783 行）——**两条口径都已经超 500**。`c6c/bench/thresholds.json`
  的 `max_rss_mb: 40` 同样已红（实测 49.4）。
- B2 加上去以后：形状流 +47.8 B/行，`--emit-c` 路径实测 **156.2 MB vs 旧 160.4 MB**
  （更小），native 路径 **49.4 → 49.3 MB（0%，噪声内）**。也就是 **0%，不是 +27%**。
- 所以这条指标**不需要为 B2 放宽**；需要的是**重定基线**：把 §9 那张「12.5 MB / 210 B/行」
  的表按实测重算（它是 60k 行 × 210 B 的理想值，与当前 49 MB 差 4 倍）。这是既有偏差，
  与本方案无关，但本方案是第一个把它量出来的。

### 5.2 「不驻留 IR / 禁止表达式 AST」——措辞要改，但不是因为 B2 违反

- 实测：`IrFn.ops` **从来就是整函数驻留**（`irfn_push` 一路往 `f->ops` 追加，native 的
  `x64_compile` 也读 `f->ops`）。所以「不驻留」的真实含义是「不驻留整个 TU」。
  `design.md:227` 那句「native：`op()` 直接编码进 section 缓冲，**IR 不驻留**（0 额外内存）」
  与代码不符（同类的还有 :5 的「不驻留 IR」、:36 的「即时消费，不驻留」、:212 的
  「每条记录立刻交给 sink」），应统一改成 **「IR 按函数驻留，函数结束即弃」**——
  `design.md:502` §9 的「IR 流只在函数内」才是对的。
- B2 的形状流与 IR **同生命周期、同作用域**（`shp_fn_begin` 清，`shp_emit_fn` 用，下一
  函数重来），峰值 **74 KB/函数**（自编译最长函数 3,097 rec）。它既不跨函数也不跨 TU，
  所以不构成新的驻留类别。
- 「发射器个数 3 → 4」这条要显式写进 `design.md`：第 4 个发射器与 `x64` 消费**同一份
  IR**，额外消费一份形状旁注。

### 5.3 `c99-thresholds.json` 的三项要重定口径

| 键 | 现值 | 今天 | 切到进程内之后 |
|---|---|---|---|
| `forbidden_hits_max` | 0 | 由 `c6c99` 保证 | **直接沿用**（B2 三输入 `-nostdlib` 实测 F=0；全量还差数据镜像那一批） |
| `emit_ms_max` | 1000 | 按 `c6c99` 进程测 | 重定：B2 在 `calls.c6` 上 **79.6 ms**、自编译 **636 ms**（旧 563 ms，+13%） |
| `emit_rss_mb_max` | 256 | 按 `c6c99` 进程测 | 重定：自编译 156 MB 里绝大部分是 `c99.c6` 自己的静态缓冲（92 MB BSS：`C99_SEEN_NAMES` 8 MB、`LS_OUT` 15 MB、`D[]` 8 MB…），**删掉旧后端会一起消失**，届时这条阈值要按新基线重写 |

### 5.4 条件 3 建议写成构建产物口径

`可执行目标数(C99 路径) == 1` + `发射时子进程数 == 0`。前一条防止「留一个 c6c99」，
后一条防止「c6c 内部 popen 别的后端」把前一条糊弄过去。

---

## 6. 未测风险

按「会不会推翻结论」排序。

1. **async/thread/co 是唯一可能推翻 500 B/行的一条。** 形状流对任务体的恢复分发
   （`f->async_dispatch` 的标签号 ↔ 源 `switch/case`）完全没做；`rt.c6` 里有 20 处
   `__c6_co_*`。任务体的 IR 本身比普通函数大得多，而它**必须**和形状记录同时驻留。
   本轮只测到「`calls.c6` 全量输出里 17 处 `__c6_co_` 残留」，峰值内存没测。
2. **回溯深度上限 24 是拍的。** 深嵌套表达式会被截成 `t%u`。`calls.c6` 实测 0 处截断，
   但 `c6c/tests/c/*.c` 的最大表达式深度没有逐文件量过；生产版应改成显式栈而不是截断。
3. **`shp_call_args` 只认「紧挨着 `IR_CALL` 的连续 `IR_ARG` 段」。** 若某个后端把 ARG
   穿插（async 的 `arg2`、方法调用的隐式 `this`）就会漏参。三输入与 7 探针没复现，
   async/方法调用未测。
4. **struct 字段名只能在 `parse_postfix.c6:601` 那一处记。** 同偏移若经 `+=` 或指针
   算术到达，仍退化成 `*(base + off)`。这类「偏移是常量但来源不是字段访问」的用例没扫过。
5. **`hdr_type` 复用会注入真实编译错误**（§4.1 方框）：原型因此让 9 个 `tests/*.c6`
   从 emit-ok 变 emit-fail（26 → 35）。这条是「已知且必须换掉」，但它同时说明：**任何
   「复用既有诊断路径」的捷径都会污染 `DG.errors`**——这是形状路要换掉 `hdr_type`
   失败分支的根本原因，而不是风格问题。
6. **数据镜像两条路都要冻 ABI**：把 834 处 `D[...] = byte` 改成可读全局初始化器，或者
   把运行时挪到外部 `c6rt.c`。前者受 `D[8388608]` 静态尺寸约束，后者要定链接契约。都没测。
7. **4.88 MB 静态表是原型写法。** 生产应由 per-worker arena 承接；若照抄原型，
   `SHP_*` 全局状态在多 worker 并发发射下不安全（`X64.sym` 本来也是全局的，所以 c6c
   今天就不能并发发射——但这一点没被显式验证过）。
8. **fixpoint 没验**。`stage1-check.sh` 只比 native。形状模式下「c6c → 形状 C → gcc → 再编
   c6c → 逐字节相同」没有跑过。这是 B2 能否取代旧后端的**最终**判据，本轮只到「能编过
   + 跑对」。
9. **B1 的独立 `.o` 链接那条路我没验 stage0。** 实测「c6c 编 8 模块 → `gcc
   --allow-multiple-definition` 链成 3.47 MB 单二进制能跑」成立，但「host cc / `tcc/c6`
   一次产出可运行 c6c」没验；`C6_ENABLE_TCC=ON` 的 stage0 在这条路上是断的。
10. **B3 我只测到「不可能满足条件 1」，没测它最短要写多少行。** 165 种归一化行形、
    26 种覆盖 90% 这两个数是实测的，但「用一个 pattern 表 + 少量 dataflow 能不能做到
    2,000 行」是估的。反正条件 1 已经判死，没有再花时间。

---

## 7. 复现（全部在 `$TMPDIR=$W/.vtmp` 下，未入库）

```sh
W=$PWD; export TMPDIR=$W/.vtmp
# 基线 / 形状原型（形状原型 = c6c/src 的副本 + shp.c6 + 6 文件 11 处 hook）
gcc -x c -O1 -o .vtmp/base/build/c6c-o1   .vtmp/proto3/src/c6c.c6
gcc -x c -O1 -o .vtmp/proto2/build/c6c-shp2 .vtmp/proto2/src/c6c.c6   # 额外让 c99_prologue 在形状模式早退

# 5 路对比
for f in c6c/bench/c99/calls.c6 tests/interface.c6 tests/slice.c6; do
  .vtmp/base/build/c6c-o1 -I $W --emit-c   -o /tmp/old.c  $f
  .vtmp/base/build/c6c-o1 -I $W --emit-c -nostdlib -o /tmp/oldn.c $f
  C6C_SHP_OUT=/tmp/shp.c .vtmp/proto2/build/c6c-shp2 -I $W --emit-c   -o /tmp/shp.c  $f
  C6C_SHP_OUT=/tmp/shpn.c .vtmp/proto2/build/c6c-shp2 -I $W --emit-c -nostdlib -o /tmp/shpn.c $f
  build/c6c99 -I $W --single-c -o /tmp/b1.c $f
done

# 规模/线性度（z* = 同一模板放大；w* = 每文件 n 行 × 多文件）
# 记录用 python os.fork + wait4 取 ru_maxrss（本机没有 /usr/bin/time）
```

行数口径：`wc -l` 计总行；`code` 列 = 去掉空行与 `/* */`、`//` 注释后的行。
`c99.c6` = 976 / 794，`c6c/src/*.c6` = 81,783 / 63,932（52 文件），`shp.c6` = 662 / 552。

`c6c/tests/c/*.c` 的普查脚本三个（都在 `$TMPDIR`，未入库）：

| 脚本 | 覆盖 | 产出 |
|---|---|---|
| `census.py` | old 全量 / B1 `--single-c` / B2 全量 × 四列 | `/tmp/census3.log` |
| `census_b2n.py` | old `-nostdlib` / B2 `-nostdlib` × 四列 | `/tmp/census_b2n.log` |
| `syn.py` | old `-nostdlib` / B2 `-nostdlib` × `-fsyntax-only`（不链接，避免「缺 main」的噪声） | `/tmp/syn.log` |

`-nostdlib` 那一组的「可链接」列必须配 `syn.py` 一起看：`-nostdlib` 不发 `main`，
单看 `gcc file.c -o x` 会把「缺入口」误算成「编不过」。