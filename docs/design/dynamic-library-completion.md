# 动态库支持补齐（第 310 轮）设计

> 状态：已落地（第 310 轮） · 缺口来源：`c6c/docs/todo.md` 第 208 轮末尾
> 「还差的」第一条、以及 `c6c/tests/lib-check.sh` 的「只有 .so 拒绝」口径。

## 1. 现状（实测，2026-12-07，HEAD 1272dc7）

| 能力 | 状态 | 证据 |
|---|---|---|
| `c6c -shared a.o -o liba.so` 出 ET_DYN | ✅ | `sharedcheck` 19/19：SONAME / dynsym 导出 / RELATIVE / dlopen / cc 直接链 |
| `.so` 内调用 libc 函数 | ✅ | 走 PLT + `DT_NEEDED libc.so.6`，`say()` 里 printf 正常 |
| `.so` 内引用**外部数据**（`extern int optind`） | ❌ 如实拒绝 | `ld_dyn_collect()` 报「共享库里的外部数据要走 GOT 间接寻址」 |
| `-fPIC` 编译出 GOT 间接寻址 | ❌ 收下不生效 | 只 `continue`，代码仍发 `lea rip+rel32`（PC32） |
| 把 `.so` 当链接输入（`-L. -lfoo` 或显式 `.so`） | ❌ 拒绝 | `arlib.c6`「只支持静态 .a」；`ld_load()` 只认 ET_REL |
| `-Wl,-soname=NAME` 别名 | ❌ 不认识 | `-Wl,` 分支只认 `--dynamic` / `--allow-undefined` / `--fatal-warnings` |

所以「动态库支持」只剩两个方向没闭环：**产出端的 GOT**、**消费端（链接 .so）**。

## 2. 目标与验收

最终验收（按顺序，全部要机器可复现）：

1. `.so` 里的 `extern int optind;` 能编能链：`c6c -fPIC -c` → `c6c -shared` 成功，
   `readelf -r` 里是 `R_X86_64_GLOB_DAT`，`dlopen` 后 `peek() == 1`。
2. `.so` 的导出数据符号 `st_size` 非 0（消费端 COPY 靠它划长度）。
3. `c6c app.o -L. -lfoo -o app`（只有 `libfoo.so`、没有 `.a`）能链能跑，
   产物有 `DT_NEEDED libfoo.so` + `R_X86_64_JUMP_SLOT`；数据符号走 COPY。
4. 显式 `c6c app.o ./libfoo.so -o app` 与 `-Wl,-soname=alt.so` 同样通过；
   `DT_NEEDED` 用 SONAME 而不是路径。
5. 既有门禁不回退：`sharedcheck` / `dyncheck` / `libcheck` / `ldcheck` /
   `objcheck`、`stage1check`；最后跑一次 `check-all-c6c`。
6. 默认（不加 `-fPIC`）产物逐字节不变——自举与 tcc 差分依赖这条。

## 3. 分解

### 阶段 A（并行，文件不相交）

**A1 链接器 GOT（`c6c/src/ld.c6` 独占）**

- 新重定位类型 `R_X86_64_GOTPCREL = 9`：`ld_apply` 按 PC 相对 disp32 处理
  （`S + A - P`，A = -4）。
- plan 阶段先扫全部输入的 type 9 重定位，按符号名去重收集成 GOT 数据表
  （`LD_GOTN[]`，上限按 `LD_MAXGOT`）；槽位排在 PLT GOT 之后：
  `LD_VA_GOT + 8*(3 + NIMP + idx)`。
- 动态产物（`-shared` 与 `-Wl,--dynamic`）：
  - dynsym 里给每个 GOT 符号一条 UND 项（已作为函数导入的复用原索引），
    STT_OBJECT / STT_FUNC 按全局符号类型填；
  - `.rela.dyn` 每条槽一条 `R_X86_64_GLOB_DAT = 6`；
  - `.dynstr` / SysV hash 的 nchain、`.dynsym` 计数、`DT_RELASZ` 跟着算。
