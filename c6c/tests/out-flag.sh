#!/bin/sh
# `-o` 的路径语义回归：目录只能给"只出文件"的模式，链接模式必须给文件。
#
# 口径（issue 7）：
#   * 链接模式（默认，出可执行文件）的 `-o` 必须是**文件**路径。给一个已存在的
#     目录（带不带尾斜杠都算）要退出 2 并报错，不能悄悄在目录里造文件、更不能
#     把目录名当可执行文件写；
#   * 目录不存在时不能替用户 `mkdir`，报"输出目录不存在"、退出 2；
#   * `-c` / `-S` / `--emit-c` / `--emit-llvm` 允许 `-o` 给**已有目录**，
#     产物名取输入文件的 basename（`hello.o` / `hello.s` / `hello.c` /
#     `hello.ll`），这一条是正常路径，别在修 issue 7 时误伤。
#
# 上面口径里出现的 `--emit-c`（循环项、期望产物名，以及第 1 节 grep 的**硬编码
# 中文诊断整句**）都从 c6c/tests/emit-backend.inc 取值：`C6_EMIT_BACKEND` 一切换
# 就一起跟上，不会只改实现漏改断言（详见 docs/design/c99-legacy-removal.md §2.3）。
#
# 运行：
#   C6C=./build/c6c ./tests/out-flag.sh
set -u

C6C=${C6C:-./build/c6c}
# 旗子名与硬编码诊断文本的唯一取值处（切换 C6_EMIT_BACKEND 时不用逐处找）。
# legacy（默认）展开后与本文件之前的 grep 串 / 循环项 / 期望产物名逐字节相同。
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

cat > "$WORK/hello.c6" <<'EOF'
int main(void) { return 0; }
EOF
mkdir -p "$WORK/outdir"

# 1) 链接模式：-o 给已存在的目录（带/不带尾斜杠）→ 退出 2 + 明确诊断
for arg in "$WORK/outdir" "$WORK/outdir/"; do
    rm -rf "$WORK/outdir"
    mkdir -p "$WORK/outdir"
    "$C6C" -o "$arg" "$WORK/hello.c6" >"$WORK/o.log" 2>"$WORK/o.err"
    rc=$?
    if [ "$rc" = 2 ] && grep -q -- "$EMIT_DIAG_O_DIR" \
            "$WORK/o.err"; then
        ok "链接模式 -o 给目录（$(basename "$arg")）明确拒绝"
    else
        bad "链接模式 -o 给目录（$(basename "$arg")）" \
            "退出码 $rc：$(cat "$WORK/o.err")$(cat "$WORK/o.log")"
    fi
    # 目录里不能多出任何东西（尤其不能把 hello 写成 hello 目录名）
    if [ -z "$(ls -A "$WORK/outdir")" ]; then
        ok "目录里没有留下输出（$(basename "$arg")）"
    else
        bad "目录里没有留下输出（$(basename "$arg")）" \
            "多出：$(ls -A "$WORK/outdir")"
    fi
done

# 2) 链接模式：-o 给不存在的目录 → 退出 2、报不存在、不创建目录
"$C6C" -o "$WORK/newdir/" "$WORK/hello.c6" >"$WORK/n.log" 2>"$WORK/n.err"
rc=$?
if [ "$rc" = 2 ] && grep -q "输出目录 '$WORK/newdir/' 不存在" "$WORK/n.err"; then
    ok "链接模式 -o 给不存在的目录报错"
else
    bad "链接模式 -o 给不存在的目录" "退出码 $rc：$(cat "$WORK/n.err")"
fi
if [ ! -e "$WORK/newdir" ]; then
    ok "不替用户创建目录"
else
    bad "不替用户创建目录" "$WORK/newdir 被创建了"
fi

