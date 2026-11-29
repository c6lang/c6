#!/bin/sh
# `.S` 汇编器（`c6c -c foo.S`）的回归：每个用例同时用 c6c 和 GNU as 汇编，
# 比较**产物内容**（.text/.data/.rodata 字节 + 重定位数量 + 段的 sh_addralign）。
#
# 口径：
#   * c6c 产出的标签名是 `LNL<x>_<n>_<k>`、GNU as 是 `.L<n>`，所以**不比符号名**，
#     只比"段字节 + 重定位条数 + 段对齐"（这三样是语义）；
#   * 覆盖本会话修过的几处：连续数字标签、`.balign` 决定的段对齐、
#     `.set` 的 ABS/别名、行内 `.rept`、`.long sym + 常量尾巴` 的 addend。
set -u

C6C=${C6C:-./build/c6c}
CC=${CC:-cc}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

# 段字节（十六进制）+ 段的 sh_addralign
sect_bytes() {
    # $1 = object, $2 = section name
    objcopy -O binary --only-section="$2" "$1" /dev/stdout 2>/dev/null |
        od -An -tx1 | tr -s ' \n' ' '
}
# readelf 的 `[ 5]` 会把 `[` 和 `5]` 拆成两列（索引 >=10 又是 `[10]`），
# 直接 `$2==s` 永远匹配不上 —— 以前的段对齐检查其实一直是空转。
# 先把 `[ N]` 规范化成一个字段，后面按固定列取。
sect_field() {
    # $1 = object, $2 = section name, $3 = 列号（规范化后的 awk 字段）
    readelf -SW "$1" 2>/dev/null |
        sed -E 's/^ *\[ *([0-9]+)\] +/\1 /' |
        awk -v s="$2" -v f="$3" '$2==s{print $f; exit}'
}
sect_flags() {
    # 只比 A/W/X 三位（M/S 等由 .section 的 @type/entsize 参数决定，
    # c6c 暂不支持 SHF_MERGE，也不影响 objtool）。
    # 没 flags 的段 NF=10（Flags 列是空的，awk 把它挤掉了），有 flags 的 NF=11。
    readelf -SW "$1" 2>/dev/null |
        sed -E 's/^ *\[ *([0-9]+)\] +/\1 /' |
        awk -v s="$2" '$2==s && $3 !~ /^NULL$/{print (NF>=11 ? $8 : ""); exit}' |
        awk '{f=""; if (index($0,"A")) f=f"A"; if (index($0,"W")) f=f"W"; if (index($0,"X")) f=f"X"; print f}'
}
sect_align() {
    # 对齐永远是最后一列
    sect_field "$1" "$2" "$(readelf -SW "$1" 2>/dev/null | sed -E 's/^ *\[ *([0-9]+)\] +/\1 /' | awk -v s="$2" '$2==s{print NF; exit}')"
}
rel_count() {
    readelf -rW "$1" 2>/dev/null | grep -c 'R_X86_64'
}

# 一个用例：$1 = 名字，stdin = .S 文本
CHECK_SECTS=".text .data .rodata"
check() {
    name=$1
    cat >"$WORK/$name.S"
    if ! "$C6C" -c -o "$WORK/$name.c6c.o" "$WORK/$name.S" 2>"$WORK/$name.err"; then
        bad "$name" "c6c 汇编失败：$(sed -n '1p' "$WORK/$name.err")"
        return
    fi
    if ! "$CC" -c -o "$WORK/$name.gas.o" "$WORK/$name.S" 2>/dev/null; then
        bad "$name" "GNU as 不接受（oracle 无效）"
        return
    fi
    # 段字节比对
    for sec in $CHECK_SECTS; do
        a=$(sect_bytes "$WORK/$name.c6c.o" "$sec")
        b=$(sect_bytes "$WORK/$name.gas.o" "$sec")
        if [ "$a" != "$b" ]; then
            bad "$name" "$sec 字节不同"
            return
        fi
    done
    # 重定位条数
    a=$(rel_count "$WORK/$name.c6c.o")
    b=$(rel_count "$WORK/$name.gas.o")
    if [ "$a" != "$b" ]; then
        bad "$name" "重定位条数 $a != $b"
        return
    fi
    # 段 flags 的 A/W/X 位（docs 438：c6c 以前把具名段一律发成 WA，
    # `.text..__x86.indirect_thunk` / `.altinstr_replacement` 因此不可执行，
    # objtool 不去解码它们）
    for sec in $CHECK_SECTS; do
        a=$(sect_flags "$WORK/$name.c6c.o" "$sec")
        b=$(sect_flags "$WORK/$name.gas.o" "$sec")
        if [ -n "$b" ] || [ -n "$a" ]; then
            if [ "$a" != "$b" ]; then
                bad "$name" "$sec flags $a != $b"
                return
            fi
        fi
    done
    # 段对齐（本会话修过：.balign 要影响 sh_addralign）
    for sec in $CHECK_SECTS; do
        a=$(sect_align "$WORK/$name.c6c.o" "$sec")
        b=$(sect_align "$WORK/$name.gas.o" "$sec")
        # 只比 GAS 里**显式对齐过**的段（`.balign/.p2align`）。GAS 默认 1 而
        # c6c 的 .data 默认 8（C 前端的 __aligned 需要），这个差异是已知的。
        if [ -n "$b" ] && [ "$b" != "1" ] && [ "$a" != "$b" ]; then
            bad "$name" "$sec sh_addralign $a != $b"
            return
        fi
    done
    ok "$name"
}

