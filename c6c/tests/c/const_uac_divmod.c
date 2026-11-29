/* 无符号除法/取模按公共类型宽度截断两操作数（差分 fuzz）：
 * uint(0xffffffff) % int(-100) 应先截断右操作数为 0xffffff9c 得 0x63。 */
#include <stdio.h>
typedef unsigned long ul; typedef unsigned int ui; typedef int si;
static const unsigned char a = (unsigned char)((ui)(0xffffffff) % (si)(-100));
static const unsigned long b = (unsigned long)((si)(-1) / (ui)(0xffffffff));
int main(void)
{
    printf("a=%02x b=%016lx\n", a, b);
    return 0;
}
