/* xchg + 数字匹配约束 "0" 回归测试。
 *
 * 内核 __xchg_op 用 `"=r"(__ret), "+m"(*ptr) : "0"(__new)`：纯 '=r' 输出
 * 加数字匹配约束。以前 c6c 的通用拒绝把整段 asm 丢弃 → 原子交换退化为
 * 输出=输入、内存不变 → spinlock/atomic_xchg 全失效。只对该模板放行。 */
#include <stdio.h>

static inline unsigned long xchg_plus(volatile unsigned long *p, unsigned long v)
{
    __asm__ __volatile__("xchgq %0, %1" : "+r"(v), "+m"(*p) : : "memory");
    return v;
}

static inline unsigned long xchg_match(volatile unsigned long *p, unsigned long v)
{
    __asm__ __volatile__("xchgq %0, %1" : "=r"(v), "+m"(*p) : "0"(v) : "memory");
    return v;
}

int main(void)
{
    volatile unsigned long a = 0x1111, b = 0x1111;
    unsigned long r1 = xchg_plus(&a, 0x2222);
    unsigned long r2 = xchg_match(&b, 0x3333);

    printf("x1: r=%lx m=%lx | x2: r=%lx m=%lx\n", r1, a, r2, b);
    return 0;
}
