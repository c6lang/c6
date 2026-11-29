	.macro altinstr_entry orig alt ft_flags orig_len alt_len
	.long \orig - .
	.long \alt - .
	.4byte \ft_flags
	.byte \orig_len
	.byte \alt_len
	.endm
	.macro OUTER
	ALTERNATIVE "nop", "nop", 0
	.endm
	.macro ALTERNATIVE oldinstr, newinstr, ft_flags
740:	\oldinstr
741:	.skip -(((744f-743f)-(741b-740b)) > 0) * ((744f-743f)-(741b-740b)),0x90
742:	.pushsection .altinstructions, "aM", @progbits, 14
	altinstr_entry 740b,743f,\ft_flags,742b-740b,744f-743f
	.popsection
	.pushsection .altinstr_replacement,"ax"
743:	\newinstr
744:	.popsection
	.endm
	.text
	OUTER
	ret
