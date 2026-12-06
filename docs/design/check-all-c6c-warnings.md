# check-all-c6c 零警告（设计）

## 目标

`cmake --build build --target check-all-c6c` 的**全部输出里不再出现任何警告行**，
且整条门禁仍全绿（自举 fixpoint、三后端、语料、tcc 夹具、内核链接不受影响）。

"警告行"的口径：输出里匹配 `warning:` / `Warning:` 的行（宿主 cc 的 `-W*`
诊断、readelf 对 c6c 产物的告警）。不是"把告警压掉"：要么改源码消掉根因，
要么（只在确实属于上游语料的情况下）在夹具构建参数里显式关掉并写明理由。

## 基线：警告清单（首轮 `check-all-c6c` 完整日志）

| 组 | 位置 | 类别 | 根因 |
| --- | --- | --- | --- |
| A1 | `c6c/src/asmx.c6:545`、`:631` | `comparison of distinct pointer types lacks a cast` | `const char *p` 与 `q`（`char *`）混比 |
| A2 | `c6c/src/pm.c6:441` | `unknown escape sequence: '\$'` | fprintf 字面量里写了 `\$`，C 里应为 `$` |
| A3 | `c6c/src/pm.c6:1831/34/36/38、2089/92/95/97/99` | `assignment discards 'const'` | `char *av[]` 收 `const char *` 配置字段 |
| A4 | `c6c/src/parse_tmpl.c6:2339` | `-Wstringop-overflow`（写 1 字节到 0 大小区） | `u32 wA` 的边界判断让 gcc 能构造回绕路径 |
| B  | readelf 读 c6c 产物 | `[148]: Unexpected value (19) in info field` | 空的 `.rela.data..percpu` 发成 SHT_NULL 但 `sh_link/sh_info` 没清零（`c6c/src/obj.c6`） |
| C1 | `tcc/tcc.c:646`、`tcc/tccgen.c:5427/8581/10351/23904`、`tcc/llvm-gen.c:2316` | `ISO C90 forbids mixed declarations and code` | c6 的"变量必须初始化"补丁把声明挪到了语句之后 |
| C2 | `tcc/tccpp.c:1878`、`tcc/tccgen.c:12616/12678/14467` | `-Wformat-truncation` / `-Wformat-overflow` | 定长 buf 里拼可变长名字 |
| C3 | `tcc/c99-gen.c`（约 22 处：520/567/601/605/735/757–766/798/1670/1833/1847/1849/1863/1896/1902/2740） | `-Wformat-truncation` / `-Wformat-overflow` / 混声明 | c99 后端的定长 name/type 拼接 |
| D | `tcc/tcc.h:2328`（`build-tcc` 阶段，**c6c 自己发的诊断**） | `warning: type defaults to int` ×2 | `#define TCC_SEM(s) TCCSem s = {0}` 的调用点是 `TCC_SEM(static x)`，展开成 `TCCSem static x = {0}`；c6c 不认"存储类在类型之后"，把声明退化成隐式 int（实测：`TCCSem static x = {0};` 告警且 `x.init` 解析失败，`static TCCSem x = {0};` 干净） |

计数（`make -C tcc c6` 干净重建，51 条 `warning:`）：c99-gen.c 23、tccgen.c 21、
tcc.c 3、tccpp.c 3、llvm-gen.c 1。同一处会按 TU 变体（tcc.o / tcc-c99.o /
libtcc.o …）重复出现，所以计数大于处数。

## 验收工具（各自独立，避免并发改同一棵 TU 时互相干扰）

同一份 `tcc/tcc.c` 是单 TU（`ONE_SOURCE`），并发验证会互相"看见"对方的中间态。
所以给两个隔离的构建树，各自把**别人拥有的文件**换回 HEAD 版本：

- `/tmp/w14-ver-tcc`：`c99-gen.c` = HEAD，其余随工作区 → 只看 tcc.c / tccgen.c /
  tccpp.c / llvm-gen.c 的警告（基线 28 条，全是 c99-gen.c）。
- `/tmp/w14-ver-c99`：`tcc.c / tccgen.c / tccpp.c / llvm-gen.c` = HEAD，`c99-gen.c`
  随工作区 → 只看 c99-gen.c 的警告（基线 28 条，全是其它文件的）。

两者都用 `make c6 "EXTRA-DEFS=-DC6_EXT"`（= 真实门禁 step 14 的同一命令），
增量重编约 15 s。c6c 侧验证是单 TU 编译：
`cc -x c -O2 -c -o /tmp/x.o c6c/src/c6c.c6`（另有 `-O3` / `-O2 -fPIC` 两个变体）。

