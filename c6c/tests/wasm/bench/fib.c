/* fib：递归整数 Fibonacci（纯调用/分支开销，无 syscall、无 malloc）。
 *
 * 同一份源码同时喂给 c6c（`c6c --target=wasm32 [–nostdlib]`，实测 c6c 认
 * `.c` 扩展名，不需要另抄一份 .c6）和 clang（wasm32 目标）。四个产物必须
 * 返回同一个值——返回值就是校验和。
 *
 * N 写死在源码里：基准口径固定，不为让数字好看而调。fib(36) = 14930352，
 * 掩到 31 位只是为了"返回值 = 非负 int"这个更保守的约定。
 */
#define BENCH_N 36

static int fib(int n)
{
    if (n < 2)
        return n;
    return fib(n - 1) + fib(n - 2);
}

int main(void)
{
    return fib(BENCH_N) & 0x7fffffff;
}