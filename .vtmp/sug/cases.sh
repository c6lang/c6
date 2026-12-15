set -u
C6C99=$PWD/c6c/build/c6c99
CC=cc
W=.vtmp/sug/w
mkdir -p "$W/bin"
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }
strict_cc() { out=$1; shift; "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -o "$out" "$@" >"$W/cc.out" 2>"$W/cc.err"; }
# $1=名字 $2=源文件 $3...=期望：parse | parse+cc
chk() {
    n=$1; f=$2; mode=$3
    "$C6C99" -I . --c99-runtime=inline --single-c -o "$W/$n.c" "$f" >"$W/$n.out" 2>"$W/$n.err"
    rc=$?
    if grep -q '解析器没认出\|这里要\|未声明的标识符' "$W/$n.err" "$W/$n.out"; then
        bad "$n 解析被拦" "$(head -1 "$W/$n.err")"
        return
    fi
    if [ "$mode" = parse ]; then ok "$n 解析通过"; return; fi
    if [ "$rc" != 0 ]; then bad "$n 发射" "rc=$rc $(head -1 "$W/$n.err")"; return; fi
    if strict_cc "$W/bin/$n" "$W/$n.c"; then ok "$n 解析+发射+严格 cc 全过"; else bad "$n 严格 cc" "$(head -2 "$W/cc.err")"; fi
}
cat > "$W/t1_catch.c6" <<'C6'
int!error fetch(int n) { if (n < 0) return err(1, "neg"); return n; }
int main(void) {
    int v = fetch(-1) catch (e) { (void)e; return -3; };
    int w = fetch(5) catch () { return -4; };
    return v + w;
}
C6
cat > "$W/t2_qual.c6" <<'C6'
module tu.other;
struct Point { int x; int y; };
int main(void) {
    tu.other.Point p = { 4, 6 };
    tu.other.Point *q = &p;
    return q->x;
}
C6
cat > "$W/t3_tuple.c6" <<'C6'
(int, int) pair(void) { return { 1, 2 }; }
(char *, int) greet(void) { return { "hi", 2 }; }
int main(void) {
    ((int, int), int) nested = { { 1, 2 }, 3 };
    (int a, int b) = pair();
    (_, int n) = greet();
    return a + b + n + nested.f1.f0;
}
C6
cat > "$W/t4_structerr.c6" <<'C6'
struct P { int x, y; };
struct P!error mk(int ok) { if (!ok) return err(8, "no"); return { 3, 4 }; }
int main(void) { return 0; }
C6
chk t1_catch "$W/t1_catch.c6" parse
chk t2_qual "$W/t2_qual.c6" parse
chk t3_tuple "$W/t3_tuple.c6" parse
chk t4_structerr "$W/t4_structerr.c6" parse
echo "建议用例: $pass 通过 / $fail 失败"
