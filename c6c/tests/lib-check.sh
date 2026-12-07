#!/bin/sh
# `-pthread` 与外部静态库（`-L` / `-l` / 显式 `.a`）回归。
#
# 口径（main.c6 的 M_LINK 分支 + src/arlib.c6）：
#   * `-pthread` 任何模式都接受，只预定义 `_REENTRANT`（不链 libpthread，
#     线程面由 lib/rt.c6 自带）；`-D_REENTRANT=0` 能覆盖、`-U_REENTRANT` 能取消；
#   * 输入是 `.o`（完整链接）时，`-l名字` 按 `-L目录`（按命令行顺序，最后当前
#     目录）找 `lib名字.a`，把归档成员展开成临时 .o 交给链接器；
#     `-l 名字` / `-L 目录` 分开写也行；
#   * 只找到 `.so` 时 `-l名字` 也解析到它（动态链接语义由 tests/so-use-check.sh
#     覆盖）；`.a` 在时仍优先 `.a`；找不到要报搜索过的目录，退出 2；
#   * 普通归档（`ar crs`）与 thin 归档（`ar crsT`）都支持；显式 `.a` 输入在
#     完整链接里也展开；
#   * 成员**全部**进链接（等价 --whole-archive），所以两个成员定义同一个强
#     符号会报"重复定义"——这条是已知口径，用例钉住它；
#   * 源文件直接出 ELF 的模式（-c / -run / 默认）里 `-l` 仍"收下不生效"
#     （regression.sh 的 `-lm` 依赖这条），不静默改变产物；
#   * 临时成员文件必须清理干净（$TMPDIR 里不留 c6c-ar-*）。
#
# 运行：
#   C6C=./build/c6c ./tests/lib-check.sh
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

