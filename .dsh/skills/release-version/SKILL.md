---
name: release-version
description: 发布 c6 的一个版本：升 VERSION 与各处版本号、写 CHANGELOG、本地跑门禁、提交、打**附注 tag** `vX.Y.Z` 并推送（GitHub Release 只由 tag 触发，只推 main 不会发布）。当用户说「发布版本 / 发版 / release / 打 tag / 升版本号」，或问「GitHub Release 怎么还是旧版本」时使用。
whenToUse: 要发 c6 新版本、补打 tag、或 GitHub Release 页面版本落后于 CHANGELOG 时。
---

# 发布 c6 版本（打 tag 与推送）

## 版本的真值在哪

| 位置 | 内容 | 谁维护 |
|---|---|---|
| `VERSION`（仓库根） | `a.b.c`，**唯一真值** | 发版时手改 |
| `c6c/src/c6c.c6` 的 `C6C_VERSION` | 同一个号（`c6c -v`、各后端产物前缀都用它） | 手工同步 |
| `docs/reference/cli.md` 的「当前 `a.b.c`」 | 文档里的当前版本 | 手工同步 |
| `CHANGELOG.md` | 顶部 `## 未发布`；发版时在它下面插 `## a.b.c — YYYY-MM-DD` | 手写 |
| `tcc/config.h` 的 `C6_VERSION` | CMake 从 `VERSION` 生成 | **不要手改**（`tcc/.gitignore` 忽略） |
| `tcc/VERSION` | 内嵌上游 TinyCC 的兼容版本（`0.9.28rc`） | **发版时不要动** |

对外暴露：`c6 -v` 第一行、`pkgconf --modversion c6`、`find_package(c6 X.Y)`、
包名 `c6-<version>-<release>-<arch>`。预发布后缀（`rc` 之类）可以写在 `VERSION` 里，
CMake 只取数值段给 `project(VERSION)`，原串留在 `C6_VERSION_RAW` 给打包。

## 硬约定（CI 依赖它，违反就"发了但没发布"）

1. **GitHub Release 只由 `v*` tag 触发**：`.github/workflows/ci.yml` 的
   `on.push.tags: ['v*']` 加上 `release` job 的
   `if: startsWith(github.ref, 'refs/tags/v')`。**只推 `main` 不推 tag = 没有 Release。**
   历史教训：0.6.6 / 0.6.7 只改了 `VERSION` 和 CHANGELOG、**没打 tag**，所以
   GitHub Release 一直停在 `v0.6.5`，直到 0.6.8 才补齐。
2. tag 必须是**附注 tag**，注解主题写成 `c6 <VERSION>`：
   ```bash
   git tag -a v0.6.8 -m "c6 0.6.8"
   ```
   Release 的**标题**取 tag 注解的主题（`%(contents:subject)`）。
   轻量 tag 会被 CI checkout 变成指向提交的轻量 tag，标题就会退化成提交标题。
3. **版本提交**（那条动 `VERSION` 的提交）主题按约定写成 `c6 <VERSION>`，
   **正文就是 Release 说明**：`release` job 用
   `git log "$_tag" | awk '$2 == "c6 $_ver"'` 找这条提交并取它的 `%b`；
   找不到才退到「最后一个动 `VERSION` 的提交」，再退到 tag 注解。
   两者都空时 job 直接失败：`版本提交 <sha> 没有正文，tag 注解也是空的`。
   所以：**把「改了什么、怎么验收的」写进版本提交的正文**，别指望 GitHub 自动生成。

   CI 在 `package` job 的 **Check version identity** 一步硬挡（三个包都会红）：
   `VERSION` == `C6C_VERSION`、`CHANGELOG.md` 有 `## <VERSION> — ` 段落、
   `git log HEAD` 里**有一条主题正好是 `c6 <VERSION>` 的提交且正文非空**。
   注意它扫的是 `HEAD`：tag 运行里 `HEAD` 就是 tag 指向的提交，所以版本提交必须
   **在 tag 上可达**（通常是 tag 的顶点）。
   版本提交可以**没有文件改动**（号与 CHANGELOG 在上一条提交里改好了的时候）：
   `git commit --allow-empty -m "c6 <VERSION>" -m "<发布说明正文>"` 就是合法做法，
   别为了"让提交有内容"塞无关改动。
