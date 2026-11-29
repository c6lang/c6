# c6c 自举编译耗时 / 并行度 / `c6c build` 失败调查 → 发布门禁修复

## 目标
回答三个问题，并给出可复验的证据：
1. c6c 自举编译（bootstrap → stage1 → stage2 fixpoint）实际耗时多少？
2. 构建过程是否使用并行编译？在哪里配置、默认开关是什么？
3. 在项目根目录执行 `c6c build` 为什么失败？给出精确错误与根因。
4. （第二轮）在 `c6c/` 目录执行 `c6c build` 为什么失败？`build/` 下 `ctest -L c6c -LE perf` 为什么失败？若有真实代码缺陷，是否能在最小改动下修复并验证？
5. （第三轮）用户追问「这个为什么不提示呢」= 为什么 `c6c build` 失败时不提示正确用法。已确认 `pm_load()` (`pm.c6:956-968`) 只打印「找不到 c6c.yaml … 本次按扫描结果构建」，从不提示 `c6c workspace build` / `--manifest-path`；`pm_find_up()` (`pm.c6:932-954`) 不识别根目录的 `c6c-workspace.yaml`。提示文案修复已提交 `83536c4`。
6. （第四轮，用户「修复」）修复剩余真实缺陷：(a) `pm.c6` 局部变量 `try` 软关键字冲突（已修 `b69d119`）；(b) 模块包装缺 `-I src/`（已修 `c7b72d3`，含锁文件更新）；(c) `pmtest` 17 个子用例失败（`c6c-pm` / `c6c-check-all`）。
7. （第五轮，用户「最后发布版本，保证 CI 要全绿」）目标升级为**发布就绪**：(c) 修复 17 个 pmtest 失败 → `ctest -L c6c -LE perf` 全绿；跑通 `check-all-c6c`；自举 fixpoint 通过；核对 VERSION / CHANGELOG；最终 worktree finish 合并 main。
8. （第六轮，用户「先修复 test 并行编译问题」）已查明：`ctest -L c6c -LE perf` 在 CI（`.github/workflows/ci.yml:130,247`）**没有 `-j`**，98 个用例串行跑；而 regression job 用了 `-j "$(nproc)"`（`:283`）。`check-c6c` target（`cmake/C6CGate.cmake:83-87`）同样没有 `-j`。修复方向：给 c6c 标签的 ctest 调用加 `-j`（用 `C6_CHECK_JOBS` / nproc），保留 3 组 `RESOURCE_LOCK` 串行（`cmake/C6Testing.cmake:157,215`）。注意：单 TU 自编译本身仍串行，并行只加速 98 个独立用例之间。

## 发布验收标准（CI 等价）
- `ctest -L c6c -LE perf`（新配置 build）→ rc=0，98/98 通过。
- `cmake --build build --target check-all-c6c` → rc=0（含 selfhost / selfhost-opt / c99test / build-tcc / tests1·tests2 / regression）。
- 自举 fixpoint：c6c2 == c6c3 逐字节相同。
- 发布版本元数据一致（VERSION / CHANGELOG 最新条目），无未提交的源码改动。

## 验收标准
- 失败复现包含命令、退出码、错误输出。
- 耗时数据来自实际执行或项目内可信基准文件，标注机器/工具链。
- 并行度结论有源码/脚本引用（文件:行号）。
- 不能验证的部分明确写「未验证」。

## 一、根目录 `c6c build` 为什么失败（已复现，三重原因）

### 1.1 用法问题：根目录没有 `c6c.yaml`，回退到「全仓扫描」
- 实际调用的是 PATH 里的安装版 `/home/winger/.local/bin/c6c`，`c6c --version` → `c6c 0.6.6`，与仓库 `VERSION`=0.6.6 一致；工作树根目录没有 `c6c` 可执行文件。
- 根目录 `c6c build`（timeout 120）→ rc=1，首行：
  `c6c: 找不到 c6c.yaml，先用 c6c init 生成；本次按扫描结果构建`
  随后 `160 个模块，16 并发`，把 `third_party/c-testsuite/single-exec/*.c`、`tests/protobuf/roundtrip.c6` 等当成模块扫描进去，报 `找不到头文件 'std/core/types.c6'`、`'demo/maponeof.c6'`、`错误太多，停止`，`modules: 0 compiled, 78 cached`。
