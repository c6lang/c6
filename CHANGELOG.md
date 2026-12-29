# 变更史

> **状态**：现行 · **索引**：[文档索引](docs/README.md) · **实施状态**：[docs/history/status.md](docs/history/status.md)
>
> 这里是**按特性归档的变更史**（不是逐条 commit 日志）。每条给一个代表性提交的短
> hash，完整历史用 `git log` 查。日期取该特性的收尾提交。

## 未发布

### std：JSON 单遍解析/O(1) 键索引与零拷贝 `jtape`（2026-12-30）

- **`std/data/json.c6`**：大对象 O(1) 键索引（成员数 ≥ `JSON_IX_MIN`=32 时在 arena 建
  `JsonIx`，`Json` 末尾新增 `ix`、`sizeof(Json)` 72→80；`get` 命中 O(1)，重复键仍取最后
  一个，索引失效/手工节点回退线性）；单遍容器/字符串解析、与 `parse_f64` 逐位一致的数字
  快路径、SWAR 扫描/转义与对象 `kids`/`keys` 合并分配（失败回退旧两遍解析器，错误码/
  `err_pos`/消息/NOMEM 逐字节一致）；新增单遍写出 `write_unchecked`/
  `json_escape_unchecked`/`json_unescape_unchecked`（已知容量足够时用，失败 `dst` 未定义；
  旧 `write`/escape/unescape 两遍契约不变）。验证：`./c6c/build/c6c -I . -I std -test
  std/data/json.c6` → 75 test(s), 0 failure(s)。
- **新增 `std/data/jtape.c6`**（`std.data.jtape`）：零拷贝 tape JSON 解析（严格 RFC 8259，
  深度 64）：`jtape_parse` 在调用方 `Arena` 上铺扁平 `JtNode` tape（原文 span 不复制不
  解码；arena 足走单遍快路径，紧 arena 自动两遍精确分配），访问器 `jtape_count`/
  `jtape_child`/`jtape_member_key`/`jtape_get`/`jtape_raw`/`jtape_str`/`jtape_i64`，返回码
  `JT_OK`/`JT_ERR_INVAL`/`JT_ERR_PARSE`/`JT_ERR_RANGE`/`JT_ERR_NOMEM`；不做 DOM/writer、
  不按字符串分配、不替代 `std.data.json` 的 DOM 接口。验证：`./c6c/build/c6c -I . -I std
  -test std/data/jtape.c6` → 46 test(s), 0 failure(s)。
- **文档**：`docs/stdlib.md` 模块表与第九十七批小节、`README.md` 模块清单登记本轮改动。

### std：从 airouter 归纳通用原语（2026-12-28）

- **新增 `std/container/strmap.c6`**（`std.container.strmap`）：只读字符串键索引 `StrMap`
  （借用调用方 `keys`/`slots`，零分配、不复制键字节，FNV-1a 64 开放寻址 + 线性探测）：
  `strmap_slots_for(nkeys)`、`m.build(keys, nkeys, slots, cap)`（`int!error`，重复 key
  整表 `INVAL` 失败并复位、不留半状态）、`m.get(key)`（命中下标/未命中 -1）、`count()`/
  `has()`/`key_at()`；依赖仅 `std.core.types`/`std.core.err`，`tests/regression.sh` 的
  `stdtest` deps 登记为 `""`。验证：`./c6c/build/c6c -I . -I std -fsyntax-only
  std/container/strmap.c6` rc=0 + `-test std/container/strmap.c6` → 10 test(s),
  0 failure(s)。
- **新增 `std/data/jscan.c6`**（`std.data.jscan`）：零分配 JSON 结构快扫（不建 DOM）：
  `jscan_skip`/`jscan_valid`/`jscan_span`/`jscan_decode`/`jscan_str`/`jscan_int`
  （越界十进制钳到 I64_MIN/I64_MAX 并返回 1、绝不回绕）/`jscan_at`；依赖仅
  `std.core.types`，`stdtest` deps 登记为 `""`。验证：`./c6c/build/c6c -I . -I std
  -fsyntax-only std/data/jscan.c6` rc=0 + `-test std/data/jscan.c6` → 8 test(s),
  0 failure(s)。
- **`std/text/str.c6` 补强**：新增 `to_i64`（完整 I64_MIN..I64_MAX 十进制解析，错误码
  1/2/3/4 与 `to_int`/`to_u64` 对齐，先判后乘不回绕）与 `eq_ct`（常数时间逐字节比较，
  长度不等先返回 0）。验证：`./c6c/build/c6c -I . -I std -fsyntax-only std/text/str.c6`
  rc=0 + `-test std/text/str.c6` → 29 test(s), 0 failure(s)。
- **`std/encoding/base64.c6` 补强**：新增 `b64_strict_valid(char[:] s)` 与
  `b64_strict_decoded_len(char[:] s)`（严格标准表、无空白、拒 URL-safe、len%4==0、尾部
  0..2 '=' 且尾字符未用低位必须为 0 即 canonical；解出字节数与 `b64_decoded_len(s,0,1)`
  对平）。验证：`./c6c/build/c6c -I . -I std -fsyntax-only std/encoding/base64.c6` rc=0
  + `-test std/encoding/base64.c6` → 17 test(s), 0 failure(s)。
- **`std/os/fs.c6` 补强**：新增 `fs_write_atomic(char *dir, char *path, char[:] data,
  u32 mode)`（同目录 O_EXCL 临时文件 → 写全 → fsync(tmp) 失败不 rename 并清 tmp →
  rename → fsync(dir) best-effort；失败不留临时文件）。验证：`./c6c/build/c6c -I . -I std
  -fsyntax-only std/os/fs.c6` rc=0 + `-test std/os/fs.c6` → 16 test(s), 0 failure(s)。
- **`std/data/jwt.c6` 补强**：新增 `jwt_sign_hs256(char[:] payload, char[:] key,
  char[:] out)`（固定 header `{"alg":"HS256","typ":"JWT"}`、三段式 HMAC-SHA256、容量不够
  -1 不写半截、payload 上限 `JWT_SIGN_PAYLOAD_MAX` 2048 字节）。验证：
  `./c6c/build/c6c -I . -I std -fsyntax-only std/data/jwt.c6` rc=0 + `-test
  std/data/jwt.c6` → 72 test(s), 0 failure(s)。
- **`std/net/redis.c6` 补强**：加固 RESP 解析（`$`/`*` 长度与个数只允许 -1 或
  0..I32_MAX，超限返回 -1，不再 `(int)` 截断越界，全程 i64 边界检查），新增
  `resp_encode_cmds(char[:] *argv, int argc, char *dst, int cap)` 切片命令编码（支持含
  NUL 字节，容量不够 -1 不改 dst）。验证：`./c6c/build/c6c -I . -I std -fsyntax-only
  std/net/redis.c6` rc=0 + `-test std/net/redis.c6` → 30 test(s), 0 failure(s)。
- **登记与文档**：`tests/regression.sh` 的 `stdtest` 依赖表补 `std/container/strmap.c6`
  与 `std/data/jscan.c6` 两行（`deps=""`）；`docs/stdlib.md` 补两张表行、既有行与第九十六批
  小节（模块计数 405 → 407）；`docs/stdlib-coverage.md` 更新模块计数与覆盖矩阵（container
  33 → 34、data 86 → 87、合计 405 → 407）；按 c6c 自动散列先例不改 `tcc/tccgen.c` 与
  `docs/reference/grammar.md`、不写 `errbase.def`；未 bump 版本（仍 0.9.1）。

### 预编译标准库 `--emit-stdlib` / `--use-stdlib`（native + C99，2026-12-26）

- **新增**：`c6c/src/stdlib.c6` 实现 `--emit-stdlib=<dir> --stdlib-src=<root>
  --jobs=N`（产出 `abi.key` / `order.txt` / `iface/std/.../*.c6i` / 自包含
  GNU ar 归档 `libc6std.a`）与 `--use-stdlib=<dir>` / `C6_STDLIB`（校验 ABI 键、
  `import std.*` 只读 iface、native 直出/`-run`/`-c`+链接/`c6c build` 按未定义
  符号从归档按需选成员，链接顺序 runtime → 用户对象 → std 成员）。`c6c/src/iface.c6`
  保留泛型函数模板体/泛型结构体体并剥离普通体/test/static/初始化器；
  `c6c/c6c.lock` 按新源重生成。
- **C99 后端**：`std/analysis/emitc.c6` + `c6c/src/stdemitc.c6` 认 `--use-stdlib`，
  std.* 只读 `<dir>/iface` 的 `.c6i` 并归一化 `@c6import`/`__c6_module_decl`；
  std iface unit 只贡献声明/类型/模板体，`--emit-c --split-c` 跳过 std 分片、共享头
  带嵌套 std 声明/原型；`--single-c` 可从 iface 实例化泛型模板。
- **CLI/CMake/测试**：新增 `--print-stdlib-abi-key=<native|c99>`（无输入打印当前
  `abi.key` 行）、`c6c/tests/stdlib-archive.sh`（34 项：emit/ar/nm/iface/ABI 失败
  路径/隐藏源码根消费/按需链接/C99 严格编译链接/泛型模板）、CMake target
  `stdlibcheck`（进 `fast`/`check-all-c6c`，CTest `c6c-stdlibcheck`）与可选
  `c6c-stdlib`（从仓库真实 `std/` 树生成 `<build>/libc6std`）；文档
  `c6c/README.md`、`docs/reference/{cli,c99-backend}.md`、`c6c/docs/management.md`
  同步。
- **验证**：`stdlibcheck` 34 通过/0 失败（实测 ≈0.9 s）；`--print-stdlib-abi-key`
  native/c99 键不同且与 `--emit-stdlib` 写出的 `abi.key` 逐字一致；native 库 key
  用于 public C99 路径 rc2、c99 库 key 用于 native 路径 rc2；不 bump 版本（仍 0.9.1）。

### C99 后端 `--split-c` 主路径全绿（2026-12-26）

- **背景**：airouter 改走 `make release-c99`（`--emit-c --split-c` 逐 TU 并行
  发射 + gcc 编译 + `c6rt.c` 运行时）时，逐文件/split 路径被 6 族源级构造与
  非共享头错误挡住，只能退回慢且不完整的单 TU 合并路径。
- **修复提交**：`781ae5f`（修掉逐文件发射被拒的 6 族源级构造）、`4f09671`
  （`--split-c` 放开 `spawn` 与具名 `interface`）、`5591cb3`（放开 `async`，
  并修两趟量长与静态 async 链接）、`b2cd294`（压低 `--emit-c` 超线性发射耗时：
  import 可见度缓存 + 符号表哈希）、`16e89ae`（支持 `case/default` 分支体里的
  裸 `defer`，自动套块）、`685c074`（共享头按值依赖提前发射 + 前缀/静态名修复）、
  `0bb1648`（修非共享头残留 10 类错误 A–J）、`efebdec`（修同名 static 变量跨模块
  去重吞掉定义）、`2c57820`（补 `1ffbdbc`/`781ae5f`/`b2cd294` 回归夹具）。
- **验证**：airouter `make release-c99` 走 split 主路径 rc=0（125 TU + `rt.o`
  首位链接，约 14–15 s，产物 3,880,136 B 静态 ELF 无 NEEDED/INTERP）；
  c6c 侧 `c99-cli` 178/0、`c99-diff` 112/0、`c99-ext` 62/0、`c99-import` 38/0、
  `c99-c6` 432/0、emitc 模块 46/0。
- **不动**：native 后端/运行时语义不变；版本号未 bump（仍 0.9.1）。

### C99 发射：调度器 TLS 改 `__thread`；f-string 改构建区回写稳定槽（2026-12-26）

- **提交**：`3c2e77f`（`std/analysis/emitc.c6`）。
- **调度器 TLS**：C99 后端把调度器线程局部状态由伪 TLS 改成宿主
  `static __thread`，消除多 worker/多线程下的状态串扰。
- **f-string 槽**：`f".."` 原先直接写调用方深度槽，C99 下同一深度下一次求值会
  覆盖上一次结果；改为先写构建区、`c6_fmt_end` 回写调用方稳定槽，与 native
  语义一致。
- **锁文件**：`7f4d3ef` 重新生成 `c6c/c6c.lock`（62 条，含 emitc/stdemitc
  新哈希）。
- **验证**：c6c C99 回归套件全绿（c99-cli 178/0、c99-diff 112/0、c99-ext 62/0、
  c99-import 38/0、c99-c6 432/0、emitc module 46/0、fstr 15/0、raun-tests 96/0）；
  新装机 `~/c6/c6c/build/c6c` 2,225,040 B，md5
  `5cd740a27f3f20c7e3bf03c7f0bc5b13`。


### `--emit-c` 逐文件（多 TU）模式不再发 test 块 / 合成 runner main（2026-12-24）

- **动机（airouter 归档缺陷⑤）**：上一批引入统一口径 `em_test_wanted` 时把
  「普通构建且程序无 main 就发 `c6test_N` + 静默 runner」保留给了**逐文件模式**
  （`--emit-c` 不带 `--single-c`/`--split-c`）。但逐文件产物是多 TU 交付里的一片：
  同一条链接里每个「自带 test 块且没有 main」的 TU 各自合成一份 `int32_t main`，
  链接期必然 duplicate symbol。下游 airouter 实测 `build/c99/units` 里 **64 份
  `int32_t main`、`c6test_` 出现 2972 次**——逐文件 C99 交付路径在链接段永远不
  可能变绿，与修掉多少非合规源码无关。
- **落点判定（runner 确有合法用途，只砍多 TU）**：静默 runner 的唯一合法入口是
  「`--emit-c --single-c` 产出一份能直接跑的测试二进制」，且**门禁真依赖它**
  （`c6c/tests/c99-c6.sh` §5 用 `--emit-c --single-c`、不带 `-test` 发射
  `tests/c99/c99test.c6`——15 块 test、无 main——再严格 cc **链接并运行**、比
  `// OUTPUT`）。冲突只在多 TU 链接发生，单 TU 无此问题。CLI 本就把 `-test`
  限定在 `--single-c`，逐文件 + `-test` 早已 rc2（§17 钉）。
- **改法**：`em_test_wanted`（`std/analysis/emitc.c6:16356`）加第三条口径——
  **逐文件模式（`opts.peers && !opts.single_file`）恒不发 test、不合成 runner**；
  判据与 `em_ref_decl`/`em_import_visible` 的「peers && 非 single_file」同源。
  四条口径合起来：`-test` → 发；逐文件多 TU → 不发；`--split-c` → 不发；
  合并单文件无 main → 静默 runner（保留）。四处站点（`em_scan_decl`/`em_collect_decl`
  体扫与 vtable 物化/`em_test_register`→`n_ts`/`em_test_runner` 靠 `n_ts` 兜底）
  一律走这一条口，改一处即全链路生效，零新增站点。
- **不动其它**：native 后端、`--single-c`、`--split-c` 三者的产物逐字节不变；
  版本号未 bump。
- **验证**：`c99-cli` 141/0 → **145/0**（新增 §25 五项：两模块逐文件发射 rc0、
  产物零 `int32_t main` 零 `c6test_`、产物 + 手写 main 同链接跑出 `p25=42`
  ——改前在此报 `multiple definition of main`、`--single-c` 静默 runner 仍在）；
  `c99-c6` 432/0（含 §5 `c99 6/0`，单文件 runner 未退化）、`c99-ext` 62/0、
  `c99-import` 38/0、`c99-inproc` 132/0、`c99test` 绿、`c6c99selfhost` 12/0
  （59/59 fixpoint 逐字节一致，split 路径不退化）、`c99-suite` 150 绿；
  编译器自带 test 块（含 `emitc.c6` 无 main 静默 runner 断言）native `-test`
  跑 rc0/0 失败。`c6c/c6c.lock` 因 emitc.c6 摘要变化按 `c6c lock` 重生成。
  下游 airouter `make release-c99` 首次到达第 3 段链接。

### `--split-c` 不再因闭包里的 `test` 块拒绝整程序（2026-12-24）

- **动机**：`em_split_supported`（`std/analysis/emitc.c6`）把 `n_ts`（test 块）与
  闭包/async/GC/spawn/接口/泛型实例并列为分片模式的拒绝项，而「每模块至少 3 个
  test 块」是 C6 工程的普遍规范（下游 airouter 118 个模块里 72 个自带 test 块），
  结果闭包里只要 import 到一个带 test 的模块，整程序就被拒——实测 156/156 全拒，
  分片模式对真实工程永久不可用；test 块不发射时对产物没有任何语义影响，拒绝它
  没有语言层面依据。
- **改法（跳过，不是照发）**：新增 `em_test_wanted`（`-test` → 发；普通无 main →
  同 native 静默跑；**`--split-c` → 恒不发**），`em_test_register`/`em_scan_decl`
  （体不扫）/`em_collect_decl`（vtable/闭包不物化）四站点共用这一口径；
  `em_split_body_decl` 把 `AD_TEST` 排除出分片规划（「只有 test 的源文件」不再
  规划出空分片）；`em_test_runner` 加硬闸兜底。为什么必须跳过而不是照发不合成
  runner：runner 只能落在共享头（stream 0），而共享头被每个分片 `#include`，
  一份 `int32_t main` 就是 N 份重定义——正是逐文件模式已归档缺陷的放大版；
  且 CLI 本就把 `-test` 限定在 `--single-c`。分片产物是 release 形态（c6c 自身
  自举即走此路），release 语义下 test 不进产物，与 native「有 main 时 test 静默
  跳过」同一条口径。
- **不动其它拒绝项**：闭包/async/GC/spawn/接口/泛型实例六项原样保留（它们真的
  还没有分片落点）；逐文件 `--emit-c`、`--single-c`、native 后端的语义与产物
  逐字节不变。
- **验证**：`make fast` 全绿（含 c99c6 语料 432/0、emitc 模块自身 test 46/0、
  unitcheck 87/0、lint）；pmtest 因 `c6c.lock` 记录 emitc.c6 摘要而红，按既有流程
  `c6c lock` 重生成后 88/0；`c6c99selfhost` 12/0（stage1 59 文件 / 逐字节 fixpoint /
  stage2·stage3 sha 一致），且 stage1 产物与改动前逐字节相同（59 文件 diff rc=0）；
  `c6c/tests/c99-cli.sh` 新增第 24 节 5 项回归（带 test 的两模块闭包出 2 分片 +
  共享头、产物零 `int32_t main` 零 `c6test_`、分片经严格 cc 编译并与手写 main
  链接跑通、含闭包/含接口的程序仍 rc1 且零产物），c99cli 136/0 → **141/0**。
  下游 airouter 的 split 能力探针由「被拒」转「通过」（叶子模块出 7 分片、
  严格 gcc 全过），逐文件主路径数字不变（ok=101 / fail=21）。

## 0.9.1 — 2026-12-21

### 修复 Linux 内核验收基线配置污染

- **修复 `kernelvmlinux` 基线配置被宿主内核配置污染（CI `linux-kernel` job）**：
  `c6c/tests/kernel-vmlinux.sh` 在无 `.config` 的内核树上直接 `make olddefconfig`，
  Linux 6.12 kconfig 会按 `KCONFIG_DEFCONFIG_LIST` 回退读宿主 `/lib/modules/$(uname -r)/.config`、
  `/etc/kernel-config`、`/boot/config-$(uname -r)`；CI ubuntu-24.04 runner 的宿主配置带
  `CONFIG_SYSTEM_TRUSTED_KEYS="debian/canonical-certs.pem"`，`make vmlinux` 随之在
  `certs/` 报无规则可制作该证书文件（`scripts/Makefile.build:478: certs] Error 2`）。
  改为基线先 `defconfig`（显式 x86_64_defconfig，覆盖脏 `.config`）再
  `KCONFIG_DEFCONFIG_LIST= olddefconfig`，并加证书键文件存在性防御检查、错误日志 grep
  补充中文 make 措辞；验证账见 `c6c/docs/acceptance.md` (7) 2026-12-21 条。

## 0.9.0 — 2026-12-20

### C99 后端补齐全语言面，public C99 自举打通

- **public `c6c --emit-c`（std AST → 可读 C99）补齐以下 c6 语言面**：GC 托管引用
  （`weak` / `own` / `shared` / `move` / `drop` 与运行时插桩）、线程
  （`spawn` / `thread` 句柄运行期）、捕获式闭包全族（函数字面量 / 闭包 ABI /
  捕获 / 可失败 / 变参 / 跳板）、泛型单态化（类型与值泛型 / 函数与方法模板 /
  `typedef` 模板 / ABI）、`async`/`await`/`co`/`task` 状态机与运行期，以及
  `try`/`catch`、`foreach` 迭代器、类型推断与核心语法/发射收敛。
  非共享 `@T` 走无锁引用计数、仅 `shared` 保留原子；`@T *` 是普通指针；
  `@f` 托管字符串进 GC 对象。
- **public C99 后端自举（`c6c99selfhost`）**：新增 `--emit-c --split-c`，
  按闭包原始 `.c6` 来源拆成共享声明头 `<basename>_split.h` + 多个独立 `.c`
  分片；c6c 自身发射 59 文件（共享头 350,850 B + 58 分片 3,787,180 B，总
  4,138,030 B），宿主 `cc -std=c99 -O2 -Wall -Wextra` 并行编译 stage2/stage3
  （61 警告 / 0 error），stage2 再发射 59/59 逐字节 fixpoint，stage3 与 stage2
  二进制相同（2,103,664 B，sha256 `c112c391abe0940e620f4cd47e6c34bda3e7cde8f8533f81ae776be32992395d`）；
  门禁 12/0，单跑 211 s，进 `check-all-c6c` 不进 `fast`。
- **C99 全语料与诊断门禁**：新增 `c99c6` 门禁（111 份 tests 语料 + 3 份
  `EXPECT-C99` + 315 条普通 `EXPECT` 片段 + freestanding 3 例 = **432/0**，
  严格 `-std=c99 -pedantic -Wall -Wextra -Werror`）；public `--emit-c` 在
  `-D<片段>` 聚焦模式启用 native 兼容诊断预检（失败 rc1、不写产物），常规发射
  保留 C99 扩展语义。无 `main` 但定义 `_start` 的单元自动改名为
  `c6_freestanding_start` 并合成宿主 `main` 包装（3 份 freestanding 示例宿主
  运行通过）。
- **既有语料修复**：匿名聚合键纳入成员名/长度，`c99suite` 00046 转正
  （150/150）；`tests/c99/generic.c6` 的 `OUTPUT` 对齐实测；emitc 模块
  test 46/0，`c99test` public 差分 112/0/跳过 1；`c99cli` / `c99ext` /
  `c99import` 分别 **136/0**、**62/0**、**38/0**；`c99inproc` 经 `ctest-c6c`
  132 成功 + 0 指定失败 + 4 路由钉 + stdasync5。

### 模块导入改为声明-only，每模块实现一次

- **native 模块导入（`import`）**：默认只带声明（原型/类型/extern；无实现体、
  `test`、`static` 定义与初始化器），重复/菱形/环只展开一次；可执行与 `-test`
  自动补 import 闭包实现（每模块作为独立 TU 只编一次，模块 `test` 恰执行一次）；
  `-c` 下 importer `.o` 只含自身定义、对导入符号留带前缀未定义引用，module `.o`
  带前缀导出且不含依赖实现；多 `.o` 链接无重复定义。
- **接口与 C99 侧**：`--emit-iface` 写纯声明 `.c6i`，`--use-iface` 真正从
  `.c6i` 解析；C99 `--emit-c --single-c` 每模块实现一次，逐文件 root `.c` 只带
  声明并可用严格 `cc -c` 编译；`-emit-header` 写带前缀的 `.o` 符号名。
- **门禁**：新增 `c6c/tests/import-module.sh`（1431 行）与 `c6c-importcheck`，
  覆盖声明-only / 每模块一次 / 前缀导出 / `-c` 分开编译链接 / `--use-iface` /
  C99 逐文件声明 / synthetic import-heavy 的 `ru_maxrss` 峰值回归（旧实现
  340,616/59,400 KiB → 阈值 120,000/36,864 KiB，缺 python3 时 RSS 两项 SKIP）。
- **async 回归**：每个顶层声明清 `PA_ASYNC`，保留重复命令行 TU（修
  `std-async4/5` 与 tcc `146_tls_extern`），import-module 加 async 回归守卫。

### 标准库第九十五批：RSA / ECDSA / X.509 / WebPKI

- **`std/encoding/rsa.c6`**：RSA 公钥验签（PKCS#1 v1.5 与 RSASSA-PSS，SHA-256/384/512，
  零分配）：`RsaPub.init`/`verify_pkcs1_v15`/`verify_pss` 与 workspace 版
  `verify_pkcs1_v15_ws`/`verify_pss_ws`、`RsaWork` 复用、`rsa_hash_len`；模长 ≤4096 位，
  只验签不签名。
- **`std/encoding/ecdsa.c6`**：ECDSA 公钥验签（P-256/P-384，压缩/未压缩点，零分配）：
  `EcdsaPub.init`/`init_xy`/`verify`、`EcdsaSig.decode_der`/`decode_rs`、`EcdsaWork`；
  只验签，不做签名/ECDH。
- **`std/encoding/x509.c6`**：X.509 v3 DER 解析与单级验签（零分配，区别于旧
  `std.data.x509` 的字段读取）：`X509ParsedCert.parse`/`verify_ws`/`verify`/
  `verify_issuer`/`verify_issuer_ws`/`issuer_matches`/`valid_at`、`x509_dn_equal`；
  支持 RSA PKCS#1 v1.5/PSS 与 ECDSA，不做 PEM/链/CRL/OCSP。
- **`std/encoding/webpki.c6`**：离线 WebPKI 证书链校验与 TLS 1.3 CertificateVerify
  （零分配）：`webpki_work_init`、`webpki_verify_chain`（信任锚、SAN 主机名/IP、有效期、
  EKU/KU、BasicConstraints/路径长度、NameConstraints、弱算法/关键扩展、环与深度上限）、
  `webpki_verify_cv`/`webpki_verify_cv_der`（`CvScheme`：RSA-PSS 0x0804/0x0805/0x0806、
  ECDSA P-256 0x0403 / P-384 0x0503）、`webpki_reason_text`、`webpki_dn_equal`；不做
  CRL/OCSP/CT/证书库。
- 集成示例 `examples/stdwebpki.c6`（`ctest --test-dir build -R '^std-webpki$'`，30 条检查）；
  四个模块的 `deps` 行已登记进 `tests/regression.sh` 的 `stdtest`；`std/` 到 **405** 个
  模块（encoding 59 / net 70）。

### 稳健性与门禁

- **默认 8 MB 栈下的自举崩溃修复**：C99 发射器按值 `EmitC` 临时副本（约
  1.75 MB/份，嵌套峰值 8.77 MB）改堆分配 scratch；native x64 栈槽线性扫描复用
  + `@f` 托管对象，修 `selfhost` SIGSEGV；`selfhost` `c6c2 == c6c3`
  逐字节相同（5,202,956 B / 18,291 symbols）。
- **native 可执行 / C99 侧 runtime**：修复共享 runtime 缓冲溢出与 `@f`/托管
  字符串运行期；`libcheck` 随模块 ABI 改为 `lib_mod__lib_add`（20/0）。
- **Linux 内核链接与 qemu**：`obj.c6` 对空具名段发 `SHT_NULL`（修内核链接脚本
  unplaced orphan section 拒绝）；`kernel-vmlinux.sh` 加并发资源锁、失败诊断与
  基线恢复，qemu stdin 重定向 `/dev/null`（避免交互式 tty 下 SIGTTOU）；Linux
  6.12 阶段 B（6 个 c6c `.o` 重链 vmlinux/bzImage + qemu 启动到 VFS panic）PASS，
  阶段 A 全量 2870 TU 为 PASS 2781 / FAIL 89（失败全在 i915 前端已知缺口，如实 exit 1）。
- **测试与工程**：`g2c-tests2.sh` 对齐上游 tests2 逐测试 recipe（127/142，
  `g2c-na.txt` 12 项）；`pm-tests.sh` 隔离 dogfood 构建并更新 lock；bench 阈值
  按 2026-12-20 实测重定（native_ms 185 / self_ms 620 / max_rss_mb 120）；
  CMake `check-c6c`/`check-c6c-perf` 加 `VERBATIM`；根 Makefile 增加
  `check-c6c/feat` 兼容转发别名；`c6c/c6c.lock` 按当前 62 条源（56 `c6c/src` +
  6 `std/analysis`）重生成。

### 验证

- **ON 树**（`C6_ENABLE_TCC=ON`，Ninja，编译 `-j 16`、ctest `-j 8`）：`ctest -N -L daily`
  注册 **5** 条、通过 **5/5**（含修复后复跑 `c6-errcheck`）；`ctest -N -L c6c -LE perf`
  注册 **11** 条、通过 **11/11**（1079 s，含 `c6c-check-all` 703.7 s、`c6c-c99selfhost`
  281.2 s）；`c6c-lint`、`c6c-c99perf`（12/12 PASS）、`check-install` 全绿。
- **OFF 树**（`C6_ENABLE_TCC=OFF`，Ninja，stage0 = gcc）：`ctest -N -L c6c -LE perf`
  注册 **103** 条（11 门禁 + 92 条 `c6c-regression/*`）、通过 **103/103**（834 s）；
  `check-install` rc0。
- **发版前修掉的两条回归**（均补了锁文件并复跑相关门禁）：
  - `std/encoding/rsa.c6` 的导出函数（`init` / `verify_pkcs1_v15*` / `verify_pss*`）
    补 `int!error`：修 tcc 形态 `c6-errcheck`（`run-errbase.sh` **15/0**；tcc 编
    `examples/stdwebpki.c6` 30 条检查 0 失败；rsa `-test` tcc 36/0、c6c 39/0）；
  - `c6c/src/main.c6` 的 `auto_mode` 不再排除 `EM_WASM`：wasm32 也按 import 闭包
    自动补模块 TU（声明-only import 后 wasm 侧会丢实现）；`wasmcheck` **15/0**、
    `import-module.sh` **86/0**、`std-parity` smoke **PASS 224 / FAIL 1 / SKIP 3**
    （唯一 FAIL 是既有 `std/data/macho.c6` 的 native `-test` SIGSEGV（rc=139），
    wasm 侧跑完，未进白名单）。
- `c6c/c6c.lock` 按当前源重生成仍 **62 条**（`c6c.c6` 3327 / `2c00d9e7`、`main.c6`
  133057 / `c53332e4`）；`std/analysis/emitc.c6` `-test` **46/0**。
- 规模（发版当天现算）：`git rev-list --count v0.8.0..HEAD` = **102**、
  `git diff --shortstat v0.8.0..HEAD` = 87 文件 +47,714 −11,578（发布提交前的 0.9.0
  分支）；`emitc` 单文件 `-test` 用时 0.9 s。
- 未在本地重跑：`kernelvmlinux`（沿用 sub-013 阶段 B 真跑 PASS / 阶段 A
  PASS=2781 / FAIL=89 记录）；tag 上 CI 会跑 `ctest -L regression`（约 10–20 分钟）。

## 0.8.0 — 2026-12-18

### 阶段 F 收尾：public C99 操作面、安装契约与 lock 门禁

- **public `c6c --emit-c` 已是进程内 std AST → 可读 C99**：实现位于
  `std/analysis/emitc.c6` + `c6c/src/stdemitc.c6`；旧 IR `c6c/src/c99.c6`、独立
  `c6c99` 程序/target/安装项、`--emit-c99` 转交与 `C6_C99` 环境变量均已删除，
  `--emit-c99` 在 public 外层和 stdemitc 内层均按未知选项 rc2 拒绝，
  `examples/c6c99.c6` 也已删除。
- **输出与诊断口径**：默认真实 per-file，`-o <已存在目录>/` 按输入 basename 拍平，
  目录必须预先存在；`--single-c` 合并命令行输入与 import 闭包。旧别名
  `--emit-c99-single` 在 public 外层和 stdemitc 内层均按未知选项 rc2 拒绝。public
  `--dump-ast` 输出真实 std AST；`--check` 使用 std parser，非法输入 rc1 且带真实
  `file:line:col`，不写 C；它与 native 前端的 `-fsyntax-only` 是不同路径。
- **迁移脚手架拆除**：`--lex-dump` / `--ast-dump` / `--pp-dump` / `--parse-dump`
  均已删除并按未知选项 rc2 拒绝；四个宿主 C 桥保留，继续承载现役 std AST 后端的
  类型、arena、parser、pp/locator 与 parse ring。内部测试入口 `--emit-c-ast` 保留，
  不是需要推广的用户操作面。
- **默认 CMake 安装 bin 精确为 `c6` / `c6c` / `stdub` 三个名字、两件物理二进制**：
  `c6` 与 `c6c` 是同一个编译器二进制的两个名字；`stdub` 是独立 UB 检查器，不是
  c6c 的组成部分。`c6c install` 仍按 `c6c/c6c.yaml` 只装 `bin/c6c`，不安装 stdub。
  GitHub Release 仍保持 **7 个资产**；删除的是包内 bin，不是 DEB/RPM/TGZ 包矩阵或
  校验和资产。
- **lock 与正反门禁**：`c6c/c6c.lock` 已由 `c6c lock` 重生成，实测 **62 条 =
  56 个 `c6c/src` + 6 个 `std/analysis`**。`c6c/tests/pm-tests.sh` 与 `pmtest`
  同时覆盖 `build --locked` 正例 rc0，以及只缺 `src/pm.c6` 一条时 rc2 且报告
  「不符」的反例；pm-tests/pmtest 实测 **88/0**。
- **本轮实测门禁**：c99-cli / c99-ext / c99-import 分别 **136 / 61 / 38**；
  inproc **130 成功 + 2 指定失败 + 4 路由 + 20 golden 坐标**；`run.sh`
  **121/0/0**，unit **87/0/0**，AST **112/0/1**，LLVM **107/0、跳过 1**，
  perf **12/12**；CTest c6c **8/8**、daily **5/5**；selfhost
  **`c6c2 == c6c3`，逐字节相同，4,735,136 字节**。
- **减量账分清编译器源码与仓库垃圾**：7a 编译器源码/现役注释合计 **+213 / −1,997**，
  其中四个 dumper 明确块 **1,557 行**；7b 示例与仓库清理合计 **+5 / −59,612**，
  其中 `examples/c6c99.c6` 占 **1,925 行**，其余主要是本地日志、C 残渣与 tracked
  pyc 出仓，不能把 59,612 行全部称为编译器源码减量。

### 体积：wasm 函数可达性裁剪 + 全零初始化器进 BSS

- **wasm32 后端函数可达性裁剪**（`--wasm-no-dce` 可 A/B 回退）：默认产物以
  前把整份 `lib/rt.c6`（513 个函数）全链进去，现在只发从 `_start`/导出/数据里的
  函数指针走得到的函数，并重映射 `call` 目标、ELEM 表项、EXPORT 索引与表槽内容。
  `int main(){return 25;}` 从 307,086 B 降到 **8,338 B**（500 → 17 函数），
  printf 用例 307,139 → 44,961；基准四例对 clang -O2 的体积倍率平均 928x → 22.7x。
- **wasm 数据段可达性裁剪**：函数裁剪之后 DATA 仍是整块镜像，现在按数据符号做
  可达性（根含"立即数里烤进来的地址"——漏了这条会把 SHA-256 的 `k[64]` 表删掉），
  只发活区、死区不发射；地址布局一字节不动。最小程序 8,338 → 6,941 B，基准四例对
  clang -O2 的平均体积倍率 22.7x → 19.3x。
- **native 运行库按需保留**（`C6_RT_ONDEMAND=0` 可回退）：以前前端把整份 `lib/rt.c6`
  拼进同一个 TU 无条件发射，`-o` 又没有链接器参与，`int main(){return 25;}` 也要
  206,200 B。现在按用户 TU 的未定义符号集 + 不动点只保留用到的 rt 函数：
  该用例 **206,200 → 3,091 B**，printf 用例 206,296 → 27,608 B。
- **全零初始化器进 BSS**：`static char buf[1<<20] = {0}` 以前会把整块零写进数据段，
  现在按字节验零后落 BSS（no-init 与全零语义等价，C11 6.7.9p10）。运行库里的
  environ 缓冲（69,632 B）同样受益：native `int main(){return 25;}` 275,832 →
  206,200（-25.2%，`filesz` 变小、`memsz` 不变）。

### wasm 产物与 clang 的基准对照

新增 `c6c/tests/wasm/bench-vs-clang.sh`：4 个纯计算 fixture（递归 / 静态数组筛 /
`double` 点积 / 逐字节哈希），**同一份 `.c`** 同时喂 c6c 与 clang，四个产物校验和必须
一致才认为可比。结论：c6c 默认产物 ≈377 KB / 500 函数（其中 376,429 B 是整份运行库），
`-nostdlib` 后 656–3132 B（clang -O2 的 1.5–3.6 倍，gzip 2.3–3.6 倍）；运行时间慢
4.1–8.2 倍；实例化 0.24 ms vs 0.05 ms。读法与 P4 优先级见
`docs/design/c6-wasm-direct-backend.md` §8。

### std/analysis：一份可复用的 c6 前端（AST / 预处理 / CFG / 可读 C 发射器）

这一版把 UB 检查与 C99 后端各自手写的「简化语法」收敛成 `std/analysis/` 里一份共享前端：
纯语法 AST、预处理视图、精确 CFG、可读 C99 发射器。语义（符号/类型/常量/泛型/降级）仍留在
`parse.c6` 的语义层，不进 AST。两个消费者（`stdub`、`c6c99`）共用同一份语法，语法缺口只修
一遍。

- **`std/analysis/ast.c6`**：完整 c6 语法 AST。节点全部从调用方给的 `Arena` 上 bump 出来
  （不调 malloc、不含托管引用，`Arena` 一 reset 整棵树一起作废）；`unit_add_decl`/
  `block_add`/`call_add_arg` 靠 `*_tail` 尾指针做到 O(1) 追加；`AstBuilder` 是纯值（Arena
  指针 + 当前位置 + oom 标志）；`ast_dump` 先量长度再写，放不下返回 -1 且一个字节都不落，
  同一输入两次 dump 逐字节相同（golden 测试可比）。
- **`std/analysis/pp.c6`**：c6 预处理器与宏展开器——对象/函数宏、参数替换、`#` 字符串化、
  `##` 拼接、`__LINE__`/`__FILE__`、隐藏集防自展开、`#include` 与按文件 id 记账的
  `#pragma once`、`#if`/`#ifdef`/`#ifndef`/`#elif`/`#else`/`#endif` 条件编译、c6 角色宏
  （`expr`/`stmt`/`ident`/`type`，grammar §6）。输出「展开后的文本 + `PpMap` 位置映射」，
  报告行列能二分查回原始文件；两阶段都不调 malloc，对象一律走调用方 Arena。
- **`std/analysis/cfg.c6`**：语句级精确 CFG——基本块与真实边都建出来（`switch` 穿透、
  `goto`/label、`break`/`continue`、`return`、无限循环之后的不可达块），`defer`/`errdefer`
  的正常/错误/早退清理边与 `try`/`catch`/`err` 路径按边驱动，数据流不再靠按源码顺序猜
  控制流。
