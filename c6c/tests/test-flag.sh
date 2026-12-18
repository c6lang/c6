#!/bin/sh
# -test 的回归：跑 `test "…" { }` 块这条路的行为。
#
# 口径和 tcc 的 native 运行器一致（tests/run-tests.sh 的 1d2 那几条检查）：
#   * -test 下用户 main 不执行，每块一行 PASS/FAIL，收尾一行统计；
#   * -test-filter=子串 只跑描述里含该子串的块；
#   * 以 err 结束的块报 FAIL（带错误消息、走 stderr），进程退出码非 0；
#   * 空块算 PASS；零个块（或被过滤空了）时静默退出 0，和 tcc 一样；
#   * -test -o 只写文件不跑；多文件（多 TU）的块都登记进来；
#   * native 与 --emit-c --single-c 都合成 runner；public AST filter-only 同样开 test；
#   * native 与 -fsyntax-only/-c/-E/--emit-llvm 互斥；AST per-file + test 明确 rc2。
set -u

C6C=${C6C:-./build/c6c}
# 互斥断言里的旗子名从唯一取值处来（C6_EMIT_BACKEND 切换时与 main.c6 一起跟上）。
HERE=$(cd "$(dirname "$0")" && pwd)
[ -f "$HERE/emit-backend.inc" ] || { echo "c6c: 缺少后端取值表 $HERE/emit-backend.inc" >&2; exit 1; }
. "$HERE/emit-backend.inc"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TMPDIR="$WORK/tmp"
export TMPDIR
mkdir -p "$TMPDIR"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

# 报告行里的描述不带引号、不带 "test:" 前缀——和 tcc 的 C6TestEntry.desc 一样
cat > "$WORK/blocks.c6" <<'EOF'
#include <stdio.h>

test "算术" {
    if (1 + 1 != 2)
        return err(1, "1 + 1 != 2");
}

test "空块也是 PASS" {
}

#if defined FAILING
test "这一块必须失败" {
    return err(7, "on purpose");
}
#endif

/* -test 下这段不能被执行 */
int main(void)
{
    printf("main should not run\n");
    return 3;
}
EOF

# 1) 全跑：每块一行 PASS、main 不执行、收尾统计在 stdout 最后一行
"$C6C" -test "$WORK/blocks.c6" >"$WORK/all.out" 2>"$WORK/all.err"
rc=$?
if [ "$rc" = 0 ]; then
    ok "全部通过时退出码 0"
else
    bad "全部通过时退出码" "期望 0，实际 $rc：$(cat "$WORK/all.err")"
fi
if grep -qx 'PASS: 算术' "$WORK/all.out" && grep -qx 'PASS: 空块也是 PASS' "$WORK/all.out"; then
    ok "PASS 行用描述本身（无引号、无 test: 前缀）"
else
    bad "PASS 行" "$(cat "$WORK/all.out")"
fi
if grep -q 'main should not run' "$WORK/all.out" "$WORK/all.err"; then
    bad "用户 main 不执行" "main 的输出出现了"
else
    ok "用户 main 不执行"
fi
if [ "$(tail -n 1 "$WORK/all.out")" = "2 test(s), 0 failure(s)" ]; then
    ok "收尾统计 2 test(s), 0 failure(s)"
else
    bad "收尾统计" "$(tail -n 1 "$WORK/all.out")"
fi
if [ -s "$WORK/all.err" ]; then
    bad "全部通过时 stderr 干净" "$(cat "$WORK/all.err")"
else
    ok "全部通过时 stderr 干净"
fi

# 2) 过滤：只跑匹配的块，块数按过滤后的算
out=$("$C6C" -test -test-filter=算术 "$WORK/blocks.c6" 2>"$WORK/err")
rc=$?
if [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | grep -c '^PASS:')" = 1 ] \
   && printf '%s\n' "$out" | grep -qx 'PASS: 算术' \
   && [ "$(printf '%s\n' "$out" | tail -n 1)" = "1 test(s), 0 failure(s)" ]; then
    ok "-test-filter 只跑匹配的块"
else
    bad "-test-filter" "rc=$rc：$out"
fi
# 过滤空：静默、退出码 0（tcc 的 -test 也一样）
out=$("$C6C" -test -test-filter=不存在的名字 "$WORK/blocks.c6" 2>"$WORK/err")
rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ] && [ ! -s "$WORK/err" ]; then
    ok "-test-filter 过滤空了就静默退出 0"
else
    bad "-test-filter 过滤空" "rc=$rc：$out"
fi

# 3) 以 err 结束的块：FAIL 行进 stderr、带错误消息、退出码非 0、失败计数对
"$C6C" -D FAILING -test "$WORK/blocks.c6" >"$WORK/f.out" 2>"$WORK/f.err"
rc=$?
if [ "$rc" != 0 ]; then
    ok "失败的块让进程以非 0 退出"
else
    bad "失败的块" "退出码还是 0"