注意：tcc/ 里的警告全部落在 **c6 自己的补丁代码**上（`c99-gen.c` 是 c6 的第二
后端；几处混声明是 `8d43704` / `544f29c`「变量必须初始化」补丁的副产物），
不是上游 2d3eea2 基线的代码，所以按"改源码"处理，不按"关警告"处理。

## 方案

1. **A1**：把 `q` / `p` 的类型对齐（比较前统一到同一指针类型，或把参数声明成一致）。
   语义不变，只消歧义。
2. **A2**：`"\$"` → `"$"`（生成物里的文本逐字节不变：`\$` 在 C 里就是 `\$` 两个字符？
   不是——`\$` 是非标准转义，gcc 保留 `$`，所以改成 `$` 后输出不变）。
3. **A3**：`av` 声明改成 `const char *` 数组，`pm_spawn_bg` 收
   `const char *const av[]`，只在 `execvp()` 处做一次显式 `(char *const *)` 转换。
4. **A4**：把 `wA` 的边界写成 gcc 能证明不越界的形式（先检查剩余空间再写，
   或用 `if (wA + 2 <= sizeof(qA))` 这类显式上界），保持原有截断行为。
5. **B**：`OBJ_SEC_RELA_PERCPU` 空段分支补 `info = 0; link = 0;`（与
   `.rela.init_array` 分支一致）。产物其他字节不变。
6. **C1**：把声明挪回块首（保留初始化器，c6c 要求"变量必须初始化"）。
7. **C2/C3**：按警告逐处处理：能证明不会截断的（拼的是固定小串）改用更明确的
   上界/更大的 buf；确实可能截断的改成 `snprintf` 截断安全的写法或把 buf 加宽，
   保持"最长名字"路径的行为不变。

## 验收

- `rm -rf build && cmake -S . -B build -G Ninja && cmake --build build --target check-all-c6c`
  的完整日志里 `grep -cE 'warning:|Warning:'` == 0，且 target 退出码 0。
- 不新增 `-Werror` 门禁（不同宿主 gcc 版本的警告集不同，会把 CI 变脆）；
  也不在 c6c 编译行加 `-Wno-*`。
- `check-all-c6c` 内含的 `selfhost`（逐字节 fixpoint）、`tests2-check`、
  `build-tcc`（c6c 编 tcc + 第三代 selfhost）、`kernelvmlinux` 必须照旧通过：
  证明这些改动没有改变生成代码的语义。

## 验收结果（本分支实测）

首轮冷构建（修复前）日志共 94 条警告行：宿主 gcc 编 c6c 的 14 条 ×3 个构建节点、
tcc 夹具 51 条、readelf 1 条；另有一条只会在门禁走到 `build-tcc` 时才出现的
c6c 诊断（第 D 组，见上）。

修复后（`rm -rf build` + 重新 configure 的干净构建）：

```
$ grep -cE 'warning:|Warning:' /tmp/w14-accept.log
0
$ grep -E '^EXIT=' /tmp/w14-accept.log
EXIT=0
```

同一次日志里的关键证据：

- tcc 夹具（step 21）重新"用宿主 cc 编一个参考 tcc"，零警告；
- `build-tcc`（step 46）用 c6c 把 tcc.c 编成 tcc-c6c，零诊断；第三代 selfhost 抽查通过；
- `selfhost` / `selfhost-O1/O2/O3` 四条 fixpoint 全部"逐字节相同"（c6c2 == c6c3），
  说明改 c6c 源码没有改变它生成的代码；
- `llvmtest` 103/103 一致、`c99suite` 语言层 100%、`tests2` 意外失败 0；
- `kernelvmlinux` 因本机没有内核源码包而 SKIP（环境前置，非失败）。

## 风险

- `parse_tmpl.c6` / `pm.c6` 的改动进 c6c 自己的源码，会改变 c6c 的二进制；
  由门禁里的 selfhost fixpoint（c6c2 == c6c3）与全量回归兜底。
- `tcc/c99-gen.c` 的 buf 加宽只增加栈占用，不改生成物；由 `build-tcc` 的
  第三代 selfhost 与 `tests2-check` 兜底。
- `obj.c6` 只改空段的 `sh_link/sh_info`，被 objcheck / fnsize / 内核链接覆盖。

## 非目标

- 不修 `third_party/`、`bench/` 等不在 `check-all-c6c` 输出里的代码。
- 不追求 `-Wall -Wextra -Werror` 全开；只清掉当前构建图实际发出的警告。