- **`std/analysis/emitc.c6`**：AST → 人类可读 C99 的发射器。保留源码标识符，发真 C 类型/
  结构体/控制流/C 初始化器（不再是旧 `--emit-c` 的 `R(i)`/`FR[]`/`D[i]` 字节数组），表达式
  按优先级最小加括号；运行时按 `emitc_runtime_flags` 位掩码（1=slice / 2=err / 4=fstr）只发
  实际用到的 helper，`inline` 模式发 `static inline`，`shared` 模式发 `#include "c6rt.h"`
  并由 CLI 另落 `c6rt.h`/`c6rt.c`；做不到的构造显式 `em_todo` 报错，不输出语义错误的 C。
- **`std/analysis/parse.c6` 改走完整 AST**：先由 `ast.c6` 建语法树再叠语义视图，语法只有一份
  事实来源；对外仍保留 `Program`/`Func`/`Sym`/`Node` 兼容视图，`ub` 与 `stdub` 的接口不变。
  迁移记录见 `docs/design/ub-ast-migration.md`（迁移当时 `parse.c6` 自测 58 个测试块、
  `ub.c6` 98 个全绿）。
- 设计见 `docs/design/c6-ast-c99-design.md`。代表性提交 `5493a09`、`83137af`、`c470018`、
  `fa2a5c0`、`812cb0f`。

### c6 → AST → 可读 C99 后端（`c6c99`）

- 新增独立工具 `examples/c6c99.c6`（CMake target `c6c99`，二进制约定 `c6c/build/c6c99`，由
  c6c 自己编出来）：`--emit-c99`（默认逐文件，一个源文件一个 `.c`）、`--single-c`/
  `--emit-c99-single`（合并单文件）、`-o FILE|DIR`、`-I DIR`、`--line-markers`、
  `--c99-runtime=shared|inline|none`、`--no-bounds`（关切片下标/区间边界检查 helper）、
  `--dump-ast`、`--check`（只解析不发射）。所有输入先解析、发射到内存，任一失败就一个输出
  都不落盘；退出码 0 成功 / 1 解析或发射错误 / 2 用法错误，不产 `.o`。
- 逐文件输出按 `module` 声明映射路径：带 `module a.b;` → `<out>/a/b.c`；无 `module` 保留
  输入相对路径；绝对路径或越出 cwd 的输入退化成 `<out>/<basename>.c`；`-o` 指向不存在的
  目录时 `mkdir -p` 建出来。
- `c6c --emit-c99` 是**转交入口**（`c6c/src/main.c6`）：`fork`/`execvp` 原样转交，查找顺序
  `C6_C99`（设了只用它）→ `<c6c 同目录>/c6c99` → `build/c6c99` → PATH 上的 `c6c99`，退出码
  透传、找不到报错退出 2。旧 `--emit-c`/`--emit-ctu` 的行为与产物一字节没动，自举 fixpoint
  不受影响；`cmake --install` 把 `c6c99` 与 c6c 装到同一目录，装完即可用。
- 新门禁：`c99cli`（`c6c/tests/c99-cli.sh`，36 项：路径映射 / `-o` 规则 / 严格
  `cc -std=c99 -pedantic -Wall -Wextra -Werror` 编译并跑 / `--dump-ast` / `--check`），进
  `fast` 与 `check-all-c6c`；`c99perf`（`c6c/tests/c99-perf.sh` + `c6c/bench/c99perf.py`，
  阈值 `c6c/bench/c99-thresholds.json`：`run_ratio_max=1.5`、`min_abs_ms=5`、`cc_ms_max=2000`、
  `emit_ms_max=1000`、`emit_rss_mb_max=256`、`size_ratio_max=8`、`perfile_size_ratio_max=8`、
  `forbidden_hits_max=0`、`strict_warnings_max=0`）只进 `check-all-perf` / CTest `perf`
  标签——共享 runner 抖动大，不进交付门禁。实测基线：单文件 `run_ratio` 0.05–0.33、
  `emit_ms` 1.6–4.8、`cc_ms` 40–86、`size_ratio` 1.59–4.03、告警 0、旧形态标记（`R(`、
  `FR[`、`__c99_`、`__asm__`、`D[`）命中 0；逐文件 `size_ratio` 1.40–3.88，全部 PASS。
- 口径与限制写进 `docs/reference/c99-backend.md`「新 C99 后端」一节，设计见
  `docs/design/c6-ast-c99-design.md`。代表性提交 `366157c`、`5ef52e9`。

### c6c 内置 UB 检查（`stdub`）补完：默认构建就带，27 类检查

- **开箱可用**：`cmake/C6CCheck.cmake` 把 `examples/stdub.c6` + `std/analysis/{lex,parse,
  pp,cfg,ub}.c6`（`ast.c6` 存在时一并）+ 依赖的 `std/core/{mem,types}.c6`、
  `std/text/str.c6`、`std/os/{fs,walk,path}.c6` 用刚编好的 c6c 编成 `c6c/build/stdub`，
  target 带 `ALL`——默认构建就出；`cmake --install` 再把 `stdub` 装到 c6c 同目录。于是
  `c6c --ub` 的查找顺序 `C6_STDUB` → `./build/stdub` → `./stdub` → `<c6c 同目录>/stdub`
  在装好的树上直接命中，不再依赖外部工具或手工设环境变量。
- **只有一套规则**：`--ub`/`-fub` 只做 `fork`/`exec` 转交，`c6c/src` 里没有第二份 UB 检查
  实现；早期调研稿 `docs/design/c6c-ub-check-design.md` 里「在 c6c 内嵌一套最小检查」那条路
  **未采用**（两套规则必然漂移，文档头部已标注）。命令行契约不变：不编译、不落 `.o`、目录
  递归、退出码 0/1/2、`-q`/`-W`/`-S`/`-n`、`/// c6ub-ignore [UB-XXX]` 与 `/// c6ub-proven`。
- **检查面 27 类**：`std/analysis/ub.c6` 的 `enum UbCheck` 与 `docs/ubcheck.md` §3 一致，共
  27 类——除零、`INT_MIN` 除法、有符号溢出、坏移位、数组越界、空指针解引用、释放后使用、
  双重释放、局部逃逸、堆未初始化读、VLA 长度、重叠拷贝、空指针实参、free 非堆指针、数据
  竞争，加上这一版补的 `UB-ALIGN`（未对齐访问）、`UB-STRICTALIAS`、`UB-PTRARITH`、
  `UB-PTRCMP`、`UB-NULLCALL`、`UB-CALLTYPE`、`UB-DANGLE`、`UB-UNINIT-STACK`、`UB-RODATA`、
  `UB-NORETURN`、`UB-UNSEQ` 与审计兜底的 `UB-UNAUDITED`。每条发现都给中文标题 + 可直接粘贴
  的 `Fix.text`/`Fix.code`，两档置信度（一定 / 可能）；`-S` 下证不出安全的访问逐条进
  `UB-UNAUDITED`，没有「静默跳过」。
- **分析深度**：跨过程升级到完整 L1 摘要（调用图 + 上下文敏感摘要 + Tarjan SCC 迭代到
  不动点，环上函数标 `partial`），去掉「深度 3 / 单次 200 展开 / ≤48 条语句 / 递归立刻停」
  四条硬限制；数据流走 `cfg.c6` 的精确 CFG（switch 穿透、`goto`/label、无限循环后的不可达
  块、defer 清理边，分支汇合按一定/可能定档）。新增点集别名（字段敏感 + 流敏感，认
  `q = p+1`、`s.f`/`p->f`、`a[i]`、`**pp`、强转与参数/返回值链）、符号化堆大小 + 区间
  （`malloc(n)` 后 `p[n]`、`malloc(4*n)`、`for (i<n)` 分一定/可能/未审计三档）、`realloc`
  后旧指针及其全部别名进 `VS_REALLOC` 失效（失败分支保留旧块有效）。
- **预处理接入**：宏、`#include`、条件编译与角色宏生成的代码也在视野内，报告位置经 `pp.c6`
  的映射表回原始文件行列。消除误报时顺带修掉几处真 bug：短路右式的非空前提（`!p || p->f`
  链）、`free(s.p)` 该作用在字段而非整个 `s`、`T *a[N] = {0}` 与结构体零初始化不再被当成空
  指针、`chk_ro_arg` 打印函数名用错格式导致 `strcpy`/`memcpy` 目的地为指针变量时 SIGSEGV
  （rc=139）。
- **新门禁**：`ubcli`（`c6c/tests/ub-check.sh`，走随 c6c 构建的 stdub，实测通过 8 / 失败
  0）、`ubcli-complete`（`c6c/tests/ub-complete.sh`，27 类正/负例 + 按编号抑制 + 退出码 +
  目录递归 + 与直跑 stdub 对照，实测通过 56 / 失败 0，原 45 项）、`ubpp`（`tests/ub-pp.sh`，
  宏/`#include`/条件编译/角色宏 + 位置映射，实测通过 19 / 失败 0），三条都进 `fast` 与
  `check-all-c6c`。`std/analysis/ub.c6` 自带 `-test` 从 35 个测试块长到 **153 test(s),
  0 failure(s)**；`./c6c/build/stdub -W std` 全量扫标准库 **0 条发现、0 预处理/解析错误**，
  耗时约 1 分 56 秒（目标 <150 秒，每阶段实测记在 `docs/design/ub-complete-design.md`
  §10）。演示样例保持 9 条（一定 8、可能 1）、退出码 1。
- 代表性提交 `2b38f8f`、`4d0364f`、`929a211`、`3188c27`、`5ad9241`、`e48485b`、`f9eaa7d`、
  `2ef3e0c`、`548bdad`、`339f4b6`、`8e2a4a4`。

### C99 后端语言面扩展

- **第一段（切片 / foreach / 方法，共享 `c6rt`）**：切片 `T[]` 落成
  `struct c6_slice_<T> { T *data; size_t len; }`，数组与取址表达式按需隐式退化；`s[i]` 发
  边界检查、`s[lo:hi]` 走区间 helper（`--no-bounds` 关掉）；`foreach` 支持数组/切片/区间，
  可要隐藏下标或上下界；规范形态方法 `x.m()`/`p->m()` mangle 成 `T_m`。运行时按位掩码
  （slice/err/fstr）只发用到的 helper，`shared` 模式所有 TU 共享一份 `c6rt.h`/`c6rt.c`，
  不再每个 `.c` 内联一份。
- **第二段**：元组（`struct c6_tuple_<tag>` + 字面量/解构/常量下标）、`defer`/`errdefer`
  块尾 LIFO 清理（早退/`return`/`break`/`continue`/`goto` 都过清理链，`errdefer` 只在错误
  路径跑，清理体里的 `iserr()`/`err()` 折成当前路径）、`T!error` + `try`/`catch`/`err()`/
  `iserr()`（线程局部错误槽）、f-string 与 `@f".."`（`c6_fmt_*` helper 逐 part 求值，支持
  宽度/对齐/精度/进制）、泛型单态化 `struct Vec@T` → `Vec_int`/`Vec_char`（按需实例化
  去重，撞名加 `_gN`）。
- **接口与闭包**：`interface I` 落成两指针胖指针 `{ void *obj; const struct I_vt *vt; }`，
  按实际用到的（接口, 结构体）对生成 `static const struct I_vt c6_vt_<I>_<S>` 与
  `static inline` 包装方法，转换点覆盖变量初始化/赋值/实参/`return`/`(I)c`/`&c`，方法调用
  降成 `((s).vt->m)((s).obj, ...)`，接口方法可返回 `T!error`；`closure RET(params)` 映射成
  单指针 `void *`：env 结构体 + 堆拷贝 + 隐藏 env 首参，支持标量/结构体/切片捕获与函数
  指针→闭包跳板；变参/可失败/托管捕获/嵌套/超过 16 个捕获等未落地形态显式 `em_todo` 报错
  并计入 `emitc_errors`（退出 1），不输出语义错误的 C。
- **任务帧 `async`**：C99 侧把 async 函数体发成状态机任务块——帧区在任务块里、由运行时经
  `p1` 传入（不能用宿主栈帧），入口按 x64 同一张槽表落 `task`/`frame`/`resume`，
  `resume != 0` 直接 `goto` 体尾的恢复分发标签（标签号 `f->async_dispatch`），任务 ABI
  符号（`__c6_co_new2`/`launch2`/`gate2`/`suspend`/`finish`/`await2`/`io_wait`/`rev`/
  `wait`/`destroy`/`run`）在 C99 输出里声明成 weak、先发的运行库垫片由后定义覆盖。0.7.0 时
  `tests/*.c6` 的 `async`/`await`/`spawn` 用例在 C99 构建口径下编不过，这条把口子放开。
- 回归：`c99ext`（`c6c/tests/c99-ext.sh`，25 项三向差分：native vs 单文件 vs 逐文件，覆盖
  `slice`/`foreach`/`methods`/`tuple`/`defer`/`err`·`try`·`catch`/`fstr`/`gen`/`iface`/
  `closure`），进 `fast` 与 `check-all-c6c`；`c99perf` 另加 `tuple`/`defer`/`iface`/
  `closure` bench 语料。代表性提交 `1dfb301`、`bd5f112`、`4cf0e29`、`7099dcb`。

### 新后端（AST → 可读 C99）追平旧 IR 后端：移植四刀与三批修复

**本节所有数字都是 monitor 在自己树上按 CI 口径实测的（`dash` 跑 `c6c/tests/*.sh`），
且默认后端仍是旧 IR 后端**——新后端目前经 `c6c99` / `c6c --emit-c99` /
`C6_EMIT_BACKEND=ast` 使用，切换与删除另排阶段 F，本节是它的前置账。

- **B1 移植四刀：`std/analysis/*` 进 c6c 单 TU**。`lex.c6`、`ast.c6`+`cfg.c6`、`pp.c6`、
  `parse.c6` 四个模块已搬进 c6c 自身的编译单元（桥文件 `c6c/src/{stdlex,stdast,stdpp,stdparse}.c6`，
  配方是 std 侧「双口径」+ c6c 侧桥 + 移植期脚手架）。取证在**无 tcc 的 `C6_ENABLE_TCC=OFF` 树**上做：
  stage0 由 `/usr/bin/cc` 编出（1,617,552 B，`nm -u` 无 libtcc、`ldd` 无 tcc），该二进制的
  `--pp-dump` / `--parse-dump` 是**真进程内**（`execve=1`、`clone=fork=vfork=0`；
  `--parse-dump std/analysis/parse.c6` 输出 5,988 行）。`--*-dump` 四个都是移植期脚手架，
  第五刀（`emitc.c6`）搬完后随 `c6c99`、`--emit-c99`、`C6_C99` 一并摘除。
- **横切批次 9：名字空间与 test 块**（此前 c6 语料在新后端上「行为一致」只有 1 条，根因就是这两件）。
  模块前缀（`aa/util.c6` 的 `shared_name` → `aa__util__shared_name`）解决多 TU 链接期
  `multiple definition`；跨 TU `extern` 原型/类型表；`AD_TEST` 现在真发 `c6test_N` 与 runner
  （产物入口是 `int32_t main(`，`test-block.c6` 14 个、`interface.c6` 22 个 test 函数），
  逐文件模式 + `-test` 在无 test 块时显式 rc=2、不静默发没有 runner 的产物。
  实测覆盖面：带 `-test` 有 **8 份**语料能链能跑且 PASS/FAIL 判定与 native 一致（此前 **0**）。
- **两条「静默错值」危险类清零**（这是比语法缺口更硬的账——产物编得过、跑得出，但值是错的）：
  `complex` 复数目标类型被磨平（改按拼写发 `long double _Complex`）、`is_constexpr` 的 ICE 三目
  折叠丢掉空指针常量的类型合成。三向实测 native / 新后端 / 旧后端 = `complex` **0/0/0**、
  `is_constexpr` **42/42/42**。
- **批次 11：用户 `__asm__` 发射**。新后端把 asm 语句**原文逐字节透传**进产物（模板串/约束串/
  操作数表达式/相邻字符串拼接都不重写），只把 `asm`/`volatile` 归一成 `__asm__`/`__volatile__`
  以过 `cc -std=c99 -pedantic`；保不住原文的场景**退回 `em_todo` 显式失败**。凭据是机器码而不是
  stdout（那两条语料的 asm 不参与输出）：ast 产物 objdump 得 `0f 01 3f invlpg (%rdi)`，
  字节扫描 `0F 01`+reg=/7 命中 native 1 处、新产物 2 处。
- **顺带审出旧后端的一处静默丢弃**（`docs/design/c99-parity-baseline.md` §尺子可信度限定）：
  旧 IR 后端 `c6c/src/c99.c6:695` 的 `case IR_COMMENT:` 分支**把用户 `__asm__` 整段丢弃**、
  且不报错——`invlpg` 旧产物里 `__asm__` 恒 13 处全是运行库跳板、用户 asm 0 处，因此它在
  「只比 stdout + rc」的尺子上照样全绿。同时更正一处早先写错的账：旧后端**能**发射并跑对
  `async` 任务体。⚠ **这笔账的引用文件我原先写错了**：`examples/stdasync.c6` 里
  **根本没有 `async` 关键字**（grep 只命中注释，它 import 的是 `std.core.task`、走 task API），
  它的「旧产物 2,012,665 B、与 native stdout 逐字节相同『25 check(s), 0 failure(s)』」只能算
  **task API 示例能编能跑**的凭据。真凭据是 `tests/async.c6`（`async int add(int a,int b)` 语法）：
  旧后端 `-I . --emit-c` **rc=0、1,458,836 B、产物 `__c6_co_` 命中 421 处**（native 侧 rc=0 跑通）；
  新后端 `c6c99 --emit-c99 --single-c` **rc=1 显式失败**，
  报 `未支持构造: AE_AWAIT` ×9 与 `未支持构造: async function` ×11
  ⇒ 属「旧后端已做对、新后端还没做」的响亮缺口（归批次 6），不是静默。
  结论仍是：「一致 103 / 不一致 0」只能读作可观测输出不分裂，
  **不能**读作语义正确。

尺子账（新后端 `C6_EMIT_BACKEND=ast`，**可比集 107** = 113 条语料 − `native-only.txt` 5 条
内联汇编豁免 − 1 条 compile-only；`tls_atomic` 的豁免行随批次 16 已摘，见下）：
`94 / 9 / 1` → **`104 / 0 / 1`** →（补语料批 `8015466` 加 3 份区间 case 语料）**`107 / 0 / 1`**，
**与旧后端在同一把尺子上完全齐平**（旧后端同尺 **107 / 0 / 1**，`不一致` 全程为 0）。
批次 **C-C（`__attribute__((cleanup(fn)))`）**是最后一条：`AstDecl` 加 `cleanup` 槽、
`ps_skip_attrs_ex` 由「认得却直接 `ps_err`」改成回填（`quiet>0` 时不填，免得污染 for-init 的
属性前置探测）、`EmClean` 加 `fn/var/kind` 让 `em_run_cleanups_range` 能发 `fn(&var);`，
**for-init 只在真有 cleanup 时合成块**。凭据不是尺子分而是行为 oracle：
`cleanup_attr.c` 的 stdout md5 **`a7b090a7bb23048e753d819fcd7514ab`**，
gcc 原生 / c6c native / 新后端产物**三方逐字节相同**（说明符属性作用到每个声明符、
for-init 的 `continue` 不清 / `break` 清、`continue` 目标是外层循环而 switch 层与循环体层的
cleanup 都要跑，三个坑全对）；我另外自补了两条语料未覆盖的形状——
**cleanup 作用域内提前 `return`** 与 **`goto` 跨 cleanup 作用域跳出**——也是三方逐字节相同。
**零变化红线**：109 份**不含 cleanup** 的既有语料产物改前/改后**逐字节全等 109/109**。
**危险类（静默给错值）已清零**：批次 15 让 `case X ... Y:` 区间在发射期展开成
共用 body 的一串 `case` 标号（跨度 >256、非常量界、`hi < lo`、以及**同一 switch 内区间重叠**
一律显式 `em_todo` —— 重叠若各自展开会发出重复标号，宿主 `cc` 直接
`error: duplicate case value`，那就是产出非法 C）。改前是三方里唯一错值的一条：
native/旧后端 `range 100 100 100 0 0 100` vs 新后端 `range 100 0 0 0 0 0`（`rc=0` 无诊断）。
根因**不在 parse**（`parse.c6` 早已把上界存进 `AS_CASE.expr2`），而在发射层只读 `expr`、
且 `ast.c6` 的 dumper 也只打 `expr` —— 取证脚手架本身骗了我一次，dumper 已一并补上。
另有三条「`rc=0` 零诊断的坏产物」已实测入账：`goto *ptr` 发成未定义标号 `goto _;`、
单层 `fn` 字面量把 closure 环境地址当函数指针（产物编得过、跑 `rc=139` 段错误）、
两处 parse 期精确诊断被降级成发射层 todo。
**批次 F-0（`90525a7`）已把这三条止成响亮失败**（`goto *ptr` 从 `rc=0 有产物` 变
`rc=1 + file:line:col + 不写产物`；`fn` 字面量新增
`closure assigned to plain function pointer (ABI not wired)` 覆盖 decl-init / 赋值 / 有原型实参 /
**无原型实参**（`qsort` 这类）/ return / cast / 初始化表逐成员六个位点；
parse 侧恢复 `an iterator yields only a value…` 与 `variable 'cs' must be initialized` 两条原文）。
⚠ 但「初始化表逐成员」那条**当时漏了一个形状**：标量成员上带冗余花括号组
（`struct Ops ops = { { <字面量> } };`）仍走 `emit rc=0 落盘`，产物严格口径报两条错
（`braces around scalar initializer`、`ISO C forbids initialization between function pointer and 'void *'`）、
按行为尺编过后 **run `rc=139` 段错误**——这是批次 F-1 复证时抓到的，也是我当时工单里写错的前提。
止血**刻意不接 ABI**；我原先以为真修是「把 `c6_fnwrap_*` 跳板接进调用点」，**F-1 证明那个方向是错的**——
**同族那两处也已止血**（批次 F-0b/F-0c，`891a4e2`）：`static __thread int *p = &g;`
（取另一个 TLS 量的地址作初值）新后端从「emit rc=0 发非法 C」改成
**rc=1 + `thread-local static initializer is not a link-time constant` + 不落盘**
（孪生形状 `__thread char buf[16]="abc"`、`__thread int *q = &gg`（gg 非 TLS）、
`static __thread int v = 5` 全部未误伤，仍 rc=0 且跑出 `abc 7 5`）；直接调用字面量 `int(int x){…}(41)` 产物发成 `c6_clos_new(…)(41)`、宿主报
`called object is not a function`（native 与旧后端都能跑出 42），现改成
**rc=1 + `direct call of a function literal (closure ABI not wired)`**（止血层次是 `AE_CALL`
的 callee 闸）。
**批次 F-1（`36c766f`）把这条路真接通了**，而且**不是**接跳板：不捕获的 `fn` 字面量直接发成
签名完全一致的普通 C 函数 `c6_fnp_N`（**没有 `void *c6_env` 隐藏首参、没有 env 结构体、没有 thunk、
没有静态槽存 env**），站点取它的名字。放行的判据是**五条同时成立**：
① `ncap == 0`（沿字面量体对每个 `AE_IDENT` 与局部作用域表比对出的**自由变量清单**，不是近似）
② `sn_drop == 0`（作用域丢过名字就不据此判「不捕获」）
③ 站点是普通 C 函数指针且 `em_fnsig_same()` **逐项**相同——底层逐层比
`const/volatile/restrict/atomic`（**不能用 `em_type_same`，它整条不看限定符**）
④ **看不到原型就不猜**（`qsort`、就地调用）：按字面量自己声明的签名发，让宿主拿 `<stdlib.h>`
真原型去查，签名写错宿主当场报错
⑤ 无变元/可失败/嵌套/托管捕获/超容量，落在闭包位点则 `taint=1` 作废整条判定。
实测 `lit=42`、`arg=12`、`op=5`、`qsort` 的 `1 2 3 4 5 6`、就地调用 `42` 五条**都跑到与 native
逐字节相同的输出，且宿主严格口径 0 告警**；带捕获的两条反例**仍然 rc=1 不落盘**。
`em_todo` 位点一个没拆（106→106），只是前面加了「能不能真发」的判定。
**还带上一处 C-C 遗留**：控制流已被 `continue`/`break`/`return`/`goto` 终结时，
块尾 cleanup 会**重发一遍**留下不可达死代码（并让宿主严格口径报
`this statement may fall through`）——改法是 `EmitC.flow_dead` 标志，
`em_pop_scope` 见终结态跳过清理发射但仍回退计数；
修好 `cleanup_attr` 的严格口径由红转绿（行为 md5 不变）。
**批次 IMPORT（`8360b33`）接通了多模块**——此前新后端对 `import` **一个字节都不产**
（`AD_IMPORT` 直接 `return`、`parse.c6` 不解析文件），驱动层也不补闭包。改法分两半：
驱动层沿 `import` 做 **DFS 后序补齐单元闭包**（环靠「先记账再递归」+ 上界兜底，
文件 IO 留在驱动层，没有往 `std/analysis` 塞——那层六文件 `fopen` 全 0 是设计边界），
发射层把 `em_program_all` 三条共享定义趟**复位 owner**（`cur_unit` 赋值点 3→6）。
第二处是**静默给错值**那类：`cur_unit` 停在最后扫到的 unit 上，会让所有 unit 的**定义**
按那个 unit 的模块名前缀发、**引用**按真 owner 前缀发 ⇒ 定义与引用两套名；
**单 unit 语料下这条恒等**，所以 104 条尺子一条都照不到它。
实测：人造两模块**三种命令行顺序都 0 error 0 warning**（只过一种不算证），
`std/container/bag.c6` 的 `unknown type name` **18→0**、产物里 `Str` **0→114**，
`core/mem`、`container/heap`、`encoding/base64`、`core/err` 的 unknown 全归 0。
**批次 补语料（`8015466`）把上面两条通路写进了门禁**：尺子分母 104→**107**
（新增 3 份区间 case 语料，两把尺子仍 `不一致 0`）、`tests/unit/cases` 新增 **14 份闭包形状 `.c6`**
（含「结构体标量成员冗余花括号」——F-0 曾漏掉的形状；每份都自断言，因为 `run.sh` 只比退出码）、
`c99-ext` 侧新增八条 `text_pin`，正向钉产物必须是普通 C 函数降形
（`static int32_t c6_fnp_0(int32_t v)`、`= c6_fnp_0;`）、反向钉**不许出现闭包环境**
（`!:c6_clos_new(sizeof`、`!:struct c6_cenv_`）——**这是 F-1 那条通路此前唯一的缺口：门禁零覆盖**。
CLI 侧 `report_parse_errors` 不再把解析诊断折叠成「解析器没认出这个构造」，
改成透传 `ps_err` 原文（`file:line:col: error: <原文>`）——
原先像 `'__thread'/'_Thread_local' 不能修饰结构体/联合体成员` 这种只能在
`--parse-dump` 里看见的用户级诊断，现在终端就能读。
C 语料普查：**发射 113 / 113**、严格零告警 **87**（本轮起点 73 / 55 → C-B 后 108/83 →
批次 16 后 109/84 → C-C 后 110/84 → F-0b/F-0c 后 110/85 → **补语料后 113/87**；严格红名单由 26 份缩到 25 份——
`cleanup_attr` 那份卡在发射层把 `continue` 之后的块尾清理重发一遍（不可达死代码），
宿主因此报 `this statement may fall through`；F-0c 用 `EmitC.flow_dead` 修掉后转绿，
而它的行为 md5 一字未变（**改的是产物形状，不是语义**）。
余下 26 份红：21 份是语料自身的账（GNU 拼写 / 初始化写法 / 语料语义），
4 份带新后端独有告警，**第 26 份是补语料批新收的 `case_range_fallthrough`**——
它的产物**行为完全正确**（我实测跑出 `fall 3 2 -1`、rc=0，与 native/旧后端同值），
严格侧只报 2 条 `-Werror=implicit-fallthrough`（区间展成 `case 1/2/3:` 之后没打跌落标记注释），
⇒ 与另外 4 份同归「严格口径告警 / fallthrough 注释发射」批。
严格口径的唯一权威命令是 `gcc -std=c99 -O2 -pedantic -Wall -Wextra -Werror -c`，
去掉 `-O2` 会变 82/106，差额恰好 `sym_sub_const` 的 `-Warray-bounds`）。
批次 **C-A（packed / `_Alignas` 镜像 + `__alignof__`）**已合入：属性原先只活在 `parse.c6`
的私有 side table，发射层看不见 ⇒ 结构体尺寸静默算错（`min1` 用例 `8/16/16/8`，
修后 `5/14/7/5` 与 native 一致）。发射拼写统一走 `__alignof__`/`__thread`
（宿主口径 `cc -std=c99 -pedantic` 拒 `_Alignof`/`_Thread_local`/`_Atomic`，实测过）。
批次 **C-B（C11 `_Generic` / `__builtin_choose_expr`）**也已合入：这两类构造原先在 parse
就被 `ps_skip_parens` 跳过 → 发射层报 `AE_UNKNOWN` 显式失败；现在发射层三段式
（`em_lvalue_conv` 先做左值转换 → `em_generic_ctrl` 现推控制表达式形状 →
`em_generic_pick` 只发选中那支，`em_ge_walk` 兜住被丢弃支引用到的符号），
**产物里不留任何 `_Generic` 外壳**（`cc -std=c99 -pedantic` 会判
「ISO C99 does not support '_Generic'」）。本批退回过一轮：v1 把「显式失败」换成了
「静默选错支」（根因是 `em_expr_type` 对 `AE_UNARY` 透明，`&a` 被拿成 `int`），
v2 把取址排在它之前修好。遗留：typedef 歧义改成显式 `ambiguous _Generic association`
（与 gcc 拒编同向），但**限定符并集**、**匿名聚合判匹配**、**嵌套 `_Generic`** 未做，
已记在 `docs/design/c99-emitc-parity.md` 批次 13 的落地记录。
批次 **16（E-1 `__thread`）**已合入（`7abd858`）：`AST_DF_THREAD_LOCAL` 这个位原先**全仓 0 写点**
——`emitc` 里那条 `em_todo("thread-local")` 是**死路**（parse 从不置位）。本批在 `parse.c6`
的说明符循环认 `__thread`/`_Thread_local` 并置位、拒绝把它写到结构体成员上（C11 6.7.1p2），
发射侧按宿主口径发 **`__thread`（不是 `_Thread_local`**，后者在
`cc -std=c99 -pedantic -Werror` 下被 gcc 直接拒），位置在**存储类之后、类型之前**，
函数内裸 TLS 补 `static`、需要时拆成「声明 + 紧跟一条赋值」，`em_extern_var` 一并带限定符。
**一笔必须写清的反向账**：`c6c/tests/c/tls_atomic.c` 三向（native / 旧后端产物 / 新后端产物）
`run rc` 都是 33、stdout 逐字节相同，**但旧后端产物里 `grep -c '__thread'` = 0**、
TLS 变量声明一条不剩（只剩普通数据槽）——旧后端当年不是「做不到」，是**丢得干净**，
靠单线程用例恰好同 rc 过尺。⇒ 「删除旧后端后只有 native 支持 TLS」这个旧结论**作废**，
`native-only.txt` 里 `tls_atomic` 的豁免行随之摘掉（`fec5cb3`，6 条→5 条，可比集 103→104）。
**已知损失（明写，别拿普查的绿盖过去）**：`_Atomic` 只在 parse 落 `AST_TF_ATOMIC` 位，
发射侧 `em_quals` 按 C99 **丢弃该限定符**（不发 `volatile` 假装），`_Atomic(T)` 括号形式仍显式失败
⇒ **多线程原子语义在产物里是丢掉的**，归另开的 C11 原子批。
**严格口径那 25 份不过的账已盘完**：其中 **21 份是语料自身的账**（GNU 拼写 6、初始化写法 4、
语料语义 11，拿宿主 gcc 直接编原语料同尺复证），只有 4 份带新后端独有告警
（丢 `/* fallthrough */` 注释、typeof 看穿后 unused-variable、匿名聚合成员不穿透、
pp 展开宏使告警可见）；**因此本版 `c99-out-of-scope.txt` 生效行仍是 0 条**——
「旧后端同口径也过不了」这条判据在严格口径下不携带信息（旧后端产物是寄存器转写，
110 份**无一**过严格编译，bits.c 一份就 728 条告警），只能用在行为尺子口径上。
**性能账已修一处、留一处**：`parse` 的符号表/类型缓存/宏名查表由链表线扫改为分桶索引后，
单 TU 每行成本 **6.36× → 0.95×**（B7041 从 9,107 ms 降到 1,123 ms；441→14,081 行
每行耗时平坦在 0.163–0.168 ms，无超线性），凭据是 40 份 `--parse-dump` 逐字节 0 差异；
`emitc` 侧的逐声明去重回扫与 `EMITC_MAX_SYMS=320` 定长表（超限静默丢符号）另开单，
**不是**靠调阈值过去。
**构建图洞已补**（`ee240a4`）：宿主 `cc` 走文本 include（`c6c/src/c6c.c6` 的四个桥块
`#include ../../std/analysis/<x>.c6`，闭包实测 61 个 `.c6` = 56 个 `c6c/src` + 5 个 `std/analysis`），
而 CMake 原先只声明命令行上那一个源文件 ⇒ 改 `std/analysis` 不触发 `c6c` 重编，
自举 fixpoint 与 dump 对拍会「全绿但没测到改动」。补丁只往 `DEPENDS` 追加
（另补 `objcopy`/`ar` 的 `c6c/lib/rt.c6`、`stdub` 的 `std/core/err.c6`），
产物体逐字节不变。
门禁：`c99cli` **101 / 0**（新增 26 条回归防护，每条都做过「改坏→变红→还原」的反向验证）、
`c99ext` **25 / 0**、`c99suite` 150 条中**语言层 100%**（149 通过 / 超出口径 1）、`-L daily` **5/5**、
`std-ub`/`ubcli`/`c6c-lint` **3/3**、`-L c6c -LE perf` **7/7**、`-L regression -LE aux` **114/114**、
`selfhost` **`c6c2 == c6c3` 逐字节相同（4,230,024 字节）**、`C6_ENABLE_TCC=OFF` 那棵树
`-L c6c -LE perf` **99/99**（99 = 7 条门禁 + 92 条 `c6c-regression/*`，
条数随 configure 变，见 `docs/design/c99-stage-f-plan.md`）。

### 运行时与多线程：每线程状态 + 任务块复用

- **每线程运行时状态**：调度器、epoll fd、错误槽、`errno`、临时缓冲原先是进程级全局——一个
  worker 刚看到 `EAGAIN`，另一个已经把它改掉；一个 worker 会把别的 worker 的挂起任务当成
  自己的去恢复，帧和 epoll 事件全串。现在挂到 `%fs` 基址指向的每线程块上（块头 `C6Co2Tls`，
  `__c6_fsbase()` 汇编跳板取基址；调度器、epfd、每线程错误槽、`errno`、按需分配的临时缓冲
  `tmp[8]`），C99 libc-syscall 路径的 `errno` 由 `c6c_sys_calib()` 探出 glibc 偏移后按同一
  块读写，原子自旋标 `volatile` 防 `-O2` 把纯空转的读提到循环外（C99 后端丢了 volatile 的
  后果就是死循环）。多 worker 从此可用；wasm32 没有 `%fs`/`arch_prctl`，`c6c_co2_tls()`
  退化成一块静态 `C6Co2Tls`（单线程，同一份 `lib/rt.c6` 三个后端都能编）。
- **任务块复用**：`[C6Co][pad][task][pad][frame]` 一次分配，freelist 按 **best fit** 挑
  「恰好够用的最小块」（first fit 会让小任务抢走大任务的块，下一轮大任务又得 malloc），
  复用块的真实容量**单调不减**——memset 后恢复 `bsize`，否则这块被小任务用过之后大任务就
  再也认不出它，只能反复 malloc。
- **残余泄漏修复**：本运行时的 `free` 是 no-op，任务块不复用就是每任务泄漏；`__c6_co_destroy`
  现在连 wrapper env 一起回收。`await` 一个直接 async 调用产生的临时子任务也在 await 结束点
  自动 `__c6_co_destroy`（`parse_types.c6`、`parse_postfix.c6` 三处发射点），不必再手写。
- 代表性提交 `09b26aa`、`9e98233`、`5d1c88a`。

### c6c 稳健性修复

- **C99 逐 TU 编译（`-c --emit-c` 多 TU 并行）**：单 TU 路径把运行库一起展开，多 TU 一拆就
  三处塌：① 本 TU 引用但定义在别处的外部函数不发原型，gcc 报「函数未声明」——现在按出现
  顺序去重登记、收尾统一发 `uint64_t s_NAME(uint64_t, ...);`（prologue 已显式声明过的不重复
  发）；② 同一符号跨 TU/模块重复发射成重复定义——去重键从符号 id 改成**符号名**（实测加入
  第二个游戏 TU 时 `s_sat_i64_21` 出现 17 份同名定义，按 id 去重根本失效），C6 文件作用域
  `static` 落成 C 的 `static`（否则 43 个 TU 里的 `hex_is`/`unhex`/glibc 内联 helper 跨 TU
  同名相撞），模块化方法符号与每 TU 一份的跳板降成 `__attribute__((weak))`，「先发 weak、
  后定义覆盖先用」保证函数指针拿到的不是空壳；③ init/ctor/dtor 改按带名 section 收集
  （`__attribute__((used, section("c6c_data"/"c6c_ctors"/"c6c_dtors")))`），链接期再汇总，
  不依赖单 TU 顺序。顺带把 D 段按实际数据大小分配（原先写死 8 MiB，多 TU / 模块重复展开时
  白占地址空间）。
- **`.c6` 按路径只建一个 `SrcFile`**：文件 id 是 u16，`FILES.by_id`/`FILE_MOD`/`C6K_CLASS`
  三张表各按 8192 项开，此前每个 TU 都把 `#include` 的 `.c6` 重新展开一遍，多 TU 或 `check`
  时 token 量大、id 冲过 8192 就回绕，表现为「只写了一次的函数报假重定义」。现在同一个
  `.c6` 按路径缓存成单例；`module` 声明重复看到时按（名字, 偏移）判重放过。
- **test 块**：重复 import 带来的同名 test 块只登记一次；登记表 512 上限满了不再静默丢弃，
  改发 `pa_error("test 块太多（上限 512），无法登记：%s", ...)`——以前是 `-test` 少跑却显示
  全过。
- **模块缓存键计入运行库内容**：`pm.c6` 的缓存键哈希加上 `RT:` 段（`lib/rt.c6` 的内容哈希，
  读不到记 `<c6cache:missing>`），改运行库不再命中旧缓存产物；键里本就有 `C6C_VERSION`、
  release 标志、`-I`/`-F`/`-D`、源文件内容与依赖 `.iface` 的哈希。
- **别名登记表动态扩容**：短名→真名别名表（`ALIAS_CAP0` 256 起、翻倍 `alias_tab_grow`）与
  方法式短名→真名表（`meth_alias_tab_grow`）以前写死上限、超出即静默丢弃——跨 TU 的别名
  登记现在按需增长，桥不再丢。
- **`*T` → interface 转换补全**：变量初始化路径（`parse_init.c6`）与 `return` 路径
  （`parse_gen.c6` 按 `CUR_RET_TY` 判）都补上胖指针构造，不再只在实参处生效。
