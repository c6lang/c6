# 可行性报告：tests2 与裸机测试收拢到 `tests/`

> **状态**：调研报告（本轮只出报告，不改代码） · **范围**：c6c 侧两个
> “测试实现不在 `tests/` 下”的家族——`tcc/tests/tests2` 上游语料（在
> `check-all-c6c` 内）、`examples/boot` 裸机 + `examples/freestanding_*`
> 无 libc 案例（只在 tcc 形态，**不在** `check-all-c6c` 内） ·
> **关联**：[c6c 验收对照表](../../c6c/docs/acceptance.md)、
> [测试手册](../manual/testing.md)、[文档索引](../README.md)

## 0. 结论摘要

| 家族 | 形态 A：驱动/清单进 `tests/` | 形态 B：语料文件搬进 `tests/` | 形态 C：改写成 `tests/*.c6` test 块 | 推荐 |
|---|---|---|---|---|
| `tcc/tests/tests2`（144 条上游 C 用例） | **可行（推荐）** | 不可行/不应做 | 不可行/不应做 | 形态 A 最小集：4 个 driver/豁免文件搬 `tests/tcc/`（另改 `scoreboard.sh` 2 处引用），语料留在 `tcc/` |
| `examples/boot` + `freestanding_*` | 可行但**已经是现状**（驱动就在 `tests/regression.sh`） | **有条件可行（推荐）** | 不可行/不应做 | 形态 B 只搬夹具/payload 到 `tests/boot/`、`tests/freestanding/`，驱动与 CMake 不动 |

**一句话结论**：两个家族都**不能**把“用例本体”转成 `tests/` 的测试用例
（形态 C）；能落地的收拢是 tests2 的 4 个 driver 文件 + 裸机的 18 个夹具/payload
文件搬进 `tests/`（合计约 5–8 人时），而且**都不增加 `check-all-c6c` 的门禁
强度**——裸机族本来就不在那个门禁里，tests2 的语料与 oracle 也必须留在原地。

三个先要纠正的前提：

1. **`check-all-c6c` 并不包含任何 `fstest*` 用例**（38 项依赖里没有，
   `cmake/C6CGate.cmake:21-26`）。裸机/freestanding 家族目前只由 tcc 侧
   `check-all` 调度（`tests/regression.sh` 的 `fstest*` 分支），且 `fstest` /
   `fstest-go` 硬编码 `./tcc/c6`（`tests/regression.sh:962,967-969`），在
   `C6_ENABLE_TCC=OFF` 的默认构建里没有可执行对象。该族 9 个 CTest 用例也只在
   `C6_ENABLE_TCC=ON` 时注册（`cmake/C6Testing.cmake:134`）。
2. 因此“把 `check-all-c6c` 里非 `tests/` 的测试转成 `tests/` 用例”对裸机家族
   不是“搬家”问题，而是**要不要把它加进 c6c 门禁（形态 D，不可行）、以及
   用什么编译器编 payload** 的问题；能做的只是把夹具/payload 的归属挪到
   `tests/` 下（形态 B），这**不增加门禁强度**。
3. 两个家族都**不能**把“用例本体”转成 `tests/` 的 `.c6` test 块（形态 C）：
   tests2 会换掉被测对象（C 编译器 → c6 语言），裸机用例会换掉被测性质
   （无 libc / 无 crt / 自己发 syscall 变成 libc 下跑）。

## 1. 前提：`check-all-c6c` 到底是什么

### 1.1 它是 38 个 custom target 的扁平依赖图，不是 CTest

`check-all-c6c` 定义在 `cmake/C6CGate.cmake:21-26`，38 项 `DEPENDS`：

- 34 条“跑一个 `c6c/tests/*.sh`”的 target（`unitcheck`、`ctest-c6c`、`pmtest`、
  `stdtest`、`diagtest`、`tests2-check` 等，实现表见
  `cmake/C6CCheck.cmake` 的 45 个 `c6c_target()`）；
- 2 条内联命令 target：`hello`（`c6c --hello`）与 `build-tcc`（编出
  `tcc-c6c` 再跑 `tcc-self-check.sh`；它 DEPENDS 的 `c6c-tcc-corpus`
  （`C6CCheck.cmake:222-226`）**不在** `check-all-c6c` 的依赖表里）；
- 1 条聚合转发：`selfhost-opt`（`:130-139`）；
- 1 条条件项：`${C6C_LLVM_TARGETS}`（有 `llc` 时才含 `llvmtest`，
  `cmake/C6C.cmake:69-74`）。

**它一条 CTest 用例都不转发**。转发给 CTest 的是另一个 target `check-c6c`
（`C6CGate.cmake:105-110`，`ctest -R "^c6c-" -LE perf`）。

### 1.2 CTest 视角：默认构建 `ctest -L c6c -LE perf` 是 98 条

本 worktree 实测（`/tmp` 配置构建，`C6_ENABLE_TCC=OFF`）：

```
$ ctest --test-dir /tmp/c6c-8fdb01cd -N -L c6c | tail -2
Total Tests: 98
```

构成：6 条 c6c 专用用例（`c6c-build`/`c6c-lint`/`c6c-check-all`/`c6c-tests2`/
`c6c-tests1`/`c6c-pm`，注册在 `C6CGate.cmake:40-75`）+ 92 条
`c6c-regression/<case>`（`C6Testing.cmake:218-245`，清单
`c6c/tests/regression-c6c.list`）。`C6_ENABLE_TCC=ON` 时 `ctest -L c6c` 只剩
6 条（OFF 专属的 `c6c-regression/*` 不再注册）。

CI 的 c6c 主门禁跑的就是这条选择器（`.github/workflows/ci.yml:130`、`:247`）；
**CI 没有任何一步调用 `check-all-c6c` target 本身**（`grep check-all-c6c
ci.yml` 只命中注释 `:89`、`:142`）。

### 1.3 当前门禁的两处结构性问题（影响任何“收拢”方案）

**（a）同一批测试在 CTest 视角下跑两遍。** `ctest -L c6c` 同时选中：

- `c6c-check-all` → `--target check-all-c6c`，其依赖链含
  `tests2-check`/`tests1-check`/`pmtest`/`regression-c6c`；