- 源码证据：`c6c/src/pm.c6:932-954` 的 `pm_find_up()` 只向上找 `c6c.yaml`/`c6c.yml`；`c6c/src/pm.c6:956-968` 的 `pm_load()` 找不到就打印上述信息并 `pm_scan(p)` 回退到扫描模式。
- 正确的根级入口：仓库根有 `c6c-workspace.yaml`（`members: - c6c`），应走 `c6c workspace build`；或直接 `c6c build --manifest-path=c6c/c6c.yaml`。`-f` / `-C` 不支持（`c6c build -f ...` → rc=2 `未知选项 -f`）；`--help` 只能写 `c6c help`（`c6c build --help` → rc=2 `未知选项 --help`）。

### 1.2 真实缺陷 A：模块包装流程缺 `-I src/`
- `c6c workspace build` → rc=1，22 ms：`1 个模块`，`src.c6c 编译失败`，30 条 `找不到头文件 'arena.c6' … 'embed.c6'`。
- `c6c build --manifest-path=c6c/c6c.yaml` → rc=1，18 ms，错误相同；`cd c6c && c6c build` → rc=1，19 ms，错误相同。
- 源码证据：模块模式把主源暂存为 `build/.c6mod/iface/__pm_0.c6`，只传 `-I <iface dir>` 加清单里的 `.` 与 `include`（`c6c/src/pm.c6:1312` 附近注释 `-I <iface> <原有 -I> <flags> -o ...`），没有把源码所在 `src/` 加入包含路径；暂存文件里嵌套的 `#include "arena.c6"` 等都在 `c6c/src/`，故解析失败。

### 1.3 真实缺陷 B：`try` 软关键字无法作标识符，阻断自编译（当前 HEAD 新增）
- `c6c build --single --manifest-path=c6c/c6c.yaml` → rc=1，225 ms：`src/pm.c6:1495 … 这里要一个表达式（当前是 ','）`。
- 源码：`c6c/src/pm.c6:1487` 声明 `char try[PM_PATH]`，`:1495-1505` 反复用 `snprintf(try, sizeof(try), ...)`。安装的 0.6.6 编译器把 `try` 当软关键字，不能当标识符。
- 最小复现（我本地验证）：`int main(void){int try=1; return try;}` 交给 `c6c` → `这里要一个表达式（当前是 ';')`，rc=1。`c6c/tests/selfhost.sh` 在当前源码上同样在 0.205 s 因 `pm.c6:1495` 错误失败。
- 子任务在 `/tmp` 副本里把 10 处 `try` 改名为 `tryb` 后：stage1 rc=0（0.216 s），stage2 5 次 rc=0（1.663/1.666/**1.688 中位**/1.716/1.745 s），`cmp` rc=0，完整脚本 1.925 s（注意：副本产物 4,023,960 字节 ≠ 发布基准的 2,225,475 字节；loadavg≈14）。这证明当前源码自举失败的根因就是 `try`。
- 结论：根目录报错主因是**在错误目录用了错误入口**；但即使改用正确入口，安装版 0.6.6 对当前 HEAD 源码仍有**两处真实缺陷**（缺 `-I src/`、`try` 软关键字冲突），没有一条简单命令能成功。

## 二、自举实现与并行度

### 2.1 完整链路（串行，文件:行号证据）
- 默认 stage0：宿主 C 编译器 `cc -x c -O2 -o c6c/build/c6c c6c/src/c6c.c6`（`cmake/C6CBuild.cmake:27-35`，关键 :31；`cmake/C6Options.cmake:14-16` 默认 `C6_ENABLE_TCC=OFF`）。tcc 路线：`tcc/c6 -B tcc -g ...`（`cmake/C6CBuild.cmake:10-25`）。
- 正式 `selfhost` target：`cmake/C6CCheck.cmake:107-111` → `c6c/tests/selfhost.sh`。
- fixpoint 三步（`c6c/tests/selfhost.sh:14-19`）：
  1. `"$C6C" $C6C_FLAGS -o "$BUILD/c6c2" "$SRC"`（stage1）
  2. `C6C_RT=... "$BUILD/c6c2" $C6C_FLAGS -I"$INC" -o "$BUILD/c6c3" "$SRC"`（stage2）
  3. `cmp "$BUILD/c6c2" "$BUILD/c6c3"`（逐字节 fixpoint）