- **wasm32 只声明被引用的 vreg**：发射前先扫函数体，只有真被操作数引用的 vreg 才落 local
  并重映射编号（fail closed：引用未声明的 vreg 直接报错，不静默）；x64lang 语料里 `run()`
  声明的 local 从 **471,596**（body 21,706 B；早期快照 470,292）降到 **6,096**，`run()`
  471,596 → 1,147，超过 50,000 local 的函数 1 → 0，local 总数 854,152 → 340,210，而帧布局
  与地址一字节不动（只省掉从不引用的声明，`new WebAssembly.Module` 的 `local count too
  large` 从此消失）。同轮补上 wasm 静态 TLS 替身与 `c6c_sys_calib` 校准快照（`snap0`/`snap1`
  改 `= {0}`，满足「局部变量必须初始化」），wasm 侧才真能跑起来。测量与背景见
  `c6c/docs/wasm32-locals.md`。
- 代表性提交 `cd72f03`、`d20c026`、`063d2ce`、`93be675`、`a38b9c1`、`e4b3dd9`、`2a94a6f`。

### 文档

- 新增 `std/AGENTS.md`：标准库实现规范——新写或改 `std/` 代码该怎么落（目录与命名、Arena
  约定、测试块写法、性能与确定性要求），标准库改动先过这份再动手。
- 新增设计稿：`docs/design/c6-ast-c99-design.md`（新 AST 与可读 C99 后端的问题定义、方案、
  验收与实测）、`docs/design/ub-complete-design.md`（stdub 补完的 P3/P4/P5 逐段实测）、
  `docs/design/ub-ast-migration.md`（分析器迁到完整 AST 的过程）、
  `docs/design/c6c-ub-check-design.md`（`--ub` 内置检查的早期调研；最终改走 fork/exec 转交
  完整 stdub，其内嵌 MVP 方案未采用，文档头部已标注）。
- 手册更新：`docs/reference/c99-backend.md` 增「新 C99 后端（`c6c99`）」一节（CLI 与输出
  布局、指标口径、阈值表、回归口径），并区分新后端与旧 `--emit-c`；`docs/ubcheck.md` 改写
  到 27 类检查 + 预处理接入 + 回归一节；`c6c/README.md` 增 `--emit-c99` 行；
  `c6c/docs/wasm32-locals.md` 完整记录 wasm 局部数量治理（对照表、V8 上限、fail-closed
  取舍）。

### 发版前修掉的四条门禁红（补齐「两边落点」）

发版前在批次顶端跑完整门禁是红的，四处都属于同一类：**语言面只落在 c6c，tcc 形态没跟上**，
或跨模块依赖了不该依赖的私有件。逐条改成两边一致：

- **tcc 形态的接口转换接受 `*T`**。`tests/interface.c6` 的
  `static Shape shape_of(Circle *c) { return c; }` 与 `Shape s = &c;` 在 tcc 报
  `cannot convert 'struct Circle *' to 'struct Shape'`，一次红掉 `c6-selftest` /
  `c6-c99-selftest` / `c6-c99tcc-selftest` 三条 daily。按 c6c `store_conv()` 与返回路径的
  同一口径放宽到指针源（数组除外）：`*T` 时 `self` 直接用该指针值、不再取地址，
  否则存成 `T **`，一分派就跳野指针。
- **tcc 形态：`import` 不再覆盖导入方自己的宏**。tcc 把被导入模块的声明重放进导入方的宏
  环境，且重放发生在导入文件读完自己的 `#define` 之后——`std/text/str.c6` 的 `S()`
  （`char[:]` 版）静默顶掉 `std/analysis/ast.c6` 自己的 `S()`（`(Str)` 版），于是
  `run-errbase` 在 `std/analysis/ast.c6:3060` 报
  `cannot convert 'char[:]' to 'struct std__text__str__Str'`，`c6-errcheck` 红。改成
  「重放期间不替换重放前已有的宏定义」，与 c6c 的 `macro_snapshot`/`macro_restore` 同口径
  （取最小充分：不做完整的每 TU 清表，那会连带破坏 `std/core/err.c6` 的 `NO_DATA` 防御）。
- **`std/analysis/emitc.c6` 删掉被粘贴重复的 `em_esc_byte`**。一份形参 `unsigned char`、
  一份 `int`，两个编译器都拒绝该文件（`redefinition of 'em_esc_byte'`）。
- **`examples/stdub.c6` 不再跨模块调用 `std/analysis/ub.c6` 的 `static str_has`**。
  `import` 只重放声明、`static` 正文不重放，tcc 形态链接期报
  `unresolved reference to 'str_has'`，把 `-L regression` 的 `std-ub` 与 `-L aux` 的
  `ubcheck` 两条一起拖红。按 `std/AGENTS.md` 硬规则 12「只导出公开 API」改用
  `std.text.str` 的公开方法 `contains`，顺带把 `check_name.s.data` 换成带长度的
  `check_name.s`（不再依赖结尾 NUL）。

另有一处口径统一：`c6c/README.md` 与 `cmake/C6CCheck.cmake` 里残留的「16 类 UB 检查」改成
实际的 **27 类**（`std/analysis/ub.c6` 的 `enum UbCheck` 与 `docs/ubcheck.md` §3 早就是 27 类）。

### 验证

- 门禁口径：`ctest -L daily`；`ctest -L c6c -LE perf`（除既有自举 fixpoint、native / C99 /
  LLVM 三后端差分、tcc 语料 `tests1`·`tests2`·`c99suite`、`wasmcheck`、`unitcheck` 之外，
  本版新增 `ubcli` / `ubcli-complete` / `ubpp` / `c99cli` / `c99ext`）；`ctest -R '^c6c-lint$'`。
  性能门槛（`c99perf`、`bench-c6c`）只进 `check-all-perf` / CTest `perf` 标签——共享 runner
  抖动大，不进交付门禁。
- 本节撰写时（2026-12-16）在最终提交态上跑过一轮全链，逐项为：`build` rc=0、
  `ctest -L c6c -LE perf` **7/7**（`C6_ENABLE_TCC=OFF` 那棵树是 **99/99**，条数随 configure 变）、
  `ctest -L daily` **5/5**、`c6c-lint`/`std-ub`/`ubcli` **3/3**、`-L regression -LE aux` **114/114**、
  `-L aux -E bench-async` **4/4**、`check-install` 15 项 + `pkgcheck` 12 项、
  `c99cli` **139/0**、`c99ext` **25/0**、`c99suite` **149/0**（语言层全过、超出口径 1）、
  `selfhost` **`c6c2 == c6c3` 逐字节相同（4,243,680 字节）**、
  两把尺子 **旧后端 107/0/1 / 新后端 107/0/1（可比集 107 = 113 − 5 条 asm 豁免
  − 1 条 compile-only；两边完全齐平）**、
  C 语料普查 **发射 113/113、严格零告警 87**、
  `tests/unit/run.sh` **legacy 49/0/0 / ast 44/5/0**（固定 5 条红未变），
  `std-parity` smoke **PASS 220 / FAIL 0 / SKIP 4**。
  发版当天按最终 HEAD 重跑覆写这些数字。
- 两条**本地门禁的口径盲区**（本版靠人工补齐，尚未进 CI，见
  `docs/design/c99-stage-f-plan.md` §事故记录 5）：① `std-tests.sh` 逐模块是
  `-fsyntax-only`（**只编不跑**，从不执行 `test` 块），所以 native 运行期崩溃在
  `daily`/`regression`/两把尺子上**全绿也看不见**；② `std-parity.sh` 的口径是
  native 与 wasm **对拍**，native 自己崩/挂只要两侧一致就算过——脚本会打
  「native 自己就有失败块（对拍仍算过）」并列 `span(5)`/`geohash(1)`/`maidenhead(1)`/
  `mtl(1)`/`diff(1)`（均为既有账，本版未触碰、未加 skip）。
  本版发版阻断项 `std/data/pe.c6` 的 native SIGSEGV（`mk_pe` 越界写，见上）就是这么溜过来的。

细节见各条与设计稿（`docs/design/c6-ast-c99-design.md`、`docs/design/ub-complete-design.md`、
`docs/design/ub-ast-migration.md`、`docs/ubcheck.md`、`docs/reference/c99-backend.md`、
`c6c/docs/wasm32-locals.md`，以及新后端替换通道那一组的 `docs/design/c99-in-c6c-port-plan.md`、
`docs/design/c99-stage-f-plan.md`、`docs/design/c99-emitc-parity.md`、
`docs/design/c99-parity-baseline.md`、`docs/design/c99-legacy-removal.md`）；
逐条提交用 `git log v0.7.0..v0.8.0` 查（**规模数发版当天现算**：本节撰写时
`git rev-list --count v0.7.0..HEAD` = **178**、`git diff --shortstat v0.7.0..HEAD` =
119 文件 +63,335 −3,950；早先写死的「157 提交 / 117 文件 / +62,232 / −3,943」是
撰写后再没回刷的死数，实际一直在涨——别抄旧数）。

## 0.7.0 — 2026-12-07

### c6c 直出 wasm32：多一条不依赖外部工具链的产物

原来 c6c 想产 wasm 只能走 `--target=c99` 再交给 emcc/clang。这一版加了第五个后端
`src/wasm.c6`：直接把共享 IR 编成 wasm32 二进制，`--target=wasm32` 产出 `.c6wasm`
（c6os 的程序模块），全链路不需要 clang / LLVM / emcc。

- 产物契约：唯一导入 `linux.syscall(i64×8) -> i64`，导出 `_start: () -> i64` /
  `memory` / `__indirect_function_table`；内存 256 页起、上限 64 MiB；数据镜像的
  地址与 native 逐字节一致（省掉数据重定位），BSS 固定在预留区之后，堆从后端导出的
  `__heap_base` 起。
- 语言覆盖：整数/浮点/指针/结构体、全局与静态初始化、函数指针与闭包（表下标 +
  `call_indirect`）、变参（`printf` 家族，va_list 与 SysV 同语义）、`-test` 报告、
  GC、async 任务体（发成栈式状态机 + `br_table` 恢复）。
- 运行库：`lib/rt_wasm.c6` 给 7 个汇编跳板做纯 c6 替身、brk/mmap 自管、`open` 平移成
  `openat`；`lib/rt.c6` 只加 9 处 `__C6_WASM__` 分支，native 产物逐字节不变。
- 验证与门禁：node 宿主（合成 procfs / 目录 fd / poll / getrandom）+ runner；14 个手写
  用例与 trap 负例进 `wasmcheck`，并入 `fast`、`check-all-c6c` 与 CTest；std 里 397 个带
  `test "` 的模块对 native 全量对拍 PASS 351 / FAIL 0 / SKIP 46（白名单只收平台缺口与
  native 既有问题）；CI 新增独立并行 job `wasm32`（CTest + 直跑 + 「缺 node 必须红」负例
  + 52 秒的 std 对拍子集）。
- 已知边界：wasm 下 null 解引用不 trap（线性内存偏移 0 合法可访问，平台永久偏差）；
  `&&label`、`long double`、线程与 socket 不支持并如实报错；产物目前整份链入运行库
  （≈370 KB），可达性裁剪留到下一版。

### 动态库支持闭环：`.so` 的产出端与消费端

之前 `-shared` 只能出「不碰外部数据、也不被别人当输入」的共享库。这一版把
两头都接上：

- **产出端 GOT**：`-fPIC` 下取外部**数据**符号的地址不再发 `lea`，改发
  `R_X86_64_GOTPCREL`（`mov r64,[rip+disp32]`）；链接器把槽落成 `-shared`
  产物 `.rela.dyn` 里的 `R_X86_64_GLOB_DAT`，静态产物则链接期直接填绝对地址。
  `-fPIC` 的判据是「可抢占」：未定义外部符号 + 已定义的非 `static` 全局/函数；
  文件作用域 `static`、汇编符号、`.L*` 字面量仍是 `lea`。所以库自己读被
  可执行文件 COPY 走的数据时看到的是 COPY 之后那一份（与 GCC `-fPIC` 的
  interposition 语义一致；实测同一 fixture GCC 与 c6c 都退出 9，只给未定义
  符号走 GOT 的旧行为是 11——库读自己那份）。导出符号的 `.dynsym st_size`
  写真值，消费端 COPY 靠它划长度。
- **消费端**：`.so` 成为合法链接输入——`-L/-l` 只找到 `.so`（没有 `.a`）时
  走动态库，也可以直接写路径。链接器读输入的 `.dynsym`/`.dynstr`/`.dynamic`
  建库表：函数走 PLT（`R_X86_64_JUMP_SLOT`），数据走 COPY（长度取该库
  dynsym 的 `st_size`），`DT_NEEDED` 从单条泛化成数组并记 **SONAME**
  （不记路径）。有 `.so` 输入时自动打开动态链接；`-Wl,-soname=NAME` /
  `-Wl,-soname,NAME` 覆盖 `-shared` 的默认 SONAME；`.a` 与 `.so` 同名仍
  优先 `.a`；`-r` 遇 `.so`、`.so` 与源文件混给都如实报错。
- **兼容**：没有任何 `.so` 输入时，`.o` / 静态 ET_EXEC / `-Wl,--dynamic` /
  `-shared` 产物与改动前逐字节相同（`cmp` 全过），默认静态口径不变。
- 回归：`sharedcheck` 19 → **28**（`GOTPCREL` / `GLOB_DAT` / `extern int optind`
  的 `dlopen` / 导出 `st_size` / `-Wl,-soname`），新增 `sousecheck`（**14** 条：
  只有 `.so` 的 `-L/-l`、显式 `.so`、`NEEDED`+`JUMP_SLOT`+`COPY`、真跑退出码、
  SONAME 别名、`.a` 优先、混给/`-r` 边界），`libcheck` 19 → **20**。
- 文档：`c6c/README.md` 共享库一节改写并新增「把 `.so` 当链接输入」，
  `c6c/docs/todo.md` 第 310 轮，`c6c/docs/acceptance.md` 两行。

## 0.6.8 — 2026-12-06

### `defer` 体里读错误状态：`iserr()` / `err()`

不想为「失败才回滚」单独写一条 `errdefer` 时，现在可以在普通 `defer` 体里问同样的
问题：`iserr()` 判断这次出口是不是错误路径（判据与 `errdefer` 逐位一致），`err()`
给出正在传播的错误载荷 `err().id` / `err().msg`（形状与 `catch e` 的 `e` 相同，而且
**只读不清槽**——传播还在继续，后面的 `catch` 仍拿得到同一个错误）。两条都是清理体
专用的查询，写在别处报 C16。

- **c6c**：`err()` 降成一次错误槽读取（新增运行期接口 `__tcc_error_peek`，与清槽的
  `__tcc_error_take` 相对），`iserr()` 在每条出口重新发清理体 IR 时**直接折成常量
  0/1**——纯编译期展开，没有运行期代价。清理体里再嵌 `defer` 时，内层站点的 IR 先
  原样抄进外层清理体，等外层真正发射时一起折叠；清理计划相同的多条出口仍共享一份
  尾声，但 `iserr()` 折出来的常量与出口方向有关，所以正常出口和错误出口的链不再合并。
- **tcc 形态**：新增软关键字 `iserr`（`.c6` 文件里），`err()` 读 `struct __tcc_error`、
  `iserr()` 读派发状态新增的第三个字 `iserr`（最外层请求写一次，清理体内部的嵌套
  请求继承它，所以级联里每一层清理体看到的都是同一个出口）。native / C99 / LLVM
  三个后端都补了 `__tcc_error_peek`。
- 帧开销：有清理点的函数从 2 × `int` 派发状态变成 3 × `int`（`dtgt` / `dres` /
  `iserr`）。
- 文档：`docs/manual/errors.md` 新增「不想用 `errdefer` 时：`iserr()` / `err()`」一节；
  `docs/reference/grammar.md` 补 §5 产生式、§8.3 重写规则，并更新 §4 / §8.2 的帧布局
  与 §10 未支持写法表；`docs/reference/diagnostics.md` 更新 C11 / C16；README 速查表
  与开头示例加一句。
- 测试：新增 `tests/defer_iserr.c6`（7 个 test 块：正常/错误出口、`try` 跨帧传播、
  嵌套 `defer`、与 `errdefer` 的执行顺序、多错误出口共用清理链、块作用域、循环里
  注册的 `defer`）与 `tests/errors/defer_query.c6`（4 条 C16 诊断片段）；native /
  c99 / llvm / c6c 四种口径全绿。版本号同步到 `0.6.8`。

## 0.6.7 — 2026-11-30

### 回归修复与发布准备

0.6.6 之后的一批真实回归修复，全量门禁 `ctest -L c6c -LE perf -j 8` 98/98 通过。

- **c6c 构建可用性与自举修复**：找不到清单时提示 `workspace build` /
  `--manifest-path` 的正确用法（`83536c4`）；局部变量 `try` 改名为 `tryb`，
  避开软关键字解析失败（`b69d119`）；清单 `include:` 补上 `src`，修复模块包装
  头文件的查找并同步锁文件（`c7b72d3`）。
- **pm 构建回归**：修复 `build` 默认模块路径缺失，以及 firmware / merge / 缓存
  语义的回归（`bc2c8ab`）。
- **CI 并行与资源锁**：门禁 `ctest` 按 `C6_CHECK_JOBS` / `nproc` 并行跑用例
  （`e021efe`）；共享 build 目录加 `RESOURCE_LOCK` 避免并行竞态（`ee10401`）；
  c6c-pm 用例超时提到 1800 s（dogfood 自编译需要，`8a99126`）。
- **std-stats / 运行时修复**：样本标准差期望改用 `sqrt(2.5)`（`ee3bd59`）；
  `rt.c6` 中未显式初始化的局部变量补上初始化（`40daa94`）。

## 0.6.6 — 2026-11-29

### 自举编译进入亚秒级（性能）

c6c 用**自己**编 `c6c/src/c6c.c6` 的耗时从 **3325 ms 降到 955 ms**（5 次中位；
`perf stat -e instructions:u` 口径 6.3 G → **2.98 G**），自举产物从 31,088,072
字节降到 **2,225,475**。一路没有新增优化 pass：`-O0` 仍然一个 pass 都不跑，
三后端共用同一份 IR，字节级 fixpoint / IR 指纹 / 后端差分的前提全不变。

- **x64 后端出码**：帧槽直访（`lea dst,[rbp+槽]` 省基址 load）、比较+分支融合、
  `movsx`/`movzx`/`movsxd` 单指令扩展、ALU 内存操作数、按需保存 callee-saved、
  零静态进 BSS + 块内"待定值"（延迟写槽 + 读转发）、无操作拷贝/截断合并、
  常量直接走立即数（`81 /7 id`、`83 /7 ib`、`mov [slot],imm32`）、
  `strlen`/`memset`/`memcpy` 走 `rep` 跳板、`memchr` 与哈希函数 8 字节一混。
- **前端热路径**：`tok_data`/`pa_cur` 退化成宏、`tok_eq_len` 按长度直落比较、
  `pa_is_ch`/`pa_is_punct`/`pa_is_ident_n` 摊平成单层实现、`gen_postfix` 里
  二十几串 `__builtin_*`/`__atomic_*` 检查用 `__` 前缀大前提一次筛掉
  （`tok_eq_len` 由 5.4% 降到 1.9%）、热循环里的 `a || b` / `a && b` 拆成直落 if
  （C 里它是"一个值"，自举时要落槽再读回，约九条指令）、`C6C_DBG_*` 的 `getenv`
  结果缓存、标量数组初始化叶子快路（-15%）。
- **方法与回归保障**：自举产物是 section-less ELF，perf 的函数归属不可信，
  改成 callgrind + `nm` 反查拿精确的每函数指令数与调用次数；逐轮实测记录在
  [c6c/docs/selfhost-perf-todo.md](c6c/docs/selfhost-perf-todo.md)，设计见
  [c6c/docs/selfhost-perf-design.md](c6c/docs/selfhost-perf-design.md)。
  两条**踩过又退回**的路子（IR 级内联、指针取成员的 LEA 折进 LOAD）连同症状一起
  记在文档里，避免下一轮重踩。
- 验收：`-O0` 逐字节 fixpoint 与 `selfhost-O1/O2/O3` 各自的逐字节 fixpoint 全通过；
  `check-all-c6c`（全部后端差分、c99suite、tcc 语料、用 c6c 编出 tcc 再跑 tests2、
  第三代 selfhost、c6c 出的 `.o` 链接 vmlinux 并 qemu 启动）全绿。`bench-c6c`
  实测：native 130 ms（门槛 135）、预处理 58 ms（门槛 120）、峰值内存 33 MB
  （门槛 40）、线性度 0.62/0.91/0.98（门槛 2.6）都在预算内；只有 `self` 口径
  156 ms 高于 `thresholds.json` 里那个 100 ms 的**预算值**（那是个预算，
  `baseline.json` 里没有对应实测；本轮之后它已经比以前低得多）。

### 单元测试统一到 `tests/unit/`（工程）

- `check-all-c6c` / `fast` 里的 `unit` / `irtest` / `bf16check` 三条微目标合并成
  一条 `unitcheck`：跑统一入口 `tests/unit/run.sh` —— 编译器内置自测（类型表 /
  IR 编码）、IR dump 稳定、`tests/unit/cases/*.c6` 里每份自断言程序（`.meta`
  写 `backends=native c99 llvm` 就把同一份断言在三后端各跑一遍，缺工具链如实
  SKIP）。
- bf16 的断言程序从 `c6c/tests/bf16_main.c6` 挪到 `tests/unit/cases/bf16.c6`，
  三后端跑法进了 runner，不再单独维护 shell 脚本。
- 加用例只放 `tests/unit/cases/`，不用动 CMake / CI。

## 0.6.5 — 2026-11-23

### 原生 `bf16` 标量类型（新特性）

c6 新增类型关键字 `bf16`（`.c6` 里成立，`.c` 里仍是普通标识符，老代码不断）。
它是 bfloat16 **存储**类型：内存里 2 字节、对齐 2，值在表达式里按 `float` 参与
运算，写回对象时按 round-to-nearest-even 舍到高 16 位（与 torch / LLVM 的
`fptrunc bfloat` 同口径，NaN 压成 `0x7FC0`、不进位成 `Inf`）。

- **实现刻意不新增 IR op**：`ir_ty_of(TY_BF16) == IRT_F32`，内存访问复用
  `IRT_U16` 的 `IR_LOAD`/`IR_STORE` + 位运算（`ZEXT`/`SHL`/`SHR`/`AND`/`ADD`/`CMP`/
  `TRUNC`/`BITCAST`）。三个后端（native / C99 / LLVM）共用同一套 IR，所以后端
  只需要补 `IR_BITCAST`（native 原先没实现），自举 fixpoint 与 IR 指纹不变。
- 打通的范围：类型系统与 `sizeof`/对齐、`typedef`、形参/返回值、
  `load_lval`/`store_lval` 的 16 位读写与 RNE、`gen_convert_impl` 的
  bf16↔float/double/int 转换、结构体成员/数组元素/联合体、静态与全局初始化器
  （编译期就舍好写数据段）、比较与算术提升。
- **局部量只放帧内存**（和聚合一样，不摊进 vreg 槽）：值是 f32、对象是 2 字节，
  摊在 vreg 里之后任何一次"取地址再读"都会按 f32 写 4 字节、按 bf16 读 2 字节，
  读到 f32 的低半截（1.5f → 0）。改成帧对象后读写只经过一个口子。
- 修基线断点：`obj.c6` 两处 `u32 a;` / `u32 a2;` 违反"局部变量必须初始化"
  （`d701a3a` 引入，`fast` 在本次改动前就红在这里），已补 `= 0`。
- 验收：新增 `c6c/tests/bf16_main.c6`（一份断言程序）与
  `c6c/tests/bf16-check.sh`（native / C99 / LLVM 三个后端各跑一遍，再验证
  "`.c` 里 `bf16` 仍是普通标识符"与"`.c6` 里是类型关键字"），挂到 `fast` 与
  `check-all-c6c`。文档：[docs/manual/bf16.md](docs/manual/bf16.md)、
  语法 [docs/reference/grammar.md §3.12](docs/reference/grammar.md)。

## 0.6.4 — 2026-11-18

### 移除 c6c 的 libtcc.h 兼容面（破坏性）

c6c 的宿主 API 收敛到 `c6lib.h` 的 `c6_*`：无 tcc 的安装不再把
`include/tcc-compat.h` 改名装成 `libtcc.h`，也不再把 `c6::libtcc` 指向
`c6::c6lib`；整套 `tcc_*` 兼容函数与头文件已删除。老消费者要么改用
`c6_*` + `-lc6c`，要么用 `-DC6_ENABLE_TCC=ON` 的 c6 包（真 `libtcc.h` /
`c6::libtcc` 照旧）。`pkgcheck` / `embedcheck` 与文档已同步。

### CMake 门禁补齐 c6c 完整功能覆盖 + 内核验证可自动下载

上一轮 vmlinux / 内联汇编成果落地后，把对应的验收接进门禁，避免"改完没人守"：

- **native 内联汇编机器码回归**（`c6c/tests/asm-native-check.sh`）：新增 target
  `asmnativecheck`，进 `fast` 与 `check-all-c6c`。用 `objdump` 验 `c6c -c` 的
  `.o` 里真有 `rdtsc`(0F 31)/`wrmsr`(0F 30)/`cpuid`(0F A2)，以及固定寄存器
  约束 `a/b/c/d` 的输入装值与输出写回——此前 native 后端静默丢弃整条 asm
  没有任何门禁能发现。实测 10/10。
- **c6c `.o` 链接 vmlinux 验证**（`c6c/tests/kernel-vmlinux.sh`）：新增 target
  `kernelvmlinux`，只进 `check-all-c6c`（全内核链接 + qemu 启动，重量级）。
  脚本现在能在 `K` 不存在时从 kernel.org**自动下载**稳定版内核（默认 6.12，
  7.4-rc3 是预置版本无公开 tarball），解压、构建基线、替换 TU、链接、启动
  验证、最后恢复基线。缺 qemu/pc-bios/host 依赖（CI 常态）时打印 SKIP 并
  退出 0，不把门禁搞红——完整验证留给有环境时手动跑。
- 结果：`fast` 门禁全绿（含新增 `asmnativecheck`），`check-all-c6c` 挂载
  `kernelvmlinux`（有环境真跑，无环境 SKIP）。

这是 0.6.3 "c6c `.o` 链接 vmlinux 并启动" 的验收收尾，让成果可被持续验证。

### c6c 工程管理：`merge_c6` 多 `.c6` 合并单 TU

新清单布尔字段 `merge_c6: true` 把 `sources` 中多个 `.c6` 按清单顺序合并成
`<out>.merged.<pid>.c6` 再编译，解决文件级 `static` 跨 TU 不可见（c6 单遍编译
要求定义先于调用）。仅对 `app` / `lib` 生效，`firmware` 逐文件 `-c` 编译不受
影响；临时文件编译后即清，也纳入 `clean`。合并改为流式拷贝，不再有 1MB 栈
缓冲与静默截断；超长 `out` 与写失败均报错而非损坏产物。fingerprint 纳入该字段，
切换即重编。`risc6/c6c.yml` 据此启用 `c6c build`，`pkg_files` 对齐 0.2.0 发行包
布局。

### c6c 工程管理并发安全

多 agent 交叉验证（静态分析 + 实测矩阵）发现同工程并发存在固定路径竞态
（merge=true 并发 build、build+clean 等）。按最佳工程实践修复：工程级 `fcntl`
记录锁（清单目录 `.c6c.lock`，进程退出/崩溃由内核自动释放，无 stale 锁；
锁 fd 设 CLOEXEC）串行化落盘命令；fingerprint / lock 等小文件改为「写临时文件
+ `rename`」原子提交；合并 TU 文件名带 PID，并发 build/test/check 各写各的；
`clean` 按 `<out>.merged.<纯数字>.c6` 精确清残留。`run` 只在 build 阶段持锁。
跨工程并行、`make -j` 多 `-o` 不受影响。`pmtest` 新增 4 项并发回归，累计
81 项常规 + 2 DEB。

## 0.6.3 — 2026-11-17

### c6c 的 `.o` 首次链接进 Linux vmlinux 并成功启动

实测里程碑：用 c6c 编译的 ET_REL `.o` 替换内核里 6 个 `.c` 的目标文件
（`lib/ctype.c`、`clz_tab.c`、`math/div64.c`、`math/int_pow.c`、
`math/int_sqrt.c`、`uuid.c`），走 kbuild 正常链接出 vmlinux/bzImage，在 qemu
里启动——打印 `Linux version`、初始化控制台与网络协议栈、走到与 gcc 基线
完全相同的终点（本环境无 rootfs，VFS panic）。加上最小 initramfs 时观察到
`Run /init as init process` 与 `Attempted to kill init! exitcode=0x00000000`，
证明内核完成启动并执行了用户态 `/init`。可复现脚本：`c6c/tests/kernel-vmlinux.sh`。

解除的具体链接 blocker：c6c 的 `-c` 无条件发射带 `SHF_ALLOC` 的空
`.init_array` / `.fini_array`，内核 `CONFIG_LD_ORPHAN_WARN_LEVEL=error`
直接以 `unplaced orphan section` 拒链。GCC 编的普通 C `.o` 根本没有这两个
段。改成：空表发射成 `SHT_NULL`（索引不变，链接器忽略），非空时照旧发
真正的 `INIT_ARRAY`——有构造函数的程序行为不变。

**还没达成的部分（诚实记录）**：这不是"999 个内核 TU 全部 c6c 编译"。
c6c 不做内联优化，内核头文件里上万个 `static/extern inline` 会全量发射成
全局符号，`native_save_fl` 等与真实定义 `multiple definition`，无法链接。
纯粹的数据表 / 简单函数 TU 才不触发。完整内核需给 c6c 补内联展开或死代码
消除——这是编译器级工程，不是构建脚本能绕过的。

验证：`fast` 全绿、selfhost fixpoint 逐字节一致；`kernel-vmlinux.sh` 端到端
PASS（自动替换、链接、启动验证、恢复基线）。

### C 前端：内核高频内联汇编现在真正生成机器码（之前整条被静默丢弃）

上一节记的"完整可运行内核二进制产不出，根因是 native 后端不支持内联汇编"，
根因查清并修掉了第一层：**不是汇编器翻不动，而是操作数组解析在 `::` 上卡住，
导致整条 asm 被静默丢弃**。

- 词法器把 `::` 合成**单个** `TK_PUNCT`；原 `try_stmt_asm()` 用
  `pa_accept_ch(':')` 逐段匹配，遇到 `asm("wrmsr" :: "c"(m), ...)` 直接失败 →
  `ok=0` → 整组 token 吞掉、一条机器码都不发。改成 `pa_asm_sep()` 状态机，
  `::` 当两个冒号处理（中间那段操作数表为空）。
- `asm_one_operand()` 此前只认 `m`/`r`，内核常用的固定寄存器约束
  `a/b/c/d/S/D` 全被拒。补上物理寄存器表（按宽度选 `%al/%eax/%rax` 等）；
  输出约束经 `ax_binds_out()` 写回帧槽，输入约束经 `ax_binds_in()` 从帧槽装值。
- `asmx.c6` 补上 17 条无操作数系统指令编码：`rdtsc`(0F 31)、`wrmsr`(0F 30)、
  `rdmsr`、`cpuid`(0F A2)、`swapgs`、`lfence/mfence/sfence`、`cli/sti`、
  `xgetbv/xsetbv`、`iretq/sysret`、`ud2`、`pause` 等。

实测（`/tmp/ia2.c`）：`c6c -c` 的 `.o` 反汇编出现 `0f 31 rdtsc`、
`0f 30 wrmsr`、`0f a2 cpuid`；`wrmsr` 前三条 `mov` 把实参装进
`%rcx/%rax/%rdx`，`cpuid` 后四条 `mov` 把 `%rax/%rbx/%rcx/%rdx` 写回——
固定约束的搬值/写回语义都对（之前只剩空壳栈帧操作）。

回归：`fast` 全绿（LLVM 差分 87/0、ctu、c99suite），`selfhost` 的
`c6c2 == c6c3` 逐字节 fixpoint。

**还没跨越的坎**：带操作数的端口 I/O（`inb`/`outb` 的 `%dx`/`%al`）尚未覆盖，
完整内核链接/启动仍需 `.S`、ld 脚本、kbuild、objtool 等工程项。

### 合并 main 后修复的两个兼容性回归

把 main 合进内核前端分支之后，两处"各自都正确、合起来不兼容"的改动暴露出来：

- **LLVM 数据段布局错位**：区间设计符 `[0 ... 3] = "wide"` 对指针元素逐元素
  `glob_store()` 登记 C99 数据段重定位；随后 `[2] = "narrow"` 覆盖槽 2 时，
  `glob_store()` 只清了 DFIX 重定位表、没清 C99 那张，于是同偏移留下两条。
  native / C99 是"按顺序回填字节"，后写覆盖前写，无害；LLVM 后端改成静态
  构造 `@__c6l_D` 后把每条重定位排成一个 `i64` 字段，多一条让后面的布局整体
  后移 8 字节。让 `glob_store()` 同时清两张表（`c99_reloc_drop_range`）。
- **内核 C89 隐式 int 误报**：main 补的 tcc 口径隐式 int 告警对内核
  `trace_events.h` 的 `DECLARE_EVENT_CLASS` 宏展开字段（`tstruct;`）误报，57 个
  内核 TU 从"零诊断"变成 FAIL。新增前端标志 `PA_KERNEL_MODE`，由
  `-ffreestanding-kernel` 置位，隐式 int 检测点跳过它；非内核口径的告警文本
  （tests2 的 `102_alignas.expect` / `60_errors_and_warnings.expect`）不变。

验证：llvmtest 一致 **87 / 不一致 0**，内核真实构建集回到 **999/999**
（17 个 host tools 仍 out-of-scope）。


### 回归 92 / 92 全绿：co 事件循环的 `blocked_on` 判断修好了

`await 某个 async 调用` 会在父任务里建一个子任务，然后父任务 `blocked_on` 到它上面。
`__c6_co_run` 的主循环对这个字段一直处理错：无条件跳过 → 子任务结束后没人叫醒父任务
（`std-https` 的 co 段卡在这）；无条件恢复 → 父任务空转，实测同一个协程被恢复到
guard 上限一百万次。修正为「只在等的那个任务**还没结束**时才跳过」。

结果：

- `examples/stdhttps.c6` **25 check / 0 failure**，`std-https` 从此进
  `regression-c6c.list`（92 条），CTest **97 个用例全绿**；
- 回归基线连跑两次都是 **92 / 92**；
- `tests2-check` 意外失败 0。

顺带记一下这条 bug 的形状，免得下次再踩：`co` 任务跑在自己的 mmap 栈上、靠执行权
令牌串行，父子任务互相等待时必须让"最能推进的那个"先跑——单看 `waiting` 不够。


### co 事件循环补上 `blocked_on` 过滤（去掉协程饿死）

`__c6_co_run` 的主循环挑候选时漏了 `!blocked_on`（`c6c_co_pump` 里是有的）：父子
两条协程同时在册时，每轮都挑到正 `await` 子任务的父任务去恢复，子任务永远排不上
队，实测同一个协程被恢复到 guard 上限。补上之后父子都能跑、都能被唤醒；`await`
结束后父任务仍不往下走的问题还在（`std-https` 的 co 段仍红，回归 91 / 92）。


### 互斥量改用原子交换：cond/mutex 握手的丢唤醒修掉了（回归 91 / 92）

上一批把互斥量写成"原子加 1、出 1 就拿到"，看着能用其实有洞：两个线程同时抢时
计数会加到 2，谁都没拿到、又各自减回去，等待方就可能永远等在一个非 0 的值上。
最小复现（一个 mutex + 两个 cond 的有界队列）6 次挂 3 次。

改成用 8 字节原子交换（`__c6_xchg8`）取锁——拿到的一定是 0，只有 0/1 两种状态，
没有歧义；放锁直接写 0 再唤醒。复现从 6 次挂 3 次变成 10 次全过，`stdthread`
从"跑完才有 0 失败"变成**连跑 8 次全绿**（29 check / 0 failure）。

- 回归连跑三次都是 **91 / 92**（只剩 `std-https`）；
- `std-box`、`std-term`、`std-thread` 三个用例补进 `regression-c6c.list`，
  表里 **91** 条、CTest **96** 个用例全过。


### 信号量、读写锁接上真实现（std-thread 的最好成绩：91 / 92）

接着上一批的互斥量/条件变量，把 `sem_*` 和 `pthread_rwlock_*` 也从空操作换成
真实现：

- 信号量用第一个 `int` 当计数，`sem_wait` 原子减、减成负数就还回去睡到计数变正
  （futex 比较用读到的那个值，丢不掉唤醒）；`sem_trywait`/`sem_getvalue` 跟着补上；
- 读写锁用字节 0..8 当自旋锁（`__c6_xchg8`）、偏移 8 存读者数、偏移 12 存写者
  标记；`rdlock`/`wrlock`/`tryrdlock`/`trywrlock`/`unlock` 都在自旋锁里改计数，
  睡之前一定先放掉自旋锁。

效果：`stdthread` 的 29 条断言在**跑完的那些次里全过**（`sync`/`thread`/`chan`
三段都对，`1..400 的和=80200`、`chan 和=5050`）。回归单次最高到 **91 / 92**。

**已知问题**：`chan` 段仍会偶发挂死（实测 4 次里 2 次 `rc=124`），所以连跑两次
会看到 91/92 和 90/92 交替。这一例不在 `regression-c6c.list` 里，门禁不受影响。


### printf/fprintf 改用栈上的格式化缓冲（多线程打印不再串行）

`printf`/`fprintf`/`vfprintf`/`vprintf` 一直共用一张全局 `c6c_obuf` 做格式化，
多线程同时打印时会把彼此的结果踩掉。最小复现（两个 `spawn` 各打一行）：

```
run1: [fa] ran A=1 [fa] ran A=1 A=1 B=1     ← 两个线程打出来的是同一行
run2: [fb] ran B=1 [fb] ran B=1 A=1 B=1
```

tcc 版 c6 编出来三次都是对的，c6c 编出来三次里两次错，说明是 c6c 这条链上的
问题。改成每次调用在**栈上**开 4 KB 缓冲后，五次全对。

顺带把 `std-thread` 的 chan 段从"必挂"降到"五次挂两次"（`sum=5050` 能对，
但还有别的竞态）。


### 互斥量和条件变量接上 futex（std-thread 的一部分）

`pthread_mutex_*` / `pthread_cond_*` 一直是空操作（"单线程用不着锁"），可
`pthread_create` 早就是真线程（clone）：空锁等于没锁，`stdthread` 里 4 个
worker 抢一个累加器，和自然是乱的。

现在按 `/tmp/pool1.c6` 里验证过的那版接上 futex：

- 互斥量用第一个 `long` 当状态（0 空闲 / 1 占用），`lock` 用原子加尝试、
  拿不到就还回去再 `futex_wait`，`unlock` 减回去再 `futex_wake`；
- 条件变量用第一个 `int` 当通知计数，`wait` 记下计数 → 放锁 → 睡在计数上 →
  醒来重比一次 → 重新加锁。

