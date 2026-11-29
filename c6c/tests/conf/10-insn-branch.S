# 分支/栈：jmp/jcc/call/ret/push/pop，rel8 与 rel32，间接
	.text
tgt:
	nop
	jmp 1f
1:
	jmp 2f
	.rept 200
	nop
	.endr
2:
	jz tgt
	jnz tgt
	jb tgt
	jae tgt
	je tgt
	jl tgt
	call tgt
	call *%rax
	call *(%rdi)
	jmp *%rax
	ret
	pushq %rax
	popq %rax
	pushq $0x1234
	pushq $-1
	pushq (%rdi)
	popq (%rdi)
	pushw %ax
	popw %ax