# ---- 用例 1：连续数字标签（740: 740:）------------------------------
check consecutive_labels <<'EOF'
	.text
740:	740:	nop
	jmp	740b
EOF

# ---- 用例 2：.balign 决定段对齐 -----------------------------------
check balign_align64 <<'EOF'
	.text
	.balign 64, 0x90
	nop
EOF

# ---- 用例 3：.set 纯数值（.rept 计数器）---------------------------
check set_counter <<'EOF'
	.text
i = 0
	.rept 4
	.byte i
i = i + 1
	.endr
EOF

# ---- 用例 4：.set 符号别名（SYM_FUNC_ALIAS 的形态）---------------
check set_alias <<'EOF'
	.text
	.globl	real_fn
	real_fn:
	ret
	.weak	alias_fn
	.set	alias_fn, real_fn
	.globl	alias_fn
EOF

# ---- 用例 5：行内 .rept（.rept N ; body ; .endr）------------------
check inline_rept <<'EOF'
	.data
i = 0
	i = 0 ; .rept 3 ; .quad (0) + (i << 21) ; i = i + 1 ; .endr
EOF

# ---- 用例 6：符号 + 常量尾巴的 addend -----------------------------
check sym_plus_const <<'EOF'
	.data
	.quad	target + 0x63
	.quad	target + 0x200063
EOF

# ---- 用例 7：jcc 别名 / 间接跳转 ---------------------------------
check jcc_alias_indirect <<'EOF'
	.text
	xor	%eax, %eax
	jnc	1f
	nop
1:	call	*%rax
	jmp	*%rax
EOF

# ---- 用例 8：多符号表达式 .quad sym - ABS + const（内核 early_top_pgt 的形态）
#   `.quad level3_kernel_pgt - __START_KERNEL_map + _PAGE_TABLE_NOENC`
#   GNU as 发 **1 条** R_X86_64_64 重定位（目标 level3_kernel_pgt、
#   addend = -ABS + const）；c6c 曾经把这整条当纯数值，结果 0 条、最终
#   链接后的表项是 0 —— 内核 startup_64 立刻 triple fault（docs 397）。
check multisy_exp <<'EOF'
	.section .init.data,"aw"
	.fill	511,8,0
	.quad	level3_kernel_pgt - 0xffffffff80000000 + 0x67
EOF

# ---- 用例 9：`.set` 变量当立即数（`pushq $i`）
#   head_64.S:625 `pushq $i # 72(%rsp) Vector number`，`i` 是 `.set` 循环变量。
#   GNU as 在汇编期就把 `$i` 换成数值、**不发重定位**；c6c 曾经把它当符号引用
#   发 R_X86_64_PC32，ld 里 i 是 ABS 0x48 → rel = 0x48-next 是垃圾位移，
#   pushq 压的返回地址错、lretq 跳飞 → triple fault（docs 402）。
check set_immediate <<'EOF'
	.text
	i = 0
	pushq	$i
	i = i + 1
	pushq	$i
	popq	%rax
	popq	%rax
EOF

