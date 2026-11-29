/* 常量移位计数 >= 类型宽度：C 语义左移/逻辑右移都得 0，
 * 不能按 x86 的 6 位截断计数（a 曾被折成 <<63）。差分 fuzz 找到。 */
#include <stdio.h>
typedef unsigned long ul;
static const ul a = 7ul << 0xfffffffful;
static const ul b = 1ul << 64;
static const ul c = 1ul << 63;
static const ul d = 1ul >> 64;
static const ul e = 0xfffffffffffffffful >> 8;
int main(void)
{
    printf("a=%016lx b=%016lx c=%016lx d=%016lx e=%016lx\n", a,b,c,d,e);
    return 0;
}
