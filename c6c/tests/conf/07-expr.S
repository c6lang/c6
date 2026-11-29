# 表达式：优先级、括号、位运算、符号差、.
	.text
	.byte 1 + 2 * 3
	.byte (1 + 2) * 3
	.byte 0x10 | 0x01
	.byte 0xf0 & 0x3c
	.byte 1 << 4
	.byte 0x80 >> 3
	.byte ~0 & 0xff
	.byte -1 + 2
	.long 0x1234 << 8
	.long 7 / 2
	.long 7 % 3
	.set A, 5
	.set B, A << 2
	.byte B
	.byte . - 8
	.long .Lhere - .
.Lhere:
	.byte 0
