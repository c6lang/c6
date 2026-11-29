/* host tool 头文件兼容性：stdio.h 要有 ssize_t，stdbool.h 的 true/false
 * 不能被 UAPI linux/stddef.h 的 guard 误抑制。b39aeb7 / e74f60a 修复。
 *
 * 这条**没有 gcc oracle**：run.sh 用 -std=c99 编 gcc，而 glibc 在 c99 严格
 * 模式下不把 ssize_t 暴露给 stdio.h（会报 unknown type name），gcc 版根本
 * 编不出来。用例要钉的恰恰是 c6c 自己的行为，所以走文件头的 expect 兜底。 */
/* expect: 0 */
#include <stdio.h>
#include <stdbool.h>
static ssize_t f(long n) { return (ssize_t)n; }
int main(void)
{
    bool b = true;
    printf("f=%ld b=%d\n", (long)f(42), b ? 1 : 0);
    return 0;
}
