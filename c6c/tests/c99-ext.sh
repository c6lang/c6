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

# ---- 1. 三个 bench 语料：切片 / foreach / 方法 ----
parity slice   "$BENCH/slice.c6"
parity foreach "$BENCH/foreach.c6"
parity methods "$BENCH/methods.c6"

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