- 独立的 `c6c-tests2`/`c6c-tests1`/`c6c-pm`，各自又编同一个 target；
- 92 条 `c6c-regression/*` 与 `c6c-check-all` 里的 `regression-c6c` 重复。

6 条聚合用例共用 `RESOURCE_LOCK "c6c-builddir"`（`C6CGate.cmake:43-75`），
所以它们串行——重复执行不会互相踩，但会让总时长变长。直接
`cmake --build build --target check-all-c6c` 只跑一次。

**（b）`kernelvmlinux` 的归属自相矛盾。** `check-all-c6c` 的依赖里含
`kernelvmlinux`（`C6CGate.cmake:25`），但 `C6CCheck.cmake:101-103` 与
`ci.yml:142` 的注释都写“不放 fast / check-all-c6c，由 CTest 用例单独调度”。
另外 `check-c6c` 的 `-R "^c6c-"` 也会选中 `c6c-kernelvmlinux`（它的 label 是
`linux-kernel`，`-LE perf` 挡不住）：

```
$ ctest --test-dir /tmp/c6c-8fdb01cd -N -R '^c6c-' -LE perf | grep -E 'kernel|Total'
  Test   #7: c6c-kernelvmlinux
Total Tests: 99
```

本报告只记录这个矛盾，不把它作为迁移方案的一部分。它在 CI 里确实有副作用：
c6c job 的 `ctest -L c6c` → `c6c-check-all` → `check-all-c6c` → `kernelvmlinux`，
缺内核源码树时会先尝试下载 linux-6.12、再因缺 `bison/flex/libelf` 构建失败而
SKIP（`c6c/tests/kernel-vmlinux.sh:48,74-85`）。

### 1.4 关键口径：`tests/` 零登记，`c6c/tests/` 要登记两次

| 想加一个测试 | 必改文件 | 会被门禁自动跑到吗 |
|---|---|---|
| `tests/<name>.c6`（test 块） | 只加文件 | 会（`tests/run-tests.sh`、`test-c6c` 的 `find tests`） |
| `tests/errors/<name>.c6`（`// EXPECT`） | 只加文件 | 会（`tests/run-tests.sh`、`diagtest`） |
| `tests/unit/cases/<name>.c6` | 只加文件（可选 `.meta`） | 会（`unitcheck`） |
| `tests/regression.sh` 新 `case)` 分支 | 改脚本（+ 可选分组/清单） | 会（`C6Testing.cmake:43-58` 扫描注册） |
| `c6c/tests/<x>.sh` | 新脚本 **且** 在 `C6CCheck.cmake` 加 `c6c_target()` **且** 挂进 `fast`/`check-all-c6c` | 登记漏一处就不会跑 |

现成反例：`emitheader`/`libcheck`/`ubcli`/`tcc-tests`/`scoreboard` 已定义 target
（`C6CCheck.cmake:60,71,90,193,196`）但既不在 `fast` 也不在 `check-all-c6c`，
CI 也没有——注册 ≠ 进门禁。这决定了“转成 `tests/` 用例”的真正收益：
**把登记成本从 2~3 处降成 0 处**。

一个容易忽略的副作用：`tests/` 根的 `.c6` 不只被 `test-c6c` 消费，还是 tcc
形态 `fstest-bare-tests` 的裸机 payload 隐式清单（`examples/boot/runtests.sh:32`，
只扫顶层，§3.6）。所以往 `tests/` 根加 `.c6` 时，要么保证它能在裸机上跑，
要么在块上一行写 `// BARE-SKIP`。

## 2. 家族一：`tcc/tests/tests2`

### 2.1 语料与上游语义

- `git ls-files tcc/tests/tests2` = **291** 个 tracked 文件：**144** 个 `.c`
  （142 条标准用例 + 2 个 helper TU `104+_inline.c`/`120+_alias.c`）、
  **142** 个 `.expect`、2 个头文件、`threads.h`、`Makefile`、`LICENSE`。
- 体量：`cat *.c | wc -l` = **11,315** 行，`cat *.expect | wc -l` = **2,623** 行。
- 这是 vendored 上游：`tcc/` 是“上游基线（`README.md:970` 钉的 `2d3eea2`）+
  每个 c6 补丁一个提交”；语料本身也被改过（如 `537c850` 把 156–177 号 c6 扩展
  用例**移出** tests2），说明仓库的既定分工是“上游 C 语料留 tests2、c6 语言用例
  在 `tests/`”。
- 上游 `tcc/tests/tests2/Makefile` 的判定语义远不止“编译+运行”：
  `SKIP` 平台表（`:11-78`，本机跳过 8 条，`make -n tests2.all` 展开 134 条）、
  `ARGS`（`:80-84`，2 条）、`NORUN`（`:86-88`）、逐文件 `FLAGS`
  （`:90-101`，`-lm`/`-pthread`/`-dt`/`-b`/`-fdollars-in-identifiers`）、
  `GEN`/`GEN-ALWAYS`（`:103-116`）、`T1` 多命令（`:113-179`，多 TU / 两遍 `-c` /
  多组 `.o`+`.so`+`.exe`）、`T3` 输出过滤（`:182-196`，编译告警也进输出、
  `sed` 去掉源码路径、逐字节 diff）。

### 2.2 消费者（4 个 driver，2 类角色）

| 消费者 | 入口 target | 被测编译器 | 判定 |
|---|---|---|---|
| `c6c/tests/tcc-tests2.sh` | `tests2-check`（`C6CCheck.cmake:189-191`），`fast` 与 `check-all-c6c` 都依赖 | `c6c/build/c6c` 直接编 | 记分板 + 闸门：`c6c/tests/tcc-na.txt` 之外的失败不许有（`:180-183,224`） |
| `c6c/tests/tcc-self-check.sh` | `build-tcc`（`:228-238`） | c6c 编出的 `tcc-c6c` | 地板线 `MIN=100` + 第三代 selfhost 抽查 4 条（`:77-103`） |
| `c6c/tests/g2c-tests2.sh` | `g2c-check`（`:240-242`，**不在任何聚合门禁**） | c6c 编出的 tcc | 输出比对，`fail>0/cerr>0` 即非 0 |
| `tcc/tests/tests2/Makefile` | tcc 侧 `test`/`test-plain`（`tests/regression.sh:633-639`）、CTest `c6-tests2`（`C6Testing.cmake:144-157`） | tcc 产品形态 `tcc/c6` | 上游 make 语义（本机 134 条） |

