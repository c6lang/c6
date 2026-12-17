# 批 0 换锚前置取证（切默认前的两组新口径数字）

> 状态：**取证完成，已复核**。基线 HEAD `96ff4fa`（B-b 已合入，进程内旗子 `--emit-c-ast` 可用）。
> 来源：sub-086 只读取证 + monitor 独立复现两条 asm 用例 + 发现 legacy 假绿证据。
> 本文件是批 3（两张表换锚）的**唯一合法依据**——换锚数字不许再从旧账抄。

## 1. 进程内 AST 尺子：107/0/1（与 legacy 齐平）

**方法**（sub-086，可复跑）：不改仓库里的 `emit-backend.inc`，复制副本到 `$TMPDIR`，
把 ast 腿的 `EMIT_PROG=$C6C99` 改成 `EMIT_PROG=$C6C`、
`EMIT_FLAGS='--emit-c99 --single-c'` 改成 `'--emit-c-ast --c99-runtime=inline'`，
然后 `C6_EMIT_BACKEND=ast sh <副本>/c99-diff.sh`。

| 后端腿 | 一致 | 不一致 | 跳过 | rc |
|---|---:|---:|---:|---|
| **进程内 AST：`c6c --emit-c-ast --c99-runtime=inline`** | **107** | **0** | **1** | 0 |
| legacy：`c6c --emit-c` | **107** | **0** | **1** | 0 |

分母核对：113 份 `.c` − `native-only.txt` 排除 5 − compile-only 跳过 1（`builtin_memcpy`）= **107**。

**`cleanup_attr` 已不红**（sub-086 用 `C6_C99=/nonexistent/c6c99` 复验：进程内发射 rc=0，
产物与尺子保存的 C 逐字节相同 ⇒ 确认没转交独立 c6c99）。
⇒ 旧注释里的 `103/1/1`、`104/0/1`、「`cleanup_attr` 仍红」**全部不能继续当锚点**。

## 2. 五条 asm 豁免：按新锚全部可删

`c6c/tests/c/native-only.txt:9-13` 的 5 条（`btc_bitops`/`cmpxchg16b`/`mmio_readasm`/`xadd_btsimm`/`xchg_matching`），
三向对拍（**native / 进程内 AST / 独立 c6c99**）结果：

| 用例 | run rc N/A/S | stdout 三向 | A/S C 产物 | 判词 |
|---|---|---|---|---|
| `btc_bitops` | 0/0/0 | 相同 | 逐字节相同 | **删除豁免**：`btcq`/`lock btsq`/`+m`/`=@ccc` 真发 |
| `cmpxchg16b` | 0/0/0 | 相同 | 逐字节相同 | **删除豁免**：`lock cmpxchg16b` 完整操作数块真发 |
| `mmio_readasm` | 0/0/0 | 相同 | 逐字节相同 | **删除豁免**：`movl %1,%0` 与 `"m"` 输入真发，三路读得 `f=1234` |
| `xadd_btsimm` | 0/0/0 | 相同 | 逐字节相同 | **删除豁免**：`xaddq`/`cmpxchgq`/`"0"`/立即数 `btsq/btrq/btcq` 真发 |
| `xchg_matching` | 0/0/0 | 相同 | 逐字节相同 | **删除豁免**：`+r` 与 `=r`+`"0"` 两种形式真发 |

**monitor 独立复现两条**（`btc_bitops`/`xadd_btsimm`）：三路 stdout 分别全为
`a=8 b=0 c=28 d=1 e=20`、`m=2322 bits=28 old=100 ret=2322`，A/S 产物 cmp 同。

删后预期尺子：**112/0/1**（= 107 + 5 条豁免解除后重新进入可比集）。

## 3. ⚠ 决定性发现：legacy 在这 5 条上**靠丢 asm 蒙出假绿**

monitor 实测（`btc_bitops`/`mmio_readasm`，旧后端 `c6c --emit-c`）：

| 用例 | legacy stdout | native/AST stdout | legacy 产物 asm 命中 |
|---|---|---|---|
| `btc_bitops` | **`a=0 b=0 c=0 d=0 e=0`** | `a=8 b=0 c=28 d=1 e=20` | 13（全是 runtime 里的 `__asm__`，**用户 asm 被丢**） |
| `mmio_readasm` | **`f=0`** | `f=1234` | 13（同上） |

