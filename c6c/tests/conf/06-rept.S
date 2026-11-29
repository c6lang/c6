# 重复：.rept/.irp/.irpc/.endr，含数字标签与表达式计数
	.text
	.rept 3
	.byte 0x10
	.endr
	.rept (2 + 1)
	.byte 0x11
	.endr
	.irp r, 1, 2, 3
	.byte \r
	.endr
	.irpc c, abc
	.byte \c
	.endr
	.rept 2
	1:
	.byte 0
	.byte 1b + 2
	.endr
	.irp sym, a, b
.Lx\sym:
	.byte 0x20
	.endr
