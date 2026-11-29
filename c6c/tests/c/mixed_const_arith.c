/* 混合类型常量算术的整型提升与回绕：差分 fuzz 找到。
 * char(-100)-uint(-100) 必须在 int/uint 的 32 位宽度上算得 0，
 * 不能按 64 位得 0xffffffff00000000。 */
#include <stdio.h>
typedef unsigned long ul; typedef long sl; typedef unsigned int ui;
static const sl a = (sl)((char)(-100) - (unsigned int)(-100));
static const sl b = (sl)((short)(0) - (unsigned int)(0xfffffffffffffffful));
static const ul c = (ul)(3ul << 2);
int main(void)
{
    printf("a=%016lx b=%016lx c=%016lx\n", (ul)a, (ul)b, c);
    return 0;
}
