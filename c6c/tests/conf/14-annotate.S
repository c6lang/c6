# objtool 标注段：`.discard.annotate_insn` 的记录格式
#   `.Lhere_\@:` + `.pushsection .discard.annotate_insn, "M", @progbits, 8`
#   + `.long .Lhere_\@ - ., type`
# —— objtool 用 reloc 的 (sym->offset + addend) 定位指令起点（docs 472.2）
	.macro ANNOTATE type
.Lhere_\@:
	.pushsection .discard.annotate_insn, "M", @progbits, 8
	.long .Lhere_\@ - ., \type
	.popsection
	.endm
	.text
	.globl ann_fn
	.type ann_fn, @function
ann_fn:
	ANNOTATE 7
	nop
	ANNOTATE 1
	nop
	ret
	.size ann_fn, . - ann_fn
	.balign 16
	ANNOTATE 3
	nop
