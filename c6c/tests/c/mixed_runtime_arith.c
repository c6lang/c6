/* 运行时混合符号算术：int(-128) % uint(127) 必须按公共类型 uint 算得 15。
 * 差分 fuzz 找到——gen_bin2 整数路径没把操作数转换到公共类型。 */
#include <stdio.h>
typedef unsigned long ul;
static volatile int si = -128;
static volatile unsigned int ui = 127;
int main(void)
{
    int a = si;
    unsigned int b = ui;
    unsigned int m = a % b;
    unsigned int d = a / b;
    printf("m=%lx d=%lx\n", (ul)m, (ul)d);
    return 0;
}
