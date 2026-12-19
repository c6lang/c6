#!/bin/sh
# public c6c --emit-c「c6 扩展」回归：切片 T[:]、foreach（数组/切片迭代）、方法 mangle，
# 以及 c6 共享 runtime（c6rt.h/c6rt.c，shared）与单文件内联（inline）、--no-bounds。
#
# 口径（docs/reference/c99-backend.md）：
#   * 逐文件模式默认 shared：产物 `#include "c6rt.h"`，CLI 另写 c6rt.h + c6rt.c；
#   * 单文件模式默认 inline：helper 以 static inline 内联进同一个 .c，不引外部头；
#   * 两种产物都要能被 `cc -std=c99 -O2 -pedantic -Wall -Wextra -Werror` 严格编译，
#     运行退出码与标准输出与原生 c6c 一致（差分而非"编过了"）；
#   * --no-bounds：切片下标不发 c6_slice_at / 区间不发 c6_slice_span；
#   * --c99-runtime=shared|inline|none；非法取值退出 2。
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
C6C=${C6C:-$ROOT/c6c/build/c6c}
CC=${CC:-cc}
BENCH="$ROOT/c6c/bench/c99"

if [ ! -x "$C6C" ]; then
    echo "c99-ext: 找不到可执行的 c6c：$C6C" >&2
    exit 1
fi

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }

strict_cc() {
    out=$1
    shift
    "$CC" -std=c99 -O2 -pedantic -Wall -Wextra -Werror -o "$out" "$@" \
        >"$W/cc.out" 2>"$W/cc.err"
}

# 逐文件模式：产物里可能有 c6rt.c（共享 runtime）；有就一起链接。
run_perfile() {
    # $1=label $2=src ；成功则置 PFRC/PFOUT，失败返回非 0
    d="$W/pf_$1"
    mkdir -p "$d" || return 1
    "$C6C" --emit-c -o "$d/" "$2" >"$W/pf.emit" 2>&1 || return 1
    main=$(find "$d" -name '*.c' ! -name 'c6rt.c' | head -1)
    [ -n "$main" ] || return 1
    srcs="$d/c6rt.c"
    [ -f "$d/c6rt.c" ] || srcs=""
    strict_cc "$d/bin" -I "$d" "$main" $srcs || return 1
    ( cd "$d" && "./bin" ) >"$W/pf.out" 2>/dev/null
    PFRC=$?
    PFOUT=$(cat "$W/pf.out")
    return 0
}

# 单文件模式：--single-c 产一个自包含 .c。
run_single() {
    d="$W/sf_$1"
    mkdir -p "$d" || return 1
    "$C6C" --emit-c --single-c -o "$d/x.c" "$2" >"$W/sf.emit" 2>&1 || return 1
    strict_cc "$d/bin" "$d/x.c" || return 1
    ( cd "$d" && "./bin" ) >"$W/sf.out" 2>/dev/null
    SFRC=$?
    SFOUT=$(cat "$W/sf.out")
    return 0
}

# 一条 .c6 的三向差分：native vs 逐文件 vs 单文件（退出码 + stdout）。
parity() {
    label=$1
    src=$2
    "$C6C" -o "$W/$label.n" "$src" >"$W/$label.nlog" 2>&1
    ( cd "$W" && "./$label.n" ) >"$W/$label.nout" 2>/dev/null
    nrc=$?
    nout=$(cat "$W/$label.nout")

    if ! run_perfile "$label" "$src"; then
        bad "$label 逐文件编译/链接失败" "$(head -1 "$W/cc.err")"
    elif ! run_single "$label" "$src"; then
        bad "$label 单文件编译失败" "$(head -1 "$W/cc.err")"
    elif [ "$PFRC" != "$nrc" ]; then
        bad "$label 逐文件退出码不一致" "native=$nrc pf=$PFRC"
    elif [ "$SFRC" != "$nrc" ]; then
        bad "$label 单文件退出码不一致" "native=$nrc sf=$SFRC"
    elif [ "$PFOUT" != "$nout" ] || [ "$SFOUT" != "$nout" ]; then
        bad "$label stdout 不一致" "native=[$nout] pf=[$PFOUT] sf=[$SFOUT]"
    else
        ok "$label 三向一致（rc=$nrc）"
    fi
}

# ---- 1. 五个 bench 语料：切片 / foreach / 方法 / 元组 / 清理 ----
parity slice   "$BENCH/slice.c6"
parity foreach "$BENCH/foreach.c6"
parity methods "$BENCH/methods.c6"
parity tuple   "$BENCH/tuple.c6"
parity defer   "$BENCH/defer.c6"

# ---- 1b. f-string / 泛型 struct 单态化 / defer+errdefer+iserr+goto ----
cat >"$W/fstr.c6" <<'EOF'
#include <string.h>

static int eqs(const char *a, const char *b) { return 0 == strcmp(a, b); }

static int!error boom(int n) { return err(3, f"bad {n}"); }

static int run_boom(int n)
{
    return boom(n) catch e {
        return e.id + (int)strlen(e.msg);
    };
}

int main(void)
{
    int n = 42;
    unsigned u = 7;
    long long ll = -5;
    _Bool t = 1;
    _Bool f = 0;
    char c = 'Q';
    const char *s = "abc";
    char arr[4] = "xy";
    char[:] sl = "slice";
    @char m = @f"m{n}";
    double pi = 3.14159265358979;

    if (!eqs(f"n={n}", "n=42"))
        return 1;
    if (!eqs(f"{u}/{ll}", "7/-5"))
        return 2;
    if (!eqs(f"{t}{f}", "truefalse"))
        return 3;
    if (!eqs(f"{c}/{(int)c}", "Q/81"))
        return 4;
    if (!eqs(f"[{s}][{arr}][{sl}][{m}]", "[abc][xy][slice][m42]"))
        return 5;
    if (!eqs(f"{n;4}/{n;-5}/{n;05}/{n;.4}/{n;x}/{n;b}",
             "  42/42   /00042/0042/2a/101010"))
        return 6;
    if (!eqs(f"{pi;.2f}/{pi}", "3.14/3.14159"))
        return 7;
    if (!eqs(f"{{x}}/{{{n}}}", "{x}/{42}"))
        return 8;
    if (run_boom(42) != 9)
        return 9;
    return 0;
}
EOF
parity fstr "$W/fstr.c6"

