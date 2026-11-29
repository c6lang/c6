# ALU 族：add/or/adc/sbb/and/sub/xor/cmp × 8/16/32/64 × imm/reg/mem
	.text
	addb $1, %al
	addw $1, %ax
	addl $1, %eax
	addq $1, %rax
	addl %ecx, %eax
	addq %rcx, %rax
	addb %cl, %al
	addq $0x12345678, %rax
	addq -8(%rbp), %rax
	addq %rax, (%rdi)
	addq %rax, 8(%rdi,%rsi,4)
	orl %eax, %ebx
	adcb $0x7f, %dl
	sbbl $1, 16(%rsp)
	andl $0xff, %eax
	andb $0x0f, (%rsi)
	subq %rdx, %rcx
	xorl %eax, %eax
	xorb %sil, %dil
	cmpl $0x20, %edx
	cmpq %rax, %rbx
	cmpb $3, (%rdi)
	/* cmovcc：reg 字段是目标（与普通 ALU 相反） */
	cmova %rdx, %rax
	cmovne %rcx, %rbx
	cmovl %eax, %ecx
	cmovge %r8, %r15
