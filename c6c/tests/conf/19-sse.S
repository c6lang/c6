# SSE/SSSE3/SSE4 向量指令（legacy 编码）与 GAS 逐字节一致。
# lib/crypto 的 aes/ghash/crc32/blake2s/sha*-ni 全靠这些；以前 asmx 只认
# 通用寄存器，一条 movdqa 就让整份 .S 回退 gas（docs 498）。
	.text
	.globl	sse
sse:
	movdqa	%xmm0, %xmm1
	movdqa	(%rdi), %xmm2
	movdqa	%xmm3, (%rsi)
	movdqu	(%rdi), %xmm10
	movaps	%xmm0, %xmm2
	movaps	(%rdi), %xmm0
	movaps	%xmm0, (%rdi)
	movups	(%rsi), %xmm11
	pxor	%xmm1, %xmm2
	paddd	%xmm0, %xmm1
	paddq	%xmm1, %xmm2
	punpcklqdq	%xmm0, %xmm1
	pshufd	$0x1b, %xmm0, %xmm1
	pshufb	%xmm0, %xmm1
	pclmulqdq	$0x00, %xmm1, %xmm0
	palignr	$8, %xmm1, %xmm0
	aesenc	%xmm1, %xmm0
	aesenclast	%xmm1, %xmm0
	aesdec	%xmm1, %xmm0
	aesdeclast	%xmm1, %xmm0
	aesimc	%xmm1, %xmm0
	sha1msg1	%xmm1, %xmm0
	sha1msg2	%xmm1, %xmm0
	sha1rnds4	$1, %xmm1, %xmm0
	sha256rnds2	%xmm0, %xmm1
	sha256msg1	%xmm1, %xmm0
	psrld	$3, %xmm0
	psrld	%xmm1, %xmm0
	pslldq	$4, %xmm0
	movd	%eax, %xmm0
	movd	%xmm0, %eax
	movq	%rax, %xmm0
	movq	%xmm0, %rax
	crc32q	%rax, %rbx
	crc32b	%al, %ebx