if grep -q 'static inline void c6_err_set' "$W/sf_fstr/x.c" \
    && grep -q 'static inline void c6_fmt_begin' "$W/sf_fstr/x.c" \
    && ! grep -q 'c6rt.h' "$W/sf_fstr/x.c"; then
    ok "单文件 inline runtime 含 c6_err_*/c6_fmt_* 且不引 c6rt.h"
else
    bad "单文件 inline runtime 内容不对"
fi

cat >"$W/gen.c6" <<'EOF'
struct Vec@T {
    T *data;
    int len;
};

int main(void)
{
    int a[3] = { 1, 2, 3 };
    char c[3] = { 'a', 'b', 'c' };
    double d[2] = { 1.5, 2.5 };
    Vec@int vi = { a, 3 };
    Vec@char vc = { c, 3 };
    Vec@double vd = { d, 2 };
    int acc = 0;

    acc += vi.len + vi.data[2];
    acc += vc.data[1] + vc.len;
    acc += (int)vd.data[0] + vd.len;
    return acc & 255;
}
EOF
parity gen "$W/gen.c6"
if grep -q 'struct Vec_int {' "$W/sf_gen/x.c" \
    && grep -q 'struct Vec_char {' "$W/sf_gen/x.c" \
    && grep -q 'struct Vec_double {' "$W/sf_gen/x.c"; then
    ok "泛型 struct 单态化生成 Vec_int/Vec_char/Vec_double"
else
    bad "泛型 struct 单态化名字不对"
fi

cat >"$W/cleanup.c6" <<'EOF'
static int logv = 0;
static int eid = 0;

static int!error f(int bad)
{
    defer {
        if (iserr()) {
            eid = err().id;
            logv += 10;
        } else {
            logv += 1;
        }
    }
    errdefer { logv += 100; }
    if (bad)
        return err(7, "x");
    return 3;
}

static int rf(int b)
{
    return f(b) catch e {
        return -1;
    };
}

static int g(void)
{
    logv = 0;
    {
        defer { logv += 2; }
        if (logv == 0)
            goto out;
        logv += 50;
    }
out:
    logv += 4;
    return logv;
}

int main(void)
{
    if (rf(1) != -1 || logv != 110 || eid != 7)
        return 1;
    logv = 0;
    if (rf(0) != 3 || logv != 1)
        return 2;
    if (g() != 6)
        return 3;
    return 0;
}
EOF
parity cleanup "$W/cleanup.c6"

# ---- 1c. 接口 / 闭包基础语料（三向差分 + 严格 cc） ----
cat >"$W/iface.c6" <<'EOF'
#include <string.h>

interface Shape {
    int area();
    const char *name();
}

interface Area { int area(); }

interface Fallible {
    int!error run(int x);
}

struct Circle { int r; };
struct Rect { int w, h; };
typedef struct Circle Circle;
typedef struct Rect Rect;

int area(Circle *self) { return 3 * self->r * self->r; }
const char *name(Circle *self) { return "circle"; }
int area(Rect *self) { return self->w * self->h; }
const char *name(Rect *self) { return "rect"; }

struct Square { int a; };
struct Tri { int b, h; };
typedef struct Square Square;
typedef struct Tri Tri;
int area(struct Square *s) { return s->a * s->a; }
int area(struct Tri *t) { return t->b * t->h / 2; }

struct Worker { int base; };
typedef struct Worker Worker;
int!error run(struct Worker *self, int x)
{
    if (x < 0)
        return err(1, "negative");
    return self->base + x;
}

static int area_of(Area a) { return a.area(); }
static int describe(Shape s) { return s.area(); }
static const char *name_of(Shape s) { return s.name(); }
static int twice_area(Shape s)
{
    Shape t = s;
    return t.area();
}
static inline int inline_area(Circle c)
{
    Shape s = { 0 };
    s = c;
    return s.area();
}
static Shape shape_of(Circle *c) { return c; }

static int!error check_fallible(void)
{
    Worker w = { 0 };
    Fallible f = { 0 };
    int v = 0;
    w.base = 10;
    f = w;
    v = try f.run(5);
    if (v != 15)
        return err(17, "bad value");
    f.run(-1) catch e {
        if (e.id != 1)
            return err(18, "bad id");
        return 0;
    };
    return err(19, "no error");
}

int main(void)
{
    Circle c = { 0 };
    Rect r = { 0 };
    Shape s = { 0 };
    int rc = 0;

    c.r = 5;
    r.w = 4;
    r.h = 6;
    if (describe(c) != 75)
        return 1;
    if (describe(r) != 24)
        return 2;
    if (strcmp(name_of(c), "circle"))
        return 3;
    if (strcmp(name_of(r), "rect"))
        return 4;
    if (twice_area(c) != 75)
        return 5;
    s = (Shape)c;
    if (s.area() != 75)
        return 6;
    if ((int)sizeof(Shape) != 2 * (int)sizeof(void *))
        return 7;
    if (inline_area(c) != 75)
        return 8;
    s = c;
    if (s.area() != 75)
        return 9;
    s = r;
    if (s.area() != 24)
        return 10;

    Square sq = { 3 };
    Tri tr = { 4, 5 };
    if (area_of(sq) != 9)
        return 11;
    if (area_of(tr) != 10)
        return 12;
    if ((&sq)->area() != 9)
        return 13;
    if ((&tr)->area() != 10)
        return 14;

    Shape s2 = &c;
    if (s2.area() != 75)
        return 15;
    Shape s3 = shape_of(&c);
    if (s3.area() != 75)
        return 16;

    check_fallible() catch e {
        return 20;
    };
    (void)rc;
    return 0;
}
EOF
parity iface "$W/iface.c6"

cat >"$W/closure.c6" <<'EOF'
struct Point { int x, y; };

static int bump(int x) { return x + 1; }
static int call_closure(closure int(int) f, int x) { return f(x); }

static closure int(int) make_adder(int n)
{
    return int(int x) { return x + n; };
}

