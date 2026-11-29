# 0 字节具名段：GAS 照样发 PROGBITS 段头（`.altinstr_replacement` 往往是
# 空的），标签落在这一段的偏移 0。c6c 以前把 0 字节具名段发成 SHT_NULL
# 且不起名字，符号的 shndx 没有段可指，`ld -r` 之后被挪回 `.text` ——
# `alt_instr.repl_offset` 于是指到内核 `.text` 开头（docs 496）。
# 注意：**`.text` 里的数据指示符引用跨段标签**是另一个已知缺口
#（`.long 1b` 落成 `.text|0`，与 07-expr 的 `sym - .` 同族），
# 这里只用 `.data` 侧引用把"空段必须存在"钉住。
	.pushsection .empty_repl, "ax"
1:
	.popsection
	.text
	.globl	emptyref
emptyref:
	.byte	0x90
	.data
	.quad	1b