4. tag 打在 `main` 上，且 `main` 已推送：先 `git push origin main`，再 `git push origin vX.Y.Z`。
5. 同一个版本号只发一次。要改只能删 tag 重推
   （`git tag -d vX && git push origin :refs/tags/vX`），GitHub 上会留下一条旧 Release
   记录（可手动删），因此宁可在推之前把门禁跑绿。
6. `release` job 的 `needs` 是 `[test, package, regression, c6c]`；tag 上 `regression`
   一定会跑，所以**发布必然等完整回归**（约 10–20 分钟），不要以为推了 tag 就立刻有 Release。

## 步骤

### 1. 改号（四处，别漏）

```bash
cd /media/winger/_dde_data/superc
printf '0.6.8\n' > VERSION
# c6c/src/c6c.c6：C6C_VERSION "0.6.8"（注释里的 c6 0.6.x 一起改）
# docs/reference/cli.md：「当前 `0.6.8`」
```
`tcc/config.h` 由 CMake 重新生成（`cmake -S . -B build` 会读 `VERSION`），git 里看不到它。

### 2. 写 CHANGELOG

`## 未发布` 下面插新一节，日期用发版当天（`date +%F`）：

```markdown
## 未发布

（暂无）

## 0.6.8 — 2026-12-06

### 一句话说清这版的主题

- 改了什么、为什么；两边（c6c / tcc 形态 + 三后端）各自的落点；
- 门禁口径与结果（daily / c6c / lint 各几条）；
- 文档与测试新增了什么。
```

> **段落标题里的破折号必须是 em dash `—`（U+2014）**，不是 `-` 也不是 en dash `–`：
> CI 的断言是 `grep -q "^## ${_ver} — "`（按字节比），写成别的横线当场红。
> 日期部分 workflow **不校验格式**，但按约定写发版当天。
>
> **规模/提交数一律发版当天现算，别抄上一次记的数**。本仓库实测教训：
> 0.8.0 那节的「157 提交」是写完后再没更新过的死数，隔天预演已是 159，
> 到 2026-12-16 中午是 **173**（`git rev-list --count v0.7.0..HEAD`、
> `git diff --shortstat v0.7.0..HEAD` 给 files/insertions/deletions）。
> 同一条命令顺手复核版本身份四处：
> `cat VERSION` / `grep -n 'C6C_VERSION "' c6c/src/c6c.c6` / `grep -n "^## ${_ver} — " CHANGELOG.md` /
> `grep -n C6_VERSION tcc/config.h`，外加 `./c6c/build/c6c -v` 应回显
> `GNU ld (c6c <VERSION>) 2.42`；`tcc/VERSION` 是上游号（本轮 0.9.28rc）**禁改**。

### 3. 本地门禁先绿（推之前，必须）

```bash
cmake -S . -B build -G Ninja -DC6_ENABLE_TCC=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build -j"$(nproc)"

ctest --test-dir build -L daily -j 8                 # tcc 形态：self/errcheck/tests2/c99×2
ctest --test-dir build -L c6c -LE perf -j 8          # 自举 fixpoint + 三后端 + tcc 语料，约 15 min
ctest --test-dir build -R '^c6c-lint$'               # 源码格式/静态检查，秒级
```

`-LE perf` 是故意的：性能门槛只作参考，会因 runner 抖动误报。
`cmake --build build --target check-install` 可选（CI 的 `test` job 会做 staged install +
pkgconf 校验），改过安装布局时才需要本地跑。

**跑之前先认清这几个假绿点**（2026-12-16 在发版树上逐条实测，全部踩过或证伪过）：

1. **`-L c6c -LE perf` 的条数不是固定的**。`cmake/C6Testing.cmake:232-257` 的
   `elseif(BUILD_TESTING)` 分支会把 `c6c/tests/regression-c6c.list`（92 行）注册成
   `c6c-regression/*` 并打上 `c6c` 标签 ⇒ 同一份源码，OFF 树是 **99 条**（7 门禁 + 92 回归），
   另一棵configure 可能只有 **7 条**。别把「7/7」和「99/99」当成两个不同结论，
   报告时必须同时写**条数与 `-j`**。