int main(void)
{
    closure int(int) z = 0;
    if (sizeof(z) != sizeof(void *))
        return 1;
    if (z != 0)
        return 2;
    typedef closure int(int) F;
    F g0 = 0;
    (void)g0;

    int n = 1, m = 10;
    closure int() f = int() { n = n + 1; m = m + 2; return n + m; };
    int a = f();
    int b = f();
    if (a != 14 || b != 17 || n + m != 11)
        return 3;

    closure int(int) add5 = make_adder(5);
    if (add5(1) != 6 || add5(10) != 15)
        return 4;

    struct Point p = { 3, 4 };
    closure int() k = int() { p.x++; return p.x + p.y; };
    if (k() != 8 || k() != 9 || p.x != 3)
        return 5;

    int arr[2] = { 7, 8 };
    int[:] sl = arr;
    int (*fp)(int) = 0;
    closure int() h = int() { return sl[0] + (fp != 0); };
    if (h() != 7)
        return 6;

    int arr4[4] = { 0 };
    int nn = 1;
    closure int() sf = int() { return (int)sizeof(arr4) + nn; };
    if (sf() != (int)sizeof(arr4) + 1)
        return 7;

    int shn = 1, shm = 5;
    closure int() sh = int() { int shn = 2; return shn + shm; };
    if (sh() != 7 || shn != 1)
        return 8;

    closure int(int) bf = bump;
    if (bf(4) != 5)
        return 9;
    if (call_closure(bf, 9) != 10)
        return 10;

    struct Point q = { 0 };
    int base = 10;
    closure struct Point(int) pf = struct Point(int aa) {
        struct Point r = { 0 };
        r.x = aa + base;
        r.y = aa * 2;
        return r;
    };
    q = pf(4);
    if (q.x != 14 || q.y != 8)
        return 11;

    int dn = 1;
    closure int() df = int() { defer dn = dn + 2; return dn; };
    if (df() != 1 || df() != 3 || dn != 1)
        return 12;

    static closure int() stf = 0;
    int sn = 6;
    stf = int() { return sn; };
    if (stf() != 6)
        return 13;

    int infn = 4;
    inf = int() { return infn; };
    if (inf() != 4)
        return 14;
    return 0;
}
EOF
parity closure "$W/closure.c6"

# 跨 TU：同一接口/结构体在两个 TU 各自转换，闭包按值跨 TU 传递
cat >"$W/tu_a.c6" <<'EOF'
interface Size { int area(); }
struct Sq { int s; };
int area(struct Sq *self);
int area_via_vt(struct Sq *c);
static closure int(int) make_adder(int n)
{
    return int(int x) { return x + n; };
}
int closure_tu_call(closure int(int) f, int x);

int main(void)
{
    struct Sq q = { 4 };
    Size z = { 0 };
    closure int(int) f = 0;
    z = q;
    if (z.area() != 16)
        return 1;
    if (area_via_vt(&q) != 16)
        return 2;
    f = make_adder(7);
    if (closure_tu_call(f, 5) != 12)
        return 3;
    return 0;
}
EOF
cat >"$W/tu_b.c6" <<'EOF'
interface Size { int area(); }
struct Sq { int s; };
int area(struct Sq *self) { return self->s * self->s; }
int area_via_vt(struct Sq *c)
{
    Size z = { 0 };
    z = *c;
    return z.area();
}
int closure_tu_call(closure int(int) f, int x) { return f(x); }
EOF
"$C6C" -o "$W/tu.n" "$W/tu_a.c6" "$W/tu_b.c6" >"$W/tu.nlog" 2>&1 \
    && (cd "$W" && "./tu.n") >/dev/null 2>&1
tun=$?
mkdir -p "$W/tuout"
"$C6C" --emit-c -o "$W/tuout/" "$W/tu_a.c6" "$W/tu_b.c6" \
    >"$W/tu.emit" 2>&1
turc=$?
if [ "$turc" = 0 ] && [ -f "$W/tuout/tu_a.c" ] && [ -f "$W/tuout/tu_b.c" ] \
    && strict_cc "$W/tuout/bin" "$W/tuout/tu_a.c" "$W/tuout/tu_b.c"; then
    ( cd "$W/tuout" && "./bin" ) >/dev/null 2>&1
    turun=$?
    if [ "$turun" = "$tun" ]; then
        ok "接口/闭包跨 TU 逐文件三向一致（rc=$tun）"
    else
        bad "接口/闭包跨 TU 运行退出码不一致" "native=$tun c99=$turun"
    fi
else
    bad "接口/闭包跨 TU 逐文件编译失败" \
        "rc=$turc $(head -1 "$W/cc.err" 2>/dev/null)"
fi

# 闭包五形状（可失败/变参/嵌套/数组捕获/托管捕获）现已接通：原先「未支持构造必须
# 显式报错」的五行覆盖改为正控——同一份夹具源码，断言 emit rc=0 且产物非空、
# 严格 cc（补 -pthread，闭包/GC 运行时用得到）编得过、运行 rc=0；除 array 捕获
# 外同时编 native 对照退出码（array 捕获 native 仍拒，本后端已支持真实数组捕获）。
for u in fallible variadic nested array managed; do
    case "$u" in
    fallible)
        cat >"$W/u.c6" <<'EOF'
int main(void)
{
    int b = 10;
    closure int!error(int) f = int!error (int x) {
        if (x < 0)
            return err(7, "negative");
        return x + b;
    };
    int v = f(1) catch e { return 1; };
    return v != 11;
}
EOF
        ;;
    variadic)
        cat >"$W/u.c6" <<'EOF'
int main(void)
{
    int b = 100;
    closure int(int, ...) f = int(int n, ...) { return n + b; };
    return f(1, 2) != 101;
}
EOF
        ;;
    nested)
        cat >"$W/u.c6" <<'EOF'
int main(void)
{
    int n = 1;
    closure int() f = int() {
        closure int() g = int() { return n; };
        return g();
    };
    return f() != 1;
}
EOF
        ;;
    array)
        cat >"$W/u.c6" <<'EOF'
int main(void)
{
    int a[2] = { 1, 2 };
    closure int() f = int() { return a[0]; };
    return f() != 1;
}
EOF
        ;;
    managed)
        cat >"$W/u.c6" <<'EOF'
