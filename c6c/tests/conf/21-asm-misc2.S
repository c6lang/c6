# 第三批"让 lib/crypto 编不出来"的缺口，逐个钉住：
#   1. `.if` 的关系/逻辑运算（`.if \i < 16`、`.if \i >= 12 && \i < 76`）
#   2. 表达式优先级（`40 +0*16` 是 40 不是 640）
#   3. 无后缀 `bswap %r10` 是 64 位（REX.W）
#   4. `pextrd $3, %xmm1, 16(%rdi)`（内存目标）
#   5. movq/movd 的内存形式（F3 0F 7E / 66 0F D6 / 66 0F 6E / 66 0F 7E）
#   6. `decb/incb`（F6/F7 组的 8 位形式）
#   7. 32 位基址/变址的 0x67 前缀
#   8. `.set NAME, %reg` 寄存器别名
	.text
	.macro	COND i
	.if \i < 16
	.byte 1
	.endif
	.if \i >= 12 && \i < 76
	.byte 2
	.endif
	.endm
	COND 0
	COND 20
	COND 80
	.globl	misc2
misc2:
	movdqu	40 +0*16(%rdi), %xmm7
	bswap	%r10
	pextrd	$3, %xmm1, 16(%rdi)
	movq	(%rdx), %xmm8
	movq	%xmm0, (%rdi)
	movd	(%rdi), %xmm0
	movd	%xmm0, (%rdi)
	decb	%al
	incb	%bl
	leal	(%eax,%ecx,2), %eax
	.set	ii, %al
	decb	ii
