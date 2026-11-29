/* 全局常量折迭的符号性：除/取模按两操作数寻常算术转换后的公共类型，
 * 右移按左操作数类型。4c1d7b0 / 7a7c11f 修的正是这里。 gcc 输出作 oracle。 */
#include <stdio.h>
typedef unsigned long ul;
typedef long sl;
static const ul a = ~0ul / 0xff;          /* 0x0101010101010101 */
static const ul b = 0xff / ~0ul;          /* 0（公共类型 ulong） */
static const ul c = -1 / 0xfffffffful;    /* 1（公共类型 ulong） */
static const ul d = (0xff / ~0ul) >> 8;   /* 右移按左型 ulong */
static const ul e = 0xfffffffffffffffful >> 8; /* 逻辑右移 */
static const sl f = -100l / 7l;           /* 有符号除法 -14 */
static const sl g = -1l >> 8;             /* 算术右移 -1 */
int main(void)
{
    printf("a=%016lx b=%016lx c=%016lx d=%016lx e=%016lx f=%ld g=%ld\n",
           a, b, c, d, e, f, g);
    return 0;
}
