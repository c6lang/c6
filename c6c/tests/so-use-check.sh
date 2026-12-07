#!/bin/sh
# 动态库**消费端**回归：把 `.so` 当链接输入，c6c 能不能出可用的动态可执行文件。
#
# 口径（DESIGN「动态库支持补齐（第 310 轮）」阶段 B1）：
#   * `-L<目录> -l<名字>`：目录里只有 `lib<名字>.so`、没有 `.a` 时解析到它并
#     成功链接；产物是动态可执行文件——`DT_NEEDED libfoo.so`、函数调用走
#     `R_X86_64_JUMP_SLOT`（PLT）、外部数据走 `R_X86_64_COPY`（长度取该 .so
#     dynsym 的 st_size）；`LD_LIBRARY_PATH` 下能跑，退出码符合预期；
#   * 显式给 `.so` 路径（`c6c app.o ./libfoo.so -o app`）同样能链能跑；
#   * `-Wl,-soname=alt.so` 覆盖 `-shared` 的默认 SONAME，依赖方记的
#     `DT_NEEDED` 是那个 SONAME 而不是链接时的路径；
#   * `.a` 与 `.so` 同在一个 `-L` 目录时仍优先 `.a`（静态链接语义不回退）；
#   * 边界：`.so` 与源文件混给仍报「先分别 -c」；`-r` 部分链接遇到 `.so`
#     如实报错。
#
# 全部产物用 c6c 自己编（链 .so 的能力就是被测对象），不依赖系统 cc；
# readelf 缺失时相关断言 skip 而不是 fail。
#
# 运行：
#   C6C=./build/c6c ./tests/so-use-check.sh
set -u

C6C=${C6C:-./build/c6c}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TMPDIR="$WORK/tmp"
export TMPDIR
mkdir -p "$TMPDIR"

pass=0
fail=0
skip=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }
say_skip() { skip=$((skip + 1)); echo "skip $1${2:+：$2}"; }

have() {
    # `command -v` 对同名 shell 函数也返回成功（下面的 readelf 包装就是函数），
    # 先 unset 掉函数再查，才真的在问"这个工具装了没有"。
    ( unset -f "$1" 2>/dev/null; command -v "$1" >/dev/null 2>&1 )
}

# readelf 的输出会按 locale 翻译，统一走 C locale，断言才不跟机器语言变
readelf() { LC_ALL=C command readelf "$@"; }

case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac

summary() {
    echo "c6c 动态库消费回归：通过 $pass / 失败 $fail${skip:+ / 跳过 $skip}"
    [ "$fail" -eq 0 ]
}

# --- 被测库与主程序：函数（JUMP_SLOT）+ 数据（COPY）各一条引用 ---
cat >"$WORK/libfoo.c6" <<'EOF'
int counter = 4;

int add(int a, int b) { return a + b; }
int get(void) { return counter; }
EOF

cat >"$WORK/app.c6" <<'EOF'
extern int counter;

int add(int a, int b);
int get(void);

int main(void)
{
    counter = 3;
    if (add(20, 22) != 42) {
        return 1;
    }
    if (get() != 3) {
        return 2;
    }
    return 0;
}
EOF

if ! "$C6C" -fPIC -c "$WORK/libfoo.c6" -o "$WORK/libfoo.o" >"$WORK/c1.log" 2>&1; then
    bad "编译 libfoo.c6（-fPIC -c）" "$(tail -3 "$WORK/c1.log")"
    summary
    exit 1
fi
if ! "$C6C" -shared "$WORK/libfoo.o" -o "$WORK/libfoo.so" >"$WORK/l1.log" 2>&1; then
    bad "链接 libfoo.so（-shared）" "$(tail -3 "$WORK/l1.log")"
    summary
    exit 1
fi
if ! "$C6C" -c "$WORK/app.c6" -o "$WORK/app.o" >"$WORK/c2.log" 2>&1; then
    bad "编译 app.c6（-c）" "$(tail -3 "$WORK/c2.log")"
    summary
    exit 1
fi