fi
if grep -qx 'FAIL: 这一块必须失败: on purpose' "$WORK/f.err"; then
    ok "FAIL 行带错误消息"
else
    bad "FAIL 行" "$(cat "$WORK/f.err")"
fi
if [ "$(tail -n 1 "$WORK/f.out")" = "3 test(s), 1 failure(s)" ]; then
    ok "收尾统计 3 test(s), 1 failure(s)"
else
    bad "失败计数" "$(tail -n 1 "$WORK/f.out")"
fi

# 4) 零个块：静默退出 0（以前会报"没有 main"）
cat > "$WORK/notests.c6" <<'EOF'
int main(void)
{
    return 3;
}
EOF
out=$("$C6C" -test "$WORK/notests.c6" 2>"$WORK/err")
rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ] && [ ! -s "$WORK/err" ]; then
    ok "没有 test 块时静默退出 0（用户 main 也不跑）"
else
    bad "没有 test 块" "rc=$rc：$out"
fi

# 5) -test -o：只写文件不跑，写出来的程序跑起来仍然是同一份报告
cat > "$WORK/notests2.c6" <<'EOF'
test "from tu" {
}
EOF
if "$C6C" -test -o "$WORK/blocks" "$WORK/blocks.c6" >"$WORK/o.log" 2>"$WORK/o.err"; then
    if grep -q '^PASS:' "$WORK/o.log"; then
        bad "-test -o 只写文件" "编译期就打报告了：$(cat "$WORK/o.log")"
    else
        out=$("$WORK/blocks" 2>&1)
        if printf '%s\n' "$out" | grep -qx 'PASS: 算术' \
           && [ "$(printf '%s\n' "$out" | tail -n 1)" = "2 test(s), 0 failure(s)" ]; then
            ok "-test -o 只写文件，跑起来仍是同一份报告"
        else
            bad "-test -o 产物" "$out"
        fi
    fi
else
    bad "-test -o" "$(cat "$WORK/o.err")"
fi

# 6) 多文件（多 TU）：命令行上所有文件的块都登记，按出现顺序跑
"$C6C" -test "$WORK/blocks.c6" "$WORK/notests2.c6" >"$WORK/tu.out" 2>"$WORK/tu.err"
rc=$?
if [ "$rc" = 0 ] && [ "$(tail -n 1 "$WORK/tu.out")" = "3 test(s), 0 failure(s)" ] \
   && grep -qx 'PASS: from tu' "$WORK/tu.out"; then
    ok "多 TU 的块一起登记"
else
    bad "多 TU" "rc=$rc：$(cat "$WORK/tu.out")$(cat "$WORK/tu.err")"
fi

# 6b) 同一个模块被 import 多次：import 是文本内联（改写成 #include，改写产物
# owned=1，不走 already_loaded 去重），模块里的 test 块会被解析多遍；
# 同（路径，偏移）的块只能登记一次、只跑一次。两种拼法都要覆盖：
#   same.c6    同一个文件里连写两次 import rp.dup;
#   diamond.c6 经 rp.a 和 rp.b 各 import 一次（菱形依赖）
mkdir -p "$WORK/dup/rp"
cat > "$WORK/dup/rp/dup.c6" <<'EOF'
module rp.dup;

test "dup-once" {
}
EOF
cat > "$WORK/dup/rp/a.c6" <<'EOF'
module rp.a;
import rp.dup;
EOF
cat > "$WORK/dup/rp/b.c6" <<'EOF'
module rp.b;
import rp.dup;
EOF
cat > "$WORK/dup/same.c6" <<'EOF'
import rp.dup;
import rp.dup;

int main(void)
{
    return 0;
}
EOF
cat > "$WORK/dup/diamond.c6" <<'EOF'
import rp.a;
import rp.b;

int main(void)
{
    return 0;
}
EOF
for f in same diamond; do
    out=$("$C6C" -I "$WORK/dup" -test "$WORK/dup/$f.c6" 2>"$WORK/err")
    rc=$?
    if [ "$rc" = 0 ] \
       && [ "$(printf '%s\n' "$out" | grep -c '^PASS: dup-once$')" = 1 ] \
       && [ "$(printf '%s\n' "$out" | tail -n 1)" = "1 test(s), 0 failure(s)" ]; then
        ok "重复 import 的 test 块只登记一次（$f）"
    else
        bad "重复 import 的 test 块（$f）" "rc=$rc：$out$(cat "$WORK/err")"
    fi
done

# 7) native 模式互斥：-test 是"编完就跑"，和只出文件/只查错的模式不能一起用。
for badflag in -fsyntax-only -c -E --emit-llvm -nostdlib; do
    "$C6C" -test "$badflag" -o "$WORK/x" "$WORK/blocks.c6" >"$WORK/m.out" 2>"$WORK/m.err"
    rc=$?
    if [ "$rc" = 2 ]; then
        ok "-test 与 $badflag 互斥"
    else
        bad "-test 与 $badflag 互斥" "退出码 $rc（应为 2）：$(cat "$WORK/m.err")"
    fi