# ---- 用例 10：具名段里的 `.L` 前向引用（head_64.S 的 leaq .Lon_kernel_cs）
#   `pushq $__KERNEL_CS; leaq .Lon_kernel_cs(%rip),%rax; pushq %rax; lretq`
#   在 `.init.text` 这种**具名段**里。GNU as 汇编期算出 disp=3、不发重定位；
#   c6c 曾经把 disp 留成 0（标签在具名段里 offsets 不在 CODE_IMG 坐标系），
#   于是 lretq 跳回 pushq %rax 自己 → 死循环（docs 415）。
CHECK_SECTS=".init.text"
check named_sec_lea_forward <<'EOF'
	.section .init.text, "ax"
	.globl	startup_64
startup_64:
	pushq	$0x10
	leaq	.Lon_kernel_cs(%rip), %rax
	pushq	%rax
	lretq
.Lon_kernel_cs:
	nop
EOF
CHECK_SECTS=".text .data .rodata"

# ---- 用例 11：`sym(,%idx,scale)` 绝对变址寻址（head_64.S 的 __per_cpu_offset）
#   `movq __per_cpu_offset(,%rcx,8), %rdx` —— 无基址、有变址、disp32 是符号。
#   GNU as 发 ModRM/SIB + 一条 R_X86_64_32S；c6c 曾经整条放弃（AX_BAD）、
#   编成 `movq 0, %rdx` → 立刻 NULL 解引用（docs 416）。
check abs_indexed_sym <<'EOF'
	.text
	movq	__per_cpu_offset(,%rcx,8), %rdx
	movq	__per_cpu_offset(,%rax,4), %rbx
	movl	sym_a(,%rdi,2), %esi
EOF

# ---- 用例 12：SIB 的 scale（1/2/4/8）
#   `(%rax,%rcx,8)` 的 scale 位是 3、`4` 是 2。c6c 曾经把原始数字
#   （1/2/4/8）直接 `<<6` 塞进 SIB，u8 截断后**恒为 1** ——
#   内核里 `__per_cpu_offset(,%rcx,8)`、数组下标寻址全都错（docs 416）。
check sib_scale <<'EOF'
	.text
	movq	(%rax,%rcx,8), %rdx
	movq	(%rax,%rcx,4), %rdx
	movq	(%rax,%rcx,2), %rdx
	movq	(%rax,%rcx,1), %rdx
	movl	(%r8,%r9,8), %esi
EOF

# ---- 用例 13：符号当 disp32 + 基址/变址寄存器（head_64.S 的 current_task）
#   `movq current_task(%rdx), %rax` —— disp32 是符号的**绝对地址**，
#   GNU as 发 mod=10 的 disp32 + 一条 R_X86_64_32S。
#   c6c 曾经把 disp 写成 0、不发重定位 → `movq (%rdx),%rax`，
#   RDX 是 per-cpu 偏移 0 时立刻读空指针（docs 417）。
check sym_disp_base <<'EOF'
	.text
	movq	current_task(%rdx), %rax
	movq	TASK_threadsp(%rax), %rsp
	movl	sym_b(%rax), %esi
	movq	sym_c(%rax,%rcx,8), %rdx
EOF

# ---- 用例 14：`movw $imm, mem` 的立即数宽度（head_64.S 的 .Lsetup_gdt）
#   `movw $(GDT_SIZE-1), (%rsp)` 应发 `66 c7 04 24 7f 00`（imm16）。
#   c6c 曾经多写 2 字节（imm32），后续指令整体错位 ——
#   `lgdt (%rsp)` 读到垃圾 GDT 描述符 → #GP/#DF（docs 418）。
check movw_imm16 <<'EOF'
	.text
	subq	$16, %rsp
	movw	$0x7f, (%rsp)
	leaq	gdt_page(%rdx), %rax
	movq	%rax, 2(%rsp)
	lgdt	(%rsp)
	addq	$16, %rsp
EOF

# ---- 用例 15：`call` **没有 rel8 形式**，不能被短跳转优化
#   `call 1f` 的目标在 ±128 内时，c6c 曾经发 `EB xx`（jmp short）——
#   call 变成 jmp，**不压返回地址**，被调方 ret 就跳飞。
#   内核 nospec-branch.h 的 `__FILL_RETURN_BUFFER` 里正是
#   `call 772f; int3; 772:`（entry_64.S 的 .altinstr_replacement，
#   段长度因此短 9 字节，objtool/布局校验全对不上）（docs 419）。
check call_no_rel8 <<'EOF'
	.text
	call	1f
	int3
