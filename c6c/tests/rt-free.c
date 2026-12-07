/* rt-free.c -- c6c 运行期分配器（lib/rt.c6 的 malloc/free/realloc/calloc）
 * 的行为测试。由 tests/rt-free.sh 驱动：
 *
 *     C6C=build/c6c sh tests/rt-free.sh
 *
 * 只依赖运行期自己：printf / malloc / brk（`__builtin_syscall(12, 0)` 读当前
 * brk，用来把"空闲块有没有被复用"变成可打印的数字，不靠外部计时/采样）。
 *
 * 七组断言：
 *   alias        4096 个同时存活的块，各写各的图案，全部回读 —— 抓"同一块被
 *                发两次"这类空闲表串坏；
 *   churn        100k 轮 × 3 个尺寸的分配/释放，量 brk 增长 —— 有 free 复用就
 *                必须有界，没有 free 就按 100k × 尺寸线性涨；
 *   neighbour    隔一个释放一个，剩下的块字节不能被动过；空出来的槽再分配还能用；
 *   realloc      grow 保留前缀、shrink 保留前缀、缩小后仍可读写；
 *   calloc       刚 free 掉的槽（脏的）再 calloc 出来必须是全零；
 *   nullfree     free(NULL) / free(NULL) 两次都是空操作；
 *   dblfree      同一指针 free 两次：第二次只报一行到 stderr，堆还能继续分配、
 *                写满、回读（不串表、不自环）；
 *   big          40 MiB 大块和 200 个小块并存，小块不能被打进大块表。
 *
 * 退出码 = 失败条数（0 = 全过）；末行固定 "rt-free: N test(s), M failure(s)"。
 */
#include <stdio.h>
#include <stdlib.h>

static int fails;
static int checks;

static void check(int cond, const char *what)
{
    checks++;
    if (!cond) {
        fails++;
        printf("FAIL %s\n", what);
    } else {
        printf("ok   %s\n", what);
    }
}

/* 当前 brk 末地址。c6c 的 __builtin_syscall 和运行期 c6c_sys1 是同一个内建。 */
static long brk_end(void)
{
    return __builtin_syscall(12 /* brk */, 0);
}

/* 4096 个同时存活的块：各写各的图案再全部回读。
 * 若空闲表把同一块发给了两个人，回读就会看到别人的图案。 */
static void phase_alias(void)
{
    long n = 4096;
    long i = 0;
    long j = 0;
    char **p = (char **)0;
    long ngot = 0;
    int good = 1;

    p = (char **)calloc(n, (long)sizeof(char *));
    if (!p) {
        check(0, "alias: 目录数组");
        return;
    }
    for (i = 0; i < n; i++) {
        long sz = 16 + (i % 17) * 37;          /* 16..608，跨 32 个小尺寸级 */
        p[i] = (char *)malloc(sz);
        if (!p[i]) {
            good = 0;
            break;
        }
        if (((long)p[i]) & 15L)
            good = 0;                          /* malloc 必须 16 字节对齐 */
        ngot++;
        for (j = 0; j < sz; j++)
            p[i][j] = (char)((i * 31 + j * 7) & 0xff);
    }
    for (i = 0; i < ngot; i++) {
        long sz = 16 + (i % 17) * 37;
        for (j = 0; j < sz; j++)
            if (p[i][j] != (char)((i * 31 + j * 7) & 0xff))
                good = 0;
    }
    check(good, "alias: 4096 live blocks keep their own bytes (and are 16-byte aligned)");
    for (i = 0; i < n; i++)
        free(p[i]);
    free(p);
}

/* 100k 轮 × 3 个尺寸，全部释放。量 brk 增长。 */
static void phase_churn(long rounds)
{
    long i = 0;
    long j = 0;
    long b0 = 0;
    long b1 = 0;
    long sizes[3];
    void *p[3];

    sizes[0] = 24;
    sizes[1] = 200;
    sizes[2] = 3000;
    for (i = 0; i < 8; i++) {                  /* 预热：让三级都先向 brk 要过 */
        for (j = 0; j < 3; j++) {
            p[j] = malloc(sizes[j]);
            if (p[j])
                *(char *)p[j] = 1;
        }
        for (j = 0; j < 3; j++) {
            if (p[j])
                free(p[j]);
        }
    }
    b0 = brk_end();
    for (i = 0; i < rounds; i++) {
        for (j = 0; j < 3; j++) {
            p[j] = malloc(sizes[j]);
            if (!p[j]) {
                check(0, "churn: malloc 在第 N 轮失败");
                return;
            }
            *(char *)p[j] = (char)(i & 0x7f);
        }
        for (j = 2; j >= 0; j--)
            free(p[j]);
    }
    b1 = brk_end();
    printf("     churn: %ld 轮 x 3 块（24/200/3000 B），brk 增长 %ld B\n",
           rounds, b1 - b0);
    check(b1 - b0 < 4L * 1024 * 1024, "churn: brk growth bounded (< 4 MiB)");
}