c6c driver 只近似了上游语义：不传 `FLAGS`、不实现平台 `SKIP`、只特判
`120_alias`/`146_tls_extern` 两条多 TU 形状；它用 `n/a`/`仅编译`/`expect 旧`
三类标签吸收差异（`c6c/tests/tcc-tests2.sh:39-52,63-70,78-84,107-119`）。
豁免表 `c6c/tests/tcc-na.txt` 现有 **10** 条，每条形如 `用例名<TAB>具体卡点`。

不在门禁、但会因搬家而断的消费者：

- `c6c/tests/scoreboard.sh` 直接调 `"$HERE/tcc-tests2.sh"`（`:19`）与
  `"$HERE/g2c-tests2.sh"`（`:22`），并调 `"$HERE/tcc-tests1.sh"`（`:20`）；
- 同名 target `tcc-tests`（`C6CCheck.cmake:193-194`）与 `scoreboard`
  （`:196-197`）也各自 `COMMAND ./tests/…`，两者都不在 `fast`/`check-all-c6c`。
  `scoreboard` 是“三把尺子一次跑完”的开发工具（tests2 / tests1 / g2c），
  静默断掉不会有人发现——这正是“登记分散”的典型代价。

### 2.3 当前基线（本 worktree 实测，不是文档抄来的）

```
$ C6C=$PWD/c6c/build/c6c ./c6c/tests/tcc-tests2.sh -j8
tcc tests2：通过 117 / 架构性 n/a 10 / 仅编译 8 / 上游 expect 旧 9 / 意外失败 0 （共 144）
[rc=0]
```

`-j8` 2.16 s，`-j1` 5.69 s。注意分母 144 ≠ 上游 make 的 134：c6c driver 按
`*.c` 全扫（含 2 个 helper TU、并照跑上游会 SKIP 的 8 条），三类标签兜住差异。

文档基线已漂：`c6c/docs/acceptance.md:123` 仍写
`115 / n/a 7 / 仅编译 8 / expect 旧 14`，`CHANGELOG.md:885` 的
`117 / 10 / 0 意外失败` 才与实测一致。

### 2.4 形态 A（驱动/清单进 `tests/`）：可行，推荐

**做法（最小集）**：

1. 新建 `tests/tcc/`（与 `tests/unit/` 同级，避免和 49 个 `tests/*.c6` 混在根）。
2. `git mv` 这 4 个文件（同一族的 driver + 豁免表，不能只搬一半）：
   - `c6c/tests/tcc-tests2.sh`
   - `c6c/tests/tcc-self-check.sh`
   - `c6c/tests/g2c-tests2.sh`
   - `c6c/tests/tcc-na.txt`
3. 改 4 处 CMake `COMMAND` 路径。`c6c_target()` 的 `WORKING_DIRECTORY`
   固定为 `c6c/`（`C6CCheck.cmake:24`），所以搬走的相对路径必须改成绝对路径：
   `:190`（`tests2-check`）、`:194`（`tcc-tests`）、`:234`（`build-tcc` 内调
   `tcc-self-check.sh`）、`:241`（`g2c-check`）；`:191` 的 COMMENT 文案同步。
   `scoreboard` target 的 `:196-197` 不动（脚本不搬）。
4. 改两个留在原地的消费者：
   - `c6c/tests/scoreboard.sh:19,22` 的 `$HERE/tcc-tests2.sh` /
     `$HERE/g2c-tests2.sh` → `$HERE/../../tests/tcc/…`（`:20` 的
     `tcc-tests1.sh` 不动）；
   - `c6c/tests/tcc-self-check.sh:4-9`、`tcc-tests2.sh:7`、`g2c-tests2.sh:8`
     的用法注释路径。
5. 可选顺手修：`g2c-tests2.sh:12` 的 `ROOT=${ROOT:-$HERE/../../..}` 本来就比
   正确值多一层（`c6c/tests` 与 `tests/tcc` 距仓库根都是 2 层，搬家不改变
   层数；CMake 门禁注入 `ROOT` 掩盖了它，只有手工跑才断），建议同批改成
   `$HERE/../..`。`tcc-tests2.sh:11` 的 `TCCDIR`、`tcc-self-check.sh:14` 的
   `ROOT` 默认值层数不变，无需改。
6. CTest 注册**不变**：`c6c-tests2` 仍转发 `--target tests2-check`
   （`C6CGate.cmake:57-61`），`fast`/`check-all-c6c` 依赖名也不变。
7. 文档同步（路径 + 基线数字）：`c6c/docs/acceptance.md:130,276`、
   `c6c/docs/plan.md:234`、`third_party/c-testsuite/README.md:17`、
   `ci.yml:127`（注释）、`docs/design/selfhost-build-investigation.md:58`。
   历史 `CHANGELOG`/`c6c/docs/todo.md` 里的旧路径按“历史账本”不回改。

**收益**：driver 与豁免表进入 `tests/` 的零登记世界；语料、`.expect`、
上游 Makefile 全部原地不动，`make -C tcc/tests/tests2`、`ctest -L daily`、
`ctest -L regression` 三条上游入口零影响。

**单一事实源**：`tests/regression.sh` 的 CMake 扫描只认脚本里的 `case)` 分支，
不扫描任意 `tests/*.sh`。所以形态 A 不会把 tests2 变成“只改 `tests/` 就自动
注册”——注册仍显式写在 `C6CGate.cmake`。**不建议**把 tests2 塞进
`tests/regression.sh` 的 case：`test)` 是 tcc 形态的 `make` + `C6_TCC_DIR` 语义，
而 `C6_ENABLE_TCC=OFF` 下 `regression-c6c.list` 的执行环境是
`C6_CC=<c6c>`（`C6Testing.cmake:238-244`），两者都不匹配 tests2 driver 需要的
“c6c 二进制 + 语料绝对路径”。

**可选的去重**：删掉 `C6CGate.cmake:57-61` 的独立 `c6c-tests2` CTest 用例，
保留 `check-all-c6c` 依赖与 `--target tests2-check` 单跑入口。这样 CI 的
`ctest -L c6c` 由 98 → 97，不再对一条 2 s 的脚本跑两遍。反方案（删聚合依赖、
只留 CTest 用例）会让直接 `--target check-all-c6c` 的人漏跑 tests2，不推荐。

