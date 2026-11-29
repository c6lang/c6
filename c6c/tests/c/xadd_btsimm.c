/* xadd 数字匹配约束 + 立即数形式 bts/btr/btc 回归测试。
 * 内核 arch_atomic64_fetch_add 用 `xaddq %0,%1` + "0" 匹配约束；
 * arch_set_bit 常量位号用 `btsq $N,%0`（0F BA /5）。
 * 以前："0" 匹配约束使整段 xadd asm 被丢（原子加空操作）；
 *       bts 立即数误编码成 /4（bt），只测试不置位 → 位永远设不上。 */
#include <stdio.h>
typedef unsigned long u64;
int main(void){
  volatile u64 m=0x100;
  u64 r1=0x2222, old1;
  __asm__ __volatile__("lock xaddq %0,%1":"=r"(old1),"+m"(m):"0"(r1):"memory");
  u64 exp=old1, newv=0x9999, ret;
  __asm__ __volatile__("lock cmpxchgq %2,%1":"=a"(ret),"+m"(m):"0"(exp),"r"(newv):"memory");
  volatile u64 bits=0;
  __asm__ __volatile__("btsq $3,%0":"+m"(bits)::"memory");
  __asm__ __volatile__("btrq $1,%0":"+m"(bits)::"memory");
  __asm__ __volatile__("btcq $5,%0":"+m"(bits)::"memory");
  printf("m=%lx bits=%lx old=%lx ret=%lx\n",m,bits,old1,ret);
  return 0;
}
