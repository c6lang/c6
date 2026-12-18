#!/bin/sh
# c6c 单元测试统一入口（check-all / fast 都走这一条）。
#
# 用法（工作目录随意，脚本自己按 ROOT 定位）：
#   C6C=c6c/build/c6c ROOT=. tests/unit/run.sh
#
# 覆盖三块：
#   1. 编译器内置自测：`--type-selftest`（类型表）与 `--ir-selftest`（IR 编码）；
#   2. IR dump 稳定：两次 `--ir-demo` 必须逐字节相同（IR 是契约）；
#   3. `tests/unit/cases/*.c6`：每份是一个自断言程序，退出码 0 = 通过。
#      同名 `.meta` 里写 `backends=native c99 llvm` 时三个后端各跑一遍
#      （c99 要宿主 cc、llvm 要 clang + tcc/libtcc1.a，缺了就如实 SKIP）。
#
# 加一个单元测试：把自断言的 `.c6` 放进 cases/ 就行，不需要改 CMake 和 CI。
#
# c99 分支已切到进程内 AST：`c6c --emit-c --single-c`；取值口径与 c6c 的四条
# 门禁共用 c6c/tests/emit-backend.inc。legacy 不再是可选实现。
set -u

C6C=${C6C:-./c6c/build/c6c}
ROOT=${ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}
CASE_DIR=$ROOT/tests/unit/cases
CC=${C99CC:-gcc}
LLVMCC=${LLVMCC:-clang}
# 后端开关 + 「程序/旗子/扩展名/编译口径」表：与 c6c 那四条门禁共用同一处取值，
# 避免阶段 F 切默认时漏改（唯一来源 c6c/tests/emit-backend.inc）。
# legacy 分支展开后与本轮之前的命令行、判定文本逐字节相同。
[ -f "$ROOT/c6c/tests/emit-backend.inc" ] || { echo "c6c: 缺少后端取值表 $ROOT/c6c/tests/emit-backend.inc" >&2; exit 1; }
. "$ROOT/c6c/tests/emit-backend.inc"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
skip=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1${2:+：$2}"; }
skp() { skip=$((skip + 1)); echo "SKIP $1（$2）"; }

# --- 1. 内置自测 ---------------------------------------------------------
if out=$("$C6C" --type-selftest 2>&1); then
    ok "内置自测：类型表"
else
    bad "内置自测：类型表" "$(printf '%s' "$out" | tail -2)"
fi
if out=$("$C6C" --ir-selftest 2>&1); then
    ok "内置自测：IR 编码"
else
    bad "内置自测：IR 编码" "$(printf '%s' "$out" | tail -2)"
fi

# --- 2. IR dump 稳定 -----------------------------------------------------
if "$C6C" --ir-demo >"$WORK/ir1.txt" 2>&1 && "$C6C" --ir-demo >"$WORK/ir2.txt" 2>&1; then
    if cmp -s "$WORK/ir1.txt" "$WORK/ir2.txt"; then
        ok "IR dump 稳定（两次 --ir-demo 逐字节相同）"
    else
        bad "IR dump 不稳定" "两次输出不一致"
    fi
else
    bad "IR dump" "--ir-demo 跑不起来"
fi

# --- 3. cases/*.c6 -------------------------------------------------------
run_case_backend() { # $1=case $2=backend $3=可执行文件
    name=$(basename "$1" .c6)
    "$3" >"$WORK/$name.$2.stdout" 2>"$WORK/$name.$2.stderr"
    rc=$?
    printf '%s\n' "$rc" >"$WORK/$name.$2.rc"
    # stdout 是跨后端契约；stderr 仍归各后端自己，避免宿主 cc/运行库的
    # 平台性诊断文本混进比较。每条腿成功都单独留账，最后统一 diff stdout。
    if [ "$rc" = 0 ]; then
        ok "$name（$2）"
    else
        bad "$name（$2 运行）" "rc=$rc：$(sed -n '1,3p' "$WORK/$name.$2.stderr")"
    fi
}

