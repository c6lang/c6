# 宏：位置/关键字/默认/:req/\@/嵌套
	.macro POS a, b
	.byte \a, \b
	.endm
	.macro KW x:req y=9
	.byte \x, \y
	.endm
	.macro NOARG
	.byte 0x77
	.endm
	.macro UNIQ
.Lu\@:
	.byte 0x11
	.endm
	.macro OUTER v=3
	KW x=\v
	POS 1, \v
	.endm
	.text
	POS 1, 2
	KW x=5
	KW x=6 y=7
	NOARG
	UNIQ
	UNIQ
	OUTER
	OUTER v=8
