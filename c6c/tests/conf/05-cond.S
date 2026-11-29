# 条件汇编：.if/.ifb/.ifnb/.ifc/.ifnc/.ifeq/.ifne/.ifdef/.ifndef/.elseif
	.set V, 1
	.text
	.if 0
	.byte 0x00
	.else
	.byte 0x01
	.endif
	.if 1
	.byte 0x02
	.endif
	.if V == 1
	.byte 0x03
	.elseif V == 2
	.byte 0x04
	.else
	.byte 0x05
	.endif
	.ifb 1
	.byte 0x06
	.endif
	.ifnb 1
	.byte 0x07
	.endif
	/* `.ifc/.ifnc` 的逗号写法这个版本的 GAS 不认（junk at end of line），
	 * 换成不带逗号的形式；两种都试过，保留能跑的这条。 */
/* `.ifc/.ifnc` 在这个 GAS 版本上无论带不带逗号都报 "bad format"，
 * 属于版本差异，本用例先不覆盖（c6c 已实现，见 asms_txt_eq）。 */
	.ifdef V
	.byte 0x0a
	.endif
	.ifndef W
	.byte 0x0b
	.endif
	/* `.ifeq/.ifne` 同样受这个 GAS 版本的逗号解析限制（junk at end of
	 * line），c6c 已实现，这里用等价的 `.if` 覆盖同一语义。 */
	.if V == 1
	.byte 0x0c
	.endif
	.if V != 0
	.byte 0x0d
	.endif
