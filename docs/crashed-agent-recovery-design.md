# 恢复崩溃 agent 的未完成工作：c6c 自带运行时查找 + 安装布局

## 现状（已确认）

- 本会话 worktree `session-2f02a7cf...` 干净，停在 main `c7b7200`。
- 崩溃的会话是 `session-94c44a3f...`（同样基于 `c7b7200`），其 worktree 有未提交改动：
  - `c6c/c6c.yaml`（安装清单改为 `<prefix>/c6/` 布局）
  - `c6c/src/main.c6`（include / 多 TU 自调用 / `include` 子命令新候选）
  - `c6c/src/parse.c6`（`find_runtime()` 新候选）
  - `c6c/src/pm.c6`（`pm_mod_rt_obj()` 新候选，含 cwd 回退）
  - `c6c/tests/pm-tests.sh`（新增 46：stage-install + 新布局回归）
  - `docs/modules-runtime-fix-design.md`（未跟踪，作者自己的设计文档）
- 该 worktree 的 `c6c/build/c6c` 产物时间为 16:38，改动可能停在「实现完成、验收未完」阶段。
- 用户只说「agent crash 了，看看」：先诊断崩溃现场与改动完整性，再验证，验证通过才集成提交；不擅自覆盖用户 `~/.local` 安装。

## 目标 / 分解

1. 诊断：确认崩溃 agent 的进度与未完成项（改动、构建产物、日志）。
2. 独立复核：审查 diff 与设计的正确性、边界（源码树 / 旧布局 / 新布局 / `$C6C_RT`）、是否存在明显编译或回归风险。
3. 独立验收：从干净副本应用该 diff 构建 c6c，跑 `c6c/tests/pm-tests.sh` 全绿；stage-install 后在 `~/longcode` 用新布局的 c6c 跑 `build --modules --force`，验证产物可执行与静态链接判据。
4. 集成：仅当 2、3 都通过，让 worker 把改动落到本 worktree；由我 review `git status` 并只 stage 该任务的路径，提交一次。
5. 交付：说明崩溃原因/进度、验收结果、用户本地 `~/.local` 需要重装的明确命令（不代执行）。

## 验收判据（复核后修订）

- `C6C=<built> sh c6c/tests/pm-tests.sh` 全绿；新增用例必须真正命中新布局。
  - 复核发现原用例直接 `c6c install` 会触发 c6c 自编译，撞既有
    `src/x64.c6:904 variable 'at' must be initialized`，新增 3 条必失败；
    改为按设计文档用临时清单 stage-install（不触发自编），并断言
    `command -v c6c` 指向 stage bin。
- `C6_SELF_INCDIRS_MAX` 从 4 提到 5，使带 `-B` 时新增的
  `<bin>/../c6/include` 不会被静默丢弃。
- PATH 裸名调用 `c6c hello.c6` 时 `find_runtime()` 需以 `/proc/self/exe`
  兜底解析自身目录（原实现依赖 argv0 带 `/`）。
- stage-install 后存在 `<stage>/usr/bin/c6c`、`<stage>/usr/c6/lib/rt.c6`、`<stage>/usr/c6/include/*.h`。
- `cd ~/longcode && PATH=<stage>/usr/bin:$PATH c6c build --modules --force` 退出码 0，无 `编不出自带运行时`，`build/longcode` 可运行且静态链接。
- 源码树布局与旧安装布局无回归（由 pm-tests 覆盖）。
- 本 worktree commit 只包含上述 6 个任务文件；未跟踪设计文档按作者原样带上。
- README / c6c README 的旧布局描述同步为 `<prefix>/c6/`（低优先，若改动大可只在交付说明中指出）。

## 崩溃现场诊断（已确认的证据）

- 崩溃会话 worktree `session-94c44a3f...` 的改动时间线（/tmp 日志）：
  - 16:21 复制源码到 `/tmp/verify-modrt-94c4-{,patched-}src` 做对照构建；
  - 16:22 `~/longcode` 用**已安装** c6c 跑 `build --modules --force` 仍报
    `编不出自带运行时`（基线复现），用源码树 c6c 跑成功（/tmp/longcode-mod-force.log）；
  - 16:27–16:33 pm-tests 迭代：基线 80/3（增量构建 / package TGZ / install 为既有失败），
    打补丁后 86/0 全绿（/tmp/c6c-fix2-pm.log）；
  - 16:38 更新 c6c 产物，17:23 又跑了两轮 pm-tests，日志显示 80/6：
    3 个既有失败 + 3 个新布局失败，原因是该轮子用**未打补丁的副本**跑测试
    （`/tmp/verify-modrt-94c4-patched-install.log` 里落点仍是 `usr/lib/c6/`，
    说明 stage 用的是旧清单），属于验证脚本选择错误，不是补丁回归。
- 系统层无 OOM/segfault 内核日志；16:30 有一个 uya-agent 子进程变成僵尸
  （pid 2081079，父进程 1978964 仍在），但没有核心转储/coredumpctl；
  更像 agent 进程自身异常终止后遗留子进程，而不是代码缺陷。
- `~/longcode/build/longcode` 已由崩溃 agent 成功重建：静态 ELF，
  `readelf -dW` 无 NEEDED/INTERP，`--headless --yes hi` 可运行。
- 用户本地 `~/.local/bin/c6c` 仍是旧二进制（12:34），`~/.local/lib/c6/rt.c6`
  是旧布局，尚无可用的 `~/.local/c6/` 新布局。

## 复核与修复结果（最终）

- 独立复核发现三处缺口，已由 worker 全部修复：
  1. `pm-tests.sh` 新用例改用临时 dummy 清单 stage-install（绕开既有
     `src/x64.c6:904` 自编译失败），新增 `command -v c6c` 断言，单 TU 用裸 `c6c`；
  2. `C6_SELF_INCDIRS_MAX` 4→5，避免带 `-B` 时新 include 目录被丢弃；
  3. `find_runtime()` 与 `setup_self_dir()` 对裸 `c6c`（argv0 无 `/`）用
     `/proc/self/exe` 兜底解析自身目录。
- 最终验收（monitor 自己确认）：`C6C=$PWD/c6c/build/c6c sh c6c/tests/pm-tests.sh`
  → 84 通过 / 3 失败，失败仅为既有的「增量构建 / package 出 TGZ / install 安装」；
  4 条新增断言全绿。基线 80/3，无新增回归。
- 独立 worker 已验证：新布局 staged c6c 在 `~/longcode` 跑
  `build --modules --force` rc=0、无 `编不出自带运行时`，产物静态 ELF
  （无 NEEDED/INTERP）且可运行；源码树布局同样通过。

## 风险与边界

- 不直接改用户的 `~/.local` 安装；验证全在 /tmp stage prefix。
- `~/longcode` 只作验收场，不改业务源码。
- 与本轮无关的既有失败（如 `src/x64.c6:904 variable 'at' must be initialized` 自编译问题）不追。
- 一次只集成一个来源；worker 不改 git 历史，提交只由我做。
