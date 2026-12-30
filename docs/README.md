# c6 文档索引

> **状态**：现行索引 · 入口：[README](../README.md) · **变更史**：[CHANGELOG](../CHANGELOG.md)
>
> 文档按「你现在是什么角色」分三条路。全部文档都只有一个事实来源，互相之间用相对链接引用。

## tcc 与 c6c 的边界

tcc 已退场：主 CMake 不再编译、安装或打包 tcc，只构建/交付 `c6c`，命令示例一律用
`./c6c/build/c6c`。`tcc/` 源码仍保留，只在 `tcc/` 目录手动 `make`（`cd tcc && make`；
缺 `config.mak` 时自动 `./configure -q`，默认 `EXTRA-DEFS=-DC6_EXT`，`make EXTRA-DEFS=`
为上游 plain 模式），产物 `tcc/c6` 不随 CMake 安装/交付。它在仓库里承担两个角色——
tests1 / tests2 / c-testsuite 的**编译语料**，以及 c6c 的**差分 oracle**（`build-tcc`、
`tests1-check` / `tests2-check`；`build-tcc` 还要宿主 cc 现编 `tcc/c6` 夹具来产
`libtcc1.a`）。主 CMake 只注册 c6c 用例与 `bench-http`，没有 tcc 侧的 CTest 用例。
本文索引里标「tcc 手动构建」的文档与命令需要先在 `tcc/` 目录手动 `make`。

## 三条读者路径

### 1. 我是使用者：写 c6 代码

