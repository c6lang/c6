/* 字符串字面量全局初始化器尊重 __attribute__((aligned(N)))：63af1f5 修复。
 * 对齐的实际验证在 obj-check.sh（.data sh_addralign）；这里验语义值不受影响。 */
#include <stdio.h>
static const char s[] __attribute__((aligned(64))) = "hello";
static const int arr[4] __attribute__((aligned(32))) = {1,2,3,4};
static const struct { char c; int x; } __attribute__((packed, aligned(8))) gs = {'a', 0x12345678};
int main(void)
{
    printf("s=%s v=%d%d%d%d gs=%c%x size=%zu\n", s,
           arr[0], arr[1], arr[2], arr[3], gs.c, gs.x, sizeof(gs));
    return 0;
}