struct Node { int v; };
int main(void)
{
    @Node p = new Node;
    p->v = 3;
    closure int() f = int() { return p->v; };
    return f() != 3;
}
EOF
        ;;
    esac
    rm -f "$W/u.c" "$W/u.out" "$W/u.err" "$W/u.bin" "$W/u.nat"
    "$C6C" --emit-c --single-c -o "$W/u.c" "$W/u.c6" \
        >"$W/u.out" 2>"$W/u.err"
    urc=$?
    uok=1
    udetail=
    if [ "$urc" != 0 ] || [ ! -s "$W/u.c" ]; then
        uok=0
        udetail="emit rc=$urc out=$([ -s "$W/u.c" ] && echo yes || echo no) $(head -1 "$W/u.err")"
    elif ! strict_cc "$W/u.bin" -pthread "$W/u.c"; then
        uok=0
        udetail="严格 cc -pthread 编不过：$(head -2 "$W/cc.err")"
    else
        "$W/u.bin" >/dev/null 2>&1
        urun=$?
        if [ "$urun" != 0 ]; then
            uok=0
            udetail="C99 运行 rc=$urun（期望 0）"
        elif [ "$u" != array ]; then
            if "$C6C" -o "$W/u.nat" "$W/u.c6" >"$W/u.nlog" 2>&1; then
                "$W/u.nat" >/dev/null 2>&1
                unat=$?
            else
                unat=99
            fi
            if [ "$unat" != "$urun" ]; then
                uok=0
                udetail="native=$unat C99=$urun"
            fi
        fi
    fi
    if [ "$uok" = 1 ]; then
        if [ "$u" = array ]; then
            ok "闭包形状已支持（$u）：emit rc=0 + 严格 cc -pthread + 运行 rc=0（array 捕获 native 仍拒，本后端已支持）"
        else
            ok "闭包形状已支持（$u）：emit rc=0 + 严格 cc -pthread + 运行 rc=0 与 native 一致"
        fi
    else
        bad "闭包形状已支持（$u）" "$udetail"
    fi
done

# ---- 2. 切片开边界 s[lo:] / s[:hi] / s[lo:hi] ----
cat >"$W/rng.c6" <<'EOF'
int main(void)
{
    int a[6] = { 10, 20, 30, 40, 50, 60 };
    int[:] s = a;
    int[:] lo = s[2:];
    int[:] hi = s[:2];
    int[:] mid = s[1:4];
    int acc = 0;
    int[:] e = s[3:3];
    acc += lo[0];
    acc += hi[1];
    acc += mid[0] + mid[1] + mid[2];
    acc += (int)e.len;
    return acc & 255;
}
EOF
parity rng "$W/rng.c6"

# ---- 3. 切片切片 + 切片传参 + 值/指针接收者方法 ----
cat >"$W/nest.c6" <<'EOF'
struct P { int x; int y; };

static int pxy(struct P *self) { return self->x * 10 + self->y; }
static int pdot(struct P p) { return p.x + p.y; }
static int head(int[:] s) { return s.len > 0 ? s[0] : -1; }

int main(void)
{
    int a[5] = { 7, 8, 9, 10, 11 };
    int[:] s = a;
    int[:] t = s[1:4];
    int[:] u = t[1:];
    struct P p = { 0 };
    struct P *pp = 0;
    int acc = 0;
    p.x = 3;
    p.y = 4;
    pp = &p;
    acc += head(a);
    acc += t[0] + t[2];
    acc += u[0];
    acc += p.pxy();
    acc += pp->pdot();
    return acc & 255;
}
EOF
parity nest "$W/nest.c6"

# ---- 4. --no-bounds：产物不应发 c6_slice_at/c6_slice_span ----
mkdir -p "$W/nb"
"$C6C" --emit-c --single-c --no-bounds -o "$W/nb/x.c" "$W/rng.c6" \
    >"$W/nb.emit" 2>&1
if [ $? = 0 ] && grep -q 's\[2\]\|\.data\[' "$W/nb/x.c" \
    && ! grep -q 'c6_slice_at\|c6_slice_span' "$W/nb/x.c"; then
    if strict_cc "$W/nb/bin" "$W/nb/x.c" && "$W/nb/bin"; nbn=$?; then
        "$C6C" -o "$W/nb/n" "$W/rng.c6" >/dev/null 2>&1 && "$W/nb/n"; nbp=$?
        if [ "$nbn" = "$nbp" ]; then
            ok "--no-bounds 不发边界 helper 且退出码一致（$nbn）"
        else
            bad "--no-bounds 退出码不一致" "no-bounds=$nbn native=$nbp"
        fi
    else
        bad "--no-bounds 严格编译失败" "$(head -1 "$W/cc.err")"
    fi
else
    bad "--no-bounds 产物仍含边界 helper 或没有切片访问"
fi

# ---- 5. 共享 runtime 落盘：逐文件应写 c6rt.h + c6rt.c ----
mkdir -p "$W/rt"
"$C6C" --emit-c -o "$W/rt/" "$W/rng.c6" >"$W/rt.emit" 2>&1
if [ -f "$W/rt/c6rt.h" ] && [ -f "$W/rt/c6rt.c" ]; then
    grep -q 'c6_slice_at' "$W/rt/c6rt.h" && grep -q 'c6_slice_at' "$W/rt/c6rt.c" \
        && ok "逐文件写出 c6rt.h + c6rt.c（含 c6_slice_at）" \
        || bad "c6rt.h/c6rt.c 内容不含 c6_slice_at"
else
    bad "逐文件没写出 c6rt.h/c6rt.c"
fi

# ---- 5b. 只用到 err/fstr 时共享 runtime 按需声明/实现，不带 slice helper ----
cat >"$W/only_ef.c6" <<'EOF'
#include <string.h>

static int!error f(int n) { return err(4, f"v={n}"); }

static int run(int n)
{
    return f(n) catch e {
        return e.id + (int)strlen(e.msg);
    };
}

