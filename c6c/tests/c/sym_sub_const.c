/* expect: 42 */
/* `全局符号 +- 链接期常量` 要把常量折进重定位 addend（内核 head64 的
 * `_text - __START_KERNEL_map` 就靠这条），而不是发一条运行时减法。
 * 折叠值必须和"先取地址再减"的运行时结果逐位相同。
 *
 * 连写的常量要**累加**：`sym + a + b` 会被前端拆成两次折叠，第一次折出的
 * `sym + a` 本身就是一条带 addend 的地址，第二次若只认符号 id、不看旧
 * addend，a 就被丢掉（std-disk 的 `buf + 512 + 12` 变成 `buf + 12`）。 */
char sym_sub_anchor[4] = {1, 2, 3, 4};

int main(void)
{
    unsigned long folded = (unsigned long)(sym_sub_anchor - 0x1000UL);
    unsigned long direct = (unsigned long)sym_sub_anchor - 0x1000UL;
    unsigned long chain = (unsigned long)(sym_sub_anchor + 3 + 5);
    unsigned long chained = (unsigned long)sym_sub_anchor + 3 + 5;
    unsigned long csub = (unsigned long)(sym_sub_anchor + 0x10 - 0x4 + 0x2);
    unsigned long csubd = (unsigned long)sym_sub_anchor + 0x10 - 0x4 + 0x2;

    if (folded != direct || chain != chained || csub != csubd)
        return 1;
    return 42;
}
