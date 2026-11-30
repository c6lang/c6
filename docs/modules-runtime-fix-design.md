# c6c build --modules 自带运行时查找 + 安装布局整理

> 注：本文件是上一轮的中间设计记录。安装布局的最终契约（除 `<prefix>/bin/`
> 外全部在 `<prefix>/c6/` 下，CMake 与 CPack 都按这一条）已由
> [cmake-install-c6-layout-design.md](cmake-install-c6-layout-design.md) 取代；
> 下文提到的 `lib/c6/...`、`include/c6lib.h` 等落点只作读取兼容回退，不再是
> 安装目标。

## 目标

1. 修复 `~/longcode` 用 PATH 中**已安装**的 `c6c` 跑
   `c6c build --modules` 时报 `编不出自带运行时` 的问题；
2. 按用户要求整理用户本地安装布局：**c6c 可执行文件仍在 `<prefix>/bin/c6c`，
   lib/include 等数据全部收进 `<prefix>/c6/`**（即 `~/.local/bin/c6c` +
   `~/.local/c6/lib/rt.c6` + `~/.local/c6/include/*.h`），不再散落到
   `~/.local/lib/c6/` 与 `~/.local/include/`。

## 根因（已复现）

- `~/longcode` 中以 PATH 里的 `/home/winger/.local/bin/c6c` 跑
  `c6c build --modules --force` → 退出码 2 + `编不出自带运行时`；用源码树
  `/home/winger/c6/c6c/build/c6c` 跑同一命令成功，排除业务源码问题。
- `pm_self()` 用 `/proc/self/exe` 得到绝对路径，`pm_mod_rt_obj()`
  （`c6c/src/pm.c6`）只探测 `$C6C_RT` 与 `<selfdir>/../lib/rt.c6`；当前
  安装把 rt 放在 `<selfdir>/../lib/c6/rt.c6`，故查找失败。
- 用户要求的新布局下 rt 在 `<selfdir>/../c6/lib/rt.c6`；
  `find_runtime()`（`c6c/src/parse.c6`）与 `setup_incdirs()`
  （`c6c/src/main.c6`）同样没有这个候选，单 TU 编译与 include 查找也需对齐。
- 安装布局由 `c6c/c6c.yaml` 的 `pkg_files` 决定；当前目标是
  `bin/c6c` / `lib/c6/rt.c6` / `lib/c6/include/*` / `include/c6lib.h`。

## 分解

1. 安装布局：`c6c.yaml` 的 `pkg_files` 目标改为
   `bin/c6c` / `c6/lib/rt.c6` / `c6/include/*.h`（含 c6lib.h）；
   不改 cmake/CPack 的系统包契约。
2. 查找逻辑：在 `pm_mod_rt_obj()`、`find_runtime()`、`setup_incdirs()`
   以及 main.c6 的多 TU 自调用路径中，新增
   `<selfdir>/../c6/lib/rt.c6` 与 `<selfdir>/../c6/include` 候选，旧候选
   全部保留以兼容源码树与既有安装；`$C6C_RT` 优先级不变。
3. 回归：`c6c/tests/pm-tests.sh` 里 stage-install 到临时 prefix，断言新
   落点存在、PATH 下 `build --modules --force` 成功、产物可执行、无
   `编不出自带运行时`，并验证 `C6C_RT` unset 时单 TU 也能找到运行时。
4. 验收：从本 worktree 源码重建 c6c，stage-install，用安装布局的 c6c
   在 `~/longcode` 跑 `build --modules --force`，检查静态 ELF 判据。

## 验收判据

- `C6C=<patched> sh c6c/tests/pm-tests.sh` 全绿，新增用例命中新布局。
- stage-install 后存在 `<stage>/usr/bin/c6c`、
  `<stage>/usr/c6/lib/rt.c6`、`<stage>/usr/c6/include/*.h`。
- `cd ~/longcode && PATH=<stage>/usr/bin:$PATH c6c build --modules --force`
  退出码 0，无 `编不出自带运行时`；`build/longcode` 可运行；
  `file` 报 statically linked，`readelf -dW/-lW` 无 NEEDED/INTERP。
- 源码树布局 `c6c build --modules --force` 与旧安装布局仍可用，无回归。

## 风险与边界

- 用户本地现有 `~/.local` 安装是否要在修复后重装/迁移：由验证阶段用临时
  prefix 模拟，避免直接覆盖用户当前环境；最终交付时提示用户重装命令。
- 独立验证已确认：当前源码直接用原生 `c6c/c6c.yaml` 跑 `c6c install` 会先
  自编译并撞到既有的 `src/x64.c6:904 variable 'at' must be initialized`，
  与本修复无关；验收用 /tmp 下同 pkg_files 的临时清单 stage-install，并补
  齐全部自带头（原生清单只列 3 个，模块编译会先撞系统 ctype.h）。
- PATH 必须显式 export 并断言 `command -v c6c`，`C6C_RT` 保持 unset。
- self-host fixpoint 产物字节会随源码变化，只比对 c6c2 == c6c3；与本轮
  无关的既有失败不追。
- 不在仓库内提交构建产物；stage prefix 与构建目录放 /tmp。
- `~/longcode` 业务代码不改，仅作验收场；一次只集成一个 worker 的改动。