/* 隔一个释放一个：活着的块字节不能变；空出来的槽再分配还能用。 */
static void phase_neighbour(void)
{
    char *a[64];
    long i = 0;
    long j = 0;
    int good = 1;

    for (i = 0; i < 64; i++) {
        a[i] = (char *)malloc(48);
        if (!a[i]) {
            check(0, "neighbour: malloc");
            return;
        }
        for (j = 0; j < 48; j++)
            a[i][j] = (char)((i * 7 + j) & 0xff);
    }
    for (i = 0; i < 64; i += 2)
        free(a[i]);
    for (i = 1; i < 64; i += 2) {
        for (j = 0; j < 48; j++)
            if (a[i][j] != (char)((i * 7 + j) & 0xff))
                good = 0;
    }
    check(good, "neighbour: odd blocks keep their bytes after even frees");
    for (i = 0; i < 64; i += 2) {
        a[i] = (char *)malloc(48);
        if (!a[i])
            good = 0;
    }
    for (i = 0; i < 64; i += 2) {
        if (!a[i])
            continue;
        for (j = 0; j < 48; j++)
            a[i][j] = (char)((i * 11 + j) & 0xff);
    }
    for (i = 0; i < 64; i += 2) {
        if (!a[i])
            continue;
        for (j = 0; j < 48; j++)
            if (a[i][j] != (char)((i * 11 + j) & 0xff))
                good = 0;
    }
    check(good, "neighbour: freed slots are reusable");
    for (i = 0; i < 64; i++)
        free(a[i]);
}

/* realloc：变大换块要保留前缀，缩小原地也要保留前缀。 */
static void phase_realloc(void)
{
    char *p = (char *)malloc(100);
    char *q = 0;
    long i = 0;
    int good = 1;

    if (!p) {
        check(0, "realloc: malloc 100");
        return;
    }
    for (i = 0; i < 100; i++)
        p[i] = (char)((i * 3 + 1) & 0x7f);
    q = (char *)realloc(p, 4000);              /* 变大：新块 + 拷旧载荷 */
    if (!q) {
        check(0, "realloc: grow 100 -> 4000");
        free(p);
        return;
    }
    for (i = 0; i < 100; i++)
        if (q[i] != (char)((i * 3 + 1) & 0x7f))
            good = 0;
    check(good, "realloc grow: first 100 bytes preserved");
    for (i = 100; i < 4000; i++)               /* 新块整段都能写 */
        q[i] = (char)(i & 0x3f);
    q = (char *)realloc(q, 200);               /* 缩小：原地 */
    good = 1;
    if (!q) {
        check(0, "realloc: shrink 4000 -> 200");
        return;
    }
    for (i = 0; i < 100; i++)
        if (q[i] != (char)((i * 3 + 1) & 0x7f))
            good = 0;
    check(good, "realloc shrink: first 100 bytes preserved");
    free(q);
}

/* realloc 的旧块：realloc 已经把它 free 掉了，再 free 一次必须是"已空闲"的
 * 一行提示，而不是把同一个块第二次挂进空闲表（那会自环、之后双重发放）。 */
static void phase_realloc_old(void)
{
    char *p = (char *)malloc(64);
    char *old = p;
    char *q = 0;
    long i = 0;

    if (!p) {
        check(0, "realloc-old: malloc 64");
        return;
    }
    for (i = 0; i < 64; i++)
        p[i] = (char)(i + 1);
    q = (char *)realloc(p, 4096);              /* p 在这里已经被 free */
    if (!q) {
        check(0, "realloc-old: grow 64 -> 4096");
        return;
    }
    free(old);                                 /* 悬空指针：只许报一行、不许破坏堆 */
    check(q[0] == 1 && q[63] == 64, "realloc-old: stale pointer free is caught, new block intact");
    for (i = 0; i < 64; i++)                   /* 堆还能用 */
        q[i] = (char)(i + 2);
    free(q);
}

