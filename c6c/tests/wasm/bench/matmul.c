/* matmul：double 二维乘加（浮点密集，元素全放静态数组里，无 syscall、无 malloc）。
 *
 * 三个 120x120 的 double 静态数组（约 345 KiB）把访存和浮点两条路都压满；
 * 校验和用 FNV-1a 把每轮的迹（mc[i][i]）和总累加混在一起，混得比"只返回
 * 一个整数"更狠：两边只要浮点舍入或求和顺序有一点不同，校验和立刻分叉。
 *
 * 不预先清零 mc：静态数组本来就是 0，而且乘加完直接覆盖，顺手避开
 * "常量填充循环 → memset"（clang 侧 -nostdlib 没有 libc，见 sieve.c 的注释）。
 *
 * 初始值用整数取模再转 double，两个编译器算出的都是精确整数，起点一致。
 */
#define BENCH_N 120
#define BENCH_ROUNDS 24

static double ma[BENCH_N][BENCH_N];
static double mb[BENCH_N][BENCH_N];
static double mc[BENCH_N][BENCH_N];

int main(void)
{
    int i, j, k;
    unsigned int round;
    unsigned int h = 2166136261u;
    double acc = 0.0;

    for (round = 0; round < BENCH_ROUNDS; round++) {
        for (i = 0; i < BENCH_N; i++)
            for (j = 0; j < BENCH_N; j++) {
                ma[i][j] = (double)((i * 7 + j * 3 + (int)round) % 13) - 6.0;
                mb[i][j] = (double)((i * 5 + j * 11 + (int)round) % 17) - 8.0;
            }
        for (i = 0; i < BENCH_N; i++)
            for (j = 0; j < BENCH_N; j++) {
                double s = 0.0;

                for (k = 0; k < BENCH_N; k++)
                    s += ma[i][k] * mb[k][j];
                mc[i][j] = s;
            }
        for (i = 0; i < BENCH_N; i++) {
            /* 迹的元素都是整数（整数点积），×16 仍是精确的 double，
             * 转 long 不引入舍入差异。 */
            unsigned int d = (unsigned int)(long)(mc[i][i] * 16.0);

            h = (h ^ d) * 16777619u;
            acc += mc[i][i];
        }
    }
    h = (h ^ (unsigned int)(long)(acc * 8.0)) * 16777619u;
    return (int)(h & 0x7fffffffu);
}