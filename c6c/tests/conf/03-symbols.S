# 符号：绑定、类型、大小、.set/.equ、本地标签、数字标签
	.text
	.globl f1
	.type f1, @function
f1:
	nop
	ret
	.size f1, . - f1
	.globl f2
	.type f2, STT_FUNC
f2:
	nop
	nop
	ret
.Lloc:
	nop
	.size f2, . - f2
	.local f3
f3:
	ret
	.size f3, .-f3
	.weak f4
	.type f4, @function
f4:
	ret
	.size f4, 1
	.set CONST1, 0x1234
	.equ CONST2, CONST1 + 4
	.globl gval
	.data
	.globl d1
	.type d1, @object
d1:
	.quad CONST1
	.size d1, 8
	.globl d2
d2:
	.long CONST2
	.size d2, 4
	.bss
	.globl b1
	.type b1, @object
b1:
	.zero 16
	.size b1, 16