1:	ret
	call	2f
	nop
	nop
2:	ret
3:	ret
	call	3b
	call	1b
EOF

# ---- 用例 16：数字标号 >= 1024（旧实现的 ASMS_MAXNL 上限）
#   `asms.c6` 把 `Nf`/`Nb` 改名成 `LNL<层>_<值>_<第几号>`，序号表
#   `AS_NLCNT[v]` 只有 1024 项。超范围时**定义侧**退化成 `_0`、
#   **前向引用侧**退化成 `_0 + 1 = _1`，两边名字对不上，标号永远找不到
#   → 位移算成 0（`call 1234f` → `E8 00 00 00 00`）。
#   内核 `\@` 宏计数器展开后动辄四五位数，entry_64.S 里就是这种（docs 421）。
check numlbl_large <<'EOF'
	.text
	call	1023f
	int3
1023:	ret
	call	1024f
	int3
1024:	ret
	call	1023b
	call	1024b
	call	9999f
	nop
9999:	ret
	call	9999b
	nop
9999:	ret
	call	9999b
EOF

# ---- 用例 17：`.ifnb/.ifb/.ifc/.ifnc`（按**文本**判断的条件指示符）
#   c6c 以前只认 `.if`（数值表达式）。内核 annotate.h / objtool.h 用
#   `.ifnb \type` 判"宏参数有没有传"，entry_64.S 因此整份编不了
#   （`error: asms: 不支持的指示符 .ifnb`）（docs 423）。
check cond_text <<'EOF'
	.text
	.macro pick a
	.ifnb \a
	nop
	.else
	int3
	.endif
	.endm
	pick 1
	pick
	.macro same x, y
	.ifc \x,\y
	.byte 0xaa
	.else
	.byte 0xbb
	.endif
	.endm
	same foo,foo
	same foo,bar
	.macro notsame x, y
	.ifnc \x,\y
	.byte 0xcc
	.else
	.byte 0xdd
	.endif
	.endm
	notsame a,b
	notsame a,a
	.macro blank b
	.ifb \b
	.byte 0xee
	.else
	.byte 0xff
	.endif
	.endm
	blank
	blank z
EOF

# ---- 用例 18：`lsl`（0F 03 /r）—— 内核 nospec-branch.h 的
#   `__FILL_RETURN_BUFFER` 里是 `lsl \reg, \reg`（探测 LAM/段限长），
#   c6c 以前直接 `指令编不出来`，entry_64.S 整份编不了（docs 424）。
check lsl_reg <<'EOF'
	.text
	lsl	%rax, %rax
	lsll	%ecx, %edx
	lsl	%bx, %cx
	lslq	%r10, %r11
	lsll	%r8d, %r9d
	lsl	(%rax), %rdx
EOF

# ---- 用例 19：`.set` **别名**不能被当成数值常量
#   `.set bar, foo`（foo 是可重定位符号）里 bar 是 foo 的**弱别名**，
#   引用 bar 必须发重定位。c6c 以前在别名分支之前就 `asms_def_set(bar, v)`，
#   于是 `AX_DEF_LOOKUP` 把每一处 `bar` 就地换成 foo 的段内偏移 ——
#   `.quad bar` 写成绝对值、**少一条重定位**。内核 `EXPORT_SYMBOL` 的
#   `.export_symbol` 段正是 `.quad memcpy`（memcpy = `.set` 到 __memcpy），
#   结果 memcpy_64.S 的导出表整条错（docs 426）。
check quad_set_alias <<'EOF'
	.text
	nop
	.globl alias_foo
alias_foo:	ret
	.globl alias_bar
	.set alias_bar, alias_foo
	.data
	.quad alias_foo
	.quad alias_bar
	.long alias_bar
	.quad alias_bar + 8
EOF

