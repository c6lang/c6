/* invlpg（TLB 单项失效）编译回归：该函数不执行（特权指令），
 * 但必须编出 `0f 01 /7`；以前 c6c 整段 asm 丢弃 → TLB 过期 → 随机内存损坏。 */
#include <stdio.h>
#include <stdlib.h>

__attribute__((noinline))
void c6c_invlpg_compile_only(void *addr)
{
    __asm__ __volatile__("invlpg (%0)" : : "r"(addr) : "memory");
}

int main(void)
{
    volatile int x = 7;
    if (getenv("C6C_DO_INVLPG"))
        c6c_invlpg_compile_only((void *)&x);   /* 用户态执行会 #GP，默认不跑 */
    printf("ok=%d\n", x);
    return 0;
}