效果（`stdthread`）：`sync` 段全绿、`thread` 段 `1..400 的和=80200` 对、
`chan` 段 `和=5050` 也对，只剩两条 semaphore 断言——那三个原语（信号量、
读写锁）还是空操作，单独接上会让 `chan` 段偶发挂死，所以这版没动它们。

**已知问题**：`stdthread` 的 `chan` 段大约每两次有一次挂死（`timeout` 124），
回归总数仍是 90 / 92。这一例不在 `regression-c6c.list` 里，不影响门禁。


### `pthread_create` 失败时不再漏放全局线程锁

`c6c_th_lock()` 是全局自旋锁，而 mmap 失败、clone 失败两条 `return -1`
没放锁——只要失败一次，进程里后面每一次 `pthread_create` 都会在那儿空转
（stdthread 的线程池起 4 个 worker，实测只有 2 个进了 `cond_wait`）。
现在两条失败路径都放锁；clone 失败那条还把槽位还回去并 munmap 掉已分配的栈。

顺带记在 `c6c/docs/todo.md` 里的：这四种同步原语（互斥量 / 条件变量 /
信号量 / 读写锁）的 futex 版已经逐段验证可用（`stdthread` 的 sync 段全绿），
但线程池那一段还会挂死，所以整块没进这版。


### c6c 工程管子命令：init / scan / build / test / run

参考 cargo / go 的做法给 `c6c` 加了子命令（实现在 `c6c/src/pm.c6`，用 c6 自身
写、随 c6c 单 TU 自举；`c6c help` 列出当前可用的名字）：

- `c6c scan` 递归扫描仓库：收集 `.c6` / `.c` 源文件，按 `main()` / `_start` /
  `test "…"` 块推断 `kind: app / firmware / lib`，核对 `import a.b;` 是否有
  对应源文件，版本号取仓库根的 `VERSION`；`c6c init` 把结果写成受控子集的
  `c6c.yaml`（已存在需 `--force` 覆盖）。
- `c6c build` / `test` / `run` 按清单编译、跑 test 块、执行产物；清单缺省时
  退化为临时扫描并提示先 `init`；固件工程自动带 `-nostdlib`。
- `package` / `install` / `publish` 共用 `pkg_files`：TGZ / DEB 打包、带执行位
  的安装、`SHA256SUMS` 与可选 `v<version>` tag；`build` 按 mtime 增量。
- 固件：`_start` 工程走「c6c -c → cc -nostdlib 链接」两阶段，`fw_formats` 用
  objcopy 出 ELF/BIN/HEX；`flash` / `monitor` / `debug` 按清单中的命令模板
  执行（`{elf}` / `{bin}` 等占位符展开，`--dry-run` 可预览）。
- `c6c/c6c.yaml` 是 c6c 自身的工程配置（dogfood）：`pmtest` 真跑它的自编、
  打包与 staged install。
- 取 cargo/go 的长处：从当前目录向上找 `c6c.yaml` / `c6c.yml`（go.mod 风格），
  `--manifest-path=` 显式指定；`build --release` + `dev_flags` / `release_flags`
  两档 profile；`check`（-fsyntax-only）、`clean`（只删本清单产物）、`env` /
  `list --json`（脚本可读）。
- 清单新增 `destdir` / `prefix` 安装落点，`install` 认标准 `DESTDIR` /
  `PREFIX` 环境变量（命令行 > 环境变量 > 清单），发行版可直接
  `DESTDIR="${pkgdir}" c6c install --prefix=/usr`。

- `c6c lock` 生成 `c6c.lock`（元数据 + 源文件大小/FNV 校验和，自动展开本地
  `#include`），`build --locked` 检测漂移；`c6c doctor` 报告缺失源文件与未解析
  import。
- `workspace`：仓库根 `c6c-workspace.yaml` 的 `members:` 列出子包，`c6c workspace
  init` 自动发现，`workspace build|test|check|clean|lock|list` 逐成员执行；
  本仓库已自带一份（成员 c6c）。
- `c6c init --from=cmake|cargo|make|auto` 从既有工程的 `project()` / `[package]`
  提取 name/version/description/license 等元数据，便于迁移。

验证：`pmtest` 70 项（68 常规 + 2 DEB；无 `dpkg-deb` 时 68/68，跳过 2 项）；
`selfhost` 逐字节 fixpoint（新代码可被 c6c 自己编译）。

### c6c 工程管理交叉审计修复

多 agent 交叉验证后又补了一轮边界与一致性修复：

- `help` 真正打印帮助；清单 `sources:` 也走 `pm_add_src()`，`doctor` 的 import
  统计在清单模式下不再恒为 0；`run` 不再把 `--release` 等构建选项透传给产物。
- 构建指纹纳入 profile / flags / include / link_flags / 清单 mtime；固件把
  `.o` / `.bin` / `.hex` 的缺失与 `objcopy` 失败都算作需要重编。
- `pm_spawn()` 补 fork/exec 错误与 EINTR；`rm_rf()` 用 `lstat`，不跟随符号
  链接；清单字段全部带界复制，未知顶层键不再污染上一个列表。
- `package` 先清 staging、拒绝 `pkg_files` 里的 `..`/绝对路径、DEB control
  带 `License`，TGZ 排除 `DEBIAN/`，任一格式失败不再被后一个成功覆盖。
- `publish` 先 build，SHA256SUMS 覆盖 TGZ/DEB 且不经过 `sh -c`；`clean` 连
  归档、指纹和 staging 一起清。
- `lock` 除源码外还锁 include / flags / link_flags / dev+release flags /
  pkg_formats / pkg_files / fw_formats；workspace 拒绝越界成员与未知子命令。
- Cargo 元数据迁移只取 `[package]` 段；CI 的 c6c job 显式关闭
  `C6_ENABLE_TCC` 并断言无 tcc 产物，文档同步当前 `VERSION` 与 `fast` 清单。

第二轮交叉复核继续修掉：烧录模板展开的缓冲区越界、`install` / `package` 对
绝对路径落点不一致、增量指纹漏掉源文件/头文件 mtime 与 `--manifest-path`
清单、固件未配置 BIN/HEX 时永远重编、迁移输出的换行笔误、`list --json`
与锁文件的字符串转义；测试侧修正 `--locked` 与 TGZ 的恒真断言，文档同步
std/诊断/C99 等当前基线。

c6c 自管清单的 `out` 由 `build/c6c-managed` 改为 `build/c6c`，版本同步到
`0.6.3`，打包文件表同步；
`pmtest` 的 dogfood 步骤用编译器副本引导，避免覆盖正在执行的二进制；验证完
还原宿主编译器，绕开自举运行时不转发完整环境这一限制。顺带给所有 `execvp`
用的 argv 数组补显式 NULL 终止（`{0}` 初始化在自编译产物里不可靠），修好
自编译 c6c 链接固件时 `cc` 收到残留参数的问题。构建侧（含 CI 的 c6c job）
显式 `C6_ENABLE_TCC=OFF` 并断言没有 `tcc/c6` / `libtcc`，自管构建不依赖 tcc。

第三轮审计继续补齐：多源文件固件各自 `-c` 再一起链接、`test` / `check`
跟随清单 flags 与 profile、`include:` 目录头文件进入指纹与锁文件、import
按目录分段匹配、严格拒绝未知/误用选项、`run` 执行无斜杠 `out`、空
workspace 的未知子命令、子目录 `scan` 向上找 `VERSION`、扫描忽略注释与
字符串里的伪定义、`--manifest-path` 绝对路径。运行时 `environ` 从
`/proc/self/environ` 建表，自编译 c6c 的子进程不再丢环境。工程管理规范
迁到 `c6c/docs/management.md` 作为单一事实源，`docs/reference/cli.md`
只留速查并回链；`c6c/docs/plan.md` / `todo.md` 标记为历史文档。

### 默认禁用 tcc 的构建与安装（`C6_ENABLE_TCC` 默认 `OFF`）

c6c 已经能自举：宿主 C 编译器把 c6 写的编译器引导出来，再由它自己编自己
（fixpoint 逐字节一致）。仓库要发行的编译器就是 c6c，tcc 不再是交付物——但
`tcc/` 的源码还不能删：tests1 / tests2 / c-testsuite 把它当**语料**直接编给
c6c（那份源码 `#include "config.h"`），差分与 perf 用例拿它当**参考实现**。
这两个角色都不需要把 tcc 产品编出来，默认编它只会拖慢每次构建，所以把
`C6_ENABLE_TCC` 的默认值翻成 `OFF`：

- 默认 configure / build / install / cpack 只处理 c6c（装成 `bin/c6c`，另留
  兼容别名 `bin/c6`；包名 `c6c`，许可证 c6c 的 MIT）。tcc 的 `config.mak` /
  `config.h` 仍会生成（语料要用），但不编译、不安装；
- 需要旧的 tcc 版 `c6`（`libtcc`、`std-*` 全量回归矩阵、交叉安装、wasm 目标）
  时显式 `-DC6_ENABLE_TCC=ON`，该路径的代码原样保留、配置验证通过；
- CI 里假设 tcc 形态的 job（daily 矩阵、tag 上的完整回归、Release 包）显式传
  `-DC6_ENABLE_TCC=ON`，行为不变；c6c-only 由 no-tcc job 把守。

### std-term 转绿（90 / 92）：`sigaction` / `sigprocmask` / `sigpending` 接上内核了

这三个一直是空操作（"c6c 的运行时没有信号投递"），所以 `stdterm` 一装
SIGUSR1 处理函数就被默认动作杀掉（rc=138）。现在：

- `src/asmblob.c6` 加一段 12 字节的 `__c6_sigrestorer`（`mov $15,%eax; syscall`
  = rt_sigreturn）——x86-64 内核要求置 SA_RESTORER 并给出这段地址，否则
  rt_sigaction 直接 -EFAULT；
- `rt.c6` 的 `sigaction` 把 glibc 布局（handler@0 / sa_mask@8 共 128 字节 /
  sa_flags@136 / sa_restorer@144）翻成内核那份（handler@0 / flags@8 /
  restorer@16 / mask@24），走 syscall 13；
- `sigprocmask` 走 14，`sigpending` 走 127（内核只填 8 字节，剩下清零）。

`stdterm: 45 check(s), 0 failure(s)`。


### std-box 转绿（89 / 92）：限定名命中之后不再被裸名盖掉

两处一起改才通：

1. `enum Error` 的成员按 `std__data__json__PARSE` 再登记一份（值用和裸名**同一个
   表达式**，`OK = 0` 那种不能加基址，否则 `tests/err_ids.c6` 会红）；
2. `gen_postfix` 里限定名解析完了还有一句无条件的 `s = sym_find(裸名)`，把刚命中
   的 `best_sym` 盖回共享的裸名格——加个 `if (!s)`。

### 模块错误码表的成员可以按「模块前缀 + 成员」解析了

`enum Error { INVAL = 1, … }` 的成员现在除了短名和 `Error.名字`，还会按
`std__data__csv__PARSE` 这种形式再登记一份。限定名 `std.data.csv.PARSE` 走
「最长前缀」那圈，拼不出命中时会退化到**裸名** `PARSE`——而裸名是各模块共享的
一格，谁先登记谁留下（std-box 的 `csv: 未闭合引号报 PARSE` 就是这么红的）。

注意**带 `= 值`** 的成员走的是 `parse_enum_spec` 最后那条公共路径，不在"不带值"
那条分支上——前几次把这个登记加在错的分支上，所以一直没生效。

回归用例数不变（std-box 里 csv 那条已经对了，json 那条还红），但限定名的解析
从"看谁先登记"变成了"看模块"，是个纯正确性的改动。

### 方法体里数组类型的成员不退化：回归 87 → 88 / 92

`struct G@(N) { char d[N]; char *p() { return d; } }` 里 `g.p()` 返回的是
`d[0]` 那一个字节当指针（`0x7a` = `'z'`），而不是 `&d[0]`。方法体读自己成员的
那条回落路径最后无条件 `load_lval(...)`，数组不该取值、该退化成首元素地址
（和普通表达式里的数组退化一致）。

`std.text.fmt` 的 `Buf@(N)` 正好是这个形状（`char data[N]` + `cstr()`），于是
`cstr()` 返回 NULL，`examples/wordcount.c6`（std-demo）在第一个 `printf` 前的
`o->write(...)` 处就段错误了。

### 方法调用糖里的聚合实参没落到自己的帧槽：回归 86 → 87 / 92

`b.f(str(t))` 里被调方收到的 `Str.data` 是栈上垃圾（`len` 却是对的），
`std.data.json` 于是**任何**输入都解析失败（`{"a":1}`、`{}`、`1` 全挂，
`jp_ws` 读到的首字节是 `'@'`），`std-conf` 的 xml `attr` 也一样。

原因是方法糖这条路的实参"先全部求值、最后统一发 `IR_ARG`"，聚合临时量活在
被调用方的实参暂存区上——外层 `CALL` 一铺参数就把它盖掉了。普通调用是边求值
边 `IR_ARG`，所以同样写法的普通调用是对的（`noerr(&b, str(t))` ✓、
`b.noerr(loc)` ✓、`b.noerr(S("{}"))` ✓，只有 `b.noerr(str(t))` ✗）。

修法是聚合实参先 `IR_COPY` 到自己的帧槽再传。

### `++`/`--` 的表达式值没按窄类型回绕：回归 85 → 86 / 92

`u8 b = 255; ++b != 0` 在 c6c 下不成立——写回的 `b` 是 0（`store_lval` 截断了），
但 `++b` 这个**表达式的值**留的是 64 位的 256。C 的规矩是 `++e` 的值类型就是 `e`
的类型，所以要按宽度截一次。AES-CTR 的 counter 递增就靠
`if (++ctr[i] != 0) break;` 判进位，进位判不出来于是第二块 keystream 全错
（std-cipher 的 SP 800-38A 向量）。

修法是在前缀 `++/--` 的下降里、写完回存之后按 `ty_size(ty) < 8` 补一条
`IR_TRUNC`（和 `gen_bin2` 里那条回绕同一个套路）。

### 复合字面量前瞻少算一层括号 + `getnameinfo`：回归 84 → 85 / 92

`pa_is_compound_lit()` 的第一段从 `q = 1` 开始数括号深度，`peek(0)` 那个开括号
没进计数，于是 `(int){…}` 的深度一路是负的、永远等不到 0——第一段等于白扫一遍
16 个 token 再退到下面那段通用扫描。副作用是 `((T){ … })` 这种**套着括号的复合
字面量**在初始化/实参位置上解析错位：`P p = (P){ (int)2 };` 后面跟一句
`Str s = ((Str){ … });` 会报 `这里要 '}'`（std-client 就卡在这儿）。把深度从
`peek(0)` 算起就对了。

修完解析，std-client 又缺 `getnameinfo`（`std/net/udp.c6` 用它把对端地址写成
数字形式）。`rt.c6` 里补上：IPv4 走现成的 `inet_ntop`，IPv6 手写 8 组十六进制
（不做 `::` 压缩），服务名只出端口号；PTR 反查要真 resolver，这里没有，返回
`EAI_NONAME` 而不是编个假名字。

### 文档：记下一个复合字面量的解析错位

`h2((P){ (int)2 }, ((Str){ S("a") }))` 这种"前一个复合字面量里带强转、后一个
复合字面量套着括号"的写法会让 c6c 少认一个 `)`，报 `这里要 '}'`。最小复现、
试过哪些变体、哪些不成立（不是第 226 轮那个初始化器游标问题）都写进了
`c6c/docs/todo.md` 第 231 轮。本轮没有改代码。

### `execvp` 真的按 PATH 找程序：回归 83 → 84 / 92

`c6c/lib/rt.c6` 里的 `execvp` 原来只是一条 `execve` 系统调用——`execve`
不查 PATH，于是 `execvp("sh", argv)` 永远 `ENOENT`。`std/os/pty.c6` 的
`pty_spawn()` 用它起子进程，结果子进程一上来就 127 退出、一个字都没输出
（`std-sys` 的 pty 段两条断言全挂）。

改成 POSIX 的行为：名字里带 `/` 就直接 `execve`；否则按 `PATH` 逐段拼
`目录/名字` 试，空项算当前目录，全试完把最后那个 errno 交出去。顺带把
"syscall 返回负 errno" 翻成 `errno = -r; return -1`——以前直接把负数当返回值
给调用方，`errno` 一直是 0。

### 浮点 `==` / `!=` 认 NaN：回归 81 → 83 / 92

x64 后端的浮点比较把 `EQ`/`NE` 直接交给 `sete`/`setne`。`ucomisd` 碰上 NaN
是"无序"（ZF=PF=CF=1），于是 `NaN == NaN` 给 1、`NaN != NaN` 给 0——正好反了。

`dv != dv` 是仓库里判 NaN 的**唯一**手段（`printf("%g")` 的
`c6c_fmt_double`、`half` 模块的 `double_to_half` 都靠它），所以只要能编出
NaN，格式化就会走整数分支，把 NaN 的位模式印成一串垃圾
（`-9223372036854775809.92…`）。

修法：`EQ` 用 `setnp & sete`，`NE` 用 `setp | setne`；有序比较
（`<`/`<=`/`>`/`>=`）本来就是"无序给 0"，不用动。C99 后端把这几个运算直接
写成 C 的比较，天然正确，不用改。

`std-bin2` 的 fp16 NaN 判定、`std-kit` 的 nan / -inf 拼写与解析一并绿了。

**还没管的**：`aout.c6`（aarch64 汇编文本后端）和 `asmout.c6`（x86 汇编文本
后端）的 `IR_CMP` 一律 `cmp` 整数，浮点比较整个是错的——它们目前只跑
`-S` 冒烟，等哪天真要拿它们出可执行产物再补。

### 枚举常量按 64 位物化：回归 80 → 81 / 92

`enum { M = -2147483647 - 1 }` 这个常量本身没问题，但用到表达式里就变成
`+2147483648`：

```c
long long a = (long long)M;   /* 得到 2147483648 */
long long b = M;              /* 同上 */
```

两处都坏了：
- 定义时 `s->val` 存的是 `(i64)0x80000000`，没按 `int` 符号扩展（枚举常量的
  类型就是 `int`）；
- 物化时用的是 `IR_CONST`，它的立即数只有 32 位，符号扩展后的
  `0xFFFFFFFF80000000` 被截回 `0x80000000`。

第一条补 `(i32)` 转换；第二条改成走 `gen_int_lit()`——它在值超过 32 位时自动
改用 `CONSTK`（64 位常量池），这正是给 `unsigned long long` 大常量用的那条路。

顺带修了同一类的一处**硬编码**：`t->done()` 原来拿状态跟 `0xFFFFFFFF` 比
（就是"没符号扩展的 -1"），运行时写进去的是真 -1，两边对不上，`wait()` 之后
`done()` 永远给 0（`tests/task_method.c6` 里有三个用例盯着这个）。现在按 64 位
全 1 比。

影响：`std/core/fixed.c6` 的 `sat_i64` 拿 `I32_MIN` 比较恒假，定点数一加就饱和，
`stdembed` 的 fixed / sqrt / 加法饱和全错。

### 重载选中之后按新原型重转实参：回归 79 → 80 / 92

同一个名字在两个模块里各有一个重载时（`std/core/endian.c6` 的
`init(EndianReader *, const unsigned char *, int, int)` 和
`std/text/collate.c6` 的 `init(Collator *, int)`），普通调用先按名字拿到一个
符号，**实参就已经按它的原型转好了**；等实参表读完，`sym_find_fn` 才按形参
个数和首参类型把被调方换成对的那一个。

结果 `init(&r, buf, 14, 0)` 里的 `buf` 先被当成 `int` 截断（`Collator_init`
的第 2 个形参），指针只剩低 32 位，`std-util` 的 endian 一段直接段错误。方法
语法糖那条路本来就按接收者类型找，不受影响，所以 `r.init(buf, 14, 0)` 一直是
对的。

修法：记下每个实参**转换前**的值和类型，被调方换掉之后按新原型重转一遍（走
接口 / 切片 / 聚合特殊路径的实参打标记跳过，它们已经换成了临时槽地址）。

### 复合字面量不再改写外层初始化器的游标：回归 77 → 79 / 92

```c
Str d[3] = { (Str){ S("go") }, (Str){ S("fast") }, (Str){ S("car") } };
```

只有 `d[0]` 被写进去，`d[1]`、`d[2]` 是零。`(Str){…}` 是复合字面量，它内部的
`gen_init_obj` 会把全局的叶子表（`LF_*`）、游标（`INIT_CUR`/`INIT_MAX`）和层栈
（`LV_*`）整个重建；回到外层初始化器时游标已经指向别处，`init_body` 的
"游标走完了"判断立刻成立，剩下两个元素被 `skip_init_list` 当成多余的值吞掉。

修法是进出各存/取一次（`init_save`/`init_restore`，能省则省：只在表非空时拷贝
用到的前缀）。纯整数结构体的元素、`(Str){ sa }` 这种没有内层花括号的写法本来就是
对的，出问题的只有"内层还有一层 `{…}`"。

`std-search2` 的倒排索引因此对得上（`terms()` 6 → 4），`std-cli` 的 proc 表也一
起绿了。

### 方法调用糖的实参按形参类型转换：回归 74 → 77 / 92

`m.push(10)` 里 10 是 `int`、形参是 `double`：普通调用那条路会按原型做
`gen_convert`，方法调用糖（`x.m(...)` → `m(&x, ...)`）直接把 `gen_assign()` 的
结果塞进实参表。整数就这么进了通用寄存器，被调方从 `xmm0` 读到 **0**——而同一个
调用写成 `m.push(10.0)` 完全正常，所以这个 bug 极难从现象上看出来：

```c
m.push(10);    /* SMA 永远是 0 */
m.push(10.0);  /* 10 ✓ */
```

`std.core.moving` 的 `push`/`ema_push` 因此整条滑动窗口统计全归零
（SMA、EMA、`last()`），std-color 的 `Conv.to`、std-geo2 的垂足/距离也靠带
`double` 形参的方法糖。

- 新增全绿：`std-color` / `std-geo2` / `std-stats`
- 74 → 77 / 92，无回退

### 返回的结构体当接收者时先落地：回归 73 → 74 / 92

`mkp().method()` / `mkp().member` 里那个"聚合值用地址代表"的地址，是**被调方帧里
的**：方法调用糖把接收者指针传出去，被调方一进栈就把那块内存盖掉。

```c
struct P { int x, y; };
static P mkp(void) { P p = { 7, 9 }; return p; }
static int get(P *s) { return s->x; }
...
mkp().get()      /* 1614765856，垃圾 */
mkp().x          /* 7 —— 立刻读还在，所以这个 bug 很隐蔽 */
```

`rat_make(1, 3).add(rat_make(1, 6))` 因此永远是 `1/3`（`add` 读到的接收者是垃圾，
但恰好还是 1/3 的形状），`big_from_i64(255).format_base(...)` 打出 `0`。

在 `.`/`->` 接收者处把这种临时聚合值先 `IR_COPY` 进调用者的临时槽、再用槽地址
（和"聚合按值传参"那条既有做法一致）。

- `std-num` 全绿（bignum 的 `255 = 0xff`、rational 的 `1/3 + 1/6 = 1/2`）
- 73 → 74 / 92，无回退

### 无符号左值的 `>>=` 改成逻辑右移：回归 71 → 73 / 92

复合赋值里的 `>>=` 一律记成 `IR_SAR`（算术右移），于是**无符号**左值也是带着符号
位右移：`unsigned long long v = ~0ull; v >>= 7;` 移完还是全 `1`，`v >>= 1` 从
`8000…` 变成 `c000…`。普通的 `v = v >> 7` 走的是另一条路（按 `ty_is_signed` 选
`IR_SHR`/`IR_SAR`），一直是对的。

`std.encoding.varint` 的 `uvarint_encoded_len` 就是 `while (v >= 0x80) v >>= 7;`，
碰上 `0xffffffffffffffff` 直接死循环——`std-next` 打完标题就卡住（`std-more` 同理，
它是回归里唯一"跑不完"而不是"跑不对"的两个用例）。

按左值类型的符号性选 op 后：

- `std-more` / `std-next` 全绿
- 71 → 73 / 92，无回退

### 拼接字符串字面量的 sizeof：回归 66 → 71 / 92

`sizeof("a" "bc")` 一直算成 **8**（指针大小）——`sizeof` 里"括号中是一个字符串
字面量"那条判据只认**恰好一个** `TK_STR`，拼接形式掉进表达式分支，拿到的是
退化后的 `char *`。`sizeof("ab")` 是 3 ✓，`sizeof("ab" "cd")` 就是 8 ✗。

std 里 `#define S(lit) ((char[:]){ (char *)(lit), (int)(sizeof(lit) - 1) })` 这种
把长度和字面量写在一起的宏全中招：拼接字面量的切片长度被截成 7（8-1），后面的
字符就丢了——`dms_parse(S("39°" "54'15\"N"))` 只读到 `39°54`，`to_deg()` 少算
15 角秒；`std-text` / `std-textan` 的一堆换行/宽度断言同理。

判据改成"括号里是一串相邻字面量、后面紧跟 `)`"（`sizeof_lit_run`）：

- 新增全绿：`std-clean` / `std-form` / `std-geo` / `std-text` / `std-textan`
- 66 → 71 / 92，无回退

### 结构体数组的 sizeof 不再为 0：回归 64 → 66 / 92

`static struct E t[] = { … };` 这种"不完整数组 + 结构体元素"的声明，长度一直
没按初始化器补出来（`sizeof t` 是 0）。`init_count_of` 打印出来是
`lpe=2 max=0 cur=6`：叶子数、元素叶子数都对，游标也走到了 6，但 `INIT_MAX`
（"填过的最大叶子"）一直是 0 —— 嵌套的 `{…}` 只推游标、**不走** `init_store`，
`init_mark()` 没被调到。`init_brace` 收尾时按本层写到的最后位置补一次记账即可。

std 里凡是"表 + `sizeof 表 / sizeof 表[0]`"数条目、元素又是结构体的模块都数成
0（`std.net.mime` 的扩展名表最典型，一张表一条都查不到）：

- `std-web` / `std-serve` 全绿（mime 的大小写、多重扩展名断言）
- 64 → 66 / 92，无回退

### 浮点与整数比较按标准语义转换：回归 59 → 64 / 92

`double h; ...; if (h > 1) h = 1;` 里 `h > 1` **恒为真**：`gen_cmp3` 的浮点分支
把整数那一侧只做了 `gen_cast_to`（按位截断），没转成浮点，于是拿 `h` 的位模式
（0x3F7C…）当整数和 1 比。那条偏门是给"通用 `task` 句柄的 `t->val` 按位和浮点
字面量比"留的。

两边都按标准语义转成公共浮点宽度之后：

- std-geo 的 haversine 结果不再被 `if (h > 1)` 夹成 1（北京→上海 20015 km →
  1067 km），包围盒、geohash 一并归位
- 新增全绿：`std-audio2` / `std-font` / `std-legacy` / `std-math2` / `std-packet`
- `tests/async.c6` 里那处"`t->val` 和 double 字面量比"改成显式 union 还原位模式
  （旧写法依赖的正是被修掉的那条偏门），`test-c6c` 仍 66/1/0
- 59 → 64 / 92，无回退

### 裸字段接后缀链之后按链尾的类型算：回归 58 → 59 / 92

方法体里的裸字段（接收者的成员）解析完之后还要走 `gen_postfix_ops` 把
`->next` / `[...]` 接上去；那条路走完，收尾仍然按**成员本身**的类型取值和
回填 `GEN_TY`：

```
T next() { T x = d->data[(d->head + i) % d->cap]; }
```

`d` 是 `Deque@T *`，`d->head` 已经是 `int`，可收尾时还拿 `Deque@int *` 去
`load_lval`（8 字节）并把 `GEN_TY` 设回指针类型——于是 `d->head + i` 被当成
指针加法，步长取 `sizeof(Deque@int) = 24`，下标 `(head + i*24) % cap` 恒等于 0：
deque 迭代永远返回第一个元素（std-tour 的 `sum` 恒为 6）。

修法：收尾按 `PEND_TY`（后缀链留下的类型）取值/回填；链上一个后缀都没接时
它本来就等于成员类型，行为不变。

- `std-tour` 全绿（73 条断言），58 → 59 / 92，无回退

### 方法体里的裸名字不再被实例化点的局部量遮住：回归 57 → 58 / 92

模板实例的体是在**实例化点**展开的，那里调用方函数的局部量都在作用域链上。
方法体里裸写的成员名（`i++`、`d->n`）本该指向接收者的字段，可 `sym_find`
先撞上调用方的同名局部量：

```
struct DIter@T { Deque@T *d; int i; ... }     /* 方法体里裸写 d / i */
void tour_deque(void) { @Deque@int d = ...; int i = 0; ... }
foreach (int x = d->iter())                   /* 实例在这里展开 */
```

于是 `i++` 改的是 `tour_deque` 的循环变量、`has()` 读的也是它——std-tour 的
deque 迭代永远吐第一个元素（`sum` 恒为 6）。`It@T` 里 `b->n` 那种同样中招：
读的是调用方局部量 `b` 的拷贝（局部量是值，取成员读到的全是 0）。

修法：给方法体记一个作用域边界（`METHOD_SCOPE_BASE`，`pa_func_def` 里
`scope_enter()` 之后），裸名字查到的符号如果**不在这条链上**（登记在更外层的
作用域里，即调用方的局部量），就按接收者的成员走；方法自己的形参/局部量
照旧遮蔽字段。

- 新增全绿：`std-net`；`std-tour` 的迭代器 `i` 从"永不推进"变成正常推进
- 回归 57 → 58 / 92，无回退（`trend`：连 tcc 侧用例都没动）
- 剩下的 deque 断言是另一回事：`Deque@T` 的成员在实例里被解析成了 `T` 的
  指针（下标 stride 变成 `i * 24`），记在 `c6c/docs/todo.md` 第 216 轮

### 下标赋值不再把普通标量当托管引用：std-tour 从段错误到 73 条断言

`data[i] = 0` 里 `data` 是 `@char`（托管指针）时，下标这层的 `PEND_MGD`
沿用了"托管引用"的标记，赋值就按托管引用走：**先取旧值当指针 release，再存**。
旧值是那个字节本身——`strbuf.truncate` 写结尾 NUL 时旧值是 `'d'`（100），
运行时拿 `100 - 头长 = 60` 当引用计数头，`lock xadd` 直接段错误。std-tour 的
第一段 `strbuf` 就挂在这里。

判据收窄成"基址是数组/切片**且元素是指针**（元素本身是引用）才把标记传给元素"。
第一版按"成员 kind 2（引用数组）"判，`tests/foreach_iter` 的局部 `@MNode a[2]`
就掉了——局部引用数组没有成员 kind，元素照样是托管引用：

```
std-tour   段错误 → 73 check(s), 1 failure(s)（只剩 deque 迭代顺序）
std-kit    段错误 → 跑过 num 段，崩在后面（下一个问题）
foreach_iter  局部 @T a[2] 的 a[i] = v 仍是托管赋值（第一版判据漏了这条）
```

新增回归口径不变（三居用例还没全绿），所以基线仍是 57 / 92。

### 跨 TU 的模板/方法符号：回归 52 → 57 / 92

`std-*` 里有一整类用例挂在「未定义的符号」上，名字分两副面孔：`p_atom$2`
这种带 TU 后缀的，和 `std__container__vec__Iter_int_has` 这种带模块前缀的。
查下来是同一个区域的两处：

- **方法式函数的前向声明**（`static int poke(Bucket *b);` 先声明、后面才定义）：
  声明时按短名建了一条 ELF 符号，调用点已经按它发过重定位；定义时发射名换成
  `<接收者>_<方法>`（再套模块前缀 / TU 后缀），旧的那条就悬空了。定义处现在
  记一笔账（`meth_alias_register`），等所有 TU 解析完、代码都发出来了，
  由 `alias_apply()` 统一接到真名上——**不能当场接**：`x64_alias_idx` 复制的是
  偏移，定义处这会儿代码还没生成，接过去的是 0（先按当场接写的第一版就让
  c6c 编出来的 tcc 一启动就段错误：tests2 从 118 掉到 0）。这一处收掉了 `std-async3`
  （`co_step$2`）、`std-ub`（`ps_typespec$2`）、`std-text`（`p_atom$2`）、
  `std-box`（`jp_value$2`）、`std-mw`（`take_n`）、`std-more`（`next_set`）、
  `std-mesh`（`next`）、`std-docs`（`add_irregular`）。
- **嵌套的模板实例化**：模板 A 的方法签名里出现 `B@T`，A 的"只登记签名"那一遍
  就会把 B 实例化（只有签名）；外层第二遍重放同样的实参时缓存直接短路，B 的
  方法体再没机会展开。现在嵌套实例在自己的那一遍里一次展开完
  （`PA_SIG_ONLY` 在嵌套重放期间清零）。`Vect@T.iter()` 返回 `Iter@T` 正是这个
  形状，`std-demo`/`std-kit`/`std-tour` 从"链接不上"变成"能跑但段错误"——
  离全绿还差运行期那一步（实例身份/布局），留到下一轮。
- 新 check：`tmplcheck`（两 TU 的模块 fixture：编译链接、无未定义符号、跑对结果、
  模块 `-c` 单编）。
- CI 稳定：`tests/thread.c6` 的两处空转上界从 20M 提到 200M。同一份二进制本地
  20/20 通过，CI 的 2 vCPU runner（cfs quota）上线程可能整段时间没被调度上，
  `thread` 因此报过一次"跑不通"。`run-tests.sh` 现在还会把跑不通用例的最后几行
  输出捎到 stderr，CI 上不用再猜。
- 回归：52 → 57 / 92（`std-async3`、`std-docs`、`std-mesh`、`std-mw`、`std-ub`），
  没有一条从绿变红。
### 构建：c6 与 c6c 的安装元数据收敛到 `cmake/C6Metadata.cmake`

- `.pc` 生成、`find_package(...)` 包配置、`LD_LIBRARY_PATH` 注入三件事原本各自
  在多个模块里重复：`.pc` 的 `${pcfiledir}` 前缀反推写过一遍又一遍，包配置的四
  件套（`configure_package_config_file` + `write_basic_package_version_file` +
  `configure_file(Targets)` + `install`）在 `C6LibraryConfig.cmake` 与
  `C6CInstall.cmake` 各有一份 30 行样板，执行构建树的 c6 要补的环境变量在
  `C6Testing.cmake` / `C6Wasm.cmake` / `C6C.cmake` 写了三遍。现在统一成
  `c6_ld_env()` / `c6_pcfile_prefix()` / `c6_install_pc()` /
  `c6_install_cmake_package()` 四个函数。
- 四个 pkgconf 包（`c6` / `c6lib` / `libtcc` / `c6c`）共用 `cmake/c6.pc.in`，
  **删掉** `cmake/c6c.pc.in`；`tccdir=` 行与"变量"注释参数化，c6c 不再输出无意义
  的 `tccdir=`。`c6.pc` / `c6lib.pc` / `libtcc.pc` 的输出与改造前逐字节相同。
- 并发数不再算两遍：`C6C.cmake` 直接复用 `C6Options.cmake` 的 `C6_TCC_JOBS`。
- `check-install` / `pkgcheck` 里的落点变量（`C6_PACKAGE_DIR`、
  `C6C_PACKAGE_DIR`）显式保留，未生成包配置时留空值。
- 验证：`pkgcheck` 10/10、`check-install` 通过、`check-all-c6c` 全绿（fixpoint
  逐字节相同、std 381/0、tests2 117/0 意外失败、c-testsuite 149/150 且 0 失败、
  前端回归 52/0、c6c 回归 52/0）；ON（tcc 引导）与 OFF（宿主 cc 引导）都
  configure + build 通过。

### 安装：c6c 有了自己的 `find_package(c6c)` 与 `c6c.pc`；`C6C.cmake` 拆成五个模块

- **c6c 的包元数据**：此前无论哪种 flavour，安装树里只有 `c6.pc` / `c6lib.pc` /
  `libtcc.pc` 与 `find_package(c6)`（c6c 包下还得写 `pkgconf --libs c6`），c6c
  自己没有名字。现在装 c6c 就同时给：
  - `find_package(c6c COMPONENTS compiler libc6c)` → `c6c::compiler`（`bin/c6c`）、
    `c6c::libc6c`（静态，默认）/ `c6c::libc6c_shared`；变量 `c6c_EXECUTABLE`、
    `c6c_LIBC6C_STATIC` / `_SHARED`、`c6c_INCLUDE_DIR`、`c6c_VERSION`；
  - `c6c.pc`（`pkgconf --cflags --libs c6c` → `-lc6c`，`--variable=c6c` 给编译器路径）。
  c6 那套名字照旧安装、不冲突：`c6.pc` 在两种 flavour 下内容不同，`c6c.pc` 只
  描述自举编译器本身（`cmake/C6CInstall.cmake` 里有取舍说明）。
- **`cmake/C6C.cmake` 417 行拆成五个模块**（顶层 include 不变，target 名与行为
  逐个保持）：`C6C.cmake`（总控：路径/工具/`_c6c_ld_env`/源码 GLOB/llc 发现）、
  `C6CBuild.cmake`（c6c / c6c-opt / libc6c 与 stage0 两条路）、
  `C6CCheck.cmake`（`c6c_target()` + 全部验收 target）、`C6CGate.cmake`（fast /
  check-all-c6c / check-all-perf / CTest / check-c6c）、`C6CInstall.cmake`（库与头
  文件安装 + 上面那套包元数据）。
- 顺带抽出 `c6_pcfile_prefix()`（`cmake/C6Options.cmake`）：`.pc` 的 `prefix` 用
  `${pcfiledir}` 反推，`c6.pc` / `c6c.pc` 共用一条算法，不再各写一遍。
- 契约测试同步：`pkgcheck` 从 7/7 扩到 **10/10**（安装树含 `c6c.pc` 与
  `lib/cmake/c6c/*`、`find_package(c6c COMPONENTS compiler libc6c)` 的消费方真编
  真跑、`pkgconf c6c` 的旗子 `-Wall -Werror` 编得过）；`check-install` 在默认
  flavour 下也验 `c6c.pc` 的 `prefix` 重定位与 `find_package(c6c)` 消费方。
- 验证：`pkgcheck` 10/10、`check-install` 通过、`tests2-check` 117/0 意外失败、
  `testflag` 19/0、`regression-c6c` 52/0、`diagtest` 316/0；ON（tcc）与 OFF（宿主
  CC 引导）两种 flavour 都能 configure + build。

### 修复：隐式 int 告警只在"非函数声明"发；宏体里的 `__LINE__`/`__FILE__` 报调用点

- `parse_typespec` 的隐式 int 告警收缩到 tcc 的真实口径：形参表里不发
  （`int f(int x, ...)` 的省略号、K&R `int f(a, b)` 的裸标识符都走
  `parse_typespec` 的兜底旧路径，实测 tcc 零告警），并且延迟到声明符解析完、
  只对**非函数**声明发（tcc `decl()` 的 `else if (oldint)` 前面是 VT_FUNC
  分支）——`f();` / `f(){}` 不告警。此前 `c6c/include/stdio.h` 的变参原型
  每条多一行 `type defaults to int`，tests2 118 条全红、`testflag` 的
  "stderr 干净 / 过滤空 / 没有 test 块"三条同因挂掉。
