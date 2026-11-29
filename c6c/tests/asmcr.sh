#!/bin/bash
# `mov %%cr2,%0` / `mov %%cr3,%0`：asmx 已支持 0F 20 /r（ax_branch 前的 CR
# 分支），但解析期"操作数没替换干净"的过滤把替换后的 `%cr2` 里的 `%c`
# 当成 GCC 的 `%c<数字>` 修饰符 → 整段 asm 丢弃 → native_read_cr2() 恒
# 返回 0。内核后果：do_early_exception() 用 CR2=0 去 early_make_pgtable()，
# 早期 #PF 补不出直接映射，永远修不好（docs 582）。
set -u
cd "$(dirname "$0")/.." || exit 1
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/asmcr.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
cat > "$T/a.c" <<'C'
static inline unsigned long my_read_cr2(void)
{
	unsigned long v;
	__asm__ __volatile__("mov %%cr2,%0" : "=r" (v));
	return v;
}
static inline unsigned long my_read_cr3(void)
{
	unsigned long v;
	__asm__ __volatile__("mov %%cr3,%0" : "=r" (v));
	return v;
}
unsigned long go2(void) { return my_read_cr2(); }
unsigned long go3(void) { return my_read_cr3(); }
C
C6C_ASM_WARN=1 "$C6C" -ffreestanding-kernel -O2 -c "$T/a.c" -o "$T/a.o" 2>"$T/err.txt" || {
    echo "FAIL: 编译失败"; exit 1; }
if grep -q 'ASM-DROP' "$T/err.txt"; then
    echo "FAIL: cr2/cr3 内联汇编被丢弃："; head -2 "$T/err.txt"
    exit 1
fi
n=$(LC_ALL=C objdump -d "$T/a.o" 2>/dev/null | grep -c '0f 20')
if [ "$n" -lt 2 ]; then
    echo "FAIL: 目标文件里只有 $n 条 0F 20（mov %crN,%r），应为 2 条"
    exit 1
fi
echo "asmcr: mov %cr2/%cr3 内联汇编正常出码 OK"