int main(void)
{
    int n = 3;
    const char *s = f"n={n}";
    if (run(n) + (int)strlen(s) != 10)
        return 1;
    return 0;
}
EOF
mkdir -p "$W/rt2"
"$C6C" --emit-c -o "$W/rt2/" "$W/only_ef.c6" >"$W/rt2.emit" 2>&1
if [ -f "$W/rt2/c6rt.h" ] && [ -f "$W/rt2/c6rt.c" ] \
    && grep -q 'c6_err_set' "$W/rt2/c6rt.h" \
    && grep -q 'c6_fmt_begin' "$W/rt2/c6rt.h" \
    && grep -q 'c6_err_set' "$W/rt2/c6rt.c" \
    && grep -q 'c6_fmt_begin' "$W/rt2/c6rt.c" \
    && ! grep -q 'c6_slice_at' "$W/rt2/c6rt.h" \
    && ! grep -q 'c6_slice_at' "$W/rt2/c6rt.c"; then
    main2=$(find "$W/rt2" -name '*.c' ! -name 'c6rt.c' | head -1)
    if strict_cc "$W/rt2/bin" -I "$W/rt2" "$main2" "$W/rt2/c6rt.c" \
        && "$W/rt2/bin"; then
        ok "err/fstr 按需 runtime（无 slice helper）可严格编译运行"
    else
        bad "err/fstr 共享 runtime 编译/运行失败" "$(head -1 "$W/cc.err")"
    fi
else
    bad "err/fstr 共享 runtime 内容或按需裁剪不对"
fi

# ---- 6. --c99-runtime=none：不发 include、不内联、不写 c6rt ----
mkdir -p "$W/none"
"$C6C" --emit-c -o "$W/none/" --c99-runtime=none "$W/rng.c6" \
    >"$W/none.emit" 2>&1
if [ $? = 0 ] && [ ! -e "$W/none/c6rt.h" ] && [ ! -e "$W/none/c6rt.c" ]; then
    if ! grep -q 'c6rt.h\|c6_slice_at' "$W/none/rng.c"; then
        ok "--c99-runtime=none 产物自洽（无 c6rt 引用）"
    else
        bad "--c99-runtime=none 仍引用 c6rt"
    fi
else
    bad "--c99-runtime=none 写了 c6rt 或失败"
fi

# ---- 7. --c99-runtime 非法取值退出 2 ----
"$C6C" --emit-c --c99-runtime=bogus "$W/rng.c6" >"$W/bad.out" 2>"$W/bad.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "--c99-runtime 非法取值退出 2"
else
    bad "--c99-runtime 非法取值退出 2" "rc=$rc"
fi

# ---- 8. 批次 L0-import：import 闭包（命令行只列根模块，依赖由发射器补齐）----
# 守批次 IMPORT（8360b33）接通的那条路，两件事各自钉：
#   A) 驱动层沿 import **递归**补齐闭包（DFS 后序 add_unit；环靠「先记账再递归」
#      + MAX_IMP/AST_MAX_IMPORTS 兜底；找不到源响亮告警**一次**并按「import 只带声明」出片）；
#   B) em_program_all 三条共享定义趟复位 cur_unit/ctx_unit —— 多 unit 下
#      「定义」与「引用」必须用同一套模块前缀（塌了就变成两套名：链接撞车 / 找不到定义）。
#
# 为什么这一节在 ext、不在 tests/unit/cases：run.sh 的 c99 分支只喂**一个**源文件、
# 不带 -I，而 ⑤ 环形 import 与 ⑥ import 缺源对 native/legacy 都是**硬错误**
# （环：`error: #include 嵌套太深（200 层）`；缺源：`error: 找不到头文件 'x.c6'`），
# 套不进 `backends=native c99` 的壳子（一张豁免表都不许加）。①②③④ 能过三后端，
# 已经进 tests/unit/cases/imp_{call,struct,typedef,chain}.c6；⑤⑥ 只能在这里钉。
#
# 尺子：产物一律走 strict_cc（-std=c99 -O2 -pedantic -Wall -Wextra -Werror），
# 判的是 stdout 首行 + 退出码逐字等于写死的预期，不是「编过了就算过」。
IMPD="$W/imp8"
mkdir -p "$IMPD" || exit 1
EMITRC8=9

# tpin8 <标签> <产物> <说明> [正例...] [!:负例...] —— 与 c6c/tests/c99-cli.sh 的
# text_pin 同口径（负例整体加引号写成一项，走 grep -F）。
tpin8() {
    t8_label=$1
    t8_file=$2
    t8_desc=$3
    t8_hit=""
    shift 3
    for t8_pat in "$@"; do
        case "$t8_pat" in
        '!:'*)
            if grep -Fq "${t8_pat#!:}" "$t8_file"; then
                t8_hit="产物里出现了不该有的 ${t8_pat#!:}"
                break
            fi
            ;;
        *)
            if ! grep -Fq "$t8_pat" "$t8_file"; then
                t8_hit="产物里找不到 $t8_pat"
                break
            fi
            ;;
        esac
    done
    if [ -n "$t8_hit" ]; then
        bad "批次L0 $t8_label：$t8_desc" "$t8_hit"
        return 1
    fi
    ok "批次L0 $t8_label：$t8_desc"
    return 0
}

# emit8 <标签> <-I 目录> <源文件...>：单文件模式发射到 $W/<标签>.c，rc 存 EMITRC8。
# timeout 是硬要求：环 import 一旦被改成「无脑递归」就是死循环/破栈，
# 没有上限的话这条门禁会挂住而不是变红（卡死比报错更糟）。
emit8() {
    e8_label=$1
    e8_inc=$2
    e8_rc=9
    shift 2
    rm -f "$W/$e8_label.c" "$W/$e8_label.emiterr"
    timeout 60 "$C6C" --emit-c --single-c -I "$e8_inc" -o "$W/$e8_label.c" "$@" \
        >"$W/$e8_label.emit" 2>"$W/$e8_label.emiterr"
    e8_rc=$?
    EMITRC8=$e8_rc
    return 0
}

