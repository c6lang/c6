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