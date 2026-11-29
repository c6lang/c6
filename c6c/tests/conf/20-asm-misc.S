# 一批"让 lib/crypto 编不出来"的小缺口，一次钉住：
#   1. `.octa` 的 128 位字面量（高位不能丢）
#   2. 二进制字面量 `0b...`
#   3. 宏参数 > 8 个（sha256-ni 的 do_4rounds_2x 有 9 个）
#   4. 带括号乘法的位移 `(0 + 4)*4(%rsi)`
.text
	.globl	misc
misc:
	movdqu	(0 + 4)*4(%rsi), %xmm4
	movdqa	((0 + 0)-32)*4(%rax), %xmm0
	pshufd	$0b01001110, %xmm0, %xmm3
	.macro	M9 a, b, c, d, e, f, g, h, i
	movdqa	\i, %xmm6
	sha256msg2 \i, \h
	.endm
	M9 %xmm0, %xmm1, %xmm2, %xmm3, %xmm4, %xmm5, %xmm6, %xmm7, %xmm8
	.data
	.octa	0x000102030405060708090a0b0c0d0e0f
	.octa	0xf0e0d0c0b0a090807060504030201000
