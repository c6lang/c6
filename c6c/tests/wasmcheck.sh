#!/bin/sh
# wasm32 直出后端门禁：`c6c --target=wasm32` 出的每个 .c6wasm 都要
#   (1) 结构契约成立（inspect.mjs：validate / 导入恰为 linux.syscall /
#       导出 _start+memory+__indirect_function_table / memory ≥ 256 页）；
#   (2) 在 node 宿主（tests/wasm/linux-host.mjs）里真跑；
#   (3) stdout 与退出码和 **native c6c -run** 逐字节一致。
#
# 期望值口径（重要）：`cases/*.expected` 是**从 native `c6c -run` 的真实输出**
# 取的快照，每一条都人工核对过语义；wasm 的输出绝不拿来当期望。脚本跑之前会
# 先重跑一遍 native，要求 native 仍等于 .expected（防快照漂移），再要求 wasm
# 等于 native。
#
# 工具链缺失时的规则（只有一种 SKIP，且只在这里允许退出 0）：
#   * node 缺失 + C6_WASM_REQUIRED 未设 → 打印 SKIP，退出 0；
#   * 其它任何缺失（node 缺失但 C6_WASM_REQUIRED=1、c6c 缺失、用例/工具缺失）
#     → 打印 FAIL，退出 1。门禁缺工具必须"红"，不能静默跳过。
#
# 环境变量：
#   C6C                  c6c 可执行文件（默认自动找 c6c/build/c6c 等）
#   NODE                 node 可执行文件（默认 PATH 上的 node）
#   C6_WASM_REQUIRED=1   缺 node 时硬失败（CI / CTest 用）
set -u

SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SELF_DIR/../.." && pwd)
CASES="$SELF_DIR/wasm/cases"
INSPECT="$SELF_DIR/wasm/inspect.mjs"
RUNNER="$SELF_DIR/wasm/run-c6wasm.mjs"
REQUIRED=${C6_WASM_REQUIRED:-0}

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "PASS: wasm32 $1"; }
bad() { fail=$((fail + 1)); echo "FAIL: wasm32 $1${2:+：$2}"; }

# --- 工具发现 --------------------------------------------------------------
if [ -z "${NODE:-}" ]; then
    NODE=$(command -v node 2>/dev/null || true)
fi
if [ -z "$NODE" ] || [ ! -x "$NODE" ]; then
    if [ "$REQUIRED" = 1 ]; then
        echo "FAIL: wasm32 门禁需要 node，但 PATH 上没有（C6_WASM_REQUIRED=1）" >&2
        exit 1
    fi
    echo "SKIP: wasm32 门禁：没有 node（C6_WASM_REQUIRED 未设，唯一允许的跳过）"
    exit 0
fi

if [ -z "${C6C:-}" ]; then
    for c in "$ROOT/c6c/build/c6c" "$SELF_DIR/../build/c6c" "$ROOT/build/c6c" "./build/c6c"; do
        if [ -x "$c" ]; then
            C6C=$c
            break
        fi
    done
fi
if [ -z "${C6C:-}" ] || [ ! -x "$C6C" ]; then
    echo "FAIL: wasm32 门禁找不到 c6c（设 C6C=<路径>；已试 c6c/build/c6c、build/c6c）" >&2
    exit 1
fi
for f in "$INSPECT" "$RUNNER"; do
    if [ ! -f "$f" ]; then
        echo "FAIL: wasm32 门禁缺少工具 $f" >&2
        exit 1
    fi
done
if [ ! -d "$CASES" ]; then
    echo "FAIL: wasm32 门禁缺少用例目录 $CASES" >&2
    exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TMPDIR="$WORK/tmp"
export TMPDIR
mkdir -p "$TMPDIR"