- 静态产物（不加 `--dynamic`）：GOT 表放在 `.data` 尾部（可写、在第二个
  PT_LOAD 内），链接期直接写入符号绝对地址，不发动态重定位。
- `-shared` 遇到「未定义数据符号但没有任何 type 9 引用」仍如实报错，错误信息
  改成「需要按 -fPIC 编译（走 GOT 间接寻址）」。
- 导出符号的 `st_size` 从 `LdGSym.size` 写，不再硬编码 0（消费端 COPY 需要）。

**A2 PIC 代码生成（`c6c/src/x64.c6`、`obj.c6`、`main.c6`、`elf.c6` 独占）**

- `elf.c6` 定义 `int C6C_FPIC;`（include 序在 `x64.c6` 之前）；`main.c6` 的
  `-fPIC|-fpic` 分支置 `O.fpic` 并在编译开始前同步 `C6C_FPIC`。
- `IR_ADDR`（flags&2，取符号地址）在 `C6C_FPIC` 下、目标符号**可被抢占**时，
  发 `mov r64, [rip+disp32]`（`48 8B /r`，mod=00 rm=101）而不是 `lea`，
  fixup 强制 `rtype = 9`、addend 沿用原 lea 路径（0 或常量池）。
- 「可抢占」= 未定义的外部符号 + **已定义的非 static 全局**（数据取址、函数
  取址）；以下仍是 `lea`：文件作用域 `static`、汇编定义符号 / asmblob 跳板、
  编译器生成的 `.L*` 本地标号与字符串字面量。这一条是 A1/A2 合并后补的：
  只给未定义符号走 GOT 时，`.so` 里 `bump()` 读自己那份 `counter`，看不到
  可执行文件 COPY 进来的那份（实测 rc 从 11 → 9，与 GCC `-fPIC` 一致）。
- `obj.c6`：`OBJ_R_X86_64_GOTPCREL 9u`；addend 规则改成
  `rtype==9 ? -4 : (rtype ? 0 : -4)`，保证 PC 相对。
- 覆盖 `extern` 数据、`extern` 函数取地址两条；函数**调用**仍走 PLT32。

接口契约（A1/A2 之间）：重定位类型号 `9`；指令 `mov r64,[rip+disp32]`；
addend `-4`；被引用符号在 `.o` 里保持 `STB_GLOBAL` + UND +（STT_OBJECT 或
STT_FUNC）。

### 阶段 B（A 合并后串行）

**B1 消费端（`main.c6` + `arlib.c6` + `ld.c6`）**

- 输入分类把 `.so`（含 `libx.so` 形态）算作链接输入；`-lfoo` 在只有
  `libfoo.so` 时返回该路径而不是报错（`.a` 优先的顺序不变）。
- `ld_load` 识别 `ET_DYN`：只读 `.dynsym`/`.dynstr`/`.dynamic`，建库表
  （路径、SONAME、导出符号名/类型/大小/bind），不合并其段。
- 未定义符号解析顺序：本链接里的定义 → `.so` 导出 → libc.so.6。
  - 函数 → 既有 PLT/JUMP_SLOT；
  - 数据 → COPY，大小取该 `.so` dynsym 的 `st_size`（查不到才回退
    `ld_libc_size`），COPY 区对 8 字节对齐并留足。
- `DT_NEEDED` 从单条泛化成数组：`libc.so.6`（需要时）+ 实际用到的 `.so` 的
  SONAME；`.dynamic` 槽数按实际条数算，`.dynstr` 偏移重排。
- 有 `.so` 输入时自动打开动态链接（等价 `-Wl,--dynamic`）；`-shared` 产物
  仍不自动挂 rt。`-Wl,-soname=NAME` 覆盖 `-shared` 的默认 SONAME。
- 边界：`-r` 部分链接遇到 `.so` 如实报错；`.so` 与源文件混给仍报「先 -c」。

### 阶段 C（B 之后）：回归与文档