**工作量与风险**：约 2–3.5 人时 + 5–10 分钟机器时间。主要风险是 CMake 的
相对路径改成绝对路径时漏一处（CWD 是 `c6c/`）、`scoreboard.sh` 的
`$HERE` 引用漏改（不在门禁，断了没人发现）、`tcc-na.txt` 的 TAB 被编辑器
改成空格（会立刻红，好定位）、文档路径残留（`grep -rn 'c6c/tests/tcc-'
--include='*' .` 校验）。

### 2.5 形态 B（语料搬进 `tests/`）：不可行/不应做

要同批改 7 个面：291 个文件 `git mv`、上游 `tcc/tests/tests2/Makefile`
（`SRC`/`VPATH`）、`tcc/Makefile` 的 `test` 入口、`tests/regression.sh`
`test`/`test-plain`、`cmake/C6Testing.cmake` 的 `c6-tests2`、c6c driver 与
`scoreboard.sh` 的默认值、大量文档。理由：

1. **破坏上游同步模型**：未来导入上游基线时 291 个文件整批 delete/modify 冲突；
2. **拆掉 oracle 自包含性**：`tcc/tests/tests2` 是上游 tcc 自己的测试套件，
   搬走后 `make -C tcc test` 断，而 `third_party/c-testsuite/README.md:16-19`
   明确“没有 vendoring 的 69 条 tinycc 用例，就是因为 `tcc/tests/tests2`
   已是同一批文件”；
3. **许可边界**：`tcc/tests/tests2/LICENSE` 明确与 TinyCC 同条款（TinyCC 本体是
   LGPL-2.1），`tests/` 在主许可 MIT 的树里，搬进来会让“哪块是 MIT、哪块是
   LGPL”难以机器判定；
4. **收益为零**：语料是数据，driver 才是测试实现；搬数据不改变任何判定能力。

### 2.6 形态 C（改写成 `tests/*.c6`）：不可行/不应做

1. **被测对象变了**：tests2 量的是 c6c 的 C 前端/后端/libc 运行时；写成
   `tests/*.c6` 的 `test` 块就变成量 c6 语言。`537c850` 恰恰是反方向——
   把 c6 扩展用例从 tests2 移出。
2. **判定机制装不下**：`tests/` 侧的运行器只认 `.c6` test 块，没有上游
   `NORUN`（只编不跑）语义（8 条用例是这种）；`tests/*.c6` 没有逐文件 FLAGS
   （`-b`/`-dt`/`-pthread`/`-lm`）；`tests/tu/` 只支持“同名第二 TU”，装不下
   `113_btdll`/`148_linker_symbols` 这类多产物用例；`.expect` 是逐字节比对，
   `// EXPECT` 只是子串断言。
3. **规模与维护**：11,315 行 C + 2,623 行 expect，按每条 0.5–2 人时重写约
   **70–280 人时**，且之后每次上游更新都要人工同步，等于永久 fork。
4. **丢掉 oracle**：tests2 的价值在“上游写的、不是我写的”。

### 2.7 推荐

形态 A 最小集 + 可选去重 + 同批修基线文档；明确不做 B、不做 C。理由：
这是唯一“测试实现进 `tests/`、语料与上游 oracle 零影响”的方案，工作量与风险
都在一次提交可控范围内。

## 3. 家族二：`examples/boot` 裸机 + `examples/freestanding_*`

### 3.1 资产与归属：驱动在 `tests/` 下，夹具/payload 不在

这一族**不是“测试实现在 `c6c/tests/` 下”**，而是反过来：9 个用例的驱动分支
本来就在 `tests/regression.sh:961-1027`，清单在 `:48-49`，CTest 注册在
`cmake/C6Testing.cmake:164-217`。不在 `tests/` 下的是**夹具与被跑的内容**：

- `examples/boot/` 14 个文件（约 100 KB / 2,459 行）：`boot.S`（512 B 引导扇区）、
  `boot.ld`、`ap.S`、`build.sh`（构建+启 qemu）、`runtests.sh`（裸机遍历器）、
  `harness.py`（把 `test` 块编成裸机入口）、`flat.py`（ELF→扁平二进制）、
  `io.c`（两条 outb）、`shim.plain.c`（libc 替身）、`sched.plain.c`（SMP 调度）、
  以及 4 个裸机 payload `main.c6`/`go_bare.c6`/`handle_bare.c6`/`smp_bare.c6`；
- `examples/freestanding_{fstr,go,noos}.c6` + `freestanding_pthread.c`（637 行）。

9 个用例：`fstest`、`fstest-go`、`fstest-noos`、`fstest-qemu`、
`fstest-bare`、`fstest-bare-tests`、`fstest-bare-go`、`fstest-bare-handle`、
`fstest-bare-smp`。

### 3.2 运行口径与依赖

- **只在 tcc 形态注册**：`if(BUILD_TESTING AND C6_ENABLE_TCC)`
  （`C6Testing.cmake:134`）。默认 `C6_ENABLE_TCC=OFF` 的树上 `ctest -N` 共
  100 条、`fstest` 命中 0（实测）。
- **硬编码 tcc 夹具**：`tcc/c6`、`tcc/libtcc1.a`（`build.sh:59-80`、
  `tests/regression.sh:962-974`；只有 `fstest-noos` 用 `$C6_CC`）。干净树里
  两者都不存在（`tcc/.gitignore` 忽略）；tcc 形态构建或
  `make -C tcc c6` + `make -C tcc/lib` 才会出现。
- **外部工具**：`as`/`ld`/`objcopy`、`qemu-system-x86_64`、`python3`
  （`flat.py`/`harness.py`）。KVM 缺失自动退 TCG（`build.sh:114-117`）。
- **CTest 属性**：label `regression` + `parallel` + `core` + `freestanding`，
  `RESOURCE_LOCK c6-freestanding`（`fstest-qemu` 递归调用前三个、共用输出目录），
  `TIMEOUT 1800`，每个用例独立 `C6_CASE_OUT`/`C6_BARE`（`:171-175,209-216`）。
- **CI 归属**：c6c job 不装 qemu、也注册不了这族；唯一真跑的 job 是
  `-DC6_ENABLE_TCC=ON` 的 full regression（`ci.yml:258-283`），只在
  `workflow_dispatch(full_regression)` 或 `v*` tag 触发。**日常 PR 一次都不跑。**

