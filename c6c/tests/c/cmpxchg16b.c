/* 16-byte CAS（cmpxchg16b）及 @ccz 条件码输出回归测试。
 *
 * 内核 arch_cmpxchg128()/SLUB 的 freelist 双字原子更新使用
 * `lock cmpxchg16b` + `=@ccz` 成功标志。以前 c6c 的 mini-assembler
 * 不认识 '16b' 后缀，整段 asm 被丢弃 → 原子更新静默失败 → SLUB
 * freelist 损坏 → 启动期 slab 元数据随机崩溃。 */
#include <stdio.h>

typedef unsigned long u64;
struct u128 { u64 low, high; };

static inline int try_cx(volatile struct u128 *ptr, struct u128 *oldp,
                         struct u128 new)
{
    u64 ol = oldp->low, oh = oldp->high;
    u64 nl = new.low, nh = new.high;
    int ret;
    __asm__ volatile("lock cmpxchg16b %[ptr]"
                     : "=@ccz"(ret), [ptr] "+m"(*ptr), "+a"(ol), "+d"(oh)
                     : "b"(nl), "c"(nh) : "memory");
    if (!ret) { oldp->low = ol; oldp->high = oh; }
    return ret;
}

int main(void)
{
    volatile struct u128 v = { 0x1111, 0x2222 };
    struct u128 old = { 0x1111, 0x2222 }, nw = { 0x3333, 0x4444 };
    int r1 = try_cx(&v, &old, nw);
    struct u128 stale = { 0x9999, 0x8888 };
    int r2 = try_cx(&v, &stale, nw);

    printf("r1=%d v=%lx,%lx old=%lx,%lx\n",
           r1, (u64)v.low, (u64)v.high, old.low, old.high);
    printf("r2=%d v=%lx,%lx stale=%lx,%lx\n",
           r2, (u64)v.low, (u64)v.high, stale.low, stale.high);
    return 0;
}
