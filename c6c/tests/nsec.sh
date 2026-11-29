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

[ "$fail" = 0 ] && echo "nsec: 通过"
exit "$fail"
