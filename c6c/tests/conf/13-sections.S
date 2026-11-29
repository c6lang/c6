# 段：.section/.pushsection/.popsection/.previous、flags、bss
	.section .data.mine, "aw"
	.byte 1
	.pushsection .rodata.mine, "a"
	.byte 2
	.popsection
	.previous
	.byte 3
	.section .text.mine, "ax"
	.globl sec_fn
	.type sec_fn, @function
sec_fn:
	ret
	.size sec_fn, . - sec_fn
	.bss
	.globl sec_bss
sec_bss:
	.zero 8
	.size sec_bss, 8
	.text
	.byte 4