- `pp.c6`：宏展开时记下**最外层**调用点的 file/off，宏体里的 `__LINE__` /
  `__FILE__` 用它而不是 `#define` 那一行（tests2/129_scopes 的 `myassert`
  宏在函数体里展开，expect 逐行要调用点行号）。
- `tcc-na.txt` 补两条架构性 n/a 并写死卡点：`102_alignas`（`_Alignas` 只
  解析不落地，全局布局与 `__alignof__` 都不认用户对齐）、`129_scopes`
  （`__LINE__` 已修，剩下 `sizeof(enum{…})` 常量泄漏到外层块、两块遮蔽与
  静态初始化的作用域语义差）。
- 验证：tests2 记分板 117 通过 / 10 n/a / 0 意外失败；testflag 19/0；
  前端回归 52/0；c6c 回归 47/0；编译期诊断 316 报错 / 0 漏报。

### 格式化与二进制转义对齐 glibc：回归 47 → 52 / 92

两条"看起来无关"的线，其实是同一类事：**文本输出和字节字面量的口径**。它们
在 std 的用例里表现为"自检就差一两条"，很难顺着错误信息找到根。

- `c6c/lib/rt.c6` 的 `c6c_vfmt` / `c6c_fmt_double` 逐项对齐 glibc：
  `%.0d` 的 0 什么都不印（不是 `0`）、`%#x` 的值 0 不加 `0x`、浮点也认 `+`/空格
  标志、正好 `.5` 时**取偶**（`%.0f` 的 2.5 → `2`，`%.1f` 的 2.25 → `2.2`）、
  `%g` 只剥小数部分的尾零（`100000` 曾被剥成 `1`）、`-0.0` 靠符号位认出来、
  `%f` 的整数部分超过 2^64 时走小 bignum 精确展开（`printf("%f", 1e20)` 一位不差）。
  `c6c/tests/printf-matrix.c` + `printfcheck` 把 68 条格式钉死：同一份源码用宿主
  `cc` 和 c6c 各跑一遍逐行 diff。
- `c6c/src/parse.c6`：窄字面量里**只有** `\u`/`\U` 和源码里直接写的 UTF-8 才该
  重新编码，`\xNN`/`\NNN` 是**字节**转义。此前凡是解出来 >= 0x80 的都当码点又
  UTF-8 编码了一遍——`"\xde"` 变成 `0xc3 0x9e` 两个字节，拿字符串拼二进制数据
  的 std 用例（hexdump/数据库/图形/词表/协议）全被带偏。`esccheck` 钉 16 条。
- 回归：47 → 52 / 92（`std-db`、`std-gfx`、`std-pack`、`std-proto2`、`std-words`），
  没有一条从绿变红。
- 已知没动的：`float_lit_bits` 的十进制→double 还差 1 ulp（`1e300` 的位模式末位
  与 glibc 不同），这是解析侧正确舍入的问题，不是打印侧。
- 顺带：`...` 在声明符的形参表里被当成"隐式 int 的形参"，每个变参原型都多一条
  `type defaults to int` 警告（c6c 自己的 `stdio.h` 4 条、`unistd.h` 还有）。在
  `parse_typespec` 之前把省略号拦下来，编译干净了，`testflag` 的"全部通过时
  stderr 干净 / 过滤空 / 没有 test 块"三条也一起转绿（16/3 → 19/0）——CI 的
  `c6c-check-all` 就是被这三条挂着的。

### 许可：仓库根新增 `LICENSE`（LGPL-2.1，逐字继承 tcc）

- `tcc/COPYING`（LGPL-2.1 全文）逐字复制为根 `LICENSE`：c6 是 TinyCC 的分支，
  主编译器（`tcc/`）及其修改按 tcc 原许可继承；GitHub 许可识别与 README 的
  License 徽章从此有据可依。`c6c/` 是自举重写、不复制 tcc 源码，仍按自己的
  MIT（`c6c/LICENSE`）；打包侧许可随 flavour 分发（`cmake/C6Install.cmake`），
  仓库根 `LICENSE` 也作为总许可声明随两种包安装；README「上游与许可」一节
  同步双许可作用域。

### 修复：tests2 全线飘红（隐式 int 告警误伤 `unsigned` 组合）与记分板死因点名

- `parse_typespec` 的隐式 int warning（tcc 口径 `type defaults to int`，为
  tests2/102_alignas 补的）原先挂在 `if (!base)` 分支上——该分支同时也是
  `unsigned` / `long` / `unsigned long` 这类**只选宽度**的组合的必经之路，
  于是 `stddef.h` 的 `typedef unsigned long size_t;` 也被当隐式 int 告警：
  每个 TU 的每个头文件 `unsigned` 族声明都多一条 warning（00_assignment 多
  220 行、101_cleanup 多 65797 行），tests2 118 条全红，`testflag` 的
  "stderr 干净 / 过滤空 / 没有 test 块"三条也被同一噪声打挂。改为只在
  `!saw_int`（完全不带类型说明符的真隐式 int）且非 c6 TU 时告警。
- `c6c/tests/tcc-tests2.sh` 完善错误提示：运行期超时/被信号杀死的用例不再
  只留 shell 一句 "Segmentation fault"，退出码被接住后在汇总里逐条点名
  （`运行期被信号 11 杀死（139=SIGSEGV…）`）；判定口径不变（上游只比输出），
  FAIL 结论的 diff 预览从 2 行加到 3 行。

### `-l<name>` 收下 + 数学/组库/线程同步的边角：回归 45 → 47 / 92

- `c6c/src/main.c6` 接受 `-l<name>`（`-lm` 最常见）并**不生效**：c6c 的产物是
  静态的，libc/libm 的常用面由 `c6c/lib/rt.c6` 自带；真缺符号时链接期照旧报
  「未定义的符号」，不会变成运行时炸。此前整批用例挂在「未知选项 '-lm'」上。
- `c6c/lib/rt.c6`：补 `atan2`（std/geo 卡在它）、`exp2`、`fdim`、`nextafter`；
  `getgrgid`（解析 `/etc/group`，`struct group` 按 glibc ABI 摆）；
  `sem_trywait`/`sem_timedwait`/`sem_getvalue`、`pthread_rwlock_tryrdlock`/
  `trywrlock`、`pthread_barrier_*`、`pthread_spin_*`。
- 回归：45 → 47 / 92（新增 `std-linalg`、`std-math3`，无回退）。`std-sys` /
  `std-thread` / `std-geo` 从"链不上"变成"跑起来但自检有差"。

### 运行时第二批 + `errno`：回归 42 → 45 / 92

- `c6c/src/main.c6` 预定义 `_GNU_SOURCE 1`（和 tcc 一个口径）：glibc 把
  `pthread_setname_np`、`cfmakeraw`、`strsignal` 这些藏在 `__USE_GNU` 后面，
  不开就「未声明的标识符」。
- `c6c/lib/rt.c6` 补第二批（能弱定义的一律 `weak`）：`opendir`/`readdir`/
  `closedir`/`rewinddir`（自己 decode `getdents64`）、`getrusage`、
  `tcsetattr`/`tcflush`/`tcdrain`、`pthread_self`（`gettid`）/`equal`/`detach`/
  `once`/`key_create`/`setspecific`/`getspecific`/`mutex_trylock`/`timedlock`/
  `cond_timedwait`/`rwlock_*`/`attr_setstacksize`/`setdetachstate`/
  `setname_np`（自己走 `prctl`，别的线程写 `/proc/self/task/<tid>/comm`）/
  `getname_np`、`sched_yield`、`symlink`/`link`/`readlink`/`fcntl`/`msync`、
  `getpwuid`/`getpwnam`、真的 `sigset_t` 位操作（`sigemptyset`/`sigfillset`/
  `sigaddset`/`sigdelset`/`sigismember`）、`sigpending`、
  `getaddrinfo`/`freeaddrinfo`/`gai_strerror`/`inet_addr`/`inet_ntoa`/
  `inet_pton`/`inet_ntop`（只认数字地址与 `localhost`，真域名如实返回
  `EAI_NONAME`）、`ferror`/`feof`/`clearerr`/`fileno`。
- **`errno` 真的会设了**：六个 `c6c_sys*` 薄壳统一在返回负数时
  `errno = -r`（返回值口径不变）。在这之前按 `errno == EINPROGRESS`/`EAGAIN`/
  `EINTR` 分支的代码永远走失败那条路——`std/net/tcp.c6` 的非阻塞 connect 就是
  这么被卡死的。`errno` 的定义按 `#ifdef errno` 分岔：系统 `<errno.h>` 是宏
  （`(*__errno_location())`）时用系统那份，c6c 自己的 `<errno.h>` 下给一个
  `weak` 定义。
- 回归：42 → 45 / 92，新增 `std-fsx` / `std-h2` / `std-wire` 全绿，没有回退。

### 回归换编译器跑：`C6_CC` + c6c 侧 42 个用例

- `tests/regression.sh` 的被测编译器从写死的 `$C6_TCC_DIR/c6` 改成 `$C6_CC`
  （默认值不变），98 处调用点统一替换；selfhost / c99selfhost 那几个拿 tcc
  **源码**自举的用例仍直接用 `$C6_TCC_DIR/c6`。于是 `C6_CC=c6c/build/c6c
  tests/regression.sh <用例>` 就整批换编译器跑。
- `c6c/tests/regression-c6c.list` 是「c6c 已经跑绿」的单一数据源，
  `c6c/tests/regression-c6c.sh` 跑这张表（`--all` 跑全部 std-* 量基线，也可以
  点名几个），CMake 目标 `cmake --build build --target regression-c6c`。
- `C6_ENABLE_TCC=OFF` 的构建不再一个回归用例都不注册：`cmake/C6Testing.cmake`
  把这张表注册成 CTest 用例（label `regression-c6c`，同时带 `c6c`）。
- `c6c/lib/rt.c6` 补了一批 POSIX 面，全部 `weak`（程序里同名强定义会盖掉，
  对应 tcc 走 libc.so.6 时的符号覆盖）：`poll` `nanosleep` `uname` `rmdir`
  `tcgetattr` `chdir` `sysinfo` `mkfifo` `fsync` `ftruncate`、
  `ntohs`/`ntohl`/`htons`/`htonl`、`cfmakeraw`，以及整族 socket（`socket`
  `bind` `listen` `accept` `connect` `send` `recv` `sendto` `recvfrom`
  `setsockopt` `getsockopt` `getsockname` `getpeername` `socketpair` `shutdown`）。
- 实测基线 38 → 42 / 92（新增 `std-async` / `std-async2` / `std-async5` /
  `std-crypto`）；缺口四类与下一轮顺序写在 `c6c/docs/todo.md` 第 209 轮。

### 共享库：`c6c -shared`（ET_DYN）

- `c6c -shared a.o b.o -o libx.so` 出共享库：`ET_DYN`、基址 0（VA 就是段内偏移，
  加载基址由 ld.so 选）、没有入口与 `PT_INTERP`、程序头 4 个。输入必须是 `.o`
  （`-shared lib.c6` 直接报错）；`-fPIC` / `-fpic` 收下不报错——native 后端出来的
  代码本来就位置无关（全局地址走 `lea rip+rel32` + 重定位），不需要另一套 PIC
  代码生成。
- `c6c/src/ld.c6`：`LD_BASE_VA` 从宏改成变量（静态 `0x400000` / 共享 `0`），新增
  `LD_SHARED` 开关；共享模式下跳过「找 `main`」「合成 `_start`」「把 ctor/dtor
  补进 `_start` 的 call」三步。数据里的绝对地址（字符串指针、初始化器、
  `.init_array` 的函数指针）变成 `.rela.dyn` 的 `R_X86_64_RELATIVE`（`ld_apply`
  记账 → `ld_dyn_plan` 定尺寸 → 落盘时逐条写）。定义的全局/弱符号进 `.dynsym`
  （函数 `STT_FUNC`、数据 `STT_OBJECT`，`st_shndx` 按 `.text`/`.data`/`.bss` 填），
  名字进 `.dynstr`，`DT_SONAME` = 输出文件名，`DT_INIT_ARRAY`/`DT_FINI_ARRAY`
  让 `__attribute__((constructor))` 在 `dlopen` 那一刻就跑。
- 产物末尾补一张 16 项**节头表**（`.text` / `.rodata` / `.dynstr` / `.dynsym` /
  `.hash` / `.rela.plt` / `.plt` / `.rela.dyn` / `.got.plt` / `.data` /
  `.init_array` / `.fini_array` / `.bss` / `.dynamic` / `.shstrtab`）：ld.so 不看
  它，但 GNU ld 把 `.so` 当**输入**时只认节头（没有就 `file in wrong format`），
  `readelf --dyn-syms` / `nm -D` 也靠它。
- 修好一处一直错着的 SysV `.hash`：`nchain` 少写一个字、`chain` 每位写成 `j+2`
  （应为 `j+1`）。静态可执行文件没人查这张表所以从没露馅，`dlopen` 一上来
  `dlsym` 就返回 NULL。
- 边界如实拒绝：共享库里的外部**数据**符号（`extern int optind;`）要走 GOT
  间接寻址，这一版还没做，直接报错而不是悄悄写 0；外部函数照旧走 PLT。
- 新增回归 `c6c/tests/shared-check.sh`（19 条，`cmake --build build --target
  sharedcheck`）：`ET_DYN` / 入口 0 / 无 `PT_INTERP` / 程序头 4 个 / `DT_SONAME` /
  `DT_INIT_ARRAY` / `RELATIVE` / 节头表齐全 / 导出符号 `T`+`D` /
  `dlopen`+`dlsym` 真调通且数据读写一致 / 构造器在 `dlopen` 时跑 /
  `cc -L … -l` 直接链也能跑 / 源文件与外部数据符号两条边界 / `-fPIC` 收下且
  默认仍是 `ET_EXEC`。

### 嵌入 API：`tcc_*` 兼容面补齐

- `c6c/include/tcc-compat.h` 以前只声明 13 个 `tcc_*`，现在与 tcc 公开嵌入头对齐
  （23 个 + 回调 typedef）：`tcc_set_error_func`（诊断整行交给回调）、
  `tcc_add_sysinclude_path`（等价 `-I`）、`tcc_list_symbols`（镜像里的符号与 VA）、
  `tcc_set_lib_path`（认 `<dir>/lib/rt.c6` 与 `<dir>/rt.c6`）都是真实现；
  `tcc_set_realloc` / `tcc_set_backtrace_func` 收下不动（arena 不可换、没有 `-b` 的
  运行期）；`tcc_add_library_path` / `tcc_add_library` / `tcc_add_symbol` 返回 -1 并把
  原因写进 `c6_strerror`（链接器没有 `-L`/`-l`、宿主地址注入要 JIT 重定位）。
  `tcc_relocate` 改成变参，一参数的新写法与老的两参数写法都收。
- `c6c/src/diag.c6` 新增 `diag_emit`：`diag_error`/`diag_warn` 与解析器的 `pa_error`、
  `pa_warn_tcc`（含「错误太多，停止」和「N 个错误，不写输出」那两行）全部改走它，
  所以设了回调之后编译诊断不再漏到 stderr；没设回调时输出字节与以前一致。
- 新增进程级守卫：同一个 `C6State` 编第二次一直是被拒的，但换一个新 state 再编会在
  `x64_sym` 里段错误（前端/后端/符号表都是文件级全局量）。现在同样如实拒绝，并提示
  「多次编译请每个编译 fork 一个子进程」。
- `c6c/tests/embed-check.sh` 的兼容面用例按 stage 分进程跑（`tcc_set_error_func` /
  系统头目录 + 列符号 / 如实拒绝的三件 / `tcc_set_lib_path` 真的换掉运行时），
  6 条 → 10 条，全绿。

### 产物正确性对拍：c6c 与 gcc 语义等价（非机器码逐字节）

机器码逐字节一致**不是**有效口径：c6c 用固定 `%rbp` 栈帧、gcc 有寄存器
分配，即便都 `-O0` 两种代码生成器也绝不可能产出同样的字节。真正与优化、
代码生成策略无关、能严格比的是三层：

- **预处理语义**：`c6c -E` vs `gcc -E` 对同一份用例，条件编译
  （`#ifdef`）、两层 `XSTR/STR`、`##` 拼接、函数式宏重复展开全部一致，
  差异只有空白与 `#line` 行标记（格式，非语义）。
- **行为等价**：`strlen/memcpy/memcmp` 等 8 组用例，gcc 全程与 c6c
  全程跑出相同的 `bad=0` 和退出码。
- **第三方链接可用**：c6c `-c` 出的 `.o` 交给系统 `gcc`/`ld`（带 crt+libc）
  链接，输出与退出码和 gcc 全程逐字一致——证明产物是标准 ET_REL，不是
  只能在 c6c 自链接器里活的私有格式。

一个重要发现（已确认非 bug）：c6c 的 `readelf -x .data` 初看全 0，是它的
ELF writer 让 `.text`/`.data` 的 `sh_offset` 重叠；c6c 自链接器按自己的
重定位表填数据，运行时值正确，系统 `ld` 链接也对。所以不能拿
`readelf -x` 当 c6c 产物正确性的判据。

**完整可运行内核二进制目前产不出，根因是 c6c native 后端不支持内联汇编**
（这是 C 前端的缺口，不是"只有汇编/ld 脚本"那么简单）。实测最小用例：
`unsigned long rd(void){ asm volatile("rdtsc":"=a"(x)); … }` 和
`asm volatile("wrmsr"::"c"(m),"a"(lo),"d"(hi))` 经 `c6c -c` 编出的 `.o`
反汇编里**一条 `rdtsc`/`wrmsr` 指令都没有**——`rd()` 只剩栈帧操作加一次
野内存读，`wrmsr()` 直接是空函数；gcc 对照正确生成 `0f 31`/`0f 30`。
也就是说那 999 个"零诊断通过"的内核 `.o`，凡是含内联汇编的函数
（`cpuid` 103 处、`inb/outb` 94 处、`rdtsc` 17 处、`swapgs`/`cli`/`sti`/
`rdmsr`/`wrmsr` 等，分布在至少 22 个内核 TU）**语义都是错的**——
零诊断只证明"语法/类型过了"，不证明"代码生成正确"。这是从"编译通过"
到"内核能跑"之间真正的、尚未跨越的坎。

其余是次要工程缺口（汇编阶段、ld 脚本、kbuild 集成、host 工具依赖），
但即使全补上，不支持内联汇编的内核也跑不起来。

### C 前端：Linux 7.4-rc3 真实构建集 **999/999 全部通过**

把 c6c 当内核 C 前端推进到完整可用：`/tmp/real_c.txt`（`make -n` 抽出的
1016 个真实参与编译的 `.c`）里，**999 个内核 TU**（`lib/`、`mm/`、`fs/`、
`kernel/`、`arch/x86/`、`drivers/base/`…）在
`-ffreestanding-kernel -nostdinc -include kconfig.h -include autoconf.h -D__KERNEL__`
下全部零诊断产出 `.o`；剩余 17 个是 `scripts/mod/` 与 `tools/objtool/`
宿主工具（用标准 libc / elf.h / fnmatch.h 另一套 include，kbuild 里由
HOSTCC 编，不在内核 C 前端口径内）。

这一轮补的洞：空指针常量按"值为 0 的整型常量表达式"判（`__is_constexpr()`
不再恒 0，`struct_size()`/`DEFINE_FLEX()` 因此能编过）、
`__builtin_memset/memmove` 内建不再被文本宏抢先、`(unsigned long)(&a[i])`
地址常量、typedef 指针基类型下的函数指针声明符、区间设计符表达式下界、
按需扩容的大初始化器缓冲区、设计符指针数组的长度计算、以及补齐
`generated/uapi`、`arch/*/include/asm/trace` 等真实 include 路径。

验收：
- `cmake --build wt-out --target fast` → rc=0（前端回归 89 通过 / 0 失败；
  c-testsuite 149/150；tests2 意外失败 0）
- `cmake --build wt-out --target selfhost` → rc=0（fixpoint 逐字节相同）
- `/tmp/kall2.sh $PWD/c6c/build/c6c` → **999 / 999 内核 TU**（17 宿主工具 out-of-scope）

### 验收：干净 chroot / Arch 打包环境下的四处假红

在 Arch 容器里按 `c6-git` 的 `extra-x86_64-build` 流程（`check()` 就是裸 `ctest`）
跑了一遍，四处"看着是代码坏了、其实是验收脚本自己"的红：

- `c6c` 的隐式 int 告警（`type defaults to int`）以前只要 `parse_typespec()` 没
  解析出 base 就发，而 `int` / `unsigned long` / `signed short` 这些**只有修饰符**
  的写法也是走到那里才补出 base 的——一条 C TU 上固定刷 218 条（bundled 头里的
  声明），tests2 的输出比对整片判"不符"。现在两个判据：`saw_int`（见过 int /
  long / short / unsigned / signed 之一就不算隐式 int）+ 必须真的站在对象声明符
  上（名字后面跟 `;` `=` `,` `[`）。后者是照 tcc 的 `decl()` 来的：函数声明/定义、
  旧式（K&R）形参表、强转类型名都不发（`60_errors_and_warnings.c` 的
  `test_default_int_type` 就把 `n;`（warn）与 `f();`（don't warn）并排摆着）。
  修完 `c6c-tests2` 从"意外失败 118"回到"意外失败 0"（本机 gcc 作 oracle 时）。
- `tests/run-errbase.sh` 的模块清单以前用 `grep -r` 扫整个源码树，protoc6 写进
  `<build>/tests/std-protobuf/pb/demo/*.c6` 的**生成头**会被当成新模块，
  "提交的表是不是最新"因此永远判过期——真跑过一遍 `std-protobuf` 之后 `errcheck`
  必红。改成：版本库根 == 源码根时用 `git grep`（只看版本库里的文件，产物天然不
  在内），否则退回按目录扫并排掉 `build/`。只看
  `git rev-parse --is-inside-work-tree` 不够：源码树被放在**别的**仓库里时（AUR 的
  PKGBUILD 目录 clone 在 `/startdir`、源码解压到 `/startdir/src/c6` 就是这样）它也
  答 true，吐出来的是外层仓库的空清单。
- `c6c/tests/run-tests.sh` 的前端 sweep 会把 `tests/protobuf/roundtrip.c6` 也
  `-fsyntax-only` 一遍，而它 include 的是 protoc6 生成的头，这一层没有生成步骤，
  100% 报"找不到头文件"（`c6c: tests 前端 通过 123 / 失败 1`）。改成像
  `tests/errors/` 一样跳过——生成 + 编译 + 运行本来就是 c6 那条 `std-protobuf`
  用例（`tests/regression.sh` 先跑 `tools/protoc6` 再用 `-I <out>/pb` 编）。这条
  判断要放在 `-fsyntax-only` **之前**，否则失败在前端就已经记上了。
- `llvmtest`：找不到 `llc` 时 `cmake/C6C.cmake` 照样注册这条用例，聚合目标里也
  照样依赖它，于是干净 chroot（没装 LLVM）里 `check-all-c6c` 直接红，报的是
  `timeout: failed to run command 'C6C_LLC-NOTFOUND'`。现在找不到 llc 就不注册、
  聚合目标里摘掉、配置阶段留一行 status；`c6c/tests/llvm-diff.sh` 自己也如实跳过，
  单独跑也不会假红。

### 运行期：`memcpy` 走 `rep movsb`（1 GiB 吞吐 0.083 → 6.95 GB/s）

- `src/asmblob.c6` 加一块 10 字节跳板 `__c6_memcpy_rep`
  （`mov %rdi,%rax; cld; mov %rdx,%rcx; rep movsb; ret`），三个后端按各自办法嵌入：
  native 直接发字节，C99 / LLVM 发同一段 GAS 文本（`c99_blobs` / `llvm_blobs` 早就
  支持，这是第十一个 blob）。
- `lib/rt.c6` 的 `c6c_mem_copy`（`memcpy` / `realloc` / `strdup` 的共同口子）按
  `C6C_MEMCPY_REP_MIN = 16` 分叉：小块走 8 字节块循环，大块走 `rep movsb`。
- 为什么要机器码：c6c 没有优化器，locals 全在帧槽里，C 写的拷贝循环每个元素都要过栈
  ——逐字节 0.083 GB/s、8 字节块 0.62 GB/s、32 字节展开 0.69 GB/s，只有 `rep movsb`
  能跑满内存带宽（本机 6.95 GB/s，同口径 glibc `memcpy` 7.96 GB/s）。443 KB 的镜像
  拷贝从 5.3 ms 降到 0.065 ms。
- 小拷贝不划算（`rep` 有约 14 ns 启动开销），阈值取实测交叉点 16 字节。
- **编译速度不变慢**（硬要求）：stage0 `-o` hello 56.2 → 55.6 ms、自编译 585.9 → 581.0 ms
  （都在噪声内、略快）；**自举版编译器（`c6c2`，libc 就是 `rt.c6`）自编译 2684 → 2070 ms，
  快 22.9%**。
- 门禁：`selfhost` fixpoint 逐字节相同、`c99-diff` 51–0、`llvm-diff` 51–0、
  `run-flag` 15–0、`bcheck` 9–0、`embedcheck` 6–0、`lint` 全绿。
- 还没做的：`memset`（0.10 GB/s）与 `memcmp` / `strlen` / `strcmp` 仍是逐字节循环，
  `data_alloc` 每次分配都要 `memset`，量级可能比 `memcpy` 更大，另开一项处理。
### 共享库：`c6c -shared`（ET_DYN）

- `c6c -shared a.o b.o -o libx.so` 出共享库：`ET_DYN`、基址 0（VA 就是段内偏移，
  加载基址由 ld.so 选）、没有入口与 `PT_INTERP`、程序头 4 个。输入必须是 `.o`
  （`-shared lib.c6` 直接报错）；`-fPIC` / `-fpic` 收下不报错——native 后端出来的
  代码本来就位置无关（全局地址走 `lea rip+rel32` + 重定位），不需要另一套 PIC
  代码生成。
- `c6c/src/ld.c6`：`LD_BASE_VA` 从宏改成变量（静态 `0x400000` / 共享 `0`），新增
  `LD_SHARED` 开关；共享模式下跳过「找 `main`」「合成 `_start`」「把 ctor/dtor
  补进 `_start` 的 call」三步。数据里的绝对地址（字符串指针、初始化器、
  `.init_array` 的函数指针）变成 `.rela.dyn` 的 `R_X86_64_RELATIVE`（`ld_apply`
  记账 → `ld_dyn_plan` 定尺寸 → 落盘时逐条写）。定义的全局/弱符号进 `.dynsym`
  （函数 `STT_FUNC`、数据 `STT_OBJECT`，`st_shndx` 按 `.text`/`.data`/`.bss` 填），
  名字进 `.dynstr`，`DT_SONAME` = 输出文件名，`DT_INIT_ARRAY`/`DT_FINI_ARRAY`
  让 `__attribute__((constructor))` 在 `dlopen` 那一刻就跑。
- 产物末尾补一张 16 项**节头表**（`.text` / `.rodata` / `.dynstr` / `.dynsym` /
  `.hash` / `.rela.plt` / `.plt` / `.rela.dyn` / `.got.plt` / `.data` /
  `.init_array` / `.fini_array` / `.bss` / `.dynamic` / `.shstrtab`）：ld.so 不看
  它，但 GNU ld 把 `.so` 当**输入**时只认节头（没有就 `file in wrong format`），
  `readelf --dyn-syms` / `nm -D` 也靠它。
- 修好一处一直错着的 SysV `.hash`：`nchain` 少写一个字、`chain` 每位写成 `j+2`
  （应为 `j+1`）。静态可执行文件没人查这张表所以从没露馅，`dlopen` 一上来
  `dlsym` 就返回 NULL。
- 边界如实拒绝：共享库里的外部**数据**符号（`extern int optind;`）要走 GOT
  间接寻址，这一版还没做，直接报错而不是悄悄写 0；外部函数照旧走 PLT。
- 新增回归 `c6c/tests/shared-check.sh`（19 条，`cmake --build build --target
  sharedcheck`）：`ET_DYN` / 入口 0 / 无 `PT_INTERP` / 程序头 4 个 / `DT_SONAME` /
  `DT_INIT_ARRAY` / `RELATIVE` / 节头表齐全 / 导出符号 `T`+`D` /
  `dlopen`+`dlsym` 真调通且数据读写一致 / 构造器在 `dlopen` 时跑 /
  `cc -L … -l` 直接链也能跑 / 源文件与外部数据符号两条边界 / `-fPIC` 收下且
  默认仍是 `ET_EXEC`。

### 嵌入 API：`tcc_*` 兼容面补齐

- `c6c/include/tcc-compat.h` 以前只声明 13 个 `tcc_*`，现在与 tcc 公开嵌入头对齐
  （23 个 + 回调 typedef）：`tcc_set_error_func`（诊断整行交给回调）、
  `tcc_add_sysinclude_path`（等价 `-I`）、`tcc_list_symbols`（镜像里的符号与 VA）、
  `tcc_set_lib_path`（认 `<dir>/lib/rt.c6` 与 `<dir>/rt.c6`）都是真实现；
  `tcc_set_realloc` / `tcc_set_backtrace_func` 收下不动（arena 不可换、没有 `-b` 的
  运行期）；`tcc_add_library_path` / `tcc_add_library` / `tcc_add_symbol` 返回 -1 并把
  原因写进 `c6_strerror`（链接器没有 `-L`/`-l`、宿主地址注入要 JIT 重定位）。
  `tcc_relocate` 改成变参，一参数的新写法与老的两参数写法都收。
- `c6c/src/diag.c6` 新增 `diag_emit`：`diag_error`/`diag_warn` 与解析器的 `pa_error`、
  `pa_warn_tcc`（含「错误太多，停止」和「N 个错误，不写输出」那两行）全部改走它，
  所以设了回调之后编译诊断不再漏到 stderr；没设回调时输出字节与以前一致。
- 新增进程级守卫：同一个 `C6State` 编第二次一直是被拒的，但换一个新 state 再编会在
  `x64_sym` 里段错误（前端/后端/符号表都是文件级全局量）。现在同样如实拒绝，并提示
  「多次编译请每个编译 fork 一个子进程」。
- `c6c/tests/embed-check.sh` 的兼容面用例按 stage 分进程跑（`tcc_set_error_func` /
  系统头目录 + 列符号 / 如实拒绝的三件 / `tcc_set_lib_path` 真的换掉运行时），
  6 条 → 10 条，全绿。

### 打包：默认包里带上自举编译器 `c6c`

- `cmake/C6Install.cmake` 把 c6c 的数据文件从 `C6_ENABLE_TCC=OFF` 分支里挪出来，
  默认配置（tcc 在）也把自举编译器装成 `bin/c6c`，与 tcc 版 `c6` 并存；没有 tcc
  时它仍是 `bin/c6`，另外多一个同内容的 `bin/c6c`，两种配置的落点因此一致。
  以前 DEB / RPM / TGZ 三种包里根本没有 c6c，只有 `-DC6_ENABLE_TCC=OFF` 才装得出来。
- 新开关 `C6_INSTALL_C6C`（默认 `ON`，只在 tcc 在时起作用）：关掉就只装 tcc 版 `c6`。
- 二进制必须跟它自己的数据成套：c6c 按 `argv[0]` 找 `<bin>/../lib/c6/include`
  （自带头文件）与 `<bin>/../lib/c6/rt.c6`（自带运行时），所以 `lib/c6/` 跟着
  `bin/c6c` 一起装——只装二进制的话它连 hello 都编不出来，只会报「找不到自带
  运行时 lib/rt.c6」。
- `cmake/c6-check-install.cmake.in` 除了核对落点，还用暂存树里的 `bin/c6c` 真编一个
  程序并运行（退出码 91，同时用到自带头文件与 rt.c6）；`c6c/tests/pkgcheck.sh` 的
  安装清单加上 `bin/c6c` 并单独验一遍它的自找路径；CI 的打包步骤对 DEB / RPM / TGZ
  逐个断言 `usr/bin/c6c` 与 `usr/lib/c6/rt.c6` 在包里。

### 打包：没有 tcc 也能出包（`c6c` flavour）

- `cmake/C6Packaging.cmake` 以前在 `C6_ENABLE_TCC=OFF` 下直接 `return()`——「没有
  tcc 就没有可打的包」。现在两种 flavour 都能打：默认出 `c6` 包（tcc 版编译器 +
  `libtcc`），`-DC6_ENABLE_TCC=OFF` 出 `c6c` 包（自举编译器 + `libc6c` + `lib/c6/`，
  没有一行 tcc）。包名、描述、许可证（LGPL-2.1 vs MIT）、`/usr/share/doc/<名>` 与
  `Provides` / `Conflicts` 都跟着 flavour 走；新开关 `C6_PACKAGE_NAME` 可覆盖包名。
- 文档安装从 tcc 分支里挪出来：`C6_ENABLE_TCC=OFF` 以前一份文档都不装，现在 c6c 包
  也带 `share/doc/c6c/`（`docs/` 的 33 篇 + `README.md` / `CHANGELOG.md` /
  `copyright`，其中 copyright 是 c6c 自己的 MIT，不是 tcc 的 `COPYING`）。
- CI 新增 `package c6c-only (DEB|RPM|TGZ)` 作业：构建 c6c、打包、逐项断言「有
  `usr/bin/c6`、`usr/bin/c6c`、`lib/c6/rt.c6`、`libc6c.a`、`libc6c.so`、
  `share/doc/c6c/docs/README.md`」与「没有 `usr/lib/tcc`、`libtcc.a`、`libtcc1.a`、
  `usr/bin/tcc`、`tcc-doc`、`tcc.1`」，产物作 `c6c-packages-*` artifact 上传。
  Release 里发的仍是 `c6` 包：等 c6c 的能力缺口（`-shared`/`-fPIC`、libtcc 兼容面、
  `tests/regression.sh` 的 91 个用例迁移）补齐再换默认。

## 0.6.2 — 2026-11-16

### protobuf：线格式运行时 + `protoc6` 生成器

- 新增 `std/data/protobuf.c6`（`std.data.protobuf`，err 号段 `0x6179`）：零分配的线格式
  读写——`pb_writer`/`pb_reader`、`PbWriter` 的 `write_key`/`write_tag_*`/`write_fixed*`/
  `write_str`/`put`/`mark`/`mark_end`、`PbReader.next` + `PbField.as_*`、`skip`（未知字段
  与 group 配对）、`packed` 迭代器 `PbIter`。4 个 `test` 块覆盖规范向量（`08 96 01` /
  `12 07 testing` / 嵌套 / packed）、zigzag 与 10 字节负数、坏数据与写端容量、尺寸回填。
- 新增 `tools/protoc6`：`protofile.c6` 做 `.proto` 的解析与校验（proto2/proto3、嵌套消息
  与枚举、`map`、`oneof`、`packed`/`default`、19000-19999 保留号、重号/重名/未解析类型），
  `protoc6.c6` 生成 C6 结构体与 `init`/`size`/`encode`/`decode`（proto3 隐式 presence、
  proto2 required 位图与默认值、repeated/map 固定容量、未知字段与线型不符都跳过、解码
  全有或全无、递归消息类型在生成阶段报错）。
- 用例：`tests/protobuf/{addressbook,basic,packed,maponeof}.proto` + `roundtrip.c6`（黄金
  字节、全类型往返、proto2 默认值与 required、map/oneof/未知字段、失败路径）；回归用例
  `std-protobuf`（进 `C6_STD_TARGETS` / `C6_TEST_ALL`）先编 `protoc6`、生成、跑 `-test`，
  再跑集成示例 `examples/stdprotobuf.c6`。
- `std/data/protobuf.c6` 补上 `ok()`（读端与 `PbIter` 各一个），`errbase.def` 与
  `docs/reference/grammar.md` §8.1 的号段表同步。

### CI：发版说明直接取自版本提交的正文

- release job 的正文改成取**版本提交**（主题正好是 `c6 <VERSION>`）的正文：发版
  时在那条提交里写「改了什么、怎么验收的」，CI 只做取用、排版，末尾追加产物清单
  与 sha256sum 校验方法。找不到版本提交时退到最后一个动 VERSION 的提交；正文为空
  时退到**附注 tag** 的注解（轻量 tag 的 `%(contents)` 会回落到它指向的提交消息，
  那不叫版本描述，所以只认附注 tag）。标题仍是 tag 注解的首行。
- package job 把「版本提交存在且正文非空」提到打包前校验——三种包都打完才在最后
  一步红太浪费。CHANGELOG 段落的校验保留：它仍是给人看的变更史，并且随包装进
  `/usr/share/doc/c6/`。
- 发版四件事写进文档（README「打包与发布」、`docs/reference/cli.md`、
  `docs/README.md` 维护约定）：根 `VERSION`、CHANGELOG 一段、`c6 <版本>` 提交、
  `v<版本>` tag。

### 打包侧：Arch build log 的三类告警清零

- `c6c/src/parse.c6` 里 `AGG_CAP0` 被定义了两次（1024 给聚合成员表、64 给
  struct 体成员数组）——后者改名 `AGG_MEM_CAP0`，两个不同的初始容量不再共用
  一个名字（改一个不会悄悄影响另一个）。
- `c6c/src/lex.c6` 的 `Tok.syn` 改成 `const char *`、`tok_syn()` 的参数跟着改：
  `-Wdiscarded-qualifiers` 那条告警消失（token 的文本从不原地改写），顺手去掉
  三处 `(char *)` 强转。
