/* x86 build_mmio_read 的 `movl %1,%0` + 纯 "=r" 输出 + "m" 内存输入。
 * 以前通用 "=r" 拒绝丢整段 asm → readl() 恒返回 0 → IOAPIC 版本读回 0
 * → version 0/GSI 0-0 → IRQ0 挂错 chip → check_timer 空指针 Oops。 */
#include <stdio.h>
volatile unsigned int g = 0x1234;
unsigned int f(volatile unsigned int *p){
  unsigned int r;
  __asm__ __volatile__("movl %1,%0":"=r"(r):"m"(*p));
  return r;
}
int main(void){ printf("f=%x\n", f(&g)); return 0; }