# ---- 用例 20：`$(sym)+N`（加数写在**括号外**）
#   内核 nospec-branch.h 的 SRSO 替代序列是
#   `cmpq $(srso_safe_ret), 128+\pt_regs` / `cmpq $(srso_safe_ret)+5, ...`。
#   c6c 的 `$(sym)` 解析只认括号内的 `+/-`，`$(sym)` 后面的 `+5` 留在原地 →
#   `指令编不出来 cmpq`，entry_64.S 整份编不了（docs 427）。
#   括号内外两种写法都要认，且 addend 必须进重定位。
check sym_paren_add <<'EOF'
	.text
	.globl sym_a
sym_a:	ret
	cmpq	$(sym_a)+5, 128+8(%rsp)
	cmpq	$(sym_a)-8, 8(%rsp)
	cmpq	$(sym_a), 8(%rsp)
	cmpq	$(sym_a + 16), 8(%rsp)
	addq	$(sym_a)+32, %rax
EOF

# ---- 用例 21：`.altinstr_replacement` 里的**同段本地标签**必须就地消解
#   `asms.c6` 把 `.altinstructions` 和 `.altinstr_replacement` 一起排除在
#   "本地标签就地拍死"之外（注释说"objtool 靠它定位被替换的指令"）。
#   但 GNU as 只在 `.altinstructions` 的 orig 字段留重定位 ——
#   `.altinstr_replacement` 里同段本地标签是**就地消解**的。
#   结果 entry_64.S 的 `.altinstr_replacement` 比 gas 多 3 条重定位，
#   且 `call 772f; int3; 772:` 的位移被写成 0（docs 429）。
CHECK_SECTS=".altinstr_replacement .text"
check altinstr_repl_local <<'EOF'
	.text
	nop
	.section ".altinstr_replacement","ax"
	call	.Lx
	int3
.Lx:	ret
	call	1f
	int3
1:	lfence
	.popsection
	.text
	ret
EOF

# ---- 用例 22：**嵌套一层**宏展开里的 ALTERNATIVE 必须仍然正确
#   docs 430.2：同一个 `ALTERNATIVE` 从顶层调用 c6c 正确，
#   但再套一层宏（OUTER）就坏 —— `.altinstructions` 的 orig/repl
#   被就地写成绝对偏移（e4 02 00 00 = 740）、重定位一条不发、
#   且 `742b-740b` 算成 230 而不是 1（数字标号序号在嵌套层被重置）。
CHECK_SECTS=".altinstructions .altinstr_replacement .text"
check altinstr_nested_macro <<'EOF'
	.macro altinstr_entry orig alt ft_flags orig_len alt_len
	.long \orig - .
	.long \alt - .
	.4byte \ft_flags
	.byte \orig_len
	.byte \alt_len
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
	.macro OUTER
	ALTERNATIVE "nop", "nop", 0
	.endm
	.text
	OUTER
	ret
EOF

# ---- 用例 23：`.quad`/`.long` 的**数字标签**操作数（c6c 直接段错误）
#   `x64_resolve()` 的"本地标签就地拍死"用 `st->im` 当目标镜像，
#   但 `.S` 路径（X64_OBJ=1）从来没给 `st->im` 赋过值 → 空指针。
#   `.quad .Lx` 不崩（走重定位），`.quad 1b` / `.long 2f` 必崩。
check data_numeric_ref <<'EOF'
	.text
1:	nop
	.quad 1b
2:	nop
	.long 2b
	.quad .Lx
	.long 1b - 2b
.Lx:	nop
EOF

# ---- 用例 24：宏参数的**默认值**（`ftr2=(((1 << 0) << 16) | (( 3*32+21)))`）
#   FILL_RETURN_BUFFER 的 `ftr2` 有默认值，调用时省略该参数。
#   c6c 的默认值缓冲只有 24 字节，37 字符的默认值被截成 `(((1 << 0) << 16) | ((`
#   → 求值成 1 而不是 0x10075，`.altinstructions` 的 cpuid 字段错（docs 435）。
check macro_param_default <<'EOF'
	.macro T a, b=(((1 << 0) << 16) | (( 3*32+21)))
	.4byte \a
	.4byte \b
	.endm
	.text
	T 5
	T 6, 7
EOF

# ---- 用例 25：`popq mem`（8F /0）—— hibernate_asm_64.S 整份回退的原因
check pop_mem <<'EOF'
	.text
	popq	144(%rax)
	popq	(%rsp)
	popq	8(%r12)
	popq	(%rip)
	pushq	%rax
EOF

