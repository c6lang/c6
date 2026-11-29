#!/bin/bash
# `.data..percpu` 初值 + 重定位：c6c 曾把 percpu 全局的初始化字节写进
# DATA_IMG 却从不拷回 PERCPU_IMG，于是 .o 里 `current_task = &init_task`
# 变成 0、也没有 .rela.data..percpu——内核启动第一条 per-cpu 访问就崩。
set -u
cd "$(dirname "$0")/.." || exit 1
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/pcpu.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
cat > "$T/p.c" <<'C'
struct S { int x; };
struct S s;
int v __attribute__((section(".data..percpu"))) = 42;
struct S *p __attribute__((section(".data..percpu"))) = &s;
C
"$C6C" -ffreestanding-kernel -c "$T/p.c" -o "$T/p.o" 2>/dev/null || {
    echo "FAIL: percpu 用例编译失败"; exit 1; }
if ! LC_ALL=C objdump -s -j .data..percpu "$T/p.o" 2>/dev/null | grep -q '2a000000'; then
    echo "FAIL: .data..percpu 初值丢失（应为 42）"; exit 1
fi
if ! LC_ALL=C readelf -SW "$T/p.o" 2>/dev/null | grep -q '\.rela\.data\.\.percpu'; then
    echo "FAIL: 缺 .rela.data..percpu 段"; exit 1
fi
if ! LC_ALL=C readelf -rW "$T/p.o" 2>/dev/null | grep -A3 'rela.data..percpu' | grep -q 'R_X86_64_64'; then
    echo "FAIL: .rela.data..percpu 里没有 R_X86_64_64"; exit 1
fi
echo "percpu: 初值与重定位 OK"
