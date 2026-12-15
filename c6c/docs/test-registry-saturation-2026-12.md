# test 注册表饱和（TESTS[512]）：重复 import 把 118 条测试挤掉的定位记录

> 日期：2026-12-08。来源：sub-157 轮次发现的现象；本文是在**完整仓库副本**
> （含仓库根 / `tcc/` 语料 / `tests/`）上套去重补丁、跑全量门禁后的复核与量化。
> 只测现象与修复，不引伸结论。

## 1. 一句话结论

c6c 的 `test "…" { }` 注册表是 **512 槽定长数组**（`src/parse_const.c6:566`
`static u32 TESTS[512];`），登记处对第 513 个起的块**静默丢弃**
（`src/parse_data.c6:1506` `if (NTESTS < 512) {`，没有 else 分支）。
import 是文本内联：同一模块被 import 多次，它的每个 test 块都会被解析、
登记一遍，重复项把 512 个槽占满后，**后面真正没登记过的测试块既不进表也
不被调用，而 `-test` 收尾统计只报 `NTESTS`，照样打 `0 failure(s)`**。
sub-157 的实测（x64lang 的 `src/x64/lift.c6`）：旧编译器报
`512 test(s), 0 failure(s)`，512 条 PASS 里只有 **192** 个不同名字；去重后
同一命令报 `310 test(s), 0 failure(s)`，310 条全唯一——**118 条唯一测试在
旧编译器下从未被登记、从未被运行，报告却显示全过**。

## 2. 机制：三个事实叠加

1. **注册表定长 512。** `c6c/src/parse_const.c6:566`：

   ```c6
   static u32 TESTS[512];
   static const char *TEST_NAMES[512];
   static const char *TEST_DESCS[512];
   static u32 NTESTS;
   ```

2. **超限静默丢弃。** `c6c/src/parse_data.c6:1506`（登记 test 块处）：

   ```c6
   if (NTESTS < 512) {
       TESTS[NTESTS] = (u32)s->val;
       TEST_NAMES[NTESTS] = arena_strdup(&A_main, nm);
       TEST_DESCS[NTESTS] = arena_strdup(&A_main, desc);
       NTESTS++;
   }
   pa_func_def(s, &td);
   ```

   没有 else。第 513 个起的块：函数体照样编出来（`pa_func_def`）、符号照样
   进符号表，只是 `c6test_N` 不进 `TESTS[]`——`src/parse_toplevel.c6:690`
   起的合成测试入口只循环 `for (i = 0; i < NTESTS; i++)`，所以它**永远不会
   被调用**。收尾统计打的是 `NTESTS`，于是「少跑了测试」在输出上看不出来。

3. **import 是文本内联，test 块随模块重复登记。** 同一个模块被 import 多次
   （或经菱形依赖被 import），它的文本会被内联多次、每个 test 块都被解析
   登记。sub-157 旧日志里单条 PASS 名最多重复 **28 次**（见 §3），这是
   「重复登记把槽占满」的直接观测。

## 3. 现场证据（sub-157 的 lift.log 新旧对照）

被测输入：x64lang 仓库的 `src/x64/lift.c6`（`c6c -I src -test src/x64/lift.c6`）。
该文件头部有被迫打上的规避注释（原文摘录）：

```
/* x64.decode and x64.ir are inlined here through x64.machine and x64.lower.
 * They are not imported directly because c6c textually re-inlines every
 * import and re-registers its test blocks in a fixed 512-entry table: the
 * redundant copies would otherwise push lift.c6's own tests out of
 * `c6c -test`. The omitted modules still run as their own command-line files. */
import x64.types;   /* 6 个 import：types / diag / elf / link / machine / lower */
```

两份日志（证据文件当时位于 `/tmp/s6q_work/unitlogs_{old,new}/lift.log`，
28,201 B / 19,141 B，可按 §5 的命令复现）：

| 项 | 旧（未打补丁的 c6c） | 新（去重补丁后的 c6c） |
|---|---|---|
| `PASS: ` 行数 | 512 | 310 |
| 唯一 PASS 名 | **192** | 310 |
| 重复最多的名字 | 28 次（RFLAGS 位与 Intel 手册一致 / 寄存器编号与 x86-64 编码一致 / 部分寄存器掩码） | 1 次 |
| 收尾统计 | `512 test(s), 0 failure(s)` | `310 test(s), 0 failure(s)` |
| 总行数（含统计行） | 513 | 311 |

集合差（`comm` 实测）：只在新日志出现的 PASS 名 **118** 条；
旧日志里没有一条新日志缺失的名字（缺失 0 条）。

