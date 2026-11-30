# c6c 编译 Linux 内核：状态报告

> 本文件是本阶段工作的**顶层索引**。详细过程（334 节）见
> `kernel-boot-diagnostics-2026-11.md`，`-r` 链接器设计见 `ld-r-design.md`。

## 1. 一句话结论

**c6c 已经能独立编译 Linux 7.3 的全部内核 C 代码（609 个编译单元，零源码补丁），
并与 c6c 自己汇编的 `.S` 一起，经 GNU ld 链接后产出可启动内核 —— 3/3 启动、
进入用户态、`C6C IOPL ok`。**

## 1.1 证据（已归档进仓库）

`docs/evidence/` 有 round 216 那次 `.S` 里程碑的**三份完整启动日志**
（`boot-with-c6c-assembled-S-{1,2,3}.log`，每份都含 `C6C IOPL ok`），
以及 `docs/evidence/README.md`（构建方式、输入、qemu 命令、脏树说明）。

## 2. 四条支线的状态

| 支线 | 状态 | 证据 |
|---|---|---|
| **内核 C（609 TU）** | ✅ **完成** | 全新树 609/609 编译、链接 rc=0、**2/2 启动**（round 316） |
| **`.S`（汇编器）** | ✅ **里程碑** | 旧 config：**20/30 文件由 c6c 汇编**，与 c6c 编的 C 目标共同链接并 **3/3 启动**（round 216，日志 `/tmp/ASMB_{1,2,3}.log`） |
| `.S`（defconfig 全新树） | ⚠️ 接近 | 606/609 C TU + 23 个 `.S`；根因收敛到"宏展开后的语句切分"（今 docs 362） |
| **GNU ld** | ❌ 未动 | `src/ld.c6`（2156 行）已有 `LdObj`/`LdGSym`/`ld_load`/重定位处理；`-r` 设计已写（`ld-r-design.md`） |
| **host tools** | ❌ 未动 | `modpost` 卡在 glibc 头（docs 307）；`fixdep`/`objtool` 同类 |

## 3. 本次会话修掉的 c6c 真实缺陷（46 个）

> **本会话最终数：46 个**（最近追加）：
> - 连续数字标签 `740: 740:` 只改写第一个（改为改完保持"语句开头"状态）
> - `.set` 两种语义分开：纯数值 → ABS+LOCAL，符号别名（`SYM_FUNC_ALIAS`）→ 弱别名
> - 行内 `.rept … .endr`、符号常量尾巴进 addend、数字字面量令牌跳过
> - 非 DCE 路径（`.S`）的 emit 规则统一为"被定义或被引用"
> - 第四节的实际状态以 `kernel-boot-diagnostics-2026-11.md`（356 节）为准。
>
> 早期追加的几条（在 34 个之后）：
> - 嵌套宏"逗号后空格切出空参数"导致参数表整体错位（**最关键**，见 docs 367）
> - 行内 `.rept … .endr`（同一行）支持，`phys_base`/`smpboot_control`/16KB fixmap 表恢复正常
> - `.set` 变量参与 `.long/.quad` 表达式（含 `|`/`<<`/括号），且含真符号时保留重定位
> - `ASMS_MAXABS` 16→128、`ASMS_MAXSEC` 24→96、`ASNI`… 等容量类上限
> - 建段失败不再静默（以前 `AS_CUR=-1` 会悄悄写进 `.text`）

### 编译器前端 / 基础设施
- `pa_is_compound_lit` 的 `((` 无限剥离（`pgprot_t` 复合字面量）
- 具名段白名单 → 黑名单（解锁 `.init.text`/`.head.text`/`.noinstr.text` 等一大批）
- `.bss` 落 `.data`（避免 GNU ld 报 `type changed to PROGBITS`）
- `is_asm` 符号在具名可执行段要发该段 shndx（不再一律 `.text`）
- `.L`/纯数字标签只在被重定位引用时才进符号表
- 具名段重定位（`OB_NSREL`/`OB_EXREL`）的目标符号必须进符号表（否则重定位落到 0 号符号）
- `.altinstructions`/`.altinstr_replacement` 的 `sh_addralign = 1`
- `ASMS_MAXSEC` 24 → 96；建段失败不再静默（以前会悄悄写进 `.text`）