### 3.3 门禁有洞：缺工具时静默 PASS（已实测）

`fstest*` 分支在缺 `qemu-system-x86_64` / `as` 时是 `echo … 跳过; exit 0`
（`tests/regression.sh:999-1006` 等），CTest 记通过：

```
$ env -i PATH=/tmp/fakebin HOME=/tmp sh tests/regression.sh fstest-bare
fstest-bare: 没有 qemu-system-x86_64，跳过
rc=0
```

（`/tmp/fakebin` 只放 sh/dirname/mkdir/pwd/basename/sed/grep/awk/cat。）
所以机器上缺 qemu/binutils 时，这族的 gate 是空的；`ci.yml:266` 的注释
（“缺工具链时 bare/wasm/c99 用例会静默跳过，门禁形同虚设”）自己已写明。
**这条与迁移无关，但修它比搬家更有价值**：脚本改成 `exit 77` + CTest
`SKIP_RETURN_CODE 77`，让“跳过”在报告里可见。

### 3.4 c6c 能不能接管这族：不能（实测能力矩阵）

c6c **能**做：自带静态链接器（默认基址 `0x400000`）、`-nostdlib` 关运行时、
语句级内联汇编可用、`-ffreestanding-kernel` 已在编内核 TU。

c6c **不能**做（每条都有实测记录，关键项本轮复跑）：

| 阻塞 | 实测 |
|---|---|
| 不认 `-static` | `c6c: error: 未知选项 '-static'`（`-h` 也没有） |
| 链接模式必须有 `main` | `examples/freestanding_go.c6`（`_start` 入口）→ `没有 main`；含 test 块的文件会被合成空 `main`，多 TU 时撞车 |
| **文件作用域 `__asm__` 被静默丢弃** | `c6c -c examples/boot/io.c` → “代码 0 字节 / 符号 6 个”，`nm` 里没有 `boot_putc`/`boot_exit` |
| `-test` 与 `-nostdlib` 互斥 | `c6c/src/main.c6:1379-1382`；与 `-c` 也互斥（`:1369-1371`） |
| `-c` 不带运行时前奏 | 49 个 `tests/*.c6` 的 `-c` 矩阵：**23 OK / 26 FAIL**；失败原因集中在 `new`→`__c6_gc_new`、`@f"…"`→`__c6_str_len`、`c6_io`、`__c6_th_join_all`、`__c6_co_wait`（矩阵存于 `/tmp/checkall-analysis/probe/c6c_c_scan.txt`） |
| 与裸机集合的交集 | 裸机实际构建的 41 个 payload 里 **21 OK / 20 FAIL**（去掉 8 个文件级跳过后的子集） |
| 无 `libtcc1.a` 对应物 | c6c 运行时是 `c6c/lib/rt.c6`（源码），整体绑 Linux syscall（`write`/`mmap`/`clone`），裸机 ring0 下 `syscall` 直接 #UD |

**但 c6c 确实能产一个裸机 payload**（端到端实验）：`c6c -c` 编 `main`+`printf`
的 `.c6` → `as --64` 编 `io.s` → `c6c -nostdlib -o payload.elf`（入口
`0x4001c0`、`LOAD 0x400000`）→ `flat.py` → `boot.S`/`boot.ld`/`objcopy` 拼镜像
→ qemu 打印 `hi from c6c`、**qemu rc=1（通过）**、250 ms。所以“c6c 侧补一个
无 OS 冒烟用例”可行（§5 阶段 3），但那是一个新用例，不是把本族搬进
`check-all-c6c`。

### 3.5 形态 A（驱动/清单进 `tests/`）：已经是现状，收益≈0

驱动 `tests/regression.sh` + 清单两行 + CTest 注册都已具备。唯一不在
`tests/` 下的“驱动类”文件是 `examples/boot/{build.sh,runtests.sh,harness.py,flat.py}`
——它们是**平台夹具的构建器**，不是用例清单。要做也只是把它们挪进
`tests/boot/`（0.5–1 人时），收益仅“目录整洁”，**不改变门禁强度**。

### 3.6 形态 B（夹具/payload 搬进 `tests/`）：有条件可行，推荐

**做法**：

1. `git mv examples/boot tests/boot`；`git mv examples/freestanding_*.{c6,c} tests/freestanding/`
   （共约 130 KB）。两个脚本的根定位都是 `$(dirname "$0")/../..`
   （`build.sh:24`、`runtests.sh:20`），`examples/boot` → `tests/boot` 深度相同，
   **这两行不用改**。
2. 改夹具自引用：`build.sh:29,35,81,96-98`、`boot.S:4`、`ap.S:5`、
   `shim.plain.c:32`、`main.c6:5`、`runtests.sh:5-8,65-66`、`harness.py:15`、
   `flat.py:7`。
3. 改 `tests/regression.sh` 的 9 个分支路径：`:962,967,968,974`（freestanding）、
   `:1001,1007,1013,1019,1025,1026`（boot）；`sh -n` 校验。
4. **CMake 零改动**：用例名、标签、锁、超时、输出目录都不变。
5. 文档 5 个文件 28 处（`grep -rn 'examples/boot\|examples/freestanding'
   docs --include='*.md'`：`manual/freestanding.md`、`manual/fstrings.md`、
   `design/plan.md`、`design/generics-design.md`、`history/status.md`），
   外加 2 处代码注释 `tests/async_highfd.c6:7`、`c6c/src/pm.c6:1074`。

**硬约束（头号风险）**：`runtests.sh:32` 的 `for src in tests/*.c6` **只扫顶层**，
`tests/` 根目录的 `.c6` 就是裸机 payload 的隐式清单。payload 只能进
`tests/boot/`、`tests/freestanding/` 这类子目录；放到 `tests/` 根会被当成测试
扫进去，`fstest-bare-tests` 立刻红。

**其它风险**：`harness.py` 的块号规则（`BARE-SKIP`、`#if` 启发式）不能动；
`C6_BARE` 每用例独立目录不能丢（并发会互相覆盖 `payload.elf`）；`RESOURCE_LOCK`
不能丢。搬迁**不解决**静默跳过、不在 c6c 门禁、日常 CI 不跑这三件事。

