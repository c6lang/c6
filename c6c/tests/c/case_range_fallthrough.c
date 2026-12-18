/* 区间 case 的**跌落**（fallthrough）语义：区间体末尾不 break 必须落进下一个
 * 标签继续执行（收编自取证夹具 s1c_fall）。区间边界同时生成多条标号，跌落的
 * 目标必须是**展开后**的下一条，不能按源码行号找。
 * 期望 stdout：`fall 3 2 -1`（cls(2)=1+2 落进 7...9 体；cls(7)=0+2；cls(4)=-1），rc 0。
 * 记账：新后端产物在 -w -O1 尺子下过；严格口径会报 -Werror=implicit-fallthrough
 * （值不错，是告警记账，同族的显式 fallthrough 注释发射另单）。 */
#include <stdio.h>
static int cls(int x)
{
    int acc = 0;
    switch (x) {
        case 1 ... 3:
            acc += 1;
        case 7 ... 9:
            acc += 2;
            break;
        default:
            acc = -1;
    }
    return acc;
}
int main(void)
{
    int a = cls(2);
    int b = cls(7);
    int c = cls(4);
    printf("fall %d %d %d\n", a, b, c);
    return (a == 3 && b == 2 && c == -1) ? 0 : 1;
}