for case in "$CASE_DIR"/*.c6; do
    [ -f "$case" ] || continue
    name=$(basename "$case" .c6)
    backends="native"
    if [ -f "$CASE_DIR/$name.meta" ]; then
        backends=$(sed -n 's/^backends=//p' "$CASE_DIR/$name.meta" | head -1)
        [ -n "$backends" ] || backends="native"
    fi

    for be in $backends; do
        case "$be" in
        native)
            if "$C6C" -o "$WORK/$name.native" "$case" >"$WORK/$name.native.log" 2>&1; then
                run_case_backend "$case" native "$WORK/$name.native"
            else
                bad "$name（native 编译）" "$(sed -n '1,3p' "$WORK/$name.native.log")"
            fi
            ;;
        c99)
            if ! command -v "$CC" >/dev/null 2>&1; then
                skp "$name（c99）" "没有 $CC"
            elif ! "$EMIT_PROG" $EMIT_FLAGS "$case" -o "$WORK/$name.$EMIT_C_EXT" >"$WORK/$name.c.log" 2>&1; then
                bad "$name（c99 $EMIT_FLAG_NAME）" "$(sed -n '1,3p' "$WORK/$name.c.log")"
            elif ! "$CC" $EMIT_CC_UNIT "$WORK/$name.$EMIT_C_EXT" -o "$WORK/$name.c99" \
                    >"$WORK/$name.c99.log" 2>&1; then
                bad "$name（c99 编不过）" "$(sed -n '1,3p' "$WORK/$name.c99.log")"
            else
                run_case_backend "$case" c99 "$WORK/$name.c99"
            fi
            ;;
        llvm)
            if ! command -v "$LLVMCC" >/dev/null 2>&1; then
                skp "$name（llvm）" "没有 $LLVMCC"
            elif [ ! -f "$ROOT/tcc/libtcc1.a" ]; then
                skp "$name（llvm）" "缺 tcc/libtcc1.a"
            elif ! "$C6C" --emit-llvm "$case" -o "$WORK/$name.ll" >"$WORK/$name.ll.log" 2>&1; then
                bad "$name（llvm --emit-llvm）" "$(sed -n '1,3p' "$WORK/$name.ll.log")"
            elif ! "$LLVMCC" -O0 -fuse-ld=lld "$WORK/$name.ll" "$ROOT/tcc/libtcc1.a" \
                    -o "$WORK/$name.llvm" >"$WORK/$name.llvm.log" 2>&1; then
                bad "$name（llvm 编不过）" "$(sed -n '1,3p' "$WORK/$name.llvm.log")"
            else
                run_case_backend "$case" llvm "$WORK/$name.llvm"
            fi
            ;;
        *)
            skp "$name（$be）" "不认识的 backend"
            ;;
        esac
    done

    # native 是所有已声明后端的公共参照。三腿比较 stdout 与退出码，不能
    # 再用「都是自断言、都退 0」代替 stdout 相等；任一条腿编译失败/缺失时
    # 不拿不完整集合冒充成功（编译失败已单独记红，缺工具已有 SKIP）。
    if [ -f "$WORK/$name.native.stdout" ]; then
        for be in $backends; do
            [ "$be" = native ] && continue
            if [ ! -f "$WORK/$name.$be.stdout" ]; then
                continue
            fi
            if cmp -s "$WORK/$name.native.stdout" "$WORK/$name.$be.stdout" \
               && cmp -s "$WORK/$name.native.rc" "$WORK/$name.$be.rc"; then
                ok "$name（native/$be stdout+rc 相同）"
            else
                bad "$name（native/$be stdout+rc）" "运行输出或退出码不同"
            fi
        done
    fi
done

echo "c6c 单元测试：通过 $pass / 失败 $fail / 跳过 $skip"
[ "$fail" -eq 0 ]