# ---- 用例 26：`rep`/`lock` 前缀**后面同一行还有指令** ——
#   copy_user_64.S 的 `ALTERNATIVE ..., "rep movsb", ...`。
#   以前只发前缀字节、同一行剩下的指令被静默丢掉（`rep movsb` → 单个 F3），
#   `.altinstr_replacement` 段少 1 字节 → objtool
#   `.altinstr_replacement+0x2686: special: can't find new instruction`（docs 437）。
check rep_lock_inline <<'EOF'
	.text
	rep movsb
	rep stosb
	repe cmpsb
	repne scasb
	lock incl (%rax)
	rep
EOF

# ---- 用例 27：`.section` 的 flags 参数 / 段名推断（docs 438）
check section_flags <<'EOF'
	.section .text..x
	nop
	nop
	.section .altinstr_replacement, "ax"
	.byte 0x90
	.section .rodata.foo
	.byte 1
	.section .data.foo
	.byte 2
	.section .noinstr.text
	.byte 3
	.text
	nop
EOF

# ---- 用例 28：`.if` 的 `==`/`!=` 必须**按数值**比较（docs 440）
#   head_64.S 的 `early_idt_handler_array` 每轮用 `.if ((0x20027d00 >> i) & 1) == 0`
#   决定要不要 `pushq $0`（Dummy error code）。c6c 以前只做文本比较，
#   文本不同就恒返回 !eq（= 恒假），24 条 `pushq $0` 全丢 —— 异常处理栈帧错。
check rept_if_numeric <<'EOF'
	.text
	i = 0
	.rept 8
	.if ((0x5a >> i) & 1) == 0
	pushq $0
	.else
	pushq $1
	.endif
	i = i + 1
	.endr
	.if 6 == 3
	.byte 0xee
	.else
	.byte 0x11
	.endif
	.if 6 != 3
	.byte 0x22
	.endif
EOF

# ---- 用例 29：`mov` 与 `%crN` 之间**不发 REX.W**（docs 441）
#   GAS：0F 20/22 /r，长模式默认就是 64 位操作数。
#   c6c 以前一律带 48 → `movq %rax,%cr3` 变成 `48 0f 22 d8`（多 1 字节），
#   head_64.S 的 `.init.text` 从这里开始整体错位。
check mov_cr_norexw <<'EOF'
	.text
	movq %cr3, %rax
	movq %rax, %cr3
	movq %cr8, %r9
	movq %r9, %cr8
	call 1f
1:
EOF

# ---- 用例 30：`test $imm,%al/%ax/%eax/%rax` 用累加器短形式（docs 443）
#   GAS：A8/A9；c6c 以前一律 F6/F7 /0（多 1 字节），
#   head_64.S 的 `testl $0x400,%eax` 因此让 common_startup_64 整体错位，
#   `jmp .Lsetup_cpu` 的 rel8 +1 → objtool 跳转目标掉进指令中间。
check test_accum <<'EOF'
	.text
	testb $0x12, %al
	testw $0x400, %ax
	testl $0x400, %eax
	testq $0x400, %rax
	testl $0x400, %ebx
	testq $0x400, %r10
EOF

# ---- 用例 31：可执行段里 `.balign/.p2align` 的填充用 GAS 的多字节 NOP 序列
#   GAS 在 code 段里垫的是 `0f 1f 84 00 …`/`66 66 2e 0f 1f 84 00 …` 这类
#   NOP，不是一长串 0x90（每 11 字节一组，余数查表）。c6c 以前一律 0x90，
#   retpoline.S 的 `.text..__x86.return_thunk@51` 就是这么差一个字节。
check nop_padding <<'EOF'
	.text
	.balign 16
	.byte 1
	.balign 16
	.byte 2
	.balign 16
	.byte 3
	.balign 16
	.byte 4
	.balign 16
	.byte 5
	.balign 16
	.byte 6
	.balign 16
	.byte 7
	.balign 16
	.byte 8
	.balign 16
	.byte 9
	.balign 16
	.byte 10
	.balign 16
	.byte 11
	.byte 12
	.balign 16
	.byte 13
	.byte 14
	.balign 16
	.byte 15
	.byte 16
	.byte 17
	.balign 16
	.byte 18
	.byte 19
	.byte 20
	.byte 21
	.byte 22
	.balign 64
	.byte 23