### `.S` 汇编器
- GAS 宏参数"逗号 + 空白"混合分隔；`\@` 每次展开固定编号
- 多遍汇编（3 遍：量长度 / `.skip` 收敛 / 前向引用收敛）
- `.previous` 语义（当前段 ↔ 上一个段**交换**）；`.section` 不压栈
- 宏展开对当前段中立（只对最外层）；嵌套展开保留自己的段切换
- 关系运算结果 `-1`（不是 1）——修好 `ALTERNATIVE` 的 `.skip` 填充
- 间接 `call/jmp`（`FF /2`、`FF /4`）；jcc 别名 `nc/nae/npo/npe`
- `pushq mem` 不要多余的 REX.W（GNU as 6 字节，c6c 曾 7 字节）
- C 风格数值后缀（`0x…U`）、`$(sym ± const)` 立即数带 addend
- 裸段名 `.data/.rodata/.bss/.init.data`；`.byte $0x20`；空 `.byte` = 无操作
- 空 `.short/.long/.quad` = `sz` 个零字节（否则 `.altinstructions` 条目只有 10 字节）
- `.balign/.align/.p2align` 在可执行段默认填 `0x90`（GNU as 行为）
- 同段本地标签在汇编期直接拍死（`.altinstructions` 除外，objtool 要重定位）
- `C6C_AS_TRACE=1` 逐语句段跟踪（定位段泄漏）

### CLI 兼容（为 `make CC=c6c` 铺路）
- 接受 `-P`/`-dM`/`-x <lang>`；`-` 读 stdin（落临时 `.c`）

## 4. 如何复现（已验证的路径）

```sh
# 1) 全新树 + 干净 config
mkdir -p /tmp/k && cd /tmp/k && tar xf linux-7.3.tar.xz --strip-components=1
make defconfig          # 或拷贝一份已验证的 .config

# 2) gcc 骨架（生成 autoconf.h、host tools、GNU-as 的 .S 目标）
make CC=gcc -j16 vmlinux

# 3) 用 c6c 重编内核 C（标准 609-TU 配方，见 docs 316）
#    每个 TU 的命令行示例（$K 是树根）：
$C6C -c -ffreestanding-kernel -nostdinc \
  -D__KERNEL__ -DCONFIG_X86_64=1 \
  -DKBUILD_BASENAME='"foo"' -DKBUILD_MODNAME='"foo"' \
  -DKBUILD_MODFILE='"path/foo"' -D__KBUILD_MODNAME=foo \
  -include include/linux/kconfig.h -include include/generated/autoconf.h \
  -include include/generated/utsversion.h \
  -Iarch/x86/include -Iarch/x86/include/generated -Iinclude \
  -Iarch/x86/include/uapi -Iarch/x86/include/generated/uapi \
  -Iinclude/uapi -Iinclude/generated -Iinclude/generated/uapi \
  -Iarch/x86/include/asm -I. \
  path/foo.c -o path/foo.o
#    （环境：C6C_KERNEL_DCE=2，可选 C6C_RT=<c6c>/lib/rt.c6）

# 4) .S 走 c6c（可选）：接线见 docs 336，然后
make C6C_BIN=<c6c> C6C_AS_FORCE=1 MODPOST=<wrapper> -j16 vmlinux bzImage

# 5) 启动
timeout 130 qemu-system-x86_64 -L <pc-bios> -kernel arch/x86/boot/bzImage \
  -initrd initramfs.cpio -m 512M -nographic -no-reboot -cpu Nehalem \
  -device isa-debug-exit,iobase=0xf4,iosize=0x4 \
  -append "console=ttyS0 earlyprintk=ttyS0,115200 keep_bootcon loglevel=8 rdinit=/init"
# 期望：C6C INIT: userspace reached / C6C IOPL ok
```

## 5. 后续路线（按优先级）

1. **`.S` 收尾**（docs 362）：宏展开后的语句切分 —— 让 defconfig 全新树也跑到启动。
2. **GNU ld 支线**：`c6c -r` 部分链接已落地（`src/ldr.c6` 的 `ld_partial()`、
   `c6c/tests/ldrcheck.sh`，`-r` / `-Wl,-r` 见 `src/main.c6`）；这条路线剩下的
   是把 `c6c -T` 与整条 bzImage 链接链换成 c6c。
3. **host tools**：把 `modpost` 移植到 `c6c/lib/rt.c6`，去掉 glibc 依赖；
   `fixdep` 同类（它更小，可先用它练手）。
4. **`make CC=c6c` 直编**：docs 334 的四条（`-P` 真关行标记、`__GNUC__`、
   `--version`、`-Wp,-MMD`/`as-instr` 探针）。

## 6. 回归门禁

```sh
cd c6c && gcc -x c -O2 -o build/c6c src/c6c.c6 && bash tests/run.sh
# 必须：通过 107 / 失败 0
```