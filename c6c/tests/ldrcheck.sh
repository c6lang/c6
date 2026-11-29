#!/bin/bash
# c6c -r（部分链接）测试：多个 .o 拼成 ET_REL，再链接运行。
# 对照 ld -r：段名/大小、重定位条数；最后 cc 链接两边的结果都跑一遍。
set -u
cd "$(dirname "$0")/.." || exit 1
C6C=${C6C:-./build/c6c}
[ -x "$C6C" ] || { echo "缺 $C6C"; exit 1; }
T=$(mktemp -d /tmp/ldrcheck.XXXXXX) || exit 1
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()   { pass=$((pass+1)); }
bad()  { fail=$((fail+1)); echo "FAIL: $*"; }

mkdir -p "$T/src"
cat > "$T/src/a.c" <<'C'
int gv = 42;
extern int foo(int);
int amain(void) { return foo(gv) == 49 ? 0 : 1; }
C
cat > "$T/src/b.c" <<'C'
extern int gv;
int foo(int x) { return x + 7; }
C
cat > "$T/src/c.c" <<'C'
static const char msg[] = "hello";
static int counter;
int getcounter(void) { return counter; }
void bump(void) { counter++; }
const char *getmsg(void) { return msg; }
C
cat > "$T/src/main.c" <<'C'
#include <stdio.h>
extern int amain(void); extern void bump(void);
extern int getcounter(void); extern const char *getmsg(void);
int main(void) { bump(); bump();
  printf("amain=%d counter=%d msg=%s\n", amain(), getcounter(), getmsg());
  return (getcounter() == 2 && getmsg()[0] == 'h' && amain() == 0) ? 0 : 1; }
C
for f in a b c main; do
    gcc -O2 -c "$T/src/$f.c" -o "$T/$f.o" || { bad "gcc -c $f"; exit 1; }
done

# 1) ld -r 里的每个"内容段"都必须在 c6c -r 的产物里、且大小相同
#    （c6c 可以多出段，比如保留 .bss/.note.GNU-stack；.eh_frame/comment 不搬）
"$C6C" -r -o "$T/c6c.o" "$T/a.o" "$T/b.o" "$T/c.o" "$T/main.o" 2>/dev/null \
    || bad "c6c -r 失败"
ld -r -o "$T/ld.o" "$T/a.o" "$T/b.o" "$T/c.o" "$T/main.o" || bad "ld -r 失败"
secs() { LC_ALL=C readelf -SW "$1" | awk '$3 ~ /^\./ {print $3, $7}' \
         | grep -vE '^\.(symtab|strtab|shstrtab|eh_frame|comment|note|rela\.eh_frame) ' \
         | sort; }
missing=0
while read -r nm sz; do
    got=$(secs "$T/c6c.o" | awk -v n="$nm" '$1==n{print $2}')
    [ "$got" = "$sz" ] || { bad "段 $nm 缺失或大小不同：ld=$sz c6c=${got:-无}"; missing=1; }
done < <(secs "$T/ld.o")
[ "$missing" = 0 ] && ok

# 2) 重定位条数一致
nrel() { LC_ALL=C readelf -rW "$1" | grep 'R_X86_64' \
         | grep -vc 'R_X86_64_NONE'; }
# 只数"内容段"里的重定位（.rela.eh_frame 是例外，见上）
nrel2() { LC_ALL=C readelf -SW "$1" >/dev/null; LC_ALL=C readelf -rW "$1" \
         | awk '/^Relocation section/{skip=($3 ~ /eh_frame/)} /R_X86_64/{if(!skip) n++} END{print n+0}'; }
[ "$(nrel2 "$T/ld.o")" = "$(nrel2 "$T/c6c.o")" ] && ok \
    || bad "重定位条数不一致：ld=$(nrel2 "$T/ld.o") c6c=$(nrel2 "$T/c6c.o")"

# 3) 两边都能被 cc 链起来、跑出来的结果一致
gcc -o "$T/run_ld" "$T/ld.o" 2>/dev/null || bad "cc 链接 ld 产物失败"
gcc -o "$T/run_c6c" "$T/c6c.o" 2>/dev/null || bad "cc 链接 c6c 产物失败"
o1=$("$T/run_ld" 2>&1); r1=$?
o2=$("$T/run_c6c" 2>&1); r2=$?
[ "$o1" = "$o2" ] && [ "$r1" = "$r2" ] && ok || bad "运行结果不同：ld=$o1/$r1 c6c=$o2/$r2"

# 4) -r 的输入可以是 thin archive
ar crsT "$T/lib.a" "$T/a.o" "$T/b.o" 2>/dev/null
"$C6C" -r -o "$T/ar.o" --whole-archive "$T/lib.a" "$T/c.o" "$T/main.o" 2>/dev/null \
    && gcc -o "$T/run_ar" "$T/ar.o" 2>/dev/null && "$T/run_ar" >/dev/null && ok \
    || bad "thin archive 输入失败（ar t: $(ar t "$T/lib.a" 2>&1 | tr '\n' ' '); $(ls -la "$T/ar.o" 2>&1)）"

# 5) 同名段按名字归并（不同 flags 也要合到一起）
cat > "$T/x.s" <<'S'
    .section .data.foo,"aw"
    .byte 1,2,3
S
cat > "$T/y.s" <<'S'
    .section .data.foo,"a"
    .byte 4,5
S
gcc -x assembler -c "$T/x.s" -o "$T/x.o"; gcc -x assembler -c "$T/y.s" -o "$T/y.o"
"$C6C" -r -o "$T/xy.o" "$T/x.o" "$T/y.o" 2>/dev/null
[ "$(LC_ALL=C readelf -SW "$T/xy.o" | grep -c '\.data\.foo ')" = 1 ] && ok \
    || bad "同名不同 flags 的段没归到一起"

echo "ldrcheck: $pass 通过 / $fail 失败"
[ "$fail" = 0 ]
