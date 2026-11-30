# Monitor design — 补齐 c6c 帮助信息（CLI + 文档）

## Goal
按用户确认：以**现有代码为准**，自动补齐 c6c `-h/--help` 的帮助信息与
`README/docs` 中对应的帮助说明；只补文档/文案，不改编译器行为。

## Decomposition
- A. 代码侧审计：扫描 `c6c/src/*.c6` 实际识别的选项与子命令，比对
  `c6c/src/main.c6` 的 `usage()`；补漏、改掉与代码不符的描述。
- B. 文档侧审计：扫描 `c6c/README.md` 与 `c6c/docs/` 的帮助/用法段落，补齐
  与代码不一致或缺失的条目；不改与本任务无关的文档。
- C. 集成：审阅两份报告 → 独立编译冒烟 → 逐任务暂存提交。

## Acceptance criteria
1. `usage()` 覆盖所有被 CLI 实际识别的顶层选项与工程管理子命令，且所列条目
   与实际行为一致（worker 须给出代码位置清单）。
2. README/docs 的帮助段落与 `usage()`、`pm_help()` 及实际代码一致，不出现
   已废弃选项；不新增与本任务无关的章节。
3. `gcc -x c -O2 -o /tmp/c6c-help c6c/src/c6c.c6` 成功；`/tmp/c6c-help -h`
   与 `/tmp/c6c-help help` 退出码 0，输出包含补齐后的条目。
4. 改动仅限 `c6c/src/main.c6` 与文档文件；无运行时/语义改动。

## Risks
- 帮助文本位于单 TU amalgamate 文件里，误改解析分支会破坏编译 —— 边界限定为
  `usage()` 字符串字面量，编译冒烟兜底。
- worker 可能过度扩写文档 —— 要求「只补差异、不重写」并给出逐条依据。
- `out/` 构建树指向共享 checkout，只读；验证用独立 `/tmp` 编译，不在 `out/` 落盘。

## Status
Round 1 全部完成：CLI 帮助补齐（含 `-B` 文案订正）与 README/docs（含根
`docs/reference/cli.md`）补齐均已验收通过并经独立编译冒烟核实。

验收记录：`gcc -x c -O2 -o /tmp/c6c-help-final c6c/src/c6c.c6` → rc=0、0 个
`error:`；`-h` → rc=0、80 行、含全部新增条目；`help` → rc=0；`--version` →
两行如文档；`-Wa,--version` / `-print-file-name=plugin` / `-E -P -x c -` 与
文档一致；`build --help` → rc=2。`git diff --check` 干净。
