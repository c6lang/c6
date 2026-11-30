# `c6c -r`：部分链接（partial link）设计

> 目标：用 c6c 自己的链接器替代 GNU `ld -r`，这是"去掉 GNU ld"的第一块。
> 内核构建里最常见的 `LD` 调用就是 `$(LD) -r -o built-in.a <一堆 .o>` 和
> `$(LD) -r -o vmlinux.o --whole-archive vmlinux.a`。
>
> **现状更正**：`c6c -r` / `-Wl,-r` 的 CLI 与部分链接器已实现（`src/main.c6` 的
> `-r` 分派 → `src/ldr.c6:1349` 的 `ld_partial()`；逐文件 `--whole-archive` 也生效，
> 回归见 `c6c/tests/ldrcheck.sh`）。下面第 4 节的「实施顺序」是当时的施工计划，
> 不是当前能力清单。

## 1. 现状（`src/ld.c6`，2156 行）

已有且可直接复用：

| 设施 | 位置 | 说明 |
|---|---|---|
| `LdObj` | 158 | 每个输入 `.o`：镜像、段表、`.symtab`/`.strtab` 下标、`sec_off[]`/`sec_out[]`/`symmap[]` |
| `LdGSym` | 171 | 全局符号表：名字、定义对象、输入段、段内偏移、绑定/类型/defined/used |
| `ld_load()` | 266 | 读入一个 ET_REL（含 ELF 头/段表/符号表校验） |
| `ld_sym_addr()` | 588 | 把 `(对象, 符号下标)` 解析成"当前已布局"的地址 |
| 重定位处理 | 700–900 | 已支持 `R_X86_64_64/PC32/PLT32/32/32S/16/8` 等 |

已有的输出路径是 **ET_EXEC**（可执行），`-r` 需要一条新的**输出 ET_REL**的路径。

## 2. 算法（`-r` 模式）

```
输入：N 个 .o（可来自 --whole-archive 的 .a，或显式列出）
输出：一个 .o（ET_REL），其段由所有输入的同类段拼接而成
```

1. **加载**：对每个输入调用 `ld_load()`；`.a` 展开成员（thin archive 按 `ar t` 的路径）。
2. **输出段划分**：按"段名 + 类型 + 标志"归并。约定：
   - `SHT_PROGBITS` 且 `SHF_EXECINSTR` → 同名段（`.text`/`.init.text`/…）
   - `SHT_PROGBITS` 且 `SHF_WRITE` → 同名段（`.data`/…）
   - `SHT_PROGBITS` 只读 → 同名段（`.rodata`/…）
   - `SHT_NOBITS` → `.bss`
   - `.rela*`/`.symtab`/`.strtab`/`.shstrtab` 不参与合并
   - `.discard.*`/`.comment`/`.note*` 丢弃
3. **布局**：对每个输出段，按输入顺序累加 `sec_off[obj][shndx]`，并按各输入的
   `sh_addralign` 对齐（**注意 round 298/342 的教训**：`__ex_table` 对齐 4、
   `.altinstructions`/`.altinstr_replacement` 对齐 1，否则定长条目被撑坏）。
4. **合并字节**：把每个输入段的字节拷到输出段的对应偏移。
5. **局部符号**：每个输入段的 `STB_LOCAL` 符号 → 输出段的 `(sec, sec_off + st_value)`；
   `STT_SECTION` 符号按输入段映射。
6. **全局符号**：
   - 定义：同名符号取第一个**强**定义；多重强定义报错；弱定义可被强定义覆盖。
   - 未定义（UND）而**无人定义**的 → 输出为 UND（保留给最终链接）。
7. **重定位**：
   - 对每个输入的 `.rela<seg>`：
     - 符号下标 → 全局符号 id（`symmap`）→ 输出 `.symtab` 的下标；
     - 偏移 += 该输入段的 `sec_off`；
     - 按 `r_type` 保留类型不变（`-r` 不解析，全部下传）。
   - `R_X86_64_PC32` 的 `P` 在**同一输出段**内时，可以**就地解析**（`S + A - P`），
     但**不要**对 `.altinstructions` 的 orig 做（objtool 要重定位，见 round 349）。
8. **写出**：ELF64 ET_REL，段表顺序：
   `.text`(及具名段) → `.data` → `.bss` → `.rela*` → `.symtab` → `.strtab` → `.shstrtab`。
   `sh_info` 指向第一个**全局**符号（ELF 要求 LOCAL 在前）。

## 3. 与 GNU `ld -r` 的关键语义差异（已知坑）

| 行为 | GNU ld | 说明 |
|---|---|---|
| `SHT_NOBITS` 的 `.bss` | 保留 NOBITS | 不要按 PROGBITS 合并（round 338） |
| `.altinstructions` 对齐 | 1 | 14 字节条目，对齐 8 会把 14N 补成 8 的倍数（round 342） |
| `.altinstr_replacement` orig | **保留重定位** | objtool 要 `can't find orig reloc` 检查（round 349） |
| `COMMON` 符号 | `-r` 默认 `-d`（不合并） | 内核不用 |
| `--whole-archive` | 强制包含所有成员 | c6c 的 `-r` 也要支持 |

## 4. 实施顺序（建议 8–12 轮）

1. `c6c -r` CLI（`-r` 布尔、`-o` 输出、输入列表）—— 1 轮
2. 输出段划分 + 布局（含 align 规则）—— 2 轮
3. 局部/全局符号表（含 `sh_info` 分界）—— 1 轮
4. 重定位改写（偏移调整 + 符号重映射）—— 2 轮
5. 写出 ET_REL（复用 `obj.c6` 的写入器思路）—— 2 轮
6. 验证：
   - `c6c -r -o t.o a.o b.o` 与 `ld -r -o t.o a.o b.o` 逐段对比
   - 对 `fs/built-in.a` 这类小归档跑通
   - 最后用 `--whole-archive vmlinux.a` 产出 `vmlinux.o`，与 GNU ld 的产物
     逐段对比（`.text`/`.data`/`.altinstructions` 大小、符号数、重定位数）

## 5. 验收标准

- 用 `c6c -r` 生成的 `vmlinux.o` 能让**真 objtool** 通过（与 GNU ld 产物一致）；
- 内核构建把 `LD` 从 GNU ld 换成 c6c 后，`built-in.a`/`vmlinux.o` 全部由 c6c 生成，
  最终 `vmlinux` 仍能启动（`C6C IOPL ok`）。