# --- 每个用例：native 对照 → wasm 编译 → 结构检查 → node 真跑 → 逐字节比 ---
total=0
for src in "$CASES"/*.c6; do
    [ -f "$src" ] || continue
    total=$((total + 1))
    name=$(basename "$src" .c6)
    exp="$CASES/$name.expected"
    flags=""
    if [ -f "$CASES/$name.flags" ]; then
        flags=$(cat "$CASES/$name.flags")
    fi
    if [ ! -f "$exp" ]; then
        bad "$name" "缺 $name.expected"
        continue
    fi

    d="$WORK/$name"
    mkdir -p "$d/native" "$d/wasm"
    exp_rc=$(sed -n '1s/^# exit: //p' "$exp")
    if [ -z "$exp_rc" ]; then
        bad "$name" "$name.expected 第一行不是 '# exit: N'"
        continue
    fi
    tail -n +2 "$exp" >"$d/expected.out"

    # 1. native 对照（参考口径）。快照必须仍与 native 一致。
    ( cd "$d/native" && "$C6C" -run $flags "$src" >"$d/native.out" 2>"$d/native.err" )
    nrc=$?
    if [ "$nrc" != "$exp_rc" ]; then
        bad "$name" "native 退出码 $nrc，.expected 是 $exp_rc（$(head -1 "$d/native.err")）"
        continue
    fi
    if ! cmp -s "$d/native.out" "$d/expected.out"; then
        bad "$name" "native 输出与 .expected 不一致（$(diff "$d/expected.out" "$d/native.out" | head -3 | tr '\n' ' ')）"
        continue
    fi

    # 2. wasm32 直出。
    mod="$WORK/$name.c6wasm"
    if ! "$C6C" --target=wasm32 $flags -o "$mod" "$src" >"$d/cc.log" 2>&1; then
        bad "$name" "wasm32 编译失败（$(tail -2 "$d/cc.log" | tr '\n' ' ')）"
        continue
    fi

    # 3. 结构契约。
    if ! "$NODE" "$INSPECT" "$mod" >"$d/inspect.log" 2>&1; then
        bad "$name" "结构检查失败（$(tail -1 "$d/inspect.log")）"
        continue
    fi

    # 4. 在 node 宿主里真跑，stdout / 退出码与 native 逐字节比。
    ( cd "$d/wasm" && "$NODE" "$RUNNER" "$mod" >"$d/wasm.out" 2>"$d/wasm.err" )
    wrc=$?
    if [ "$wrc" != "$nrc" ]; then
        bad "$name" "wasm 退出码 $wrc，native 是 $nrc（$(head -1 "$d/wasm.err")）"
        continue
    fi
    if ! cmp -s "$d/wasm.out" "$d/native.out"; then
        bad "$name" "wasm 输出与 native 不一致（$(diff "$d/native.out" "$d/wasm.out" | head -3 | tr '\n' ' ')）"
        continue
    fi
    ok "$name"
done
if [ "$total" -eq 0 ]; then
    bad "cases" "$CASES 下没有 .c6 用例"
fi

# --- trap 负例：越界写必须是宿主退出码 3 + stderr 里有 trap -----------------
cat >"$WORK/trap-oob.c6" <<'EOF'
int main(void)
{
    *(volatile int *)0x7ffffff0 = 1;
    return 0;
}
EOF
if "$C6C" --target=wasm32 -o "$WORK/trap-oob.c6wasm" "$WORK/trap-oob.c6" \
        >"$WORK/trap.cc.log" 2>&1; then
    "$NODE" "$RUNNER" "$WORK/trap-oob.c6wasm" >"$WORK/trap.out" 2>"$WORK/trap.err"
    trc=$?
    if [ "$trc" = 3 ] && grep -q "trap" "$WORK/trap.err"; then
        ok "trap（越界写 → 宿主退出码 3，stderr 含 trap）"
    else
        bad "trap" "退出码 $trc，stderr『$(head -1 "$WORK/trap.err")』"
    fi
else
    bad "trap" "负例编译失败（$(tail -1 "$WORK/trap.cc.log")）"
fi

echo "wasm32 直出门禁：通过 $pass / 失败 $fail（$total 个用例 + trap 负例）"
[ "$fail" -eq 0 ]