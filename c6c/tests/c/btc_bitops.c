/* btc（位测试并取反）+ bts/btr 位操作回归测试。
 * 内核 arch_change_bit() 用 `btcq %1,%0`；以前 c6c mini-assembler 只认
 * bts/btr/bt，btc 被拒 → 整段 asm 丢弃 → change_bit() 空操作 →
 * 页标志/锁位状态无法翻转。 */
#include <stdio.h>

static inline void change_bit(long nr, volatile unsigned long *addr)
{
    __asm__ __volatile__("btcq %1,%0" : "+m"(*addr) : "Ir"(nr) : "memory");
}
static inline int test_and_set_bit(long nr, volatile unsigned long *addr)
{
    int old;
    __asm__ __volatile__("lock btsq %2,%0" : "+m"(*addr), "=@ccc"(old) : "Ir"(nr) : "memory");
    return old;
}
static inline int test_and_clear_bit(long nr, volatile unsigned long *addr)
{
    int old;
    __asm__ __volatile__("lock btrq %2,%0" : "+m"(*addr), "=@ccc"(old) : "Ir"(nr) : "memory");
    return old;
}

int main(void)
{
    volatile unsigned long v = 0;
    change_bit(3, &v);              unsigned long a = v;
    int b = test_and_set_bit(5, &v); unsigned long c = v;
    int d = test_and_clear_bit(3, &v); unsigned long e = v;
    printf("a=%lx b=%d c=%lx d=%d e=%lx\n", a, b, c, d, e);
    return 0;
}