### 3.7 形态 C（改写成 `tests/*.c6` test 块）：不可行

这一族测的就是“`_start`、无 libc、无 crt、自己发 syscall / `ud2` 握手”。
写成 `test "…" { }` 就在 `-test` 运行时（libc + c6 运行时 + `main`）下跑，
被测性质消失。而且 `fstest-bare-tests` 的语义是“把 `tests/*.c6` 的 test 块
搬上裸机”，它是**运行器**，无法用“再写一个 test 块”表达（自指）。

### 3.8 形态 D（纳入 `check-all-c6c`）：不可行

1. `check-all-c6c` 今天就不含 `fstest*`（§1.1/§3.2），前提本身不成立；
2. c6c 今天编不了这族（§3.4：41 个里 20 个连 `-c` 都过不去，`-test` 与
   `-c`/`-nostdlib` 互斥，`_start` 入口不被接受）；
3. 唯一“塞得进去”的办法是让 c6c 门禁去用 `tcc/c6` + `libtcc1.a` 跑——那测的
   是 tcc，不是 c6c；而且 `build-tcc` 与 CTest 用例之间没有 target 依赖，
   会把“夹具先就绪”变成隐式竞态。

### 3.9 推荐

形态 B 只搬夹具 + 同批修静默跳过 + 3 处文档漂移；**不做** C、**不做** D。
工作量 3–5 人时（含可选 c6c 冒烟则 5–8 人时）。若确实想给 c6c 门禁加“无 OS”
信号，按 §5 阶段 3 新增一个独立冒烟用例，而不是迁移本族。

## 4. 两个家族之外的现状（只盘点，不在本轮范围）

`check-all-c6c` 消费的语料里，`tests/` 之外还有：`std/`（397 个模块，c6c 侧
`stdtest` 只做 `-fsyntax-only`，不跑 1267 个 test 块）、`tcc/tests`（11 条
tests1）、`third_party/c-testsuite`（150 条）、`c6c/tests/c`（109 条）、
`c6c/tests/errors`（3 条）、`c6c/tests/*.sh`（54 个脚本）、`c6c/src`（自举）、
`c6c/tests/kernel-boot`、`bench/`（aux）。这些各自有不同的“被测对象/依赖/
判定机制”，不能用一个迁移方案一刀切；本报告只对用户圈定的两个家族给定论。

文档现状与本次调研相关的偏差（不属于本轮改动，但会影响读者判断）：

- `docs/manual/testing.md:70` 写“c6 的测试**全部**在 `tests/` 下，都用 c6 自己的
  `test` 块写”——与现状不符（`tests/errors` 用 `// EXPECT`、`exit`/`abi`/`c99`
  用退出码/输出、`tests/unit` 用 `.meta`，`std/`/`tcc/`/`third_party/`/`c6c/tests`
  都不在 `tests/` 下）；
- `docs/manual/freestanding.md:5-10` 写“默认交付的 c6c 用 `c6c/lib/rt.c6`，
  freestanding / 裸机的现行入口是 `fstest*` 目标”——`fstest*` 只在
  `C6_ENABLE_TCC=ON` 注册、且用 `tcc/c6` + `libtcc1.a`，c6c 并不在这条路上；
- `docs/manual/freestanding.md:169` 写“35 个测试文件”，实测 41 个 payload /
  396 个 test 块（49 个 `tests/*.c6` 减 8 个文件级跳过）；
- `README.md:189` 写“91 个 `std-*`”，实际 `tests/regression.sh` 里
  `std-*` 分支 94 个；`docs/reference/cli.md:228` 写“std 381”，实际 397；
  `c6c/docs/acceptance.md:105-123` 的 377/316/115 等数字均已漂；
- `c6c/docs/acceptance.md` 通篇没有 `kernelvmlinux` 记录，但 `check-all-c6c`
  依赖它（§1.3b）。

## 5. 分阶段落地计划（本轮不执行，供后续排期）

> 只写计划，不改代码；每阶段都要求验证命令通过再进入下一阶段。

### 阶段 1：tests2 driver 收拢（形态 A，低风险）

1. `git mv` 4 个文件到 `tests/tcc/`；`sh -n` 三个脚本；
2. 改 `C6CCheck.cmake` 4 处 `COMMAND`（:190/:194/:234/:241，CWD 是 `c6c/`，
   相对路径要换成绝对路径）+ `scoreboard.sh:19,22` 两处 `$HERE` 引用；
   （可选）把 `g2c-tests2.sh:12` 的 `ROOT` 默认值修成 `$HERE/../..`；
3. 验证：`C6C=$PWD/c6c/build/c6c ./tests/tcc/tcc-tests2.sh -j8` 仍为
   `117 / 10 / 8 / 9 / 0`、`make -C tcc/tests/tests2 tests2.all`（tcc 形态）
   仍可跑、`ctest -N -L c6c` 条数不变、`--target scoreboard` 仍能打三行；
4. 文档 + CHANGELOG 同步；
5. （可选，独立提交）删 `c6c-tests2` 重复用例，`ctest -N -L c6c` 98 → 97。

### 阶段 2：裸机/freestanding 归属（形态 B，中风险）

0. 前置：`cmake -S . -B build -DC6_ENABLE_TCC=ON -DBUILD_TESTING=ON` 构建
   （或 `make -C tcc c6` + `make -C tcc/lib`），记录基线：9 个用例全绿、
   `fstest-bare-tests` 为 41 通过 / 396 test 块。
1. `git mv examples/boot tests/boot`；
   `git mv examples/freestanding_{fstr,go,noos}.c6 examples/freestanding_pthread.c tests/freestanding/`
   （`freestanding_pthread.c` 是 `fstest-go` 的线程替身，必须同批走）。
2. 改夹具自引用 10 处：`build.sh:29,35,81,96-98`、`boot.S:4`、`ap.S:5`、
   `shim.plain.c:32`、`main.c6:5`、`runtests.sh:5-8,65-66`、`harness.py:15`、
   `flat.py:7`。根定位 `../..` 的两行**不要动**（深度相同）。
3. 改 `tests/regression.sh` 的 9 个分支：`:962,967,968,974`（freestanding）、
   `:1001,1007,1013,1019,1025,1026`（boot）。`sh -n tests/regression.sh`。
