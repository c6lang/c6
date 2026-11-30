#!/bin/bash
# 具名段（__attribute__((section(...)))）两块回归：见 docs 584。
# 1) `char s[] = "…"` 的字符串专用早退路径漏登记具名段，`__initconst`
#    字符串落进 .data、.init.rodata 空着；
# 2) C6C_KERNEL_DCE 把具名段里的"没人引用的本地对象"当死数据，丢掉表项
#    里的指针重定位——.init.setup 的 str 变 0，obsolete_checksetup() 读空。
set -u
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/nsec.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
fail=0
bad() { fail=$((fail+1)); echo "FAIL: $*"; }

# 1) 字符串数组必须真的进 .init.rodata
cat > "$T/a.c" <<'C'
static const char s[] __attribute__((section(".init.rodata"))) = "xy";
int f(void) { return s[0]; }
C
"$C6C" -c "$T/a.c" -o "$T/a.o" >/dev/null 2>&1 || bad "c6c -c a"
sec=$(LC_ALL=C readelf -sW "$T/a.o" 2>/dev/null |
      awk '$8=="s"{print $7}')
[ "$sec" = "31" ] || bad "字符串数组没进具名段（节号 $sec，期望 31=.init.rodata）"
secname=$(LC_ALL=C readelf -SW "$T/a.o" 2>/dev/null |
          awk -v n="${sec:-0}" '$1=="["n"]"{print $2}')
[ -z "$secname" ] || [ "$secname" = ".init.rodata" ] || bad "节名 $secname != .init.rodata"

# 2) 具名段表项里的指针重定位不许被 DCE 丢掉
cat > "$T/b.c" <<'C'
struct obs { const char *str; int (*fn)(char *); int early; };
static int sc(char *x) { return x[0]; }
static const char s1[] = "console";
static struct obs e1 __attribute__((used, section(".init.setup")))
    = { .str = s1, .fn = sc, .early = 1 };
C
C6C_KERNEL_DCE=1 "$C6C" -ffreestanding-kernel -O2 -c "$T/b.c" -o "$T/b.o" \
    >/dev/null 2>&1 || bad "c6c -c b"
n=$(LC_ALL=C readelf -rW "$T/b.o" 2>/dev/null | grep -cE '^[0-9a-f]{16}')
[ "$n" -ge 2 ] || bad "具名段表项重定位只有 $n 条（期望 ≥2：str + fn）"
# 具名段的 sh_addralign 必须按段内对象对齐取最大值：恒为 1 的话链接器会把
# 全是 8 字节指针的表摆到奇数地址（docs 585）。
al=$(LC_ALL=C readelf -SW "$T/b.o" 2>/dev/null |
     awk '$2==".init.setup"{print $NF}')
[ "${al:-1}" -ge 8 ] || bad ".init.setup 的 sh_addralign=$al（期望 ≥8）"
# str 字段的初值必须真的非 0（重定位存在即说明它会被链接器填上）

# 3) 内核 initcall 的 PREL32 表项：`.long fn - .` 发的是 R_X86_64_PC32。
#    两个独立的顶层 asm 块写同一个具名段：每块的表项都要有自己的 r_offset，
#    且链接后的值必须是 `fn - 表项地址`（`offset_to_ptr()` 的口径）。
#    以前内联 asm 每块不清 AS_DF_N/AS_SEC_NAMED_OK、具名段重定位不换段内
#    偏移，N 个表项发 N+1 条重定位且全落在 r_offset 0 —— 链接后只有第一格
#    有值，其余留 0，`do_one_initcall()` 跳进全 0 数据 panic。
cat > "$T/ic.c" <<'C'
__asm__ volatile(".section \".initcall4.init\", \"a\"\n"
                 ".long ic_one - .\n"
                 ".previous\n");
__asm__ volatile(".section \".initcall4.init\", \"a\"\n"
                 ".long ic_two - .\n"
                 ".previous\n");