- stage2 用 stage1 的产物当编译器，数据依赖决定**同一条 fixpoint 链必须串行**。另外 `c6c/docs/plan.md:142` 明确警告并行确定性会破坏字节 fixpoint，`:167` 记录单 TU 上限只有 1.2–1.5×。
- 分级 `selfhost-O1/O2/O3`（`cmake/C6CCheck.cmake:113-124`）各自独立跑同一脚本、输出到不同目录；它们**之间**可被 `cmake --build --parallel` 并行，`selfhost-opt` 同时依赖三者（:123）。第三代 selfhost 在 `build-tcc` 里（`c6c/tests/tcc-self-check.sh:80-103`）。

### 2.2 并行都用在哪里（不在 fixpoint 内部）
- CMake 目标级并行：`cmake --build build --parallel`（README.md:107,185,386），CI 用 `--parallel "$(nproc)"`（`.github/workflows/ci.yml:66,119,189,...`）。libc6c.o 拆分就是为了把独立节点重叠（`cmake/C6CBuild.cmake:65-68`）；但 CI 调用 `selfhost` 目标本身不带 `--parallel`（:249-251）。
- CTest 用例级并行：`ctest -j N`（`docs/manual/testing.md:56-62`；`C6_CHECK_JOBS`，README.md:202）。三组有 `RESOURCE_LOCK` 串行。
- c6c 包管理器的模块构建并发：`c6c/src/pm.c6:2110` 打印 `%d 个模块，%d 并发`；根目录误触发的扫描就是 160 模块 / 16 并发。这是「多个独立模块」间的并行。
- 结论：**自举单条 fixpoint 链没有并行、也不应并行**；并行只围绕它发生（多个优化级别、多个用例、多个 CMake 目标、多个模块）。

## 三、耗时数据（权威基准 + 本机尝试）

### 3.1 仓库发布的权威基准
- `CHANGELOG.md:14-19`（0.6.6，2026-11-29）：c6c 编 `c6c/src/c6c.c6`，**5 次中位 955 ms**（原 3325 ms），`perf stat -e instructions:u` **6.3 G → 2.98 G**，产物 **31,088,072 → 2,225,475 字节**。提交 `8b3d671`。
- `c6c/docs/selfhost-perf-todo.md:55`：952–962 ms（中位，load≈12），目标 <1000 ms 已达成；历次 3325→2941→2340→1617→1369→1077→955。`:313-342`（第九轮）：3.413 G → 2.978 G 指令，中位 952–962 ms。
- `c6c/docs/selfhost-perf-design.md:24-28`：宿主 `cc -O2` 168 ms / `cc -O0` 474 ms，自举 `c6c2` -O0 3179 ms / -O3 3916 ms（基准时期）。
- 注意：955 ms 是**单遍编译 c6c.c6** 的中位；完整 fixpoint 还要再跑一遍并 `cmp`，量级约 **两遍之和（~2 s）**。

### 3.2 本机实测（工作树 HEAD）
- 无配置好的 CMake build 目录（只有失败留下的 `build/.c6cache`、`build/.c6mod`）；工具链 gcc 12.3.0，`nproc=44`，loadavg≈13–14。
- 宿主 `cc -x c -O2` 引导编译 `c6c.c6`：**36.782 s**（高负载下，远高于 `selfhost-perf-design.md` 记录的 168 ms，环境差异极大，仅供参考）。
- 未改源码无法完成 fixpoint：`pm.c6:1495` 的 `try` 解析错误（见 1.3）。`/tmp` 副本改名 `try→tryb` 后可跑通：stage1 0.216 s、stage2 中位 **1.688 s**、完整脚本 **1.925 s**、cmp 通过（loadavg≈14、补丁源码、产物大小与发布基准不一致，**不是发布基准的复现**）。
- 未验证：CMake `selfhost` / `check-all-c6c` target 全链（无配置 build）、旧 tcc 形态 `c99selfhost*` 路线（需 `C6_ENABLE_TCC=ON`）。

