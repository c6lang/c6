# 数据指示符：宽度、多操作数、表达式、边界值
	.text
	.byte 0, 1, 0x7f, -1, 255
	.short 0, 1, -1, 0x7fff
	.long 0, 1, -1, 0x7fffffff
	.quad 0, 1, -1, 0x7fffffffffffffff
	.int 1234
	.value 0x55aa
	.data
	.ascii "abc"
	.asciz "def"
	.string "ghi"
	.byte 1, 2, 3
	.align 8
	.byte 4
	.zero 5
	.skip 3, 0xaa
	.fill 4, 2, 0x1234
