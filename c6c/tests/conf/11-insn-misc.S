# 其它常用指令：移位、test、xchg、位操作、cmpxchg、setcc、lea、杂项
	.text
	shlq $1, %rax
	shrq $1, %rax
	sarq $3, %rax
	shll %cl, %eax
	roll $1, %eax
	testl $0x400, %eax
	testq %rax, %rax
	testb $3, (%rsp)
	xchgq %rax, %rbx
	btsq $63, %rax
	btrq %rax, (%rdi)
	btl $3, %eax
	lock cmpxchgq %rax, (%rdi)
	sete %al
	setne (%rdi)
	leaq 8(%rsp), %rax
	leaq sym(%rip), %rax
	nop
	endbr64
	lfence
	mfence
	clac
	stac
	rdmsr
	wrmsr
	swapgs
	lgdt (%rdi)
	lidt (%rdi)
	invlpg (%rdi)
	lsl %eax, %eax
	ud2
	int3
	.byte 0x0f, 0x01, 0xcb
	.data
sym:
	.long 0
