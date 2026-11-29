#!/bin/bash
# C 内联汇编里的 `call 外部符号`：mini-assembler 给 call 标 kind=3，
# 而 flush 只认 kind 0，2/3 掉进"函数内标号"分支被就地补成本函数起点
# —— `call __clear_pages_unrolled` 变成 `call clear_pages`（自跳），
# 内核启动到 clear_pages 就往地址 0x1000 写（docs 580）。
set -u
cd "$(dirname "$0")/.." || exit 1
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/asmcall.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
cat > "$T/a.c" <<'C'
void __ext_target(void *p);
void g(void *p)
{
	__asm__ __volatile__("call __ext_target" : "+D" (p) : : "memory");
}
C
"$C6C" -ffreestanding-kernel -c "$T/a.c" -o "$T/a.o" 2>/dev/null || {
    echo "FAIL: 内联汇编用例编译失败"; exit 1; }
rel=$(LC_ALL=C readelf -rW "$T/a.o" 2>/dev/null | grep -c 'R_X86_64_PLT32.*__ext_target')
und=$(LC_ALL=C nm "$T/a.o" 2>/dev/null | grep -c 'U __ext_target')
if [ "$rel" -lt 1 ]; then
    echo "FAIL: call __ext_target 没有 PLT32 重定位（被当成本地标号）"; exit 1
fi
if [ "$und" -lt 1 ]; then
    echo "FAIL: 没留 UND 符号 __ext_target"; exit 1
fi
# 反例：跳到**本文件定义的**符号不能白留一条 PLT32 之外的错重定位
cat > "$T/b.c" <<'C'
static void tgt(void *p) { (void)p; }
void h(void *p) { __asm__ __volatile__("call tgt" : "+D" (p) : : "memory"); }
C
"$C6C" -ffreestanding-kernel -c "$T/b.c" -o "$T/b.o" 2>/dev/null || {
    echo "FAIL: 本地目标用例编译失败"; exit 1; }
if ! LC_ALL=C readelf -rW "$T/b.o" 2>/dev/null | grep -q 'tgt'; then
    echo "FAIL: call 本地函数 tgt 丢了重定位"; exit 1
fi
echo "asmcall: call 目标打成 PLT32 OK"