2. **`-L daily` 只在 `-DC6_ENABLE_TCC=ON` 下注册**（`C6Testing.cmake:136`
   的 `if(BUILD_TESTING AND C6_ENABLE_TCC)`）。默认 configure 是 OFF，此时 `-L daily`
   是 **0 条命中**（`Total Tests: 0`），不是 5/5。写「daily 5/5」必须写明用的哪棵树。
   同理 `ubcheck` 也只有 ON 树注册。
3. **ON/OFF 两棵树共用同一个产物路径 `c6c/build/c6c`**（`cmake/C6CBuild.cmake:7-40`），
   换 configure 不会自动重做。**辨版判据要修正**：`nm -u | grep -c libtcc` 与
   `ldd | grep -c tcc` 在两棵树上**都是 0，毫无区分力**（链 libtcc 的是 `tcc/c6`，
   c6c 本体根本不链）。可靠的只有两条：① stage0 日志文案
   （`用 /usr/bin/cc 编出自举编译器` = OFF；`用 <repo>/tcc/c6 编出` = ON）；
   ② 产物大小/sha（本机实测 OFF **1,617,552 B**、ON **4,952,079 B**）。
   验 OFF 前必须 `rm -f c6c/build/c6c` 再构建，验完同样 `rm -f` 后盖回 ON。
4. **CI 的 runner 用 Unix Makefiles**（它的 `cmake` 命令行没写 `-G`），
   而 make 对自定义命令**只比时间戳、不比内容**。铁证：
   `cp /bin/true c6c/build/c6c && touch -d '+1 hour' c6c/build/c6c` 之后
   `make -C build c6c` 输出 `[100%] Built target c6c`、rc=0，冒充者原封不动留下。
   Ninja 会 `Re-checking globbed directories` → 重跑 CMake → 重做，所以**本地用 Ninja
   复演永远看不到这个坑**；要复演 CI 的假绿必须 `-G "Unix Makefiles"`。
5. **改了 `std/**.c6` 之后 `c6c` 目标不会重编** —— **已在 `ee240a4` 修掉**：宿主 `cc`
   走文本 include（`c6c/src/c6c.c6:86/95/102/110` 四个桥块再 `#include ../../std/analysis/<x>.c6`），
   CMake 原先只看得到命令行上那一个源文件；`ee240a4` 把 `std/analysis/*.c6` 整目录 glob 进
   `DEPENDS`（另补 `objcopy`/`ar` 的 `c6c/lib/rt.c6` 与 `stdub` 的 `std/core/err.c6`），
   只加依赖不改命令行，产物体逐字节不变。复核闭包的命令：
   `cc -x c -M c6c/src/c6c.c6 | tr ' \\' '\n\n' | grep '\.c6$' | sort -u`（实测 61 个 .c6）。
   **换机器/换分支仍要自检一次**：`touch std/analysis/emitc.c6 && cmake --build build --target c6c`
   应出现 stage 行（`c6c: 用 … 编出自举编译器`）；判据用 **stage 行 + 产物 mtime**，
   不要找 ninja 的 `no work to do` 文案（这一层外层是 tcc 的 gmake，中文输出里没有那句）。
6. **`--emit-c` / `--emit-c99` 不带 `-o` 会把 C 源写进被跟踪的 `a.out`** 并删掉 `a.out.fn`
   ——直接覆盖工作树。任何对拍一律显式 `-o $TMPDIR/xxx.c`，跑完 `git status --porcelain` 复核。
7. **native 运行期崩溃只有 wasm32 作业会露**。`c6c/tests/std-tests.sh:1-2` 逐模块是
   `-fsyntax-only`（**只编不跑**，从不执行 test 块），全 CI 只有
   `c6c/tests/wasm/std-parity.sh` 真跑 `c6c -test`（`:292` 会报「native 自己挂了而 wasm 跑完了」，
   且 CI 那一步明写不许 `|| true`）。**发版前本地务必补一条**：
   `C6C=$PWD/c6c/build/c6c STD_PARITY_PRESET=smoke STD_PARITY_TIMEOUT=30 bash c6c/tests/wasm/std-parity.sh`
   （绿态是 `PASS 220, FAIL 0, SKIP 4`；SKIP = map/pqueue/set/aead）。
   **但别把「std-parity 绿」读成「std 的 native 测试全过」**：它的口径是
   *native 与 wasm 两侧对拍*，native 自己崩/挂时只要两侧一致就算过。脚本自己会打这行：
   `std-parity: native 自己就有失败块（对拍仍算过） std/container/span.c6(5)
   std/data/geohash.c6(1) std/data/maidenhead.c6(1) std/data/mtl.c6(1) std/text/diff.c6(1)`
   （2026-12-16 我树实测）。⇒ 收工前必须**逐字读最后几行**，
   看到 `native 自己就有失败块` / `SKIPPED` 就在 CHANGELOG 里写明是既有账，
   别当成「本轮改动带来的红」，也别反过来拿它当「没问题」的证据。