have() { command -v "$1" >/dev/null 2>&1; }
case "$C6C" in
/*) ;;
*) C6C="$(pwd)/$C6C" ;;
esac
# fixture 按 c6c 目录定位（脚本从 c6c/ 下跑）
HERE=$(cd "$(dirname "$0")" && pwd)
MOD="$HERE/lib_mod.c6"
MAIN="$HERE/lib_main.c6"
if [ ! -f "$MOD" ] || [ ! -f "$MAIN" ]; then
    echo "c6c: 缺 fixture（$MOD / $MAIN）" >&2
    exit 1
fi

if ! have ar; then
    echo "c6c: 没有 ar，-l 静态归档用例无法执行" >&2
    exit 1
fi

# --- 1. fixture 编成 .o ---
if "$C6C" -c -nostdlib -o "$WORK/lib_mod.o" "$MOD" >"$WORK/mod.log" 2>&1; then
    ok "fixture lib_mod.c6 -c 出 .o"
else
    bad "fixture lib_mod.c6 -c 出 .o" "$(cat "$WORK/mod.log")"
fi
if "$C6C" -c -nostdlib -o "$WORK/lib_main.o" "$MAIN" >"$WORK/main.log" 2>&1; then
    ok "fixture lib_main.c6 -c 出 .o"
else
    bad "fixture lib_main.c6 -c 出 .o" "$(cat "$WORK/main.log")"
fi
if ! ar crs "$WORK/libfoo.a" "$WORK/lib_mod.o" >"$WORK/ar.log" 2>&1; then
    bad "ar crs libfoo.a" "$(cat "$WORK/ar.log")"
fi

# --- 2. 正常路径：-L<目录> -l<名字> → 可执行文件 → 退出码 0 ---
if "$C6C" "$WORK/lib_main.o" -L"$WORK" -lfoo -o "$WORK/app" \
        >"$WORK/link.log" 2>&1; then
    "$WORK/app"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "链接静态库并运行（退出码 0）"
    else
        bad "链接静态库并运行" "退出码 $rc（应为 0）"
    fi
else
    bad "链接静态库" "$(cat "$WORK/link.log")"
fi

# --- 3. `-L 目录` / `-l 名字` 分开写 ---
if "$C6C" "$WORK/lib_main.o" -L "$WORK" -l foo -o "$WORK/app2" \
        >"$WORK/link2.log" 2>&1; then
    "$WORK/app2"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "-L / -l 分开写"
    else
        bad "-L / -l 分开写" "退出码 $rc"
    fi
else
    bad "-L / -l 分开写" "$(cat "$WORK/link2.log")"
fi

# --- 4. -L 顺序：第一个目录没有，第二个目录有 ---
mkdir -p "$WORK/d1" "$WORK/d2"
cp "$WORK/libfoo.a" "$WORK/d2/liborder.a"
if "$C6C" "$WORK/lib_main.o" -L"$WORK/d1" -L"$WORK/d2" -lorder \
        -o "$WORK/app3" >"$WORK/link3.log" 2>&1; then
    "$WORK/app3"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "按 -L 顺序找到第二个目录里的库"
    else
        bad "按 -L 顺序找到第二个目录里的库" "退出码 $rc"
    fi
else
    bad "按 -L 顺序找到第二个目录里的库" "$(cat "$WORK/link3.log")"
fi

# --- 5. 前面目录只有 .so、后面目录有 .a：仍用 .a（c6c 只链静态） ---
: >"$WORK/d1/liborder.so"
if "$C6C" "$WORK/lib_main.o" -L"$WORK/d1" -L"$WORK/d2" -lorder \
        -o "$WORK/app4" >"$WORK/link4.log" 2>&1; then
    "$WORK/app4"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok ".so 在前、.a 在后时仍用 .a"
    else
        bad ".so 在前、.a 在后时仍用 .a" "退出码 $rc"
    fi
else
    bad ".so 在前、.a 在后时仍用 .a" "$(cat "$WORK/link4.log")"
fi

# --- 6. 缺库：退出 2，报出搜索过的目录 ---
"$C6C" "$WORK/lib_main.o" -L"$WORK/missing" -lmissing -o "$WORK/x" \
    >"$WORK/miss.log" 2>"$WORK/miss.err"
rc=$?
if [ "$rc" = 2 ] && grep -q "找不到库 -lmissing" "$WORK/miss.err" \
        && grep -q "$WORK/missing" "$WORK/miss.err"; then
    ok "缺库退出 2 且列出搜索目录"
else
    bad "缺库退出 2 且列出搜索目录" "退出码 $rc：$(cat "$WORK/miss.err")"
fi

# --- 7. 只有 .so：-l 能解析到它（动态链接语义由 tests/so-use-check.sh 覆盖） ---
# 这条以前是「只找到 .so 就明确拒绝（只支持静态 .a）」；消费端接上 .so 之后
# 口径翻面：`-L` 里没有 `.a`、只有 `libbar.so` 时 `-lbar` 要解析成功，产物是
# 动态可执行文件（有对 libbar.so 的 DT_NEEDED）。同一目录里 `.a` 优先的顺序
# 不变（用例 5 钉住）。
mkdir -p "$WORK/soon"
if "$C6C" -fPIC -c -nostdlib -o "$WORK/libbar_pic.o" "$MOD" >"$WORK/so_c.log" 2>&1 \
   && "$C6C" -shared "$WORK/libbar_pic.o" -o "$WORK/soon/libbar.so" \
        >"$WORK/so_s.log" 2>&1; then
    "$C6C" "$WORK/lib_main.o" -L"$WORK/soon" -lbar -o "$WORK/y" \
        >"$WORK/so.log" 2>"$WORK/so.err"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "只有 .so 时 -l 能解析到它（不再报只支持静态 .a）"
        if have readelf; then
            if readelf -dW "$WORK/y" 2>/dev/null |
                    grep -q "NEEDED.*\[libbar\.so\]"; then
                ok "只有 .so 的产物是动态的（DT_NEEDED libbar.so）"
            else
                bad "只有 .so 的产物" "没有对 libbar.so 的 NEEDED"
            fi
        else
            say_skip "只有 .so 的产物是否动态" "没装 readelf"
        fi
    else
        bad "只有 .so 时 -l 能解析到它" "退出码 $rc：$(cat "$WORK/so.err")"
    fi
else
    bad "只有 .so 时 -l 能解析到它" "建 libbar.so 失败：$(tail -2 "$WORK/so_s.log" 2>/dev/null | tr '\n' ' ')"
fi

# --- 8. 显式 .a 输入（完整链接里也展开成员） ---
if "$C6C" "$WORK/lib_main.o" "$WORK/libfoo.a" -o "$WORK/app5" \
        >"$WORK/link5.log" 2>&1; then
    "$WORK/app5"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "显式 .a 输入进完整链接"
    else
        bad "显式 .a 输入进完整链接" "退出码 $rc"
    fi
else
    bad "显式 .a 输入进完整链接" "$(cat "$WORK/link5.log")"
fi

# --- 9. thin 归档（ar crsT）：成员是外部路径，直接交给链接器 ---
cat >"$WORK/thin_extra.c6" <<'EOF'
int thin_unused(void) { return 9; }
EOF
if "$C6C" -c -nostdlib -o "$WORK/thin_extra.o" "$WORK/thin_extra.c6" \
        >"$WORK/thin_extra.log" 2>&1 \
   && ( cd "$WORK" && ar crsT libthin.a lib_mod.o thin_extra.o ) \
        >"$WORK/thin_ar.log" 2>&1; then
    if "$C6C" "$WORK/lib_main.o" -L"$WORK" -lthin -o "$WORK/app6" \
            >"$WORK/link6.log" 2>&1; then
        "$WORK/app6"
        rc=$?
        if [ "$rc" = 0 ]; then
            ok "thin 归档（ar crsT）成员直接链接"
        else
            bad "thin 归档（ar crsT）成员直接链接" "退出码 $rc"
        fi
    else
        bad "thin 归档（ar crsT）成员直接链接" "$(cat "$WORK/link6.log")"
    fi
else
    say_skip "thin 归档（ar crsT）" "本机 ar 不支持 T 或 fixture 编译失败"
fi

# --- 10. 全成员进链接 → 两个成员同强符号会报"重复定义"（已知口径） ---
cat >"$WORK/dup_a.c6" <<'EOF'
int dup_fn(void) { return 1; }
EOF
cat >"$WORK/dup_b.c6" <<'EOF'
int dup_fn(void) { return 2; }
EOF
cat >"$WORK/dup_main.c6" <<'EOF'
int dup_fn(void);
int main(void) { return dup_fn() - 1; }
EOF
if "$C6C" -c -nostdlib -o "$WORK/dup_a.o" "$WORK/dup_a.c6" \
        >"$WORK/dup_a.log" 2>&1 \
   && "$C6C" -c -nostdlib -o "$WORK/dup_b.o" "$WORK/dup_b.c6" \
        >"$WORK/dup_b.log" 2>&1 \
   && "$C6C" -c -nostdlib -o "$WORK/dup_main.o" "$WORK/dup_main.c6" \
        >"$WORK/dup_main.log" 2>&1 \
   && ar crs "$WORK/libdup.a" "$WORK/dup_a.o" "$WORK/dup_b.o" \
        >"$WORK/dup_ar.log" 2>&1; then
    "$C6C" "$WORK/dup_main.o" -L"$WORK" -ldup -o "$WORK/dupapp" \
        >"$WORK/dup_l.log" 2>"$WORK/dup_l.err"
    rc=$?
    if [ "$rc" = 2 ] && grep -q "重复定义 'dup_fn'" "$WORK/dup_l.err"; then
        ok "全成员进链接：重复强符号如实报错"
    else
        bad "全成员进链接：重复强符号如实报错" \
            "退出码 $rc：$(cat "$WORK/dup_l.err")"
    fi
else
    bad "全成员进链接：重复强符号如实报错" "fixture 编译/打包失败"
fi

# --- 11. -l 后面缺库名：用法错误 ---
"$C6C" "$WORK/lib_main.o" -l >"$WORK/nol.log" 2>"$WORK/nol.err"
rc=$?
if [ "$rc" = 2 ] && grep -q -- "-l 后面缺库名" "$WORK/nol.err"; then
    ok "-l 缺库名报用法错误"
else
    bad "-l 缺库名报用法错误" "退出码 $rc：$(cat "$WORK/nol.err")"
fi

# --- 12. -pthread：定义 _REENTRANT（0），不定义时走 7 ---
cat >"$WORK/pt.c6" <<'EOF'
#ifdef _REENTRANT
int main(void) { return 0; }
#else
int main(void) { return 7; }
#endif
EOF
"$C6C" -pthread -run "$WORK/pt.c6" >"$WORK/pt.log" 2>&1
rc=$?
if [ "$rc" = 0 ]; then
    ok "-pthread -run 定义 _REENTRANT（退出码 0）"
else
    bad "-pthread -run 定义 _REENTRANT" "退出码 $rc（应为 0）"
fi
"$C6C" -run "$WORK/pt.c6" >"$WORK/pt2.log" 2>&1
rc=$?
if [ "$rc" = 7 ]; then
    ok "不带 -pthread 的对照（退出码 7）"
else
    bad "不带 -pthread 的对照" "退出码 $rc（应为 7）"
fi
if "$C6C" -pthread -c -o "$WORK/pt.o" "$WORK/pt.c6" >"$WORK/ptc.log" 2>&1; then
    ok "-pthread -c 不报未知选项"
else
    bad "-pthread -c 不报未知选项" "$(cat "$WORK/ptc.log")"
fi
# -D/-U 的先后语义保持不变
"$C6C" -pthread -D_REENTRANT=0 -run "$WORK/pt.c6" >"$WORK/ptd.log" 2>&1
rc=$?
if [ "$rc" = 0 ]; then
    ok "-pthread 后 -D_REENTRANT=0 仍能覆盖"
else
    bad "-pthread 后 -D_REENTRANT=0 仍能覆盖" "退出码 $rc"
fi
"$C6C" -pthread -U_REENTRANT -run "$WORK/pt.c6" >"$WORK/ptu.log" 2>&1
rc=$?
if [ "$rc" = 7 ]; then
    ok "-pthread 后 -U_REENTRANT 仍能取消"
else
    bad "-pthread 后 -U_REENTRANT 仍能取消" "退出码 $rc"
fi

# --- 13. 源文件 + -l 照旧收下不生效（root tests/regression.sh 的 -lm 依赖） ---
cat >"$WORK/srcmain.c6" <<'EOF'
int main(void) { return 0; }
EOF
if "$C6C" "$WORK/srcmain.c6" -lm -o "$WORK/srcapp" >"$WORK/lm.log" 2>&1; then
    "$WORK/srcapp"
    rc=$?
    if [ "$rc" = 0 ]; then
        ok "源文件 + -lm 照旧收下不生效"
    else
        bad "源文件 + -lm 照旧收下不生效" "退出码 $rc"
    fi
else
    bad "源文件 + -lm 照旧收下不生效" "$(cat "$WORK/lm.log")"
fi

# --- 14. 临时成员文件清理干净（成功/失败路径都跑过了） ---
nleft=$(find "$TMPDIR" -name 'c6c-ar-*' 2>/dev/null | wc -l | tr -d ' ')
if [ "$nleft" = 0 ]; then
    ok "临时成员文件清理干净"
else
    bad "临时成员文件清理干净" "残留 $nleft 个文件"
fi

echo "c6c -pthread / -L / -l 静态库回归：通过 $pass / 失败 $fail${skip:+ / 跳过 $skip}"
[ "$fail" = 0 ]
