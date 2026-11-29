# 展开体里定义宏（GAS 允许）：`.macro OUTER` 的正文里再 `.macro INNER … .endm`，
# 展开 OUTER 时 INNER 才被定义并立即可用。sha1-ssse3-and-avx.S 的
# `W_PRECALC_SSSE3` 整段就是这种写法（docs 504）。
	.text
	.globl	nest
nest:
.macro OUTER
.macro INNER
	nop
.endm
	INNER
	INNER
.endm
	OUTER
	INNER