8. 取证提示：**c6c 自产的 native ELF 没有节表**（`readelf -S` 报「此文件中没有节」、
   `nm`/`objdump -d` 出不来符号）。要看生成代码得
   `objdump -D -b binary -m i386:x86-64 --adjust-vma=0x400000 <bin>` 整镜像反汇编。
9. **`C6_EMIT_BACKEND=ast` 对手动调用完全不生效**——只有 `source` 了
   `c6c/tests/emit-backend.inc` 的脚本才认它。两条路是**不同程序不同旗子**：
   legacy = `c6c --emit-c`，ast = **`c6c99 --emit-c99 --single-c`**（外加
   `-I tests/c --c99-runtime=inline`）。铁证（2026-12-16 我实测）：对
   `c6c/tests/c/trigraph.c`，`C6_EMIT_BACKEND=ast ./build/c6c -I .. --emit-c` 两次调用
   产物 **sha 相同、1,209,087 字节、严格口径 734 条告警**（这是 legacy 的寄存器转写产物）；
   而 `./build/c6c99 -I tests/c --c99-runtime=inline --single-c` 出的是
   **964 字节、严格零告警**。⇒ 验新后端一律用 c6c99 那条；
   看到 1 MB 级的产物就知道拿错后端了，此时任何「严格绿/新后端绿」的结论都是假的。
   另外 `grep '某个助记符'` 的命中数不能当指令证据（函数名会撞字面），必须看上下文/字节。
10. **尺子的可比集全是单 unit**：`grep -rl '^import ' --include='*.c6'` 在 `c6c/tests`、`c6c/bench`、
    `tests/unit/cases` 里命中 **0 条**，而 `std` + `examples` 有 **494 条**。
    ⇒「新后端与旧后端齐平 104/0/1」只覆盖**单文件语义**，不覆盖多模块工程。
    判据：对真带 import 的语料（`std/container/bag.c6`）跑 `--single-c`，宿主报
    **18 个 `unknown type name 'i64'`** 而旧后端 0 error——这种形状现有门禁一条都照不到。
    拿单 unit 尺子的绿去证明「import 通路没问题」是假绿（2026-12-16 sub-073 实测）。
11. **旧后端那句「0 error」要带口径说**：`c6c --emit-c` 发的同一份产物在
    `-Wall -Wextra` 下是 **0 error / 1608 warning**（全是 `unused-label`），加 `-Werror` 就变 1608 error。
    ⇒ 报「旧后端能编过」必须同时说明用的是哪把告警尺子，否则与新后端「严格 85/110」不可比。
12. **AST 里有 `line` 字段 ≠ 拿到原文件行号**（我被这条骗过两次）：`std/analysis` 的
    `->line` 存的是 **pp 展开缓冲区的坐标**——文件一旦含 `#` 指令就整体偏移，宏展开还会往回漂。
    实测凭据：带 `#include` + 宏的语料里，源文件**第 5 行**的 `spawn` 被报成 `AS_SPAWN @ 7`。
    判据：任何「诊断带行号」的说法都要用**带 include/宏的夹具**去撞，别拿无 `#` 的单文件测
    （那种情况行号恰好恒等，会把假结论钉死）。
    反向的坑也在这：`c99-cli.sh`/`c99-ext.sh` 对 `TODO emitc` 文案是 **0 命中**，
    真正的断言藏在 `emitc.c6` 自己的 test 块（`strstr` 前缀匹配）——
    改文案前只 grep 测试脚本会得出「随便改都安全」的假结论。