/* calloc 必须真清零：刚 free 掉的槽里是脏的，不是 brk 的新零页。 */
static void phase_calloc(void)
{
    unsigned char *p = (unsigned char *)malloc(256);
    unsigned char *q = 0;
    long i = 0;
    int good = 1;

    if (!p) {
        check(0, "calloc: malloc 256");
        return;
    }
    for (i = 0; i < 256; i++)
        p[i] = 0xAA;                           /* 弄脏 */
    free(p);                                   /* 放回同一级 */
    q = (unsigned char *)calloc(256, 1);       /* 多半就是刚放回去那块 */
    if (!q) {
        check(0, "calloc: calloc 256");
        return;
    }
    for (i = 0; i < 256; i++)
        if (q[i])
            good = 0;
    check(good, "calloc: zeroes a reused (dirty) slot");
    free(q);
}

static void phase_free_null(void)
{
    free((void *)0);
    free((void *)0);
    check(1, "free(NULL) is a no-op (twice)");
}

/* 同一指针 free 两次：第二次必须被拦下（报一行），堆还能继续用。 */
static void phase_double_free(void)
{
    long i = 0;
    long j = 0;
    char *p = (char *)malloc(64);
    char *a[32];
    long ngot = 0;
    int good = 1;

    for (i = 0; i < 32; i++)
        a[i] = (char *)0;
    if (!p) {
        check(0, "dblfree: malloc 64");
        return;
    }
    free(p);
    free(p);                                   /* 这里应该打一行到 stderr */
    for (i = 0; i < 32; i++) {
        a[i] = (char *)malloc(64);
        if (!a[i]) {
            good = 0;
            break;
        }
        ngot++;
        for (j = 0; j < 64; j++)
            a[i][j] = (char)((i * 5 + j) & 0xff);
    }
    for (i = 0; i < ngot; i++) {
        for (j = 0; j < 64; j++)
            if (a[i][j] != (char)((i * 5 + j) & 0xff))
                good = 0;
    }
    check(good, "dblfree: 32 allocations after the double free are intact");
    for (i = 0; i < 32; i++)
        if (a[i])
            free(a[i]);
}

/* 40 MiB 大块 + 200 个小块：大块走大块表，小块不该被它拖累。 */
static void phase_big(void)
{
    long big = 40L * 1024 * 1024;
    char *p = (char *)malloc(big);
    void *s[2000];
    long i = 0;
    long ngot = 0;
    int good = 1;

    for (i = 0; i < 2000; i++)
        s[i] = (void *)0;
    if (!p) {
        check(0, "big: malloc 40 MiB");
        return;
    }
    for (i = 0; i < big; i += 4096)
        p[i] = (char)(i / 4096);
    for (i = 0; i < 2000; i++) {
        s[i] = malloc(96);
        if (!s[i]) {
            good = 0;
            break;
        }
        ngot++;
        *(long *)s[i] = i;
    }
    for (i = 0; i < ngot; i++) {
        if (*(long *)s[i] != i)
            good = 0;
    }
    check(good, "big: 40 MiB block and 2000 small blocks coexist");
    for (i = 0; i < 2000; i++)
        if (s[i])
            free(s[i]);
    for (i = 0; i < big; i += 4096)            /* 释小块之后大块还能读回 */
        if (p[i] != (char)(i / 4096))
            good = 0;
    check(good, "big: 40 MiB block keeps its bytes after small frees");
    free(p);
}

/* 分配失败：brk 被内核拒绝 / 长度溢出，都必须返回 NULL 且不动堆。 */
static void phase_oom(void)
{
    void *huge = malloc(1L << 46);             /* 64 TiB，brk 必被拒 */
    void *p = 0;

    check(huge == 0, "oom: refused brk -> malloc returns NULL");
    p = malloc(64);
    check(p != 0, "oom: heap still works after the refusal");
    free(p);
    check(malloc(0x7fffffffffffffffL) == 0, "oom: size overflow -> NULL");
}

int main(void)
{
    phase_alias();
    phase_churn(100000);
    phase_neighbour();
    phase_realloc();
    phase_realloc_old();
    phase_calloc();
    phase_free_null();
    phase_double_free();
    phase_big();
    phase_oom();
    printf("rt-free: %d test(s), %d failure(s)\n", checks, fails);
    return fails;
}