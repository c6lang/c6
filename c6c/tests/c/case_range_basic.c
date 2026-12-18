/* GNU 区间 case（`case lo ... hi:`）进文本后端普查：旧语料一份这个形状都没有
 * （收编自 $TMPDIR/covaudit 取证夹具 s1a_range）。新后端必须把区间**展开成连续
 * case 标号**（产物要能在 `cc -std=c99 -O2 -pedantic` 下成立）；命中区间内/外
 * 边界值逐一核对。期望 stdout：`range 100 100 100 0 0 100`，rc 0。 */
#include <stdio.h>
static int cls(int x)
{
    switch (x) {
        case 1 ... 5:
            return 100;
        default:
            return 0;
    }
}
int main(void)
{
    int a = cls(1);
    int b = cls(3);
    int c = cls(5);
    int d = cls(6);
    int e = cls(0);
    int f = cls(2);
    printf("range %d %d %d %d %d %d\n", a, b, c, d, e, f);
    return (a == 100 && b == 100 && c == 100 && d == 0 && e == 0 && f == 100) ? 0 : 1;
}