- `tests/shared-check.sh` 增：GOTPCREL、GLOB_DAT、`extern int optind` 的
  dlopen 行为、导出 `st_size`、`-Wl,-soname=alt.so`。
- 新增 `tests/so-use-check.sh` + CMake target/CTest：c6c 产 `.so` → c6c 产
  `.o` → `-L. -l` 链接 → `LD_LIBRARY_PATH` 运行；readelf 断言
  `DT_NEEDED` / `JUMP_SLOT` / `COPY`；显式 `.so` 用例。
- 文档：`c6c/README.md` 共享库一节改写、`c6c/docs/todo.md` 第 310 轮、
  `CHANGELOG.md`「未发布」。

## 4. 风险与对策

| 风险 | 对策 |
|---|---|
| GOT/PLT 索引与 dynsym 顺序错位，ld.so 段错误 | A1 用 GAS 编出的 `-fPIC` `.o` 独立验证，不依赖 A2；readelf 逐条对 r_info |
| `.rela.dyn` 尺寸与实际条数不一致 | 与 reladyn_n 同源计算；FILLED 计数超预计直接报错（沿用现有防线）|
| COPY 长度取错（st_size=0）导致运行期读到 0 | A1 先修导出 st_size；B1 校验大小，查不到才回退 |
| `-fPIC` 误改默认产物 | 开关默认 0；CI 跑 selfhost/stage1 与 tcc 差分 |
| 多 `.so` 时 `.dynamic` 槽不够 | 槽数按 needed 数计算，不再用固定 22 |
| `ld.c6` 同时被两个 worker 改 | 阶段 A 只有 A1 碰 `ld.c6`；B1 在 A 合并后再动 |

## 5. 不在本轮

符号版本（`.gnu.version`）、`--gc-sections`、`-rpath`/`$ORIGIN`、无节头
`.so` 输入（要求输入 `.so` 带节头表，c6c 自己的产物满足）。

另外三条实测边界，写进 README 即可，不算缺口：

- GOT 表上限 `LD_MAXGOT = 2048` 个符号，超了链接器干净报错（不写产物）；
- `-Wl,-soname` 只在 `-shared` 下生效，非 `-shared` 静默忽略；
- 可执行文件自己定义、`.so` 里声明 `extern` 的符号不会被 `.so` 查到
  （GNU ld 的「可执行文件定义覆盖库引用」语义未实现，方向与 interposition
  相反，非本轮要求）。

## 6. 落地结果（实测）

| 验收项 | 结果 |
|---|---|
| `.so` 里 `extern int optind` 走 GOT | `-fPIC -c` 恰 1 条 `R_X86_64_GOTPCREL`；`-shared` 后 `.rela.dyn` 是 `GLOB_DAT`；`dlopen` 的 `peek()==1` |
| 导出数据 `st_size` | `counter` 4 / `greeting` 8 / 函数 `twice` 64（之前恒 0）|
| 只有 `.so` 时 `-L. -lfoo` | `NEEDED libc.so.6` + `NEEDED libfoo.so`、`JUMP_SLOT`、`COPY`、`LD_LIBRARY_PATH` 下真跑 |
| 显式 `.so` / `-Wl,-soname=alt.so` | 都通过；依赖方按 SONAME 记 `NEEDED`（不记路径）|
| interposition | 库读 COPY 后的数据：c6c 与 GCC `-fPIC` 都是 rc=9（旧行为 11）|
| 既有门禁 | `sharedcheck` 28/0、`sousecheck` 14/0、`libcheck` 20/0、`dyncheck` 18/0、`ldcheck` 13/0、`objcheck` 12/0、`stage1check` 4/0、`check-all-c6c` 通过 |
| 默认产物字节 | 非 PIC `.o` / 静态 ET_EXEC / `-Wl,--dynamic` / 多源链接 / `-r` 全 `cmp` 相同；`-shared` 仅导出 `st_size` 3 字节不同（有意修正）|