1. [README 的快速开始](../README.md#快速开始) —— 构建、跑第一个 `.c6`。
2. [manual/](manual/) —— 按特性查用法；每篇都是「一句话定位 → 例子 → 速查 → 陷阱」。
3. [stdlib.md](stdlib.md) —— 标准库 `std/` 的 API 与写法约定。
   - 覆盖面： [stdlib-coverage.md](stdlib-coverage.md) —— 逐族盘点「还缺什么」与「什么时候到头」。
   - 异步： [async-framework.md](async-framework.md) —— 语言级 `async`/`await`/`co` 框架整体与本机实测开销；
     [async-comparison.md](async-comparison.md) —— 六种语言（c6/C/C++/Go/Rust/Uya）的异步写法与实测对比；
     [async-http-comparison.md](async-http-comparison.md) —— HTTP/1.1 keep-alive 层 c6/c6c vs Go/Rust(tokio)/Python(asyncio) 实测。
   - 静态分析： [ubcheck.md](ubcheck.md) —— 用 c6 写的 c6 分析工具链（lex/parse/ub）与 `stdub` 命令行：13 类 UB 检查、一定/可能口径、每条附具体修法与整行代码。
4. [reference/grammar.md](reference/grammar.md) —— 需要精确语法时查 EBNF。
5. 报错看不懂 → [reference/diagnostics.md](reference/diagnostics.md) 按消息文本查编号。

### 2. 我是编译器贡献者：改前端/后端/运行时

1. [design/plan.md](design/plan.md) —— 每个特性为什么这么设计（分阶段方案与评审结论）。
2. [design/implementation-notes.md](design/implementation-notes.md) —— 运行时状态、ABI、每个语法对应哪个实现函数。
3. [reference/grammar.md](reference/grammar.md) —— 语法产生式与重写规则；改语法先改这里。
4. [reference/diagnostics.md](reference/diagnostics.md) —— 约束编号与诊断文本；加检查先领编号。
5. [manual/testing.md](manual/testing.md) —— test 块、`// EXPECT` 诊断语料、完整回归怎么跑。
6. [reference/c99-backend.md](reference/c99-backend.md) / [reference/llvm-backend.md](reference/llvm-backend.md) —— 两个后端。
7. [manual/freestanding.md](manual/freestanding.md) —— 无 libc 与裸机约束。

### 3. 我是评审 / 接手者：看做到哪一步、为什么

1. [history/status.md](history/status.md) —— 分阶段实施状态与验收口径。
2. [CHANGELOG](../CHANGELOG.md) —— 版本与特性变更史。
3. [design/gc-design.md](design/gc-design.md)、[design/closure-design.md](design/closure-design.md)、
   [design/generics-design.md](design/generics-design.md) —— 三个大特性的完整设计与明确不做的部分。
4. [history/gc-todo.md](history/gc-todo.md)、[history/closure-todo.md](history/closure-todo.md) —— 施工日志（已全部完成，保留作决策依据）。

## 文档清单

| 路径 | 角色 | 状态 | 什么时候读 |
|---|---|---|---|
| [../README.md](../README.md) | 落地页 | 现行 | 第一次来、找入口 |
| [manual/](manual/) | 语言手册（一特性一篇） | 现行 | 写代码 |
| [stdlib.md](stdlib.md) | 标准库设计与 API | 现行 | 用 `std/` |
| [reference/grammar.md](reference/grammar.md) | 语法规范（EBNF + 重写规则） | 现行 | 查精确语法 |
| [manual/bf16.md](manual/bf16.md) | `bf16` 标量类型（2 字节存储 + RNE） | 现行 | 存半精度浮点 |
| [reference/diagnostics.md](reference/diagnostics.md) | 诊断码 C1–C134 | 现行 | 查报错、加检查 |
| [reference/cli.md](reference/cli.md) | 默认 c6c 的选项速查 + CMake 构建目标 + 版本号来源 | 现行 | 构建、跑测试、发版 |
| [../c6c/README.md](../c6c/README.md) | c6c 自举编译器总入口 | 现行 | c6c 编译与验收 |
| [../c6c/docs/management.md](../c6c/docs/management.md) | c6c 工程管理规范（清单/锁/打包/固件） | 现行 | 用 c6c 管理工程 |
| [../c6c/docs/acceptance.md](../c6c/docs/acceptance.md) | c6c 四条验收命令与数字 | 现行 | 查 c6c 验收基线 |
| [reference/c99-backend.md](reference/c99-backend.md) | C99 输出后端（c6c `--emit-c` + 手动 tcc 的 `-c99`；含 public `c6c --emit-c` 性能门禁） | 现行 | 跨平台、自举、性能门禁 |
| [reference/llvm-backend.md](reference/llvm-backend.md) | LLVM IR 后端（手动构建的 tcc/c6；c6c 仅 `--emit-llvm`） | 现行（需手动构建 `tcc/c6`） | 交叉编译 |
| [design/plan.md](design/plan.md) | 语言设计总方案 | 现行 | 改语义前 |
| [design/implementation-notes.md](design/implementation-notes.md) | 实现说明与实现位置 | 现行 | 改代码 |
| [design/gc-design.md](design/gc-design.md) | 引用计数 GC 设计 | 已落地 | 动托管引用 |
| [design/closure-design.md](design/closure-design.md) | 函数字面量与闭包设计 | V1/V2 已落地 | 动闭包 |
| [design/generics-design.md](design/generics-design.md) | 泛型设计 | 已落地 | 动模板 |
| [design/c6-ast-c99-design.md](design/c6-ast-c99-design.md) | c6 → AST → 人类可读 C99：AST 模块、发射器、体积目标 | 已落地（public `c6c --emit-c` 与性能门禁） | 做可读 C99 输出 / 动 `std/analysis` |
| [design/c99-stage-f-plan.md](design/c99-stage-f-plan.md) | 阶段 F 的历史计划；正文保留作决策记录 | **历史计划**；现役状态见 [c99-switch-surface.md §8c](design/c99-switch-surface.md#8c-批-7-收尾定案sub-107-取证后待-6c-独立验收合并) 的已完成记录 | 考古；查现行切换结论与批 7 完成账 |
| [design/c99-emitc-parity.md](design/c99-emitc-parity.md) | 新发射器与旧后端的逐 op / 逐文件差分归因与批次切分（批次 1–10） | 进行中 | 补 `std/analysis/emitc.c6` 的语言面缺口 |
| [design/c99-parity-baseline.md](design/c99-parity-baseline.md) | 四把尺子的同刻基线（发射 / 严格编译 / `cc -w -O1` 行为 / 产物体量）+ `em_todo` 命中逐条归属 | 有效（数字随分支推进需复测） | 判断「能不能删旧后端」、引用 parity 数字 |
| [design/c99-runtime-contract.md](design/c99-runtime-contract.md) | 新后端要复刻的运行时契约：协程任务帧 / GC 描述符 / 线程与原子跳板，含必发清单与不该复刻项 | 有效 | 动批次 5（new/GC）或批次 6（async/spawn） |
| [design/c99-legacy-removal.md](design/c99-legacy-removal.md) | 删旧 C99 后端的工程面：构建图、消费方清单、三条落地路线的实测判定、回滚方案 | 判定已更新（A/C 不可行，只剩 B） | 执行删除与切默认 |
| [design/c99-in-c6c-port-plan.md](design/c99-in-c6c-port-plan.md) | 发射器落进 c6c 的形状取舍：B1/B2/B3 量化对比、三条件钉成可跑判据、IR 够不够的逐项清单、分批计划 | **B1 已拍板**（B2/B3 淘汰），配方首刀已落地 | 搬 `std/analysis` 进 c6c / 判「一个程序」是否成立 |
| [design/ub-complete-design.md](design/ub-complete-design.md) | 完整 UB 检查：诚实清单 8 项 + 全 UB 分类无静默跳过 | 实施中 | 动 UB 检查器 |
| [design/tests2-boot-tests-migration-feasibility.md](design/tests2-boot-tests-migration-feasibility.md) | tests2 与裸机测试收拢到 `tests/` 的可行性 | 调研（结论已定，未执行） | 排期迁移前 |
| [design/dynamic-library-completion.md](design/dynamic-library-completion.md) | c6c 动态库补齐：`.so` 产出端 GOT + 消费端链接 `.so` | 已落地（第 310 轮） | 动 `-fPIC` / `-shared` / `.so` 输入 |
| [history/status.md](history/status.md) | 实施状态与验收 | 历史记录 | 评审、接手 |
| [history/gc-todo.md](history/gc-todo.md) | GC 施工日志 | 历史记录 | 考古 |
| [history/closure-todo.md](history/closure-todo.md) | 闭包施工日志 | 历史记录 | 考古 |

## 维护约定

改文档时守这几条，链接和数字才不会漂：

1. **一篇只讲一件事**：用法进 `manual/`，规范进 `reference/`，动机进 `design/`，进度进 `history/`。
2. **相对链接**：所有跨文档链接写相对路径。移动/重命名文档后要全仓库更新
   `docs/...` 引用（C 源码注释里也有），再用链接检查确认零断链。
3. **数字不写死**：模块数、用例数、自检条数不抄进文档，改成「见对应 CMake 目标的输出」，
   或只在一处（`history/status.md` 的验收口径）出现。
4. **单一事实源**：错误码号段以项目根 `errbase.def` 为准；语法以 `grammar.md` 为准；
   诊断文本以 `diagnostics.md` 为准；其余文档只引用、不复制。
5. **状态行**：每篇顶部写 `状态 / 索引 / 关联文档`，历史文档标「历史记录」而不是删掉。
6. **新增特性**：manual 一篇 + grammar 一节 + diagnostics 编号 + 用例 + README 特性表一行 +
   CHANGELOG 一条，六件事一起提交。
7. **发版**：根 `VERSION` + CHANGELOG 该版本一段 + 一条主题为 `c6 <版本>` 的提交
   （**正文就是 Release 说明**，CI 不再另写摘要）+ `v<版本>` tag。tag 与 `VERSION`
   不一致、CHANGELOG 缺段落、版本提交缺失或正文为空，CI 都会挡住。