13. **修「循环里复位游标」这类改动，证据必须是多个输入顺序都过，只过一种不算证**。
    实证（IMPORT 批，`8360b33`）：`em_program_all` 三条定义趟忘了把 `self->cur_unit` 复位到 `u`，
    单 unit 语料下这条**恒等**（`cur_unit` 本来就是那个 `u`）⇒ 104 条尺子一条都照不到；
    真语料上表现为「定义按最后扫到的 unit 前缀、引用按真 owner 前缀」⇒ 定义与引用两套名。
    修复后我要求**同源对照树**（撤掉修复重编）必须变红（`cc_err=15 / unknown=8`）、
    且人造两模块**三种命令行顺序**（单发 / `[m1 m2]` / `[m2 m1]`）**全都 0 error 0 warning**
    才算证——「同源树变红」证明修复是**因**，「多顺序全绿」证明它不是靠某个恰好顺序碰对的。
14. **报数必须同时报分母；`不一致 0` 比 `一致 N` 才有意义**。
    补语料批把尺子从 104 条涨到 107 条、普查从 110 涨到 113、unit 从 21/16 涨到 49/44——
    「一致 104/0/1」和「一致 107/0/1」是两个不同结论，只报前一个的句子在分母变大后全是废话。
    每次新增语料/断言，报告里要出现三组数：**改前基线、改后新分母、`不一致`/`失败` 计数不变**。
15. **`ctest` 自己不会重跑 configure**——新注册 `add_test` 之后直接 `ctest -L …` 读到的是
    **旧的 `CTestTestfile.cmake`**，于是「条数没变」是假的。
    实测（2026-12-17）：把 `c6c-c99import` 注册进 `-L c6c` 后，`ctest -L c6c -LE perf` 仍报 **7/7**，
    而同一天 `ctest -L c6c -N` 已列出 **8 条**；中间那次 `cmake --build --target pkgcheck` 才触发重配，
    重配后再测才是 **8/8**。⇒ **改过 `cmake/**` 必须先 `cmake --build <dir>` 再 `ctest`**，
    并且报数时同时写 `ctest -N` 的**注册条数**与 `ctest` 的**通过条数**；两者不一致 = 配置没刷新，
    不是工人报假数（我第一反应就判错了，差点因此退回一批干净的改动）。
    与第 4 条同源（make 只比时间戳）但方向相反：第 4 条让「该重跑的没重跑」，这条让「该出现的没出现」。
16. **凡清单走 `git grep`（只认已跟踪文件）的门禁，会在你 `git add` 那一刻才变红**。
    `tests/run-errbase.sh:52` 用 `git grep -l '^module ' -- '*.c6'` 扫模块 ⇒
    新建语料在 `??`（未跟踪）状态下跑 `-L daily` 是 5/5，一提交就红（`errbase.def 过期`）。
    这不是测试有 bug，它正是设计来逼人给新模块钉号的。
    ⇒ **新建 `.c6`/`.cmake`/清单类文件的批次，必须在「已 `git add`」的状态下再跑一遍
    `-L daily`/`-L c6c`**，别拿未跟踪状态的绿交差（我就欠了一次，见 `94e0d4a`）。

### 4. 提交（主题 `c6 <VERSION>`，正文=Release 说明）

```bash
git add -A && git commit -m "c6 0.6.8" -m "<发布说明正文：改了什么 + 门禁结果>"

# 号与 CHANGELOG 已经在功能提交里改好了时，版本提交只承载"说明"：
git commit --allow-empty -m "c6 0.6.8" -m "<发布说明正文>"
```
正文会被直接排版成 GitHub Release 的说明，按外面看的读者写，不是给评审看的。
功能提交仍可用自己的 `feat(...)`/`fix(...)` 主题；**发版说明只看这条 `c6 <版本>`**。

**推之前把 `Check version identity`（ci.yml:405-434）在本地逐字复演一遍**——它是整条链
最早的红灯，而它红的时候三种包已经打完了（`release` 因 `needs` 被 skip，GitHub 上看不见这版）：

