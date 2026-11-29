#!/bin/bash
# c6c -T（链接脚本）测试：和 ld -T 比"段地址/大小、全局符号地址"。
# 现在只覆盖脚本子集；不通过就当红测试留着。
set -u
cd "$(dirname "$0")/.." || exit 1
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/ldt.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $*"; }

cat > "$T/x.c" <<'C'
int gv = 42;
const char *msg = "hello";
int arr[4] = {1,2,3,4};
int f(int x){ return x + gv; }
C
cat > "$T/y.c" <<'C'
extern int f(int);
extern int gv;
extern int arr[4];
static int sv = 7;
int g(int x){ return f(x) + sv + arr[0]; }
int zero;
C
cat > "$T/t.lds" <<'L'
ENTRY(f)
SECTIONS
{
  . = 0x400000;
  .text : { *(.text) *(.text.*) }
  . = ALIGN(0x1000);
  .rodata : { *(.rodata) *(.rodata.*) }
  . = ALIGN(0x1000);
  .data : { *(.data) *(.data.*) }
  . = ALIGN(0x1000);
  .bss : { *(.bss) *(COMMON) }
  _end = .;
}
L
"$C6C" -c "$T/x.c" -o "$T/x.o" || bad "c6c -c x"
"$C6C" -c "$T/y.c" -o "$T/y.o" || bad "c6c -c y"

# 1) 段（名, 地址, 大小）必须和 ld -T 一致（空段 ld 会丢，跳过）
"$C6C" -T "$T/t.lds" -o "$T/a.out" "$T/x.o" "$T/y.o" 2>/dev/null || bad "c6c -T 失败"
ld -T "$T/t.lds" -o "$T/b.out" "$T/x.o" "$T/y.o" 2>/dev/null || bad "ld -T 失败"
secs() { LC_ALL=C readelf -SW "$1" | sed -n 's/^ *\[ *[0-9]*\] \([^ ]*\) [^ ]* \([0-9a-f]*\) [0-9a-f]* \([0-9a-f]*\) .*$/'"'"'\1 \2 \3'"'"'/p' | grep -vE '^(\.symtab|\.strtab|\.shstrtab|) ' | sort; }
missing=0
while read -r nm addr size; do
    [ -z "$nm" ] && continue
    got=$(secs "$T/a.out" | awk -v n="$nm" '$1==n{print $2, $3}')
    [ "$got" = "$addr $size" ] || { bad "段 $nm：ld=$addr/$size c6c=${got:-无}"; missing=1; }
done < <(secs "$T/b.out")
[ "$missing" = 0 ] && ok

# 2) 全局符号地址一致
gsyms() { LC_ALL=C readelf -sW "$1" | awk '$4=="FUNC"||$4=="OBJECT"{print $8, $2}' | grep -v '^$' | sort; }
if diff <(gsyms "$T/b.out") <(gsyms "$T/a.out") > "$T/sym.diff"; then ok
else bad "全局符号地址不同：$(head -3 "$T/sym.diff" | tr '\n' ' ')"; fi

# 3) 脚本符号（_end）地址一致
e1=$(LC_ALL=C readelf -sW "$T/b.out" | awk '$8=="_end"{print $2}')
e2=$(LC_ALL=C readelf -sW "$T/a.out" | awk '$8=="_end"{print $2}')
[ -n "$e1" ] && [ "$e1" = "$e2" ] && ok || bad "_end 不同：ld=$e1 c6c=$e2"