- `tcc/tcc-doc.texi` 的 Top 节点去掉 `(dir)` 前后指针：texinfo 7 生成
  `tcc-doc.html` 时不再报「no HTML cross-references entry found for `dir'」。

验收：本机 cmake 全量构建（stage0 = tcc/c6）零告警、`ctest -L c6c -LE perf`
5/5；Arch 容器（gcc 16.2.1 + texinfo 7.3）重编 build log 零告警、
`tcc-doc.html` 照常生成。

## 0.6.1 — 2026-11-16

### 修 `async` / `async_frame` 的段错误：退役的协程槽把还在用的栈给了下一个协程

- 现象：CI 的 `no-tcc` job 和 Arch 打包的 `check()` 都在 `c6c-check-all` 上红，
  `c6c: 跑不通的： async async_frame`；core 里 `rip = 0`，崩点落在一段协程栈上。
- 根因：`c6c_co_retire()` 只看 `exited` 标志——那是协程线程自己在 epilogue 里置
  的，置完它还要**站在自己的栈上**跑 `c6c_co_give()` 和 `exit`。这时候槽已经挂回
  空闲链，下一个协程把同一份栈从顶上铺开，旧线程 `ret` 出去的返回地址就成了 0。
  负载越高越容易撞上（多任务抢 CPU 时，"置完标志"到"真的退出"这个窗口被拉长）。
  0.6.0 里把它当成"限流没做好"的次生现象，其实限流只影响撞上的概率。
- 复现：本机 20 个实例并发跑 `tests/async.c6` → 8/20 段错误（顺序跑 20/20 通
  过）；把"退役时先不复用槽"当实验 → 40/40 通过，确认就是栈复用。
- 修法：
  - `__c6_co_spawn` 多收一个 `ctid`，同时当 clone 的 ptid/ctid：协程线程带
    `CLONE_CHILD_SETTID|CLONE_CHILD_CLEARTID` 起，线程一退出内核就把 `c->tid`
    清零并 futex 唤醒。
  - `c6c_co_retire()` 等 `c->tid` 变 0（每轮最多 10 ms、上限 200 轮）才把槽挂回
    空闲链；等不到就不挂回——漏一个槽好过两个线程共用一份栈。
  - `__c6_co_entry` 交令牌前先把 `resumer` 存进本地，不再读可能已被复用的槽字段。
- 验证：48 个实例并发跑 `tests/async.c6` → 48/48；CPU 打满时顺序跑 12/12；
  `async_frame` 32 并发 → 32/32；`ctest -L c6c -LE perf` 全绿（含 `c6c-check-all`）。

### CI：两条"只在一台机器上红"的假失败

- `dyn-check.sh` 解析 `readelf` 的 `Elf file type is` 时没锁 locale：开发机是
  `zh_CN.UTF-8`（输出 `Elf 文件类型为 EXEC`），runner 是 C locale，同一条断言在
  一处红一处绿。现在 `readelf` 走 `LC_ALL=C` 包装，正则只认英文口径。
- `ci.yml` 把 `CMAKE_INSTALL_PREFIX: /usr` 设成了**全局环境变量**：CMake 会把它
  当默认 prefix 带进 `pkgcheck` 的嵌套 configure，Debian 的 GNUInstallDirs 于是把
  libdir 算成 `lib/x86_64-linux-gnu`（期望 `lib`），`pkgcheck` 报"安装树缺 7 个
  文件"。现在每个 job 在自己的 configure 里显式传 `-DCMAKE_INSTALL_PREFIX`，
  `pkgcheck` 里再钉一个 `-DCMAKE_INSTALL_LIBDIR=lib`。

### 打包侧：失败要能查，门槛要留余量

- `tests/tcc-tests2.sh` 的"意外失败 N"原来只有 `VERBOSE=1` 才打名字，AUR 的日志
  里就只剩一个数字。现在无条件打出每条的名字和结论（`LINK` / `CERR` / `FAIL`）。
- `bench/thresholds.json` 的 `max_rss_mb` 32 → 40：32 是在 Ubuntu/gcc 13 上定的
  绝对口径，Arch（gcc 15 -O3 + glibc 2.42）实测 `native:tcc.c` 33 MB 直接假红。
  40 MB 仍能挡住 2 倍级别的真退步。

### 构建：`c6c/Makefile` 全部转成 CMake target

- `make -C c6c check-all` 这一套入口没了，改成 `cmake --build build --target
  fast` / `--target check-all-c6c` / `--target dyncheck` …：脚本、数字、失败口径
  都不变，只是入口收敛到 CMake。打包脚本按 target 名调用即可（下面两条新门禁就是
  这批 target 的聚合）。

### 新增 `fast` / `check-all-c6c`：c6c 替换 c6 的两条门禁（含第三方语料）

- 现状：仓库的门禁只有 c6 那一条（`cmake --build build --target check-all`，
  被测编译器是 `tcc/c6`）；c6c 只有 `check-c6c` 一个 ctest 入口，且没有"改一行
  先跑一遍"的快车道。
- 新增两个 CMake 聚合目标，被测编译器换成 **c6c 自己**：
  - `cmake --build build --target fast` —— 快速门禁，实测 ≈40 s：`lint` +
    `unit`/`irtest`/`hello` + `ctest`/`runflag`/`testflag` + 外部语料 `c99suite`
    （`third_party/c-testsuite` 150 条）+ 上游 `tests1-check`/`tests2-check` +
    `llvmtest`。
  - `cmake --build build --target check-all-c6c` —— 全量门禁，实测 ≈4 min：
    `c6c/Makefile` 的 `check-all`（自举 fixpoint / 三后端 / std 377 / tests /
    诊断 316 / `c99suite` / `build-tcc` 里 c6c 编出上游 tcc 再跑上游 tests2 与
    第三代 selfhost）再加 `tests1-check`、`tests2-check`。
- 第三方测试集是这两条门禁的一部分，不是可选装饰：c-testsuite（`c99suite`）、
  tcc 上游 `tests1` / `tests2`，以及 c6c 编出的 tcc 再跑上游 tests2。
- 实现：CMake 的 `fast` target（`check-all` 依赖的子集，注释里列了挪出去
  哪几条及各自耗时；0.6.0 时是 `c6c/Makefile` 的 `fast`，见上面"构建"一节），所以 `make -C c6c fast` 与
  `--target fast` 跑的是同一套脚本、同一批数字；`ctest -R '^c6c-'` 那套
  （`check-c6c`）不变。

### `make -C c6c check-all` 不再卡死：`-j` 以前在 dash 下等于没限流

- 现象：`check-all` 在小机器/CI 上偶发"卡死"，或者跑到一半出现一整轮
  "跑不通的： async"；`-j N` 调小也看不出区别。
- 根因（两条，都跟并发有关）：
  1. 五个用例驱动的限流写的是 `if [ "$(jobs -p | wc -l)" -ge "$JOBS" ]`。
     `$(…)` 是**子 shell**，dash（Ubuntu 的 `/bin/sh`）里它看不见父 shell 的
     作业表，`jobs -p` **恒为空** → 计数恒为 0 → 限流从来不会触发。于是
     `c99suite` 把 150 条用例、`test` 把 130 多个 `.c6`、`stdtest` 把 377 个模块
     一次性全起起来；每条背后还有 gcc/cc/被测程序。44 核开发机上看不出来，
     2~4 核的 runner 或笔记本上直接把机器拖进 swap——表现就是"卡死"，
     对负载敏感的 `async` 系列还会真的段错误（本机复现：`-j 2` 峰值 21 个
     c6c 同时跑，`async` 挂）。
  2. 编译器调用、被测程序的运行**没有任何时间上限**（只有少数几处有
     `timeout`，而且都是不带 `-k` 的）。任何一个 `c6c` 在输入上死循环、
     或者被测程序接了/屏蔽了 SIGTERM，`timeout` 的 SIGTERM 就不生效，
     整轮验收永久挂在那里。
- 修法：
  - 五个驱动（`c99-suite` / `run-tests` / `diag-tests` / `std-tests` /
    `tcc-tests2`）把限流换成**自己数批次数**（`nrun` 累加、满一批 `wait`
    后清零），POSIX sh 下都成立；实测 `-j 3` 峰值就是 3 个 c6c 进程。
  - 所有 `timeout` 一律带 `-k`（先 SIGTERM，几秒后 SIGKILL）；`c99-suite`
    / `run-tests` / `diag-tests` / `std-tests` / `tcc-tests2` / `tcc-self-check`
    的**编译器调用**也加了上限（`C6C_TMO`，默认 120 s；`tcc-self-check` 编
    tcc.c 是 300 s），`c99-diff` / `llvm-diff` 的三步编译和两边程序运行同样
    有上限。卡死会被判成一条失败，而不是把 check-all 挂住。
- 顺手修掉：
  - `c99-suite.sh`：结论缺失（子进程被打死）以前会被 `[ -f "$v" ] || continue`
    静默跳过——挂掉的用例从总数里消失，闸门反而变绿。现在先占位 `MISS`，
    汇总时单列并挡闸门；编译超时单列 `TMO`（也挡闸门），运行超时不再笼统
    记成"退出码 124"。
  - `std-tests.sh`：编译失败但没有诊断输出（多半是超时）时，`r.$i` 是空文件，
    汇总按"通过"算——现在算失败。
  - `run-tests.sh` / `diag-tests.sh`：没有结论的用例单列出来并算失败
    （以前直接 `continue`）。
  - `llvm-diff.sh`：`tests/c/llvm-only.txt` 非空时 `skip=$((skip+1))` 撞上
    `set -u`，脚本在第一条上就 "skip: unbound variable" 死掉。

## 0.6.0 — 2026-11-15

这个发布号的内容是**语言层 C99 收口**：先引一份外部标准用例当闸门，再把闸门和
自查扫出来的"非库层面"缺陷逐类修掉——每类都留了回归用例，三后端逐字节对齐，
自举 fixpoint 不变。

### 外部标准用例闸门：`third_party/c-testsuite` + `make c99suite`

- 引入 scc 的 c-testsuite（`single-exec` 150 条 portable 单文件用例，ISC，
  上游 `5c72756`），原样口径：编出可执行 → 跑 → stdout+stderr 逐字节比。
- `c6c/tests/c99-suite.sh` 把每条判成 PASS / LANG（前端编不过）/ OUT（输出不符
  或退出码非 0）/ LIB（链接缺符号）/ STALE（gcc 也对不上）/ SKIP / N/A（超出口径，
  登记在 `tests/c99-out-of-scope.txt`），**闸门只看 LANG+OUT**，接进 `check-all`。
- 当前：通过 **149** / 语言层失败 0 / 输出不符 0 / 超出口径 1（`00046` 是 C11 的
  匿名成员）。`1f26c69`

### 语言特性补齐

- **`_Complex`**（C99 6.2.5p11）：表示成两个分量的普通结构体，sizeof/对齐/按值
  传参/返回全走现成的聚合路径，**三个后端一行没改**；`+ - * /`、一元负号、
  `==`/`!=`、实数↔复数转换、复合赋值、初始化器（局部/全局）、GNU 的
  `__real__`/`__imag__`（可读可写）。`_Imaginary` 和 gcc 一样明确报"没实现"。`aab7186`
- **变长数组**：`sizeof v`（不带括号也要能过）、多维 VLA（块作用域：stride 在
  声明处算成 vreg 记进 `Sym`，`b[i][j]` 按运行期 stride 缩放）、多维 VLA **形参**
  （`int a[n][m]`：形状在声明符上留一份，函数入口按形参值现算 stride）。`0d64333`
  `6529d65` `b24b574`
- **三字符组**（6.4.6）：读文件那一刻就地改写源缓冲，行长拼接/注释/字符串/`#`
  指令/诊断行号看到的都是换好的文本。`0bfca23`
- **`-std=c89|c99|c11`**（含 gnu 变体）：`__STDC_VERSION__` 跟着给，c89 里不定义。
- **宏实参个数**（6.10.3p4）：多给少给都报诊断；`E()`、单形参宏的 `F()`、变参宏
  不给可变部分这三个边界按"空实参"放行。`0bfca23`
- digraph、标识符 UCN、`_Pragma` 同样是这一轮补的。

### 语义修正（都是"合法 C99 但算错/被拒"）

- `_Bool` 的转换（6.3.1.2）：任何标量转 `_Bool` 都是"和 0 比"，浮点源用浮点比较。
  `0d64333` `9d8baa9`
- 位域成员初始化器：按位宽/位偏移落值，不再"写整个字节"；指定初始化器按位偏移
  挑叶子。`0d64333`
- 常用算术转换里的除法/取模：`long / unsigned int` 是**有符号**除法（6.3.1.8）。
  `ae6c544`
- union 的指定初始化器按**那个成员**的类型落值（`.f = 1.0f` 存位模式）。`ae6c544`
- 全局/静态初始化器里的地址常量：`&A[i]`、`A + 2`、`&s.x`。`0cc349a`
- 复合字面量的后缀：`(struct P){1,2}.y`、`(int[]){7,8}[1]`。`7ff99c6`
- 下标交换律：`1[a]`、`i[a]` 等价 `a[i]`（6.5.2.1p2）。`7ff99c6`
- 宽字符串 `sizeof(L"abc")` 按 wchar_t 宽度；单字符常量 `'\377'` 是 -1
  （6.4.4.4p10）。`7ff99c6`
- 一元 `+` 的整型提升（6.5.3.3p2），`_Bool` 也提升。`bfd7169`

### 三后端一致性（后端缺陷）

- **LLVM 后端的变参**：以前 `va_start`/`va_arg` 落在"函数入口自己的 `%ap`"上，
  前端那个 `va_list` 从没初始化——`printf("%d", 7)` 印 0、转发 va_list 直接崩、
  `llc -O0` 段错误。现在 va_start 作用在前端对象上，va_arg 手写 SysV 取字。`65fecc4`
  另外 emit 的是**不带版本后缀**的 `llvm.va_start`：`.p0` 那个名字只有 LLVM 19
  认，CI 上的 llvm-18 会把它当外部函数、51 条用例全挂在链接阶段。`e87f0f5`
- **C99 输出后端的聚合按值返回**：以前返回被调方帧里那个临时对象的地址，
  调用方拿到就失效（`gcc -O1` 起读出垃圾），改走"调用者给槽"。顺带修好零形参
  函数返回聚合（`struct P f(void)`）那条最常见的写法。`c2dca23` `6529d65`
- **C99/LLVM 后端的窄整型载入**：char/short/int 必须符号扩展，否则 `-1` 变
  4294967295，除法/右移/int→double 一起错。`e9a8c6d`
- LLVM 后端的"终结指令后面接指令"（cleanup/goto 密集的代码编不出 IR）。`df9fe9c`

### 语料与验收

- `c6c/tests/c/` 扩到 **51** 条，覆盖上面每一类：`complex` `vla_multi` `vla_param`
  `struct_return` `trigraph` `varargs` `c99-semantics` `arith_conv` `union_init`
  `postfix_lit` `widecharlit` `global_addr` `realworld` `c99_pp` `c99_init`
  `regress_all`（把本轮十条真缺陷合成一条回归）等；`llvm-only.txt` 变成空表。
- `make -C c6c check-all` 一条命令：自举 fixpoint 逐字节相同、tests 前端 124/0 +
  跑通 67/0、std 377/377、编译期诊断 316/316、C99 51/51、LLVM 51/51、
  c-testsuite 闸门绿、c6c 编出的 tcc 跑 tests2 通过 118。
- 文档：`c6c/docs/acceptance.md` 新增"语言层 C99 的收官状态"，`c6c/docs/todo.md`
  把每一类修复和**仍然不支持**的形态都记了卡点。`d4c9dba`

### 仍然不支持（明确报错，不是静默算错）

- 指向变长数组的指针 `int (*p)[m]`：运行期 stride 没有地方放；建议写数组形参
  `int p[][m]` 或自己按 `p[i * m + j]` 算。
- 多维 VLA 形参里 stride 是复杂表达式（目前只支持形参名/常量）。
- 库层面（"库不管"口径）：runtime printf 的 `%f` 定点格式化在 |值| ≥ 2^64 时印
  `0.0`（同一个值用 `%e`/`%g` 是对的）。

### 顺手修掉 v0.3.0 tag 上 CI 红的两处



v0.3.0 tag 的流水线挂在两处，都是"本机能过、CI 上才炸"的口径，这次一起修掉：

### shared libtcc 形态下 c6c 编不动（`tcc/c6` 找不到 `libtcc.so`）

- 现象：`-DC6_TCC_SHARED_LIBTCC=ON` 的矩阵里 `cmake --build` 走到 c6c 就报
  `tcc/c6: error while loading shared libraries: libtcc.so`，打包 job（同为
  shared 形态）跟着跑不起来，`release` 因此永远等不到包。
- 原因：引导编译器 tcc/c6 在 shared 形态下自己就链到 `libtcc.so`，而构建树里
  的 c6 没有 rpath、`libtcc.so` 又不在默认搜索路径上；编译期没有任何地方给它
  注 `LD_LIBRARY_PATH`（注入只做在 CTest 用例的 ENVIRONMENT 里）。
- 修法：`cmake/C6C.cmake` 里凡是**要执行** c6 的地方（c6c 的自定义命令 +
  `c6c-build` / `c6c-check-all` / `c6c-tests1` / `c6c-tests2` / `c6c-bench`）
  统一补 `LD_LIBRARY_PATH`，静态形态下什么都不加。
- 顺手：`tcc/libtcc.so` 补进 `tcc/.gitignore`（这个形态的构建产物原来会把工作树
  弄脏）。

### c6c 释放长链是递归的：8 MB 默认栈段错误

- 现象：c6c job 的 `make test` 在 CI 上挂 `gc_field`（"跑不通的： gc_field"）。
  本机 64 MB 栈能过，CI 上栈小就直接段错误。
- 原因：`lib/rt.c6` 的 `__c6_gc_release` 命中 `rc==0` 后就地销毁字段，字段的
  release 再递归进来；`tests/gc_field.c6` 的 20001 节点长链要几千帧，约 30 MB 栈。
- 修法：加待销毁队列——release 归零只入队，由一个循环逐个销毁（`tcc` 侧
  `lib/libtcc1.c` 的 drain 队列同口径）。栈深与链长无关，1 MB 栈也能跑完长链。
- 顺带把这条口径钉住：`c6c/tests/run-tests.sh` 现在默认在 **8 MB 栈**下跑每个
  用例（`C6C_TEST_STACK=0` 关掉，非 Linux 自动关掉），免得开发机的大栈再把
  这类问题藏到 CI。

### `tests/defer_scope.c6` 深递归条数 20000 → 10000

- 那一档只是为了证明"没有 8192 条记录的上限"，而每帧约 500 B 栈：20000 层在
  8 MB 栈上会真段错误（那是递归吃栈，不是记录上限）。10000 层仍远大于 8192。

## 0.3.0 — 2026-11-15

这个发布号的全部内容是一个东西：独立子目录 **`c6c/`** ——用 c6 语言自己写的、
脱离 tcc 的自举编译器。

### 新增 c6c：用 c6 写的自举编译器（native x86-64 / C99 / LLVM IR 三后端）

- 目录 `c6c/`（约 3.3 万行 c6）：`src/` 前端与三后端、`lib/rt.c6` 自带运行时、
  `include/` 头文件、`tests/` 记分板与回归语料、`bench/` 性能基准、
  `docs/` 计划/设计/并发/模块/todo/验收六份文档。
- 三后端共用一套 IR（16 字节一条 op）与同一套 vreg 口径；native 直接落 ELF，
  C99 与 LLVM IR 生成本机编译器可编译的中间产物，三者跑同一套用例逐字节对齐。
- 自带运行时（`lib/rt.c6`）：堆分配/GC、TLS、原子操作、协程、内联汇编跳板、
  系统调用，不依赖 tcc 或 libc 的启动代码。
- `-run`：编到 `$TMPDIR` 的临时 ELF 再 `exec`（不是 mmap+重定位的 JIT）；
  程序参数与退出码原样透传（被信号杀按 shell 惯例 `128+sig`），临时文件在子
  进程结束后删除；首行 `#!` 当空白，所以 `#!/path/to/c6c -run` 可直接当脚本
  解释器。回归 `make -C c6c runflag`。
- `-test` / `-test-filter=子串`：跑 `test "…" { }` 块、不执行用户 main（合成
  入口叫 `c6c_test_main`，用户的 `main` 留在符号表里但不调用）。输出协议与
  tcc 的 native 运行器逐字一致：每块一行 `PASS: 描述` / `FAIL: 描述: 错误消息`
  （FAIL 走 stderr）、收尾 `N test(s), M failure(s)`、失败数当退出码；零块或
  过滤空了静默退出 0。不给 `-o` 就编到临时 ELF 再 `exec`（和 `-run` 同一条
  路），给了 `-o` 只写文件。回归 `make -C c6c testflag`（19 条）。
- 验收（仓库内一条命令 `make -C c6c check-all`）：
  - 自举 fixpoint 逐字节相同（`c6c2 == c6c3`）；
  - tests 前端 123/0、跑通 67/0，std 模块 377/377，编译期诊断 314/314；
  - C99 后端 31/31、LLVM IR 后端 29/29 与 native 输出一致；
  - c6c 能编出上游 tcc 并让它跑通 tests2 **118/144**，且**第三代 selfhost**
    （编出来的 tcc 再编一遍 tcc.c）出体、抽查用例全对。
- 直接跑 tcc 上游用例（`make -C c6c tests2-check`）：**通过 112 / 架构性
  n/a 10 / 上游只编不跑 8 / 上游 expect 过期 14 / 意外失败 0（共 144）**。
  那张 n/a 表（`c6c/tests/tcc-na.txt`）逐条写了具体卡点，不在表里的失败一律
  算意外失败——所以它是闸门，不是进度条。
- 性能（`make -C c6c bench-c6c`，gcc -O3 编的 c6c-opt，best-of-5）：
  编 tcc.c **112 ms / 25 MB**、自编译 **88 ms / 22 MB**、预处理 57 ms，
  每行成本随规模收敛到 1.0（线性度断言通过）。
- `c6c --version` 打 `c6c 0.3.0（c6 的自举编译器；native / C99 / LLVM IR
  三后端）`，版本号跟仓库根 `VERSION` 的发布号走（以前是第一阶段留下的
  "0.0.1 / P1 骨架"）。
- 顺手修掉两类会让结果悄悄错的问题：vreg/标号超过 16 位上限现在**报错**
  （以前静默绕回、算错结果）；`ty_qual()`/`ty_unqual()` 把 `nkid`/`a` 当
  `nbits` 传给 interning 的潜伏空指针。

### `tcc/tcc.h`：纯 C 构建（不带 `C6_EXT`）也要有 `C6_ROLE_*`

`tccpp.c` 里判断"参数是不是 expr 角色"的那行在两种构建下都会编译，而
`C6_ROLE_*` 原来只在 `C6_EXT` 分支里定义。c6c 编 tcc 走的是纯 C 路径，
缺这几个宏就编不过；补上定义（值本身无关紧要，不带 `C6_EXT` 时没有任何宏会被
标成 expr 角色）。

### 构建与 CI：c6c 接进 CMake，并进流水线

- 新增 `cmake/C6C.cmake`：`cmake --build` 顺带把 c6c 编出来（目标 `c6c`，挂在
  `ALL` 上、依赖 `tcc-build` 产出的引导编译器 `tcc/c6`）；验收注册成 4 条
  CTest（`c6c-build` / `c6c-check-all` / `c6c-tests2` / `c6c-tests1`，label
  `c6c`），性能门槛单独一条（label `perf`）。一条命令的入口：
  `cmake --build build --target check-c6c`（再加 `check-c6c-perf` 就是验收 4）。
- `c6c/Makefile` 保留：验收本身是"跑测试、对输出、算 fixpoint"的脚本集合，
  Make 里的二十多个目标不是"编译一个目标"能表达的，所以 CMake 只管编译与入口。
- CI 新增 `c6c` job（push/PR 都跑）：`cmake --build` → `ctest -L c6c -LE perf`，
  外加一条 `continue-on-error` 的 `ctest -L perf`；`release` 的 `needs` 加上
  它，c6c 的验收挂了就不发版。

## 0.1.0 — 2026-11-13

第一个正式发布号。此前 c6 的「版本」只有 `tcc/VERSION`（内嵌上游 TinyCC 的
`0.9.28rc`）这一个来源：`c6 -v`、`pkgconf --modversion c6`、DEB/RPM/TGZ 包名
全都印的是上游版本，c6 自己的发布号无处可写。

### 版本源拆成两个：根 `VERSION` = c6 发布版本，`tcc/VERSION` = 上游兼容版本

- 新增仓库根 `VERSION`（= `0.1.0`）。`CMakeLists.txt` 的 `project(c6 VERSION)`
  改读它并设 `C6_VERSION_RAW`；`cmake/C6Tcc.cmake` 不再拿 `TCC_VERSION` 覆盖
  `C6_VERSION_RAW`，`tcc/VERSION` 读回的值只当兼容版本（`C6_TCC_VERSION`）。
- 影响面：`c6 -v` 多打一行 `c6 0.1.0 (TinyCC 0.9.28rc)`（让 c6 侧把
  `C6_RELEASE_VERSION` 传进 `tcc/CMakeLists.txt`，生成 `config.h` 里的
  `C6_VERSION` 宏；独立构建 `tcc/` 时没有这个宏，输出与以前逐字一致）；
  `c6.pc` / `libtcc.pc` 的 `Version`、`c6Config.cmake` 的 `C6_VERSION`、CPack 的
  `CPACK_PACKAGE_VERSION` 与产物名（`c6-0.1.0-<release>-<arch>`）全部跟着走。
- 发布链路不变：push 一个 `v*` tag，`.github/workflows/ci.yml` 的 release job
  会跑完整回归、打 DEB/RPM/TGZ 三个包并附到 GitHub Release；发布号与 tag 现在
  都来自根 `VERSION`，两者不会再对不上（`package` job 新增一步校验
  `tag == v$(cat VERSION)`，不一致就直接失败，不会出现 tag 与包版本错位）。

### 修 CI：GNU make 4.3 上 `tccdefs_.h: No such file or directory`

- GitHub Actions 的四个 `test (...)` 全挂在 Build 第一步：`tccpp.c:4430: fatal error:
  tccdefs_.h: No such file or directory`，报错的两个目标是 `<builtin>: libtcc.o` 和
  `<builtin>: tcc.o`。根因不在源码，在 `tcc/Makefile` 的标志记录 `tcc/.c6-flags`：
  它由 makefile **解析期**的 `$(shell ...)` 写出来，而 GNU make **4.3**（Ubuntu
  22.04 / 24.04，也就是 CI 上的 make）看不到「解析期刚创建」的文件，于是
  `%.o : %.c $(LIBTCC_INC) $(C6FLAGS_STAMP)` 的前置判成不可生成、规则被丢弃，make
  退到内置的 `%.o : %.c` —— 没有 `$(DEFINES)` / `$(CFLAGS)`、没有 `-DONE_SOURCE=0`、
  也没有 `tccdefs_.h` 依赖，于是 `libtcc.c` 与 `tcc.c` 一起撞上同一个 fatal error。
  本机 GNU make 4.4.1 看得见这个文件，所以本地一直是绿的。
- 修法：给 `$(C6FLAGS_STAMP)` 补一条自己的规则（缺了就照同样内容写一份）。文件在的
  时候规则不跑，不会带出多余重编；缺了也不会让对象规则失效，内置规则再没有机会顶上来。
- 验证：GNU make 4.3（`-DCMAKE_MAKE_PROGRAM=` 指向 Debian bookworm 的 make 4.3），
  `shared=ON` / `shared=OFF` 两种构型全新检出都能编通，`c6` / `libtcc.a` /
  `libtcc.so` 齐全，第二次构建无动作，改 `EXTRA-DEFS` 仍会全量重编。

### 构建标志变了就全量重编（修 `tcc: error: no input files`）

- `tcc/` 里的目标文件现在都依赖一份标志记录 `tcc/.c6-flags`（`CC` / `CFLAGS` /
  `DEFINES` / `LDFLAGS` / `LIBS`）。标志一不同，下一次 `make` 就把对象全部重编，
  **不管 make 是怎么被调起来的**。起因是 `make check-all` 在共享检出里挂在第一步：
  `make -C tcc/lib` 用 `tcc/c6` 编 `libtcc1.c`，每个文件都只回一句
  `tcc: error: no input files`。根因不是源码，而是产物混编：`-DC6_EXT` 会在
  `tcc.h` 里给 `struct TCCState` 加字段（就在 `files` / `nb_files` 前面），有人用
  不带 `EXTRA-DEFS` 的裸 `make -C tcc` 重编了 `tcc.o`（`config.mak` 的
  `-Wall -O2`，没有 `-g`），其余对象还是 `make build` 的扩展构型；两边链接没意见，
  驱动读 `s->nb_files` 读到了错位的槽位，于是所有输入都被当成「没有输入文件」。
- `tcc/.c6-flags` 进 `.gitignore`，`make -C tcc clean` 一并删掉。
- 顺带修掉上游模式（不定义 `C6_EXT`）真正的编译回归：`tccpp.c` 里
  `s->c6_role` / `C6_ROLE_EXPR` 和 `hbody` / `wbody` 的声明、`tccgen.c` 里
  `TOK_C6_ERR` 那个 `case` 漏了 `#ifdef C6_EXT`，`make build-plain` 根本编不过。
  裸 `make -C tcc` 走的就是这条路线，所以现在两种构型都能自洽地编出来。
