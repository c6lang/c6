#!/bin/bash
# 内联汇编的 `"m"` 操作数：asmx 把操作数的帧槽偏移**在解析期**就写死
# 进机器码（`lidt (%r10)`，r10 从 `[rbp-0x30]` 装），但 IR_COMMENT 标记
# 没有 a/b/c 操作数，ir_dce 看不到这条引用，-O2 下会把"把操作数算进槽"
# 的 addr/load 链当死代码删掉 → lidt/lgdt 读到未初始化槽。
# 内核后果：native_load_idt() 装入垃圾 IDT（实测 IDT=0x03eb1f6a006afa1e），
# 早期 #PF（copy_bootdata 的 __va()）没人处理 → 三重故障，见 docs 581。
set -u
cd "$(dirname "$0")/.." || exit 1
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/asmem.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
cat > "$T/a.c" <<'C'
#define __always_inline inline __attribute__((always_inline))
struct desc_ptr { unsigned short size; unsigned long address; }
    __attribute__((packed));
static __always_inline void my_load_idt(const struct desc_ptr *dtr)
{
	__asm__ __volatile__("lidt %0"::"m" (*dtr));
}
static struct desc_ptr g = { 0xfff, 0x1234 };
void go(void) { my_load_idt(&g); }
C
"$C6C" -ffreestanding-kernel -O2 -c "$T/a.c" -o "$T/a.o" 2>/dev/null || {
    echo "FAIL: 编译失败"; exit 1; }
LC_ALL=C objdump -d "$T/a.o" > "$T/d.txt" 2>/dev/null || {
    echo "FAIL: objdump 失败"; exit 1; }
FN=$(awk '
    /^[0-9a-f]+ <.*>:/ { fn = $2 }
    /lidt +\(%r/ { print fn; exit }
' "$T/d.txt")
[ -n "$FN" ] || { echo "FAIL: 找不到 lidt 指令（内联汇编被整段丢掉）"; exit 1; }
LREG=$(awk '
    /lidt +\(%r/ { print $NF; exit }
' "$T/d.txt")
reg=${LREG#(}
reg=${reg%)}
# lidt 之前的最后一条写该寄存器的指令，就是"从帧槽把操作数指针装进寄存器"
slot=$(awk -v reg="$reg" '
    $0 ~ /lidt / { exit }
    $0 ~ ("," reg "$") && match($0, /-0x[0-9a-f]+\(%rbp\),/) {
        last = substr($0, RSTART, RLENGTH - 1)
    }
    END { print last }
' "$T/d.txt")
if [ -z "$slot" ]; then
    echo "FAIL: lidt 的 $reg 不是从帧槽装入（$FN）"; exit 1
fi
# 该帧槽必须被前面的指令写过
if ! awk -v slot="$slot" '
    $0 ~ /lidt / { exit }
    length($0) >= length(slot) &&
        substr($0, length($0) - length(slot) + 1) == slot { hit = 1; exit }
    END { exit hit ? 0 : 1 }
' "$T/d.txt"; then
    echo "FAIL: 操作数帧槽 $slot 从未写入 → lidt 读到垃圾（-O2 DCE 删掉了 addr/load 链）"
    exit 1
fi
echo "asmem: 内联汇编 \"m\" 操作数帧槽在 -O2 下仍被初始化 OK"