# run99 <标签> <期望 rc> <期望 stdout 首行>：严格 cc 编 $W/<标签>.c + 运行 + 逐字比值。
run99() {
    r9_label=$1
    r9_rc=$2
    r9_out=$3
    r9_crc=9
    r9_cout=""
    if ! strict_cc "$W/$r9_label.bin" "$W/$r9_label.c"; then
        bad "批次L0 $r9_label 产物严格 cc 编不过" "$(head -2 "$W/cc.err")"
        return 1
    fi
    ( cd "$W" && "./$r9_label.bin" ) >"$W/$r9_label.out" 2>&1
    r9_crc=$?
    r9_cout=$(head -1 "$W/$r9_label.out")
    if [ "$r9_crc" != "$r9_rc" ] || [ "$r9_cout" != "$r9_out" ]; then
        bad "批次L0 $r9_label 运行值与写死预期不符" \
            "rc=$r9_crc stdout=$r9_cout（期望 rc=$r9_rc stdout=$r9_out）"
        return 1
    fi
    ok "批次L0 $r9_label 严格 cc + 运行逐字等于预期（rc=$r9_crc stdout=$r9_cout）"
    return 0
}

# 语料（全在 mktemp 的 $W 里，不落仓库）：
#   imp8/m2.c6   module m2 —— 被导入方：typedef 别名 + struct + 两个函数
#   imp8/m1.c6   module m1 + import m2 —— 根模块，带 main（命令行只列它一条）
#   imp8/c3/{leaf,mid,root}.c6   三层链 c3.root→c3.mid→c3.leaf（模块名 = 相对 -I 根的路径）
#   imp8/pkg/{a,b,root}.c6       环形 pkg.a↔pkg.b（互相 import，根模块两个都 import）
#   imp8/lost/{l0,l1,l2}.c6      l1、l2 各 import 同一个不存在的 nosuch.mod（告警只许一次）
mkdir -p "$IMPD/c3" "$IMPD/pkg" "$IMPD/lost" || exit 1
cat >"$IMPD/m2.c6" <<'EOF'
module m2;

typedef long word;

struct Point {
    int x;
    int y;
};

word word_of(word a, word b)
{
    return a * 100 + b;
}

int dist2(struct Point p)
{
    return p.x * p.x + p.y * p.y;
}
EOF
cat >"$IMPD/m1.c6" <<'EOF'
#include <stdio.h>
module m1;
import m2;

int total(struct Point a, struct Point b)
{
    return a.x + b.x + a.y + b.y;
}

int main(void)
{
    struct Point p = { 1, 2 };
    struct Point q = { 3, 4 };
    int t = total(p, q);
    long w = (long)word_of(2, 3);
    int d = dist2(q);

    printf("imp2 %d %ld %d\n", t, w, d);
    return t == 10 && w == 203 && d == 25 ? 0 : 1;
}
EOF
cat >"$IMPD/c3/leaf.c6" <<'EOF'
module c3.leaf;

int leafv(int x)
{
    return x * 3;
}
EOF
cat >"$IMPD/c3/mid.c6" <<'EOF'
module c3.mid;
import c3.leaf;

int midv(int x)
{
    return leafv(x) + 100;
}
EOF
cat >"$IMPD/c3/root.c6" <<'EOF'
#include <stdio.h>
module c3.root;
import c3.mid;

int main(void)
{
    int v = midv(4);

    printf("chain3 %d\n", v);
    return v == 112 ? 0 : 1;
}
EOF
cat >"$IMPD/pkg/a.c6" <<'EOF'
module pkg.a;
import pkg.b;

int a_step(int x)
{
    if (x <= 0)
        return 0;
    return 1 + b_step(x - 1);
}
EOF
cat >"$IMPD/pkg/b.c6" <<'EOF'
module pkg.b;
import pkg.a;

int b_step(int x)
{
    if (x <= 0)
        return 0;
    return 1 + a_step(x - 1);
}
EOF
cat >"$IMPD/pkg/root.c6" <<'EOF'
#include <stdio.h>
import pkg.a;
import pkg.b;

int main(void)
{
    int n = a_step(6);
    int m = b_step(4);

    printf("ring %d %d\n", n, m);
    return n == 6 && m == 4 ? 0 : 1;
}
EOF
cat >"$IMPD/lost/l1.c6" <<'EOF'
module l1;
import nosuch.mod;

int l1_v(void)
{
    return 1;
}
EOF
cat >"$IMPD/lost/l2.c6" <<'EOF'
module l2;
import nosuch.mod;

int l2_v(void)
{
    return 2;
}
EOF
cat >"$IMPD/lost/l0.c6" <<'EOF'
#include <stdio.h>
module l0;
import l1;
import l2;

int main(void)
{
    printf("dupwarn %d\n", l1_v() + l2_v());
    return l1_v() + l2_v() == 3 ? 0 : 1;
}
EOF

# 8.1 人造两模块，命令行**只列根模块 m1**：被导入模块的定义必须按 m2 前缀进产物。
emit8 two "$IMPD" "$IMPD/m1.c6"
if [ "$EMITRC8" != 0 ] || [ ! -s "$W/two.c" ]; then
    bad "批次L0 两模块只列根发射" "rc=$EMITRC8 $(head -1 "$W/two.emiterr")"
else
    ok "批次L0 两模块只列根模块 m1 发射 rc=0 且产物非空（闭包补齐靠 import，不靠命令行）"
    # 正钉：定义按**被导入模块**前缀（这三行就是批次 IMPORT 之前一个字节都不产的东西）
    tpin8 two "$W/two.c" "被导入模块的 typedef 定义发成 m2 前缀" 'typedef int64_t m2__word;'
    tpin8 two "$W/two.c" "被导入模块的结构体定义发成 m2 前缀" 'struct m2__Point {'
    tpin8 two "$W/two.c" "跨模块 typedef 用在别模块函数签名里" \
        'm2__word m2__word_of(m2__word a, m2__word b)'
    # 关键行（8360b33 的验收凭据）：根模块自己的定义 m1__total，形参类型是**别模块**的 struct
    tpin8 two "$W/two.c" "定义按 m1、引用按 m2 同一套前缀" \
        'int32_t m1__total(struct m2__Point a, struct m2__Point b);'
    # 反钉塌陷形状：定义改成按本模块（m1）前缀发 —— 注意 `struct m1__Point;` 这条
    # **前向声明是合法产物**（真产物里就有），所以只能反钉「带花括号的定义」，
    # 反钉裸名会把正常产物钉红。
    tpin8 two "$W/two.c" "结构体定义不许按引用方 m1 前缀发" '!:struct m1__Point {'
    tpin8 two "$W/two.c" "typedef 定义不许按引用方 m1 前缀发" \
        '!:typedef int64_t m1__word;' '!:m1__word_of'
    # 函数名口径：产物里每一处 leaf 侧的名字都必须是本模块前缀名（数量相等 = 无前缀漏发）
    two_all=$(grep -c 'word_of' "$W/two.c")
    two_own=$(grep -c 'm2__word_of' "$W/two.c")
    if [ "$two_all" != "$two_own" ]; then
        bad "批次L0 两模块前缀没漏半边" "word_of 共 $two_all 处、m2__word_of 只有 $two_own 处"
    else
        ok "批次L0 两模块 $two_all 处 word_of 全是 m2__word_of（定义与引用同一套前缀）"
    fi
    run99 two 0 'imp2 10 203 25'