# --- 1. 目录里只有 .so：-L/-l 能解析到它，产物是动态可执行文件 ---
if "$C6C" "$WORK/app.o" -L"$WORK" -lfoo -o "$WORK/app" >"$WORK/link.log" 2>&1; then
    ok "只有 libfoo.so（无 .a）时 -L/-l 链接成功"
    if have readelf; then
        # 依赖记在 SONAME 上，不是链接时的绝对路径
        if readelf -dW "$WORK/app" 2>/dev/null |
                grep -q "NEEDED.*\[libfoo\.so\]"; then
            ok "DT_NEEDED 记的是 libfoo.so（SONAME，不是路径）"
        else
            bad "DT_NEEDED" \
                "$(readelf -dW "$WORK/app" 2>/dev/null | grep -E "NEEDED|SONAME" | tr '\n' ' ')"
        fi
        if readelf -rW --use-dynamic "$WORK/app" 2>/dev/null |
                grep -q "R_X86_64_JUMP_SLOT"; then
            ok "函数调用走 R_X86_64_JUMP_SLOT（PLT 槽）"
        else
            bad "R_X86_64_JUMP_SLOT" \
                "$(readelf -rW --use-dynamic "$WORK/app" 2>&1 | head -3 | tr '\n' ' ')"
        fi
        if readelf -rW --use-dynamic "$WORK/app" 2>/dev/null |
                grep -q "R_X86_64_COPY"; then
            ok "外部数据走 R_X86_64_COPY（复制到可执行文件）"
        else
            bad "R_X86_64_COPY" \
                "$(readelf -rW --use-dynamic "$WORK/app" 2>&1 | head -3 | tr '\n' ' ')"
        fi
    else
        say_skip "NEEDED / JUMP_SLOT / COPY 核对" "没装 readelf"
    fi
    got=$(LD_LIBRARY_PATH="$WORK" "$WORK/app" 2>&1)
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "LD_LIBRARY_PATH 下能跑（退出码 0）"
    else
        bad "动态链接产物运行" "退出码 $rc${got:+，输出『$got』}"
    fi
else
    bad "只有 .so 时 -L/-l 链接" "$(tail -3 "$WORK/link.log" | tr '\n' ' ')"
    say_skip "NEEDED / JUMP_SLOT / COPY / 运行" "链接没成功，无从核对"
fi

# --- 2. 显式给 .so 路径（不走 -l） ---
if "$C6C" "$WORK/app.o" "$WORK/libfoo.so" -o "$WORK/app2" >"$WORK/link2.log" 2>&1; then
    ok "显式 .so 路径链接成功"
    if have readelf; then
        if readelf -dW "$WORK/app2" 2>/dev/null |
                grep -q "NEEDED.*\[libfoo\.so\]"; then
            ok "显式 .so 的 DT_NEEDED 同样记 SONAME"
        else
            bad "显式 .so 的 DT_NEEDED" \
                "$(readelf -dW "$WORK/app2" 2>/dev/null | grep -E "NEEDED" | tr '\n' ' ')"
        fi
    fi
    got=$(LD_LIBRARY_PATH="$WORK" "$WORK/app2" 2>&1)
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "显式 .so 产物能跑（退出码 0）"
    else
        bad "显式 .so 产物运行" "退出码 $rc${got:+，输出『$got』}"
    fi
else
    bad "显式 .so 路径链接" "$(tail -3 "$WORK/link2.log" | tr '\n' ' ')"
    say_skip "显式 .so 的 NEEDED / 运行" "链接没成功，无从核对"
fi

# --- 3. -Wl,-soname=alt.so：SONAME 用别名，依赖方按它记（不记路径） ---
if "$C6C" -shared -Wl,-soname=alt.so "$WORK/libfoo.o" -o "$WORK/whatever.so" \
        >"$WORK/son.log" 2>&1; then
    if have readelf; then
        if readelf -dW "$WORK/whatever.so" 2>/dev/null |
                grep -q "SONAME.*\[alt\.so\]"; then
            ok "DT_SONAME 是 alt.so（不随输出文件名 whatever.so）"
        else
            bad "DT_SONAME（-Wl,-soname）" \
                "$(readelf -dW "$WORK/whatever.so" 2>/dev/null |
                    grep -i soname | head -1)"
        fi
        # 消费端只认 SONAME：NEEDED 该是 alt.so，而不是 whatever.so 的路径
        if "$C6C" "$WORK/app.o" "$WORK/whatever.so" -o "$WORK/app3" \
                >"$WORK/link3.log" 2>&1; then
            if readelf -dW "$WORK/app3" 2>/dev/null |
                    grep -q "NEEDED.*\[alt\.so\]"; then
                ok "依赖方记 DT_NEEDED alt.so（用 SONAME 而不是路径）"
            else
                bad "依赖方的 DT_NEEDED" \
                    "$(readelf -dW "$WORK/app3" 2>/dev/null |
                        grep -E "NEEDED" | tr '\n' ' ')"
            fi
        else
            bad "链带 SONAME 别名库的 .so" "$(tail -3 "$WORK/link3.log" | tr '\n' ' ')"
            say_skip "依赖方的 DT_NEEDED" "链接没成功，无从核对"
        fi
    else
        say_skip "DT_SONAME / 依赖方 NEEDED" "没装 readelf"
    fi
