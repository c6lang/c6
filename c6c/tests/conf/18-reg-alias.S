# GAS 的**寄存器别名**：`NAME = %reg`。lib/crypto 的 sha1/sha256/sha512
# 整篇靠它（`INP = %rsi`、`NUM_BLKS = %rdx`）；c6c 以前把 RHS 求值成 0，
# 指令操作数变成数字，六份 sha 汇编全编不出来（docs 497）。
# 别名是**文本替换**：出现在任何操作数位置都要生效，`%reg` 自身不替换。
	.text
	INP = %rsi
	NUM_BLKS = %rdx
	TMP = %rax
	.globl	regalias
regalias:
	shl	$6, NUM_BLKS		# 第二个操作数是别名
	add	INP, NUM_BLKS		# 两个都是
	mov	8*3(INP), TMP		# 内存操作数里的别名
	movq	TMP, (%rbp)		# 源操作数
	cmp	$0, NUM_BLKS		# 立即数 + 别名
	INC = %rcx
	movq	INC, %rbx
