# RIP 相对数据引用的 addend：rel32 的 P 在**字段**处，A = -(指令尾 - 字段)，
# 不是恒 -4。`83 3d disp32 imm8`（cmpl $0, sym(%rip)）整条 7 字节、
# 字段在 +2，A = -5（head_64.S 的 x2apic_mode / early_pmd_flags，
# docs 495）。这里按指令尾部长度逐条钉死。
	.text
	.globl	ripadd
ripadd:
	cmpl	$0, xsym(%rip)		# 83 3d disp32 imm8  → A = -5
	orb	$0, bsym(%rip)		# 80 0d disp32 imm8  → A = -5
	movl	$1, xsym(%rip)		# c7 05 disp32 imm32 → A = -8
	movl	xsym(%rip), %eax	# 8b 05 disp32       → A = -4
	movq	bsym(%rip), %rax	# 48 8b 05 disp32    → A = -4
	leaq	xsym(%rip), %rax	# 48 8d 05 disp32    → A = -4
	movb	$1, bsym(%rip)		# c6 05 disp32 imm8  → A = -5
	testb	$1, bsym(%rip)		# f6 05 disp32 imm8  → A = -5
	movq	%rax, gsym(%rip)	# 48 89 05 disp32    → A = -4
	call	ripadd
	.data
	.globl	xsym
xsym:
	.long	0
	.globl	bsym
bsym:
	.byte	0
	.globl	gsym
gsym:
	.quad	0