## 补充：第二轮 —— `cd c6c && c6c build` 与 `ctest -L c6c -LE perf`

### S1. `cd c6c && c6c build` 的双重失败
- 默认模块模式 → rc=1：`1 个模块，16 并发`，`src.c6c 编译失败`，30 条 `找不到头文件 'arena.c6' … 'embed.c6'`。原因：暂存包装 `build/.c6mod/iface/__pm_0.c6` 只拿 `-I <iface>` + 清单的 `.`/`include`，缺 `-I src/`（`pm.c6:1794-1799`；`c6c/c6c.yaml:9-11` 的 `include` 只有 `.` 和 `include`）。
- `--single` 模式 → rc=1：`src/pm.c6:1495` 等解析错误。原因：局部变量 `try`（`pm.c6:1487`，用于 `:1495-1505`、`:1521-1523` 共 13 处）被当成 c6 软关键字，无法作标识符（最小复现 `int try=1;` rc=1，`tryb` rc=0）。
- 两种模式失败点不同，**两个缺陷都必须修**才能绿。最小修复：(a) `c6c/c6c.yaml` 的 `include` 加 `src`（根目录调用则需 `c6c/src`）；(b) `pm.c6` 上述 10 行里的 `try` 全改名 `tryb`（全仓仅此处把它当标识符）。
- 恢复自举没有鸡生蛋问题：`try→tryb` 是纯源码改动（安装的 0.6.6 可编），`-I` 修复放 YAML 也是安装版能读的数据；之后可用新产物再验 fixpoint。

### S2. `ctest -L c6c -LE perf` 失败（新配置 build 复现，98 用例中 2 失败）
- 本工作树无 `build/`，共享 checkout 的 `build/` 已配置；在 `/tmp/c6c-ctest-probe` 全新配置（cmake rc=0）后跑 `ctest -L c6c -LE perf --output-on-failure -j 1` → rc=8，耗时 171 s：**96/98 通过**，失败 `c6c-check-all` 与 `c6c-pm`；92 个 `c6c-regression/std-*` 全过。
- `c6c-pm` 跑 `pm-tests.sh`（`cmake/C6CCheck.cmake:50`），其中 pm 子测试 **66 通过 / 17 失败**（firmware 产物、增量构建、自编译环境、package/install、`--locked`、头文件漏检、merge_c6、未变更却重编、并发 build/clean、kill 锁释放等）。`c6c-check-all` 失败只是因为 `check-all-c6c` 依赖 `pmtest`（`cmake/C6CGate.cmake:22-25`）。
- 这是当前 HEAD（`20f65eb` 合并本地 c6 工作树）的**真实代码回归**，不是缺工具链（gcc 12.3.0 / Python 3.11 均在，`c6c-build`、`c6c-lint`、`c6c-tests1/2` 全过）。`ctest -L c6c` 需要先配置并构建；CTest 入口本身会自构建 target（`C6CGate.cmake:41-66`）。
- 用户「为什么不提示呢」= 为什么 `c6c build` 失败时不给正确用法提示：`pm_load()`（`pm.c6:956-968`）只打印「找不到 c6c.yaml … 本次按扫描结果构建」，不提示 `c6c workspace build` / `--manifest-path`；`pm_find_up()`（`pm.c6:932-954`）不识别根目录 `c6c-workspace.yaml`。提示文案修复已由 worker 完成、验证并提交：`83536c4`（仅 `pm.c6:965` 一行；新二进制实测首行输出新提示，`pm_scan()` 回退行为不变）。未做 `c6c-workspace.yaml` 自动识别（会改变现有清单解析语义，风险大），未做其余代码缺陷修复（用户未授权）。

## 补充：第五轮根因分析（pmtest 15 项失败，已修复两处后 66→68）