else
    bad "-Wl,-soname=alt.so" "$(tail -3 "$WORK/son.log" | tr '\n' ' ')"
    say_skip "DT_SONAME / 依赖方 NEEDED" "库没建出来，无从核对"
fi

# --- 4. .a 与 .so 同目录：仍优先 .a（静态语义不回退） ---
# 两边定义同名 which()，返回不同的值：.a 版返回 1，.so 版返回 2，靠退出码区分。
cat >"$WORK/prio_a.c6" <<'EOF'
int which(void) { return 1; }
EOF
cat >"$WORK/prio_s.c6" <<'EOF'
int which(void) { return 2; }
EOF
cat >"$WORK/prio_app.c6" <<'EOF'
int which(void);

int main(void) { return which(); }
EOF
mkdir -p "$WORK/prio"
if have ar &&
        "$C6C" -c "$WORK/prio_a.c6" -o "$WORK/prio_a.o" >"$WORK/p1.log" 2>&1 &&
        "$C6C" -fPIC -c "$WORK/prio_s.c6" -o "$WORK/prio_s.o" >"$WORK/p2.log" 2>&1 &&
        "$C6C" -shared "$WORK/prio_s.o" -o "$WORK/prio/libprio.so" >"$WORK/p3.log" 2>&1 &&
        ar crs "$WORK/prio/libprio.a" "$WORK/prio_a.o" >"$WORK/p4.log" 2>&1 &&
        "$C6C" -c "$WORK/prio_app.c6" -o "$WORK/prio_app.o" >"$WORK/p5.log" 2>&1; then
    if "$C6C" "$WORK/prio_app.o" -L"$WORK/prio" -lprio -o "$WORK/app_prio" \
            >"$WORK/p6.log" 2>&1; then
        "$WORK/app_prio"
        rc=$?
        if [ "$rc" = 1 ]; then
            ok ".a 与 .so 同目录时优先 .a（先跑 .a 版 which()）"
        else
            bad ".a 优先" "退出码 $rc（.a 版是 1，.so 版是 2）"
        fi
        if have readelf; then
            if readelf -dW "$WORK/app_prio" 2>/dev/null |
                    grep -q "NEEDED.*\[libprio\.so\]"; then
                bad ".a 优先的产物" "仍有 DT_NEEDED libprio.so（说明选了 .so）"
            else
                ok "选 .a 的产物没有对 libprio.so 的 NEEDED（静态链接）"
            fi
        fi
    else
        bad ".a 与 .so 同目录时链接" "$(tail -3 "$WORK/p6.log" | tr '\n' ' ')"
        say_skip ".a 优先的产物核对" "链接没成功，无从核对"
    fi
else
    say_skip ".a 与 .so 同目录时优先 .a" "本机没有 ar 或 fixture 编译失败"
fi

# --- 5. 边界：.so 与源文件混给 → 仍要「先分别 -c」 ---
"$C6C" "$WORK/app.c6" "$WORK/libfoo.so" -o "$WORK/mix" >"$WORK/mix.log" 2>&1
rc=$?
if [ "$rc" != 0 ] && grep -q "先分别 -c" "$WORK/mix.log"; then
    ok ".so 与源文件混给仍报「先分别 -c」"
else
    bad ".so 与源文件混给" "退出码 $rc（应非 0 且点出先 -c）：$(tail -2 "$WORK/mix.log" | tr '\n' ' ')"
fi

# --- 6. 边界：-r 部分链接遇到 .so → 如实报错 ---
"$C6C" -r "$WORK/app.o" "$WORK/libfoo.so" -o "$WORK/part.o" >"$WORK/part.log" 2>&1
rc=$?
if [ "$rc" != 0 ] && grep -qi -- "\.so\|动态" "$WORK/part.log"; then
    ok "-r 部分链接遇到 .so 如实报错"
else
    bad "-r 遇到 .so" "退出码 $rc：$(tail -2 "$WORK/part.log" | tr '\n' ' ')"
fi

summary