⇒ 旧账里「旧后端在同一把尺子上能过 ⇒ 这 5 条该豁免」**本来就是靠丢弃用户 asm 蒙出的「能编译、能跑」，
但结果是错的**（全 0 / f=0）。这是 `c99-out-of-scope.txt:41` 早就记过的「反向账」，
现在有了实测证据：**删豁免不是「新锚允许」，是纠正一个一直存在的假绿**。

## 4. 遗留：LLVM 腿必须先验才能删共享豁免 —— **已验，结论是拆表**

`native-only.txt` **同时被 `llvm-diff.sh` 消费**（`c6c/tests/llvm-diff.sh:59` 硬编码读 `$CORPUS/native-only.txt`）。
monitor 实测（2026-12-17）：5 条 asm 用例对 LLVM 后端**全部编译链失败**
（`c6c --emit-llvm` emit rc=0 落 `.ll`，但 `llc` 或 `gcc` 编不过——LLVM IR 后端不支持这些 GNU 内联汇编操作数形式）。

⇒ **5 行豁免对 LLVM 仍有效，不能删共享文件。批 3 必须拆表**：
- **C99 侧**：`c6c/tests/c/native-only.txt` **清空生效行**（5 条全删，新 AST 真发 asm、结果对，见 §2/§3）；
- **LLVM 侧**：新建 `c6c/tests/c/native-only-llvm.txt`（**保留那 5 行**），
  `c6c/tests/llvm-diff.sh:59` 改读 `native-only-llvm.txt`；
- `c99-diff.sh` 仍读 `native-only.txt`（清空后 C99 可比集从 107 变 **112**）。

**拆表后预期**：C99 尺子 **112/0/1**、LLVM 尺子 **107/0**（跳过 1，豁免仍生效）。

## 5. 批 3 施工图（基于本取证，**含拆表**）

1. **拆表**（§4 已验 LLVM 腿，结论确定）：
   - 新建 `c6c/tests/c/native-only-llvm.txt`：保留那 5 行（`btc_bitops`/`cmpxchg16b`/`mmio_readasm`/`xadd_btsimm`/`xchg_matching`）；
   - `c6c/tests/llvm-diff.sh:59` 改读 `native-only-llvm.txt`；
   - `c6c/tests/c/native-only.txt` **清空生效行**（5 条全删），注释改成「当前无 native-only 豁免（批 0 换锚取证，基线 `96ff4fa`）……新 AST 后端保留用户 asm 原文，由宿主 cc 处理 GNU 操作数形式」。
2. `c6c/tests/c99-out-of-scope.txt`：
   - `:29-33` 记分板换成 **进程内 AST 107/0/1**（本文件 §1；拆表后复跑应变 **112/0/1**）；
   - `:45-48` 那段「ast 红 1 条（`cleanup_attr`）」改成「**已不红**」（§1）；
   - `:36-43` 的口径从「旧后端能过 ⇒ 只许注释」改成「**native 能过而新后端过不了 ⇒ 只许注释、红着**」
     （左端从「旧后端」换成「native」，因为旧后端在批 5 之后不存在）；
   - `:41` 的「反向账」注释补上 §3 的实测证据（legacy stdout 全 0 / f=0）。
3. 复跑三把尺子确认：
   - legacy **107/0/1**（拆表不影响 legacy——它本来就在豁免里）；
   - 进程内 AST **112/0/1**（删豁免后 5 条重新进入可比集）；
   - LLVM **107/0**（拆表后豁免仍生效，跳过 1）。
   ⚠ 若删豁免后 legacy 变红（那 5 条 legacy 本来结果就错，见 §3），**不许把 legacy 的红写成豁免**——
   legacy 在批 5 就要删了，它的红是**已知且将消失**的，在批 3 正文里写明即可。

## 6. 复核记录（monitor 自己做的，非工人自报）

- 独立复现 `btc_bitops`/`xadd_btsimm` 三向对拍：三路 stdout 逐字节相同、A/S 产物 cmp 同。
- 发现 legacy 假绿：`btc_bitops` legacy stdout `a=0 b=0 c=0 d=0 e=0`（应为 `a=8 b=0 c=28 d=1 e=20`）、
  `mmio_readasm` legacy stdout `f=0`（应为 `f=1234`）。
- 确认 `cleanup_attr` 不红（sub-086 用 `C6_C99=/nonexistent` 复验进程内不转交）。
- 确认 `native-only.txt` 被 `llvm-diff.sh` 共用（sub-086 指出，我 `grep` 核实）。