fi

# 8.2 三种命令行顺序（只列根 / 根在前 / 依赖在前）都必须出**同一份可用**产物：
# 发射 rc=0 + 严格 cc + 运行值逐字相同（DFS 后序 add_unit 不该看命令行脸色）。
ord_rc=""
for ord_src in m1 m1m2 m2m1; do
    case "$ord_src" in
    m1)   emit8 "ord_$ord_src" "$IMPD" "$IMPD/m1.c6" ;;
    m1m2) emit8 "ord_$ord_src" "$IMPD" "$IMPD/m1.c6" "$IMPD/m2.c6" ;;
    m2m1) emit8 "ord_$ord_src" "$IMPD" "$IMPD/m2.c6" "$IMPD/m1.c6" ;;
    esac
    ord_rc="$ord_rc $ord_src:$EMITRC8"
    if [ "$EMITRC8" != 0 ] || [ ! -s "$W/ord_$ord_src.c" ]; then
        bad "批次L0 命令行顺序 $ord_src 发射" "rc=$EMITRC8 $(head -1 "$W/ord_$ord_src.emiterr")"
        continue
    fi
    ok "批次L0 命令行顺序 $ord_src 发射 rc=0 且产物非空"
    run99 "ord_$ord_src" 0 'imp2 10 203 25'
done
ord_badn=$(printf '%s\n' $ord_rc | grep -cv ':0$')
if [ "$ord_badn" = 0 ]; then
    ok "批次L0 三种命令行顺序的发射 rc 全 0（顺序无关：${ord_rc}）"
else
    bad "批次L0 三种命令行顺序里有非 0" "rc 序列=${ord_rc}"
fi

# 8.3 三层链 c3.root→c3.mid→c3.leaf：只列根模块，**第二跳**也要补齐。
emit8 chain8 "$IMPD" "$IMPD/c3/root.c6"
if [ "$EMITRC8" != 0 ] || [ ! -s "$W/chain8.c" ]; then
    bad "批次L0 三层链发射" "rc=$EMITRC8 $(head -1 "$W/chain8.emiterr")"
else
    ok "批次L0 三层链只列根模块 c3.root 发射 rc=0（递归补齐到第二跳）"
    tpin8 chain8 "$W/chain8.c" "第三跳的模块有独立分节" 'c3/leaf.c6 ===== */'
    tpin8 chain8 "$W/chain8.c" "最深层函数按自己模块前缀出原型" 'int32_t c3__leaf__leafv(int32_t x);'
    tpin8 chain8 "$W/chain8.c" "中间层的调用点用深层前缀名" 'return c3__leaf__leafv(x) + 100;'
    # 反钉「定义按引用方前缀发」的两种塌法（不复位 cur_unit 就会长成这两个样子）
    tpin8 chain8 "$W/chain8.c" "深层定义不许蹭中间层/根模块前缀" \
        '!:c3__mid__leafv' '!:c3__root__leafv'
    # 数量口径：每一处 leafv 都带 c3__leaf__ 前缀
    ch_all=$(grep -c 'leafv' "$W/chain8.c")
    ch_own=$(grep -c 'c3__leaf__leafv' "$W/chain8.c")
    if [ "$ch_all" != "$ch_own" ]; then
        bad "批次L0 三层链 leafv 前缀没漏半边" "leafv 共 $ch_all 处、带前缀 $ch_own 处"
    else
        ok "批次L0 三层链 $ch_all 处 leafv 全带 c3__leaf__ 前缀"
    fi
    run99 chain8 0 'chain3 112'
fi

# 8.4 环形 import pkg.a↔pkg.b：不破栈不死循环（emit8 带 timeout 60），
# 且**不能**退化成「按只带声明处理」——两边的定义都要在产物里。
emit8 ring8 "$IMPD" "$IMPD/pkg/root.c6"
if [ "$EMITRC8" != 0 ] || [ ! -s "$W/ring8.c" ]; then
    bad "批次L0 环形 import 发射" "rc=$EMITRC8（124=超时，就是死循环/破栈）$(head -1 "$W/ring8.emiterr")"
else
    ok "批次L0 环形 import pkg.a↔pkg.b 发射 rc=0 且不超时（先记账再递归真的破得了环）"
    if grep -q '找不到源文件' "$W/ring8.emiterr"; then
        bad "批次L0 环形 import 退化成「只带声明」" "$(head -1 "$W/ring8.emiterr")"
    else
        ok "批次L0 环形 import 没有「找不到源文件」告警（环上的模块都真被解析了）"
    fi
    tpin8 ring8 "$W/ring8.c" "环两侧的原型都按各模块前缀" \
        'int32_t pkg__a__a_step(int32_t x);' 'int32_t pkg__b__b_step(int32_t x);'
    tpin8 ring8 "$W/ring8.c" "环两侧的**定义**都在产物里（不是只带声明）" \
        '/* module pkg.a */' '/* module pkg.b */' \
        'return 1 + pkg__b__b_step(x - 1);' 'return 1 + pkg__a__a_step(x - 1);'
    # 裸名一处不许有（发了裸名 = 两套名，链接期 multiple definition / 找不到符号）
    ring_bare=$(grep -Ec '(^|[^_[:alnum:]])a_step[[:space:]]*\(|(^|[^_[:alnum:]])b_step[[:space:]]*\(' "$W/ring8.c")
    if [ "$ring_bare" != 0 ]; then
        bad "批次L0 环形 import 产物里还有裸 a_step/b_step" \
            "$(grep -En '(^|[^_[:alnum:]])a_step[[:space:]]*\(|(^|[^_[:alnum:]])b_step[[:space:]]*\(' "$W/ring8.c" | head -1)"
    else
        ok "批次L0 环形 import 产物里没有任何裸 a_step/b_step（前后缀两条路同一套名）"
    fi
    run99 ring8 0 'ring 6 4'
