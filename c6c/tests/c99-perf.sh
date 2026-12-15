#!/bin/sh
# c6 -> AST -> 可读 C99 后端（c6c99）的性能门禁薄封装。
#
# 定位仓库根后转交 c6c/bench/c99perf.py；默认从 c6c/build/ 找两个编译器，
# 可用环境变量 C6C99 / C6C 覆盖。缺少 c6c99 时清晰报错退出 2。
#
# 用法（仓库根目录或任意目录）：
#   c6c/tests/c99-perf.sh                 # 默认 both 模式 + --assert
#   c6c/tests/c99-perf.sh --mode single --filter arith --verbose
#   C6C99=/path/to/c6c99 c6c/tests/c99-perf.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)

C6C99=${C6C99:-$ROOT/c6c/build/c6c99}
C6C=${C6C:-$ROOT/c6c/build/c6c}
PYTHON=${PYTHON:-python3}

if [ ! -x "$C6C99" ]; then
    echo "c99-perf: 找不到可执行的 c6c99：$C6C99" >&2
    echo "c99-perf: 新 C99 后端 CLI 尚未构建？先构建 c6c99，或用 C6C99=/path/to/c6c99 覆盖" >&2
    exit 2
fi
if [ ! -x "$C6C" ]; then
    echo "c99-perf: 找不到可执行的 c6c：$C6C" >&2
    echo "c99-perf: 先构建 c6c（cmake --build build --target c6c），或用 C6C=/path/to/c6c 覆盖" >&2
    exit 2
fi

exec "$PYTHON" "$ROOT/c6c/bench/c99perf.py" \
    --root "$ROOT" --c6c99 "$C6C99" --c6c "$C6C" --assert "$@"
