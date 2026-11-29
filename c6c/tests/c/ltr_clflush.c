/* ltr（任务寄存器加载）与 clflush（cache line 刷新）编译回归。
 * 以前两条指令都被 mini-assembler 丢弃：TSS 未加载 → 用户态 syscall
 * 无合法内核栈 → #GP；clflush 丢失 → cache 一致性操作空转。
 * 两者均为特权/副作用指令，只验证编译产物含正确编码，不执行。 */
#include <stdio.h>

__attribute__((noinline)) void c6c_load_tr(unsigned short sel)
{
    __asm__ __volatile__("ltr %w0" : : "r"(sel) : "memory");
}
__attribute__((noinline)) void c6c_clflush(void *p)
{
    __asm__ __volatile__("clflush %0" : "+m"(*(volatile char *)p) : : "memory");
}

int main(void)
{
    volatile int x = 9;
    c6c_clflush((void *)&x);
    printf("ok=%d\n", x);
    return 0;
}
