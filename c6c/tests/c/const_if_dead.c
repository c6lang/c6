/* expect: 42 */
/* 条件为编译期常量时死分支必须整段丢掉：`if (0)` 里的外部调用不能留下
 * 未定义引用（内核 IS_ENABLED(CONFIG_OFF) → if (0)，-O0 也要成立）。 */
extern int definitely_not_linked(void);

int main(void)
{
    int r = 42;

    if (0)
        r = definitely_not_linked();
    else
        r += 0;
    if (1)
        r += 0;
    else
        r = definitely_not_linked();
    return r;
}