4. CMake 零改动；用
   `grep -rn 'examples/boot\|examples/freestanding' --include='*.sh' --include='*.py'
   --include='*.c' --include='*.c6' --include='*.S' --include='*.ld' . | grep -v '^./docs/'`
   校验无残留（docs 在第 7 步改）。
5. 验证：9 个用例全绿且 `fstest-bare-tests` 仍为 41/396；
   `ls tests/*.c6 | wc -l` 仍为 49（payload 没有落到 `tests/` 根）；
   时长与基线同级（KVM 约 20 s）。
6. **同批修静默跳过**：把 6 个 `fstest-bare*`/`fstest-qemu` 分支里 11 处
   缺工具检查的 `exit 0` 改成 `exit 77`，并给 9 个 `fstest*` 测试加
   `SKIP_RETURN_CODE 77`。验证：
   `env -i PATH=/tmp/fakebin HOME=/tmp sh tests/regression.sh fstest-bare;
   echo $?` → 77；正常环境仍 rc=0。
7. 文档 5 文件 28 处 + 2 处代码注释（`tests/async_highfd.c6:7`、
   `c6c/src/pm.c6:1074`）+ 三处漂移（`testing.md:70`、`freestanding.md:5-10`、
   `freestanding.md:169`）。

### 阶段 3（可选，独立提交）：c6c 原生裸机冒烟

这是**新增覆盖**，不是迁移本族：

1. 新增 `tests/boot/c6c_smoke.c6`（`main` + `defer` + 整数/`printf` 断言；
   避开 `new`、协程、`@f"…"`、`catch e`）与 `tests/boot/io.s`（`as --64` 的
   `boot_putc`/`boot_exit`，**不要**用文件作用域内联汇编——c6c 会静默丢）；
2. 流程：`c6c -c` 各源 → `c6c -nostdlib -o payload.elf` → 复用 `flat.py` →
   复用 `boot.S`/`boot.ld` → qemu；
3. 挂法：在 `check-all-c6c` 加一个独立 `c6c_target`（依赖 `c6c`），不要挂进
   `fstest*`；
4. 验证：qemu rc=1（通过）、约 0.3 s、`ctest -N -L c6c` 条数 +1。

## 6. “不做”清单与风险

- 不把 tests2 语料搬进 `tests/`（形态 B）：上游同步 + LGPL 边界 + 零收益；
- 不把 tests2 重写成 `.c6` test 块（形态 C）：换被测对象，70–280 人时且永久 fork；
- 不把 tests2 塞进 `tests/regression.sh` 的 `case)`：与 tcc 形态的 `make` 语义
  冲突，且 OFF 形态的注册环境不匹配；
- 不把裸机 payload（`*.c6`）放到 `tests/` 根：`runtests.sh:32` 的
  `for src in tests/*.c6` 是隐式 payload 清单，会立刻把 `fstest-bare-tests` 弄红；
- 不把 `fstest*` 塞进 `check-all-c6c`（形态 D）：c6c 编不了、语义错位、
  与 `build-tcc` 有隐式竞态；
- 不为这族给 c6c 加 `-static`/`_start` 支持：收益/风险比很差，这族本就定位在
  tcc 形态；
- 不在同一次改动里顺手修 `check-c6c` 选中 `c6c-kernelvmlinux` 的问题（§1.3b）：
  那是独立的一条线，混进来会让回归面失控。

## 7. 证据附录

### 7.1 关键 `file:line`

| 事实 | 证据 |
|---|---|
| `check-all-c6c` 的 38 项依赖 | `cmake/C6CGate.cmake:21-26` |
| 它不含任何 CTest 转发 / 不含 `fstest*` | 同上；`grep -c 'fstest' cmake/C6CGate.cmake` = 0 |
| `kernelvmlinux` 在依赖里 | `cmake/C6CGate.cmake:25`（与 `cmake/C6CCheck.cmake:101-103`、`ci.yml:142` 注释矛盾） |
| `ctest -L c6c` = 98 条 | `ctest --test-dir /tmp/c6c-8fdb01cd -N -L c6c`（本 worktree 实测） |
| `c6c-tests2` 与 `c6c-check-all` 重复执行 | `cmake/C6CGate.cmake:51-61`；`/tmp/c6c-8fdb01cd/CTestTestfile.cmake:10-14` |
| 搬家时会静默断的 `scoreboard` | `c6c/tests/scoreboard.sh:19-22`；`cmake/C6CCheck.cmake:193-197`（`tcc-tests`/`scoreboard` 两个 target 都不在门禁） |
| tests2 语料 291 tracked / 144 `.c` / 142 `.expect` | `git ls-files tcc/tests/tests2 \| wc -l` 等（§2.1） |
| c6c driver 的近似与豁免机制 | `c6c/tests/tcc-tests2.sh:39-52,63-70,78-84,107-119,180-183` |
| 10 条豁免 | `c6c/tests/tcc-na.txt`（`grep -c '^[0-9]'` = 10） |
| 实测基线 117/10/8/9/0 | `C6C=$PWD/c6c/build/c6c ./c6c/tests/tcc-tests2.sh -j8`（本 worktree 复跑两次） |
| 文档旧基线 115/7/8/14 | `c6c/docs/acceptance.md:123` |
| 上游 `make` 本机 134 条 | `make -n -C tcc/tests/tests2 tests2.all \| wc -l`（调研路实测） |
| `fstest`/`fstest-go` 硬编码 `./tcc/c6` | `tests/regression.sh:962,967-969` |
| `tests/` 零登记机制 | `cmake/C6Testing.cmake:43-58`；`tests/unit/run.sh`；`c6c/tests/run-tests.sh` 的 `find tests` |
| c6c 侧 `stdtest` 只做 `-fsyntax-only` | `c6c/tests/std-tests.sh:29` |
| `fstest*` 不在 `check-all-c6c` 依赖里 | `cmake/C6CGate.cmake:21-26`；`grep -c fstest cmake/C6CGate.cmake` = 0 |
| `fstest*` 只在 tcc 形态注册 | `cmake/C6Testing.cmake:134`；默认 OFF 树 `ctest -N \| grep -c fstest` = 0 |
| 9 个 freestanding/bare 用例 | `tests/regression.sh:48-49,961-1027` |
| 裸机隐式 payload 清单（只扫顶层） | `examples/boot/runtests.sh:32` |
| 缺 qemu/binutils 时静默 PASS | `tests/regression.sh:999,1005`；实测 `rc=0` |
| 41 payload / 396 test 块 | `grep -c '^ok ' /tmp/checkall-analysis/log-fstest-bare-tests.txt` = 41；`grep -o '[0-9]* test(s)'` 求和 = 396 |
| c6c 丢文件作用域 `__asm__` | `c6c -c examples/boot/io.c` → “代码 0 字节”，`nm` 无 `boot_putc/boot_exit` |
| c6c 不认 `-static` | `c6c -static …` → `未知选项 '-static'` |
| c6c `-test` 与 `-c`/`-nostdlib` 互斥 | `c6c/src/main.c6:1369-1382` |
| c6c `-c` 编译矩阵 23 OK / 26 FAIL | `/tmp/checkall-analysis/probe/c6c_c_scan.txt`（49 行，逐行 `OK`/`FAIL`） |
| c6c 能出裸机 payload（端到端） | `/tmp/checkall-analysis/probe/bare.img`（`boot.bin`+`payload.bin` 拼成）；qemu 打印 `hi from c6c`、rc=1（本 worktree 复跑） |