**量化结论**：真实唯一测试 310 条，旧编译器只登记下 192 条——
310 − 192 = **118 条测试被挤掉**：它们从未被登记、从未被运行，
`-test` 退出码 0、报告 `0 failure(s)`。

## 4. 最小复现（A/B，不依赖 x64lang 语料）

生成一个含 **600 个唯一** test 块的文件（`module probe.big;` + 600 行
`test "probe N" { }`，共 601 行），分别用两版编译器跑 `-test`：

| 编译器 | 退出码 | 输出 |
|---|---|---|
| 未打补丁（c6c 0.7.0） | 0 | 512 条 `PASS: probe 1..512`，收尾 `512 test(s), 0 failure(s)`；**第 513 起的 88 条静默丢弃** |
| 去重补丁后（c6c 0.7.0） | 1 | `c6c: probe.c6:514: test 块太多（上限 512），无法登记：test:"probe 513"`，随后 `错误太多，停止` |

即：旧版把「注册表饱和」伪装成「512 条全过」；新版要么去重后如实登记，
要么明确报错。

## 5. 修复（去重补丁，3 个文件、4 个 hunk、+86/−0、5,054 B）

补丁形态 `patch -p1`（在 `c6c/` 目录下套）；本次在完整副本上 dry-run 全净、
正式套用无 offset / 无 fuzz，全树 `.rej`/`.orig` 为 0。

- `src/parse_const.c6`（+5）：新增去重键数组
  `TEST_KPATH[512]` / `TEST_KOFF[512]`。键 =（源文件路径，`test` 关键字
  偏移）：模块文本内联后同一模块会得到多个 owned=1 的 `SrcFile`（编号不同），
  不能按 `Tok.file` 去重，路径 + 改写后文本偏移才是稳定身份。
- `src/parse_data.c6`（+35）：登记前按键查重；命中的重复块**跳过整个
  `{ … }`**，不生成代码、不占 `c6test_N` 编号；登记成功时同时记录键；
  超限分支从静默丢弃改为 `pa_error("test 块太多（上限 512），无法登记：%s")`。
- `tests/test-flag.sh`（+46）：新增 6b) 两条用例，覆盖两种拼法——
  `same.c6`（同一文件连写两次 `import rp.dup;`）与 `diamond.c6`
  （经 `rp.a`、`rp.b` 各 import 一次的菱形依赖）；各断言 `PASS: dup-once`
  恰出现一次、收尾统计恰 `1 test(s), 0 failure(s)`。

注意：补丁**没有放大注册表**，512 这个上限仍在；它消除的是「重复 import
白白吃槽」和「超限静默吞测试」两件事。

## 6. 补丁后的全量门禁（完整仓库副本，c6c 0.7.0）

副本：仓库根 rsync（排除 `.git`、`build`、`build-*`、`packages`、`out`、
`*.o/*.a/*.exe` 等构建产物），`cmake -S . -B build` 配置
（C6_ENABLE_TCC=OFF，stage0 = 宿主 cc）→ `cmake --build build --parallel`
通过（43 s）。

| 命令 | 结果 |
|---|---|
| `cmake --build build --target fast` | exit 0（约 4 min，含外部语料） |
| `cmake --build build --target check-all-c6c` | **exit 0**，49 个 target 全部 Built（09:49:16–10:04） |
| `ctest --test-dir build -L regression-c6c --output-on-failure` | `100% tests passed, 0 tests failed out of 92` |
| `c6c/tests/test-flag.sh`（补丁改的文件） | `-test 回归：通过 21 / 失败 0`（基线 19 条 + 补丁新增 2 条，全绿） |
| `c6c/tests/run.sh` | `前端回归：通过 117 / 失败 0 / 跳过 0（gcc 作为 oracle）` |

check-all-c6c 内的要点（逐条实测）：

- 自举 fixpoint：**逐字节相同**（c6c2 == c6c3，3,458,720 字节），
  selfhost-O1 / O2 / O3 三个优化档同样逐字节相同。
- 单元测试 21/0；`-test` 回归 21/0（新增 2 条在内）；`-run` 回归 15/0；
  `-o` 路径语义 11/0；前端回归 117/0；`regression-c6c` 92/0；
  std 模块 397/0；tests 前端 139/0、跑通 78 + 仅编译 2；
  编译期诊断 327/0；`-c` 12/0、链接器 13/0、动态链接 18/0、共享库 28/0、
  `-b` 9/0、`-g` 9/0、`-S` 12/0、native 内联汇编 10/0、aarch64 11/0、
  wasm32 直出 15/0、嵌入 API 5/0、安装契约 12/0、stage1 自编 4/0、
  pm 88/0；C99 后端 vs native 一致 103 / 不一致 0；LLVM IR 后端 vs native
  一致 103 / 不一致 0；c-testsuite 语言层 149 通过 / 语言层失败 0
  （1 条超出口径，闸门绿）。