done

# 8) public AST single-c 的 test runner：沿用同一夹具，PASS/FAIL 与 native 对照。
"$C6C" --emit-c --single-c -test -o "$WORK/ast.c" "$WORK/blocks.c6" \
    >"$WORK/ast.log" 2>"$WORK/ast.err"
rc=$?
if [ "$rc" = 0 ] && [ -s "$WORK/ast.c" ] \
   && [ "$(grep -c 'void c6test_[0-9]' "$WORK/ast.c")" = 2 ] \
   && [ "$(grep -c '__c6c_test_run' "$WORK/ast.c")" = 1 ]; then
    ok "public --single-c -test 产出唯一 runner"
else
    bad "public --single-c -test 发射" "rc=$rc：$(cat "$WORK/ast.err")"
fi
if cc -std=c99 -w -O0 "$WORK/ast.c" -o "$WORK/ast" >"$WORK/astcc.log" 2>&1; then
    "$WORK/ast" >"$WORK/ast.out" 2>"$WORK/ast.runerr"
    arc=$?
    if [ "$arc" = 0 ] && cmp -s "$WORK/all.out" "$WORK/ast.out" \
       && [ ! -s "$WORK/ast.runerr" ]; then
        ok "public AST test PASS 与 native 相同"
    else
        bad "public AST test 运行" "rc=$arc：$(cat "$WORK/ast.out")$(cat "$WORK/ast.runerr")"
    fi
else
    bad "public AST test 宿主 cc" "$(cat "$WORK/astcc.log")"
fi
"$C6C" --emit-c --single-c "-test-filter=算术" -o "$WORK/astf.c" "$WORK/blocks.c6" \
    >"$WORK/astf.log" 2>"$WORK/astf.err"
if [ $? = 0 ] && cc -std=c99 -w -O0 "$WORK/astf.c" -o "$WORK/astf" \
       >"$WORK/astfcc.log" 2>&1; then
    "$WORK/astf" >"$WORK/astf.out" 2>"$WORK/astf.err"
    frc=$?
    if [ "$frc" = 0 ] && [ "$(grep -c '^PASS:' "$WORK/astf.out")" = 1 ] \
       && grep -qx 'PASS: 算术' "$WORK/astf.out"; then
        ok "public AST filter-only 只跑命中项"
    else
        bad "public AST filter-only 运行" "rc=$frc：$(cat "$WORK/astf.out")"
    fi
else
    bad "public AST filter-only 发射" "$(cat "$WORK/astf.err")$(cat "$WORK/astfcc.log")"
fi
sed '/^#if defined FAILING$/d; /^#endif$/d' "$WORK/blocks.c6" > "$WORK/blocks-fail.c6"
"$C6C" --emit-c --single-c -test -o "$WORK/astbad.c" "$WORK/blocks-fail.c6" \
    >"$WORK/astbad.log" 2>"$WORK/astbad.err"
if [ $? = 0 ] && cc -std=c99 -w -O0 "$WORK/astbad.c" -o "$WORK/astbad" \
       >"$WORK/astbadcc.log" 2>&1; then
    "$WORK/astbad" >"$WORK/astbad.out" 2>"$WORK/astbad.runerr"
    brc=$?
    if [ "$brc" != 0 ] && cmp -s "$WORK/f.out" "$WORK/astbad.out" \
       && cmp -s "$WORK/f.err" "$WORK/astbad.runerr"; then
        ok "public AST test FAIL 与 native 相同"
    else
        bad "public AST test FAIL" "rc=$brc：$(cat "$WORK/astbad.out")$(cat "$WORK/astbad.runerr")"
    fi
else
    bad "public AST test FAIL 发射" "$(cat "$WORK/astbad.err")$(cat "$WORK/astbadcc.log")"
fi
"$C6C" --emit-c -test -o "$WORK/outdir" "$WORK/blocks.c6" \
    >"$WORK/pft.out" 2>"$WORK/pft.err"
rc=$?
if [ "$rc" = 2 ] && grep -q '需要 --single-c' "$WORK/pft.err" \
   && [ ! -e "$WORK/outdir" ]; then
    ok "public AST per-file + test 明确 rc2 且无产物"
else
    bad "public AST per-file + test" "rc=$rc：$(cat "$WORK/pft.err")"
fi

"$C6C" --emit-c "-test-filter=算术" -o "$WORK/outdir" "$WORK/blocks.c6" \
    >"$WORK/pff.out" 2>"$WORK/pff.err"
rc=$?
if [ "$rc" = 2 ] && grep -q '需要 --single-c' "$WORK/pff.err" \
   && [ ! -e "$WORK/outdir" ]; then
    ok "public AST per-file + filter-only 同样 rc2 且无产物"
else
    bad "public AST per-file + filter-only" "rc=$rc：$(cat "$WORK/pff.err")"
fi

echo "-test 回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]
