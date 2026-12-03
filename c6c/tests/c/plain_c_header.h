/* 纯 C 头的回归用例（配 plain_c_header.c）。
 *
 * 历史 bug：c6c 给每个 TU 都挂自带运行时 rt.c6，而 rt.c6 会 include c6c 自带
 * 的 <stdio.h> 等头。旧实现用全局 C6_TU_SEEN——"见过 .c6"之后，同一进程里
 * 后面所有 .h 都按 c6 查。于是纯 .c 里 include 的头只要有一个未初始化的
 * 局部变量，就报
 *     variable 'x' must be initialized
 * 可 C 里这是合法的（未初始化只是值不确定）。c6c 自己的运行时和自带头把
 * 用户的纯 C TU 带成了 c6，属于"身份串台"。
 *
 * 这里放两种 C 合法、c6 会拒绝的写法：函数里的未初始化局部变量、文件作用域
 * 的暂定定义（tentative definition）。头必须按 C 的规矩解析，编得过。
 */

int plain_c_tentative;          /* 文件作用域暂定定义：C 里合法，c6 要求写初值 */

static int plain_c_helper(void)
{
    int x;                      /* 纯 C：允许不初始化，先写后读 */

    x = 41;
    return x + plain_c_tentative;
}
