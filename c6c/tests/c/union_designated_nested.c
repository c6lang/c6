/* union 非首成员的设计符嵌套花括号初始化：123d67c 修复。
 * union{short;char[2]} 的 .c={0x01,0x02} 必须得 0x0201（小端）。 */
#include <stdio.h>
static const union { short s; char c[2]; } u1 = { .c = {0x01, 0x02} };
static const union { short s; char c[2]; } u2 = { .c[0] = 0x01, .c[1] = 0x02 };
static union { short s; char c[2]; } u3 = { .c = {0x01, 0x02} };
int main(void)
{
    printf("u1=%04x u2=%04x u3=%04x\n", (unsigned)u1.s, (unsigned)u2.s, (unsigned)u3.s);
    return 0;
}
