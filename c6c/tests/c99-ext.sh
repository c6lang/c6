#!/bin/sh
# c6c99 一期「c6 扩展」回归：切片 T[:]、foreach（数组/切片迭代）、方法 mangle，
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
C6C99=${C6C99:-$ROOT/c6c/build/c6c99}
C6C=${C6C:-$ROOT/c6c/build/c6c}
CC=${CC:-cc}
BENCH="$ROOT/c6c/bench/c99"

if [ ! -x "$C6C99" ]; then
    echo "c99-ext: 找不到可执行的 c6c99：$C6C99" >&2
    exit 1
fi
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
    "$C6C99" --emit-c99 -o "$d/" "$2" >"$W/pf.emit" 2>&1 || return 1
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
    "$C6C99" --emit-c99 --single-c -o "$d/x.c" "$2" >"$W/sf.emit" 2>&1 || return 1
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
"$C6C99" --emit-c99 -o "$W/tuout/" "$W/tu_a.c6" "$W/tu_b.c6" \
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

# 未支持构造必须显式报错（退出非 0、不落错误语义 C）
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
    rm -f "$W/u.c" "$W/u.emit"
    "$C6C99" --emit-c99 --single-c -o "$W/u.c" "$W/u.c6" \
        >"$W/u.out" 2>"$W/u.err"
    urc=$?
    if [ "$urc" != 0 ] && [ ! -e "$W/u.c" ] \
        && grep -q '未支持构造' "$W/u.err"; then
        ok "闭包未支持构造显式报错（$u）"
    else
        bad "闭包未支持构造应报错（$u）" \
            "rc=$urc out=$([ -e "$W/u.c" ] && echo yes || echo no)"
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
"$C6C99" --emit-c99 --single-c --no-bounds -o "$W/nb/x.c" "$W/rng.c6" \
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
"$C6C99" --emit-c99 -o "$W/rt/" "$W/rng.c6" >"$W/rt.emit" 2>&1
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
"$C6C99" --emit-c99 -o "$W/rt2/" "$W/only_ef.c6" >"$W/rt2.emit" 2>&1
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
"$C6C99" --emit-c99 -o "$W/none/" --c99-runtime=none "$W/rng.c6" \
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
"$C6C99" --c99-runtime=bogus "$W/rng.c6" >"$W/bad.out" 2>"$W/bad.err"
rc=$?
if [ "$rc" = 2 ]; then
    ok "--c99-runtime 非法取值退出 2"
else
    bad "--c99-runtime 非法取值退出 2" "rc=$rc"
fi

echo "c99-ext: $pass 通过 / $fail 失败"
[ "$fail" -eq 0 ] || exit 1
exit 0