### 7.2 本轮实际跑过的命令（摘要）

```sh
# 门禁组成
python3 - <<'EOF'  # 解析 check-all-c6c DEPENDS
...
EOF
# → 38 项依赖（34 条 .sh + 2 条内联命令 + 1 聚合 + 1 条件）

ctest --test-dir /tmp/c6c-8fdb01cd -N -L c6c | tail -2     # Total Tests: 98
ctest --test-dir /tmp/c6c-8fdb01cd -N -R '^c6c-' -LE perf | grep -E 'kernel|Total'
# → 包含 c6c-kernelvmlinux，Total Tests: 99

# tests2 基线（两次一致）
C6C=$PWD/c6c/build/c6c ./c6c/tests/tcc-tests2.sh -j8
# → 通过 117 / n/a 10 / 仅编译 8 / expect 旧 9 / 意外失败 0（144），rc=0

# 语料规模
git ls-files tcc/tests/tests2 | wc -l                      # 291
cat tcc/tests/tests2/*.c | wc -l                           # 11315
cat tcc/tests/tests2/*.expect | wc -l                      # 2623
grep -c '^[0-9]' c6c/tests/tcc-na.txt                      # 10

# 文档偏差
sed -n '70p' docs/manual/testing.md                        # “全部在 tests/ 下”
sed -n '189p' README.md                                    # “91 个 std-*”
sed -n '123p' c6c/docs/acceptance.md                       # 115 / 7 / 8 / 14

# ---- 裸机/freestanding 家族 ----
# 前提：check-all-c6c 不含 fstest*
grep -rc 'fstest' cmake/C6CGate.cmake                      # 0
ctest --test-dir build -N | grep -c 'fstest'               # 0（C6_ENABLE_TCC=OFF）

# 夹具与整族（C6_ENABLE_TCC=ON 或 make -C tcc c6 && make -C tcc/lib）
for c in fstest fstest-go fstest-noos fstest-qemu fstest-bare \
         fstest-bare-tests fstest-bare-go fstest-bare-handle fstest-bare-smp; do
  C6_CASE_OUT=/tmp/cases/$c C6_BARE=/tmp/cases/bare C6_TMP=/tmp/cases/tmp \
    tests/regression.sh "$c" || echo "$c FAILED"
done
# → 9/9 rc=0；fstest-bare-tests 17.6 s(KVM) / 15.9 s(TCG)
tail -1 log-fstest-bare-tests.txt
# → bare tests: 41 通过, 0 失败（跳过 8 个文件；块级跳过: generic_fn:1）
grep -c '^ok ' log-fstest-bare-tests.txt                   # 41
grep -o '[0-9]* test(s)' log-fstest-bare-tests.txt | awk '{s+=$1} END{print s}'  # 396

# 门禁空转
env -i PATH=/tmp/fakebin HOME=/tmp sh tests/regression.sh fstest-bare
# → “没有 qemu-system-x86_64，跳过”，rc=0

# c6c 能力（代表性抽样；完整矩阵见 probe/c6c_c_scan.txt）
c6c/build/c6c -static examples/freestanding_fstr.c6 -o x    # 未知选项 '-static'
c6c/build/c6c -c examples/boot/io.c -o io.o                  # 代码 0 字节
c6c/build/c6c -nostdlib examples/freestanding_go.c6 -o g.elf # 没有 main
grep -c '^OK' /tmp/checkall-analysis/probe/c6c_c_scan.txt    # 23
grep -c '^FAIL' /tmp/checkall-analysis/probe/c6c_c_scan.txt  # 26
```

### 7.3 未解问题（留给后续）

1. `kernelvmlinux` 到底该不该留在 `check-all-c6c`（实现与三处注释矛盾）——
   需要作者确认；本报告只记录，不处理。
2. `regression-c6c.list` 头注释写“目标 91”，实际 92 行；`README`/`cli.md`
   的数字同类漂移，建议迁移那一轮按“见清单/命令输出”改，别写死。
3. 12 个 `examples/*_demo.c6` 没有任何消费 target（示例 or 漏跑的测试）——
   影响“测试资产”的边界，但不影响本报告两个家族的结论。
4. c6c 产出的裸机 payload 里 `catch e` 的绑定值异常：本轮复跑
   `probe/bare2.img` → `v=-16776240`、`FAIL: catch 拿到错误码 7`（退出路径本身
   正常）。疑似 c6c 的 ABI/运行时 bug，建议单独立案；阶段 3 的冒烟用例要避开
   `catch e`。
5. CI 的 c6c job 经 `c6c-check-all → check-all-c6c → kernelvmlinux` 会先尝试
   下载 linux-6.12、再因缺 `bison/flex/libelf` 构建失败而 SKIP——既有的
   “门禁不自闭”小坑，与本轮两个家族无关，但会放大任何“往 c6c 门禁加裸机项”
   的成本。
6. `docs/manual/freestanding.md:5-10` 把 `fstest*` 说成 c6c 的 freestanding 入口
   （实际只在 tcc 形态注册）；这是“c6c 侧没有无 OS 覆盖”的文档根因，
   建议阶段 2 一并改。