# 3) 只出文件的模式允许目录：-c / $EMIT_FLAG_NAME / --emit-llvm
for mode in -c "$EMIT_FLAG_NAME" --emit-llvm; do
    rm -rf "$WORK/outdir"
    mkdir -p "$WORK/outdir"
    "$C6C" "$mode" -o "$WORK/outdir" "$WORK/hello.c6" \
        >"$WORK/d.log" 2>"$WORK/d.err"
    rc=$?
    case "$mode" in
    -c) want="$WORK/outdir/hello.o" ;;
    "$EMIT_FLAG_NAME") want="$WORK/outdir/hello.$EMIT_C_EXT" ;;
    --emit-llvm) want="$WORK/outdir/hello.ll" ;;
    esac
    if [ "$rc" = 0 ] && [ -f "$want" ]; then
        ok "$mode -o 给目录（落在 $(basename "$want")）"
    else
        bad "$mode -o 给目录" "退出码 $rc，缺 $(basename "$want")：$(cat "$WORK/d.err")"
    fi
done

# 3b) 切默认后的布局钉：输入在子目录、或声明 module a.b，都必须沿用 c6c
#     的 basename 拍平，不能变成独立 c6c99 的保留层级/按 module 改名。
rm -rf "$WORK/outdir"
mkdir -p "$WORK/outdir" "$WORK/nested/src" "$WORK/nested/mod"
cat > "$WORK/nested/src/types.c6" <<'EOF'
int main(void) { return 0; }
EOF
"$C6C" "$EMIT_FLAG_NAME" -o "$WORK/outdir" "$WORK/nested/src/types.c6" \
    >"$WORK/subdir.log" 2>"$WORK/subdir.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$WORK/outdir/types.c" ] \
   && [ ! -e "$WORK/outdir/src/types.c" ] && [ ! -e "$WORK/outdir/nested/src/types.c" ]; then
    ok "$EMIT_FLAG_NAME -o 目录：子目录输入按 basename 拍平"
else
    bad "$EMIT_FLAG_NAME 子目录输入布局" "rc=$rc：$(cat "$WORK/subdir.err")"
fi
cat > "$WORK/nested/mod/a_b.c6" <<'EOF'
module a.b;
int main(void) { return 0; }
EOF
"$C6C" "$EMIT_FLAG_NAME" -o "$WORK/outdir" "$WORK/nested/mod/a_b.c6" \
    >"$WORK/module.log" 2>"$WORK/module.err"
rc=$?
if [ "$rc" = 0 ] && [ -f "$WORK/outdir/a_b.c" ] \
   && [ ! -e "$WORK/outdir/a/b.c" ] && [ ! -e "$WORK/outdir/mod/a_b.c" ]; then
    ok "$EMIT_FLAG_NAME -o 目录：module a.b 仍按输入 basename 拍平"
else
    bad "$EMIT_FLAG_NAME module 输入布局" "rc=$rc：$(cat "$WORK/module.err")"
fi

# 4) 不存在的目录对 -c 同样不创建（别只在链接模式修）
"$C6C" -c -o "$WORK/newdir2/" "$WORK/hello.c6" >"$WORK/c.log" 2>"$WORK/c.err"
rc=$?
if [ "$rc" = 2 ] && grep -q "输出目录 '$WORK/newdir2/' 不存在" "$WORK/c.err" \
   && [ ! -e "$WORK/newdir2" ]; then
    ok "-c -o 给不存在的目录：报错且不创建"
else
    bad "-c -o 给不存在的目录" "退出码 $rc：$(cat "$WORK/c.err")"
fi

# 5) 正常路径：-o 给文件仍然出可执行文件、能跑
"$C6C" -o "$WORK/hello" "$WORK/hello.c6" >"$WORK/h.log" 2>"$WORK/h.err"
rc=$?
if [ "$rc" = 0 ] && [ -x "$WORK/hello" ] && "$WORK/hello"; then
    ok "链接模式 -o 给文件（对照）"
else
    bad "链接模式 -o 给文件" "退出码 $rc：$(cat "$WORK/h.err")"
fi

echo "c6c -o 路径语义回归：通过 $pass / 失败 $fail"
[ "$fail" -eq 0 ]
