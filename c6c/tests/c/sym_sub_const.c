/* expect: 42 */
/* `全局符号 +- 链接期常量` 要把常量折进重定位 addend（内核 head64 的
 * `_text - __START_KERNEL_map` 就靠这条），而不是发一条运行时减法。
 * 折叠值必须和"先取地址再减"的运行时结果逐位相同。 */
char sym_sub_anchor[4] = {1, 2, 3, 4};

int main(void)
{
    unsigned long folded = (unsigned long)(sym_sub_anchor - 0x1000UL);
    unsigned long direct = (unsigned long)sym_sub_anchor - 0x1000UL;

    return folded == direct ? 42 : 1;
}
