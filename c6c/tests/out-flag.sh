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

# 子测试会 cd 到临时目录；入口固定工具绝对路径，默认相对 C6C 才可复用。
resolve_tool() {
    _tool=$(command -v "$1") || {
        echo "out-flag: 找不到工具：$1" >&2
        return 1
    }
    case $_tool in
    /*) printf '%s\n' "$_tool" ;;
    *) printf '%s/%s\n' "$(cd "$(dirname "$_tool")" && pwd)" "$(basename "$_tool")" ;;
    esac
}
C6C=$(resolve_tool "${C6C:-./build/c6c}") || exit 1
CC=$(resolve_tool "${CC:-cc}") || exit 1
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

# 3c) 真实 dump/check：std parser 的 S 表达式 AST、真源坐标、严格不写产物。
mkdir -p "$WORK/diag"
printf 'module a.b;\nint add(int x, int y) { return x + y; }\n' > "$WORK/diag/good.c6"
printf 'int main(void) {\n  int x = ;\n  return x;\n}\n' > "$WORK/diag/bad.c6"
"$C6C" --dump-ast -o "$WORK/diag/dump-should-not-exist.c" \
    "$WORK/diag/good.c6" >"$WORK/diag/dump.out" 2>"$WORK/diag/dump.err"
rc=$?
if [ "$rc" = 0 ] && grep -q '^(unit' "$WORK/diag/dump.out" \
   && grep -q '(func' "$WORK/diag/dump.out" \
   && [ ! -e "$WORK/diag/dump-should-not-exist.c" ]; then
    ok "public --dump-ast 由 std AST 输出真实 unit"
else
    bad "public --dump-ast good" "rc=$rc：$(cat "$WORK/diag/dump.err")"
fi
"$C6C" --check -o "$WORK/diag/check-should-not-exist.c" \
    "$WORK/diag/good.c6" >"$WORK/diag/check.out" 2>"$WORK/diag/check.err"
rc=$?
if [ "$rc" = 0 ] && [ ! -e "$WORK/diag/check-should-not-exist.c" ]; then
    ok "public --check good rc0 且不写 C"
else
    bad "public --check good" "rc=$rc：$(cat "$WORK/diag/check.err")"
fi
for mode in --check --dump-ast; do
    "$C6C" "$mode" -o "$WORK/diag/bad-should-not-exist.c" \
        "$WORK/diag/bad.c6" >"$WORK/diag/bad.out" 2>"$WORK/diag/bad.err"
    rc=$?
    if [ "$rc" = 1 ] && grep -Eq 'bad\.c6:2:[0-9]+: error:' "$WORK/diag/bad.err" \
       && [ ! -e "$WORK/diag/bad-should-not-exist.c" ]; then
        ok "public $mode bad rc1、真源位置且无产物"
    else
        bad "public $mode bad" "rc=$rc：$(cat "$WORK/diag/bad.err")"
    fi
done

# 3d) public AST per-file：一次接收多个输入，跨 TU peers 原型参与宿主 cc 链接。
mkdir -p "$WORK/multi" "$WORK/mout"
cat > "$WORK/multi/util.c6" <<'EOF'
int twice(int x) { return x * 2; }
EOF
cat > "$WORK/multi/main.c6" <<'EOF'
int twice(int x);
int main(void) { return twice(21); }
EOF
"$C6C" --emit-c --c99-runtime=inline -o "$WORK/mout" \
    "$WORK/multi/main.c6" "$WORK/multi/util.c6" >"$WORK/multi.log" 2>"$WORK/multi.err"
rc=$?
if [ "$rc" = 0 ] && [ -s "$WORK/mout/main.c" ] && [ -s "$WORK/mout/util.c" ] \
   && grep -q 'twice' "$WORK/mout/main.c" \
   && "$CC" -std=c99 -w "$WORK/mout/main.c" "$WORK/mout/util.c" -o "$WORK/mout/app" \
       >"$WORK/multicc.log" 2>&1; then
    "$WORK/mout/app"; arc=$?
    nrc=125
    if "$C6C" "$WORK/multi/main.c6" "$WORK/multi/util.c6" -o "$WORK/multi/native" \
        >"$WORK/multin.log" 2>&1; then
        "$WORK/multi/native"
        nrc=$?
    fi
    if [ "$arc" = "$nrc" ] && [ "$arc" = 42 ]; then
        ok "public per-file 多输入跨 TU 发射、链接与 native 运行一致"
    else
        bad "public per-file 多输入运行" "ast=$arc native=$nrc"
    fi
else
    bad "public per-file 多输入" "rc=$rc：$(cat "$WORK/multi.err")$(cat "$WORK/multicc.log")"
fi

# shared 按需生成 sidecar，inline/none 不混用语义。
cat > "$WORK/multi/slice.c6" <<'EOF'
int main(void) { int a[4] = {1, 2, 3, 4}; int[:] s = a[1:3]; return s[0] + s[1]; }
EOF
for mode in shared inline none; do
    mkdir -p "$WORK/rt-$mode"
    "$C6C" --emit-c "--c99-runtime=$mode" -o "$WORK/rt-$mode" \
        "$WORK/multi/slice.c6" >"$WORK/rt-$mode.log" 2>"$WORK/rt-$mode.err"
    rc=$?
    if [ "$rc" != 0 ] || [ ! -s "$WORK/rt-$mode/slice.c" ]; then
        bad "public per-file runtime=$mode" "rc=$rc：$(cat "$WORK/rt-$mode.err")"
    elif [ "$mode" = shared ]; then
        if [ -s "$WORK/rt-$mode/c6rt.h" ] && [ -s "$WORK/rt-$mode/c6rt.c" ]; then
            ok "public per-file shared 产生 c6rt.h/c6rt.c sidecar"
        else
            bad "public per-file shared sidecar" "缺失"
        fi
    elif [ ! -e "$WORK/rt-$mode/c6rt.h" ] && [ ! -e "$WORK/rt-$mode/c6rt.c" ]; then
        ok "public per-file runtime=$mode 不产生 sidecar"
    else
        bad "public per-file runtime=$mode" "意外产生 sidecar"
    fi
done

# 同名 basename 冲突在任何发射前退 2：旧文件不改写、也不落另一份半截产物。
mkdir -p "$WORK/conf/a" "$WORK/conf/b" "$WORK/conf/out"
printf 'int fa(void) { return 1; }\n' > "$WORK/conf/a/same.c6"
printf 'int fb(void) { return 2; }\n' > "$WORK/conf/b/same.c6"
printf 'ORIGINAL\n' > "$WORK/conf/out/same.c"
printf 'KEEP\n' > "$WORK/conf/out/keep.c"
"$C6C" --emit-c -o "$WORK/conf/out" "$WORK/conf/a/same.c6" "$WORK/conf/b/same.c6" \
    >"$WORK/conf.log" 2>"$WORK/conf.err"
rc=$?
if [ "$rc" = 2 ] && grep -q '输出路径冲突' "$WORK/conf.err" \
   && [ "$(cat "$WORK/conf/out/same.c")" = ORIGINAL ] \
   && [ "$(cat "$WORK/conf/out/keep.c")" = KEEP ] \
   && [ "$(find "$WORK/conf/out" -type f | wc -l)" = 2 ]; then
    ok "public per-file 同名冲突 rc2、原子失败且不改已有输出"
else
    bad "public per-file 同名冲突" "rc=$rc：$(cat "$WORK/conf.err")"
fi

# 无 -o：per-file 是输入 basename，single-c 仍是 a.c。
mkdir -p "$WORK/default-pf" "$WORK/default-one"
(cd "$WORK/default-pf" && "$C6C" --emit-c "$WORK/hello.c6") \
    >"$WORK/dpf.log" 2>"$WORK/dpf.err"
if [ $? = 0 ] && [ -s "$WORK/default-pf/hello.c" ] && [ ! -e "$WORK/default-pf/a.c" ]; then
    ok "public per-file 无 -o 写输入 basename"
else
    bad "public per-file 无 -o" "$(cat "$WORK/dpf.err")"
fi
(cd "$WORK/default-one" && "$C6C" --emit-c --single-c "$WORK/hello.c6") \
    >"$WORK/done.log" 2>"$WORK/done.err"
if [ $? = 0 ] && [ -s "$WORK/default-one/a.c" ] && [ ! -e "$WORK/default-one/hello.c" ]; then
    ok "public single-c 无 -o 保持 a.c"
else
    bad "public single-c 无 -o" "$(cat "$WORK/done.err")"
fi
"$C6C" --emit-c -o "$WORK/ast-newdir/" "$WORK/hello.c6" \
    >"$WORK/an.log" 2>"$WORK/an.err"
rc=$?
if [ "$rc" = 2 ] && [ ! -e "$WORK/ast-newdir" ]; then
    ok "public per-file 不存在目录 rc2 且不自动创建"
else
    bad "public per-file 不存在目录" "rc=$rc：$(cat "$WORK/an.err")"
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
# 退出码是测试契约的一部分：任何失败都显式返回非零，不依赖末尾命令状态。
if [ "$fail" -ne 0 ]; then
    exit 1
fi
exit 0
