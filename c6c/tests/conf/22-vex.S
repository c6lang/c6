# AVX/AVX2 的 VEX 编码（2 字节 C5 / 3 字节 C4、vvvv 反码、三操作数
# src2/src1/dst 的 ModRM 分配、shift-by-imm 的 dst 在 vvvv）。
	.text
	.globl	vex
vex:
	vpxor	%xmm1, %xmm2, %xmm3
	vpxor	%ymm1, %ymm2, %ymm3
	vpaddd	%ymm0, %ymm1, %ymm2
	vpshufb	%xmm0, %xmm1, %xmm2
	vpshufd	$0x1b, %ymm0, %ymm1
	vpslldq	$4, %ymm0, %ymm1
	vpsrld	$3, %ymm0, %ymm1
	vpalignr	$8, %ymm1, %ymm2, %ymm3
	vpclmulqdq	$0x00, %xmm1, %xmm0, %xmm2
	vperm2i128	$0x21, %ymm1, %ymm2, %ymm3
	vperm2f128	$0x10, %ymm1, %ymm2, %ymm3
	vinsertf128	$1, %xmm1, %ymm2, %ymm3
	vinserti128	$1, %xmm1, %ymm2, %ymm3
	vextracti128	$1, %ymm1, %xmm2
	vextracti128	$1, %ymm1, (%rax)
	vbroadcasti128	(%rdi), %ymm0
	vzeroupper
	vmovdqa	%ymm0, %ymm1
	vmovdqu	(%rdi), %ymm10
	vmovdqu	%ymm10, (%rdi)
	vmovd	%eax, %xmm0
	vmovq	%rax, %xmm0
	vpextrq	$1, %xmm0, %rax
	vpextrd	$1, %xmm0, %eax
	vpinsrq	$1, %rax, %xmm0, %xmm1
	andn	%rax, %rbx, %rcx
	shld	$18, %r13, %r13
	shrd	$7, %rax, %rbx
	rorx	$41, %rax, %rbx