```bash
_ver=$(tr -d '\n' < VERSION)
_macro=$(sed -n 's/^#define C6C_VERSION "\(.*\)"$/\1/p' c6c/src/c6c.c6)
[ "$_ver" = "$_macro" ] && echo "MATCH yes" || echo "MISMATCH: $_ver != $_macro"
grep -n "^## ${_ver} — " CHANGELOG.md || echo "缺 CHANGELOG 段落"
_c=$(git log --format='%H%x09%s' HEAD | awk -F'\t' -v want="c6 ${_ver}" '$2==want{print $1;exit}')
[ -n "$_c" ] && echo "版本提交 $(git rev-parse --short $_c)" || echo "缺主题为 c6 ${_ver} 的提交"
git log -1 --format='%b' "$_c" | grep -q '[^[:space:]]' && echo "正文非空" || echo "正文为空"
```

最容易漏的是第三条：**全仓库若没有一条主题正好等于 `c6 <VERSION>` 的提交，`package` 必红**。
`git log --all --format='%h|%s' | grep -c '|c6 <VERSION>$'` 数一下再走。
注意它扫的是 `HEAD`，所以这条提交必须**在 tag 上可达**（一般是 tag 顶点）。

### 5. 打附注 tag 并推送

```bash
git push origin main
git tag -a v0.6.8 -m "c6 0.6.8"          # 附注 tag，主题 c6 <VERSION>
git push origin v0.6.8                    # 这一步才真正触发发布
git ls-remote --tags origin | tail -3     # 确认远端有 v0.6.8（不是只在本地）
```

### 6. 盯 CI 与 Release

```bash
gh run list --limit 3                                   # 一条 main push、一条 tag push
gh run watch <tag-run-id> --interval 20 --exit-status    # 退出码非 0 就是红了
gh release list --limit 3
gh release view v0.6.8                                  # 标题应是 "c6 0.6.8"，正文是版本提交正文
gh release view v0.6.8 --json assets --jq '.assets[].name'
# 实际应有 **7 个资产**：deb / rpm / tgz 各一份 + 它们各自的 `.sha256` 边车
# （CPACK_PACKAGE_CHECKSUM=SHA256 会产出并随 packages/* 上传）+ SHA256SUMS。
# SHA256SUMS 只覆盖 3 个包本体，`sha256sum -c` 时 .sha256 不在内，这是预期不是缺漏。
```

产物来源分工：三个包由 `package` job 的 **cpack** 产出（`cmake -S . -B build-pkg` ——
注意 `build-pkg` 是**构建目录名**不是 target；本地预演包时照 ci.yml 原样配）；
`SHA256SUMS` 与 Release 的取用、排版、追加产物清单都在 `release` job 里做
（ci.yml:670 附近现生成）。

`check-install` 目标的安装契约现在是 **15 项**（c6 侧，另有「121 文件 / 59 篇文档」两条计数）；
`c6c/tests` 里还有一套 `c6c 安装契约` 是 **12 项**——两套口径别混着引用。

## 常见故障

| 现象 | 原因 / 处理 |
|---|---|
| GitHub Release 停在旧版本，CHANGELOG 却是新的 | 没推 tag（或 tag 是轻量/打在别的提交上）。`git ls-remote --tags origin` 对一下，补 `git tag -a` + `git push origin vX` |
| `package` job 红：`找不到主题为「c6 <ver>」的版本提交` | 版本提交主题写成了描述性标题（`feat: … 发布 0.6.8`）。补一条 `git commit --allow-empty -m "c6 <ver>" -m "<说明>"`，再把 tag 移到它：`git tag -d vX && git push origin :refs/tags/vX && git tag -a vX -m "c6 <ver>" <sha> && git push origin vX`（Release 还没发出时这么做是安全的） |
| `release` job 报`版本提交 … 没有正文，tag 注解也是空的` | 版本提交正文空、tag 注解只写了短标题。给版本提交补正文（amend 后重推 tag） |
| Release 标题变成某条提交的标题 | tag 是轻量的，或 tag 注解主题为空。删了重打成附注 tag |
| 门禁红在 `c6c-check-all` | 先看是不是自举 fixpoint（两遍编译产物不一致）或某个后端 diff，别急着发版 |
| 包名里版本是 `a.b.c-suffix` 但 `project(VERSION)` 只有数值段 | 符合设计：`C6_VERSION_RAW` 保留原串给打包，别去"修" |