- `build-tcc`：c6c 编出的 tcc 跑 tests2 **118/144**，与
  `c6c/README.md` 记录的基线（「那个 tcc 跑 tests2 118/144」）一致；
  第三代 selfhost（它再编一遍 tcc.c）编出 OK / 抽查 4 条，坏 0。
- `tests1-check` 3 通过 + 缺外部符号 1 + 跳过 7（共 11，与既有基线同口径）；
  `tests2-check` 117 通过 / 架构性 n/a 10 / 仅编译 8 / 上游 expect 旧 9 /
  **意外失败 0**（共 144）。
- **SKIP 一条**：`kernelvmlinux` 在拉取 linux-6.12.tar.gz 时下载截断
  （`gzip: stdin: unexpected end of file`），按设计 SKIP(0)。
  属网络环境问题，与补丁无关（该 target 本来就「依赖不全时 SKIP」）。

## 7. 遗留

- 512 这个注册表上限本身仍在（补丁只去重 + 显式报错）。真有 >512 条唯一
  test 的 TU 现在会**明确失败**而不是静默少跑；要不要放大表或改成动态表
  是另一个决定，本文不预设立场。
- 文档索引（`docs/README.md` 或 `c6c/docs/STATUS.md`）没有挂这条记录的
  链接，集成时由维护者决定挂哪一侧。

## 8. 2026-12-16 续：把上限抬到 2048（分支 `feat/test-reg-cap-2048`）

§7 第一条当天就成了硬阻塞：airouter 的一个任务往 `src/air/bill_gate.c6` 加
5 个 `test "reap*"` 块，工程级 `c6c test` 直接编译期失败——10 条
`test 块太多（上限 512），无法登记：…`（同一批块在它每个 importer 的副本里
各报一次），退出 1、`make test` 红。同一天，`c6c -test src/air/bill_gate.c6
-test-filter=reap` 是 5/0 全绿：模块级那条进程远不到 512。

现场数字：airouter 的工程级注册数**正好 512**（它的 import 闭包按 importer
展开后合计 512 块）。也就是说这个仓库从此再加任意一个 test 块就编不过，除非
扩容——不是「某次写多了」，而是天花板已经贴脸。

改动（2 文件，+13/−8）：

- `src/parse_const.c6`：加 `#define C6_TEST_MAX 2048`，五张表（`TESTS`、
  `TEST_NAMES`、`TEST_DESCS`、`TEST_KPATH`、`TEST_KOFF`）一律按它定容，
  容量这件事从此只有一处。
- `src/parse_data.c6`：登记门改 `if (NTESTS < C6_TEST_MAX)`，错误文案把容量
  打出来（`test 块太多（上限 %d）…`），以后换容量不用改文案。

语义一条没动：去重键仍是 `path + '\0' + offset`（§3），超限仍是显式编译期
失败（§4 的「宁可编不过，不静默少跑」），前端判定顺序不变。选 2048 而不是动态
表：注册表只在编译期用，2048 档的静态成本约 80KB（BSS 级），一次改完；动态表要
碰 arena 生命周期和 `pa_*` 错误路径，不值当。

验证：同一份 airouter 源码，工程级登记数 512 → **517**，5 条新块全部执行；
`c6c --version` 仍 0.7.0。

**交接注意（务必看）**：我是用 `c6c build`（native 后端）在这份源码上重编的，
产物 96MB、链接报告 `数据 92702632 / bss 0`。拿它跑 std 会挂两条——
`std/text/num.c6` 的「最短表示 %g：尾零、阈值、负零」（0.0001234）与
`std/data/json.c6` 的「数字：手写节点的写出仍然是合法 JSON」；而现行
`c6c/build/c6c`（1,337,944 字节，带 GCC `.comment` 段）跑同一套 std 是 0 失败。
本改动只放大静态数组与登记门，不碰代码生成，所以这两条只能解释成产物差异：
要么现装的 `build/c6c` 不是这份源码 native 构建的产物，要么 native 后端在这两处
有 codegen 缺陷（`数据 92702632 / bss 0` 的布局也侧面说明它和现装产物不是一条路）。
合并后请按平时的路线重出 `build/c6c`，并把 native 构建产物跑 std 的结果单独记一笔。
