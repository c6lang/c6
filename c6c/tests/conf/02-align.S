# 对齐：.align/.balign/.p2align、填充值、最大跳过
	.text
	.byte 1
	.align 4
	.byte 2
	.balign 8
	.byte 3
	.p2align 4
	.byte 4
	.balign 16, 0x90
	.byte 5
	.p2align 3, 0xcc
	.byte 6
	.balign 8, 0, 1
	.byte 7
	.data
	.byte 1
	.align 16
	.byte 2
	.p2align 5, 0x5a
	.byte 3
