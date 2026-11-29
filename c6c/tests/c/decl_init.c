/* c6 语言要求声明即初始化（f178c20 修的 selfhost 源里 5 处）。
 * 各种声明符都带显式初值：指针、循环变量、结构体字段计数。 */
#include <stdio.h>
struct item { int v; };
int main(void)
{
    struct item *p = NULL;
    int j = 0, part = 0;
    struct item arr[3] = {{1},{2},{3}};
    p = &arr[0];
    for (j = 0; j < 3; j++) part += arr[j].v;
    printf("p=%d j=%d part=%d\n", p->v, j, part);
    return 0;
}