fi

# 8.5 import 找不到源：响亮告警**恰好一次**（两个模块都 import 同一个缺失模块）、
# 仍照常出片、产物仍能严格编译并跑出写死的值。这条同时钉 rc 语义：**0**（不是 1）。
emit8 lost "$IMPD/lost" "$IMPD/lost/l0.c6"
if [ "$EMITRC8" != 0 ] || [ ! -s "$W/lost.c" ]; then
    bad "批次L0 import 缺源的 rc 语义" "rc=$EMITRC8 期望 0，且必须照常出片"
else
    ok "批次L0 import 缺源仍出片且 rc=0（按「import 只带声明」处理）"
    lost_n=$(grep -c '找不到源文件' "$W/lost.emiterr")
    if [ "$lost_n" != 1 ]; then
        bad "批次L0 import 缺源的告警次数" "l1、l2 各 import 一次，告警 $lost_n 条（应为 1）"
    else
        ok "批次L0 import 缺源：两个模块都 import 同一个缺失模块，告警恰好 1 条"
    fi
    tpin8 lost "$W/lost.c" "本体定义仍在产物里" \
        'int32_t l1__l1_v(void)' 'int32_t l2__l2_v(void)'
    tpin8 lost "$W/lost.c" "分节注释保留了那条 import" '/* import nosuch.mod */'
    run99 lost 0 'dupwarn 3'
fi

# ---- 9. N1：spawn 已接通转正控；发射期 TODO 仍须经 pp_locate 反查回真源文件坐标 ----
# spawn 此前是 em_todo，本批接通后旧漂移夹具（第 5 行宏展开出 spawn）改为正控：
# emit rc=0 + 严格 cc -pthread + 运行 rc=0 与 native 一致。
# pp_locate 反查覆盖用一个**仍然** em_todo 的构造保留：`typeof(1 + 2)` 走 AT_TYPEOF，
# 同样写在源文件第 5 行、经 `#include` + 宏 ND_FIRE(...) 展开后落在 pp 缓冲更靠后的
# 行——行号恒等的单文件测不出反查，所以断言仍必须带 include + 宏。
mkdir -p "$W/n1loc"
cat > "$W/n1loc/helpers.h" <<'EOFN1'
#ifndef ND_H
#define ND_H
static int nd_add(int a, int b) { return a + b; }
#endif
EOFN1
cat > "$W/n1loc/drift.c6" <<'EOFN1'
#include "helpers.h"
#define ND_FIRE(expr) spawn expr

int main(void) {
    ND_FIRE(nd_add(1, 2));
    return 0;
}
EOFN1
emit8 n1loc "$W/n1loc" "$W/n1loc/drift.c6"
if [ "$EMITRC8" != 0 ] || [ ! -s "$W/n1loc.c" ]; then
    bad "N1 spawn 漂移夹具现已接通应 emit rc=0 且产物非空" \
        "rc=$EMITRC8 $(head -1 "$W/n1loc.emiterr")"
elif ! strict_cc "$W/n1loc.bin" -pthread -I "$W/n1loc" "$W/n1loc.c"; then
    bad "N1 spawn 产物严格 cc -pthread 编不过" "$(head -2 "$W/cc.err")"
else
    "$W/n1loc.bin" >/dev/null 2>&1
    n1c_rc=$?
    if "$C6C" -I "$W/n1loc" -o "$W/n1loc.nat" "$W/n1loc/drift.c6" \
            >"$W/n1loc.natlog" 2>&1; then
        "$W/n1loc.nat" >/dev/null 2>&1
        n1n_rc=$?
    else
        n1n_rc=99
    fi
    if [ "$n1c_rc" = 0 ] && [ "$n1c_rc" = "$n1n_rc" ]; then
        ok "N1 spawn 现已接通（真线程）：emit rc=0 + 严格 cc -pthread + 运行 rc=0 与 native 一致"
    else
        bad "N1 spawn C99 运行 rc 与 native 不一致" "c99=$n1c_rc native=$n1n_rc"
    fi
fi

cat > "$W/n1loc/drift_todo.c6" <<'EOFN1'
#include "helpers.h"
#define ND_FIRE(expr) typeof(expr)

int main(void) {
    ND_FIRE(1 + 2) v = 0;
    return nd_add(v, 0) + 1;
}
EOFN1
emit8 n1todo "$W/n1loc" "$W/n1loc/drift_todo.c6"
if [ "$EMITRC8" = 0 ] || [ -e "$W/n1todo.c" ]; then
    bad "N1 TODO 反查夹具（typeof 算术表达式）应发射失败且不落产物" \
        "rc=$EMITRC8 artifact=$([ -e "$W/n1todo.c" ] && echo yes || echo no)"
elif grep -F "$W/n1loc/drift_todo.c6:5:5: error: 未支持构造: AT_TYPEOF" \
        "$W/n1todo.emiterr" >/dev/null; then
    ok "N1 发射 TODO 经 pp_locate 反查指回真源文件 5:5（宏展开后缓冲行更靠后）"
else
    bad "N1 发射 TODO 应报真源文件第 5 行（形如 <path>:5:5: error: 未支持构造: AT_TYPEOF）" \
        "$(grep '未支持构造' "$W/n1todo.emiterr" | head -1)"
fi
if grep -E 'drift_todo\.c6:[6-9][0-9]*:[0-9]+: error: 未支持构造|\(buf\)' \
        "$W/n1todo.emiterr" >/dev/null; then
    bad "N1 发射 TODO 漏出缓冲坐标（(buf) 标注或 >=6 的行号 = 反查没生效）" \
        "$(grep -E '未支持构造' "$W/n1todo.emiterr" | head -1)"
else
    ok "N1 发射 TODO 没有 (buf) 标注、没有缓冲行号（反查链真在跑）"
fi

echo "c99-ext: $pass 通过 / $fail 失败"
[ "$fail" -eq 0 ] || exit 1
exit 0
