/* scan：对静态大缓冲区逐字节做 FNV-1a 哈希（访存密集，无 syscall、无 malloc）。
 *
 * 1 MiB 静态缓冲区，24 轮全量扫描；每轮读的次数远多于写，量的是"线性内存
 * 顺序访问 + 32 位整数乘法"这条路上的代码生成质量（V8 会把它编成紧凑的
 * load + xor + imul）。填充值随下标变（不是常量），同样是为了不引出
 * memset 调用——见 sieve.c 的注释。
 */
#define BENCH_SIZE (1 << 20) /* 1 MiB */
#define BENCH_ROUNDS 24

static unsigned char buf[BENCH_SIZE];

int main(void)
{
    unsigned int i, round, h = 2166136261u;

    for (i = 0; i < BENCH_SIZE; i++)
        buf[i] = (unsigned char)((i * 31u + 7u) >> 3);
    for (round = 0; round < BENCH_ROUNDS; round++)
        for (i = 0; i < BENCH_SIZE; i++) {
            h ^= buf[i];
            h *= 16777619u;
        }
    return (int)(h & 0x7fffffffu);
}