EOF

# ---- 用例 32：`.discard.annotate_insn` 标注段（objtool 的 ANNOTATE）
#   `__ASM_ANNOTATE(.discard.annotate_insn, .Lhere_\@, \type)` 展开成
#   `.pushsection .discard.annotate_insn, "M", @progbits, 8` + `.long 标签 - ., 类型`。
#   c6c 以前把 `.discard.*` 整段丢进黑洞 → objtool 看不到标注，
#   报 `.altinstr_replacement+0x7: unannotated intra-function call`。
#   这里验证：标注段不污染 `.text`、标签偏移不变、后续指令照常编码。
check annotate_discard <<'EOF'
	.text
.Lhere_1:
	.byte 0xe8
	.byte 0x00
	.byte 0x00
	.byte 0x00
	.byte 0x00
	.pushsection .discard.annotate_insn, "M", @progbits, 8
	.long .Lhere_1 - ., 1
	.popsection
	.byte 0x90
.Lhere_2:
	.byte 0xc3
	.pushsection .discard.annotate_insn, "M", @progbits, 8
	.long .Lhere_2 - ., 2
	.popsection
EOF

# ---- 用例 33：`.p2align N` 的对齐是 **2^N**（GAS 语义），不是 N 字节
#   memcpy_64.S 的 `.noinstr.text` 短 28 字节就是这条：`.p2align 3/4` 被当成
#   按 3/4 字节对齐，填充量算少了，后续所有标签偏移跟着错（docs 449）。
check p2align_shift <<'EOF'
	.text
	.byte 1
	.p2align 3
	.byte 2
	.byte 3
	.p2align 4
	.byte 4
	.p2align 5
	.byte 5
	.p2align 2
	.byte 6
	.balign 16
	.byte 7
EOF

# ---- 用例 34：`.balign N, 0x90` 在**可执行段**里也是 NOP 序列
#   hweight.S 的 `SYM_FUNC_START` 展开成 `.balign 16, 0x90; .skip 16, 0x90`。
#   GAS 对显式 0x90 填充也走 NOP 表（`0f 1f 40 00` 而不是 4 个 0x90），
#   数据段里 0x90 才是字面字节（docs 450）。
check balign_90_nop <<'EOF'
	.text
	.byte 1, 2, 3, 4
	.balign 16, 0x90
	.byte 0xaa
	.skip 4, 0x90
	.byte 0xbb
	.data
	.byte 1
	.balign 8, 0x90
	.byte 2
EOF

# ---- 用例 35：`movabsq $0x3333…` 的 64 位立即数不能被截成 32 位
#   `ax_parse_expr` 的结果是 int，字面量先走它会静默截断，`movabsq`
#   退化成 `movq imm32` —— 不止字节不同，**算出来的值就是错的**
#   （hweight 的 0x5555…/0x3333… 掩码常数）。docs 451。
check movabs_imm64 <<'EOF'
	.text
	movabsq $0x3333333333333333, %rdx
	movabsq $0x5555555555555555, %rax
	movq $0x3333333333333333, %rcx
	movl $0x33333333, %edx
	movabsq $0xffffffffffffffff, %rdi
EOF

# ---- 用例 36：8 位 ALU 指令要用 base+0/base+2，不是 base+1/base+3
#   `cmp %dil, %sil`（memcpy_64.S 的重叠判断）在 c6c 里编成 `39 fe`
#   = `cmp %edi,%esi` —— 位宽 32，寄存器还是错的。族内编码规律是
#   r/m8,r8 = base、r/m,r = base+1、r8,r/m8 = base+2、r,r/m = base+3。docs 452。
check alu8_reg_reg <<'EOF'
	.text
	cmp %dil, %sil
	cmpb %dil, %sil
	cmp %r8b, %r9b
	addb %al, %bl
	subb (%rsi), %al
	xorb %al, (%rdi)
	andb %dil, (%rsi)
	orb %cl, %dl
EOF

# ---- 用例 37：前向 `.L` 跳转要按**真实距离**选 rel8，不能一律 rel32
#   `.L*` 是本地标签约定，第一遍虽然还看不到偏移，也要和 GNU as 一样先
#   乐观发短形式，再由松弛确认。一律 rel32 会锁进"长形式 → 对齐多垫 →
#   目标更远"的自洽不动点（memcpy_64.S 的 `jb .Lhandle_tail` 实测 +16
#   字节，docs 453/454）。
check branch_relax_dotl <<'EOF'
	.text
	jmp .Lx
	.skip 120, 0x90