- README、[docs/reference/cli.md](docs/reference/cli.md#构建) 各记一句：别手工删一部分
  产物来「加快」构建，`make clean` 才是那个开关。

### `make check-all` 改成并发跑（共享路径的那组串行）

- 完整验收里只有**共享 `build/` 下固定临时路径**的那一组（`stdtest` 和八十多个
  `std-*` 示例）必须串行 —— 它们的用例会往 `build/fs-test/`、`build/std-static/`、
  `build/mmap-test.bin`、`build/echo.sock` 这些固定路径写文件。于是把这组交给
  `check-std-serial`（一条 `make -j1` 的递归 make），其余目标交给 make 并发；
  同一台 44 核机器上，一轮验收从 122s 降到 50s 上下。输出按目标成块
  （`--output-sync=target`），想整轮串行就 `make check-all CHECK_JOBS=1`。
- 并发顺手暴露并修掉两个真问题：裸机五连（boot / tests / go / handle / smp）
  过去共用 `build/{payload.*,boot.*,bare.img}`，同时跑会互相盖掉（报
  `_start not defined`、qemu 退出码 5）——现在每条一个目录
  （`examples/boot/build.sh` 认 `BARE_BUILD`）；`fstest-qemu` 跑的是 `fstest` /
  `fstest-go` / `fstest-noos` 编出来的程序，却没写依赖，并发时会赶在产出之前启动。
- 标准库那一组目标合并成一个变量 `STD_TARGETS`（`test-all` 与 `check-all` 共用），
  以后加模块少一处要同步。

### 标准库收尾：覆盖面盘点

- 新增 [docs/stdlib-coverage.md](docs/stdlib-coverage.md)：377 个模块的规模分布、
  逐族覆盖矩阵（完整 / 部分 / 不做）、**明确「不做」清单及理由**（QUIC、TLS 1.3
  完整握手、SNMP v3、LDAP/RADIUS/SIP、Office/Parquet/7z、GPX/KML/GeoJSON、
  base36/62 变体、词典级断词/排序），以及「什么时候到头」的三条判定标准与结论。

### 标准库第九十四批：QUIC 与 HTTP/3

- **`std/net/quic.c6`**：QUIC 报文层。变长整数、长/短包头解析、头构造器
  `HeaderBuilder`、全部帧型（`Frame.parse` + `frame_put_*`）、ACK 区间游标 `AckIt`、
  包号展开。RFC 9000 附录 A 的向量逐字节核对。
- **`std/encoding/aead.c6`**：AEAD 组合层（AES-128/256-GCM、ChaCha20-Poly1305）：
  nonce 派生 + 加密 + 出 tag 一次调用，RFC 8439 §2.8.2 与 NIST 向量。
- **`std/net/hpack.c6` / `std/net/qpack.c6`**：HPACK（RFC 7541）与 QPACK（RFC 9204）
  静态表（QPACK 99 项）、动态表、霍夫曼编解码、编码器/解码器流指令。
- **`std/net/h3.c6`**：HTTP/3 语法层。帧、SETTINGS、请求/响应伪头、单向流类型。
- **`std/net/quichp.c6`**：QUIC 头保护（AES-ECB / ChaCha20 采样 + 掩码 + 首字节）。
- **`std/net/quictls.c6`**：TLS 1.3 握手消息层与 QUIC 密钥表（RFC 8448 / 9001 向量）、
  证书链校验走 `std/data/x509`。
- **`std/net/quicrecovery.c6`**：RTT/PTO 估算、丢包检测（包号 + 时间双条件）、
  NewReno 拥塞控制。
- **`std/net/quicstream.c6`**：流状态机：编号、乱序与重叠补齐、`final_size`、
  收发缓冲滑动窗口、流级与连接级流控。
- **`std/net/quicconn.c6`**：1-RTT 收发一条龙：包号、头保护（两侧）、帧分发、
  ACK 区间、CRYPTO 缓冲、流表。
- **`std/net/h3conn.c6`**：HTTP/3 会话：控制流 + 两条 QPACK 流 + SETTINGS、按流解帧、
  请求/响应/正文。
- **`std/net/h3c.c6` / `std/net/h3d.c6`**：客户端驱动（`get` → `poll` → 状态码/正文）
  与服务端路由表（命中 / 404，一条请求只回一次）。
- **`std/net/quicd.c6`**：一个端口上按连接 ID 分流（短包头按前缀匹配、长包头读自带
  DCID 长度），`flush_all` 轮流刷所有连接。
- 与第九十二批的关系：上一批的 `std/net/hpack` 是 HTTP/2 的；这一批的
  `std/net/hpack` 是同一套思路的 QUIC 版（模块名不冲突，路径不同）
- 集成示例 `examples/stdquic.c6`（`ctest --test-dir build -R '^std-quic$'`，72 条检查）；
  err 号段 0x6179…0x6186；`std/` 到 **396** 个模块。
### 标准库第九十二批：HTTP/2（HPACK / 帧层 / h2c 客户端 / h2c 服务端）

- **`std/encoding/hpack.c6`**：HPACK 头压缩（RFC 7541）。61 项静态表 + 动态表（尺寸更新、
  淘汰、按尺寸清空）、1..8 位前缀整数、字符串与 Huffman（按码长分桶的扁平偏移表，解码
  不建树，EOS 出现在数据里直接判错）、整块 `put_block`/`decode_block`；编码端一律不插
  动态表（同一份头块永远编成同一串字节），解码端按对端指令插；`authorization`/`cookie`/
  `set-cookie`/`proxy-authorization` 强制 never-indexed，头名自动转小写。RFC 7541 的
  C.2/C.3/C.4 向量（含 Huffman 与动态表尺寸计算）都在 test 块里。
- **`std/net/http2.c6`**：帧层（RFC 9113）。帧头读写（半包给 0）、`PADDED`/`PRIORITY`
  前缀剥离、preface 校验、SETTINGS / WINDOW_UPDATE / RST_STREAM / PING / GOAWAY 编解码；
  `H2Pipe` 把「读满一帧 / 写满一帧 / 读负载 / 丢负载」收成一套同步原语，客户端与服务端
  共用，拿 `socketpair` 就能互测。
- **`std/net/http2c.c6`**：h2c（明文）客户端。连上先发 preface + SETTINGS、等对端 SETTINGS
  落地再发请求；SETTINGS/PING 自动应答、DATA 自动还 WINDOW_UPDATE、GOAWAY 与 RST_STREAM
  让本次请求失败（原因在 `why()`）；一条连接串行发请求、流号 1/3/5…，CONTINUATION 与填充
  都拼装，请求体超首窗在本地拒绝而不是挂着等 WINDOW_UPDATE。
- **`std/net/http2d.c6`**：h2c 服务端骨架。`next_request` 返回 1（请求收全，头已解、body
  已在调用方缓冲）/0（对端收工）/−1（协议错），`respond`/`respond_text` 写响应；连接第一
  件事必须是 preface（HTTP/1 报文判协议错），一次一个流，并发的流回
  `RST_STREAM(REFUSED_STREAM)`。
- 有意的边界（写在模块注释里）：只做 h2c + prior knowledge，**不做** ALPN、不把 TLS 记录层
  塞进来（那是 `std.net.https`/`std.net.tlsrec` 的活）、不做服务端推送与并发流、请求/响应体
  不跨窗口排队。协议本身完整：CONTINUATION 拼装、填充、优先前缀、SETTINGS 协商、
  WINDOW_UPDATE、RST_STREAM、PING、GOAWAY 都处理。
- 集成示例 `examples/stdh2.c6`（`cmake --build build --target std-h2`，49 条检查）+
  `tests/regression.sh` 的 `std-h2` 用例（同时进 `C6_STD_TARGETS` / `C6_TEST_ALL`）+ `stdtest`
  的 `deps` 映射；真机互通方向用 `curl --http2-prior-knowledge`（nghttp2）打过 `http2d` 的
  服务端：200/404、响应头、60000 字节响应体、POST 回显，curl 收工时的 GOAWAY 也正常收尾。
  `std/` 到 **381** 个模块（`encoding` 54 / `net` 56）。
- 顺手改定位：[docs/stdlib-coverage.md](docs/stdlib-coverage.md) 第 4 节原来的「只收
  判断型/编解码型、新模块只能是变体」删掉，换成「开发者常用就收 / 代价可控 / 零分配风格一致」
  三条；QUIC 与 HTTP/3 仍然不做，但理由从「类型学不符」改成「等于随包一个传输栈」的代价判断。

### 标准库第九十一批：网段、字节序、排序键、断词

- **`std/net/cidr.c6`**：IPv4/IPv6 CIDR。解析后主机位清零，`contains_text` 判归属，
  `network_str`/`broadcast_str`/`host_count` 给网段信息；`SubnetDoc` 把网段拆成更小
  前缀的子网（带 `next`/`count`/`reset` 游标，最多一次展开 2^20 个）。
- **`std/core/endian.c6`**：字节序读写游标。大端/小端都支持 u8/16/32/64 与按位宽读，
  越界立即进入失败态；写入游标 + `bswap16/32/64` + `host_is_little`，不依赖 libc。
- **`std/text/collate.c6`**：排序键。大小写折叠、忽略标点、数字按数值比，
  键是字节串可直接 `strcmp`，排序一堆字符串时先算键缓存即可。
- **`std/text/hyphen.c6`**：断词（VCCV 启发式 + 常见前后缀 + 最小前后缀约束），
  给出断点下标或直接插入连字符；明确不是 TeX 断词字典。
- 集成示例 `examples/stdutil.c6`（`make std-util`，45 条检查）+ `STD_UTIL_SRCS` +
  err 号段 0x6175…0x6178；`std/` 到 **377** 个模块。

### 标准库第九十批：网络管理与可观测

- **`std/net/prometheus.c6`**：Prometheus 文本暴露格式（语法层）。样本/`# HELP`/
  `# TYPE`/注释都交出来，标签与数值按原文本偏移返回；构造器 `help/type/sample`。
- **`std/net/gemini.c6`**：Gemini 协议报文层。请求行解析（host/port/path/query）、
  响应状态分类（2x/3x/4x/5x/6x）与 META/正文，两侧都能构造。
- **`std/net/snmp.c6`**：SNMPv2c + 最小 BER。解析 version/community/PDU/
  request-id/error 字段与 varbind 列表；值按原始字节透传，`int_value` 解数值；
  构造器支持 `set_pdu`（Get/GetNext/Response/Set/GetBulk）与任意类型 varbind。
- **`std/net/nntp.c6`**：NNTP 报文层。命令行（512 字节上限、参数禁止空白）、
  响应状态分类、多行正文边界 `body_end`、行首点双写还原 `undot`。
- 集成示例 `examples/stdmgmt.c6`（`make std-mgmt`，53 条检查）+ `STD_MGMT_SRCS` +
  err 号段 0x6171…0x6174；`std/` 到 **373** 个模块。

### 标准库第八十九批：文档与邮件

- **`std/text/plural.c6`**：英文单复数——不规则表（person/child/mouse…）、不可数表、
  `-es/-ies/-ves` 规则，`count_str` 直接给「3 files」这种短语，可自定义增补。
- **`std/data/mbox.c6`**：Unix mailbox 分卷（行首 `From ` 切分、`>From` 不作分隔、
  续行折叠），消息游标 + 头部游标（`next_header`/`get_header`/`header_value`）。
- **`std/data/kdl.c6`**：KDL v1 文档——节点/参数/属性、嵌套、行/块注释、`/-` 软注释、
  引号转义，两个游标（`next` 给节点、`next_arg` 给参数）。
- **`std/data/rtf.c6`**：RTF 纯文本提取——控制字剥离、`\{ \} \\ \'hh` 转义、
  `\uN` → UTF-8、整组忽略 `fonttbl`/`info`/`pict`/`\*` 目标。
- 集成示例 `examples/stddocs.c6`（`make std-docs`，48 条检查）+ `STD_DOCS_SRCS` +
  err 号段 0x616d…0x6170；`std/` 到 **369** 个模块。

### 标准库第八十八批：网络运维与媒体清单

- **`std/net/netflow.c6`**：NetFlow v5（24 字节头 + N×48 记录），版本与长度校验，
  `FlowDoc` 游标；`Flow` 上带 `src_str/dst_str/octets_per_packet/duration_ms`；
  构造器按 `count` 校验记录数。
- **`std/net/wol.c6`**：Wake-on-LAN 魔术包（6 个 0xFF + 16 份 MAC + 可选 SecureOn
  密码），解析要求 16 份 MAC 完全一致；`mac_str`/`mac_parse`（大小写与 `-` 分隔都收）。
- **`std/data/vtt.c6`**：WebVTT（`WEBVTT` 头、NOTE/STYLE/REGION 跳过、可选 cue id、
  `-->` 时间戳、settings、多行正文），`parse_ts`/`ts_str` 处理 `HH:MM:SS.mmm`
  与省略小时的写法。
- **`std/data/zone.c6`**：DNS 区域文件（`;` 注释、跨行括号、省略 owner、
  `$TTL`/`$ORIGIN` 伪记录、`[TTL] [IN] type rdata`），未知类型与 `$INCLUDE`
  保守判非法。
- 集成示例 `examples/stdops.c6`（`make std-ops`，62 条检查）+ `STD_OPS_SRCS` +
  err 号段 0x6169…0x616c；`std/` 到 **365** 个模块。

### 标准库第八十七批：发现与配置协议 + 文本折叠

- **`std/net/coap.c6`**（RFC 7252）：4 字节头 + token + 选项串（13/14 扩展
  delta/length）+ `0xFF` payload；`CoapMsg.parse` 解析、`CoapDoc` 游标逐条走选项、
  `CoapBuilder` 自动算 delta 并强制递增。
- **`std/net/dhcp.c6`**（RFC 2131/2132）：236 字节头 + magic cookie + TLV 选项，
  `find` 按编号查不影响游标；构造器补 END 并填充到 300 字节；`ip4_str/ip4_parse`。
- **`std/net/ssdp.c6`**（UPnP 发现）：`M-SEARCH`/`NOTIFY`/应答三种起始行，头部名
  大小写不敏感（`get`），构造器自动写多播 `HOST` 并补空行。
- **`std/text/translit.c6`**：UTF-8 → 近似 ASCII（拉丁去音符、符号换 ASCII、全角
  转半角、组合符号丢弃），标志位 `TR_REPLACE_UNKNOWN`/`TR_FOLD_CASE`，流式句柄
  `Translit.put/finish/dropped`。
- 集成示例 `examples/stdproto4.c6`（`make std-proto4`，56 条检查）+ `STD_PROTO4_SRCS`
  + err 号段 0x6165…0x6168；`std/` 到 **361** 个模块。
- **文档补一条硬约束**：跨模块同名的方法（首参结构体指针）编成 `<Tag>_<name>`
  不会撞，但首参不是结构体指针的自由函数是普通全局符号——两个模块都导出同名
  函数时会被静默合并，必须做成方法或加模块前缀。

### 标准库第八十六批：服务端中间件语义（限流 / 缓存 / 邮件编码 / 模糊匹配）

- **`std/net/ratelimit.c6`**：令牌桶（`Bucket.take/take_n/retry_after`，整数毫秒
  补充、允许突发）与滑动窗口（`Window.allow/count`，10 个 100 ms 槽，窗口边界不
  双倍突发）两种口径。
- **`std/net/httpcache.c6`**：RFC 9111 的判断要点——`CacheControl` 解析
  （s-maxage 优先、no-store/no-cache/private 不可存）、新鲜度边界、ETag 弱/强比较，
  以及定容缓存槽 `Cache.put/lookup/etag_of/expire`（近似 LFU 淘汰）+ `CacheDoc` 游标。
- **`std/encoding/quotedprintable.c6`**：RFC 2045 QP 编解码。只有一份编码状态机：
  `qp_encode()` 是流式 `QpEnc` 一次性喂完，`qp_encoded_len()` 是同一状态机只计数，
  所以「算出来的长度」和「写出来的字节」永远一致；行尾空白按 `=20`/`=09` 编码。
- **`std/text/strdist.c6`**：Levenshtein / OSA / Hamming / LCS / Jaro / Jaro-Winkler，
  相似度一律千分制整数；`Matcher` 句柄把「阈值 + 逐个候选打分 + 记住最佳」做成方法。
- 集成示例 `examples/stdmw.c6`（`make std-mw`，60 条检查）+ `STD_MW_SRCS` +
  err 号段 0x6161…0x6164；`std/` 到 **357** 个模块。

### 标准库第八十五批：密钥交换 + 传输安全策略 + 抓取许可 + 45 进制

- **`std/net/x25519.c6`**：Curve25519 密钥交换（RFC 7748），`Dh.init/agree/is_ready`
  句柄式入口；16×16 位肢域运算、常数时间蒙太奇阶梯（条件交换用掩码）。
- **`std/net/hsts.c6`**：HSTS 策略库（RFC 6797）——`hsts_parse` 解响应头，
  `HstsStore.add/match/expire/prune` 判策略，`HstsDoc` 游标遍历；子域、IP 字面量、
  时钟倒退、`max-age=0`（撤销）这些边界都在测试里。
- **`std/net/robots.c6`**：robots.txt（RFC 9309）——`Robots.load/allowed/sitemap`
  + `RobotsDoc` 逐行游标；最长匹配、同长 Allow 赢、`*`/`$` 通配、具体 agent 组优先。
- **`std/encoding/base45.c6`**：Base45（RFC 9285）一次性编解码 + 流式 `B45Enc`；
  空格是字符表成员（不能当分隔符），只有 `\t\n\r\v\f` 跳过。
- 集成示例 `examples/stdsec.c6`（`make std-sec`，75 条检查）+ `STD_SEC_SRCS` +
  err 号段 0x615d…0x6160；`std/` 到 **353** 个模块。

### 性能与基准

- **一次性 epoll 注册 + O(1) 唤醒**：协程运行时的 fd 注册集改成按 fd 索引的
  数组，等待用 `EPOLLONESHOT` 装填（触发后内核自动解除，下一次 `await` 用
  `EPOLL_CTL_MOD` 重装），唤醒用「fd → 叶子下标」直接命中：
  1000 路并发连接一轮收完从 10.7 µs/连接降到 **4.95 µs/连接**，
  单次挂起+恢复从 3.95 µs 降到 **2.84 µs**（同一台机器，`make bench-async`）。
- **六语言异步编程横向基准**：`bench/async/`（c6 `async`/`await`、C `epoll`
  状态机与 `pthread`、C++20 协程、Go goroutine、Rust `async` 与 `std::thread`、
  Uya `@async_fn`/`@await`）+ `make bench-async`；三项指标（create / switch /
  conns）与 RSS 密度同口径可比。实测：c6 146 ns/任务、2836 ns/往返、369 B/
  挂起任务；C++ 22 ns、2092 ns、168 B；Uya 421 ns、2545 ns；Go 879 ns、542 ns、
  2.6 KB；pthread 64 µs、9.2 µs、8.5 KB。分析见新增的
  [docs/async-comparison.md](docs/async-comparison.md)。

### 文档

- **补齐第十一批的号段与状态**：`docs/reference/grammar.md` §8.1 的 std 号段表
  补上 `std.core.crc`=0x6035…`std.encoding.frame`=0x6038（第十一批漏更新），
  `docs/history/status.md` 补写第十一批小节；第十二批（regex/diff/fuzzy/wrap）
  的号段与状态一并写入。

- **新增 [docs/async-comparison.md](docs/async-comparison.md)**：同一件事（等一个
  fd 可读）在 c6 / C / C++20 / Go / Rust / Uya 里的写法、机制、内存密度与实测
  数据，含「哪种场景选哪种」的结论表和每条指标的口径说明。
- **标准库 API 形态要求**：`docs/stdlib.md` 的写法约定增加硬性条款——能用结构体方法
  表达的 API 必须写成方法，调用侧只写 `v.m()`/`p->m()`；自由函数只保留工厂、无接收者
  算法、一次性便捷入口和 `foreach` 的 `has`/`next`。
- **文档 IA 重构**：`README.md` 从 1996 行瘦身为落地页（特性总表 + 快速开始 + 目录结构 +
  文档地图）；「使用」章拆成 `docs/manual/` 一特性一篇（14 篇，统一「状态 → 一句话 →
  例子 → 速查 → 陷阱」模板）。
- **新增参考文档**：`docs/reference/diagnostics.md`（C1–C134 约束与诊断文本，
  从 `grammar.md` §7 抽出）、`docs/reference/cli.md`（编译器选项 + 全部 make 目标 +
  环境变量）、`docs/reference/c99-backend.md`（C99 后端，原文为英文，已中文化）、
  `docs/design/implementation-notes.md`（运行时/ABI + `grammar.md` §11 实现位置表）、
  `docs/history/status.md`（`plan.md` §11 状态表）、`docs/README.md`（三条读者路径 +
  维护约定）。
- **目录分层**：`docs/{manual,reference,design,history}/`；全仓库 `docs/...` 引用同步更新
  （含 C 源码注释），零断链。
- **去重复**：模块数 / `test` 块数 / 自检条数不再散落在 README、`stdlib.md`、
  `status.md` 多处，改为「以 `make stdtest` 输出为准」；状态数字只在 `status.md` 留快照。
- **修正过期状态**：`gc-design.md` 的「设计定稿待编码」改为已落地（P0–P8）。
- **`make help`** 从打印 20 行注释改为打印完整目标清单（37 个目标，按用途分组）。

### 语言与编译器

- **裸机引导器：payload 直接用 ATA PIO 读进 0x400000**（`examples/boot/boot.S`）。
  原先实模式用 INT 13h 把 payload 读到 0x10000 再搬过去，目标地址受「段:偏移」
  约 1 MiB 的限制；payload 超过 ~576 KiB 时还会压到 0xA0000 起的 VGA/ROM 空洞
  （写进去读出来是 0xFF）。`tests/data_zero.c6`（855 KiB payload）因此在裸机上
  3/4 失败。现在进 32 位保护模式后用 ATA PIO（主通道、28 位 LBA、轮询）一次
  一个扇区直接写进链接地址 0x400000，不再需要中转和搬运；`make fstest-bare`,
  `fstest-bare-tests`（38 通过 0 失败）、`fstest-bare-go`、`fstest-bare-handle`、
  `fstest-bare-smp` 全过，`make check-all` 绿。

- **`!error` 支持浮点返回类型**：`float` / `double` / `long double` 现在可以作
  `!error` 的返回类型（C9 原先直接拒绝）。失败路径的返回值仍然只承载成功路径、
  永远不可观测：整数类标量继续用 `-1` 哨兵，聚合类型和浮点标量改为清零（全零
  位型对 IEEE 浮点就是 `+0.0`），native 与 C99 后端、普通函数与 `async` 体走
  同一条规则。数组不是 C 的返回类型，`A!error f(void)` 仍在声明处报
  `'!error' does not support a 'int [3]' return type`。`tests/try.c6` 加了
  double / float / long double 的成功、失败与 `try` 传播用例，
  `tests/errors/try.c6` 把原来的 float 拒绝用例换成数组拒绝用例；
  `docs/manual/errors.md`、`grammar.md` R22、`diagnostics.md` C9 同步。

### 语言 / 运行时

- **协程个数与 fd 号不再有固定上限**：运行时的就绪等待从 `select(2)` 换成 `epoll(7)`
  （没有 epoll 的平台退回 `poll(2)`；`tcc/lib/libtcc1.c` 与 C99 端运行时镜像
  `tcc/c99-rt_.h`），注册集与事件数组随挂起的任务数增长，`c6_io` 只拒绝负 fd——
  `fd >= FD_SETSIZE(1024)` 的任务不再被当成失败回收；
  `std/async/aio.c6` 里同样的 1024 限制一并去掉。`tests/async.c6` 新增「同时存活 300 个
  协程」与「fd 号 2000 也能挂起」两条语言层回归。

### 标准库

- **`stdub` 支持目录递归**：命令行给目录就往下钻（`std.os.walk`），只收 `*.c6`、
  不跟随符号链接、最多 8192 个文件、深度 32；`c6 --ub DIR` 同样可用。`make ubcheck`
  因此简化成一句 `./build/stdub -W std`（369 个模块、约 6 秒），顺便当这个功能的回归。

- **跨函数分析：调用点内联（深度 3）+ 摘要兜底**：调用点把被调函数体放到当前上下文
  里再走一遍，实参的堆状态、堆块字节数、常量值都带进去，回来写回「释放了哪个实参」
  「写过哪个 `*out`」。于是两层传递的 use-after-free（`drop2 → drop1`）、被调函数里
  的常量下标越界（`take(p, 9)`，调用方知道 p 只有 4 字节）、经出参释放
  （`release(&p)` 里的 `free(*slot)`）都能追到；递归、大函数（>48 条语句）和超出
  预算时退回「无条件释放了第几个参数」的摘要。另加谓词/返回值契约
  （`if (!ok(p)) return;`、`r = peek(p); if (r == 1)` ⇒ p 非空）压低误报。
  复核：`std/` 365 个模块 + `examples/` + `tests/` 全部 0 条发现；ub 用例 82 条。

- **`c6 --ub`：编译器的 UB 检查入口**：`c6 --ub FILE...`（别名 `-fub`）不编译，直接把
  源码转给检查器 `stdub`（`--ub -W` 安全门、`--ub -S` 健全模式），参数原样透传、退出码
  带回；查找顺序 `$C6_STDUB` → `build/stdub` → `stdub`，找不到直说怎么装。检查器本身仍
  是用 c6 写的程序（`make std-ub`），编译器只做转发。

- **静态检查加固：别名 / 跨函数 / 范围 / 安全门**：`std.analysis.ub` 从「函数内常量
  判定」扩到「一层函数摘要 + 别名链 + 循环范围 + 守卫识别」——`q = p` 之后 `free(p)`
  再用 q、`drop(p)` 里释放回来再用、`for (i = 0; i < 7; i++) a[i]`、`strcpy(b, "hello")`
  塞不进 `char b[4]`、`*(a + 6)`、`free(&x)` 现在都能报（新增 `UB-BADFREE`，共 14 类）；
  位宽按类型名认（`u64`/`size_t`），说不准就不报。`examples/stdub.c6` 增 `-W/--strict`
  安全门（「可能」级与「没看懂」的构造都算失败），`Makefile` 增 `make ubcheck`：
  用严格模式把整个 `std/` 过一遍，349 个模块全通过、0 条误报。见
  [docs/ubcheck.md](docs/ubcheck.md) §4（分析能力）与 §8（安全级别与 Rust 级的差距）。
  再补两个可判定项：`q = realloc(p, n)` 之后旧指针作废（`UB-UAF`，原地 `p = realloc(p, n)`
  不算）、全局变量地址进线程入口 → `UB-RACE`（可能级，修法指向锁/原子量），共 15 类。
  运行时层落地成 `make safegate`：`ubcheck` 之外再用 `c6 -b` 跑 `tests/ub/ubsmoke.c6`
  （下标来自参数、静态判不出的越界），必须被 `-b` 当场抓住才算通过。
  报告里再补两笔「没有结论」的账：`N 处没看懂`（解析器没认出来的构造）与
  `另有 N 处访问说不准`（`ub_unproven()`：下标/解引用说不准，交给 `c6 -b` 兜）——
  两条都为 0 才算真干净，静态层的边界不再藏着。
- **`stdub -S/--sound`（健全模式）与 L4/L5 的实测边界**：`--sound` 把每处「说不准」
  的访问都报成 `UB-UNAUDITED` 并算失败，要求补边界判断或标 `/// c6ub-proven`——
  「没证明过的不许当成没问题」。实测整个 `std/`：365 个模块只有 9 个能过，
  其余 356 个共 15 380 处访问没有证明；配合 `c6 -b`（实测能抓堆/栈越界、释放后使用、
  重复释放、`memcpy` 超长，抓不到未初始化读/泄漏/竞争）。结论写进
  [docs/ubcheck.md](docs/ubcheck.md) §8：L4 靠「静态门 + `-b`」拼，L5（Rust 级）要
  语言长出所有权与借用检查，不是 lint 的开关。

- **标准库第八十四批（用 c6 分析 c6：静态分析三件套）**：`std.analysis.lex`（流式
  分词器，`Lexer` 是纯值、整结构体赋值即快照，零分配）、`std.analysis.parse`
  （务实递归下降解析器，AST 全放调用方 `Arena`，**认不出的构造只记账不中断**：
  `Program.nerr` + 前 32 处 `errl/errc`）、`std.analysis.ub`（13 类未定义行为检查，
  每条带「一定/可能」两档可信度与一个 `Fix{shape,line,text,code}` —— 修法给到
  「改哪行、怎么说、可直接粘贴的整行代码」，说不出具体改法的问题不报；支持
  `/// c6ub-ignore [UB-XXX]` 抑制），示例 `examples/stdub.c6`（`make std-ub`，
  `文件:行:列: 一定|可能 [UB-XXX] 标题` + 源码 + `修法 |` + `代码 |`，退出码 0/1/2），
  新增文档 [docs/ubcheck.md](docs/ubcheck.md)（检查清单、可信度口径、抑制写法、
  三件套 API、诚实限制清单）。`defer free(p)` 只算「排队释放」，它之后的使用不报
  use-after-free，只有与显式 `free` 撞车才算重复释放。错误号段 `std.analysis.lex`=0x615a、
  `std.analysis.parse`=0x615b、`std.analysis.ub`=0x615c。

- **标准库第八十三批（异步框架横切面）**：`std.async.abudget`（时间预算 +
  `await ayield()`/`aspin`）、`std.async.agroup`（任务组 `g.add`/`g.join`）、
  `std.async.apool`（并发额度 `p.acquire`/`p.release`）、`std.async.acancel`（协作取消 +
  `c.link` 父子联动 + `async astep`），示例 `examples/stdasync5.c6`（`make std-async5`），
  并新增文档 [docs/async-framework.md](docs/async-framework.md)（语言级异步框架整体：
  分层、启动方式、实测开销、限制清单）。错误号段 0x6156–0x6159。

- **标准库第八十二批（同步/异步 HTTPS + async 性能指标）**：`std.net.tlskdf`
  （TLS 1.3 密钥调度：`expand_label`/`derive_secret`/`traffic_key`/`traffic_iv` 与
  `Tls13` 的方法，向量对齐 RFC 8446）、`std.net.tlsrec`（TLS 1.3 记录层 +
  `TLS_CHACHA20_POLY1305_SHA256`）、`std.net.https`（**同步** HTTP/1.1(S) 客户端）、
  `std.net.httpsa`（**异步**版本，语言级 `async`/`await`/`c6_io` + `co` 批量）、
  `std.async.abench`（async 框架开销指标：`run_null`/`run_io`/`run_co` + `report`），
  示例 `examples/stdhttps.c6`（`make std-https`）。错误号段
  `std.net.tlskdf`=0x6151 … `std.async.abench`=0x6155。

- **标准库第八十一批（三维网格与材质）**：`std.data.obj`（Wavefront OBJ 游标解析：
  顶点/法向/纹理/面，负数索引）、`std.data.stl`（二进制与 ASCII 自动识别，面积/体积）、
  `std.data.ply`（ASCII PLY 头解析 + 顶点列号 + list 面）、`std.data.mtl`
  （MTL 材质块游标 + 按名字查），示例 `examples/stdmesh.c6`（`make std-mesh`）。
  错误号段 `std.data.obj`=0x614d … `std.data.mtl`=0x6150。

- **标准库第八十批（语言级 async 的库支持）**：`std.async.aio`（`await c6_io` 之上的
  `aio_wait`/`aio_read`/`aio_read_exact`/`aio_write_all`/`aio_read_line`）、
  `std.async.achan`（`AChan` + `achan_send`/`achan_recv`，长度前缀帧）、
  `std.async.art`（`Rt`：`__c6_co_wait`/`__c6_co_run` 的方法封装 + 统计）、
  `std.async.apump`（fd→fd / 限量 / 按行 / 通道→fd 的 async 转发），
  示例 `examples/stdasync4.c6`（`make std-async4`）。`async` 函数不能是方法，
  故句柄参数为 `void *`。错误号段 `std.async.aio`=0x6149 … `std.async.apump`=0x614c。

- **标准库第七十九批（计算几何）**：`std.core.hull`（Andrew 单调链凸包 + 面积/周长/
  点内）、`std.core.polygon`（简单多边形：面积/凸性/点内/形心/边游标）、
  `std.core.segment`（线段相交/共线重叠/点到线段距离/投影）、`std.core.closest`
  （分治最近点对 + 暴力对拍），集成示例 `examples/stdgeo2.c6`（`make std-geo2`）。
  错误号段 `std.core.hull`=0x6145 … `std.core.closest`=0x6148
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十八批（co / async-await 框架）**：新目录 `std/async/`——`std.async.co`
  （co 运行器：立即值/Future/定时器三种挂起点）、`std.async.await`（`AW_BEGIN`/`AW_SLEEP`/
  `AW_WAIT`/`AW_YIELD`/`AW_END` 宏，把状态机藏起来写线性代码）、`std.async.scope`
  （结构化并发：spawn/cancel/fail/join）、`std.async.limiter`（并发额度与额度转交），
  集成示例 `examples/stdasync3.c6`（`make std-async3`）。错误号段 `std.async.co`=0x6141 …
  `std.async.limiter`=0x6144（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十七批（图算法进阶）**：`std.container.mst`（Kruskal + Prim 最小生成树）、
  `std.container.flow`（Edmonds-Karp 最大流）、`std.container.scc`（Tarjan 强连通分量）、
  `std.container.match`（Kuhn 二分图最大匹配），集成示例 `examples/stdgraph2.c6`
  （`make std-graph2`）。错误号段 `std.container.mst`=0x613d … `std.container.match`=0x6140
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十六批（检索与关键词）**：`std.text.inverted`（倒排索引 + AND 查询）、
  `std.text.bm25`（BM25 相关度打分）、`std.text.keyword`（词频 Top-N 与停用词过滤）、
  `std.text.stem`（轻量英文词干化），集成示例 `examples/stdsearch2.c6`
  （`make std-search2`）。错误号段 `std.text.inverted`=0x6139 … `std.text.stem`=0x613c
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十五批（线性代数）**：`std.core.lu`（PLU 分解，反复求解/求逆/行列式）、
  `std.core.eigen`（Jacobi 特征分解 + 幂法）、`std.core.tridiag`（Thomas 三对角求解）、
  `std.core.sparse`（CSR 稀疏矩阵 SpMV/转置），集成示例 `examples/stdlinalg.c6`
  （`make std-linalg`）。错误号段 `std.core.lu`=0x6135 … `std.core.sparse`=0x6138
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十四批（数值方法与拟合）**：`std.core.solve`（二分/牛顿/割线求根）、
  `std.core.ode`（Euler/中点/RK4 定步长积分）、`std.core.optimize`（黄金分割/三分/
  网格求一维极小）、`std.core.least`（直线与多项式最小二乘），集成示例
  `examples/stdmath3.c6`（`make std-math3`）。错误号段 `std.core.solve`=0x6131 …
  `std.core.least`=0x6134（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十三批（async 之上再盖一层）**：`std.core.executor`（事件循环执行器）、
  `std.os.asio`（异步按行读）、`std.core.retry`（指数退避重试）、`std.core.awaitgroup`
  （完成计数组），集成示例 `examples/stdasync2.c6`（`make std-async2`）。错误号段
  `std.core.executor`=0x612d … `std.core.awaitgroup`=0x6130（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第七十二批（异步编程基础）**：`std.core.future`（Future/Promise 与
  all/any 组合）、`std.core.timer`（定时器小顶堆）、`std.core.task`（协作式任务调度）、
  `std.os.reactor`（poll + 定时器的事件循环），集成示例 `examples/stdasync.c6`
  （`make std-async`）。错误号段 `std.core.future`=0x6129 … `std.os.reactor`=0x612c
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十一批（匹配与对齐）**：`std.text.aho`（Aho-Corasick 多模式匹配）、
  `std.text.rabin`（Rabin-Karp 滚动哈希）、`std.container.interval`（闭区间集合）、
  `std.text.align`（Needleman-Wunsch 全局比对），集成示例 `examples/stdmatch.c6`
  （`make std-match`）。错误号段 `std.text.aho`=0x6125 … `std.text.align`=0x6128
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第七十批（系统配置文件）**：`std.data.dotenv`（`.env` 解析）、
  `std.data.hosts`（`/etc/hosts`）、`std.data.resolvconf`（`/etc/resolv.conf`）、
  `std.data.knownhosts`（SSH `known_hosts`），集成示例 `examples/stdcfg.c6`
  （`make std-cfg2`）。错误号段 `std.data.dotenv`=0x6121 … `std.data.knownhosts`=0x6124
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十九批（文本分析）**：`std.text.words`（切词游标）、
  `std.text.sentences`（切句游标）、`std.text.ngram`（字符 n-gram 池）、
  `std.text.readability`（音节估计 + Flesch 指数与年级），集成示例
  `examples/stdtextan.c6`（`make std-textan`）。错误号段 `std.text.words`=0x611d …
  `std.text.readability`=0x6120（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十八批（轻量标记语言）**：`std.text.rst`（reST 标题/指令/列表）、
  `std.text.org`（Org 标题层级/TODO/标签/链接）、`std.text.tex`（LaTeX 章节/环境/
  转义）、`std.text.pod`（POD 段落与格式化码剥离），集成示例
  `examples/stdmarkup.c6`（`make std-markup`）。错误号段 `std.text.rst`=0x6119 …
  `std.text.pod`=0x611c（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十七批（小型文本协议）**：`std.net.irc`（IRC 消息解析/构造）、
  `std.net.gopher`（Gopher 菜单游标）、`std.net.whois`（WHOIS 字段游标）、
  `std.net.ident`（RFC 1413 查询/应答），集成示例 `examples/stdnet2.c6`
  （`make std-proto3`）。错误号段 `std.net.irc`=0x6115 … `std.net.ident`=0x6118
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十六批（老音频格式头）**：`std.data.aiff`（FORM 块 + 80 位扩展浮点
  采样率）、`std.data.au`（Sun `.au` 编码表）、`std.data.voc`（Creative Voice 块遍历）、
  `std.data.ircam`（IRCAM `SF` 浮点采样率），集成示例 `examples/stdlegacy2.c6`
  （`make std-audio2`）。错误号段 `std.data.aiff`=0x6111 … `std.data.ircam`=0x6114
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十五批（字符串算法）**：`std.text.kmp`（KMP + 可重叠计数）、
  `std.text.bmh`（Boyer-Moore-Horspool）、`std.text.suffix`（后缀数组 + 二分检索 +
  Kasai LCP）、`std.text.wordplay`（回文/最长回文/倒序单词/异位词指纹），集成示例
  `examples/stdsearch.c6`（`make std-search`）。错误号段 `std.text.kmp`=0x610d …
  `std.text.wordplay`=0x6110（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十四批（统计小工具）**：`std.core.histogram`（等宽直方图与众数箱）、
  `std.core.moving`（SMA/EMA 滑动平均）、`std.core.series`（均值/方差/协方差/相关）、
  `std.core.quantile`（分位数、中位数、四分位距），集成示例
  `examples/stdstats2.c6`（`make std-stats`，链接带 `-lm`）。错误号段
  `std.core.histogram`=0x6109 … `std.core.quantile`=0x610c
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十三批（基础容器补充）**：`std.container.stack`（i64 栈）、
  `std.container.queue`（环形 FIFO）、`std.container.slots`（位图槽位分配器）、
  `std.container.bag`（i64 多重集合，墓碑删除），集成示例
  `examples/stdcontainers.c6`（`make std-cont`）。错误号段
  `std.container.stack`=0x6105 … `std.container.bag`=0x6108
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十二批（颜色与单位）**：`std.core.color`（RGBA 与 HSL/HSV、hex 解析
  生成、混合、亮度与对比度）、`std.data.palette`（GIMP `.gpl` 与 hex 列表）、
  `std.text.colorname`（40 个 CSS 命名颜色 + 最近匹配）、`std.core.units`（长度/
  质量/温度/字节换算），集成示例 `examples/stdcolor.c6`（`make std-color`）。
  错误号段 `std.core.color`=0x6101 … `std.core.units`=0x6104
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十一批（文本清洗与标注）**：`std.text.sanitize`（四项开关的清洗器）、
  `std.text.tabs`（制表符展开/还原）、`std.text.quote`（shell 引用与去引用）、
  `std.text.nato`（NATO/ICAO 拼读与解码），集成示例 `examples/stdclean.c6`
  （`make std-clean`）。错误号段 `std.text.sanitize`=0x60fd … `std.text.nato`=0x6100
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第六十批（二进制与数值工具）**：`std.core.binio`（LE/BE 整数读写游标）、
  `std.core.bitio`（按位读写，MSB-first）、`std.core.half`（fp16 与 bfloat16 转换）、
  `std.core.align`（对齐/2 的幂/按倍数取整），集成示例 `examples/stdbin2.c6`
  （`make std-bin2`，链接带 `-lm`）。错误号段 `std.core.binio`=0x60f9 …
  `std.core.align`=0x60fc（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十九批（Linux 配置文本）**：`std.os.mounts`（/proc/mounts + 八进制
  反转义）、`std.os.fstab`（4~6 字段与默认值）、`std.os.osrelease`（键值与引号剥离）、
  `std.os.systemd`（unit 文件分段与取值），集成示例 `examples/stdlinux.c6`
  （`make std-linux`）。错误号段 `std.os.mounts`=0x60f5 … `std.os.systemd`=0x60f8
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十八批（校验与纠错）**：`std.encoding.luhn`（Luhn/ISBN-10/ISBN-13/
  Verhoeff 校验位）、`std.encoding.crc16`（CRC-8 与四种 CRC-16，流式方法）、
  `std.encoding.hamming`（汉明 (7,4) 编解码与纠 1 位错）、`std.encoding.classic`
  （凯撒/ROT13/Atbash/维吉尼亚/异或/栅栏），集成示例 `examples/stdcheck.c6`
  （`make std-check`）。错误号段 `std.encoding.luhn`=0x60f1 … `std.encoding.classic`=0x60f4
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十七批（目标文件与包）**：`std.data.ar`（Unix 归档，含 GNU/BSD 长名）、
  `std.data.coff`（MS COFF 头/节/符号表）、`std.data.class`（Java class 常量池与
  方法表）、`std.data.rpm`（lead + 主头索引表），集成示例 `examples/stdpkg.c6`
  （`make std-pkg`）。四个模块都提供游标方法。错误号段 `std.data.ar`=0x60ed …
  `std.data.rpm`=0x60f0（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十六批（地理编码）**：`std.core.geo`（haversine 距离、方位、目的地、
  半径包围盒）、`std.data.geohash`（编码/解码/边界/邻居）、`std.data.maidenhead`
  （2/4/6/8 位网格）、`std.data.dms`（度分秒解析与格式化，带 `to_deg`/`from_deg`/
  `format` 方法），集成示例 `examples/stdgeo.c6`（`make std-geo`，链接带 `-lm`）。
  错误号段 `std.core.geo`=0x60e9 … `std.data.dms`=0x60ec（`c6_err_std_slots[]`
  追加，`grammar.md` §8.1 同步）。

- **标准库第五十五批（凭据与配置）**：`std.data.netrc`（`.netrc` 凭据 + `find` 兜底）、
  `std.data.sshconfig`（`Host` 分块、`*`/`?` 与 `!` 匹配、块内取键）、
  `std.data.keys`（`authorized_keys` 行，含引号选项）、`std.data.crontab`（定时行 +
  `@reboot` 别名 + 环境变量双游标），集成示例 `examples/stdcreds.c6`
  （`make std-creds`）。四个模块都提供游标方法。错误号段 `std.data.netrc`=0x60e5 …
  `std.data.crontab`=0x60e8（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十四批（字幕与播放列表）**：`std.data.srt`（SubRip + WebVTT）、
  `std.data.ass`（ASS/SSA 脚本信息与事件）、`std.data.lrc`（LRC 歌词与元信息）、
  `std.data.m3u`（M3U/M3U8，含 `#EXTINF` 与 HLS 判断），集成示例
  `examples/stdsubs.c6`（`make std-subs`）。四个模块都提供**游标方法**
  （`doc.open`/`doc.next`/`doc.count`/`doc.seek`/`doc.rewind`）。错误号段
  `std.data.srt`=0x60e1 … `std.data.m3u`=0x60e4（`c6_err_std_slots[]` 追加）。

- **标准库：状态型模块统一方法化**：`std.container.fenwick`、`segtree`、`dsu`、
  `bloom`、`treap`、`heap`、`skiplist`、`counter` 与 `std.os.log` 的函数改为裸方法名
  （`f.add`、`t.put`、`h.push`、`lg.dump` 等），`test` 块与
  `examples/stdstruct.c6`、`examples/stdordered.c6`、`examples/stddb.c6` 一并改为
  方法调用；顺带解决字段与同名方法的冲突（`Dsu.nsets`、`Bloom.set_bits`、
  `Log.nfilt/ndrop`、`Counter.sum`）。

- **标准库第五十三批（变换式压缩积木）**：`std.encoding.bwt`（Burrows-Wheeler 双向
  变换）、`std.encoding.mtf`（Move-To-Front）、`std.encoding.delta`（字节与 i64
  差分）、`std.encoding.huffman`（规范 Huffman 建表/编码/解码），集成示例
  `examples/stdcmp.c6`（`make std-bwt`）。错误号段 `std.encoding.bwt`=0x60dd …
  `std.encoding.huffman`=0x60e0（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十二批（有序容器）**：`std.container.treap`（随机化 BST + 排名/第 k
  小）、`std.container.heap`（二叉堆，含 pushpop 与原地堆化）、
  `std.container.skiplist`（8 层跳表 + 有序遍历）、`std.container.counter`（字符串
  频次计数），集成示例 `examples/stdordered.c6`（`make std-ordered`）。错误号段
  `std.container.treap`=0x60d9 … `std.container.counter`=0x60dc
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十一批（非加密散列补齐）**：`std.encoding.fnv`（FNV-1/1a 32/64 位 +
  流式）、`std.encoding.adler32`（流式 + 合并）、`std.encoding.murmur3`
  （32 位与 x64 128 位）、`std.encoding.siphash`（2-4 / 1-3，带官方向量），集成
  示例 `examples/stdhash2.c6`（`make std-hash2`）。错误号段 `std.encoding.fnv`=0x60d5 …
  `std.encoding.siphash`=0x60d8（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第五十批（日志与数据库）**：`std.os.log`（定长环形日志，级别过滤）、
  `std.data.sqlite`（文件头 + B-tree 页 + 单元 + 变长整数）、`std.net.postgres`
  （v3 报文、启动包、错误字段）、`std.net.mysql`（报文拆帧、HandshakeV10、
  长度编码整数、COM_QUERY），集成示例 `examples/stddb.c6`（`make std-db`）。
  错误号段 `std.os.log`=0x60d1 … `std.net.mysql`=0x60d4（`c6_err_std_slots[]`
  追加，`grammar.md` §8.1 同步）。

- **标准库第四十九批（网络报文）**：`std.net.ntp`（NTPv4 报文与时间戳换算）、
  `std.net.syslog`（RFC 5424 / 3164 解析与构造）、`std.net.stun`（STUN 头/属性/
  XOR-MAPPED-ADDRESS）、`std.net.tftp`（RRQ/WRQ/DATA/ACK/ERROR/OACK），集成示例
  `examples/stdpacket.c6`（`make std-packet`）。错误号段 `std.net.ntp`=0x60cd …
  `std.net.tftp`=0x60d0（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十八批（时间工具）**：`std.os.calendar`（历法换算 / 星期 / ISO 周）、
  `std.os.iso8601`（解析与格式化，带偏移换算）、`std.os.duration`（时长串解析与
  格式化）、`std.os.cron`（五字段表达式 + 下次运行时间），集成示例
  `examples/stdtime.c6`（`make std-time`）。错误号段 `std.os.calendar`=0x60c9 …
  `std.os.cron`=0x60cc（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十七批（数值工具）**：`std.core.vector`（Vec2/Vec3 运算）、
  `std.core.polynomial`（求值/求导/加减乘/二次求根）、`std.core.fft`（基 2 迭代
  FFT，正逆变换）、`std.core.spline`（贝塞尔/Hermite/Catmull-Rom），集成示例
  `examples/stdnumeric.c6`（`make std-math2`，链接带 `-lm`）。错误号段
  `std.core.vector`=0x60c5 … `std.core.spline`=0x60c8（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第四十六批（文本变换）**：`std.text.slug`（URL slug，UTF-8 + 去音标）、
  `std.text.casing`（snake/kebab/camel/Pascal/title 互转）、`std.text.roman`
  （罗马数字往返 + 标准形式校验）、`std.text.phonetic`（Soundex + 简化 Metaphone），
  集成示例 `examples/stdwords.c6`（`make std-words`）。错误号段
  `std.text.slug`=0x60c1 … `std.text.phonetic`=0x60c4（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第四十五批（基础数据结构）**：`std.container.fenwick`（树状数组 + 前缀
  定位）、`std.container.segtree`（迭代线段树，求和/最值）、`std.container.dsu`
  （并查集，路径减半 + 按大小合并）、`std.container.bloom`（布隆过滤器），集成
  示例 `examples/stdstruct.c6`（`make std-ds`）。错误号段
  `std.container.fenwick`=0x60bd … `std.container.bloom`=0x60c0
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十四批（文本行协议）**：`std.net.smtp`（应答/命令/DATA 点填充）、
  `std.net.ftp`（应答/PASV/LIST/MLSD）、`std.net.redis`（RESP 编解码）、
  `std.net.telnet`（IAC 协商与去转义），集成示例 `examples/stdproto2.c6`
  （`make std-proto2`）。错误号段 `std.net.smtp`=0x60b9 … `std.net.telnet`=0x60bc
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十三批（音频容器）**：`std.data.mp3`（ID3v2/v1 + MPEG 帧头）、
  `std.data.ogg`（页头 + Vorbis/Opus/Speex/FLAC 识别）、`std.data.flac`（STREAMINFO
  与 VORBIS_COMMENT）、`std.data.midi`（MThd/MTrk + 变长量事件），集成示例
  `examples/stdaudio.c6`（`make std-audio`）。错误号段 `std.data.mp3`=0x60b5 …
  `std.data.midi`=0x60b8（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十二批（老式文本编码）**：`std.encoding.base91`（basE91）、
  `std.encoding.uu`（uuencode/uudecode）、`std.encoding.yenc`（yEnc 含 `=ybegin`
  头部字段）、`std.encoding.ebcdic`（CP037 双向表），集成示例
  `examples/stdtranscode.c6`（`make std-transcode`）。错误号段
  `std.encoding.base91`=0x60b1 … `std.encoding.ebcdic`=0x60b4
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十一批（分区与文件系统）**：`std.data.mbr`（MBR + GPT）、
  `std.data.fat`（FAT12/16/32 BPB 与目录项）、`std.data.iso`（ISO 9660 主卷与
  目录记录）、`std.data.ext2`（超级块 + 块组描述符 + inode），集成示例
  `examples/stddisk.c6`（`make std-disk`）。错误号段 `std.data.mbr`=0x60ad …
  `std.data.ext2`=0x60b0（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第四十批（字体与矢量）**：`std.data.bdf`（BDF 位图字体）、
  `std.data.woff`（WOFF 1.0 容器）、`std.data.svg`（路径规范化 + 包围盒）、
  `std.data.ttf`（表目录 + cmap/hmtx 度量），集成示例 `examples/stdfont.c6`
  （`make std-font`，链接带 `-lm`）。错误号段 `std.data.bdf`=0x60a9 …
  `std.data.ttf`=0x60ac（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第三十九批（老图形格式）**：`std.data.pcx`（RLE + 调色板/24 位/1 位）、
  `std.data.hdr`（Radiance RGBE，新老两种扫描线，含 `hdr_to_rgb`）、
  `std.data.xbm`（C 源码位图）、`std.data.xpm`（C 源码彩图 + 透明键），集成示例
  `examples/stdlegacy.c6`（`make std-legacy`）。错误号段 `std.data.pcx`=0x60a5 …
  `std.data.xpm`=0x60a8（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第三十八批（哈希与校验）**：`std.encoding.sha3`（SHA3-224/256/384/512 +
  SHAKE128/256）、`std.encoding.blake2s`（输出 1~32 字节）、`std.encoding.crc32c`
  （CRC-32C，含分段接口）、`std.encoding.xxhash`（XXH32/XXH64，一次性 + 流式），
  集成示例 `examples/stdhash.c6`（`make std-hash`）。错误号段
  `std.encoding.sha3`=0x60a1 … `std.encoding.xxhash`=0x60a4（`c6_err_std_slots[]`
  追加，`grammar.md` §8.1 同步）。

- **标准库第三十七批（系统视图）**：`std.os.sysinfo` / `std.os.resource` /
  `std.os.user` / `std.os.pty` 四个 libc 薄封装模块，集成示例
  `examples/stdsys.c6`（`make std-sys`）。sysinfo 给 uname/运行时长/负载/CPU 数/
  页大小；resource 给 rlimit 与 getrusage（毫秒 CPU 时间、峰值 RSS、缺页、上下文
  切换）；user 给 passwd/group 查询（查不到 0、出错 -1）；pty 给伪终端一对 +
  fork 子进程 + 带超时的收发 + 窗口大小。错误号段 `std.os.sysinfo`=0x609d …
  `std.os.pty`=0x60a0（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第三十六批（序列化与标记）**：`std.data.bson` / `std.data.ubjson` /
  `std.data.plist` / `std.text.markdown` 四个零分配模块，集成示例
  `examples/stdser.c6`（`make std-ser`）。BSON 逐元素切视图并做 int32 符号扩展；
  UBJSON 走事件流 + 容器栈，支持 `$`/`#` 优化容器；plist 解 `bplist00` 的偏移表
  与引用号（支持 null/bool/int/real/date/data/ASCII/UTF-16/array/dict/uid）；
  markdown 把常用子集渲染成 HTML（标题/段落/围栏代码/引用/列表/分隔线 +
  行内代码、粗斜体、链接、自动链接）。错误号段 `std.data.bson`=0x6099 …
  `std.text.markdown`=0x609c（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第三十五批（二进制容器格式）**：`std.data.cpio` / `std.data.pe` /
  `std.data.macho` / `std.data.wasm` 四个零分配结构解析模块，集成示例
  `examples/stdexec.c6`（`make std-exec`）。cpio 认 newc/crc；pe 走 DOS 头到节表
  并做 RVA→文件偏移映射（PE32/PE32+ 分开处理）；macho 认 thin 32/64 位与 fat
  外壳，抓 `LC_UUID`/`LC_MAIN`；wasm 逐节遍历并解导出表。错误号段
  `std.data.cpio`=0x6095 … `std.data.wasm`=0x6098（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第三十四批（网络协议编解码）**：`std.net.sse` / `std.net.socks5` /
  `std.net.mqtt` / `std.encoding.snappy` 四个零分配字节层编解码模块，集成示例
  `examples/stdproto.c6`（`make std-proto`）。sse 按空行派发事件、多行 data 拼进
  调用方缓冲；socks5 构建问候/认证/请求并解析应答（IPv4/IPv6/域名）；
  mqtt 处理 3.1.1 的固定头与变长剩余长度、CONNECT/PUBLISH/SUBSCRIBE 与主题
  通配；snappy 实现块格式编解码（重叠复制、哈希表贪心匹配）。错误号段
  `std.net.sse`=0x6091 … `std.encoding.snappy`=0x6094（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第三十三批（结构化文本格式）**：`std.data.html` / `std.data.yaml` /
  `std.data.vcf` / `std.data.ics` 四个零分配读取器，集成示例
  `examples/stddoc.c6`（`make std-doc`）。html 是六种 token 的分词器（属性按需
  扫、`script` 走原文、实体解码）；yaml 是扁平事件 + `depth`，支持注释与引号
  但不管流式与块标量；vcf/ics 都是「先摊平折行，再逐行读」。错误号段
  `std.data.html`=0x608d … `std.data.ics`=0x6090（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第三十二批（图像与 LZW）**：`std.encoding.lzw` / `std.data.gif` /
  `std.data.tiff` / `std.data.ico` 四个零分配模块，集成示例
  `examples/stdgfx.c6`（`make std-gfx`）。lzw 是 GIF 变体（LSB 打包、clear/eoi、
  码宽 2..12）；gif 支持全局/局部调色板、透明色、隔行扫描与多帧；tiff 支持
  II/MM 字节序、STRIP、8 位、none/Deflate(zlib)/PackBits 压缩与 RGB/灰度；
  ico 支持 DIB（1/4/8/24/32 位）与内嵌 PNG 负载。顺带给 `std.data.png` 补了
  像素解码 `png_decode`（颜色类型 0/2/3/4/6、五种滤波、tRNS）。错误号段
  `std.encoding.lzw`=0x6089 … `std.data.ico`=0x608c（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第三十一批（编码与凭据）**：`std.encoding.asn1` / `std.data.x509` /
  `std.data.jwt` / `std.encoding.otp` 四个零分配模块，集成示例
  `examples/stdenc.c6`（`make std-enc`）。asn1 是 DER 读取器（多字节 tag、长
  长度、INTEGER/OID/BIT STRING/时间/字符串解码）；x509 在它上面解析 v3 证书
  （版本/序列号/签名 OID/issuer·subject 的 CN·O·C/有效期/公钥位数/签名视图，
  不验签）；jwt 验 HS256/HS384/HS512 紧凑令牌（常量时间比较，`alg=none` 与非
  HMAC 拒绝）；otp 给 RFC 4226 的 HOTP 与 RFC 6238 的 TOTP（带时间窗口校验）。
  `std.encoding.sha512` 顺带补 `hmac_sha384`。错误号段 `std.encoding.asn1`=0x6085
  … `std.encoding.otp`=0x6088（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第三十批（图像解码）**：`std.data.bmp` / `std.data.tga` /
  `std.data.qoi` / `std.data.pnm` 四个模块，集成示例 `examples/stdimg.c6`
  （`make std-img`）。四个解码器都输出 RGBA8888、零分配：bmp 支持 24/32 位
  真彩与 8 位调色板、上下行序与 4 字节行对齐；tga 支持类型 2/10（未压缩/
  RLE）与四种原点；qoi 既能解码全套操作码（INDEX/DIFF/LUMA/RUN/RGB/RGBA）
  也能编码（RUN/INDEX/RGB/RGBA）；pnm 支持 P5/P6、注释、maxval 1..65535
  与 8/16 位大端样本缩放。错误号段 `std.data.bmp`=0x6081 … `std.data.pnm`=0x6084
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第二十九批（二进制文件格式）**：`std.data.wav` / `std.data.png` /
  `std.data.elf` / `std.data.zip` 四个只读解析模块，集成示例
  `examples/stdbin.c6`（`make std-bin`）。wav 解析 RIFF/WAVE 的 `fmt `/`data`
  块（跳过未知块、奇数补齐、fmt 必须在 data 前）；png 遍历签名 + 块并校验
  IEEE CRC-32（`png_parse` 直接给 IHDR 的宽/高/位深/颜色类型）；elf 支持
  ELF32/64 与小端/大端，读头 + 节表并从 `shstrndx` 字符串表取节名；zip 从
  EOCD 找中央目录、按本地头取数据，stored 直接拷贝、deflate 走
  `std.encoding.deflate`，并校验 CRC-32 与大小。四个模块零分配、只读不拷贝。
  错误号段 `std.data.wav`=0x607d … `std.data.zip`=0x6080（`c6_err_std_slots[]`
  追加，`grammar.md` §8.1 同步）。

- **标准库第二十八批（压缩与归档）**：`std.encoding.deflate` /
  `std.encoding.zlib` / `std.encoding.gzip` / `std.encoding.tar` 四个模块，
  集成示例 `examples/stdarch.c6`（`make std-arch`）。deflate 的 `inflate` 完整
  支持 stored/固定 Huffman/动态 Huffman 三种块（回溯直接读输出缓冲），压缩侧
  给 `deflate_stored` 与「贪心 LZ77 + 固定 Huffman」的 `deflate_fixed`；zlib
  是 `78 01` 头 + DEFLATE + Adler-32（`adler32`/`adler32_update`）；gzip 是
  10 字节头 + DEFLATE + CRC-32/ISIZE（`gzip_crc32` 走 `std.core.crc`，
  `gzip_decompress` 会跳过 FEXTRA/FNAME/FCOMMENT/FHCRC 并校验页脚）；tar 是
  ustar 的读写（checksum、prefix/name 拆分、512 对齐、结尾两个零块）。四个
  模块都是零分配、调用方给缓冲。错误号段 `std.encoding.deflate`=0x6079 …
  `std.encoding.tar`=0x607c（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第二十七批（数值工具）**：`std.core.geometry` / `std.core.interp` /
  `std.core.stats` / `std.core.matrix` 四个模块，集成示例 `examples/stdcalc.c6`
  （`make std-calc`）。geometry 是 Vec2/Vec3/Rect（自由函数、纯值、牛顿迭代
  开方不链 libm）；interp 是 lerp/inv_lerp/remap/smoothstep 与 11 条缓动曲线
  （端点严格 0→1，sin 用 15 阶泰勒）加一维 Catmull-Rom；stats 是 Welford 流式
  均值/方差/最值，加中位数/分位数（就地排序 + 线性插值）/直方图/Pearson 相关；
  matrix 是行主序矩阵（`mat_strided` 支持子矩阵视图）与由调用方给 scratch 的
  行列式、线性方程组。四个模块都是纯函数、零分配、自成一体。错误号段
  `std.core.stats`=0x6075 … `std.core.interp`=0x6078（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第二十六批（数据格式）**：`std.data.bencode` / `std.data.msgpack` /
  `std.data.cbor` / `std.data.pem` 四个模块，集成示例 `examples/stddata.c6`
  （`make std-data`）。bencode 是 BitTorrent 的元信息格式（写整数/字节串/
  列表/字典，读端给标记流，拒绝前导零与溢出）；msgpack 与 cbor 是两种紧凑
  二进制（写端覆盖 nil/bool/整数/浮点/字符串/二进制/数组/映射，读端给
  `MpTag`/`CborTag`；msgpack 拒绝扩展类型与保留码，cbor 拒绝不定长、标签与
  `f7`/`f8`，半/单精度都转 f64）；pem 是 RFC 7468 的 BEGIN/END + Base64 封装
  （`pem_encode` 每行 64 列、`pem_reader` 多块迭代、`decode_der` 走
  `std.encoding.base64`）。四个模块都是纯函数、零分配、调用方给缓冲。错误号段
  `std.data.msgpack`=0x6071 … `std.data.pem`=0x6074（`c6_err_std_slots[]` 追加，
  `grammar.md` §8.1 同步）。

- **标准库第二十五批（对称加密基础）**：`std.encoding.aes` /
  `std.encoding.chacha20` / `std.encoding.poly1305` / `std.encoding.random`
  四个模块，集成示例 `examples/stdcipher.c6`（`make std-cipher`）。aes 是
  FIPS 197 的分组密码（`aes_key` 支持 128/192/256 位、10/12/14 轮，
  `encrypt_block`/`decrypt_block`/`ctr_xor`，S 盒与逆 S 盒由 GF(2^8) 生成）；
  chacha20 是 RFC 8439 的流密码（`chacha20_block`/`chacha20_xor`，12 字节
  nonce、32 位计数器）；poly1305 是一次性 MAC（5×26 位肢体做 130 位模运算、
  u64 乘积、无 128 位整数）；random 从 `/dev/urandom` 取安全随机
  （`rand_bytes`/`rand_u64`/`rand_below` 用拒绝采样避免取模偏置/`rand_hex`）。
  三者都只给原语：CTR/流密码未认证，组合方式（encrypt-then-MAC）写在文档与
  示例里。错误号段 `std.encoding.aes`=0x606d … `std.encoding.random`=0x6070
  （`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第二十四批（文件系统进阶）**：`std.os.walk` / `std.os.temp` /
  `std.os.lock` / `std.os.mmap` 四个模块，集成示例 `examples/stdfsx.c6`
  （`make std-fsx`）。walk 把 `std.os.fs` 的单层 `Dir` 包成整棵树
  （`walk`/`walk_stat` 带深度/符号链接/目录回调选项与文件/目录/字节计数，
  回调返回 0 跳过子树，`remove_tree` 后序删除）；temp 是 `mkstemp`/`mkdtemp`
  的安全封装（`temp_file`/`temp_file_named`/`temp_dir`，0600 + `FD_CLOEXEC`，
  不自动删除）；lock 是 `fcntl` 建议锁（`acquire` 的阻塞/非阻塞/超时三态、
  同一进程两个句柄不冲突、跨进程才互斥）；mmap 做文件与匿名映射
  （`map_file` 可写走 `MAP_SHARED`、`map_anon` 清零、`sync`/`read_at`/`write_at`
  带边界检查、`unmap` 可重复）。错误号段 `std.os.walk`=0x6069 …
  `std.os.mmap`=0x606c（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第二十三批（消息摘要与密钥派生）**：`std.encoding.md5` /
  `std.encoding.sha512` / `std.encoding.hkdf` / `std.encoding.pbkdf2` 四个模块，
  集成示例 `examples/stdcrypto.c6`（`make std-crypto`）。md5 是兼容用的校验和
  （`Md5` 的 `init`/`update`/`final`、`md5`/`md5_hex`/`md5_eq`，RFC 1321 的 T 表，
  明确标注不安全）；sha512 补 SHA-512/SHA-384 与 HMAC-SHA-512（128 位长度计数、
  `init384` 换 IV、`hmac_sha512` 的 128 字节块）；hkdf 在 HMAC-SHA-256 上做
  `extract`/`expand`（RFC 5869，空 salt 按 32 个零字节、expand 上限 8160 字节）；
  pbkdf2 是带迭代的口令 KDF（`pbkdf2_sha1`/`pbkdf2_sha256`，RFC 6070/8018，
  `iters <= 0` 直接拒绝）。错误号段 `std.encoding.md5`=0x6065 …
  `std.encoding.pbkdf2`=0x6068（`c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。

- **标准库第二十二批（Web 服务端）**：`std.net.httpd` / `std.net.router` /
  `std.net.assets` / `std.net.session` 四个模块，集成示例
  `examples/stdserve.c6`（`make std-serve`）。httpd 把 `std.net.http` 的解析和
  `std.net.tcp` 的收发接成服务端骨架（`httpd_listen`/`accept_conn`、`Conn` 的
  `read_request` 三态与 `begin`/`send_body`/`respond`/`respond_text`、
  `Server.serve_once` 的处理器回调；一次连接一个请求，chunked 请求直接 400）；
  router 是固定 32 条的路由表（`:name` 段参数、`*`/`*name` 尾段通配、方法
  大小写不敏感、`"*"` 任意方法、先注册先赢、按 `/` 严格切段）；assets 把一个
  root 目录当静态资源发（百分号解码后拒绝 `..`/NUL、归一后必须仍在 root 下、
  默认 `lstat` 拒符号链接、8 KiB 流式写出、Content-Type 走 `std.net.mime`）；
  session 是 16 槽的内存会话表（`create`/`find`/`destroy`/`expire`、
  `key=value\n` 数据行、`sid` cookie、id 来自 `std.core.rand` 且明确非密码学）。
  错误号段 `std.net.httpd`=0x6061 … `std.net.session`=0x6064（`c6_err_std_slots[]`
  追加，`grammar.md` §8.1 同步）。

- **标准库第二十一批（网络客户端）**：`std.net.udp` / `std.net.uds` /
  `std.net.resolver` / `std.net.httpc` 四个模块，集成示例
  `examples/stdclient.c6`（`make std-client`）。udp 是数据报薄封装
  （`udp_bind`/`udp_connect`、`send_to`/`send_bytes`/`recv_bytes`/`recv_from`、
  `set_timeout`/`set_broadcast`，超时 -1、空报文 0、缓冲区小就截断）；uds 是
  AF_UNIX 本地套接字（`uds_pair`、`uds_listen`/`uds_connect`/`accept_client`、
  `shutdown_write` 之后对端读到 EOF=0，路径 socket 的 `unlink` 交给调用方）；
  resolver 把 `std.net.dns` 的报文层和 `std.net.udp` 的传输层接起来
  （`resolver_open` 读 `/etc/resolv.conf`、`resolver_from_server`、`resolve_a`/
  `resolve_aaaa`/`resolve_ip`、`parse_reply` 校验 id/TC/rcode 并提取记录，
  `resolver_conf_parse`/`resolver_conf_file` 单独可测，`ipv4_format`/
  `ipv6_format`）；httpc 在 `std.net.tcp`+`std.net.url` 上做 HTTP/1.1 客户端
  （`build_request` 先量再写、`fetch` 一次到位、`parse_response` 的 1/0/-1 三态、
  chunked 解码含扩展与 trailer、`Response.header`/`header_int` 大小写不敏感，
  只做明文 `http://`）。错误号段 `std.net.udp`=0x605d … `std.net.httpc`=0x6060
  （`tcc/tccgen.c` 的 `c6_err_std_slots[]` 追加，`grammar.md` §8.1 同步）。
  另在 `std/core/err.c6` 里加 `#undef NO_DATA`：glibc 的 `<netdb.h>` 把这个
  名字定义成宏，会污染 `enum Error` 的成员名（import 是在导入方的宏环境里展开
  的）。

- **标准库第二十批（终端与进程控制）**：`std.os.tty` / `std.os.signal` /
  `std.os.pipe` / `std.os.poll` 四个模块，集成示例 `examples/stdterm.c6`
  （`make std-term`）。tty 是 termios 薄封装（`is_tty`、`size`/`width`/`height`、
  `TtyMode` 的 `raw`/`restore`/`is_active`，失败不动输出参数）；signal 包
  `sigaction`/`sigprocmask`/`raise`/`kill`（`install` 带 `SA_RESTART`、`ignore`/
  `reset`、`block`/`unblock`/`is_blocked`/`is_pending`、`send_self`/`send_to`、
  `signal_name`/`signal_number`，名字统一成动词以避开 libc 同名函数）；pipe 是
  匿名管道的 `Pipe`（`init`/`init_nonblock`、`read_bytes` 的 0=EOF、`read_exact`、
  `write_bytes` 返回实际字节数、`close_read`/`close_write`/`close_all`、
  `would_block()`，读写都重试 `EINTR`、fd 带 `FD_CLOEXEC`）；poll 把 `poll(2)`
  包成 32 槽零分配的 `PollSet`（`add` 同 fd 改事件、`wait` 返回就绪个数、
  `is_ready`/`ready`/`fd_at`）与单 fd 的 `wait_readable`/`wait_writable`。
  错误号段 `std.os.tty`=0x6059 … `std.os.poll`=0x605c（`c6_err_std_slots[]` 追加）。

- **标准库第十九批（并发与同步）**：`std.core.atomic` / `std.os.sync` /
  `std.os.thread` / `std.container.chan` 四个模块，集成示例
  `examples/stdthread.c6`（`make std-thread`）。atomic 是 `Atomic`/`Atomic32`
  的原子读写与读改写（默认 seq_cst，另有 `load_relaxed`/`store_release`
  发布口）、屏障与 TAS 自旋锁 `SpinLock`，走编译器的 `__atomic_*` 内建、
  不依赖 pthread；sync 是 pthread 薄封装的值类型 `Mutex`/`Cond`/`RWLock`/
  `Once`/`Semaphore`/`Barrier`（`init`/`destroy` 方法、`try_*`、限时等待）；
  thread 是线程身份/`cpu_count`/让步/改名与固定 worker 的 `ThreadPool`
  （任务队列由调用方给，`submit` 满时背压、`wait` 等空闲、`stop` join）；
  chan 是建在 Mutex/Cond 上的有界通道（元素按字节块拷贝，阻塞收发 +
  `try_*`/限时，`close_chan` 收尾）。错误号段 `std.core.atomic`=0x6055 …
  `std.container.chan`=0x6058（`tcc/tccgen.c` 的 `c6_err_std_slots[]` 追加）。

- **标准库第十八批（算法与容器）**：`std.container.graph` / `std.container.lru` /
  `std.container.trie` / `std.container.region` 四个模块，集成示例
  `examples/stdalgo.c6`（`make std-algo`）。graph 是前向星表示的图算法（BFS 无权
  最短路、迭代 DFS、Kahn 拓扑排序、并查集连通分量、非负权 Dijkstra + 前驱链）；
  lru 是链式哈希 + 双向链表的 O(1) 缓存（命中/未命中/淘汰统计）；trie 是任意
  字节键的前缀树（节点池由调用方给，池满不写坏结构）；region 是自动合并的
  半开区间集合（包含/重叠/找空隙，带溢出保护）。四个模块都零分配，错误号段
  `std.container.graph`=0x6051 … `std.container.region`=0x6054（`tcc/tccgen.c` 的
  `c6_err_std_slots[]` 追加）。

- **标准库第十七批（网络协议基础）**：`std.encoding.sha1` / `std.net.ws` /
  `std.net.dns` / `std.net.tcp` 四个模块，集成示例 `examples/stdwire.c6`
  （`make std-wire`）。sha1 是流式 + 一次性的 SHA-1 / HMAC-SHA1（含 RFC 2202
  与官方 100 万字节向量，文档写明只用于协议互操作）；ws 是 RFC 6455 的握手
  accept-key 与帧编解码（7/16/64 位长度、客户端掩码、区分「还不够」与「坏帧」）；
  dns 是 RFC 1035 的报文解析/查询构建（压缩指针防环、A/AAAA/CNAME、`*next`
  遍历）；tcp 是 POSIX 套接字薄封装（getaddrinfo、内核挑端口、poll 超时连接、
  收发/超时/半关闭，方法名避开 libc 的 send/recv/close/accept）。错误号段
  `std.encoding.sha1`=0x604d … `std.net.tcp`=0x6050（`tcc/tccgen.c` 的
  `c6_err_std_slots[]` 追加）。

- **标准库第十六批（命令行工具基础）**：`std.os.args` / `std.text.table` /
  `std.text.natural` / `std.os.proc` 四个模块，集成示例 `examples/stdcli.c6`
  （`make std-cli`）。args 是按规格表迭代的选项解析（长/短名、带值/开关、
  `--name=value`、`--` 终止、位置参数任意穿插，未知选项/缺值报错）；table 是按
  显示列宽对齐的表格（CJK 2 列、边框/竖线/内边距可关、左/右/居中）；natural 是
  自然排序（`file2 < file10`）与人类可读化（KiB/MiB、`1h 2m 3s`、千分位，且能
  反向解析）；proc 是 POSIX 子进程封装（fork+execvp+waitpid、退出码/信号、
  `/bin/sh -c`、PATH 查找）。错误号段 `std.os.args`=0x6049 … `std.os.proc`=0x604c
  （`tcc/tccgen.c` 的 `c6_err_std_slots[]` 追加）。

- **标准库第十五批（配置与文档格式）**：`std.data.toml` / `std.data.xml` /
  `std.data.query` / `std.text.template` 四个模块，集成示例
  `examples/stdconf.c6`（`make std-conf`）。toml 是事件式的 TOML 子集读取器
  （表/表数组、注释、基本与字面量字符串、十进制/0x/0o/0b 整数、浮点、布尔、
  跨行数组；语法错误给行号且能继续读）；xml 是零分配扫描器（START/END/SELF/TEXT、
  按需解析属性、CDATA 当文本、跳过注释/PI/DOCTYPE、32 层标签配对校验、实体解码）；
  query 是 form-urlencoded 的解析与构建（`+` 表空格、只按第一个 `=` 切、unreserved
  编码）；template 是 `{{name}}` 模板（`{{{{` 转义、缺变量严格/宽松两种模式、
  去重收集变量名）。错误号段 `std.data.toml`=0x6045 … `std.text.template`=0x6048
  （`tcc/tccgen.c` 的 `c6_err_std_slots[]` 追加）。

- **标准库第十四批（压缩与文本编码）**：`std.encoding.lz4` / `std.encoding.rle` /
  `std.encoding.base85` / `std.encoding.hexdump` 四个模块，集成示例
  `examples/stdpack.c6`（`make std-pack`）。lz4 是标准 LZ4 块格式的零分配实现
  （哈希表与输出缓冲都由调用方给；手写标准向量 + 独立参考实现双向交叉验证）；
  rle 是 PackBits 游程与一阶差分（模 256，缓变采样差分后压到 1/40）；
  base85 是 Ascii85（Adobe，`z` 简写/部分组/`~>`）与 Z85（ZeroMQ，长度约束）
  两套字母表，与 Python `base64.a85encode` 做了随机交叉验证；hexdump 按固定
  布局排版并能反向解析（只把「8 位十六进制 + 空白」当偏移）。错误号段
  `std.encoding.lz4`=0x6041 … `std.encoding.hexdump`=0x6044（`tcc/tccgen.c` 的
  `c6_err_std_slots[]` 追加）。

- **标准库第十三批（数值类型）**：`std.core.bignum` / `std.core.decimal` /
  `std.core.rational` / `std.core.complex` 四个模块，集成示例
  `examples/stdnum.c6`（`make std-num`）。bignum 是 1024 位的值类型大整数
  （加减乘、二进制长除法、u32 快速幂、2..36 进制互转，超限/除零/解析失败走
  `err`）；decimal 是 9 位小数的十进制定点，**乘除用自带的 128 位小工具**
  （tcc 没有 `__int128`）再按 half-up 收尾，`0.1 + 0.2` 精确等于 `0.3`，带 5
  种舍入模式与「恰好 N 位小数」的格式化，并与 Python `decimal` 做了随机交叉
  验证；rational 是始终最简的精确分数，`cmp` 用连分数比较（不经过 double）；
  complex 是 f64 复数（四则/共轭/模/归一化/整数幂，除零按 IEEE）。错误号段
  `std.core.bignum`=0x603d … `std.core.complex`=0x6040（`tcc/tccgen.c` 的
  `c6_err_std_slots[]` 追加）。

- **标准库第十二批（文本算法）**：`std.text.regex` / `std.text.diff` /
  `std.text.fuzzy` / `std.text.wrap` 四个模块，集成示例
  `examples/stdtext.c6`（`make std-text`）。regex 是回溯式正则：UTF-8 按码点
  匹配、位置给字节，捕获组/分支/字符类/`{m,n}` 与懒惰量词都有，单字符量词和
  「定长链 + 一层捕获组」走迭代快路径（`.*` 在 200KB 文本上是线性的），固定
  容量在编译期报错、匹配深度 4096 防爆栈；diff 是 Hirschberg 线性空间 LCS +
  `diff -u` 同形 hunk（先剥公共前后缀，工作区走 `Arena`，放不下不写半截）；
  fuzzy 是编辑距离/OSA/千分比相似度/子序列打分与 `fuzzy_best`（按码点，
  `FUZZY_MAX`=256）；wrap 按显示列折行（CJK 2 列、CJK 之间可断行、超长词硬切）
  并带整段缩进与居中。错误号段 `std.text.regex`=0x6039 … `std.text.wrap`=0x603c
  （`tcc/tccgen.c` 的 `c6_err_std_slots[]` 追加）。

- **标准库方法化**：`std/` 的普通结构体方法去掉 `reader_`/`writer_`/`cfile_`/`sha256_`/
  `arena_`/`random_`/`uuid_`/`inet_` 之类的接收者前缀，统一成 `pr->read_line(...)`、
  `b->write(...)`、`r.next_u64()`、`a.json_parse(...)`、`ip.is_private()`。方法符号
  仍是 `<Tag>_<name>`；模块里的裸名弱别名带模块前缀，所以 `close`/`ok`/`next`/`format`
  这些同名方法在不同结构体、不同模块之间可以共存，`foreach` 的 `has`/`next` 保持
  字面名不变。工厂和一次性函数（`reader_open`/`rand_seed`/`bw_open`/`csv_reader`/
  `ini_open`）仍是自由函数。`std/`、`examples/std*.c6`、`docs/stdlib.md`、`README.md`
  已全部改用方法语法。

- **标准库第十一批（嵌入式基础）**：`std.core.crc` / `std.core.fixed` /
  `std.core.pool` / `std.encoding.frame` 四个模块，集成示例
  `examples/stdembed.c6`（`make std-embed`）。crc 补 CRC-8（SMBUS/1-Wire）、
  CRC-16（CCITT-FALSE/XMODEM/MODBUS/ARC）、CRC-32C 与 Fletcher-16/LRC/XOR/
  sum8/sum16，全部逐位不带表并带流式 `*_update`；fixed 提供 Q16.16 的 `Fix`
  （饱和四则、开方、Taylor sin/cos，误差 < 1e-5）与 Q15 的 `Q15`（饱和乘法）；
  pool 是借用调用方缓冲的定长块分配器（O(1) alloc/free、块对齐、坏指针拒绝）；
  frame 是 COBS 与 SLIP（RFC 1055）的零分配分帧/转义（先量再写，坏格式不写
  半截）。四个模块都只依赖 `std.core.types`，不链 libc/libm、不分配，可以直接
  用在 freestanding/裸机程序里。错误号段 `std.core.crc`=0x6035 …
  `std.encoding.frame`=0x6038（`tcc/tccgen.c` 的 `c6_err_std_slots[]` 追加）。

- **标准库第十批**：`std.data.props` / `std.net.multipart` / `std.encoding.punycode` /
  `std.text.width` 四个模块，集成示例 `examples/stdform.c6`（`make std-form`）。
  props 读 `.properties`/`.env`（三种分隔符、`export`、续行、`\uXXXX` 与代理对、
  语法错误给行号，值视图保留转义原文、`decode` 才解）；multipart 零分配解析
  `multipart/form-data`（boundary 引号、伪分隔符当 preamble、无头 part、CRLF/LF）；
  punycode 覆盖 RFC 3492 与 IDNA 的 `xn--` 层（纯 ASCII 带结尾 `-`、63/255 字节
  上限、解码溢出检查）；width 用 Unicode 15.0 的 EastAsianWidth/通用类别表算
  终端列数并做裁剪/补齐（不做字素簇合并）。错误号段
  `std.data.props`=0x6031 … `std.text.width`=0x6034。

- **标准库第九批**：`std.container.list` / `std.container.ring` / `std.text.utf16` /
  `std.text.ansi` 四个模块，集成示例 `examples/stdnode.c6`（`make std-node`）。
  侵入式双向链表不拥有节点、remove 先确认归属；环形队列借用调用方数组、满时不
  覆盖；UTF-16 处理代理对/非法代理/截断；ANSI 构造器拼 SGR、256 色与光标移动，
  满了置 ok=0。错误号段 `std.container.list`=0x602d … `std.text.ansi`=0x6030。

- **标准库第八批**：`std.encoding.base58` / `std.encoding.varint` / `std.text.semver` /
  `std.net.cookie` 四个模块，集成示例 `examples/stdnext.c6`（`make std-next`）。
  Base58 走 Bitcoin 字母表、前导零写 `1`；varint 提供 LEB128 无符号/有符号
  （zigzag）编解码，解码区分成功/截断/非法；semver 严格按 SemVer 2.0.0 解析与
  比较优先级；cookie 零分配解析 Set-Cookie / Cookie:，属性名大小写不敏感。
  错误号段 `std.encoding.base58`=0x6029 … `std.net.cookie`=0x602c。

- **标准库第七批**：`std.container.bitset` / `std.text.glob` / `std.encoding.base32` /
  `std.net.http` 四个模块，集成示例 `examples/stdmore.c6`（`make std-more`）。
  bitset 借用调用方 `u64` 缓冲，末字多余位始终清零；glob 是 `Glob` 对象上的
  `match`/`match_path`，支持 `*`/`?`/字符类/转义；base32 覆盖 RFC 4648 标准表与
  base32hex，填充策略显式、拒绝非零填充位；http 零分配解析请求/响应，头字段名
  大小写不敏感、不接受 obs-fold。错误号段 `std.container.bitset`=0x6025 …
  `std.net.http`=0x6028；模块、示例、文档都按 `docs/stdlib.md` 的「API 形态：
  硬性要求」写成结构体方法。

- **标准库分目录**：`std/` 从平铺改成按领域分七个子目录。模块名就是路径，所以
  模块名多了一段（`std.vec` → `std.container.vec`、`std.err` → `std.core.err`）。
  分组：
  - `std/core/`：`types` `err` `mem` `math` `bits` `hash` `rand`
  - `std/text/`：`str` `strbuf` `fmt` `utf8` `ascii` `num`
  - `std/container/`：`vec` `span` `map` `set` `deque` `pqueue` `range` `sort`
  - `std/os/`：`io` `fs` `path` `env` `time`
  - `std/encoding/`：`codec` `base64` `sha256` `bitbuf` `uuid`
  - `std/data/`：`json` `csv` `ini`
  - `std/net/`：`inet` `url` `mime`

  编译器里的 std 错误号段表只改了名字，**槽位数值一个没动**（`std.core.err`
  仍是 0x6000），`errbase.def` 不动；`make stdtest` 改为遍历 `std/` 下的子目录。
- **标准库第三批**：`std.text.ascii` / `std.text.num` / `std.encoding.codec` / `std.core.rand` / `std.os.fs` /
  `std.container.set` 六个模块，集成示例 `examples/stdkit.c6`（`make std-kit`）；顺手修掉
  `std/container/map` 扩容复活墓碑的 bug（`std/container/set` 的对应用例钉住）。错误号段
  `std.text.ascii`=0x6013 … `std.container.set`=0x6018。
- **标准库第六批**：`std.net.inet` / `std.encoding.bitbuf` / `std.container.pqueue` / `std.data.ini` 四个模块，
  集成示例 `examples/stdnet.c6`（`make std-net`）。inet 的 IPv6 输出按 RFC 5952
  规范化（最长零段压缩、同长取第一个、v4-mapped 写点分），解析对前导零/多余冒号
  一律严格；bitbuf 是 MSB-first 的位读写器，越界只报 `FULL`/`SHORT` 而不写半截，
  `patch` 支持不移动游标的回填；pqueue 是托管二叉堆，比较器与 `std.container.sort` 通用，
  带 `push_pop`（top-k）与 `heapify`；ini 是零分配迭代读取器，坏行给准确行号。
  错误号段 `std.net.inet`=0x6021 … `std.data.ini`=0x6024。
- **标准库第五批**：`std.encoding.base64` / `std.net.url` / `std.encoding.uuid` / `std.net.mime` 四个模块，
  集成示例 `examples/stdweb.c6`（`make std-web`）。Base64 把「表」与「填充」变成显式
  参数（标准表/URL 安全表不能混用）；URL 是 RFC 3986 §5.2 的完整相对解析（§5.4 的
  23 条 normal + abnormal 用例钉死）；UUID 覆盖 v4（随机）/v5（SHA-1 名字派生，已知
  向量与 Python `uuid5` 一致）/v7（48 位毫秒时间戳）；MIME 是扩展名表 + 分类 + 魔数
  嗅探。错误号段 `std.encoding.base64`=0x601d … `std.net.mime`=0x6020。
- **标准库第四批**：`std.data.json` / `std.encoding.sha256` / `std.data.csv` / `std.os.env` 四个模块，
  集成示例 `examples/stdbox.c6`（`make std-box`）。JSON 是 arena 上的 DOM（数字保留
  原文、严格 RFC 8259、代理对解码）；SHA-256/HMAC 的 FIPS 180-4 与 RFC 4231 向量
  钉死在用例里；CSV 是零分配读取器 + 写调用方缓冲；env 管环境变量与 `argc/argv`。
  错误号段 `std.data.json`=0x6019 … `std.os.env`=0x601c。

## 2026-11-11

- **LLVM IR 后端**：按输出后缀 `.ll` 选择，复用整个前端 — `a6543f2`
- **交叉编译一条命令**：`--target=<triple>` / `--cc` / `--emit-llvm`，wasm 目标可跑 — `c36d1f6`
- **工具链改名**：构建产物统一叫 `tcc/c6`（原 `tcc/tcc`）
- **标准库 `std/` 首批**：一个文件一个 module，八个模块 + wordcount 集成示例 — `48c9193`
- **标准库扩充**：sort/mem/io/math/time + vec/str/map 增补 — `01ad893`
- **标准库第二批**：strbuf/utf8/bits/hash/path/deque，并加固 str/vec/fmt — `e5976f5`

## 2026-11-10

- **闭包 V2 收尾**：捕获式闭包 P0–P5 全部落地，文档与用例跟上 — `1364fe9`
- **`.c6` 后缀成为唯一开关**：删除 `-std=c6`，`.c` 文件永远按普通 C 编译 — `e066b5b`

## 2026-11-09

- **字符串插值**：`f".."` 是 `const char *`，`@f".."` 是托管对象 — `eb7df04`
- **引用计数 GC**：P0–P8 全流程 + 跨 TU 环检测 + 多环报告 — `e5b284e`
- **函数字面量**：`void(int x) { ... }` 是表达式，值就是函数指针 — `5404367`
- **闭包 P0/P1**：`closure` 类型、捕获扫描、标量捕获与调用改写 — `a077afd`
- **裸机**：自己写的 512 字节引导器把 c6 程序拉起来（`make fstest-bare`）— `455832c`

## 2026-11-08

- **module / import**：命名空间隔离，模块名就是它的路径 — `4be263a`

## 2026-11-07

- **元组**：`(T1, T2, ...)` 多返回值与解构 — `fd76ea9`
- **foreach**：数组 / 切片 / 整数区间遍历 — `ff1dc97`
- **async / await**：无栈协程 — `2e6fc87`
- **OS 线程**：`go` 改为真线程，协程派生改用 `co`（后来 `go` 更名为 `spawn`）— `6100ea8`
- **C99 输出后端**：`-c99` 把 c6 源码生成为可移植 C99 — `c2c279f`

## 2026-11-06

- **仓库初始化**：规范、补丁、构建脚本 — `8f77011`
- **变量必须初始化**：所有变量定义必须带初始化器（VLA 豁免）— `d113da7`
- **defer / errdefer / err**：用法说明与可运行示例 — `10a7e12`
- **切片 `T[:]`**：补丁 0011、文档与示例 — `fbab3dd`
- **结构体方法与 interface**：方法符号 `<Tag>_<meth>`，胖指针 + vtable — `7838182`