子任务隔离出主导根因：`pm_dispatch()` 的 build 分支（`pm.c6:3312-3327`）默认走 `pm_build_modules()`，这条路径没有实现 `pm_build()` 的语义：
- 无 firmware 分支（对照 `pm.c6:1237-1286` 的 `cc -nostdlib -Wl,-e,_start` + objcopy BIN/HEX）→ firmware 产物 / 自编译环境 / 固件增量 / 多源文件固件 FAIL；
- 无 `merge_c6` 合并 TU（对照 `:1288-1296`）→ merge_c6 合并单 TU / 合并大源文件 / 未变更却重编 / 并发 build* / kill 后锁 FAIL；
- 模块包装只传 `-I <iface>` + 清单 include（`:1786-1809`）→ 同目录头文件丢失（`头文件未变增量`）；
- `pm_mod_key`（`:1620-1651`）没把本地 `#include "…"` 计入键 → `include 目录头文件漏检`；
- 缓存还原的 `.o` mtime 比产物新 + 链接新鲜度判断（`:1947-1961`）→ 总是重链（`增量构建` / `--locked 通过`）。

已委派单 worker 顺序修复四项（路由 firmware/merge_c6 回 `pm_build()`、模块 `-I <源文件目录>`、键计入本地头文件、缓存命中视为新鲜），目标 pm-tests 83/83 + fixpoint 通过。

## 补充：第六轮 CTest 并行门禁实测结果
- `ctest --test-dir /tmp/c6c-parallel-probe -L c6c -LE perf -j 8`：总墙钟 **1081.87 s**，97% 通过；失败：
  - `c6c-pm` **Timeout（600.20 s）**：pm-tests 83 项含两次 dogfood 自编译（每次 ~200 s 高负载），超出 `cmake/C6CGate.cmake:66` 的 `TIMEOUT 600` → 需提高 CTest 超时（CI 全绿必需）。
  - `c6c-regression/std-stats` **Failed**：`== series … ✗ 样本标准差`（21 checks 中 1 失败），疑似浮点容差/实现问题。
  - `c6c-check-all` 因依赖 pmtest 连带失败。
- 修复方向：提高 `c6c-pm`（及 `c6c-check-all`）CTest TIMEOUT；调查 std-stats 样本标准差失败根因并修复。

## 补充：第七轮 全绿验证
- 全新配置 `/tmp/c6c-release-gate`，`ctest -L c6c -LE perf -j 8`：墙钟 **123 s**（并行大幅提速，原串行 1080 s），但仍 3 失败：`c6c-pm`（增量构建 dogfood）、`c6c-tests2`（`96_nodata_wanted` 权限不够）、`c6c-check-all`（连带）。
- 根因：并行后多个 gate 测试（`c6c-check-all`/`c6c-pm`/`c6c-tests2`/`c6c-build`）**同时**对同一个 build 目录跑 `cmake --build ...`，互相覆盖 `c6c/build/c6c`，导致运行中的编译器被重写（权限不足 / dogfood 失败）。修复方向：给共享 build 目录的 gate 测试加 CTest `RESOURCE_LOCK`，让它们互斥，92 个独立 regression 仍全并发。

## 四、结论与建议
1. **耗时**：发布基准单遍中位 955 ms / 2.98 G 指令；完整 fixpoint 约 2 s 量级。本机当前源码因 `try` 冲突无法直接复测，改名后副本 stage2 中位 1.688 s（高负载）。
2. **并行**：fixpoint 链内无并行且必须串行；并行只出现在独立模块/用例/优化级别/CMake 目标之间。`check-all-c6c` 门禁文档约 4 min，`fast` 门禁约 40 s。
3. **失败**：根目录 `c6c build` 因缺 `c6c.yaml` 回退全仓扫描而失败；正确入口 `c6c workspace build` 也因模块 `-I src/` 缺失和 `try` 软关键字冲突而失败。
4. **建议修复（本次未改代码，仅调查）**：
   - `pm_find_up()`/`pm_load()` 识别根目录 `c6c-workspace.yaml` 或给出明确提示，避免静默全仓扫描；
   - 模块包装阶段把主源目录（如 `src/`）加入 `-I`；
   - 将 `c6c/src/pm.c6:1487,1495-1505` 的局部变量 `try` 改名（如 `tryb`），恢复自举能力；
   - 修复后用当前源码重新跑 `selfhost` fixpoint 与耗时测量。
   本次用户只问「耗时/并行/为什么失败」，未授权代码修改，故未委派修复。