.Lx:
	ret
	jb .Ly
	.skip 3, 0x90
.Ly:
	ret
	jmp .Lfar
	.skip 200, 0x90
.Lfar:
	ret
EOF

# ---- 用例 38：裸 `.if <常量>`（没有 `==`/`!=`）也要正确分支
#   内核的头号写法：`PUSH_REGS` 里 `.if \save_ret`、`UNWIND_HINT_REGS` 里
#   `.if \indirect`、`.if \extra` …… c6c 以前只有 `.if A == B` 走求值，
#   裸表达式一律判假 → 两个分支**都不发射**（.else 也没翻转），
#   整个 PUSH_REGS 的寄存器压栈、320 条 UNWIND_HINT/标注全丢，
#   entry_64.S 的 .entry.text 短 256 字节（docs 455）。
check if_constant_bare <<'EOF'
	.text
	.if 0
	.byte 0xaa
	.else
	.byte 0xbb
	.endif
	.if 1
	.byte 0xcc
	.else
	.byte 0xdd
	.endif
	.if 2
	.byte 0xee
	.endif
	.if 0
	.byte 0xff
	.endif
EOF

# ---- 用例 39：关键字参数按名绑定不能就地覆盖
#   `PUSH_REGS rdx=\rdx, rcx=\rcx, rax=\rax, ...` 这种"名字顺序和参数
#   声明顺序不同"的调用，c6c 以前把值直接写进 arg[pi]，把后面还没处理的
#   参数**覆盖掉** → `rax` 永远是默认值（entry_64.S 的
#   `pushq \rax` 因此压的是 %rax 而不是 `$-38`，docs 456）。
check kwarg_binding_order <<'EOF'
.macro M rax=%rax rdx=%rdx
 pushq \rdx
 pushq \rax
.endm
.text
M rax=$5
M rdx=%rcx rax=$5
M rax=$5 rdx=%rcx
M rdx=%rcx
M
EOF

# ---- 用例 40：`movb` 的 8 位寄存器（spl/bpl/sil/dil）同样要强制 REX
#   memset_64.S 的 `movb \reg, %al` 里 reg=%sil：GAS 发 `40 88 f0`，
#   c6c 漏了 0x40（docs 460）。
check mov8_rex <<'EOF'
	.text
	movb %sil, %al
	movb %al, %sil
	movb %dil, (%rsi)
	movb (%rsi), %dil
	movb %r8b, %r9b
	orb %sil, %dil
EOF

# ---- 用例 41：`movq $sym,%reg` 用 C7/imm32(32S)，只有 `movabsq` 才发 imm64
#   hibernate_asm_64.S 的 `movq $saved_context, %rax`：GAS 是
#   `48 c7 c0` + R_X86_64_32S（7 字节），c6c 发 `48 b8` + R_X86_64_64（10 字节），
#   整段多出 3 字节/处（docs 461）。
check mov_sym_imm <<'EOF'
	.text
	movq $saved_context, %rax
	movabsq $saved_context, %rbx
	movl $saved_context, %ecx
EOF

# ---- 用例 42：`shr $1,%ecx` 用 D1 短形式（GAS 同款，省 1 字节）
#   csum-copy_64.S 的 `.text` 就差这一个字节（docs 461）。
check shift_by_one <<'EOF'
	.text
	shr $1, %ecx
	shl $1, %edx
	sar $1, %rax
	shr $2, %ecx
	rol $1, %eax
EOF

# ---- 用例 43：跨段的 `.L` 前向跳转必须 rel32 + 重定位
#   ALTERNATIVE 的替换正文在 `.altinstr_replacement`，`jmp .Lskip` 跳回
#   `.text` —— 短形式装不下重定位，c6c 曾发出没有重定位的 `eb 00`
#   （跳到原地，语义完全错；entry_64.S 的 .altinstr_replacement 差 3 字节）。
check cross_section_jmp <<'EOF'
	.text
	jmp .Lcross
	ret
.pushsection .altinstr_replacement, "ax"
.Lcross:
	nop
.popsection
EOF

echo "asm 后端回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]