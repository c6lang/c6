/* expect: 42 */
/* 纯 C 的 .c include 一个 C 头：头里的未初始化局部变量/暂定定义必须按 C 的
 * 规矩放行。回归的是一类假诊断：
 *     c6c: plain_c_header.h:22: variable 'x' must be initialized
 * 根因是 c6 身份用全局开关判定，c6c 自己的 rt.c6（及其自带的 <stdio.h>）把
 * 纯 C 的 TU 也带成了 c6。见 plain_c_header.h 的说明。 */
#include "plain_c_header.h"

int main(void)
{
    return plain_c_helper() + 1;    /* 41 + 1 = 42 */
}
