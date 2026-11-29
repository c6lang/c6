# 重定位：64/32/32S/PC32/PLT32、符号+常量、同段与跨段
	.text
	.globl ext_sym
	call ext_sym
	jmp ext_sym
	movq $ext_sym, %rax
	movl $ext_sym, %eax
	movq ext_sym(%rip), %rax
	leaq ext_sym(%rip), %rax
	.quad ext_sym
	.long ext_sym
	call .Llocal
.Llocal:
	ret
	jmp .Lfar
	.rept 200
	nop
	.endr
.Lfar:
	ret
	.data
	.quad ext_sym + 8
	.long ext_sym + 4