# 8) 链接脚本**自定义符号**要能在段体表达式里用（docs 533）
#    内核 ORC_UNWIND_TABLE：
#      text_size = _etext - _stext;
#      .orc_lookup : { orc_lookup = .; . += (((text_size+255)/256)+1)*4; ... }
#    以前顶层赋值一律延迟到放置结束，算段尺寸时 text_size 还是 0，
#    .orc_lookup 只发 4 字节（该 310736），.bss 整体前移，KASLR 一开就三重故障。
cat > "$T/orc.lds" <<'L'
SECTIONS
{
  . = 0xffffffff81000000;
  .text : { _stext = .; *(.text) _etext = .; }
  text_size = _etext - _stext;
  . = ALIGN(4);
  .orc_lookup : { orc_lookup = .; . += (((text_size + 256 - 1) / 256) + 1) * 4; orc_lookup_end = .; }
  .data : { *(.data) }
}
L
cat > "$T/orc.c" <<'C'
int a = 1;
C
"$C6C" -c "$T/orc.c" -o "$T/orc.o" || bad "c6c -c orc"
"$C6C" -T "$T/orc.lds" -o "$T/orc_c.out" "$T/orc.o" 2>/dev/null || bad "c6c -T orc"
ld -T "$T/orc.lds" -o "$T/orc_l.out" "$T/orc.o" 2>/dev/null || bad "ld -T orc"
sz8() { LC_ALL=C readelf -SW "$1" 2>/dev/null | awk '$2 == ".orc_lookup" {print $6}'; }
if [ "$(sz8 "$T/orc_c.out")" != "$(sz8 "$T/orc_l.out")" ]; then
    bad "脚本符号定尺寸：c6c=$(sz8 "$T/orc_c.out") ld=$(sz8 "$T/orc_l.out")"
else
    ok
fi

# 两参数 ALIGN(expr, align)：只认一参时 `,0x200` 被静默吞掉，表达式退化成
# align_up(DOT, DOT+4)，地址直接翻倍（解压器 .data 曾因此涨到 72 MB）。
cat > "$T/align2.lds" <<'L'
SECTIONS
{
  . = 0x4477000;
  .data : ALIGN(0x1000) { _data = .; *(.data) . = ALIGN(. + 4, 0x200); _edata = .; }
  .bss : { *(.bss) }
}
L
cat > "$T/align2.c" <<'C'
int a = 1;
C
"$C6C" -c "$T/align2.c" -o "$T/align2.o" || bad "c6c -c align2"
"$C6C" -T "$T/align2.lds" -o "$T/align2_c.out" "$T/align2.o" 2>/dev/null || bad "c6c -T align2"
ld -T "$T/align2.lds" -o "$T/align2_l.out" "$T/align2.o" 2>/dev/null || bad "ld -T align2"
sza() { LC_ALL=C readelf -SW "$1" 2>/dev/null | awk -v s="$2" '$2 == s {print $4, $6}'; }
if [ "$(sza "$T/align2_c.out" .bss)" != "$(sza "$T/align2_l.out" .bss)" ]; then
    bad "两参数 ALIGN：c6c=$(sza "$T/align2_c.out" .bss) ld=$(sza "$T/align2_l.out" .bss)"
else
    ok
fi


# 脚本符号 vs "伪桩"弱定义：C6C_KERNEL_DCE=1 时，未定义外部引用在 .o 里
# 被发成 .text 里的 WEAK 桩（obj.c6 的 pseudo）。同名脚本符号
# （const_current_task = current_task 这种）才是真地址；链接器必须让脚本
# 定义盖过伪桩，否则 get_current() 从代码段读 task 指针 → #GP（docs 583）。
cat > "$T/wsym.c" <<'C'
extern char script_sym[];
char *get_sym(void) { return script_sym; }
C
cat > "$T/wsym.lds" <<'L'
SECTIONS
{
  . = 0x400000;
  .text : { *(.text) }
  script_sym = 0x123400;
}
L
C6C_KERNEL_DCE=1 "$C6C" -ffreestanding-kernel -O2 -c "$T/wsym.c" -o "$T/wsym.o" \
    || bad "c6c -c wsym"
if ! LC_ALL=C readelf -sW "$T/wsym.o" 2>/dev/null | grep -q 'WEAK.*script_sym'; then
    bad "伪桩用例没生成 WEAK script_sym（前提失效，检查 obj.c6 pseudo 逻辑）"
else
    "$C6C" -T "$T/wsym.lds" -o "$T/wsym.out" "$T/wsym.o" 2>/dev/null || bad "c6c -T wsym"
    if LC_ALL=C objdump -d "$T/wsym.out" 2>/dev/null | grep 'lea' | grep -q '123400'; then
        ok
    else
        bad "脚本符号被伪桩遮住：$(LC_ALL=C objdump -d "$T/wsym.out" 2>/dev/null | grep -m1 'lea' | sed 's/.*# //')"
    fi
fi

echo "ldt: $pass 通过 / $fail 失败"
[ "$fail" = 0 ]