int ic_one(void) { return 1; }
int ic_two(void) { return 2; }
C
"$C6C" -c "$T/ic.c" -o "$T/ic.o" >/dev/null 2>"$T/ic.err" || bad "c6c -c ic"
# 两条重定位：偏移必须分别是 0 和 4，类型 PC32，加数 0。
n=$(LC_ALL=C readelf -rW "$T/ic.o" 2>/dev/null |
    awk '/\.rela\.initcall4\.init/,/^$/' |
    awk '$1=="0000000000000000" || $1=="0000000000000004" {n++} END{print n+0}')
[ "$n" -eq 2 ] || bad "initcall 表项重定位偏移不是 {0,4}（匹配 $n 条）"
# 真链接一次：用链接脚本把具名段首尾钉成 __initcall4_start/end。
cat > "$T/ic.ld" <<'LD'
SECTIONS {
  . = 0x1000;
  .text : { *(.text) }
  .initcall4.init : {
    __initcall4_start = .;
    *(.initcall4.init)
    __initcall4_end = .;
  }
  /DISCARD/ : { *(.note.GNU-stack) }
}
LD
cat > "$T/ic_main.c" <<'C'
typedef int (*initcall_t)(void);
extern initcall_t __initcall4_start[];
extern initcall_t __initcall4_end[];
int ic_main(void) {
    return __initcall4_start[0]() + __initcall4_start[1]() == 3 ? 0 : 1;
}
C
if command -v cc >/dev/null 2>&1 && command -v ld >/dev/null 2>&1; then
    cc -c -fno-pie -o "$T/ic_main.o" "$T/ic_main.c" 2>/dev/null &&
    ld -o "$T/ic" "$T/ic_main.o" "$T/ic.o" -T "$T/ic.ld" 2>/dev/null
    if [ -f "$T/ic" ]; then
        # 不走裸 ELF（没有 crt，无法可靠执行）；直接核对链接后的表项字节：
        # 槽 0 的值 = ic_one_addr - slot0_addr，槽 1 = ic_two_addr - slot1_addr。
        slots=$(LC_ALL=C objdump -s -j .initcall4.init "$T/ic" 2>/dev/null |
                awk '/^ [0-9a-f]/{print substr($2,1,8) substr($3,1,8); exit}')
        slot0=$(printf '%s' "${slots:-}" | cut -c1-8)
        slot1=$(printf '%s' "${slots:-}" | cut -c9-16)
        s0=$(LC_ALL=C nm -n "$T/ic" | awk '$3=="ic_one"{print $1}')
        s1=$(LC_ALL=C nm -n "$T/ic" | awk '$3=="ic_two"{print $1}')
        b0=$(LC_ALL=C nm -n "$T/ic" | awk '$3=="__initcall4_start"{print $1}')
        if [ -z "$s0" ] || [ -z "$s1" ] || [ -z "$b0" ]; then
            bad "链接后找不到 initcall 函数/表起始符号"
        else
            # objdump 的四字节组是内存小端字节序；nm 的地址是数值。
            # PC32 链接值 = S + A - P（A=0）；写成 4 字节再按小端翻转才是槽值。
            be2le() { printf '%s' "$1" | awk '{printf "%s%s%s%s\n", substr($0,7,2),substr($0,5,2),substr($0,3,2),substr($0,1,2)}'; }
            want0=$(be2le "$(printf '%08x' "$(( (0x$s0 - 0x$b0) & 0xffffffff ))")")
            want1=$(be2le "$(printf '%08x' "$(( (0x$s1 - (0x$b0 + 4)) & 0xffffffff ))")")
            if [ "${slot0:-}" != "$want0" ] || [ "${slot1:-}" != "$want1" ]; then
                bad "链接后表项 = ${slot0:-none}/${slot1:-none}，期望 $want0/$want1"
            fi
        fi
    else
        bad "initcall 探针链接失败"
    fi
fi

[ "$fail" = 0 ] && echo "nsec: 通过"
exit "$fail"
