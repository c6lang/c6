/* __attribute__((packed)) 必须影响 sizeof / 对齐 / 成员偏移 / 指针步长。
 * 内核里 __packed 展开成 __attribute__((__packed__))：两种拼写都要按紧凑布局。
 * gcc 编本文件退出 0；布局错了就返回非 0（tests/run.sh 按退出码比对）。 */
extern int printf(const char *, ...);

struct __attribute__((packed)) P { char c; int i; };
struct __attribute__((__packed__)) Q { char c; int i; };
struct R { char c; int i; };
struct __attribute__((__packed__)) Alt { int a, b, c; char d, e; };
struct Nest { char x; struct P p; char y; };

static struct P gp;
static struct Q gq;
static struct R gr;
static struct Alt ga;

int main(void)
{
    int bad = 0;

    if (sizeof(struct P) != 5 || __alignof__(struct P) != 1
        || ((char *)&gp.i - (char *)&gp) != 1
        || (char *)(&gp + 1) - (char *)&gp != 5) {
        printf("P: size=%d align=%d off=%d step=%d\n", (int)sizeof(struct P),
               (int)__alignof__(struct P), (int)((char *)&gp.i - (char *)&gp),
               (int)((char *)(&gp + 1) - (char *)&gp));
        bad = 1;
    }
    if (sizeof(struct Q) != 5 || __alignof__(struct Q) != 1
        || ((char *)&gq.i - (char *)&gq) != 1
        || (char *)(&gq + 1) - (char *)&gq != 5) {
        printf("Q: size=%d align=%d off=%d step=%d\n", (int)sizeof(struct Q),
               (int)__alignof__(struct Q), (int)((char *)&gq.i - (char *)&gq),
               (int)((char *)(&gq + 1) - (char *)&gq));
        bad = 1;
    }
    /* 非 packed 对照：自然布局一点不能变 */
    if (sizeof(struct R) != 8 || __alignof__(struct R) != 4
        || ((char *)&gr.i - (char *)&gr) != 4
        || (char *)(&gr + 1) - (char *)&gr != 8) {
        printf("R: size=%d align=%d off=%d step=%d\n", (int)sizeof(struct R),
               (int)__alignof__(struct R), (int)((char *)&gr.i - (char *)&gr),
               (int)((char *)(&gr + 1) - (char *)&gr));
        bad = 1;
    }
    /* 内核 alt_instr 形状：4+4+4+1+1 = 14（自然对齐会算成 16） */
    if (sizeof(struct Alt) != 14 || (char *)(&ga + 1) - (char *)&ga != 14) {
        printf("Alt: size=%d step=%d\n", (int)sizeof(struct Alt),
               (int)((char *)(&ga + 1) - (char *)&ga));
        bad = 1;
    }
    /* packed 作为嵌套成员：内层 compact 的 size/align 要传下去 */
    {
        struct Nest n;

        if ((char *)&n.p - (char *)&n != 1 || (char *)&n.y - (char *)&n != 6
            || sizeof(struct Nest) != 7) {
            printf("Nest: off_p=%d off_y=%d size=%d\n",
                   (int)((char *)&n.p - (char *)&n),
                   (int)((char *)&n.y - (char *)&n), (int)sizeof(struct Nest));
            bad = 1;
        }
    }
    return bad;
}
