/* `default` **在前**、区间 case 在后的 switch：发射器不许因为先见到 default 就
 * 截断后续 case 表（收编自取证夹具 s1d_afterdef；这类「default 后定义」的形状
 * native 支持、文本后端历史上漏发过）。匹配顺序按 C 语义：先 case 后 default。
 * 期望 stdout：`afterdef 99 7`，rc 0。 */
#include <stdio.h>
static int cls(int x)
{
    switch (x) {
        default:
            return 7;
        case 1 ... 5:
            return 99;
    }
}
int main(void)
{
    int a = cls(3);
    int b = cls(6);
    printf("afterdef %d %d\n", a, b);
    return (a == 99 && b == 7) ? 0 : 1;
}
