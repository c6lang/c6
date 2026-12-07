/* sieve：静态字节数组上筛素数并求和（内存/循环密集，无 syscall、无 malloc）。
 *
 * 表是 4 MiB 的静态数组：分配来自 wasm 数据段/内存定义，不经过任何分配器，
 * 所以两边（c6c 的私有内存布局、clang 的 wasm-ld 布局）都只比较算法本身。
 *
 * 填充值写成 `i > 1` 而不是常数 1：clang -O2 的 loop-idiom 识别会把"常量
 * 字节填充"循环变成 memset 调用，而 clang 侧是 -nostdlib、没有 libc，
 * 链接会报 `undefined symbol: memset`；值随下标变就不再是 memset 模式，
 * 语义一字不变（1 = 候选，0/1 = 已标记非素数）。
 *
 * 返回值是三轮结果（每轮 4 MiB 筛表）混出来的 31 位校验和。
 */
#define BENCH_LIMIT (1 << 22) /* 4 MiB 筛表 */
#define BENCH_ROUNDS 4

static unsigned char table[BENCH_LIMIT];

int main(void)
{
    unsigned int round, i, j, h = 2166136261u;

    for (round = 0; round < BENCH_ROUNDS; round++) {
        unsigned long sum = 0;

        for (i = 0; i < BENCH_LIMIT; i++)
            table[i] = (unsigned char)(i > 1);
        for (i = 2; i * i < BENCH_LIMIT; i++) {
            if (!table[i])
                continue;
            for (j = i * i; j < BENCH_LIMIT; j += i)
                table[j] = 0;
        }
        for (i = 0; i < BENCH_LIMIT; i++)
            if (table[i])
                sum += i;
        h = (h ^ (unsigned int)(sum & 0xffffffffu)) * 16777619u;
    }
    return (int)(h & 0x7fffffffu);
}