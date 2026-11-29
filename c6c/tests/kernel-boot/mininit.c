/* userspace init with iopl(3) so outb(0xf4) triggers isa-debug-exit -> rc=3 */
static inline long sys_write(long fd, const char *buf, long n) {
    long r; __asm__ volatile("syscall" : "=a"(r) : "a"(1), "D"(fd), "S"(buf), "d"(n) : "rcx","r11","memory"); return r;
}
static inline long sys_iopl(long level) {
    long r; __asm__ volatile("syscall" : "=a"(r) : "a"(172), "D"(level) : "rcx","r11","memory"); return r;
}
static inline void outb(unsigned char v, unsigned short p) {
    __asm__ volatile("outb %%al,%%dx" : : "a"(v), "d"(p));
}
void _start(void) {
    const char m[] = "C6C INIT: userspace reached\n";
    sys_write(1, m, sizeof(m)-1);
    long ir = sys_iopl(3);
    const char m2[] = "C6C IOPL ok\n";
    if (ir == 0) sys_write(1, m2, sizeof(m2)-1);
    outb(1, 0xf4);       /* isa-debug-exit -> rc=3 */
    for(;;) __asm__ volatile("hlt");
}
