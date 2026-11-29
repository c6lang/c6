#!/bin/bash
# 数组初始化器的两处尺寸回归：见 docs 586。
# 1) body_capture() 数元素条数时把**括号里的逗号**也当成元素分隔符：
#    `{ __builtin_offsetof(struct S, i), … }` 每条都翻倍，6 条的数组数成 12 条。
#    先按 2 倍预留、解析完再把尾巴收回去，但符号 st_size 停在预留值上——
#    符号表声明的范围比真正留的地大，后面分配的对象落进这段"名义范围"
#    （.data 里数组尾巴压着别人的字符串字面量；objtool/modpost 按 st_size
#    划边界就读到别人的字节）。内核 drivers/firmware/dmi_scan.c、大量
#    ptrace/percpu 表都用这种初始化器。
# 2) 设计符初始化（`{ [255] = 1 }`）本来就走"预留 8 KB 再收尾"的路，
#    收尾时同样只收计数器、不改 st_size——st_size 会停在 8 KB 上。
set -u
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/capcomma.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
fail=0
bad() { fail=$((fail+1)); echo "FAIL: $*"; }

# 取 .o 里某个符号的 (值, 尺寸)，十进制
symv() {   # symv <obj> <name>
    LC_ALL=C readelf -sW "$1" 2>/dev/null | awk -v n="$2" '$8==n{print $2, $3}' |
        while read -r v s; do
            printf "%d %d\n" "$((0x$v))" "$s"
        done
}

# 1) 括号里的逗号不算元素分隔符：2 条 unsigned int 就是 8 字节
cat > "$T/a.c" <<'C'
struct S { char c; int i; long l; };
static const unsigned int ofs[] = {
    __builtin_offsetof(struct S, i),
    __builtin_offsetof(struct S, l),
};
static unsigned int after;
int h(void) { return (int)ofs[0] + (int)after; }
C
"$C6C" -c "$T/a.c" -o "$T/a.o" >/dev/null 2>&1 || bad "c6c -c a"
set -- $(symv "$T/a.o" ofs);   aoff=${1:-0}; asz=${2:-0}
set -- $(symv "$T/a.o" after); boff=${1:-0}; bsz=${2:-0}
[ -n "${asz:-}" ] || bad "a.o 里没有 ofs"
[ "${asz:-0}" -eq 8 ] || bad "ofs 的 st_size=$asz（期望 8：2 条 unsigned int）"
[ "${boff:-0}" -ge "$(( ${aoff:-0} + ${asz:-0} ))" ] ||
    bad "after(0x$(printf %x "${boff:-0}")) 落在 ofs 的名义范围里"

# 2) 设计符预留 8 KB 的收尾：st_size 必须跟着缩到实际长度
cat > "$T/b.c" <<'C'
static const unsigned int big[] = { [255] = 1u, [3] = 2u };
static unsigned int tail;
int g(void) { return (int)big[3] + (int)tail; }
C
"$C6C" -c "$T/b.c" -o "$T/b.o" >/dev/null 2>&1 || bad "c6c -c b"
set -- $(symv "$T/b.o" big);   coff=${1:-0}; csz=${2:-0}
set -- $(symv "$T/b.o" tail);  doff=${1:-0}; dsz=${2:-0}
[ -n "${csz:-}" ] || bad "b.o 里没有 big"
[ "${csz:-0}" -eq 1024 ] || bad "big 的 st_size=$csz（期望 1024：256 条 unsigned int）"
[ "${doff:-0}" -ge "$(( ${coff:-0} + ${csz:-0} ))" ] ||
    bad "tail(0x$(printf %x "${doff:-0}")) 落在 big 的名义范围里"

exit "$fail"
